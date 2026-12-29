// 第 6 批「訂位」的畫面（ops 0365，2026-12-24）：特殊日期只關幾個時段（B-26）、店家新增訂位看得到、至少多久前訂、列印（B-29）。
// 人名、電話都是示範資料（虛構）。畫面會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/booking_self_service_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/screens/special_days_screen.dart';
import 'package:yincheng_ops/theme.dart';

Membership _m(Role r) => Membership(storeId: 'yc', storeName: '隱城', role: r, displayName: '示範');

/// 拉長的手機畫面：表單裡要按的都看得到，不用捲（測試的字比較寬）
const _tall = Size(390, 1900);

class _Repo extends DemoRepository {
  int told = 0;
  @override
  Future<int> setTodayWebOff(String storeId, bool off) async {
    await super.setTodayWebOff(storeId, off);
    return told;
  }
}

/// 按儲存的那一下，別台剛好先幫週三另外保留了 19:00
class _Race extends DemoRepository {
  _Race(this.booked);
  final List<Reservation> booked;
  final cancelled = <String>[];
  bool _raced = false;

  @override
  Future<List<Reservation>> reservations(String storeId, DateTime from, DateTime to) async =>
      [for (final r in booked) if (!r.date.isBefore(from) && !r.date.isAfter(to)) r];
  @override
  Future<List<ReservationSpecialDay>> specialDays(String storeId, DateTime from, DateTime to) async => const [];

  @override
  Future<void> saveReservationSettings(String storeId, Map<String, dynamic> values, {String? expectUpdatedAt}) async {
    if (!_raced && expectUpdatedAt != null) {
      _raced = true;
      await super.saveReservationSettings(storeId, {
        'weekday_slot_times': {'3': ['19:00', '20:00']},
      });
    }
    await super.saveReservationSettings(storeId, values, expectUpdatedAt: expectUpdatedAt);
  }

  @override
  Future<List<StaffCancelRow>> cancelReservations(String storeId, List<Reservation> list, {bool notify = false, bool sorry = false, String? note}) async {
    cancelled.addAll([for (final r in list) r.id]);
    return [for (final r in list) StaffCancelRow(r.id, 'cancelled', 'queued')];
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

Future<void> _pump(WidgetTester tester, DemoRepository repo, Widget home, {String email = 'owner@x'}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = _tall;
  addTearDown(tester.view.reset);
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比內建中文字型高一點
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  await tester.runAsync(() => repo.signIn(email, 'x'));
  await tester.pumpWidget(AppScope(
      state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: home))));
  await _settle(tester);
}

DateTime _day(int n) {
  final t = bizToday();
  return DateTime(t.year, t.month, t.day + n);
}

Future<ReservationSpecialDay> _special(WidgetTester tester, DemoRepository repo, DateTime d) async =>
    (await tester.runAsync(() => repo.specialDays('yc', d, d)))!.single;

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));
  // 示範資料會把訂位寫進瀏覽器：先換成假的，不然第一項會一直等
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('特殊日期', () {
    testWidgets('改成只關幾個時段：先問關掉那幾個時段的客人，存了清單上寫得出來', (tester) async {
      final repo = _Repo(), d = _day(12);
      await tester.runAsync(() async {
        await repo.saveSpecialDay('yc', ReservationSpecialDay(day: d, closed: true, note: '包場'));
        await repo.addReservation('yc', date: d, time: '19:00', party: 2, name: '早 先生', phone: '0911222333');
        await repo.addReservation('yc', date: d, time: '22:00', party: 2, name: '晚 小姐', phone: '0911222444');
      });
      await _pump(tester, repo, SpecialDaysScreen(membership: _m(Role.owner)));
      expect(find.text('不開放線上訂位・包場'), findsOneWidget);
      await tester.tap(find.text('不開放線上訂位・包場'));
      await _settle(tester);
      expect(find.byKey(const Key('sp-slot-19:00')), findsNothing, reason: '整天不開放：不用選時段');
      await tester.tap(find.byKey(const Key('sp-slots')));
      await _settle(tester);
      expect(find.byKey(const Key('sp-reopens')), findsOneWidget, reason: '本來不開放，存了會開放');
      expect(find.byKey(const Key('sp-noon')), findsNothing, reason: '只有晚上的店不用分中午、晚上');
      await tester.tap(find.byKey(const Key('sp-save')));
      await _settle(tester);
      expect(find.text('點一下要關掉的時段'), findsNWidgets(2), reason: '沒選就不存，說要做什麼');
      for (final t in ['19:00', '19:30', '20:00']) {
        await tester.tap(find.byKey(Key('sp-slot-$t')));
      }
      await tester.pump();
      expect(find.text('19:00～20:00 不收，其他時段照收。'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('sp-note')), '提早包場');
      await tester.tap(find.byKey(const Key('sp-save')));
      await _settle(tester);
      expect(find.text('有 1 組客人已經訂了'), findsOneWidget, reason: '22:00 的不受影響');
      expect(find.textContaining('早\u00a0先生'), findsOneWidget); // 名字和稱呼中間是不換行的空格
      expect(find.textContaining('19:00～20:00 不收網路訂位，這組要怎麼處理？'), findsOneWidget);
      await tester.tap(find.byKey(const Key('booked-keep')));
      await _settle(tester);
      final now = await _special(tester, repo, d);
      expect((now.closed, now.closedSlots.join(' '), now.note), (false, '19:00 19:30 20:00', '提早包場'));
      expect(find.text('19:00～20:00 不收網路訂位・提早包場'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('中午全關一下就好；全部都關＝整天不開放；名額打錯留在視窗裡', (tester) async {
      final repo = _Repo(), d = _day(13);
      await tester.runAsync(() async {
        await repo.saveReservationSettings('yc', {'slot_times': ['12:00', '13:00', '18:00', '19:00'], 'closed_weekdays': <int>[]});
        await repo.saveSpecialDay('yc', ReservationSpecialDay(day: d, maxGroups: 5));
      });
      await _pump(tester, repo, SpecialDaysScreen(membership: _m(Role.owner)));
      await tester.tap(find.text('最多 5 組'));
      await _settle(tester);
      await tester.enterText(find.byKey(const Key('sp-groups')), '五組');
      await tester.tap(find.byKey(const Key('sp-save')));
      await _settle(tester);
      expect(find.text('請填 0～999，或留空白'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('sp-groups')), '6');
      await tester.tap(find.byKey(const Key('sp-slots')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('sp-noon')));
      await tester.pump();
      expect(find.text('12:00、13:00 不收，其他時段照收。'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sp-save')));
      await _settle(tester);
      var now = await _special(tester, repo, d);
      expect((now.closed, now.closedSlots.join(' '), now.maxGroups), (false, '12:00 13:00', 6));

      await tester.tap(find.text('12:00、13:00 不收網路訂位・最多 6 組'));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('sp-evening')));
      await tester.pump();
      expect(find.text('每個時段都關了，會存成整天不開放。'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sp-save')));
      await _settle(tester);
      now = await _special(tester, repo, d);
      expect((now.closed, now.closedSlots.join(' '), now.maxGroups), (true, '12:00 13:00', null), reason: '原本關的時段留著：之後「不公休了」才回得到原本的樣子');
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('店家新增訂位：那天關掉的時段寫「不開放」，選了先問一聲，還是可以新增', (tester) async {
    final repo = _Repo(), d = _day(3);
    await tester.runAsync(() => repo.saveSpecialDay('yc', ReservationSpecialDay(day: d, closedSlots: const ['20:30'], note: '樓上包場')));
    await _pump(tester, repo, ReservationsScreen(membership: _m(Role.staff), initialDay: d), email: 'staff@x');
    expect(find.textContaining('20:30 不收網路訂位'), findsOneWidget, reason: '訂位頁上面就看得到');
    await tester.tap(find.byKey(const Key('res-add')));
    await _settle(tester);
    expect(find.text('20:30 不開放'), findsOneWidget);
    await tester.tap(find.byKey(const Key('slot-20:30')));
    await tester.tap(find.byKey(const Key('party-2')));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, '姓名'), '包場的那組');
    await tester.tap(find.widgetWithText(FilledButton, '新增訂位'));
    // 問的時候後面的按鈕還在轉圈圈，不能等畫面靜止
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('這個時段不收網路訂位'), findsOneWidget);
    expect(find.textContaining('20:30 這個時段不收網路訂位（樓上包場）'), findsOneWidget);
    await tester.tap(find.text('還是新增'));
    await _settle(tester);
    final list = (await tester.runAsync(() => repo.reservations('yc', d, d)))!;
    expect(list.where((r) => r.name == '包場的那組').single.time, '20:30');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('今天先不收：店長按了，提示寫已經通知老闆；員工看得到、不能按', (tester) async {
    final repo = _Repo()..told = 1;
    await _pump(tester, repo, ReservationsScreen(membership: _m(Role.manager)), email: 'manager@x');
    await tester.tap(find.byKey(const Key('res-summary')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('res-today-off')));
    await _settle(tester);
    expect(find.text('今天先不收網路訂位，明天自動恢復。已經通知老闆'), findsOneWidget);
    expect(find.byKey(const Key('res-today-off-undo')), findsOneWidget, reason: '店長也能恢復');
    // 老闆沒開手機通知、也沒接 LINE：只說小鈴鐺看得到
    repo.told = 0;
    await tester.tap(find.byKey(const Key('res-today-off-undo')));
    await _settle(tester);
    expect(find.text('今天恢復收網路訂位。老闆的小鈴鐺看得到'), findsOneWidget);
    await tester.runAsync(() => repo.setTodayWebOff('yc', true));
    await tester.pumpWidget(const SizedBox());

    await _pump(tester, repo, ReservationsScreen(membership: _m(Role.staff)), email: 'staff@x');
    expect(find.byKey(const Key('res-today-off-on')), findsOneWidget);
    expect(find.byKey(const Key('res-today-off-undo')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('設定：至少要多久前訂，點一下選好、存得進去', (tester) async {
    final repo = _Repo();
    final s = (await tester.runAsync(() => repo.reservationSettings('yc')))!;
    await _pump(
        tester,
        repo,
        Builder(
            builder: (c) => TextButton(
                onPressed: () => Navigator.of(c).push(
                    MaterialPageRoute<bool>(builder: (_) => ReservationSettingsScreen(membership: _m(Role.owner), settings: s))),
                child: const Text('開設定'))));
    await tester.tap(find.text('開設定'));
    await _settle(tester);
    expect(tester.widget<Text>(find.byKey(const Key('settings-notice'))).data, '不限');
    await tester.tap(find.byKey(const Key('settings-notice')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('notice-120')));
    await _settle(tester);
    expect(tester.widget<Text>(find.byKey(const Key('settings-notice'))).data, '2 小時前');
    await tester.scrollUntilVisible(find.widgetWithText(FilledButton, '儲存'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.widgetWithText(FilledButton, '儲存'));
    await _settle(tester);
    expect(find.text('開設定'), findsOneWidget, reason: '存好就回來');
    expect((await tester.runAsync(() => repo.reservationSettings('yc')))!.webNoticeMinutes, 120);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('拿掉 19:00、選了取消；存的時候別台剛幫週三留了 19:00：名單變了再問一次，只取消真的會落空的（Codex P1）', (tester) async {
    DateTime next(int weekday) {
      var d = _day(1);
      while (d.weekday != weekday) {
        d = DateTime(d.year, d.month, d.day + 1);
      }
      return d;
    }

    Reservation r(String id, DateTime d) => Reservation(
        id: id, date: d, time: '19:00', party: 2, name: id, phone: '', email: 'a@example.com', status: 'confirmed', source: 'web', createdAt: DateTime(2026, 12, 1));
    final repo = _Race([r('週三的', next(3)), r('週四的', next(4))]);
    await tester.runAsync(() => repo.saveReservationSettings('yc', {'slot_times': ['19:00', '20:00'], 'weekday_slot_times': <String, dynamic>{}, 'closed_weekdays': <int>[]}));
    final s = (await tester.runAsync(() => repo.reservationSettings('yc')))!;
    await _pump(
        tester,
        repo,
        Builder(
            builder: (c) => TextButton(
                onPressed: () => Navigator.of(c).push(
                    MaterialPageRoute<bool>(builder: (_) => ReservationSettingsScreen(membership: _m(Role.owner), settings: s))),
                child: const Text('開設定'))));
    await tester.tap(find.text('開設定'));
    await _settle(tester);
    await tester.tap(find.byTooltip('刪除 19:00'));
    await tester.pump();
    await tester.scrollUntilVisible(find.widgetWithText(FilledButton, '儲存'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.widgetWithText(FilledButton, '儲存'));
    await _settle(tester);
    expect(find.text('有 2 組客人已經訂了'), findsOneWidget);
    await tester.tap(find.byKey(const Key('booked-cancel')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('booked-cancel-go')));
    await _settle(tester);
    // 週三 19:00 又可以接了：不能照剛剛選的兩組都取消
    expect(repo.cancelled, isEmpty);
    expect(find.text('有 1 組客人已經訂了'), findsOneWidget);
    expect(find.textContaining('剛剛別台也改了設定'), findsOneWidget);
    expect(find.byKey(const Key('booked-週三的')), findsNothing);
    await tester.tap(find.byKey(const Key('booked-cancel')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('booked-cancel-go')));
    await _settle(tester);
    expect(repo.cancelled, ['週四的']);
    final now = (await tester.runAsync(() => repo.reservationSettings('yc')))!;
    expect('${now.slots} ${now.weekdaySlotTimes[3]}', '[20:00] [19:00, 20:00]', reason: '兩邊改的都在');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('列印：沒有訂位的那天說一聲，不開空白頁', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, ReservationsScreen(membership: _m(Role.staff), initialDay: _day(200)), email: 'staff@x');
    await tester.tap(find.byKey(const Key('res-print')));
    await _settle(tester);
    expect(find.text('這天沒有訂位可以印'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('平板：最上面「幾組・幾位」整串看得到，不會變成「16 組・…」；現場幾組放不下就不寫（GPT 驗收 SP29）', (tester) async {
    final d = _day(20);
    final repo = _Race([
      for (var i = 0; i < 16; i++)
        Reservation(
            id: '$i', date: d, time: i.isEven ? '19:00' : '20:00', party: 8, name: '客人$i', phone: '', status: 'confirmed',
            source: i == 0 ? 'app' : 'web', walkIn: i == 0, createdAt: d),
    ]);
    await _pump(tester, repo, ReservationsScreen(membership: _m(Role.owner), initialDay: d, embedded: true, labeled: true));
    final head = find.byKey(const Key('res-wide-head')), seen = <String>{};
    for (final w in [744.0, 768.0, 800.0, 820.0, 1024.0, 1400.0]) {
      tester.view.physicalSize = Size(w, 1133);
      await _settle(tester);
      final small = find.descendant(of: head, matching: find.textContaining('訂位 15 組／120 位'));
      seen.add(tester.widget<Text>(small).data!);
      for (final text in [find.descendant(of: head, matching: find.text('16 組・128 位')), small]) {
        expect(tester.renderObject<RenderParagraph>(find.descendant(of: text, matching: find.byType(RichText))).didExceedMaxLines, isFalse,
            reason: '$w');
        final arrow = find.descendant(of: find.byKey(const Key('res-summary')), matching: find.byIcon(Icons.keyboard_arrow_down));
        expect(tester.getRect(text).right, lessThanOrEqualTo(tester.getRect(arrow).left + 0.5), reason: '$w');
      }
    }
    expect(seen, {'訂位 15 組／120 位', '訂位 15 組／120 位・現場 1 組'}, reason: '窄的不寫現場，寬的照舊寫');
    await tester.pumpWidget(const SizedBox());
  });
}
