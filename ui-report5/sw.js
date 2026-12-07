// 把 App 存在手機裡（老闆 2026-10-16：打開太慢）
// - 不會變的大檔案（帶版本號的主程式、Google 的畫圖引擎、中文字型）：存一次，之後直接從手機讀
// - 網頁本身、其他小檔案：先上網拿最新的，拿不到（沒網路或超過 4 秒）才用手機裡存的
// - 資料庫（Supabase）、客人訂位頁、版本檢查：完全不經過這裡
// 部署時 fec03ca8 會換成這次的版本號；換版時舊版本號的檔案會自動清掉。
const V = 'fec03ca8';
const APP = 'yc-app';
const STATIC = 'yc-static-1';

self.addEventListener('install', () => self.skipWaiting());

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    try {
      const c = await caches.open(APP);
      for (const req of await c.keys()) {
        const v = new URL(req.url).searchParams.get('v');
        if (v && v !== V) await c.delete(req); // 舊版的主程式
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
  if (url.searchParams.get('v') === V) { event.respondWith(cacheFirst(req, APP)); return; }
  event.respondWith(networkFirst(req));
});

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
