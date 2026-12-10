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
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/theme.dart';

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
}
