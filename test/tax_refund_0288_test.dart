// ops 0288（收費前 第 2 批）：一般營業人扣進項、費率／課稅方式照月份、退款／折讓。數字都是測試用的假資料
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pl_statement.dart';
import 'package:yincheng_ops/data/sales_tax.dart';

void main() {
  group('營業稅：銷項 − 進項', () {
    test('一般營業人：含稅營收 105,000、進項 2,000 → 應納 3,000', () {
      final t = SalesTaxOfMonth.of(SalesTaxMode.general, 105000, inputTax: 2000);
      expect((t.output, t.input, t.due), (5000.0, 2000.0, 3000.0));
      expect(t.inputExceeds, isFalse);
    });
    test('進項比銷項多：應納 0，不留抵', () {
      final t = SalesTaxOfMonth.of(SalesTaxMode.general, 21000, inputTax: 1500);
      expect((t.output, t.input, t.due), (1000.0, 1500.0, 0.0));
      expect(t.inputExceeds, isTrue);
    });
    test('小規模、免稅、沒設定：不扣進項', () {
      expect(SalesTaxOfMonth.of(SalesTaxMode.small, 101000, inputTax: 500).due, 1000);
      expect(SalesTaxOfMonth.of(SalesTaxMode.small, 101000, inputTax: 500).input, 0);
      expect(SalesTaxOfMonth.of(SalesTaxMode.exempt, 101000, inputTax: 500).due, 0);
      expect(SalesTaxOfMonth.of(null, 101000, inputTax: 500).due, 0);
    });
    test('只有退貨（進項是負的）：不會讓應納變多', () {
      expect(SalesTaxOfMonth.of(SalesTaxMode.general, 105000, inputTax: -300).due, 5000);
    });
  });

  group('退款／折讓', () {
    test('月合計：營收扣掉退款', () {
      final s = summaryFromRows({'revenue': 50000, 'cash': 50000}, null, DateTime(2026, 11), lines: {'refund': 1200});
      expect(s.revenue, 48800);
      expect(s.refund, 1200);
      // 兩家店（沒有 lines）照舊
      expect(summaryFromRows({'revenue': 50000}, null, DateTime(2026, 11)).revenue, 50000);
    });
    test('每日：手記退款＋點單跨日退款都從那天扣', () {
      final d = dailyFromRow({'biz_date': '2026-11-03', 'revenue': 3000, 'guests': 5, 'refund': 200, 'pos_refund': 60});
      expect(d.revenue, 2740);
      final e = RevenueEntry(bizDate: d.date, cash: 2000, creditCard: 1000, refund: 200, posRefund: 60);
      expect(e.received, 3000);
      expect(e.netReceived, d.revenue);
    });
    test('讀資料列：兩種退款分開、合計', () {
      final e = RevenueEntry.fromRow({
        'id': 'r1',
        'biz_date': '2026-11-03',
        'cash': 0,
        'credit_card': 0,
        'guests': 0,
        'refund': 300,
        'pos_refund': 60,
      });
      expect((e.refund, e.posRefund, e.refundTotal), (300.0, 60.0, 360.0));
      expect(e.netReceived, -360, reason: '只有退款的日子也要扣');
      // App 只送手記的，點單那一格不送（資料庫也擋）
      expect(e.gapValues().containsKey('pos_refund'), isFalse);
      expect(e.gapValues()['refund'], 300);
    });
    test('讀資料列：跨日從收銀機退的現金', () {
      final e = RevenueEntry.fromRow({'id': 'r1', 'biz_date': '2026-11-03', 'pos_refund': 60, 'pos_refund_cash': 60});
      expect(e.posRefundCash, 60);
    });
    // ops 0295（Codex P2）：手記退款從收銀機退現金，應有現金也扣，實點對得上就不算短收
    test('手記退款從收銀機退現金：應有現金跟著扣、不會再被算成短收', () {
      const set = RevenueLineSet([
        RevenueLine(id: 'cash', kind: 'pay', name: '現金', bucket: 'cash', sortOrder: 1),
        RevenueLine(id: 'drink', kind: 'sale', name: '酒水', bucket: 'drink', sortOrder: 2),
      ]);
      final notCash = RevenueEntry.withLines(
          bizDate: DateTime(2026, 11, 3), lines: {'cash': 1000, 'drink': 1000}, set: set, cashCounted: 800, refund: 200);
      expect(notCash.cashExpected, 1000);
      expect(notCash.cashDiff, -200);
      final fromDrawer = RevenueEntry.withLines(
          bizDate: DateTime(2026, 11, 3),
          lines: {'cash': 1000, 'drink': 1000},
          set: set,
          cashCounted: 800,
          refund: 200,
          posRefundCash: 50,
          refundCash: 200);
      expect(fromDrawer.cashExpected, 750);
      expect(fromDrawer.refundCash, 200);
      expect(fromDrawer.gapValues()['refund_cash'], 200);
    });
    test('讀資料列：手記退現金；送出時不會比退款多', () {
      final e = RevenueEntry.fromRow({'id': 'r1', 'biz_date': '2026-11-03', 'refund': 120, 'refund_cash': 120});
      expect(e.refundCash, 120);
      expect(RevenueEntry(bizDate: DateTime(2026, 11, 3), refund: 50, refundCash: 120).gapValues()['refund_cash'], 50);
      expect(RevenueEntry.fromRow({'id': 'r2', 'biz_date': '2026-11-03'}).refundCash, 0);
    });
    test('損益表的營收明細多一行負的退款，合計對得起來', () {
      final s = summaryFromRows({'revenue': 10000, 'drinks_revenue': 6000, 'food_revenue': 4000}, null, DateTime(2026, 11),
          lines: {'refund': 500});
      final lines = revenueLines(s, multiLine: false);
      expect(lines.last.label, '退款／折讓');
      expect(lines.last.amount, -500);
      expect(lines.fold(0.0, (t, l) => t + l.amount), s.revenue);
      expect(lines.any((l) => l.label == '其他收入'), isFalse);
    });
  });

  group('示範版：費率、課稅方式從哪個月起', () {
    test('從 9 月起改費率：8 月照舊、9 月以後用新的；選全部月份就全部一樣', () async {
      final repo = DemoRepository();
      const id = 'demo-0288';
      await repo.saveCardFeeRate(id, 0.02);
      await repo.setCardFeeRateFrom(id, 0.025, DateTime(2026, 9, 15));
      var m = (await repo.plMonthSettings(id, [DateTime(2026, 8), DateTime(2026, 9), DateTime(2026, 12)]))!;
      expect(m[DateTime(2026, 8)]!.cardFeeRate, 0.02);
      expect(m[DateTime(2026, 9)]!.cardFeeRate, 0.025);
      expect(m[DateTime(2026, 12)]!.cardFeeRate, 0.025);
      // 再改成從 7 月起：9 月那次被蓋掉
      await repo.setCardFeeRateFrom(id, 0.018, DateTime(2026, 7));
      m = (await repo.plMonthSettings(id, [DateTime(2026, 6), DateTime(2026, 9)]))!;
      expect(m[DateTime(2026, 6)]!.cardFeeRate, 0.02);
      expect(m[DateTime(2026, 9)]!.cardFeeRate, 0.018);
      await repo.setCardFeeRateFrom(id, 0.03, null);
      m = (await repo.plMonthSettings(id, [DateTime(2026, 1), DateTime(2026, 9)]))!;
      expect(m.values.map((x) => x.cardFeeRate).toSet(), {0.03});
    });
    test('課稅方式從 10 月起改一般：9 月照舊（小規模）', () async {
      final repo = DemoRepository();
      const id = 'demo-0288b';
      await repo.saveSalesTaxMode(id, SalesTaxMode.small);
      await repo.setSalesTaxModeFrom(id, SalesTaxMode.general, DateTime(2026, 10));
      final m = (await repo.plMonthSettings(id, [DateTime(2026, 9), DateTime(2026, 10)]))!;
      expect(m[DateTime(2026, 9)]!.taxMode, SalesTaxMode.small);
      expect(m[DateTime(2026, 10)]!.taxMode, SalesTaxMode.general);
      expect(await repo.salesTaxMode(id), SalesTaxMode.general);
    });
    test('進項發票勾了讀得到、取消就沒有', () async {
      final repo = DemoRepository();
      expect(await repo.purchaseInputInvoice('p-x'), isFalse);
      await repo.setPurchaseInputInvoice('p-x', true);
      expect(await repo.purchaseInputInvoice('p-x'), isTrue);
      await repo.setPurchaseInputInvoice('p-x', false);
      expect(await repo.purchaseInputInvoice('p-x'), isFalse);
    });
  });
}
