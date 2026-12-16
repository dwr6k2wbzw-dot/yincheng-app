// 暫時的截圖腳本（成員權限預覽用，不合併）：new＝隱城模式示範版，old 這一輪改截公版預覽（掌櫃）
import { chromium } from 'playwright';
import fs from 'node:fs';
let [url, out] = process.argv.slice(2);
const saas = out.endsWith('old');
if (saas) url = 'https://dwr6k2wbzw-dot.github.io/yincheng-app/preview/ui-member-perms/?as=owner@demo';
fs.mkdirSync(out, { recursive: true });
const b = await chromium.launch();
const p = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, locale: 'zh-TW', timezoneId: 'Asia/Taipei' });
p.on('pageerror', (e) => console.log('pageerror', e.message));
await p.goto(url, { waitUntil: 'networkidle' });
await p.waitForTimeout(7000);
let n = 0;
const shot = async (name) => { await p.waitForTimeout(1500); await p.screenshot({ path: `${out}/${String(++n).padStart(2, '0')}-${name}.png` }); };
const sem = async () => {
  await p.evaluate(() => { const e = document.querySelector('flt-semantics-placeholder'); if (e) e.click(); });
  await p.waitForTimeout(800);
};
const labels = async () => p.evaluate(() => [...document.querySelectorAll('flt-semantics')]
  .map((e) => (e.getAttribute('aria-label') || '') + '|' + (e.getAttribute('role') || '') + '|' + (e.childElementCount ? '' : (e.textContent || '')))
  .filter((s) => s.replace(/\|/g, '').trim()));
async function tap(name, { exact = false, last = false } = {}) {
  await sem();
  const loc = p.locator('flt-semantics').filter({ hasText: exact ? new RegExp(`^${name}$`) : name });
  const byLabel = p.locator(`flt-semantics[aria-label*="${name}"]`);
  for (const c of [byLabel, loc]) {
    const k = await c.count();
    for (let i = 0; i < k; i++) {
      const el = last ? c.nth(k - 1 - i) : c.nth(i);
      const bb = await el.boundingBox();
      if (bb && bb.width > 0 && bb.height > 0 && bb.width < 390 * 1.01 && bb.height < 300) {
        await p.mouse.click(bb.x + bb.width / 2, bb.y + bb.height / 2);
        await p.waitForTimeout(1800);
        return true;
      }
    }
  }
  console.log('NOT FOUND', name);
  fs.appendFileSync(`${out}/labels.txt`, `--- not found ${name}\n` + (await labels()).join('\n') + '\n');
  return false;
}
async function scroll(dy) { await p.mouse.move(195, 450); await p.mouse.wheel(0, dy); await p.waitForTimeout(1200); }
await p.keyboard.press('Escape'); // 公版示範版的說明視窗
await p.waitForTimeout(800);
await sem();
fs.writeFileSync(`${out}/labels-home.txt`, (await labels()).join('\n'));
// 員工頁
if (saas) { await tap('更多') || await p.mouse.click(368, 28); await p.waitForTimeout(1200); }
else { await tap('更多'); }
fs.writeFileSync(`${out}/labels-more.txt`, (await labels()).join('\n'));
await tap('員工', { exact: true });
await shot('員工頁-App成員');
await scroll(700); await shot('員工頁-App成員-下面');
await scroll(-3000);
// 自訂成員（會計）的權限頁
await tap('林會計');
await shot('權限頁-自訂成員-會計');
await scroll(800); await shot('權限頁-自訂成員-會計-下面');
await scroll(800); await shot('權限頁-自訂成員-會計-最下面');
await p.goBack().catch(() => {});
await p.keyboard.press('Escape'); await p.waitForTimeout(800);
await tap('返回') || await tap('Back');
fs.writeFileSync(`${out}/labels-staff.txt`, (await labels()).join('\n'));
await scroll(-3000);
// 一般正職的權限頁（照身分預設）
const names = (await labels()).filter((s) => s.includes('權限照'));
fs.appendFileSync(`${out}/labels-staff.txt`, '\n=== rows\n' + names.join('\n'));
if (names.length) { await tap(names[0].split('|')[0].split('\n')[0].slice(0, 6)); await shot('權限頁-照身分預設'); await tap('返回') || await tap('Back'); }
// 邀請成員 → 自訂
await tap('邀請成員');
await shot('邀請成員');
await tap('自訂', { exact: true });
await shot('邀請成員-自訂');
await scroll(600); await shot('邀請成員-自訂-下面');
await scroll(600); await shot('邀請成員-自訂-最下面');
await b.close();
