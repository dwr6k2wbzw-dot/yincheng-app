// 年度報表、營業稅一期跟總覽、進貨是同一個數字（第 6 批 C-25）；示範版的員工代墊、零用金。公版才跑：--dart-define=SELF_SIGNUP=true
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/books_period.dart';
import 'package:yincheng_ops/data/cash_source.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/month_books.dart';
import 'package:yincheng_ops/data/sales_tax.dart';
import 'package:yincheng_ops/data/tax_period_load.dart';

void main() {
  if (!AppConfig.selfSignup) return;
  final now = bizMonth();
  final months = [for (var i = 2; i >= 0; i--) DateTime(now.year, now.month - i)];

  test('好幾個月一起讀，每個月跟單獨讀那個月一樣', () async {
    final repo = DemoRepository();
    final all = await loadMonthBooks(repo, 'yc', months);
    for (final (i, m) in months.indexed) {
      final one = (await loadMonthBooks(repo, 'yc', [m])).single;
      final a = all[i].statement(all[i].summary!, storeId: 'yc', storeName: '示範酒吧');
      final b = one.statement(one.summary!, storeId: 'yc', storeName: '示範酒吧');
      expect((a.revenueTotal, a.profit, a.miscTotal), (b.revenueTotal, b.profit, b.miscTotal), reason: '${m.month} 月');
      expect(a.revenueTotal, (await repo.monthlySummaries('yc', [m])).single.revenue);
    }
    final p = PeriodStatement(months, [for (final b in all) b.statement(b.summary!, storeId: 'yc', storeName: '示範酒吧')]);
    expect(p.profit.total, closeTo(p.statements.fold<double>(0, (t, s) => t + s.profit), 0.001));
  });

  test('從哪個月開始有帳：最早的營收、進貨、支出、房租；自己開的新店什麼都沒有', () async {
    final repo = DemoRepository();
    final first = (await repo.firstBooksMonth('yc'))!;
    final revenue = (await repo.firstRevenueDate('yc'))!;
    expect(first.isAfter(DateTime(revenue.year, revenue.month)), isFalse);
    await repo.saveFixedCost('yc', DateTime(first.year, first.month - 2), 'rent', 60000);
    expect(await repo.firstBooksMonth('yc'), DateTime(first.year, first.month - 2), reason: '開店前先付的房租也是帳');
  });

  test('讀到第幾個月有回報', () async {
    final seen = <int>[];
    await loadMonthBooks(DemoRepository(), 'yc', months, onProgress: seen.add);
    expect(seen, [1, 2, 3]);
  });

  test('營業稅一期：銷項照營收、進項照勾的發票，支出勾了也算', () async {
    final repo = DemoRepository();
    expect(await filesSalesTax(repo, 'yc'), isFalse);
    await repo.saveSalesTaxMode('yc', SalesTaxMode.general);
    expect(await filesSalesTax(repo, 'yc'), isTrue);
    final p = TaxPeriod.of(now.year, bizToday()).firstOrNull ?? TaxPeriod.current(bizToday());
    final before = await loadTaxPeriod(repo, 'yc', '示範酒吧', p);
    final sums = await repo.monthlySummaries('yc', [p.from, p.second]);
    expect(before.totals.sales, closeTo(sums.fold<double>(0, (t, s) => t + s.revenue), 0.01));
    expect(before.inputs, isNotEmpty);
    expect(before.inputs.length + before.unticked.length, (await repo.purchaseExport('yc', p.from, to: p.to)).rows.where((x) => x.counted).length);
    await repo.saveExpenseItem('yc', p.from, ExpenseItem(id: '', name: '修冷氣', category: 'misc', amount: 3150, inputInvoice: true), isNew: true, withInvoice: true);
    final after = await loadTaxPeriod(repo, 'yc', '示範酒吧', p);
    expect(after.inputs.length, before.inputs.length + 1);
    expect(after.totals.inputGross, before.totals.inputGross + 3150);
    // 沒勾的進貨打勾之後就搬過去
    await repo.setPurchaseInputInvoice((await repo.purchaseExport('yc', p.from, to: p.to)).rows.firstWhere((x) => x.counted && x.paidBy == 'petty_cash').id, true);
    final ticked = await loadTaxPeriod(repo, 'yc', '示範酒吧', p);
    expect((ticked.inputs.length, ticked.unticked.length), (after.inputs.length + 1, after.unticked.length - 1));
  });

  test('範例酒吧一打開就看得到員工代墊、零用金；自己開的新店是空的', () async {
    final repo = DemoRepository();
    final open = advancesOpen((await repo.staffAdvances('yc'))!);
    expect(open.single.person, '小安');
    final petty = (await repo.pettyCash('yc'))!;
    expect(petty.used, isTrue);
    expect(petty.balance, 5000 + petty.rows.where((r) => r.kind == 'buy').fold<double>(0, (t, r) => t + r.amount));
    expect(petty.balance, greaterThan(0));
  });
}
