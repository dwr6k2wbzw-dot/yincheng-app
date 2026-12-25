// 第四份報告（2026-12-07）老闆選好的四件：
// - Q03 人事成本率用人事成本（實際入帳＋代扣，同資料庫 0208）
// - Q11 客單只算有填來客的日子（同資料庫 0208）
// 公版那一份：加 --dart-define=SELF_SIGNUP=true 再跑一次。
import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/month_compare.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/services/revenue_xlsx.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Q03 人事成本', () {
    test('月薪：實際入帳＋代扣的勞保、健保、眷屬、所得稅；扣項不加回', () {
      const row = PayrollRow(
          personId: 'p',
          name: 'a',
          payType: 'monthly',
          baseAmount: 36000,
          deduction: 500,
          extras: PayExtras(
              laborIns: 908,
              healthIns: 563,
              dependentsIns: 563,
              incomeTax: 100),
          gross: 33366);
      expect(row.laborCost, 35500);
    });
    test('時薪的舊合併勞健保欄也加回；日薪沒扣 insurance 就不加', () {
      const hourly = PayrollRow(
          personId: 'p',
          name: 'a',
          payType: 'hourly',
          baseAmount: 200,
          insurance: 277,
          gross: 15723);
      expect(hourly.laborCost, 16000);
      const daily = PayrollRow(
          personId: 'p',
          name: 'a',
          payType: 'daily',
          baseAmount: 1800,
          insurance: 277,
          gross: 18000);
      expect(daily.laborCost, 18000);
      const none = PayrollRow(personId: 'p', name: 'a', payType: 'monthly');
      expect(none.laborCost, isNull);
    });
    test('示範版：薪資頁的成本率、總覽的人事都用人事成本', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final now = zgNow();
      final m = DateTime(now.year, now.month - 1);
      await repo.preparePayroll('yc', m);
      final rows = await repo.payrollMonth('yc', m);
      final rep = await repo.payrollReport('yc', m);
      final cost = rows.fold<double>(0, (a, r) => a + (r.laborCost ?? 0));
      final net = rows.fold<double>(0, (a, r) => a + (r.gross ?? 0));
      expect(cost, greaterThan(net), reason: '範例有代扣勞健保');
      if (rep.costTotal != null) {
        expect(rep.costTotal, cost);
        expect(rep.total, net, reason: '薪資總計照舊是實際入帳');
        expect(rep.costRate, (cost / rep.revenue! * 10000).round() / 10000);
      }
    });
  });

  group('Q11 客單只算有填來客的日子', () {
    final rows = [
      RevenueEntry(
          id: '1',
          bizDate: DateTime(2033, 8, 1),
          cash: 1000,
          guests: 0,
          drinks: 1000),
      RevenueEntry(
          id: '2',
          bizDate: DateTime(2033, 8, 2),
          cash: 1200,
          guests: 3,
          drinks: 1200),
    ];
    test('匯出的月份彙總：1,200÷3＝400（原本 733）', () {
      final m = revenueByMonth(rows).single;
      expect(m.received, 2200);
      expect(m.ticketReceived, 1200);
      expect(m.ticketBar, 1200);
    });
    test('上個月、近 3 個月：用那個月的客單算分子', () {
      final s = MonthlySummary(
          month: DateTime(2033, 8),
          revenue: 2200,
          guests: 3,
          avgTicket: 400,
          drinksRevenue: 2200,
          foodRevenue: 0);
      expect(monthFigure(s, multi: false).avgTicket, 400);
      final old = MonthlySummary(
          month: DateTime(2033, 8),
          revenue: 2200,
          guests: 3,
          drinksRevenue: 2200,
          foodRevenue: 0);
      expect(monthFigure(old, multi: false).base, 2200,
          reason: '資料庫還沒算出客單：照舊用營業額');
    });
    test('示範版：自己記的兩天，總覽客單 400', () async {
      final repo = DemoRepository();
      await repo.signIn('new@demo', 'x');
      final store = await repo.signupCreateStore('測試的店', '測試', kind: 'bar');
      final set = await repo.revenueLines(store);
      for (final e in rows) {
        if (set.inUse) {
          final cash = set.pay.first.id, sale = set.sale.first.id;
          await repo.saveRevenueEntry(
              store,
              RevenueEntry.withLines(
                  bizDate: e.bizDate,
                  lines: {cash: e.cash, sale: e.cash},
                  set: set,
                  guests: e.guests));
        } else {
          await repo.saveRevenueEntry(
              store,
              RevenueEntry(
                  bizDate: e.bizDate,
                  cash: e.cash,
                  guests: e.guests,
                  drinks: e.drinks));
        }
      }
      final s = await repo.monthlySummary(store, DateTime(2033, 8));
      expect(s.revenue, 2200);
      expect(s.avgTicket, 400);
    });
  });
}
