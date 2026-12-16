// 預覽截圖用（合併前拿掉）：AI 營運長新舊畫面
import { chromium } from 'playwright';
import fs from 'node:fs';
const [base, out] = process.argv.slice(2);
fs.mkdirSync(out, { recursive: true });
const browser = await chromium.launch();
async function shot(name, query, { h = 1800, act } = {}) {
  const ctx = await browser.newContext({ viewport: { width: 390, height: h }, deviceScaleFactor: 2, locale: 'zh-TW', permissions: ['clipboard-read', 'clipboard-write'] });
  const page = await ctx.newPage();
  try {
    await page.goto(base + query, { waitUntil: 'load', timeout: 60000 });
    await page.waitForTimeout(9000);
    await page.screenshot({ path: `${out}/${name}.png` });
    if (act) await act(page, ctx, name);
  } catch (e) { console.log(name, 'failed', e.message); }
  await ctx.close();
}
async function semantics(page) {
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
  await page.waitForTimeout(1500);
}
async function pressConnect(page, ctx, name) {
  await semantics(page);
  const btn = page.getByRole('button', { name: /複製網址，打開 Claude/ });
  const popup = ctx.waitForEvent('page', { timeout: 8000 }).catch(() => null);
  await btn.click({ timeout: 8000 });
  const p = await popup;
  console.log(name, 'popup', p ? p.url() : 'none');
  const clip = await page.evaluate(() => navigator.clipboard.readText().catch((e) => 'ERR ' + e));
  console.log(name, 'clipboard', clip);
  fs.writeFileSync(`${out}/${name}-result.txt`, `popup: ${p ? p.url() : 'none'}\nclipboard: ${clip}\n`);
  await page.bringToFront();
  await page.waitForTimeout(2500);
  await page.screenshot({ path: `${out}/${name}-pressed.png` });
}
async function pickChatGPT(page, ctx, name) {
  await semantics(page);
  await page.getByRole('button', { name: /^ChatGPT$/ }).click({ timeout: 8000 });
  await page.waitForTimeout(1200);
  await page.screenshot({ path: `${out}/${name}-chatgpt.png` });
}
const q = '?auto=1&nonotice=1&shot=';
await shot('zg-1-owner', q + 'ai', { act: pressConnect });
await shot('zg-2-owner-chatgpt', q + 'ai', { act: pickChatGPT });
await shot('zg-3-owner-connected', q + 'ai-on');
await shot('zg-4-manager', '?auto=1&as=manager@demo&nonotice=1&shot=ai');
await browser.close();
