// 預覽分支專用（不合併）：直接打開小城外文件庫的三個畫面截圖，深色、淺色各一份
import { chromium } from 'playwright';
import fs from 'node:fs';
const [url, out] = process.argv.slice(2);
fs.mkdirSync(out, { recursive: true });
const base = url.replace(/\?.*$/, '');
const b = await chromium.launch();
for (const light of ['0', '1']) {
  for (const shot of ['docs', 'stmt', 'detail']) {
    const p = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, locale: 'zh-TW', timezoneId: 'Asia/Taipei' });
    p.on('pageerror', (e) => console.log('pageerror', shot, e.message));
    await p.goto(`${base}?shot=${shot}&light=${light}`, { waitUntil: 'networkidle' });
    await p.waitForTimeout(8000);
    const tag = `${shot}${light === '1' ? '-light' : ''}`;
    await p.screenshot({ path: `${out}/${tag}-a.png` });
    await p.mouse.move(195, 450);
    await p.mouse.wheel(0, 650);
    await p.waitForTimeout(1500);
    await p.screenshot({ path: `${out}/${tag}-b.png` });
    await p.close();
  }
}
await b.close();
