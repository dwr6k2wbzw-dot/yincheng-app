// 實測 1210 第二批（老闆 2026-12-11）畫面：#9 班表頂部公布狀態＋公布鈕、#18 一次新增一排桌、#20 薪資按鈕跟著月份。
// 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/r27b_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/reservation_timeline.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/theme.dart';

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  Future<(DemoRepository, Membership)> signIn(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    final ms = await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'x');
      return repo.myMemberships();
    });
    return (repo, ms!.singleWhere((m) => m.storeId == 'yc'));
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

  testWidgets('#9 班表頂部：還沒公布 → 按「公布班表」確認 → 已公布', (tester) async {
    final (repo, m) = await signIn(tester);
    await pump(tester, repo, ScheduleScreen(membership: m));
    final month = bizMonth().month;
    expect(find.text('$month 月班表還沒公布'), findsOneWidget);
    await tester.tap(find.byKey(const Key('schedule-publish')));
    await tester.pumpAndSettle();
    expect(find.text('公布 $month 月班表？'), findsOneWidget);
    await tester.tap(find.byKey(const Key('schedule-publish-go')));
    await tester.pumpAndSettle();
    expect(find.textContaining('$month 月班表已公布'), findsOneWidget);
    expect(find.text('再公布一次'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('#20 班表頁的薪資按鈕跟著正在看的月份', (tester) async {
    final (repo, m) = await signIn(tester);
    await pump(tester, repo, ScheduleScreen(membership: m));
    final month = bizMonth().month;
    final card = find.text('打卡・薪資・員工資料');
    if (card.evaluate().isNotEmpty) {
      await tester.tap(card);
      await tester.pumpAndSettle();
    }
    expect(find.widgetWithText(OutlinedButton, '$month 月薪資'), findsOneWidget);
  });

  testWidgets('#18 一次新增一排桌：A1～A3，已經有的跳過', (tester) async {
    final (repo, m) = await signIn(tester);
    final before = (await tester.runAsync(() => repo.reservationTables('yc')))!.where((t) => !t.deleted).map((t) => t.name).toSet();
    await pump(tester, repo, ReservationTablesScreen(storeId: 'yc', storeName: m.storeName));
    await tester.tap(find.byKey(const Key('tables-batch')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('tables-batch-prefix')), 'Z');
    await tester.enterText(find.byKey(const Key('tables-batch-from')), '1');
    await tester.enterText(find.byKey(const Key('tables-batch-to')), '3');
    await tester.pumpAndSettle();
    expect(find.textContaining('會新增 Z1～Z3（3 張）'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tables-batch-save')));
    await tester.pumpAndSettle();
    final after = (await tester.runAsync(() => repo.reservationTables('yc')))!.where((t) => !t.deleted).map((t) => t.name).toSet();
    expect(after.difference(before), {'Z1', 'Z2', 'Z3'});
    // 再來一次 Z2～Z4：Z2、Z3 跳過，只加 Z4
    await tester.tap(find.byKey(const Key('tables-batch')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('tables-batch-prefix')), 'Z');
    await tester.enterText(find.byKey(const Key('tables-batch-from')), '2');
    await tester.enterText(find.byKey(const Key('tables-batch-to')), '4');
    await tester.pumpAndSettle();
    expect(find.textContaining('Z2、Z3 已經有了，會跳過'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tables-batch-save')));
    await tester.pumpAndSettle();
    final after2 = (await tester.runAsync(() => repo.reservationTables('yc')))!.where((t) => !t.deleted).map((t) => t.name).toSet();
    expect(after2.difference(after), {'Z4'});
    await tester.pump(const Duration(seconds: 5));
  });
}
