// 客人自己改日期、時間（第 6 批 B-27，ops 0365）：我的訂位頁的月曆、時段、送出、斷線、被店家改過；取消後「重新訂位」；
// 訂位頁「要提早幾小時訂」、每個時段都關掉的日子寫出說明。
// 用法：先在 tool/book 開 `python3 -m http.server 8766`，再 `node tool/book_check/move_check.cjs`。資料都是假的。
const { chromium } = require('playwright');
let pass = 0, fail = 0;
const check = (name, got, want) => { const y = JSON.stringify(got) === JSON.stringify(want); y ? pass++ : fail++; console.log((y ? 'PASS ' : 'FAIL ') + name + (y ? '' : '  got=' + JSON.stringify(got) + ' want=' + JSON.stringify(want))); };
const tok = '11111111-2222-3333-4444-555555555555';
const slot = (time, left = 6) => ({ time, left });
const day = (date, slots, extra = {}) => ({ date, closed: false, note: null, slots, groups_left: null, guests_left: null, large_left: null, ...extra });
// 2099-12-24（四）訂 19:00，2 位
const base = { slug: 'shop', date: '2099-12-24', time: '19:00', party: 2, name: '陳 先生', status: 'confirmed', display_name: '測試店', phone: '02-1234-5678', day_cutoff: '06:00',
  can_move: true, can_book: true, can_change: true, can_cancel: true, party_request_count: 0, profile: { langs: ['zh', 'en', 'ja'] } };
const options = () => ({ party: 2, max_party: 6, large_party_size: 4, phone: '02-1234-5678', day_cutoff: '06:00', notice_minutes: null, days: [
  day('2099-12-24', [slot('18:00'), slot('19:00'), slot('20:00', 0), slot('00:30')]),
  day('2099-12-25', [], { closed: true, note: '包場' }),
  day('2099-12-26', [slot('00:30'), slot('18:00'), slot('20:00')], { note: '中午包場' }),
  day('2099-12-27', [slot('18:00', 0), slot('20:00', 0)]),
  day('2099-12-28', [slot('18:00', 1)], { guests_left: 1 }),
  day('2100-01-02', [slot('18:00')]),
] });
const reply = (r, body, status = 200) => r.fulfill({ status, contentType: 'application/json', body: JSON.stringify(body) });

let browser;
async function open({ booking = base, opt = options, move, lang = 'zh', pre } = {}) {
  const p = await browser.newPage({ viewport: { width: 390, height: 844 }, locale: 'zh-TW', timezoneId: 'Asia/Taipei' });
  const log = { moves: [], headers: [], opts: 0 };
  let now = { ...booking };
  if (pre) await p.addInitScript((x) => { window.YC_PRE = x; }, pre);
  await p.route('**/fonts.g*/**', (r) => r.abort());
  await p.route('**/functions/v1/**', (r) => reply(r, { skipped: true }));
  await p.route('**/rest/v1/rpc/reservation_availability', (r) => reply(r, { enabled: true, max_party: 6, days: [], profile: base.profile }));
  await p.route('**/rest/v1/rpc/reservation_by_token', (r) => reply(r, now));
  await p.route('**/rest/v1/rpc/reservation_move_options', (r) => { log.opts++; const o = opt(log.opts); return o.error ? reply(r, { code: 'P0001', message: o.error }, 400) : reply(r, o); });
  await p.route('**/rest/v1/rpc/cancel_reservation', (r) => { now = { ...now, status: 'cancelled', can_move: false, can_change: false, can_cancel: false }; reply(r, now); });
  await p.route('**/rest/v1/rpc/reservation_move', (r) => {
    const a = JSON.parse(r.request().postData());
    log.moves.push(a); log.headers.push(r.request().headers()['x-client-info'] || null);
    const how = move && move(log.moves.length, (x) => { now = { ...now, ...x }; });
    if (how === 'net') return r.abort();
    if (how) return reply(r, how, 400);
    now = { ...now, date: a.p_date, time: a.p_time };
    return reply(r, now);
  });
  await p.goto('http://localhost:' + (process.env.PORT || 8766) + '/cancel.html?t=' + tok + '&lang=' + lang, { waitUntil: 'networkidle' });
  await p.waitForTimeout(300);
  return { p, log };
}
const text = (p, s) => p.textContent(s).then((x) => (x || '').replace(/\s+/g, ' ').trim());
const chips = (p) => p.evaluate(() => [...document.querySelectorAll('#mslots button')].map((b) => b.dataset.t + (b.disabled ? '×' : '') + (b.querySelector('small') ? '・' + b.querySelector('small').textContent : '')));
const wide = (p) => p.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth);

(async () => {
  browser = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME, args: ['--no-sandbox'] } : {});
  {
    const { p, log } = await open({ booking: { ...base, can_move: false } });
    check('不能改的：沒有按鈕', await p.locator('#mgo').count(), 0);
    await p.close();
  }
  {
    const { p, log } = await open();
    check('按了才去問有哪些時段', log.opts, 0);
    await p.click('#mgo');
    await p.waitForSelector('#mcal');
    check('先停在原本那一天；原本的時間寫「現在」、滿的寫「已滿」、過半夜的排最後', await chips(p), ['18:00', '19:00×・現在', '20:00×・已滿', '00:30']);
    check('月曆：現在、包場、已滿、放不下的都看得出來', await p.evaluate(() => ['24', '25', '26', '27', '28', '29'].map((n) => { const b = [...document.querySelectorAll('#mcal .cd')].find((x) => x.firstChild.textContent === n); return n + (b.disabled || b.tagName === 'SPAN' ? '×' : '') + (b.querySelector('small') ? '・' + b.querySelector('small').textContent : ''); })),
      ['24・現在', '25×・包場', '26', '27×・已滿', '28×・已滿', '29×']);
    check('還沒選時間：按鈕不能按、說要選什麼', [await p.isDisabled('#myes'), await text(p, '#myes')], [true, '先選新的日期和時間']);
    await p.click('#mcal button[data-d="2099-12-26"]');
    check('換一天：看得到那天的說明', /中午包場/.test(await text(p, '#mv')), true);
    await p.click('#mslots button[data-t="20:00"]');
    check('按鈕寫清楚改成什麼時候', await text(p, '#myes'), '改成 12/26（週六） 20:00');
    check('手機上不會左右捲', await wide(p), true);
    if (process.env.SHOT) await p.screenshot({ path: process.env.SHOT + '/move_pick.png', fullPage: true });
    await p.click('#myes');
    await p.waitForSelector('.ok');
    check('送出的內容：新的時間、客人看到的原本內容', log.moves, [{ p_token: tok, p_date: '2099-12-26', p_time: '20:00', p_expect: { date: '2099-12-24', time: '19:00', party: '2' } }]);
    check('帶著畫面上寫的到店日', log.headers, ['yc-book/2099-12-26']);
    check('改好了：新的時間、原本的時間', [/12\/26（週六） 20:00/.test(await text(p, '#box')), await text(p, '.ok')], [true, '改好了 ✓ 新的時間會寄信給您。原本是 12/24（週四） 19:00']);
    if (process.env.SHOT) await p.screenshot({ path: process.env.SHOT + '/move_done.png', fullPage: true });
    await p.close();
  }
  {
    const { p, log } = await open();
    await p.click('#mgo'); await p.waitForSelector('#mcal');
    await p.click('#mcal button[data-d="2099-12-26"]');
    check('過了半夜的另起一行，寫客人真的要來的那一天', await text(p, '#mslots .after'), '過了半夜・12/27（日）凌晨');
    await p.click('#mslots button[data-t="00:30"]');
    check('半夜的時段：按鈕寫隔天', await text(p, '#myes'), '改成 12/27（週日） 00:30');
    await p.click('#myes'); await p.waitForSelector('.ok');
    check('半夜的時段：到店日是隔天，訂位日還是 12/26', [log.headers[0], log.moves[0].p_date], ['yc-book/2099-12-27', '2099-12-26']);
    await p.close();
  }
  {
    const { p } = await open();
    await p.click('#mgo'); await p.waitForSelector('#mcal');
    await p.click('#mnext');
    check('可以翻到下個月', [/2100年1月/.test(await text(p, '.calhead')), await p.isDisabled('#mnext')], [true, true]);
    await p.click('#mcal button[data-d="2100-01-02"]');
    check('下個月的時段', await chips(p), ['18:00']);
    await p.click('#mno');
    check('先不改：回到原本的樣子', [await p.locator('#mcal').count(), await p.isVisible('#mgo'), /12\/24（週四） 19:00/.test(await text(p, '#box'))], [0, true, true]);
    await p.close();
  }
  {
    const { p, log } = await open({ move: (n) => (n === 1 ? 'net' : null) });
    await p.click('#mgo'); await p.waitForSelector('#mcal');
    await p.click('#mslots button[data-t="18:00"]'); await p.click('#myes'); await p.waitForTimeout(300);
    check('斷線：說不確定、選的還在', [await text(p, '#merr'), await text(p, '#myes')], ['網路不穩，不確定剛剛有沒有送到。請再按一次，不會改兩次。', '改成 12/24（週四） 18:00']);
    await p.click('#myes'); await p.waitForSelector('.ok');
    check('再按一次：送同一個內容', JSON.stringify(log.moves[0]) === JSON.stringify(log.moves[1]), true);
    await p.close();
  }
  {
    const { p } = await open({ move: (n, set) => { set({ date: '2099-12-26', time: '18:00', party: 4 }); return { code: '40001', message: 'RESERVATION_CHANGED：這筆訂位剛剛被店家改過' }; } });
    await p.click('#mgo'); await p.waitForSelector('#mcal');
    await p.click('#mslots button[data-t="18:00"]'); await p.click('#myes'); await p.waitForTimeout(400);
    check('店家剛改過：先給他看新的、沒有改', [/12\/26（週六） 18:00/.test(await text(p, '#box')), /店家剛剛改過這筆訂位/.test(await text(p, '.ok'))], [true, true]);
    await p.close();
  }
  {
    const { p, log } = await open({ move: () => ({ code: 'P0001', message: '這個時段已經訂滿了，請選別的時段或直接來電' }), opt: (n) => { const o = options(); if (n > 1) o.days[0].slots[0].left = 0; return o; } });
    await p.click('#mgo'); await p.waitForSelector('#mcal');
    await p.click('#mslots button[data-t="18:00"]'); await p.click('#myes'); await p.waitForTimeout(400);
    check('剛好被別人訂走：說清楚、名額重新讀、要重選', [await text(p, '#merr'), log.opts, (await chips(p))[0], await p.isDisabled('#myes')], ['這個時段已經訂滿了，請選別的時段或直接來電', 2, '18:00×・已滿', true]);
    await p.close();
  }
  {
    // 選到一半店家把換日時間從 06:00 改成 00:00：重讀之後 00:30 是當天，按鈕和送出的到店日都跟著換
    const { p, log } = await open({ move: (n) => (n === 1 ? { code: 'P0001', message: 'ARRIVAL_CHANGED：到店日期已更新，請重新確認時間' } : null), opt: (n) => ({ ...options(), day_cutoff: n > 1 ? '00:00' : '06:00' }) });
    await p.click('#mgo'); await p.waitForSelector('#mcal');
    await p.click('#mcal button[data-d="2099-12-26"]'); await p.click('#mslots button[data-t="00:30"]');
    check('換日時間改之前：00:30 是隔天', await text(p, '#myes'), '改成 12/27（週日） 00:30');
    await p.click('#myes'); await p.waitForTimeout(400);
    check('換日時間剛改過：請他重選，時段照新的排', [await p.isDisabled('#myes'), (await chips(p))[0], await p.locator('#mslots .after').count()], [true, '00:30', 0]);
    await p.click('#mslots button[data-t="00:30"]');
    check('重選之後寫新的到店日', await text(p, '#myes'), '改成 12/26（週六） 00:30');
    await p.click('#myes'); await p.waitForSelector('.ok');
    check('送出的到店日也是新的', log.headers, ['yc-book/2099-12-27', 'yc-book/2099-12-26']);
    await p.close();
  }
  {
    const { p } = await open({ opt: () => ({ ...options(), days: [day('2099-12-25', [slot('18:00', 0)])] }) });
    await p.click('#mgo'); await p.waitForTimeout(300);
    check('都滿了：請他打電話', await text(p, '#mv'), '最近都訂滿了，要改時間請直接來電。');
    await p.close();
  }
  {
    const { p } = await open({ opt: () => ({ error: '目前暫停線上訂位，改時間請直接聯絡店家' }) });
    await p.click('#mgo'); await p.waitForTimeout(300);
    check('剛好暫停訂位：說清楚', await text(p, '#merr'), '目前暫停線上訂位，改時間請直接聯絡店家');
    await p.close();
  }
  // 取消之後：重新訂位（兩家店連專屬網址，公版用 ?s=）
  for (const [name, pre, want] of [['公版', null, './?s=shop&lang=zh'], ['有專屬網址的店', { shop: {} }, './shop/?lang=zh']]) {
    const { p } = await open({ pre });
    check(name + '：還沒取消，不放重新訂位', await p.locator('#again').count(), 0);
    await p.click('#go'); await p.click('#cyes'); await p.waitForSelector('#again');
    check(name + '：取消後可以重新訂位', [await text(p, '#again'), await p.getAttribute('#again', 'href')], ['重新訂位', want]);
    await p.close();
  }
  {
    const { p } = await open({ booking: { ...base, status: 'cancelled', can_move: false, can_cancel: false, can_change: false, can_book: false } });
    check('店家沒開線上訂位：取消後不放重新訂位', await p.locator('#again').count(), 0);
    await p.close();
  }
  // 舊資料庫（沒有 can_move）：跟以前一樣
  {
    const { can_move, can_book, ...old } = base;
    const { p } = await open({ booking: old });
    check('資料庫還沒更新：沒有改時間的按鈕，其他照舊', [await p.locator('#mgo').count(), await p.locator('#go').count(), await p.locator('#pgo').count()], [0, 1, 1]);
    await p.close();
  }
  for (const [lang, btn, to] of [['en', 'Change date or time', 'Change to Sat 12/26 20:00'], ['ja', '日付・時間を変更', '12/26（土） 20:00 に変更する']]) {
    const { p } = await open({ lang, move: () => ({ code: 'P0001', message: '這個時段要提早 2 小時訂，請選別的時段或直接來電' }) });
    check(lang + '：按鈕', await text(p, '#mgo'), btn);
    await p.click('#mgo'); await p.waitForSelector('#mcal');
    await p.click('#mcal button[data-d="2099-12-26"]'); await p.click('#mslots button[data-t="20:00"]');
    check(lang + '：改成', await text(p, '#myes'), to);
    check(lang + '：沒有漏翻的', /undefined|function/.test(await text(p, '#box')), false);
    check(lang + '：不會左右捲', await wide(p), true);
    await p.click('#myes'); await p.waitForTimeout(400);
    check(lang + '：錯誤也翻', await text(p, '#merr'), lang === 'en' ? 'This time must be booked at least 2 hours ahead. Please choose another time or call us.' : 'この時間は2時間前までのご予約が必要です。別の時間を選ぶか、お電話ください。');
    await p.close();
  }
  // 訂位頁：至少幾小時前、每個時段都關掉的日子
  {
    const p = await browser.newPage({ viewport: { width: 390, height: 844 }, locale: 'zh-TW', timezoneId: 'Asia/Taipei' });
    // 日子寫固定的、同一個月裡的三天：原本用今天、明天、後天，每月最後一天「明天」在下個月，月曆只畫一個月，找不到那一格，
    // 這項檢查那一整天都會失敗（2026-12-31 就是）。這裡看的是「每個時段都關掉的日子」怎麼畫，跟今天幾號無關
    const iso = (n) => '2099-12-' + (10 + n);
    await p.route('**/fonts.g*/**', (r) => r.abort());
    let notice = 120;
    await p.route('**/rest/v1/rpc/reservation_availability', (r) => reply(r, { enabled: true, display_name: '測試店', max_party: 6, large_party_size: 4, notice_minutes: notice, day_cutoff: '06:00', profile: { langs: ['zh', 'en', 'ja'] },
      days: [day(iso(0), [slot('23:00')]), day(iso(1), [], { note: '全天包場' }), day(iso(2), [slot('18:00')], { note: '中午包場' })] }));
    const go = (lang) => p.goto('http://localhost:' + (process.env.PORT || 8766) + '/index.html?s=shop&lang=' + lang, { waitUntil: 'networkidle' });
    await go('zh');
    check('寫要提早多久', [await p.isVisible('#ahead'), await text(p, '#ahead')], [true, '要提早 2 小時訂']);
    check('每個時段都關掉的日子：不能點、寫說明', await p.evaluate((d) => { const b = document.querySelector('#cal button[data-d="' + d + '"]'); return b ? [b.disabled, b.querySelector('small') && b.querySelector('small').textContent] : null; }, iso(1)), [true, '全天包場']);
    await go('en');
    check('英文', await text(p, '#ahead'), 'Book at least 2 hours ahead');
    notice = null;
    await go('zh');
    check('沒設就不寫', await p.isVisible('#ahead'), false);
    await p.close();
  }
  await browser.close();
  console.log(`\n${pass} pass / ${fail} fail`);
  process.exit(fail ? 1 : 0);
})();
