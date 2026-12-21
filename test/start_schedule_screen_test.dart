// flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/start_schedule_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/staff_import.dart';
import 'package:yincheng_ops/data/start_todo.dart';
import 'package:yincheng_ops/screens/shift_plan_screen.dart';
import 'package:yincheng_ops/screens/staff_screen.dart';
import 'package:yincheng_ops/screens/start_todo.dart';
import 'package:yincheng_ops/theme.dart';

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('新咖啡廳未邀請、未填薪資，確認範本後直接檢查下月缺班、存成草稿', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    final repo = DemoRepository();
    final m = (await t.runAsync(() async {
      await repo.signUp('new@demo', 'password123');
      final store = await repo.signupCreateStore('晨光咖啡', '示範老闆', kind: 'cafe');
      return (await repo.myMemberships()).singleWhere((m) => m.storeId == store);
    }))!;
    final app = AppState(repo)
      ..memberships = [m]
      ..current = m
      ..rolesConfirmed = true;
    final now = bizMonth(), store = m.storeId;
    final next = DateTime(now.year, now.month + 1);
    final prefs = await SharedPreferences.getInstance();

    Future<void> settle() async {
      for (var i = 0; i < 15; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(t.takeException(), isNull);
    }

    Future<void> tap(Finder f) async {
      if (f.evaluate().isEmpty) {
        await t.scrollUntilVisible(f, 240, scrollable: find.byType(Scrollable).first, maxScrolls: 12);
      }
      await t.ensureVisible(f);
      await t.tap(f);
      await settle();
    }

    await t.pumpWidget(AppScope(
      state: app,
      child: MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: Scaffold(body: ListView(children: [StartTodoCard(membership: m)])),
      ),
    ));
    await settle();
    await tap(find.text('排班'));
    expect(find.text('0／4'), findsOneWidget);
    expect(find.text('產生下月班表草稿'), findsOneWidget);
    expect(find.textContaining('邀請同事加入 App'), findsNothing);
    expect(await repo.hasScheduleStaff(store, next), isFalse);
    await tap(find.text('新增或匯入員工'));
    expect(find.byType(StaffScreen), findsOneWidget);
    final imported = await t.runAsync(() => repo.importStaff(store, const [
      StaffImportRow(line: 2, name: '範例甲', kind: '正職'),
      StaffImportRow(line: 3, name: '範例乙', kind: '正職'),
    ], null, 'first-plan'));
    expect(imported!.inserted, 2);
    await t.pageBack();
    await settle();
    expect(find.text('新增或匯入員工'), findsNothing);
    expect(find.text('1／4'), findsOneWidget);
    await tap(find.text('確認班別與時段'));
    expect(find.byType(ShiftMarkOptionsScreen), findsOneWidget);
    await t.pageBack();
    await settle();
    expect(prefs.getBool(startShiftTimesKey(store)), isNot(true));
    await tap(find.text('確認班別與時段'));
    await tap(find.byKey(const Key('confirm-shift-options')));
    expect(find.text('確認班別與時段'), findsNothing);
    expect(find.text('設定每天需要幾人'), findsOneWidget);
    await tap(find.text('設定每天需要幾人'));
    expect(t.widget<ShiftRulesScreen>(find.byType(ShiftRulesScreen)).month, next);
    await tap(find.byKey(const Key('confirm-shift-staffing')));
    expect(find.text('設定每天需要幾人'), findsNothing);
    expect(find.text('3／4'), findsOneWidget);
    await tap(find.text('產生下月班表草稿'));
    expect(t.widget<ShiftAutoPlanScreen>(find.byType(ShiftAutoPlanScreen)).month, next);
    await tap(find.text('確認，開始排班'));
    expect(find.textContaining('缺人'), findsWidgets);
    expect(prefs.getBool(startFirstPlanKey(store)), isNot(true));
    await t.pageBack();
    await settle();
    await tap(find.text('存草稿再離開'));
    expect(await repo.shiftPlanDraft(store, next), isNotNull);
    expect((await repo.shiftMonthStatus(store, next))!.published, isFalse);
    expect(prefs.getBool(startFirstPlanKey(store)), isTrue);
    expect(find.text('產生下月班表草稿'), findsNothing);
    expect(find.text('4／4'), findsOneWidget);
    expect(find.text('查看班表'), findsOneWidget);
    await tap(find.text('查看班表'));
    expect(t.widget<ShiftAutoPlanScreen>(find.byType(ShiftAutoPlanScreen)).month, next);
    expect(find.text('確認，開始排班'), findsNothing);
    expect(find.textContaining('缺人'), findsWidgets);
    await t.pageBack();
    await settle();
    expect((await repo.shiftMonthStatus(store, next))!.published, isFalse);
    await repo.deleteShiftPlanDraft(store, next);
    await tap(find.text('查看班表'));
    expect(find.byType(ShiftAutoPlanScreen), findsNothing);
    expect(app.tabRequest.value, '班表');
    await tap(find.textContaining('看全部'));
    expect(find.text('邀請同事加入 App（選做）'), findsOneWidget);
    expect(t.takeException(), isNull);
  }, skip: !AppConfig.selfSignup);
}
