// 客人點餐頁（tool/order）檢查：示範版點一份送出、外帶沒稱呼擋下、暫停時不能送、正式版送出的參數、餐點照片。
// 用法：mkdir -p /tmp/oc/order /tmp/oc/demo && sed 's#__SUPABASE_URL__#https://abc.supabase.co#;s#__SUPABASE_KEY__#sb_publishable_x#' tool/order/index.html > /tmp/oc/order/index.html
//       sed 's#__SUPABASE_URL__#demo#;s#__SUPABASE_KEY__#demo#' tool/order/index.html > /tmp/oc/demo/index.html
//       cd /tmp/oc && python3 -m http.server 8768 &   然後 node tool/book_check/order_check.cjs（PORT= 可改埠號）
const { chromium } = require('playwright');
const port = process.env.PORT || 8768;
let fail = 0;
const ok = (c, m) => { console.log((c ? '  ✓ ' : '  ✗ ') + m); if (!c) fail++; };

const MENU = {
  store: '測試早餐', table: null, accepting: true, reason: null, max_items: 30,
  categories: [{ id: 'c1', name: '蛋餅' }, { id: 'c2', name: '飲料' }],
  groups: [{ id: 'g2', name: '冰塊', min: 1, max: 1, options: [{ id: '00000000-0000-4000-8000-000000000003', name: '正常冰', price: 0 }, { id: '00000000-0000-4000-8000-000000000004', name: '去冰', price: 0 }] }],
  items: [
    { id: '00000000-0000-4000-8000-000000000001', category: 'c1', name: '原味蛋餅', price: 30, groups: [] },
    { id: '00000000-0000-4000-8000-000000000002', category: 'c2', name: '紅茶', price: 20, groups: ['g2'] },
    { id: '00000000-0000-4000-8000-000000000009', category: 'c1', name: '蘿蔔糕', price: 35, sold_out: true, groups: [] }
  ]
};

async function page(b, url, routes) {
  const p = await b.newPage({ viewport: { width: 390, height: 844 } });
  const calls = [];
  if (routes) await p.route('https://abc.supabase.co/**', async (r) => {
    if (r.request().url().includes('/storage/v1/')) return r.fulfill({ status: 404, body: '' }); // 照片（ops 0285）
    const fn = r.request().url().split('/rpc/')[1];
    const body = JSON.parse(r.request().postData() || '{}');
    calls.push({ fn, body });
    const res = routes(fn, body);
    await r.fulfill({ status: res[0], contentType: 'application/json', body: JSON.stringify(res[1]) });
  });
  await p.goto(url);
  return { p, calls };
}

(async () => {
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});

  console.log('示範版：點一份紅茶送出');
  {
    const { p } = await page(b, `http://localhost:${port}/demo/?k=demo`);
    await p.waitForSelector('[data-item]');
    ok(await p.locator('.item.out').count() === 1, '賣完的蘿蔔糕不能點');
    await p.locator('[data-item="i8"]').click();
    ok(await p.locator('#add').count() === 0, '示範：豆漿沒有加料，按一下直接加');
    await p.locator('[data-item="i8"]').click();
    ok((await p.locator('#barSum').textContent()).includes('2'), '再按一次變 2 杯');
    await p.reload();
    await p.waitForSelector('[data-item]');
    await p.locator('[data-item="i5"]').click();
    ok(await p.locator('.chip.on').first().textContent() === '正常冰', '必選單選先幫忙選第一個');
    await p.locator('#add').click();
    ok((await p.locator('#barSum').textContent()).includes('$20'), '下方顯示 1 份 $20');
    await p.locator('#barGo').click();
    await p.fill('#gname', '王先生');
    await p.fill('#gtail', '12');
    await p.locator('#send').click();
    ok((await p.locator('#cerr').textContent()).includes('4 個數字'), '末碼不是 4 個數字擋下');
    await p.fill('#gtail', '1234');
    await p.locator('#send').click();
    await p.waitForSelector('.num');
    ok((await p.locator('.num').textContent()) === '4', '送出後看到取餐號 4（接在示範版 App 的範例單後面）');
    ok((await p.locator('.state').textContent()).includes('等店家確認'), '狀態寫等店家確認');
    ok(p.url().includes('v='), '網址帶查看代號');
    await p.locator('#again').click();
    await p.waitForSelector('#mine');
    ok((await p.locator('#mine').textContent()).includes('4 號'), '回菜單看得到剛剛那張');
    await p.close();
  }

  console.log('正式版：桌子 QR，送出參數');
  {
    const { p, calls } = await page(b, `http://localhost:${port}/order/?k=storekey&t=tablekey`, (fn, body) => {
      if (fn === 'pos_menu_public') return [200, Object.assign({}, MENU, { table: { name: 'A3' } })];
      if (fn === 'pos_order_place') return [200, { number: 7, view_key: 'a'.repeat(32), total: 30, status: 'pending' }];
      if (fn === 'pos_order_view') return [200, { store: '測試早餐', number: 7, dine: 'in', table: 'A3', status: 'open', make_status: 'done', pay_status: 'unpaid', total: 30, items: [{ name: '原味蛋餅', qty: 1, options: [], total: 30 }] }];
      return [404, { message: 'x' }];
    });
    await p.waitForSelector('[data-item]');
    ok((await p.locator('.where').textContent()).includes('A3 桌'), '標題寫桌號');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    ok(await p.locator('#add').count() === 0, '沒有選項的餐點直接加，不跳框');
    await p.locator('#barGo').click();
    ok(await p.locator('[data-d]').count() === 0, '桌子 QR 不問內用外帶');
    await p.locator('#send').click();
    await p.waitForSelector('.num');
    const place = calls.find((c) => c.fn === 'pos_order_place');
    ok(place && place.body.p_store_key === 'storekey' && place.body.p_table_key === 'tablekey' && place.body.p_dine === 'in', '送出帶店家、桌子、內用');
    ok(place && place.body.p_items[0].qty === 1 && Array.isArray(place.body.p_items[0].options), '品項格式對');
    ok(place && /^[0-9a-f-]{36}$/.test(place.body.p_client_key), '帶一次性的訂單代號');
    ok(place && place.body.p_expected_total === 30, '帶客人看到的合計（ops 0302）');
    ok((await p.locator('.state').textContent()).includes('做好了'), '做好了寫請取餐');
    ok((await p.locator('.card').first().textContent()).includes('請到櫃檯付款'), '還沒付錢寫請到櫃檯付款');
    await p.close();
  }

  console.log('正式版：店家剛改了價錢（ops 0302，GPT CR-POS-01）');
  {
    let price = 30;
    const keys = [];
    const { p, calls } = await page(b, `http://localhost:${port}/order/?k=storekey&t=tablekey`, (fn, body) => {
      const m = JSON.parse(JSON.stringify(MENU)); m.table = { name: 'A3' }; m.items[0].price = price;
      if (fn === 'pos_menu_public') return [200, m];
      if (fn === 'pos_order_place') {
        keys.push(body.p_client_key);
        return body.p_expected_total === 40 ? [200, { number: 8, view_key: 'e'.repeat(32), total: 40, status: 'pending' }]
          : [400, { message: 'POS_PRICE：店家剛剛改了價錢，現在合計 40 元，請確認後再送出' }];
      }
      if (fn === 'pos_order_view') return [200, { store: '測試早餐', number: 8, dine: 'in', table: 'A3', status: 'cancelled', make_status: 'todo', pay_status: 'unpaid', total: 40, items: [] }];
      return [404, { message: 'x' }];
    });
    await p.waitForSelector('[data-item]');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    price = 40; // 店家在客人點的時候改了價錢
    await p.locator('#barGo').click();
    await p.locator('#send').click();
    await p.waitForFunction(() => (document.getElementById('cerr') || {}).textContent && document.getElementById('cerr').textContent.includes('重算'));
    ok((await p.locator('#cerr').textContent()).includes('合計 $40'), '說價錢改了、照新的價錢重算');
    ok(await p.locator('.num').count() === 0, '價錢不一樣就沒下單');
    await p.locator('#send').click();
    await p.waitForSelector('.num');
    ok(keys.length === 2 && keys[0] !== keys[1], '重算後換新的訂單代號再送');
    ok(calls.filter((c) => c.fn === 'pos_order_place').pop().body.p_expected_total === 40, '第二次帶新的合計');
    const card = await p.locator('.card').first().textContent();
    ok(card.includes('不用付款') && !card.includes('請到櫃檯付款'), '店家取消、還沒付錢：寫不用付款（GPT CR-POS-21）');
    await p.close();
  }

  console.log('正式版：外帶選幾點來拿');
  {
    const { p, calls } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => {
      if (fn === 'pos_menu_public') return [200, MENU];
      if (fn === 'pos_order_place') return [200, { number: 5, view_key: 'd'.repeat(32), total: 30, status: 'pending' }];
      if (fn === 'pos_order_view') return [200, { store: '測試早餐', number: 5, dine: 'out', table: null, status: 'pending', make_status: 'todo', pay_status: 'unpaid', total: 30, items: [], pickup_at: new Date(Date.now() + 30 * 60e3).toISOString() }];
      return [404, { message: 'x' }];
    });
    await p.waitForSelector('[data-item]');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    await p.locator('#barGo').click();
    await p.locator('[data-d="out"]').click();
    ok(await p.locator('[data-k="30"]').count() === 1, '外帶出現幾點來拿');
    await p.locator('[data-k="30"]').click();
    await p.locator('[data-d="in"]').click();
    ok(await p.locator('[data-k]').count() === 0, '內用不問幾點來拿');
    await p.locator('[data-d="out"]').click();
    await p.locator('[data-k="30"]').click();
    await p.locator('#send').click();
    await p.waitForSelector('.num');
    const place = calls.find((c) => c.fn === 'pos_order_place');
    const mins = place && place.body.p_pickup_at ? (new Date(place.body.p_pickup_at) - Date.now()) / 60e3 : -1;
    ok(mins >= 29 && mins <= 36, '送出帶取餐時間（30 分鐘後，對齊 5 分鐘）');
    ok((await p.locator('.where').textContent()).includes('來拿'), '看單頁寫幾點來拿');
    await p.close();
  }

  console.log('正式版：看單時網路斷一下，會自己再試');
  {
    let down = true;
    const { p } = await page(b, `http://localhost:${port}/order/?k=storekey&v=${'c'.repeat(32)}`, (fn) => {
      if (fn === 'pos_order_view') return down ? [503, { message: '連線失敗' }] : [200, { store: '測試早餐', number: 12, dine: 'out', table: null, status: 'open', make_status: 'todo', pay_status: 'unpaid', total: 30, items: [] }];
      return [200, MENU];
    });
    await p.waitForSelector('.banner');
    ok((await p.locator('.banner').first().textContent()).includes('會自動再試'), '連不上時寫會自動再試');
    down = false;
    await p.waitForSelector('.num', { timeout: 15000 });
    ok((await p.locator('.num').textContent()).includes('12'), '網路好了自己出現取餐號');
    await p.close();
  }

  console.log('備註不會帶到下一份；送出中不能改購物車');
  {
    let release;
    const gate = new Promise((r) => { release = r; });
    const { p, calls } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => {
      if (fn === 'pos_menu_public') return [200, MENU];
      return [200, { number: 9, view_key: 'b'.repeat(32), total: 30, status: 'pending' }];
    });
    await p.route('https://abc.supabase.co/rest/v1/rpc/pos_order_place', async (r) => { await gate; await r.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ number: 9, view_key: 'b'.repeat(32), total: 30, status: 'pending' }) }); });
    await p.waitForSelector('[data-item]');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000002"]').click();
    await p.fill('#note', '少糖');
    await p.locator('#add').click();
    await p.locator('[data-item="00000000-0000-4000-8000-000000000002"]').click();
    ok((await p.inputValue('#note')) === '', '下一份的備註是空的');
    await p.locator('#add').click();
    await p.locator('#barGo').click();
    await p.locator('#send').click();
    await p.waitForFunction(() => document.querySelector('#send') && document.querySelector('#send').textContent.includes('送出中'));
    ok(await p.locator('#send').isDisabled(), '送出中按鈕按不了');
    ok(await p.locator('[data-p="0"]').isDisabled(), '送出中不能加份數');
    release();
    await p.waitForSelector('.num');
    ok((await p.locator('.num').textContent()) === '9', '送好看到取餐號');
    await p.close();
  }

  console.log('正式版：暫停中、送出失敗');
  {
    const until = new Date(Date.now() + 30 * 60e3).toISOString();
    const { p } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => {
      if (fn === 'pos_menu_public') return [200, Object.assign({}, MENU, { accepting: false, reason: 'paused', paused_until: until })];
      return [400, { message: 'POS_CLOSED：店家暫停點餐' }];
    });
    await p.waitForSelector('[data-item]');
    ok((await p.locator('.banner').first().textContent()).includes('暫停到'), '最上面寫暫停到幾點');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    await p.locator('#barGo').click();
    ok(await p.locator('#send').isDisabled(), '暫停時送出按不了');
    await p.close();
  }
  {
    // 暫停結束：不用重新整理，點好的留著、送出鈕自己打開（Codex P2）
    const until = new Date(Date.now() + 30 * 60e3).toISOString();
    let open = false;
    const { p } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => {
      if (fn === 'pos_menu_public') return [200, open ? MENU : Object.assign({}, MENU, { accepting: false, reason: 'paused', paused_until: until })];
      return [400, { message: 'x' }];
    });
    await p.waitForSelector('[data-item]');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    await p.locator('#barGo').click();
    ok(await p.locator('#send').isDisabled(), '暫停中送出按不了');
    open = true;
    await p.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
    await p.waitForFunction(() => { const s = document.getElementById('send'); return s && !s.disabled; }, null, { timeout: 5000 });
    ok(true, '恢復後送出鈕自己打開');
    ok((await p.locator('#barSum').textContent()).startsWith('1 份'), '點好的還在');
    await p.close();
  }
  {
    const { p } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => {
      if (fn === 'pos_menu_public') return [200, MENU];
      return [400, { message: 'POS_ITEMS：有餐點賣完了，請重新整理菜單' }];
    });
    await p.waitForSelector('[data-item]');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    await p.locator('#barGo').click();
    await p.fill('#gname', '林小姐');
    await p.locator('#send').click();
    await p.waitForFunction(() => document.querySelector('#cerr') && document.querySelector('#cerr').textContent.length > 0);
    const t = await p.locator('#cerr').textContent();
    ok(t.includes('賣完') && !t.includes('POS_'), '錯誤寫中文、拿掉代碼');
    ok((await p.inputValue('#gname')) === '林小姐', '失敗後稱呼還在');
    await p.close();
  }

  console.log('正式版：送出沒收到回應（不確定單成立了沒）');
  {
    let n = 0;
    const { p, calls } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => {
      if (fn === 'pos_menu_public') return [200, MENU];
      if (fn === 'pos_order_place') return ++n === 1 ? [503, { message: 'upstream' }] : [200, { id: 'o1', number: 7, view_key: 'vk1', total: 30 }];
      return [200, { number: 7, status: 'pending', pay_status: 'unpaid', total: 30, lines: [] }];
    });
    await p.waitForSelector('[data-item]');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    await p.locator('#barGo').click();
    await p.locator('#send').click();
    await p.waitForFunction(() => document.querySelector('#cerr') && document.querySelector('#cerr').textContent.includes('不確定'));
    ok(await p.locator('[data-p]').first().isDisabled(), '不確定時不能改份數');
    ok((await p.locator('#send').textContent()).includes('再送一次'), '按鈕寫再送一次');
    ok(await p.locator('#giveup').count() === 1, '可以放棄重新點');
    await p.locator('#send').click();
    await p.waitForFunction(() => new URLSearchParams(location.search).get('v') === 'vk1');
    const keys = calls.filter((c) => c.fn === 'pos_order_place').map((c) => c.body.p_client_key);
    ok(keys.length === 2 && keys[0] === keys[1], '再送一次用同一個訂單代號');
    await p.close();
  }

  console.log('正式版：餐點照片（ops 0285）只放自己店資料夾的檔名');
  {
    const SID = '0f1e2d3c-4b5a-6978-8a9b-0c1d2e3f4a5b';
    const m = JSON.parse(JSON.stringify(MENU));
    m.items[0].image = SID + '/item-abc123.jpg';
    m.items[1].image = 'https://evil.example/x.jpg"onerror="alert(1)';
    const { p } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => fn === 'pos_menu_public' ? [200, m] : [200, {}]);
    await p.waitForSelector('[data-item]');
    const src = await p.locator('[data-item="00000000-0000-4000-8000-000000000001"] img').getAttribute('src');
    ok(src === 'https://abc.supabase.co/storage/v1/object/public/pos-images/' + SID + '/item-abc123.jpg', '有照片的餐點放小照片');
    ok(await p.locator('[data-item="00000000-0000-4000-8000-000000000002"] img').count() === 0, '奇怪的網址不放');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000002"]').click();
    ok(await p.locator('#sheetIn img').count() === 0, '選項框也不放奇怪的網址');
    await p.close();
  }

  console.log('第 7 批：完成＝可以來拿、購物車的稱呼備註、明確失敗解鎖（GPT CR-POS-18、24、25）');
  {
    const EGG = '[data-item="00000000-0000-4000-8000-000000000001"]';
    let step = 0, ready = new Date().toISOString();
    const { p, calls } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => {
      if (fn === 'pos_menu_public') return [200, MENU];
      if (fn === 'pos_order_place') { step++; return step === 1 ? [503, { message: 'upstream' }] : step === 2 ? [400, { message: 'POS_BUSY：店裡單子太多了，請稍後再點或到櫃檯點' }] : [200, { number: 8, view_key: 'vk2', total: 60 }]; }
      return [200, { store: '測試早餐', number: 8, dine: 'out', table: null, status: 'closed', make_status: 'served', pay_status: 'paid', total: 60, items: [], created_at: ready, ready_at: ready }];
    });
    await p.waitForSelector('[data-item]');
    await p.locator(EGG).click();
    await p.locator('#barGo').click();
    await p.fill('#gname', '林小姐'); await p.fill('#gtail', '1234'); await p.fill('#onote', '不要筷子');
    await p.locator('#x').click();
    await p.locator(EGG).click();
    await p.locator('#barGo').click();
    ok([await p.inputValue('#gname'), await p.inputValue('#gtail'), await p.inputValue('#onote')].join() === '林小姐,1234,不要筷子', '關掉購物車再加一份：稱呼、末四碼、備註還在');
    await p.locator('#send').click();
    await p.waitForFunction(() => document.querySelector('#cerr').textContent.includes('不確定'));
    await p.locator('#send').click();
    await p.waitForFunction(() => document.querySelector('#cerr').textContent.includes('單子太多'));
    ok(await p.locator('[data-p]').first().isEnabled() && await p.locator('#giveup').count() === 0, '再送時店家清楚說沒收：購物車解鎖');
    await p.locator('#send').click();
    await p.waitForSelector('.state');
    ok((await p.locator('.state').textContent()) === '做好了，請到櫃檯取餐', '店家按完成：叫客人來拿，不寫已取餐');
    const n0 = calls.filter((c) => c.fn === 'pos_order_view').length;
    await p.waitForTimeout(10600);
    ok(calls.filter((c) => c.fn === 'pos_order_view').length > n0, '還會繼續更新');
    await p.locator('#again').click();
    await p.waitForSelector('[data-item]');
    await p.locator(EGG).click();
    await p.locator('#barGo').click();
    ok([await p.inputValue('#gname'), await p.inputValue('#gtail'), await p.inputValue('#onote')].join('') === '', '下一張單：稱呼、備註是空白的');
    ready = new Date(Date.now() - 40 * 60e3).toISOString();
    await p.goto(`http://localhost:${port}/order/?k=storekey&v=vk2`);
    await p.waitForSelector('.state');
    ok((await p.locator('.state').textContent()).includes('謝謝光臨'), '做好半小時以後：謝謝光臨');
    await p.close();
  }

  await b.close();
  console.log(fail ? `失敗 ${fail} 項` : '全部通過');
  process.exit(fail ? 1 : 0);
})();
