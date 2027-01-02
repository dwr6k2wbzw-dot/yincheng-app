// 檢查 tool/sw.js（把 App 一版一版整套存進手機；老闆 2026-12-28）：
// 第一次打開之後整套存好、第二次不用網路；上新版在背景整套存好才換過去、沒變的檔案不重新下載；
// 存到一半斷線、剛好碰到上版都不會換到不完整的一版；2026-12-28 以前存的（舊版 sw.js）照樣打得開、換得過來；
// 手機空間不夠、退回以前的版本、同時開好幾個分頁、換版時網站回 404，都不會卡在舊的或打不開（GPT 驗收 SP29，2026-12-29）；
// 同一個網域的另一份 App（公版、示範版）、訂位頁、版本檢查、資料庫不動；
// 進貨、交接、班表的照片同一張只下載一次（老闆 2027-01-02）。
// 跑法：node tool/book_check/sw_check.cjs
const fs = require('fs');
const vm = require('vm');
const path = require('path');
const assert = require('assert');
const { createHash, webcrypto } = require('crypto');

const SRC = fs.readFileSync(path.join(__dirname, '..', 'sw.js'), 'utf8');
const ORIGIN = 'https://x.github.io';
const SCOPE = ORIGIN + '/yincheng-app/';
const SAAS = SCOPE + 'saas/';
const sha = (s) => createHash('sha256').update(s).digest('hex').slice(0, 16);

// 一版 App 的檔案（內容），啟動檔最後一行放清單，跟 tool/release.py 一樣
function release(v, t, files) {
  const all = { 'index.html': `<script src="flutter_bootstrap.js?v=${v}"></script>`, ...files };
  const list = { v, t, files: Object.fromEntries(Object.entries(all).map(([f, s]) => [f, sha(s)])) };
  return { ...all, 'flutter_bootstrap.js': `{"mainJsPath":"main.dart.js?v=${v}"}\n//yc-release ${JSON.stringify(list)}\n`, 'version.txt': v + '\n' };
}
const R1 = release('aaaaaaaa', 100, { 'main.dart.js': 'main-1', 'main.dart.js_1.part.js': 'part-1', 'assets/fonts/Icons.otf': 'icons-1', 'assets/logo.png': 'logo', 'manifest.json': '{}' });
const R2 = release('bbbbbbbb', 200, { 'main.dart.js': 'main-2', 'main.dart.js_1.part.js': 'part-2', 'assets/fonts/Icons.otf': 'icons-2', 'assets/logo.png': 'logo', 'manifest.json': '{}' });

const R3 = release('cccccccc', 300, { 'main.dart.js': 'main-3', 'main.dart.js_1.part.js': 'part-3', 'assets/fonts/Icons.otf': 'icons-3', 'assets/logo.png': 'logo', 'manifest.json': '{}' });

// 瀏覽器的 Cache Storage（同一個網域的 service worker 共用）
function makeCaches() {
  const boxes = new Map();
  const key = (k) => (typeof k === 'string' ? k : k.url);
  const bare = (u) => { const x = new URL(u); x.search = ''; return x.href; };
  const box = () => {
    const m = new Map();
    const find = (k, o) => [...m.keys()].filter((u) => (o && o.ignoreSearch ? bare(u) === bare(key(k)) : u === key(k)));
    return {
      m,
      async match(k, o) { const u = find(k, o)[0], r = u && m.get(u).clone(); if (all.read) await all.read(key(k)); return r; },
      async matchAll(k, o) { return find(k, o).map((u) => m.get(u).clone()); },
      async put(k, r) {
        if (all.write) await all.write(key(k));
        if (all.flaky > 0 || (all.deny && all.deny(key(k)))) { all.flaky--; throw new TypeError('Internal error'); }
        const used = [...boxes.values()].reduce((n, b) => n + b.m.size, 0);
        if (!m.has(key(k)) && (m.size >= all.limit || used >= all.total)) throw Object.assign(new Error('Quota exceeded.'), { name: 'QuotaExceededError' });
        const lie = all.lies && all.lies(key(k)); // Safari 空間不夠時，有的會說存好了、其實沒有（'old'＝原本那一份還在）
        if (lie !== 'old') m.delete(key(k));
        if (lie) return;
        m.set(key(k), new Response(await r.arrayBuffer(), { headers: r.headers }));
      },
      async keys(k, o) { return (k ? find(k, o) : [...m.keys()]).map((url) => ({ url })); },
      async delete(k) { return m.delete(key(k)); },
    };
  };
  const all = {
    boxes, era: 0, broken: false, limit: Infinity, total: Infinity, flaky: 0, // limit：App 放得下幾個檔案（total：連照片一起算）；flaky：接下來幾次存不進去
    async open(n) {
      if (all.broken) throw new TypeError('Internal error');
      if (!boxes.has(n)) boxes.set(n, box());
      // 拿到的這一份之後可能失效（Safari 偶爾會給「Internal error」）：era 往上加，以前開的都不能用了
      const born = all.era;
      return new Proxy(boxes.get(n), { get: (b, k) => (typeof b[k] !== 'function' ? b[k] : async (...a) => {
        if (all.broken || born !== all.era) throw new TypeError('Internal error');
        return b[k](...a);
      }) });
    },
    async keys() { return [...boxes.keys()]; },
    async delete(n) { return boxes.delete(n); },
    app() { return boxes.get('yc-app') ? [...boxes.get('yc-app').m.keys()].map((u) => u.replace(SCOPE, '/')) : []; },
  };
  return all;
}

// 開一個 service worker（每次打開 App 都可能是重新啟動的）
function start(caches, net, scope = SCOPE) {
  const on = {}, fetched = [], told = [];
  const page = { url: scope, postMessage: (m) => told.push(m) };
  const self = {
    location: new URL(scope + 'sw.js'), registration: { scope },
    addEventListener: (n, f) => { on[n] = f; }, skipWaiting() {},
    clients: { claim: async () => {}, get: async () => page },
  };
  const fetch = async (req) => {
    const u = typeof req === 'string' ? req : req.url;
    const rest = new URL(u).pathname.replace(new URL(scope).pathname, '') || 'index.html', v = new URL(u).searchParams.get('v');
    fetched.push(rest);
    if (net.hold) await net.hold(rest, v);
    if (net.down || (net.fail && net.fail(rest))) throw new Error('offline');
    const s = ((net.edge && net.edge[v]) || net.site)[rest]; // edge：剛上新版的幾分鐘，網站的快取還拿得到舊版
    if (net.stall === rest) return new Response(new ReadableStream({ start: (k) => k.enqueue(Buffer.from(s.slice(0, 5))) })); // 標頭到了，內容停在一半
    if (net.cut === rest) return new Response(new ReadableStream({ start: (k) => { k.enqueue(Buffer.from(s.slice(0, 5))); k.error(new Error('cut')); } })); // 送到一半斷線
    return s === undefined ? new Response('404', { status: 404 }) : new Response(s);
  };
  vm.runInNewContext(SRC, {
    self, caches, fetch, URL, Response, Promise, Date, Map, Set, Uint8Array, Array, JSON, crypto: webcrypto, console,
    Request: class { constructor(url) { this.url = url; } }, setTimeout: (f) => setImmediate(f), // 不用真的等
  });
  const run = async (name, event) => {
    let answer = null; const waits = [];
    on[name]({ ...event, respondWith: (p) => { answer = p; }, waitUntil: (p) => waits.push(p) });
    const res = answer && await answer;
    for (let i = 0; i < waits.length; i++) await waits[i];
    return res;
  };
  return {
    fetched, told, page,
    async get(rest, mode = 'no-cors') {
      const url = rest.startsWith('https:') ? rest : scope + rest;
      const res = await run('fetch', { request: { method: 'GET', url, mode }, clientId: 'c1' });
      return res ? res.text() : null; // null＝沒經過 service worker
    },
    open(q = '') { page.url = scope + q; return this.get(q, 'navigate'); },
    async ask(v, keep) {
      const got = [];
      await run('message', { data: { type: 'yc-prefetch', v, keep }, ports: [{ postMessage: (m) => got.push(m) }] });
      return got;
    },
    activate: () => run('activate', {}),
  };
}
const same = (a, b, why) => assert.strictEqual(JSON.stringify(a), JSON.stringify(b), why);

(async () => {
  // 1. 第一次打開：畫面出來之後整套存好；第二次打開完全不用網路
  const caches = makeCaches();
  const net = { site: R1 };
  let sw = start(caches, net);
  same(await sw.ask('aaaaaaaa', 'aaaaaaaa'), [{ ack: true }, { ok: true }]);
  net.down = true;
  sw = start(caches, net);
  assert.ok((await sw.open()).includes('v=aaaaaaaa'), '網頁從手機裡打開');
  assert.ok((await sw.get('flutter_bootstrap.js?v=aaaaaaaa')).includes('yc-release'));
  assert.strictEqual(await sw.get('main.dart.js?v=aaaaaaaa'), 'main-1');
  assert.strictEqual(await sw.get('main.dart.js_1.part.js?v=aaaaaaaa'), 'part-1', '其他畫面的程式也存好了');
  assert.strictEqual(await sw.get('assets/fonts/Icons.otf?v=aaaaaaaa'), 'icons-1');
  assert.strictEqual(await sw.get('assets/logo.png'), 'logo', '載入畫面的 logo 不帶版本號也拿得到');
  same(sw.fetched, ['version.txt'], '只在背景問有沒有新版');

  // 2. 上了新版：照樣馬上打開原本那一版，背景整套存好，沒變的檔案（logo）不重新下載；下一次打開就是新版
  net.down = false; net.site = R2;
  sw = start(caches, net);
  assert.ok((await sw.open()).includes('v=aaaaaaaa'), '先打開手機裡那一版，不等網路');
  same(sw.fetched.sort(), ['assets/fonts/Icons.otf', 'flutter_bootstrap.js', 'index.html', 'main.dart.js', 'main.dart.js_1.part.js', 'version.txt'], '只下載有變的');
  assert.strictEqual(await sw.get('main.dart.js?v=aaaaaaaa'), 'main-1', '正在跑的那一版還在');
  assert.strictEqual(await sw.get('assets/fonts/Icons.otf?v=aaaaaaaa'), 'icons-1', '舊程式拿舊字型');
  net.down = true;
  sw = start(caches, net);
  assert.ok((await sw.open()).includes('v=bbbbbbbb'), '下一次打開就是新版');
  assert.strictEqual(await sw.get('assets/fonts/Icons.otf?v=bbbbbbbb'), 'icons-2', '新程式拿新字型');
  assert.strictEqual(await sw.get('main.dart.js_1.part.js?v=bbbbbbbb'), 'part-2');
  // 另一個分頁還在跑舊版、也來要求存它那一版：不會把 App 換回舊版
  await sw.ask('aaaaaaaa', 'aaaaaaaa');
  assert.ok((await sw.open()).includes('v=bbbbbbbb'), '不會換回舊版');

  // 3. App 自動換新版：先請這裡存好，再帶著版本重新載入，全部從手機裡讀
  {
    const c = makeCaches(), n = { site: R1 };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    n.site = R2;
    same(await start(c, n).ask('bbbbbbbb', 'aaaaaaaa'), [{ ack: true }, { ok: true }]);
    n.down = true;
    const s = start(c, n);
    assert.ok((await s.open('?u=' + Date.now() + '.bbbbbbbb')).includes('v=bbbbbbbb'), '重新載入不等網路');
    assert.ok((await s.get('flutter_bootstrap.js?v=bbbbbbbb')).includes('v=bbbbbbbb'));
    same(s.fetched, ['version.txt']);
    // 沒收到「收到」App 就不等；版本號不對的不理
    same(await s.ask('../x', ''), []);
  }

  // 4. 新版沒存成（斷線）就重新載入：先上網拿新的，連不上才用原本的；啟動檔也不拿舊版的
  {
    const c = makeCaches(), n = { site: R1 };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    n.site = R2; n.fail = (f) => f.startsWith('main.dart.js_');
    let s = start(c, n);
    same(await s.ask('bbbbbbbb', 'aaaaaaaa'), [{ ack: true }, { ok: false }]);
    assert.ok((await s.open('?u=' + Date.now() + '.bbbbbbbb')).includes('v=bbbbbbbb'), '上網拿新的網頁');
    assert.ok((await s.get('flutter_bootstrap.js?v=bbbbbbbb')).includes('v=bbbbbbbb'), '換新版時不拿舊版的啟動檔');
    // 平常打開還是完整的那一版；存好的留著，下次只補缺的
    s = start(c, n);
    assert.ok((await s.open()).includes('v=aaaaaaaa'), '沒存完整的不會換過去');
    n.fail = null;
    s = start(c, n);
    await s.open();
    assert.ok(!s.fetched.includes('main.dart.js') && s.fetched.includes('main.dart.js_1.part.js'), '接著存，不從頭來');
    n.down = true;
    assert.ok((await start(c, n).open()).includes('v=bbbbbbbb'));
    assert.ok((await start(c, n).open('?u=' + Date.now() + '.cccccccc')).includes('v=bbbbbbbb'), '連不上就用手機裡的');
  }

  // 5. 存到一半剛好又上了一版（檔案內容跟清單對不起來）：不算，照舊用完整的那一版
  {
    const c = makeCaches(), n = { site: R1 };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    n.site = { ...R2, 'main.dart.js': 'main-3' };
    same(await start(c, n).ask('bbbbbbbb', 'aaaaaaaa'), [{ ack: true }, { ok: false }]);
    assert.ok(!c.app().includes('/main.dart.js?v=bbbbbbbb'), '內容不對的不存');
    n.down = true;
    assert.ok((await start(c, n).open()).includes('v=aaaaaaaa'));
  }

  // 6. 從舊的 sw.js 換過來：手機裡是舊版一對（啟動檔沒有清單）、字型用 yc_av 記；網頁已經在背景換成新的
  {
    const c = makeCaches(), n = { site: R2 };
    const old = await c.open('yc-app');
    await old.put(SCOPE, new Response(R2['index.html']));
    await old.put(SCOPE + 'flutter_bootstrap.js?v=0000aaaa', new Response('{"mainJsPath":"main.dart.js?v=0000aaaa"}'));
    await old.put(SCOPE + 'main.dart.js?v=0000aaaa', new Response('main-0'));
    await old.put(SCOPE + 'assets/fonts/Icons.otf?yc_av=0000aaaa', new Response('icons-0'));
    await c.open('yc-other');
    let s = start(c, n);
    await s.activate();
    same(await c.keys(), ['yc-app'], '不認得的暫存區清掉');
    assert.ok((await s.open()).includes('v=bbbbbbbb'));
    s = start(c, n);
    assert.ok((await s.get('flutter_bootstrap.js?v=bbbbbbbb')).includes('v=bbbbbbbb'), '背景已經整套存好');
    // 還沒存好的時候：先用舊版打開，字型也給舊版的；存好了通知 App 換
    const c2 = makeCaches(), o2 = await c2.open('yc-app');
    for (const [k, v] of [['', R2['index.html']], ['flutter_bootstrap.js?v=0000aaaa', '{}'], ['main.dart.js?v=0000aaaa', 'main-0'], ['assets/fonts/Icons.otf?yc_av=0000aaaa', 'icons-0']]) await o2.put(SCOPE + k, new Response(v));
    s = start(c2, n);
    assert.strictEqual(await s.get('assets/fonts/Icons.otf?v=0000aaaa'), 'icons-0', '跑舊程式的畫面拿舊字型');
    assert.strictEqual(await s.get('assets/fonts/Icons.otf'), 'icons-0', '舊的網頁不帶版本號，也是舊字型');
    assert.strictEqual(await s.get('flutter_bootstrap.js?v=bbbbbbbb'), '{}', '先用舊版打開');
    same(s.told, [{ type: 'yc-stale' }], '新版存好了通知 App');
    assert.strictEqual(await s.get('main.dart.js?v=0000aaaa'), 'main-0');
    assert.strictEqual(await s.get('assets/fonts/Icons.otf'), 'icons-0', '新版存好了，還在跑的舊版照樣拿舊字型');
    // 再上一版：0000aaaa 不是正在跑的了，舊的東西（含 yc_av）清掉
    n.site = release('cccccccc', 300, { 'main.dart.js': 'main-3', 'assets/logo.png': 'logo' });
    await start(c2, n).ask('cccccccc', 'bbbbbbbb');
    assert.ok(!c2.app().some((k) => k.includes('0000aaaa')), '最多留兩版');
  }

  // 7. 同一個網域的另一份 App（公版在兩家店的範圍裡面）：各清各的
  {
    const c = makeCaches(), n = { site: R1 };
    await start(c, n, SAAS).ask('aaaaaaaa', 'aaaaaaaa');
    const before = c.app().filter((k) => k.startsWith('/saas/')).length;
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    for (const [v, site] of [['bbbbbbbb', R2], ['cccccccc', R3]]) { // 剛換下來的還留著，再上一版才清
      n.site = site;
      await start(c, n).ask(v, v);
    }
    assert.strictEqual(c.app().filter((k) => k.startsWith('/saas/')).length, before, '兩家店換版不動公版的');
    assert.ok(!c.app().some((k) => !k.startsWith('/saas/') && k.includes('aaaaaaaa')));
    assert.strictEqual(await start(c, n).get('saas/main.dart.js?v=aaaaaaaa'), null, '公版的檔案不經過兩家店這一份');
  }

  // 8. 程式不能混版本：手機裡沒有那一版的就上網拿，不拿別版的；字型連不上才用別版的
  {
    const c = makeCaches(), n = { site: R1 };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    n.down = true;
    const s = start(c, n);
    await assert.rejects(s.get('main.dart.js_1.part.js?v=bbbbbbbb'), /offline/);
    assert.strictEqual(await s.get('assets/fonts/Icons.otf?v=bbbbbbbb'), 'icons-1');
  }

  // 9. 條款頁照自己的網址存（連不上也看得到），不會蓋掉 App 的網頁；別的東西不經過這裡
  {
    const c = makeCaches(), n = { site: { ...R1, 'legal/terms.html': 'legal' } };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    assert.strictEqual(await start(c, n).get('legal/terms.html', 'navigate'), 'legal');
    n.down = true;
    assert.strictEqual(await start(c, n).get('legal/terms.html', 'navigate'), 'legal');
    assert.ok((await start(c, n).open()).includes('v=aaaaaaaa'));
    for (const u of ['https://abc.supabase.co/rest/v1/x', 'version.txt', 'sw.js', 'book/xcw/', 'preview/ui-x/', 'zg-admin.html']) {
      assert.strictEqual(await start(c, n).get(u), null, u);
    }
  }

  // 10. 剛上新版的幾分鐘，正在跑的舊版和新版會同時在存：先存完的不能把另一版還在存、剛存好的清掉
  for (const last of ['aaaaaaaa', 'bbbbbbbb']) {
    const first = last === 'aaaaaaaa' ? 'bbbbbbbb' : 'aaaaaaaa';
    const c = makeCaches(), n = { site: R2, edge: { aaaaaaaa: R1 } }, s = start(c, n);
    let firstDone = false;
    const until = async (ok) => { while (!ok()) await new Promise(setImmediate); };
    // 兩版都只差最後一個檔案的時候，讓 first 先存完、last 再存完
    n.hold = (rest, v) => rest.startsWith('main.dart.js_') &&
      until(v === last ? () => firstDone : () => c.app().includes('/main.dart.js?v=' + last) && c.app().includes('/index.html?v=' + last));
    const asks = [first, last].map((v) => s.ask(v, 'aaaaaaaa'));
    same(await asks[0], [{ ack: true }, { ok: true }]);
    firstDone = true;
    same(await asks[1], [{ ack: true }, { ok: true }]);
    n.down = true; n.hold = null;
    const off = start(c, n);
    assert.ok((await off.open()).includes('v=bbbbbbbb'));
    for (const [v, files] of [['bbbbbbbb', R2], ['aaaaaaaa', R1]]) {
      for (const f of ['main.dart.js', 'main.dart.js_1.part.js', 'assets/fonts/Icons.otf', 'flutter_bootstrap.js']) {
        assert.strictEqual(await off.get(f + '?v=' + v), files[f], `${last} 最後存完：${v} 的 ${f} 還在`);
      }
    }
  }

  // 11. 同時存完：舊的那一版剛讀到「現在打開的是哪一版」，新版就換好了 → 不能拿過時的結果把 App 換回舊版（Codex P2）
  {
    const c = makeCaches(), n = { site: R2, edge: { aaaaaaaa: R1 } }, s = start(c, n);
    let read = false;
    const until = async (ok) => { while (!ok()) await new Promise(setImmediate); };
    n.hold = (rest, v) => v === 'bbbbbbbb' && rest.startsWith('main.dart.js_') && until(() => read);
    c.read = async (url) => {
      if (url !== SCOPE || read) return;
      read = true; // 舊版讀到了，等新版整套存好（和它後面能做的事都做完）再往下
      await until(() => c.app().includes('/flutter_bootstrap.js?v=bbbbbbbb'));
      for (let i = 0; i < 200; i++) await new Promise(setImmediate);
    };
    same(await Promise.all([s.ask('aaaaaaaa', 'aaaaaaaa'), s.ask('bbbbbbbb', 'aaaaaaaa')]), [[{ ack: true }, { ok: true }], [{ ack: true }, { ok: true }]]);
    c.read = null; n.down = true;
    const off = start(c, n);
    assert.ok((await off.open()).includes('v=bbbbbbbb'), '打開的是新版');
    assert.strictEqual(await off.get('main.dart.js?v=bbbbbbbb'), 'main-2');
    assert.strictEqual(await off.get('main.dart.js?v=aaaaaaaa'), 'main-1');
  }

  // 12. 手機的暫存區出錯：重開一份再讀；真的讀不到就上網拿，不能因為這樣整個 App 打不開
  {
    const wasm = '/flutter-canvaskit/abc/canvaskit.wasm';
    const c = makeCaches(), n = { site: { ...R1, [wasm]: 'wasm' } };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    const s = start(c, n);
    const all = async (why) => {
      assert.ok((await s.open()).includes('v=aaaaaaaa'), why + '：網頁');
      assert.ok((await s.get('flutter_bootstrap.js?v=aaaaaaaa')).includes('yc-release'), why + '：啟動檔');
      assert.strictEqual(await s.get('main.dart.js?v=aaaaaaaa'), 'main-1', why + '：主程式');
      assert.strictEqual(await s.get('assets/fonts/Icons.otf?v=aaaaaaaa'), 'icons-1', why + '：字型');
    };
    await all('平常');
    n.down = true;
    for (const f of ['', 'flutter_bootstrap.js?v=aaaaaaaa', 'main.dart.js?v=aaaaaaaa', 'assets/fonts/Icons.otf?v=aaaaaaaa']) {
      c.era++; // 拿在手上的那一份失效了，又沒有網路
      assert.ok(await s.get(f, f ? 'no-cors' : 'navigate'), '重開一份就讀得到 ' + f);
    }
    n.down = false; c.broken = true;
    await all('暫存區整個壞掉、有網路');
    assert.strictEqual(await s.get('https://www.gstatic.com' + wasm), 'wasm', '畫圖引擎');
    same(await s.ask('aaaaaaaa', 'aaaaaaaa'), [{ ack: true }, { ok: false }]);
    c.broken = false; n.site = R2;
    same(await s.ask('bbbbbbbb', 'aaaaaaaa'), [{ ack: true }, { ok: true }], '好了之後照樣存得進新版');
  }

  // 13. 手機空間不夠：上了一版打不開的（bbbbbbbb），修好的那一版（cccccccc）存不下，也要換得過去，不能永遠打不開
  const vOf = (html) => (html.match(/v=(\w+)/) || [])[1];
  const one = Object.keys(R1).length; // 一整套＋打開用的網頁
  const works = async (c, n, v, files, why) => { // 斷網時打得開這一版，每個檔案都是它的
    n.down = true;
    const s = start(c, n);
    assert.strictEqual(vOf(await s.open()), v, why);
    for (const f of Object.keys(files).filter((x) => !['index.html', 'version.txt'].includes(x))) {
      assert.strictEqual(await s.get(f + '?v=' + v), files[f], why + '：' + f);
    }
    n.down = false;
  };
  const stuck = async (limit) => { // 手機裡有 aaaaaaaa、bbbbbbbb 兩版，打開的是 bbbbbbbb；網站上了 cccccccc
    const c = makeCaches(), n = { site: R1 };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    n.site = R2;
    await start(c, n).ask('bbbbbbbb', 'aaaaaaaa');
    n.site = R3; c.limit = limit === undefined ? c.app().length : limit;
    await start(c, n).open(); // 打不開的那一版：App 沒跑起來，只有 sw.js 在背景問有沒有新版
    return { c, n };
  };
  for (const [why, limit] of [['清掉沒在用的就夠', undefined], ['只放得下一版', one]]) {
    const { c, n } = await stuck(limit);
    n.down = true;
    const s = start(c, n);
    assert.strictEqual(vOf(await s.open()), 'cccccccc', why + '：下一次打開就是修好的那一版');
    for (const f of Object.keys(R3).filter((x) => !['index.html', 'version.txt'].includes(x))) {
      assert.strictEqual(await s.get(f + '?v=cccccccc'), R3[f], why + '：整套都存好了 ' + f);
    }
  }
  for (const limit of [one - 3, 1, 0]) { // 連一版都放不下：每次上網拿最新的，不會停在舊的，也不會混到別版
    const { c, n } = await stuck(limit);
    for (const [v, files] of [['cccccccc', R3], ['dddddddd', release('dddddddd', 400, { 'main.dart.js': 'main-4', 'main.dart.js_1.part.js': 'part-4', 'assets/fonts/Icons.otf': 'icons-4' })]]) {
      n.site = files;
      for (let i = 0; i < 3; i++) {
        const s = start(c, n);
        assert.strictEqual(vOf(await s.open()), v, `放得下 ${limit} 個：第 ${i + 1} 次打開`);
        for (const f of ['flutter_bootstrap.js', 'main.dart.js', 'main.dart.js_1.part.js', 'assets/fonts/Icons.otf']) {
          assert.strictEqual(await s.get(f + '?v=' + v), files[f], `放得下 ${limit} 個：${f}`);
        }
      }
    }
    c.limit = Infinity; // 清出空間之後，照樣存得進整套
    await start(c, n).open();
    n.down = true;
    assert.strictEqual(vOf(await start(c, n).open()), 'dddddddd');
  }
  { // 只是偶爾存不進去一次：重開一份就好，正在跑的那一版要留著
    const c = makeCaches(), n = { site: R1 };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    n.site = R2; c.flaky = 1;
    same(await start(c, n).ask('bbbbbbbb', 'aaaaaaaa'), [{ ack: true }, { ok: true }]);
    n.down = true;
    assert.strictEqual(await start(c, n).get('main.dart.js_1.part.js?v=aaaaaaaa'), 'part-1');
  }
  { // 空間不夠重試的時候，用剛才下載好的，不重新下載（空間滿的手機通常也沒有瀏覽器自己的暫存）
    const c = makeCaches(), n = { site: R1 };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    n.site = R2; c.limit = one;
    const s = start(c, n);
    same(await s.ask('bbbbbbbb', 'aaaaaaaa'), [{ ack: true }, { ok: true }]);
    same(s.fetched.filter((f, i) => s.fetched.indexOf(f) !== i), []);
  }
  // Safari 空間不夠：說存好了、其實沒有（程式、啟動檔、打開用的網頁都可能）。不能說整套都有；之後存得進去就補齊
  for (const lie of [true, 'old']) {
    for (const [what, lost] of [['程式', 'main.dart.js_1.part.js?v=bbbbbbbb'], ['啟動檔', 'flutter_bootstrap.js?v=bbbbbbbb'], ['打開用的網頁', '']]) {
      const c = makeCaches(), n = { site: R1 }, why = `${what}${lie === 'old' ? '（原本那一份還在）' : ''}`;
      await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
      n.site = R2; c.lies = (u) => u === SCOPE + lost && lie;
      same(await start(c, n).ask('bbbbbbbb', 'aaaaaaaa'), [{ ack: true }, { ok: false }], why);
      if (lost) assert.ok(!c.app().includes('/flutter_bootstrap.js?v=bbbbbbbb'), why);
      assert.strictEqual(vOf(await start(c, n).open()), 'bbbbbbbb', why + '：上網拿新的，或手機裡整套都有的那一版');
      c.lies = null;
      await start(c, n).open();
      assert.ok(c.app().includes('/'), why + '：打開用的網頁補回來了');
      await works(c, n, 'bbbbbbbb', R2, why);
    }
  }
  { // 空間不夠、連線又斷了：不是存不進去，手機裡那一版照舊留著
    const c = makeCaches(), n = { site: R1 };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    n.site = R2; n.fail = (f) => f !== 'flutter_bootstrap.js'; c.limit = c.app().length;
    same(await start(c, n).ask('bbbbbbbb', 'aaaaaaaa'), [{ ack: true }, { ok: false }]);
    n.down = true;
    assert.strictEqual(vOf(await start(c, n).open()), 'aaaaaaaa');
  }
  for (const [how, stop] of [['網站回 404', (x) => { x.gone = true; }], ['剛好斷線', (x) => { x.fail = (f) => f === 'assets/z.png'; }]]) {
    // 只放得下一版，新版排在後面的一個檔案拿不到（前面幾個先遇到空間不夠，還沒輪到它）：舊的不能先清掉，不然一版都不剩
    const many = (v, t, n) => release(v, t, { 'main.dart.js': 'main-' + n, ...Object.fromEntries(['a', 'b', 'c', 'd', 'e', 'f', 'g', 'z'].map((x) => [`assets/${x}.png`, x + n])) });
    const old = many('aaaaaaaa', 100, 1), neu = many('bbbbbbbb', 200, 2);
    const c = makeCaches(), n = { site: old };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    c.limit = c.app().length;
    n.site = { ...neu };
    stop(n);
    if (n.gone) delete n.site['assets/z.png'];
    same(await start(c, n).ask('bbbbbbbb', 'aaaaaaaa'), [{ ack: true }, { ok: false }]);
    n.down = true;
    let s = start(c, n);
    assert.strictEqual(vOf(await s.open()), 'aaaaaaaa', how + '：斷網照樣打得開原本那一版');
    for (const f of Object.keys(old).filter((x) => !['index.html', 'version.txt'].includes(x))) assert.strictEqual(await s.get(f + '?v=aaaaaaaa'), old[f], how + ' ' + f);
    n.down = false; n.fail = null; n.site = neu; // 網站好了：下次打開在背景存好就換過去
    await start(c, n).open();
    n.down = true;
    s = start(c, n);
    assert.strictEqual(vOf(await s.open()), 'bbbbbbbb', how);
    assert.strictEqual(await s.get('assets/z.png?v=bbbbbbbb'), 'z2', how);
  }
  { // 舊分頁來要它自己那一版：空間不夠就算了，不能為了舊的把新的清掉
    const c = makeCaches(), n = { site: R2 };
    await start(c, n).ask('bbbbbbbb', 'bbbbbbbb');
    n.edge = { aaaaaaaa: R1 }; c.limit = c.app().length;
    same(await start(c, n).ask('aaaaaaaa', 'aaaaaaaa'), [{ ack: true }, { ok: false }]);
    n.down = true;
    const s = start(c, n);
    assert.strictEqual(vOf(await s.open()), 'bbbbbbbb');
    assert.strictEqual(await s.get('main.dart.js_1.part.js?v=bbbbbbbb'), 'part-2');
  }

  { // 清到一半被手機中斷：剩下的不會被當成一整套拿來打開
    const c = makeCaches(), n = { site: R1 };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    n.site = R2; c.limit = one;
    const box = c.boxes.get('yc-app'), del = box.delete;
    let left = 2;
    box.delete = async (k) => { if (left-- <= 0) await new Promise(() => {}); return del(k); };
    start(c, n).ask('bbbbbbbb', 'aaaaaaaa'); // 刪了 2 個之後就停在那裡
    while (left >= 0) await new Promise(setImmediate);
    box.delete = del; n.fail = (f) => f === 'version.txt'; // 背景還沒接著存之前就要用了
    const s = start(c, n);
    assert.strictEqual(vOf(await s.open()), 'bbbbbbbb');
    assert.strictEqual(await s.get('flutter_bootstrap.js?v=bbbbbbbb'), R2['flutter_bootstrap.js'], '不會拿剩一半的 aaaaaaaa 打開');
  }
  // 只放得下一版：從清掉舊的到存好新的，每一步都可能剛好被手機中斷（GPT 複驗 SP30）。手機裡還有一版整套的，斷網就打得開那一版；
  // 兩版都只剩一半的（放不下兩版，避不掉），不能拿缺檔案的來開，有網路就上網拿、並且補齊
  {
    const seen = [];
    for (let k = 0; seen.at(-1) !== '存完'; k++) { // 做了 k 步之後中斷
      const c = makeCaches(), n = { site: R1 }, why = `第 ${k} 步中斷`;
      await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
      n.site = R2; c.limit = one;
      const box = c.boxes.get('yc-app'), { delete: del, put } = box;
      let left = k, clearing = false, stop;
      const stopped = new Promise((r) => { stop = r; });
      const step = (run) => (left-- > 0 ? run() : (stop(), new Promise(() => {})));
      box.delete = (u) => { clearing = clearing || u === SCOPE; return clearing ? step(() => del(u)) : del(u); };
      box.put = (u, r) => (clearing ? step(() => put(u, r)) : put(u, r));
      const done = await Promise.race([start(c, n).ask('bbbbbbbb', 'aaaaaaaa'), stopped]);
      Object.assign(box, { delete: del, put });
      const app = c.app(), files = { aaaaaaaa: R1, bbbbbbbb: R2 };
      const whole = ['bbbbbbbb', 'aaaaaaaa'].find((v) => Object.keys(files[v]).every((f) => f === 'version.txt' || app.includes(`/${f}?v=${v}`)));
      seen.push(done ? '存完' : whole);
      if (whole) await works(c, n, whole, files[whole], why);
      n.down = !whole;
      if (!whole) await assert.rejects(start(c, n).open(), /offline/, why + '：沒有整套的不能硬開');
      n.down = false;
      assert.strictEqual(vOf(await start(c, n).open()), whole || 'bbbbbbbb', why + '，有網路');
      await works(c, n, 'bbbbbbbb', R2, why + '，背景補齊之後');
    }
    for (const x of ['aaaaaaaa', 'bbbbbbbb', undefined]) assert.ok(seen.includes(x), '每一種都要試到：' + seen);
  }
  { // 舊分頁要它自己那一版、背景在存新版，兩邊同時遇到空間不夠：最後打開的是新版，或上網拿新版
    for (const limit of [one, one + 2, one - 3]) {
      const c = makeCaches(), n = { site: R2, edge: { aaaaaaaa: R1 } };
      c.limit = limit;
      const s = start(c, n);
      await Promise.all([s.ask('aaaaaaaa', 'aaaaaaaa'), s.ask('bbbbbbbb', 'aaaaaaaa')]);
      n.edge = null;
      for (let i = 0; i < 2; i++) await start(c, n).open();
      const t = start(c, n);
      assert.strictEqual(vOf(await t.open()), 'bbbbbbbb', `放得下 ${limit} 個`);
      for (const f of ['flutter_bootstrap.js', 'main.dart.js', 'main.dart.js_1.part.js', 'assets/fonts/Icons.otf']) {
        assert.strictEqual(await t.get(f + '?v=bbbbbbbb'), R2[f], `放得下 ${limit} 個：${f}`);
      }
    }
  }

  { // 舊的那一版要清空間、剛讀到「現在打開的是哪一版」，新版就換好了：不能拿過時的結果把新版清掉
    const c = makeCaches(), n = { site: release('99999999', 50, { 'main.dart.js': 'main-0' }) };
    await start(c, n).ask('99999999', '99999999');
    n.site = R2; n.edge = { aaaaaaaa: R1 };
    let reads = 0;
    const until = async (ok) => { while (!ok()) await new Promise(setImmediate); };
    c.deny = (u) => u.includes('v=aaaaaaaa') && reads < 2; // 舊的那一版前兩輪都存不進去
    n.hold = (rest, v) => v === 'bbbbbbbb' && rest.startsWith('main.dart.js_') && until(() => reads === 2);
    c.read = async (url) => {
      if (url !== SCOPE || reads === 2 || ++reads < 2) return;
      await until(() => c.app().includes('/flutter_bootstrap.js?v=bbbbbbbb'));
      for (let i = 0; i < 200; i++) await new Promise(setImmediate);
    };
    const s = start(c, n);
    await Promise.all([s.ask('aaaaaaaa', '99999999'), s.ask('bbbbbbbb', '99999999')]);
    assert.strictEqual(reads, 2);
    n.down = true;
    const off = start(c, n);
    assert.strictEqual(vOf(await off.open()), 'bbbbbbbb');
    assert.strictEqual(await off.get('main.dart.js_1.part.js?v=bbbbbbbb'), 'part-2');
  }

  // 14. 同時開兩個分頁，跑的是不同版，一起來要新版：兩個分頁正在跑的都要留著
  for (const keeps of [['aaaaaaaa', 'bbbbbbbb'], ['bbbbbbbb', 'aaaaaaaa']]) {
    const c = makeCaches(), n = { site: R1 };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    n.site = R2;
    await start(c, n).ask('bbbbbbbb', 'aaaaaaaa');
    n.site = R3;
    const s = start(c, n);
    await Promise.all(keeps.map((k) => s.ask('cccccccc', k)));
    assert.strictEqual(await s.get('main.dart.js_1.part.js?v=aaaaaaaa'), 'part-1', '先後順序 ' + keeps);
    assert.strictEqual(await s.get('main.dart.js_1.part.js?v=bbbbbbbb'), 'part-2', '先後順序 ' + keeps);
    // 程式沒下載成，會自己帶著 dart2jsRetry=1 再試一次：手機裡有的照樣找得到，不能拿到網站上別版的
    assert.strictEqual(await s.get('main.dart.js_1.part.js?dart2jsRetry=1&v=aaaaaaaa'), 'part-1');
  }

  // 14b. 第二個分頁晚一步：新版換好了、正在清舊的，它才來說自己在跑哪一版（GPT 複驗 SP30）
  for (const [first, late] of [['aaaaaaaa', 'bbbbbbbb'], ['bbbbbbbb', 'aaaaaaaa']]) {
    for (let k = 0; k < one; k++) { // 刪到第幾個的時候才來
      const c = makeCaches(), n = { site: R1 };
      await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
      n.site = R2;
      await start(c, n).ask('bbbbbbbb', 'aaaaaaaa');
      n.site = R3;
      const s = start(c, n), box = c.boxes.get('yc-app'), keys = box.keys, del = box.delete;
      let second = null, left = k;
      const come = () => { second = second || s.ask('cccccccc', late); };
      if (!k) box.keys = async (...a) => { const all = await keys(...a); if (c.app().includes('/flutter_bootstrap.js?v=cccccccc')) come(); return all; };
      else box.delete = async (u) => { const ok = await del(u); if (--left === 0) come(); return ok; };
      same(await s.ask('cccccccc', first), [{ ack: true }, { ok: true }]);
      box.keys = keys; box.delete = del;
      if (second) same(await second, [{ ack: true }, { ok: true }]);
      n.down = true;
      const off = start(c, n);
      assert.strictEqual(await off.get('main.dart.js_1.part.js?v=bbbbbbbb'), 'part-2', `${late} 晚來（第 ${k} 個）：剛換下來的那一版還在`);
      if (!k || first === 'aaaaaaaa') assert.strictEqual(await off.get('main.dart.js_1.part.js?v=aaaaaaaa'), 'part-1', `${late} 晚來（第 ${k} 個）`);
      assert.strictEqual(vOf(await off.open()), 'cccccccc');
    }
  }

  // 15. 網站退回以前的版本（同一版整個重新發佈，版本號一樣、時間比較新）：手機裡還留著以前那一份的，也要跟著退
  {
    const again = release('aaaaaaaa', 400, { 'main.dart.js': 'main-1', 'main.dart.js_1.part.js': 'part-1b', 'assets/fonts/Icons.otf': 'icons-1', 'assets/logo.png': 'logo', 'manifest.json': '{}' });
    const c = makeCaches(), n = { site: R1 };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    n.site = R2;
    await start(c, n).ask('bbbbbbbb', 'aaaaaaaa');
    n.site = again; n.edge = { aaaaaaaa: R1 }; // 剛發佈的幾分鐘，網站的快取給的還是以前那一份：什麼都不動
    const before = c.app();
    await start(c, n).open();
    same(c.app(), before);
    assert.strictEqual(vOf(await start(c, n).open()), 'bbbbbbbb');
    n.edge = null; n.fail = (f) => f.startsWith('main.dart.js_'); // 換到一半斷線：照舊用 bbbbbbbb
    await start(c, n).open();
    assert.strictEqual(vOf(await start(c, n).open()), 'bbbbbbbb');
    n.fail = null;
    const s = start(c, n);
    await s.open();
    assert.ok(!s.fetched.includes('main.dart.js') && s.fetched.includes('main.dart.js_1.part.js'), '只下載不一樣的');
    n.down = true;
    const off = start(c, n);
    assert.strictEqual(vOf(await off.open()), 'aaaaaaaa', '跟著退回');
    assert.strictEqual(await off.get('main.dart.js_1.part.js?v=aaaaaaaa'), 'part-1b', '拿的是重新發佈的那一份');
    assert.strictEqual(await off.get('main.dart.js_1.part.js?v=bbbbbbbb'), 'part-2', '還在跑 bbbbbbbb 的分頁照樣拿得到');
    // 還在跑 bbbbbbbb 的分頁又來問：不會換回去
    n.down = false;
    await start(c, n).ask('bbbbbbbb', 'bbbbbbbb');
    assert.strictEqual(vOf(await start(c, n).open()), 'aaaaaaaa');
  }

  // 16. 沒有網路：一個檔案只試一次，不連試三次；已經整套存好的，斷網時照樣說存好了
  {
    const c = makeCaches(), n = { site: R1 };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    n.down = true;
    for (const [f, broken] of [['main.dart.js_1.part.js?v=eeeeeeee', false], ['legal/terms.html', false], ['main.dart.js?v=aaaaaaaa', true], ['legal/terms.html', true]]) {
      c.broken = broken;
      const s = start(c, n);
      await assert.rejects(s.get(f), /offline/);
      same(s.fetched, [f.split('?')[0]], (broken ? '暫存區也壞掉：' : '') + f);
    }
    c.broken = false;
    const box = await c.open('yc-app');
    await box.delete(SCOPE);
    assert.strictEqual(vOf(await start(c, n).open()), 'aaaaaaaa', '打開用的網頁不見了，整套還在：用那一版的');
    same(await start(c, n).ask('aaaaaaaa', 'aaaaaaaa'), [{ ack: true }, { ok: true }]);
    assert.ok(c.app().includes('/'), '順便補回來');
    for (const f of ['', 'flutter_bootstrap.js?v=aaaaaaaa']) await box.delete(SCOPE + f);
    const s = start(c, n);
    await assert.rejects(s.open(), /offline/);
    same(s.fetched, ['index.html']);
  }

  // 17. 換新版的時候網站剛好出錯（404）：先用手機裡的那一版打開，不會看到 404
  {
    const c = makeCaches(), n = { site: R1 };
    await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
    n.site = { 'version.txt': 'bbbbbbbb\n' };
    const q = '?u=' + Date.now() + '.bbbbbbbb';
    assert.strictEqual(vOf(await start(c, n).open(q)), 'aaaaaaaa', '網頁 404');
    n.site = { 'index.html': R2['index.html'] };
    const s = start(c, n);
    assert.strictEqual(vOf(await s.open(q)), 'bbbbbbbb');
    assert.strictEqual(await s.get('flutter_bootstrap.js?v=bbbbbbbb'), R1['flutter_bootstrap.js'], '啟動檔 404');
    n.down = true;
    assert.strictEqual(await s.get('flutter_bootstrap.js?v=bbbbbbbb'), R1['flutter_bootstrap.js'], '拿到網頁之後斷線');
    n.down = false;
    const { 'main.dart.js': _, ...rest } = R2;
    n.site = rest; // 網頁、啟動檔都在，只少了主程式：拿新的啟動檔來開，畫面就出不來
    await s.open(q);
    assert.strictEqual(await s.get('flutter_bootstrap.js?v=bbbbbbbb'), R1['flutter_bootstrap.js'], '主程式 404');
    assert.strictEqual(await s.get('main.dart.js?v=aaaaaaaa'), 'main-1');
    n.site = R2;
    for (const slow of ['main.dart.js', 'flutter_bootstrap.js']) { // 訊號很差、一直沒回來：不能一直等（GPT 複查 SP30-16）
      n.hold = (f) => (f === slow ? new Promise(() => {}) : null);
      assert.strictEqual(await s.get('flutter_bootstrap.js?v=bbbbbbbb'), R1['flutter_bootstrap.js'], slow + ' 一直沒回來');
    }
    n.hold = null;
    n.stall = 'flutter_bootstrap.js';
    assert.strictEqual(await s.get('flutter_bootstrap.js?v=bbbbbbbb'), R1['flutter_bootstrap.js'], '啟動檔停在一半');
    n.stall = 'index.html';
    assert.ok((await s.open('?u=' + Date.now() + '.cccccccc')).includes('v=aaaaaaaa'), '網頁停在一半，先用手機裡的');
    n.stall = null;
    assert.strictEqual(await s.get('flutter_bootstrap.js?v=bbbbbbbb'), R2['flutter_bootstrap.js'], '網站好了就是新的');
  }
  // 18. 進貨、交接、班表的照片：同一張只下載一次（老闆 2027-01-02：兩家店的免費流量六成是重複下載照片）
  {
    const HOST = 'https://abc.supabase.co', DIR = '/storage/v1/object/sign/receipts/s1/slips/';
    const many = (k) => Object.fromEntries(Array.from({ length: k }, (_, i) => [`${DIR}${i}.jpg`, 'photo-' + i]));
    const look = (s, i, token) => s.get(`${HOST}${DIR}${i}.jpg?token=${token}`, 'cors');
    const kept = (c) => (c.boxes.get('yc-photos') ? [...c.boxes.get('yc-photos').m.keys()] : []);
    { // 每次打開，網址的通行碼都不一樣：照樣認得是同一張，關掉 App 再開也是
      const c = makeCaches(), n = { site: { ...R1, ...many(3) } };
      let s = start(c, n);
      for (const t of ['t1', 't2', 't3']) assert.strictEqual(await look(s, 0, t), 'photo-0');
      assert.strictEqual(await look(s, 1, 't1'), 'photo-1', '別張照片不會拿錯');
      same(s.fetched, [`${DIR}0.jpg`, `${DIR}1.jpg`], '一張只下載一次');
      await s.activate();
      n.down = true;
      s = start(c, n);
      assert.strictEqual(await look(s, 0, 't9'), 'photo-0', 'App 換新版之後還在');
      await assert.rejects(look(s, 2, 't1'), /offline/, '沒看過的照舊要上網');
      assert.ok(kept(c).every((u) => !u.includes('token')), '通行碼不留在手機裡');
    }
    { // 小圖還沒出來就點開大圖：等同一份，不會下載兩次
      const s = start(makeCaches(), { site: { ...R1, ...many(1) } });
      same(await Promise.all(['t1', 't2'].map((t) => look(s, 0, t))), ['photo-0', 'photo-0']);
      same(s.fetched, [`${DIR}0.jpg`]);
    }
    { // 拿不到的（過期、刪掉了）、只下載到一半的都不存，也不動到已經存好的；之後拿得到就照樣存
      const c = makeCaches(), n = { site: { ...R1, ...many(3) } };
      const s = start(c, n);
      await look(s, 2, 't1');
      n.site = { ...R1, [`${DIR}1.jpg`]: 'photo-1' }; n.cut = `${DIR}1.jpg`;
      assert.strictEqual(await look(s, 0, 'old'), '404');
      await assert.rejects(look(s, 1, 't1'));
      same(kept(c), [`${HOST}${DIR}2.jpg`]);
      n.cut = null; n.site = { ...R1, ...many(3) };
      for (const i of [0, 1]) assert.strictEqual(await look(s, i, 't2'), 'photo-' + i);
      same(kept(c), [2, 0, 1].map((i) => `${HOST}${DIR}${i}.jpg`));
    }
    { // 只管這一種照片：文件庫的合約、別的資料、別的網站都不經過這裡
      const s = start(makeCaches(), { site: R1 });
      for (const u of ['/storage/v1/object/sign/store-docs/s1/a.jpg?token=t', '/storage/v1/object/public/pos-images/s1/a.jpg', '/rest/v1/purchases?select=*']) {
        assert.strictEqual(await s.get(HOST + u, 'cors'), null, u);
      }
      assert.strictEqual(await s.get('https://x.example.com' + DIR + '0.jpg?token=t', 'cors'), null);
    }
    { // 最多 300 張，先存的先清；伺服器上只留 2 個月，手機裡的也一樣
      const c = makeCaches(), n = { site: { ...R1, ...many(302) } };
      const s = start(c, n);
      for (let i = 0; i < 301; i++) await look(s, i, 't');
      assert.strictEqual(kept(c).length, 300);
      assert.ok(!kept(c).includes(`${HOST}${DIR}0.jpg`) && kept(c).includes(`${HOST}${DIR}1.jpg`), '最早的那一張先清');
      const box = c.boxes.get('yc-photos').m, old = new Response('x', { headers: { 'x-yc-at': String(Date.now() - 63 * 864e5) } });
      for (const i of [1, 2]) box.set(`${HOST}${DIR}${i}.jpg`, old.clone());
      await look(s, 301, 't');
      assert.ok(![1, 2].some((i) => kept(c).includes(`${HOST}${DIR}${i}.jpg`)) && kept(c).includes(`${HOST}${DIR}3.jpg`), '超過 2 個月的清掉');
    }
    { // 下載到一半登出（整個清掉了）：下載完的那張不會又存回去（Codex P1）
      const c = makeCaches(), n = { site: { ...R1, ...many(2) } };
      const s = start(c, n);
      await look(s, 0, 't1');
      let go; n.hold = () => new Promise((ok) => { go = ok; });
      const slow = look(s, 1, 't1');
      while (!go) await new Promise(setImmediate);
      await c.delete('yc-photos');
      go();
      assert.strictEqual(await slow, 'photo-1');
      same(kept(c), []);
    }
    for (const out of [false, true]) { // 下載到一半換了網路（店裡的 Wi-Fi 換成行動網路）：自己再下載一次，照片照樣出來；
      const c = makeCaches(), n = { site: { ...R1, ...many(2) } }; // 中間登出了的，再下載的那一次也不能存回去（GPT 驗收 PH0102-01）
      const s = start(c, n);
      await look(s, 0, 't1');
      let go; n.hold = () => (go ? (n.cut = null) : new Promise((ok) => { go = ok; }));
      const slow = look(s, 1, 't1');
      while (!go) await new Promise(setImmediate);
      if (out) await c.delete('yc-photos');
      n.cut = `${DIR}1.jpg`;
      go();
      assert.strictEqual(await slow, 'photo-1');
      same(kept(c), (out ? [] : [0, 1]).map((i) => `${HOST}${DIR}${i}.jpg`), out ? '登出了還存回去' : '沒有登出的照樣存起來');
    }
    { // 下載好了、還沒存好，這時候又要看同一張：不用再下載一次（GPT 驗收 PH0102-03）
      const c = makeCaches(), s = start(c, { site: { ...R1, ...many(1) } });
      let go; c.write = () => (go ? null : new Promise((ok) => { go = ok; }));
      const first = look(s, 0, 't1');
      while (!go) await new Promise(setImmediate);
      assert.strictEqual(await look(s, 0, 't2'), 'photo-0');
      go();
      assert.strictEqual(await first, 'photo-0');
      same(s.fetched, [`${DIR}0.jpg`]);
      await look(s, 0, 't3');
      same(s.fetched, [`${DIR}0.jpg`], '存好之後從手機裡讀');
    }
    { // 超過 2 個月的：網站上也刪了，不再給看；打開 App 就清掉，不用等存了新的（Codex P2）
      const c = makeCaches(), n = { site: { ...R1, ...many(2) } };
      const s = start(c, n), old = () => new Response('old', { headers: { 'x-yc-at': String(Date.now() - 63 * 864e5) } });
      for (const i of [0, 1]) await look(s, i, 't1');
      c.boxes.get('yc-photos').m.set(`${HOST}${DIR}0.jpg`, old());
      n.site = R1;
      assert.strictEqual(await look(s, 0, 't2'), '404');
      assert.strictEqual(await look(s, 1, 't2'), 'photo-1');
      c.boxes.get('yc-photos').m.set(`${HOST}${DIR}0.jpg`, old());
      await s.open();
      same(kept(c).filter((u) => u.endsWith('/0.jpg')), []);
      assert.strictEqual(await look(s, 1, 't3'), 'photo-1', '還沒過期的留著');
    }
    { // 手機空間不夠：照片照樣看得到，舊的整批清掉、後來看的接著存；要存 App 新版的時候，照片先讓出來
      const c = makeCaches(), n = { site: { ...R1, ...many(5) } };
      await start(c, n).ask('aaaaaaaa', 'aaaaaaaa');
      c.total = one + 2; // 放了一版 App，只剩兩張照片的位置
      let s = start(c, n);
      for (let i = 0; i < 5; i++) assert.strictEqual(await look(s, i, 't'), 'photo-' + i);
      same(kept(c), [3, 4].map((i) => `${HOST}${DIR}${i}.jpg`));
      await works(c, n, 'aaaaaaaa', R1, '照片存不下，App 照樣打得開');
      c.total = one * 2; // 放得下兩版 App，沒有照片的位置
      n.site = R2;
      same(await start(c, n).ask('bbbbbbbb', 'aaaaaaaa'), [{ ack: true }, { ok: true }]);
      same(kept(c), [], '照片先讓出來');
      n.down = true;
      s = start(c, n);
      assert.strictEqual(await s.get('main.dart.js?v=aaaaaaaa'), 'main-1', '正在跑的那一版沒有被清掉');
      assert.strictEqual(vOf(await s.open()), 'bbbbbbbb');
    }
    { // 暫存區整個壞掉（Safari 偶爾會）：直接上網拿
      const c = makeCaches(), n = { site: { ...R1, ...many(1) } };
      c.broken = true;
      assert.strictEqual(await look(start(c, n), 0, 't'), 'photo-0');
    }
  }
  console.log('sw_check OK');
  finished = true;
})().catch((e) => { console.error(e); process.exit(1); });
// 等不到的東西會讓 node 安靜地結束、結束碼是 0：沒跑到最後一行就算沒過
let finished = false;
process.on('exit', () => { if (!finished && !process.exitCode) { console.error('sw_check 沒有跑完'); process.exitCode = 1; } });
