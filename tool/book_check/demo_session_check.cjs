// 示範訂位頁（tool/book_demo/demo.js）的檢查：之前那次示範（重新整理以前）訂的不佔這一次的名額、
// 送出的訂位帶著這一次的代號（Codex 審查）。不用瀏覽器：node tool/book_check/demo_session_check.cjs
const fs = require('fs');
const vm = require('vm');
let pass = 0, fail = 0;
const check = (name, got, want) => { const y = JSON.stringify(got) === JSON.stringify(want); y ? pass++ : fail++; console.log((y ? 'PASS ' : 'FAIL ') + name + (y ? '' : '  got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want))); };

const store = {};
const localStorage = { getItem: (k) => (k in store ? store[k] : null), setItem: (k, v) => { store[k] = String(v); } };
const enc = (v) => JSON.stringify(JSON.stringify(v)); // App 用 shared_preferences 存：字串外面再包一層 JSON
const dec = (k) => JSON.parse(JSON.parse(store[k]));
const el = () => ({ style: {}, setAttribute() {}, after() {}, prepend() {} });
const ctx = {
  localStorage, console, setTimeout,
  crypto: { randomUUID: () => 'tok-' + Math.random().toString(36).slice(2) },
  document: { createElement: el, querySelector: () => null },
  YC: {}, YCI: { lang: 'zh', t: (k) => k },
};
vm.createContext(ctx);
vm.runInContext(fs.readFileSync(__dirname + '/../book_demo/demo.js', 'utf8'), ctx);

const today = new Date(Date.now() + 8 * 3600e3).toISOString().slice(0, 10); // 台北的今天
const conf = (session) => { store['flutter.zg_demo_booking'] = enc({ demo: { settings: { slot_times: ['23:59'], max_groups_per_day: 1, max_guests_per_day: 4, days_ahead: 2 }, profile: {}, session } }); };
const old = { token: 't-old', slug: 'demo', session: 'S1', date: today, time: '23:59', party: 3, name: '林 小姐', status: 'confirmed' };

(async () => {
  conf('S2');
  store['flutter.zg_demo_booked'] = enc([old]);
  let a = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('之前那次訂的不佔名額（組）', a.days[0].groups_left, 1);
  check('之前那次訂的不佔名額（位）', a.days[0].guests_left, 4);

  conf('S1');
  a = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('同一次訂的照算', [a.days[0].groups_left, a.days[0].guests_left], [0, 1]);

  conf('S2');
  const tomorrow = a.days[1].date;
  const r = await ctx.YC.rpc('book_reservation', { p_slug: 'demo', p_date: tomorrow, p_time: '23:59', p_party: 2, p_name: '王 先生', p_phone: '0912345678', p_email: 'w@example.com', p_lang: 'zh' });
  check('送出成功', typeof r.token, 'string');
  const saved = dec('flutter.zg_demo_booked').find((b) => b.token === r.token);
  check('送出的訂位帶這一次的代號', saved.session, 'S2');
  a = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('這一次訂的佔名額', [a.days[1].groups_left, a.days[1].guests_left], [0, 2]);

  store['flutter.zg_demo_booked'] = enc([{ ...old, session: 'S2', status: 'arrived' }]);
  a = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('已入座的也算', a.days[0].groups_left, 0);

  console.log(`\n${pass} pass / ${fail} fail`);
  process.exit(fail ? 1 : 0);
})();
