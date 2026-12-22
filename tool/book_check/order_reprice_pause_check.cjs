// 本機執行點餐頁的原始 JS，RPC、計時器和 DOM 都用測試替身。無網路、無真實資料。
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const html = fs.readFileSync(path.join(__dirname, '../order/index.html'), 'utf8');
const script = html.split('<script>')[1].split('</script>')[0]
  .replace('  load();\n})();', '  window.pick = pick; load();\n})();');
const tick = () => new Promise(resolve => setImmediate(resolve));

async function check(removed) {
  const elements = new Map();
  function el(id) {
    if (!elements.has(id)) {
      const classes = new Set();
      elements.set(id, {
        value: '', innerHTML: '', querySelectorAll: () => [], dataset: {},
        classList: { add: c => classes.add(c), remove: c => classes.delete(c), contains: c => classes.has(c) },
      });
    }
    return elements.get(id);
  }
  let menus = 0;
  const sent = [], timers = new Map();
  const env = {
    crypto: require('node:crypto').webcrypto,
    window: { scrollTo() {} }, location: new URL('https://pos.example/?k=test'), URL, URLSearchParams,
    history: { pushState() {} }, document: { getElementById: el, addEventListener() {} },
    setTimeout(fn, ms) { timers.set(fn, ms); return fn; },
    clearTimeout(fn) { timers.delete(fn); },
    async fetch(url, { body }) {
      const rpc = url.split('/').pop();
      const args = JSON.parse(body);
      let result, status = 200;
      if (rpc === 'pos_menu_public') {
        // 第一次正常、改價重抓時剛暫停、輪詢時恢復。
        menus++;
        result = {
          store: '測試', table: null, accepting: menus !== 2, reason: 'paused',
          paused_until: '2030-01-02T09:00:00Z', categories: [], groups: [],
          items: removed && menus > 1 ? [] : [{ id: 'egg', name: '蛋餅', price: menus === 1 ? 60 : 80, groups: [] }],
        };
      } else if (rpc === 'pos_order_place') {
        sent.push(args.p_expected_total);
        if (args.p_expected_total !== 80) {
          status = 400;
          result = { message: 'POS_PRICE：售價改了' };
        } else {
          result = { status: 'pending', view_key: 'fake' };
        }
      } else if (rpc === 'pos_order_view') {
        result = { number: 2, status: 'cancelled', pay_status: 'unpaid', total: 80, items: [] };
      } else {
        throw Error('意外的請求 ' + rpc);
      }
      return { ok: status === 200, status, json: async () => result };
    },
  };
  vm.runInNewContext(script, env);
  await tick();
  env.window.pick('egg');
  el('barGo').onclick();
  el('onote').value = '少油'; el('onote').oninput?.();
  el('send').onclick();
  await tick();
  assert.equal(menus, 2);
  assert.deepEqual(sent, [60]);
  assert.deepEqual([...timers.values()], [30000]);
  assert.equal(el('sheet').classList.contains('open'), !removed);
  if (!removed) assert.match(el('sheetIn').innerHTML, /id="send" disabled/);

  const [refresh] = timers.keys();
  timers.delete(refresh);
  refresh();
  await tick();
  assert.equal(menus, 3);
  assert.equal(timers.size, 0);
  assert.equal(el('sheet').classList.contains('open'), !removed);
  if (removed) return;
  assert.match(el('sheetIn').innerHTML, /id="send">/);
  assert.equal(el('onote').value, '少油');
  el('send').onclick();
  await tick();
  assert.deepEqual(sent, [60, 80]);
}
(async () => {
  await check(false);
  await check(true);
  console.log('NEW-14 改價遇到暫停，保留購物車與購物車清空兩條路皆通過');
})().catch(e => { console.error(e); process.exitCode = 1; });
