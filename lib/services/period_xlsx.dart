import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../data/books_period.dart';
import '../data/models.dart';

/// 年度報表、營業稅一期資料的 Excel（第 6 批 C-25）。數字由 data/books_period.dart 算好，這裡只排版。

const _money = NumFormat.standard_3; // #,##0
const _percent = NumFormat.standard_10; // 0.00%
final _gray = ExcelColor.fromHexString('#D9D9D9');
final _yellow = ExcelColor.fromHexString('#FFFF00');
final _muted = ExcelColor.fromHexString('#595959');
final _red = ExcelColor.fromHexString('#C00000');
final _thin = Border(borderStyle: BorderStyle.Thin);
final _dbl = Border(borderStyle: BorderStyle.Double);

String _d(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// 一格一格往下寫的小工具
class _Pen {
  _Pen(this.sh);
  final Sheet sh;
  int r = 0;
  CellIndex at(int c) => CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r);
  void put(int c, Object? v, [CellStyle? style]) {
    if (v == null) return;
    sh.setRowHeight(r, r == 0 ? 30 : 20); // 每一列一樣高，格線才不會壓到字
    sh.updateCell(
        at(c),
        switch (v) {
          final num n => n == n.roundToDouble() ? IntCellValue(n.round()) : DoubleCellValue(n.toDouble()),
          _ => TextCellValue('$v'),
        },
        cellStyle: style);
  }

  void share(int c, double v, [CellStyle? style]) => sh.updateCell(at(c), DoubleCellValue(v), cellStyle: style ?? CellStyle(numberFormat: _percent));
}

String periodXlsxName(String storeName, int year, BooksSpan span) =>
    '${storeName}_損益表_$year年${span.key == 'year' ? '' : span.label.replaceAll(' ', '')}.xlsx';

/// 好幾個月的損益表：一個月一欄，最後是合計和占營收
Uint8List buildPeriodXlsx(PeriodStatement p, {required String title}) {
  final excel = Excel.createExcel();
  excel.rename('Sheet1', '損益表');
  final pen = _Pen(excel['損益表']), n = p.months.length, sum = n + 1, pct = n + 2;
  pen.sh.setColumnWidth(0, 28);
  for (var c = 1; c <= n; c++) {
    pen.sh.setColumnWidth(c, 12);
  }
  pen.sh.setColumnWidth(sum, 14);
  pen.sh.setColumnWidth(pct, 10);
  final revenue = p.revenueTotal.total;

  pen.put(0, title, CellStyle(fontSize: 18));
  pen.r++;
  final head = CellStyle(backgroundColorHex: _gray, horizontalAlign: HorizontalAlign.Center);
  pen.put(0, '摘要', head);
  for (final (i, m) in p.months.indexed) {
    pen.put(i + 1, '${m.month} 月', head);
  }
  pen
    ..put(sum, '合計', head)
    ..put(pct, '占營收', head)
    ..r += 1;

  // 存到分、顯示到元：用 Excel 自己加總也對得起來
  double cents(double v) => (v * 100).roundToDouble() / 100;
  void line(PeriodRow row) {
    final s = CellStyle(numberFormat: _money, horizontalAlign: HorizontalAlign.Right);
    pen.put(0, row.label);
    for (final (i, v) in row.amounts.indexed) {
      pen.put(i + 1, cents(v), s);
    }
    pen
      ..put(sum, cents(row.total), s)
      ..r += 1;
  }

  void total(PeriodRow row, {bool strong = false}) {
    final bg = strong ? _yellow : ExcelColor.none, bottom = strong ? _dbl : _thin;
    final s = CellStyle(
        bold: true, numberFormat: _money, horizontalAlign: HorizontalAlign.Right, topBorder: _thin, bottomBorder: bottom, backgroundColorHex: bg);
    pen.put(0, row.label, CellStyle(bold: true, topBorder: _thin, bottomBorder: bottom, backgroundColorHex: bg));
    for (final (i, v) in row.amounts.indexed) {
      pen.put(i + 1, cents(v), s);
    }
    pen
      ..put(sum, cents(row.total), s)
      ..share(pct, revenue == 0 ? 0 : row.total / revenue, CellStyle(bold: true, numberFormat: _percent))
      ..r += 1;
  }

  void section(String name, List<PeriodRow> rows, PeriodRow sumRow) {
    pen
      ..put(0, name, CellStyle(bold: true, fontColorHex: _muted))
      ..r += 1;
    rows.forEach(line);
    total(sumRow);
    pen.r++;
  }

  section('營業收入', p.revenue, p.revenueTotal);
  section('進貨', p.purchase, p.purchaseTotal);
  section('雜項', p.misc, p.miscTotal);
  section('租金', p.rent, p.rentTotal);
  section('人事', p.payroll, p.payrollTotal);
  total(p.profit, strong: true);
  if (p.hasTax) {
    pen.r++;
    line(p.tax);
    total(p.profitAfterTax);
  }
  if (p.warnings.isNotEmpty) {
    pen
      ..r += 1
      ..put(0, '還缺資料的月份', CellStyle(bold: true, fontColorHex: _red))
      ..r += 1;
    for (final w in p.warnings) {
      pen
        ..put(0, w, CellStyle(fontColorHex: _red))
        ..r += 1;
    }
  }
  excel.setDefaultSheet('損益表');
  return Uint8List.fromList(excel.encode()!);
}

String taxXlsxName(String storeName, TaxPeriod p) => '${storeName}_營業稅_${p.fileLabel}.xlsx';

/// 營業稅一期資料：這一期的合計、進項一筆一筆、每天的營收、還沒勾進項發票的進貨
Uint8List buildTaxXlsx({
  required String storeName,
  required TaxPeriod period,
  required TaxTotals totals,
  required List<TaxInput> inputs,
  required List<DailyRevenue> days,
  required List<TaxInput> unticked,
}) {
  final excel = Excel.createExcel();
  const first = '這一期';
  excel.rename('Sheet1', first);
  final money = CellStyle(numberFormat: _money, horizontalAlign: HorizontalAlign.Right);
  final bold = CellStyle(bold: true);
  final boldMoney = CellStyle(bold: true, numberFormat: _money, horizontalAlign: HorizontalAlign.Right, topBorder: _thin, bottomBorder: _dbl);
  final muted = CellStyle(fontColorHex: _muted);

  final a = _Pen(excel[first]);
  a.sh
    ..setColumnWidth(0, 30)
    ..setColumnWidth(1, 16)
    ..setColumnWidth(2, 40);
  a
    ..put(0, '$storeName　${period.year} 年 ${period.label} 營業稅', CellStyle(fontSize: 16))
    ..r += 1
    ..put(0, '期間：${_d(period.from)}～${_d(period.to)}；${_d(period.due)} 前申報', muted)
    ..r += 2;
  void row(String label, double v, {String? note, bool strong = false}) {
    a
      ..put(0, label, strong ? CellStyle(bold: true, topBorder: _thin, bottomBorder: _dbl) : null)
      ..put(1, v.roundToDouble(), strong ? boldMoney : money)
      ..put(2, note == null ? null : '　$note', muted)
      ..r += 1;
  }

  a
    ..put(0, '銷項', bold)
    ..r += 1;
  row('營收（含稅）', totals.sales, note: 'App 記的營收，退款已扣掉');
  row('銷售額（未稅）', totals.net);
  row('銷項稅額（5%）', totals.output);
  a
    ..r += 1
    ..put(0, '進項', bold)
    ..r += 1;
  row('有進項發票的（含稅）', totals.inputGross, note: '${inputs.length} 筆，在「進項明細」那一頁');
  row('金額（未稅）', totals.inputNet);
  row('進項稅額', totals.input);
  a.r += 1;
  row(totals.carry > 0 ? '這一期不用繳，留到下一期扣' : '這一期應繳', totals.carry > 0 ? totals.carry : totals.due, strong: true);
  a.r += 1;
  for (final n in const ['上一期留下來可以扣的稅額沒有算進來。', '申報的銷售額以實際開出的發票為準。']) {
    a
      ..put(0, n, muted)
      ..r += 1;
  }

  void table(String name, List<String> cols, List<double> widths, Iterable<List<Object?>> rows, {int moneyFrom = 99, List<Object?>? foot}) {
    final t = _Pen(excel[name]);
    for (var c = 0; c < cols.length; c++) {
      t.sh.setColumnWidth(c, widths[c]);
      t.put(c, cols[c], CellStyle(bold: true, backgroundColorHex: _gray));
    }
    t.r++;
    for (final x in rows) {
      for (final (c, v) in x.indexed) {
        t.put(c, v, c >= moneyFrom ? money : null);
      }
      t.r++;
    }
    if (foot != null) {
      for (final (c, v) in foot.indexed) {
        t.put(c, v, c >= moneyFrom ? boldMoney : CellStyle(bold: true, topBorder: _thin, bottomBorder: _dbl));
      }
    }
  }

  List<Object?> input(TaxInput x) =>
      [x.wholeMonth ? '${x.date.year}-${x.date.month.toString().padLeft(2, '0')}' : _d(x.date), x.kind, x.name, x.category, x.slipNo ?? '', x.amount, x.amount - x.tax, x.tax];
  const inputCols = ['日期', '種類', '廠商／名稱', '類別', '銷貨單號', '含稅金額', '未稅金額', '進項稅額'];
  const inputWidths = [12.0, 10.0, 24.0, 12.0, 16.0, 12.0, 12.0, 12.0];
  table('進項明細', inputCols, inputWidths, inputs.map(input), moneyFrom: 5, foot: ['合計', '', '', '', '', totals.inputGross, totals.inputNet, totals.input]);
  final sorted = [...days]..sort((x, y) => x.date.compareTo(y.date));
  table('每日營收', const ['日期', '營收（含稅）'], const [12, 16], [for (final d in sorted) [_d(d.date), d.revenue]],
      moneyFrom: 1, foot: ['合計', sorted.fold<double>(0, (t, d) => t + d.revenue)]);
  if (unticked.isNotEmpty) {
    table('沒勾進項發票的進貨', inputCols.sublist(0, 6), inputWidths.sublist(0, 6), [for (final x in unticked) input(x).sublist(0, 6)],
        moneyFrom: 5, foot: ['合計', '', '', '', '', unticked.fold<double>(0, (t, x) => t + x.amount)]);
  }
  excel.setDefaultSheet(first);
  return Uint8List.fromList(excel.encode()!);
}
