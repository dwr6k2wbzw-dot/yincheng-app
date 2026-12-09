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
  return { get, fetched };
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
  assert.ok((await env.get(font)).body.startsWith('v1:'), '換版後第一次先用上一版的');
  assert.strictEqual(env.fetched.length, 1, '背景要下載新的');
  env = makeEnv('v2', store, net);
  assert.ok((await env.get(font)).body.startsWith('v2:'));
  assert.strictEqual(env.fetched.length, 0);
  const fontKeys = [...store.keys()].filter((k) => k.includes('NotoSansTC-Medium'));
  assert.deepStrictEqual(fontKeys.length, 1, '同一個檔案只留最新的一份');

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
  console.log('sw_check OK');
})().catch((e) => { console.error(e); process.exit(1); });
