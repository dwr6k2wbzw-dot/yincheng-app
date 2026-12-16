// 換班：兩格一次對調（ops 0200；老闆 2026-12-05「換班：點兩格互換」）。人名都是示範資料（虛構）。
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/data_changes.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/schedule_health.dart';
import 'package:yincheng_ops/data/shift_planner.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/theme.dart';

ShiftPerson _p(String id, {String kind = 'full'}) => ShiftPerson(id: id, name: id, kind: kind);

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  group('swapIssues（對調之後兩格會不會出問題）', () {
    final month = DateTime(2027, 3);
    ShiftMonth data(Map<String, Map<int, String>> marks) =>
        ShiftMonth(month, [_p('甲'), _p('乙')], marks, const {}, const {}, const []);

    test('沒問題：空的', () {
      final d = data({'甲': {5: 'V'}, '乙': {5: '休'}});
      expect(swapIssues(data: d, setup: const ShiftPlanSetup(), aPerson: '甲', aDay: 5, bPerson: '乙', bDay: 5), isEmpty);
    });
    test('換過去那天填了指休：一定不行（level 0）', () {
      final d = data({'甲': {5: 'V'}, '乙': {5: '休'}});
      const setup = ShiftPlanSetup(requests: {
        '乙': {5: 'off'}
      });
      final issues = swapIssues(data: d, setup: setup, aPerson: '甲', aDay: 5, bPerson: '乙', bDay: 5);
      expect(issues.where((i) => i.level == 0), isNotEmpty);
    });
    test('換完連上太多天：提醒（level 1），只列一次', () {
      // 乙 1～6 號都上班、7 號休；甲 7 號上班。對調 7 號後乙連上 7 天（預設最多 6 天）
      final d = data({
        '甲': {7: 'V'},
        '乙': {for (var i = 1; i <= 6; i++) i: 'V', 7: '休'},
      });
      final issues = swapIssues(data: d, setup: const ShiftPlanSetup(), aPerson: '甲', aDay: 7, bPerson: '乙', bDay: 7);
      expect(issues.where((i) => i.level == 1 && i.personId == '乙'), hasLength(1));
      expect(issues.where((i) => i.level == 0), isEmpty);
    });
    test('少了一個班的那天也看自訂規則：甲上班時乙也要上，乙把那天的班換走要提醒（Codex P2）', () {
      final d = data({
        '甲': {5: 'V'},
        '乙': {5: 'V', 6: '休'},
      });
      const setup = ShiftPlanSetup(pairRules: [PairRule(a: '甲', b: '乙', kind: 'with')]);
      final issues = swapIssues(data: d, setup: setup, aPerson: '乙', aDay: 5, bPerson: '乙', bDay: 6);
      expect(issues.where((i) => i.code == 'pair' && i.days.contains(5)), hasLength(1));
    });
    test('別條規則那天本來就有問題，也不會蓋掉這次新違反的（Codex P2 第二輪）', () {
      final d = ShiftMonth(month, [_p('甲'), _p('乙'), _p('丙'), _p('丁')], {
        '甲': {5: 'V'},
        '乙': {5: 'V', 6: '休'},
        '丙': {5: 'V', 6: 'V'},
      }, const {}, const {}, const []);
      const setup = ShiftPlanSetup(pairRules: [
        PairRule(a: '甲', b: '乙', kind: 'with'),
        PairRule(a: '丙', b: '丁', kind: 'with'),
      ]);
      final issues = swapIssues(data: d, setup: setup, aPerson: '乙', aDay: 5, bPerson: '乙', bDay: 6);
      expect(issues.where((i) => i.code == 'pair' && i.personId == '甲' && i.days.contains(5)), hasLength(1));
    });
    test('換之前就違反的那天不再列（換完也還是違反）', () {
      // 5 號甲上班、乙休：換之前就違反了。乙把 5 號的休跟 6 號的空白對調，5 號乙還是沒上
      final d = data({
        '甲': {5: 'V'},
        '乙': {5: '休'},
      });
      const setup = ShiftPlanSetup(pairRules: [PairRule(a: '甲', b: '乙', kind: 'with')]);
      final issues = swapIssues(data: d, setup: setup, aPerson: '乙', aDay: 5, bPerson: '乙', bDay: 6);
      expect(issues.where((i) => i.code == 'pair'), isEmpty);
    });
    test('不會動到原本的資料', () {
      final d = data({'甲': {5: 'V'}, '乙': {5: '休'}});
      swapIssues(data: d, setup: const ShiftPlanSetup(), aPerson: '甲', aDay: 5, bPerson: '乙', bDay: 5);
      expect(d.mark('甲', 5), 'V');
      expect(d.mark('乙', 5), '休');
    });
  });

  testWidgets('老闆：點一格選「換班」、再點另一格、確定，兩格對調', (tester) async {
    final semantics = tester.ensureSemantics();
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    final ms = (await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'x');
      return repo.myMemberships();
    }))!;
    final m = ms.firstWhere((m) => m.role == Role.owner);
    final today = bizToday();
    var sm = (await tester.runAsync(() => repo.shiftMonth(m.storeId, today)))!;
    // 示範班表 3 個正職、每週各休 2 天，每月 2、9、16、23、30 號剛好沒人休（2026-12-16 這條因此沒過）：
    // 那幾天先把最後一個正職今天改成休，再測對調
    final fulls = sm.people.where((p) => p.active && p.isFull).toList();
    if (!fulls.any((p) => sm.mark(p.id, today.day) == '休')) {
      await tester.runAsync(() => repo.setShift(m.storeId, fulls.last.id, today, '休'));
      sm = (await tester.runAsync(() => repo.shiftMonth(m.storeId, today)))!;
    }
    // 找今天記號不一樣、而且對調不會被擋的兩個正職（休↔上班最常見）
    final full = sm.people.where((p) => p.active && p.isFull).toList();
    late ShiftPerson a, b;
    var found = false;
    for (final x in full) {
      for (final y in full) {
        final mx = sm.mark(x.id, today.day), my = sm.mark(y.id, today.day);
        if (x.id != y.id && mx != null && my != null && ShiftMonth.isOn(mx) && my == '休') {
          a = x;
          b = y;
          found = true;
        }
      }
    }
    expect(found, isTrue, reason: '示範資料今天要有一個上班、一個休的正職');
    final ma = sm.mark(a.id, today.day), mb = sm.mark(b.id, today.day);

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
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: ScheduleScreen(membership: m)))));
    await tester.pumpAndSettle();

    final md = DateFormat('M/d（E）', 'zh_TW').format(today);
    Finder cellOf(ShiftPerson p) => find.bySemanticsLabel(RegExp('^${RegExp.escape(p.label)}，${RegExp.escape(md)}，'));
    await tester.tap(cellOf(a));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shift-swap-start')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shift-swap-banner')), findsOneWidget);
    await tester.tap(cellOf(b));
    await tester.pumpAndSettle();
    expect(find.text('把這兩格對調？'), findsOneWidget);
    final ov = overviewDataChanged.value;
    await tester.tap(find.text('對調'));
    await tester.pumpAndSettle();
    expect(overviewDataChanged.value, ov + 1, reason: '換班後總覽的人事要重算（驗收報告 GPT63C 01）');
    expect(find.byKey(const Key('shift-swap-banner')), findsNothing);

    final after = (await tester.runAsync(() => repo.shiftMonth(m.storeId, today)))!;
    expect(after.mark(a.id, today.day), mb);
    expect(after.mark(b.id, today.day), ma);
    expect(find.text('已對調'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4)); // 上方提示 3 秒後收起
    semantics.dispose();
  });

  testWidgets('改班（清掉一格）：總覽跟著重算，不用重新整理（驗收報告 GPT63C 01）', (tester) async {
    final semantics = tester.ensureSemantics();
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    final ms = (await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'x');
      return repo.myMemberships();
    }))!;
    final m = ms.firstWhere((m) => m.role == Role.owner);
    final today = bizToday();
    final sm = (await tester.runAsync(() => repo.shiftMonth(m.storeId, today)))!;
    final a = sm.people.firstWhere((p) => p.active && p.isFull && ShiftMonth.isOn(sm.mark(p.id, today.day)));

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
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: ScheduleScreen(membership: m)))));
    await tester.pumpAndSettle();

    final md = DateFormat('M/d（E）', 'zh_TW').format(today);
    await tester.tap(find.bySemanticsLabel(RegExp('^${RegExp.escape(a.label)}，${RegExp.escape(md)}，')));
    await tester.pumpAndSettle();
    final ov = overviewDataChanged.value;
    await tester.tap(find.text('清除'));
    await tester.pumpAndSettle();
    expect(overviewDataChanged.value, ov + 1);
    final after = (await tester.runAsync(() => repo.shiftMonth(m.storeId, today)))!;
    expect(after.mark(a.id, today.day), isNull);
    semantics.dispose();
  });
}
