// 掌燈平台後台（tool/seo/zg-admin.html）檢查：頁面原封不動打開，只把登入元件換成示範資料（tool/preview/zg_admin_mock.js）。
// 店家頁（2026-12-22 重排）：數字只算客戶、要處理的順序和理由、分類／搜尋／排序、點進一家和返回、匯款開通送的參數、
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
  // patch：在示範資料後面再跑一段程式，可以改店家清單（shops）；err：讓某個 rpc 回錯誤
  async function open(q, { w = 756, h = 896, patch = '', err = null, wait = '#ledger .list, #store h1, #cList > *, #notAdmin:not([hidden]), #retry' } = {}) {
    let mock = MOCK.replace('  function shopOf(id)', `  ${patch}\n  function shopOf(id)`);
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
  const rows = (p) => p.$$eval('#ledger tbody tr', (t) => t.map((x) => x.querySelector('.who').textContent));
  const text = (p, s) => p.textContent(s);
  // 超出畫面左右的東西（頁面設了 overflow-x: clip，看 scrollWidth 量不到）：一個一個量元素和字；
  // 已經用「…」收起來的、可以左右滑的分類列不算。清單的數字另外量有沒有黏在一起（隔不到 4px）
  const wide = (p) => p.evaluate(() => {
    const out = [], clipped = (e) => { for (; e && e !== document.body; e = e.parentElement) if (getComputedStyle(e).overflowX !== 'visible' || e.matches('.vh, svg')) return true; return false; };
    const w = document.createTreeWalker(document.body, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT);
    for (let n = w.nextNode(); n; n = w.nextNode()) {
      const el = n.nodeType === 1 ? n : n.parentElement; let rs;
      if (n.nodeType === 1) rs = [n.getBoundingClientRect()]; else { const r = document.createRange(); r.selectNodeContents(n); rs = [...r.getClientRects()]; }
      if (rs.some((x) => x.width && (x.right > innerWidth + 1 || x.left < -1)) && !clipped(n.nodeType === 1 ? el.parentElement : el)) out.push(el.tagName + '.' + el.className + ' ' + el.textContent.slice(0, 30));
    }
    document.querySelectorAll('.list tbody tr').forEach((tr) => { let last = -99; tr.querySelectorAll('td.n').forEach((td) => {
      const r = document.createRange(); r.selectNodeContents(td); const x = r.getBoundingClientRect(); if (x.width && x.left - last < 4) out.push('數字黏在一起 ' + td.textContent); last = x.right; }); });
    return out.slice(0, 5);
  });

  console.log('店家頁：數字、要處理、清單');
  {
    const p = await open('');
    const figs = await p.$$eval('#figs .v', (x) => x.map((e) => e.textContent));
    ok(figs.join() === '9家,1家,7家,NT$1,680', '四個數字只算客戶（同一個老闆兩家店的月費算一次）', figs);
    ok((await text(p, '#kpiNote')).includes('自己和測試用的 3 家店'), '寫出沒算進去幾家');
    const todo = await p.$$eval('#todo li', (x) => x.map((e) => e.querySelector('.who').textContent + '｜' + e.querySelector('.why').textContent));
    ok(todo.map((t) => t.split('｜')[0]).join() === '日光早午餐,海線小吃,木棉小館 中山北路旗艦店,小巷麵包坊,晚安滷味', '要處理照急的排：過期、到期沒付、快到期、還沒開始用、沒動', todo);
    ok(/已經過期/.test(todo[0]) && /到期，還沒付費/.test(todo[1]) && /試用剩 5 天/.test(todo[2]) && /加入 2 天，還沒開始用/.test(todo[3]) && /11 天沒動/.test(todo[4]), '每一家寫出為什麼', todo);
    ok((await rows(p)).length === 9 && !(await rows(p)).some((n) => /測試|我的小店/.test(n)), '清單平常不列自己和測試的店');
    const cols = await p.$$eval('#ledger thead tr:last-child th.n', (t) => t.map((e) => e.textContent));
    const coast = await p.$$eval('#ledger tr[data-id="s-coast"] td.n', (t) => t.map((e) => e.textContent));
    ok(cols[1] === '點單' && !/^[–0]$/.test(coast[1]) && coast[0] === '–', '有「點單」這一欄：早餐店沒有訂位，也看得出有在用（ops 0364）', [cols, coast]);
    await p.click('[data-own]');
    ok((await rows(p)).length === 12 && (await p.$$eval('#ledger .badge', (x) => x.map((e) => e.textContent).sort().join())) === '新,測試,測試,自己', '按「也列出來」才列，標出測試、自己');
    ok((await text(p, '#figs .v')) === '9家' && p.url().includes('own=1'), '列出來也不會改到上面的數字');
    await p.click('[data-own]');
    await p.click('.tab[data-f="paid"]');
    ok((await rows(p)).join() === '豐年牛肉麵 二店,豐年牛肉麵 一店' && p.url().includes('f=paid'), '分類：已付費兩家，網址記著');
    await p.click('.tab[data-f="all"]'); await p.selectOption('#sort', 'due');
    ok((await rows(p))[0] === '木棉小館 中山北路旗艦店', '排序：最快到期的在最前面', await rows(p));
    await p.fill('#q', 'zg-test'); await p.waitForTimeout(300);
    ok((await rows(p)).join() === '測試餐廳,測試咖啡廳' || (await rows(p)).join() === '測試咖啡廳,測試餐廳', '用 Email 搜尋，沒列出來的測試店也找得到', await rows(p));
    await p.fill('#q', '沒有這家'); await p.waitForTimeout(300);
    ok((await text(p, '#ledger')).includes('找不到「沒有這家」'), '找不到會說');
    await p.click('[data-reset]'); ok((await rows(p)).length === 9, '看全部店家');
    ok(!p.errs.length, '沒有程式錯誤', p.errs);
    await p.context().close();
  }
  {
    // 店名叫「實測店」、Email 看不出是測試的，也要當成測試用的店（2026-12-22 正式資料真的有一家，被算成客戶）
    const p = await open('', { patch: "shops[0].name = '實測店 0901';" });
    ok((await text(p, '#figs .v')) === '8家' && (await text(p, '#kpiNote')).includes('4 家店') && !(await rows(p)).includes('實測店 0901') && !(await text(p, '#todo')).includes('實測店'), '「實測」的店也算測試用的，不算客戶、不列進要處理', [await text(p, '#figs .v'), await rows(p)]);
    await p.context().close();
  }

  console.log('一家店：點進去、返回');
  {
    const p = await open('');
    await p.evaluate(() => window.scrollTo(0, 500)); const y = await p.evaluate(() => scrollY);
    await p.click('#ledger tr[data-id="s-north"] .c-use');
    await p.waitForSelector('#dMoney .tbl');
    ok(p.url().includes('s=s-north') && (await text(p, '#sName')) === '北風酒吧' && await p.evaluate(() => scrollY) === 0, '點那一列進去，從最上面開始看');
    ok(/試用中，剩 22 天/.test(await text(p, '.stcard')), '最上面寫現在的狀態');
    ok((await text(p, '#dAct')).includes('最近 30 天有') && (await p.$$('#dAct .day')).length === 30, '30 天的操作');
    const money = await text(p, '#dMoney');
    ok(['營收', '來客', '客單', '進貨', '成本率', '租金', '人事', '其他支出', '粗估損益'].every((k) => money.includes(k)), '這個月和上個月並排，項目都在');
    ok((await p.$$('#dTrend .hbars')).length === 2 && !(await p.isHidden('#trend')) && (await text(p, '#dBook')).includes('接下來 7 天') && (await text(p, '#dStaff')).includes('600 次'), '營收走勢、訂位、人力與 AI 都有');
    await p.goBack(); await p.waitForSelector('#ledger .list');
    ok(!p.url().includes('s=') && await p.evaluate(() => scrollY) === y, '按上一頁回到清單原本的位置');
    await p.click('#todo .who'); await p.waitForSelector('#sName'); await p.click('[data-back]'); await p.waitForSelector('#ledger .list');
    ok(!p.url().includes('s='), '「所有店家」回清單');
    await p.context().close();
    const q = await open('?s=s-river'); await q.click('[data-back]'); await q.waitForSelector('#ledger .list');
    ok((await rows(q)).length === 9 && !q.url().includes('s='), '直接開某一家的網址，也回得到清單');
    await q.context().close();
    const c = await open('?s=s-coast'); await c.waitForSelector('#dBook .tbl, #dBook table, #dBook .cmp').catch(() => {});
    ok((await text(c, '.side')).includes('點單') && /486 張/.test(await text(c, '#dBook')) && /798 張/.test(await text(c, '#dBook')) && !/訂位/.test(await text(c, '#dBook')), '早餐店那一頁寫這個月、上個月點了幾張，不寫訂位', await text(c, '#dBook'));
    await c.context().close();
    const br = await open('?s=s-braise'); await br.waitForFunction(() => !/讀取中/.test(document.querySelector('#dBook').textContent));
    ok((await text(br, '#dBook')).includes('還沒點過單'), '還沒開始點單的早餐店：寫還沒點過單', await text(br, '#dBook'));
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
    await p.fill('#pd-s-beef1', '2020-01-01'); await p.click('[data-activate]');
    ok((await text(p, '#pm-s-beef1')).includes('不能比今天早') && !(await calls()).length, '過去的日期不送');
    await p.click('[data-plus="12"]'); const day = await p.inputValue('#pd-s-beef1');
    await p.click('[data-activate]'); ok(said.length === 1 && !(await calls()).length, '確認時按取消就不送');
    answer = true; await p.fill('#pn-s-beef1', ' 匯款 1680 '); await p.click('[data-activate]');
    await p.waitForFunction(() => /已開通到/.test((document.querySelector('.paymsg') || {}).textContent));
    const c = (await calls())[0];
    ok(c.p_store === 's-beef1' && c.p_paid_through === day && c.p_note === '匯款 1680', '送出店、付到哪天、備註', c);
    ok((await text(p, '.stcard')).includes('已付費') && (await text(p, '#sName')).includes('一店'), '開通後留在這一家，狀態換新的');
    await p.context().close();
    const s = await open('?s=s-x', { patch: "shops.push(shop('x','申請刪除的店','bar','x',9,{a:2,set:{delete_after:iso(now+20*d)}}));" });
    ok(!(await s.$('[data-payform]')) && (await text(s, '.stcard')).includes('申請刪除'), '申請刪除中的不能開通'); await s.context().close();
  }

  console.log('這是我自己的店');
  {
    const p = await open(''); const calls = () => p.evaluate(() => window.zgAdminCalls);
    await p.click('#ledger tr[data-id="s-river"] .who'); await p.waitForSelector('#ownBox button');
    ok((await text(p, '#ownBox')).trim() === '這是我自己的店', '客戶的店上面有「這是我自己的店」');
    await p.click('#ownBox button'); await p.waitForFunction(() => /改回客戶/.test(document.getElementById('ownBox').textContent));
    let c = (await calls())[0];
    ok(c.p_store === 's-river' && c.p_own === true && (await text(p, '#sName')).includes('自己') && (await text(p, '#ownBox')).includes('不算客戶'), '標了馬上寫不算客戶，店名旁邊有「自己」', c);
    await p.click('[data-back]'); await p.waitForSelector('#ledger .list');
    ok((await text(p, '#figs .v')) === '8家' && (await text(p, '#kpiNote')).includes('4 家店') && !(await rows(p)).includes('河岸咖啡'), '回到清單，數字和清單都換了', [await text(p, '#figs .v'), await rows(p)]);
    await p.click('#refresh'); await p.waitForFunction(() => !document.getElementById('refresh').disabled);
    ok((await text(p, '#figs .v')) === '8家', '重新整理之後還記得');
    await p.click('[data-own]'); await p.click('#ledger tr[data-id="s-river"] .who'); await p.waitForSelector('#ownBox button'); await p.click('#ownBox button');
    await p.waitForFunction(() => document.getElementById('ownBox').textContent.trim() === '這是我自己的店'); c = (await calls())[1];
    await p.click('[data-back]'); await p.waitForSelector('#ledger .list');
    ok(c.p_own === false && (await text(p, '#figs .v')) === '9家', '可以改回客戶');
    await p.context().close();
    const t = await open('?s=s-beef1'); await t.waitForSelector('#ownBox button');
    ok((await text(t, '#ownBox')).includes('這 2 家是我自己的店'), '同一個老闆有兩家，寫清楚會一起標');
    await t.click('#ownBox button'); await t.waitForFunction(() => /改回客戶/.test(document.getElementById('ownBox').textContent)); await t.click('[data-back]'); await t.waitForSelector('#ledger .list');
    const f = await t.$$eval('#figs .v', (x) => x.map((e) => e.textContent)); ok(f[0] === '7家' && f[3] === 'NT$0', '兩家一起不算，每月收入也扣掉', f);
    await t.context().close();
    for (const [id, want] of [['s-mine', '你自己的店，不算客戶'], ['s-t1', '測試用的店，不算客戶']]) {
      const m = await open('?s=' + id); ok((await text(m, '#ownBox')).trim() === want && !(await m.$('#ownBox button')), '本來就認得的只寫明，不出現按鈕：' + want); await m.context().close();
    }
    let q = await open('?s=s-river', { err: ['platform_admin_set_own', { code: 'XX000', message: '逾時' }] }); await q.click('#ownBox button');
    await q.waitForFunction(() => /沒有存成功/.test(document.getElementById('ownBox').textContent));
    ok(!(await text(q, '#sName')).includes('自己') && await q.isEnabled('#ownBox button'), '沒存成會說，還是算客戶、可以再按一次'); await q.context().close();
    q = await open('?s=s-river', { err: ['platform_admin_own_orgs', { code: 'PGRST202', message: 'x' }] });
    ok((await text(q, '#ownBox')).trim() === '' && (await text(q, '.stcard')).includes('試用中'), '資料庫還沒有這個功能時，其他照常、不出現按鈕'); await q.context().close();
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
    q = await open('?s=s-north', { err: ['platform_admin_store_more', { code: 'PGRST202', message: 'x' }] }); await q.waitForSelector('#dMoney .tbl');
    ok((await text(q, '#dMoney')).includes('營收') && (await text(q, '#dStaff')).includes('讀不到'), '只有一部分讀不到時，讀得到的照樣顯示'); await q.context().close();
    q = await open('?s=s-north', { err: ['platform_admin_store_detail', { code: 'XX000', message: '逾時' }] }); await q.waitForFunction(() => /讀不到明細/.test(document.getElementById('dAct').textContent));
    ok((await text(q, '.stcard')).includes('試用中'), '明細讀不到，狀態照樣看得到'); await q.context().close();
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
    const bad = `shops.forEach(function(s,i){ if(i%2){ s.name='很長很長的店名 '+'一二三四五六七八九十'.repeat(3)+' SuperLongUnbreakableEnglishNameWithoutSpaces'; s.owners=['an.extremely.long.email.address.for.testing.purposes@subdomain.example-company.com']; } for(var k in s.usage) s.usage[k].n*=211; s.actions_7d*=977; });
      shops[3].name='<img src=x onerror=window.pwn=1>"\\'<b>店</b>'; shops[3].owners=['"><script>window.pwn=1</script>@example.com'];`;
    for (const w of [360, 390, 756, 1056, 1184, 1440]) {
      const p = await open('', { w, patch: bad }); const a = await wide(p);
      await p.click('#ledger .who >> nth=1'); await p.waitForSelector('#dMoney .tbl, #dMoney .lead'); const c = await wide(p);
      ok(!a.length && !c.length && !p.errs.length, `寬 ${w}：清單和單店都沒有超出去`, [a, c, p.errs]); await p.context().close();
    }
    const p = await open('?s=s-river', { patch: bad }); await p.waitForSelector('#dMoney .tbl');
    ok((await text(p, '#sName')).startsWith('<img src=x') && !(await p.evaluate(() => window.pwn)), '店名、Email 裡的程式碼只當成文字'); await p.context().close();
    const n = await open('', { patch: 'shops.length = 0;', wait: '#ledger .state' }); ok((await text(n, '#ledger')).includes('還沒有任何店家開店') && (await text(n, '#todo')).includes('目前沒有'), '一家店都沒有'); await n.context().close();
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
