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
const shot = async name => {
  await p.waitForTimeout(1100);
  await p.screenshot({ path: out + '/' + name + '.png' });
};
await shot('overview');
if (url.includes('/new/')) {
  await p.mouse.move(191,501);
  await p.mouse.wheel(0,640);
  await shot('draft');
  await p.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
  await p.waitForTimeout(1050);
  const pay = p.getByRole('button',{name:'照班表自動帶入薪資'}).first();
  if (await pay.isVisible()) {
    console.log('找到照班表帶入按鈕');
    await pay.click({timeout:3000}).catch(()=>{});
    await shot('confirm');
  }
}
await b.close();