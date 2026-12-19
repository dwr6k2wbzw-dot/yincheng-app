// 只給預覽用：平台後台「掌櫃商圈」頁的假資料（不連任何資料庫）。全部是虛構的測試店。
(function () {
  var now = Date.now(), h = 3600e3, d = 24 * h;
  function iso(ms) { return new Date(ms).toISOString(); }
  function store(id, card, name, susp) { return { store_id: id, card_name: card, store_name: name, suspended_until: susp || null }; }
  var A = store('a', '測試店A', '掌櫃測試店A'), B = store('b', '木棉小館', '測試店B'), C = store('c', '晚安滷味', '測試店C'), D = store('d', '河岸麵包坊', '測試店D');
  // 自製 256 × 160 灰階冰箱示意圖，僅由待處理檢舉的照片查詢回傳。
  var fridgeJpeg = '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAj/wAALCACgAQABAREA/8QAHAAAAAAJAAAAAAAAAAAAAAAAAAECAwQFBgcI/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQAAPwBgAwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwygDDDDDDDDDMiAAAAAAAAAN2GGGGGGGGGUAYYYYYYYYZkUZ40NDQ0NDQ0NDSF0kG0DDDDDDDDKAMMMMMMMMMyKM8aGhoaGjmwHqjSF0kG0DDDDDDDDKUMMMMMMMMMxiM9DUiLGhoaGhoaGkLpINyGGGGGGGGUAYYYYYYYYZjEZ6GpEWNDQ0NDQ0NIXSQbkMMMMMMMMoAwwwwwwwwzGIzxoaGhoaGhoaGkLpINyGGGGGGGGUAYYYYYYYYZjC9AAAAAAABREg3IYYYYYYYZShhhhhhhhhmHRnjQ0NDQ0NDQ0NIXSQb4MMMMMMMMoAwwwwwwwwzDoz0NSIsaGhoaGhoaQukg3wYYYYYYYZQBhhhhhhhhmHRnoakRY0NDQ0NDQ0hdJBvgwwwwwwwygDDDDDDDDDMOjPQ1IixoaGhoaGhpC6SDfBhhhhhhhlKGGGGGGGGGYJGeNDQ0NGXAAtBpC6SDwwwwwwwwwygDDDDDDDDDMEjPGhoaGhoaGhoaQukg8MMMMMMMMMoAwwwwwwwwzBIzxoaGhoaGhoaGkLpIPDDDDDDDDDKAMMMMMMMMMwSM8aGhoaGhoaGhpC6SDwwwwwwwwwyxAAnAAQQAJxxqM8aGhoaGhoaGhpC6SD6iCABOAAggJwAEEACcABBObAa8AAAAABkAEg9wnAAQQAJwCCABOAAggATgAIIAE4ACCABOAAggATgAIICcABBAAnAAQQAJwAEEACcABBAAnAAQQAJwH//Z';
  var open = [
    { kind: 'post', id: 'p1', store: C, target: { title: '全新二手冰箱便宜賣，加 LINE 私聊', body: '只要 3,000，先匯訂金保留，加 LINE：@xxxx 私聊。', created_at: iso(now - 5 * h), hidden: true, photo_count: 1 },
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
  function ok(v) { return new Promise(function (r) { setTimeout(function () { r({ data: v, error: null }); }, 250); }); }
  function find(id) { return [A, B, C, D].filter(function (s) { return s.store_id === id; })[0]; }
  var rpc = function (name, p) {
    p = p || {};
    switch (name) {
      case 'platform_admin_overview': return ok({ stores: [] });
      case 'community_admin_status': return ok({ enabled: true, rules_version: '2026-12-v1', pilots: stores.filter(function (s) { return s.pilot; }) });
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
      signInWithPassword: function () { return Promise.resolve({ data: {}, error: null }); },
      signOut: function () { return Promise.resolve({}); } } };
  } };
})();
