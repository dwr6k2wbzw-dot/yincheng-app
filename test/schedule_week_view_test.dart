// 班表的週檢視（修改清單 #52，只在公版）：切「週」、左右換週、跨月排滿七天、點另一個月的格子照樣能改班、
// 記住上次用週檢視。人名都是示範資料（虛構）。AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/schedule_week_view_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/schedule_week.dart';
import 'package:yincheng_ops/data/schedule_month_memory.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/common.dart' show SectionCard;
import 'package:yincheng_ops/widgets/follow_biz_day.dart' show isMonthOf;

Future<(DemoRepository, Membership)> _owner(WidgetTester tester) async {
  final repo = DemoRepository();
  final ms = (await tester.runAsync(() async {
    await repo.signIn('owner@demo', 'x');
    return repo.myMemberships();
  }))!;
  return (repo, ms.firstWhere((m) => m.role == Role.owner));
}

Future<void> _pump(WidgetTester tester, DemoRepository repo, Membership m,
    {bool? allowWeekView = true}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1200, 4000);
  addTearDown(tester.view.reset);
  final orig = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('A RenderFlex overflowed by')) return;
    orig?.call(d);
  };
  addTearDown(() => FlutterError.onError = orig);
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: Scaffold(
              body: ScheduleScreen(
                  membership: m, allowWeekView: allowWeekView)))));
  await tester.pumpAndSettle();
}

String _range(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('week-range'))).data!;

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('今天直接列出上班、跨夜時段和休假，格子和圖例用 V，公布前仍檢查缺人', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final (repo, m) = await _owner(tester);
    final today = bizToday();
    rememberScheduleMonth(m.storeId, bizMonth());
    final sm = (await tester.runAsync(() => repo.shiftMonth(m.storeId, today)))!;
    final full = sm.people.where((p) => p.active && p.isFull).toList();
    final part = sm.people.firstWhere((p) => p.active && !p.isFull);
    await tester.runAsync(() async {
      await repo.setShift(m.storeId, full.first.id, today, 'V');
      await repo.setShift(m.storeId, full.last.id, today, '休');
      await repo.setShift(m.storeId, part.id, today, '18:00-01:30');
      await repo.setShiftStaffingDay(m.storeId, today, sm.people.length);
    });
    await _pump(tester, repo, m);
    final on = find.textContaining(RegExp(r'^上班：'));
    final off = find.textContaining(RegExp(r'^休：'));
    final attendance = find.text('打卡・薪資');
    for (final size in const [Size(1200, 4000), Size(390, 844)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      final names = tester.widget<Text>(on);
      expect(names.data, contains(full.first.shortLabel));
      expect(names.data, contains('${part.shortLabel}（18:00-01:30）'));
      expect(names.maxLines, isNull);
      expect(tester.widget<Text>(off).data, contains(full.last.shortLabel));
      // 手機高度：排好的月份先看到格子，打卡薪資在班表下面（還沒捲到就沒建立）
      if (size.height > 2000) expect(tester.getTopLeft(attendance).dy, greaterThan(tester.getBottomLeft(off).dy));
      expect(find.byKey(const Key('schedule-shortages')), findsNothing);
    }
    await tester.tap(find.byKey(const Key('schedule-publish')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('schedule-short-${today.day}')), findsOneWidget);
    await tester.tap(find.byKey(const Key('schedule-publish-back')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('連續週'));
    await tester.pumpAndSettle();
    final cell = find.byKey(Key('week-cell-${full.first.id}-${today.month}-${today.day}'));
    expect(find.descendant(of: cell, matching: find.text('V')), findsOneWidget);
    tester.view.physicalSize = const Size(1200, 4000);
    await tester.pumpAndSettle();
    expect(find.text('圖例'), findsOneWidget); // 一開始打開，按了可以收起來（操作驗收 2026-12-22）
    final legend = find.ancestor(of: find.text('上班'), matching: find.byType(Row)).first;
    expect(find.descendant(of: legend, matching: find.text('V')), findsOneWidget);
    expect(find.text('上'), findsNothing);
  });

  testWidgets('指休入口是獨立卡片，直接顯示期限和箭頭，點卡片可進下個月', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final (repo, m) = await _owner(tester);
    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1).month;
    rememberScheduleMonth(m.storeId, now);
    addTearDown(() => rememberScheduleMonth(m.storeId, bizMonth()));
    await _pump(tester, repo, m, allowWeekView: false);
    final title = find.text('填 $next 月指休／可以上的日子');
    final card = find.ancestor(of: title, matching: find.byType(SectionCard));
    final hint = find.descendant(of: card, matching: find.textContaining('替大家填，或請大家 ${now.month}/'));
    for (final size in const [Size(1200, 4000), Size(390, 844)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(title, 300, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      expect(find.descendant(of: card, matching: find.byIcon(Icons.event_busy_outlined)), findsOneWidget);
      expect(find.descendant(of: card, matching: find.byIcon(Icons.chevron_right)), findsWidgets);
      expect(hint, findsOneWidget);
      expect(tester.getTopLeft(hint).dy, greaterThan(tester.getTopLeft(title).dy));
      // 手機高度捲到這張卡時，上面那張可能已經捲出畫面、不在了，順序在高的畫面比
      if (size.height > 2000) {
        expect(tester.getTopLeft(card).dy, greaterThan(tester.getBottomLeft(find.text('打卡・薪資')).dy));
      }
      expect(find.ancestor(of: title, matching: find.byType(TextButton)), findsNothing);
    }
    await tester.ensureVisible(hint);
    await tester.tap(hint);
    await tester.pumpAndSettle();
    expect(find.text('$next 月指休／可以上'), findsOneWidget);
  });

  testWidgets('排好的月份：老闆打開先看到格子，打卡薪資、填指休在下面，自己那一列標金色（兩家店也一樣，老闆 2026-12-22）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final (repo, m) = await _owner(tester);
    rememberScheduleMonth(m.storeId, bizMonth());
    final sm = (await tester.runAsync(() => repo.shiftMonth(m.storeId, bizToday())))!;
    final me = sm.people.firstWhere((p) => p.userId != null && p.userId == repo.currentUserId);
    final other = sm.people.firstWhere((p) => p.active && p.isFull && p.id != me.id);
    await _pump(tester, repo, m, allowWeekView: false);
    double top(Finder f) => tester.getTopLeft(f.first).dy;
    final grid = find.text('正職');
    expect(top(find.text('打卡・薪資')), greaterThan(top(grid)));
    // 每月 1 號半夜（日曆換月了、還沒換日）沒有這張卡：指休的截止日照日曆日算
    if (isMonthOf(bizMonth(), DateTime.now())) {
      expect(top(find.textContaining('月指休／可以上的日子')), greaterThan(top(grid)));
    }
    // 圖例緊跟著格子，在那幾張卡前面
    expect(top(find.text('兼職時段')), lessThan(top(find.text('打卡・薪資'))));
    // 卡片攤開，不用再點一下才看到按鈕
    expect(find.widgetWithText(OutlinedButton, '出勤管理'), findsOneWidget);
    Color? name(ShiftPerson p) => tester.widget<Text>(find.text(p.shortLabel).first).style?.color;
    expect(name(me), AppColors.primary);
    expect(name(other), isNot(AppColors.primary));
  });

  testWidgets('兩家店（沒有開週檢視）：沒有月／週切換', (tester) async {
    SharedPreferences.setMockInitialValues({'schedule_week_view': true});
    final (repo, m) = await _owner(tester);
    await _pump(tester, repo, m, allowWeekView: false);
    expect(find.byKey(const Key('schedule-view')), findsNothing);
    expect(find.byKey(const Key('week-range')), findsNothing);
  });

  testWidgets('切週檢視、換週、跨月排滿七天，點另一個月的格子改班', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final (repo, m) = await _owner(tester);
    await _pump(tester, repo, m);

    // 一開始是月檢視：標題是「yyyy 年 M 月」
    final month0 = bizMonth();
    expect(find.text(DateFormat('yyyy 年 M 月', 'zh_TW').format(month0)),
        findsOneWidget);

    await tester.tap(find.text('連續週'));
    await tester.pumpAndSettle();
    final start0 = sundayOf(bizToday());
    expect(_range(tester), weekRangeText(start0));
    final prefs = (await tester.runAsync(SharedPreferences.getInstance))!;
    expect(prefs.getBool('schedule_week_view'), isTrue, reason: '記住這支手機用週檢視');

    // 往後換到第一個跨月的週
    var ws = start0;
    var k = 0;
    while (ws.month == DateTime(ws.year, ws.month, ws.day + 6).month) {
      ws = DateTime(ws.year, ws.month, ws.day + 7);
      k++;
    }
    for (var i = 0; i < k; i++) {
      await tester.tap(find.byKey(const Key('week-next')));
      await tester.pumpAndSettle();
    }
    expect(_range(tester), weekRangeText(ws));
    final next = DateTime(ws.year, ws.month + 1, 1); // 這週跨到的下個月 1 號
    // 換月的那一欄寫「M/1」
    expect(find.text('${next.month}/1'), findsOneWidget);

    // 點下個月 1 號的格子：跳出改班的選單（標題是那個人和那天），選「休」
    final sm = (await tester.runAsync(() => repo.shiftMonth(m.storeId, next)))!;
    final p = sm.people.firstWhere((x) => x.active && x.isFull);
    final cell = find.byKey(Key('week-cell-${p.id}-${next.month}-1'));
    expect(cell, findsOneWidget);
    await tester.ensureVisible(cell);
    await tester.tap(cell);
    await tester.pumpAndSettle();
    expect(
        find.text('${p.label}・${DateFormat('M/d（E）', 'zh_TW').format(next)}'),
        findsOneWidget);
    await tester.tap(find.descendant(
        of: find.byType(BottomSheet), matching: find.text('休')));
    await tester.pumpAndSettle();
    final after =
        (await tester.runAsync(() => repo.shiftMonth(m.storeId, next)))!;
    expect(after.mark(p.id, 1), '休');
    // 畫面上還是同一週
    expect(_range(tester), weekRangeText(ws));

    // 再往回換到一開始那週
    for (var i = 0; i < k; i++) {
      await tester.tap(find.byKey(const Key('week-prev')));
      await tester.pumpAndSettle();
    }
    expect(_range(tester), weekRangeText(start0));

    // 切回月檢視：看的是那一週所在的月份
    await tester.tap(find.text('本月分週'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('week-range')), findsNothing);
    expect(prefs.getBool('schedule_week_view'), isFalse);
  });

  testWidgets('上次用週檢視：打開就是週檢視', (tester) async {
    SharedPreferences.setMockInitialValues({'schedule_week_view': true});
    final (repo, m) = await _owner(tester);
    await _pump(tester, repo, m);
    expect(_range(tester), weekRangeText(sundayOf(bizToday())));
  });

  testWidgets('連續週跨月點格取消，不會沿用前月公布時間或草稿', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final (repo, m) = await _owner(tester);
    var month = DateTime(bizMonth().year + 1, 1);
    while (DateTime(month.year, month.month + 1).weekday == DateTime.sunday) {
      month = DateTime(month.year, month.month + 1);
    }
    final next = DateTime(month.year, month.month + 1);
    rememberScheduleMonth(m.storeId, month);
    await tester.runAsync(() => repo.publishShiftMonth(m.storeId, month));
    await tester.runAsync(() => repo.saveShiftPlanDraft(m.storeId, month, {}, {}));
    await _pump(tester, repo, m);
    expect(find.textContaining('${month.month} 月班表已公布'), findsOneWidget);
    expect(find.text('繼續編輯 ${month.month} 月草稿'), findsOneWidget);
    await tester.tap(find.text('連續週'));
    await tester.pumpAndSettle();
    final sm = (await tester.runAsync(() => repo.shiftMonth(m.storeId, next)))!;
    final p = sm.people.firstWhere((x) => x.active && x.isFull);
    final cell = find.byKey(Key('week-cell-${p.id}-${next.month}-1'));
    for (var i = 0; i < 6 && cell.evaluate().isEmpty; i++) {
      await tester.tap(find.byKey(const Key('week-next')));
      await tester.pumpAndSettle();
    }
    await tester.tap(cell);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
    await tester.tap(find.text('本月分週'));
    await tester.pumpAndSettle();
    expect(find.text('${next.month} 月班表還沒公布'), findsOneWidget);
    expect(find.text('繼續編輯 ${next.month} 月草稿'), findsNothing);
    rememberScheduleMonth(m.storeId, bizMonth());
  });

  testWidgets('已存的自動排班會直接回到草稿，星期表點人名核對時數', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final (repo, m) = await _owner(tester);
    final month = bizMonth();
    rememberScheduleMonth(m.storeId, month);
    final sm = (await tester.runAsync(() => repo.shiftMonth(m.storeId, month)))!;
    await tester.runAsync(() => repo.saveShiftPlanDraft(m.storeId, month, sm.marks, {}));
    await _pump(tester, repo, m);
    expect(find.text('繼續編輯 ${month.month} 月草稿'), findsOneWidget);
    final p = sm.people.firstWhere((x) => x.active && x.isFull);
    await tester.tap(find.byKey(Key('schedule-week-hours-${p.id}')));
    await tester.pumpAndSettle();
    expect(find.text('${p.label}・本週時數'), findsOneWidget);
    expect(find.textContaining('畫面所列日期共'), findsOneWidget);
  });

  testWidgets('同一時間要另確認隔日，按返回修改保留時段', (tester) async {
    SharedPreferences.setMockInitialValues({'schedule_week_view': true});
    final (repo, m) = await _owner(tester);
    rememberScheduleMonth(m.storeId, bizMonth());
    final today = bizToday();
    final sm = (await tester.runAsync(() => repo.shiftMonth(m.storeId, today)))!;
    final p = sm.people.firstWhere((x) => x.active && !x.isFull);
    await _pump(tester, repo, m);
    await tester.tap(find.byKey(Key('week-cell-${p.id}-${today.month}-${today.day}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('其他時段'));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('shift-manual-range'));
    await tester.enterText(field, '18:00-18:00');
    await tester.pumpAndSettle();
    expect(find.text('18:00 → 隔日 18:00，共 24 小時'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '確定'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shift-confirm-24h')), findsOneWidget);
    await tester.tap(find.text('返回修改'));
    await tester.pumpAndSettle();
    expect(find.text('18:00-18:00'), findsWidgets);
    await tester.enterText(field, '19:00-01:30');
    await tester.pumpAndSettle();
    expect(find.text('19:00 → 隔日 01:30，共 6.5 小時'), findsOneWidget);
  });
}
