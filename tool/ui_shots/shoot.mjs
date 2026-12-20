// 畫面截圖檢查（ui-shots.yml）：開示範版 App，依序點下方分頁截圖。
// 用法：node shoot.mjs <網址> <輸出資料夾>
import { chromium } from 'playwright';
import fs from 'node:fs';
const [url, out] = process.argv.slice(2);
fs.mkdirSync(out, { recursive: true });
const b = await chromium.launch();
const p = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, locale: 'zh-TW', timezoneId: 'Asia/Taipei' });
p.on('pageerror', (e) => console.log('pageerror', e.message));
await p.goto(url, { waitUntil: 'networkidle' });
await p.waitForTimeout(6000); // 等 Flutter 與中文字型載入
// 老闆帳號有六個分頁，進貨與庫存和班表要各自截圖。
const tabs = Number(process.env.TABS || 6);
for (let i = 0; i < tabs; i++) {
  await p.mouse.click((390 / tabs) * (i + 0.5), 844 - 40);
  await p.waitForTimeout(2500);
  await p.screenshot({ path: `${out}/tab${i}-a.png` });
  await p.mouse.move(195, 450);
  await p.mouse.wheel(0, 700);
  await p.waitForTimeout(1200);
  await p.screenshot({ path: `${out}/tab${i}-b.png` });
  // 捲到最底：確認最後一列沒被右下角浮動按鈕蓋住
  for (let k = 0; k < 20; k++) await p.mouse.wheel(0, 5000);
  await p.waitForTimeout(1500);
  await p.screenshot({ path: `${out}/tab${i}-c.png` });
  for (let k = 0; k < 20; k++) await p.mouse.wheel(0, -5000);
  await p.waitForTimeout(800);
}
// 僅操作本機示範版。用讀屏標籤進入內頁，不用猜按鈕的座標。
// 舊版可能沒有捷徑，找不到時仍保留原本的首頁截圖。
if (tabs === 6 && ['localhost', '127.0.0.1'].includes(new URL(url).hostname)) {
  for (const [tab, label, name] of [
    [5, /^\d+ 月薪資$/, 'payroll'],
    [5, /天缺人・查看日期/, 'shortage'],
    [4, /月結對帳/, 'monthly'],
    [4, /^庫存$/, 'stock'],
    [4, /^新增進貨$/, 'purchase'],
  ]) {
    const page = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2,
      locale: 'zh-TW', timezoneId: 'Asia/Taipei' });
    try {
      await page.goto(url, { waitUntil: 'networkidle' });
      const placeholder = page.locator('flt-semantics-placeholder');
      await placeholder.waitFor({state:'attached', timeout:12000});
      await placeholder.dispatchEvent('click');
      await page.waitForTimeout(2500);
      await page.mouse.click(390 / tabs * (tab + 0.5), 804);
      await page.waitForTimeout(1600);
      const find = re => page.getByRole('button', { name: re }).or(page.getByText(re)).first();
      const open = async (re, file) => {
        await find(re).click({ timeout: 4500 });
        await page.waitForTimeout(1600);
        if (file) {
          await page.mouse.move(2, 2);
          await page.waitForTimeout(300);
          await page.screenshot({ path: `${out}/${file}.png` });
        }
      };
      if (name === 'payroll' && !(await find(label).isVisible())) {
        await open(/打卡・薪資/); // 舊版需先展開卡片
      }
      if (name === 'shortage' && !(await find(label).isVisible())) continue;
      await open(label, name);
      // 僅查看，不確認請款、不存進貨、不送出盤點。
      if (name === 'monthly') await open(/^輸入廠商請款金額$/, 'quick');
      if (name === 'stock') {
        await open(/^餐食$/, 'food');
        await open(/^(開始盤點|盤點餐食 \d+ 項)$/, 'count');
      }
    } catch (error) {
      console.warn('略過內頁', name, error.message.split('\n')[0]);
    } finally {
      await page.close();
    }
  }
}
await b.close();
