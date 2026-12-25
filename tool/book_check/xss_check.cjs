// 客人看得到的頁面和平台後台：把後台回來的每一個文字欄位、網址上的每一個參數都塞進攻擊碼，確認一段都不會執行
// （資安檢查 2026-12-22）。這些頁面跟 App 在同一個網域，只要有一格漏了跳脫，就能偷走 App 的登入。
// 以後頁面多顯示一個欄位，照樣會被塞到，不用另外寫測試。
// 公版的頁面、同意頁、平台後台跟正式發佈一樣先加安全規則（tool/csp.py）：頁面自己的程式不能被擋到，漏了跳脫時塞進來的程式要被擋。
// 用法：node tool/book_check/xss_check.cjs（在 repo 根目錄；CHROME= 可指定瀏覽器）。資料都是假的、請求全部攔下。
const { chromium } = require('playwright');
const { execFileSync } = require('child_process');
const fs = require('fs'), os = require('os'), path = require('path');
const ROOT = path.join(__dirname, '..', '..');
const read = (f) => fs.readFileSync(path.join(ROOT, f));
let fail = 0;
const ok = (c, m, more) => { console.log((c ? '  ✓ ' : '  ✗ ') + m + (c || !more ? '' : '　→ ' + JSON.stringify(more).slice(0, 900))); if (!c) fail++; };

// 三種寫法：直接塞標籤、用雙引號／單引號從屬性裡跳出來、javascript: 網址
const HIT = "window.__x=(window.__x||0)+1";
const PAY = {
  標籤: `"'><img src=x onerror="${HIT}"><svg onload="${HIT}"></svg><b class=evil>`,
  屬性: `" onmouseover="${HIT}" autofocus onfocus="${HIT}" x="' onmouseover='${HIT}' onfocus='${HIT}' y='`,
  網址: `javascript:${HIT}//`,
};
// 只有固定格式的欄位（日期、時間、代號、狀態）資料庫存不進別的字，塞了頁面會連畫都畫不出來，所以不塞
const KEEP = /^(id|date|time|day|month|slug|status|make_status|pay_status|decision|kind|access|reason|dine|lang|langs|created_at|updated_at|.*_at|.*_until|last_.*|view_key|theme|category|groups|item|token|arrival_date|day_cutoff|today_closed_at|party_request_status|org_id|store_id|cid|role|making|ready|site_key|redirect_uri|authorization_id)$/;
const poison = (v, p, k = '') => typeof v === 'string' ? (KEEP.test(k) ? v : p.startsWith('javascript:') ? p : v + p)
  : Array.isArray(v) ? v.map((x) => poison(x, p, k)) : v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([a, b]) => [a, poison(b, p, a)])) : v;
const clone = (o) => JSON.parse(JSON.stringify(o));

// 跟 deploy.yml 同一支 tool/csp.py 替這幾頁加上安全規則
const file = (dir, u) => path.join(dir, u.endsWith('/') ? u + 'index.html' : u);
function withCsp(files, pages) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'csp-')), out = { ...files };
  for (const [u, body] of Object.entries(files)) { fs.mkdirSync(path.dirname(file(dir, u)), { recursive: true }); fs.writeFileSync(file(dir, u), body); }
  execFileSync('python3', [path.join(ROOT, 'tool', 'csp.py'), ...pages.map((u) => file(dir, u))]);
  for (const u of pages) out[u] = fs.readFileSync(file(dir, u));
  fs.rmSync(dir, { recursive: true });
  return out;
}
const WATCH = () => { window.__v = []; document.addEventListener('securitypolicyviolation', (e) => window.__v.push(e.effectiveDirective + ' ' + String(e.blockedURI || '').slice(0, 80))); };

// 在頁面上找：有沒有執行過、有沒有長出攻擊碼的元素、有沒有 javascript: 的連結、安全規則有沒有擋到東西
const probe = (p) => p.evaluate(() => {
  const out = [];
  if (window.__x) out.push('執行了 ' + window.__x + ' 次');
  if (window.__v && window.__v.length) out.push('安全規則擋到 ' + [...new Set(window.__v)].join('、'));
  document.querySelectorAll('*').forEach((e) => {
    for (const a of e.attributes) {
      if (/^on/.test(a.name) && /__x/.test(a.value)) out.push(e.tagName + ' ' + a.name);
      if (/^(href|src|action|formaction|xlink:href)$/.test(a.name) && /^\s*javascript:/i.test(a.value)) out.push(e.tagName + ' ' + a.name + '=javascript:');
    }
    if (e.classList && e.classList.contains('evil')) out.push('長出標籤 ' + (e.parentElement && (e.parentElement.id || e.parentElement.className || e.parentElement.tagName)));
  });
  return [...new Set(out)];
});
const enc = encodeURIComponent;

(async () => {
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});
  // api(函式名稱, 參數) → 要回的資料；files：網址路徑 → 檔案內容
  async function open(url, files, api, { init, saas } = {}) {
    const ctx = await b.newContext({ viewport: { width: 420, height: 900 }, locale: 'zh-TW', timezoneId: 'Asia/Taipei', reducedMotion: 'reduce' });
    const p = await ctx.newPage();
    await p.addInitScript(WATCH);
    if (saas) await p.addInitScript(() => { window.YC_SAAS = true; });
    if (init) await p.addInitScript(init);
    await ctx.route('**/*', (r) => {
      const u = new URL(r.request().url());
      if (u.pathname.includes('/rpc/') || u.pathname.includes('/auth/v1/') || u.pathname.includes('/rest/v1/')) {
        let body = {}; try { body = JSON.parse(r.request().postData() || '{}'); } catch (e) { /* 沒有內容 */ }
        const v = api(u.pathname.split('/rpc/')[1] || u.pathname, body);
        const st = v && v.__status || 200;
        return r.fulfill({ status: st, contentType: 'application/json', body: JSON.stringify(v && v.__body !== undefined ? v.__body : v) });
      }
      const f = files[u.pathname];
      if (u.hostname === 'page.test' && f !== undefined) {
        const t = u.pathname.endsWith('.js') ? 'text/javascript' : u.pathname.endsWith('.css') ? 'text/css' : u.pathname.endsWith('.json') ? 'application/json' : 'text/html; charset=utf-8';
        return r.fulfill({ contentType: t, body: f });
      }
      return r.fulfill({ status: 404, body: '' });
    });
    await p.goto('http://page.test' + url, { waitUntil: 'load' });
    await p.waitForTimeout(500);
    return p;
  }
  // 滑過、點過每一個看得到的東西一輪（讓 onmouseover、onfocus 有機會執行；點了會開的面板也看得到）
  async function poke(p, sels = []) {
    for (const s of sels) { await p.click(s, { timeout: 1500 }).catch(() => {}); await p.waitForTimeout(120); }
    await p.evaluate(() => document.querySelectorAll('*').forEach((e) => { ['mouseover', 'focus'].forEach((t) => e.dispatchEvent(new Event(t))); })).catch(() => {});
  }

  const BOOK = Object.fromEntries(['index.html', 'cancel.html', 'common.js', 'i18n.js', 'anim.js', 'theme.js', 'style.css', 'stores.json'].map((f) => ['/book/' + f, read('tool/book/' + f)]));
  const BOOK_SAAS = withCsp(BOOK, ['/book/index.html', '/book/cancel.html']);
  const d1 = new Date(Date.now() + 2 * 864e5 + 8 * 36e5).toISOString().slice(0, 10);
  const AVAIL = {
    enabled: true, display_name: '測試店', phone: '02-0000-0000', address: '測試路 1 號（二樓）', contact_note: '備註', contact_note_i18n: { en: 'note', ja: 'ノート' },
    max_party: 6, large_party_size: 4, hold_minutes: 15, day_cutoff: '06:00', today_closed_at: null, captcha: null,
    days: [{ date: d1, note: '特別日', closed: false, slots: [{ time: '19:00', left: 22 }, { time: '20:00', left: 22 }], large_left: 2, groups_left: 9, guests_left: 22 },
      { date: new Date(Date.parse(d1) + 864e5).toISOString().slice(0, 10), note: '公休', closed: true, slots: [] }],
    profile: { langs: ['zh', 'en', 'ja'], logo_url: 'logo-xcw.png', hero_url: 'hero-xcw.jpg', title: { zh: '大標', en: 'Title', ja: 'タイトル' }, short_name: '小測', intro: { zh: '介紹', en: 'Intro', ja: '紹介' },
      address_i18n: { en: 'Addr', ja: '住所' }, directions_i18n: { en: 'dir', ja: '行き方' }, min_spend: 800, min_spend_text: { zh: '低消 {amount}', en: 'min {amount}', ja: '最低 {amount}' },
      info_rows: [{ label: { zh: '營業', en: 'Hours', ja: '営業' }, text: { zh: '17:30～22:00', en: 'late', ja: '夜' } }], sister: { slug: 'sis', display_name: '姊妹店', short_name: { zh: '姊妹', en: 'Sis' }, title: { zh: '姊妹店' }, intro: { zh: '姊妹店的介紹', en: 'Sister' } }, theme: 'dark' },
  };
  const BOOKING = { slug: 'shop', date: d1, time: '19:00', party: 2, name: '測試 先生', status: 'confirmed', display_name: '測試店', can_change: true, can_cancel: true, day_cutoff: '06:00',
    requested_party: 3, party_request_status: 'pending', party_request_from: 2, party_request_count: 1, contact_note: '備註', address: '測試路 1 號', phone: '02-0000-0000', lang: 'zh', profile: AVAIL.profile };
  const tok = '11111111-2222-3333-4444-555555555555';

  for (const [name, pay] of Object.entries(PAY)) {
    console.log('攻擊碼：' + name);
    for (const saas of [false, true]) for (const lang of ['zh', 'en', 'ja']) {
      const q = `?s=shop&lang=${lang}&ref=${enc(pay)}&d=${enc(pay)}&n=${enc(pay)}&utm_source=${enc(pay)}`;
      let sent = 0;
      const p = await open('/book/index.html' + q, saas ? BOOK_SAAS : BOOK, (fn) => fn === 'book_reservation'
        ? (sent++, poison({ token: tok, display_name: '測試店', date: d1, arrival_date: d1, time: '19:00', party: 2, name: '王 先生' }, pay)) : poison(AVAIL, pay), { saas });
      await poke(p, ['#slots button', '#titles button']);
      await p.evaluate((v) => document.querySelectorAll('#app input:not(#website), #app textarea').forEach((e) => { e.value = e.type === 'tel' ? '0912345678' : e.type === 'email' ? 'a@b.tw' : '王' + v.slice(0, 30); e.dispatchEvent(new Event('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true })); }), pay);
      await p.click('#submit', { timeout: 1500 }).catch(() => {});
      await p.waitForTimeout(500);
      await poke(p);
      const r = await probe(p);
      ok(r.length === 0 && sent === 1, `訂位頁和送出後的成功畫面（${saas ? '公版' : '兩家店'}・${lang}）`, r.concat(sent ? [] : ['沒走到送出後的畫面']));
      await p.context().close();
    }
    // 這天滿了：「改訂另一家」那一塊（姊妹店的店名、介紹）；沒設保留分鐘數的成功畫面
    {
      const full = clone(AVAIL); full.days[0].groups_left = 0; full.hold_minutes = null;
      const p = await open('/book/index.html?s=shop&d=' + d1, BOOK_SAAS, (fn, a) => poison(a.p_slug === 'shop' ? full : AVAIL, pay), { saas: true });
      await p.waitForSelector('#alt:not([hidden])', { timeout: 3000 }).catch(() => {});
      await poke(p); const r = await probe(p), alt = await p.locator('#alt:not([hidden]) .altb').count();
      ok(r.length === 0 && alt === 1, '訂位頁：這天滿了，推薦姊妹店', r.concat(alt ? [] : ['沒看到姊妹店那一塊'])); await p.context().close();
    }
    {
      const p = await open('/book/index.html?s=' + enc(pay), BOOK, () => ({ __status: 400, __body: { code: 'P0001', message: '找不到' + pay } }));
      await poke(p); const r = await probe(p);
      ok(r.length === 0, '訂位頁：店家代號是攻擊碼、後台回的錯誤也是', r); await p.context().close();
    }
    for (const lang of ['zh', 'en', 'ja']) {
      const p = await open(`/book/cancel.html?t=${tok}&lang=${lang}`, BOOK_SAAS, (fn) => fn === 'reservation_availability' ? poison(AVAIL, pay) : poison({ ...BOOKING, lang }, pay));
      await poke(p, ['#go', '#cno', '#pp', '#pgo']); const r = await probe(p);
      ok(r.length === 0, `我的訂位（${lang}）`, r); await p.context().close();
    }
    // 客人自己改日期、時間，改好之後取消、重新訂位（ops 0365）：月曆的說明、時段、後台回的內容都塞
    for (const lang of ['zh', 'en', 'ja']) {
      const seen = {};
      const p = await open(`/book/cancel.html?t=${tok}&lang=${lang}`, BOOK_SAAS, (fn) => {
        seen[fn] = (seen[fn] || 0) + 1;
        return fn === 'reservation_availability' ? poison(AVAIL, pay)
          : fn === 'reservation_move_options' ? poison({ days: AVAIL.days, party: 2, max_party: 6, large_party_size: 4, phone: '02-0000-0000', day_cutoff: '06:00', notice_minutes: 60 }, pay)
            : poison({ ...BOOKING, lang, can_move: true, can_book: true, status: fn === 'cancel_reservation' ? 'cancelled' : 'confirmed' }, pay);
      });
      await poke(p, ['#mgo']); await poke(p, ['#mslots button[data-t="20:00"]']);
      const r = await probe(p);
      await poke(p, ['#myes']); await poke(p, ['#go', '#cyes']); await poke(p); r.push(...await probe(p));
      const again = await p.locator('#again').count();
      ok(r.length === 0 && seen.reservation_move === 1 && again === 1, `我的訂位：改時間、取消後重新訂位（${lang}）`, r.concat(seen.reservation_move === 1 ? [] : ['沒走到改好的畫面'], again ? [] : ['沒看到重新訂位']));
      await p.context().close();
    }
    {
      const p = await open(`/book/cancel.html?t=${enc(pay)}&lang=${enc(pay)}`, BOOK, () => ({ __status: 400, __body: { message: pay } }));
      await poke(p); const r = await probe(p);
      ok(r.length === 0, '我的訂位：網址參數、錯誤訊息是攻擊碼', r); await p.context().close();
    }
    // 客人點餐頁
    const ORDER = withCsp({ '/order/': read('tool/order/index.html').toString().replace('__SUPABASE_URL__', 'https://abc.supabase.co').replace('__SUPABASE_KEY__', 'sb_publishable_x') }, ['/order/']);
    const MENU = { store: '測試早餐', table: { name: '5' }, accepting: true, reason: null, max_items: 30, categories: [{ id: 'c1', name: '蛋餅' }],
      groups: [{ id: 'g1', name: '加料', min: 0, max: 2, options: [{ id: 'o1', name: '起司', price: 10, sold_out: false }] }],
      items: [{ id: 'i1', category: 'c1', name: '原味蛋餅', price: 30, description: '說明', image: 'x', sold_out: false, groups: ['g1'] }, { id: 'i2', category: 'c1', name: '紅茶', price: 20, description: null, image: null, sold_out: false, groups: [] }] };
    const VIEW = { store: '測試早餐', number: 7, biz_date: d1, dine: 'in', table: '5', status: 'open', make_status: 'doing', pay_status: 'unpaid', total: 60, created_at: new Date().toISOString(), pickup_at: null, note: '備註',
      ready_at: null, view_key: 'a'.repeat(32), items: [{ name: '蛋餅', qty: 1, unit: 30, options: [{ id: 'o1', name: '起司' }], note: '不辣', total: 40 }] };
    {
      const p = await open('/order/?k=key&t=tab', ORDER, (fn) => poison(fn === 'pos_menu_public' ? MENU : VIEW, pay));
      await poke(p, ['[data-item="i2"]', '[data-item="i1"]', '[data-o="o1"]']);
      await p.fill('#note', pay.slice(0, 60)).catch(() => {}); await poke(p, ['#add', '#barGo']);
      await p.fill('#onote', pay.slice(0, 90)).catch(() => {}); await p.fill('#gname', pay.slice(0, 20)).catch(() => {});
      const r1 = await probe(p); await poke(p, ['#send']); await p.waitForTimeout(500); await poke(p);
      const r = r1.concat(await probe(p)), at = await p.locator('.num').count();
      ok(r.length === 0 && at === 1, '點餐頁：菜單、加料、購物車、送出後的單', r.concat(at ? [] : ['沒走到送出後的畫面'])); await p.context().close();
    }
    {
      const p = await open(`/order/?k=${enc(pay)}&t=${enc(pay)}&v=${enc(pay)}`, ORDER, () => ({ __status: 400, __body: { code: 'P0001', message: pay } }));
      await poke(p); const r = await probe(p); ok(r.length === 0, '點餐頁：網址參數、錯誤訊息', r); await p.context().close();
    }
    // 叫號螢幕（號碼欄這裡也塞）
    {
      const CALL = withCsp({ '/call/': read('tool/call/index.html').toString().replace('__SUPABASE_URL__', 'https://abc.supabase.co').replace('__SUPABASE_KEY__', 'sb_publishable_x') }, ['/call/']);
      const p = await open(`/call/?k=${enc(pay)}`, CALL, () => ({ store: '店' + pay, making: ['預12' + pay, 3], ready: ['8' + pay] }));
      await poke(p); const r = await probe(p); ok(r.length === 0, '叫號螢幕', r); await p.context().close();
    }
    // 接到我的 AI 的同意頁：AI 的名字誰都能自己取
    {
      const F = withCsp({ '/connect/': read('tool/connect/index.html').toString().replace('__SB_URL__', 'https://abc.supabase.co').replace('__SB_KEY__', 'sb_publishable_x').replace('__BRAND__', '掌燈').replace('__APP__', '../saas/').replace('__TURNSTILE__', '') }, ['/connect/']);
      const p = await open('/connect/?authorization_id=aid1', F, (fn) => fn.endsWith('/user') ? { id: 'u1', email: 'a@b.tw' + pay, user_metadata: {} }
        : fn.includes('/authorizations/') ? { authorization_id: 'aid1', redirect_uri: 'https://evil.test/cb', client: { id: 'c', name: 'Claude' + pay } }
        : [{ role: 'owner', stores: { name: '示範酒吧' + pay } }],
      { init: `localStorage.setItem('zc_session:https://abc.supabase.co', JSON.stringify({ access_token: 'AT', refresh_token: 'RT', expires_at: Date.now() + 3e6, email: ${JSON.stringify('boss' + pay)}, uid: 'u1' }))` });
      await poke(p); const r = await probe(p), seen = await p.locator('#v-consent:not([hidden])').count();
      ok(r.length === 0 && seen === 1, '接到我的 AI 同意頁', r.concat(seen ? [] : ['沒看到同意畫面'])); await p.context().close();
    }
  }

  // 之前允許過的 AI、按下允許：後台回來的網址是 javascript: 也不會被執行
  {
    const F = withCsp({ '/connect/': read('tool/connect/index.html').toString().replace('__SB_URL__', 'https://abc.supabase.co').replace('__SB_KEY__', 'sb_publishable_x').replace('__BRAND__', '掌燈').replace('__APP__', '../saas/').replace('__TURNSTILE__', '') }, ['/connect/']);
    const init = "localStorage.setItem('zc_session:https://abc.supabase.co', JSON.stringify({ access_token: 'AT', refresh_token: 'RT', expires_at: Date.now() + 3e6, email: 'b@c.tw', uid: 'u1' }))";
    const bad = 'javascript:' + HIT + ';void 0';
    let p = await open('/connect/?authorization_id=aid1', F, (fn) => fn.endsWith('/user') ? { id: 'u1', user_metadata: {} } : { redirect_url: bad }, { init });
    await p.waitForTimeout(300); ok((await probe(p)).length === 0, '同意頁：之前允許過、回去的網址是 javascript:', await probe(p)); await p.context().close();
    p = await open('/connect/?authorization_id=aid1', F, (fn) => fn.endsWith('/user') ? { id: 'u1', user_metadata: {} } : fn.endsWith('/consent') ? { redirect_url: bad }
      : fn.includes('/authorizations/') ? { authorization_id: 'aid1', redirect_uri: bad, client: { name: 'x' } } : [{ role: 'owner', stores: { name: '店' } }], { init });
    await p.check('#c-sure').catch(() => {}); await p.click('#c-yes').catch(() => {}); await p.waitForTimeout(300);
    ok((await probe(p)).length === 0, '同意頁：按允許、回去的網址是 javascript:', await probe(p)); await p.context().close();
  }

  // 萬一以後又漏了一格跳脫：沒有安全規則真的會執行（確認這一題測得出來），有安全規則就不會
  {
    const bug = read('tool/book/index.html').toString(), hole = bug.replace('YC.esc(holdText())', 'holdText()');
    ok(hole !== bug, '（把成功畫面的跳脫拿掉一格來試）');
    for (const on of [false, true]) {
      const files = { ...BOOK, '/book/index.html': hole };
      const p = await open('/book/index.html?s=shop', on ? withCsp(files, ['/book/index.html']) : files, (fn) => fn === 'book_reservation'
        ? { token: tok, display_name: '測試店', date: d1, arrival_date: d1, time: '19:00', party: 2, name: '王 先生' } : { ...AVAIL, phone: PAY.標籤 }, { saas: true });
      await poke(p, ['#slots button', '#titles button']);
      await p.evaluate(() => document.querySelectorAll('#app input:not(#website)').forEach((e) => { e.value = e.type === 'tel' ? '0912345678' : e.type === 'email' ? 'a@b.tw' : '王小明'; e.dispatchEvent(new Event('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true })); }));
      await p.click('#submit', { timeout: 1500 }).catch(() => {}); await p.waitForTimeout(600);
      const x = await p.evaluate(() => [window.__x || 0, window.__v.filter((v) => v.startsWith('script-src')).length]);
      ok(on ? x[0] === 0 && x[1] > 0 : x[0] > 0, on ? '漏了跳脫、有安全規則：塞進來的程式被擋下來' : '漏了跳脫、沒有安全規則：真的會執行', x);
      await p.context().close();
    }
  }

  // 平台後台：店名、老闆 Email、檢舉內容、貼文、備註全部塞
  console.log('平台後台');
  const PAGE = withCsp({ '/zg-admin.html': read('tool/seo/zg-admin.html') }, ['/zg-admin.html'])['/zg-admin.html'], MOCK = read('tool/preview/zg_admin_mock.js').toString();
  for (const [name, pay] of Object.entries(PAY)) {
    const wrap = `(function(){var P=${JSON.stringify(pay)},K=${KEEP};function z(v,k){return typeof v==='string'?(K.test(k||'')?v:P.indexOf('javascript:')===0?(/url|link/i.test(k||'')?P:v+P):v+P):Array.isArray(v)?v.map(function(x){return z(x,k)}):v&&typeof v==='object'?Object.keys(v).reduce(function(o,a){o[a]=z(v[a],a);return o},{}):v}
      var c=window.supabase.createClient;window.supabase.createClient=function(){var s=c.apply(this,arguments),r=s.rpc;s.rpc=function(n,p){return Promise.resolve(r.call(s,n,p)).then(function(x){return{data:z(x.data),error:x.error}})};return s}})();`;
    for (const q of ['', '?s=s-river', '?s=s-north', '?p=community', '?p=tickets', '?s=' + enc(pay)]) {
      const files = { '/zg-admin.html': PAGE };
      const ctx = await b.newContext({ viewport: { width: 1100, height: 900 }, locale: 'zh-TW', timezoneId: 'Asia/Taipei', reducedMotion: 'reduce' });
      const p = await ctx.newPage();
      await p.addInitScript(WATCH);
      await ctx.route('**/*', (r) => {
        const u = new URL(r.request().url());
        if (/supabase[^/]*\.js$/.test(u.pathname)) return r.fulfill({ contentType: 'text/javascript', body: MOCK + '\n' + wrap });
        if (u.hostname === 'page.test' && files[u.pathname]) return r.fulfill({ contentType: 'text/html; charset=utf-8', body: files[u.pathname] });
        return r.fulfill({ status: 404, body: '' });
      });
      await p.goto('http://page.test/zg-admin.html' + q); await p.waitForTimeout(700);
      // 需求單的每一個分頁、每一張的回覆表單都打開看過
      const found = [];
      if (q === '?p=tickets') for (const v of ['open', 'doing', 'closed']) {
        await p.click(`[data-tview="${v}"]`); while (await p.$('[data-tkmore]')) await p.click('[data-tkmore]');
        if (!(await p.$('#tList .tk'))) found.push('需求單沒有打開：' + v);
        found.push(...await probe(p));
      }
      // 商圈那一頁的每一個分頁也點過
      for (const s of await p.$$('[data-view], [data-cview], #cTabs button, #tabs button, nav a, nav button')) { await s.click({ timeout: 800 }).catch(() => {}); await p.waitForTimeout(120); }
      await poke(p); const r = found.concat(await probe(p));
      ok(r.length === 0, `平台後台 ${name} ${q.startsWith('?s=%') ? '?s=攻擊碼' : q || '（清單）'}`, r); await ctx.close();
    }
  }
  await b.close();
  console.log(fail ? `\n${fail} 項沒過` : '\n全部通過');
  process.exit(fail ? 1 : 0);
})();
