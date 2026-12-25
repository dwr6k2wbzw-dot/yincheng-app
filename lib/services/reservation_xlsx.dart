import 'package:yincheng_ops/zg_now.dart';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:intl/intl.dart';

import '../data/booking_import.dart';
import '../data/reservation_models.dart';
import 'xlsx_cells.dart';
export 'xlsx_cells.dart' show columnLetter;

/// 訂位搬家（ops 0148）：範本、讀 Excel、匯出全部訂位。
const reservationXlsxMime =
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

/// 匯入範本：第一頁「訂位」第一列是表頭、下面兩列範例（日期是下週、下下週；名字有「（範例）」記號，忘了刪也不會匯入）；第二頁「說明」
Uint8List buildImportTemplate({DateTime? today}) {
  final t = today ?? zgNow();
  final d1 = DateFormat('yyyy-MM-dd').format(t.add(const Duration(days: 7)));
  final d2 = DateFormat('yyyy-MM-dd').format(t.add(const Duration(days: 14)));
  final excel = Excel.createExcel();
  excel.rename('Sheet1', '訂位');
  final sh = excel['訂位'];
  final head = CellStyle(
      bold: true, backgroundColorHex: ExcelColor.fromHexString('#E8E2D6'));
  const widths = [14.0, 9.0, 7.0, 16.0, 16.0, 26.0, 28.0, 8.0];
  for (var c = 0; c < importColumns.length; c++) {
    sh.setColumnWidth(c, widths[c]);
    sh.updateCell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0),
        TextCellValue(importColumns[c]),
        cellStyle: head);
  }
  final samples = [
    [
      d1,
      '19:00',
      '4',
      '王 先生$importSampleMark',
      '0912-345-678',
      'wang@example.com',
      '靠窗、慶生',
      '中文'
    ],
    [d2, '20:30', '2', 'Emily Chen$importSampleMark', '', 'emily@example.com', '', '英文'],
  ];
  for (var r = 0; r < samples.length; r++) {
    for (var c = 0; c < samples[r].length; c++) {
      sh.updateCell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r + 1),
          TextCellValue(samples[r][c]));
    }
  }
  final help = excel['說明'];
  help.setColumnWidth(0, 90);
  const lines = [
    '怎麼填（第一頁「訂位」，一列一組客人；兩列範例不會匯入，刪不刪都可以）',
    '日期：2026-12-24、12/24、115/12/24 都可以。只能匯入今天以後、一年內的訂位（過去的不用搬）。',
    '時間：19:30、7:30 PM、晚上7點半都可以。半夜 12 點以後的（例 00:30）選檔案後會問你日期寫的是哪一天。',
    '人數：1～9999。大人、小孩分開的，可以改成「大人」「小孩」兩欄，會加起來，小孩幾位寫進備註。',
    '姓名：必填，最多 40 個字（例：王 先生、林小姐）。',
    '電話、Email：可以空白；有填要是正確格式。手機開頭的 0 不見了會自動補；分機、第二支電話會自動移到備註。',
    '備註：最多 200 個字。',
    '語言：中文／英文／日文，空白＝中文。',
    '',
    '匯入的訂位會算進那天、那個時段的名額（超過也照樣匯入）。不寄確認信和提醒信。',
    '同一天同時間、同一位客人已經有訂位的會自動略過，重複匯入不會變兩筆。',
    '匯入後在 App「匯入、匯出訂位」可以整批復原。',
  ];
  for (var i = 0; i < lines.length; i++) {
    help.updateCell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: i),
        TextCellValue(lines[i]),
        cellStyle: i == 0 ? CellStyle(bold: true) : null);
  }
  excel.setDefaultSheet('訂位');
  return Uint8List.fromList(excel.encode()!);
}

/// 讀 .xlsx 的結果：每一格的文字；有看不懂的公式格時 problem 說是哪一格
class XlsxCells {
  final List<List<String>> cells;
  final String? problem;
  const XlsxCells(this.cells, [this.problem]);
}

/// 讀 .xlsx：[accept] 認得的第一個工作表（預設＝訂位搬家看得懂的，範本是「訂位」）；都不認得就讀第一個。
/// 公式格用檔案裡存的計算結果；沒有結果的公式格不默默當成空白，回 problem 請人先「貼上值」。
/// 檔案讀不進來丟中文的 FormatException（見 xlsx_cells.dart）
XlsxCells readXlsxCells(Uint8List bytes, {bool Function(List<List<String>> cells)? accept, bool fullTime = false}) {
  final ok = accept ?? (c) => readImportTable(c).problem == null;
  final sheets = readXlsxSheets(bytes, fullTime: fullTime);
  final s = sheets.firstWhere((s) => ok(s.rows), orElse: () => sheets.first);
  return XlsxCells(s.rows, s.problem);
}

String _status(String s) => switch (s) {
      'confirmed' => '已確認',
      'arrived' => '已到店',
      'no_show' => '未到',
      'cancelled' => '已取消',
      _ => s,
    };

String _source(Reservation r) => r.importBatchId != null
    ? '匯入'
    : r.walkIn
        ? '現場'
        : r.source == 'web'
            ? '網路'
            : '電話';

String _lang(String l) => switch (l) { 'en' => '英文', 'ja' => '日文', _ => '中文' };

/// 匯出訂位（照店裡的一天排，過半夜的在晚上後面；建立時間台北時間）。[tables]＝桌的 id → 桌號（B-29）
Uint8List buildReservationsXlsx(String storeName, List<Reservation> rows, {Map<String, String> tables = const {}}) {
  final excel = Excel.createExcel();
  excel.rename('Sheet1', '訂位');
  final sh = excel['訂位'];
  const cols = [
    '日期',
    '時間',
    '人數',
    '姓名',
    '電話',
    'Email',
    '備註',
    '狀態',
    '來源',
    '語言',
    '建立時間',
    arrivalColumn, // 凌晨的訂位是「日期」的隔天（B-16）；放後面，前面的欄位順序不變
    '桌號', // 第 6 批 B-29
    '網路訂位來源', // Google、IG…；空白＝直接打開訂位頁，或不是網路訂的
  ];
  const widths = [12.0, 8.0, 6.0, 16.0, 16.0, 26.0, 30.0, 8.0, 8.0, 6.0, 18.0, 14.0, 10.0, 14.0];
  final head = CellStyle(
      bold: true, backgroundColorHex: ExcelColor.fromHexString('#E8E2D6'));
  for (var c = 0; c < cols.length; c++) {
    sh.setColumnWidth(c, widths[c]);
    sh.updateCell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0),
        TextCellValue(cols[c]),
        cellStyle: head);
  }
  final sorted = [...rows]..sort((a, b) {
      final d = a.date.compareTo(b.date);
      return d != 0 ? d : slotSortKey(a.time).compareTo(slotSortKey(b.time));
    });
  final day = DateFormat('yyyy-MM-dd'), at = DateFormat('yyyy-MM-dd HH:mm');
  for (var i = 0; i < sorted.length; i++) {
    final r = sorted[i];
    final values = <CellValue>[
      TextCellValue(day.format(r.date)),
      TextCellValue(r.time),
      IntCellValue(r.party),
      TextCellValue(r.name),
      TextCellValue(r.phone),
      TextCellValue(r.email ?? ''),
      TextCellValue(r.note ?? ''),
      TextCellValue(_status(r.status)),
      TextCellValue(_source(r)),
      TextCellValue(_lang(r.lang)),
      TextCellValue(at.format(r.createdAt)),
      TextCellValue(day.format(reservationAt(r) ?? r.date)),
      TextCellValue(r.tableIds.map((id) => tables[id]).whereType<String>().join('、')),
      TextCellValue(r.refLabel ?? ''),
    ];
    for (var c = 0; c < values.length; c++) {
      sh.updateCell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: i + 1),
          values[c]);
    }
  }
  return Uint8List.fromList(excel.encode()!);
}

/// 沒選日期＝全部；有選就寫哪天到哪天
String reservationsXlsxName(String store, {DateTime? now, DateTime? from, DateTime? to}) {
  final f = DateFormat('yyyyMMdd');
  return from == null || to == null
      ? '${store}_全部訂位_${f.format(now ?? zgNow())}.xlsx'
      : '${store}_訂位_${f.format(from)}-${f.format(to)}.xlsx';
}
