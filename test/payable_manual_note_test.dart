// 待匯款手動加一筆：租金、其他分頁下面和新增視窗都寫明「只提醒付款，不算成本和損益」（老闆 2026-12-13，三家一樣）
// 畫面會載入網頁專用的程式，要用瀏覽器跑（--platform chrome）
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/payables_screen.dart';
import 'package:yincheng_ops/theme.dart';

import 'expense_salary_browser.dart';
import 'purchase_review_browser.dart';
import 'payroll_schedule_demo_browser.dart';
import 'payroll_screen_test.dart' show registerPayrollScheduleScreenTests;
import 'vendor_bill_browser.dart';
import 'vendor_camera_browser.dart';
import 'vendor_ledger_browser.dart';
import 'vendor_purchase_entry_browser.dart';
import 'vendor_quick_payables_browser.dart';
import 'vendor_statement_browser.dart';
import 'vendor_statement_reader_browser.dart';

void main() {
  registerExpenseSalaryBrowserTests();
  registerPurchaseReviewTests();
  registerPayrollScheduleDemoTests();
  registerPayrollScheduleScreenTests();
  registerVendorBillBrowserTests();
  registerVendorLedgerBrowserTests();
  registerVendorPurchaseEntryBrowserTests();
  registerVendorQuickPayablesBrowserTests();
  registerVendorCameraBrowserTests();
  registerVendorStatementBrowserTests();
  registerVendorStatementReaderBrowserTests();
  setUpAll(() => initializeDateFormatting('zh_TW'));

  test('提醒的句子', () {
    expect(PayablesScreenNote.text, contains('只提醒付款'));
    expect(PayablesScreenNote.text, contains('不會算進成本和損益'));
    expect(PayablesScreenNote.text, contains('「其他支出明細」新增'));
  });

  testWidgets('租金、其他分頁和手動加一筆的視窗都看得到提醒', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = DemoRepository();
    late Membership m;
    await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'x');
      m = (await repo.myMemberships()).first;
    });
    final b = bizMonth();
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold),
            home: PayablesScreen(membership: m, initialMonth: DateTime(b.year, b.month - 1)))));
    await tester.pumpAndSettle();

    for (final tab in ['rent', 'other']) {
      await tester.tap(find.byKey(Key('payable-tab-$tab')));
      await tester.pumpAndSettle();
      expect(find.textContaining('匯好了就勾起來'), findsNothing);
      expect(find.textContaining('總覽填的房租每個月會自己出現'), findsNothing);
      expect(find.byKey(const Key('payable-manual-note')), findsOneWidget, reason: '$tab 分頁下面要有提醒');
    }
    await tester.tap(find.byKey(const Key('payable-manual-add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('manual-pl-note')), findsOneWidget, reason: '新增視窗一打開就看得到');
    expect(find.text(PayablesScreenNote.text), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  // 驗收報告 GPT63C 04：刪手動那一筆要先跳確認，按「先不要」不能消失（測的那台開的是舊版暫存，這裡守住現在的程式）
  testWidgets('刪掉手動加的那一筆：先跳確認，按先不要還在，確定才刪', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = DemoRepository();
    late Membership m;
    final b = bizMonth();
    final month = DateTime(b.year, b.month - 1);
    await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'x');
      m = (await repo.myMemberships()).first;
      await repo.savePayableManual(m.storeId, month, const PayableManual(name: '測試水費', amount: 420, payDay: 10));
    });
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: PayablesScreen(membership: m, initialMonth: month))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('payable-tab-other')));
    await tester.pumpAndSettle();
    expect(find.text('測試水費'), findsOneWidget);

    Future<void> pressDelete() async {
      await tester.tap(find.text('改這一筆').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('manual-stop')));
      await tester.pumpAndSettle();
    }

    await pressDelete();
    expect(find.byKey(const Key('manual-stop-confirm')), findsOneWidget, reason: '按刪掉之後要先確認');
    expect(find.textContaining('測試水費'), findsWidgets);
    await tester.tap(find.text('先不要'));
    await tester.pumpAndSettle();
    final left = (await tester.runAsync(() => repo.payableManuals(m.storeId)))!;
    expect(left.where((x) => x.name == '測試水費'), hasLength(1), reason: '按先不要不能刪');

    await pressDelete();
    await tester.tap(find.byKey(const Key('manual-stop-confirm')));
    await tester.pumpAndSettle();
    final after = (await tester.runAsync(() => repo.payableManuals(m.storeId)))!;
    expect(after.where((x) => x.name == '測試水費'), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  // 測試報告 2026-12-23 C-21：匯完款金額又變多，要說還差多少、補匯好可以再勾一次；C-04：開關下面說清楚影響哪幾個月
  testWidgets('匯過之後金額變多：寫已匯、還差，按補匯好了就匯齊；改金額的視窗寫從哪個月起', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = DemoRepository();
    late Membership m;
    late String id;
    final b = bizMonth();
    final month = DateTime(b.year, b.month - 1), before = DateTime(b.year, b.month - 2);
    await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'x');
      m = (await repo.myMemberships()).first;
      id = await repo.savePayableManual(m.storeId, before, const PayableManual(name: '測試貸款', amount: 20000, payDay: 10, recurring: true));
      await repo.payableMark(m.storeId, before, 'man:$id', true);
      await repo.payableMark(m.storeId, month, 'man:$id', true);
      await repo.savePayableManual(m.storeId, month, PayableManual(id: id, name: '測試貸款', amount: 23000, payDay: 10, recurring: true));
    });
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: PayablesScreen(membership: m, initialMonth: month))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('payable-tab-other')));
    await tester.pumpAndSettle();
    expect(find.text(r'已匯 $20,000，還差 $3,000'), findsOneWidget);
    expect(find.text('其他 1'), findsOneWidget, reason: '還差的也算還沒匯');

    await tester.tap(find.text('改這一筆').first);
    await tester.pumpAndSettle();
    expect(find.text('從 ${month.month} 月的帳起照新的，以前的月份照舊'), findsOneWidget);
    await tester.tap(find.byKey(const Key('manual-recurring')));
    await tester.pumpAndSettle();
    expect(find.text('到 ${month.month} 月的帳為止，以前的月份照舊'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(Key('payable-topup-man:$id')));
    await tester.pumpAndSettle();
    expect(find.textContaining('還差'), findsNothing);
    final now = (await tester.runAsync(() => repo.payablesMonth(m.storeId, month)))!.singleWhere((i) => i.name == '測試貸款');
    expect([now.paidAmount, now.settled], [23000, true]);
    final old = (await tester.runAsync(() => repo.payablesMonth(m.storeId, before)))!.singleWhere((i) => i.name == '測試貸款');
    expect([old.amount, old.settled], [20000, true], reason: '以前的月份沒動');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
