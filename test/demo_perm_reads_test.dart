// 示範版的權限跟資料庫同一份規則（ops app.perm_objects，0275／0377）：關掉哪一塊，那一塊每個「讀」的方法都一筆不回，或丟 42501。
// 原本只靠畫面藏起來，從別的頁面走進去還讀得到（GPT 三輪驗收 RP26B-01、02、RP26C-01 都是這樣）。
// **之後新增讀店裡資料的方法，在這裡加一行**。兩家店、公版（--dart-define=SELF_SIGNUP=true）都跑
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/data/repository.dart';

import 'vendor_tick_helper.dart';

/// 建單那一天可以指定
class _OrderDays extends DemoRepository {
  DateTime day = bizToday();
  @override
  Future<DateTime> businessDate(String storeId) async => day;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final t = bizToday(), now = DateTime(t.year, t.month), last = DateTime(t.year, t.month - 1);
  final from = DateTime(t.year, t.month - 2), to = DateTime(t.year, t.month, t.day + 40);
  int n(Iterable? x) => x?.length ?? 0;
  int d(num? x) => x == null || x == 0 ? 0 : 1;

  Map<String, Map<String, Future<int> Function(DemoRepository)>> reads() => {
        'revenue': {
          'revenueEntries': (r) async => n(await r.revenueEntries('yc')),
          'revenueEntriesBetween': (r) async => n(await r.revenueEntriesBetween('yc', from, t)),
          'allRevenueEntries': (r) async => n(await r.allRevenueEntries('yc')),
          'recentDailyRevenue': (r) async => n(await r.recentDailyRevenue('yc', 30)),
          'dailyRevenueBetween': (r) async => n(await r.dailyRevenueBetween('yc', from, t)),
          'revenueEntryFor': (r) async => await r.revenueEntryFor('yc', DateTime(last.year, last.month, 10)) == null ? 0 : 1,
          'monthlySummary.revenue': (r) async => d((await r.monthlySummary('yc', last)).revenue),
          'monthlySummary.guests': (r) async => d((await r.monthlySummary('yc', last)).guests),
          'monthlySummaries.revenue': (r) async => d((await r.monthlySummaries('yc', [last, now])).fold<double>(0, (a, m) => a + m.revenue)),
          'itemSales': (r) async => n(await r.itemSales('yc', DateTime(last.year, last.month, 10))),
          'monthItemSales': (r) async => n(await r.monthItemSales('yc', last)),
          'revenueImports': (r) async => n(await r.revenueImports('yc')),
          'revenueGapPendingDays': (r) async => n(await r.revenueGapPendingDays('yc')),
          'firstRevenueDate': (r) async => await r.firstRevenueDate('yc') == null ? 0 : 1,
          'drawerCashDays': (r) async => n((await r.drawerCashDays('yc', from, t)).keys),
          'ichefDays': (r) async => n(await r.ichefDays('yc')),
          'breakevenLines.target': (r) async => d((await r.breakevenLines('yc'))?.target),
        },
        'purchases': {
          'recentPurchases': (r) async => n(await r.recentPurchases('yc', limit: 999)),
          'monthPurchases': (r) async => n(await r.monthPurchases('yc', last)),
          'monthPurchases（這個月）': (r) async => n(await r.monthPurchases('yc', now)),
          'billPurchases': (r) async => n(await r.billPurchases('yc', last)),
          'purchaseExport': (r) async => n((await r.purchaseExport('yc', from)).rows),
          'purchaseQuoteLines': (r) async => n(await r.purchaseQuoteLines('yc')),
          'purchaseQuoteEdits': (r) async => n(await r.purchaseQuoteEdits('yc')),
          'vendorContacts': (r) async => n(await r.vendorContacts('yc')),
          'vendorSlips': (r) async => n(await r.vendorSlips('yc', last)),
          'productCosts': (r) async => n((await r.productCosts('yc')).values.whereType<double>()),
          'purchaseMatchQueue': (r) async => n(await r.purchaseMatchQueue('yc')),
          'staffAdvances': (r) async => n(await r.staffAdvances('yc')),
          'pettyCash': (r) async => d((await r.pettyCash('yc'))?.balance),
          'pettyCashBalance': (r) async => d(await r.pettyCashBalance('yc')),
          'suppliers': (r) async => n(await r.suppliers('yc')),
          'excelVendorNames': (r) async => n(await r.excelVendorNames('yc')),
          'vendorRules': (r) async => n(await r.vendorRules('yc')),
          'purchasesShiftedIn': (r) async => d(await r.purchasesShiftedIn('yc', now)),
          'inputInvoiceByVendor': (r) async => n((await r.inputInvoiceByVendor('yc')).keys),
          'monthlySummary.cost': (r) async {
            final s = await r.monthlySummary('yc', last);
            return d(s.purchaseCost + s.miscCost);
          },
          'monthlySummaries.cost': (r) async => d((await r.monthlySummaries('yc', [last])).fold<double>(0, (a, m) => a + m.purchaseCost + m.miscCost)),
        },
        'reservations': {
          'reservations': (r) async => n(await r.reservations('yc', from, to)),
          'allReservations': (r) async => n(await r.allReservations('yc')),
          'searchReservations': (r) async => n(await r.searchReservations('yc', '09')),
          'reservationEvents': (r) async => n(await r.reservationEvents('yc')),
          'reservationImports': (r) async => n(await r.reservationImports('yc')),
          'guestStats': (r) async =>
              (await r.guestStats('yc', {'0912345678'})).values.where((g) => g.visits > 0 || g.noShows > 0 || g.profile != null).length,
        },
        'stock': {
          'latestStock': (r) async => n((await r.latestStock('yc')).keys),
          'stockCounts': (r) async => n(await r.stockCounts('yc')),
          'stockLastCounts': (r) async => n((await r.stockLastCounts('yc')).keys),
          'stockOrderVendors': (r) async => n((await r.stockOrderVendors('yc')).keys),
        },
        'docs': {
          'storeDocs': (r) async => n(await r.storeDocs('yc')),
          'storeDocDates': (r) async => n(await r.storeDocDates('yc')),
          'storeDocQuoteItems': (r) async => n(await r.storeDocQuoteItems('yc')),
        },
        'handover': {
          'handoverBoard': (r) async {
            final b = await r.handoverBoard('yc');
            return n(b.notes) + n(b.reminders);
          },
        },
        'attendance': {
          'attendanceSessions': (r) async => n(await r.attendanceSessions('yc', from, t)),
          'attendanceTodo': (r) async => n(await r.attendanceTodo('yc', from, t)),
          'attendanceConfirmed': (r) async => n(await r.attendanceConfirmed('yc', from, t)),
          'attendanceExport': (r) async => n(await r.attendanceExport('yc', from, t)),
          'attendancePending': (r) async => (await r.attendancePending('yc'))?.total ?? 0,
          'overtimeList': (r) async => n(await r.overtimeList('yc', from, t)),
          'attendancePeople': (r) async => n(await r.attendancePeople('yc', from, t)),
          'pinStatus': (r) async => n(await r.pinStatus('yc')),
        },
        'staff': {
          'staffDirectory': (r) async => n(await r.staffDirectory('yc')),
          'storeMembers': (r) async => n(await r.storeMembers('yc')),
          'openInvites': (r) async => n(await r.openInvites('yc')),
          'staffImports': (r) async => n(await r.staffImports('yc')),
        },
        'payroll': {
          'payrollMonth': (r) async => n(await r.payrollMonth('yc', last)),
          'payrollEstimate': (r) async => n((await r.payrollEstimate('yc', last)).rows),
          'payrollReport': (r) async => (await r.payrollReport('yc', last)).people,
          'storePayRates': (r) async => n((await r.storePayRates('yc')).keys),
        },
        'accounts': {
          'expenseItems': (r) async => n(await r.expenseItems('yc', last)),
          'recurringExpenseItems': (r) async => n(await r.recurringExpenseItems('yc')),
          'fixedCosts': (r) async => d((await r.fixedCosts('yc', last)).rent),
          'payablesMonth': (r) async => n(await r.payablesMonth('yc', last)),
          'payableManuals': (r) async => n(await r.payableManuals('yc')),
          'payableVendorMerges': (r) async => n(await r.payableVendorMerges('yc')),
          'payableConfirms': (r) async => n(await r.payableConfirms('yc', last)),
          'payablesExport': (r) async => n(await r.payablesExport('yc', from, last)),
          'plAccounts': (r) async => n(await r.plAccounts('yc')),
          'latestRent': (r) async => await r.latestRent('yc', now) == null ? 0 : 1,
        },
      };

  // 關掉之後還看得到自己那一筆的
  const own = {'pinStatus', 'staffDirectory'};
  // 範例資料本來就沒有的（開著也是空的）：確認得到關掉是空的就好，不能拿來證明有擋
  for (final (who, email) in [(Role.manager, 'manager'), (Role.staff, 'staff')]) {
    for (final MapEntry(key: area, value: list) in reads().entries) {
      test('${roleLabel(who)}關掉「${permArea(area)!.title}」：讀不到（開著讀得到）', () async {
        Future<Map<String, int>> run(bool open) async {
          final r = DemoRepository();
          await r.signIn('owner@demo.tw', 'x');
          await r.setRoleDefault('yc', who, {for (final a in permAreas) a.key: true, area: open, if (area == 'revenue' && !open) 'accounts': false}, everyone: true);
          await r.signOut();
          await r.signIn('$email@demo.tw', 'x');
          final out = <String, int>{};
          for (final e in list.entries) {
            try {
              out[e.key] = await e.value(r);
            } on Exception {
              out[e.key] = -1; // 擋下來
            }
          }
          return out;
        }

        final on = await run(true), off = await run(false);
        expect({for (final k in off.keys) if (off[k]! > (own.contains(k) ? 1 : 0)) k: off[k]}, isEmpty, reason: '關掉還讀得到');
        expect(on.values.where((v) => v > 0), isNotEmpty, reason: '開著的對照組要有資料，不然這一項什麼都沒證明');
      });
    }
  }

  test('公版的正職沒打開也沒關掉：營收、進貨只有昨天和今天的；選「完全不給看」才一筆都沒有', () async {
    if (!AppConfig.selfSignup) return;
    for (final (v, some) in [(null, true), (false, false)]) {
      final r = DemoRepository();
      await r.signIn('owner@demo.tw', 'x');
      await r.setRoleDefault('yc', Role.staff, {'revenue': v, 'purchases': v}, everyone: true);
      await r.signOut();
      await r.signIn('staff@demo.tw', 'x');
      final yesterday = DateTime(t.year, t.month, t.day - 1);
      final rev = await r.revenueEntries('yc'), buys = await r.recentPurchases('yc', limit: 999);
      expect((rev.isNotEmpty, buys.isNotEmpty), (some, some), reason: '$v');
      expect(rev.every((e) => !e.bizDate.isBefore(yesterday)), isTrue);
      expect((await r.monthPurchases('yc', last)).where((p) => p.purchaseDate.isBefore(yesterday)), isEmpty);
    }
  });

  test('點單歷史跟每日營收同一套（資料庫 0382）：看不到全部營收的人，只看得到還沒結束的、還沒收的、昨天和今天的', () async {
    final r = _OrderDays();
    DateTime ago(int n) => DateTime(t.year, t.month, t.day - n);
    await r.signIn('owner@demo.tw', 'x');
    final item = await r.savePosItem('yc', name: '測試蛋餅', price: 40);
    final names = <String, String>{};
    Future<void> order(String name, int days, {int? paid, bool cancel = false}) async {
      r.day = ago(days);
      final id = (await r.posCheckout('yc', clientKey: name, dine: 'out', lines: [PosDraftLine(itemId: item, name: '測試蛋餅', unitPrice: 40)])).id;
      names[id] = name;
      if (cancel) await r.posCancelOrder(id, '測試');
      if (paid != null) {
        await r.posPayOrder(id, 'cash');
        await r.posMakeOrder(id, 'served');
        r.debugPosPaidOn(id, ago(paid));
      }
    }

    await order('以前收的', 20, paid: 20);
    await order('以前取消的', 20, cancel: true);
    await order('以前的還沒收', 20);
    await order('以前的今天才收', 20, paid: 0);
    await order('前天的', 2, paid: 2);
    await order('昨天的', 1, paid: 1);
    await order('今天的', 0, paid: 0);
    const recent = {'以前的還沒收', '以前的今天才收', '昨天的', '今天的'};

    Set<String> mine(Iterable<PosOrder> l) => {for (final o in l) if (names[o.id] case final n?) n};
    Future<bool> total(int days) async {
      try {
        await r.posDaySummary('yc', ago(days));
        return true;
      } on Exception {
        return false;
      }
    }

    for (final (who, email, perms, all, near) in [
      (Role.manager, 'manager', const <String, bool?>{}, true, true),
      (Role.manager, 'manager', const <String, bool?>{'revenue': false, 'accounts': false}, false, false),
      (Role.staff, 'staff', const <String, bool?>{'revenue': true}, true, true),
      (Role.staff, 'staff', const <String, bool?>{'revenue': false}, false, false),
      if (AppConfig.selfSignup) (Role.staff, 'staff', const <String, bool?>{'revenue': null}, false, true),
      (Role.parttime, 'part', const <String, bool?>{}, false, false),
    ]) {
      await r.signIn('owner@demo.tw', 'x');
      if (perms.isNotEmpty) await r.setRoleDefault('yc', who, perms, everyone: true);
      expect(mine(await r.posOrdersBetween('yc', ago(30), t)), names.values.toSet(), reason: '老闆看得到全部');
      await r.signOut();
      await r.signIn('$email@demo.tw', 'x');
      final why = '${roleLabel(who)} $perms', want = all ? names.values.toSet() : recent;
      expect(mine(await r.posOrdersBetween('yc', ago(30), t)), want, reason: why);
      expect(mine(await r.posOrdersChanged('yc', ago(30))), want, reason: why);
      expect(mine(await r.posOrdersOfDay('yc', ago(20))), all ? want.where((n) => n.startsWith('以前')).toSet() : {'以前的還沒收', '以前的今天才收'}, reason: why);
      expect((await total(20), await total(2), await total(1), await total(0)), (all, all, near, near), reason: why);
      await r.signOut();
    }
  });

  test('客人訂金跟著訂位、營收兩塊（同資料庫 customer_deposits）：關一塊還看得到，兩塊都關才看不到', () async {
    if (!AppConfig.selfSignup) return;
    for (final (perms, some) in [
      (const {'revenue': false}, true),
      (const {'reservations': false}, true),
      (const {'revenue': false, 'reservations': false}, false),
    ]) {
      final r = DemoRepository();
      await r.signIn('owner@demo.tw', 'x');
      await r.setRoleDefault('yc', Role.manager, perms, everyone: true);
      await r.signOut();
      await r.signIn('manager@demo.tw', 'x');
      expect((await r.guestDeposits('yc'))!.isNotEmpty, some, reason: '$perms');
    }
  });

  test('整家店一起算的不受影響：看不到進貨的店長，待匯款照樣算得出每一家要付多少（同資料庫的函式）', () async {
    final r = DemoRepository();
    await r.signIn('owner@demo.tw', 'x');
    await tickVendors(r, Membership(storeId: 'yc', storeName: '範例店', role: Role.owner, displayName: 'x'), last);
    double sum(List<PayableItem> x) => x.where((i) => i.kind == 'vendor').fold(0, (a, i) => a + i.amount);
    final all = sum(await r.payablesMonth('yc', last));
    expect(all, greaterThan(0));
    await r.setRoleDefault('yc', Role.manager, {'accounts': true, 'purchases': false}, everyone: true);
    await r.signOut();
    await r.signIn('manager@demo.tw', 'x');
    expect(sum(await r.payablesMonth('yc', last)), all);
    expect(await r.billPurchases('yc', last), isEmpty);
  });
}
