// 班表頁優化盤點（2026-12-05）第一批：寫錯、按了沒反應、走不下去的地方。
// 人名都是示範資料（虛構）。畫面會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/schedule_fixes_screen_test.dart
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/shift_planner.dart';
import 'package:yincheng_ops/screens/payroll_screen.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/screens/shift_history_screen.dart';
import 'package:yincheng_ops/screens/shift_plan_screen.dart';
import 'package:yincheng_ops/services/net_back.dart';
import 'package:yincheng_ops/theme.dart';

final _owner = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  Future<T> signInAs<T extends DemoRepository>(WidgetTester tester, T repo) async {
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(() => repo.signIn('owner@x', 'x'));
    return repo;
  }

  Future<DemoRepository> signIn(WidgetTester tester) => signInAs(tester, DemoRepository());

  Future<void> pump(WidgetTester tester, DemoRepository repo, Widget home, {Size size = const Size(1440, 4000)}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    // 班表週格子在測試字型下高 1px、卡片裡的清單列在偵錯版會提醒點按效果看不到（都是 main 上就有的）：
    // 只略過這兩種，其他錯誤照常讓測試失敗
    final orig = FlutterError.onError;
    FlutterError.onError = (d) {
      final e = d.exceptionAsString();
      if (e.contains('A RenderFlex overflowed by') || e.contains('ListTile background color or ink splashes may be invisible')) return;
      orig?.call(d);
    };
    addTearDown(() => FlutterError.onError = orig);
    await tester.pumpWidget(AppScope(
        state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: home))));
    await tester.pumpAndSettle();
  }

  // 老闆 2026-12-06：今天那一格整格金色圓角底、字深色（原本只有數字變金色）
  testWidgets('週格子標題：今天整格金色圓角底、字深色，寬度跟其他天一樣', (tester) async {
    final repo = await signIn(tester);
    await pump(tester, repo, ScheduleScreen(membership: _owner));
    final today = bizToday();
    Finder headerBox(Finder text) =>
        find.ancestor(of: text, matching: find.byWidgetPredicate((w) => w is Container && w.constraints?.maxHeight == 36)).first;
    final dayText = find.byWidgetPredicate(
        (w) => w is Text && w.data == '${today.day}' && w.style?.color == AppColors.onPrimary && w.style?.fontWeight == FontWeight.w700);
    expect(dayText, findsOneWidget, reason: '今天的日期字換成深色');
    final box = tester.widget<Container>(headerBox(dayText));
    final deco = box.decoration! as BoxDecoration;
    expect(deco.color, AppColors.primary, reason: '金色底');
    expect(deco.borderRadius, isNotNull, reason: '圓角');
    const wd = ['日', '一', '二', '三', '四', '五', '六'];
    expect(find.descendant(of: headerBox(dayText), matching: find.text(wd[today.weekday % 7])).evaluate().single.widget,
        isA<Text>().having((t) => t.style?.color, '星期的字', AppColors.onPrimary));
    // 其他天沒有底色、寬度一樣（不會擠到旁邊）
    final others = find.byWidgetPredicate((w) =>
        w is Container && w.constraints?.maxHeight == 36 && (w.decoration as BoxDecoration?)?.color == null);
    expect(others, findsWidgets);
    expect(tester.getSize(headerBox(dayText)).width, tester.getSize(others.first).width);
  });

  testWidgets('月統計視窗：畫面很矮（手機鍵盤打開）時內容可以捲，到職日不會疊在按鈕上', (tester) async {
    final repo = await signIn(tester);
    final people = (await tester.runAsync(() => repo.shiftMonth('yc', bizMonth())))!.people;
    final name = people.firstWhere((p) => p.isFull).shortLabel;
    await pump(tester, repo, ScheduleScreen(membership: _owner));
    await tester.tap(find.descendant(of: find.byType(Table), matching: find.text(name)).last);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);

    // 鍵盤打開：可以用的高度只剩一半
    tester.view.physicalSize = const Size(390, 480);
    await tester.pumpAndSettle();
    final hire = find.text('到職日');
    await tester.ensureVisible(hire);
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, '儲存');
    expect(tester.getRect(hire).bottom, lessThanOrEqualTo(tester.getRect(save).top),
        reason: '捲到最下面時，到職日要在按鈕上方（不是疊在按鈕上、也不是跑到視窗外）');
    expect(tester.getRect(save).bottom, lessThanOrEqualTo(480));
    // 特休那一格要寫清楚是特休
    expect(find.widgetWithText(TextField, '特休 ${bizMonth().month} 月底改成剩幾天'), findsOneWidget);
  });

  testWidgets('員工：沒填名字就按新增，留在這一頁提示；填了才建立', (tester) async {
    final repo = await signIn(tester);
    await pump(tester, repo, ScheduleScreen(membership: _owner));
    // 修改清單 #30：班表頁「排班人員」只管排班身份、加入排班；新增員工在員工資料，先選「只加到班表」
    await tester.tap(find.widgetWithText(OutlinedButton, '排班人員'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('shift-people-staff')));
    await tester.tap(find.byKey(const Key('shift-people-staff')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    // 新增員工一頁填完（ops 0252）：沒填名字按新增，留在這一頁、名字下面寫原因
    await tester.ensureVisible(find.byKey(const Key('staff-add-go')));
    await tester.tap(find.byKey(const Key('staff-add-go')));
    await tester.pumpAndSettle();
    expect(find.text('請填名字'), findsOneWidget);
    expect(find.byKey(const Key('staff-add-pin')), findsNothing);

    await tester.enterText(find.byKey(const Key('staff-add-name')), '測試新人');
    await tester.pumpAndSettle();
    expect(find.text('請填名字'), findsNothing);
    await tester.tap(find.byKey(const Key('staff-add-go')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('staff-add-pin')), findsOneWidget);
    await tester.tap(find.byKey(const Key('staff-add-done')));
    await tester.pumpAndSettle();
    expect(find.text('測試新人'), findsWidgets);
  });

  testWidgets('排班條件：還沒存的人數，存了別的設定、斷網後自己重讀都留著（GPT 複驗 SP30）', (tester) async {
    final repo = await signInAs(tester, _Flaky());
    final month = bizMonth();
    final data = (await tester.runAsync(() => repo.shiftMonth('yc', month)))!;
    Future<List<int>> needs() async {
      final s = (await tester.runAsync(() => repo.shiftPlanSetup('yc', month)))!.staffing;
      return [for (var w = 1; w <= 7; w++) s[w]?.need ?? 3];
    }

    final before = await needs();
    NetBack.reset(probe: () async => !repo.offline);
    addTearDown(NetBack.reset);
    await pump(tester, repo,
        ShiftRulesScreen(membership: _owner, month: month, people: data.people, options: data.options));
    await tester.tap(find.byTooltip('增加').first); // 第一個有營業的星期多一個人，先不存
    await tester.pumpAndSettle();
    final save = find.byKey(const Key('confirm-shift-staffing'));
    expect(save, findsOneWidget);
    Future<void> saveDeadline() async {
      await tester.tap(find.text('員工填寫截止日'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('儲存')));
      await tester.pumpAndSettle();
    }

    await saveDeadline();
    expect(save, findsOneWidget, reason: '存了別的設定');
    repo.offline = true; // 存好了，讀回來的時候斷線
    await saveDeadline();
    expect(find.text(noNetworkText), findsOneWidget);
    repo.offline = false;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text(noNetworkText), findsNothing, reason: '網路回來自己重讀');
    expect(await needs(), before, reason: '還沒按儲存');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect([for (final (i, n) in (await needs()).indexed) if (n != before[i]) n - before[i]], [1]);
    expect(save, findsNothing, reason: '存好了');
  });

  testWidgets('自動排班：讀了兩次、先送的晚回來，不會蓋掉後來讀到的草稿（GPT 複驗 SP30）', (tester) async {
    final repo = await signInAs(tester, _Flaky());
    ShiftPlanDraft draft(String who) => ShiftPlanDraft(const {}, const {}, who, DateTime(2026, 12, 30));
    final slow = Completer<ShiftPlanDraft>();
    repo.drafts = [() => throw _Flaky.failed, () => slow.future, () async => draft('後來讀到的')];
    await pump(tester, repo, ShiftAutoPlanScreen(membership: _owner, month: bizMonth(), markBg: (_) => null));
    expect(find.text(noNetworkText), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('重試'));
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('存起來的草稿（後來讀到的'), findsOneWidget);
    slow.complete(draft('先送的'));
    await tester.pumpAndSettle();
    expect(find.textContaining('存起來的草稿（後來讀到的'), findsOneWidget);
    expect(find.textContaining('先送的'), findsNothing);
  });

  testWidgets('排上班被指休擋下：視窗上可以直接去「填指休」，而且先選好那個人', (tester) async {
    final repo = await signIn(tester);
    final month = bizMonth(), today = bizToday();
    final first = (await tester.runAsync(() => repo.shiftMonth('yc', month)))!.people.firstWhere((p) => p.isFull);
    await tester.runAsync(() => repo.setShiftRequest('yc', first.id, today, 'off'));
    final semantics = tester.ensureSemantics();
    await pump(tester, repo, ScheduleScreen(membership: _owner));
    await tester.tap(find.bySemanticsLabel(RegExp('^${RegExp.escape(first.label)}，${today.month}/${today.day}（')));
    await tester.pumpAndSettle();
    // 選一個時段（一定跟原本那格不一樣，而且是上班）
    await tester.tap(find.textContaining(RegExp(r'^\d\d:\d\d-\d\d:\d\d$')).first);
    await tester.pumpAndSettle();
    expect(find.text('這格不能排上班'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '去填指休'));
    await tester.pumpAndSettle();
    expect(find.text('${month.month} 月指休／可以上'), findsOneWidget);
    expect(find.textContaining('${first.label}・正職'), findsOneWidget, reason: '先選好被擋下來的那個人');
    semantics.dispose();
  });

  testWidgets('自訂規則顯示全名（不是暱稱）', (tester) async {
    final repo = await signIn(tester);
    final sm = (await tester.runAsync(() => repo.shiftMonth('yc', bizMonth())))!;
    final a = sm.people[0], b = sm.people[1];
    expect(a.fullName, isNotNull);
    expect(a.label, isNot(a.name), reason: '示範資料的全名跟暱稱不一樣，才測得出來');
    await tester.runAsync(() => repo.addShiftPairRule('yc', a.id, b.id, 'apart'));
    await pump(tester, repo, ShiftRulesScreen(membership: _owner, month: bizMonth(), people: sm.people, options: sm.options));
    expect(find.text('${a.label} 跟 ${b.label} 不能同一天上班'), findsOneWidget);
  });

  testWidgets('修改紀錄顯示全名（不是暱稱）', (tester) async {
    final repo = await signIn(tester);
    final sm = (await tester.runAsync(() => repo.shiftMonth('yc', bizMonth())))!;
    final changed = sm.people.firstWhere((p) => p.id == 'f1');
    expect(changed.label, isNot(changed.name));
    await pump(tester, repo, ShiftHistoryScreen(membership: _owner, month: bizMonth(), people: sm.people));
    await tester.tap(find.textContaining('手動修改').first);
    await tester.pumpAndSettle();
    expect(find.text(changed.label), findsWidgets);
    expect(find.text(changed.name), findsNothing);
  });

  group('薪資頁', () {
    final month = DateTime(bizToday().year, bizToday().month - 1, 1); // 畫面預設上個月

    testWidgets('清單上的「支出 −\$…」整段不斷行（不會只剩一個負號留在上一行）', (tester) async {
      final repo = await signIn(tester);
      await tester.runAsync(() => repo.preparePayroll('yc', month));
      await pump(tester, repo, PayrollScreen(membership: _owner, attendanceEnabled: true), size: const Size(390, 3000));
      // 字跟字中間都是 U+2060、空白是不斷行空白：拿掉之後還是原本那段字
      final texts = tester
          .widgetList<Text>(find.byWidgetPredicate((w) => w is Text && (w.data ?? '').contains('支\u2060出')))
          .map((t) => t.data!)
          .toList();
      expect(texts, isNotEmpty, reason: '示範資料有人有勞健保支出');
      for (final t in texts) {
        final chunk = RegExp('支\u2060出[^・]*').firstMatch(t)!.group(0)!;
        expect(chunk.replaceAll('\u2060', '').replaceAll('\u00A0', ' '), matches(RegExp(r'^支出 −\$[\d,]+$')));
        expect(chunk.contains(' '), isFalse, reason: '中間不能有可以斷行的空白');
        expect(chunk.replaceAll('\u2060', '').length * 2 - 1, chunk.length, reason: '每兩個字中間都有 U+2060');
      }
    });

    testWidgets('重新開啟：沒寫原因就按，留在視窗裡提示；寫了才重新開啟', (tester) async {
      final repo = await signIn(tester);
      await tester.runAsync(() async {
        await repo.preparePayroll('yc', month);
        for (final r in await repo.payrollMonth('yc', month)) {
          if (r.missingRate) await repo.setPayrollExempt('yc', r.personId, true);
        }
        await repo.publishPayroll('yc', month);
      });
      await pump(tester, repo, PayrollScreen(membership: _owner, attendanceEnabled: true));
      await tester.tap(find.widgetWithText(OutlinedButton, '重新開啟'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '重新開啟'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget, reason: '沒寫原因不能關掉視窗');
      expect(find.text('請寫原因（至少 2 個字）'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, '原因（必填）'), '加班時數填錯');
      await tester.pumpAndSettle();
      expect(find.text('請寫原因（至少 2 個字）'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, '重新開啟'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect((await tester.runAsync(() => repo.payrollReport('yc', month)))!.published, isFalse);
    });

    testWidgets('加班費算法：固定時薪沒填就按儲存，留在視窗裡提示', (tester) async {
      final repo = await signIn(tester);
      await tester.runAsync(() async {
        await repo.preparePayroll('yc', month);
        await repo.setPayrollOvertime('yc', 'fixed', 200);
      });
      await pump(tester, repo, PayrollScreen(membership: _owner, attendanceEnabled: true));
      await tester.tap(find.widgetWithText(TextButton, '修改'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, '加班時薪'), '');
      await tester.tap(find.widgetWithText(FilledButton, '儲存'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget, reason: '沒填不能關掉視窗當作存好了');
      expect(find.text('請填大於 0 的數字（例如 200）'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, '加班時薪'), '220');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '儲存'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect((await tester.runAsync(() => repo.payrollSettings('yc')))!.otRate, 220);
    });
  });
}

/// 讀排班條件會斷線、讀草稿的快慢可以指定
class _Flaky extends DemoRepository {
  static final failed = Exception('ClientException: Load failed, uri=https://x');
  bool offline = false;
  List<Future<ShiftPlanDraft?> Function()> drafts = [];

  @override
  Future<ShiftPlanSetup> shiftPlanSetup(String storeId, DateTime month) async =>
      offline ? throw failed : super.shiftPlanSetup(storeId, month);

  @override
  Future<ShiftPlanDraft?> shiftPlanDraft(String storeId, DateTime month) async =>
      drafts.isEmpty ? super.shiftPlanDraft(storeId, month) : drafts.removeAt(0)();
}
