// 預覽：員工頁「離職」流程（兩家店，示範版假資料）。ui-shots.yml 對新版跑 tool/ui_shots/flow_*.mjs。
// 用法：node flow_staff_leave.mjs <網址> <輸出資料夾>
import { chromium } from 'playwright';
import fs from 'node:fs';
const [url, out] = process.argv.slice(2);
fs.mkdirSync(out, { recursive: true });
const W = 390, H = 844;
const b = await chromium.launch();
const p = await b.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: 2, locale: 'zh-TW', timezoneId: 'Asia/Taipei' });
p.on('pageerror', (e) => console.log('pageerror', e.message));
await p.goto(url, { waitUntil: 'networkidle' });
await p.waitForTimeout(7000);
await p.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
await p.waitForTimeout(1500);
let n = 0;
const shot = async (name) => { await p.waitForTimeout(800); await p.screenshot({ path: `${out}/${String(n++).padStart(2, '0')}-${name}.png` }); };
const q = (t, exact) => exact
  ? p.locator(`xpath=//*[@aria-label="${t}" or normalize-space(text())="${t}"]`)
  : p.locator(`xpath=//*[contains(@aria-label,"${t}") or contains(text(),"${t}")]`);
async function find(t, { exact = false, minY = 50, maxY = H - 8, scroll = true } = {}) {
  for (let i = 0; i < 14; i++) {
    const loc = q(t, exact);
    const c = await loc.count();
    for (let k = c - 1; k >= 0; k--) {
      const bb = await loc.nth(k).boundingBox().catch(() => null);
      if (bb && bb.height > 0 && bb.y >= minY && bb.y + bb.height / 2 <= maxY) return bb;
    }
    if (!scroll) break;
    await p.mouse.move(W / 2, H / 2);
    await p.mouse.wheel(0, 350);
    await p.waitForTimeout(700);
  }
  console.log('找不到', t);
  return null;
}
async function tap(t, opts) {
  const bb = await find(t, opts);
  if (!bb) return false;
  await p.mouse.click(bb.x + bb.width / 2, bb.y + bb.height / 2);
  await p.waitForTimeout(2000);
  return true;
}
const top = async () => { await p.mouse.move(W / 2, H / 2); for (let k = 0; k < 10; k++) await p.mouse.wheel(0, -5000); await p.waitForTimeout(800); };
const bottom = async () => { await p.mouse.move(W / 2, H / 2); for (let k = 0; k < 10; k++) await p.mouse.wheel(0, 5000); await p.waitForTimeout(1200); };

try {
  await shot('home');
  await tap('班表', { minY: H - 110, scroll: false });
  await tap('排班人員');
  await tap('到員工資料');
  await shot('staff-list');
  await bottom();
  await shot('staff-footer');
  await top();
  await tap('李芳芳');
  await shot('sheet');
  if (await find('從員工名單拿掉；以前', {})) await shot('sheet-leave');
  await tap('從員工名單拿掉；以前');
  await shot('date-picker');
  // 最後工作日選前天（台北時間）
  const d = new Date(Date.now() + 8 * 3600e3 - 2 * 86400e3);
  const label = `${d.getUTCMonth() + 1}月${d.getUTCDate()}日`;
  if (!(await tap(label, { scroll: false }))) await tap(String(d.getUTCDate()), { exact: true, scroll: false });
  await shot('date-picked');
  if (!(await tap('確定', { exact: true, scroll: false }))) await tap('OK', { exact: true, scroll: false });
  await shot('confirm-dialog');
  await tap('確定離職', { exact: true, scroll: false });
  await shot('after-leave');
  await bottom();
  await shot('departed-collapsed');
  await tap('已離職（');
  await bottom();
  await shot('departed-open');
  await tap('李芳芳');
  await shot('departed-sheet');
  await bottom();
  await shot('departed-sheet-bottom');
} catch (e) {
  console.log('flow error', e.message);
  await shot('error');
}
await b.close();
