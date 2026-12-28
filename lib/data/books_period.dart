/// 年度報表、選幾個月的損益表、兩個月一期的報稅資料（第 6 批 C-25）。只有算法，畫面在 screens/year_report_screen.dart。
library;

import 'models.dart';
import 'pl_statement.dart';
import 'sales_tax.dart';

/// 看哪幾個月（一年裡的）
class BooksSpan {
  const BooksSpan(this.key, this.label, this.first, this.last);
  final String key, label;
  final int first, last; // 幾月到幾月

  static const year = BooksSpan('year', '全年', 1, 12);
  static const all = [
    year,
    BooksSpan('h1', '上半年', 1, 6),
    BooksSpan('h2', '下半年', 7, 12),
    BooksSpan('q1', '第 1 季', 1, 3),
    BooksSpan('q2', '第 2 季', 4, 6),
    BooksSpan('q3', '第 3 季', 7, 9),
    BooksSpan('q4', '第 4 季', 10, 12),
  ];

  /// 這一段到 [now] 為止的月份；還沒到的不列。[since]＝這家店從哪個月開始有帳（Repository.firstBooksMonth），之前的不列；
  /// 開始之後的月份就算沒有營收也列（停業的月份照樣要付房租；Codex P2）
  List<DateTime> monthsOf(int year, DateTime now, {DateTime? since}) => [
        for (var m = first; m <= last; m++)
          if (!DateTime(year, m).isAfter(DateTime(now.year, now.month)) && (since == null || !DateTime(year, m).isBefore(DateTime(since.year, since.month))))
            DateTime(year, m),
      ];
}

/// 年度報表、打包的損益表一打開看哪一年：一月看去年整年。這家店今年 1 月才開始有帳（[since]，Repository.firstBooksMonth）的，
/// 去年一個月都沒有，直接看今年（原本照樣給去年：畫面寫「去年還沒有帳」、打包沒有損益表）
int defaultBooksYear(DateTime now, {DateTime? since}) =>
    now.month == 1 && (since == null || since.year < now.year) ? now.year - 1 : now.year;

/// 選的那一段在 [year] 還沒開始（一月看今年的「下半年」）：回到全年。自己換年、一月自動從去年換到今年都用這個，
/// 不然畫面會寫「今年還沒有帳」、選中的那顆按鈕也不見（Codex P2）
BooksSpan startedSpan(BooksSpan span, int year, DateTime now) => span.monthsOf(year, now).isEmpty ? BooksSpan.year : span;

/// 一列：摘要、每個月多少
class PeriodRow {
  const PeriodRow(this.label, this.amounts);
  final String label;
  final List<double> amounts;
  double get total => amounts.fold(0.0, (a, b) => a + b);
}

/// 好幾個月的損益表並排：跟每個月自己那一張同一個數字，同名的項目放同一列
class PeriodStatement {
  PeriodStatement(this.months, this.statements) : assert(months.length == statements.length);
  final List<DateTime> months;
  final List<AccountStatement> statements;

  List<PeriodRow> _rows(Iterable<(String, double)> Function(AccountStatement) pick) {
    final by = <String, List<double>>{};
    for (final (i, st) in statements.indexed) {
      for (final (label, amount) in pick(st)) {
        by.putIfAbsent(label, () => List.filled(statements.length, 0.0))[i] += amount;
      }
    }
    return [for (final e in by.entries) if (e.value.any((v) => v != 0)) PeriodRow(e.key, e.value)];
  }

  /// 有的月份短收、有的溢收，還有「未選科目：網路費」這種帶名字的：各月份併成同一列
  static String _miscName(String name) => switch (name) {
        '現金短收' || '現金溢收' => '現金短收（負的是溢收）',
        _ when name.startsWith('未選科目') => '未選科目',
        _ => name,
      };
  static Iterable<(String, double)> _details(List<PlDetail> l) => [for (final x in l) (x.label, x.amount)];
  List<PeriodRow> get revenue => _rows((s) => _details(s.revenue));
  List<PeriodRow> get purchase => _rows((s) => _details(s.purchase));
  List<PeriodRow> get misc => _rows((s) => [for (final a in s.misc) (_miscName(a.name), a.amount)]);
  List<PeriodRow> get rent => _rows((s) => _details(s.rent));
  List<PeriodRow> get payroll => _rows((s) => _details(s.payroll));

  PeriodRow _total(String label, double Function(AccountStatement) f) => PeriodRow(label, [for (final s in statements) f(s)]);
  PeriodRow get revenueTotal => _total('營業收入合計', (s) => s.revenueTotal);
  PeriodRow get purchaseTotal => _total('進貨合計', (s) => s.purchaseTotal);
  PeriodRow get miscTotal => _total('雜項合計', (s) => s.miscTotal);
  PeriodRow get rentTotal => _total('租金合計', (s) => s.rentTotal);
  PeriodRow get payrollTotal => _total('人事合計', (s) => s.payrollTotal);
  PeriodRow get profit => _total('淨利', (s) => s.profit);

  /// 有設課稅方式的店才有
  bool get hasTax => statements.any((s) => s.salesTax.isNotEmpty);
  PeriodRow get tax => _total('預估營業稅', (s) => s.salesTaxDue - s.salesTaxPaid);
  PeriodRow get profitAfterTax => _total('扣營業稅後淨利', (s) => s.profitAfterTax);

  /// 哪幾個月還缺東西：「11 月：尚未輸入租金」
  List<String> get warnings => [
        for (final (i, s) in statements.indexed)
          if (s.warnings.isNotEmpty) '${months[i].month} 月：${s.warnings.join('、')}',
      ];
}

// ---------------- 報稅：兩個月一期（一般營業人 5%） ----------------

/// 報稅的一期：1–2 月、3–4 月……；下一個單數月 15 日前申報
class TaxPeriod {
  const TaxPeriod(this.year, this.first);
  final int year;
  final int first; // 1、3、5、7、9、11
  DateTime get from => DateTime(year, first);
  DateTime get second => DateTime(year, first + 1);
  DateTime get to => DateTime(year, first + 2, 0);
  DateTime get due => DateTime(year, first + 2, 15);
  String get label => '$first–${first + 1} 月';
  String get fileLabel => '$year年$first-${first + 1}月';

  /// 現在要準備的那一期：上一期還沒過申報期限就是上一期，過了就是正在過的這一期
  static TaxPeriod current(DateTime now) {
    final f = now.month.isOdd ? now.month : now.month - 1, before = DateTime(now.year, f - 2);
    final last = TaxPeriod(before.year, before.month);
    return DateTime(now.year, now.month, now.day).isAfter(last.due) ? TaxPeriod(now.year, f) : last;
  }

  @override
  bool operator ==(Object other) => other is TaxPeriod && other.year == year && other.first == first;
  @override
  int get hashCode => Object.hash(year, first);

  /// 這一年、已經開始的那幾期（新的在前）
  static List<TaxPeriod> of(int year, DateTime now) => [
        for (final f in const [11, 9, 7, 5, 3, 1])
          if (!DateTime(year, f).isAfter(now)) TaxPeriod(year, f),
      ];
}

/// 一張可以扣的進項：進貨、其他支出、每月固定勾了「有進項發票」的
class TaxInput {
  const TaxInput({required this.date, required this.kind, required this.name, required this.amount, this.category = '', this.slipNo, this.wholeMonth = false});
  final DateTime date;

  /// 只記到月份（支出沒有日期）
  final bool wholeMonth;
  final String kind; // 進貨、其他支出、每月固定
  final String name;
  final String category;
  final String? slipNo;

  /// 含稅；退貨是負的
  final double amount;
  double get tax => (amount * 5 / 105).roundToDouble();
}

/// 這一期的合計：稅額從合計算（一筆一筆四捨五入再加，會差幾元）
class TaxTotals {
  const TaxTotals(this.sales, this.output, this.inputGross, this.input);

  /// [sales]＝營收（含稅，扣掉退款）
  factory TaxTotals.of(double sales, List<TaxInput> inputs) {
    final gross = inputs.fold(0.0, (a, x) => a + x.amount);
    return TaxTotals(sales, SalesTaxMode.general.taxIn(sales), gross, gross <= 0 ? 0 : (gross * 5 / 105).roundToDouble());
  }
  final double sales, output, inputGross, input;
  double get net => sales - output;
  double get inputNet => inputGross - input;

  /// 要繳的；進項比較多是 0
  double get due => output > input ? output - input : 0;

  /// 進項比銷項多：留到下一期扣
  double get carry => input > output ? input - output : 0;
}

/// 畫面、Excel 都用的一期資料
class TaxPeriodData {
  const TaxPeriodData({required this.period, required this.totals, required this.inputs, required this.unticked, required this.days});
  final TaxPeriod period;
  final TaxTotals totals;
  final List<TaxInput> inputs;

  /// 沒勾「有進項發票」的進貨
  final List<TaxInput> unticked;
  final List<DailyRevenue> days;
}

/// 這一期可以扣的進項：進貨照進貨日期（不看成本算在哪個月，發票是那天開的），支出照記在哪個月
List<TaxInput> taxInputsOf(TaxPeriod p,
    {required List<Purchase> purchases,
    required Set<String> invoices,
    required Map<DateTime, List<ExpenseItem>> expenses,
    required List<RecurringExpenseItem> recurring,
    required String Function(String code) categoryName}) {
  return [
    ...taxPurchases(p, purchases, categoryName, (x) => invoices.contains(x.id)),
    for (final m in [p.from, p.second]) ...[
      for (final x in expenses[m] ?? const <ExpenseItem>[])
        if (x.inputInvoice)
          TaxInput(date: m, wholeMonth: true, kind: '其他支出', name: x.name, amount: x.amount, category: ExpenseItem.categoryLabels[x.category] ?? ''),
      for (final x in recurring)
        if (x.invoiceIn(m) && x.amountFor(m) != 0)
          TaxInput(date: m, wholeMonth: true, kind: '每月固定', name: x.name, amount: x.amountFor(m), category: ExpenseItem.categoryLabels[x.category] ?? ''),
    ],
  ];
}

/// 這一期的進貨（舊的在前），照 [pick] 挑
List<TaxInput> taxPurchases(TaxPeriod p, List<Purchase> purchases, String Function(String code) categoryName, bool Function(Purchase) pick) {
  bool inside(DateTime d) => !DateTime(d.year, d.month, d.day).isBefore(p.from) && !DateTime(d.year, d.month, d.day).isAfter(p.to);
  return [
    for (final x in [...purchases]..sort((a, b) => a.purchaseDate.compareTo(b.purchaseDate)))
      if (x.counted && inside(x.purchaseDate) && pick(x))
        TaxInput(
            date: x.purchaseDate,
            kind: '進貨',
            name: x.supplierName ?? x.memo ?? '',
            amount: x.amount,
            category: categoryName(x.categoryCode),
            slipNo: x.vendorSlipNo),
  ];
}
