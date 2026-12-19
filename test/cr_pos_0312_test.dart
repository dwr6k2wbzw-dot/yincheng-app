// 0312 櫃檯離線復原、跨日及多人操作
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/widgets/pos_format.dart';

class _PriorDayRepository extends DemoRepository {
  @override
  Future<DateTime> businessDate(String storeId) async => DateTime(2001, 1, 1);
}

PosOrder order({String day = '2030-01-01', String status = 'open', String pay = 'paid'}) {
  return PosOrder.fromRow({
    'id': day,
    'number': 1,
    'total': 80,
    'status': status,
    'pay_status': pay,
    'biz_date': day,
    'created_at': '${day}T08:00:00',
    if (pay != 'unpaid') ...{
      'paid_biz_date': '2030-01-02',
      'paid_at': '2030-01-02T08:15:00',
      'pay_method': 'cash',
    },
  });
}

void main() {
  test('POS-03 復原稍後收、行動支付及現金實收，舊資料不預設收現', () {
    expect(pendingPosPayment({'sent': true, 'pay': 'later'})!.method, 'later');
    expect(pendingPosPayment({'sent': true})!.method, 'later');
    expect(pendingPosPayment({'sent': true, 'pay': 'mobile', 'received': 150}),
        (method: 'mobile', given: null));
    expect(pendingPosPayment({'sent': true, 'pay': 'cash', 'received': 200}),
        (method: 'cash', given: 200));
    expect(pendingPosPayment({'sent': false, 'pay': 'later'}), isNull);
  });

  test('POS-04 逾時又查無，保留原代號及原價。只有一般草稿隨菜單重算', () {
    const line = PosDraftLine(itemId: 'a', name: '蛋餅', unitPrice: 60);
    final saved = {
      'key': 'k',
      'lines': [line.toSaved()],
      'sent': true,
      'pay': 'later',
    };
    const menu = PosMenu(items: [PosItem(id: 'a', name: '蛋餅', price: 80)]);
    for (final current in [menu, const PosMenu()]) {
      final pending = restorePosCart(saved, current);
      expect(pending.key, 'k');
      expect(pending.changed, isFalse);
      expect(draftTotal(pending.lines), 60);
      expect(pending.pending!.method, 'later');
    }
    final draft = restorePosCart({...saved, 'sent': false}, menu);
    expect(draft.changed, isTrue);
    expect(draft.key, isNull);
    expect(draftTotal(draft.lines), 80);
    expect(posCheckoutRejected(TimeoutException('查不到回應')), isFalse);
    expect(posCheckoutRejected('POS_OFF：點單已關閉', retry: true), isFalse);
    expect(posCheckoutRejected('POS_CASH_LINE：請啟用現金'), isTrue);
    expect(posCheckoutRejected('POS_SOLD_OUT：已賣完'), isTrue);
  });

  test('POS-03／04／15 同代號重送與追加單收款競爭都不會覆寫付款', () async {
    final repo = DemoRepository();
    final id = await repo.savePosItem('s', name: '測試蛋餅', price: 60);
    final lines = [PosDraftLine(itemId: id, name: '測試蛋餅', unitPrice: 60)];
    final parent = await repo.posCheckout('s', clientKey: 'k', dine: 'out', lines: lines, expectedTotal: 60);
    final again = await repo.posCheckout('s', clientKey: 'k', dine: 'out', lines: lines, pay: 'cash', expectedTotal: 80);
    expect(again.id, parent.id);
    expect(again.again, isTrue);
    expect(again.paid, isFalse);
    final child = await repo.posCreateOrder('s',
        clientKey: 'k2', source: 'counter', dine: 'out', lines: lines, parentId: parent.id);
    await repo.posPayOrder(child.id, 'cash', expectedTotal: 60, expectUnpaid: true);
    for (final method in ['cash', 'mobile']) {
      final second = await repo.posPayOrder(child.id, method, expectedTotal: 60, expectUnpaid: true);
      expect(second.already, isTrue);
      expect(second.method, 'cash');
    }
    expect((await repo.posOrderByClientKey('s', 'k2'))!.payMethod, 'cash');
  });

  test('POS-17 今日零張新單仍可顯示跨日收款，沒有營收權限時隱藏', () {
    final today = DateTime(2030, 1, 2);
    final orders = [order()];
    final count = boardOrders(orders, PosBoardTab.today, today).length;
    final amount = todayPaidTotal(orders, today);
    expect(count, 0);
    expect(amount, 80);
    expect(posTodaySummary(count, amount, money: true), r'0 張單・已收 $80');
    expect(posTodaySummary(count, amount, money: false), '今天還沒有點單');
    expect(posTodaySummary(0, 0, money: true), '今天還沒有點單');
    expect(posTodaySummary(1, 80, money: false), '1 張單');
  });

  test('POS-17 示範版跨日付清且出餐的單仍在收款日清單中', () async {
    final repo = _PriorDayRepository();
    final id = await repo.savePosItem('s', name: '測試餐點', price: 80);
    final c = await repo.posCheckout('s', clientKey: 'cross', dine: 'out',
        lines: [PosDraftLine(itemId: id, name: '測試餐點', unitPrice: 80)]);
    await repo.posPayOrder(c.id, 'cash', expectUnpaid: true);
    await repo.posMakeOrder(c.id, 'served');
    final paid = (await repo.posOrderByClientKey('s', 'cross'))!;
    expect(paid.isOpen, isFalse);
    expect(paid.paidAt, isNotNull);
    final list = await repo.posOrders('s', paid.paidBizDate!);
    expect(list.any((o) => o.id == c.id), isTrue);
    expect((await repo.posDaySummary('s', paid.bizDate)).paid, 0);
    expect((await repo.posDaySummary('s', paid.paidBizDate!)).paid, todayPaidTotal(list, paid.paidBizDate!));
  });

  test('NEW-04 必選群組交叉刪除，過期快照、失效選項和少於必選數都拒絕', () async {
    final repo = DemoRepository();
    final id = await repo.savePosGroup('s', name: '冰量測試', min: 1, max: 1, options: const [
      PosOption(id: 'new-1', groupId: '', name: '正常冰'),
      PosOption(id: 'new-2', groupId: '', name: '去冰'),
    ]);
    final group = (await repo.posMenu('s')).group(id)!;
    final normal = group.options.first;
    final none = group.options.last;
    Future<String> save(List<PosOption> options, PosOption removed, {PosOptionGroup? expected}) =>
        repo.savePosGroup('s', id: id, name: group.name, min: 1, max: 1,
            options: options, removedIds: [removed.id], expectedGroup: expected);
    await save([none], normal, expected: group);
    await expectLater(save([normal], none, expected: group), throwsA(isA<StaleWrite>()));
    await expectLater(save([normal], none), throwsA(isA<StaleWrite>()));
    await expectLater(save([], none), throwsA(isA<Exception>()));
    expect((await repo.posMenu('s')).group(id)!.options.single.id, none.id);
  });

  test('NEW-13 同號同金額也能用建單日期與收款時間分辨', () {
    final yesterday = posRefundIdentity(order());
    final today = posRefundIdentity(order(day: '2030-01-02'));
    expect(yesterday, isNot(today));
    expect(yesterday, contains('1 月 1 日 08:00'));
    expect(yesterday, contains('1 月 2 日 08:15'));
    expect(today, contains('1 月 2 日 08:00'));
    expect(posRefundIdentity(order(pay: 'unpaid')), isNot(contains('收款')));
  });

  test('NEW-18 只有真的還要收的單導向待收款', () {
    final cancelled = order(status: 'cancelled', pay: 'unpaid').recoveredText;
    final refunded = order(status: 'cancelled', pay: 'refunded').recoveredText;
    expect(cancelled, contains('已取消'));
    expect(refunded, contains('已退款'));
    for (final text in [cancelled, refunded, order().recoveredText]) {
      expect(text, isNot(contains('待收款')));
    }
    expect(order(pay: 'unpaid').recoveredText, contains('待收款'));
  });
}
