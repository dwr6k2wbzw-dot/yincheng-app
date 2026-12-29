// 營業時間與公休的畫面（ops 0215，修改清單 #37；兩家店 0253 起也有）：選公休、不能每天都公休、清掉營業時間、存檔；老闆、店長能改（ops 0374）。
// AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/store_hours_screen_test.dart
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
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/store_hours.dart';
import 'package:yincheng_ops/screens/store_hours_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/retry_online.dart';

import 'manager_booking_browser.dart';

class _Repo extends DemoRepository {
  /// 已經訂好的客人：預設沒有（示範資料有今天的訂位，公休選到今天的星期幾會多問一題；ops 0362）
  List<Reservation> booked = const [];
  @override
  Future<List<Reservation>> reservations(String storeId, DateTime from, DateTime to) async => booked;
  List<Completer<List<ReservationSpecialDay>>>? asked; // 有給就先扣著，公休什麼時候讀回來由測試決定
  @override
  Future<List<ReservationSpecialDay>> specialDays(String storeId, DateTime from, DateTime to) {
    if (asked == null) return super.specialDays(storeId, from, to);
    asked!.add(Completer());
    return asked!.last.future;
  }

  final saved = <(List<int>, String?, String?)>[];
  Map<int, List<HoursPart>>? days;
  @override
  Future<StoreHours> setStoreHours(String storeId,
      {required List<int> closed, String? open, String? close, Map<int, List<HoursPart>>? days}) async {
    saved.add((closed, open, close));
    this.days = days;
    return StoreHours(closed: closed, open: open, close: close, saas: true);
  }
}

Membership _m(Role r) =>
    Membership(storeId: 'yc', storeName: '示範酒吧', role: r, displayName: '阿本');

Future<void> _pump(
    WidgetTester tester, _Repo repo, Role role, StoreHours h) async {
  SharedPreferences.setMockInitialValues({});
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比內建中文字型高一點
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = const Size(390 * 3, 1200 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: StoreHoursScreen(membership: _m(role), hours: h))));
  repo.asked == null ? await tester.pumpAndSettle() : await tester.pump();
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));
  registerManagerBookingTests();

  testWidgets('某幾天公休：先送的晚回來，剛存好的公休不會從畫面上不見（GPT 複查 SP30-17）', (tester) async {
    final repo = _Repo()..asked = [];
    await _pump(tester, repo, Role.owner, const StoreHours(closed: [1], open: '18:00', close: '01:00', saas: true));
    repo.asked![0].completeError(Exception('ClientException: Load failed, uri=https://x'));
    await tester.pumpAndSettle();
    expect(find.text(noNetworkText), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      tester.widget<RetryOnline>(find.byType(RetryOnline)).onRetry!();
    }
    expect(repo.asked, hasLength(3));
    final day = bizToday().add(const Duration(days: 3));
    repo.asked![2].complete([ReservationSpecialDay(day: day, closed: true, note: '公休・員工旅遊')]);
    await tester.pumpAndSettle();
    expect(find.textContaining('員工旅遊'), findsOneWidget);
    repo.asked![1].complete(const []);
    await tester.pumpAndSettle();
    expect(find.textContaining('員工旅遊'), findsOneWidget, reason: '較早送出的查詢晚回來，不算');
    expect(find.text(noNetworkText), findsNothing);
  });

  testWidgets('老闆：選公休、清掉營業時間、存檔', (tester) async {
    final repo = _Repo();
    await _pump(
        tester,
        repo,
        Role.owner,
        const StoreHours(
            closed: [1], open: '18:00', close: '02:00', saas: true));
    final t = tester.widget<Text>(find.byKey(const Key('hours-text'))).data!.replaceAll('\u2060', '');
    expect(t, '18:00–02:00（隔天）');

    await tester.tap(find.byKey(const Key('hours-closed-2')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('hours-clear')));
    await tester.pump();
    expect(find.text('還沒設定'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('hours-save')));
    await tester.tap(find.byKey(const Key('hours-save')));
    await tester.pumpAndSettle();
    expect(repo.saved, hasLength(1));
    expect(repo.saved.single.$1, [1, 2]);
    expect(repo.saved.single.$2, isNull);
    expect(repo.saved.single.$3, isNull);
    await tester.pump(const Duration(seconds: 4)); // 上方的「已儲存」提示 3 秒後收掉
  });

  testWidgets('每天不同：一天一列、一次套用到好幾天；改了沒存按返回先問（2026-12-22）', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, Role.owner,
        const StoreHours(closed: [1], open: '11:30', close: '02:00', saas: true, days: {
          2: [('11:30', '14:30'), ('17:30', '21:00')], 3: [('17:30', '21:00')], 4: [('17:30', '21:00')],
          5: [('17:30', '02:00')], 6: [('17:30', '02:00')], 7: [('11:30', '20:00')],
        }));
    String row(int d) => tester
        .widget<Text>(find.descendant(of: find.byKey(Key('hours-row-$d')), matching: find.byType(Text)).last)
        .data!
        .replaceAll('\u2060', '');
    expect([row(1), row(2), row(5)], ['公休', '11:30–14:30、17:30–21:00', '17:30–02:00（隔天）']);
    // 週二拿掉第二段，也套用到週三、週四
    await tester.tap(find.byKey(const Key('hours-row-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('hours-part-toggle')));
    await tester.tap(find.byKey(const Key('hours-also-3')));
    await tester.tap(find.byKey(const Key('hours-also-4')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('hours-day-done')));
    await tester.pumpAndSettle();
    expect([row(2), row(3), row(4)], everyElement('11:30–14:30'));
    // 週一不公休了、還沒設時間：說是哪一天，不送出
    await tester.tap(find.byKey(const Key('hours-closed-1')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('hours-save')));
    await tester.tap(find.byKey(const Key('hours-save')));
    await tester.pump();
    expect(find.textContaining('週一還沒設時間'), findsOneWidget);
    expect(repo.saved, isEmpty);
    await tester.ensureVisible(find.byKey(const Key('hours-closed-1')));
    await tester.tap(find.byKey(const Key('hours-closed-1')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('hours-save')));
    await tester.tap(find.byKey(const Key('hours-save')));
    await tester.pumpAndSettle();
    // 週二到週四只開中午，訂位時段（19:00 起）全部在外面：先問，選「先存營業時間」才存
    expect(find.text('有訂位時段在營業時間外'), findsOneWidget);
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('週二至週四')), findsOneWidget);
    expect(repo.saved, isEmpty);
    await tester.tap(find.text('先存營業時間'));
    await tester.pumpAndSettle();
    expect(repo.days!.keys, [2, 3, 4, 5, 6, 7]);
    expect(repo.days![3], [('11:30', '14:30')]);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('兩家店也能改成每天不同：先照原本那一組帶進每一天，存的是七天（老闆 2026-12-22）', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, Role.owner, const StoreHours(open: '18:30', close: '01:00'));
    expect(find.byKey(const Key('hours-row-1')), findsNothing);
    await tester.tap(find.byKey(const Key('hours-mode-days')));
    await tester.pumpAndSettle();
    String row(int d) => tester
        .widget<Text>(find.descendant(of: find.byKey(Key('hours-row-$d')), matching: find.byType(Text)).last)
        .data!
        .replaceAll('\u2060', '');
    expect([for (var d = 1; d <= 7; d++) row(d)], everyElement('18:30–01:00（隔天）'));
    expect(find.textContaining('訂位頁的營業時間請在「訂位頁的樣子」修改'), findsOneWidget, reason: '訂位頁手寫的那一列不動，畫面要講');
    await tester.ensureVisible(find.byKey(const Key('hours-save')));
    await tester.tap(find.byKey(const Key('hours-save')));
    await tester.pumpAndSettle();
    if (find.text('留著').evaluate().isNotEmpty) await tester.tap(find.text('留著')); // 示範的訂位時段有在外面的
    if (find.text('先存營業時間').evaluate().isNotEmpty) await tester.tap(find.text('先存營業時間'));
    await tester.pumpAndSettle();
    expect(repo.days!.keys, [1, 2, 3, 4, 5, 6, 7]);
    expect(repo.days![5], [('18:30', '01:00')]);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('不能每天都公休：寫在欄位下面、不送出', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, Role.owner,
        const StoreHours(closed: [1, 2, 3, 4, 5, 6], saas: true));
    await tester.tap(find.byKey(const Key('hours-closed-7')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('hours-save')));
    await tester.tap(find.byKey(const Key('hours-save')));
    await tester.pump();
    expect(find.text('不能每天都公休'), findsOneWidget);
    expect(repo.saved, isEmpty);
  });

  testWidgets('正職只能看：沒有儲存、沒有改營業時間', (tester) async {
    final repo = _Repo();
    await _pump(
        tester,
        repo,
        Role.staff,
        const StoreHours(
            closed: [1], open: '11:00', close: '21:00', saas: true));
    expect(find.text('只有老闆、店長可以改。'), findsOneWidget);
    expect(find.byKey(const Key('hours-save')), findsNothing);
    expect(find.byKey(const Key('hours-set')), findsNothing);
    await tester.tap(find.byKey(const Key('hours-closed-3')));
    await tester.pump();
    expect(repo.saved, isEmpty);
  });
}
