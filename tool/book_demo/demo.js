// 掌櫃示範版的訂位頁（公版試用報告 2026-12-02：示範版「打開看看」要開得出訂位頁）。不連資料庫：
//   * 店家的訂位設定、訂位頁資料：示範版 App 寫在這個瀏覽器（localStorage，跟 App 同一個網站）
//   * 客人送出的訂位：只留在這個瀏覽器（最多 50 筆），同一次打開的示範版 App 的訂位清單讀得到；不寄信
// 只有示範版（tool/build_demo.sh）會放這支，接在 common.js、i18n.js 後面，把 YC 的連線換掉。
(function () {
  const KEY = 'flutter.zg_demo_booking'; // App 寫的：{ 代號: { settings, profile } }
  const BOOKED = 'flutter.zg_demo_booked'; // 這裡寫的：送出的訂位
  const MOVED = 'flutter.zg_demo_booking_moved'; // App 寫的：老闆改過訂位網址 { 舊代號: 新代號 }（ops 0286）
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
  // 營業日的今天（早上 6 點前算昨天）、這個時段到了沒（早上 6 點前的時段＝隔天凌晨才到）；同正式的
  // reservation_biz_today、reservation_slot_passed（GPT CR-BK-36：原本 01:00 的訂位當天白天就不能取消、改人數）
  const notYet = (date, time) => {
    const d = new Date(date + 'T00:00:00Z');
    if (time < '06:00') d.setUTCDate(d.getUTCDate() + 1);
    const now = tp().toISOString();
    return isoDay(d) + time > now.slice(0, 10) + now.slice(11, 16);
  };
  const conf = (slug) => read(KEY, {})[slug] || fail('找不到這家店的訂位頁');
  const booked = () => read(BOOKED, []);

  // [skip]：客人自己改時間時，他原本那筆不算（同正式 app.reservation_days 的 p_skip；ops 0365）
  function availability(slug, skip) {
    const c = conf(slug), s = c.settings || {};
    const now = tp(), today = isoDay(now), hm = now.toISOString().slice(11, 16);
    // 只算這一次示範的訂位（重新整理之前訂的不佔名額；Codex 審查）
    const mine = booked().filter((b) => b.slug === slug && (b.session || null) === (c.session || null) && b.token !== skip &&
      (b.status === 'confirmed' || b.status === 'arrived'));
    const days = [];
    let todayClosedAt = null, todayPaused = false;
    // ops 0295：當天截止設在半夜以後（例如 01:00），過了半夜還沒截止前，昨晚（營業日）還沒到的凌晨時段也能訂
    const cut0 = String(s.same_day_cutoff || '24:00').slice(0, 5);
    const lateOpen = hm < '06:00' && cut0 < '06:00' && hm < cut0;
    for (let i = lateOpen ? -1 : 0; i < (s.days_ahead || 14); i++) {
      const d = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() + i));
      const date = isoDay(d), dow = d.getUTCDay() || 7; // 1＝週一…7＝週日（同資料庫）
      if (s.web_off_on && s.web_off_on === date) { todayPaused = true; continue; } // 今天先不收網路訂位（ops 0364）
      const sp = (c.special || {})[date] || {}; // App 設的特殊日期：整天不開放、改名額（Codex 審查）
      // 特殊日期蓋過每週公休：公休那天特別開放也訂得到（同正式 reservation_day_limits；GPT CR-BK-38）
      const closed = sp.closed != null ? sp.closed === true : (s.closed_weekdays || []).includes(dow);
      const cap = (k, base) => (sp[k] != null ? sp[k] : base);
      const maxGroups = cap('max_groups', s.max_groups_per_day), maxGuests = cap('max_guests', s.max_guests_per_day);
      const maxLarge = cap('max_large', s.max_large_groups_per_day), large = s.large_party_size || 4;
      const wk = (s.weekday_slot_times || {})[String(dow)];
      let slots = ((wk && wk.length) ? wk : (s.slot_times || [])).map((t) => String(t).slice(0, 5));
      if (i === -1) {
        slots = slots.filter((t) => t < '06:00' && t > hm); // 昨晚之後的凌晨，還沒到的才列（ops 0295）
      } else if (date === today) {
        const cut = cut0;
        // 過了當天截止：今天不列（同正式的 reservation_first_day），回截止時間（ops 0219）；
        // 早上 6 點前的截止時間是今晚之後的凌晨，白天不算過了（ops 0295）
        if (cut >= '06:00' && hm >= cut) { todayClosedAt = cut; continue; }
        slots = slots.filter((t) => t < '06:00' || t > hm); // 早上 6 點前的時段是今晚之後的凌晨（ops 0239）
      }
      // 只關幾個時段的特殊日期、至少幾小時前（ops 0365）
      const off = (sp.closed_slots || []).map((t) => String(t).slice(0, 5)), ahead = (s.web_notice_minutes || 0) * 6e4;
      const startAt = (t) => Date.parse(date + 'T' + t + ':00Z') + (t < '06:00' ? 864e5 : 0); // 台北時間當成 UTC 比
      slots = slots.filter((t) => !off.includes(t) && (!ahead || startAt(t) - ahead > now.getTime()));
      slots = slots.slice().sort((a, b) => ((a < '06:00') - (b < '06:00')) || (a < b ? -1 : a > b ? 1 : 0)); // 過半夜的排最後（ops 0364）
      // 這天的訂位：訂位頁送出的＋App 那邊的（電話訂位、範例店的；現場客、匯入的不算，App 寫在 c.app）
      const day = [...mine.filter((b) => b.date === date), ...((c.app || {})[date] || []).map((party) => ({ party }))];
      const guests = day.reduce((a, b) => a + b.party, 0);
      // 每個時段最多幾組（ops 0219）：訂位頁送出的＋App 那邊有時間的
      const perSlot = s.max_groups_per_slot;
      const slotGroups = (t) => mine.filter((b) => b.date === date && b.time === t).length + (((c.app_slots || {})[date] || {})[t] || 0);
      const gLeft = maxGroups == null ? null : Math.max(0, maxGroups - day.length);
      const pLeft = maxGuests == null ? null : Math.max(0, maxGuests - guests);
      days.push({
        date, closed, note: sp.note || null,
        groups_left: maxGroups == null ? null : Math.max(0, maxGroups - day.length),
        guests_left: maxGuests == null ? null : Math.max(0, maxGuests - guests),
        large_left: maxLarge == null ? null : Math.max(0, maxLarge - day.filter((b) => b.party >= large).length),
        slots: closed ? [] : slots.map((t) => ({
          time: t,
          left: gLeft === 0 || (perSlot != null && slotGroups(t) >= perSlot) ? 0 : (pLeft ?? (s.max_party || 6)),
        })),
      });
    }
    return {
      enabled: s.enabled !== false, display_name: s.display_name || '', address: s.address || null, phone: s.phone || null,
      contact_note: s.contact_note || null, contact_note_i18n: s.contact_note_i18n || null,
      max_party: s.max_party || 6, large_party_size: s.large_party_size || 4, days, profile: c.profile || {},
      hold_minutes: s.auto_noshow_minutes || null, today_closed_at: todayClosedAt, today_paused: todayPaused,
      notice_minutes: s.web_notice_minutes || null,
    };
  }

  // 電話拿來比對的樣子：+886 換成 0 開頭（同正式 app.phone_key；ops 0369）
  const phoneKey = (p) => String(p || '').replace(/[#＃轉分eE].*$/, '').replace(/\D/g, '').replace(/^8860?([2-9]\d{7,8})$/, '0$1');

  function view(r) {
    const c = read(KEY, {})[r.slug] || {}, s = c.settings || {};
    const open = r.status === 'confirmed' && notYet(r.date, r.time), passed = r.status === 'confirmed' && !open; // 過了時間不能自己取消（ops 0369）
    return {
      ...r, party_request_count: r.party_request_count || 0, display_name: s.display_name || '', address: s.address || null, phone: s.phone || null,
      contact_note: s.contact_note || null, contact_note_i18n: s.contact_note_i18n || null, profile: c.profile || {},
      can_move: !moveBlock(r), can_book: s.enabled !== false, // ops 0365
      can_cancel: open, passed, can_change: open && ((r.party_request_count || 0) < 5 || r.party_request_status === 'pending'),
    };
  }

  // 這筆客人還能不能自己改時間（同正式 app.reservation_move_block；ops 0365）；不能就回為什麼
  function moveBlock(r) {
    const s = (read(KEY, {})[r.slug] || {}).settings || {};
    if (r.status !== 'confirmed' || !notYet(r.date, r.time)) return '這筆訂位不能改時間（可能已經取消，或時間已經過了）';
    if ((r.moves || 0) >= 5) return '已經改過很多次了，請直接聯絡店家';
    if (s.enabled === false) return '目前暫停線上訂位，改時間請直接聯絡店家';
    if (r.party > (s.max_party || 6)) return '這組人數比較多，改時間請直接聯絡店家';
    return null;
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
    // 舊網址轉新網址（同正式的 booking_slug_resolve）：只回新代號
    booking_slug_resolve: (a) => {
      const v = read(MOVED, {})[String(a.p_slug || '').trim().toLowerCase()];
      return typeof v === 'string' && read(KEY, {})[v] ? v : null;
    },
    book_reservation: (a) => {
      // 送出時照最新的資料再檢查一次（同正式的 book_reservation；訊息跟正式一樣，訂位頁才翻譯得到）
      const info = availability(a.p_slug);
      const session = conf(a.p_slug).session || null; // 哪一次打開的示範版 App 看得到這筆（重新整理就是新的一次）
      if (!info.enabled) fail('目前暫停線上訂位');
      const day = info.days.find((d) => d.date === a.p_date);
      if (!day) fail('只能訂 ' + info.days.length + ' 天內的位子');
      if (day.closed) fail('這天不開放線上訂位');
      if (!day.slots.some((x) => x.time === a.p_time)) fail('這個時段不開放，請選別的時間');
      if (a.p_party > info.max_party) fail('線上訂位一組最多 ' + info.max_party + ' 位');
      // 聯絡資料（同正式 book_reservation：電話 8～20 碼、至少 8 個數字、+ 只能在最前面（ops 0258，GPT63B-05）、不能整串同一個數字（ops 0255，GPT63-08），英文日文可以不填；
      // Email 要有 @ 和 .；掌櫃功能測試 #9）
      const phoneDigits = String(a.p_phone || '').replace(/[^0-9+]/g, '');
      const onlyDigits = phoneDigits.replace(/\D/g, '');
      if (!(phoneDigits === '' && (a.p_lang === 'en' || a.p_lang === 'ja')) &&
          (phoneDigits.length < 8 || phoneDigits.length > 20 || !/^\+?\d{8,}$/.test(phoneDigits) || /^(\d)\1*$/.test(onlyDigits))) {
        fail('請填寫正確的電話');
      }
      const em = String(a.p_email || '').trim();
      if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(em) || em.length > 120) fail('請填寫正確的 Email（確認信會寄到這裡）');
      if (day.groups_left != null && day.groups_left < 1) fail('這天的訂位已滿，請選其他日期或來電');
      if (day.guests_left != null && day.guests_left < a.p_party) {
        fail(day.guests_left < 1 ? '這天的訂位已滿，請選其他日期或來電' : '這天只剩 ' + day.guests_left + ' 位');
      }
      if (a.p_party >= info.large_party_size && day.large_left != null && day.large_left < 1) {
        fail(info.large_party_size + ' 位以上的訂位已滿');
      }
      if (day.slots.some((x) => x.time === a.p_time && x.left === 0)) fail('這個時段已經訂滿了，請選別的時段或直接來電');
      // 同一支電話或 Email 最多 2 筆還沒到的訂位（同正式）
      const digits = phoneKey(a.p_phone), email = String(a.p_email || '').trim().toLowerCase();
      const mine = booked().filter((b) => b.slug === a.p_slug && (b.session || null) === session && b.status === 'confirmed' &&
        notYet(b.date, b.time) &&
        ((digits && phoneKey(b.phone) === digits) || (email && String(b.email || '').trim().toLowerCase() === email)));
      if (mine.length >= 2) fail('這支電話或 Email 已有 2 筆訂位，請先取消一筆或來電');
      // 同一天同一個時段只收一筆（同正式 ops 0223）
      if (mine.some((b) => b.date === a.p_date && b.time === a.p_time)) fail('這個時段已經有你的訂位了，不用再訂一次；要改人數請用確認信裡的連結，或直接聯絡店家');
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
      if (!notYet(r.date, r.time)) fail('訂位時間已經過了，要取消或更改請直接聯絡店家');
      // 客人看到的跟現在的不一樣（店家剛改過）：先不取消（同正式 ops 0308）
      const e = a.p_expect;
      if (e && (e.date !== r.date || e.time !== r.time || e.party !== String(r.party))) fail('RESERVATION_CHANGED：這筆訂位剛剛被店家改過');
      r.status = 'cancelled';
    }),
    // 客人自己改日期、時間（ops 0365）
    reservation_move_options: (a) => {
      const r = booked().find((b) => b.token === a.p_token) || fail('找不到這筆訂位');
      const why = moveBlock(r);
      if (why) fail(why);
      const v = availability(r.slug, r.token);
      return { days: v.days, party: r.party, max_party: v.max_party, large_party_size: v.large_party_size, phone: v.phone, day_cutoff: '06:00',
        notice_minutes: v.notice_minutes, today_closed_at: v.today_closed_at, today_paused: v.today_paused };
    },
    reservation_move: (a) => update(a.p_token, (r) => {
      if (r.status === 'confirmed' && r.date === a.p_date && r.time === a.p_time) return; // 上一次其實改好了
      const why = moveBlock(r);
      if (why) fail(why);
      const e = a.p_expect;
      if (e && (e.date !== r.date || e.time !== r.time || e.party !== String(r.party))) fail('RESERVATION_CHANGED：這筆訂位剛剛被店家改過');
      const v = availability(r.slug, r.token), day = v.days.find((d) => d.date === a.p_date);
      if (!day) fail('只能訂 ' + v.days.length + ' 天內的位子');
      if (day.closed) fail('這天不開放線上訂位');
      const slot = day.slots.find((x) => x.time === a.p_time);
      if (!slot) fail('這個時段不開放訂位');
      if (day.groups_left === 0 || day.guests_left === 0) fail('這天的訂位已滿，請選別天或直接來電');
      if (day.guests_left != null && day.guests_left < r.party) fail('這天只剩 ' + day.guests_left + ' 位，請調整人數或選別天');
      if (r.party >= v.large_party_size && day.large_left != null && day.large_left < 1) fail('這天 ' + v.large_party_size + ' 位以上的訂位已滿，請選別天或直接來電');
      if (slot.left === 0) fail('這個時段已經訂滿了，請選別的時段或直接來電');
      r.from = { date: r.date, time: r.time };
      r.date = a.p_date; r.time = a.p_time; r.moves = (r.moves || 0) + 1;
    }),
    request_party_change: (a) => update(a.p_token, (r) => {
      const pending = r.party_request_status === 'pending';
      if (a.p_withdraw_request != null && (!pending || r.status !== 'confirmed' ||
          (r.party_request_count || 0) !== a.p_withdraw_request || r.party !== a.p_party)) {
        fail('PARTY_CHANGED');
      }
      if (r.status !== 'confirmed') fail('這筆訂位不能更改（可能已取消或已過日期）');
      if (!notYet(r.date, r.time)) fail('訂位時間已經過了，要取消或更改請直接聯絡店家');
      if (pending && a.p_party === r.party) { r.party_request_status = null; r.requested_party = null; return; }
      if (pending && a.p_party === r.requested_party) return;
      if (a.p_party === r.party) fail('人數和目前一樣');
      const max = ((conf(r.slug).settings || {}).max_party) || 6;
      if (!a.p_party || a.p_party < 1 || a.p_party > max) fail('線上一組最多 ' + max + ' 位，更多人數請直接聯絡店家');
      r.party_request_count = (r.party_request_count || 0) + 1;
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
  // 試用報告 2026-12-02：成功頁一邊說不寄信、一邊又叫客人點確認信（3 處），全部換成示範版的說法
  const TXT = {
    zh: {
      bar: '示範訂位頁・送出不會真的訂位，也不會寄信',
      mail: '示範版不會寄確認信。這筆訂位只存在這個瀏覽器，回到示範版 App 的「訂位」就看得到。',
      email: 'Email（必填，示範版不會寄信）',
      mailing: '示範版不會寄確認信',
      manage: (url) => '要改時間、改人數或取消，<a href="' + url + '">點這裡</a>（正式版會把這個連結附在確認信裡；改人數需經店家確認）。',
      moved: '改好了 ✓（示範版不會寄信；回到示範版 App 的「訂位」就看得到新的時間）',
      pending: (n) => '已申請改為 ' + n + ' 位，等待店家確認（回到示範版 App 的「訂位」就看得到這筆申請）。',
    },
    en: {
      bar: 'Demo booking page · nothing is actually booked or emailed',
      mail: 'The demo does not send emails. This booking is only kept in this browser; you can see it under Reservations in the demo app.',
      email: 'Email (required, the demo sends no email)',
      mailing: 'The demo does not send a confirmation email',
      manage: (url) => 'To change the time or party size, or to cancel, <a href="' + url + '">tap here</a> (the real version puts this link in the confirmation email; party size changes need our confirmation).',
      moved: 'Done ✓ (the demo sends no email; you can see the new time under Reservations in the demo app)',
      pending: (n) => 'You asked to change to ' + n + ' guests. Waiting for the shop to confirm (you can see the request under Reservations in the demo app).',
    },
    ja: {
      bar: 'デモ予約ページ・実際には予約されず、メールも送信されません',
      mail: 'デモ版ではメールは送信されません。このご予約はこのブラウザにのみ保存され、デモアプリの「予約」で確認できます。',
      email: 'メール（必須・デモ版では送信されません）',
      mailing: 'デモ版では確認メールは送信されません',
      moved: '変更しました ✓（デモ版ではメールは送信されません。デモアプリの「予約」で新しい日時を確認できます）',
      manage: (url) => '日時・人数の変更やキャンセルは<a href="' + url + '">こちら</a>から（正式版ではこのリンクを確認メールに記載します。人数変更はお店の確認が必要です）。',
      pending: (n) => n + '名への変更を申請しました。お店の確認待ちです（デモアプリの「予約」で確認できます）。',
    },
  };
  const tx = () => TXT[YCI.lang] || TXT.zh;
  const t0 = YCI.t.bind(YCI);
  YCI.t = (k, ...a) => {
    const d = tx();
    if (k === 'mailLate') return d.mail;
    if (k === 'mailing') return d.mailing;
    if (k === 'email') return d.email;
    if (k === 'manageHint') return d.manage(...a);
    if (k === 'pending') return d.pending(...a);
    if (k === 'moved') return d.moved;
    if (k === 'demoBar') return d.bar;
    return t0(k, ...a);
  };
  const bar = document.createElement('div');
  bar.className = 'demo-bar';
  bar.setAttribute('role', 'note');
  // 跟著頁面換語言（第四批驗收 2026-12-03：店家只開中文時頁面改回中文，這一條還是英文）：
  // 有 data-i18n 的元素，YCI.apply() 換語言時會一起換
  bar.dataset.i18n = 'demoBar';
  bar.textContent = tx().bar;
  bar.style.cssText = 'margin:0 auto 14px;max-width:560px;padding:8px 14px;border-radius:12px;border:1px solid rgba(211,177,110,.55);' +
    'color:#D3B16E;font-size:13px;line-height:1.5;text-align:center;letter-spacing:.02em;';
  // 放在店名下面（最上面是語言切換）
  const head = document.querySelector('header.brand');
  if (head) head.after(bar); else if (document.querySelector('main')) document.querySelector('main').prepend(bar);
})();
