// 把 App 存在手機裡（老闆 2026-10-16：打開太慢）
// - 不會變的大檔案（帶版本號的主程式、Google 的畫圖引擎、中文字型）：存一次，之後直接從手機讀
// - 字型、圖示、圖片、資產清單（assets/、icons/、manifest.json）：手機裡有就直接用，背景再更新（2026-12-09）
// - 網頁本身：手機裡有就直接打開，背景再拿最新的（2026-12-09）；按「更新」重新載入（網址帶 u=）才先上網拿
// - 其他小檔案：先上網拿最新的，拿不到（沒網路或超過 4 秒）才用手機裡存的
// - 資料庫（Supabase）、客人訂位頁、版本檢查：完全不經過這裡
// 部署時 f5691412 會換成這次的版本號；換版時舊版本號的檔案會自動清掉。
const V = 'f5691412';
const APP = 'yc-app';
const STATIC = 'yc-static-1';

self.addEventListener('install', () => self.skipWaiting());

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    try {
      const c = await caches.open(APP);
      for (const req of await c.keys()) {
        const u = new URL(req.url);
        const v = u.searchParams.get('v');
        // 主程式、啟動檔的舊版先留著（上新版後先用舊版打開，新版在背景下載好才換掉，見 versioned）
        if (v && v !== V && !versionedName(u)) await c.delete(req);
      }
      for (const k of await caches.keys()) {
        if (k !== APP && k !== STATIC) await caches.delete(k);
      }
    } catch (e) {}
    await self.clients.claim();
  })());
});

function isStatic(url) {
  return (url.origin === 'https://www.gstatic.com' && url.pathname.startsWith('/flutter-canvaskit/')) ||
    url.origin === 'https://fonts.gstatic.com';
}

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (isStatic(url)) { event.respondWith(cacheFirst(req, STATIC)); return; }
  if (url.origin !== self.location.origin) return; // 資料庫等其他網站
  const base = new URL(self.registration.scope).pathname;
  if (!url.pathname.startsWith(base)) return;
  const rest = url.pathname.slice(base.length);
  // connect/：接到我的 AI 的同意頁（公版用）、preview/：功能許願的預覽版、saas/：公版那一份、demo/：示範版（各有自己的 sw.js）、掌燈官網 zhanggui.html 和它的圖 zhangdeng/、平台後台 zg-admin.html，都不經過正式版的暫存
  if (rest.startsWith('book/') || rest.startsWith('connect/') || rest.startsWith('invite/') || rest.startsWith('preview/') || rest.startsWith('saas/') || rest.startsWith('demo/') || rest === 'zhanggui.html' || rest.startsWith('zhangdeng/') || rest === 'zg-admin.html' || rest === 'version.txt' || rest === 'sw.js') return;
  const vn = versionedName(url);
  if (vn) { event.respondWith(versioned(event, url, vn)); return; }
  if (url.searchParams.get('v') === V) { event.respondWith(cacheFirst(req, APP)); return; }
  if (isAsset(rest)) { event.respondWith(assetCached(event, url)); return; }
  const page = req.mode === 'navigate' && (rest === '' || rest === 'index.html');
  if (page && !url.searchParams.has('u')) { event.respondWith(pageCached(event)); return; }
  event.respondWith(networkFirst(req, page));
});

// 上新版後打開不用等（老闆 2026-12-09「公版載入很慢」）：主程式 7MB，每次上版都要整個重新下載。
// 啟動檔（flutter_bootstrap.js?v=新版）手機裡還沒有、但有上一版的 → 先拿上一版的啟動檔和主程式馬上打開，
// 新版的啟動檔、主程式在背景下載，兩個都存好才算數；之後通知畫面「有新版」，App 等沒人在操作時自己重新載入（auto_updater）。
// 啟動檔和主程式一定成對用（同一次部署建出來的），不會拿新的啟動檔配舊的主程式。手機裡最多留兩版。
function versionedName(url) {
  if (!url.searchParams.get('v')) return null;
  const n = url.pathname.split('/').pop();
  return n === 'flutter_bootstrap.js' || n === 'main.dart.js' ? n : null;
}

// 先用上一版打開的畫面（clientId）：它的字型、資產清單也拿上一版的，跟程式成對
const staleClients = new Set();

async function versioned(event, url, name) {
  const c = await caches.open(APP);
  const hit = await c.match(event.request);
  if (hit) return hit;
  if (name === 'flutter_bootstrap.js') {
    const old = await otherVersion(c, name, url.searchParams.get('v'));
    if (old) {
      const oldMain = await c.match(await mainUrlOf(old.res.clone()) || '');
      if (oldMain) {
        event.waitUntil(refreshPair(c, url.href, old.v, event.clientId));
        // 這個畫面跑的是上一版：字型也要給上一版的（Codex P2）
        if (event.clientId) staleClients.add(event.clientId);
        return old.res;
      }
    }
  }
  const res = await fetch(event.request);
  if (res.ok) { try { await c.put(event.request, res.clone()); } catch (e) {} }
  return res;
}

async function otherVersion(c, name, v) {
  let found = null;
  for (const req of await c.keys()) {
    const u = new URL(req.url);
    const rv = u.searchParams.get('v');
    if (u.pathname.split('/').pop() === name && rv && rv !== v) found = { req, v: rv };
  }
  if (!found) return null;
  const res = await c.match(found.req);
  return res ? { res, v: found.v } : null;
}

async function mainUrlOf(bootRes) {
  try {
    const m = (await bootRes.text()).match(/"mainJsPath":"(main\.dart\.js\?v=[0-9a-f]+)"/);
    return m ? new URL(m[1], self.registration.scope).href : null;
  } catch (e) { return null; }
}

async function refreshPair(c, bootHref, keepV, clientId) {
  try {
    const boot = await fetch(bootHref, { cache: 'no-store' });
    if (!boot.ok) return false;
    const mainHref = await mainUrlOf(boot.clone());
    if (!mainHref) return false;
    const newV = new URL(bootHref).searchParams.get('v');
    if (new URL(mainHref).searchParams.get('v') !== newV) return false;
    const main = await fetch(mainHref, { cache: 'no-store' });
    if (!main.ok) return false;
    await c.put(mainHref, main);
    await c.put(bootHref, boot);
    for (const req of await c.keys()) {
      const u = new URL(req.url);
      const rv = u.searchParams.get('v');
      if (versionedName(u) && rv !== newV && rv !== keepV) await c.delete(req);
    }
    const cl = clientId && await self.clients.get(clientId);
    if (cl) cl.postMessage({ type: 'yc-stale' });
    return true;
  } catch (e) { return false; }
}

// 打開就換新版（老闆 2026-12-16）：App 找到新版、重新載入之前，先叫這裡把那一版的啟動檔＋主程式存好（tool/patch_index.py 的 ycPrepareUpdate）。
// 先回「收到」（舊的 service worker 不會回，App 就不等），存好（或本來就有）回 ok。留著現在正在跑的那一版（keep）。
self.addEventListener('message', (event) => {
  const d = event.data;
  if (!d || d.type !== 'yc-prefetch' || !/^[0-9a-f]{6,40}$/.test(d.v || '')) return;
  const port = event.ports && event.ports[0];
  if (!port) return;
  port.postMessage({ ack: true });
  const keep = /^[0-9a-f]{6,40}$/.test(d.keep || '') ? d.keep : null;
  event.waitUntil(prefetchPair(d.v, keep).then((ok) => port.postMessage({ ok }), () => port.postMessage({ ok: false })));
});

async function prefetchPair(v, keep) {
  const c = await caches.open(APP);
  const bootHref = new URL('flutter_bootstrap.js?v=' + v, self.registration.scope).href;
  const boot = await c.match(bootHref);
  if (boot) {
    const mainHref = await mainUrlOf(boot);
    if (mainHref && await c.match(mainHref)) return true;
  }
  return refreshPair(c, bootHref, keep, null);
}

// 公版載入很慢（老闆 2026-12-09 第二次）：原本字型（中文字型 3 個各 330KB）、資產清單每次打開都先上網問，
// App 要等它們全部回來才開始跑（電腦上量到等 2 秒，手機網路差最多等到 4 秒）。
// 改成手機裡有就直接用：每次部署存一份（key 帶 yc_av＝版本號），換版後第一次打開先用上一版存的、背景下載新的。
function isAsset(rest) {
  return rest.startsWith('assets/') || rest.startsWith('icons/') || rest === 'manifest.json' || rest === 'favicon.png';
}

function buildBound(url) {
  return /\.(otf|ttf|woff2?)$/i.test(url.pathname) || /(AssetManifest|FontManifest)[^/]*$/.test(url.pathname);
}

function assetKey(url, v) {
  const u = new URL(url.href);
  u.search = '';
  u.searchParams.set('yc_av', v);
  return u.href;
}

async function assetCached(event, url) {
  const c = await caches.open(APP);
  const key = assetKey(url, V);
  const hit = await c.match(key);
  if (hit) return hit;
  const fresh = fetch(event.request).then(async (res) => {
    if (res.ok) {
      try {
        await c.put(key, res.clone());
        // 同一個檔案的舊版本只留最新的
        for (const r of await c.keys()) {
          const u = new URL(r.url);
          if (u.searchParams.has('yc_av') && u.pathname === url.pathname && r.url !== key) await c.delete(r);
        }
      } catch (e) {}
    }
    return res;
  });
  // 字型、資產清單每一版都不一樣（圖示字型只留用到的圖示、中文字型只留用到的字）：
  // 換版後先上網拿新的，連不上才用上一版的。不然新程式配到舊字型，圖示、新加的字會不見（GPT 第四輪 P1-6）
  if (buildBound(url) && !staleClients.has(event.clientId)) {
    try {
      const res = await fresh;
      if (res.ok) return res;
    } catch (e) {}
  }
  // 上一版存的同一個檔案：先拿來用，新的在背景下載
  for (const r of await c.keys()) {
    const u = new URL(r.url);
    if (u.searchParams.has('yc_av') && u.pathname === url.pathname) {
      const old = await c.match(r);
      if (old) {
        event.waitUntil(fresh.catch(() => {}));
        return old;
      }
    }
  }
  return fresh;
}

// 網頁本身：手機裡有就直接打開，背景拿最新的存起來（下次打開就是新的；有新版時 App 會自己等沒人操作再重新載入）
async function pageCached(event) {
  const c = await caches.open(APP);
  const key = new URL(self.registration.scope).href;
  const cached = await c.match(key);
  const fresh = fetch(event.request).then(async (res) => {
    if (res.ok) { try { await c.put(key, res.clone()); } catch (e) {} }
    return res;
  });
  if (!cached) return fresh;
  event.waitUntil(fresh.catch(() => {}));
  return cached;
}

async function cacheFirst(req, name) {
  const c = await caches.open(name);
  const hit = await c.match(req);
  if (hit) return hit;
  const res = await fetch(req);
  if (res.ok || res.type === 'opaque') { try { await c.put(req, res.clone()); } catch (e) {} }
  return res;
}

async function networkFirst(req, page) {
  const c = await caches.open(APP);
  // App 的網頁存在同一個位置；條款頁（legal/）這種別的網頁照自己的網址存，不會蓋掉 App
  const key = page ? new URL(self.registration.scope).href : req;
  const net = fetch(req).then(async (res) => {
    if (res.ok) { try { await c.put(key, res.clone()); } catch (e) {} }
    return res;
  });
  const cached = await c.match(key);
  if (!cached) return net;
  // 有存過：網路 4 秒內回來就用新的，否則先用存的
  const timeout = new Promise((resolve) => setTimeout(() => resolve(null), 4000));
  try {
    const res = await Promise.race([net, timeout]);
    return res || cached;
  } catch (e) {
    return cached;
  }
}

// 手機推播（修改清單 #56、ops 0212；只在公版有人訂閱）：雲端程式 push-send 送來 {title, body, url, tag}
self.addEventListener('push', (event) => {
  let d = {};
  try { d = event.data ? event.data.json() : {}; } catch (e) {}
  event.waitUntil(self.registration.showNotification(d.title || '通知', {
    body: d.body || '',
    tag: d.tag || undefined,
    renotify: !!d.tag,
    icon: 'icons/Icon-192.png',
    data: { url: d.url || '' },
  }));
});

// 點通知：App 開著就叫它切到那家店的班表，沒開就打開
self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const url = new URL((event.notification.data && event.notification.data.url) || '', self.registration.scope).href;
  event.waitUntil((async () => {
    const wins = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const c of wins) {
      if (c.url.startsWith(self.registration.scope)) {
        c.postMessage({ type: 'yc-open', url });
        try { return await c.focus(); } catch (e) { return; }
      }
    }
    return self.clients.openWindow(url);
  })());
});
