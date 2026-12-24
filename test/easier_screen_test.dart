// 第 5 批「更好懂」的畫面（測試報告 2026-12-23，ops 0364）：
// 電話訂位少按幾下、搜尋客人（B-06、B-23、F-15）；今天先不收網路訂位（B-24）；你的下一班（D-14）；異常頁有沒打卡的（D-09）。
// 人名、電話都是示範資料（虛構）。畫面會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/easier_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/attendance_manage_screen.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/theme.dart';

Membership _m(Role r) =>
    Membership(storeId: 'yc', storeName: '隱城', role: r, displayName: '示範');

class _Repo extends DemoRepository {
  List<ScheduleCheckRow>? check;

  @override
  Future<List<ScheduleCheckRow>> scheduleCheck(
          String storeId, DateTime from, DateTime to) async =>
      check ?? await super.scheduleCheck(storeId, from, to);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

Future<void> _pump(WidgetTester tester, _Repo repo, Widget home,
    {String email = 'owner@x', Size size = const Size(390, 844)}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比內建中文字型高一點
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  await tester.runAsync(() => repo.signIn(email, 'x'));
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold), home: Scaffold(body: home))));
  await _settle(tester);
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  group('訂位', () {
    testWidgets('電話訂位：人數直接點、稱呼可以不選；之後打電話幾個字找得到，點了就打開那一組', (tester) async {
      final repo = _Repo();
      final t = bizToday(), day = DateTime(t.year, t.month, t.day + 3);
      await _pump(
          tester,
          repo,
          ReservationsScreen(
              membership: _m(Role.owner), initialDay: day, embedded: true));
      expect(find.byKey(const Key('res-walkin')), findsNothing,
          reason: '別天沒有現場客');
      await tester.tap(find.byKey(const Key('res-add')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('slot-20:30')));
      await tester.tap(find.byKey(const Key('party-4')));
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, '姓名'), '陳');
      await tester.enterText(
          find.widgetWithText(TextField, '電話（選填）'), '0987654321');
      await tester.pump(const Duration(seconds: 1)); // 查是不是熟客
      await _settle(tester);
      expect(find.byKey(const Key('res-known')), findsNothing,
          reason: '第一次來的客人');
      final go = find.widgetWithText(FilledButton, '新增訂位');
      await tester.scrollUntilVisible(go, 160,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(go);
      await _settle(tester);
      final r = (await repo.reservations('yc', day, day))
          .firstWhere((x) => x.phone == '0987654321');
      expect((r.name, r.party, r.time), ('陳', 4, '20:30'));

      await tester.tap(find.byKey(const Key('res-search')));
      await _settle(tester);
      await tester.enterText(find.byKey(const Key('res-search-input')), '6543');
      await _settle(tester);
      await tester.tap(find.byKey(Key('res-found-${r.id}')));
      await _settle(tester);
      expect(find.text('修改訂位內容'), findsOneWidget, reason: '回訂位頁，打開那一組');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('9 位以上：點最後一格打數字', (tester) async {
      final repo = _Repo();
      final t = bizToday();
      await _pump(
          tester,
          repo,
          ReservationsScreen(
              membership: _m(Role.owner),
              initialDay: DateTime(t.year, t.month, t.day + 3),
              embedded: true));
      await tester.tap(find.byKey(const Key('res-add')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('party-more')));
      await _settle(tester);
      await tester.enterText(find.byKey(const Key('party-input')), '12');
      await tester.tap(find.byKey(const Key('party-ok')));
      await _settle(tester);
      expect(find.text('12 位'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('今天先不收：老闆兩下就好，提示自己會收掉，上面一直寫著、按恢復就好；店長看得到、不能改', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo,
          ReservationsScreen(membership: _m(Role.owner), embedded: true));
      expect(find.byKey(const Key('res-walkin')), findsOneWidget);
      await tester.tap(find.byKey(const Key('res-summary')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('res-today-off')));
      await _settle(tester);
      expect(find.byKey(const Key('res-today-off-on')), findsOneWidget);
      expect(find.widgetWithText(SnackBarAction, '復原'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      await _settle(tester);
      expect(find.widgetWithText(SnackBarAction, '復原'), findsNothing,
          reason: '有按鈕的提示也要自己收掉');

      await _pump(
          tester,
          repo,
          ReservationsScreen(
              key: UniqueKey(), membership: _m(Role.manager), embedded: true),
          email: 'manager@x');
      expect(find.byKey(const Key('res-today-off-on')), findsOneWidget);
      expect(find.byKey(const Key('res-today-off-undo')), findsNothing);

      await _pump(
          tester,
          repo,
          ReservationsScreen(
              key: UniqueKey(), membership: _m(Role.owner), embedded: true));
      await tester.tap(find.byKey(const Key('res-today-off-undo')));
      await _settle(tester);
      expect(find.byKey(const Key('res-today-off-on')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 7));
    });
  });

  testWidgets('員工打開班表：最上面就是自己的下一班（D-14）', (tester) async {
    final repo = _Repo();
    final t = bizToday();
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      await repo.signIn('owner@x', 'x');
      await repo.setShift('yc', 'f2', t, '休');
      await repo.setShift(
          'yc', 'f2', DateTime(t.year, t.month, t.day + 1), '19:00-23:30');
    });
    await _pump(tester, repo, ScheduleScreen(membership: _m(Role.staff)),
        email: 'staff@x');
    final card = find.byKey(const Key('my-next-shift'));
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: find.textContaining('明天')),
        findsOneWidget);
    expect(
        find.descendant(of: card, matching: find.textContaining('19:00–23:30')),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('異常頁：整天沒打卡的也列在這裡，怎麼處理只寫一次，按「補打卡」直接補（D-09）', (tester) async {
    final t = bizToday(), y = DateTime(t.year, t.month, t.day - 1);
    ScheduleCheckRow none(String id, String name) => ScheduleCheckRow(
        businessDate: y,
        personId: id,
        personName: name,
        planStart: DateTime.utc(y.year, y.month, y.day, 11),
        planEnd: DateTime.utc(y.year, y.month, y.day, 18),
        issues: const ['no_punch']);
    final repo = _Repo()..check = [none('f1', '小安'), none('f2', '阿哲')];
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      await repo.signIn('owner@x', 'x');
    });
    final sm =
        (await tester.runAsync(() => repo.shiftMonth('yc', bizMonth())))!;
    await _pump(
        tester,
        repo,
        AttendanceManageScreen(
            membership: _m(Role.owner), data: sm, codeTimes: const {}),
        size: const Size(800, 1600));
    expect(find.text('有排班沒打卡・2'), findsOneWidget);
    expect(find.text('班表 19:00–02:00'), findsNWidgets(2), reason: '台北時間');
    expect(find.textContaining('有來上班就補打卡'), findsOneWidget);
    await tester.tap(find.byKey(Key('anomaly-amend-day-f2-${y.day}')));
    await _settle(tester);
    expect(find.textContaining('補登・'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
