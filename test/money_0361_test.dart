// 第 2 批「錢的數字」（ops 0361，測試報告 2026-12-23）：退款每個地方都扣、營業稅不扣兩次、從收銀機拿的現金、
// 今天退昨天的單、N 張已收、刷卡和行動支付分開。數字都是測試用的假資料。
// 要公版建置參數的（示範版照資料庫的規則走）在 money_0361_saas_test.dart，畫面在 money_0361_screen_test.dart
import 'package:excel/excel.dart' hide Border;
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pay_method_map.dart';
import 'package:yincheng_ops/data/pl_statement.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/data/repository.dart' show friendlyError;
import 'package:yincheng_ops/data/revenue_stats.dart';
import 'package:yincheng_ops/data/sales_tax.dart';
import 'package:yincheng_ops/services/pl_account_xlsx.dart';
import 'package:yincheng_ops/services/revenue_xlsx.dart';
import 'package:yincheng_ops/widgets/pos_format.dart';

const _set = RevenueLineSet([
  RevenueLine(id: 'cash', kind: 'pay', name: '現金', bucket: 'cash', sortOrder: 10),
  RevenueLine(id: 'mobile', kind: 'pay', name: '行動支付', bucket: 'card', sortOrder: 20),
  RevenueLine(id: 'drink', kind: 'sale', name: '酒水', bucket: 'drink', sortOrder: 10),
  RevenueLine(id: 'food', kind: 'sale', name: '餐食', bucket: 'food', sortOrder: 20),
]);

RevenueEntry _day(int d, double cash, {double mobile = 0, int guests = 0, double refund = 0, double? counted, double refundCash = 0}) =>
    RevenueEntry.withLines(
        id: 'd$d', bizDate: DateTime(2030, 4, d), set: _set, guests: guests, refund: refund, cashCounted: counted, refundCash: refundCash,
        lines: {'cash': cash, if (mobile > 0) 'mobile': mobile, 'drink': cash + mobile});

PosOrder _order(String id, DateTime biz, {DateTime? paid, DateTime? back, String pay = 'paid', int total = 50}) => PosOrder(
    id: id, bizDate: biz, paidBizDate: paid ?? biz, refundBizDate: back, number: 1, total: total, payStatus: pay,
    status: pay == 'refunded' ? 'cancelled' : 'closed', createdAt: biz);

void main() {
  final today = DateTime(2030, 4, 16), yday = DateTime(2030, 4, 15);

  group('點單的「今日」', () {
    test('今天退昨天的單：從今天扣，跟點進去的淨收同一個數字', () {
      final list = [
        _order('a', today, total: 85), // 今天收
        _order('b', yday, back: today, pay: 'refunded', total: 265), // 昨天收、今天退
        _order('c', today, back: today, pay: 'refunded', total: 40), // 今天收、今天退
        _order('d', yday, back: yday, pay: 'refunded', total: 70), // 昨天的事
      ];
      expect(todayPaidTotal(list, today), 85 - 265);
      expect(posTodaySummary(1, todayPaidTotal(list, today), money: true), r'1 張單・淨收 −$180');
      expect(posTodaySummary(1, 85, money: true), r'1 張單・已收 $85');
    });

    test('昨天的單今天退：清單留著（才扣得到）；別天的不留', () {
      final kept = mergePosOrders(const [], [
        _order('b', yday, back: today, pay: 'refunded'),
        _order('d', yday, back: yday, pay: 'refunded'),
      ], today);
      expect(kept.map((o) => o.id), ['b']);
    });

    test('「38 張已收」：退款、還沒收的不混在一起；舊資料庫照舊', () {
      final s = PosDaySummary.fromJson(today, {'paid_count': 40, 'received_count': 38, 'refund_count': 2, 'orders': 40, 'unpaid_count': 2});
      expect(posDayCountText(s), '38 張已收・退款的已經扣掉');
      expect(posDayCountText(PosDaySummary.fromJson(today, {'paid_count': 5, 'orders': 5})), '5 張已收');
    });

    test('讀單帶退款日', () {
      final o = PosOrder.fromRow({
        'id': 'x', 'biz_date': '2030-04-15', 'paid_biz_date': '2030-04-15', 'refund_biz_date': '2030-04-16', 'number': 3,
        'status': 'cancelled', 'pay_status': 'refunded', 'total': 60, 'created_at': '2030-04-15T03:00:00Z',
      });
      expect(o.refundBizDate, DateTime(2030, 4, 16));
      expect(o.withLines(const []).refundBizDate, DateTime(2030, 4, 16));
      expect(todayPaidTotal([o], today), -60);
    });
  });

  group('客單、星期平均：用扣掉退款的營收', () {
    test('退款從分子扣；沒填來客的那天不算', () {
      final days = [_day(2, 10000, guests: 10, refund: 1000), _day(9, 5000)];
      expect(ticketOf(days), 900);
      expect(ticketOf([_day(9, 5000)]), isNull);
    });
    test('來客平均只除以有填的天數（24、14、沒填、19 → 19 位，不是 14 位）', () {
      final s = weekdayStat([_day(2, 100, guests: 24), _day(9, 100, guests: 14), _day(16, 100), _day(23, 100, guests: 19, refund: 40)]);
      expect(s.guests, 19);
      expect(s.missing, 1);
      expect(s.avg, 90);
      expect(weekdayStat([_day(2, 100)]).guests, isNull);
    });
  });

  group('打烊點現金：從收銀機拿的貨款', () {
    test('應有現金扣掉，點到的對得上就不是短收', () {
      final e = _day(3, 5600, counted: 4100);
      expect(e.cashDiff, -1500, reason: '沒扣的話會變成短收 1,500');
      final d = e.withDrawer((amount: 1500, count: 2, parts: const []));
      expect(d.cashDue, 4100);
      expect(d.cashDiff, 0);
      expect(cashDueText(d), r'應有現金 $4,100＝現金 $5,600 − 現金進貨 $1,500（2 筆）');
      expect(d.withDrawer(null).cashDiff, -1500);
      expect(d.withGap(reason: '找錯').drawerOut, 1500, reason: '改差額原因不會把它弄丟');
      expect(d.gapValues().containsKey('drawer_out'), isFalse, reason: '不會存回每日營收');
    });
    test('退給客人的現金一起寫；沒有就不用寫；退貨收回來是加的', () {
      final d = _day(3, 5600, refund: 300, refundCash: 300).withDrawer((amount: 1500, count: 1, parts: const []));
      expect(cashDueText(d), r'應有現金 $3,800＝現金 $5,600 − 退給客人 $300 − 現金進貨 $1,500（1 筆）');
      expect(cashDueText(_day(3, 5600)), isNull);
      expect(cashDueText(_day(3, 5600).withDrawer((amount: -200, count: 1, parts: const []))), r'應有現金 $5,800＝現金 $5,600 ＋ 退貨收回 $200（1 筆）');
    });
    test('資料庫擋下來的話，不會把內部代碼給人看', () {
      expect(friendlyError(Exception('message: DRAWER_CASH：2030-04 已月結鎖帳，不能修改, code: 42501')), '4 月的帳已經鎖起來，不能改。要改請老闆到「帳務」解鎖。');
      const locked = '這筆（1500 元）是 2030-04-30 從收銀機拿的現金，那個月已經月結鎖帳，不能修改或刪除；要改請先解鎖那個月';
      expect(friendlyError(Exception('message: $locked, code: 42501')), locked);
    });
  });

  group('營業稅不扣兩次', () {
    ExpenseItem item(String name, double amount, {String kind = 'normal', String category = 'misc'}) =>
        ExpenseItem(id: name, name: name, category: category, amount: amount, breakevenKind: kind);
    RecurringExpenseItem fixed(String name, double amount) => RecurringExpenseItem(id: name, name: name, category: 'misc', amount: amount);
    final month = DateTime(2030, 3);

    test('哪些算繳出去的營業稅（跟 AI 助理 isSalesTax 同一套）', () {
      expect(isSalesTaxExpense('營業稅', 'normal'), isTrue);
      expect(isSalesTaxExpense('1-2 月稅款', 'sales_tax'), isTrue);
      expect(isSalesTaxExpense('營業稅申報費', 'normal'), isFalse);
      expect(isSalesTaxExpense('電費', 'normal'), isFalse);
      // 每月固定支出沒有「打平怎麼算」：看名稱
      expect(isSalesTaxExpense('營業稅（每月攤）', null), isTrue);
      expect(isSalesTaxExpense('營業稅記帳費', null), isFalse);
      expect(isSalesTaxExpense('會計事務所', null), isFalse);
    });

    test('照大項加總；每月固定的用那個月的金額', () {
      final items = [item('營業稅', 25000), item('電費', 3000), item('稅', 500, kind: 'sales_tax', category: 'payroll')];
      expect(paidSalesTax(items, [fixed('營業稅', 100)], month), 25600);
      expect(paidSalesTax(items, [fixed('營業稅', 100)], month, 'misc'), 25100);
      expect(paidSalesTax(items, const [], month, 'rent'), 0);
    });

    test('Excel：應納 35,000、已經記 25,000 → 只再扣 10,000，並寫一列「不重複扣」', () {
      final st = accountStatementOf(
        accounts: const [PlAccount(id: 'tax', name: '營業稅', category: 'misc')],
        storeLabel: '示範店', storeName: '示範店', month: month,
        summary: MonthlySummary(month: month, revenue: 735000, guests: 0, drinksRevenue: 735000, foodRevenue: 0),
        multiLineRevenue: false, payrollBase: null, rentBase: null, cardFee: 0,
        items: [ExpenseItem(id: 't', name: '營業稅', category: 'misc', amount: 25000, accountId: 'tax')],
        recurring: const [],
        salesTax: const [PlDetail('銷項稅額', 35000), PlDetail('應納營業稅', 35000), PlDetail('已記在支出的營業稅（不重複扣）', -25000)],
        salesTaxDue: 35000,
        salesTaxPaid: 25000,
      );
      expect(st.profit, 710000);
      expect(st.profitAfterTax, 700000, reason: '735,000 − 35,000，稅只扣一次');
      final cells = [
        for (final r in Excel.decodeBytes(buildAccountPlXlsx(st)).tables.values.first.rows) [for (final c in r) '${c?.value ?? ''}'],
      ];
      expect(cells.any((r) => r.any((c) => c.contains('不重複扣')) && r.contains('-25000')), isTrue);
      expect(cells.any((r) => r.contains('扣營業稅後淨利') && r.contains('700000')), isTrue);
    });
  });

  group('刷卡和行動支付分開', () {
    test('收款方式沒有「刷卡」：說會記進哪一格；有刷卡或信用卡就不用提醒', () {
      expect(cardFallbackLine(_set)!.name, '行動支付');
      expect(cardFallbackLine(const RevenueLineSet([RevenueLine(id: 'c', kind: 'pay', name: '現金', bucket: 'cash')]))!.name, '現金');
      for (final n in ['刷卡', '信用卡（一般）']) {
        expect(cardFallbackLine(RevenueLineSet([..._set.all, RevenueLine(id: 'x', kind: 'pay', name: n, bucket: 'card')])), isNull);
      }
      expect(cardFallbackLine(RevenueLineSet([..._set.all, const RevenueLine(id: 'x', kind: 'pay', name: '刷卡', bucket: 'card', active: false)])),
          isNotNull, reason: '停用的不算');
      expect(cardFallbackLine(RevenueLineSet.empty), isNull);
    });
  });

  test('匯出每日營收：有退款就多「退款／折讓」「營收（扣掉退款）」兩欄，客單、平均每天也用扣掉的', () {
    final x = Excel.decodeBytes(buildRevenueXlsx([_day(2, 10000, guests: 10, refund: 1000), _day(3, 5000)], multi: false, lines: _set));
    List<List<String>> sheet(String n) => [for (final r in x[n].rows) [for (final c in r) '${c?.value ?? ''}']];
    final d = sheet('每日營收'), m = sheet('月份彙總');
    String at(List<List<String>> s, int row, String col) => s[row][s.first.indexOf(col)];
    expect([at(d, 1, '收款合計'), at(d, 1, revenueRefundCol), at(d, 1, revenueNetCol), at(d, 1, '客單')], ['10000', '1000', '9000', '900']);
    expect([at(m, 1, '收款合計'), at(m, 1, revenueRefundCol), at(m, 1, revenueNetCol), at(m, 1, '平均每天')], ['15000', '1000', '14000', '7000']);
    // 沒有退款的檔案照舊，不多欄位
    final y = Excel.decodeBytes(buildRevenueXlsx([_day(3, 5000)], multi: false, lines: _set));
    expect([for (final c in y['每日營收'].rows.first) '${c?.value ?? ''}'], isNot(contains(revenueRefundCol)));
  });
}
