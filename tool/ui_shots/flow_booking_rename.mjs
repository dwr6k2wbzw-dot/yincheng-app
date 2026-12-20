// 預覽專用（上線前拿掉）：兩家店「右下角按鈕 電話訂位 → 新增訂位」的截圖。用法：node flow_booking_rename.mjs <網站根目錄網址> <輸出資料夾>
import { chromium } from 'playwright';
import fs from 'node:fs';
const [base, out] = process.argv.slice(2);
fs.mkdirSync(out, { recursive: true });
const b = await chromium.launch();
async function shot(query, tabs, tapIndex, name) {
  const p = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, locale: 'zh-TW', timezoneId: 'Asia/Taipei' });
  p.on('pageerror', (e) => console.log('pageerror', e.message));
  await p.goto(base + query, { waitUntil: 'networkidle' });
  await p.waitForTimeout(7000);
  await p.mouse.click((390 / tabs) * (tapIndex + 0.5), 844 - 40);
  await p.waitForTimeout(3000);
  // 切到「列表」，右下角的大按鈕才出來
  await p.mouse.click(49, 354);
  await p.waitForTimeout(2500);
  await p.screenshot({ path: `${out}/${name}-1-列表.png` });
  await p.close();
}
await shot('?auto=1', 6, 1, 'owner');
await shot('?auto=1&as=kiosk-xc@demo', 4, 1, 'kiosk-xc');
await b.close();
