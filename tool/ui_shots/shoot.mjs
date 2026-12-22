// 預覽專用（只在 ui/pos-tablet-x，不進 PR）：
// 1. 跑客人點餐頁檢查（tool/book_check/order_check.cjs），結果寫進 order_check.txt
// 2. 等公版預覽（…/preview/ui-pos-tablet-x/）換成這個版本，照「客人掃碼點單 → 平板看單」走一遍、每一步截圖
// 用法同原本：node shoot.mjs <網址> <輸出資料夾>（只在「new」那一次動作）
import { chromium } from 'playwright';
import fs from 'node:fs';
import { spawnSync } from 'node:child_process';
const [url, out] = process.argv.slice(2);
fs.mkdirSync(out, { recursive: true });
if (!url.includes('/new/')) process.exit(0);
const log = [];
const say = (s) => { console.log(s); log.push(s); fs.writeFileSync(`${out}/log.txt`, log.join('\n') + '\n'); };

// ---- 1. 客人點餐頁檢查 ----
try {
  const src = fs.readFileSync('../new/tool/order/index.html', 'utf8');
  for (const [dir, u, k] of [['order', 'https://abc.supabase.co', 'sb_publishable_x'], ['demo', 'demo', 'demo']]) {
    fs.mkdirSync(`../site/${dir}`, { recursive: true });
    fs.writeFileSync(`../site/${dir}/index.html`, src.replaceAll('__SUPABASE_URL__', u).replaceAll('__SUPABASE_KEY__', k));
  }
  fs.copyFileSync('../new/tool/book_check/order_check.cjs', './order_check.cjs');
  const r = spawnSync('node', ['order_check.cjs'], { env: { ...process.env, PORT: '8080' }, encoding: 'utf8', timeout: 240000 });
  fs.writeFileSync(`${out}/order_check.txt`, `exit ${r.status}\n${r.stdout}\n${r.stderr}`);
  say(`order_check exit ${r.status}`);
} catch (e) {
  say(`order_check 跑不起來：${e.message}`);
}

// ---- 2. 公版預覽走一遍 ----
const BASE = 'https://dwr6k2wbzw-dot.github.io/yincheng-app/preview/ui-pos-tablet-x/';
const want = (process.env.GITHUB_SHA || '').slice(0, 8);
let live = '';
for (let i = 0; i < 80; i++) {
  try {
    live = (await (await fetch(`${BASE}version.txt?t=${Date.now()}`)).text()).trim();
  } catch (_) {}
  if (want && live === want) break;
  await new Promise((r) => setTimeout(r, 15000));
}
say(`預覽版本 ${live.slice(0, 20)}（要的是 ${want}）`);
if (!want || live !== want) process.exit(0);

const b = await chromium.launch();
const c = await b.newContext({ viewport: { width: 1180, height: 820 }, deviceScaleFactor: 2, locale: 'zh-TW', timezoneId: 'Asia/Taipei' });
const app = await c.newPage();
app.on('pageerror', (e) => say(`pageerror ${e.message}`));
const shot = async (p, name) => { await p.screenshot({ path: `${out}/${name}.png` }); say(`shot ${name}`); };
const step = async (name, f) => { try { await f(); } catch (e) { say(`✗ ${name}：${String(e.message).split('\n')[0]}`); } };
const btn = (name) => app.getByRole('button', { name }).first();

await app.goto(`${BASE}?as=new@demo.tw&store=${encodeURIComponent('晨光早餐')}&kind=other&nonotice=1&pos=full&a11y=1`, { waitUntil: 'networkidle' });
await app.waitForTimeout(10000);
await shot(app, '01-board-landscape');
await step('切到點單', async () => { await btn(/^點單/).click({ timeout: 8000 }); await app.waitForTimeout(1500); await shot(app, '02-counter-landscape'); });
await step('點兩樣', async () => {
  await btn(/原味蛋餅/).click({ timeout: 8000 });
  await btn(/紅茶/).click({ timeout: 8000 });
  await app.waitForTimeout(800);
  await shot(app, '03-counter-cart');
});
await step('現金收訖', async () => {
  await btn(/現金收訖/).click({ timeout: 8000 });
  await app.waitForTimeout(1500);
  await shot(app, '04-counter-sent');
  await app.waitForTimeout(7000);
  await shot(app, '05-auto-back-board');
});

// 客人用手機掃碼點一份（同一個瀏覽器，示範版會接進看單）
const guest = await c.newPage();
await guest.setViewportSize({ width: 390, height: 844 });
await step('客人點餐', async () => {
  await guest.goto(`${BASE}order/?k=demo`, { waitUntil: 'networkidle' });
  await guest.waitForSelector('[data-item]', { timeout: 15000 });
  await shot(guest, '06-guest-menu');
  await guest.locator('[data-item="i5"]').click();
  await guest.waitForTimeout(400);
  await shot(guest, '07-guest-options');
  await guest.locator('#add').click();
  await guest.locator('[data-item="i8"]').click();
  await guest.waitForTimeout(400);
  await shot(guest, '08-guest-two-items');
  await guest.locator('#barGo').click();
  await guest.fill('#gname', '陳小姐');
  await guest.fill('#gtail', '5678');
  await guest.waitForTimeout(300);
  await shot(guest, '09-guest-confirm');
  await guest.locator('#send').click();
  await guest.waitForSelector('.num', { timeout: 8000 });
  await guest.waitForTimeout(500);
  await shot(guest, '10-guest-sent');
});
await step('平板出現掃碼單', async () => {
  await app.bringToFront();
  await app.waitForTimeout(13000);
  await shot(app, '11-board-qr-arrived');
  await btn(/^接單/).click({ timeout: 8000 });
  await app.waitForTimeout(2500);
  await shot(app, '12-board-accepted');
});
await step('客人看到製作中', async () => {
  await guest.bringToFront();
  await guest.waitForTimeout(9000);
  await shot(guest, '13-guest-making');
});
await step('完成，客人看到做好了', async () => {
  await app.bringToFront();
  await app.getByRole('button', { name: /^完成/ }).last().click({ timeout: 8000 });
  await app.waitForTimeout(2500);
  await shot(app, '14-board-after-done');
  await guest.bringToFront();
  await guest.waitForTimeout(9000);
  await shot(guest, '15-guest-ready');
});
await step('待收款', async () => {
  await app.bringToFront();
  await btn(/^待收款/).click({ timeout: 8000 });
  await app.waitForTimeout(1500);
  await shot(app, '14b-board-unpaid');
  await btn(/^進行中/).click({ timeout: 8000 });
  await app.waitForTimeout(1000);
});
await step('字大一點', async () => {
  await btn(/^更多$/).last().click({ timeout: 8000 });
  await app.waitForTimeout(800);
  await shot(app, '14c-more-menu');
  await app.getByRole('menuitem', { name: /字大一點/ }).click({ timeout: 8000 });
  await app.waitForTimeout(1500);
  await shot(app, '14d-board-bigger');
  await btn(/^更多$/).last().click({ timeout: 8000 });
  await app.waitForTimeout(800);
  await app.getByRole('menuitem', { name: /字小一點/ }).click({ timeout: 8000 });
  await app.waitForTimeout(1000);
});
await step('平板直放', async () => {
  await app.bringToFront();
  await app.setViewportSize({ width: 820, height: 1180 });
  await app.waitForTimeout(2000);
  await shot(app, '16-board-portrait');
  await btn(/^點單/).click({ timeout: 8000 });
  await app.waitForTimeout(1500);
  await shot(app, '17-counter-portrait');
  await btn(/^看單/).click({ timeout: 8000 });
  await app.waitForTimeout(1000);
});
await step('手機', async () => {
  await app.setViewportSize({ width: 390, height: 844 });
  await app.waitForTimeout(2000);
  await shot(app, '18-board-phone');
});
await step('手機橫放', async () => {
  await app.setViewportSize({ width: 844, height: 390 });
  await app.waitForTimeout(2000);
  await shot(app, '18b-board-phone-landscape');
});
await step('小平板直放、一般平板橫放', async () => {
  await app.setViewportSize({ width: 744, height: 1133 });
  await app.waitForTimeout(2000);
  await shot(app, '18c-board-ipad-mini-portrait');
  await app.setViewportSize({ width: 1080, height: 810 });
  await app.waitForTimeout(2000);
  await shot(app, '18d-board-ipad-landscape');
});
await step('離開全螢幕', async () => {
  await app.setViewportSize({ width: 1180, height: 820 });
  await app.waitForTimeout(1500);
  await btn(/離開全螢幕/).click({ timeout: 8000 });
  await app.waitForTimeout(2500);
  await shot(app, '19-embedded');
});
await b.close();
say('done');
