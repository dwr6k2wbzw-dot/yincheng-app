// 店長也能改訂位設定、特殊日期、營業時間與公休、訂位頁的樣子（老闆 2026-12-25，ops 0374）：畫面。
// 由 store_hours_screen_test.dart（兩家店）和 easier_saas_screen_test.dart（公版）註冊。全部是示範資料，不連線。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/booking_profile.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/store_hours.dart';
import 'package:yincheng_ops/screens/booking_page_screen.dart';
import 'package:yincheng_ops/screens/members_screen.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/screens/settings_screen.dart';
import 'package:yincheng_ops/screens/store_hours_screen.dart';
import 'package:yincheng_ops/screens/store_info_screen.dart';
import 'package:yincheng_ops/theme.dart';

Membership _m(Role r, {Map<String, bool> perms = const {}, String id = 'yc', String name = '示範店'}) =>
    Membership(storeId: id, storeName: name, role: r, displayName: '示範', perms: perms);
const _off = {'reservations': false};

class _Repo extends DemoRepository {
  /// 沒有已經訂好的客人（改公休、時段才不會多問一題）
  @override
  Future<List<Reservation>> reservations(String storeId, DateTime from, DateTime to) async => const [];
}

/// 登入後在這家店的身分（AppState 裡的那一筆）
class _State extends AppState {
  _State(super.repo, this.mine);
  final List<Membership> mine;
  @override
  List<Membership> get memberships => mine;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

Future<_Repo> _pump(WidgetTester tester, String who, Widget home, {List<Membership> mine = const [], _Repo? repo}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 2600); // 拉長：要按的都看得到，不用捲
  addTearDown(tester.view.reset);
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比內建中文字型高一點
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  final r = repo ?? _Repo();
  await tester.runAsync(() => r.signIn('$who@demo', 'x'));
  await tester.pumpWidget(AppScope(state: _State(r, mine), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: home)));
  await _settle(tester);
  return r;
}

void registerManagerBookingTests() {
  group('店長也能改訂位設定（ops 0374）', () {
    setUpAll(() => initializeDateFormatting('zh_TW'));
    testWidgets('設定頁：店長看得到訂位設定、訂位頁的樣子；「訂位」被老闆關掉的看不到', (tester) async {
      for (final (m, sees) in [(_m(Role.owner), true), (_m(Role.manager), true), (_m(Role.manager, perms: _off), false), (_m(Role.staff), false)]) {
        await _pump(tester, m.role.name, SettingsScreen(membership: m), mine: [m]);
        for (final k in ['set-booking', 'set-bookingPage']) {
          expect(find.byKey(Key(k)), sees ? findsOneWidget : findsNothing, reason: '${m.role} ${m.perms} $k');
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('店長點得進去；還沒設過線上訂位的店說要老闆來設，不會打開開店設定', (tester) async {
      final m = _m(Role.manager);
      await _pump(tester, 'manager', SettingsScreen(membership: m), mine: [m]);
      await tester.tap(find.byKey(const Key('set-booking')));
      await _settle(tester);
      expect(find.byType(ReservationSettingsScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      final empty = _NoBooking();
      await _pump(tester, 'manager', SettingsScreen(membership: m), mine: [m], repo: empty);
      await tester.tap(find.byKey(const Key('set-booking')));
      await _settle(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.text('還沒設定線上訂位，第一次要老闆來設'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('訂位頁：暫停時店長知道自己能開、有「訂位設定」；員工寫請老闆或店長', (tester) async {
      for (final (r, can) in [(Role.manager, true), (Role.staff, false)]) {
        final repo = _Repo();
        await tester.runAsync(() async {
          await repo.signIn('owner@demo', 'x');
          await repo.saveReservationSettings('yc', {'enabled': false});
        });
        await _pump(tester, r.name, ReservationsScreen(membership: _m(r), labeled: true), mine: [_m(r)], repo: repo);
        expect(find.byKey(const Key('res-settings')), can ? findsOneWidget : findsNothing, reason: '$r');
        expect(find.text(can ? '線上訂位目前暫停中，要開啟請到「訂位設定」打開' : '線上訂位目前暫停中，要開啟請老闆或店長到「訂位設定」打開'), findsOneWidget, reason: '$r');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('店長關掉線上訂位：先講老闆會收到通知，存得進去；店名、地址、電話寫由老闆改', (tester) async {
      final repo = _Repo();
      final rs = (await tester.runAsync(() => repo.reservationSettings('yc')))!;
      expect(rs.enabled, isTrue);
      await _pump(tester, 'manager', ReservationSettingsScreen(membership: _m(Role.manager), settings: rs), repo: repo);
      expect(find.text('關掉或打開，老闆會收到通知。'), findsOneWidget);
      expect(find.text('店名、地址與電話由老闆在「店家資料」修改。'), findsOneWidget);
      await tester.tap(find.widgetWithText(SwitchListTile, '開放線上訂位'));
      await tester.pump();
      await tester.ensureVisible(find.widgetWithText(FilledButton, '儲存'));
      await tester.tap(find.widgetWithText(FilledButton, '儲存'));
      await _settle(tester);
      expect((await tester.runAsync(() => repo.reservationSettings('yc')))!.enabled, isFalse);
      await tester.pumpWidget(const SizedBox());

      await _pump(tester, 'owner', ReservationSettingsScreen(membership: _m(Role.owner), settings: rs));
      expect(find.text('關掉或打開，老闆會收到通知。'), findsNothing, reason: '老闆自己改的不用通知');
      expect(find.text('店名、地址與電話請到「店家資料」修改。'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('店長改訂位頁的樣子：低消存好了，店名、老闆設的姊妹店都還在', (tester) async {
      final repo = _Repo();
      const before = BookingProfile(langs: ['zh', 'en'], title: {'zh': '示範酒吧', 'en': 'Demo Bar'}, shortName: {'zh': '示範'}, minSpend: 600, sisterStoreId: 'far', theme: 'dark');
      final rs = (await tester.runAsync(() async {
        await repo.signIn('owner@demo', 'x');
        await repo.saveBookingProfile('yc', before);
        return repo.reservationSettings('yc');
      }))!;
      final m = _m(Role.manager);
      // 他也在另一家店當店長：姊妹店選得到那家，老闆原本設的那家（他進不去）照樣留著
      final other = _m(Role.manager, id: 'near', name: '另一家店');
      await _pump(tester, 'manager', BookingPageScreen(membership: m, settings: rs), mine: [m, other], repo: repo);
      expect(find.text('照原本設的那家店'), findsOneWidget);
      // 中文大標、簡稱就是店名：店長看不到那兩格（改了會整頁存不進去）；英文的可以改
      expect(find.widgetWithText(TextField, '示範酒吧'), findsNothing);
      expect(find.widgetWithText(TextField, '示範'), findsNothing);
      expect(find.text('店名、中文地址與電話由老闆在「店家資料」修改。'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, '600').first, '700');
      await tester.pump();
      await tester.ensureVisible(find.widgetWithText(FilledButton, '儲存'));
      await tester.tap(find.widgetWithText(FilledButton, '儲存'));
      await _settle(tester);
      final p = (await tester.runAsync(() => repo.bookingProfile('yc')))!;
      expect((p.minSpend, p.title['zh'], p.shortName['zh'], p.sisterStoreId), (700, '示範酒吧', '示範', 'far'));
      await tester.pumpWidget(const SizedBox());

      await _pump(tester, 'owner', BookingPageScreen(membership: _m(Role.owner), settings: rs), repo: repo);
      expect(find.widgetWithText(TextField, '示範酒吧'), findsWidgets, reason: '老闆照舊改得到');
      expect(find.text('中文地址與電話請到「店家資料」修改。'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('店家資料：店長有訂位設定、訂位頁的樣子的入口，沒有改店名、地址、電話的按鈕；被關掉的沒有入口', (tester) async {
      for (final (m, links) in [(_m(Role.manager), true), (_m(Role.manager, perms: _off), false)]) {
        await _pump(tester, 'manager', StoreInfoScreen(membership: m), mine: [m]);
        expect(find.text('店名、地址、電話由老闆在這裡修改'), findsOneWidget);
        expect(find.byKey(const Key('store-edit-contact')), findsNothing);
        expect(find.text('訂位設定'), links ? findsOneWidget : findsNothing, reason: '${m.perms}');
        expect(find.text('訂位頁的樣子'), links ? findsOneWidget : findsNothing, reason: '${m.perms}');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('營業時間與公休：店長改得到；從排班進來的正職、「訂位」被關掉的店長只能看，各自說原因', (tester) async {
      const hours = StoreHours(closed: [1], open: '11:00', close: '03:00'); // 示範的訂位時段都在裡面，存的時候不會多問
      final m = _m(Role.manager);
      final repo = await _pump(tester, 'manager', StoreHoursScreen(membership: m, hours: hours), mine: [m]);
      await tester.tap(find.byKey(const Key('hours-closed-3')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('hours-save')));
      await tester.tap(find.byKey(const Key('hours-save')));
      await _settle(tester);
      expect((await tester.runAsync(() => repo.storeHours('yc')))!.closed, [1, 3]);
      await tester.pumpWidget(const SizedBox());

      // 老闆把「排班」開給正職：排班條件那一頁把他當店長，營業時間不能跟著當真
      final staff = _m(Role.staff, perms: const {'schedule': true});
      final blocked = _m(Role.manager, perms: _off);
      for (final (raw, shown, why) in [
        (staff, staff.inArea('schedule')!, '只有老闆、店長可以改。'),
        (blocked, blocked, '老闆沒有把「訂位」開放給你，這裡只能看。'),
      ]) {
        expect(shown.isManager, isTrue);
        await _pump(tester, raw.role.name, StoreHoursScreen(membership: shown, hours: hours), mine: [raw]);
        expect(find.text(why), findsOneWidget);
        expect(find.byKey(const Key('hours-save')), findsNothing, reason: why);
        expect(find.byKey(const Key('hours-set')), findsNothing, reason: why);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('邀請時店長的說明：寫得出能改訂位設定；早餐店、飲料店不提訂位', (tester) async {
      expect(roleHint(Role.manager), contains('改訂位設定和營業時間'));
      expect(roleHint(Role.manager, pos: true), allOf(contains('改營業時間'), isNot(contains('訂位'))));
      expect(roleHint(Role.staff, pos: true), startsWith('可以點單、收錢、'));
      expect(roleHint(Role.parttime, pos: true), startsWith('可以點單、收錢、看單'));
    });
  });
}

/// 還沒設過線上訂位的店
class _NoBooking extends _Repo {
  @override
  Future<ReservationSettings?> reservationSettings(String storeId) async => null;
}
