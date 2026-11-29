// 舊網址轉址（2026-11-30，tool/book/index.html、cancel.html 最前面那段）的檢查：GitHub Pages 的 …/yincheng-app/book/… 轉到
// booking.barcitynorth.com 的同一頁，網址參數照帶；舊的 book/?s=xcw 轉到專屬網址；沒帶 ref 時從來源網址認出來源；
// 舊網址上 GA4 不會載入；新網址、功能許願的預覽（…/preview/<代號>/book/）不轉。
// 兩個網域的請求都攔下來，回這個資料夾裡的檔案（index.html 放進 GA4，跟部署一樣），不會連到真的網站；GA、資料庫的請求也都攔下。
// 用法（要有 playwright）：node tool/book_check/redirect_check.cjs
const { chromium } = require('playwright');
const { execFileSync } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');
const book = path.join(__dirname, '..', 'book');
let pass = 0, fail = 0;
const check = (name, got, want) => { const y = JSON.stringify(got) === JSON.stringify(want); y ? pass++ : fail++; console.log((y ? 'PASS ' : 'FAIL ') + name + (y ? '' : '  got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want))); };

const tmp = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'redir-')), 'index.html');
fs.copyFileSync(path.join(book, 'index.html'), tmp);
execFileSync('python3', [path.join(book, 'ga.py'), 'G-6G8JJPVC7B', 'https://booking.barcitynorth.com', tmp]);
const pages = { 'index.html': fs.readFileSync(tmp, 'utf8'), 'cancel.html': fs.readFileSync(path.join(book, 'cancel.html'), 'utf8') };
const OLD = 'https://dwr6k2wbzw-dot.github.io/yincheng-app/book/';
const NEW = 'https://booking.barcitynorth.com/';

// 打開 url（來源網址 referer），回傳最後停在哪個網址、有沒有連到 Google
async function visit(url, referer) {
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});
  const p = await b.newPage();
  const gaFrom = [];  // 連到 GA 的時候頁面在哪個網址
  await p.route(/googletagmanager\.com|google-analytics\.com|analytics\.google\.com|supabase\.co|fonts\.(googleapis|gstatic)\.com/, (r) => {
    if (!/fonts|supabase/.test(r.request().url())) gaFrom.push(r.request().frame().url());
    r.fulfill({ status: 204, body: '' });
  });
  await p.route(/^https:\/\/(dwr6k2wbzw-dot\.github\.io|booking\.barcitynorth\.com)\//, (r) => {
    const u = new URL(r.request().url());
    const file = u.pathname.endsWith('cancel.html') ? 'cancel.html' : /\.html$|\/$/.test(u.pathname) ? 'index.html' : null;
    if (file) return r.fulfill({ status: 200, contentType: 'text/html; charset=utf-8', body: pages[file] });
    const local = path.join(book, path.basename(u.pathname));
    return fs.existsSync(local) ? r.fulfill({ status: 200, path: local }) : r.fulfill({ status: 404, body: '' });
  });
  await p.goto(url, { referer, waitUntil: 'load' });
  await p.waitForTimeout(400);
  const end = p.url();
  await b.close();
  return { end, gaFrom };
}

(async () => {
  let r = await visit(OLD + 'xcw/?lang=en&ref=ig');
  check('專屬網址：轉到新網址同一頁，參數照帶', r.end, NEW + 'xcw/?lang=en&ref=ig');
  check('舊網址上沒有載入 GA4，新網址才載入', [r.gaFrom.some((u) => u.startsWith(OLD)), r.gaFrom.some((u) => u.startsWith(NEW))], [false, true]);

  r = await visit(OLD + '?s=yincheng&d=2026-12-01&p=4&lang=ja', 'https://www.google.com/');
  check('舊的 ?s=yincheng：轉到 /yincheng/，日期人數語言照帶，從 Google 來帶 ref=google', r.end, NEW + 'yincheng/?d=2026-12-01&p=4&lang=ja&ref=google');

  r = await visit(OLD + 'xcw/en/', 'https://l.instagram.com/');
  check('英文頁：轉到 /xcw/en/，從 IG 來帶 ref=ig', r.end, NEW + 'xcw/en/?ref=ig');

  r = await visit(OLD + 'yincheng/?ref=site', 'https://www.google.com/');
  check('網址已經帶 ref：不改', r.end, NEW + 'yincheng/?ref=site');

  r = await visit(OLD + 'xcw/?utm_source=line', 'https://www.google.com/');
  check('網址帶 utm_source：不另外加 ref', r.end, NEW + 'xcw/?utm_source=line');

  r = await visit(OLD + 'xcw/?utm_source=' + 'x'.repeat(25), 'https://www.google.com/');
  check('utm_source 格式不對（新頁不收）：照來源網址補 ref=google，utm_source 照帶', r.end, NEW + 'xcw/?utm_source=' + 'x'.repeat(25) + '&ref=google');

  r = await visit(OLD + 'xcw/?ref=Bad%20Ref', 'https://www.google.com/');
  check('ref 格式不對：照來源網址補成 ref=google', r.end, NEW + 'xcw/?ref=google');

  r = await visit(OLD + 'xcw/', 'https://inline.app/booking/abc');
  check('不認得的來源網站：不加 ref', r.end, NEW + 'xcw/');

  r = await visit(OLD + '?s=lane-bar&lang=zh');
  check('沒有專屬網址的店：轉到新網址的 ?s=', r.end, NEW + '?s=lane-bar&lang=zh');

  r = await visit(OLD + 'index.html?s=xcw');
  check('book/index.html?s=xcw 也轉到 /xcw/', r.end, NEW + 'xcw/');

  r = await visit(OLD + 'cancel.html?t=tok-abc&lang=en#x');
  check('取消頁：取消碼、語言、# 後面照帶', r.end, NEW + 'cancel.html?t=tok-abc&lang=en#x');

  r = await visit(NEW + 'xcw/?lang=zh&ref=site', 'https://barcitynorth.com/');
  check('新網址本身不轉', r.end, NEW + 'xcw/?lang=zh&ref=site');

  r = await visit('https://dwr6k2wbzw-dot.github.io/yincheng-app/preview/abc123/book/?s=xcw');
  check('功能許願的預覽不轉', r.end, 'https://dwr6k2wbzw-dot.github.io/yincheng-app/preview/abc123/book/?s=xcw');

  console.log(`\n${pass} pass / ${fail} fail`);
  process.exit(fail ? 1 : 0);
})();
