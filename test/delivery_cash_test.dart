// 外送抽成、現金溢短收（ops 0237，老闆 2026-12-10）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pl_statement.dart';
import 'package:yincheng_ops/data/revenue_lines.dart';

void main() {
  const set = RevenueLineSet([
    RevenueLine(id: 'c', kind: 'pay', name: '現金', bucket: 'cash', sortOrder: 10),
    RevenueLine(id: 'k', kind: 'pay', name: '信用卡', bucket: 'card', sortOrder: 20),
    RevenueLine(id: 'u', kind: 'pay', name: 'Uber Eats', bucket: 'delivery', sortOrder: 30, feeRate: 30),
    RevenueLine(id: 'f', kind: 'pay', name: 'foodpanda', bucket: 'delivery', sortOrder: 40, feeRate: 32.5),
    RevenueLine(id: 'd', kind: 'sale', name: '飲品', bucket: 'drink', sortOrder: 10),
  ]);

  test('外送抽成＝每個平台 金額 × 抽成 %，外送照舊算在一般那一格', () {
    final a = {'c': 1000.0, 'k': 2000.0, 'u': 500.0, 'f': 333.0, 'd': 3833.0};
    expect(set.deliveryFee(a), 150 + 108.23);
    final b = set.buckets(a);
    expect(b.cash, 1833);
    expect(b.card, 2000);
    expect(set.hasDelivery, isTrue);
  });

  test('沒填抽成 % 的外送平台不算抽成', () {
    const s2 = RevenueLineSet([RevenueLine(id: 'u', kind: 'pay', name: '外送平台', bucket: 'delivery')]);
    expect(s2.deliveryFee({'u': 500}), 0);
  });

  test('應有現金：叫「現金」的那一個；沒有就用排最前面的一般收款', () {
    expect(set.drawerLine?.id, 'c');
    expect(set.cashExpected({'c': 800, 'u': 200}), 800);
    const s2 = RevenueLineSet([
      RevenueLine(id: 'x', kind: 'pay', name: '匯款', bucket: 'cash', sortOrder: 20),
      RevenueLine(id: 'y', kind: 'pay', name: '櫃檯現金', bucket: 'cash', sortOrder: 10),
    ]);
    expect(s2.drawerLine?.id, 'y');
    const s3 = RevenueLineSet([RevenueLine(id: 'k', kind: 'pay', name: '信用卡', bucket: 'card')]);
    expect(s3.drawerLine, isNull);
  });

  test('溢收／短收＝實點 − 應有；沒填實點是 null', () {
    final e = RevenueEntry.withLines(bizDate: DateTime(2033, 1, 5), lines: {'c': 1000, 'u': 500}, set: set, cashCounted: 980);
    expect(e.cashExpected, 1000);
    expect(e.deliveryFee, 150);
    expect(e.cashDiff, -20);
    expect(e.gapValues()['cash_counted'], 980);
    final kept = e.withGap(reason: '找錯錢', pending: false);
    expect(kept.cashCounted, 980);
    final none = RevenueEntry.withLines(bizDate: DateTime(2033, 1, 6), lines: {'c': 300}, set: set);
    expect(none.cashDiff, isNull);
  });

  test('讀月合計：抽成、溢短收、天數', () {
    final s = summaryFromRows({'revenue': 1000}, null, DateTime(2033, 1),
        lines: {'lines': {'c': 1000}, 'delivery_fee': 190, 'cash_diff': -30, 'cash_days': 3});
    expect(s.deliveryFee, 190);
    expect(s.cashDiff, -30);
    expect(s.cashDays, 3);
    final old = summaryFromRows({'revenue': 1000}, null, DateTime(2033, 1), lines: {'lines': {'c': 1000}});
    expect(old.deliveryFee, 0);
    expect(old.cashDays, 0);
  });

  test('損益表：外送抽成放「外送平台抽成」科目，沒有就自己一列；現金短收自己一列', () {
    final s = summaryFromRows({'revenue': 1000}, null, DateTime(2033, 1));
    AccountStatement st(List<PlAccount> acc) => accountStatementOf(
          accounts: acc,
          storeLabel: '店',
          storeName: '店',
          month: DateTime(2033, 1),
          summary: s,
          multiLineRevenue: false,
          payrollBase: null,
          rentBase: null,
          cardFee: 0,
          deliveryFee: 190,
          cashShort: 30,
          items: const [],
          recurring: const [],
        );
    final none = st(const []);
    expect([for (final r in none.misc) r.name], containsAll(['外送抽成', '現金短收']));
    expect(none.miscTotal, 220);
    final withAcc = st(const [PlAccount(id: 'a1', name: '外送平台抽成', category: 'misc', sortOrder: 10)]);
    expect([for (final r in withAcc.misc) r.name], containsAll(['外送平台抽成', '現金短收']));
  });
}
