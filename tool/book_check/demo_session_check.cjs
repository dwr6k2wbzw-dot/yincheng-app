// 示範訂位頁（tool/book_demo/demo.js）的檢查（Codex 審查）：之前那次示範（重新整理以前）訂的不佔這一次的名額、
// 送出的訂位帶著這一次的代號；送出時照最新資料再檢查名額、特殊日期、暫停、大桌、同一支電話最多 2 筆。
// 不用瀏覽器：node tool/book_check/demo_session_check.cjs
const fs = require('fs');
const vm = require('vm');
let pass = 0, fail = 0;
const check = (name, got, want) => { const y = JSON.stringify(got) === JSON.stringify(want); y ? pass++ : fail++; console.log((y ? 'PASS ' : 'FAIL ') + name + (y ? '' : '  got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want))); };

const store = {};
const localStorage = { getItem: (k) => (k in store ? store[k] : null), setItem: (k, v) => { store[k] = String(v); } };
const enc = (v) => JSON.stringify(JSON.stringify(v)); // App 用 shared_preferences 存：字串外面再包一層 JSON
const dec = (k) => JSON.parse(JSON.parse(store[k]));
const made = [];
const el = () => { const e = { style: {}, dataset: {}, setAttribute() {}, after() {}, prepend() {} }; made.push(e); return e; };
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

  // 送出時再檢查一次名額：兩個分頁都看到還有位子，後送出的那個要被擋（一天 1 組／2 位）
  const book = async (extra = {}) => {
    try {
      return await ctx.YC.rpc('book_reservation', { p_slug: 'demo', p_date: tomorrow, p_time: '23:59', p_party: 2, p_name: '林 小姐',
        p_phone: '0912' + String(Math.floor(Math.random() * 1e6)).padStart(6, '0'), p_email: Math.random() + '@example.com', p_lang: 'zh', ...extra });
    } catch (e) { return { error: e.message }; }
  };
  const setConf = (settings, special = {}) => {
    store['flutter.zg_demo_booking'] = enc({ demo: { settings: { slot_times: ['23:59'], days_ahead: 3, max_party: 8, ...settings }, profile: {}, session: 'S3', special } });
    store['flutter.zg_demo_booked'] = enc([]);
  };
  setConf({ max_groups_per_day: 1, max_guests_per_day: 2 });
  check('第一筆成功', typeof (await book()).token, 'string');
  check('名額滿了，後送出的被擋', (await book()).error, '這天的訂位已滿，請選其他日期或來電');
  setConf({ max_guests_per_day: 3 });
  await book();
  check('只剩 1 位時訂 2 位被擋', (await book()).error, '這天只剩 1 位');

  setConf({}, { [tomorrow]: { closed: true } });
  a = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('特殊日期整天不開放', [a.days[1].closed, a.days[1].slots.length], [true, 0]);
  check('特殊日期不開放：送出被擋', (await book()).error, '這天不開放線上訂位');
  setConf({ max_groups_per_day: 5 }, { [tomorrow]: { closed: false, max_groups: 1 } });
  a = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('特殊日期改名額', [a.days[0].groups_left, a.days[1].groups_left], [5, 1]);

  // App 那邊的訂位（電話訂位）也佔名額
  store['flutter.zg_demo_booking'] = enc({ demo: { settings: { slot_times: ['23:59'], days_ahead: 3, max_party: 8, max_groups_per_day: 1 }, profile: {}, session: 'S3', app: { [tomorrow]: [2] } } });
  store['flutter.zg_demo_booked'] = enc([]);
  a = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('App 的電話訂位佔名額', [a.days[0].groups_left, a.days[1].groups_left], [1, 0]);
  check('App 的電話訂位佔滿了：送出被擋', (await book()).error, '這天的訂位已滿，請選其他日期或來電');

  setConf({ enabled: false });
  check('暫停線上訂位：送出被擋', (await book()).error, '目前暫停線上訂位');

  setConf({ large_party_size: 4, max_large_groups_per_day: 1 });
  await book({ p_party: 4 });
  check('大桌名額滿了', (await book({ p_party: 5 })).error, '4 位以上的訂位已滿');
  check('小桌照樣可以訂', typeof (await book({ p_party: 2 })).token, 'string');

  setConf({});
  const later = (await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' })).days[2].date;
  const same = { p_phone: '0912-345-678', p_email: 'same@example.com' };
  await book(same);
  // 同一天同一個時段只收一筆（ops 0223，掌櫃功能測試第二輪 #5）
  check('同一支電話同一個時段第 2 筆被擋', (await book({ ...same, p_email: 'other@example.com' })).error, '這個時段已經有你的訂位了，不用再訂一次；要改人數請用確認信裡的連結，或直接聯絡店家');
  await book({ ...same, p_email: 'other@example.com', p_date: later });
  check('同一支電話第 3 筆被擋', (await book({ ...same, p_email: 'third@example.com', p_date: later })).error, '這支電話或 Email 已有 2 筆訂位，請先取消一筆或來電');

  // 掌櫃功能測試（ops 0219）：每個時段最多幾組、聯絡資料格式、改人數上限、今天截止、保留分鐘數
  store['flutter.zg_demo_booking'] = enc({ demo: { settings: { slot_times: ['22:00', '23:59'], days_ahead: 3, max_party: 6, max_groups_per_slot: 1, auto_noshow_minutes: 15 }, profile: {}, session: 'S4', app_slots: { [tomorrow]: { '22:00': 1 } } } });
  store['flutter.zg_demo_booked'] = enc([]);
  a = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('App 那邊 22:00 已經 1 組：那個時段滿了', a.days[1].slots.map((x) => x.left), [0, 6]);
  check('時段滿了：送出被擋', (await book({ p_time: '22:00' })).error, '這個時段已經訂滿了，請選別的時段或直接來電');
  const ok1 = await book();
  check('別的時段可以訂', typeof ok1.token, 'string');
  check('同一個時段第 2 組被擋', (await book()).error, '這個時段已經訂滿了，請選別的時段或直接來電');
  check('保留分鐘數給訂位頁', a.hold_minutes, 15);
  store['flutter.zg_demo_booking'] = enc({ demo: { settings: { slot_times: ['23:59'], days_ahead: 3, max_party: 6 }, profile: {}, session: 'S5' } });
  store['flutter.zg_demo_booked'] = enc([]);
  check('電話太短被擋（同正式）', (await book({ p_phone: '123' })).error, '請填寫正確的電話');
  check('電話整串同一個數字被擋（同正式 0255，GPT63-08）', (await book({ p_phone: '0000000000' })).error, '請填寫正確的電話');
  check('電話只有加號被擋（同正式 0258，GPT63B-05）', (await book({ p_phone: '++++++++' })).error, '請填寫正確的電話');
  check('加號只能在最前面（同正式 0258）', (await book({ p_phone: '0912+345678' })).error, '請填寫正確的電話');
  check('Email 格式不對被擋（同正式）', (await book({ p_email: 'a@b' })).error, '請填寫正確的 Email（確認信會寄到這裡）');
  check('英文訂位可以不填電話', typeof (await book({ p_phone: '', p_lang: 'en' })).token, 'string');
  const r6 = await book();
  let er = null;
  try { await ctx.YC.rpc('request_party_change', { p_token: r6.token, p_party: 14 }); } catch (e) { er = e.message; }
  check('改人數超過一組上限被擋', er, '線上一組最多 6 位，更多人數請直接聯絡店家');
  check('改成 5 位可以', (await ctx.YC.rpc('request_party_change', { p_token: r6.token, p_party: 5 })).party_request_status, 'pending');
  // 固定時鐘（ops 0295 起早上 6 點前的截止時間算今晚之後的凌晨，不能再用 00:00 當「一定過了」）
  const at = (hhmm) => { const t = Date.parse(today + 'T' + hhmm + ':00+08:00'); ctx.Date = class extends Date { static now() { return t; } }; };
  at('20:00');
  store['flutter.zg_demo_booking'] = enc({ demo: { settings: { slot_times: ['23:59'], days_ahead: 3, same_day_cutoff: '18:00' }, profile: {}, session: 'S6' } });
  a = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('過了當天截止：今天不列、回截止時間（同正式）', [a.days[0].date === today, a.today_closed_at], [false, '18:00']);
  // ops 0295：截止設 01:00、現在 00:10 → 昨晚還沒到的 00:30 訂得到；白天 15:00 今天也訂得到
  const yday = new Date(Date.parse(today + 'T00:00:00Z') - 864e5).toISOString().slice(0, 10);
  store['flutter.zg_demo_booking'] = enc({ demo: { settings: { slot_times: ['19:00', '00:30'], days_ahead: 3, same_day_cutoff: '01:00' }, profile: {}, session: 'S7' } });
  at('00:10');
  a = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('半夜 00:10、截止 01:00：昨晚還沒到的 00:30 列在最前面', [a.days[0].date, a.days[0].slots.map((x) => x.time)], [yday, ['00:30']]);
  at('15:00');
  a = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('白天 15:00、截止 01:00：今天訂得到', [a.days[0].date, a.today_closed_at], [today, null]);
  delete ctx.Date;
  for (const m of ['時段已經訂滿']) check('有翻譯：' + m, fs.readFileSync(__dirname + '/../book/i18n.js', 'utf8').includes('[/' + m), true);

  // BK-18 / NEW-07：撤回針對同一次申請，原本訂的人數不受新上限影響。
  store['flutter.zg_demo_booking'] = enc({demo:{settings:{max_party:4},session:'S2'}});
  store['flutter.zg_demo_booked'] = enc([{...old,session:'S2',date:tomorrow,party:6,requested_party:4,
    party_request_status:'pending',party_request_count:2}]);
  const back = seq => ctx.YC.rpc('request_party_change',{p_token:old.token,p_party:6,p_withdraw_request:seq});
  check('不能撤回別次申請', await back(1).then(() => false,e => e.message.includes('PARTY_CHANGED')), true);
  const kept = await back(2);
  check('上限降成四位仍可維持原本六位',[kept.party,kept.party_request_status,kept.party_request_count],[6,null,2]);
  check('撤回後不會再送成新申請',await back(2).then(() => false,e => e.message.includes('PARTY_CHANGED')),true);

  // 半夜的時段＝隔天凌晨才到：當天白天照樣可以取消、改人數（GPT CR-BK-36）；過了的那天不行
  // 時鐘固定在下午三點：原本用真的時間，凌晨 1 點到 6 點跑會失敗（2026-12-30）
  at('15:00');
  const bizToday = today, before = yday;
  store['flutter.zg_demo_booked'] = enc([{ ...old, session: 'S2', date: bizToday, time: '01:00' }]);
  const late = await ctx.YC.rpc('reservation_by_token', { p_token: old.token });
  check('半夜的訂位：當天可以取消、改人數', [late.can_cancel, late.can_change], [true, true]);
  // 店家剛改過的，取消要先擋下來（跟正式版一樣；全店實測 2026-12-30 B04：示範版照樣取消，確認的字還是舊的人數）
  check('取消時人數已經被店家改過：先不取消', await ctx.YC.rpc('cancel_reservation', { p_token: old.token, p_expect: { date: bizToday, time: '01:00', party: '9' } })
    .then(() => 'ok', (e) => e.message.slice(0, 19)), 'RESERVATION_CHANGED');
  check('沒有被取消', dec('flutter.zg_demo_booked')[0].status, 'confirmed');
  store['flutter.zg_demo_booked'] = enc([{ ...old, session: 'S2', date: before, time: '01:00' }]);
  const gone = await ctx.YC.rpc('reservation_by_token', { p_token: old.token });
  check('昨天的：不能取消', [gone.can_cancel, gone.can_change], [false, false]);
  check('昨天的：送出也擋', await ctx.YC.rpc('cancel_reservation', { p_token: old.token }).then(() => 'ok', (e) => e.message), '訂位時間已經過了，要取消或更改請直接聯絡店家');
  delete ctx.Date;

  // 每週公休、但這天特別開放：訂得到（GPT CR-BK-38）
  setConf({ closed_weekdays: [1, 2, 3, 4, 5, 6, 7] }, { [tomorrow]: { closed: false } });
  const sp = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('特殊日期開放蓋過每週公休', sp.days.map((d) => [d.date === tomorrow, d.closed]).filter((x) => !x[1]), [[true, false]]);

  // 最上面那一條跟著頁面換語言（第四批驗收 2026-12-03：頁面改回中文了，這一條還是英文）
  const bar = made.find((e) => e.className === 'demo-bar');
  check('示範說明條有 data-i18n（換語言時一起換）', bar && bar.dataset.i18n, 'demoBar');
  ctx.YCI.lang = 'en';
  check('英文頁：示範說明條是英文', ctx.YCI.t('demoBar'), 'Demo booking page · nothing is actually booked or emailed');
  ctx.YCI.lang = 'zh';
  check('換回中文：示範說明條是中文', ctx.YCI.t('demoBar'), '示範訂位頁・送出不會真的訂位，也不會寄信');

  // 錯誤訊息跟正式的一樣，訂位頁才翻譯得到（i18n.js 的 ERR）
  const i18n = fs.readFileSync(__dirname + '/../book/i18n.js', 'utf8');
  for (const m of ['這天的訂位已滿', '這天只剩 (\\d+) 位', '(\\d+) 位以上的訂位已滿', '已有 2 筆訂位', '這個時段已經有你的訂位', '時段不開放', '只能訂 (\\d+) 天內', '一組最多 (\\d+) 位', '這天不開放線上訂位', '暫停線上訂位']) {
    check('有翻譯：' + m, i18n.includes('[/' + m), true);
  }

  // 第 6 批（ops 0365）：只關幾個時段、至少多久前、客人自己改日期時間
  const day3 = a.days[2].date;
  store['flutter.zg_demo_booking'] = enc({ demo: { settings: { slot_times: ['12:00', '20:00', '23:59'], days_ahead: 4, max_party: 6, max_guests_per_day: 4 }, profile: {}, session: 'S6',
    special: { [tomorrow]: { closed: false, closed_slots: ['12:00', '20:00:00'], note: '中午包場' } } } });
  store['flutter.zg_demo_booked'] = enc([]);
  a = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('只關的時段不列，說明看得到，那天不算公休', [a.days[1].slots.map((x) => x.time), a.days[1].note, a.days[1].closed], [['23:59'], '中午包場', false]);
  check('關掉的時段：送出被擋', (await book({ p_time: '20:00' })).error, '這個時段不開放，請選別的時間');
  const mv = await book({ p_party: 3 });
  const view = (t) => ctx.YC.rpc('reservation_by_token', { p_token: t });
  const move = async (t, d, h, e) => { try { return await ctx.YC.rpc('reservation_move', { p_token: t, p_date: d, p_time: h, p_expect: e }); } catch (x) { return { error: x.message }; } };
  let v = await view(mv.token);
  check('可以自己改時間、取消後可以重新訂', [v.can_move, v.can_book], [true, true]);
  const opt = await ctx.YC.rpc('reservation_move_options', { p_token: mv.token });
  check('改時間看到的名額：扣掉自己那組', [opt.days[1].guests_left, opt.party], [4, 3]);
  check('店家剛改過：先給他看新的', (await move(mv.token, day3, '20:00', { date: tomorrow, time: '23:59', party: '2' })).error, 'RESERVATION_CHANGED：這筆訂位剛剛被店家改過');
  v = await move(mv.token, day3, '20:00', { date: tomorrow, time: '23:59', party: '3' });
  check('改好了', [v.date, v.time, v.party], [day3, '20:00', 3]);
  v = await move(mv.token, day3, '20:00', { date: tomorrow, time: '23:59', party: '3' });
  check('按兩次：只算一次', dec('flutter.zg_demo_booked').find((b) => b.token === mv.token).moves, 1);
  await book({ p_party: 2, p_date: tomorrow });
  check('那天剩 2 位：3 位的改不過去', (await move(mv.token, tomorrow, '23:59')).error, '這天只剩 2 位，請調整人數或選別天');
  const list6 = dec('flutter.zg_demo_booked'); list6.find((b) => b.token === mv.token).moves = 5; store['flutter.zg_demo_booked'] = enc(list6);
  check('改過 5 次：請他打電話', [(await view(mv.token)).can_move, (await move(mv.token, day3, '12:00')).error], [false, '已經改過很多次了，請直接聯絡店家']);
  // 至少 48 小時前：太近的不列（半夜跑這支時「今天」是昨天的營業日，所以照時間算）
  store['flutter.zg_demo_booking'] = enc({ demo: { settings: { slot_times: ['23:59'], days_ahead: 4, max_party: 6, web_notice_minutes: 2880 }, profile: {}, session: 'S7' } });
  a = await ctx.YC.rpc('reservation_availability', { p_slug: 'demo' });
  check('至少多久前：太近的不列', [a.notice_minutes, a.days.map((d) => d.slots.length)],
    [2880, a.days.map((d) => (Date.parse(d.date + 'T23:59:00Z') - 2880 * 6e4 > Date.now() + 8 * 3600e3 ? 1 : 0))]);
  console.log(`\n${pass} pass / ${fail} fail`);
  process.exit(fail ? 1 : 0);
})();
