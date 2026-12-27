// 照著人的操作把示範版按一遍，比對數字有沒有跟著變。資料都是假的，重新整理就重來。
// 用法：node verify.cjs --base <示範版網址> [--out <截圖資料夾>] [--only 訂位,營收]
const fs = require('fs');
const path = require('path');

function loadPlaywright() {
  const tries = ['playwright', process.env.PLAYWRIGHT_PATH];
  try { tries.push(path.join(require('child_process').execSync('npm root -g').toString().trim(), 'playwright')); } catch (_) {}
  for (const t of tries.filter(Boolean)) { try { return require(t); } catch (_) {} }
  console.error('找不到 playwright：npm install -g playwright'); process.exit(2);
}
const arg = (n) => { const i = process.argv.indexOf('--' + n); return i < 0 ? null : process.argv[i + 1]; };

const base = arg('base');
if (!base) { console.error('要給 --base'); process.exit(2); }
const u = new URL(base);
const local = ['localhost', '127.0.0.1'].includes(u.hostname);
if (!local && !/\/(demo|preview\/[^/]+)\//.test(u.pathname)) {
  console.error('只能驗收示範版（本機、…/demo/、…/preview/…/），不能連正式站'); process.exit(2);
}
const saas = !/\/preview\/ui-stores-/.test(u.pathname);
const out = arg('out') || path.join(require('os').tmpdir(), 'yincheng-verify', 'shots', 'manual');
fs.mkdirSync(out, { recursive: true });
const only = (arg('only') || '').split(',').filter(Boolean);

const chrome = process.env.CHROME || ['/usr/bin/google-chrome', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'].find((f) => fs.existsSync(f));
const num = (s) => Number(String(s).replace(/[^\d.-]/g, ''));
const must = (ok, why) => { if (!ok) throw new Error(why); };
const same = (got, want, what) => must(got === want, `${what}：應該是 ${want}，實際是 ${got}`);

class App {
  constructor(page, name) { this.p = page; this.name = name; this.n = 0; }
  find(role, name, o = {}) { return this.p.getByRole(role, { name, ...o }).first(); }
  async click(role, name, o, at) {
    await this.find(role, name, o).click({ timeout: 10000, ...at }).catch(() => { throw new Error(`找不到或按不到「${name}」`); });
  }
  async tap(role, name, o) { await this.click(role, name, o); await this.p.waitForTimeout(900); }
  async type(name, text) {
    await this.click('textbox', name, {}, { position: { x: 24, y: 24 } }); // 點左邊：右邊可能有「先生／小姐」這種按鈕
    await this.p.waitForTimeout(200);
    await this.p.keyboard.type(text, { delay: 25 });
    await this.p.waitForTimeout(300);
  }
  tab(name) { return this.tap('tab', name, { exact: true }); }
  text() { return this.p.locator('flt-semantics-host').ariaSnapshot(); }
  /// 等到畫面上出現符合的字，回傳比對結果
  async wait(re, what) {
    const end = Date.now() + 10000;
    for (;;) {
      const m = (await this.text()).match(re);
      if (m) return m;
      if (Date.now() > end) throw new Error('等不到：' + what);
      await this.p.waitForTimeout(300);
    }
  }
  async shot(label) { await this.p.screenshot({ path: path.join(out, `${this.name}-${++this.n}${label ? '-' + label : ''}.png`) }); }
}

/// 比對「前後差多少」：等數字變了再讀，等不到就回傳原本的
async function changed(app, read, before) {
  const end = Date.now() + 8000;
  let v = before;
  while (Date.now() < end) { v = await read(); if (v !== before) break; await app.p.waitForTimeout(300); }
  return v;
}

const tabsOf = (as, tabs, hidden = []) => ({
  as,
  async run(app) {
    for (const t of tabs) {
      await app.tab(t);
      await app.p.waitForTimeout(900);
      const s = await app.text();
      must(new RegExp(`tab "${t}" \\[selected\\]`).test(s), `「${t}」分頁沒有打開`);
      // 扣掉上面的標題列和下面的分頁列，中間要真的有東西
      const body = s.split('- button "更多"').pop().split('- tablist')[0];
      must((body.match(/[\u4e00-\u9fff]/g) || []).length > 20, `「${t}」分頁是空的`);
      must(!/讀取失敗|載入失敗|發生錯誤|讀不到/.test(body), `「${t}」分頁顯示錯誤`);
      await app.shot(t);
    }
    for (const h of hidden) must(!(await app.find('tab', h, { exact: true }).count()), `${as} 不該看到「${h}」`);
    // 兩家店的正職看得到營收（老闆決定的），公版預設看不到
    if (saas && as.startsWith('staff')) { await app.tab('總覽'); must(!/本月營收/.test(await app.text()), '正職不該在總覽看到本月營收'); }
  },
});
const all = ['總覽', '訂位', '營收', '帳務', '進貨與庫存', '班表'];

const flows = {
  '分頁-老闆': tabsOf('owner@demo', all),
  '分頁-店長': tabsOf('manager@demo', all),
  '分頁-正職': tabsOf('staff@demo', all.filter((t) => t !== '帳務'), ['帳務']),

  '訂位': {
    async run(app) {
      await app.tab('訂位');
      await app.tap('button', '後一天'); // 用明天：深夜跑的時候今天可能沒有時段了
      const read = async () => { const m = (await app.text()).match(/訂位 (\d+) 組／(\d+) 位/); return m ? `${m[1]} 組 ${m[2]} 位` : '0 組 0 位'; };
      await app.p.waitForTimeout(800);
      const before = await read();
      await app.tap('button', '新增訂位', { exact: true });
      await app.wait(/heading "(新增|電話)訂位"/, '新增訂位的畫面');
      await app.tap('button', '20:30', { exact: true });
      await app.tap('button', '2', { exact: true });
      await app.type('姓名', '驗收測試');
      await app.shot('填好');
      await app.tap('button', '新增訂位', { exact: true });
      await app.wait(/驗收測試/, '剛剛新增的訂位');
      const [g, n] = before.match(/\d+/g).map(Number);
      same(await changed(app, read, before), `${g + 1} 組 ${n + 2} 位`, '那天的組數、人數');
      await app.shot('結果');
    },
  },

  '營收': {
    async run(app) {
      const read = async () => num((await app.wait(/本月營收 \$([\d,]+)/, '本月營收'))[1]);
      await app.tab('營收');
      const before = await read();
      await app.tap('button', '登記營收', { exact: true });
      await app.type('現金', '1000');
      await app.type('信用卡', '2000');
      await app.type(/^來客數/, '3');
      await app.wait(/收款合計 \$3,000/, '收款合計 $3,000');
      await app.shot('填好');
      await app.tap('button', '儲存', { exact: true });
      const ok = app.find('button', '仍要儲存');
      if (await ok.count()) await ok.click();
      await app.wait(/tab "營收" \[selected\]/, '存完回到營收頁');
      same(await changed(app, read, before) - before, 3000, '本月營收多了多少');
      await app.shot('結果');
    },
  },

  '進貨': {
    async run(app) {
      const read = async () => num((await app.wait(/本月進貨合計 \$([\d,]+)/, '本月進貨合計'))[1]);
      await app.tab('進貨與庫存');
      const before = await read();
      await app.tap('button', '新增進貨', { exact: true });
      await app.tap('checkbox', '無單據手動記帳');
      await app.tap('button', '現金', { exact: true });
      if (saas) await app.tap('button', '零用金', { exact: true }); // 錢從哪裡來，只有公版要選
      await app.tap('button', /^進貨類別/);
      await app.tap('menuitem', '餐食');
      await app.type(/^金額/, '500');
      await app.type(/^廠商名稱／品項/, '驗收測試');
      await app.shot('填好');
      await app.tap('button', '儲存', { exact: true });
      await app.wait(/tab "進貨與庫存" \[selected\]/, '存完回到進貨頁');
      same(await changed(app, read, before) - before, 500, '本月進貨合計多了多少');
      await app.shot('結果');
    },
  },

  '盤點': {
    async run(app) {
      await app.tab('進貨與庫存');
      await app.tap('button', '庫存', { exact: true });
      const was = await app.wait(/button "Campari [^"]*"/, 'Campari 這一項');
      must(!/今天盤/.test(was[0]), 'Campari 在示範資料裡本來就是今天盤的，換一項來測');
      await app.tap('button', '開始盤點', { exact: true });
      const row = app.p.getByRole('group', { name: /^Campari/ }).last();
      await row.getByRole('button', { name: '同上次' }).click({ timeout: 10000 });
      await app.p.waitForTimeout(800);
      await app.shot('填好');
      await app.tap('button', /^完成盤點（已盤 1 項）/);
      await app.p.waitForTimeout(800);
      const sure = app.p.getByRole('button', { name: /^(確定|送出|完成|仍要)/ }).first();
      if (await sure.count()) await sure.click();
      await app.wait(/button "Campari [^"]*今天盤[^"]*"/, 'Campari 變成今天盤的');
      await app.shot('結果');
    },
  },

  '交接': {
    async run(app) {
      await app.tap('button', /^交接・提醒/);
      await app.tap('button', '寫交接', { exact: true });
      await app.type(/^例：/, '驗收測試交接');
      await app.tap('button', '送出', { exact: true });
      await app.wait(/今天 [\d:]+ 0\/1 驗收測試交接/, '剛剛送出的交接');
      await app.shot('結果');
    },
  },

  '客人訂位': {
    skip: saas ? null : '兩家店的示範版沒有客人訂位頁',
    async run(app) {
      await app.tab('訂位');
      await app.p.waitForTimeout(1000); // App 把店家設定寫進瀏覽器，客人頁才讀得到
      const g = await app.p.context().newPage();
      await g.goto(new URL('book/?s=demo&anim=0&intro=0&lang=zh', base).href);
      const days = g.locator('#cal button[data-d]:not([disabled])');
      await days.first().waitFor({ timeout: 15000 });
      await days.nth(1).click();
      const date = await days.nth(1).getAttribute('data-d');
      await g.locator('#slots button[data-t]:not([disabled])').first().click();
      await g.fill('#name', '客人驗收');
      await g.click('#titles [data-t="先生"]');
      await g.fill('#phone', '0912345678');
      await g.fill('#email', 'verify@example.com');
      await g.screenshot({ path: path.join(out, '客人訂位-客人頁.png'), fullPage: true });
      await g.click('#submit');
      await g.waitForFunction(() => { const e = document.getElementById('mailNote'); return e && e.offsetParent; }, null, { timeout: 10000 })
        .catch(() => { throw new Error('客人按送出後沒有出現訂位成功'); });
      await g.screenshot({ path: path.join(out, '客人訂位-成功.png'), fullPage: true });
      await app.p.bringToFront();
      const label = `${Number(date.slice(5, 7))}月${Number(date.slice(8))}日`;
      for (let i = 0; i < 40 && !(await app.text()).includes(label); i++) await app.tap('button', '後一天');
      await app.wait(/客人驗收/, `店家的 App ${label} 看得到客人的訂位`);
      await app.shot('店家看到');
    },
  },
};

(async () => {
  const unknown = only.filter((o) => !Object.keys(flows).some((k) => k.startsWith(o)));
  if (unknown.length) { console.error('沒有這一項：' + unknown.join('、') + '。有：' + Object.keys(flows).join('、')); process.exit(2); }
  const { chromium } = loadPlaywright();
  const b = await chromium.launch({ ...(chrome ? { executablePath: chrome } : {}), args: ['--no-sandbox'] });
  let pass = 0, fail = 0, skipped = 0;
  for (const [name, f] of Object.entries(flows)) {
    if (only.length && !only.some((o) => name.startsWith(o))) continue;
    if (f.skip) { skipped++; console.log(`略過 ${name}（${f.skip}）`); continue; }
    const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, locale: 'zh-TW', timezoneId: 'Asia/Taipei', serviceWorkers: 'block' });
    const bad = [];
    ctx.on('weberror', (e) => bad.push('程式錯誤：' + e.error().message.split('\n')[0]));
    await ctx.route(/supabase\.(co|in)\//, (r) => { bad.push('連到資料庫：' + new URL(r.request().url()).pathname); return r.abort(); });
    const p = await ctx.newPage();
    const app = new App(p, name);
    try {
      const url = new URL(base);
      url.searchParams.set('auto', '1'); url.searchParams.set('nonotice', '1'); url.searchParams.set('as', f.as || 'owner@demo');
      await p.goto(url.href);
      // 打開讀屏標籤，才能用畫面上的字找按鈕
      const ph = p.locator('flt-semantics-placeholder');
      await ph.waitFor({ state: 'attached', timeout: 60000 }).catch(() => { throw new Error('App 60 秒內沒有打開'); });
      await ph.dispatchEvent('click');
      await app.wait(/tab "總覽" \[selected\]/, '總覽');
      await p.waitForTimeout(1500);
      await f.run(app);
      must(!bad.length, [...new Set(bad)].join('；'));
      pass++; console.log('過   ' + name);
    } catch (e) {
      fail++; console.log('沒過 ' + name + '：' + e.message.split('\n')[0] + (bad.length ? '（' + [...new Set(bad)].join('；') + '）' : ''));
      await app.shot('沒過').catch(() => {});
    }
    await ctx.close();
  }
  await b.close();
  console.log(`\n過 ${pass}、沒過 ${fail}、略過 ${skipped}\n截圖：${out}`);
  process.exit(fail || !pass ? 1 : 0);
})();
