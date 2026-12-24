// 第 7 批之 3「公版其他的 16 件」的規則（測試報告 2026-12-23）。公版才跑：--dart-define=SELF_SIGNUP=true
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/breakeven_auto.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/month_books.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/repository.dart' show RevenueLine, RevenueLineSet;

final _month = DateTime(2026, 11);
const _lines = RevenueLineSet([
  RevenueLine(id: 'cash', kind: 'pay', name: '現金', bucket: 'cash'),
  RevenueLine(id: 'card', kind: 'pay', name: '信用卡', bucket: 'card'),
  RevenueLine(id: 'uber', kind: 'pay', name: 'Uber Eats', bucket: 'delivery'),
  RevenueLine(id: 'panda', kind: 'pay', name: 'foodpanda', bucket: 'delivery', feeRate: 30),
]);

MonthBooks _books({List<ExpenseItem> items = const [], PayrollEstimate? est, FixedCosts fixed = const FixedCosts(rent: 30000), RevenueLineSet lines = _lines}) => MonthBooks()
  ..month = _month
  ..items = items
  ..payrollEst = est
  ..fixed = fixed
  ..lineSet = lines;
MonthlySummary _sum({double uber = 0, double panda = 0, double deliveryFee = 0}) => MonthlySummary(
    month: _month, revenue: 400000, guests: 0, drinksRevenue: 0, foodRevenue: 400000, card: 200000, deliveryFee: deliveryFee,
    lineAmounts: {'cash': 200000.0 - uber - panda, 'card': 200000, 'uber': uber, 'panda': panda});
ExpenseItem _item(String name, double amount) => ExpenseItem(id: name, name: name, category: 'misc', amount: amount);
PayrollEstimate _est(List<PayrollEstimateRow> rows) => PayrollEstimate(rows);

void main() {
  if (!AppConfig.selfSignup) return;

  group('C-02 自己記的收款手續費，不跟自動算的重複扣', () {
    test('照銀行帳單記「收款手續費」：自動的 2% 不再扣', () {
      expect(_books().cardFee(_sum()), 4000);
      for (final name in ['收款手續費', '刷卡手續費', '信用卡手續費', ' 收款手續費 ']) {
        final b = _books(items: [_item(name, 9000)]);
        expect((b.hasManualCardFee, b.cardFee(_sum()), b.itemsOf('misc')), (true, 0, 9000), reason: name);
      }
      expect(_books(items: [_item('手續費（轉帳）', 30)]).cardFee(_sum()), 4000, reason: '別的手續費不算');
    });
    test('每月固定記的也算；打平自動算也認得', () {
      final b = _books()..recurring = [RecurringExpenseItem(id: 'r', name: '收款手續費', category: 'misc', amount: 5000)];
      expect(b.cardFee(_sum()), 0);
      expect([for (final n in ['收款手續費', '信用卡手續費', '電費']) isManualCardFee(_item(n, 1))], [true, true, false]);
    });
  });

  group('C-10 一個算得到薪水的人都沒有：是還沒填，不是 0 元', () {
    final none = _est(const [PayrollEstimateRow(personId: 'a', name: '小美', basis: 'none')]);
    test('沒建員工、都還沒填薪水：當成沒填，損益和匯出都提醒', () {
      for (final e in [_est(const []), none, _est(const [PayrollEstimateRow(personId: 'b', name: '阿明', basis: 'exempt')])]) {
        final b = _books(est: e);
        expect((b.nobodyPaid, b.payrollBase), (true, null));
        expect(b.warnings, contains('尚未輸入人事'));
      }
      expect(_books(est: none).payrollAutoNote, '小美 還沒填薪水');
      expect(_books(est: _est(const [])).payrollAutoNote, isNull, reason: '沒建員工：上面那句就夠了');
    });
    test('一個人做的店填 0：就是 0 元，不再提醒', () {
      final b = _books(est: _est(const []), fixed: const FixedCosts(rent: 30000, payroll: 0));
      expect((b.nobodyPaid, b.payrollBase), (false, 0));
      expect(b.warnings, isEmpty);
    });
    test('有算得到的人、發布過、有看不到的列：照舊用預估', () {
      final some = _est(const [PayrollEstimateRow(personId: 'a', name: '小美', payType: 'monthly', estimate: 30000), PayrollEstimateRow(personId: 'b', name: '阿明', basis: 'none')]);
      expect((_books(est: some).payrollBase, _books(est: some).nobodyPaid), (30000, false));
      expect(_books(est: some).payrollAutoNote, contains('阿明 沒有薪資資料，算 0 元'));
      expect(_books(est: _est(const [PayrollEstimateRow(personId: 'a', name: '小美', basis: 'none', actual: 28000, published: true)])).payrollBase, 28000);
      expect(_books(est: _est(const [PayrollEstimateRow(personId: 'me', name: '你', hidden: true)])).nobodyPaid, isFalse, reason: '店長看不到自己那一列：不能說沒有人');
    });
  });

  group('C-09 有外送收入、抽成沒扣到要說', () {
    test('沒填 %：寫收了多少；填了、以前的還沒重算：另一句；都扣到了不說', () {
      expect(_books().deliveryNotDeducted(_sum(uber: 31790)), (amount: 31790.0, rateSet: false));
      expect(_books().deliveryNotDeducted(_sum(uber: 31790, panda: 1000, deliveryFee: 300)), (amount: 31790.0, rateSet: false), reason: '只算沒填的那一個');
      expect(_books().deliveryNotDeducted(_sum(panda: 10000)), (amount: 10000.0, rateSet: true));
      expect(_books().deliveryNotDeducted(_sum(panda: 10000, deliveryFee: 3000)), isNull);
      expect(_books().deliveryNotDeducted(_sum()), isNull);
    });
    test('自己記了外送抽成、抽成填 0：不用提醒', () {
      expect(_books(items: [_item('外送抽成', 9500)]).deliveryNotDeducted(_sum(uber: 31790)), isNull);
      final zero = RevenueLineSet([for (final l in _lines.all) l.id == 'uber' ? l.copyWith(feeRate: () => 0) : l]);
      expect(_books(lines: zero).deliveryNotDeducted(_sum(uber: 31790)), isNull);
    });
    test('匯出、年度報表最下面也寫', () {
      final b = _books(fixed: const FixedCosts(rent: 30000, payroll: 0))..summary = _sum(uber: 31790);
      expect(b.warnings, ['外送平台收了 \$31,790，抽成還沒填 %，沒有扣']);
      b.summary = _sum(panda: 10000);
      expect(b.warnings, ['外送平台收了 \$10,000，抽成還沒重算，沒有扣']);
    });
  });
}
