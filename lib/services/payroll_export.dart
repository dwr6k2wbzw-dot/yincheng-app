import 'package:yincheng_ops/zg_now.dart';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:intl/intl.dart';

import '../data/payroll.dart';

/// 匯出一個月的薪資表（.xlsx；老闆 2026-11-18「薪資要有匯出報表的功能」）。
/// 一個人一列：收入、支出各項照薪資單上的項目展開成欄位（自訂項目也各一欄），最後一列合計。
/// 數字跟 App 薪資單同一套算法（[PayrollSlip]）；看不到的那一列（店長自己）不匯出。
class PayrollExport {
  final String storeName;
  final String? companyName;
  final DateTime month;
  final bool published;
  final List<PayrollRow> rows;
  /// 營業額、人事成本率（店長看不到時是 null，不印）
  final double? revenue;
  final double? costRate;
  const PayrollExport({
    required this.storeName,
    required this.month,
    required this.rows,
    this.companyName,
    this.published = false,
    this.revenue,
    this.costRate,
  });

  String get fileName => '${storeName}_薪資表_${DateFormat('yyyy-MM').format(month)}.xlsx';
  String get title => (companyName == null || companyName!.trim().isEmpty) ? storeName : companyName!.trim();

  /// 會匯出的人：有薪資列、看得到的（不計薪、看不到的不列；還沒有薪資的列出來並標註）
  List<PayrollRow> get people => [for (final r in rows) if (!r.hidden && !r.exempt) r];
  bool get hasHidden => rows.any((r) => r.hidden);

  PayrollSlip slipOf(PayrollRow r) => PayrollSlip.fromPayrollRow(r, month, storeName, companyName: companyName);

  /// 收入、支出的欄位（照出現的順序；第一項的本薪統一叫「本薪」）
  ({List<String> income, List<String> deduction}) columns() {
    final inc = <String>['本薪'], ded = <String>[];
    for (final r in people) {
      if (r.missingRate) continue;
      final s = slipOf(r);
      for (final l in s.incomeLines().skip(1)) {
        if (!inc.contains(l.label)) inc.add(l.label);
      }
      for (final l in s.deductionLines()) {
        if (!ded.contains(l.label)) ded.add(l.label);
      }
    }
    return (income: inc, deduction: ded);
  }

  /// 一個人每一欄的金額（照 [columns] 的欄位名）。收入、支出分開放：
  /// 自訂項目可能跟另一邊同名（收入「獎金」、支出也自訂「獎金」），不能加在一起。
  ({Map<String, double> income, Map<String, double> deduction}) amountsOf(PayrollRow r) {
    final s = slipOf(r), inc = <String, double>{}, ded = <String, double>{};
    for (final (i, l) in s.incomeLines().indexed) {
      final k = i == 0 ? '本薪' : l.label;
      inc[k] = (inc[k] ?? 0) + l.amount;
    }
    for (final l in s.deductionLines()) {
      ded[l.label] = (ded[l.label] ?? 0) + l.amount;
    }
    return (income: inc, deduction: ded);
  }

  static String qtyOf(PayrollRow r) => switch (r.payType) {
        'daily' => '${_q(r.days ?? 0)} 天',
        'hourly' => '${_q(r.hours ?? 0)} 小時',
        _ => [
            if (r.employedDays case final d? when d < 30) '在職 ${_q(d)} 天',
            if (r.otHours + r.otHours2 > 0) '加班 ${_q(r.otHours + r.otHours2)} 小時',
          ].join('、'),
      };
  static String _q(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toString();
}

Uint8List buildPayrollXlsx(PayrollExport p) {
  final excel = Excel.createExcel();
  const sheetName = '薪資表';
  excel.rename('Sheet1', sheetName);
  final sh = excel[sheetName];
  final bold = CellStyle(bold: true);
  final money = CellStyle(numberFormat: NumFormat.standard_3); // #,##0
  final moneyBold = CellStyle(bold: true, numberFormat: NumFormat.standard_3);
  var r = 0;
  void put(int c, CellValue v, {CellStyle? style}) =>
      sh.updateCell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r), v, cellStyle: style);

  final cols = p.columns();
  final head = <String>[
    '姓名', '計薪方式', '薪資', '天數／時數',
    ...cols.income, '收入合計',
    ...cols.deduction, '支出合計',
    '實際入帳金額', '備註',
  ];

  put(0, TextCellValue('${p.title}　${DateFormat('yyyy 年 M 月').format(p.month)} 薪資表（${p.published ? '已發布' : '草稿，還沒發布'}）'),
      style: CellStyle(bold: true, fontSize: 14));
  r++;
  put(0, TextCellValue('產生時間：${DateFormat('yyyy/M/d HH:mm').format(zgNow())}（App 匯出，金額跟薪資單同一套算法）'));
  r++;
  if (p.revenue != null) {
    put(0, TextCellValue('營業額'));
    put(1, DoubleCellValue(p.revenue!.roundToDouble()), style: money);
    if (p.costRate != null) {
      put(2, TextCellValue('人事成本率'));
      put(3, DoubleCellValue(p.costRate!), style: CellStyle(numberFormat: NumFormat.standard_10));
      // 第四份報告 Q03（ops 0208）：成本率用人事成本（實際入帳＋代扣），寫在旁邊
      put(4, TextCellValue('人事成本＝實際入帳＋代扣的勞健保、所得稅＋扣回的預支薪水；不含雇主負擔的勞健保、6% 勞退'));
    }
    r++;
  }
  if (p.hasHidden) {
    put(0, TextCellValue('不含你自己那一列（你的薪資由老闆處理）'));
    r++;
  }
  r++;
  for (final (c, h) in head.indexed) {
    put(c, TextCellValue(h), style: bold);
  }
  r++;

  // 合計照欄位位置記（欄名可能重複：收入、支出各有同名的自訂項目）
  final totals = <int, double>{};
  void addTotal(int col, double v) => totals[col] = (totals[col] ?? 0) + v;
  for (final row in p.people) {
    var c = 0;
    put(c++, TextCellValue(row.slipName));
    put(c++, TextCellValue(payrollTypeLabel(row.payType)));
    if (row.baseAmount != null) put(c, DoubleCellValue(row.baseAmount!), style: money);
    c++;
    put(c++, TextCellValue(PayrollExport.qtyOf(row)));
    if (row.missingRate || row.gross == null) {
      put(head.length - 1, TextCellValue('還沒有薪資資料，沒有算'));
      r++;
      continue;
    }
    final s = p.slipOf(row), a = p.amountsOf(row);
    void money2(double v, {bool b = false}) {
      put(c, DoubleCellValue(v), style: b ? moneyBold : money);
      addTotal(c, v);
      c++;
    }

    for (final k in cols.income) {
      final v = a.income[k];
      if (v != null) {
        money2(v);
      } else {
        c++;
      }
    }
    money2(s.incomeTotal, b: true);
    for (final k in cols.deduction) {
      final v = a.deduction[k];
      if (v != null) {
        money2(v);
      } else {
        c++;
      }
    }
    money2(s.deductionTotal, b: true);
    money2(s.gross!.roundToDouble(), b: true);
    if ((row.note ?? '').trim().isNotEmpty) put(c, TextCellValue(row.note!.trim()));
    r++;
  }

  put(0, TextCellValue('合計（${p.people.length} 人）'), style: bold);
  for (final e in totals.entries) {
    put(e.key, DoubleCellValue(e.value), style: moneyBold);
  }

  // 欄寬照表頭字數（中文一個字約 2 格），最少 11 格，數字才放得下
  for (var c = 0; c < head.length - 1; c++) {
    final w = head[c].length * 2.2 + 3;
    sh.setColumnWidth(c, w < 11 ? 11 : w);
  }
  sh.setColumnWidth(0, 14);
  sh.setColumnWidth(2, 13); // 這一欄上方也放「人事成本率」
  sh.setColumnWidth(head.length - 1, 30);
  excel.setDefaultSheet(sheetName);
  final bytes = excel.encode();
  if (bytes == null) throw Exception('薪資表產生失敗');
  return Uint8List.fromList(bytes);
}
