// 年度報表、營業稅一期、匯出多的三種（第 6 批 C-14、C-25、C-33）
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/books_period.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/month_books.dart';
import 'package:yincheng_ops/data/pl_statement.dart';
import 'package:yincheng_ops/services/period_xlsx.dart';

String? cell(Sheet sh, int c, int r) => switch (sh.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r)).value) {
      null => null,
      TextCellValue(:final value) => value.text,
      IntCellValue(:final value) => '$value',
      DoubleCellValue(:final value) => '$value',
      final v => '$v',
    };

/// 找第一欄是 [label] 的那一列
int rowOf(Sheet sh, String label) => [for (var r = 0; r < sh.maxRows; r++) if (cell(sh, 0, r) == label) r].first;

AccountStatement st(int month,
        {double drinks = 0, double food = 0, double buy = 0, Map<String, double> misc = const {}, double? rent, double? pay, double tax = 0, List<String> warn = const []}) =>
    AccountStatement(
      title: '',
      sheetName: '',
      fileName: '',
      revenue: [PlDetail('調酒收入', drinks), PlDetail('餐食收入', food)],
      revenueTotal: drinks + food,
      purchase: [PlDetail('酒水', buy)],
      purchaseTotal: buy,
      misc: [for (final e in misc.entries) PlAccountRow(e.key, e.value, '', const [])],
      miscTotal: misc.values.fold(0, (a, b) => a + b),
      rent: [if (rent != null) PlDetail('房租', rent)],
      rentTotal: rent ?? 0,
      payroll: [if (pay != null) PlDetail('薪資', pay)],
      payrollTotal: pay ?? 0,
      salesTax: tax == 0 ? const [] : [PlDetail('應納營業稅', tax)],
      salesTaxDue: tax,
      warnings: warn,
    );

void main() {
  group('選哪幾個月', () {
    test('全年只到這個月，還沒到的不列；去年是整年', () {
      expect([for (final m in BooksSpan.year.monthsOf(2026, DateTime(2026, 11, 20))) m.month], [for (var i = 1; i <= 11; i++) i]);
      expect(BooksSpan.year.monthsOf(2025, DateTime(2026, 11, 20)).length, 12);
      expect(BooksSpan.year.monthsOf(2027, DateTime(2026, 11, 20)), isEmpty);
    });
    test('一季、半年', () {
      List<int> of(String key) => [for (final m in BooksSpan.all.firstWhere((s) => s.key == key).monthsOf(2025, DateTime(2026, 11, 20))) m.month];
      expect(of('q3'), [7, 8, 9]);
      expect(of('h2'), [7, 8, 9, 10, 11, 12]);
    });
  });

  group('好幾個月並排', () {
    final p = PeriodStatement([DateTime(2026, 10), DateTime(2026, 11)], [
      st(10, drinks: 1000, food: 200, buy: 300, misc: {'水電': 50, '現金短收': 10}, rent: 100, pay: 400),
      st(11, drinks: 2000, buy: 500, misc: {'網路': 30, '現金溢收': -5, '水電': 60}, pay: 700, warn: ['尚未輸入租金']),
    ]);
    test('同名的放同一列、沒有的月份是 0；合計對得上每個月自己那一張', () {
      expect([for (final r in p.revenue) '${r.label} ${r.amounts} ${r.total}'], ['調酒收入 [1000.0, 2000.0] 3000.0', '餐食收入 [200.0, 0.0] 200.0']);
      expect(p.revenueTotal.amounts, [1200, 2000]);
      expect(p.profit.amounts, [1200 - 300 - 60 - 100 - 400, 2000 - 500 - 85 - 0 - 700]);
      expect(p.profit.total, 340 + 715);
    });
    test('現金短收、溢收放同一列（負的是溢收），每一列加起來等於合計', () {
      final cash = p.misc.singleWhere((r) => r.label.startsWith('現金'));
      expect(cash.amounts, [10, -5]);
      for (final (rows, total) in [(p.revenue, p.revenueTotal), (p.purchase, p.purchaseTotal), (p.misc, p.miscTotal), (p.rent, p.rentTotal), (p.payroll, p.payrollTotal)]) {
        for (var i = 0; i < 2; i++) {
          expect(rows.fold<double>(0, (t, r) => t + r.amounts[i]), total.amounts[i]);
        }
      }
    });
    test('哪個月還缺資料寫得出來', () => expect(p.warnings, ['11 月：尚未輸入租金']));
    test('還沒開店的月份拿掉（沿用的房租、每月固定不算有帳），中間空的留著', () {
      MonthBooks book(int m, {double revenue = 0, double? rent, bool carried = false, List<ExpenseItem> items = const []}) => MonthBooks()
        ..month = DateTime(2026, m)
        ..summary = summaryFromRows({'revenue': revenue}, null, DateTime(2026, m))
        ..recurring = [RecurringExpenseItem(id: 'r', name: '網路費', category: 'misc', amount: 1299)]
        ..items = items
        ..fixed = FixedCosts(rent: rent)
        ..rentCarriedFrom = carried ? DateTime(2025, 12) : null;
      List<int> months(List<MonthBooks> b) => [for (final x in fromFirstMonth(b)) x.month.month];
      expect(months([book(1), book(2, rent: 60000, carried: true), book(3, revenue: 5), book(4), book(5, revenue: 6)]), [3, 4, 5]);
      expect(months([book(1), book(2, rent: 60000), book(3, revenue: 5)]), [2, 3], reason: '開店前先付的房租也是帳');
      expect(months([book(1, items: [ExpenseItem(id: 'e', name: '裝潢', category: 'misc', amount: 1)]), book(2)]), [1, 2]);
      expect(months([book(1), book(2)]), isEmpty);
    });
    test('Excel：一個月一欄、最後合計和占營收；缺資料的寫在最下面', () {
      final sh = Excel.decodeBytes(buildPeriodXlsx(p, title: '示範店　2026 年 損益表'))['損益表'];
      expect([for (var c = 0; c < 5; c++) cell(sh, c, 1)], ['摘要', '10 月', '11 月', '合計', '占營收']);
      final r = rowOf(sh, '淨利');
      expect([for (var c = 1; c < 4; c++) cell(sh, c, r)], ['340', '715', '1055']);
      expect(double.parse(cell(sh, 4, r)!), closeTo(1055 / 3200, 1e-9));
      expect([for (var c = 1; c < 4; c++) cell(sh, c, rowOf(sh, '水電'))], ['50', '60', '110']);
      expect(cell(sh, 0, rowOf(sh, '11 月：尚未輸入租金')), isNotNull);
      expect(periodXlsxName('示範店', 2026, BooksSpan.all[3]), '示範店_損益表_2026年第1季.xlsx');
    });
    test('有設營業稅：多兩列', () {
      final t = PeriodStatement([DateTime(2026, 10)], [st(10, drinks: 1050, tax: 50)]);
      expect((t.hasTax, t.profitAfterTax.total, p.hasTax), (true, 1000, false));
      final sh = Excel.decodeBytes(buildPeriodXlsx(t, title: ''))['損益表'];
      expect([cell(sh, 1, rowOf(sh, '預估營業稅')), cell(sh, 1, rowOf(sh, '扣營業稅後淨利'))], ['50', '1000']);
    });
  });

  group('營業稅一期', () {
    const p = TaxPeriod(2026, 11);
    test('兩個月一期、下一個單數月 15 日前', () {
      expect((p.from, p.to, p.due, p.label), (DateTime(2026, 11), DateTime(2026, 12, 31), DateTime(2027, 1, 15), '11–12 月'));
      expect(const TaxPeriod(2026, 1).to, DateTime(2026, 2, 28));
    });
    test('現在要準備哪一期：上一期還沒過期限就是上一期', () {
      expect(TaxPeriod.current(DateTime(2027, 1, 15)), p);
      expect(TaxPeriod.current(DateTime(2027, 1, 16)), const TaxPeriod(2027, 1));
      expect(TaxPeriod.current(DateTime(2026, 11, 10)), const TaxPeriod(2026, 9));
      expect(TaxPeriod.current(DateTime(2026, 12, 24)), p);
    });
    test('這一年已經開始的那幾期', () {
      expect([for (final x in TaxPeriod.of(2026, DateTime(2026, 10, 1))) x.first], [9, 7, 5, 3, 1]);
      expect(TaxPeriod.of(2025, DateTime(2026, 10, 1)).length, 6);
    });

    Purchase buy(String id, DateTime d, double amount, {String? slip, String? by}) => Purchase(
        id: id, purchaseDate: d, categoryCode: 'c', supplierName: '示範酒商', vendorSlipNo: slip, amount: amount, paidBy: 'vendor', reconciled: false, source: 'app', supersededBy: by);
    final purchases = [
      buy('a', DateTime(2026, 11, 3), 10500, slip: '0012'),
      buy('b', DateTime(2026, 12, 31), 2100),
      buy('back', DateTime(2026, 12, 5), -1050),
      buy('no', DateTime(2026, 12, 6), 999),
      buy('old', DateTime(2026, 10, 31), 5000),
      buy('dup', DateTime(2026, 12, 1), 7000, by: 'a'),
    ];
    final inputs = taxInputsOf(p,
        purchases: purchases,
        invoices: {'a', 'b', 'back', 'old', 'dup'},
        expenses: {
          DateTime(2026, 11): [
            ExpenseItem(id: 'e', name: '修冷氣', category: 'misc', amount: 3150, inputInvoice: true),
            ExpenseItem(id: 'e2', name: '罰單', category: 'misc', amount: 600),
          ],
        },
        recurring: [
          RecurringExpenseItem(id: 'r', name: '網路費', category: 'misc', amount: 1050, invoiceMonths: PayableMonths.none.addFrom(DateTime(2026, 12))),
        ],
        categoryName: (c) => '酒水');
    test('只算這兩個月、勾了發票、沒被取代的；退貨扣掉；每月固定從打勾的月份起', () {
      expect([for (final x in inputs) (x.kind, x.name, x.date.month, x.amount)], [
        ('進貨', '示範酒商', 11, 10500.0),
        ('進貨', '示範酒商', 12, -1050.0),
        ('進貨', '示範酒商', 12, 2100.0),
        ('其他支出', '修冷氣', 11, 3150.0),
        ('每月固定', '網路費', 12, 1050.0),
      ]);
    });
    test('合計：稅額照合計算；進項比較多就不用繳、留到下一期', () {
      final t = TaxTotals.of(1050000, inputs);
      expect((t.output, t.inputGross, t.input, t.due, t.carry), (50000.0, 15750.0, 750.0, 49250.0, 0.0));
      expect((t.net, t.inputNet), (1000000.0, 15000.0));
      final less = TaxTotals.of(2100, inputs);
      expect((less.due, less.carry), (0.0, 650.0));
      expect(TaxTotals.of(0, [TaxInput(date: DateTime(2026, 11), kind: '', name: '', amount: -500)]).input, 0);
    });
    test('Excel：合計、進項一筆一筆、每天營收、沒勾的', () {
      final x = Excel.decodeBytes(buildTaxXlsx(
        storeName: '示範店',
        period: p,
        totals: TaxTotals.of(1050000, inputs),
        inputs: inputs,
        days: [DailyRevenue(DateTime(2026, 12, 2), 50000, 30), DailyRevenue(DateTime(2026, 11, 1), 1000000, 20)],
        unticked: taxPurchases(p, purchases, (_) => '酒水', (q) => q.id == 'no'),
      ));
      expect(x.tables.keys, ['這一期', '進項明細', '每日營收', '沒勾進項發票的進貨']);
      final a = x['這一期'];
      expect(cell(a, 1, rowOf(a, '這一期應繳')), '49250');
      final b = x['進項明細'];
      expect([for (var c = 0; c < 8; c++) cell(b, c, 1)], ['2026-11-03', '進貨', '示範酒商', '酒水', '0012', '10500', '10000', '500']);
      expect(cell(b, 0, 4), '2026-11', reason: '支出只記到月份');
      expect([cell(b, 5, 6), cell(b, 7, 6)], ['15750', '750']);
      expect([cell(x['每日營收'], 0, 1), cell(x['每日營收'], 1, 3)], ['2026-11-01', '1050000']);
      expect(cell(x['沒勾進項發票的進貨'], 5, 1), '999');
      expect(taxXlsxName('示範店', p), '示範店_營業稅_2026年11-12月.xlsx');
    });
  });
}
