import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:intl/intl.dart';

import '../data/models.dart';

/// 匯出資料（公版，交辦任務 BILLING-01／條款第 7 條，2026-12-04）：進貨明細、班表。
/// 其他資料（營收、訂位、品項、員工名冊、損益、薪資、打卡）用各自那一頁原本的匯出。
const exportXlsxMime =
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

final _head = CellStyle(
    bold: true, backgroundColorHex: ExcelColor.fromHexString('#E8E2D6'));

void _header(Sheet sh, List<String> cols, List<double> widths) {
  for (var c = 0; c < cols.length; c++) {
    sh.setColumnWidth(c, widths[c]);
    sh.updateCell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0),
        TextCellValue(cols[c]),
        cellStyle: _head);
  }
}

String purchasesXlsxName(String storeName) =>
    '進貨明細_${storeName}_${DateFormat('yyyyMMdd').format(DateTime.now())}.xlsx';

String shiftsXlsxName(String storeName) =>
    '班表_${storeName}_${DateFormat('yyyyMMdd').format(DateTime.now())}.xlsx';

/// 進貨明細：一筆一列，新的在上面。[catName]：類別代碼 → 名稱（照這家店的進貨類別）
Uint8List buildPurchasesXlsx(
    List<Purchase> rows, String Function(String code) catName) {
  final excel = Excel.createExcel();
  excel.rename('Sheet1', '進貨');
  final sh = excel['進貨'];
  _header(sh, const ['日期', '類別', '廠商', '摘要', '金額', '付款方式', '已付款', '沒單據', '計入'],
      const [12, 12, 18, 24, 10, 10, 8, 8, 8]);
  final sorted = [...rows]
    ..sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
  for (final (i, p) in sorted.indexed) {
    final r = i + 1;
    void put(int c, CellValue v) => sh.updateCell(
        CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r), v);
    put(0, TextCellValue(DateFormat('yyyy-MM-dd').format(p.purchaseDate)));
    put(1, TextCellValue(catName(p.categoryCode)));
    put(2, TextCellValue(p.supplierName ?? ''));
    put(3, TextCellValue(p.memo ?? ''));
    put(
        4,
        p.amount == p.amount.roundToDouble()
            ? IntCellValue(p.amount.round())
            : DoubleCellValue(p.amount));
    put(5, TextCellValue(p.paidBy == 'petty_cash' ? '零用金' : '月結'));
    put(6, TextCellValue(p.reconciled ? '是' : ''));
    put(7, TextCellValue(p.noReceipt ? '是' : ''));
    // 被同一筆取代、已經算在別筆的，金額不再計入（跟畫面、成本率同一個規則）
    put(8,
        TextCellValue(p.supersededBy == null && !p.excelCovered ? '是' : '否'));
  }
  return Uint8List.fromList(excel.encode()!);
}

/// 班表：一個月一頁，一個人一列、一天一欄（V、休、指休、班別或時段）。[months] 舊的在前
Uint8List buildShiftsXlsx(List<ShiftMonth> months) {
  final excel = Excel.createExcel();
  var first = true;
  for (final m in months) {
    final name = DateFormat('yyyy-MM').format(m.month);
    if (first) {
      excel.rename('Sheet1', name);
      first = false;
    }
    final sh = excel[name];
    final cols = ['人員', for (var d = 1; d <= m.days; d++) '$d'];
    _header(sh, cols, [16.0, for (var d = 1; d <= m.days; d++) 7.0]);
    final people = m.people
        .where((p) => p.active || m.marks[p.id]?.isNotEmpty == true)
        .toList();
    for (final (i, p) in people.indexed) {
      sh.updateCell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: i + 1),
          TextCellValue(p.label));
      for (var d = 1; d <= m.days; d++) {
        final v = m.mark(p.id, d);
        if (v != null)
          sh.updateCell(
              CellIndex.indexByColumnRow(columnIndex: d, rowIndex: i + 1),
              TextCellValue(v));
      }
    }
  }
  if (first) excel.rename('Sheet1', '班表'); // 一個月都沒有：留一頁空的
  return Uint8List.fromList(excel.encode()!);
}
