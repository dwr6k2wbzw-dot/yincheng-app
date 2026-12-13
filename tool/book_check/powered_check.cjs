// 修改清單 #58：公版（建置時設 YC_SAAS）的訂位頁、我的訂位頁最下面一行「由掌櫃提供」；兩家店的頁面完全沒有這一行
// 用法：先在 tool/book 開 `python3 -m http.server 8766`（或 PORT=），再 `node tool/book_check/powered_check.cjs`
const { chromium } = require('playwright');
const port = process.env.PORT || 8766;
let pass = 0, fail = 0;
const check = (name, got, want) => { const y = JSON.stringify(got) === JSON.stringify(want); y ? pass++ : fail++; console.log((y ? 'PASS ' : 'FAIL ') + name + (y ? '' : '  got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want))); };
const avail = JSON.stringify({ name: '示範酒吧', slug: 'demo', enabled: true, slot_times: ['19:00'], days_ahead: 7, max_party: 6, closed_weekdays: [], special_days: [], usage: [] });

async function look(page, saas, lang, shot) {
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});
  const p = await b.newPage({ viewport: { width: 390, height: 844 }, locale: 'zh-TW', timezoneId: 'Asia/Taipei' });
  if (saas) await p.addInitScript(() => { window.YC_SAAS = 1; });
  await p.route('**/rest/v1/rpc/**', (r) => r.fulfill({ status: 200, contentType: 'application/json', body: r.request().url().includes('reservation_availability') ? avail : 'null' }));
  await p.route('**/fonts.g*/**', (r) => r.abort());
  await p.goto(`http://localhost:${port}/${page}${page.includes('?') ? '&' : '?'}lang=${lang}`, { waitUntil: 'networkidle' });
  await p.waitForTimeout(400);
  const r = await p.evaluate(() => { const e = document.getElementById('powered'); return { shown: !!e && !e.hidden && e.getClientRects().length > 0, text: e ? e.textContent : null, html: document.body.innerHTML.includes('掌櫃'), name: (document.querySelector('label[for=name]') || {}).textContent || null }; });
  if (shot) await p.screenshot({ path: shot, fullPage: true });
  await b.close();
  return r;
}

(async () => {
  for (const pg of ['index.html?s=demo', 'cancel.html?t=00000000-0000-0000-0000-000000000000']) {
    const two = await look(pg, false, 'zh');
    check(`${pg} 兩家店：看不到`, two.shown, false);
    check(`${pg} 兩家店：頁面裡沒有「掌櫃」`, two.html, false);
    const zh = await look(pg, true, 'zh', pg.startsWith('index') ? '/tmp/powered_zh.png' : null);
    check(`${pg} 公版中文`, [zh.shown, zh.text], [true, '由「掌櫃」提供的訂位頁']);
    const en = await look(pg, true, 'en');
    check(`${pg} 公版英文`, [en.shown, en.text], [true, 'Booking page by Zhanggui']);
    const ja = await look(pg, true, 'ja');
    check(`${pg} 公版日文`, [ja.shown, ja.text], [true, '予約ページ提供：掌櫃']);
    // GPT63U #13：公版的稱謂一定要選，標題寫出必填；兩家店照舊寫「姓名」
    if (pg.startsWith('index')) check(`${pg} 姓名標題`, [two.name, zh.name, en.name, ja.name], ['姓名', '姓名、稱謂（必填）', 'Name and title (required)', 'お名前・敬称（必須）']);
  }
  console.log(`\n${pass} pass / ${fail} fail`);
  process.exit(fail ? 1 : 0);
})();
