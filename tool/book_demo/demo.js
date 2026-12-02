// 掌櫃示範版的訂位頁（公版試用報告 2026-12-02：示範版「打開看看」要開得出訂位頁）。不連資料庫：
//   * 店家的訂位設定、訂位頁資料：示範版 App 寫在這個瀏覽器（localStorage，跟 App 同一個網站）
//   * 客人送出的訂位：只留在這個瀏覽器（最多 50 筆），同一次打開的示範版 App 的訂位清單讀得到；不寄信
// 只有示範版（tool/build_demo.sh）會放這支，接在 common.js、i18n.js 後面，把 YC 的連線換掉。
(function () {
  const KEY = 'flutter.zg_demo_booking'; // App 寫的：{ 代號: { settings, profile } }
  const BOOKED = 'flutter.zg_demo_booked'; // 這裡寫的：送出的訂位
  // App 用 shared_preferences 存：字串外面再包一層 JSON
  const read = (k, d) => {
    try {
      const v = localStorage.getItem(k);
      if (v == null) return d;
      let x = JSON.parse(v);
      if (typeof x === 'string') x = JSON.parse(x);
      return x == null ? d : x;
    } catch (_) { return d; }
  };
  const write = (k, v) => { try { localStorage.setItem(k, JSON.stringify(JSON.stringify(v))); } catch (_) {} };
  const fail = (m) => { throw new Error(m); };
  const tp = () => new Date(Date.now() + 8 * 3600e3); // 台北時間（用 UTC 的欄位讀）
  const isoDay = (d) => d.toISOString().slice(0, 10);
  const conf = (slug) => read(KEY, {})[slug] || fail('找不到這家店的訂位頁');
  const booked = () => read(BOOKED, []);

  function availability(slug) {
    const c = conf(slug), s = c.settings || {};
    const now = tp(), today = isoDay(now), hm = now.toISOString().slice(11, 16);
    // 只算這一次示範的訂位（重新整理之前訂的不佔名額；Codex 審查）
    const mine = booked().filter((b) => b.slug === slug && (b.session || null) === (c.session || null) &&
      (b.status === 'confirmed' || b.status === 'arrived'));
    const days = [];
    for (let i = 0; i < (s.days_ahead || 14); i++) {
      const d = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() + i));
      const date = isoDay(d), dow = d.getUTCDay() || 7; // 1＝週一…7＝週日（同資料庫）
      const closed = (s.closed_weekdays || []).includes(dow);
      const wk = (s.weekday_slot_times || {})[String(dow)];
      let slots = ((wk && wk.length) ? wk : (s.slot_times || [])).map((t) => String(t).slice(0, 5));
      if (date === today) {
        const cut = String(s.same_day_cutoff || '24:00').slice(0, 5);
        slots = hm >= cut ? [] : slots.filter((t) => t > hm);
      }
      const day = mine.filter((b) => b.date === date);
      const guests = day.reduce((a, b) => a + b.party, 0);
      days.push({
        date, closed,
        groups_left: s.max_groups_per_day == null ? null : Math.max(0, s.max_groups_per_day - day.length),
        guests_left: s.max_guests_per_day == null ? null : Math.max(0, s.max_guests_per_day - guests),
        large_left: null,
        slots: closed ? [] : slots.map((t) => ({ time: t })),
      });
    }
    return {
      enabled: s.enabled !== false, display_name: s.display_name || '', address: s.address || null, phone: s.phone || null,
      contact_note: s.contact_note || null, contact_note_i18n: s.contact_note_i18n || null,
      max_party: s.max_party || 6, large_party_size: s.large_party_size || 4, days, profile: c.profile || {},
    };
  }

  function view(r) {
    const c = read(KEY, {})[r.slug] || {}, s = c.settings || {};
    const tpNow = tp(), future = r.date > isoDay(tpNow) || (r.date === isoDay(tpNow) && r.time > tpNow.toISOString().slice(11, 16));
    return {
      ...r, display_name: s.display_name || '', address: s.address || null, phone: s.phone || null,
      contact_note: s.contact_note || null, contact_note_i18n: s.contact_note_i18n || null, profile: c.profile || {},
      can_cancel: r.status === 'confirmed' && future, can_change: r.status === 'confirmed' && future,
    };
  }

  function update(token, f) {
    const list = booked(), i = list.findIndex((b) => b.token === token);
    if (i < 0) fail('找不到這筆訂位，請從確認信重新點開');
    f(list[i]);
    write(BOOKED, list);
    return view(list[i]);
  }

  const calls = {
    reservation_availability: (a) => availability(a.p_slug),
    book_reservation: (a) => {
      const info = availability(a.p_slug);
      const session = conf(a.p_slug).session || null; // 哪一次打開的示範版 App 看得到這筆（重新整理就是新的一次）
      const day = info.days.find((d) => d.date === a.p_date);
      if (!day || day.closed || !day.slots.some((x) => x.time === a.p_time)) fail('這個時段不能訂了，請選別的時間');
      if (a.p_party > info.max_party) fail('線上訂位一組最多 ' + info.max_party + ' 位');
      const list = booked();
      const r = {
        token: crypto.randomUUID(), slug: a.p_slug, session, date: a.p_date, time: a.p_time, party: a.p_party,
        name: a.p_name, phone: a.p_phone || null, email: a.p_email || null, note: a.p_note || null, lang: a.p_lang || 'zh',
        ref: a.p_ref || null, at: new Date().toISOString(), status: 'confirmed', party_request_status: null, requested_party: null,
      };
      list.push(r);
      write(BOOKED, list.slice(-50));
      return { token: r.token, display_name: info.display_name, date: r.date, time: r.time, party: r.party, name: r.name };
    },
    reservation_by_token: (a) => {
      const r = booked().find((b) => b.token === a.p_token);
      return r ? view(r) : null;
    },
    cancel_reservation: (a) => update(a.p_token, (r) => {
      if (r.status !== 'confirmed') fail('找不到可以取消的訂位');
      r.status = 'cancelled';
    }),
    request_party_change: (a) => update(a.p_token, (r) => {
      if (a.p_party === r.party) { r.party_request_status = null; r.requested_party = null; return; }
      r.party_request_status = 'pending'; r.requested_party = a.p_party;
    }),
  };

  YC.rpc = async (fn, args) => {
    await new Promise((ok) => setTimeout(ok, 250)); // 像真的連線一樣稍微等一下
    const f = calls[fn];
    if (!f) fail('示範版沒有這個功能');
    return f(args || {});
  };
  YC.mail = async () => false; // 不寄信（下面把「寄送延遲」那句換成示範版的說明）
  YC.captcha = async () => fail('CAPTCHA_REQUIRED');

  // 示範版的說明（照語言）：最上面一條、寄信那一句
  const TXT = {
    zh: { bar: '示範訂位頁・送出不會真的訂位，也不會寄信', mail: '示範版不會寄確認信。這筆訂位只存在這個瀏覽器，回到示範版 App 的「訂位」就看得到。' },
    en: { bar: 'Demo booking page · nothing is actually booked or emailed', mail: 'The demo does not send emails. This booking is only kept in this browser; you can see it under Reservations in the demo app.' },
    ja: { bar: 'デモ予約ページ・実際には予約されず、メールも送信されません', mail: 'デモ版ではメールは送信されません。このご予約はこのブラウザにのみ保存され、デモアプリの「予約」で確認できます。' },
  };
  const tx = () => TXT[YCI.lang] || TXT.zh;
  const t0 = YCI.t.bind(YCI);
  YCI.t = (k, ...a) => (k === 'mailLate' ? tx().mail : t0(k, ...a));
  const bar = document.createElement('div');
  bar.className = 'demo-bar';
  bar.setAttribute('role', 'note');
  bar.textContent = tx().bar;
  bar.style.cssText = 'margin:0 auto 14px;max-width:560px;padding:8px 14px;border-radius:12px;border:1px solid rgba(211,177,110,.55);' +
    'color:#D3B16E;font-size:13px;line-height:1.5;text-align:center;letter-spacing:.02em;';
  // 放在店名下面（最上面是語言切換）
  const head = document.querySelector('header.brand');
  if (head) head.after(bar); else if (document.querySelector('main')) document.querySelector('main').prepend(bar);
})();
