// 第 4 批「做事會卡住的」點單的部分（測試報告 2026-12-23 E-04、E-06、E-33；ops 0363）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/pos.dart';

/// 台北時間（不管測試在哪個時區跑）
DateTime tp(int d, int h, [int m = 0]) => DateTime.utc(2026, 12, d, h, m).subtract(const Duration(hours: 8)).toLocal();

PosOrder o(String id, DateTime at,
        {String status = 'open',
        String make = 'todo',
        String pay = 'paid',
        String? method = 'cash',
        DateTime? pickup,
        DateTime? paidAt,
        String? paidBy}) =>
    PosOrder(
        id: id,
        bizDate: DateTime(2026, 12, 24),
        number: 1,
        status: status,
        makeStatus: make,
        payStatus: pay,
        payMethod: pay == 'paid' ? method : null,
        total: 100,
        createdAt: at,
        pickupAt: pickup,
        paidAt: paidAt,
        paidBy: paidBy);

List<String> ids(List<PosOrder> l) => [for (final x in l) x.id];

void main() {
  final now = tp(24, 12); // 12/24 中午，換日 6 點

  group('今天的、昨天留下來的（E-06、E-33）', () {
    test('這一輪從今天換日那一刻算起；剛換日的 2 小時內下的單還在做，不當成昨天留下來的', () {
      expect(posDayStart(now).toUtc(), tp(24, 6).toUtc());
      expect(posLiveFrom(now).toUtc(), tp(24, 6).toUtc());
      expect(posLiveFrom(tp(24, 6, 30)).toUtc(), tp(24, 4, 30).toUtc(), reason: '6 點半：4 點半以後的還在做');
      expect(posDayStart(tp(24, 5, 59)).toUtc(), tp(23, 6).toUtc(), reason: '6 點以前算前一天');
      expect(posIsOld(o('a', tp(24, 5, 0)), tp(24, 6, 30)), isFalse);
      expect(posIsOld(o('a', tp(24, 4, 0)), tp(24, 6, 30)), isTrue);
    });

    test('昨天先訂、今天來拿的是今天的；昨天來拿的是昨天的', () {
      expect(posIsOld(o('a', tp(23, 20), pickup: tp(24, 13)), now), isFalse);
      expect(posIsOld(o('a', tp(22, 20), pickup: tp(23, 14, 35)), now), isTrue);
    });

    final all = [
      o('y2', tp(23, 21)),
      o('y1', tp(23, 9), pay: 'unpaid'),
      o('yp', tp(23, 22), status: 'pending', pay: 'unpaid'),
      o('ydone', tp(23, 8), make: 'served', status: 'closed'),
      o('yowe', tp(23, 7), make: 'served', pay: 'unpaid'),
      o('t1', tp(24, 9)),
      o('t2', tp(24, 11), pay: 'unpaid'),
      o('tp', tp(24, 11, 30), status: 'pending', pay: 'unpaid'),
      o('later', tp(24, 11), pickup: tp(24, 18)),
    ];

    test('進行中只列今天的，昨天的另外收成一條；待收款照樣全部列', () {
      final today = DateTime(2026, 12, 24);
      expect(ids(boardOrders(all, PosBoardTab.active, today, now: now)).toSet(), {'t1', 't2', 'tp', 'later'});
      expect(ids(boardOrders(all, PosBoardTab.unpaid, today, now: now)), containsAll(['y1', 'yowe', 't2']));
      expect(ids(oldOpenOrders(all, now)), ['y1', 'y2', 'yp'], reason: '舊的在前；已經完成、只剩收錢的不算');
      expect(ids(pendingOrders(all, now: now)), ['tp'], reason: '昨天沒接的不再一直響');
      expect(ids(pendingOrders(all)), ['yp', 'tp'], reason: '沒給現在幾點：照原本');
    });

    test('那一條怎麼寫', () {
      expect(oldOpenText(oldOpenOrders(all, now), now), '昨天還沒完成 3 張');
      expect(oldOpenText([o('x', tp(20, 9)), o('y', tp(23, 9))], now), '之前還沒完成 2 張');
    });

    test('全部完成：等接單的、晚一點才來拿的預訂不動', () {
      expect(ids(posDoneAllTargets(boardOrders(all, PosBoardTab.active, DateTime(2026, 12, 24), now: now), now)).toSet(), {'t1', 't2'});
      expect(ids(posDoneAllTargets(oldOpenOrders(all, now), now)), ['y1', 'y2']);
      expect(ids(posDoneAllTargets([o('p', tp(24, 9), pickup: tp(24, 11))], now)), ['p'], reason: '過了來拿的時間就算');
    });
  });

  group('單子太多、掃碼先停（E-06）', () {
    List<PosOrder> many(int n) => [for (var i = 0; i < n; i++) o('$i', tp(24, 10))];
    const on = PosSettings(enabled: true, acceptOnline: true, maxOpenOrders: 3);

    test('只數今天還在做的：昨天留下來的、明天才來拿的、做好的都不算', () {
      final list = [
        ...many(2),
        o('q', tp(24, 11), status: 'pending', pay: 'unpaid'),
        o('y', tp(23, 21)),
        o('m', tp(24, 11), pickup: tp(25, 9)),
        o('d', tp(24, 9), make: 'done'),
        o('s', tp(24, 9), make: 'served', status: 'closed'),
      ];
      expect(posOpenCount(list, now), 3);
      expect(posBusyText(list, on, now), '單子太多，掃碼先停了（3／3）');
    });

    test('沒滿、沒開掃碼、正在暫停：不用寫', () {
      expect(posBusyText(many(2), on, now), isNull);
      expect(posBusyText(many(5), const PosSettings(enabled: true, maxOpenOrders: 3), now), isNull);
      expect(posBusyText(many(5), const PosSettings(acceptOnline: true, maxOpenOrders: 3), now), isNull);
      expect(
          posBusyText(many(5), PosSettings(enabled: true, acceptOnline: true, maxOpenOrders: 3, pausedUntil: now.add(const Duration(minutes: 9))),
              now),
          isNull);
    });
  });

  group('時間怎麼寫（E-33）', () {
    test('昨天留下來的預訂寫「昨天」，不會像等一下就要來拿', () {
      expect(posPickupText(tp(23, 14, 35), now: now), '昨天 14:35 取');
      expect(posPickupText(tp(24, 14, 35), now: now), '14:35 取');
      expect(posPickupText(tp(25, 9, 5), now: now), '明天 09:05 取');
      expect(posPickupText(tp(20, 9, 5), now: now), '12/20 09:05 取');
    });

    test('昨天的單寫幾點點的，不寫「1290 分鐘前」', () {
      expect(posAgoText(o('a', tp(24, 11, 57)), now), '3 分鐘前');
      expect(posAgoText(o('a', now), now), '剛剛');
      expect(posAgoText(o('a', tp(23, 14, 35)), now), '昨天 14:35 點的');
      expect(posAgoText(o('a', tp(21, 14, 35)), now), '12/21 14:35 點的');
    });
  });

  group('付款方式收錯（E-04）', () {
    const s = PosSettings(payMethods: ['cash', 'mobile', 'card']);
    List<String> pick(PosOrder x, {bool manager = false, String? me = 'me'}) => posPayFixChoices(x, s, manager: manager, me: me, now: now);
    final mine = o('a', tp(24, 11), paidAt: tp(24, 11, 51), paidBy: 'me');

    test('自己收的 10 分鐘內可以改，列店裡有開的其他幾種', () {
      expect(pick(mine), ['mobile', 'card']);
    });
    test('別人收的、超過 10 分鐘、不知道誰收的（舊單）：要找老闆、店長', () {
      expect(pick(o('a', tp(24, 11), paidAt: tp(24, 11, 51), paidBy: 'other')), isEmpty);
      expect(pick(o('a', tp(24, 11), paidAt: tp(24, 11, 50), paidBy: 'me')), isEmpty);
      expect(pick(o('a', tp(24, 11), paidAt: tp(24, 11, 51))), isEmpty);
      expect(pick(mine, me: null), isEmpty);
      expect(pick(o('a', tp(20, 11), paidAt: tp(20, 11)), manager: true), ['mobile', 'card'], reason: '老闆、店長隨時可以');
    });
    test('還沒收、已經取消的：不能改', () {
      expect(pick(o('a', tp(24, 11), pay: 'unpaid'), manager: true), isEmpty);
      expect(pick(o('a', tp(24, 11), status: 'cancelled'), manager: true), isEmpty);
    });
  });

  test('設定：收好錢就算完成。資料庫還沒有這個開關是 null（畫面不放）', () {
    final row = {'enabled': true, 'public_key': 'k'};
    expect(PosSettings.fromRow(row).autoDone, isNull);
    expect(PosSettings.fromRow({...row, 'auto_done': true}).autoDone, isTrue);
    expect(PosSettings.fromRow({...row, 'auto_done': true}).copyWith(payFirst: false).autoDone, isTrue);
  });
}
