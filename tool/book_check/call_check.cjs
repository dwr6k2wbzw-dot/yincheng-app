// 取餐叫號螢幕（tool/call，ops 0285）檢查：正式版問 pos_call_board 的參數、製作中／可以來拿、新號碼閃一下、
// 連不上寫重試、代號錯了停下來；示範版讀示範 App 寫在瀏覽器的號碼（10 分鐘以前的不放）。
// 用法：mkdir -p /tmp/cc/call /tmp/cc/demo && sed 's#__SUPABASE_URL__#https://abc.supabase.co#;s#__SUPABASE_KEY__#sb_publishable_x#' tool/call/index.html > /tmp/cc/call/index.html
//       sed 's#__SUPABASE_URL__#demo#;s#__SUPABASE_KEY__#demo#' tool/call/index.html > /tmp/cc/demo/index.html
//       cd /tmp/cc && python3 -m http.server 8769 &   然後 node tool/book_check/call_check.cjs（PORT= 可改埠號）
const { chromium } = require('playwright');
const port = process.env.PORT || 8769;
let fail = 0;
const ok = (c, m) => { console.log((c ? '  ✓ ' : '  ✗ ') + m); if (!c) fail++; };
const nums = (p, id) => p.$$eval(`#${id} .n`, (els) => els.map((e) => e.textContent));

(async () => {
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});

  console.log('正式版：號碼分兩邊、新的閃一下、網路斷了寫重試');
  {
    const p = await b.newPage({ viewport: { width: 1280, height: 720 } });
    const calls = [];
    let step = 0;
    await p.route('https://abc.supabase.co/**', async (r) => {
      calls.push(JSON.parse(r.request().postData() || '{}'));
      step += 1;
      if (step === 1) return r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ store: '測試早餐', making: [12, 13, 14], ready: [11] }) });
      if (step === 2) return r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ store: '測試早餐', making: [13, 14], ready: [12, 11] }) });
      return r.fulfill({ status: 503, contentType: 'application/json', body: '{"message":"down"}' });
    });
    await p.goto(`http://localhost:${port}/call/?k=storekey`);
    await p.waitForFunction(() => document.querySelectorAll('#ready .n').length === 1);
    ok(calls[0] && calls[0].p_store_key === 'storekey', '用網址上的代號問 pos_call_board');
    ok((await p.textContent('#store')).includes('測試早餐'), '上面寫店名');
    ok(JSON.stringify(await nums(p, 'making')) === '["12","13","14"]', '製作中 12、13、14');
    ok(JSON.stringify(await nums(p, 'ready')) === '["11"]', '可以來拿 11');
    ok(await p.locator('#ready .n.new').count() === 0, '第一次打開不閃');
    await p.waitForFunction(() => document.querySelectorAll('#ready .n').length === 2, null, { timeout: 8000 });
    ok(JSON.stringify(await nums(p, 'ready')) === '["12","11"]', '按完成的 12 跳到可以來拿、新的在前面');
    ok(await p.locator('#ready .n.new').count() === 1, '新出現的號碼閃一下');
    ok(!(await nums(p, 'making')).includes('12'), '12 不在製作中了');
    await p.waitForFunction(() => document.getElementById('err').textContent.includes('重試'), null, { timeout: 25000 });
    ok(JSON.stringify(await nums(p, 'ready')) === '["12","11"]', '連不上時號碼留著');
    await p.close();
  }

  console.log('正式版：代號錯了');
  {
    const p = await b.newPage();
    await p.route('https://abc.supabase.co/**', (r) => r.fulfill({ status: 404, contentType: 'application/json', body: '{"code":"P0002","message":"找不到這家店的叫號螢幕"}' }));
    await p.goto(`http://localhost:${port}/call/?k=nope`);
    await p.waitForFunction(() => document.getElementById('err').textContent.includes('找不到'));
    ok(true, '寫找不到、請從 App 重新打開');
    await p.close();
  }

  console.log('示範版：讀示範 App 寫的號碼');
  {
    const p = await b.newPage();
    await p.goto(`http://localhost:${port}/demo/?k=demo1`);
    await p.evaluate(() => {
      const now = Date.now();
      localStorage.setItem('flutter.zg_demo_call_demo1', JSON.stringify(JSON.stringify({
        store: '示範早餐店', making: [5, 6], ready: [{ n: 4, t: now - 60e3 }, { n: 3, t: now - 11 * 60e3 }]
      })));
    });
    await p.reload();
    await p.waitForFunction(() => document.querySelectorAll('#making .n').length === 2);
    ok(JSON.stringify(await nums(p, 'ready')) === '["4"]', '10 分鐘以前完成的不放');
    ok((await p.textContent('#store')).includes('示範早餐店'), '店名');
    await p.close();
  }

  await b.close();
  console.log(fail ? `失敗 ${fail} 項` : '全部通過');
  process.exit(fail ? 1 : 0);
})();
