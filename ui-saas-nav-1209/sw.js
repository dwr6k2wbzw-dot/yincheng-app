// 把 App 存在手機裡（老闆 2026-10-16：打開太慢）
// - 不會變的大檔案（帶版本號的主程式、Google 的畫圖引擎、中文字型）：存一次，之後直接從手機讀
// - 網頁本身、其他小檔案：先上網拿最新的，拿不到（沒網路或超過 4 秒）才用手機裡存的
// - 資料庫（Supabase）、客人訂位頁、版本檢查：完全不經過這裡
// 部署時 4a086de6 會換成這次的版本號；換版時舊版本號的檔案會自動清掉。
const V = '4a086de6';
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
  // preview/：功能許願的預覽版、saas/：公版那一份、demo/：示範版（各有自己的 sw.js），都不經過正式版的暫存
  if (rest.startsWith('book/') || rest.startsWith('invite/') || rest.startsWith('preview/') || rest.startsWith('saas/') || rest.startsWith('demo/') || rest === 'version.txt' || rest === 'sw.js') return;
  const vn = versionedName(url);
  if (vn) { event.respondWith(versioned(event, url, vn)); return; }
  if (url.searchParams.get('v') === V) { event.respondWith(cacheFirst(req, APP)); return; }
  event.respondWith(networkFirst(req));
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
    if (!boot.ok) return;
    const mainHref = await mainUrlOf(boot.clone());
    if (!mainHref) return;
    const newV = new URL(bootHref).searchParams.get('v');
    if (new URL(mainHref).searchParams.get('v') !== newV) return;
    const main = await fetch(mainHref, { cache: 'no-store' });
    if (!main.ok) return;
    await c.put(mainHref, main);
    await c.put(bootHref, boot);
    for (const req of await c.keys()) {
      const u = new URL(req.url);
      const rv = u.searchParams.get('v');
      if (versionedName(u) && rv !== newV && rv !== keepV) await c.delete(req);
    }
    const cl = clientId && await self.clients.get(clientId);
    if (cl) cl.postMessage({ type: 'yc-stale' });
  } catch (e) {}
}

async function cacheFirst(req, name) {
  const c = await caches.open(name);
  const hit = await c.match(req);
  if (hit) return hit;
  const res = await fetch(req);
  if (res.ok || res.type === 'opaque') { try { await c.put(req, res.clone()); } catch (e) {} }
  return res;
}

async function networkFirst(req) {
  const c = await caches.open(APP);
  const key = req.mode === 'navigate' ? new URL(self.registration.scope).href : req;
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
