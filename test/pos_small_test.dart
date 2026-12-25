// 第 7 批之 2「公版點單剩下的 10 件」的規則（ops 0371；測試報告 2026-12-23）：
// 改單照原本的價錢（E-05）、套餐各做各的（E-32）、斷網先記著（E-16）、哪一天來拿（E-21）、套餐飲料每次都問（E-18）、換範本（E-01）。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/data/pos_kitchen.dart';
import 'package:yincheng_ops/data/pos_wait.dart';
import 'package:yincheng_ops/data/repository.dart' show StaleWrite;

/// 蛋餅 55（原本 45）、蘿蔔糕 35、紅茶 20、薯餅 25、漢堡套餐 80（要選飲料、小點）
const _menu = PosMenu(categories: [
  PosCategory(id: 'grill', name: '煎台', sortOrder: 1),
  PosCategory(id: 'drink', name: '飲料', sortOrder: 2),
], items: [
  PosItem(id: 'egg', categoryId: 'grill', name: '鮪魚蛋餅', price: 55, groupIds: ['add', 'req']),
  PosItem(id: 'radish', categoryId: 'grill', name: '蘿蔔糕', price: 35, sortOrder: 1),
  PosItem(id: 'potato', categoryId: 'grill', name: '薯餅', price: 25, sortOrder: 2),
  PosItem(id: 'combo', categoryId: 'grill', name: '豬肉漢堡套餐', price: 80, sortOrder: 3, groupIds: ['cd', 'cs', 'add', 'req', 'ice']),
  PosItem(id: 'tea', categoryId: 'drink', name: '紅茶', price: 20, groupIds: ['ice', 'req']),
], groups: [
  PosOptionGroup(id: 'add', name: '加料', max: 2, options: [PosOption(id: 'plus', groupId: 'add', name: '加蛋', priceDelta: 10)]),
  PosOptionGroup(id: 'req', name: '要求', max: 2, options: [PosOption(id: 'cut', groupId: 'req', name: '切開')]),
  PosOptionGroup(id: 'ice', name: '冰量', min: 1, options: [PosOption(id: 'noice', groupId: 'ice', name: '去冰'), PosOption(id: 'hot', groupId: 'ice', name: '熱的', priceDelta: 5)]),
  PosOptionGroup(id: 'cd', name: '套餐飲料', min: 1, kind: 'ask', options: [PosOption(id: 'cd-tea', groupId: 'cd', name: '紅茶', itemId: 'tea')]),
  PosOptionGroup(id: 'cs', name: '套餐小點', min: 1, kind: 'ask', options: [PosOption(id: 'cs-potato', groupId: 'cs', name: '薯餅', itemId: 'potato')]),
]);

PosOrderLine _line(String id, String item, int unit, int qty, {List<String> opts = const [], Set<String> part = const {}, bool done = false, bool splits = true, String? note}) {
  final it = _menu.items.firstWhere((i) => i.id == item);
  return PosOrderLine(
      id: id, itemId: item, name: it.name, unitPrice: unit, qty: qty, lineTotal: unit * qty, categoryId: it.categoryId, partDone: part, done: done, splits: splits, note: note,
      options: [
        for (final g in _menu.groups)
          for (final o in g.options)
            if (opts.contains(o.id)) {'id': o.id, 'group': g.name, 'name': o.name, 'price': o.priceDelta, if (o.itemId != null) 'item': o.itemId}
      ]);
}

PosOrder _order(List<PosOrderLine> lines, {int number = 12, DateTime? pickup, DateTime? day, String status = 'open'}) => PosOrder(
    id: 'o$number', bizDate: day ?? DateTime(2026, 12, 25), number: number, status: status, total: 0, createdAt: DateTime.utc(2026, 12, 25, 1), lines: lines, pickupAt: pickup);

PosDraftLine _d(String item, int unit, int qty, {List<String> opts = const [], String? note}) =>
    PosDraftLine(itemId: item, name: item, unitPrice: unit, qty: qty, optionIds: opts, optionNames: opts, note: note);

String _show(List<PosDraftLine> l) => [for (final x in l) '${x.itemId}${x.qty}×${x.unitPrice}'].join(' ');

void main() {
  group('選錯範本整份換掉（E-01）', () {
    test('帶給資料庫比的樣子（ops app.pos_menu_seen 同一份，改一邊要改另一邊）', () {
      const m = PosMenu(categories: [
        PosCategory(id: 'c', name: '飲料', revenueLineId: 'r', sortOrder: 2)
      ], items: [
        PosItem(id: 'i', categoryId: 'c', name: '紅茶', price: 30, imagePath: 's/item-1.jpg', sortOrder: 3, groupIds: ['g2', 'g1']),
        PosItem(id: 'j', name: '沒分類', price: 10),
      ], groups: [
        PosOptionGroup(id: 'g1', name: '冰量', min: 1, options: [PosOption(id: 'o', groupId: 'g1', name: '去冰', priceDelta: 5)])
      ]);
      expect(posMenuSeen(m), {
        'items': {
          'i': ['紅茶', 30, true, false, '', 'c', 's/item-1.jpg', 3, 0, ['g1', 'g2']],
          'j': ['沒分類', 10, true, false, '', '', '', 0, 0, <String>[]],
        },
        'groups': {'g1': ['冰量', 1, 1, 'normal', true, 0]},
        'options': {'o': ['去冰', 5, true, '', 0]},
        'categories': {'c': ['飲料', true, 'r', 2]},
      });
    });

    test('別台剛換了分類、剛放了照片：也不換（Codex P2）', () async {
      final repo = DemoRepository();
      const store = 'demo-new';
      await repo.signIn('new@demo', 'demo');
      await repo.signupCreateStore('轉角早餐', '阿闆', kind: 'other');
      await repo.posMenuTemplate(store, 'juice');
      var seen = await repo.posMenu(store);
      final it = seen.items.first, other = seen.categories.firstWhere((c) => c.id != it.categoryId);
      await repo.savePosItem(store, id: it.id, name: it.name, price: it.price, categoryId: other.id, groupIds: it.groupIds, sortOrder: it.sortOrder);
      await expectLater(repo.posMenuTemplate(store, 'western', replacing: seen), throwsA(isA<StaleWrite>()));
      seen = await repo.posMenu(store);
      await repo.setPosItemImage(store, it.id, bytes: Uint8List.fromList([1, 2, 3]));
      await expectLater(repo.posMenuTemplate(store, 'western', replacing: seen), throwsA(isA<StaleWrite>()));
    });

    test('確認的時候別台剛改過菜單：不換，照最新看到的才換（Codex P1）', () async {
      final repo = DemoRepository();
      const store = 'demo-new';
      await repo.signIn('new@demo', 'demo');
      await repo.signupCreateStore('轉角早餐', '阿闆', kind: 'other');
      await repo.posMenuTemplate(store, 'juice');
      final seen = await repo.posMenu(store), it = seen.items.first;
      await repo.savePosItem(store, id: it.id, name: it.name, price: it.price + 5, categoryId: it.categoryId, groupIds: it.groupIds, sortOrder: it.sortOrder);
      await expectLater(repo.posMenuTemplate(store, 'western', replacing: seen), throwsA(isA<StaleWrite>()));
      final now = await repo.posMenu(store);
      expect([now.items.length, now.items.firstWhere((i) => i.id == it.id).price], [seen.items.length, it.price + 5], reason: '剛存好的還在');
      expect(await repo.posMenuTemplate(store, 'western', replacing: now), 21);
    });
  });

  group('改單：原本點的照原本的價錢（跟 ops app.pos_keep_prices 同一套）', () {
    final had = _order([_line('a', 'egg', 45, 1), _line('b', 'radish', 35, 2)]);
    String keep(List<PosDraftLine> l, {PosOrder? order}) => _show(posKeepPrices(order ?? had, l, _menu).lines);

    test('只改備註：一毛都不變', () => expect(keep([_d('egg', 45, 1), _d('radish', 35, 2)]), 'egg1×45 radish2×35'));
    test('多加一份：舊的照舊、新的照新的，分成兩行', () => expect(keep([_d('egg', 45, 2), _d('radish', 35, 2)]), 'egg1×45 egg1×55 radish2×35'));
    test('再加一份：併進剛剛新加的那一行，不會又多一行', () {
      expect(keep([_d('egg', 45, 2), _d('egg', 55, 1), _d('radish', 35, 2)]), 'egg1×45 egg2×55 radish2×35');
    });
    test('從菜單再點一次同一樣：照新的價錢', () => expect(keep([_d('egg', 45, 1), _d('radish', 35, 2), _d('egg', 55, 1)]), 'egg1×45 radish2×35 egg1×55'));
    test('舊的那一行拿掉、留新的：剩下的還是先算舊價（跟資料庫一樣）', () => expect(keep([_d('egg', 55, 2)]), 'egg1×45 egg1×55'));
    test('換了選項就是新的一樣：照現在的價錢；換回來又是舊的', () {
      expect(keep([_d('egg', 45, 1, opts: ['plus'])]), 'egg1×65');
      expect(keep([_d('egg', 55, 1)]), 'egg1×45');
    });
    test('沒漲價的照樣一行；同一樣原本就分兩行的不併', () {
      expect(keep([_d('radish', 35, 5)]), 'radish5×35');
      final two = _order([_line('a', 'radish', 35, 1), _line('b', 'radish', 35, 1)]);
      expect(keep([_d('radish', 35, 1), _d('radish', 35, 1)], order: two), 'radish1×35 radish1×35');
    });
    test('正在看的那一行：拆開的看新加的那一行', () {
      final r = posKeepPrices(had, [_d('egg', 45, 2), _d('radish', 35, 2)], _menu, index: 0);
      expect(r.index, 1);
      expect(r.lines[r.index].unitPrice, 55);
      expect(posKeepPrices(had, [_d('egg', 45, 1)], _menu).index, -1);
    });
    test('菜單沒有的東西照打的價錢', () {
      expect(_show(posKeepPrices(had, [const PosDraftLine.custom(name: '外送費', unitPrice: 30)], _menu).lines), '1×30');
    });
  });

  group('套餐各做各的（E-32）', () {
    final combo = _line('c', 'combo', 80, 2, opts: ['cd-tea', 'cs-potato', 'plus', 'cut', 'noice'], note: '給小美');
    test('拆成主餐、薯餅、紅茶；冰塊跟著紅茶，加蛋跟著主餐，兩邊都有的「切開」兩邊都寫', () {
      expect([for (final p in posPieces(combo, _menu)) '${p.part} ${p.name} ${p.qty}：${p.text}'], [
        'main 豬肉漢堡套餐 2：加蛋、切開、給小美',
        'cd-tea 紅茶 2：切開、去冰、給小美',
        'cs-potato 薯餅 2：給小美',
      ]);
      expect([for (final p in posPieces(combo, _menu)) p.combo], [null, '豬肉漢堡套餐', '豬肉漢堡套餐']);
    });
    test('點完之後菜單才改：選項、群組、那樣飲料拿掉了，客人要的去冰還是看得到（Codex P2）', () {
      List<String> tea(PosMenu m) => [
            for (final p in posPieces(combo, m))
              if (p.part != 'cs-potato') '${p.part}：${p.text}'
          ];
      PosMenu cut({String? option, String? group, String? item}) => PosMenu(
            categories: _menu.categories,
            items: [for (final i in _menu.items) if (i.id != item) i],
            groups: [
              for (final g in _menu.groups)
                if (g.id != group)
                  PosOptionGroup(id: g.id, name: g.name, min: g.min, max: g.max, kind: g.kind, options: [for (final o in g.options) if (o.id != option) o])
            ],
          );
      final ice = _menu.groups.firstWhere((g) => g.options.any((o) => o.id == 'noice')).id;
      const both = ['main：加蛋、切開、去冰、給小美', 'cd-tea：切開、去冰、給小美'];
      expect(tea(cut(option: 'noice')), both);
      expect(tea(cut(group: ice)), both);
      expect(tea(cut(item: 'tea')).last, contains('去冰'));
    });
    test('飲料那台看得到套餐裡的紅茶；煎台看得到主餐和薯餅', () {
      final o = _order([combo]);
      expect([for (final p in const PosStation({'drink'}).piecesOf(o, _menu)) p.name], ['紅茶']);
      expect([for (final p in const PosStation({'grill'}).piecesOf(o, _menu)) p.name], ['豬肉漢堡套餐', '薯餅']);
      expect([for (final p in const PosStation().piecesOf(o, _menu)) '${p.part} ${p.options.length}'], ['null 5'], reason: '全部都看的那台不拆');
      expect(const PosStation({'drink'}).hasWork(o, _menu), isTrue);
      expect(const PosStation({'drink'}).hasWork(_order([combo.withPart('cd-tea', true)]), _menu), isFalse, reason: '紅茶好了就從飲料那台收走');
      expect(const PosStation({'grill'}).hasWork(_order([combo.withPart('cd-tea', true)]), _menu), isTrue);
    });
    test('合計：套餐裡的紅茶算進紅茶', () {
      final r = posTodoTotals([_order([combo]), _order([_line('t', 'tea', 20, 1, opts: ['noice'])], number: 13)], _menu, now: DateTime.utc(2026, 12, 25, 2));
      expect([for (final t in r.items) '${t.name} ${t.qty}'], ['薯餅 2', '豬肉漢堡套餐 2', '紅茶 3']);
      expect(r.items.last.keys, {'c|cd-tea', 't|'});
    });
    test('一份一份打勾，全部好了就是整行好了；整行好了點掉一份，其他的還是好的', () {
      var l = combo.withPart('cd-tea', true);
      expect(l.done, isFalse);
      expect(l.partDone, {'cd-tea'});
      l = l.withPart('main', true).withPart('cs-potato', true);
      expect((l.done, l.partDone.isEmpty), (true, true));
      l = l.withPart('main', false);
      expect(l.done, isFalse);
      expect(l.partDone, {'cd-tea', 'cs-potato'});
      expect(l.withPart(null, true).done, isTrue);
      expect(l.withPart(null, false).partDone, isEmpty);
      // 整行打勾沒存成：回到按之前的樣子，本來就好了的那幾份還在（Codex P2）
      final back = l.withPart(null, true).withTicksOf(l);
      expect((back.done, back.partDone.length), (false, 2));
    });
    test('一般餐點、資料庫還沒更新（沒有 part_done）：整行一份', () {
      expect(posPieces(_line('e', 'egg', 45, 1, opts: ['plus']), _menu).single.part, isNull);
      final old = _line('c', 'combo', 80, 1, opts: ['cd-tea', 'noice'], splits: false);
      expect([for (final p in posPieces(old, _menu)) '${p.part} ${p.text}'], ['null 去冰、紅茶']);
      final row = {'id': 'x', 'name': '套餐', 'unit_price': 80, 'qty': 1, 'line_total': 80, 'options': [{'id': 'cd-tea', 'name': '紅茶', 'item': 'tea'}]};
      expect(PosOrderLine.fromRow(row).parts, ['main']);
      expect(PosOrderLine.fromRow({...row, 'part_done': ['cd-tea']}).partIsDone('cd-tea'), isTrue);
    });
  });

  group('斷網先記著（E-16）', () {
    final at = DateTime.utc(2026, 12, 25, 0, 15); // 台北 08:15
    Map<String, dynamic> cart(String key, {String pay = 'cash', int? got = 100, String note = '', String? pickup}) => {
          'key': key, 'lines': [_d('egg', 55, 1).toSaved(), _d('tea', 20, 1, opts: ['noice']).toSaved()],
          'dine': 'out', 'source': 'counter', 'guest': '王先生', 'tail': '', 'note': note, 'pickup': pickup, 'discount': null, 'sent': true, 'pay': pay, 'received': got,
        };
    final day = DateTime(2026, 12, 25);

    test('離線幾號：一天一天從 1 編，送出去了也接著編；同一張按兩下只記一次', () {
      var b = const PosWaitBox().add(cart('k1'), now: at, bizDay: day).add(cart('k2'), now: at, bizDay: day);
      b = b.add(cart('k2'), now: at, bizDay: day);
      expect([for (final w in b.list) w.no], [1, 2]);
      b = b.without('k1').without('k2').add(cart('k3'), now: at, bizDay: day);
      expect(b.list.single.no, 3, reason: '剛剛的 1 號客人可能還在等');
      b = b.add(cart('k4'), now: at.add(const Duration(days: 1)), bizDay: DateTime(2026, 12, 26));
      expect(b.list.last.no, 1);
      expect([for (final w in b.due(DateTime(2026, 12, 26))) w.key], ['k4'], reason: '昨天的不自動送，不然算進今天的營收');
      expect([for (final w in b.stuck(DateTime(2026, 12, 26))) w.key], ['k3']);
    });
    test('存起來再讀回來一樣；壞掉的當作沒有', () {
      final b = const PosWaitBox().add(cart('k1', note: '不要蔥'), now: at, bizDay: day).withError('k1', '「紅茶」賣完了');
      final back = posWaitFrom(posWaitJson(b));
      final w = back.list.single;
      expect((w.key, w.no, w.total, w.pay, w.given, w.error, w.title, back.last), ('k1', 1, 75, 'cash', 100, '「紅茶」賣完了', '離線 1 號・王先生', 1));
      expect(back.due(day), isEmpty, reason: '被擋下來的不自動重送');
      expect(b.withoutAll({'k1', '沒有這張'}).list, isEmpty);
      expect(posWaitFrom('{').list, isEmpty);
      expect(posWaitFrom(null).list, isEmpty);
    });
    test('客人不要了：送過的不能直接拿掉，先標起來等確認；一次都沒送過的記得出來（Codex P1）', () {
      var b = const PosWaitBox().add(cart('k1'), now: at, bizDay: day).add(cart('k2'), now: at, bizDay: day, fresh: true);
      b = posWaitFrom(posWaitJson(b));
      expect([for (final w in b.list) w.fresh], [false, true]);
      expect(b.tried('k2').list.last.fresh, isFalse, reason: '送出去的那一刻起，沒回應也可能其實成立了');
      expect(posWaitFrom('{"day":"2026-12-25","last":1,"list":[{"no":1,"at":"2026-12-25T00:15:00Z","day":"2026-12-25","cart":${jsonEncode(cart('old'))}}]}').list.single.fresh,
          isFalse, reason: '沒寫的當作送過');
      b = posWaitFrom(posWaitJson(b.withError('k1', '賣完了').drop('k1')));
      expect((b.list.first.dropped, b.list.first.error), (true, null));
      expect([for (final w in b.due(day)) w.key], ['k2'], reason: '不要了的不會再送');
      expect([for (final w in b.unsure) w.key], ['k1']);
      expect([for (final w in b.wanted) w.key], ['k2']);
      expect(b.stuck(day), isEmpty);
      expect(b.stuck(DateTime(2026, 12, 26)).map((w) => w.key), ['k2'], reason: '隔天也一樣自己確認，不用店員處理');
      b = b.withError('k1', '這張其實已經送到了');
      expect([for (final w in b.stuck(day)) w.key], ['k1']);
      expect(b.unsure, isEmpty);
    });
    test('送出去的備註寫離線幾號、幾點點的；一共不超過 100 字', () {
      PosWaiting w(String note) => const PosWaitBox().add(cart('k', note: note), now: at, bizDay: day).list.single;
      expect(w('').note, '離線 1 號，08:15 點的');
      expect(w('不要蔥').note, '不要蔥・離線 1 號，08:15 點的');
      expect(w('長' * 100).note.length, 100);
      expect(w('長' * 100).note, endsWith('・離線 1 號，08:15 點的'));
    });
    test('還沒收錢的、取餐時間過了的', () {
      final b = const PosWaitBox().add(cart('k', pay: 'later', got: null, pickup: at.add(const Duration(minutes: 30)).toIso8601String()), now: at, bizDay: day);
      final w = b.list.single;
      expect((w.pay, w.payText), (null, '還沒收錢'));
      expect(w.pickupAt(at), at.add(const Duration(minutes: 30)));
      expect(w.pickupAt(at.add(const Duration(hours: 1))), isNull);
    });
    test('是連不上，還是被資料庫擋下來', () {
      expect(posNoNetwork(Exception('ClientException: Failed to fetch, uri=https://x')), isTrue);
      expect(posNoNetwork('TimeoutException after 0:00:12.000000: Future not completed'), isTrue);
      expect(posNoNetwork('PostgrestException(message: POS_SOLD_OUT：賣完了, code: 22023)'), isFalse);
      expect(posWaitRejected('PostgrestException(message: POS_SOLD_OUT：「紅茶」賣完了, code: 22023, details: )'), isTrue);
      expect(posWaitRejected('PostgrestException(message: 只能看, code: 42501, details: )'), isTrue);
      expect(posWaitRejected('PostgrestException(message: canceling statement due to statement timeout, code: 57014, details: )'), isFalse, reason: '忙一下：下次再送');
      expect(posWaitRejected('PostgrestException(message: JWT expired, code: PGRST301, details: )'), isFalse);
      expect(posWaitRejected('ClientException: Failed to fetch'), isFalse);
    });
  });

  group('哪一天來拿（E-21）', () {
    final now = DateTime.utc(2026, 12, 25, 10); // 台北 12/25（五）18:00
    test('七天內的都選得到；換時間留在同一天', () {
      expect([for (var i = 0; i < posPickupDays; i++) posPickupDayText(now, i)], ['今天', '明天', '12/27（日）', '12/28（一）', '12/29（二）', '12/30（三）', '12/31（四）']);
      final sunday = posPickupOn(now, 2, 8, 30);
      expect(sunday, DateTime.utc(2026, 12, 27, 0, 30));
      expect(posPickupClock(now, 9, 0, was: sunday), DateTime.utc(2026, 12, 27, 1), reason: '原本選好後天，換幾點不會跳回明天');
      expect(posPickupClock(now, 9, 0), DateTime.utc(2026, 12, 26, 1), reason: '今天的 9 點過了＝明天');
      expect(posPickupClock(now, 19, 0), DateTime.utc(2026, 12, 25, 11));
      expect(posPickupPast(now, posPickupOn(now, 0, 17, 0)), isTrue);
    });
    test('別天才來拿的號碼寫「預」；半夜來拿的還是今天的', () {
      PosOrder o(DateTime? at) => _order([_line('a', 'egg', 45, 1)], pickup: at);
      expect(o(null).noText, '12');
      expect(o(DateTime.utc(2026, 12, 25, 11)).noText, '12');
      expect(o(DateTime.utc(2026, 12, 25, 17)).noText, '12', reason: '12/26 01:00 還算 12/25 這個營業日');
      expect(o(DateTime.utc(2026, 12, 26, 0, 30)).noText, '預12');
    });
  });

  test('套餐的組名：飲料、小點各編各的', () {
    PosOptionGroup g(String n) => PosOptionGroup(id: n, name: n);
    expect(posComboGroupName([g('套餐飲料')]), '套餐飲料 2');
    expect(posComboGroupName([g('套餐飲料')], '套餐小點'), '套餐小點');
  });

  group('示範版跟資料庫同一套', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    setUp(() => SharedPreferences.setMockInitialValues({}));
    Future<(DemoRepository, String)> shop() async {
      final repo = DemoRepository();
      await repo.signIn('owner@x', 'x');
      return (repo, 'yc');
    }

    test('改單：漲價之前點的照舊，畫面算的跟存的一樣；不一樣就不存', () async {
      final (repo, store) = await shop();
      final m = await repo.posMenu(store), egg = m.items.firstWhere((i) => i.id == 'pi-corn');
      final r = await repo.posCreateOrder(store, clientKey: 'k1', source: 'counter', dine: 'out', lines: [_d(egg.id, egg.price, 1)]);
      await repo.posMenuQuickSave(store, [{'id': egg.id, 'price': 50}]);
      Future<PosOrder> now() async => (await repo.posOrders(store, DateTime(2026))).firstWhere((o) => o.id == r.id);
      await repo.posEditOrder(r.id, [_d(egg.id, 40, 2)], note: '快一點', expectedTotal: 90);
      final o = await now();
      expect((o.total, [for (final l in o.lines) '${l.qty}×${l.unitPrice}'].join(' ')), (90, '1×40 1×50'));
      await expectLater(repo.posEditOrder(r.id, [_d(egg.id, 40, 3)], expectedTotal: 150), throwsA(predicate((e) => '$e'.contains('POS_PRICE：') && '$e'.contains('140'))));
      expect((await now()).total, 90);
    });
    test('不接：只動還在等接單的', () async {
      final (repo, store) = await shop();
      final open = (await repo.posOrders(store, DateTime(2026))).firstWhere((o) => o.status == 'open');
      expect(await repo.posRejectOrders(store, [open], '亂點的'), isEmpty);
    });
  });
}
