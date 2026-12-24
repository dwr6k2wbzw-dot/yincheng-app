/// 讀一期營業稅的資料（第 6 批 C-25）。少讀一塊就會算錯，所以讀不到整個丟錯。
library;

import 'books_period.dart';
import 'models.dart';
import 'purchase_export.dart';
import 'repository.dart';
import 'sales_tax.dart';

/// 選了一般營業人的店才有「營業稅一期資料」（小規模是國稅局寄單子來，免稅不用報）
Future<bool> filesSalesTax(Repository repo, String storeId) async => await repo.salesTaxMode(storeId) == SalesTaxMode.general;

Future<TaxPeriodData> loadTaxPeriod(Repository repo, String storeId, String storeName, TaxPeriod p) async {
  final r = await Future.wait<dynamic>([
    repo.dailyRevenueBetween(storeId, p.from, p.to, withEvents: true),
    repo.purchaseExport(storeId, p.from, to: p.to),
    repo.expenseItems(storeId, p.from),
    repo.expenseItems(storeId, p.second),
    repo.recurringExpenseItems(storeId),
    repo.plMonthSettings(storeId, [p.from, p.second]),
    repo.costCategories(),
  ]);
  final settings = r[5] as Map<DateTime, PlMonthSettings>?;
  // 讀不到每個月的課稅方式：不能當成兩個月都是一般營業人，會把不用報的那個月也算進去（Codex P2）
  if (settings == null) throw Exception('message: 讀不到這兩個月的課稅方式，請再試一次,');
  // 中途才改成一般營業人的：只算那幾個月
  final months = {
    for (final m in [p.from, p.second])
      if (settings[m]?.taxMode == SalesTaxMode.general) m,
  };
  bool counts(DateTime d) => months.contains(DateTime(d.year, d.month));
  final names = {for (final c in categoriesOfStore(r[6] as List<CostCategory>, storeId, storeName)) c.code: c.name};
  String category(String code) => names[code] ?? code;
  final days = [for (final d in r[0] as List<DailyRevenue>) if (counts(d.date)) d];
  final x = r[1] as PurchaseExport, purchases = [for (final q in x.rows) if (counts(q.purchaseDate)) q];
  final inputs = taxInputsOf(p,
      purchases: purchases,
      invoices: x.invoices,
      expenses: {for (final (i, m) in [p.from, p.second].indexed) if (counts(m)) m: r[2 + i] as List<ExpenseItem>},
      recurring: r[4] as List<RecurringExpenseItem>,
      categoryName: category).where((i) => counts(i.date)).toList();
  return TaxPeriodData(
    period: p,
    totals: TaxTotals.of(days.fold(0.0, (t, d) => t + d.revenue), inputs),
    inputs: inputs,
    unticked: taxPurchases(p, purchases, category, (q) => !x.invoices.contains(q.id)),
    days: days,
  );
}
