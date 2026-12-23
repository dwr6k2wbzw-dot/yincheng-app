// #32 POS 營收匯入（三份報告 2026-12-04）：iCHEF「小結／關帳」報表、自己對應欄位
// 數字都是測試用的假資料
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/revenue_import.dart';
import 'package:yincheng_ops/data/revenue_lines.dart';
import 'package:yincheng_ops/services/reservation_xlsx.dart';

const _head = [
  '類型',
  '操作完成時間',
  '營業淨額',
  '總折扣／折讓金額',
  '發票張數',
  '現金(現金支付模組)期間系統營收',
  '信用卡(信用卡支付模組)期間系統營收',
  'AE(美國運通支付模組)期間系統營收',
  'LINE Pay(LINE Pay支付模組)期間系統營收',
];

void main() {
  group('iCHEF 關帳報表', () {
    final cells = <List<String>>[
      ['iCHEF 小結／關帳報表'], // 標題列（表頭不在第一列也認得）
      _head,
      ['小結', '2026/11/10 20:00:00', '9000', '0', '5', '3000', '6000', '0', '0'],
      [
        '關帳',
        '2026/11/10 23:58:01',
        '22384',
        '120',
        '20',
        '6000',
        '14000',
        '1384',
        '1000'
      ],
      [
        '關帳',
        '2026/11/12 01:30:00',
        '5000',
        '0',
        '4',
        '2000',
        '3000',
        '0',
        '0'
      ], // 凌晨關帳＝前一天（11/11）
      [
        '關帳',
        '2026/11/11 22:00:00',
        '1000',
        '0',
        '1',
        '1000',
        '0',
        '0',
        '0'
      ], // 11/11 第二次關帳
      ['', '', '', '', '', '', '', '', ''],
    ];

    test('認得出來', () {
      expect(isIchefCloseReport(cells), isTrue);
      expect(
          isIchefCloseReport([
            ['日期', '現金', '刷卡']
          ]),
          isFalse);
    });

    test('只算關帳；凌晨 6 點前關帳算前一天；同一天關帳兩次加總；AE 分開、其他付款算現金', () {
      final t = readIchefCloseReport(cells, saleKey: 'drinks_revenue');
      expect(t.problem, isNull);
      expect(t.rows.map((r) => r.date), ['2026-11-10', '2026-11-11']);
      final d10 = t.rows[0];
      expect(d10.v('cash'), '7000', reason: '現金 6000＋LINE Pay 1000');
      expect(d10.v('credit_card'), '14000');
      expect(d10.v('amex'), '1384');
      expect(d10.v('drinks_revenue'), '22384');
      expect(d10.v('note'), '');
      final d11 = t.rows[1];
      expect(d11.v('cash'), '3000');
      expect(d11.v('credit_card'), '3000');
      expect(d11.v('drinks_revenue'), '6000');
      expect(d11.v('note'), contains('關帳 2 次'));
      expect(d11.toJson().containsKey('guests'), isFalse, reason: '報表沒有來客數，不送');
    });

    test('營業淨額可以記在餐食', () {
      final t = readIchefCloseReport(cells, saleKey: 'food_revenue');
      expect(t.rows.first.v('food_revenue'), '22384');
      expect(t.rows.first.values.containsKey('drinks_revenue'), isFalse);
    });

    test('用自己分類的店：刷卡、AE 記在刷卡類；LINE Pay 不再算現金（沒有行動支付就記在刷卡類，ops 0282）', () {
      const lines = RevenueLineSet([
        RevenueLine(
            id: 'p1', kind: 'pay', name: '現金', bucket: 'cash', sortOrder: 1),
        RevenueLine(
            id: 'p2', kind: 'pay', name: '刷卡', bucket: 'card', sortOrder: 2),
        RevenueLine(
            id: 's1', kind: 'sale', name: '飲品', bucket: 'drink', sortOrder: 3),
      ]);
      final t = readIchefCloseReport(cells, lines: lines, saleKey: 'sale:s1');
      expect(t.problem, isNull);
      expect(t.rows.first.toJson()['lines'],
          {'p1': '6000', 'p2': '16384', 's1': '22384'});
    });

    test('用自己分類的店有行動支付：LINE Pay 記在行動支付（ops 0282）', () {
      const lines = RevenueLineSet([
        RevenueLine(
            id: 'p1', kind: 'pay', name: '現金', bucket: 'cash', sortOrder: 1),
        RevenueLine(
            id: 'p2', kind: 'pay', name: '信用卡', bucket: 'card', sortOrder: 2),
        RevenueLine(
            id: 'p3', kind: 'pay', name: '行動支付', bucket: 'card', sortOrder: 3),
        RevenueLine(
            id: 's1', kind: 'sale', name: '飲品', bucket: 'drink', sortOrder: 4),
      ]);
      final t = readIchefCloseReport(cells, lines: lines, saleKey: 'sale:s1');
      expect(t.problem, isNull);
      expect(t.rows.first.toJson()['lines'],
          {'p1': '6000', 'p2': '15384', 'p3': '1000', 's1': '22384'});
      expect(t.rows[1].toJson()['lines'], {'p1': '3000', 'p2': '3000', 's1': '6000'},
          reason: '這天 LINE Pay 是 0，不送');
    });

    test('收款方式只有現金：信用卡、AE、LINE Pay 列出來請老闆選，選了才讀（ops 0282）', () {
      const lines = RevenueLineSet([
        RevenueLine(id: 'p1', kind: 'pay', name: '現金', bucket: 'cash'),
        RevenueLine(id: 's1', kind: 'sale', name: '飲品', bucket: 'drink'),
      ]);
      final t = readIchefCloseReport(cells, lines: lines, saleKey: 'sale:s1');
      expect(t.rows, isEmpty);
      expect(t.needsPayMap, isTrue);
      expect(t.problem, contains('付款方式'));
      expect({for (final u in t.payMethods) u.name: u.lineId},
          {'現金': 'p1', '信用卡': null, 'AE': null, 'LINE Pay': null});
      final ok = readIchefCloseReport(cells,
          lines: lines,
          saleKey: 'sale:s1',
          payMap: {'信用卡': 'p1', 'ae': 'p1', 'linepay': 'p1'});
      expect(ok.problem, isNull);
      expect(ok.rows.first.toJson()['lines'], {'p1': '22384', 's1': '22384'});
    });

    test('沒有使用中的收款方式：說清楚', () {
      const lines = RevenueLineSet([
        RevenueLine(id: 'p1', kind: 'pay', name: '現金', bucket: 'cash', active: false),
        RevenueLine(id: 's1', kind: 'sale', name: '飲品', bucket: 'drink'),
      ]);
      expect(
          readIchefCloseReport(cells, lines: lines, saleKey: 'sale:s1').problem,
          contains('收款方式'));
    });

    test('Excel 的日期時間序號也看得懂（凌晨照樣算前一天）', () {
      // 46338.0625 ＝ 2026/11/12 01:30
      final t = readIchefCloseReport([
        _head,
        ['關帳', '46338.0625', '5000', '0', '4', '2000', '3000', '0', '0'],
      ], saleKey: 'drinks_revenue');
      expect(t.rows.single.date, '2026-11-11');
    });

    test('金額看不懂：那一天整天先不匯入、列出原因，其他天照讀（Codex P2）', () {
      final t = readIchefCloseReport([
        _head,
        ['關帳', '2026/11/10 23:00:00', '22384', '0', '20', '6000', '14000', '1384', '1000'],
        ['關帳', '2026/11/11 22:00:00', '1000', '0', '1', '1000', '0', '0', '0'],
        ['關帳', '2026/11/11 23:30:00', '兩千', '0', '1', '2000', '0', '0', '0'],
        ['關帳', '2026/11/12 23:00:00', '3000', '0', '1', '2000', '1000', 'abc', '0'],
      ], saleKey: 'drinks_revenue');
      expect([for (final r in t.rows) r.date], ['2026-11-10']);
      expect(t.skipped.map((e) => e.text).join('\n'), allOf(contains('營業淨額「兩千」'), contains('2026-11-11'), contains('「abc」')));
    });

    test('不存在的日期、時間或後面多了字：不收，不會跑到別天（Codex P2）', () {
      final t = readIchefCloseReport([
        _head,
        ['關帳', '2026/11/31 23:00:00', '1000', '0', '1', '1000', '0', '0', '0'],
        ['關帳', '2026/11/10 25:00:00', '1000', '0', '1', '1000', '0', '0', '0'],
        ['關帳', '2026/11/10 23:00:00 x', '1000', '0', '1', '1000', '0', '0', '0'],
        ['關帳', '2026/11/10 23:00:00', '2000', '0', '1', '2000', '0', '0', '0'],
      ], saleKey: 'drinks_revenue');
      expect([for (final r in t.rows) r.date], ['2026-11-10']);
      expect(t.rows.single.values['drinks_revenue'], '2000');
      expect(t.skipped, hasLength(3));
    });

    test('Excel 序號算到秒：05:59:40 關帳還是前一天（Codex P2）', () {
      // 46338.2497685185 ＝ 2026/11/12 05:59:40
      final t = readIchefCloseReport([
        _head,
        ['關帳', '46338.2497685185', '5000', '0', '4', '5000', '0', '0', '0'],
      ], saleKey: 'drinks_revenue');
      expect(t.rows.single.date, '2026-11-11');
    });

    test('Excel 日期時間格：半夜 00:00:00、05:59:59 關帳都算前一天（讀到秒，Codex P2）', () {
      final x = Excel.createExcel();
      final sh = x[x.getDefaultSheet()!];
      sh.appendRow([for (final h in _head) TextCellValue(h)]);
      for (final (hh, mm, ss, net) in [(0, 0, 0, '1000'), (5, 59, 59, '2000'), (6, 0, 0, '4000')]) {
        sh.appendRow([
          TextCellValue('關帳'),
          DateTimeCellValue(year: 2026, month: 11, day: 12, hour: hh, minute: mm, second: ss),
          TextCellValue(net), TextCellValue('0'), TextCellValue('1'), TextCellValue(net),
          TextCellValue('0'), TextCellValue('0'), TextCellValue('0'),
        ]);
      }
      final bytes = Uint8List.fromList(x.encode()!);
      final cells = readXlsxCells(bytes, accept: isIchefCloseReport, fullTime: true).cells;
      final t = readIchefCloseReport(cells, saleKey: 'drinks_revenue');
      expect({for (final r in t.rows) r.date: r.values['drinks_revenue']}, {'2026-11-11': '3000', '2026-11-12': '4000'});
    });

    test('只有小結：說沒有關帳紀錄', () {
      final t = readIchefCloseReport([
        _head,
        [
          '小結',
          '2026/11/10 20:00:00',
          '9000',
          '0',
          '5',
          '3000',
          '6000',
          '0',
          '0'
        ],
      ], saleKey: 'drinks_revenue');
      expect(t.rows, isEmpty);
      expect(t.problem, contains('關帳'));
    });
  });

  group('自己對應欄位', () {
    final cells = <List<String>>[
      ['舊系統匯出'],
      ['營業日期', '收現', '刷卡金額', '客人', '總計', '說明'],
      ['2026/10/1', '3,000', '5,000', '10', '8000', '下雨'],
      ['2026/10/2', '2,000', '4,000', '8', '6000', ''],
    ];

    test('自動讀看不懂（「收現」「刷卡金額」不認得）', () {
      expect(readRevenueTable(cells).problem, contains('自己對應欄位'));
    });

    test('猜表頭在字最多的那一列', () {
      expect(guessHeaderRow(cells), 1);
    });

    test('照選的欄位讀；沒選的欄位不要', () {
      final t = readRevenueTable(cells,
          mapping: const RevenueColumnMap(1, {
            0: 'date',
            1: 'cash',
            2: 'credit_card',
            3: 'guests',
            5: 'note'
          }));
      expect(t.problem, isNull);
      expect(t.rows.map((r) => r.date), ['2026-10-01', '2026-10-02']);
      expect(t.rows.first.v('cash'), '3000');
      expect(t.rows.first.v('credit_card'), '5000');
      expect(t.rows.first.v('guests'), '10');
      expect(t.rows.first.v('note'), '下雨');
      expect(t.rows.first.values.containsKey('drinks_revenue'), isFalse);
    });

    test('沒選日期、沒選金額、同一項選兩欄：說原因', () {
      expect(
          readRevenueTable(cells,
              mapping: const RevenueColumnMap(1, {1: 'cash'})).problem,
          contains('日期'));
      expect(
          readRevenueTable(cells,
                  mapping: const RevenueColumnMap(1, {0: 'date', 5: 'note'}))
              .problem,
          contains('金額'));
      expect(
          readRevenueTable(cells,
              mapping: const RevenueColumnMap(
                  1, {0: 'date', 1: 'cash', 3: 'guests', 4: 'guests'})).problem,
          contains('兩欄'));
      // 金額可以好幾欄選同一個（LINE Pay、街口都記在行動支付），加起來
      final sum = readRevenueTable(cells,
          mapping: const RevenueColumnMap(1, {0: 'date', 1: 'cash', 2: 'cash'}));
      expect([for (final r in sum.rows) r.v('cash')], ['8000', '6000']);
      expect(sum.info.unused, ['客人', '總計', '說明'], reason: '沒選的列出來');
    });

    test('可以選的項目照範本順序；用自己分類的店照自己的分類', () {
      expect(revenueImportTargets(multi: false).map((t) => t.$2).take(4),
          ['日期', '來客數', '現金', '刷卡']);
      expect(revenueImportTargets(multi: true).map((t) => t.$1),
          containsAll(['coffee_revenue', 'ramen_revenue']));
      const lines = RevenueLineSet([
        RevenueLine(id: 'p1', kind: 'pay', name: '現金', bucket: 'cash'),
        RevenueLine(id: 's1', kind: 'sale', name: '飲品', bucket: 'drink'),
      ]);
      expect(revenueImportTargets(multi: false, lines: lines).map((t) => t.$1),
          ['date', 'guests', 'pay:p1', 'sale:s1', 'refund', 'note']);
    });
  });
}
