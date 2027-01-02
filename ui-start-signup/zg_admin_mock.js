// 只給預覽用：平台後台「店家」「需求單」「掌燈商圈」三頁的假資料（不連任何資料庫）。店名、Email、數字全部是虛構的。
(function () {
  var now = Date.now(), h = 3600e3, d = 24 * h;
  function iso(ms) { return new Date(ms).toISOString(); }
  function store(id, card, name, susp) { return { store_id: id, card_name: card, store_name: name, suspended_until: susp || null }; }
  var A = store('a', '測試店A', '掌燈測試店A'), B = store('b', '木棉小館', '測試店B'), C = store('c', '晚安滷味', '測試店C'), D = store('d', '河岸麵包坊', '測試店D');
  // 自製 256 × 160 灰階冰箱示意圖，僅由待處理檢舉的照片查詢回傳。
  var fridgeJpeg = '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAj/wAALCACgAQABAREA/8QAHAAAAAAJAAAAAAAAAAAAAAAAAAECAwQFBgcI/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQAAPwBgAwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwygDDDDDDDDDMiAAAAAAAAAN2GGGGGGGGGUAYYYYYYYYZkUZ40NDQ0NDQ0NDSF0kG0DDDDDDDDKAMMMMMMMMMyKM8aGhoaGjmwHqjSF0kG0DDDDDDDDKUMMMMMMMMMxiM9DUiLGhoaGhoaGkLpINyGGGGGGGGUAYYYYYYYYZjEZ6GpEWNDQ0NDQ0NIXSQbkMMMMMMMMoAwwwwwwwwzGIzxoaGhoaGhoaGkLpINyGGGGGGGGUAYYYYYYYYZjC9AAAAAAABREg3IYYYYYYYZShhhhhhhhhmHRnjQ0NDQ0NDQ0NIXSQb4MMMMMMMMoAwwwwwwwwzDoz0NSIsaGhoaGhoaQukg3wYYYYYYYZQBhhhhhhhhmHRnoakRY0NDQ0NDQ0hdJBvgwwwwwwwygDDDDDDDDDMOjPQ1IixoaGhoaGhpC6SDfBhhhhhhhlKGGGGGGGGGYJGeNDQ0NGXAAtBpC6SDwwwwwwwwwygDDDDDDDDDMEjPGhoaGhoaGhoaQukg8MMMMMMMMMoAwwwwwwwwzBIzxoaGhoaGhoaGkLpIPDDDDDDDDDKAMMMMMMMMMwSM8aGhoaGhoaGhpC6SDwwwwwwwwwyxAAnAAQQAJxxqM8aGhoaGhoaGhpC6SD6iCABOAAggJwAEEACcABBObAa8AAAAABkAEg9wnAAQQAJwCCABOAAggATgAIIAE4ACCABOAAggATgAIICcABBAAnAAQQAJwAEEACcABBAAnAAQQAJwH//Z';
  var open = [
    { kind: 'post', id: 'p1', store: C, target: { title: '全新二手冰箱便宜賣，加 LINE 私聊', body: '只要 3,000，先匯訂金保留，加 LINE：@xxxx 私聊。', created_at: iso(now - 5 * h), hidden: true, photo_count: 1,
      before: [{ title: '全新二手冰箱便宜賣', body: '只要 3,000，先匯訂金到我的帳戶才保留。', until: iso(now - 3 * h) }] },
      reporters: 3, reasons: { fraud: 2, spam: 1 }, notes: ['要先匯訂金很可疑', '同一則一直重發'], first_at: iso(now - 4 * h), last_at: iso(now - 40 * 60e3) },
    { kind: 'message', id: 'm1', store: D, target: { body: '把外場人員的私人電話給我，我自己問他要不要來支援。', created_at: iso(now - 26 * h), deleted: false },
      reporters: 1, reasons: { privacy: 1 }, notes: [], first_at: iso(now - 20 * h), last_at: iso(now - 20 * h) },
    { kind: 'comment', id: 'k1', store: B, target: { body: '這種價格一定是賠錢在賣吧，大家一起漲到 180 比較好。', post_title: '最近雞蛋又漲了，大家怎麼調價？', created_at: iso(now - 2 * d) },
      reporters: 1, reasons: { other: 1 }, notes: ['在約大家一起漲價'], first_at: iso(now - 30 * h), last_at: iso(now - 30 * h) },
  ];
  var closed = [
    { kind: 'post', id: 'p0', store: A, target: { title: '徵週末吧台支援', body: '週六 18:00–24:00，有吧台經驗佳。', created_at: iso(now - 6 * d) },
      reporters: 1, reasons: { spam: 1 }, notes: [], first_at: iso(now - 5 * d), last_at: iso(now - 5 * d), decision: 'dismiss', decided_at: iso(now - 4 * d) },
  ];
  var log = [{ action: 'dismiss', kind: 'post', note: '正常徵人，不是廣告', at: iso(now - 4 * d), store: A, admin: 'admin@demo.tw' }];
  var stores = [
    Object.assign({}, A, { area: '台北市大同區', status: 'active', joined_at: iso(now - 9 * d), pilot: true, rules_ok: true, posts_30d: 4, open_reports: 0 }),
    Object.assign({}, B, { area: '台北市中山區', status: 'active', joined_at: iso(now - 8 * d), pilot: true, rules_ok: false, posts_30d: 2, open_reports: 1 }),
    Object.assign({}, C, { area: '台北市萬華區', status: 'active', joined_at: iso(now - 7 * d), pilot: true, rules_ok: true, posts_30d: 7, open_reports: 1 }),
    Object.assign({}, D, { area: '台北市大同區', status: 'active', joined_at: iso(now - 3 * d), pilot: true, rules_ok: true, posts_30d: 1, open_reports: 1 }),
  ];

  // ---- 店家頁（platform_admin_overview／ai_usage／sources／store_detail／store_more／activate）----
  // 欄位跟資料庫 0281、0385、0233、0236 回的一樣。每家店用 a（每天平均操作幾次）、quiet（幾天沒動）長出一致的數字。
  var ME = 'admin@demo.tw';
  function day0(ms) { return new Date(ms + 8 * h).toISOString().slice(0, 10); }
  function rnd(seed) { var x = seed; return function () { x = (x * 9301 + 49297) % 233280; return x / 233280; }; }
  // 付到哪天：資料庫存那天台北 24:00（＝隔天 00:00）
  function paidEnd(days) { return new Date(Date.parse(day0(now + (days + 1) * d) + 'T00:00:00+08:00')).toISOString(); }
  function use(o, quiet) {
    var out = {}, i = 0;
    for (var k in o) { out[k] = { n: o[k], last: o[k] ? iso(now - quiet * d - (i++ * 7 + 1) * h) : null }; }
    return out;
  }
  function shop(id, name, kind, org, days, x) {
    var q = x.quiet == null ? 0 : x.quiet;
    return Object.assign({
      id: 's-' + id, name: name, org_id: 'o-' + org, created_at: iso(now - days * d - 3 * h), kind: kind, managed: true,
      status: 'trial', access: 'full', trial_ends_at: iso(now - days * d - 3 * h + 60 * d), paid_until: null, past_due_since: null, delete_after: null,
      org_stores: 1, booking_slug: id, booking_on: true, owners: [org + '@example.com'], members: { owner: 1 },
      last_sign_in: iso(now - q * d - 1 * h), last_activity: x.a ? iso(now - q * d - 40 * 60e3) : null,
      actions_7d: x.a ? Math.max(0, Math.round((7 - q) * x.a)) : 0, usage: use(x.use || {}, q), _a: x.a || 0, _q: q
    }, x.set || {});
  }
  var shops = [
    shop('alley', '小巷麵包坊', 'cafe', 'alley', 2, { a: 0, set: { booking_slug: null, booking_on: false, last_sign_in: iso(now - 2 * d) } }),
    shop('t1', '測試咖啡廳', 'cafe', 'zg-test', 5, { a: 6, quiet: 5, use: { reservations: 3, daily_revenue: 3, purchases: 3, stock_counts: 1, shift_entries: 10, handover_notes: 1 }, set: { org_stores: 2 } }),
    shop('t2', '測試餐廳', 'restaurant', 'zg-test', 5, { a: 6, quiet: 5, use: { reservations: 3, daily_revenue: 3, purchases: 3, stock_counts: 1, shift_entries: 12, handover_notes: 1 }, set: { org_stores: 2 } }),
    shop('river', '河岸咖啡', 'cafe', 'river', 12, { a: 14, use: { reservations: 46, reservations_web: 31, daily_revenue: 12, expenses: 5, purchases: 18, products: 34, stock_counts: 3, shift_people: 4, shift_entries: 58, handover_notes: 9, work_reminders: 4, attendance: 41 }, set: { members: { owner: 1, manager: 1, staff: 1, parttime: 2 } } }),
    shop('braise', '晚安滷味', 'other', 'braise', 29, { a: 5, quiet: 11, use: { daily_revenue: 14, purchases: 9, products: 12, shift_people: 2 }, set: { booking_slug: null, booking_on: false } }),
    shop('north', '北風酒吧', 'bar', 'north', 38, { a: 22, use: { reservations: 173, reservations_web: 121, daily_revenue: 37, expenses: 16, purchases: 64, products: 88, stock_counts: 9, shift_people: 7, shift_entries: 204, handover_notes: 31, work_reminders: 11, attendance: 168, payable_marks: 12, documents: 6, line_groups: 1 }, set: { members: { owner: 1, manager: 1, staff: 2, parttime: 3 } } }),
    shop('kapok', '木棉小館 中山北路旗艦店', 'restaurant', 'kapok', 55, { a: 17, use: { reservations: 212, reservations_web: 150, daily_revenue: 52, expenses: 9, purchases: 71, products: 53, stock_counts: 6, shift_people: 9, shift_entries: 311, handover_notes: 22, attendance: 240, payable_marks: 8 }, set: { members: { owner: 2, manager: 1, staff: 5, parttime: 1 }, owners: ['kapok@example.com', 'kapok.finance@example.com'] } }),
    shop('beef1', '豐年牛肉麵 一店', 'restaurant', 'beef', 74, { a: 19, use: { reservations: 96, reservations_web: 40, daily_revenue: 71, expenses: 22, purchases: 133, products: 61, stock_counts: 14, shift_people: 11, shift_entries: 420, handover_notes: 47, work_reminders: 15, attendance: 512, payable_marks: 26, documents: 11 }, set: { status: 'active', paid_until: paidEnd(26), org_stores: 2, members: { owner: 1, manager: 2, staff: 6, parttime: 4 } } }),
    shop('beef2', '豐年牛肉麵 二店', 'restaurant', 'beef', 40, { a: 9, quiet: 1, use: { daily_revenue: 38, purchases: 60, products: 44, stock_counts: 5, shift_people: 6, shift_entries: 180, attendance: 201 }, set: { status: 'active', paid_until: paidEnd(26), org_stores: 2, booking_on: false, members: { owner: 1, manager: 1, staff: 3 } } }),
    shop('coast', '海線小吃', 'other', 'coast', 63, { a: 3, quiet: 4, use: { pos_orders: 1284, daily_revenue: 41, purchases: 12, products: 20, shift_people: 2 }, set: { access: 'readonly', booking_slug: null, booking_on: false } }),
    shop('sun', '日光早午餐', 'cafe', 'sun', 95, { a: 8, quiet: 1, use: { reservations: 64, reservations_web: 48, daily_revenue: 88, purchases: 77, products: 39, stock_counts: 4, shift_people: 5, shift_entries: 190 }, set: { status: 'past_due', paid_until: paidEnd(-3), past_due_since: paidEnd(-3) } }),
    shop('mine', '我的小店', 'bar', 'mine', 14, { a: 11, use: { reservations: 21, reservations_web: 9, daily_revenue: 13, purchases: 16, products: 27, stock_counts: 2, shift_people: 3, shift_entries: 44, handover_notes: 6 }, set: { owners: [ME] } })
  ];
  function shopOf(id) { return shops.filter(function (s) { return s.id === id; })[0]; }
  function detailOf(s) {
    var r = rnd(s.name.length * 977 + s.id.charCodeAt(2) * 31), age = Math.floor((now - Date.parse(s.created_at)) / d);
    var act = [], days = [], months = [], i, today = day0(now), dom = +today.slice(8);
    for (i = 29; i >= 0; i--) act.push({ day: day0(now - i * d), n: s._a && i <= age && i >= s._q ? Math.round(s._a * (0.35 + r() * 1.3)) : 0 });
    var per = s.usage.daily_revenue ? 6000 + Math.round(r() * 14000) : 0;
    for (i = dom - 1; i >= 0; i--) if (per && i <= age && i >= Math.max(1, s._q) && r() > 0.12) days.push({ day: day0(now - i * d), total: Math.round(per * (0.6 + r() * 0.9) / 10) * 10, guests: 12 + Math.round(r() * 30) });
    var sum = days.reduce(function (a, x) { return a + x.total; }, 0), g = days.reduce(function (a, x) { return a + x.guests; }, 0);
    for (i = 5; i >= 0; i--) {
      var m = new Date(Date.UTC(+today.slice(0, 4), +today.slice(5, 7) - 1 - i, 1)), open = age > dom + (i - 1) * 30 && i > 0;
      months.push({ month: m.toISOString().slice(0, 7), total: i === 0 ? sum : open ? Math.round(per * (20 + r() * 6)) : 0, days: i === 0 ? days.length : open ? 22 + Math.round(r() * 4) : 0, guests: i === 0 ? g : open ? 480 + Math.round(r() * 200) : 0 });
    }
    var n = s.usage.reservations ? s.usage.reservations.n : 0, w = s.usage.reservations_web ? s.usage.reservations_web.n : 0;
    function book(k) { var a = Math.round(n * k); return { groups: a, guests: Math.round(a * 2.6), web: Math.round(w * k), cancelled: Math.round(a * 0.09), no_show: Math.round(a * 0.03), arrived: Math.round(a * 0.7) }; }
    return { store_id: s.id, today: today, activity: act,
      pos: s.usage.pos_orders ? { this_month: { orders: 486, amount: 41230, qr: 122, cancelled: 7 }, last_month: { orders: 798, amount: 68905, qr: 190, cancelled: 11 } } : null,
      bookings: { this_month: book(age > 40 ? 0.35 : 0.8), last_month: book(age > 40 ? 0.42 : 0.2), upcoming: { groups: Math.round(n * 0.05), guests: Math.round(n * 0.13) } },
      revenue: { months: months, days: days } };
  }
  // 每家店的 AI 次數（0385）：照每天操作幾次長出一個數字，分到幾個功能，加起來一定等於合計。沒用過的店資料庫不回
  var AI_MANY = { 's-beef1': 512 }; // 這家快用完，看得到變橘色、寫剩幾次
  function aiSplit(n, keys) {
    var w = { assistant: 0.41, slip: 0.3, doc_ask: 0.12, doc_read: 0.09, shift: 0.05, booking: 0.03 }, out = {}, left = n;
    keys.forEach(function (k) { var v = Math.min(left, Math.floor(n * w[k])); if (v) out[k] = v; left -= v; });
    if (left) out.assistant = (out.assistant || 0) + left;
    return out;
  }
  function aiUsage() {
    var out = {};
    shops.forEach(function (s) {
      var age = (now - Date.parse(s.created_at)) / d, used = AI_MANY[s.id] || (s._q > 7 ? 0 : Math.round(s._a * 4.2)), prev = age > 35 ? Math.round(s._a * 3.1) : 0;
      if (!used && !prev) return;
      var a = aiSplit(used, ['assistant', 'slip', 'doc_ask', 'doc_read', 'shift']), b = aiSplit(prev, ['assistant', 'slip', 'booking']), by = {};
      Object.keys(a).concat(Object.keys(b)).forEach(function (k) { by[k] = [a[k] || 0, b[k] || 0]; });
      out[s.id] = { used: used, prev: prev, help: s._a > 12 ? 12 : 3, help_prev: prev ? 5 : 0, line: s.id === 's-north' ? 40 : 0, line_prev: s.id === 's-north' ? 11 : 0, own: s.id === 's-north' ? 35 : 0, own_prev: 0, last: iso(now - s._q * d - 3 * h), by: by };
    });
    return { limit: 600, stores: out };
  }
  function moreOf(s) {
    var x = detailOf(s), r = rnd(s.name.length * 389 + 7), ms = x.revenue.months;
    var pl = [ms[4], ms[5]].map(function (m, i) {
      var rev = m.total, drink = Math.round(rev * 0.17), food = Math.round(rev * 0.13), misc = Math.round(rev * 0.02), rent = rev ? 42000 : 0, pay = rev ? Math.round(rev * 0.27) : 0, other = rev ? 6800 : 0;
      return { month: m.month, revenue: rev, guests: m.guests, purchases: drink + food + misc, drink: drink, food: food, misc: misc, cost_rate: rev ? (drink + food) / rev : null,
        expenses: other ? { utilities: 4300, marketing: 2500 } : {}, payroll: { status: rev && i === 0 ? 'published' : null, people: rev && i === 0 ? 4 : 0, gross: i === 0 ? pay : 0, cost: i === 0 ? Math.round(pay * 1.14) : 0 },
        personnel: pay, other_fixed: 0, rent: { base: 0, recurring: rent, items: 0, total: rent, by_bar_rate: false }, profit: rev - drink - food - misc - other - rent - pay };
    });
    var on = !!s.usage.daily_revenue;
    return { store_id: s.id, pl: pl,
      weekday: on ? [0, 1, 2, 3, 4, 5, 6].map(function (w) { return { dow: w, revenue: Math.round(7000 + r() * 9000 + (w === 5 || w === 6 ? 7000 : 0)), guests: 14 + Math.round(r() * 22), days: 4 + Math.round(r() * 6) }; }) : [],
      staff: { full: (s.members.staff || 0) + (s.members.manager || 0), part: s.members.parttime || 0, shifts_month: s.usage.shift_entries ? Math.round(s.usage.shift_entries.n * 0.5) : 0, punches_month: s.usage.attendance ? Math.round(s.usage.attendance.n * 0.4) : 0, punch_people: s.usage.attendance ? (s.members.staff || 0) + (s.members.parttime || 0) : 0 },
      ai: { used: (aiUsage().stores[s.id] || { used: 0 }).used, limit: 600, own_ai: s.id === 's-north' } };
  }
  // ---- 需求單（platform_admin_wishes／platform_admin_reply，0159、0267）----
  function ticket(id, shop, author, ago, kind, screen, title, body, status, reply, replyAgo) {
    return { id: id, store_id: 's-' + shop, store_name: (shopOf('s-' + shop) || { name: shop }).name, author_name: author, title: title, body: body, kind: kind, screen: screen, via: 'assistant',
      created_at: iso(now - ago * h), status: status || 'new', reply: reply || null, replied_at: reply ? iso(now - replyAgo * h) : null };
  }
  var tickets = [
    ticket('t1', 'river', '阿哲', 3, 'feature', '訂位', '候位的客人想要先留電話', '週末下午常常客滿，客人在門口等。希望可以先登記電話，有位子了傳簡訊給他。\n\n現在都用紙本記，常常漏掉。'),
    ticket('t2', 'north', '小琪', 74, 'bug', '班表', '班表存成圖片，名字比較長的被切掉', '「存成圖片」傳到群組之後，四個字的名字只看得到三個字。手機是 Android。'),
    ticket('t3', 'kapok', '林店長', 120, 'feature', '進貨與庫存', '盤點可以掃條碼', '酒瓶上都有條碼，盤點的時候掃一下就跳到那一項，比較快。', 'planned', '收到，排進下個月，做好會再通知你。', 96),
    ticket('t4', 'coast', '海哥', 200, 'feature', '營收', '每天收店想看一張今天的總結', '收店的時候想要一張圖，營收、來客、賣最好的，直接傳給家人看。', 'new', '收到了，我們看一下再回你。', 180),
    ticket('t5', 'beef1', '王老闆', 400, 'bug', '總覽', '手機字體放大之後，總覽的數字疊在一起', '我爸的手機字體開很大，營收那一塊的數字疊到旁邊。', 'done', '修好了，App 關掉再打開就看得到。', 350)
  ];
  function replyTicket(p) {
    window.zgAdminCalls.push(p);
    var t = tickets.filter(function (x) { return x.id === p.p_id; })[0];
    if (t.status !== p.p_expected_status || t.replied_at !== p.p_expected_replied_at) return Promise.resolve({ data: null, error: { code: '40001', message: 'WISH_STALE：別人剛回覆過這則許願單，請重新整理' } });
    t.status = p.p_status;
    if (p.p_reply) { t.reply = p.p_reply; t.replied_at = iso(Date.now()); }
    return ok(null);
  }

  // 給自動檢查看：按「開通」「這是我自己的店」、回覆需求單時送了什麼
  window.zgAdminCalls = [];
  var ownOrgs = []; // 標過「這是我自己的店」的老闆帳號（0341）
  function activateShop(p) {
    window.zgAdminCalls.push(p);
    var s = shopOf(p.p_store), until = new Date(Date.parse(p.p_paid_through + 'T00:00:00+08:00') + d).toISOString();
    shops.forEach(function (x) { if (x.org_id === s.org_id) { x.status = 'active'; x.access = 'full'; x.paid_until = until; x.past_due_since = null; } });
    return { status: 'active', access: 'full', paid_until: until, paid_through: p.p_paid_through, org_stores: s.org_stores };
  }

  function ok(v) { return new Promise(function (r) { setTimeout(function () { r({ data: v, error: null }); }, 250); }); }
  function find(id) { return [A, B, C, D].filter(function (s) { return s.store_id === id; })[0]; }
  var rpc = function (name, p) {
    p = p || {};
    switch (name) {
      case 'platform_admin_overview': return ok({ generated_at: iso(Date.now()), price_first: 990, price_extra: 690, stores: JSON.parse(JSON.stringify(shops)) });
      case 'platform_admin_ai_usage': return ok(aiUsage());
      case 'platform_admin_sources': return ok(window.zgSrc || { 's-alley': 'ig', 's-river': 'ig', 's-braise': 'fb', 's-north': 'yt', 's-t1': 'ig' }); // 0392（zgSrc 給自動檢查換）
      case 'platform_admin_store_detail': return ok(detailOf(shopOf(p.p_store)));
      case 'platform_admin_store_more': return ok(moreOf(shopOf(p.p_store)));
      case 'platform_admin_activate': return ok(activateShop(p));
      case 'platform_admin_own_orgs': return ok(ownOrgs.slice());
      case 'platform_admin_set_own': {
        window.zgAdminCalls.push(p);
        var og = shopOf(p.p_store).org_id; ownOrgs = ownOrgs.filter(function (x) { return x !== og; }); if (p.p_own) ownOrgs.push(og);
        return ok(p.p_own);
      }
      case 'platform_admin_wishes': return ok(JSON.parse(JSON.stringify(tickets.filter(function (t) { return !p.p_status || t.status === p.p_status; }))));
      case 'platform_admin_reply': return replyTicket(p);
      case 'community_admin_status': return ok({ enabled: true, rules_version: '2026-12-v2', pilots: stores.filter(function (s) { return s.pilot; }) });
      case 'community_admin_reports': return ok(JSON.parse(JSON.stringify(p.p_status === 'closed' ? closed : open)));
      case 'community_admin_post_photos': {
        var pending = open.find(function (report) {
          return report.kind === 'post' && report.id === p.p_post && !report.target.deleted && !report.target.gone;
        });
        return ok(pending && pending.id === 'p1' ? [fridgeJpeg] : []);
      }
      case 'community_admin_stores': return ok(JSON.parse(JSON.stringify(stores)));
      case 'community_admin_log': return ok(JSON.parse(JSON.stringify(log)));
      case 'community_admin_decide': {
        var i = open.findIndex(function (x) { return x.kind === p.p_kind && x.id === p.p_id; });
        if (i < 0) return ok(null);
        var x = open.splice(i, 1)[0];
        x.decision = p.p_action; x.decided_at = iso(Date.now());
        if (p.p_action === 'remove') x.target.hidden = true; else if (p.p_action === 'restore') x.target.hidden = false;
        closed.unshift(x);
        log.unshift({ action: p.p_action, kind: p.p_kind, note: p.p_note, at: iso(Date.now()), store: x.store, admin: 'admin@demo.tw' });
        stores.forEach(function (s) { if (s.store_id === x.store.store_id) s.open_reports = Math.max(0, s.open_reports - 1); });
        return ok(true);
      }
      case 'community_admin_suspend': {
        var s = find(p.p_store), until = p.p_days > 0 ? iso(Date.now() + p.p_days * d) : null;
        if (s) s.suspended_until = until;
        stores.forEach(function (t) { if (t.store_id === p.p_store) t.suspended_until = until; });
        log.unshift({ action: p.p_days > 0 ? 'suspend' : 'unsuspend', kind: 'store', note: p.p_note || (p.p_days > 0 ? '暫停 ' + p.p_days + ' 天' : null), at: iso(Date.now()), store: s, admin: 'admin@demo.tw' });
        return ok(Object.assign({}, s));
      }
      case 'community_admin_pilot': {
        var member = stores.find(function (t) { return t.store_id === p.p_store; });
        if (!member || member.pilot === !!p.p_on) return ok(!!member && member.pilot);
        member.pilot = !!p.p_on;
        log.unshift({
          action: member.pilot ? 'pilot' : 'unpilot', kind: 'store',
          note: p.p_note || null, at: iso(Date.now()), admin: 'admin@demo.tw',
          store: store(member.store_id, member.card_name, member.store_name)
        });
        return ok(member.pilot);
      }
    }
    return ok(null);
  };
  window.supabase = { createClient: function () {
    return { rpc: rpc, auth: {
      getSession: function () { return Promise.resolve({ data: { session: { user: { email: 'admin@demo.tw' } } } }); },
      signInWithPassword: function () { return Promise.resolve({ data: {}, error: window.__signinError || null }); }, // __signinError：檢查用，換成登入失敗
      signOut: function () { return Promise.resolve({}); } } };
  } };
})();
