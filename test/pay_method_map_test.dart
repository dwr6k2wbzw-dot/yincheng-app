// 必修 #6（ops 0282）：匯入營收時 POS 報表的付款方式對到店自己的收款方式。
// 以前 LINE Pay、街口、Uber Eats、foodpanda、禮券…全部算現金；用自己分類的店改成照名字、類別對，對不到的請老闆選一次。
// 隱城、小城外（固定欄位）照舊。數字都是測試用的假資料。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/pay_method_map.dart';
import 'package:yincheng_ops/data/pos_report_import.dart';
import 'package:yincheng_ops/data/revenue_import.dart';
import 'package:yincheng_ops/data/revenue_lines.dart';

final _now = DateTime(2026, 12, 17, 15, 0);

/// 酒吧範本：現金、信用卡、行動支付、訂金／酒水、餐食
const _bar = RevenueLineSet([
  RevenueLine(id: 'cash', kind: 'pay', name: '現金', bucket: 'cash', sortOrder: 1),
  RevenueLine(id: 'card', kind: 'pay', name: '信用卡', bucket: 'card', sortOrder: 2),
  RevenueLine(id: 'mobile', kind: 'pay', name: '行動支付', bucket: 'card', sortOrder: 3),
  RevenueLine(id: 'dep', kind: 'pay', name: '訂金', bucket: 'cash', sortOrder: 4),
  RevenueLine(id: 'drink', kind: 'sale', name: '酒水', bucket: 'drink', sortOrder: 5),
  RevenueLine(id: 'food', kind: 'sale', name: '餐食', bucket: 'food', sortOrder: 6),
]);

/// 咖啡廳範本多了外送平台
const _cafe = RevenueLineSet([
  RevenueLine(id: 'cash', kind: 'pay', name: '現金', bucket: 'cash', sortOrder: 1),
  RevenueLine(id: 'card', kind: 'pay', name: '信用卡', bucket: 'card', sortOrder: 2),
  RevenueLine(id: 'mobile', kind: 'pay', name: '行動支付', bucket: 'card', sortOrder: 3),
  RevenueLine(id: 'deli', kind: 'pay', name: '外送平台', bucket: 'delivery', sortOrder: 4, feeRate: 30.0),
  RevenueLine(id: 'drink', kind: 'sale', name: '飲品', bucket: 'drink', sortOrder: 5),
]);

void main() {
  group('付款方式是哪一類', () {
    test('寫法：去空白、英文小寫', () {
      expect(payMethodKey(' LINE  Pay '), 'linepay');
      expect(payMethodKey('Uber Eats'), 'ubereats');
      expect(payMethodKey('街口 支付'), '街口支付');
    });

    test('現金、刷卡、行動支付、外送、其他', () {
      const want = {
        '現金': PayCategory.cash,
        'Cash': PayCategory.cash,
        '': PayCategory.cash,
        payMethodBlank: PayCategory.cash,
        '信用卡': PayCategory.card,
        'VISA': PayCategory.card,
        'Credit Card': PayCategory.card,
        'AE': PayCategory.card,
        'AMEX': PayCategory.card,
        '美國運通': PayCategory.card,
        'LINE Pay': PayCategory.mobile,
        '街口支付': PayCategory.mobile,
        'JKOPAY': PayCategory.mobile,
        'Apple Pay': PayCategory.mobile,
        '台灣Pay': PayCategory.mobile,
        '悠遊卡': PayCategory.mobile,
        'EasyCard': PayCategory.mobile,
        'Uber Eats': PayCategory.delivery,
        'foodpanda': PayCategory.delivery,
        '熊貓外送': PayCategory.delivery,
        '禮券': PayCategory.other,
        '餐券': PayCategory.other,
        'Gift Card': PayCategory.other,
        '儲值金': PayCategory.other,
        '其他': PayCategory.other,
        '轉帳': PayCategory.other,
      };
      for (final e in want.entries) {
        expect(payCategory(e.key), e.value, reason: e.key);
      }
    });
  });

  group('猜收款方式（跟資料庫 0278 pos_pay_line 同一套）', () {
    String? g(String m, RevenueLineSet l) => guessPayLine(m, l)?.id;

    test('酒吧：行動支付、刷卡、AE、現金對得到；外送、禮券對不到（不再算現金）', () {
      expect(g('LINE Pay', _bar), 'mobile');
      expect(g('街口支付', _bar), 'mobile');
      expect(g('信用卡', _bar), 'card');
      expect(g('VISA', _bar), 'card');
      expect(g('AE', _bar), 'card');
      expect(g('現金', _bar), 'cash');
      expect(g('Cash', _bar), 'cash');
      expect(g('Uber Eats', _bar), isNull, reason: '酒吧範本沒有外送平台');
      expect(g('禮券', _bar), isNull);
      expect(g('轉帳', _bar), isNull);
    });

    test('咖啡廳：Uber Eats、foodpanda 記在外送平台', () {
      expect(g('Uber Eats', _cafe), 'deli');
      expect(g('foodpanda', _cafe), 'deli');
    });

    test('同名的優先（店裡另外開了 LINE Pay）', () {
      const l = RevenueLineSet([
        ..._barPay,
        RevenueLine(id: 'lp', kind: 'pay', name: 'LINE Pay', bucket: 'card', sortOrder: 9),
      ]);
      expect(g('line pay', l), 'lp');
      expect(resolvePayLine('LINE Pay', l, const {}), ('lp', PayMatch.sameName));
      expect(resolvePayLine('街口', l, const {}), ('mobile', PayMatch.guessed));
    });

    test('沒有「行動」也沒有刷卡類：行動支付對不到；沒有叫現金的就用第一個一般收款', () {
      const l = RevenueLineSet([
        RevenueLine(id: 'c1', kind: 'pay', name: '收現', bucket: 'cash', sortOrder: 1),
      ]);
      expect(g('LINE Pay', l), isNull);
      expect(g('現金', l), 'c1');
    });

    test('早餐店範本（沒有信用卡）：信用卡記在刷卡類（行動支付），跟資料庫一樣', () {
      const l = RevenueLineSet([
        RevenueLine(id: 'cash', kind: 'pay', name: '現金', bucket: 'cash', sortOrder: 1),
        RevenueLine(id: 'mobile', kind: 'pay', name: '行動支付', bucket: 'card', sortOrder: 2),
        RevenueLine(id: 'deli', kind: 'pay', name: '外送平台', bucket: 'delivery', sortOrder: 3),
      ]);
      expect(g('信用卡', l), 'mobile');
    });

    test('停用的收款方式不用', () {
      const l = RevenueLineSet([
        RevenueLine(id: 'cash', kind: 'pay', name: '現金', bucket: 'cash', sortOrder: 1),
        RevenueLine(id: 'deli', kind: 'pay', name: '外送平台', bucket: 'delivery', sortOrder: 2, active: false),
      ]);
      expect(g('Uber Eats', l), isNull);
    });

    test('老闆選過的最優先；選的收款方式停用或刪掉了就照猜的', () {
      expect(resolvePayLine('LINE Pay', _bar, const {'linepay': 'card'}), ('card', PayMatch.remembered));
      expect(resolvePayLine('Uber Eats', _bar, const {'ubereats': 'cash'}), ('cash', PayMatch.remembered));
      expect(resolvePayLine('LINE Pay', _bar, const {'linepay': 'gone'}), ('mobile', PayMatch.guessed));
      expect(resolvePayLine('LINE Pay', _bar, const {'linepay': 'drink'}), ('mobile', PayMatch.guessed),
          reason: '營收分類不是收款方式');
    });
  });

  group('每天的付款方式換成收款方式', () {
    test('寫法只差大小寫、空白的算同一種；空白＝現金；對不到的列出來', () {
      final r = mapPayMethods({
        '2026-12-01': {'Cash': 100, 'LINE Pay': 50, '禮券': 30},
        '2026-12-02': {'cash': 200, 'line pay': 10, '': 5},
      }, _bar, const {});
      expect(r.byDay['2026-12-01'], {'cash': 100, 'mobile': 50});
      expect(r.byDay['2026-12-02'], {'cash': 205, 'mobile': 10});
      expect([for (final u in r.uses) '${u.name}=${u.amount.round()}=${u.lineId}'],
          ['Cash=300=cash', 'LINE Pay=60=mobile', '禮券=30=null', '$payMethodBlank=5=cash']);
      expect(unmatchedPay(r.uses).map((u) => u.name), ['禮券']);
      expect(unmatchedPayText(r.uses), contains('禮券'));
    });

    test('一天收、一天退加起來是 0 的也要問（不然那兩天會漏掉）', () {
      final r = mapPayMethods({
        '2026-12-01': {'禮券': 100},
        '2026-12-02': {'禮券': -100},
      }, _bar, const {});
      expect(unmatchedPay(r.uses).single.name, '禮券');
    });

    test('整份都是 0 的付款方式不問', () {
      final r = mapPayMethods({
        '2026-12-01': {'現金': 100, '禮券': 0},
      }, _bar, const {});
      expect(r.uses.map((u) => u.name), ['現金']);
    });
  });

  group('iCHEF 關帳報表（用自己分類的店）', () {
    const head = [
      '類型',
      '操作完成時間',
      '營業淨額',
      '現金(現金支付模組)期間系統營收',
      '信用卡(信用卡支付模組)期間系統營收',
      'LINE Pay(LINE Pay支付模組)期間系統營收',
      '街口支付(街口支付支付模組)期間系統營收',
      'Uber Eats(Uber Eats支付模組)期間系統營收',
      '禮券(禮券支付模組)期間系統營收',
    ];
    final cells = [
      head,
      ['關帳', '2026/12/10 23:30:00', '10000', '3000', '4000', '1000', '500', '1000', '500'],
      ['關帳', '2026/12/11 23:30:00', '5000', '2000', '3000', '0', '0', '0', '0'],
    ];

    test('咖啡廳：禮券對不到，請老闆選；選了之後每種記在自己的收款方式', () {
      final t = readIchefCloseReport(cells, lines: _cafe, saleKey: 'sale:drink');
      expect(t.needsPayMap, isTrue);
      expect(unmatchedPay(t.payMethods).map((u) => u.name), ['禮券']);
      final ok = readIchefCloseReport(cells, lines: _cafe, saleKey: 'sale:drink', payMap: const {'禮券': 'cash'});
      expect(ok.problem, isNull);
      expect(ok.rows[0].toJson()['lines'],
          {'cash': '3500', 'card': '4000', 'mobile': '1500', 'deli': '1000', 'drink': '10000'});
      expect(ok.rows[1].toJson()['lines'], {'cash': '2000', 'card': '3000', 'drink': '5000'});
      expect({for (final u in ok.payMethods) u.name: u.how}, {
        '現金': PayMatch.sameName,
        '信用卡': PayMatch.sameName,
        'LINE Pay': PayMatch.guessed,
        '街口支付': PayMatch.guessed,
        'Uber Eats': PayMatch.guessed,
        '禮券': PayMatch.remembered,
      });
    });

    test('隱城、小城外（固定欄位）照舊：信用卡以外都算現金，不問', () {
      final t = readIchefCloseReport(cells, saleKey: 'drinks_revenue');
      expect(t.problem, isNull);
      expect(t.needsPayMap, isFalse);
      expect(t.payMethods, isEmpty);
      expect(t.rows[0].v('cash'), '6000');
      expect(t.rows[0].v('credit_card'), '4000');
      expect(t.rows[0].v('amex'), '0');
      expect(t.rows[0].toJson().containsKey('lines'), isFalse);
    });
  });

  group('POS 報表（用自己分類的店）', () {
    test('一筆一列：每種付款方式記在自己的收款方式；沒寫付款方式的算現金', () {
      final cells = [
        ['訂單編號', '結帳時間', '付款方式', '金額'],
        ['1', '2026-12-10 19:00', '現金', '500'],
        ['2', '2026-12-10 19:30', 'LINE Pay', '300'],
        ['3', '2026-12-10 20:00', 'foodpanda', '800'],
        ['4', '2026-12-10 20:30', '', '100'],
        ['5', '2026-12-10 21:00', 'VISA', '1000'],
      ];
      final r = readPosReport(cells, lines: _cafe, saleKey: 'sale:drink', now: _now);
      expect(r.table.problem, isNull);
      expect(r.table.rows.single.toJson()['lines'],
          {'cash': '600', 'mobile': '300', 'deli': '800', 'card': '1000', 'drink': '2700'});
      // 固定欄位照舊：foodpanda、LINE Pay 都算現金
      final f = readPosReport(cells, saleKey: 'food_revenue', now: _now).table.rows.single;
      expect(f.v('cash'), '1700');
      expect(f.v('credit_card'), '1000');
    });

    test('一天一列：Uber Eats 那一欄記在外送平台（固定欄位的店照舊不認這一欄）', () {
      final cells = [
        ['營業日', '現金', '信用卡', 'LINE Pay', 'Uber Eats', '禮券'],
        ['2026/12/15', '3000', '2000', '500', '1200', '300'],
      ];
      final need = readPosReport(cells, lines: _cafe, saleKey: 'sale:drink', now: _now).table;
      expect(need.needsPayMap, isTrue);
      expect(unmatchedPay(need.payMethods).map((u) => u.name), ['禮券']);
      final t = readPosReport(cells,
              lines: _cafe, saleKey: 'sale:drink', now: _now, payMap: const {'禮券': 'cash'})
          .table;
      expect(t.problem, isNull);
      expect(t.rows.single.toJson()['lines'],
          {'cash': '3300', 'card': '2000', 'mobile': '500', 'deli': '1200', 'drink': '7000'},
          reason: '沒有營業額欄：營業額＝每一欄收款加起來（含外送）');
      final f = readPosReport(cells, saleKey: 'food_revenue', now: _now).table.rows.single;
      expect(f.v('cash'), '3800', reason: '固定欄位：現金＋LINE Pay＋禮券，Uber Eats 照舊不算');
      expect(f.v('food_revenue'), '5800');
    });

    test('只有外送平台欄的報表也認得（Codex P2）；固定欄位的店照舊看不懂', () {
      final cells = [
        ['營業日', 'Uber Eats', 'foodpanda'],
        ['2026/12/15', '1200', '800'],
      ];
      expect(posReportHeader(cells, more: true), 0);
      expect(posReportHeader(cells), isNull);
      final t = readPosReport(cells, lines: _cafe, saleKey: 'sale:drink', now: _now).table;
      expect(t.problem, isNull);
      expect(t.rows.single.toJson()['lines'], {'deli': '2000', 'drink': '2000'});
      expect(readPosReport(cells, saleKey: 'food_revenue', now: _now).table.problem, isNotNull);
    });

    test('外送平台的抽成那一欄不是收到的錢', () {
      final cells = [
        ['營業日', '營業額', '現金', 'Uber Eats', 'Uber Eats 抽成'],
        ['2026/12/15', '5000', '4000', '1000', '300'],
      ];
      final t = readPosReport(cells, lines: _cafe, saleKey: 'sale:drink', now: _now).table;
      expect(t.rows.single.toJson()['lines'], {'cash': '4000', 'deli': '1000', 'drink': '5000'});
    });
  });
}

const _barPay = [
  RevenueLine(id: 'cash', kind: 'pay', name: '現金', bucket: 'cash', sortOrder: 1),
  RevenueLine(id: 'card', kind: 'pay', name: '信用卡', bucket: 'card', sortOrder: 2),
  RevenueLine(id: 'mobile', kind: 'pay', name: '行動支付', bucket: 'card', sortOrder: 3),
];
