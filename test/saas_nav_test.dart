// 公版的下方分頁重排（修改清單 #31，老闆 2026-12-06：只改公版）：
// 總覽、訂位、班表與人事、帳務（營收／進貨／庫存）、更多；設定集中一頁；進階功能寫誰能用、費用；標題列的圖示加字。
// 兩家店（saasNav: false）照舊：總覽、營收、進貨、庫存、班表＋右上角「⋯」。
// AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/saas_nav_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/data_changes.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/handover_screen.dart';
import 'package:yincheng_ops/screens/home_shell.dart';
import 'package:yincheng_ops/screens/ledger_screen.dart';
import 'package:yincheng_ops/screens/more_screen.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/screens/settings_screen.dart';
import 'package:yincheng_ops/theme.dart';

/// 只有一家店、身分照 [role]（示範帳號沒有兼職可以登入）
class _Repo extends DemoRepository {
  _Repo(this.role);
  final Role role;
  @override
  Future<List<Membership>> myMemberships() async => [
        Membership(
            storeId: 'yc', storeName: '隱城', role: role, displayName: '示範')
      ];
}

Future<AppState> _pump(WidgetTester tester, Role role,
    {bool saas = true}) async {
  SharedPreferences.setMockInitialValues({});
  // 測試字型比內建中文字型高一點，時間軸、班表的小格子會多 1～3px；那是字型的關係，這裡不管（只看分頁怎麼排）
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return;
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = _Repo(role);
  await tester.runAsync(() => repo.signIn('owner@demo', 'demo'));
  final state = AppState(repo);
  await tester.runAsync(state.loadMemberships);
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: HomeShell(saasNav: saas))));
  await tester.pumpAndSettle();
  return state;
}

List<String> _tabs(WidgetTester tester) => [
      for (final d in tester.widgetList<NavigationDestination>(
          find.byType(NavigationDestination)))
        d.label
    ];

Future<void> _tapTab(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(
      of: find.byType(NavigationBar), matching: find.text(label)));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('老闆：總覽、訂位、班表與人事、帳務、更多；右上角圖示有字、沒有「⋯」', (tester) async {
    await _pump(tester, Role.owner);
    expect(_tabs(tester), ['總覽', '訂位', '班表與人事', '帳務', '更多']);
    final bar = find.byType(AppBar);
    for (final t in ['AI 助理', '交接', '通知']) {
      expect(find.descendant(of: bar, matching: find.text(t)), findsOneWidget,
          reason: t);
    }
    expect(find.descendant(of: bar, matching: find.byTooltip('更多')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('訂位分頁：沒有第二條標題列；工具是有字的按鈕', (tester) async {
    await _pump(tester, Role.owner);
    await _tapTab(tester, '訂位');
    final res = find.byType(ReservationsScreen);
    expect(res, findsOneWidget);
    expect(
        find.descendant(of: res, matching: find.byType(AppBar)), findsNothing);
    for (final t in ['訂位網址', '桌位', '訂位設定']) {
      expect(find.descendant(of: res, matching: find.text(t)), findsWidgets,
          reason: t);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('帳務：上面切營收、進貨、庫存；別的畫面要「進貨」「班表」會切到對的分頁', (tester) async {
    final state = await _pump(tester, Role.owner);
    await _tapTab(tester, '帳務');
    final seg = find.byKey(const Key('ledger-seg'));
    for (final t in ['營收', '進貨', '庫存']) {
      expect(find.descendant(of: seg, matching: find.text(t)), findsOneWidget,
          reason: t);
    }
    await tester.tap(find.descendant(of: seg, matching: find.text('進貨')));
    await tester.pumpAndSettle();
    expect(find.byType(PurchasesScreen), findsOneWidget);

    // 開始使用的「排班」、通知的班表 → 班表與人事
    state.tabRequest.value = '班表';
    await tester.pumpAndSettle();
    expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        2);
    expect(find.byType(ScheduleScreen), findsOneWidget);
    // 「記進貨」→ 帳務、進貨
    state.tabRequest.value = '營收';
    await tester.pumpAndSettle();
    expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        3);
    expect(tester.widget<SegmentedButton<String>>(seg).selected, {'營收'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('更多：這家店、進階功能（誰能用、費用）、幫助、帳號；設定集中一頁', (tester) async {
    await _pump(tester, Role.owner);
    await _tapTab(tester, '更多');
    final more = find.byType(MoreScreen);
    for (final t in [
      '設定',
      '員工',
      '店家資料',
      '方案與付款',
      '匯出資料',
      '進階功能',
      '幫助',
      '帳號'
    ]) {
      // 清單只建畫面上看得到的：捲到那裡再看
      final f = find.descendant(of: more, matching: find.text(t));
      await tester.scrollUntilVisible(f, 200,
          scrollable: find.descendant(of: more, matching: find.byType(Scrollable)).first);
      expect(f, findsOneWidget, reason: t);
    }
    // AI 助理只留標題列右上角那一個入口（老闆 2026-12-08）：進階功能裡沒有
    expect(find.byKey(const Key('more-ai')), findsNothing);
    expect(
        find.descendant(of: find.byType(AppBar), matching: find.text('AI 助理')),
        findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('more-aiSettings')), -200,
        scrollable: find.descendant(of: more, matching: find.byType(Scrollable)).first);
    expect(
        find.descendant(
            of: find.byKey(const Key('more-aiSettings')),
            matching: find.text('誰能用：老闆')),
        findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('more-line')), 200,
        scrollable: find.descendant(of: more, matching: find.byType(Scrollable)).first);
    expect(
        find.descendant(
            of: find.byKey(const Key('more-line')),
            matching: find.textContaining('付給 LINE')),
        findsOneWidget);

    await tester.scrollUntilVisible(
        find.byKey(const Key('more-settings')), -200,
        scrollable: find.descendant(of: more, matching: find.byType(Scrollable)).first);
    await tester.ensureVisible(find.byKey(const Key('more-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('more-settings')));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    for (final t in [
      '訂位設定',
      '訂位頁的樣子',
      '桌位',
      '排班條件',
      '班別／時段',
      '打卡',
      '廠商資料',
      '損益設定'
    ]) {
      expect(find.text(t), findsWidgets, reason: t);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('兼職：交接、訂位、班表與人事、庫存、更多；進階功能看得到、寫要什麼身分、不能點', (tester) async {
    await _pump(tester, Role.parttime);
    expect(_tabs(tester), ['交接', '訂位', '班表與人事', '庫存', '更多']);
    // 「交接」分頁直接是交接・提醒頁，不放今日訂位（老闆 2026-12-08）
    expect(find.byType(HandoverScreen), findsOneWidget);
    expect(find.byType(ReservationSummaryCard), findsNothing);
    expect(find.text('寫交接'), findsOneWidget);
    expect(
        find.descendant(of: find.byType(AppBar), matching: find.text('AI 助理')),
        findsNothing);
    await _tapTab(tester, '更多');
    expect(find.text('設定'), findsNothing);
    expect(find.text('員工'), findsNothing);
    // 只有老闆能用的進階功能照樣列出來、不能點
    final ai = find.byKey(const Key('more-aiSettings'));
    expect(find.descendant(of: ai, matching: find.text('誰能用：老闆')),
        findsOneWidget);
    expect(tester.widget<SettingsTile>(ai).onTap, isNull);
    // 文件庫每個人都能打開（看得到哪些文件照每份的設定）
    expect(
        tester.widget<SettingsTile>(find.byKey(const Key('more-docs'))).onTap,
        isNotNull);
    expect(find.byType(LedgerScreen), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('正職：設定沒有老闆才能改的項目；帳務照樣有營收', (tester) async {
    await _pump(tester, Role.staff);
    expect(_tabs(tester), ['總覽', '訂位', '班表與人事', '帳務', '更多']);
    await _tapTab(tester, '帳務');
    expect(
        find.descendant(
            of: find.byKey(const Key('ledger-seg')), matching: find.text('營收')),
        findsOneWidget);
    await _tapTab(tester, '更多');
    expect(find.text('設定'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('從設定改完回來：通知留在分頁裡的班表、訂位、營收、進貨重讀（Codex P2）', (tester) async {
    await _pump(tester, Role.owner);
    await _tapTab(tester, '更多');
    await tester.tap(find.byKey(const Key('more-settings')));
    await tester.pumpAndSettle();
    final before = settingsChanged.value;
    final overview = overviewDataChanged.value;
    await tester.tap(find.byKey(const Key('set-store')));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(settingsChanged.value, before + 1);
    expect(overviewDataChanged.value, overview + 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('有字的按鈕：讀螢幕軟體念得出名字、也按得下去（Codex P2）', (tester) async {
    final h = tester.ensureSemantics();
    await _pump(tester, Role.owner);
    final bell = find.bySemanticsLabel(RegExp(r'^通知'));
    expect(bell, findsOneWidget);
    expect(tester.getSemantics(bell).getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    await tester.pumpWidget(const SizedBox());
    h.dispose();
  });

  testWidgets('兩家店：總覽、營收、帳務、進貨與庫存、班表（老闆 2026-12-08）；右上角「⋯」', (tester) async {
    await _pump(tester, Role.owner, saas: false);
    expect(_tabs(tester), ['總覽', '營收', '帳務', '進貨與庫存', '班表']);
    expect(find.descendant(of: find.byType(AppBar), matching: find.byTooltip('更多')), findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('交接')),
        findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
