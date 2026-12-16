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
async function tap(name, { exact = false } = {}) {
  await sem();
  // 找文字（或標籤）含這個字的語意節點，挑面積最小的那個（最裡面那一層，才是按鈕本身）
  const boxes = await p.evaluate(({ name, exact }) => {
    const res = [];
    for (const e of document.querySelectorAll('flt-semantics')) {
      const own = (e.getAttribute('aria-label') || '') + ' ' + (e.textContent || '');
      const ok = exact ? (e.getAttribute('aria-label') || '').trim() === name || (e.textContent || '').trim() === name : own.includes(name);
      if (!ok) continue;
      const r = e.getBoundingClientRect();
      if (r.width > 0 && r.height > 0 && r.bottom > 0 && r.top < innerHeight) res.push({ x: r.x, y: r.y, w: r.width, h: r.height });
    }
    return res;
  }, { name, exact });
  boxes.sort((a, b) => a.w * a.h - b.w * b.h);
  if (boxes.length) {
    const bb = boxes[0];
    await p.mouse.click(bb.x + bb.w / 2, bb.y + bb.h / 2);
    await p.waitForTimeout(1800);
    return true;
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
await tap('更多', { exact: true });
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
