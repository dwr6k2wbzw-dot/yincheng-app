// 「僅開放一週內訂位」：半夜 12 點到換日之間不能少寫一天（程式碼檢查 2026-12-25 第 9 件；資料庫照營業日給日子，頁面原本照日曆算）
// 用法：先在 tool/book 開 `python3 -m http.server 8766`，再 `node tool/book_check/window_check.cjs`。資料都是假的。
const { chromium } = require('playwright');
const fs = require('fs');
const base = JSON.parse(fs.readFileSync(__dirname + '/avail.json', 'utf8'));
let pass = 0, fail = 0;
const check = (name, got, want) => { const y = JSON.stringify(got) === JSON.stringify(want); y ? pass++ : fail++; console.log((y ? 'PASS ' : 'FAIL ') + name + (y ? '' : '  got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want))); };
const add = (d, n) => new Date(Date.parse(d + 'T00:00:00Z') + n * 864e5).toISOString().slice(0, 10);

/// 台灣時間 [at] 打開訂位頁；資料庫從營業日 [bizDay] 起給 [n] 天
async function open(at, bizDay, n, cutoff, lang = 'zh') {
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});
  const p = await b.newPage({ viewport: { width: 390, height: 844 }, locale: 'zh-TW', timezoneId: 'Asia/Taipei' });
  await p.route('**/fonts.g*/**', (r) => r.abort());
  await p.addInitScript((ms) => { Date.now = () => ms; }, Date.parse(at + '+08:00'));
  const days = Array.from({ length: n }, (_, i) => ({ ...base.days[0], date: add(bizDay, i) }));
  const body = { ...base, days, ...(cutoff ? { day_cutoff: cutoff } : {}) };
  await p.route('**/rest/v1/rpc/reservation_availability', (r) => r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(body) }));
  await p.goto('http://localhost:' + (process.env.PORT || 8766) + '/index.html?s=shop&anim=0&intro=0&lang=' + lang, { waitUntil: 'networkidle' });
  await p.waitForFunction(() => document.querySelector('#cal button'), null, { timeout: 5000 }).catch(() => {});
  const out = await p.$eval('#window', (e) => (e.hidden ? '（沒寫）' : e.textContent));
  await b.close();
  return out;
}

(async () => {
  check('晚上 11:30：一週', await open('2026-12-31T23:30:00', '2026-12-31', 7, '06:00'), '僅開放一週內訂位');
  check('跨年夜 12:30、還沒換日：一樣是一週（原本寫 6日）', await open('2027-01-01T00:30:00', '2026-12-31', 7, '06:00'), '僅開放一週內訂位');
  check('早上 5:59：還是一週', await open('2027-01-01T05:59:00', '2026-12-31', 7, '06:00'), '僅開放一週內訂位');
  check('早上 6:00 換日了：從今天算一週', await open('2027-01-01T06:00:00', '2027-01-01', 7, '06:00'), '僅開放一週內訂位');
  check('凌晨 4 點換日的店，4:30：從今天算', await open('2027-01-01T04:30:00', '2027-01-01', 7, '04:00'), '僅開放一週內訂位');
  check('半夜 12 點換日的店，12:30：從今天算', await open('2027-01-01T00:30:00', '2027-01-01', 7, '00:00'), '僅開放一週內訂位');
  check('開 14 天的店，半夜一樣寫 14 日', await open('2027-01-01T00:30:00', '2026-12-31', 14, '06:00'), '僅開放14日內訂位');
  check('舊資料庫沒給換日時間：照 06:00', await open('2027-01-01T00:30:00', '2026-12-31', 7, null), '僅開放一週內訂位');
  check('英文、日文也一樣（跟白天寫的一字不差）',
    [await open('2027-01-01T00:30:00', '2026-12-31', 7, '06:00', 'en'), await open('2027-01-01T00:30:00', '2026-12-31', 7, '06:00', 'ja')],
    [await open('2026-12-31T20:00:00', '2026-12-31', 7, '06:00', 'en'), await open('2026-12-31T20:00:00', '2026-12-31', 7, '06:00', 'ja')]);
  console.log(`\n${pass} 過，${fail} 沒過`);
  process.exit(fail ? 1 : 0);
})();
