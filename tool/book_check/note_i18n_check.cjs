// 訂位設定「其他店家資訊」照語言（ops 0173 contact_note_i18n，2026-11-29）：訂位頁大標下面那段、取消頁最下面那段
// 英日文有填就照客人的語言顯示，沒填照舊顯示中文；資料庫還沒更新（沒有這一欄）照舊。
// 用法同 profile_check.cjs：先在 tool/book 開 `python3 -m http.server 8766`，再 `node tool/book_check/note_i18n_check.cjs`。資料都是假的。
const { chromium } = require('playwright');
const fs = require('fs');
const base = JSON.parse(fs.readFileSync(__dirname + '/avail.json', 'utf8'));
let pass = 0, fail = 0;
const check = (name, got, want) => { const y = JSON.stringify(got) === JSON.stringify(want); y ? pass++ : fail++; console.log((y ? 'PASS ' : 'FAIL ') + name + (y ? '' : '  got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want))); };
const zh = '第一行中文\n第二行中文', i18n = { en: 'Line one\nLine two', ja: '一行目\n二行目' };
const evil = '<img src=x onerror="window.__x=1">';
const prof = { langs: ['zh', 'en', 'ja'] };

async function open(url, locale, avail, booking) {
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});
  const p = await b.newPage({ viewport: { width: 390, height: 844 }, locale, timezoneId: 'Asia/Taipei' });
  await p.route('**/rest/v1/rpc/reservation_availability', (r) => r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(avail) }));
  await p.route('**/rest/v1/rpc/reservation_by_token', (r) => r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(booking) }));
  await p.route('**/fonts.g*/**', (r) => r.abort());
  await p.goto('http://localhost:' + (process.env.PORT || 8766) + '/' + url, { waitUntil: 'networkidle' });
  await p.waitForTimeout(500);
  return { b, p };
}
const contact = (p) => p.evaluate(() => document.getElementById('contact').textContent);
const boxNote = (p) => p.evaluate(() => { const n = [...document.querySelectorAll('#box p.note')].pop(); return n ? n.textContent : null; });
const booking = (extra) => ({ date: '2026-11-18', time: '19:00', party: 2, name: '測試 先生', status: 'confirmed', display_name: '測試店',
  address: '測試地址', phone: '02-0000-0000', contact_note: zh, profile: prof, ...extra });

(async () => {
  const filled = { ...base, contact_note: zh, contact_note_i18n: i18n, profile: prof };
  for (const [lang, locale, want] of [['zh', 'zh-TW', zh], ['en', 'en-US', i18n.en], ['ja', 'ja-JP', i18n.ja]]) {
    const { b, p } = await open('index.html?s=shop&anim=0&lang=' + lang, locale, filled);
    check('訂位頁 ' + lang + '：顯示' + lang + '那份', await contact(p), want);
    await b.close();
  }
  {
    const { b, p } = await open('index.html?s=shop&anim=0&lang=ja', 'ja-JP', { ...filled, contact_note_i18n: { en: i18n.en } });
    check('訂位頁 ja：日文沒填 → 顯示中文', await contact(p), zh);
    await b.close();
  }
  {
    const { b, p } = await open('index.html?s=shop&anim=0&lang=en', 'en-US', { ...base, contact_note: zh, profile: prof });
    check('訂位頁 en：資料庫還沒更新（沒有這一欄）→ 顯示中文', await contact(p), zh);
    await b.close();
  }
  {
    const { b, p } = await open('index.html?s=shop&anim=0&lang=en', 'en-US', { ...filled, enabled: false });
    const c = await contact(p);
    check('訂位頁 en：暫停訂位時英文介紹＋暫停說明', c.startsWith(i18n.en + '\n\n') && c.length > i18n.en.length + 2, true);
    await b.close();
  }
  {
    const { b, p } = await open('index.html?s=shop&anim=0&lang=en', 'en-US', { ...filled, contact_note_i18n: { en: evil } });
    check('訂位頁：英文填了程式碼 → 照字面顯示', [await contact(p), await p.evaluate(() => !!window.__x || !!document.querySelector('#contact img'))], [evil, false]);
    await b.close();
  }
  {
    const { b, p } = await open('index.html?s=shop&anim=0&lang=en', 'en-US', { ...filled, contact_note_i18n: { en: '  \n ' } });
    check('訂位頁 en：英文只有空白 → 顯示中文', await contact(p), zh);
    await b.close();
  }
  for (const [lang, locale, extra, want, name] of [
    ['en', 'en-US', { contact_note_i18n: { en: ' \n ' } }, zh, '英文只有空白 → 中文'],
    ['en', 'en-US', { contact_note_i18n: i18n }, i18n.en, '英文有填 → 英文'],
    ['ja', 'ja-JP', { contact_note_i18n: { en: i18n.en } }, zh, '日文沒填 → 中文'],
    ['zh', 'zh-TW', { contact_note_i18n: i18n }, zh, '中文 → 中文'],
    ['en', 'en-US', {}, zh, '資料庫還沒更新 → 中文'],
  ]) {
    const { b, p } = await open('cancel.html?t=00000000-0000-4000-8000-000000000000&lang=' + lang, locale, filled, booking(extra));
    check('取消頁 ' + lang + '：' + name, await boxNote(p), want);
    await b.close();
  }
  // 店名回退跟訂位頁一樣：這個語言的大標 → 中文大標 → 訂位設定的店名
  for (const [title, want, name] of [
    [{ zh: '中文大標', en: 'English Title' }, 'English Title', '英文大標'],
    [{ zh: '中文大標' }, '中文大標', '沒英文大標 → 中文大標'],
    [{}, '測試店', '都沒填 → 訂位設定的店名'],
  ]) {
    const { b, p } = await open('cancel.html?t=00000000-0000-4000-8000-000000000000&lang=en', 'en-US', filled, booking({ profile: { ...prof, title } }));
    check('取消頁 en 店名：' + name, await p.evaluate(() => document.querySelector('#box .big').textContent), want);
    await b.close();
  }
  console.log(`\n${pass} PASS / ${fail} FAIL`);
  process.exit(fail ? 1 : 0);
})();
