// 客人的「我的訂位」頁（實測 12/9）：語言跟訂位頁設定一致（店家只開中文就沒有 English、日本語）；
// 改人數的 ＋ 停在店家設定的一組最多幾位（max_party），不會按到 14 位送出才擋。
// 用法：先在 tool/book 開 `python3 -m http.server 8766`，再 `node tool/book_check/cancel_check.cjs`。資料都是假的。
const { chromium } = require('playwright');
const fs = require('fs');
const base = JSON.parse(fs.readFileSync(__dirname + '/avail.json', 'utf8'));
let pass = 0, fail = 0;
const check = (name, got, want) => { const y = JSON.stringify(got) === JSON.stringify(want); y ? pass++ : fail++; console.log((y ? 'PASS ' : 'FAIL ') + name + (y ? '' : '  got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want))); };
const tok = '11111111-2222-3333-4444-555555555555';
const booking = (langs) => ({ slug: 'shop', date: '2099-11-18', time: '19:00', party: 2, name: '測試 先生', status: 'confirmed', display_name: '測試店',
  can_change: true, can_cancel: true, profile: { langs } });

async function open(langs, maxParty, locale, extra = {}) {
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});
  const p = await b.newPage({ viewport: { width: 390, height: 844 }, locale, timezoneId: 'Asia/Taipei' });
  await p.route('**/rest/v1/rpc/reservation_availability', (r) => r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ...base, max_party: maxParty }) }));
  await p.route('**/rest/v1/rpc/reservation_by_token', (r) => r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ...booking(langs), ...extra }) }));
  await p.route('**/fonts.g*/**', (r) => r.abort());
  await p.goto('http://localhost:' + (process.env.PORT || 8766) + '/cancel.html?t=' + tok, { waitUntil: 'networkidle' });
  await p.waitForTimeout(500);
  return { b, p };
}
const visibleLangs = (p) => p.evaluate(() => [...document.querySelectorAll('nav.langs button')].filter((x) => !x.hidden && !x.closest('nav').hidden).map((x) => x.dataset.lang));

(async () => {
  {
    const { b, p } = await open(['zh'], 4, 'en-US');
    check('只開中文：沒有語言切換', await visibleLangs(p), []);
    check('只開中文：英文手機也顯示中文', await p.evaluate(() => document.documentElement.lang.startsWith('zh')), true);
    for (let i = 0; i < 10; i++) await p.click('#pp', { force: true }).catch(() => {});
    check('＋ 停在 4 位', await p.textContent('#pv'), '4');
    check('到上限 ＋ 不能按', await p.evaluate(() => document.getElementById('pp').disabled), true);
    await b.close();
  }
  {
    const { b, p } = await open(['zh', 'en', 'ja'], 6, 'en-US');
    check('三種語言都開：照舊可以切', await visibleLangs(p), ['zh', 'en', 'ja']);
    await b.close();
  }
  // 實測 1210 #1：取消前在頁面上問一次（寫日期、時段、人數），按「不要取消」不會送出
  {
    const { b, p } = await open(['zh'], 4, 'zh-TW');
    let cancelled = 0;
    await p.route('**/rest/v1/rpc/cancel_reservation', (r) => { cancelled++; r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ...booking(['zh']), status: 'cancelled', can_cancel: false, can_change: false }) }); });
    await p.click('#go');
    check('按取消：先出現確認', await p.isVisible('#cfm'), true);
    check('確認寫出日期時段人數', /19:00/.test(await p.textContent('#cfmText')) && /2 位/.test(await p.textContent('#cfmText')), true);
    await p.click('#cno');
    check('按不要取消：沒有送出、按鈕回來', [cancelled, await p.isVisible('#go')], [0, true]);
    await p.click('#go');
    await p.click('#cyes');
    await p.waitForTimeout(300);
    check('按確定取消才送出', cancelled, 1);
    await b.close();
  }
  // GPT CR-BK-13（ops 0308）：取消帶看到的日期、時段、人數；店家剛改過（擋下來）就換成新的內容、不取消
  {
    const { b, p } = await open(['zh'], 6, 'zh-TW');
    let sent = null;
    await p.route('**/rest/v1/rpc/cancel_reservation', (r) => {
      sent = JSON.parse(r.request().postData() || '{}');
      r.fulfill({ status: 400, contentType: 'application/json', body: JSON.stringify({ code: '40001', message: 'RESERVATION_CHANGED：這筆訂位剛剛被店家改過，請看一下新的日期、時間、人數再決定要不要取消' }) });
    });
    await p.route('**/rest/v1/rpc/reservation_by_token', (r) => r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ...booking(['zh']), party: 4 }) }));
    await p.click('#go');
    await p.click('#cyes');
    await p.waitForTimeout(400);
    check('取消時帶看到的日期時段人數', sent && sent.p_expect, { date: booking(['zh']).date, time: booking(['zh']).time, party: String(booking(['zh']).party) });
    check('被店家改過：換成新的人數', /4 位/.test(await p.textContent('#box')), true);
    check('被店家改過：說明剛剛被改過、沒有取消', /店家剛剛改過這筆訂位/.test(await p.textContent('body')), true);
    await b.close();
  }
  // GPT63-06：申請改人數後取消，不再寫「已申請改為 3 位，等待店家確認」
  {
    const { b, p } = await open(['zh'], 6, 'zh-TW', { requested_party: 3, party_request_status: 'pending' });
    check('還有效的訂位：寫等待店家確認', /已申請改為 3 位/.test(await p.textContent('#box')), true);
    await b.close();
  }
  {
    const { b, p } = await open(['zh'], 6, 'zh-TW', { requested_party: 3, party_request_status: 'pending', status: 'cancelled', can_change: false, can_cancel: false });
    check('取消了：不再寫改人數等待店家確認', /已申請改為/.test(await p.textContent('#box')), false);
    await b.close();
  }
  // GPT63U #09：改人數店家確認過、之後取消：取消就是最後結果，不再寫「店家已確認改為 3 位」
  {
    const { b, p } = await open(['zh'], 6, 'zh-TW', { party: 3, requested_party: 3, party_request_status: 'approved' });
    check('還有效的訂位：寫店家已確認改人數', /店家已確認改為 3 位/.test(await p.textContent('#box')), true);
    await b.close();
  }
  {
    const { b, p } = await open(['zh'], 6, 'zh-TW', { party: 3, requested_party: 3, party_request_status: 'approved', status: 'cancelled', can_change: false, can_cancel: false });
    check('取消了：不再寫店家已確認改人數', /店家已確認/.test(await p.textContent('#box')), false);
    await b.close();
  }
  console.log(`\n${pass} pass / ${fail} fail`);
  process.exit(fail ? 1 : 0);
})();
