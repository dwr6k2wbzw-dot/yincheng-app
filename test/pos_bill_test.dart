// 同一桌一起收、分開付一個一個收、桌況（ops 0375，老闆 2026-12-25「動手」）：算法，加上示範版走一輪
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/pos.dart';

final _now = DateTime.now();
final _day = DateTime(_now.year, _now.month, _now.day);

/// [net]＝折完要收的（沒打折就是原價）
PosOrderLine _l(String id, String name, int each, {int qty = 1, int? net}) => PosOrderLine(
    id: id, itemId: 'i-$name', name: name, qty: qty, unitPrice: each, lineTotal: each * qty, discount: net == null ? 0 : each * qty - net);

PosOrder _o(int n,
        {String dine = 'in', String? table, List<PosOrderLine>? lines, int? total, String status = 'open', String make = 'served', String pay = 'unpaid',
        List<PosTake> takes = const [], String? parent, int mins = 10, DateTime? closed, DateTime? left, DateTime? come, bool can = true}) =>
    PosOrder(
        id: 'o$n', bizDate: _day, number: n, dine: dine, tableId: table, tableName: table, status: status, makeStatus: make, payStatus: pay, takes: takes,
        canCollect: can, parentId: parent, createdAt: _now.subtract(Duration(minutes: mins)), closedAt: closed, leftAt: left, pickupAt: come, lines: lines ?? const [],
        total: total ?? (lines ?? const <PosOrderLine>[]).fold(0, (s, l) => s + l.net));

void main() {
  group('誰一起付', () {
    test('內用同一桌的合成一筆，外帶一張一張，追加單跟原單一起', () {
      final all = [
        _o(1, table: 'A3', total: 85, mins: 30),
        _o(2, dine: 'out', total: 40, mins: 20),
        _o(3, table: 'A3', total: 25, mins: 10),
        _o(4, dine: 'out', total: 20, parent: 'o2', mins: 5),
        _o(5, table: 'B1', total: 50, mins: 4),
        _o(6, table: 'A3', total: 99, pay: 'paid', mins: 3), // 收好的不算
        _o(7, dine: 'in', total: 30, mins: 2), // 內用沒選桌子：不跟別人合
      ];
      final bills = posBills(all, now: _now);
      expect([for (final b in bills) [for (final o in b.orders) o.number].join('+')], ['1+3', '2+4', '5', '7']);
      expect((bills[0].title, bills[0].due, bills[0].many), ('A3', 110, true));
      expect((bills[1].title, bills[1].due), ('第 2、4 號', 60));
      expect(posBillOf(all[2], all, now: _now)!.title, 'A3');
      expect(posBillOf(all[5], all, now: _now), isNull);
    });

    test('昨天留下來的那張不跟今天的混在一起', () {
      final all = [_o(1, table: 'A3', total: 85, mins: 60 * 30), _o(3, table: 'A3', total: 25)];
      expect([for (final b in posBills(all, now: _now)) b.orders.length], [1, 1]);
    });
  });

  test('收錢的視窗開著、別台又加點：同一桌的放進來；預訂還沒到的、只收其中一張的不會自己跑進來（Codex P1）', () {
    final here = _o(1, table: 'A3', total: 85), more = _o(2, table: 'A3', total: 25);
    final later = _o(3, table: 'A3', total: 70, make: 'todo', come: _now.add(const Duration(hours: 3)));
    final paid = _o(1, table: 'A3', total: 85, pay: 'paid');
    List<int> now(List<PosOrder> all, {bool grow = true}) => [for (final o in posBillNow(PosBill([here]), all, now: _now, grow: grow).orders) o.number];
    expect(now([here, later]), [1]);
    expect(now([here, later, more]), [1, 2]);
    expect(now([paid, later, more]), [1, 2], reason: '原本那張剛收滿的留著看');
    expect(now([here, later, more], grow: false), [1]);
    expect(now([later, more]), [1], reason: '讀不到原本的：照畫面上的');
    // 預訂的那張自己開來收：不會拉現在坐著的
    expect([for (final o in posBillNow(PosBill([later]), [here, later, more], now: _now, grow: true).orders) o.number], [3]);
  });

  test('一個人付的錢橫跨兩張、第一張剛好收滿：關掉再打開還看得到完整那一份（Codex P2）', () {
    PosTake take(String k, int a) => PosTake(key: k, method: 'cash', amount: a, at: _now);
    final full = _o(1, table: 'A3', total: 100, pay: 'paid', takes: [take('k1', 100)]);
    final half = _o(2, table: 'A3', total: 100, takes: [take('k1', 20)]);
    final other = _o(3, table: 'A3', total: 60, pay: 'paid', takes: [take('k9', 60)]); // 別人早就付完的：不關這一筆的事
    final all = [full, half, other];
    final again = posBills(all, now: _now).single;
    expect([for (final o in again.orders) o.number], [2], reason: '待收款只剩第 2 張');
    final open = posBillNow(again, all, now: _now, grow: true);
    expect([for (final o in open.orders) o.number], [1, 2]);
    expect((open.total, open.taken, open.due), (200, 120, 80));
    expect([for (final p in open.payers) (p.amount, p.orders.join(','))], [(120, 'o1,o2')]);
    expect([for (final s in open.rest) (s.order.number, s.amount)], [(2, 80)], reason: '收滿的那張不會再收');
  });

  group('分開付：這一份要從哪張單收多少', () {
    final a = _o(1, table: 'A3', lines: [_l('a1', '火腿蛋餅', 50), _l('a2', '奶茶', 35)]);
    final b = _o(2, table: 'A3', lines: [_l('b1', '紅茶', 20, qty: 3)]);
    final bill = PosBill([a, b]);

    test('勾餐點：兩張單的一起勾', () {
      final s = bill.pick({'a2': 1, 'b1': 2});
      expect([for (final x in s) (x.order.number, x.amount)], [(1, 35), (2, 40)]);
      expect(s[1].items, {'b1': 2});
      expect(bill.pick(const {}), isEmpty);
    });

    test('平分、打金額：從第一張開始填；付得比還差的多就是一次收完', () {
      expect([for (final x in bill.spread(100)) (x.order.number, x.amount)], [(1, 85), (2, 15)]);
      expect([for (final x in bill.spread(60)) (x.order.number, x.amount)], [(1, 60)]);
      expect([for (final x in bill.spread(999)) (x.order.number, x.amount)], [(1, 85), (2, 60)]);
    });

    test('收過的那一份：餐點不能再勾、還差的變少；全部收完剛好是總額', () {
      final once = posBillAfter(bill, 'k1', 'cash', bill.pick({'a1': 1, 'b1': 1}), _now);
      expect((once.taken, once.due), (70, 75));
      expect(posTakenQty(once.orders[1], 'b1'), 1);
      final rest = posBillAfter(once, 'k2', 'mobile', once.rest, _now);
      expect((rest.due, rest.orders.every((o) => o.isPaid)), (0, true));
      expect(posSharesSum(once.rest) + once.taken, bill.total);
      expect([for (final p in once.payers) (p.method, p.amount, p.names.join('、'))], [('cash', 70, '火腿蛋餅、紅茶')]);
      expect(once.payers.single.orders, ['o1', 'o2'], reason: '一個人一次付兩張單的，合成一份');
    });

    test('打過折、除不盡的：每一份加起來剛好是折完的錢，零頭在最後一份', () {
      final o = _o(9, lines: [_l('x', '蛋餅', 35, qty: 3, net: 100)]);
      var bill = PosBill([o]);
      final paid = <int>[];
      for (var i = 0; i < 3; i++) {
        final s = bill.pick({'x': 1});
        paid.add(posSharesSum(s));
        bill = posBillAfter(bill, 'k$i', 'cash', s, _now);
      }
      expect(paid, [33, 33, 34]);
      expect(bill.due, 0);
    });

    test('先有人打金額付過：再勾餐點最多收到還差的', () {
      final paid = posBillAfter(PosBill([a]), 'k', 'cash', PosBill([a]).spread(60), _now);
      expect(paid.due, 25);
      expect(posSharesSum(paid.pick({'a1': 1})), 25);
    });

    test('招待 0 元的那張跟著最後一份一起收好', () {
      final free = _o(3, table: 'A3', lines: [_l('c1', '招待紅茶', 20, net: 0)], total: 0);
      final bill = PosBill([b, free]);
      final s = bill.pick({'b1': 3});
      expect([for (final x in s) (x.order.number, x.amount)], [(2, 60), (3, 0)]);
      expect([for (final x in bill.rest) x.order.number], [2, 3]);
    });
  });

  group('桌況', () {
    const t = PosTable(id: 'A3', name: 'A3', tableKey: 'k');
    PosTableState state(List<PosOrder> list) => posTableBoard(const [t], list, _now).single.state;

    test('照最需要處理的那張：等接單 → 在做 → 好了還沒收 → 用餐中 → 空桌', () {
      final toPay = _o(1, table: 'A3', total: 50, mins: 30), making = _o(2, table: 'A3', total: 50, make: 'doing');
      final wait = _o(3, table: 'A3', total: 50, status: 'pending', make: 'todo');
      final eating = _o(4, table: 'A3', total: 50, status: 'closed', pay: 'paid', closed: _now.subtract(const Duration(minutes: 20)));
      expect(state(const []), PosTableState.empty);
      expect(state([eating]), PosTableState.eating);
      expect(state([eating, toPay]), PosTableState.toPay);
      expect(state([toPay, making]), PosTableState.making);
      expect(state([toPay, making, wait]), PosTableState.pending);
      final now = posTableBoard(const [t], [making, toPay, eating], _now).single;
      expect(now.due, 100, reason: '收好的不算');
      expect([for (final o in now.bill!.orders) o.number], [1, 2], reason: '照先後');
      expect(posSatText(now.since!, _now), '坐 30 分', reason: '從第一張單算');
    });

    test('收好出好一小時、按了清桌、取消、外帶、別桌的：空桌', () {
      PosOrder done(int mins, {DateTime? left}) =>
          _o(1, table: 'A3', total: 50, status: 'closed', pay: 'paid', mins: 90, closed: _now.subtract(Duration(minutes: mins)), left: left);
      expect(state([done(59)]), PosTableState.eating);
      expect(state([done(61)]), PosTableState.empty);
      expect(state([done(5, left: _now)]), PosTableState.empty);
      expect(state([_o(1, table: 'A3', total: 50, status: 'cancelled')]), PosTableState.empty);
      expect(state([_o(1, dine: 'out', total: 50), _o(2, table: 'B1', total: 50)]), PosTableState.empty);
      expect(state([_o(1, table: 'A3', total: 50, mins: 60 * 30)]), PosTableState.empty, reason: '昨天留下來的不佔今天的桌子');
    });

    test('預訂內用的：半小時內要來的才佔桌子、寫幾點來；還早的不佔，也不跟現在坐著的一起付', () {
      final soon = _o(1, table: 'A3', total: 50, make: 'todo', mins: 60 * 40, come: _now.add(const Duration(minutes: 20)));
      final later = _o(2, table: 'A3', total: 70, make: 'todo', mins: 60 * 40, come: _now.add(const Duration(hours: 3)));
      final here = _o(3, table: 'A3', total: 30);
      expect(state([later]), PosTableState.empty);
      expect(state([soon]), PosTableState.making);
      expect(posSatText(posTableBoard(const [t], [soon], _now).single.since!, _now), endsWith(' 來'));
      expect(posTableBoard(const [t], [later, here], _now).single.due, 30);
      expect([for (final b in posBills([later, here], now: _now)) b.due], unorderedEquals([70, 30]));
      // 快到了、可是那一桌還坐著人：看坐著的那幾張，錢也只收他們的
      final both = posTableBoard(const [t], [soon, here], _now).single;
      expect((both.state, both.due, both.orders.length), (PosTableState.toPay, 30, 2));
      // 坐著的付清了、下一組快到：還是「用餐中」、沒有要收的，按得到清桌（Codex P2）
      final ate = _o(5, table: 'A3', total: 30, status: 'closed', pay: 'paid', closed: _now);
      final next = posTableBoard(const [t], [soon, ate], _now).single;
      expect((next.state, next.bill, next.due), (PosTableState.eating, null, 0));
      expect(state([_o(2, table: 'A3', total: 70, mins: 60, come: _now.add(const Duration(hours: 3)))]), PosTableState.toPay, reason: '提早來、已經出好的照樣算');
      // 前兩天訂、今天來吃完的：從幾點來開始算，不是從訂的那天
      final done = _o(4, table: 'A3', total: 50, status: 'closed', pay: 'paid', mins: 60 * 48, come: _now.subtract(const Duration(minutes: 40)), closed: _now);
      expect(posSatText(posTableBoard(const [t], [done], _now).single.since!, _now), '坐 40 分');
    });

    test('坐多久', () {
      String s(int m) => posSatText(_now.subtract(Duration(minutes: m)), _now);
      expect([s(0), s(25), s(60), s(65)], ['剛坐下', '坐 25 分', '坐 1 小時', '坐 1 小時 5 分']);
    });
  });

  test('資料庫的單子：takes 看得懂；沒有這一欄＝還沒更新，照舊一張一張收', () {
    final row = {
      'id': 'o1', 'biz_date': '2026-12-25', 'number': 3, 'status': 'open', 'total': 100, 'created_at': '2026-12-25T02:00:00Z', 'left_at': null,
      'takes': [{'k': 'k1', 'm': 'cash', 'a': 40, 'r': 100, 'i': {'l1': 2}, 'by': 'u', 'at': '2026-12-25T02:10:00Z'}, {'壞掉的': 1}],
    };
    final o = PosOrder.fromRow(row);
    expect((o.canCollect, o.taken, o.due, o.editable), (true, 40, 60, false));
    expect(o.takes.single.received, 100);
    expect(o.takes.single.items, {'l1': 2});
    expect(o.payText, r'收了 $40，還差 $60');
    final old = PosOrder.fromRow({...row}..remove('takes'));
    expect((old.canCollect, old.taken, old.due, old.editable), (false, 0, 100, true));
  });

  group('示範版走一輪（規則跟資料庫同一套）', () {
    const s = 'demo-new';
    Future<DemoRepository> shop() async {
      SharedPreferences.setMockInitialValues({});
      final r = DemoRepository();
      await r.signIn('new@demo', 'demo');
      await r.signupCreateStore('巷口早餐', '老闆', kind: 'other');
      await r.posMenuTemplate(s, 'western');
      return r;
    }

    Future<List<PosOrder>> orders(DemoRepository r) async => r.posOrders(s, await r.businessDate(s));

    test('同一桌兩張一次收、再收一次說收過了、復原', () async {
      final r = await shop();
      await r.savePosTable(s, name: 'A3');
      final t = (await r.posTables(s)).single, m = await r.posMenu(s);
      final item = m.items.firstWhere((i) => m.groupsOf(i).every((g) => !g.mustAsk) && !m.sizesOf(i).isNotEmpty);
      for (final k in ['a', 'b']) {
        await r.posCheckout(s, clientKey: k, dine: 'in', tableId: t.id, lines: [PosDraftLine(itemId: item.id, name: item.name, unitPrice: item.price)]);
      }
      final bill = posBills(await orders(r), now: DateTime.now()).single;
      expect((bill.title, bill.due), ('A3', item.price * 2));
      final x = await r.posCollect('key-1', 'cash', bill.rest, received: item.price * 2 + 40);
      expect((x.total, x.change, x.again, x.already), (item.price * 2, 40, false, false));
      expect([for (final o in await orders(r)) o.payStatus], ['paid', 'paid']);
      expect((await r.posCollect('key-1', 'cash', bill.rest, received: item.price * 2 + 40)).again, isTrue, reason: '同一份重送：不會收兩次');
      expect((await r.posCollect('key-2', 'cash', bill.rest)).already, isTrue, reason: '別台收好了');
      await r.posCollectUndo('key-1', [for (final o in bill.orders) o.id]);
      expect([for (final o in await orders(r)) o.payStatus], ['unpaid', 'unpaid']);
    });

    test('一份錢付了兩張：只說得出其中一張，也是整份一起退（Codex P2）', () async {
      final r = await shop();
      await r.savePosTable(s, name: 'A3');
      final t = (await r.posTables(s)).single, m = await r.posMenu(s);
      final item = m.items.firstWhere((i) => m.groupsOf(i).every((g) => !g.mustAsk) && !m.sizesOf(i).isNotEmpty);
      for (final k in ['a', 'b']) {
        await r.posCheckout(s, clientKey: k, dine: 'in', tableId: t.id, lines: [PosDraftLine(itemId: item.id, name: item.name, unitPrice: item.price)]);
      }
      final bill = posBills(await orders(r), now: DateTime.now()).single;
      await r.posCollect('k1', 'cash', bill.spread(item.price + 5));
      final left = (await orders(r)).firstWhere((o) => o.isUnpaid);
      expect(left.taken, 5);
      await r.posCollectUndo('k1', [left.id]);
      expect([for (final o in await orders(r)) (o.payStatus, o.taken)], [('unpaid', 0), ('unpaid', 0)]);
    });

    test('收到一半的單：不能改、不能取消；退回去就可以', () async {
      final r = await shop(), m = await r.posMenu(s);
      final item = m.items.firstWhere((i) => m.groupsOf(i).every((g) => !g.mustAsk) && !m.sizesOf(i).isNotEmpty);
      await r.posCheckout(s, clientKey: 'a', dine: 'out', lines: [PosDraftLine(itemId: item.id, name: item.name, unitPrice: item.price, qty: 2)]);
      var o = (await orders(r)).single;
      await r.posCollect('k1', 'cash', PosBill([o]).pick({o.lines.single.id: 1}));
      o = (await orders(r)).single;
      expect((o.payStatus, o.taken, o.due, o.editable), ('unpaid', item.price, item.price, false));
      await expectLater(r.posCancelOrder(o.id, '客人不要了'), throwsA(isA<Exception>()));
      await r.posCollectUndo('k1', [o.id]);
      expect((await orders(r)).single.taken, 0);
      expect(await r.posCancelOrder(o.id, '客人不要了'), isFalse);
    });
  });
}
