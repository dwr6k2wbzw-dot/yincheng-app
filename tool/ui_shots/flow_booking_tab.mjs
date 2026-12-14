// 預覽專用（上線前拿掉）：兩家店「訂位放下方分頁」的截圖。用法：node flow_booking_tab.mjs <網站根目錄網址> <輸出資料夾>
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
  await p.screenshot({ path: `${out}/${name}-0-first.png` });
  if (tapIndex != null) {
    await p.mouse.click((390 / tabs) * (tapIndex + 0.5), 844 - 40);
    await p.waitForTimeout(3000);
    await p.screenshot({ path: `${out}/${name}-1-tab${tapIndex}.png` });
  }
  await p.close();
}
const which = process.env.WHICH || 'new';
// 老闆：新版 6 個分頁（總覽、訂位、營收、帳務、進貨與庫存、班表），點第 2 個；舊版 5 個
await shot('?auto=1', which === 'new' ? 6 : 5, which === 'new' ? 1 : null, 'owner');
// 公用帳號（店裡平板）：打卡、訂位（舊版叫交接）、庫存、班表，點第 2 個
await shot('?auto=1&as=kiosk@demo', 4, 1, 'kiosk-yc');
await shot('?auto=1&as=kiosk-xc@demo', 4, 1, 'kiosk-xc');
await b.close();
