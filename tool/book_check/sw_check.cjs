// 檢查 tool/sw.js（2026-12-09 公版載入很慢）：字型、資產清單手機裡有就直接用；網頁本身手機裡有就直接打開；
// 換版後先用上一版存的資產、背景下載新的；按更新（網址帶 u=）才先上網；條款頁不會蓋掉 App 的網頁。
// 跑法：node tool/book_check/sw_check.cjs
const fs = require('fs');
const vm = require('vm');
const path = require('path');
const assert = require('assert');

const SRC = fs.readFileSync(path.join(__dirname, '..', 'sw.js'), 'utf8');
const SCOPE = 'https://x.github.io/yincheng-app/saas/';

class Res {
  constructor(body, ok = true) { this.body = body; this.ok = ok; this.type = 'basic'; }
  clone() { return new Res(this.body, this.ok); }
  async text() { return this.body; }
}

function makeEnv(version, store, net) {
  const listeners = {};
  const cache = {
    async match(k) { const r = store.get(typeof k === 'string' ? k : k.url); return r ? r.clone() : undefined; },
    async put(k, r) { store.set(typeof k === 'string' ? k : k.url, r.clone()); },
    async keys() { return [...store.keys()].map((url) => ({ url })); },
    async delete(k) { store.delete(typeof k === 'string' ? k : k.url); },
  };
  const fetched = [];
  const self = {
    location: new URL(SCOPE + 'sw.js'),
    registration: { scope: SCOPE },
    addEventListener: (n, f) => { listeners[n] = f; },
    skipWaiting() {},
    clients: { claim: async () => {}, get: async () => null },
  };
  const ctx = {
    self, URL, Promise, setTimeout,
    caches: { open: async () => cache, keys: async () => [], delete: async () => {} },
    fetch: async (req) => {
      const u = typeof req === 'string' ? req : req.url;
      fetched.push(u);
      if (net.down) throw new Error('offline');
      return new Res(net.body(u));
    },
  };
  vm.runInNewContext(SRC.replace(/__V__/g, version), ctx);
  async function get(url, mode = 'no-cors') {
    let responded = null;
    const waits = [];
    listeners.fetch({
      request: { method: 'GET', url, mode },
      clientId: 'c1',
      respondWith: (p) => { responded = p; },
      waitUntil: (p) => waits.push(p),
    });
    if (!responded) return null; // 沒經過 SW
    const res = await responded;
    await Promise.all(waits);
    return res;
  }
  // App 重新載入前請 SW 把新版存好（2026-12-16）：回傳 SW 回的每一則訊息
  async function prefetch(v, keep) {
    const got = [];
    const waits = [];
    listeners.message({
      data: { type: 'yc-prefetch', v, keep },
      ports: [{ postMessage: (m) => got.push(m) }],
      waitUntil: (p) => waits.push(p),
    });
    await Promise.all(waits);
    return got;
  }
  return { get, fetched, prefetch };
}

(async () => {
  const store = new Map();
  const net = { down: false, body: (u) => 'v1:' + new URL(u).pathname };
  const font = SCOPE + 'assets/assets/fonts/NotoSansTC-Medium.ttf';

  // 第一次：沒存過，上網拿、存起來
  let env = makeEnv('v1', store, net);
  assert.strictEqual((await env.get(font)).body, 'v1:/yincheng-app/saas/assets/assets/fonts/NotoSansTC-Medium.ttf');
  // 第二次：直接用存的，不上網
  env = makeEnv('v1', store, net);
  net.down = true;
  assert.ok((await env.get(font)).body.startsWith('v1:'));
  assert.strictEqual(env.fetched.length, 0, '有存過的字型不該再上網');

  // 換版：先用上一版存的，背景下載新的；之後只留新的
  net.down = false;
  net.body = (u) => 'v2:' + new URL(u).pathname;
  env = makeEnv('v2', store, net);
  assert.ok((await env.get(font)).body.startsWith('v2:'), '換版後字型先拿新的（每一版的字型不一樣，舊的配新程式會少圖示、少字）');
  env = makeEnv('v2', store, net);
  assert.ok((await env.get(font)).body.startsWith('v2:'));
  assert.strictEqual(env.fetched.length, 0);
  const fontKeys = [...store.keys()].filter((k) => k.includes('NotoSansTC-Medium'));
  assert.deepStrictEqual(fontKeys.length, 1, '同一個檔案只留最新的一份');
  // 換版又連不上：字型照樣用上一版的（打得開比較重要）
  net.body = (u) => 'v3:' + new URL(u).pathname;
  net.down = true;
  env = makeEnv('v3', store, net);
  assert.ok((await env.get(font)).body.startsWith('v2:'), '連不上時用上一版的字型');
  net.down = false;
  // 圖示字型（每版只留用到的圖示）也一樣
  const icons = SCOPE + 'assets/fonts/MaterialIcons-Regular.otf';
  env = makeEnv('v3', store, net);
  await env.get(icons);
  net.body = (u) => 'v4:' + new URL(u).pathname;
  env = makeEnv('v4', store, net);
  assert.ok((await env.get(icons)).body.startsWith('v4:'), '換版後圖示字型拿新的');
  // 先用上一版程式打開的畫面：字型也給上一版的（跟程式成對；Codex P2）
  {
    const st = new Map();
    const n2 = { down: false, body: (u) => {
      const v = new URL(u).searchParams.get('v');
      if (u.includes('flutter_bootstrap.js')) return `{"mainJsPath":"main.dart.js?v=${v}"}`;
      if (u.includes('main.dart.js')) return 'main-' + v;
      return 'font-new';
    } };
    let e = makeEnv('aaaaaaaa', st, n2);
    await e.get(SCOPE + 'flutter_bootstrap.js?v=aaaaaaaa');
    await e.get(SCOPE + 'main.dart.js?v=aaaaaaaa');
    n2.body = ((b) => (u) => (u.includes('.otf') ? 'font-old' : b(u)))(n2.body);
    await e.get(icons);
    n2.body = ((b) => (u) => (u.includes('.otf') ? 'font-new' : b(u)))(n2.body);
    e = makeEnv('bbbbbbbb', st, n2);
    const boot = await e.get(SCOPE + 'flutter_bootstrap.js?v=bbbbbbbb');
    assert.ok(boot.body.includes('aaaaaaaa'), '先用上一版的程式打開');
    assert.strictEqual((await e.get(icons)).body, 'font-old', '跑上一版程式的畫面拿上一版的圖示字型');
  }
  // 圖片這種不會每版變的：照舊先用上一版的、背景下載
  const img = SCOPE + 'assets/assets/brand/zhangdeng.png';
  env = makeEnv('v4', store, net);
  await env.get(img);
  net.body = (u) => 'v5:' + new URL(u).pathname;
  env = makeEnv('v5', store, net);
  assert.ok((await env.get(img)).body.startsWith('v4:'), '圖片換版後先用上一版的');

  // 網頁本身：有存過就直接打開、背景更新；帶 u= 的重新載入先上網
  net.body = () => 'page-v2';
  env = makeEnv('v2', store, net);
  assert.strictEqual((await env.get(SCOPE + '?auto=1', 'navigate')).body, 'page-v2', '沒存過的時候上網拿');
  net.body = () => 'page-v3';
  env = makeEnv('v2', store, net);
  assert.strictEqual((await env.get(SCOPE, 'navigate')).body, 'page-v2', '有存過先打開存的');
  env = makeEnv('v2', store, net);
  assert.strictEqual((await env.get(SCOPE, 'navigate')).body, 'page-v3', '背景已經換成新的');
  net.body = () => 'page-v4';
  env = makeEnv('v2', store, net);
  assert.strictEqual((await env.get(SCOPE + '?u=123', 'navigate')).body, 'page-v4', '按更新重新載入要先上網');

  // 條款頁：照自己的網址存，不會蓋掉 App 的網頁
  net.body = () => 'legal-page';
  env = makeEnv('v2', store, net);
  assert.strictEqual((await env.get(SCOPE + 'legal/terms.html', 'navigate')).body, 'legal-page');
  net.down = true;
  env = makeEnv('v2', store, net);
  assert.strictEqual((await env.get(SCOPE, 'navigate')).body, 'page-v4', 'App 的網頁沒被條款頁蓋掉');

  // 資料庫、version.txt 不經過 SW
  env = makeEnv('v2', store, net);
  assert.strictEqual(await env.get('https://abc.supabase.co/rest/v1/x'), null);
  assert.strictEqual(await env.get(SCOPE + 'version.txt'), null);
  // 打開就換新版（2026-12-16）：重新載入前先把新版的啟動檔＋主程式存好，載回來直接用新版（不再先跑舊的、再換第二次）
  {
    const st = new Map();
    const n2 = { down: false, body: (u) => {
      const v = new URL(u).searchParams.get('v');
      return u.includes('flutter_bootstrap.js') ? `{"mainJsPath":"main.dart.js?v=${v}"}` : 'main-' + v;
    } };
    const boot = (v) => SCOPE + 'flutter_bootstrap.js?v=' + v;
    const main = (v) => SCOPE + 'main.dart.js?v=' + v;
    let e = makeEnv('aaaaaaaa', st, n2);
    await e.get(boot('aaaaaaaa'));
    await e.get(main('aaaaaaaa'));
    // 新版 bbbbbbbb：App 先叫 SW 存好
    e = makeEnv('bbbbbbbb', st, n2);
    assert.strictEqual(JSON.stringify(await e.prefetch('bbbbbbbb', 'aaaaaaaa')), JSON.stringify([{ ack: true }, { ok: true }]));
    assert.ok(st.has(boot('bbbbbbbb')) && st.has(main('bbbbbbbb')), '新版的啟動檔、主程式都要存好');
    assert.ok(st.has(boot('aaaaaaaa')), '正在跑的那一版留著');
    // 載回來：直接用存好的新版，不再先拿舊版、不上網
    n2.down = true;
    e = makeEnv('bbbbbbbb', st, n2);
    assert.strictEqual((await e.get(boot('bbbbbbbb'))).body, '{"mainJsPath":"main.dart.js?v=bbbbbbbb"}');
    assert.strictEqual((await e.get(main('bbbbbbbb'))).body, 'main-bbbbbbbb');
    assert.strictEqual(e.fetched.length, 0);
    // 已經存過：不用再下載，直接回 ok
    e = makeEnv('bbbbbbbb', st, n2);
    assert.strictEqual(JSON.stringify(await e.prefetch('bbbbbbbb', 'aaaaaaaa')), JSON.stringify([{ ack: true }, { ok: true }]));
    assert.strictEqual(e.fetched.length, 0);
    // 下載失敗：回 ok:false（App 照舊重新載入）
    e = makeEnv('bbbbbbbb', st, n2);
    assert.strictEqual(JSON.stringify(await e.prefetch('cccccccc', 'bbbbbbbb')), JSON.stringify([{ ack: true }, { ok: false }]));
    // 版本號不對：不理（App 3 秒沒收到「收到」就不等）
    assert.strictEqual(JSON.stringify(await e.prefetch('../x', '')), JSON.stringify([]));
  }
  console.log('sw_check OK');
})().catch((e) => { console.error(e); process.exit(1); });
