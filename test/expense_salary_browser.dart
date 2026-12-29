// 其他支出「列入薪資」的畫面（老闆 2026-12-27「其他支出明細的待匯款加入列入薪資」，ops 0381）。
// 由 payable_manual_note_test.dart（兩家店）、books_saas_screen_test.dart（掌燈）註冊；數字都是示範資料。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/screens/dashboard_screen.dart';
import 'package:yincheng_ops/screens/payables_screen.dart';
import 'package:yincheng_ops/theme.dart';

const _store = 'yc';
// 付款日四種都設不一樣，才看得出照的是哪一個
const _days = PayableSettings(salaryDay: 7, rentDay: 3, fixedDay: 12, vendorDay: 20);

Finder _k(String key) => find.byKey(Key(key));

Future<void> _settle(WidgetTester tester, [int times = 6]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await _settle(tester);
}

/// 讀目前店家真正的身分，權限跟正式版一樣照成員名單
Future<Membership> _show(WidgetTester tester, DemoRepository repo, Widget Function(Membership m) screen) async {
  final m = (await tester.runAsync(repo.myMemberships))!.firstWhere((m) => m.storeId == _store);
  await tester.pumpWidget(AppScope(
      state: AppState(repo)..memberships = [m],
      child: MaterialApp(key: UniqueKey(), theme: buildTheme(StorePalette.gold), home: screen(m.inArea('accounts')!))));
  await _settle(tester);
  return m;
}

Widget _expenses(Membership m, DateTime month) =>
    Scaffold(body: SingleChildScrollView(child: DashboardScreen(membership: m, expensesMonth: month)));

void registerExpenseSalaryBrowserTests() => group('其他支出「列入薪資」（ops 0381）', () {
      setUpAll(() => initializeDateFormatting('zh_TW'));
      final now = bizMonth();
      final last = DateTime(now.year, now.month - 1);
      late DemoRepository repo;

      Future<void> start(WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(1200, 4000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        repo = DemoRepository();
        await tester.runAsync(() async {
          await repo.signIn('owner@demo', 'x');
          await repo.savePayableSettings(_store, _days);
          await repo.preparePayroll(_store, last);
          await repo.setPayableConfirm(_store, last, 'salary', false);
        });
      }

      Future<void> close(WidgetTester tester) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      }

      /// 掌燈的科目、待匯款收在「更多設定」（2026-12-30）；兩家店照舊直接列著
      Future<void> more(WidgetTester tester) async {
        if (AppConfig.selfSignup) await _tap(tester, _k('expense-more'));
      }

      Future<PayableItem> row(WidgetTester tester, String name) async =>
          (await tester.runAsync(() => repo.payablesMonth(_store, last)))!.singleWhere((i) => i.name == name);

      testWidgets('新增支出選列入薪資：哪一天要付先帶薪資那天，待匯款的薪資頁就有這一筆', (tester) async {
        await start(tester);
        await _show(tester, repo, (m) => _expenses(m, last));
        await _tap(tester, find.text('新增').first);
        await tester.enterText(find.widgetWithText(TextField, '項目（例：勞保、電費、營業稅）'), '活動支援');
        await tester.enterText(find.widgetWithText(TextField, '金額'), '6000');
        await more(tester);
        await _tap(tester, find.byKey(const ValueKey('payable-null')));
        for (final x in ['不列入', '列入租金', '列入薪資', '列入雜項']) {
          expect(find.text(x), findsWidgets, reason: x);
        }
        await _tap(tester, find.text('列入薪資').last);
        expect(find.descendant(of: _k('payable-date'), matching: find.textContaining('${now.month}/7（')), findsOneWidget,
            reason: '薪資那天是 7 號');
        await _tap(tester, find.widgetWithText(FilledButton, '儲存'));
        expect((await row(tester, '活動支援')).dueDate, DateTime(now.year, now.month, 7));

        // 改這一筆：選單帶得回來
        await _tap(tester, find.text('活動支援').first);
        if (AppConfig.selfSignup) expect(find.textContaining('待匯款列入薪資'), findsOneWidget, reason: '收起來也看得到設過什麼');
        await more(tester);
        expect(find.byKey(const ValueKey('payable-salary')), findsOneWidget);
        await _tap(tester, find.text('取消'));

        await _show(tester, repo, (m) => PayablesScreen(membership: m, initialMonth: last, openSalary: true));
        expect(find.text('活動支援'), findsOneWidget);
        expect(find.text('其他支出・${last.month} 月'), findsOneWidget);
        await close(tester);
      });

      testWidgets('薪資頁：員工薪資還沒校對完照樣提醒；這一筆直接勾已匯款，不用先核對薪資；收款帳號在這裡填', (tester) async {
        await start(tester);
        await tester.runAsync(() => repo.saveExpenseItem(
            _store, last, ExpenseItem(id: '', name: '活動支援', category: 'payroll', amount: 6000, payableKind: 'salary'),
            isNew: true, withPayable: true));
        await _show(tester, repo, (m) => PayablesScreen(membership: m, initialMonth: last, openSalary: true));
        final key = (await row(tester, '活動支援')).key;
        expect(_k('payable-waiting'), findsOneWidget, reason: '員工薪資還沒列進來，不能看起來像只有這一筆要匯');
        expect(find.textContaining('打開上方開關'), findsOneWidget);
        expect(_k('no-account-$key'), findsNothing, reason: '他不是員工，沒有員工資料可以填');
        expect(find.text('還沒有收款帳號'), findsOneWidget);
        await _tap(tester, _k('payee-edit-$key'));
        await tester.enterText(_k('payee-name'), '小林');
        await tester.enterText(_k('payee-account'), '000222');
        await _tap(tester, _k('payee-save'));
        expect(find.text('小林・000222'), findsOneWidget);
        await _tap(tester, _k('payable-check-$key'));
        expect(find.byType(AlertDialog), findsNothing);
        expect((await row(tester, '活動支援')).paid, isTrue);

        // 員工薪資校對完：兩種分開列，各有小標
        await tester.runAsync(() => repo.setPayableConfirm(_store, last, 'salary', true));
        await _show(tester, repo, (m) => PayablesScreen(membership: m, initialMonth: last, openSalary: true));
        expect(_k('payable-waiting'), findsNothing);
        final staff = find.text('員工薪資'), other = find.text('薪資（其他支出）');
        expect((staff.evaluate().length, other.evaluate().length), (1, 1));
        expect(tester.getTopLeft(staff).dy, lessThan(tester.getTopLeft(other).dy));
        expect(tester.getTopLeft(other).dy, lessThan(tester.getTopLeft(find.text('活動支援')).dy));
        await close(tester);
      });

      testWidgets('只有員工薪資的時候照舊：沒有多出小標', (tester) async {
        await start(tester);
        await tester.runAsync(() => repo.setPayableConfirm(_store, last, 'salary', true));
        await _show(tester, repo, (m) => PayablesScreen(membership: m, initialMonth: last, openSalary: true));
        expect(find.text('員工薪資'), findsOneWidget);
        expect(find.text('薪資（其他支出）'), findsNothing);
        expect(_k('payable-waiting'), findsNothing);
        await close(tester);
      });

      testWidgets('帳務開、薪資關的店長：看得到這一筆，也照樣寫員工薪資要找老闆；自己勾得了已匯款', (tester) async {
        await start(tester);
        await tester.runAsync(() async {
          await repo.saveExpenseItem(
              _store, last, ExpenseItem(id: '', name: '活動支援', category: 'payroll', amount: 6000, payableKind: 'salary'),
              isNew: true, withPayable: true);
          await repo.setPayableConfirm(_store, last, 'salary', true);
          await repo.setMemberPerms(_store, 'u2', {'accounts': true, 'payroll': false});
          await repo.signOut();
          await repo.signIn('manager@demo', 'x');
        });
        await _show(tester, repo, (m) => PayablesScreen(membership: m, initialMonth: last, openSalary: true));
        expect(_k('payable-salary-hidden'), findsOneWidget);
        expect(_k('payable-confirm-salary'), findsNothing);
        final key = (await row(tester, '活動支援')).key;
        expect(find.descendant(of: _k('payable-$key'), matching: find.text('活動支援')), findsOneWidget);
        await _tap(tester, _k('payable-check-$key'));
        expect((await row(tester, '活動支援')).paid, isTrue);
        await close(tester);
      });

      testWidgets('這個月就要付的：表單寫在待匯款哪一頁看得到，跟真的列在哪一頁一樣（GPT 驗收 2026-12-28）', (tester) async {
        await start(tester);
        final prev = DateTime(last.year, last.month - 1);
        await tester.runAsync(() => repo.saveExpenseItem(
            _store, last,
            ExpenseItem(id: '', name: '活動支援', category: 'payroll', amount: 6000,
                payableKind: 'salary', payableDay: 15, payableThisMonth: true),
            isNew: true, withPayable: true, withPayableDay: true));
        final shown = (await tester.runAsync(() => repo.payablesMonth(_store, prev)))!.singleWhere((i) => i.name == '活動支援');
        expect(shown.dueDate, DateTime(last.year, last.month, 15));
        await _show(tester, repo, (m) => _expenses(m, last));
        await _tap(tester, find.text('活動支援').first);
        await more(tester);
        final page = '${prev.month} 月的帳，${last.month} 月付';
        expect(find.textContaining('「$page」'), findsOneWidget, reason: '跟待匯款那一頁上面寫的一樣');
        expect(find.textContaining('列進 ${last.month} 月的帳'), findsNothing);
        // 改回照待匯款設定：下個月付，列在這個月的帳
        await _tap(tester, find.byTooltip('改回照待匯款設定'));
        expect(find.textContaining('列進 ${last.month} 月的帳（${now.month} 月付）'), findsOneWidget);
        await close(tester);
      });

      testWidgets('每月固定的改成列入薪資：從正在看的月份起，每月幾號先照薪資那天', (tester) async {
        await start(tester);
        await tester.runAsync(() => repo.saveRecurringExpenseItem(
            _store, RecurringExpenseItem(id: '', name: '外場顧問', category: 'payroll', amount: 12000),
            isNew: true, fromMonth: last));
        await _show(tester, repo, (m) => _expenses(m, last));
        await _tap(tester, find.text('外場顧問').first);
        await _tap(tester, find.byKey(const ValueKey('payable-null')));
        await _tap(tester, find.text('列入薪資').last);
        expect(find.text('照待匯款設定（7 號）'), findsOneWidget);
        await _tap(tester, find.widgetWithText(FilledButton, '儲存'));
        final it = await row(tester, '外場顧問');
        expect((it.kind, it.dueDate, it.detail), ('salary', DateTime(now.year, now.month, 7), '其他支出・每月固定'));
        await close(tester);
      });
    });
