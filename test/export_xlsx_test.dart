// 匯出資料（公版，交辦任務 BILLING-01、條款第 7 條，2026-12-04）：進貨明細、帳務、班表的 Excel
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/cash_source.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/purchase_export.dart';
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
  List<String?> row(Sheet sh, int r, int n) => [for (var c = 0; c < n; c++) _cell(sh, c, r)];

  Purchase buy(String id, DateTime d, String cat, double amount,
          {String? vendor, String? slip, String? memo, String paidBy = 'vendor', bool done = false, String? by, bool next = false}) =>
      Purchase(
          id: id,
          purchaseDate: d,
          categoryCode: cat,
          supplierName: vendor,
          vendorSlipNo: slip,
          memo: memo,
          amount: amount,
          paidBy: paidBy,
          reconciled: done,
          source: 'app',
          supersededBy: by,
          nextMonth: next);

  test('進貨明細：銷貨單號、進項發票、成本月份都寫出來；被取代的不列（第 6 批 C-14）', () {
    final x = Excel.decodeBytes(buildPurchasesXlsx(
        PurchaseExport([
          buy('a', DateTime(2026, 11, 3), 'c1', 1680, vendor: '示範乳品行', slip: '0012', done: true),
          buy('b', DateTime(2026, 11, 20), 'c2', 980.5, memo: '外帶杯', paidBy: 'petty_cash'),
          buy('c', DateTime(2026, 11, 25), 'c1', 2100, vendor: '示範乳品行', next: true),
          buy('dup', DateTime(2026, 11, 26), 'c1', 999, by: 'a'),
        ], invoices: {
          'a',
          'c'
        }, cash: {
          'b': CashSource(CashFrom.staff, personId: 'p', person: '小安', repaidOn: DateTime(2026, 12, 2)),
        }),
        (c) => {'c1': '乳品', 'c2': '包材耗材'}[c] ?? c,
        order: const ['c2', 'c1']));
    expect(x.tables.keys, ['進貨', '每月合計']);
    final sh = x['進貨'];
    expect(row(sh, 0, 13), ['日期', '類別', '廠商', '銷貨單號', '填表人／請款人', '金額', '付款方式', '現金從哪裡來', '已核銷', '有進項發票', '進項稅額', '沒單據', '成本算在']);
    expect(row(sh, 1, 13), ['2026-11-25', '乳品', '示範乳品行', null, null, '2100', '月結', null, null, '是', '100', null, '2026-12']);
    expect(row(sh, 2, 13), ['2026-11-20', '包材耗材', null, null, '外帶杯', '980.5', '現金', '小安先墊，2026-12-02 還', null, null, null, null, '2026-11']);
    expect(row(sh, 3, 13), ['2026-11-03', '乳品', '示範乳品行', '0012', null, '1680', '月結', null, '是', '是', '80', null, '2026-11']);
    expect(sh.maxRows, 4);
    final m = x['每月合計'];
    expect(row(m, 0, 4), ['類別', '2026-11', '2026-12', '合計']);
    expect(row(m, 1, 4), ['包材耗材', '980.5', null, '980.5']);
    expect(row(m, 2, 4), ['乳品', '1680', '2100', '3780']);
    expect(row(m, 3, 4), ['合計', '2660.5', '2100', '4760.5']);
  });

  test('帳務：支出一個月一個月列、待匯款不寫員工帳號、店長只有廠商資料（第 6 批 C-33）', () {
    const vendor = VendorContact(id: 'v', kind: 'monthly', name: '示範酒商', items: '基酒', contact: '0900', bank: '示範銀行', account: '000111', billingDay: '月底結');
    final x = Excel.decodeBytes(buildLedgerXlsx(
      months: [
        LedgerMonth(DateTime(2026, 11), const FixedCosts(rent: 60000), [
          ExpenseItem(id: 'e', name: '修冷氣', category: 'misc', amount: 3150, accountId: 'a1', inputInvoice: true, note: '換壓縮機'),
        ]),
      ],
      recurring: [
        RecurringExpenseItem(id: 'r', name: '網路費', category: 'misc', amount: 1299),
        RecurringExpenseItem(id: 'r2', name: '保全', category: 'misc', amount: 0, amountsFrom: {DateTime(2026, 12): 800}),
      ],
      accounts: const [PlAccount(id: 'a1', name: '修繕', category: 'misc')],
      payables: [
        (DateTime(2026, 11), PayableItem(key: 's', kind: 'salary', name: '小安', amount: 32000, dueDate: DateTime(2026, 12, 5), bank: '不要出現', account: '不要出現')),
        // 其他支出「列入薪資」的（ops 0381）：不是員工，種類寫得出來、收款帳號照填的
        (DateTime(2026, 11), PayableItem(key: 'exp:9', kind: 'salary', name: '活動支援', detail: '其他支出・11 月', amount: 6000, dueDate: DateTime(2026, 12, 5), payee: '小林', bank: '玉山 808', account: '000222')),
        (
          DateTime(2026, 11),
          PayableItem(key: 'v', kind: 'vendor', name: '示範酒商', amount: 8000, dueDate: DateTime(2026, 12, 10), bank: '示範銀行', account: '000111', paid: true, paidAt: DateTime(2026, 12, 9), paidAmount: 8000)
        ),
      ],
      vendors: const [vendor],
      petty: PettyCash(used: true, rows: [PettyRow(id: 'p', kind: 'in', day: DateTime(2026, 11, 2), amount: 5000, fromDrawer: true, by: '老闆')]),
    ));
    expect(x.tables.keys, ['支出', '待匯款', '廠商資料', '零用金']);
    final a = x['支出'];
    expect([for (var r = 1; r < a.maxRows; r++) row(a, r, 8)], [
      ['2026-11', '房租', '房租', '租金', null, '60000', null, null],
      ['2026-11', '每月固定', '網路費', '雜項', null, '1299', null, null],
      ['2026-11', '其他支出', '修冷氣', '雜項', '修繕', '3150', '是', '換壓縮機'],
    ]);
    final b = x['待匯款'];
    expect(row(b, 1, 12), ['2026-11', '員工薪資', '小安', null, '32000', '2026-12-05', null, null, null, null, null, null]);
    expect(row(b, 2, 12), ['2026-11', '薪資（其他支出）', '活動支援', '其他支出・11 月', '6000', '2026-12-05', '小林', '玉山 808', '000222', null, null, null]);
    expect(row(b, 3, 12), ['2026-11', '月結廠商', '示範酒商', null, '8000', '2026-12-10', null, '示範銀行', '000111', '是', '2026-12-09', '8000']);
    expect(row(x['廠商資料'], 1, 7), ['示範酒商', '月結廠商', '基酒', '0900', '示範銀行', '000111', '月底結']);
    expect(row(x['零用金'], 1, 5), ['2026-11-02', '放進去', '5000', '從收銀機拿', '老闆']);
    final manager = Excel.decodeBytes(buildLedgerXlsx(vendors: const [vendor]));
    expect(manager.tables.keys, ['廠商資料']);
    // 開了帳務的正職、會計看不到廠商資料：沒有那一頁（原本留一頁空的，像沒有廠商）
    expect(Excel.decodeBytes(buildLedgerXlsx(months: const [], payables: const [])).tables.keys, ['支出', '待匯款']);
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
