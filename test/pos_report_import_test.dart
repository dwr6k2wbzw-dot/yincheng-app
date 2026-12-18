// POS 報表上傳（老闆 2026-12-17「先做報表上傳」）：Eats365、肚肚、其他 POS 的交易明細或每日報表
// 數字都是測試用的假資料；欄名照各家說明文件整理，還沒用真的檔案核對
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/pos_report_import.dart';
import 'package:yincheng_ops/data/revenue_import.dart';
import 'package:yincheng_ops/data/revenue_lines.dart';

final _now = DateTime(2026, 12, 17, 15, 0); // 12/17 下午：今天還在營業

void main() {
  group('Eats365 交易報表（一筆訂單一列）', () {
    final cells = <List<String>>[
      ['Eats365 Transaction Report'],
      [
        'Order Number',
        'Order Status',
        'Created Time',
        'Number of Customers',
        'Payment Method',
        'Net Sales (NT\$)'
      ],
      ['A001', 'Completed', '2026-12-10 19:05:00', '2', 'Cash', '1,200'],
      ['A002', 'Completed', '2026-12-10 21:30:00', '4', 'Visa', '3,000'],
      ['A003', 'Voided', '2026-12-10 22:00:00', '2', 'Cash', '800'],
      [
        'A004',
        'Completed',
        '2026-12-11 01:20:00',
        '2',
        'AMEX',
        '1,500'
      ], // 凌晨＝12/10
      ['A005', 'Refunded', '2026-12-11 20:00:00', '1', 'Cash', '(300)'],
      ['A006', 'Completed', '2026-12-11 20:10:00', '3', 'LINE Pay', '900'],
      [
        'A007',
        'Completed',
        '2026-12-17 12:00:00',
        '2',
        'Cash',
        '500'
      ], // 今天，還沒打烊
      ['', '', '', '', 'Total', '7,600'],
    ];

    test('認得是 Eats365', () {
      expect(detectPos(cells), PosSource.eats365);
      expect(posReportHeader(cells), 1);
    });

    test('照營業日加總；作廢、退款不算；凌晨算前一天；AE、刷卡、其他分開；今天先不匯入', () {
      final r = readPosReport(cells,
          saleKey: 'food_revenue', now: _now, source: 'Eats365');
      final t = r.table;
      expect(t.problem, isNull);
      expect([for (final x in t.rows) x.date], ['2026-12-10', '2026-12-11']);
      final d10 = t.rows[0];
      expect(d10.v('cash'), '1200');
      expect(d10.v('credit_card'), '3000');
      expect(d10.v('amex'), '1500');
      expect(d10.v('food_revenue'), '5700');
      expect(d10.v('guests'), '8');
      expect(d10.v('note'), contains('3 筆訂單'));
      final d11 = t.rows[1];
      expect(d11.v('cash'), '900', reason: 'LINE Pay 算一般收款');
      expect(d11.v('food_revenue'), '900');
      expect(r.heldToday, '2026-12-17');
      expect(r.notes.join('\n'), allOf(contains('2 筆'), contains('前一天')));
      expect(t.skipped.single.text, contains('今天'));
    });

    test('今天已經打烊：一起匯入', () {
      final r = readPosReport(cells,
          saleKey: 'food_revenue', now: _now, includeToday: true);
      expect([for (final x in r.table.rows) x.date], contains('2026-12-17'));
      expect(r.heldToday, isNull);
    });

    test('凌晨 3 點還沒過換日：今天＝前一天，前一天的訂單先不匯入', () {
      final r = readPosReport(cells,
          saleKey: 'food_revenue', now: DateTime(2026, 12, 11, 3, 0));
      expect(r.heldToday, '2026-12-10');
      expect([for (final x in r.table.rows) x.date],
          isNot(contains('2026-12-10')));
    });

    test('用自己分類的店：刷卡、AE 記在刷卡類，其他記在一般收款', () {
      const lines = RevenueLineSet([
        RevenueLine(
            id: 'p1', kind: 'pay', name: '現金', bucket: 'cash', sortOrder: 1),
        RevenueLine(
            id: 'p2', kind: 'pay', name: '刷卡', bucket: 'card', sortOrder: 2),
        RevenueLine(
            id: 's1', kind: 'sale', name: '餐點', bucket: 'food', sortOrder: 3),
      ]);
      final t =
          readPosReport(cells, lines: lines, saleKey: 'sale:s1', now: _now)
              .table;
      expect(t.rows.first.toJson()['lines'],
          {'p1': '1200', 'p2': '4500', 's1': '5700'});
      expect(t.rows.first.toJson()['guests'], '8');
    });
  });

  group('肚肚（中文欄名）', () {
    test('一張訂單分兩種付款：收款照付款金額加，營業額、來客只算一次', () {
      final cells = <List<String>>[
        ['肚肚 交易紀錄'],
        ['訂單編號', '結帳時間', '訂單狀態', '人數', '訂單金額', '付款方式', '付款金額'],
        ['D1', '2026/12/12 下午 07:30:00', '已完成', '2', '2,000', '現金', '500'],
        ['D1', '2026/12/12 下午 07:30:00', '已完成', '2', '2,000', '信用卡', '1,500'],
        ['D2', '2026/12/12 下午 09:00:00', '已取消', '3', '1,000', '現金', '1,000'],
        ['D3', '2026/12/12 晚上 10:00:00', '已完成', '1', '600', '街口支付', '600'],
      ];
      expect(detectPos(cells), PosSource.dudoo);
      final r = readPosReport(cells, saleKey: 'drinks_revenue', now: _now);
      final d = r.table.rows.single;
      expect(d.date, '2026-12-12');
      expect(d.v('cash'), '1100');
      expect(d.v('credit_card'), '1500');
      expect(d.v('drinks_revenue'), '2600');
      expect(d.v('guests'), '3');
      expect(d.v('note'), contains('2 筆訂單'));
    });

    test('每日營業報表（一天一列、一種付款一欄）：今天的也照讀（不是明細）', () {
      final cells = <List<String>>[
        ['營業日', '營業額', '來客數', '現金', '信用卡', 'LINE Pay', '美國運通'],
        ['2026/12/15', '10,000', '20', '4,000', '5,000', '500', '500'],
        ['2026/12/16', '8,000', '15', '8,000', '0', '-', ''],
        ['合計', '18,000', '35', '12,000', '5,000', '500', '500'],
      ];
      expect(readRevenueTable(cells).problem, isNotNull,
          reason: '範本的讀法看不懂「營業額」');
      final r = readPosReport(cells, saleKey: 'food_revenue', now: _now);
      final t = r.table;
      expect(t.problem, isNull);
      expect(r.perOrder, isFalse);
      expect([for (final x in t.rows) x.date], ['2026-12-15', '2026-12-16']);
      expect(t.rows[0].v('cash'), '4500');
      expect(t.rows[0].v('credit_card'), '5000');
      expect(t.rows[0].v('amex'), '500');
      expect(t.rows[0].v('food_revenue'), '10000');
      expect(t.rows[0].v('guests'), '20');
      expect(t.rows[0].v('note'), '');
      expect(r.notes.join(), isNot(contains('前一天')), reason: '營業日已經算好，不再推');
    });
  });

  group('其他', () {
    test('沒有付款方式：收款記在現金並說明；沒有來客數也說', () {
      final r = readPosReport([
        ['日期', '金額'],
        ['2026-12-01 20:00', '1000'],
        ['2026-12-01 21:00', '500'],
      ], saleKey: 'food_revenue', now: _now);
      expect(r.table.rows.single.v('cash'), '1500');
      expect(r.notes.join('\n'), allOf(contains('沒有付款方式'), contains('沒有來客數')));
    });

    test('同一張訂單重複出現（金額、付款都一樣）只算一次', () {
      final r = readPosReport([
        ['Order No.', 'Date', 'Payment', 'Total'],
        ['X1', '2026-12-01 20:00', 'Cash', '1000'],
        ['X1', '2026-12-01 20:00', 'Cash', '1000'],
        ['X2', '2026-12-01 21:00', 'Credit Card', '500'],
      ], saleKey: 'food_revenue', now: _now);
      final d = r.table.rows.single;
      expect(d.v('cash'), '1000');
      expect(d.v('credit_card'), '500');
      expect(r.notes.join(), contains('重複'));
    });

    test('金額看不懂：那一天整天先不匯入，其他天照讀', () {
      final r = readPosReport([
        ['日期', '付款方式', '金額'],
        ['2026-12-01 20:00', '現金', '1000'],
        ['2026-12-02 20:00', '現金', '兩千'],
        ['2026-12-02 21:00', '現金', '500'],
      ], saleKey: 'food_revenue', now: _now);
      expect([for (final x in r.table.rows) x.date], ['2026-12-01']);
      expect(r.table.skipped.first.text, contains('兩千'));
    });

    test('只有今天的訂單：說今天打烊後再匯入', () {
      final r = readPosReport([
        ['日期', '付款方式', '金額'],
        ['2026-12-17 12:00', '現金', '1000'],
        ['2026-12-17 13:00', '現金', '500'],
      ], saleKey: 'food_revenue', now: _now);
      expect(r.table.rows, isEmpty);
      expect(r.table.problem, contains('今天'));
      expect(r.heldToday, '2026-12-17');
    });

    test('沒有日期或金額的表：不是 POS 報表', () {
      expect(
          posReportHeader([
            ['姓名', '電話'],
            ['王小明', '0912'],
          ]),
          isNull);
    });

    test('時間的各種寫法', () {
      expect(posCellTime('2026/12/12 下午 07:30:00')!.$1,
          DateTime(2026, 12, 12, 19, 30));
      expect(posCellTime('12/12/2026 7:30 PM')!.$1,
          DateTime(2026, 12, 12, 19, 30));
      expect(posCellTime('2026-12-12T19:30:00+08:00')!.$1,
          DateTime(2026, 12, 12, 19, 30));
      // GPT CR-AC-23：寫了時區的換成台灣時間
      expect(posCellTime('2026-11-30T23:30:00Z')!.$1, DateTime(2026, 12, 1, 7, 30));
      expect(posCellTime('2026-11-30T15:30:00.123+00:00')!.$1, DateTime(2026, 11, 30, 23, 30));
      expect(posCellTime('2026-12-01T01:00:00+0900')!.$1, DateTime(2026, 12, 1, 0, 0));
      expect(posCellTime('2026-12-12')!.$2, isFalse);
      expect(posCellTime('2026-11-31 10:00'), isNull);
      expect(posCellTime('上午 12:10 2026/12/12'), isNull);
    });

    test('括號負數、全形減號', () {
      expect(normMoney('(1,234)'), '-1234');
      expect(normMoney('NT\$ (300.00)'), '-300');
      expect(normMoney('－200'), '-200');
      expect(normMoney('-'), '');
    });
  });

  group('Codex 找到的', () {
    test('有付款方式欄、沒有金額欄，只有現金、刷卡欄：照各欄加', () {
      final r = readPosReport([
        ['日期', '付款方式', '現金', '信用卡'],
        ['2026-12-12', '現金', '1000', '0'],
        ['2026-12-12', '信用卡', '0', '600'],
      ], saleKey: 'drink', now: DateTime(2026, 12, 17, 12));
      expect(r.table.problem, isNull);
      final j = r.table.rows.single.toJson().toString();
      expect(j, contains('1000'));
      expect(j, contains('600'));
      expect(j, contains('1600'));
    });

    test('「信用卡（手續費）」「Card (Fee)」也不算收款', () {
      final r = readPosReport([
        ['日期', '信用卡', '信用卡（手續費）', 'Card (Fee)'],
        ['2026/12/10', '1000', '20', '20'],
      ], saleKey: 'drink', now: DateTime(2026, 12, 17, 12));
      expect(r.table.problem, isNull);
      final j = r.table.rows.single.toJson().toString();
      expect(j, contains('1000'));
      expect(j, isNot(contains('1020')));
      expect(j, isNot(contains('1040')));
    });

    test('拆單付款又有訂單金額：營業額只算一次', () {
      final r = readPosReport([
        ['訂單編號', '日期', '訂單金額', '現金', '信用卡'],
        ['A1', '2026/12/10', '1000', '400', '0'],
        ['A1', '2026/12/10', '1000', '0', '600'],
      ], saleKey: 'drink', now: DateTime(2026, 12, 17, 12));
      expect(r.table.problem, isNull);
      final j = r.table.rows.single.toJson().toString();
      expect(j, isNot(contains('2000')));
      expect(j, contains('1000'));
    });

    test('時間欄寫「上午 02:10:00」「2:10 AM」：照換日時間算前一天', () {
      for (final t in ['上午 02:10:00', '2:10 AM', '下午 07:30']) {
        final r = readPosReport([
          ['日期', '結帳時間', '金額'],
          ['2026/12/13', t, '500'],
        ], saleKey: 'drink', now: DateTime(2026, 12, 17, 12));
        expect(r.table.problem, isNull, reason: t);
        expect(r.table.rows.single.date,
            t == '下午 07:30' ? '2026-12-13' : '2026-12-12',
            reason: t);
      }
    });

    test('同一張單分成現金、刷卡兩列：兩列都算，不當成重複', () {
      final r = readPosReport([
        ['訂單編號', '日期', '現金', '信用卡'],
        ['A1', '2026/12/10', '400', '0'],
        ['A1', '2026/12/10', '0', '600'],
        ['A1', '2026/12/10', '0', '600'],
      ], saleKey: 'drink', now: DateTime(2026, 12, 17, 12));
      expect(r.table.problem, isNull);
      final row = r.table.rows.single;
      expect(row.toJson().toString(), contains('400'));
      expect(row.toJson().toString(), contains('600'));
      expect(row.toJson().toString(), isNot(contains('1200')));
    });

    test('日期欄寫到幾點的報表要走 POS 讀法（範本讀法會丟掉時間）', () {
      expect(
          posReportHasTimes([
            ['日期', '現金'],
            ['2026-12-17 12:00', '1000'],
          ]),
          isTrue);
      expect(
          posReportHasTimes([
            ['日期', '現金'],
            ['2026-12-16', '1000'],
          ]),
          isFalse);
    });

    test('日期、結帳時間分兩欄：用有日期的那欄，接上時間分營業日', () {
      final cells = <List<String>>[
        ['單號', '日期', '結帳時間', '付款方式', '金額'],
        ['A1', '2026/12/12', '19:30:00', '現金', '1,000'],
        ['A2', '2026/12/13', '02:10:00', '信用卡', '2,000'], // 凌晨＝12/12
        ['A3', '2026/12/13', '20:00:00', '現金', '500'],
      ];
      final t = readPosReport(cells, saleKey: 'food_revenue', now: _now).table;
      expect(t.problem, isNull);
      expect([for (final x in t.rows) x.date], ['2026-12-12', '2026-12-13']);
      expect(t.rows[0].v('cash'), '1000');
      expect(t.rows[0].v('credit_card'), '2000');
      expect(t.rows[1].v('cash'), '500');
    });

    test('Excel 的日期格（讀成 00:00:00）加上另外的結帳時間欄：照時間分營業日', () {
      final cells = <List<String>>[
        ['單號', '日期', '結帳時間', '付款方式', '金額'],
        ['A1', '2026-12-12 00:00:00', '19:30:00', '現金', '1,000'],
        ['A2', '2026-12-13 00:00:00', '02:10:00', '信用卡', '2,000'],
        ['A3', '2026-12-13 00:00:00', '20:00:00', '現金', '500'],
      ];
      final t = readPosReport(cells, saleKey: 'food_revenue', now: _now).table;
      expect([for (final x in t.rows) x.date], ['2026-12-12', '2026-12-13']);
      expect(t.rows[0].v('credit_card'), '2000');
    });

    test('只有交易時間和金額、今天只有一筆：照樣先不匯入今天', () {
      final cells = <List<String>>[
        ['交易時間', '金額'],
        ['2026-12-16 20:00', '800'],
        ['2026-12-17 12:00', '1,000'],
      ];
      final r = readPosReport(cells, saleKey: 'food_revenue', now: _now);
      expect(r.heldToday, '2026-12-17');
      expect([for (final x in r.table.rows) x.date], ['2026-12-16']);
    });

    test('一天一列：信用卡手續費不算收款', () {
      final cells = <List<String>>[
        ['營業日期', '現金', '信用卡', '信用卡手續費', '營業淨額'],
        ['2026/12/12', '500', '1,000', '20', '1,500'],
      ];
      final d = readPosReport(cells, saleKey: 'food_revenue', now: _now)
          .table
          .rows
          .single;
      expect(d.v('credit_card'), '1000');
      expect(d.v('cash'), '500');
    });

    test('逐筆：悠遊卡算一般收款，不算刷卡', () {
      final cells = <List<String>>[
        ['Order Number', 'Created Time', 'Payment Method', 'Net Sales'],
        ['C1', '2026-12-12 20:00', 'EasyCard', '300'],
        ['C2', '2026-12-12 20:10', 'Credit Card', '700'],
      ];
      final d = readPosReport(cells, saleKey: 'food_revenue', now: _now)
          .table
          .rows
          .single;
      expect(d.v('cash'), '300');
      expect(d.v('credit_card'), '700');
    });

    test('有付款金額欄：一模一樣的列只算一次，同一張拆兩種付款都算', () {
      final cells = <List<String>>[
        ['訂單編號', '結帳時間', '訂單金額', '付款方式', '付款金額'],
        ['B1', '2026-12-12 20:00', '1,000', '現金', '1,000'],
        ['B1', '2026-12-12 20:00', '1,000', '現金', '1,000'], // 重複
        ['B2', '2026-12-12 21:00', '3,000', '現金', '1,000'],
        ['B2', '2026-12-12 21:00', '3,000', 'Visa', '2,000'], // 拆付款
      ];
      final r = readPosReport(cells, saleKey: 'food_revenue', now: _now);
      final d = r.table.rows.single;
      expect(d.v('food_revenue'), '4000');
      expect(d.v('cash'), '2000');
      expect(d.v('credit_card'), '2000');
      expect(r.notes, contains('重複出現的 1 列只算一次'));
    });
  });
}
