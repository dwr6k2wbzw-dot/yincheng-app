// 班表頁盤點的三個改善兩家店也開、打卡卡片改名、老闆店長劃特休改用選單（老闆 2026-12-05）。
// 兩家店這一份的畫面（公版另外在 schedule_saas_entry_screen_test.dart）。人名都是示範資料（虛構）。
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/schedule_month_memory.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/screens/shift_plan_screen.dart';
import 'package:yincheng_ops/theme.dart';

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  group('打卡卡片的標題照裡面放了什麼取名', () {
    test('老闆、店長看得到薪資：打卡・薪資（員工資料在「員工」那一頁）', () {
      expect(attendanceCardTitle(canManage: true, payroll: true, mine: false), '打卡・薪資');
      expect(attendanceCardTitle(canManage: true, payroll: true, mine: true), '打卡・薪資');
    });
    test('看不到薪資的店長（ops 0139）：打卡', () {
      expect(attendanceCardTitle(canManage: true, payroll: false, mine: true), '打卡');
    });
    test('員工：打卡・我的薪資單；還沒對應到人：打卡', () {
      expect(attendanceCardTitle(canManage: false, payroll: true, mine: true), '打卡・我的薪資單');
      expect(attendanceCardTitle(canManage: false, payroll: true, mine: false), '打卡');
    });
  });

  Future<(DemoRepository, List<Membership>)> signIn(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    final ms = await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'x');
      return repo.myMemberships();
    });
    return (repo, ms!);
  }

  Future<void> pump(WidgetTester tester, DemoRepository repo, Widget home) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 4000);
    addTearDown(tester.view.reset);
    final orig = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains('A RenderFlex overflowed by')) return;
      orig?.call(d);
    };
    addTearDown(() => FlutterError.onError = orig);
    await tester.pumpWidget(AppScope(
        state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: home))));
    await tester.pumpAndSettle();
  }

  group('兩家店', () {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1);

    testWidgets('看這個月：直接有「填下個月指休」的入口，點了到下個月的填指休', (tester) async {
      final (repo, ms) = await signIn(tester);
      final m = ms.firstWhere((m) => m.role == Role.owner);
      // 指休照日曆月；每月 1 號半夜班表一打開還是上個月，先指定看這個月
      rememberScheduleMonth(m.storeId, now);
      addTearDown(() => rememberScheduleMonth(m.storeId, bizMonth()));
      await pump(tester, repo, ScheduleScreen(membership: m));
      final tile = find.text('填 ${next.month} 月指休／可以上的日子');
      expect(tile, findsOneWidget);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text('${next.month} 月指休／可以上'), findsOneWidget);
    });

    testWidgets('看這個月：老闆直接有「自動排下個月班表」，點了打開下個月的自動排班（老闆 2027-01-02）', (tester) async {
      final (repo, ms) = await signIn(tester);
      final m = ms.firstWhere((m) => m.role == Role.owner);
      rememberScheduleMonth(m.storeId, now);
      addTearDown(() => rememberScheduleMonth(m.storeId, bizMonth()));
      await pump(tester, repo, ScheduleScreen(membership: m));
      final tile = find.text('自動排 ${next.month} 月班表');
      expect(tile, findsOneWidget);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      final screen = tester.widget<ShiftAutoPlanScreen>(find.byType(ShiftAutoPlanScreen));
      expect(screen.month, next);
    });

    testWidgets('看這個月：老闆直接有「提醒大家填下個月指休」，點了問的是下個月（老闆 2027-01-02）', (tester) async {
      final (repo, ms) = await signIn(tester);
      final m = ms.firstWhere((m) => m.role == Role.owner);
      rememberScheduleMonth(m.storeId, now);
      addTearDown(() => rememberScheduleMonth(m.storeId, bizMonth()));
      await pump(tester, repo, ScheduleScreen(membership: m));
      final tile = find.text('提醒大家填 ${next.month} 月指休');
      expect(tile, findsOneWidget);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text('提醒大家填 ${next.month} 月指休？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    });

    testWidgets('老闆替正職劃特休：點日子跳出選單，直接選特休，再點可以取消', (tester) async {
      final (repo, ms) = await signIn(tester);
      final m = ms.firstWhere((m) => m.role == Role.owner);
      await pump(tester, repo, ShiftRequestScreen(membership: m, month: next));
      expect(find.textContaining('點日子選指休、特休或想上班'), findsOneWidget);
      final day = find.text('10');
      await tester.tap(day.first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('request-pick-off')), findsOneWidget);
      expect(find.byKey(const Key('request-pick-on')), findsOneWidget);
      expect(find.byKey(const Key('request-pick-clear')), findsNothing, reason: '還沒填的日子不用「取消」');
      await tester.tap(find.byKey(const Key('request-pick-special')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('request-pick-special')), findsNothing, reason: '選完選單就關掉');
      expect(find.textContaining('特休 1 天'), findsOneWidget, reason: '一次就劃好特休，不用點兩下');

      await tester.tap(day.first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('request-pick-clear')));
      await tester.pumpAndSettle();
      expect(find.textContaining('特休 1 天'), findsNothing);
    });

    testWidgets('矮的螢幕（手機橫放）：選單可以捲，「取消，不填」點得到（Codex P2）', (tester) async {
      final (repo, ms) = await signIn(tester);
      final m = ms.firstWhere((m) => m.role == Role.owner);
      await pump(tester, repo, ShiftRequestScreen(membership: m, month: next));
      await tester.tap(find.text('10').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('request-pick-off')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('10').first);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(844, 300); // 選單開著的時候變矮
      await tester.pumpAndSettle();
      final clear = find.byKey(const Key('request-pick-clear'));
      await tester.scrollUntilVisible(clear, 60, scrollable: find.byType(Scrollable).last);
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(find.textContaining('目前指休 0 天'), findsOneWidget);
    });
  }, skip: AppConfig.selfSignup);
}
