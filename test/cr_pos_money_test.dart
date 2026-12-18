// 程式碼檢查第 2 批「點單營收正確」（ops 0302、0303，GPT 程式碼檢查 2026-12-18）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/pos.dart';

PosOrder _o(String id, DateTime biz, {DateTime? paid, String pay = 'paid', int total = 50, String status = 'closed'}) =>
    PosOrder(id: id, bizDate: biz, paidBizDate: paid, number: 1, total: total, payStatus: pay, status: status, createdAt: biz);

void main() {
  final today = DateTime(2026, 12, 18);
  final yday = DateTime(2026, 12, 17);

  test('CR-POS-17：今日收款照收款那天算（昨天下單、今天收的算今天）', () {
    final list = [
      _o('a', yday, paid: today, total: 80), // 昨晚預訂、今天收
      _o('b', today, paid: today, total: 50),
      _o('c', yday, paid: yday, total: 999), // 昨天收的不算
      _o('d', today, total: 30), // 舊資料沒有收款日：照下單那天
      _o('e', today, paid: today, pay: 'refunded', total: 70), // 退了不算
    ];
    expect(todayPaidTotal(list, today), 160);
  });

  test('CR-POS-17：只抓有變動的單時，今天收款的舊單也留著', () {
    final kept = mergePosOrders(const [], [_o('a', yday, paid: today), _o('c', yday, paid: yday)], today);
    expect(kept.map((o) => o.id), ['a']);
  });

  test('CR-POS-22、23：日結的找零不含退款、取消照取消那天', () {
    final s = PosDaySummary.fromJson(today, {
      'by_method': {'cash': 100},
      'cash_received': 160,
      'cash_change': 0,
      'cancelled': 0,
      'refund_count': 1,
      'cancel_unpaid': 1,
    });
    final c = posDayCash(s);
    expect([c.received, c.change, c.refund, c.net], [160, 0, 60, 100]);
    expect(posDayCancelled(s), 1);
    // 舊資料庫沒有新欄位：照舊算
    final old = PosDaySummary.fromJson(today, {'by_method': {'cash': 100}, 'cash_received': 140, 'cancelled': 3, 'refund_count': 1});
    expect(posDayCash(old).change, 40);
    expect(posDayCash(old).refund, 0);
    expect(posDayCancelled(old), 2);
  });

  test('示範版：價錢對不上不建單；同一個代號重送不會把待收款變成已收', () async {
    final repo = DemoRepository();
    const store = 'demo-pos-cr';
    await repo.posMenu(store);
    const egg = [PosDraftLine(itemId: 'pi-egg', name: '原味蛋餅', unitPrice: 0)];
    await expectLater(repo.posCheckout(store, clientKey: 'k0', dine: 'out', pay: 'cash', lines: egg, expectedTotal: 1),
        throwsA(predicate((e) => '$e'.contains('POS_PRICE'))));
    expect(await repo.posOrderByClientKey(store, 'k0'), isNull);
    final later = await repo.posCheckout(store, clientKey: 'k1', dine: 'out', lines: egg);
    expect(later.paid, isFalse);
    final again = await repo.posCheckout(store, clientKey: 'k1', dine: 'out', pay: 'cash', lines: egg);
    expect([again.again, again.paid], [true, false]);
    expect((await repo.posOrderByClientKey(store, 'k1'))!.isPaid, isFalse, reason: 'CR-POS-03：重送不收款');
  });

  test('示範版：收款帶應收、另一台已收好照實說；取消帶付款狀態', () async {
    final repo = DemoRepository();
    const store = 'demo-pos-cr2';
    await repo.posMenu(store);
    const egg = [PosDraftLine(itemId: 'pi-egg', name: '原味蛋餅', unitPrice: 0)];
    final r = await repo.posCheckout(store, clientKey: 'k1', dine: 'out', lines: egg);
    await expectLater(repo.posPayOrder(r.id, 'cash', expectedTotal: r.total + 10),
        throwsA(predicate((e) => '$e'.contains('POS_PRICE'))));
    final p1 = await repo.posPayOrder(r.id, 'cash', received: r.total + 20, expectedTotal: r.total, expectUnpaid: true);
    expect([p1.already, p1.change], [false, 20]);
    final p2 = await repo.posPayOrder(r.id, 'mobile', expectUnpaid: true);
    expect([p2.already, p2.method], [true, 'cash'], reason: 'CR-POS-15：另一台已收好，不改付款方式');
    await expectLater(repo.posCancelOrder(r.id, '客人不要了', expectPaid: false),
        throwsA(predicate((e) => '$e'.contains('剛剛有人收款'))));
    expect(await repo.posCancelOrder(r.id, '退款', expectPaid: true), isFalse);
    expect(await repo.posCancelOrder(r.id, '又按一次', expectPaid: true), isTrue, reason: 'CR-POS-15：已經退過了');
    final day = await repo.businessDate(store);
    final list = await repo.posOrdersOfDay(store, day);
    expect(list.any((o) => o.id == r.id), isTrue);
  });
}
