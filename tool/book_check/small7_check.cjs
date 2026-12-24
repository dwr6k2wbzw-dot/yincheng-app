// 第 7 批之 1 的客人頁面（ops 0369，2026-12-25）：
// 確認信正在寄的時候不說「寄送延遲」（B-02）；過了訂位時間不能自己取消、改人數，留下電話（F-13）；分機不黏在號碼後面（B-10）。
// 用法：先在 tool/book 開 `python3 -m http.server 8766`，再 `node tool/book_check/small7_check.cjs`。資料都是假的。
const { chromium } = require('playwright');
const fs = require('fs');
const base = JSON.parse(fs.readFileSync(__dirname + '/avail.json', 'utf8'));
let pass = 0, fail = 0;
const check = (name, got, want) => { const y = JSON.stringify(got) === JSON.stringify(want); y ? pass++ : fail++; console.log((y ? 'PASS ' : 'FAIL ') + name + (y ? '' : '  got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want))); };
const json = (r, body) => r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(body) });
const TOK = '11111111-2222-3333-4444-555555555555', D1 = base.days[0].date;
const url = (path) => 'http://localhost:' + (process.env.PORT || 8766) + '/' + path;

async function page(lang = 'zh') {
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});
  const p = await b.newPage({ viewport: { width: 390, height: 844 }, locale: lang === 'en' ? 'en-US' : 'zh-TW', timezoneId: 'Asia/Taipei' });
  await p.route('**/fonts.g*/**', (r) => r.abort());
  return { b, p };
}

/// 訂一筆，寄信程式照順序回 [answers]；回傳畫面上那句話、叫了幾次、花多久
async function book(answers, lang = 'zh') {
  const { b, p } = await page(lang);
  await p.addInitScript(() => { Date.now = () => 1795068000000; }); // 2026-11-18 14:00 台灣，跟假資料同一天
  let n = 0;
  await p.route('**/rest/v1/rpc/reservation_availability', (r) => json(r, { ...base, phone: '02-2555-1234 #12' }));
  await p.route('**/rest/v1/rpc/book_reservation', (r) => json(r, { date: D1, arrival_date: D1, time: '19:00', party: 2, name: '王 先生', token: TOK, display_name: '測試店' }));
  await p.route('**/functions/v1/reservation-email', (r) => json(r, answers[Math.min(n++, answers.length - 1)]));
  await p.goto(url('index.html?s=shop&anim=0&intro=0&lang=' + lang), { waitUntil: 'networkidle' });
  await p.waitForTimeout(400);
  const tel = await p.$eval('a[href^="tel:"]', (e) => e.getAttribute('href'));
  await p.click('#cal button[data-d="' + D1 + '"]');
  await p.click('#slots button[data-t="19:00"]');
  await p.fill('#name', '王'); await p.click('#titles .chip[data-t="先生"]');
  await p.fill('#phone', '0912345678'); await p.fill('#email', 'a@test.tw');
  await p.click('#submit');
  await p.waitForFunction(() => { const e = document.getElementById('mailNote'); return e && /a@test\.tw|延遲|delay/i.test(e.textContent); }, null, { timeout: 9000 }).catch(() => {});
  const note = await p.$eval('#mailNote', (e) => e.textContent);
  await b.close();
  return { note, n, tel };
}

/// 打開「我的訂位」
async function mine(extra, lang = 'zh') {
  const { b, p } = await page(lang);
  await p.route('**/rest/v1/rpc/reservation_availability', (r) => json(r, base));
  await p.route('**/rest/v1/rpc/reservation_by_token', (r) => json(r, { slug: 'shop', date: D1, time: '19:00', party: 2, name: '測試 先生', status: 'confirmed', display_name: '測試店', profile: { langs: ['zh', 'en', 'ja'] }, ...extra }));
  await p.goto(url('cancel.html?t=' + TOK + '&lang=' + lang), { waitUntil: 'networkidle' });
  await p.waitForTimeout(400);
  const seen = async (sel) => (await p.$(sel)) !== null && await p.isVisible(sel);
  const out = { late: (await seen('#late')) ? await p.textContent('#late') : null, cancel: await seen('#go'), change: await seen('#pp'),
    tel: await p.$eval('a[href^="tel:"]', (e) => e.getAttribute('href')).catch(() => null) };
  await b.close();
  return out;
}

(async () => {
  {
    const { note, n, tel } = await book([{ skipped: true, sent: false, sending: true }, { skipped: true, sent: true }]);
    check('資料庫那邊正在寄：等一下再問，寄好了就寫已寄到', [note.startsWith('確認信已寄到 a@test.tw'), n], [true, 2]);
    check('分機用逗號隔開，接通後才按', tel, 'tel:0225551234,12');
  }
  {
    const { note, n } = await book([{ skipped: true, sent: false, sending: true }]);
    check('再問一次還在寄：寫正在寄、不說延遲', [note.startsWith('確認信正在寄到 a@test.tw'), note.includes('延遲'), n], [true, false, 2]);
  }
  {
    const { note, n } = await book([{ skipped: true, sent: false }]);
    check('真的沒寄成：照舊寫延遲、請保留畫面', [note.includes('寄送延遲'), n], [true, 1]);
  }
  {
    const { note } = await book([{ skipped: true, sent: false, sending: true }], 'en');
    check('英文也有這一句', note.includes('on its way to a@test.tw'), true);
  }
  {
    const o = await mine({ passed: true, can_cancel: false, can_change: false, phone: '02-2555-1234 轉 12' });
    check('過了訂位時間：不能自己取消、改人數，寫請來電；電話留著、分機分開', o,
      { late: '訂位時間已經過了，要取消或更改請直接來電。', cancel: false, change: false, tel: 'tel:0225551234,12' });
  }
  {
    const o = await mine({ passed: true, can_cancel: false, can_change: false, phone: null });
    check('店家沒填電話：請他聯絡店家', [o.late, o.tel], ['訂位時間已經過了，要取消或更改請直接聯絡店家。', null]);
  }
  {
    const o = await mine({ passed: true, can_cancel: false, can_change: false, phone: '02-2555-1234' }, 'en');
    check('英文', o.late, 'Your reservation time has passed. Please call us to cancel or make changes.');
  }
  {
    const o = await mine({ can_cancel: true, can_change: true, phone: '0912-345-678' });
    check('還沒到時間：照樣可以取消、改人數', [o.late, o.cancel, o.change, o.tel], [null, true, true, 'tel:0912345678']);
  }
  console.log(pass + ' 過、' + fail + ' 沒過');
  process.exit(fail ? 1 : 0);
})();
