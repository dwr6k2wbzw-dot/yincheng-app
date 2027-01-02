// 掌燈平台後台（tool/seo/zg-admin.html）檢查：頁面原封不動打開，只把登入元件換成示範資料（tool/preview/zg_admin_mock.js）。
// 店家頁（2026-12-28 重排）：數字只算客戶、每家只列一次、要處理的順序和理由、分類／搜尋／排序、每家用了幾次 AI（跟明細加起來一樣）、
// 點進一家和返回、收著的區塊會記得、匯款開通送的參數、
// 需求單（2026-12-25）：張數、回覆送的參數、別人剛回過、寫到一半不會不見；
// 店名裡有程式碼不會被執行、讀不到時的畫面、極端資料在各種寬度不會超出去；加到 Dock 用的圖示是掌燈的。
// 用法：node tool/book_check/admin_check.cjs（在 repo 根目錄；CHROME= 可指定瀏覽器）
const { chromium } = require('playwright');
const fs = require('fs'), path = require('path');
const ROOT = path.join(__dirname, '..', '..');
const read = (f) => fs.readFileSync(path.join(ROOT, f));
const PAGE = read('tool/seo/zg-admin.html').toString(), MOCK = read('tool/preview/zg_admin_mock.js').toString();
let fail = 0;
const ok = (c, m, more) => { console.log((c ? '  ✓ ' : '  ✗ ') + m + (c || more === undefined ? '' : '　→ ' + JSON.stringify(more))); if (!c) fail++; };

(async () => {
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});
  // patch：在示範資料後面再跑一段程式，可以改店家清單（shops）；late：改需求單（tickets）；err：讓某個 rpc 回錯誤
  async function open(q, { w = 756, h = 896, patch = '', late = '', err = null, wait = '#ledger .list, #store h1, #tList .tk, #tList .state, #cList > *, #notAdmin:not([hidden]), #retry' } = {}) {
    let mock = MOCK.replace('  function shopOf(id)', `  ${patch}\n  function shopOf(id)`);
    if (late) mock = mock.replace('  function replyTicket(p)', () => `  ${late}\n  function replyTicket(p)`);
    if (err) mock = mock.replace('var rpc = function (name, p) {', `var rpc = function (name, p) { if (name === '${err[0]}') return Promise.resolve({ data: null, error: ${JSON.stringify(err[1])} });`);
    const ctx = await b.newContext({ viewport: { width: w, height: h }, locale: 'zh-TW', timezoneId: 'Asia/Taipei', reducedMotion: 'reduce' });
    const p = await ctx.newPage(); p.errs = [];
    p.on('pageerror', (e) => p.errs.push(String(e)));
    await ctx.route('**/*', (r) => {
      const u = new URL(r.request().url());
      if (u.pathname.endsWith('supabase.min.js')) return r.fulfill({ contentType: 'text/javascript', body: mock });
      if (u.hostname === 'admin.test' && u.pathname === '/zg-admin.html') return r.fulfill({ contentType: 'text/html; charset=utf-8', body: PAGE });
      return r.fulfill({ status: 404, body: '' });
    });
    await p.goto('http://admin.test/zg-admin.html' + q);
    await p.waitForSelector(wait);
    return p;
  }
  const rows = (p) => p.$$eval('#ledger tr[data-id]', (t) => t.map((x) => x.querySelector('.who').textContent));
  const each = (p, s) => p.$$eval(s, (x) => x.map((e) => e.textContent));
  const cell = (p, id, c) => p.textContent(`#ledger tr[data-id="${id}"] .${c}`);
  const ready = (p) => p.waitForFunction(() => document.getElementById('dAct') && !/讀取中/.test(document.getElementById('store').textContent));
  const text = (p, s) => p.textContent(s);
  // 超出畫面左右的東西（頁面設了 overflow-x: clip，看 scrollWidth 量不到）：一個一個量元素和字；
  // 已經用「…」收起來的、可以左右滑的分類列不算。清單每一列再量：不同格的字有沒有疊在一起
  const wide = (p) => p.evaluate(() => {
    const out = [], clipped = (e) => { for (; e && e !== document.body; e = e.parentElement) if (getComputedStyle(e).overflowX !== 'visible' || e.matches('.vh, svg')) return true; return false; };
    const w = document.createTreeWalker(document.body, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT);
    for (let n = w.nextNode(); n; n = w.nextNode()) {
      const el = n.nodeType === 1 ? n : n.parentElement; let rs;
      if (n.nodeType === 1) rs = [n.getBoundingClientRect()]; else { const r = document.createRange(); r.selectNodeContents(n); rs = [...r.getClientRects()]; }
      if (rs.some((x) => x.width && (x.right > innerWidth + 1 || x.left < -1)) && !clipped(n.nodeType === 1 ? el.parentElement : el)) out.push(el.tagName + '.' + el.className + ' ' + el.textContent.slice(0, 30));
    }
    document.querySelectorAll('.list tr[data-id]').forEach((tr) => {
      const box = [...tr.cells].map((td) => { const l = [], t = document.createTreeWalker(td, NodeFilter.SHOW_TEXT); for (let n = t.nextNode(); n; n = t.nextNode()) if (!n.parentElement.closest('.vh')) { const r = document.createRange(), cut = getComputedStyle(n.parentElement).overflowX !== 'visible'; r.selectNodeContents(n); l.push(...[...(cut ? n.parentElement : r).getClientRects()].filter((x) => x.width)); } return l; });
      box.forEach((a, i) => box.slice(i + 1).forEach((c) => a.forEach((x) => c.forEach((y) => { if (x.left < y.right - 1 && y.left < x.right - 1 && x.top < y.bottom - 3 && y.top < x.bottom - 3) out.push('字疊在一起 ' + tr.textContent.slice(0, 40)); }))));
    });
    return out.slice(0, 5);
  });

  console.log('店家頁：數字、要處理、清單');
  {
    const p = await open('');
    const figs = await each(p, '#figs .v'), subs = await each(p, '#figs .s');
    ok(figs.join() === '9家,7家,819次,NT$1,680', '四個數字只算客戶（同一個老闆兩家店的月費算一次）', figs);
    ok(subs.join() === '試用 5・付費 2・到期 2,2 家沒動,額度外 97 次,2 家店付費，照月價算', '數字下面各一句話', subs);
    const g = await p.$$eval('#ledger table:first-of-type tbody', (x) => x.map((t) => [t.querySelector('h2').textContent, ...[...t.querySelectorAll('tr[data-id]')].map((r) => r.querySelector('.who').textContent + '｜' + r.querySelector('.why').textContent)]));
    ok(g.length === 2 && g[0][0] === '要處理5 家' && g[1][0] === '其他店家4 家', '分成要處理、其他店家', g.map((x) => x[0]));
    const todo = g[0].slice(1);
    ok(todo.map((t) => t.split('｜')[0]).join() === '日光早午餐,海線小吃,木棉小館 中山北路旗艦店,小巷麵包坊,晚安滷味', '要處理照急的排：過期、到期沒付、快到期、還沒開始用、沒動', todo);
    ok(/付到 .+，已經過期$/.test(todo[0]) && /試用 .+到期，還沒開通$/.test(todo[1]) && /試用剩 5 天，.+到期$/.test(todo[2]) && /加入 2 天還沒開始用・試用剩 58 天$/.test(todo[3]) && /11 天沒動・試用剩 31 天$/.test(todo[4]), '每一家寫出為什麼，還沒到期的也寫試用剩幾天', todo);
    ok(!(await text(p, '#board')).includes('還沒付費'), '不寫「還沒付費」：可能已經匯了，系統只知道還沒開通');
    const all = await rows(p);
    ok(all.length === 9 && new Set(all).size === 9 && !all.some((n) => /測試|我的小店/.test(n)), '每一家只列一次，平常不列自己和測試的店', all);
    ok(/點單/.test(await cell(p, 's-coast', 'c-fn')) && !/訂位/.test(await cell(p, 's-coast', 'c-fn')) && /還沒用/.test(await cell(p, 's-alley', 'c-use')), '最近用過的功能：早餐店寫點單、不寫訂位；還沒用的寫還沒用', await cell(p, 's-coast', 'c-fn'));
    ok(!(await each(p, '#ledger .c-fn')).some((t) => /網路訂位/.test(t)), '網路訂位算在訂位裡，不重複寫');
    {
      // 清單寫的「三個＋另 N 項」跟單店頁用過的功能對得起來（北風酒吧每一項都是 7 天內用過的）
      const n = 3 + +(await text(p, '#ledger tr[data-id="s-north"] .c-fn .slim')).replace(/[^\d]/g, ''), q = await open('?s=s-north'); await ready(q);
      ok((await q.$$('.mods li')).length === n && /^訂位.+173 筆其中網路訂位 121 筆/.test(await text(q, '.mods li')) && !(await each(q, '.mods li')).some((t) => t.startsWith('網路訂位')), '兩頁算的功能一樣多，網路訂位寫在訂位下面', [n, await each(q, '.mods li')]);
      await q.context().close();
    }
    {
      // 手機沒有表頭：每一行自己寫清楚
      const m = await open('', { w: 390 }), vis = (id) => m.$eval(`#ledger tr[data-id="${id}"]`, (r) => r.innerText.replace(/\s+/g, ' '));
      ok(/40 分鐘前操作/.test(await vis('s-north')) && /近 7 天 154 次：訂位、營收、支出/.test(await vis('s-north')) && /這個月 AI 92 次 額度外 52 次/.test(await vis('s-north')) && /還沒用 這個月 AI 0 次/.test(await vis('s-alley')), '手機上寫出「近 7 天」「這個月 AI」', [await vis('s-north'), await vis('s-alley')]);
      await m.context().close(); ok(!/近 7 天|這個月 AI/.test(await p.$eval('#ledger tr[data-id="s-north"]', (r) => r.innerText)), '電腦上有表頭，不重複寫');
    }
    // 自己和測試的店：收在最下面
    ok((await text(p, '[data-own]')) === '自己和測試的店3 家這個月 AI 96 次', '最下面寫自己和測試的店有幾家、用了幾次 AI', await text(p, '[data-own]'));
    await p.click('[data-own]');
    ok((await rows(p)).length === 12 && (await each(p, '#ledger .badge')).sort().join() === '新,測試,測試,自己', '按了才列，標出測試、自己');
    ok((await text(p, '#figs .v')) === '9家' && p.url().includes('own=1'), '列出來也不會改到上面的數字');
    await p.goto('http://admin.test/zg-admin.html'); await p.waitForSelector('#ledger .list'); ok((await rows(p)).length === 12, '下次打開還是列著');
    await p.click('[data-own]'); ok((await rows(p)).length === 9 && !p.url().includes('own='), '再按一次收起來');
    // 分類、排序、搜尋
    await p.selectOption('#flt', 'paid');
    ok((await rows(p)).join() === '豐年牛肉麵 二店,豐年牛肉麵 一店' && p.url().includes('f=paid'), '分類：已付費兩家，網址記著', await rows(p));
    await p.selectOption('#flt', 'all'); await p.selectOption('#sort', 'due');
    ok((await rows(p))[0] === '木棉小館 中山北路旗艦店' && !(await p.$('#ledger h2')), '排序：最快到期的在最前面，一路排下去不分組', await rows(p));
    ok((await p.$$eval('#ledger tr[data-id]', (t) => t.filter((r) => r.querySelector('.seal')).map((r) => r.querySelector('.who').textContent))).sort().join() === todo.map((t) => t.split('｜')[0]).sort().join(), '換了排序，要處理的前面還是有紅點');
    await p.selectOption('#sort', 'new'); ok(/加入$/.test(await cell(p, 's-river', 'why')) && (await rows(p))[0] === '小巷麵包坊', '最新加入：寫出哪天加入', await cell(p, 's-river', 'why'));
    await p.selectOption('#sort', 'todo');
    await p.fill('#q', 'zg-test'); await p.waitForTimeout(300);
    ok((await rows(p)).sort().join() === ['測試咖啡廳', '測試餐廳'].sort().join(), '用 Email 搜尋，沒列出來的測試店也找得到', await rows(p));
    await p.fill('#q', '沒有這家'); await p.waitForTimeout(300);
    ok((await text(p, '#ledger')).includes('找不到「沒有這家」'), '找不到會說');
    await p.click('[data-reset]'); ok((await rows(p)).length === 9, '看全部店家');
    // 複製 Email：不會順便打開那一家
    await p.context().grantPermissions(['clipboard-read', 'clipboard-write']).catch(() => {});
    await p.click('#ledger tr[data-id="s-sun"] [data-copy]:visible'); ok(!p.url().includes('s=') && await p.isVisible('#board'), '按「複製 Email」不會打開那一家');
    ok(!p.errs.length, '沒有程式錯誤', p.errs);
    await p.context().close();
  }
  {
    // 從哪裡來（0392）：上面一行加總只算客戶、沒有紀錄的排最後；單店頁寫從哪裡來；代號沒列到、剛好是程式內建的名字都照原樣寫；讀不到就不寫
    let p = await open('');
    ok((await text(p, '#src')) === '9 家客戶從哪裡來：IG 2、臉書 1、YouTube 1、沒有紀錄 5', '從哪裡來：加總只算客戶、寫出一共幾家', await text(p, '#src'));
    await p.context().close();
    for (const [id, want] of [['s-river', /加入，從 IG 來$/], ['s-braise', /加入，從臉書來$/], ['s-kapok', /加入$/]]) {
      p = await open('?s=' + id); const t = await text(p, '.smeta span:nth-child(2)'); ok(want.test(t), '單店頁：' + t, t); await p.context().close();
    }
    p = await open('', { patch: "window.zgSrc = { 's-river': 'constructor', 's-north': '<img src=x onerror=window.bad=1>' };" });
    ok((await text(p, '#src')) === '9 家客戶從哪裡來：constructor 1、<img src=x onerror=window.bad=1> 1、沒有紀錄 7' && !(await p.evaluate('window.bad')), '沒列到的代號照原樣寫，不會被執行', await text(p, '#src'));
    await p.context().close();
    p = await open('', { err: ['platform_admin_sources', { code: 'PGRST202', message: 'no function' }] });
    ok(!(await p.isVisible('#src')) && (await rows(p)).length === 9 && !p.errs.length, '資料庫還沒有 0392：那一行不出現，其他照常', p.errs);
    await p.context().close();
    p = await open('', { err: ['platform_admin_sources', { code: '57014', message: 'timeout' }] });
    ok(/讀不到/.test(await text(p, '#src')) && await p.isVisible('#src') && (await rows(p)).length === 9 && !p.errs.length, '讀不到會說，不會看起來像都沒有紀錄', await text(p, '#src'));
    await p.context().close();
  }
  {
    // 店名叫「實測店」、Email 看不出是測試的，也要當成測試用的店（2026-12-22 正式資料真的有一家，被算成客戶）
    let p = await open('', { patch: "shops[0].name = '實測店 0901';" });
    ok((await text(p, '#figs .v')) === '8家' && (await text(p, '[data-own]')).includes('4 家') && !(await rows(p)).includes('實測店 0901'), '「實測」的店也算測試用的，不算客戶、不列進要處理', [await text(p, '#figs .v'), await rows(p)]);
    await p.context().close();
    // 店很少的時候不放搜尋和排序；沒有要處理的就不分組
    p = await open('', { patch: "shops = shops.filter(function (s) { return ['s-north', 's-river', 's-t1'].indexOf(s.id) >= 0; });" });
    ok(await p.isHidden('#tools') && !(await p.$('#ledger h2')) && (await text(p, '#ledger .calm')) === '目前沒有要處理的店家。' && (await rows(p)).length === 2, '只有兩家、都不用處理：不放搜尋列、不分組，寫目前沒有要處理的');
    await p.click('[data-own]'); ok(await p.isHidden('#tools') && (await rows(p)).length === 3, '打開自己和測試的店，上面不會多一列、把畫面往下推'); await p.context().close();
  }

  console.log('每家店用了幾次 AI（ops 0385）');
  {
    const p = await open('');
    const want = await p.evaluate(async () => (await window.supabase.createClient().rpc('platform_admin_ai_usage')).data);
    const got = await p.$$eval('#ledger tr[data-id]', (t) => t.map((r) => [r.dataset.id, +r.querySelector('.ai b').textContent.replace(/,/g, '')]));
    ok(got.every(([id, n]) => n === ((want.stores[id] || {}).used || 0)) && got.reduce((a, x) => a + x[1], 0) === 819, '清單每一家的次數照資料庫，加起來等於上面那個數字', got);
    ok((await text(p, '#ledger thead')).includes('每家上限 600 次') && (await cell(p, 's-alley', 'c-ai')).includes('0 次') && (await cell(p, 's-braise', 'c-ai')).includes('0 次'), '沒用過的寫 0 次');
    ok((await cell(p, 's-beef1', 'c-ai')).includes('剩 88 次') && (await p.$$('#ledger .meter.warn')).length === 1, '用到八成才變色、寫剩幾次', await cell(p, 's-beef1', 'c-ai'));
    const extra = await p.$$eval('#ledger tr[data-id]', (t) => t.map((r) => [r.dataset.id, +((r.querySelector('.c-ai .sub') || {}).textContent || '0').replace(/[^\d]/g, '')]));
    ok(extra.every(([id, n]) => n === ((want.stores[id] || {}).line || 0) + ((want.stores[id] || {}).help || 0)) && extra.reduce((a, x) => a + x[1], 0) === 97 && (await cell(p, 's-north', 'c-ai')).endsWith('額度外 52 次'), '額度外、還是平台付錢的（LINE 助理＋問怎麼用）加在一起寫，合計跟上面一樣', extra);
    await p.selectOption('#sort', 'ai'); const n = await p.$$eval('#ledger tr[data-id] .ai b', (x) => x.map((e) => +e.textContent));
    ok(n[0] === 512 && n.every((x, i) => !i || x <= n[i - 1]) && p.url().includes('o=ai'), '排序：AI 用最多', n);
    await p.click('#ledger tr[data-id="s-north"] .who'); await ready(p);
    ok(/^92 \/ 600 次還剩 508 次最近一次/.test(await text(p, '.aibig')), '單店頁寫用了幾次、還剩幾次', await text(p, '.aibig'));
    const t = await p.$$eval('.aibig ~ .tbl tr', (r) => r.map((x) => [...x.cells].map((c) => c.textContent))), at = t.findIndex((r) => r[0] === '合計'), sum = (i) => t.slice(1, at).reduce((a, r) => a + parseInt(r[i], 10), 0);
    ok(sum(1) === 92 && sum(2) === 68 && t[at].slice(1).join() === '92 次,68 次', '用在哪些功能，加起來等於合計（這個月、上個月）', t);
    ok(t.some((r) => r[0] === '用講的改訂位' && r[1] === '0 次' && r[2] === '2 次'), '上個月有用、這個月沒用的也列');
    // 上個月才加入的不是整個月，不能直接比：表頭寫哪天加入；這個月才加入的寫還沒加入
    const joined = await p.evaluate(async () => { const x = (await window.supabase.createClient().rpc('platform_admin_overview')).data.stores, t = (v) => new Date(new Date(v).getTime() + 288e5), m = (v) => v.getUTCFullYear() * 12 + v.getUTCMonth();
      return x.map((s) => { const c = t(s.created_at), n = m(t(Date.now())) - m(c); return [s.id, '上個月' + (n === 1 ? `${c.getUTCMonth() + 1}/${c.getUTCDate()} 加入` : n < 1 ? '還沒加入' : '')]; }); });
    for (const id of ['s-river', 's-north', 's-sun']) {
      const j = await open('?s=' + id); await ready(j); const th = await text(j, '.aibig ~ .tbl th:last-child'), w = joined.find((x) => x[0] === id)[1];
      ok(th === w && (await text(j, '#d-money th:last-child')) === w, `${id}：上個月那一欄寫「${w}」`, th); await j.context().close();
    }
    ok(t.slice(at + 1).map((r) => r.join()).join('｜') === '額度外，還是平台付錢｜LINE 助理,40 次,11 次｜問小燈 App 怎麼用,12 次,5 次｜店家自己付錢｜店家接自己的 AI,35 次,0 次', '不算額度的分開列，寫出誰付錢', t.slice(at + 1));
    await p.context().close();
    let q = await open('?s=s-north', { patch: '', late: "AI_MANY['s-north'] = 600;" }); await ready(q);
    ok((await text(q, '.aibig')).includes('已用完，下個月 1 號才能再用') && !!(await q.$('.aibig ~ .meter.warn')), '用完了會寫'); await q.context().close();
    q = await open('?s=s-alley'); await ready(q); ok((await text(q, '#store')).includes('問小燈 App 怎麼用') || (await text(q, '#store')).includes('都沒用過平台的 AI'), '沒用過 AI 的店，單店頁會說'); await q.context().close();
    // 認不得的新功能歸「其他」，合計還是對得起來
    q = await open('?s=s-north', { late: "var au = aiUsage; aiUsage = function () { var r = au(); r.stores['s-north'].by.brand_new = [8, 0]; r.stores['s-north'].used += 8; return r; };" }); await ready(q);
    ok(/其他8 次/.test(await text(q, '.aibig ~ .tbl')) && (await text(q, '.aibig')).startsWith('100 /'), '之後新增的 AI 功能先歸「其他」，合計不會少'); await q.context().close();
    // 資料庫還沒有 0385、或讀不到：寫「讀不到」，不能當成 0；其他照常
    for (const e of [{ code: 'PGRST202', message: 'x' }, { code: 'XX000', message: '逾時' }]) {
      q = await open('', { err: ['platform_admin_ai_usage', e] });
      ok((await each(q, '#figs .v'))[2] === '讀不到' && (await cell(q, 's-north', 'c-ai')).includes('讀不到') && (await rows(q)).length === 9 && (await each(q, '#figs .v'))[0] === '9家', 'AI 次數讀不到就寫讀不到，其他照常（' + e.code + '）');
      await q.selectOption('#sort', 'ai'); await q.click('#ledger tr[data-id="s-north"] .who'); await ready(q);
      ok((await text(q, '#store')).includes('讀不到 AI 次數') && (await text(q, '#dAct')).includes('最近 30 天有') && !q.errs.length, '單店頁也一樣', q.errs); await q.context().close();
    }
  }

  console.log('一家店：點進去、返回');
  {
    const p = await open('');
    await p.evaluate(() => window.scrollTo(0, 500)); const y = await p.evaluate(() => scrollY);
    await p.click('#ledger tr[data-id="s-north"] .c-use'); await ready(p);
    ok(p.url().includes('s=s-north') && (await text(p, '#sName')) === '北風酒吧' && await p.evaluate(() => scrollY) === 0, '點那一列進去，從最上面開始看');
    ok(/試用剩 22 天.+開始，.+到期/.test(await text(p, '.sstat')) && (await text(p, '.shead')).includes('north@example.com'), '最上面寫現在的狀態和老闆 Email', await text(p, '.shead'));
    ok((await text(p, '#dAct')).includes('最近 30 天有') && (await p.$$('#dAct .day')).length === 30, '30 天的操作');
    ok(await p.isHidden('#d-money') && /^這個月營收 NT\$[\d,]+$/.test(await text(p, '#p-money')) && /^這個月 \d+ 組$/.test(await text(p, '#p-book')) && (await text(p, '#p-staff')) === '正職 3 位、兼職 3 位', '營運數字、訂位、人力平常收著，右邊寫最重要的一個數字', await each(p, '.peek'));
    await p.click('[data-fold="money"] summary');
    const money = await text(p, '#d-money');
    ok(await p.isVisible('#d-money') && ['營收', '來客', '客單', '進貨', '成本率', '租金', '人事', '其他支出', '粗估損益'].every((k) => money.includes(k)), '打開：這個月和上個月並排，項目都在');
    ok((await p.$$('#d-money .hbars')).length === 2 && (await text(p, '#d-book')).includes('接下來 7 天') && (await text(p, '#d-staff')).includes('這個月排班'), '營收走勢、訂位、人力都有');
    ok(!(await text(p, '#d-staff')).includes('AI'), 'AI 只寫在一個地方');
    await p.goBack(); await p.waitForSelector('#ledger .list');
    ok(!p.url().includes('s=') && await p.evaluate(() => scrollY) === y, '按上一頁回到清單原本的位置');
    await p.click('#ledger tr[data-id="s-river"] .who'); await ready(p);
    ok(await p.isVisible('#d-money') && await p.isHidden('#d-book'), '換一家看，上次打開的那一塊還是打開的');
    await p.click('[data-fold="money"] summary'); await p.click('[data-back]'); await p.waitForSelector('#ledger .list');
    ok(!p.url().includes('s='), '「所有店家」回清單');
    await p.click('#ledger tr[data-id="s-north"] .who'); await ready(p); ok(await p.isHidden('#d-money'), '收起來的也記得');
    await p.context().close();
    const q = await open('?s=s-river'); await q.click('[data-back]'); await q.waitForSelector('#ledger .list');
    ok((await rows(q)).length === 9 && !q.url().includes('s='), '直接開某一家的網址，也回得到清單');
    await q.context().close();
    const c = await open('?s=s-coast'); await ready(c);
    ok((await text(c, '[data-fold="book"] h2')) === '點單' && /486 張單/.test(await text(c, '#p-book')) && /486 張/.test(await text(c, '#d-book')) && /798 張/.test(await text(c, '#d-book')) && !/訂位/.test(await text(c, '#d-book')), '早餐店那一頁寫這個月、上個月點了幾張，不寫訂位', await text(c, '#d-book'));
    await c.context().close();
    const br = await open('?s=s-braise'); await ready(br);
    ok((await text(br, '#d-book')).includes('還沒點過單'), '還沒開始點單的早餐店：寫還沒點過單', await text(br, '#d-book'));
    await br.context().close();
    const n = await open('?s=nope'); ok((await text(n, '#store')).includes('找不到這家店'), '店已經不在了會說'); await n.context().close();
  }

  console.log('收到匯款，開通');
  {
    const p = await open('?s=s-beef1'); let said = [], answer = false;
    p.on('dialog', (d) => { said.push(d.message()); answer ? d.accept() : d.dismiss(); });
    const calls = () => p.evaluate(() => window.zgAdminCalls);
    ok(await p.isHidden('#pay-s-beef1'), '平常收著');
    await p.click('[data-payform]');
    ok((await text(p, '.payform')).includes('另外 1 家店會一起開通'), '寫出同一個老闆的店會一起開通');
    const plans = await p.$$eval('[data-plus]', (x) => x.map((e) => e.textContent));
    ok(plans.join() === '再一個月NT$1,680,再三個月NT$4,710,再一年NT$18,180', '三種付法各要收多少：兩家店，分店每月 690 照月數算、不打折', plans);
    const days = []; for (const n of [1, 3, 12]) { await p.click(`[data-plus="${n}"]`); days.push(await p.inputValue('#pd-s-beef1')); }
    ok(days.every((v, i) => !i || (new Date(v) - new Date(days[i - 1])) / 864e5 > 50) && Math.round((new Date(days[1]) - new Date(days[0])) / 864e5 / 30.4) === 2, '再一個月、再三個月、再一年：日期跟著往後', days);
    await p.fill('#pd-s-beef1', '2020-01-01'); await p.click('[data-activate]');
    ok((await text(p, '#pm-s-beef1')).includes('不能比今天早') && !(await calls()).length, '過去的日期不送');
    await p.click('[data-plus="12"]'); const day = await p.inputValue('#pd-s-beef1');
    await p.click('[data-activate]'); ok(said.length === 1 && !(await calls()).length, '確認時按取消就不送');
    answer = true; await p.fill('#pn-s-beef1', ' 匯款 1680 '); await p.click('[data-activate]');
    await p.waitForFunction(() => /已開通到/.test((document.querySelector('.paymsg') || {}).textContent));
    const c = (await calls())[0];
    ok(c.p_store === 's-beef1' && c.p_paid_through === day && c.p_note === '匯款 1680', '送出店、付到哪天、備註', c);
    ok((await text(p, '.sstat')).includes('已付費') && (await text(p, '#sName')).includes('一店'), '開通後留在這一家，狀態換新的');
    await p.context().close();
    const s = await open('?s=s-x', { patch: "shops.push(shop('x','申請刪除的店','bar','x',9,{a:2,set:{delete_after:iso(now+20*d)}}));" });
    ok(!(await s.$('[data-payform]')) && (await text(s, '.sstat')).includes('申請刪除'), '申請刪除中的不能開通'); await s.context().close();
    // 匯款客戶沒有自動扣款：付到那天過了寫「付費到期」，不寫「扣款失敗」
    const e = await open('?s=s-sun'); ok(/^付費到期/.test(await text(e, '.sstat')) && !(await text(e, '#store')).includes('扣款失敗') && !!(await e.$('.btn.primary[data-payform]')), '付到那天過了：寫付費到期，開通的按鈕是金色', await text(e, '.sstat')); await e.context().close();
  }

  console.log('這是我自己的店');
  {
    const p = await open(''); const calls = () => p.evaluate(() => window.zgAdminCalls);
    await p.click('#ledger tr[data-id="s-river"] .who'); await p.waitForSelector('#ownBox button');
    ok((await text(p, '#ownBox')) === '算這是我自己的店', '店家資料寫算客戶，旁邊可以按「這是我自己的店」');
    await p.click('#ownBox button'); await p.waitForFunction(() => /改回客戶/.test(document.getElementById('ownBox').textContent));
    let c = (await calls())[0];
    ok(c.p_store === 's-river' && c.p_own === true && (await text(p, '#sName')).includes('自己') && (await text(p, '#ownBox')).startsWith('不算，你自己的店'), '標了馬上寫不算，店名旁邊有「自己」', c);
    await p.click('[data-back]'); await p.waitForSelector('#ledger .list');
    ok((await text(p, '#figs .v')) === '8家' && (await text(p, '[data-own]')).includes('4 家') && !(await rows(p)).includes('河岸咖啡'), '回到清單，數字和清單都換了', [await text(p, '#figs .v'), await rows(p)]);
    await p.click('#refresh'); await p.waitForFunction(() => !document.getElementById('refresh').disabled);
    ok((await text(p, '#figs .v')) === '8家', '重新整理之後還記得');
    await p.click('[data-own]'); await p.click('#ledger tr[data-id="s-river"] .who'); await p.waitForSelector('#ownBox button'); await p.click('#ownBox button');
    await p.waitForFunction(() => document.getElementById('ownBox').textContent === '算這是我自己的店'); c = (await calls())[1];
    await p.click('[data-back]'); await p.waitForSelector('#ledger .list');
    ok(c.p_own === false && (await text(p, '#figs .v')) === '9家', '可以改回客戶');
    await p.context().close();
    const t = await open('?s=s-beef1'); await t.waitForSelector('#ownBox button');
    ok((await text(t, '#ownBox')).includes('這 2 家是我自己的店'), '同一個老闆有兩家，寫清楚會一起標');
    await t.click('#ownBox button'); await t.waitForFunction(() => /改回客戶/.test(document.getElementById('ownBox').textContent)); await t.click('[data-back]'); await t.waitForSelector('#ledger .list');
    const f = await t.$$eval('#figs .v', (x) => x.map((e) => e.textContent)); ok(f[0] === '7家' && f[3] === 'NT$0', '兩家一起不算，每月收入也扣掉', f);
    await t.context().close();
    for (const [id, want] of [['s-mine', '不算，你自己的店'], ['s-t1', '不算，測試用的店']]) {
      const m = await open('?s=' + id); ok((await text(m, '#ownBox')).trim() === want && !(await m.$('#ownBox button')), '本來就認得的只寫明，不出現按鈕：' + want); await m.context().close();
    }
    let q = await open('?s=s-river', { err: ['platform_admin_set_own', { code: 'XX000', message: '逾時' }] }); await q.click('#ownBox button');
    await q.waitForFunction(() => /沒有存成功/.test(document.getElementById('ownBox').textContent));
    ok(!(await text(q, '#sName')).includes('自己') && await q.isEnabled('#ownBox button'), '沒存成會說，還是算客戶、可以再按一次'); await q.context().close();
    q = await open('?s=s-river', { err: ['platform_admin_own_orgs', { code: 'PGRST202', message: 'x' }] });
    ok((await text(q, '#ownBox')) === '算' && (await text(q, '.sstat')).includes('試用剩'), '資料庫還沒有這個功能時，其他照常、不出現按鈕'); await q.context().close();
    q = await open('', { err: ['platform_admin_own_orgs', { code: 'XX000', message: '逾時' }] });
    ok((await text(q, '#ledger')).includes('讀不到資料'), '記號讀不到就不顯示數字，不會把自己的店算成客戶'); await q.context().close();
  }

  console.log('商圈、讀不到、不是管理者');
  {
    const p = await open(''); await p.waitForFunction(() => document.getElementById('repCount').textContent === '3');
    ok(true, '商圈待處理的件數寫在上面');
    await p.click('[data-view="community"]'); await p.waitForSelector('#cList .rep');
    ok((await p.$$('#cList .rep')).length === 3 && p.url().includes('p=community'), '切到商圈');
    ok(!(await p.isVisible('#cList .before div')), '改之前的內容先收著');
    await p.click('#cList .before summary');
    ok((await text(p, '#cList .before')).includes('先匯訂金到我的帳戶'), '改過的貼文，點開看得到改之前寫什麼（0359）');
    await p.click('[data-view="stores"]'); await p.waitForSelector('#ledger .list'); ok((await rows(p)).length === 9 && !p.url().includes('p='), '切回店家');
    await p.goBack(); await p.waitForSelector('#cList .rep'); ok(await p.isHidden('#board'), '上一頁回到商圈');
    await p.context().close();
    let q = await open('', { err: ['platform_admin_overview', { code: '42501', message: '只有平台管理者能看所有店家' }] });
    ok(await q.isHidden('#board') && await q.isVisible('#notAdmin'), '不是管理者就看不到店家'); await q.context().close();
    q = await open('', { err: ['platform_admin_overview', { code: 'XX000', message: '連線中斷' }] });
    ok((await text(q, '#ledger')).includes('連線中斷') && await q.isVisible('#retry'), '讀不到寫原因、可以再試一次'); await q.context().close();
    q = await open('?s=s-north', { err: ['platform_admin_store_more', { code: 'PGRST202', message: 'x' }] }); await ready(q);
    ok((await text(q, '#d-money')).includes('營收') && (await text(q, '#d-staff')).includes('讀不到') && (await text(q, '#p-staff')) === '讀不到', '只有一部分讀不到時，讀得到的照樣顯示'); await q.context().close();
    q = await open('?s=s-north', { err: ['platform_admin_store_detail', { code: 'XX000', message: '逾時' }] }); await q.waitForFunction(() => /讀不到明細/.test(document.getElementById('dAct').textContent));
    ok((await text(q, '.sstat')).includes('試用剩') && (await text(q, '.aibig')).includes('92') && (await each(q, '.peek')).join() === '讀不到,讀不到,讀不到', '明細讀不到，狀態和 AI 次數照樣看得到'); await q.context().close();
  }

  console.log('需求單：看、回覆（老闆 2026-12-25）');
  {
    const p = await open(''); const calls = () => p.evaluate(() => window.zgAdminCalls);
    const tabs = () => p.$$eval('#tTabs .tab', (t) => t.map((x) => x.textContent).join());
    const titles = () => p.$$eval('#tList .tk h2', (t) => t.map((x) => x.textContent));
    await p.waitForFunction(() => document.getElementById('tkCount').textContent === '2');
    ok(true, '店家頁上面就看得到有 2 張還沒回（回覆過「收到了」的不算）');
    await p.click('[data-view="tickets"]'); await p.waitForSelector('#tList .tk');
    ok(p.url().includes('p=tickets') && await p.isHidden('#board') && (await tabs()) === '待回覆2,處理中2,結案1', '三個分頁的張數', await tabs());
    const first = await text(p, '#tList .tk');
    ok(['功能', '河岸咖啡', '阿哲', '從「訂位」送的', '候位的客人想要先留電話', '現在都用紙本記'].every((x) => first.includes(x)) && !first.includes('等了'), '一張單寫得出哪家店、誰送的、從哪一頁、寫了什麼', first);
    ok((await text(p, '#tList .tk:nth-child(2)')).includes('等了 3 天'), '放了兩天以上的寫等了幾天');
    const form = '#tList .tk:nth-child(1) form';
    await p.click(form + ' .btn');
    ok((await text(p, form + ' .paymsg')) === '寫幾句，或選一個狀態' && !(await calls()).length, '什麼都沒寫就按：不送、說要做什麼');
    await p.click(form + ' label:has([value="planned"])');
    ok((await text(p, form + ' .note')) === '店家的小鈴鐺會寫「需求單：排進待辦了」' && /排進下個月/.test(await p.getAttribute(form + ' textarea', 'placeholder')), '選了狀態，下面寫店家會看到什麼');
    await p.fill(form + ' textarea', ' 收到，排進一月，做好再通知你。 ');
    // 打到一半切走再回來、重新整理，都還在
    await p.click('[data-tview="doing"]'); ok((await titles()).join() === '盤點可以掃條碼,每天收店想看一張今天的總結', '處理中：排進待辦的、回覆「收到了」的', await titles());
    await p.click('[data-tview="open"]'); await p.click('#refresh'); await p.waitForFunction(() => !document.getElementById('refresh').disabled);
    ok((await p.inputValue(form + ' textarea')).includes('排進一月') && await p.isChecked(form + ' input[value="planned"]'), '寫到一半換分頁、重新整理，字和狀態都還在');
    await p.click(form + ' .btn'); await p.waitForFunction(() => /已回覆/.test(document.getElementById('tSaid').textContent));
    let c = (await calls())[0];
    ok(c.p_id === 't1' && c.p_status === 'planned' && c.p_reply === '收到，排進一月，做好再通知你。' && c.p_expected_status === 'new' && c.p_expected_replied_at === null, '送出狀態、回覆，帶著畫面上看到的版本', c);
    ok((await tabs()) === '待回覆1,處理中3,結案1' && (await text(p, '#tkCount')) === '1' && (await text(p, '#tSaid')) === '已回覆河岸咖啡的「候位的客人想要先留電話」，店家會收到通知。', '回覆完移到處理中，紅色數字少一張', [await tabs(), await text(p, '#tSaid')]);
    // 處理中的：先收著，按了才打開；只改狀態，原本的回覆留著
    await p.click('[data-tview="doing"]');
    ok((await p.$$('#tList form')).length === 0 && (await text(p, '#tList .tk')).includes('收到，排進一月') && (await text(p, '#tSaid')) === '', '處理中：看得到回覆了什麼，表單先收著');
    await p.click('[data-tkmore="t1"]');
    ok(await p.evaluate(() => document.activeElement.id === 'tr-t1') && (await p.inputValue('#tr-t1')) === '', '按「再回覆、改狀態」打開，直接可以打字');
    await p.click('[data-tk="t1"] .btn'); ok((await text(p, '[data-tk="t1"] .paymsg')) === '寫幾句，或換一個狀態', '沒改就不送');
    await p.click('[data-tk="t1"] label:has([value="done"])'); await p.click('[data-tk="t1"] .btn'); await p.waitForFunction(() => /已回覆/.test(document.getElementById('tSaid').textContent));
    c = (await calls())[1];
    ok(c.p_status === 'done' && c.p_reply === null && c.p_expected_status === 'planned' && !!c.p_expected_replied_at && (await tabs()) === '待回覆1,處理中2,結案2', '只改狀態：不帶回覆，原本那句留著', [c, await tabs()]);
    await p.click('[data-tview="closed"]'); const done = await text(p, '#tList .tk'); ok(done.includes('做好了') && done.includes('收到，排進一月'), '結案的看得到狀態和回覆', done);
    // 點店名看那家店，「所有店家」回清單；上一頁回需求單
    await p.click('[data-tview="open"]'); await p.click('#tList .who'); await p.waitForSelector('#sName');
    ok((await text(p, '#sName')) === '北風酒吧' && p.url().includes('s=s-north') && !p.url().includes('p='), '點店名看那一家店');
    await p.goBack(); await p.waitForSelector('#tList .tk'); ok(p.url().includes('p=tickets') && await p.isHidden('#store'), '上一頁回到需求單');
    await p.click('#tList .who'); await p.waitForSelector('#sName'); await p.click('[data-back]'); await p.waitForSelector('#ledger .list'); ok((await rows(p)).length === 9, '「所有店家」回清單');
    ok(!p.errs.length, '沒有程式錯誤', p.errs);
    await p.context().close();
    // 直接開這一頁的網址（加到書籤）、店名也點得進去
    let q = await open('?p=tickets'); ok((await q.$$('#tList .tk')).length === 2 && (await q.getAttribute('[data-view="tickets"]', 'aria-pressed')) === 'true' && (await q.getAttribute('[data-view="stores"]', 'aria-pressed')) === 'false', '直接開需求單的網址');
    await q.click('#tList .who'); await q.waitForSelector('#sName'); ok((await text(q, '#sName')) === '河岸咖啡', '還沒讀店家清單時點店名，也看得到那家店'); await q.context().close();
    // 別人剛回覆過：不蓋掉，換到最新的，寫到一半的還在
    q = await open('?p=tickets'); await q.fill('#tr-t1', '我也回一下');
    await q.evaluate(() => window.supabase.createClient().rpc('platform_admin_reply', { p_id: 't1', p_status: 'planned', p_reply: '別人先回了', p_expected_status: 'new', p_expected_replied_at: null }));
    await q.click('[data-tk="t1"] .btn'); await q.waitForFunction(() => /剛剛有人回覆過/.test(document.getElementById('tSaid').textContent));
    ok((await text(q, '#tList')).includes('別人先回了') && (await q.inputValue('#tr-t1')) === '我也回一下' && (await q.getAttribute('[data-tview="doing"]', 'aria-pressed')) === 'true', '別人剛回覆過：換成最新的，自己寫的還在'); await q.context().close();
    // 送不出去、讀不到、不是管理者、一張都沒有
    q = await open('?p=tickets', { err: ['platform_admin_reply', { code: 'XX000', message: '逾時' }] }); await q.fill('#tr-t1', '好'); await q.click('[data-tk="t1"] .btn'); await q.waitForFunction(() => /沒有送出：逾時/.test(document.querySelector('[data-tk="t1"] .paymsg').textContent));
    ok((await q.inputValue('#tr-t1')) === '好' && await q.isEnabled('[data-tk="t1"] .btn'), '沒送出去會說，字還在、可以再按一次'); await q.context().close();
    q = await open('?p=tickets', { err: ['platform_admin_wishes', { code: 'XX000', message: '連線中斷' }] }); ok((await text(q, '#tList')).includes('連線中斷') && await q.isVisible('[data-treload]') && await q.isEnabled('#refresh'), '讀不到寫原因、可以再試一次'); await q.context().close();
    q = await open('?p=tickets', { err: ['platform_admin_wishes', { code: '42501', message: 'x' }] }); ok(await q.isVisible('#notAdmin') && await q.isHidden('#tickets'), '不是管理者看不到'); await q.context().close();
    q = await open('?p=tickets', { late: 'tickets.length = 0;' }); ok((await text(q, '#tList')).includes('沒有等你回覆的需求單') && (await text(q, '#tkCount')) === '', '一張都沒有'); await q.context().close();
    // 店家寫的內容只當成文字；很長的字、各種寬度都不會超出去
    const bad = `tickets.forEach(function (t, i) { t.title = '<img src=x onerror=window.pwn=1>"\\'' + 'VeryLongTitleWithoutAnySpaces'.repeat(4); t.body = '<script>window.pwn=1</script>' + '一二三四五六七八九十'.repeat(60) + ' https://example.com/' + 'a'.repeat(200); t.store_name = '很長很長的店名 SuperLongUnbreakableEnglishNameWithoutSpaces'; t.author_name = '"><b>x</b>'; if (t.reply) t.reply = 'b'.repeat(300); });`;
    for (const w of [360, 390, 660, 756, 1056, 1440]) {
      q = await open('?p=tickets', { w, late: bad }); const a = await wide(q); await q.click('[data-tview="doing"]'); await q.click('[data-tkmore]'); const d = await wide(q);
      ok(!a.length && !d.length && !q.errs.length && !(await q.evaluate(() => window.pwn)), `寬 ${w}：很長的內容不會超出去，程式碼只當成文字`, [a, d, q.errs]); await q.context().close();
    }
  }

  console.log('登入失敗照原因說（程式碼檢查 2026-12-25）');
  {
    const p = await open('');
    await p.click('#signout');
    await p.waitForSelector('#signinForm', { state: 'visible' });
    await p.fill('#email', 'admin@demo.tw');
    // 每一種照登入元件（supabase-js 2）真的回來的樣子
    const cases = [
      [{ name: 'AuthApiError', status: 400, code: 'invalid_credentials', message: 'Invalid login credentials' }, 'Email 或密碼不對', '密碼打錯'],
      [{ name: 'AuthApiError', status: 400, message: 'Invalid login credentials' }, 'Email 或密碼不對', '密碼打錯（舊的伺服器沒給代碼）'],
      [{ name: 'AuthApiError', status: 400, code: 'email_not_confirmed', message: 'Email not confirmed' }, '這個 Email 還沒驗證', 'Email 沒驗證'],
      [{ name: 'AuthApiError', status: 429, code: 'over_request_rate_limit', message: 'Request rate limit reached' }, '試太多次了，請等幾分鐘再試', '試太多次'],
      [{ name: 'AuthRetryableFetchError', status: 0, message: 'Failed to fetch' }, '連不上，請檢查網路再試一次', '沒有網路'],
      [{ name: 'AuthRetryableFetchError', status: 503, message: '{}' }, '連不上，請檢查網路再試一次', '伺服器暫時不通'],
      [{ name: 'AuthApiError', status: 400, code: 'captcha_failed', message: 'captcha protection: request disallowed' }, '登入前的機器人驗證擋下來了，這一頁還不支援', '機器人驗證'],
      [{ name: 'AuthApiError', status: 500, code: 'unexpected_failure', message: 'Database error' }, '登入沒成功，請再試一次', '其他原因不亂猜是密碼'],
    ];
    for (const [error, want, name] of cases) {
      await p.evaluate((e) => { window.__signinError = e; }, error);
      await p.fill('#password', 'x');
      await p.click('#signinBtn');
      await p.waitForFunction(() => document.getElementById('signinNote').textContent !== '');
      ok((await text(p, '#signinNote')) === want, name, await text(p, '#signinNote'));
    }
    ok(p.errs.length === 0, '沒有程式錯誤', p.errs);
  }

  console.log('極端資料：很長的店名、程式碼、大數字、沒有店家');
  {
    const bad = `shops.forEach(function(s,i){ if(i%2){ s.name='很長很長的店名 '+'一二三四五六七八九十'.repeat(3)+' SuperLongUnbreakableEnglishNameWithoutSpaces'; s.owners=['an.extremely.long.email.address.for.testing.purposes@subdomain.example-company.com']; } for(var k in s.usage) s.usage[k].n*=211; s.actions_7d*=977; s._a*=977; });
      shops[3].name='<img src=x onerror=window.pwn=1>"\\'<b>店</b>'; shops[3].owners=['"><script>window.pwn=1</script>@example.com'];`;
    for (const w of [360, 390, 700, 756, 1056, 1184, 1440]) {
      const p = await open('?own=1', { w, patch: bad }); const a = await wide(p); await p.selectOption('#sort', 'new'); a.push(...await wide(p));
      await p.click('#ledger .who >> nth=1'); await ready(p); await p.click('[data-payform]');
      for (const f of ['money', 'book', 'staff']) await p.click(`[data-fold="${f}"] summary`);
      const c = await wide(p);
      ok(!a.length && !c.length && !p.errs.length, `寬 ${w}：清單和單店都沒有超出去`, [a, c, p.errs]); await p.context().close();
    }
    const p = await open('?s=s-river', { patch: bad }); await ready(p);
    ok((await text(p, '#sName')).startsWith('<img src=x') && !(await p.evaluate(() => window.pwn)), '店名、Email 裡的程式碼只當成文字'); await p.context().close();
    const n = await open('', { patch: 'shops.length = 0;', wait: '#ledger .state' }); ok((await text(n, '#ledger')).includes('還沒有任何店家開店') && (await each(n, '#figs .v')).join() === '0家,0家,0次,NT$0' && !(await n.$('[data-own]')), '一家店都沒有'); await n.context().close();
  }

  console.log('加到 Dock、手機桌面的圖示');
  {
    const href = (re) => (PAGE.match(re) || [])[1], man = JSON.parse(read('tool/seo/zg-admin.webmanifest'));
    // …/saas/icons/ 的圖由 deploy.yml 從 tool/icons/saas 複製（zg-touch-180.png＝apple-touch-icon.png）
    const src = (u) => path.join('tool/icons/saas', path.basename(u).replace('zg-touch-180.png', 'apple-touch-icon.png'));
    const touch = href(/<link rel="apple-touch-icon"[^>]*href="([^"]+)"/);
    ok(touch === './saas/icons/zg-touch-180.png' && fs.existsSync(path.join(ROOT, src(touch))), '有自己的 apple-touch-icon，用掌燈的圖');
    ok(href(/<link rel="manifest" href="([^"]+)"/) === './zg-admin.webmanifest' && man.name === '掌燈平台後台' && man.icons.every((i) => i.src.startsWith('./saas/icons/') && fs.existsSync(path.join(ROOT, src(i.src)))), '安裝資料的名稱和圖示都對得到檔案');
    ok(man.start_url === './zg-admin.html' && man.scope === './zg-admin.html', '只管這一頁，不會搶走同網域其他 App 的連結');
  }

  await b.close();
  console.log(fail ? `失敗 ${fail} 項` : '全部通過');
  process.exit(fail ? 1 : 0);
})();
