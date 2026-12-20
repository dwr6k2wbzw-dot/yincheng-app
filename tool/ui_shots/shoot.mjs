// 畫面截圖檢查（ui-shots.yml）：開示範版 App，依序點下方分頁截圖。
// 用法：node shoot.mjs <網址> <輸出資料夾>
import { chromium } from 'playwright';
import fs from 'node:fs';
const [url, out] = process.argv.slice(2);
fs.mkdirSync(out, { recursive: true });
if (new URL(url).hostname !== 'localhost') throw Error('Local demo only');
const b = await chromium.launch();
const p = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, locale: 'zh-TW', timezoneId: 'Asia/Taipei' });
p.on('pageerror', (e) => console.log('pageerror', e.message));
await p.goto(url, { waitUntil: 'networkidle' });
await p.waitForTimeout(6000); // 等 Flutter 與中文字型載入
// 本次月結對帳專用示範檢查，只跑在 GitHub Actions 的本機假資料版。
await p.mouse.click(228,804);
await p.waitForTimeout(2200);
await p.mouse.click(125,378);
await p.waitForTimeout(2400);
for (const width of [320,600,390]) {
  await p.setViewportSize({width,height:844});
  await p.waitForTimeout(1250);
  await p.screenshot({path: out + '/monthly-' + width + '.png'});
}
await p.mouse.click(163,307);
await p.waitForTimeout(1700);
await p.screenshot({path: out + '/entry-390.png'});
await b.close();
