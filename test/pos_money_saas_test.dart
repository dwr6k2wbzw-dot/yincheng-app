// 點單第 6 批跟每日營收對得起來（ops 0368）：分開付、只退幾樣、交班點錢、打烊點現金。公版才跑：--dart-define=SELF_SIGNUP=true
// 算法跟資料庫同一套（tests/368_pos_pay_refund_shift.sql），這裡用示範版自己開的早餐店走一遍。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pos.dart';

const _st = 'demo-new';

Future<DemoRepository> _open() async {
  final r = DemoRepository();
  await r.signIn('new@demo', 'demo');
  await r.signupCreateStore('測試早餐', '阿闆', kind: 'other');
  await r.savePosItem(_st, name: '蛋餅', price: 40);
  await r.savePosItem(_st, name: '吐司', price: 35);
  return r;
}

Future<PosDraftLine> _d(DemoRepository r, String name, [int qty = 1]) async {
  final i = (await r.posMenu(_st)).items.firstWhere((x) => x.name == name);
  return PosDraftLine(itemId: i.id, name: name, unitPrice: i.price, qty: qty);
}

/// 今天每日營收各收款方式多少
Future<Map<String, double>> _pays(DemoRepository r) async {
  final set = await r.revenueLines(_st), e = await r.revenueEntryFor(_st, bizToday());
  return {for (final l in set.all) if (l.isPay && (e?.lines?[l.id] ?? 0) != 0) l.name: e!.lines![l.id]!};
}

void main() {
  if (!AppConfig.selfSignup) return;

  test('分開付：現金、行動支付各自記進每日營收；改成一種，營收跟著搬', () async {
    final r = await _open();
    final c = await r.posCheckout(_st, clientKey: 'a', dine: 'out', lines: [await _d(r, '蛋餅', 3)], pay: 'split', pays: const [(method: 'cash', amount: 100), (method: 'mobile', amount: 20)], received: 500);
    expect(await _pays(r), {'現金': 100, '行動支付': 20});
    expect((await r.revenueEntryFor(_st, bizToday()))!.cashExpected, 100, reason: '抽屜裡只多了 100');
    await r.posChangePay(c.id, 'cash', expect: 'split', expectPays: const [(method: 'cash', amount: 100), (method: 'mobile', amount: 20)]);
    expect(await _pays(r), {'現金': 120});
  });

  test('只退一樣：當天的營收少那一樣；行動支付收的改拿現金退，應有現金跟著少', () async {
    final r = await _open();
    final a = await r.posCheckout(_st, clientKey: 'a', dine: 'out', lines: [await _d(r, '蛋餅', 2), await _d(r, '吐司')], pay: 'cash');
    final b = await r.posCheckout(_st, clientKey: 'b', dine: 'out', lines: [await _d(r, '蛋餅'), await _d(r, '吐司')], pay: 'mobile');
    expect(await _pays(r), {'現金': 115, '行動支付': 75});
    Future<PosOrder> of(String id) async => (await r.posOrders(_st, bizToday())).firstWhere((o) => o.id == id);
    String line(PosOrder o, String name) => o.lines.firstWhere((l) => l.name == name).id;
    await r.posRefundOrder(a.id, items: [(id: line(await of(a.id), '蛋餅'), qty: 1)], reason: '做錯了', seenRefunded: 0, requestId: 'r1');
    expect(await _pays(r), {'現金': 75, '行動支付': 75});
    await r.posRefundOrder(b.id, items: [(id: line(await of(b.id), '吐司'), qty: 1)], reason: '賣完了', from: 'cash', seenRefunded: 0, requestId: 'r2');
    final e = (await r.revenueEntryFor(_st, bizToday()))!;
    expect(await _pays(r), {'現金': 75, '行動支付': 75}, reason: '行動支付真的收到 75，不能改成 40');
    expect((e.posRefund, e.posRefundCash, e.cashExpected), (35, 35, 40), reason: '另外記一筆拿現金退的');
    final s = await r.posDaySummary(_st, bizToday());
    expect((s.paid, s.refunded, s.refundCount), (115, 75, 2), reason: '190 收進來，退了 75');
  });

  test('找零金自動扣掉；早班少 50、晚班剛好：晚班寫剛好，整天還是少 50', () async {
      final r = await _open();
      await r.setPosCounter(_st, {'cash_float': 3000});
      await r.posCheckout(_st, clientKey: 'k0', dine: 'out', lines: [await _d(r, '蛋餅', 5)], pay: 'cash');
      final due = (await r.revenueEntryFor(_st, bizToday()))?.cashExpected ?? 0;
      final a = await r.posCashCountAdd(_st, requestId: 'c1', counted: 3000 + due - 50, take: true, note: '早班');
      expect((a.shiftDiff, a.taken), (-50, due - 50));
      expect((await r.posCashCountAdd(_st, requestId: 'c1', counted: 3000 + due - 50, take: true)).shiftDiff, -50, reason: '重送不會多記一次');
      // 晚班：抽屜從 3000 開始，又收 120 現金
      await r.posCheckout(_st, clientKey: 'k5', dine: 'out', lines: [await _d(r, '蛋餅', 3)], pay: 'cash');
      final b = await r.posCashCountAdd(_st, requestId: 'c2', counted: 3120);
      expect(b.shiftDiff, 0);
      final list = await r.posCashCounts(_st, bizToday());
      expect([for (final c in list) PosCashCount.diffText(c.shiftDiff)], ['少 \$50', '剛好']);
      expect(list.last.diff, -50);
      expect(posTakenSum(list), due - 50);
      // 打烊點現金：填抽屜裡全部的，存的是扣掉找零金、加回收走的
      final s = (await r.posDrawerSetup(_st, bizToday()))!;
      expect((s.cashFloat, s.taken), (3000, due - 50));
      expect(posNetCounted(3120, s), due - 50 + 120);
      expect(posDrawerOf(posNetCounted(3120, s), s), 3120, reason: '打開修改時還原成抽屜裡的數字');
      await r.posCashCountVoid(list.last.id);
      expect((await r.posCashCounts(_st, bizToday())).length, 1);
    });


  test('打烊點現金存進每日營收：短收照算，找零金一起記', () async {
    final r = await _open();
    await r.setPosCounter(_st, {'cash_float': 1000});
    await r.posCheckout(_st, clientKey: 'k', dine: 'out', lines: [await _d(r, '蛋餅', 5)], pay: 'cash');
    final s = (await r.posDrawerSetup(_st, bizToday()))!, e = (await r.revenueEntryFor(_st, bizToday()))!;
    final set = await r.revenueLines(_st);
    // 抽屜裡一共 1,190：扣掉找零金 1,000 是 190，應有 200，少 10
    await r.saveRevenueEntry(_st, RevenueEntry.withLines(id: e.id, bizDate: e.bizDate, lines: e.lines!, set: set, cashCounted: posNetCounted(1190, s), cashFloat: s.cashFloat, updatedAt: e.updatedAt));
    final n = (await r.revenueEntryFor(_st, bizToday()))!;
    expect((n.cashCounted, n.cashDiff), (190, -10));
    // 之後改了找零金：那天的照當時用的，打開還是 1,190
    await r.setPosCounter(_st, {'cash_float': 2000});
    expect(posDrawerOf(n.cashCounted!, (await r.posDrawerSetup(_st, bizToday()))!), 1190);
  });
}
