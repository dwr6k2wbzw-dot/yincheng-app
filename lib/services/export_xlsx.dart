import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:intl/intl.dart';

import '../data/cash_source.dart';
import '../data/models.dart';
import '../data/payables.dart';
import '../data/pos.dart';
import '../data/purchase_export.dart';
import 'clock.dart' show toTaipei;

/// 匯出資料（公版，交辦任務 BILLING-01／條款第 7 條，2026-12-04）：進貨明細、帳務、班表。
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

CellValue _num(double v) => v == v.roundToDouble() ? IntCellValue(v.round()) : DoubleCellValue(v);
String _ymd(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
String _ym(DateTime d) => DateFormat('yyyy-MM').format(d);

/// 一頁表格：第一列是欄名，下面一列一列寫（null 留空）；[foot]＝最後的合計列
void _sheet(Excel excel, String name, List<(String, double)> cols, Iterable<List<Object?>> rows, {List<Object?>? foot}) {
  final sh = excel[name];
  _header(sh, [for (final c in cols) c.$1], [for (final c in cols) c.$2]);
  var r = 1;
  void write(List<Object?> row, [CellStyle? style]) {
    for (final (c, v) in row.indexed) {
      if (v == null || v == '') continue;
      sh.updateCell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r), v is double ? _num(v) : TextCellValue('$v'), cellStyle: style);
    }
    r++;
  }

  for (final x in rows) {
    write(x);
  }
  if (foot != null) write(foot, CellStyle(bold: true));
}

/// 進貨明細會寫進檔案的那幾筆：被日報表取代的、日報表已經有的不算（照總覽）。畫面上寫的筆數也用這個（ZD25-05：原本寫 73 筆、檔案 72 筆）
List<Purchase> exportedPurchases(PurchaseExport x) => [for (final p in x.rows) if (p.counted) p];

/// 進貨明細（第 6 批 C-14）：一筆一列，新的在上面；第二頁「每月合計」是類別 × 月份，跟損益表同一個數字。
/// [catName]：類別代碼 → 名稱（照這家店的進貨類別）；[order]：類別的順序
Uint8List buildPurchasesXlsx(PurchaseExport x, String Function(String code) catName, {List<String> order = const []}) {
  final excel = Excel.createExcel();
  excel.rename('Sheet1', '進貨');
  String cash(CashSource? c) => switch (c?.from) {
        null || CashFrom.other => '',
        CashFrom.staff => '${c!.person}先墊${c.repaidOn == null ? '，還沒還' : '，${_ymd(c.repaidOn!)} 還'}',
        final f => f.label,
      };
  final rows = exportedPurchases(x)..sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
  _sheet(excel, '進貨', const [
    ('日期', 12), ('類別', 12), ('廠商', 18), ('銷貨單號', 14), ('填表人／請款人', 14), ('金額', 10), ('付款方式', 10), ('現金從哪裡來', 16), //
    ('已核銷', 8), ('有進項發票', 11), ('進項稅額', 10), ('沒單據', 8), ('成本算在', 10),
  ], [
    for (final p in rows)
      [
        _ymd(p.purchaseDate),
        catName(p.categoryCode),
        p.supplierName,
        p.vendorSlipNo,
        p.memo,
        p.amount,
        p.paidBy == 'petty_cash' ? '現金' : '月結',
        cash(x.cash[p.id]),
        if (p.reconciled) '是' else null,
        if (x.invoices.contains(p.id)) '是' else null,
        if (x.invoices.contains(p.id)) invoiceTax(p.amount) else null,
        if (p.noReceipt) '是' else null,
        _ym(p.costMonth),
      ],
  ]);
  final m = purchaseMonths(rows, order);
  _sheet(
      excel,
      '每月合計',
      [('類別', 14), for (final d in m.months) (_ym(d), 11), ('合計', 12)],
      [for (final r in m.rows) [catName(r.code), for (final d in m.months) r.amounts[d], r.total]],
      foot: [
        '合計',
        for (final d in m.months) m.rows.fold<double>(0, (t, r) => t + (r.amounts[d] ?? 0)),
        m.rows.fold<double>(0, (t, r) => t + r.total),
      ]);
  excel.setDefaultSheet('進貨');
  return Uint8List.fromList(excel.encode()!);
}

String posXlsxName(String storeName, DateTime from, DateTime to) =>
    '點單_${storeName}_${DateFormat('yyyyMMdd').format(from)}-${DateFormat('yyyyMMdd').format(to)}.xlsx';

/// 點單明細（第 6 批，測試報告 E-27）：每張單一列、每一樣一列、哪樣賣多少（收款在這段時間的，扣掉折扣和退款）。
/// [category]＝餐點的代號 → 分類名稱
Uint8List buildPosXlsx(List<PosOrder> orders, DateTime from, DateTime to, {String? Function(String itemId)? category}) {
  final excel = Excel.createExcel();
  excel.rename('Sheet1', '每張單');
  String hm(DateTime? t) => t == null ? '' : DateFormat('HH:mm').format(toTaipei(t));
  double? n(int v) => v == 0 ? null : v.toDouble();
  String cat(String? id) => id == null ? '' : category?.call(id) ?? '';
  String state(PosOrder o) => switch (o.payStatus) {
        'paid' => o.refunded > 0 ? '退了幾樣' : '已收',
        'refunded' => '整張退款',
        _ => o.status == 'cancelled' ? '取消（沒收錢）' : '還沒收',
      };
  final rows = [...orders]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  _sheet(excel, '每張單', const [
    ('日期', 12), ('時間', 8), ('取餐號', 8), ('從哪裡點', 9), ('內用外帶', 14), ('稱呼', 12), ('點了什麼', 36), ('原價', 9), ('折扣', 9), ('怎麼折', 12), //
    ('應收', 9), ('付款方式', 22), ('收款日', 12), ('收款時間', 9), ('退款', 9), ('退款日', 12), ('實收', 9), ('狀態', 13), ('原因', 14), ('備註', 18),
  ], [
    for (final o in rows)
      [
        _ymd(o.bizDate),
        hm(o.createdAt),
        o.number.toDouble(),
        o.sourceText,
        o.dine == 'in' ? '內用${o.tableName == null ? '' : ' ${o.tableName}'}' : '外帶',
        [if (o.guestName != null) o.guestName!, if (o.phoneTail != null) o.phoneTail!].join(' '),
        [for (final l in o.lines) '${l.name}${l.options.isEmpty ? '' : '（${l.optionText}）'}${l.qty > 1 ? ' ×${l.qty}' : ''}'].join('、'),
        (o.total + o.discount).toDouble(),
        n(o.discount),
        o.discount > 0 ? o.discountRule?.label : null,
        o.total.toDouble(),
        o.payStatus == 'unpaid' ? null : o.pays.isEmpty ? posPayText(o.payMethod) : posPartsText(o.pays),
        if (o.paidBizDate case final d?) _ymd(d) else null,
        hm(o.paidAt),
        n(o.payStatus == 'refunded' ? o.total : o.refunded),
        if (o.refundBizDate case final d?) _ymd(d) else null,
        o.isPaid ? o.kept.toDouble() : null,
        state(o),
        o.cancelReason,
        o.note,
      ],
  ]);
  _sheet(excel, '每一樣', const [
    ('日期', 12), ('取餐號', 8), ('分類', 12), ('品項', 20), ('選項', 24), ('份數', 7), ('單價', 8), ('小計', 9), ('折扣', 8), //
    ('退了幾份', 9), ('退款', 8), ('備註', 16), ('狀態', 13),
  ], [
    for (final o in rows)
      for (final l in o.lines)
        [
          _ymd(o.bizDate),
          o.number.toDouble(),
          l.custom ? '菜單沒有的' : cat(l.itemId),
          l.name,
          l.optionText,
          l.qty.toDouble(),
          l.unitPrice.toDouble(),
          l.lineTotal.toDouble(),
          n(l.discount),
          n(o.payStatus == 'refunded' ? l.qty : l.refundQty),
          n(o.payStatus == 'refunded' ? l.net : l.refundAmount),
          l.note,
          state(o),
        ],
  ]);
  final r = posSalesReportFrom(orders, from, to, paidDay: (o) => o.paidBizDate ?? o.bizDate, most: 100000);
  _sheet(
      excel,
      '哪樣賣多少',
      const [('分類', 12), ('品項', 20), ('單點份數', 10), ('套餐裡的份數', 13), ('一共幾份', 10), ('金額', 11)],
      [
        for (final i in r.items)
          [cat(i.itemId), i.name, n(i.qty), n(i.comboQty), i.totalQty.toDouble(), n(i.amount)]
      ],
      foot: ['合計', '收到錢的 ${r.orders} 張', r.qty.toDouble(), null, null, r.amount.toDouble()]);
  excel.setDefaultSheet('每張單');
  return Uint8List.fromList(excel.encode()!);
}

String ledgerXlsxName(String storeName) => '帳務_${storeName}_${DateFormat('yyyyMMdd').format(DateTime.now())}.xlsx';

/// 某個月的支出（匯出用）：手填的房租、人事，其他支出，每月固定
class LedgerMonth {
  const LedgerMonth(this.month, this.fixed, this.items);
  final DateTime month;
  final FixedCosts fixed;
  final List<ExpenseItem> items;
}

/// 帳務（第 6 批 C-33）：支出、待匯款（和匯過的）、廠商資料、零用金，各一頁；看不到的（店長沒有帳務權限、會計看不到廠商資料）給 null 就沒有那一頁。
/// 員工的銀行帳號不匯出
Uint8List buildLedgerXlsx({
  List<LedgerMonth>? months,
  List<RecurringExpenseItem> recurring = const [],
  List<PlAccount> accounts = const [],
  List<(DateTime, PayableItem)>? payables,
  List<VendorContact>? vendors,
  PettyCash? petty,
}) {
  final excel = Excel.createExcel();
  final names = <String>[];
  void sheet(String name, List<(String, double)> cols, Iterable<List<Object?>> rows) {
    if (names.isEmpty) excel.rename('Sheet1', name);
    names.add(name);
    _sheet(excel, name, cols, rows);
  }

  String? account(String? id) => accounts.where((a) => a.id == id).firstOrNull?.name;
  if (months != null) {
    sheet('支出', const [('月份', 10), ('種類', 10), ('名稱', 22), ('算在', 8), ('會計科目', 20), ('金額', 11), ('有進項發票', 11), ('備註', 26)], [
      for (final m in months) ...[
        if (m.fixed.rent case final v?) [_ym(m.month), '房租', '房租', '租金', null, v],
        if (m.fixed.payroll case final v?) [_ym(m.month), '人事', '人事薪資', '人事', null, v],
        for (final r in recurring)
          if (r.amountFor(m.month) != 0)
            [
              _ym(m.month), '每月固定', r.name, ExpenseItem.categoryLabels[r.category], account(r.accountId), r.amountFor(m.month), //
              if (r.invoiceIn(m.month)) '是' else null, r.note,
            ],
        for (final e in m.items)
          [
            _ym(m.month), '其他支出', e.name, ExpenseItem.categoryLabels[e.category], account(e.accountId), e.amount, //
            if (e.inputInvoice) '是' else null, e.note,
          ],
      ],
    ]);
  }
  if (payables != null) {
    sheet('待匯款', const [
      ('哪個月的帳', 11), ('種類', 14), ('名稱', 20), ('說明', 26), ('金額', 11), ('幾號付', 12), ('收款人', 14), ('銀行', 14), ('帳號', 20), //
      ('已匯款', 8), ('哪天匯的', 12), ('匯了多少', 11),
    ], [
      for (final (m, i) in payables)
        [
          _ym(m), payableKindLabels[i.kind] ?? i.kind, i.name, i.detail, i.amount, _ymd(i.dueDate), i.payee, //
          if (i.kind == 'salary') null else i.bank,
          if (i.kind == 'salary') null else i.account,
          if (i.paid || i.autoPaid) '是' else null,
          if (i.paidAt case final d?) _ymd(d) else null,
          i.paidAmount,
        ],
    ]);
  }
  if (vendors != null) {
    sheet('廠商資料', const [('名稱', 20), ('種類', 10), ('品項', 22), ('聯絡方式', 20), ('銀行', 14), ('帳號', 20), ('結帳日、幾號付款', 20), ('備註', 24)],
        [for (final v in vendors) [v.name, v.kindLabel, v.items, v.contact, v.bank, v.account, v.billingDay, v.note]]);
  }
  if (petty != null && petty.used) {
    sheet('零用金', const [('日期', 12), ('做什麼', 20), ('金額', 10), ('說明', 26), ('誰記的', 12)], [
      for (final r in petty.rows)
        [
          _ymd(r.day), r.what, r.amount, //
          [
            if (r.kind == 'in' && r.fromDrawer) r.amount < 0 ? '放回收銀機' : '從收銀機拿',
            if (r.kind == 'count') '跟應該剩的差多少',
            if (r.kind == 'repay' && (r.title ?? '').isNotEmpty) r.title!,
            if ((r.note ?? '').isNotEmpty) r.note!,
          ].join('・'),
          r.by,
        ],
    ]);
  }
  excel.setDefaultSheet(names.first);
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
