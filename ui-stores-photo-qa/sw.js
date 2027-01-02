// 把 App 存在手機裡（老闆 2026-10-16：打開太慢；2026-12-28「載入速度還有辦法加快嗎」改成一版一版整套存）
// - 一版 App＝網頁、啟動檔、主程式、其他畫面的程式、字型、圖。整套都存好、內容都對，才換過去；
//   之後打開、換新版都直接從手機裡讀，不用等網路，也不會新程式配到舊字型。
//   一版有哪些檔案，寫在啟動檔（flutter_bootstrap.js）最後一行：檔名＋內容的指紋（發佈時 tool/release.py 寫的）。
// - 內容沒變的檔案（字型、圖）接著用，不重新下載。只留新的、剛換下來的、還有分頁正在跑的。
// - 手機空間不夠：先清掉舊的再存；還是存不下就每次上網拿最新的，不會停在舊的那一版（GPT 驗收 SP29，2026-12-29）。
// - Google 的畫圖引擎、備用字型：存一次，之後一直用。
// - 其他小檔案（條款頁…）：先上網拿最新的，拿不到（沒網路或超過 4 秒）才用手機裡存的。
// - 進貨、交接、班表的照片：同一張只下載一次（老闆 2027-01-02）。
// - 資料庫（Supabase）的其他東西、客人訂位頁、版本檢查：完全不經過這裡。
// 檢查：node tool/book_check/sw_check.cjs（test/release_test.dart 會跑）
// V 沒有在用：deploy.yml 會把 __V__ 換成版本號並核對；真正放上網站的是 tool/release.py 再寫一次的、不帶版本號的這一份
const V = '__V__';
const APP = 'yc-app';
const STATIC = 'yc-static-1';
const PHOTOS = 'yc-photos';
const PAGE = self.registration.scope; // 網頁本身存在這個位置：打開 App 就是打開它
const LOW = { priority: 'low' }; // 背景下載讓 App 自己的查詢先走

let opened = null;
const app = () => opened || (opened = caches.open(APP)); // 打開 App 時一次問十幾個檔案，暫存區開一次就好
// 手機的暫存區偶爾會出錯（Safari 的「Internal error」：拿在手上的那一份失效了）：重開一份再試，還是不行就直接上網拿，
// 不能因為這樣整個 App 打不開（2026-12-29）。連不上網路的不用再試，同一個檔案連試三次只會等更久
function answer(event, run) {
  const retry = (again) => (e) => { if (e && e.offline) throw e; return again(); };
  event.respondWith(run()
    .catch(retry(() => { opened = null; return run(); }))
    .catch(retry(() => online(event.request))));
}
// 上網拿不到、存不進手機，記在錯誤上：兩種要分開處理
const online = (req, how) => fetch(req, how).catch((e) => { e.offline = true; throw e; });
// 整份收完才算：訊號很差的時候，標頭到了、內容可能停在一半（Codex P2，2026-12-30）
const fully = (req) => online(req).then(async (res) => { await res.clone().arrayBuffer(); return res; });
// Safari 空間不夠時，有的會說存好了、其實沒有（2026-12-29 實測）：每存一個就讀回來看真的在不在。
// text：啟動檔、打開用的網頁，原本可能就有一份舊的，內容也要是剛存的這一份（GPT 複驗 SP30）
async function put(c, key, res, text) {
  try {
    await c.put(key, res);
    const saved = await c.match(key);
    if (!saved || (text && await saved.text() !== text)) throw new Error('yc-room');
  } catch (e) { e.full = true; throw e; }
}
const at = (path) => new URL(path, PAGE).href;
const fileUrl = (path, v) => at(path + '?v=' + v);
const okV = (v) => /^[0-9a-f]{6,40}$/.test(v || '');
const wait = (ms) => new Promise((resolve) => setTimeout(() => resolve(null), ms));

self.addEventListener('install', () => self.skipWaiting());

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    try {
      for (const k of await caches.keys()) {
        if (![APP, STATIC, PHOTOS].includes(k)) await caches.delete(k);
      }
    } catch (e) {}
    await self.clients.claim();
  })());
});

function isStatic(url) {
  return (url.origin === 'https://www.gstatic.com' && url.pathname.startsWith('/flutter-canvaskit/')) ||
    url.origin === 'https://fonts.gstatic.com';
}

// 這一份 App 自己的檔案：回範圍裡的路徑；別的網站、別的頁面回 null（不經過這裡，也不會清到它們的）。
// connect/：接到我的 AI 的同意頁（公版用）、preview/：功能許願的預覽版、saas/：公版那一份、demo/：示範版（各有自己的 sw.js）、
// 掌燈官網 zhanggui.html 和它的圖 zhangdeng/、平台後台 zg-admin.html
function ownPath(url) {
  const base = new URL(PAGE).pathname;
  if (url.origin !== self.location.origin || !url.pathname.startsWith(base)) return null;
  const rest = url.pathname.slice(base.length);
  if (/^(book|connect|invite|preview|saas|demo|zhangdeng)\//.test(rest)) return null;
  if (['zhanggui.html', 'zg-admin.html', 'version.txt', 'sw.js'].includes(rest)) return null;
  return rest;
}

const isProgram = (rest) => /^main\.dart\.js(_\d+\.part\.js)?$/.test(rest);
const isAsset = (rest) => rest.startsWith('assets/') || rest.startsWith('icons/') || rest === 'manifest.json' || rest === 'favicon.png';

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (isStatic(url)) { answer(event, () => cacheFirst(req)); return; }
  if (isPhoto(url)) {
    // 暫存區在一開始就拿好，斷線自己再下載一次也用同一份：中間登出、整個清掉了，這一份就作廢，
    // 下載完不會又存回去（Codex P1、GPT 驗收 PH0102-01）
    const c = caches.open(PHOTOS);
    answer(event, () => (url.searchParams.get('old') ? fully(req).then(qaCount) : photo(event, url, c)));
    return;
  }
  const rest = ownPath(url);
  if (rest === null) return;
  if (req.mode === 'navigate' && (rest === '' || rest === 'index.html')) { answer(event, () => page(event, url)); return; }
  if (rest === 'flutter_bootstrap.js' && okV(url.searchParams.get('v'))) { answer(event, () => boot(event, url.searchParams.get('v'))); return; }
  if (isProgram(rest) || isAsset(rest)) { answer(event, () => file(event, url, rest)); return; }
  answer(event, () => networkFirst(req));
});

// 網頁本身：手機裡有就直接打開。自動更新的重新載入帶著 u=<時間>.<要換的版本>（tool/patch_index.py 的 ycReload）：
// 那一版已經整套存好就直接用，沒存好才先上網拿
async function page(event, url) {
  const c = await app();
  const saved = await savedPage(c);
  if (!saved) {
    const res = await online(event.request);
    event.waitUntil(lookForNew(pageVersion(await res.clone().text())));
    return res;
  }
  const v = pageVersion(await saved.clone().text());
  if (!updating(url) || url.searchParams.get('u').split('.')[1] === v) {
    event.waitUntil(lookForNew(v));
    return saved;
  }
  try {
    const res = await Promise.race([fully(event.request), wait(4000)]);
    return res && res.ok ? res : saved; // 網站剛好出錯（404）：先用手機裡的
  } catch (e) { return saved; }
}

// 打開用的網頁。空間只放得下一版的手機，換到一半被中斷，它可能剛好不見了：手機裡還有一版整套的
// （啟動檔最後才存、最先刪，有它＝整套都有），就用那一版的（GPT 複驗 SP30）
async function savedPage(c) {
  const res = await c.match(PAGE);
  if (res) return res;
  const whole = await otherVersion(c);
  return whole ? c.match(fileUrl('index.html', whole.v)) : undefined;
}

const pageVersion = (html) => (html.match(/flutter_bootstrap\.js\?v=([0-9a-f]+)/) || [])[1] || null;

// 正在換新版的重新載入（留在網址上的 u= 過了兩分鐘就不算，照平常打開）
function updating(url) {
  const u = url.searchParams.get('u');
  return u !== null && Date.now() - parseInt(u, 10) < 120000;
}

// 打開之後問一次有沒有新版，有就在背景整套存好：App 接著自己重新載入，或下一次打開就是新版。
// 這一步不靠 App 的程式：萬一上了一版打不開的，下一版還是換得過去
async function lookForNew(v) {
  try {
    await wait(2500); // 先讓 App 把第一個畫面、第一批資料讀完
    const res = await fetch(at('version.txt?t=' + Date.now()), { cache: 'no-store' });
    const latest = res.ok ? (await res.text()).trim() : '';
    if (okV(latest)) await store(latest, v);
  } catch (e) {}
  await caches.open(PHOTOS).then(tidyPhotos).catch(() => {}); // 過期的照片：不用等存了新的才清
}

// 啟動檔：手機裡沒有這一版，但有別的一版整套的 → 先用那一版打開，這一版在背景存好再換（老闆 2026-12-09「公版載入很慢」）。
// 正在換新版的不能這樣，不然載回來還是舊的
async function boot(event, v) {
  const c = await app();
  const hit = await c.match(fileUrl('flutter_bootstrap.js', v));
  if (hit) return hit;
  const old = await otherVersion(c, v);
  if (old && !await reloading(event.clientId)) {
    event.waitUntil(store(v, old.v).then(async (ok) => {
      const client = ok && event.clientId && await self.clients.get(event.clientId);
      if (client) client.postMessage({ type: 'yc-stale' }); // 畫面跑的是上一版：叫 App 找機會換
    }));
    return old.res;
  }
  if (!old) return online(event.request);
  // 換到一半網站出錯、斷線、只少了主程式，或 4 秒還沒回來（訊號很差）：先用原本那一版打開
  const fresh = fully(event.request).then(async (res) => (res.ok && (await fetch(fileUrl('main.dart.js', v), { method: 'HEAD' })).ok ? res : null));
  return await Promise.race([fresh.catch(() => null), wait(4000)]) || old.res;
}

async function reloading(clientId) {
  const client = clientId && await self.clients.get(clientId);
  return !!client && !!client.url && updating(new URL(client.url));
}

async function otherVersion(c, v) {
  let found = null;
  for (const req of await c.keys()) {
    const u = new URL(req.url), rv = u.searchParams.get('v');
    if (ownPath(u) !== 'flutter_bootstrap.js' || !rv || rv === v || !await c.match(fileUrl('main.dart.js', rv))) continue;
    found = { v: rv, res: await c.match(req) };
  }
  return found;
}

// 主程式、其他畫面的程式、字型、圖：網址帶著哪一版（v=），就拿那一版存好的
async function file(event, url, rest) {
  const c = await app();
  const v = url.searchParams.get('v');
  // 照檔名和版本找，不照整個網址：程式沒下載成會自己再試一次，那次的網址多一個 dart2jsRetry=1。
  // yc_av=：2026-12-28 以前存的字型、圖（那時候網址不帶版本號）；換到新版之後就清掉了
  const hit = v && (await c.match(fileUrl(rest, v)) || await c.match(at(rest + '?yc_av=' + v)));
  if (hit) return hit;
  // 載入畫面的 logo、圖示不帶版本號：手機裡有哪一版的都可以
  if (!v) { const any = await savedAsset(c, rest); if (any) return any; }
  try {
    const res = await online(event.request);
    if (res.ok) return res;
    return await savedAsset(c, rest) || res;
  } catch (e) {
    const any = await savedAsset(c, rest); // 連不上：字型用上一版的，總比打不開好
    if (any) return any;
    throw e;
  }
}

async function savedAsset(c, rest) {
  if (!isAsset(rest)) return null; // 程式不能混版本
  const all = await c.keys(at(rest), { ignoreSearch: true });
  const pick = all.find((r) => r.url.includes('yc_av=')) || all[all.length - 1];
  return pick ? c.match(pick) : null;
}

// App 自動更新、第一次打開之後，請這裡把一版整套存好（tool/patch_index.py 的 ycPrepareUpdate、yc-sw）。
// 先回「收到」，存好（或本來就有）回 ok。keep＝現在正在跑的那一版，要留著。
// also：這一頁一開始就下載過的畫圖引擎、備用字型（第一次打開時還沒經過這裡），一起存起來
self.addEventListener('message', (event) => {
  const d = event.data;
  if (!d || d.type !== 'yc-prefetch' || !okV(d.v)) return;
  const port = event.ports && event.ports[0];
  if (port) port.postMessage({ ack: true });
  event.waitUntil((async () => {
    const ok = await store(d.v, okV(d.keep) ? d.keep : null);
    if (port) port.postMessage({ ok });
    for (const u of Array.isArray(d.also) ? d.also : []) {
      try { if (isStatic(new URL(u))) await cacheFirst(new Request(u)); } catch (e) {}
    }
  })());
});

const storing = new Map(); // 正在存的版本 → {keeps, done}
function store(v, keep) {
  let job = storing.get(v);
  if (!job) {
    job = { keeps: new Set() };
    storing.set(v, job);
    job.done = saveRelease(v, job.keeps).catch(() => { opened = null; return false; }).finally(() => storing.delete(v));
  }
  if (keep) job.keeps.add(keep); // 好幾個分頁一起來要同一版：每個分頁正在跑的那一版都要留著
  return job.done;
}

// 啟動檔最後一行的清單：{v: 版本號, t: 部署時間, files: {檔名: 內容的指紋}}
function releaseOf(bootText) {
  try { return JSON.parse(bootText.match(/\n\/\/yc-release (\{.*\})\s*$/)[1]); } catch (e) { return null; }
}

async function savedRelease(c, v) {
  const res = await c.match(fileUrl('flutter_bootstrap.js', v));
  return res ? releaseOf(await res.text()) : null;
}

const shownVersion = async (c) => {
  const res = await savedPage(c);
  return res ? pageVersion(await res.text()) : null;
};

async function saveRelease(v, keeps) {
  let c = await app();
  const bootUrl = fileUrl('flutter_bootstrap.js', v);
  let bootRes = null;
  let list = await savedRelease(c, v);
  // 手機裡已經有這一版、打開的卻是別的：網站可能退回這一版（同一版重新發佈，時間比較新），看一下網站上那一份
  if (!list || await shownVersion(c) !== v) {
    const res = await fetch(bootUrl, { ...LOW, cache: list ? 'reload' : 'default' }).catch(() => null);
    const site = res && res.ok ? releaseOf(await res.clone().text()) : null;
    if (site && site.v === v && (!list || site.t > list.t)) {
      if (list) await c.delete(bootUrl); // 要換成新的那一份：存完之前不算整套都有
      bootRes = res;
      list = site;
    }
    if (!list) return false;
  }
  const got = new Map(); // 下載好、還沒存進去的：再試的時候不用重新下載
  for (const tries of [1, 2, 3]) {
    try {
      if (tries === 3) {
        // 要清掉正在用的那一版了：先把還缺的整份下載好、核對過（放在記憶體），清完才發現網站拿不到，手機裡就一版都不剩
        for (const p of await wantedOf(c, v, list.files, !!bootRes)) {
          const res = got.get(p) || await getFile(c, p, v, list.files[p]);
          got.set(p, new Response(await res.arrayBuffer(), { headers: res.headers }));
        }
      }
      if (tries > 1 && !await inTurn(() => makeRoom(c, v, list.t, tries === 2 ? keeps : null))) return false;
      const added = await saveFiles(c, v, list.files, !!bootRes, got);
      if (bootRes) await put(c, bootUrl, bootRes.clone(), await bootRes.clone().text()); // 最後才存啟動檔：有它＝整套都有
      await inTurn(() => switchTo(c, v, list.t, added || !!bootRes, keeps));
      return true;
    } catch (e) {
      if (!e.full) throw e;
      await caches.delete(PHOTOS).catch(() => {}); // 看過的照片先讓出來，再看到再下載就好
      opened = null; // 也可能只是拿在手上的那一份失效了：重開一份再試
      c = await app();
    }
  }
  return false;
}

// 這一版還缺哪些檔案
async function missingOf(c, v, files) {
  const have = new Set((await c.keys()).map((r) => r.url));
  return Object.keys(files).filter((p) => !have.has(fileUrl(p, v)));
}

// 還要存哪些。check＝清單是這次才拿到的：之前存到一半的，內容也要對得上清單
async function wantedOf(c, v, files, check) {
  const missing = await missingOf(c, v, files);
  for (const p of check ? Object.keys(files) : []) {
    if (!missing.includes(p) && !await sameContent(await c.match(fileUrl(p, v)), files[p])) missing.push(p);
  }
  return missing;
}

// 把還缺的檔案存好，回有沒有動到
async function saveFiles(c, v, files, check, got) {
  const missing = await wantedOf(c, v, files, check);
  if (!missing.length) return false;
  const runs = await Promise.allSettled([1, 2, 3, 4, 5, 6].map(async () => {
    try {
      while (missing.length) {
        const p = missing.shift();
        if (!got.has(p)) got.set(p, await getFile(c, p, v, files[p]));
        await put(c, fileUrl(p, v), got.get(p).clone());
        got.delete(p);
      }
    } catch (e) {
      missing.length = 0; // 有一個沒成就先停；存好的留著，下次接著存
      throw e;
    }
  }));
  const bad = runs.map((r) => r.reason).filter(Boolean);
  if (bad.length) throw bad.find((e) => !e.full) || bad[0]; // 連線也斷了就不清，等下次
  return true;
}

// 換過去、清理一次只做一版：剛上新版的幾分鐘，兩版可能同時存完（Codex P2）
let turn = Promise.resolve();
const inTurn = (job) => (turn = turn.catch(() => {}).then(job));

// 存不進手機（多半是空間不夠）：先清掉沒有在用的（keeps＝正在跑的，留著）；再不行就只留新的這一版（keeps 是 null），
// 打開用的網頁也拿掉：最後還是存不下的話，下次打開就上網拿最新的。
// 不能一直停在手機裡那一版：它要是剛好打不開，就再也換不過去了
async function makeRoom(c, v, t, keeps) {
  const shown = await shownVersion(c);
  if (keeps) { await tidy(c, [v, shown], keeps); return true; }
  const cur = shown && shown !== v ? await savedRelease(c, shown) : null;
  if (cur && cur.t > t) return false; // 舊分頁來要它自己那一版：不能為了它清掉新的
  await c.delete(PAGE);
  await tidy(c, [v]);
  return true;
}

// 只留這幾版、分頁正在跑的（keeps：清到一半才來說的也算，所以每刪一個都重新看），和另一個還在存的；
// 同一個網域的另一份 App（公版、示範版）不動。
// 從最後存的開始刪，啟動檔最先不見：清到一半被中斷，剩下的也不會被當成一整套
async function tidy(c, versions, keeps) {
  for (const req of (await c.keys()).reverse()) {
    const u = new URL(req.url), rv = u.searchParams.get('v') || u.searchParams.get('yc_av');
    if (!rv || versions.includes(rv) || (keeps && keeps.has(rv)) || storing.has(rv) || ownPath(u) === null) continue;
    await c.delete(req);
  }
}

// 打開 App 就打開這一版（正在跑舊版的另一個分頁來問的時候，不會把新版換回舊版）
async function switchTo(c, v, t, changed, keeps) {
  const was = await shownVersion(c);
  const cur = was && was !== v ? await savedRelease(c, was) : null;
  const shown = cur && cur.t > t ? was : v;
  if (shown !== was || !await c.match(PAGE)) {
    const res = await c.match(fileUrl('index.html', shown));
    await put(c, PAGE, res.clone(), await res.text());
  }
  // 剛換下來的那一版也留著：另一個分頁可能正在跑它，還沒來得及說（GPT 複驗 SP30）
  if (changed) await tidy(c, [v, shown, was], keeps);
}

async function getFile(c, path, v, hash) {
  // 上一版的同一個檔案，內容沒變就直接用
  for (const old of await c.matchAll(at(path), { ignoreSearch: true })) {
    if (await sameContent(old, hash)) return old;
  }
  // 內容要對得上清單才存：剛好碰到上版、拿到別版的檔案，就算這次沒存成
  for (const cache of ['default', 'reload']) {
    const res = await fetch(fileUrl(path, v), { cache, ...LOW });
    if (res.ok && await sameContent(res, hash)) return res;
  }
  throw new Error('yc-release ' + path);
}

async function sameContent(res, hash) {
  const d = new Uint8Array(await crypto.subtle.digest('SHA-256', await res.clone().arrayBuffer()));
  return Array.from(d.slice(0, 8), (b) => b.toString(16).padStart(2, '0')).join('') === hash;
}

async function cacheFirst(req) {
  const c = await caches.open(STATIC);
  const hit = await c.match(req);
  if (hit) return hit;
  const res = await online(req);
  if (res.ok || res.type === 'opaque') { try { await c.put(req, res.clone()); } catch (e) {} }
  return res;
}

// 進貨、交接、班表的照片（老闆 2027-01-02：兩家店的免費流量六成是重複下載照片）：看過的存在手機裡，再看不用下載。
// 每次打開，網址帶的通行碼（token）都不一樣，瀏覽器會當成另一張，所以只看檔案位置；檔名不會重複用，內容不會換。
// 看不看得到照舊由資料庫決定：沒有權限就拿不到網址，不會問到這裡。登出會整個清掉（lib/services/photo_cache.dart）
const PHOTO_MAX = 300; // 一張約 0.8 MB
const PHOTO_DAYS = 62; // 網站上的照片也只留 2 個月
// 驗收版：照片放在這個預覽自己的資料夾，其他跟要上線的一模一樣
const isPhoto = (url) => url.pathname.includes('/qa/storage/v1/object/sign/receipts/');
const qaCount = async (res) => { const n = (await res.clone().arrayBuffer()).byteLength; for (const w of await self.clients.matchAll({ type: 'window' })) w.postMessage({ type: 'yc-qa', n, ok: res.ok }); return res; };
const fresh = (res) => Date.now() - res.headers.get('x-yc-at') < PHOTO_DAYS * 864e5;
const loading = new Map(); // 正在下載、正在存的：小圖還沒出來就點開大圖，等同一份

async function photo(event, url, opening) {
  const key = url.origin + url.pathname;
  const c = await opening;
  const saved = await c.match(key);
  if (saved && fresh(saved)) return saved;
  let job = loading.get(key);
  if (!job) {
    job = fully(event.request).then(qaCount);
    loading.set(key, job);
    const done = () => loading.delete(key);
    event.waitUntil(job.then((res) => res.ok && keepPhoto(c, key, res.clone())).then(done, done));
  }
  return (await job).clone();
}

async function keepPhoto(c, key, res) {
  try {
    await c.put(key, new Response(await res.arrayBuffer(), { headers: { 'content-type': res.headers.get('content-type') || 'image/jpeg', 'x-yc-at': String(Date.now()) } }));
    await tidyPhotos(c);
  } catch (e) { await caches.delete(PHOTOS).catch(() => {}); } // 手機空間不夠：整批清掉，後來看的接著存
}

// 先存的在前面：從最舊的開始清，清到張數、天數都沒有超過
async function tidyPhotos(c) {
  const keys = await c.keys();
  for (let i = 0; i < keys.length; i++) {
    const old = keys.length - i <= PHOTO_MAX && await c.match(keys[i]);
    if (old && fresh(old)) break;
    await c.delete(keys[i]);
  }
}

async function networkFirst(req) {
  const c = await app();
  const saved = await c.match(req);
  const net = online(req).then(async (res) => {
    if (res.ok) { try { await c.put(req, res.clone()); } catch (e) {} }
    return res;
  });
  if (!saved) return net;
  // 有存過：網路 4 秒內回來就用新的，否則先用存的
  try {
    return (await Promise.race([net, wait(4000)])) || saved;
  } catch (e) { return saved; }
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
