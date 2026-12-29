// 第 5 批「更好懂」的訂位頁（ops 0364，2026-12-24）：
// 過半夜的時段排最後、寫是哪一天的凌晨（B-01）；時段都滿＝這天已滿、今天沒有時段就跳下一天、暫停時推薦姊妹店（B-04）；
// 今天先不收（B-24）；沒翻譯的公告照樣顯示原文（B-33）；沒選時間：錯誤寫在時段那一格，按鈕寫日期時間人數（B-35）。
// 用法同 profile_check.cjs：先在 tool/book 開 `python3 -m http.server 8766`，再 `node tool/book_check/easier_check.cjs`。資料都是假的。
const { chromium } = require('playwright');
const fs = require('fs');
const base = JSON.parse(fs.readFileSync(__dirname + '/avail.json', 'utf8'));
let pass = 0, fail = 0;
const check = (name, got, want) => { const y = JSON.stringify(got) === JSON.stringify(want); y ? pass++ : fail++; console.log((y ? 'PASS ' : 'FAIL ') + name + (y ? '' : '  got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want))); };
const clone = (x) => JSON.parse(JSON.stringify(x));
const [D1, D2] = base.days.map((d) => d.date); // 2026-11-18（三）、11-19（四）

async function open(avail, { lang = 'zh', sister = null, now = '2026-11-18T14:00:00+08:00', init = null } = {}) {
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});
  const p = await b.newPage({ viewport: { width: 390, height: 844 }, locale: lang === 'zh' ? 'zh-TW' : 'en-US', timezoneId: 'Asia/Taipei' });
  await p.clock.setFixedTime(new Date(now));
  if (init) await p.addInitScript(init);
  await p.route('**/rest/v1/rpc/reservation_availability', (r) => {
    const slug = JSON.parse(r.request().postData()).p_slug;
    r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(slug === 'shop' ? avail : sister) });
  });
  await p.route('**/fonts.g*/**', (r) => r.abort());
  await p.goto('http://localhost:' + (process.env.PORT || 8766) + '/index.html?s=shop&anim=0&intro=0&lang=' + lang, { waitUntil: 'networkidle' });
  await p.waitForTimeout(500);
  return { b, p };
}
const slots = (p) => p.$$eval('#slots > *', (e) => e.map((x) => x.textContent));
const txt = (p, sel) => p.$eval(sel, (e) => (e.hidden ? '' : e.textContent));
const on = (p) => p.$$eval('#cal button.on', (e) => e.map((x) => x.dataset.d));
const cell = (p, d) => p.$eval('#cal button[data-d="' + d + '"]', (e) => [e.textContent.replace(/^\d+/, ''), e.disabled]);

(async () => {
  // 個資說明（個資法第 8 條要告知的事，2026-12-30）：平常收著，點開逐項列；店名、電話照這家店，店家打的字不會變成程式
  {
    const a = Object.assign(clone(base), { display_name: '<b>測試店</b>' });
    const rows = (p) => p.$$eval('#pdpa dt', (e) => e.map((x) => x.textContent));
    const of = (p, n) => p.$$eval('#pdpa dd', (e, i) => e[i].textContent, n);
    let count = null;
    for (const lang of ['zh', 'en', 'ja']) {
      const { b, p } = await open(a, { lang, init: () => { window.YC_SAAS = 1; } });
      check(`個資說明 ${lang}：收著、點得開`, await p.$eval('#pdpa', (e) => [e.hidden, e.open, e.querySelector('summary').textContent.length > 0]), [false, false, true]);
      await p.click('#pdpa summary');
      check(`個資說明 ${lang}：看得到內容，沒有超出畫面`, await p.evaluate(() => [document.querySelector('#pdpa dl').getClientRects().length > 0, document.documentElement.scrollWidth <= 390]), [true, true]);
      const n = (await rows(p)).length;
      count ??= n;
      check(`個資說明 ${lang}：每種語言一樣多項`, [n, n >= 9], [count, true]);
      check(`個資說明 ${lang}：店名照原字顯示、有電話、連到資料處理約定`,
        [await of(p, 0), (await p.$eval('#pdpa dl', (e) => e.textContent)).includes(a.phone), await p.$eval('#pdpa a', (e) => e.getAttribute('href'))],
        ['<b>測試店</b>', true, '../legal/dpa.html']);
      await b.close();
    }
    const { b, p } = await open(a, { init: () => { window.gtag = () => {}; } });
    const text = await p.$eval('#pdpa dl', (e) => e.textContent);
    check('個資說明 兩家店：資料庫在韓國、有 GA 那一項、不提掌燈', [text.includes('韓國'), text.includes('Google Analytics'), text.includes('掌燈'), (await rows(p)).length], [true, true, false, count + 1]);
    check('不再寫「不會用於其他用途」', (await p.$eval('#form', (e) => e.textContent)).includes('不會用於其他用途'), false);
    await b.close();
  }
  {
    const a = clone(base);
    a.days[0].slots = [{ left: 9, time: '00:30' }, { left: 9, time: '19:00' }, { left: 9, time: '20:00' }];
    const { b, p } = await open(a);
    check('過半夜的時段排最後，上面寫是哪一天的凌晨', await slots(p), ['19:00', '20:00', '過了半夜・11/19（四）凌晨', '00:30']);
    check('還沒選時間：按鈕只寫確認訂位', await txt(p, '#submit'), '確認訂位');
    await p.click('#slots button[data-t="00:30"]');
    const t = await txt(p, '#submit');
    check('選好了：按鈕寫客人真的要來的日期、時間、人數', [t.startsWith('確認訂位・'), t.includes('11/19') || t.includes('11 月 19 日'), t.includes('00:30'), t.endsWith(' 位')], [true, true, true, true]);
    await b.close();
  }
  {
    const a = clone(base);
    a.days[0].slots.forEach((s) => { s.left = 0; });
    const { b, p } = await open(a);
    check('每個時段都滿：月曆寫已滿、還是點得到（看得到另一家店）', await cell(p, D1), ['已滿', false]);
    check('預設停在還有位子的那一天', await on(p), [D2]);
    await p.click('#cal button[data-d="' + D1 + '"]');
    await p.waitForTimeout(200);
    check('點進去寫這天已滿，不是叫客人調整人數', (await txt(p, '#dayInfo')).startsWith('這天的訂位已滿'), true);
    await b.close();
  }
  {
    const a = clone(base);
    a.days[0].slots = [];
    const { b, p } = await open(a, { now: '2026-11-18T22:30:00+08:00' });
    check('今天的時段都過了：跳到下一天，今天不能點', [await on(p), (await cell(p, D1))[1]], [[D2], true]);
    await b.close();
  }
  {
    const a = clone(base);
    a.days.shift();
    a.today_paused = true;
    const { b, p } = await open(a);
    const note = await p.$eval('#cal', (e) => { const c = e.closest('.card') || e.parentElement; return c.textContent; });
    check('今天先不收：寫今天不再收、要來請打電話', [note.includes('今天不再收線上訂位'), note.replace(/\u2060/g, '').includes('02-0000-0000')], [true, true]);
    check('其他天照樣訂得到', await on(p), [D2]);
    await b.close();
  }
  {
    const { b, p } = await open(clone(base));
    await p.fill('#name', '王'); await p.click('#titles .chip[data-t="先生"]');
    await p.fill('#phone', '0912345678'); await p.fill('#email', 'a@test.tw');
    await p.click('#submit');
    await p.waitForTimeout(700);
    check('沒選時間：錯誤寫在時段那一格，也捲得到', [await txt(p, '#dayInfo'), await p.$eval('#dayInfo', (e) => e.classList.contains('need')),
      await p.$eval('#slots', (e) => { const r = e.getBoundingClientRect(); return r.top >= 0 && r.bottom <= innerHeight; })], ['請先選時間', true, true]);
    await p.click('#slots button[data-t="19:00"]');
    await p.waitForTimeout(200);
    check('選了時間：那句就不見了', await p.$eval('#dayInfo', (e) => e.classList.contains('need')), false);
    await b.close();
  }
  {
    const a = clone(base);
    a.days[0].note = '今晚有爵士樂現場';
    a.profile = { langs: ['zh', 'en'] };
    const { b, p } = await open(a, { lang: 'en' });
    check('英文：店家只寫中文的公告照樣看得到', (await txt(p, '#dayInfo')).includes('今晚有爵士樂現場'), true);
    await b.close();
  }
  {
    const a = clone(base);
    a.enabled = false;
    a.profile = { sister: { slug: 'sis', display_name: '月下二店' } };
    const { b, p } = await open(a, { sister: { ...clone(base), display_name: '月下二店' } });
    await p.waitForTimeout(400);
    check('暫停線上訂位：姊妹店還訂得到就推薦', [(await txt(p, '#done')).includes('我們的另一家店可以線上訂位'), await p.$eval('#done a', (e) => e.getAttribute('href').startsWith('?s=sis&'))], [true, true]);
    await b.close();
    const c = await open(a, { sister: { ...clone(base), enabled: false } });
    await c.p.waitForTimeout(400);
    check('姊妹店也暫停：不推薦', await c.p.$eval('#done', (e) => e.hidden || !e.querySelector('a')), true);
    await c.b.close();
  }
  console.log(`\n${pass} pass / ${fail} fail`);
  process.exit(fail ? 1 : 0);
})();
