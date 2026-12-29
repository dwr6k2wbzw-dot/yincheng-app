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

  console.log('示範版：跟示範 App 對得上（店名、取餐號；全店實測 2026-12-30 C02、第三份報告 三-2、三-7）');
  {
    const p = await b.newPage({ viewport: { width: 390, height: 844 } });
    // 店家在 App 的別頁待了 10 分鐘（沒有再寫）：照最後寫的那一份（GPT 驗收 ZD30：客人先看到 5 號，店家回到看單變成 10 號）
    const wrap = (x) => JSON.stringify(JSON.stringify(x)), at = Date.now() - 10 * 60e3;
    await p.addInitScript(([next]) => { if (!localStorage.getItem('flutter.zg_demo_qr_next')) localStorage.setItem('flutter.zg_demo_qr_next', next); },
      [wrap({ drink: { n: 21, at, store: '街角飲料' }, meal: { n: 8, at, store: '巷口早餐' } })]);
    await p.goto(`http://localhost:${port}/demo/?k=demo`);
    await p.waitForSelector('[data-item]');
    ok(await p.locator('h1').first().textContent() === '巷口早餐', '早餐店的點餐頁：店名跟示範 App 一樣');
    ok((await p.textContent('body')).includes('正式版在店家休息時間不收單'), '寫清楚示範版幾點都能點');
    await p.locator('[data-item="i7"]').click();
    await p.locator('#barGo').click();
    await p.fill('#gname', '王先生');
    await p.fill('#gtail', '1234');
    await p.locator('#send').click();
    await p.waitForSelector('.big, .num', { timeout: 4000 }).catch(() => {});
    await p.waitForTimeout(600);
    ok(/(^|\D)8(\D|$)/.test(await p.innerText('body')) && !/21/.test(await p.innerText('body')), '取餐號照早餐店那一份的下一號（不是飲料店的 21）');
    // 別的示範分頁剛占住、還沒給號碼：客人這一頁照舊顯示原本的號碼
    const v = await p.evaluate(() => Object.keys(JSON.parse(localStorage.getItem('zg_demo_orders')))[0]);
    await p.evaluate(([v, s]) => localStorage.setItem('flutter.zg_demo_qr_state', s), [v, wrap({ [v]: { by: 'x', at } })]);
    await p.waitForTimeout(6500);
    ok(!/undefined|NaN/.test(await p.innerText('body')), '還沒給號碼時不會顯示 undefined');
    await p.goto(`http://localhost:${port}/demo/?k=demodrink1`);
    await p.waitForSelector('[data-item]');
    ok(await p.locator('h1').first().textContent() === '街角飲料', '飲料店的點餐頁：照飲料店那一份');
    await p.close();
  }
  console.log('示範版：店家設了營業時間、開著「休息時間不收單」就照它擋（GPT 驗收 ZD30）');
  {
    const wrap = (x) => JSON.stringify(JSON.stringify(x)), h = new Date(Date.now() + 8 * 3600e3).getUTCHours();
    const hh = (n) => String((n + 48) % 24).padStart(2, '0') + ':00', week = (a, b) => Object.fromEntries([1, 2, 3, 4, 5, 6, 7].map((d) => [d, [[a, b]]]));
    const open = async (hours, pre) => {
      const p = await b.newPage({ viewport: { width: 390, height: 844 } });
      await p.addInitScript(([x]) => { localStorage.setItem('flutter.zg_demo_qr_next', x); localStorage.removeItem('zg_demo_orders'); },
        [wrap({ meal: { n: 8, at: Date.now(), store: '巷口早餐', hours, pre } })]);
      await p.goto(`http://localhost:${port}/demo/?k=demo`);
      await p.waitForSelector('[data-item]');
      return p;
    };
    let p = await open(week(hh(h + 2), hh(h + 3)));
    ok((await p.innerText('body')).includes('現在是休息時間') && (await p.innerText('body')).includes(hh(h + 2) + ' 開始營業'), '休息時間：寫幾點開始營業');
    ok(!(await p.innerText('body')).includes('幾點都能點'), '照店家的營業時間時，不再寫幾點都能點');
    await p.locator('[data-item="i7"]').click();
    await p.locator('#barGo').click();
    ok(await p.locator('#send').count() === 0 || await p.locator('#send').isDisabled(), '休息時間送不出去');
    await p.close();
    // 剛才還開著，送出那一刻已經打烊：一樣擋下來
    p = await open(week(hh(h - 1), hh(h + 1)));
    ok(!(await p.innerText('body')).includes('休息時間'), '營業中：照常可以點');
    await p.locator('[data-item="i7"]').click();
    await p.locator('#barGo').click();
    await p.fill('#gname', '王先生');
    await p.fill('#gtail', '1234');
    await p.evaluate(([x]) => localStorage.setItem('flutter.zg_demo_qr_next', x), [wrap({ meal: { n: 8, at: Date.now(), store: '巷口早餐', hours: week(hh(h + 2), hh(h + 3)) } })]);
    await p.locator('#send').click();
    await p.waitForTimeout(700);
    ok(await p.locator('.num').count() === 0 && (await p.innerText('body')).includes('休息時間'), '送出的時候剛好打烊：說休息時間，沒有送出');
    await p.close();
    p = await open(Object.fromEntries([1, 2, 3, 4, 5, 6, 7].map((d) => [d, []])));
    ok((await p.innerText('body')).includes('現在是休息時間'), '那天公休：一樣不收');
    await p.close();
  }
  console.log('示範版：點一份紅茶送出');
  {
    const { p } = await page(b, `http://localhost:${port}/demo/?k=demo`);
    await p.waitForSelector('[data-item]');
    ok(await p.locator('.item.out').count() === 1, '賣完的蘿蔔糕不能點');
    await p.locator('[data-item="i7"]').click();
    ok(await p.locator('#add').count() === 0, '示範：茶葉蛋沒有選項，按一下直接加');
    await p.locator('[data-item="i7"]').click();
    ok((await p.locator('#barSum').textContent()).includes('2'), '再按一次變 2 顆');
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

  console.log('正式版：空的分類不列；店家退單寫原因；還沒接單客人可以自己取消（測試報告 E-38、E-20）');
  {
    let st = { status: 'pending', make_status: 'todo', pay_status: 'unpaid', can_cancel: true }, deny = true;
    const { p, calls } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => {
      if (fn === 'pos_menu_public') return [200, Object.assign({}, MENU, { categories: MENU.categories.concat([{ id: 'c9', name: '季節限定' }]) })];
      if (fn === 'pos_order_place') return [200, { number: 6, view_key: 'f'.repeat(32), total: 30, status: 'pending' }];
      if (fn === 'pos_order_view') return [200, Object.assign({ store: '測試早餐', number: 6, dine: 'out', table: null, total: 30, items: [], created_at: new Date().toISOString() }, st)];
      if (fn === 'pos_order_guest_cancel') {
        if (deny) return [400, { message: 'POS_STATE：店家已經接單了，要取消請找店員' }];
        st = { status: 'cancelled', make_status: 'todo', pay_status: 'unpaid', cancel_reason: '客人自己取消' };
        return [200, { status: 'cancelled' }];
      }
      return [404, { message: 'x' }];
    });
    await p.waitForSelector('[data-item]');
    ok((await p.locator('.cats .chip').allTextContents()).join('|') === '蛋餅|飲料', '沒有餐點的「季節限定」不列');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    await p.locator('#barGo').click();
    await p.locator('#send').click();
    await p.waitForSelector('#guestCancel');
    await p.locator('#guestCancel').click();
    ok((await p.locator('#guestCancel').textContent()).includes('再按一次') && !calls.some((c) => c.fn === 'pos_order_guest_cancel'), '按第一下只是問');
    await p.locator('#guestCancel').click();
    await p.waitForSelector('#cancelErr');
    ok((await p.locator('#cancelErr').textContent()).trim() === '店家已經接單了，要取消請找店員', '店家剛接單：照實說，不寫代碼');
    deny = false;
    await p.locator('#guestCancel').click();
    await p.locator('#guestCancel').click();
    await p.waitForFunction(() => document.querySelector('.state').textContent.includes('你取消了'));
    ok(calls.filter((c) => c.fn === 'pos_order_guest_cancel').pop().body.p_view_key === 'f'.repeat(32), '帶這張單的查看代號');
    ok((await p.locator('.card').first().textContent()).includes('不用付款') && await p.locator('#guestCancel').count() === 0, '取消後寫不用付款、沒有取消鈕');
    await p.close();
  }
  {
    for (const [why, want] of [['賣完了', '你點的賣完了'], ['要打烊了', '要打烊了'], [null, '有問題請找店員']]) {
      const { p } = await page(b, `http://localhost:${port}/order/?k=storekey&v=${'9'.repeat(32)}`, (fn) => fn === 'pos_order_view'
        ? [200, { store: '測試早餐', number: 3, dine: 'out', table: null, status: 'cancelled', make_status: 'todo', pay_status: 'unpaid', total: 30, items: [], cancel_reason: why }]
        : [200, MENU]);
      await p.waitForSelector('.num');
      const t = await p.locator('.card').first().textContent();
      ok(t.includes('店家取消了這張單') && t.includes(want), `退單原因「${why || '沒說'}」：${want}`);
      await p.close();
    }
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

  console.log('先訂的、店家提早按完成：不叫他現在來（ZD25-03）');
  {
    let pickup = new Date(Date.now() + 22 * 3600e3), ready = new Date();
    const { p } = await page(b, `http://localhost:${port}/order/?k=storekey&v=vk9`, (fn) => fn === 'pos_menu_public' ? [200, MENU]
      : [200, { store: '測試早餐', number: 6, pre: true, dine: 'out', table: null, status: 'open', make_status: 'served', pay_status: 'unpaid', total: 140, items: [], created_at: ready.toISOString(), ready_at: ready.toISOString(), pickup_at: pickup.toISOString() }]);
    const look = async () => { await p.goto(`http://localhost:${port}/order/?k=storekey&v=vk9`); await p.waitForSelector('.state'); return p.locator('.card').first().textContent(); };
    let t = await look();
    ok(t.includes('店家準備好了') && t.includes('來拿就好') && !t.includes('請到櫃檯取餐') && !t.includes('可以取餐'), '離來拿還久：寫什麼時候來拿，不寫請取餐');
    ready = new Date(Date.now() - 5 * 3600e3);
    t = await look();
    ok(t.includes('來拿就好') && !t.includes('謝謝光臨'), '早就做好、還沒到時間：不寫謝謝光臨');
    pickup = new Date(Date.now() + 10 * 60e3);
    t = await look();
    ok(t.includes('做好了，請到櫃檯取餐'), '快到時間：叫他來拿');
    pickup = new Date(Date.now() - 40 * 60e3);
    t = await look();
    ok(t.includes('謝謝光臨'), '過了來拿的時間半小時：謝謝光臨');
    await p.close();
  }

  console.log('飲料店（ops 0343～0345）：大小杯、甜度冰塊一定要選、自備杯減錢、再點一次');
  {
    const { p } = await page(b, `http://localhost:${port}/demo/?k=demodrink`);
    await p.waitForSelector('[data-item]');
    ok((await p.locator('.where').textContent()).includes('前面有 3 張單'), '進來就寫前面有幾張單');
    const row = await p.locator('[data-item="t5"]').textContent();
    ok(row.includes('中杯 $50') && row.includes('大杯 $60'), '珍珠奶茶寫中杯、大杯各多少錢');
    ok(row.includes('含奶'), '有說明的寫在名字下面');
    ok(await p.locator('[data-item="t9"]').isDisabled(), '賣完的點不下去');
    await p.locator('[data-item="t5"]').click();
    ok(await p.locator('.chip.on').count() === 0, '大小、甜度、冰塊都不先幫他選');
    await p.locator('#add').click();
    ok((await p.locator('#err').textContent()) === '還沒選「大小」', '沒選大小加不進去，講是哪一組');
    await p.locator('#sheetIn').getByRole('button', { name: '大杯 $60' }).click();
    await p.locator('#sheetIn').getByRole('button', { name: '半糖', exact: true }).click();
    await p.locator('#add').click();
    ok((await p.locator('#err').textContent()) === '還沒選「冰塊」', '剩冰塊沒選，再講一次');
    ok((await p.locator('.grp.miss').textContent()).includes('冰塊'), '沒選的那一組標出來');
    await p.locator('#sheetIn').getByRole('button', { name: '少冰', exact: true }).click();
    await p.locator('#sheetIn').getByRole('button', { name: '自備杯 −5' }).click();
    ok((await p.locator('#add').textContent()).includes('$55'), '大杯 60，自備杯減 5');
    await p.fill('#note', '給小美');
    await p.locator('#add').click();
    ok((await p.locator('#barSum').textContent()).includes('$55'), '加進購物車 $55');
    await p.locator('#barGo').click();
    await p.locator('#send').click();
    await p.waitForSelector('.num');
    ok((await p.locator('.card').last().textContent()).includes('大杯・半糖・少冰・自備杯・給小美'), '看單寫得出每一杯怎麼做、是誰的');
    await p.locator('#again').click();
    await p.waitForSelector('#repeat');
    const last = await p.locator('.last').textContent();
    ok(last.includes('珍珠奶茶（大杯、半糖、少冰、自備杯）') && last.includes('$55'), '回菜單看得到上次點的');
    await p.locator('#repeat').click();
    ok(await p.locator('#send').isEnabled(), '再點一次：直接到購物車，可以送出');
    ok((await p.locator('.line .t').first().textContent()).includes('給小美'), '備註也帶過來');
    await p.locator('#x').click();
    ok(await p.locator('#repeat').count() === 0, '購物車有東西就不再問上次點的');
    await p.close();
  }

  console.log('正式版：上次點的照現在的菜單重新組');
  {
    const O3 = '00000000-0000-4000-8000-000000000003', O4 = '00000000-0000-4000-8000-000000000004';
    const { p } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => fn === 'pos_menu_public' ? [200, MENU] : [200, {}]);
    await p.waitForSelector('[data-item]');
    ok(await p.locator('#repeat').count() === 0, '沒點過就不出現');
    const seed = (lines) => p.evaluate((l) => localStorage.setItem('zg_last:storekey', JSON.stringify({ at: Date.now(), lines: l })), lines);
    await seed([
      { id: '00000000-0000-4000-8000-000000000001', name: '原味蛋餅', qty: 2, opts: [], note: '' },
      { id: '00000000-0000-4000-8000-000000000009', name: '蘿蔔糕', qty: 1, opts: [], note: '' },
      { id: '00000000-0000-4000-8000-000000000002', name: '紅茶', qty: 1, opts: ['沒有這個選項了', O3], note: '' }
    ]);
    await p.reload(); await p.waitForSelector('#repeat');
    const t = await p.locator('.last').textContent();
    ok(t.includes('原味蛋餅 ×2') && t.includes('$60') && t.includes('蘿蔔糕、紅茶 現在沒有'), '賣完、選項沒了的不加，講清楚');
    await seed([{ id: '00000000-0000-4000-8000-000000000002', name: '<img src=x onerror=alert(1)>', qty: 1, opts: [O4], note: '<b>x</b>' }]);
    await p.reload(); await p.waitForSelector('#repeat');
    ok((await p.locator('.last').textContent()).includes('紅茶（去冰）') && await p.locator('.last img').count() === 0, '名字照現在的菜單，記在手機裡的字不會變成網頁');
    await p.locator('#repeat').click();
    ok(await p.locator('.line b').count() === 1, '備註當文字顯示（只有份數那個粗體）');
    await p.close();
  }

  console.log('正式版：休息時間、排第幾、折扣（ops 0343～0345）');
  {
    const next = new Date(Date.now() + 26 * 3600e3).toISOString();
    let closed = true;
    const { p, calls } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => {
      if (fn === 'pos_menu_public') return [200, Object.assign({}, MENU, closed ? { accepting: false, reason: 'hours', next_open: next, waiting: 4 } : { waiting: 0 })];
      if (fn === 'pos_order_place') return [400, { message: 'POS_CLOSED：現在是休息時間，12/23 06:00 開始營業再點' }];
      return [200, { store: '測試早餐', number: 6, dine: 'out', table: null, status: 'open', make_status: 'doing', pay_status: 'unpaid', ahead: 2, total: 27, discount: 3, items: [{ name: '原味蛋餅', qty: 1, options: [], total: 30 }] }];
    });
    await p.waitForSelector('[data-item]');
    const say = await p.locator('.banner').first().textContent();
    ok(/現在是休息時間，(明天|\d+\/\d+) \d\d:\d\d 開始營業/.test(say), '休息時間寫幾點開始營業');
    ok(!(await p.locator('.where').textContent()).includes('張單'), '休息時間不寫前面幾張');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    await p.locator('#barGo').click();
    ok(await p.locator('#send').isDisabled(), '休息時間送不出去');
    closed = false;
    await p.reload(); await p.waitForSelector('[data-item]');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    await p.locator('#barGo').click();
    await p.locator('#send').click();
    await p.waitForFunction(() => document.querySelector('#cerr').textContent.includes('休息時間'));
    ok(calls.some((c) => c.fn === 'pos_order_place'), '開著放到打烊才送：資料庫擋下，寫休息時間');
    await p.goto(`http://localhost:${port}/order/?k=storekey&v=${'f'.repeat(32)}`);
    await p.waitForSelector('.num');
    const all = await p.locator('main').textContent();
    ok(all.includes('前面還有 2 張單'), '看單寫前面還有幾張');
    ok(all.includes('折扣') && all.includes('−$3') && all.includes('$27'), '店家打的折看得到');
    await p.close();
  }

  console.log('正式版：單子滿了先說、店家沒按完成的單（ops 0363）');
  {
    let busy = true, at = new Date().toISOString();
    const { p } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => {
      if (fn === 'pos_menu_public') return [200, Object.assign({}, MENU, busy ? { accepting: false, reason: 'busy', waiting: 40 } : { waiting: 3 })];
      // 收好錢就算完成、換日自動完成的：已完成，但沒有做好的時間
      return [200, { store: '測試早餐', number: 21, dine: 'out', table: null, status: 'closed', make_status: 'served', pay_status: 'paid', ahead: 0, total: 30, items: [], created_at: at, ready_at: null }];
    });
    await p.waitForSelector('[data-item]');
    ok((await p.locator('.banner').first().textContent()).includes('單子太多'), '一打開就寫單子太多，不用選完才知道');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    await p.locator('#barGo').click();
    ok(await p.locator('#send').isDisabled(), '滿的時候送不出去、點好的留著');
    busy = false;
    await p.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
    await p.waitForFunction(() => !document.querySelector('#send').disabled);
    ok(true, '有位子了：自己恢復，不用重新整理');
    await p.goto(`http://localhost:${port}/order/?k=storekey&v=${'e'.repeat(32)}`);
    await p.waitForSelector('.num');
    const now = await p.locator('main').textContent();
    ok(now.includes('店家收到了') && now.includes('叫號') && !now.includes('可以取餐') && !now.includes('請到櫃檯取餐'), '沒有做好的時間：寫店家收到了，不說做好了');
    ok(!now.includes('快好了'), '也不寫快好了');
    at = new Date(Date.now() - 20 * 3600e3).toISOString();
    await p.reload(); await p.waitForSelector('.num');
    ok((await p.locator('.state').textContent()) === '謝謝光臨', '昨天的單：謝謝光臨');
    await p.close();
  }

  console.log('正式版：店家只退其中幾樣（ops 0368）');
  {
    let o = { pay_status: 'paid', status: 'open', refunded: 65 };
    const { p } = await page(b, `http://localhost:${port}/order/?k=storekey&v=${'d'.repeat(32)}`, () => [200, Object.assign({ store: '測試早餐', number: 9, dine: 'out', table: null, make_status: 'doing', ahead: 0, total: 145,
      created_at: new Date().toISOString(), items: [{ name: '原味蛋餅', qty: 1, options: [], total: 30, refund_qty: 1 }, { name: '奶茶', qty: 2, options: [{ name: '去冰' }], total: 70, refund_qty: 1 }, { name: '蘿蔔糕', qty: 1, options: [], total: 45 }] }, o)]);
    await p.waitForSelector('.num');
    const t = await p.locator('main').textContent();
    ok(await p.locator('s').count() === 1 && (await p.locator('s').textContent()).includes('原味蛋餅'), '整樣退的畫掉');
    ok(t.includes('退了 1 份') && t.includes('去冰'), '兩份只退一份：寫退了 1 份');
    ok((await p.locator('#backLine').textContent()).includes('−$65') && (await p.locator('.total').textContent()).includes('$80'), '合計是退款後的');
    // 整張退的照舊：不畫掉、合計寫原本收的
    o = { pay_status: 'refunded', status: 'cancelled', refunded: 145 };
    await p.reload(); await p.waitForSelector('.num');
    ok(await p.locator('s').count() === 0 && await p.locator('#backLine').count() === 0 && (await p.locator('main').textContent()).includes('已退款'), '整張退的照舊寫已退款');
    await p.close();
  }


  console.log('第 7 批之 2：幾點來拿照營業時間、可以先訂明天的（ops 0371，測試報告 E-19、E-21）');
  {
    // 示範版：今天、明天都選得到；選明天 7:15 送出，看單寫「預」和哪一天
    const { p } = await page(b, `http://localhost:${port}/demo/?k=demo`);
    await p.waitForSelector('[data-item]');
    await p.locator('[data-item="i7"]').click();
    await p.locator('#barGo').click();
    ok(await p.locator('[data-k="-1"]').count() === 1, '外帶多一顆「自己選時間」');
    await p.locator('[data-k="-1"]').click();
    ok((await p.locator('[data-day]').allTextContents()).join() === '今天,明天', '可以選今天、明天');
    await p.locator('#send').click();
    ok((await p.locator('#cerr').textContent()) === '請選幾點來拿', '沒選時間不送出');
    await p.locator('[data-day="1"]').click();
    ok((await p.locator('#pickSel option').allTextContents()).slice(0, 3).join() === '請選時間,06:00,06:15', '明天從開門的 6:00 開始，每 15 分鐘一格');
    await p.selectOption('#pickSel', { label: '07:15' });
    ok((await p.locator('#send').textContent()) === '送出・明天 07:15 來拿', '送出鈕寫明天幾點來拿');
    ok((await p.locator('#sheetIn').textContent()).includes('來拿的時候再付款'), '先訂的寫來拿再付');
    await p.locator('#send').click();
    await p.waitForSelector('.num');
    ok((await p.locator('.num').textContent()).startsWith('預'), '取餐號前面寫「預」');
    ok((await p.locator('.where').textContent()).includes('明天 07:15 來拿'), '最上面寫明天幾點來拿');
    ok((await p.locator('.card').first().textContent()).includes('來拿的時候再付款 $15'), '不叫他現在到櫃檯付款');
    await p.locator('#again').click();
    await p.waitForSelector('#mine');
    ok((await p.locator('#mine').textContent()).includes('看我訂的單（明天 07:15 來拿）'), '回菜單寫訂了什麼時候');
    await p.close();
  }
  {
    // 示範版休息中：只能先訂
    const { p } = await page(b, `http://localhost:${port}/demo/?k=demo&closed=1`);
    await p.waitForSelector('[data-item]');
    ok((await p.locator('.banner').first().textContent()).includes('可以先訂'), '休息中寫可以先訂');
    await p.locator('[data-item="i7"]').click();
    await p.locator('#barGo').click();
    ok(await p.locator('[data-d]').count() === 0 && await p.locator('[data-k]').count() === 0, '不問內用外帶、沒有「越快越好」');
    ok((await p.locator('#pickSel option').first().textContent()) === '請選明天幾點來拿', '寫清楚是明天');
    ok(await p.locator('#send').isEnabled(), '休息中也送得出去');
    await p.selectOption('#pickSel', { label: '08:00' });
    await p.locator('#send').click();
    await p.waitForSelector('.num');
    ok((await p.locator('.num').textContent()).startsWith('預'), '休息中先訂：送出了');
    await p.close();
  }
  const iso = (min) => new Date(Date.now() + min * 60e3).toISOString();
  {
    // 20 分鐘後打烊：30 分鐘後、1 小時後不列；每張單帶同一個手機代號
    const { p, calls } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn, body) => {
      if (fn === 'pos_menu_public') return [200, Object.assign({}, MENU, { pickup: { today: [[iso(0), iso(24)]], later: null }, later_only: false })];
      if (fn === 'pos_order_place') return [200, { number: 5, view_key: 'd'.repeat(32), total: 30, status: 'pending' }];
      return [200, { store: '測試早餐', number: 5, dine: 'out', table: null, status: 'open', make_status: 'todo', pay_status: 'unpaid', total: 30, items: [], created_at: iso(0), pickup_at: iso(18 * 60), pre: true, ahead: null }];
    });
    for (let i = 0; i < 2; i++) {
      await p.waitForSelector('[data-item]');
      await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
      await p.locator('#barGo').click();
      if (!i) {
        const ks = await p.locator('[data-k]').evaluateAll((l) => l.map((x) => x.dataset.k).join());
        ok(ks === '0,15' || ks === '0,15,-1', '快打烊了：30 分鐘後、1 小時後不列（' + ks + '）');
        ok(await p.locator('[data-day]').count() === 0, '店家沒開放先訂：不能選明天');
      }
      await p.locator('#send').click();
      await p.waitForSelector('.num');
      if (!i) {
        ok((await p.locator('.state').textContent()) === '店家接單了', '先訂的、離來拿還久：不寫「製作中」');
        ok(!(await p.locator('#app').textContent()).includes('前面還有'), '不寫前面幾張');
      }
      await p.locator('#again').click();
    }
    const ds = calls.filter((c) => c.fn === 'pos_order_place').map((c) => c.body.p_device);
    ok(ds.length === 2 && ds[0] === ds[1] && /^[0-9a-f-]{36}$/.test(ds[0]), '兩張單帶同一個手機代號');
    await p.close();
  }
  {
    // 資料庫還沒更新：照舊四個鈕、不帶新參數
    const { p, calls } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => fn === 'pos_menu_public' ? [200, MENU] : [200, { number: 5, view_key: 'd'.repeat(32), total: 30, status: 'pending', items: [] }]);
    await p.waitForSelector('[data-item]');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    await p.locator('#barGo').click();
    ok(await p.locator('[data-k]').count() === 4 && await p.locator('[data-k="-1"]').count() === 0, '資料庫還沒更新：照舊四個鈕');
    await p.locator('#send').click();
    await p.waitForSelector('.num');
    ok(!('p_device' in calls.find((c) => c.fn === 'pos_order_place').body), '不帶新參數（不然資料庫不認得）');
    await p.close();
  }
  {
    // 選好明天之後，今天最後一格過了（日期剩一天）：照樣送得出去，還是剛剛選的那個時間（Codex P2）
    const step = 15 * 60e3, slot = Math.ceil((Date.now() + step) / step) * step;
    const { p, calls } = await page(b, `http://localhost:${port}/order/?k=storekey`, (fn) => {
      if (fn === 'pos_order_place') return [200, { number: 9, view_key: 'd'.repeat(32), total: 30, status: 'pending' }];
      if (fn === 'pos_order_view') return [200, { store: '測試早餐', number: 9, dine: 'out', table: null, status: 'pending', make_status: 'todo', pay_status: 'unpaid', total: 30, items: [], created_at: new Date().toISOString() }];
      return [200, Object.assign({}, MENU, { later_only: false, pickup: { today: [[iso(0), new Date(slot + 60e3).toISOString()]], later: [[iso(24 * 60), iso(27 * 60)]] } })];
    });
    const errs = [];
    p.on('pageerror', (e) => errs.push(String(e)));
    await p.waitForSelector('[data-item]');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    await p.locator('#barGo').click();
    await p.locator('[data-k="-1"]').click();
    ok(await p.locator('[data-day]').count() === 2, '剛打開：今天、下一天都選得到');
    await p.locator('[data-day="1"]').click();
    const pick = await p.locator('#pickSel option').nth(2).getAttribute('value');
    await p.locator('#pickSel').selectOption(pick);
    await p.evaluate(() => {
      const D = Date, off = 16 * 60e3;
      window.Date = class extends D { constructor(...a) { if (a.length) super(...a); else super(D.now() + off); } static now() { return D.now() + off; } };
    });
    await p.locator('#send').click();
    await p.waitForTimeout(500);
    const place = calls.find((c) => c.fn === 'pos_order_place');
    ok(place && new Date(place.body.p_pickup_at).getTime() === +pick, '今天的時間選完了才送：送出的還是剛剛選的那個時間');
    ok(!errs.length, '沒有出錯' + (errs.length ? '：' + errs[0] : ''));
    await p.close();
  }
  {
    // 今天的單子滿了、開放先訂：送得出去，只能選之後的；店家沒開放先訂就照舊送不出去
    for (const pre of [true, false]) {
      const { p } = await page(b, `http://localhost:${port}/order/?k=storekey`, () => [200, Object.assign({}, MENU, { accepting: false, reason: 'busy', later_only: pre, pickup: { today: [], later: pre ? [[iso(24 * 60), iso(27 * 60)]] : null } })]);
      await p.waitForSelector('[data-item]');
      ok((await p.locator('.banner').first().textContent()).includes(pre ? '也可以先訂之後的' : '店家恢復時這裡會自動更新'), '單子滿了' + (pre ? '：說可以先訂' : '、沒開放先訂：照舊'));
      await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
      await p.locator('#barGo').click();
      ok(await p.locator('#send').isEnabled() === pre && await p.locator('#pickSel').count() === (pre ? 1 : 0), pre ? '選了時間就送得出去' : '送不出去');
      await p.close();
    }
  }
  {
    // 桌上的 QR：休息時間不能先訂
    const { p } = await page(b, `http://localhost:${port}/order/?k=storekey&t=tablekey`, () => [200, Object.assign({}, MENU, { table: { name: 'A3' }, accepting: false, reason: 'hours', next_open: iso(600), later_only: true, pickup: { today: [], later: [[iso(600), iso(900)]] } })]);
    await p.waitForSelector('[data-item]');
    ok((await p.locator('.banner').first().textContent()).includes('營業時間再來點'), '桌上的 QR 休息時間：請營業時間再來');
    await p.locator('[data-item="00000000-0000-4000-8000-000000000001"]').click();
    await p.locator('#barGo').click();
    ok(await p.locator('#send').isDisabled(), '桌上的 QR 休息時間送不出去');
    await p.close();
  }

  await b.close();
  console.log(fail ? `失敗 ${fail} 項` : '全部通過');
  process.exit(fail ? 1 : 0);
})();
