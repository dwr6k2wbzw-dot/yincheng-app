// 直接執行正式訂位頁及管理頁的 script。用記憶體 DOM 和假 fetch 驗收，無需網路或瀏覽器。
// node tool/book_check/cr_booking_check.cjs
const fs = require('node:fs');
const vm = require('node:vm');
const { webcrypto: crypto } = require('node:crypto');
const assert = require('node:assert/strict');
const text = file => fs.readFileSync(__dirname + '/../book/' + file, 'utf8');
const availability = require('./avail.json');
const reply = (body, status = 200) => new Response(JSON.stringify(body), {status});

async function page(file, handler) {
  const nodes = {};
  const $ = id => nodes[id] ??= {
    innerHTML: '', textContent: '', value: '', hidden: true, dataset: {},
    querySelectorAll: () => [], classList: {remove() {}, add() {}},
  };
  const calls = [];
  const ctx = {
    document: {documentElement: $('html'), getElementById: $, querySelector: $, querySelectorAll: () => []},
    navigator: {language:'zh-TW'}, crypto, URLSearchParams, URL, console, history:{length:1},
    location: {search:'?lang=zh&s=shop&t=11111111-2222-3333-4444-555555555555'},
    fetch: async (url, options) => {
      const rpc = url.split('/').pop(), args = JSON.parse(options.body);
      calls.push({rpc, args, headers: options.headers});
      return handler(rpc, args);
    },
  };
  ctx.window = ctx;
  vm.createContext(ctx);
  vm.runInContext(text('common.js') + '\n' + text('i18n.js'), ctx);
  ctx.YCI.apply = ctx.YCI.mountSwitcher = () => {};
  const source = text(file + '.html');
  if (file === 'index') vm.runInContext(source.match(/<script>([\s\S]*?)<\/script>/)[1], ctx);
  await vm.runInContext(source.match(/<script>\s*(\(async function \(\) [\s\S]*?)<\/script>/)[1], ctx);
  await new Promise(resolve => setImmediate(resolve));
  $('name').value = '測試先生';
  $('phone').value = '0912345678';
  $('email').value = 'mock@example.test';
  return {$, calls,
    choose: t => $('slots').onclick({target:{closest:() => ({dataset:{t}})}}),
    send: () => $('form').onsubmit({preventDefault(){}}),
  };
}
const success = args => ({token:'test', date:args.p_date, time:args.p_time, party:args.p_party,
  name:args.p_name, display_name:'測試店'});

(async () => {
  for (const fault of ['disconnect','504','408','truncated','noToken']) {
    let booked = false;
    const state = structuredClone(availability);
    const {$,calls,choose,send} = await page('index',(rpc,args) => {
      if (rpc === 'reservation_availability') return reply(state);
      if (rpc !== 'book_reservation') return reply({ok:true});
      if (booked) return reply(success(args));
      booked = true;
      state.days[0].slots[0].left = 0;
      if (fault === 'disconnect') throw Error('dropped');
      if (fault === 'truncated') return new Response('{"token":');
      if (fault === 'noToken') return reply({...success(args),token:null});
      return reply({message:'gateway timeout'},Number(fault));
    });
    choose('19:00');
    await send();
    assert.match($('err').textContent, /不確定/);
    assert.equal(calls.filter(c => c.rpc === 'reservation_availability').length, 1);
    assert.ok($('slots').inert && $('cal').inert && $('email').readOnly);
    assert.match($('slots').innerHTML,/chip on/);
    $('email').value = 'other@example.test'; // 即使自動填入改了欄位也不能換請求
    await send();
    const [first,again] = calls.filter(c => c.rpc === 'book_reservation');
    assert.ok(first.args.p_request);
    assert.deepEqual(first.args,again.args);
    assert.equal($('done').hidden,false);
    console.log('PASS BK-06',fault);
  }

  let cutoff = '06:00', n = 0;
  const booking = await page('index',(rpc,args) => {
    if (rpc === 'reservation_availability') return reply({...availability,day_cutoff:cutoff,
      days:[{...availability.days[0],date:'2026-12-21',slots:[{time:'04:00',left:4}]}]});
    if (rpc !== 'book_reservation') return reply({ok:true});
    if (++n === 1) {
      cutoff = '03:00';
      return reply({message:'ARRIVAL_CHANGED',code:'P0001'},400);
    }
    // 伺服器回應才是成功頁的依據，可與表單初次取得的設定不同。
    return reply({...success(args),date:'2026-12-20',arrival_date:'2026-12-21',repeat:true});
  });
  booking.choose('04:00');
  await booking.send();
  assert.equal(booking.calls[1].headers['X-Client-Info'],'yc-book/2026-12-22');
  assert.match(booking.$('err').textContent,/日期有變/);
  assert.doesNotMatch(booking.$('slots').innerHTML,/chip on/);
  assert.equal(booking.$('done').hidden,true);
  booking.choose('04:00');
  await booking.send();
  assert.equal(booking.calls[3].headers['X-Client-Info'],'yc-book/2026-12-21');
  assert.match(booking.$('done').innerHTML,/12\/21/);
  console.log('PASS BK-05 換日設定變更、重選、重送回傳實際日期');

  for (const scenario of ['approved','withdraw','oldDB','stepper']) {
    let row = {slug:'shop',date:'2026-12-17',time:'00:30',day_cutoff:'06:00',party:6,name:'測試先生',
      status:'confirmed',display_name:'測試店',can_change:true,can_cancel:true,requested_party:4,
      party_request_status:'pending', party_request_count:scenario === 'oldDB' ? undefined : 2};
    const {$,calls} = await page('cancel',(rpc,args) => {
      if (rpc === 'reservation_by_token') return reply(row);
      if (rpc === 'reservation_availability') return reply({...availability,max_party:4});
      if (scenario === 'approved') {
        row = {...row,party:4,party_request_status:'approved'};
        return reply({code:'40001',message:'PARTY_CHANGED'},409);
      }
      return reply({...row,requested_party:null,party_request_status:null});
    });
    assert.equal($('pgo').disabled,true);
    if (scenario === 'stepper') {
      $('pp').onclick(); $('pp').onclick();
      await $('pgo').onclick();
    } else await $('pback').onclick();
    const changes = calls.filter(c => c.rpc === 'request_party_change');
    if (scenario === 'oldDB') {
      assert.equal(changes.length,0);
      assert.match($('perr').textContent,/聯絡店家/);
    } else {
      assert.equal(changes.length,1);
      assert.equal(changes[0].args.p_withdraw_request,2);
      assert.equal(changes[0].args.p_party,6);
      if (scenario === 'approved') {
        assert.match($('box').innerHTML,/未撤回/);
        assert.doesNotMatch($('box').innerHTML,/已撤回更改申請|等待店家確認/);
      } else assert.match($('box').innerHTML,/已撤回更改申請/);
    }
    console.log('PASS BK-18 / NEW-07',scenario);
  }
})().catch(error => {console.error(error); process.exitCode = 1;});
