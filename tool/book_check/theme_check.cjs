// 訂位頁配色（修改清單 #54，ops 0214）：店家選米白／墨綠／酒紅，訂位頁、我的訂位頁跟著換；沒選（兩家店）完全不變。
// 記在手機上，下次打開第一個畫面就是對的顏色；資料庫說沒選就換回黑金。
// 用法：先在 tool/book 開 `python3 -m http.server 8766`（或 PORT=），再 `node tool/book_check/theme_check.cjs`
// （CHROME=/usr/bin/google-chrome 用系統的 Chrome）
const { chromium } = require('playwright');
const port = process.env.PORT || 8766;
let pass = 0, fail = 0;
const check = (name, got, want) => { const y = JSON.stringify(got) === JSON.stringify(want); y ? pass++ : fail++; console.log((y ? 'PASS ' : 'FAIL ') + name + (y ? '' : '  got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want))); };
const tp = new Date(Date.now() + 8 * 3600e3).toISOString().slice(0, 10);
const avail = (theme) => JSON.stringify({
  display_name: '示範酒吧', enabled: true, max_party: 6, large_party_size: 4, address: '台北市示範路 1 號', phone: '02-1234-5678',
  days: [{ date: tp, closed: false, slots: [{ time: '19:00', left: 10 }] }],
  profile: Object.assign({ langs: ['zh'], title: { zh: '示範酒吧' }, intro: {}, info_rows: [] }, theme === undefined ? {} : { theme }),
});
const byToken = (theme) => JSON.stringify({
  slug: 'demo', display_name: '示範酒吧', date: tp, time: '19:00', party: 2, name: '王小明', status: 'booked', can_cancel: true, can_change: true,
  profile: Object.assign({ langs: ['zh'], title: { zh: '示範酒吧' } }, theme === undefined ? {} : { theme }),
});

async function open(b, page, body, { hold = false, ls = null } = {}) {
  const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, locale: 'zh-TW', timezoneId: 'Asia/Taipei' });
  if (ls) await ctx.addInitScript((kv) => { for (const [k, v] of Object.entries(kv)) localStorage.setItem(k, v); }, ls);
  const p = await ctx.newPage();
  await p.route('**/fonts.g*/**', (r) => r.abort());
  await p.route('**/rest/v1/rpc/**', (r) => (hold ? null : r.fulfill({ status: 200, contentType: 'application/json', body })));
  await p.goto(`http://localhost:${port}/${page}`, { waitUntil: hold ? 'domcontentloaded' : 'networkidle' });
  if (!hold) await p.waitForTimeout(300);
  return { ctx, p };
}
const state = (p) => p.evaluate(() => ({
  cls: [...document.documentElement.classList].filter((c) => c.startsWith('bt-')),
  meta: document.querySelector('meta[name="theme-color"]').content,
  bg: getComputedStyle(document.body).backgroundColor,
  ink: getComputedStyle(document.body).color,
  saved: localStorage.getItem('yc_bt:demo'),
}));

(async () => {
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});

  // 沒選（兩家店、還沒選的店）：跟原本一樣
  let { ctx, p } = await open(b, 'index.html?s=demo', avail(undefined));
  check('沒有配色這一格：黑金、什麼都不記', await state(p), { cls: [], meta: '#0A0A09', bg: 'rgb(10, 10, 9)', ink: 'rgb(242, 238, 230)', saved: null });
  await ctx.close();
  ({ ctx, p } = await open(b, 'index.html?s=demo', avail(null)));
  check('選了黑金（null）：黑金', (await state(p)).cls, []);
  await ctx.close();

  // 三種配色
  const want = { light: ['#F4EFE6', 'rgb(244, 239, 230)', 'rgb(30, 27, 22)'], forest: ['#111A16', 'rgb(17, 26, 22)', 'rgb(238, 240, 234)'], wine: ['#170D10', 'rgb(23, 13, 16)', 'rgb(243, 233, 230)'] };
  for (const [t, [meta, bg, ink]] of Object.entries(want)) {
    ({ ctx, p } = await open(b, 'index.html?s=demo', avail(t)));
    check(`${t}：訂位頁換色、記在手機上`, await state(p), { cls: ['bt-' + t], meta, bg, ink, saved: t });
    await p.screenshot({ path: `/tmp/book_theme_${t}.png`, fullPage: true });
    await ctx.close();
  }

  // 電腦：選好之後滑鼠還停在上面，日期、時段、稱謂要跟移開時一樣是金底黑字（2026-12-23：原本日期變黑底黑字、時段變金底金字）
  const look = (p, sel) => p.evaluate((q) => { const c = getComputedStyle(document.querySelector(q)); return [c.color, c.backgroundColor, c.backgroundImage]; }, sel);
  for (const t of [undefined, 'light', 'forest', 'wine']) {
    ({ ctx, p } = await open(b, 'index.html?s=demo', avail(t)));
    for (const [name, sel] of [['日期', '#cal button.cd'], ['時段', '#slots button.chip'], ['稱謂', '#titles button.chip']]) {
      await p.locator(sel).first().click(); await p.waitForTimeout(500);
      const over = await look(p, sel + '.on'); await p.mouse.move(2, 2); await p.waitForTimeout(400);
      check(`${t || '黑金'}：滑鼠停在選好的${name}上，字看得清楚`, over, await look(p, sel + '.on'));
    }
    await ctx.close();
  }

  // 不認得的配色 → 黑金
  ({ ctx, p } = await open(b, 'index.html?s=demo', avail('neon'), { ls: { 'yc_bt:demo': 'light' } }));
  check('不認得的配色：黑金、清掉記的', await state(p), { cls: [], meta: '#0A0A09', bg: 'rgb(10, 10, 9)', ink: 'rgb(242, 238, 230)', saved: null });
  await ctx.close();

  // 上次記的：資料庫還沒回來，第一個畫面就是米白
  ({ ctx, p } = await open(b, 'index.html?s=demo', '', { hold: true, ls: { 'yc_bt:demo': 'light' } }));
  check('上次記米白：資料庫還沒回來就是米白', (await state(p)).cls, ['bt-light']);
  await ctx.close();
  // 店家改回黑金：資料庫回來後換回黑金
  ({ ctx, p } = await open(b, 'index.html?s=demo', avail(null), { ls: { 'yc_bt:demo': 'light' } }));
  check('店家改回黑金：資料庫回來就換回', await state(p), { cls: [], meta: '#0A0A09', bg: 'rgb(10, 10, 9)', ink: 'rgb(242, 238, 230)', saved: null });
  await ctx.close();
  // 資料庫還沒更新（沒有 theme 這一格）：照資料庫（黑金）
  ({ ctx, p } = await open(b, 'index.html?s=demo', avail(undefined), { ls: { 'yc_bt:demo': 'wine' } }));
  check('資料庫還沒有配色欄：黑金', (await state(p)).cls, []);
  await ctx.close();
  // 別家店記的不會套過來
  ({ ctx, p } = await open(b, 'index.html?s=demo', '', { hold: true, ls: { 'yc_bt:other': 'wine' } }));
  check('別家店記的配色不會套過來', (await state(p)).cls, []);
  await ctx.close();

  // 我的訂位頁
  ({ ctx, p } = await open(b, 'cancel.html?t=00000000-0000-0000-0000-000000000000', byToken('wine')));
  check('我的訂位頁：酒紅', (await state(p)).cls, ['bt-wine']);
  await p.screenshot({ path: '/tmp/book_theme_cancel_wine.png', fullPage: true });
  await ctx.close();
  ({ ctx, p } = await open(b, 'cancel.html?t=00000000-0000-0000-0000-000000000000', byToken(undefined)));
  check('我的訂位頁：沒選＝黑金', (await state(p)).cls, []);
  await ctx.close();

  await b.close();
  console.log(`\n${pass} pass / ${fail} fail`);
  process.exit(fail ? 1 : 0);
})();
