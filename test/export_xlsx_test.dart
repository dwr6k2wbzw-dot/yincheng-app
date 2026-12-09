// 匯出資料（公版，交辦任務 BILLING-01、條款第 7 條，2026-12-04）：進貨明細、班表的 Excel
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/services/export_xlsx.dart';

String? _cell(Sheet sh, int c, int r) {
  final v =
      sh.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r)).value;
  return switch (v) {
    null => null,
    TextCellValue(:final value) => value.text,
    IntCellValue(:final value) => '$value',
    DoubleCellValue(:final value) => '$value',
    _ => v.toString(),
  };
}

void main() {
  test('進貨明細：新的在上面、類別用名稱、付款方式與是否計入寫成中文', () {
    final rows = [
      Purchase(
          id: 'a',
          purchaseDate: DateTime(2026, 11, 3),
          categoryCode: 'c1',
          supplierName: '示範乳品行',
          amount: 1680,
          paidBy: 'vendor',
          reconciled: true,
          source: 'app'),
      Purchase(
          id: 'b',
          purchaseDate: DateTime(2026, 11, 20),
          categoryCode: 'c2',
          memo: '外帶杯',
          amount: 980.5,
          paidBy: 'petty_cash',
          reconciled: false,
          source: 'app',
          supersededBy: 'x'),
    ];
    final x = Excel.decodeBytes(
        buildPurchasesXlsx(rows, (c) => {'c1': '乳品', 'c2': '包材耗材'}[c] ?? c));
    final sh = x['進貨'];
    expect([for (var c = 0; c < 9; c++) _cell(sh, c, 0)],
        ['日期', '類別', '廠商', '摘要', '金額', '付款方式', '已核銷', '沒單據', '計入']);
    expect([for (var c = 0; c < 9; c++) _cell(sh, c, 1)],
        ['2026-11-20', '包材耗材', '', '外帶杯', '980.5', '零用金', '', '', '否']);
    expect([for (var c = 0; c < 9; c++) _cell(sh, c, 2)],
        ['2026-11-03', '乳品', '示範乳品行', '', '1680', '月結', '是', '', '是']);
  });

  test('班表：一個月一頁，一個人一列、一天一欄', () {
    ShiftMonth month(DateTime m, Map<String, Map<int, String>> marks) =>
        ShiftMonth(
            m,
            [
              ShiftPerson(id: 'p1', name: '小明', kind: 'full'),
              ShiftPerson(id: 'p2', name: '阿樂', kind: 'part', active: false)
            ],
            marks,
            const {},
            const {},
            const []);
    final x = Excel.decodeBytes(buildShiftsXlsx([
      month(DateTime(2026, 11), {
        'p1': {1: 'V', 2: '休'}
      }),
      month(DateTime(2026, 12), {
        'p1': {31: '指休'},
        'p2': {3: '18:00-01:30'}
      }),
    ]));
    expect(x.tables.keys, ['2026-11', '2026-12']);
    final nov = x['2026-11'];
    expect(_cell(nov, 0, 0), '人員');
    expect(_cell(nov, 30, 0), '30'); // 11 月 30 天
    expect([_cell(nov, 0, 1), _cell(nov, 1, 1), _cell(nov, 2, 1)],
        ['小明', 'V', '休']);
    expect(_cell(nov, 0, 2), isNull, reason: '停用又沒排班的人不列');
    final dec = x['2026-12'];
    expect(_cell(dec, 31, 1), '指休');
    expect([_cell(dec, 0, 2), _cell(dec, 3, 2)], ['阿樂', '18:00-01:30'],
        reason: '停用但這個月有排班的人照列');
  });
}
