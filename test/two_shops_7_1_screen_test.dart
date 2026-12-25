// 第 7 批之 1「兩家店也會遇到的小毛病」的畫面（ops 0369，測試報告 2026-12-23）：
// 過敏看得到（B-05）、座位圖放大（B-08）、桌子坐不下先問（B-09）、每週提醒選好幾天（A-20）、
// 離職要處理的事（D-16）、時薪的特休（D-23）、預支薪水（D-11）、打錯的電話只提醒（D-18）、改了沒存先問（A-09）。
// 人名、電話、金額都是示範資料（虛構）。畫面會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/two_shops_7_1_screen_test.dart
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
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/shift_off_rules.dart' show dayText;
import 'package:yincheng_ops/data/staff_leave_todo.dart';
import 'package:yincheng_ops/screens/attendance_settings_screen.dart';
import 'package:yincheng_ops/screens/handover_screen.dart';
import 'package:yincheng_ops/screens/payroll_screen.dart';
import 'package:yincheng_ops/screens/reservation_floor.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/screens/staff_leave_todo.dart';
import 'package:yincheng_ops/screens/staff_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/common.dart' show SelectChip;
import 'package:yincheng_ops/widgets/hint_text_field.dart';

final _owner = Membership(storeId: 'yc', storeName: '示範酒吧', role: Role.owner, displayName: '示範');
final _day = () {
  final t = bizToday();
  return DateTime(t.year, t.month, t.day + 3);
}();

Reservation _r(String id, String name, String time, {int party = 2, List<String> tables = const [], String phone = '', String? note}) =>
    Reservation(
        id: id, date: _day, time: time, party: party, name: name, phone: phone, note: note, //
        status: 'confirmed', source: 'app', createdAt: DateTime(2026, 12, 1), tableIds: tables);

const _tables = [
  ReservationTable(id: 't1', name: 'A1', seats: 2, combinable: true),
  ReservationTable(id: 't2', name: 'A2', seats: 2, combinable: true),
  ReservationTable(id: 't3', name: 'B1', seats: 8, combinable: false),
];

class _Repo extends DemoRepository {
  List<Reservation>? rows;
  Map<String, GuestStats> guests = const {};
  final saved = <Map<String, dynamic>>[];
  final versions = <String?>[]; // 每次存帶的是哪一版
  VoidCallback? onDecide; // 按了同意之後，資料庫變成什麼樣

  @override
  Future<List<Reservation>> reservations(String storeId, DateTime from, DateTime to) async => rows == null
      ? await super.reservations(storeId, from, to)
      : [for (final r in rows!) if (!r.date.isBefore(from) && !r.date.isAfter(to)) r];
  @override
  Future<List<ReservationTable>> reservationTables(String storeId) async => rows == null ? await super.reservationTables(storeId) : _tables;
  @override
  Future<Map<String, GuestStats>> guestStats(String storeId, Set<String> phoneDigits) async =>
      rows == null ? await super.guestStats(storeId, phoneDigits) : {for (final d in phoneDigits) if (guests[d] case final g?) d: g};
  @override
  Future<void> updateReservation(String id, Map<String, dynamic> values, {String? expectUpdatedAt, bool? restoreAllowOver}) async {
    if (rows == null) return super.updateReservation(id, values, expectUpdatedAt: expectUpdatedAt, restoreAllowOver: restoreAllowOver);
    saved.add(values);
    versions.add(expectUpdatedAt);
  }

  @override
  Future<void> decidePartyRequest(String id, bool approve, int expectedParty) async =>
      onDecide == null ? await super.decidePartyRequest(id, approve, expectedParty) : onDecide!();
}

/// 特休時數存得很慢：存的時候先停在那裡
class _SlowHours extends DemoRepository {
  final gate = Completer<void>();
  double? sent;
  @override
  Future<void> setLeaveDayHours(String storeId, String personId, double? hours, {required double? was}) {
    sent = hours;
    return gate.future;
  }
}

/// 離職清單打勾存得很慢：先停在那裡，放行之後才知道成不成功
class _SlowCheck extends DemoRepository {
  final gate = Completer<void>();
  @override
  Future<void> setStaffLeaveCheck(String personId, String item, bool done) => gate.future;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

/// 有轉圈圈的時候用：等一下就好
Future<void> _wait(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pump(WidgetTester tester, DemoRepository repo, Widget home, {Size size = const Size(390, 1900)}) async {
  SharedPreferences.setMockInitialValues({'reservations_view': 'list', 'saas_reservations_view': 'list'});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比內建中文字型高一點
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  await tester.runAsync(() => repo.signIn('owner@x', 'x'));
  await tester.pumpWidget(AppScope(
      key: UniqueKey(), state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: home))));
  await _settle(tester);
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await _settle(tester);
}

Future<void> _done(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 7)); // 提示自己收掉
}

/// 畫面上某一段字的顏色（Text.rich 裡的一段）
Color? _colorOf(WidgetTester tester, String part) {
  Color? out;
  for (final t in tester.widgetList<RichText>(find.byType(RichText))) {
    t.text.visitChildren((s) {
      if (s is TextSpan && (s.text ?? '').contains(part)) out = s.style?.color ?? out;
      return true;
    });
  }
  return out;
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  group('訂位', () {
    testWidgets('備註、熟客資料寫到過敏的用紅字；按入座再說一次', (tester) async {
      final repo = _Repo()
        ..rows = [
          _r('a', '陳小姐', '19:00', tables: ['t1'], phone: '0912345678', note: '靠窗，對花生過敏'),
          _r('b', '林先生', '20:00', tables: ['t2'], phone: '0922333444', note: '慶生'),
        ]
        ..guests = {
          '0922333444': const GuestStats(3, 0, GuestProfile(phoneDigits: '0922333444', tags: ['VIP', '不吃牛'])),
        };
      await _pump(tester, repo, ReservationsScreen(membership: _owner, initialDay: _day));
      if (find.textContaining('陳小姐・2 位').evaluate().isEmpty) await _tap(tester, find.text('列表'));
      expect(_colorOf(tester, '對花生過敏'), AppColors.bad);
      expect(_colorOf(tester, '備註：慶生'), isNot(AppColors.bad));
      expect(find.text('不吃牛'), findsOneWidget);

      await _tap(tester, find.textContaining('林先生・2 位'));
      expect(find.byKey(const Key('res-actions-guest')), findsOneWidget);
      await _tap(tester, find.text('入座（已到店）'));
      await _tap(tester, find.byKey(const Key('seat-other-day-go'))); // 測試用三天後的訂位，會先問是不是今天
      expect(repo.saved.single, {'status': 'arrived'});
      expect(find.textContaining('這位客人：不吃牛、VIP'), findsOneWidget);
      await _done(tester);
    });

    testWidgets('人數改多、桌子坐不下：存之前先問；先不改就不存，換桌先選好坐得下的', (tester) async {
      final repo = _Repo()..rows = [_r('a', '陳小姐', '19:00', tables: ['t1'], phone: '0912345678')];
      await _pump(tester, repo, ReservationsScreen(membership: _owner, initialDay: _day));
      if (find.textContaining('陳小姐・2 位').evaluate().isEmpty) await _tap(tester, find.text('列表'));
      await _tap(tester, find.textContaining('陳小姐・2 位'));
      await _tap(tester, find.text('修改訂位內容'));
      await _tap(tester, find.byKey(const Key('party-5')));
      // 問的時候下面的儲存鈕還在轉圈，不能等到畫面完全停
      Future<void> save() async {
        await tester.ensureVisible(find.widgetWithText(FilledButton, '儲存修改'));
        await tester.tap(find.widgetWithText(FilledButton, '儲存修改'));
        await _wait(tester);
      }

      await save();
      expect(find.byKey(const Key('table-move')), findsOneWidget);
      expect(find.textContaining('A1 只有 2 個位子，這組 5 位'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('table-move-back')));
      expect(repo.saved, isEmpty);

      await save();
      await tester.tap(find.byKey(const Key('table-move-pick')));
      await _wait(tester);
      expect(find.textContaining('排桌・5 位（已選 1 桌、8 個位子）'), findsOneWidget, reason: '先幫忙選好坐得下的');
      await tester.tap(find.widgetWithText(FilledButton, '儲存').last);
      await _wait(tester);
      expect(repo.saved.single['party_size'], 5);
      expect(repo.saved.single['table_ids'], ['t3']);
      await _done(tester);
    });

    testWidgets('同意客人加人又換桌：帶最新的版本存；中間別支手機排過桌就不蓋掉', (tester) async {
      Reservation r(List<String> tables, String raw, {int party = 2, String request = 'pending'}) => Reservation(
          id: 'a', date: _day, time: '19:00', party: party, name: '陳小姐', phone: '0912345678', status: 'confirmed', source: 'web', //
          createdAt: DateTime(2026, 12, 1), tableIds: tables, requestedParty: 5, partyRequestStatus: request, updatedAtRaw: raw);
      Future<_Repo> agree(List<String> tablesNow) async {
        final repo = _Repo()..rows = [r(['t1'], 'v1')];
        repo.onDecide = () => repo.rows = [r(tablesNow, 'v2', party: 5, request: 'approved')];
        await _pump(tester, repo, ReservationsScreen(membership: _owner, initialDay: _day));
        if (find.textContaining('陳小姐・2 位').evaluate().isEmpty) await _tap(tester, find.text('列表'));
        await _tap(tester, find.textContaining('陳小姐・2 位'));
        await _tap(tester, find.text('同意改為 5 位'));
        await _tap(tester, find.byKey(const Key('table-move-pick')));
        await tester.tap(find.widgetWithText(FilledButton, '儲存').last);
        await _wait(tester);
        return repo;
      }

      final ok = await agree(['t1']);
      expect(ok.saved.single, {
        'table_ids': ['t3']
      });
      expect(ok.versions.single, 'v2', reason: '同意那一下已經改過這筆，要帶同意之後的版本');
      await _done(tester);

      final taken = await agree(['t2']);
      expect(taken.saved, isEmpty, reason: '別支手機剛排到 A2，不能蓋掉');
      expect(find.textContaining('人數改好了，但桌子剛剛有人排過'), findsOneWidget);
      await _done(tester);
    });

    testWidgets('座位圖：放大之後看得到桌子；過敏有紅色小圖示、位子不夠寫在桌上', (tester) async {
      final list = [
        _r('a', '陳小姐', '19:00', tables: ['t1'], note: '花生過敏'),
        _r('b', '林先生', '19:00', party: 4, tables: ['t2']),
      ];
      await _pump(
          tester,
          DemoRepository(),
          SingleChildScrollView(
            child: ReservationFloorPlan(
              storeId: 'yc', day: _day, isToday: false, list: list, tables: _tables, slots: const ['19:00', '20:00'], canArrange: true, //
              onTapReservation: (_) {}, onTapEmpty: (_, __) {}, onLayoutSaved: () {},
              alertsOf: (r) => bookingFoodAlerts(r, null),
            ),
          ),
          size: const Size(390, 900));
      expect(find.byKey(const Key('floor-alert-t1')), findsOneWidget);
      expect(find.byKey(const Key('floor-alert-t2')), findsNothing);
      expect(find.byKey(const Key('floor-short-t2')), findsOneWidget);
      expect(find.byKey(const Key('floor-legend-food')), findsOneWidget);
      await _tap(tester, find.byTooltip('放大看人名'));
      // 原本放大後整張圖是黑的：至少有一張桌子的中心在圖的範圍裡
      final view = tester.getRect(find.byType(InteractiveViewer));
      final seen = [for (final n in ['A1', 'A2', 'B1']) if (view.contains(tester.getCenter(find.text(n).first))) n];
      expect(seen, isNotEmpty);
      await _done(tester);
    });
  });

  testWidgets('每週提醒可以選好幾天', (tester) async {
    final repo = DemoRepository();
    await _pump(tester, repo, HandoverScreen(membership: _owner), size: const Size(900, 2400));
    await _tap(tester, find.byType(Tab).at(1));
    await _tap(tester, find.text('新增提醒'));
    await tester.enterText(find.widgetWithText(TextField, '要做什麼'), '叫冰塊');
    await _tap(tester, find.text('每週'));
    // 換成週一、週四（預設選今天那一天）
    for (final (i, want) in [(1, true), (4, true), (0, false), (2, false), (3, false), (5, false), (6, false)]) {
      final chip = find.byKey(Key('reminder-day-$i'));
      if (tester.widget<SelectChip>(chip).selected != want) await _tap(tester, chip);
    }
    await _tap(tester, find.widgetWithText(FilledButton, '儲存'));
    final r = (await tester.runAsync(() => repo.handoverBoard('yc')))!.reminders.firstWhere((x) => x.title == '叫冰塊');
    expect(r.days, [1, 4]);
    expect(find.textContaining('每週一、四'), findsWidgets);
    await _done(tester);
  });

  group('離職', () {
    testWidgets('設好離職接著列出還要處理的事；打勾記得住，員工頁寫還沒做完的', (tester) async {
      final repo = DemoRepository();
      await _pump(tester, repo, StaffScreen(membership: _owner), size: const Size(900, 3000));
      await _tap(tester, find.byKey(const Key('staff-person-p3')));
      await _tap(tester, find.byKey(const Key('staff-sheet-leave')));
      await _tap(tester, find.text('OK'));
      await _tap(tester, find.byKey(const Key('leave-go')));
      expect(find.byKey(const Key('leave-todo-insurance')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('leave-todo-insurance')));
      await _tap(tester, find.byKey(const Key('leave-todo-close')));
      final t = (await tester.runAsync(() => repo.staffLeaveTodo('yc')))!.firstWhere((x) => x.personId == 'p3');
      expect((t.insurance != null, t.pay), (true, null));
      expect(find.byKey(const Key('staff-leave-todo-p3')), findsOneWidget);
      expect(find.textContaining('離職還沒處理：'), findsOneWidget);
      await _done(tester);
    });

    testWidgets('打勾還在存的時候關不掉；沒存成功就把勾拿掉、講清楚（Codex P2）', (tester) async {
      final repo = _SlowCheck();
      StaffLeaveTodo? back;
      await _pump(tester, repo, Builder(
          builder: (c) => TextButton(
              onPressed: () async => back = await showStaffLeaveTodo(
                  c, StaffLeaveTodo(personId: 'p', name: '王小明', leaveDate: DateTime(2026, 12, 24), specialLeft: 0, payMonth: DateTime(2026, 12), payStatus: 'draft')),
              child: const Text('打開'))));
      await _tap(tester, find.text('打開'));
      final box = find.byKey(const Key('leave-todo-insurance'));
      await _tap(tester, box);
      VoidCallback? close() => tester.widget<FilledButton>(find.byKey(const Key('leave-todo-close'))).onPressed;
      expect(close(), isNull);
      expect(find.text('儲存中…'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5)); // 點外面
      await _settle(tester);
      expect(box, findsOneWidget, reason: '還沒存好，不能關');
      repo.gate.completeError(Exception('ClientException: Failed to fetch'));
      await _settle(tester);
      expect(tester.widget<CheckboxListTile>(box).value, isFalse, reason: '沒存成功');
      await _tap(tester, find.byKey(const Key('leave-todo-close')));
      expect(back!.insurance, isNull, reason: '員工頁不會當成做完了');
      await _done(tester);
    });

    testWidgets('沒設定過特休的人：請自己算，不能寫「沒有剩」', (tester) async {
      final repo = DemoRepository();
      StaffLeaveTodo todo(double? left) => StaffLeaveTodo(
          personId: 'p', name: '王小明', leaveDate: DateTime(2026, 12, 24), specialLeft: left, payMonth: DateTime(2026, 12), payStatus: 'draft');
      for (final (left, words, box) in [
        (null, '他的特休沒有在 App 設定過', true),
        (2.5, '沒休完的特休 2.5 天，折成錢給他', true),
        (0.0, '特休沒有剩，不用折成錢', false),
      ]) {
        await _pump(tester, repo, Builder(
            builder: (c) => TextButton(onPressed: () => showStaffLeaveTodo(c, todo(left)), child: const Text('打開'))));
        await _tap(tester, find.text('打開'));
        expect(find.textContaining(words), findsOneWidget, reason: '$left');
        expect(find.byKey(const Key('leave-todo-leave')), box ? findsOneWidget : findsNothing, reason: '$left');
        await _done(tester);
      }
    });
  });

  group('薪資', () {
    final month = DateTime(bizMonth().year, bizMonth().month + 2);

    testWidgets('時薪的人劃了特休、沒填一天幾小時：薪資頁寫是誰，按一下填好就算進去', (tester) async {
      final repo = DemoRepository();
      late String id, name;
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        final e = (await repo.payrollEstimate('yc', month)).rows.firstWhere((x) => x.payType == 'hourly' && !x.hidden);
        (id, name) = (e.personId, e.name);
        await repo.setShift('yc', id, DateTime(month.year, month.month, 6), '特休');
      });
      await _pump(tester, repo, PayrollScreen(membership: _owner, attendanceEnabled: true, initialMonth: month), size: const Size(420, 2600));
      expect(find.byKey(const Key('payroll-leave-unpaid')), findsOneWidget);
      await _tap(tester, find.byKey(Key('leave-hours-$id')));
      expect(find.textContaining('$name 休一天特休，給幾小時的薪水？'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('hours-less')));
      final hours = tester.widget<Text>(find.byKey(const Key('hours-value'))).data!;
      await _tap(tester, find.byKey(const Key('leave-hours-save')));
      expect(find.byKey(const Key('payroll-leave-unpaid')), findsNothing);
      final e = (await tester.runAsync(() => repo.payrollEstimate('yc', month)))!.rows.firstWhere((x) => x.personId == id);
      expect('${dayText(e.leaveHours!)} 小時', hours);
      await _done(tester);
    });

    testWidgets('網路慢、還在存的時候不能再按加減，回傳的是真的存進去的數字（Codex P2）', (tester) async {
      final repo = _SlowHours();
      await tester.runAsync(() => repo.signIn('owner@x', 'x'));
      double? got;
      await _pump(tester, repo, Builder(
          builder: (c) => TextButton(
              onPressed: () async => got = await askLeaveDayHours(c, storeId: 'yc', personId: 'p1', name: '示範'), child: const Text('打開'))));
      await _tap(tester, find.text('打開'));
      await _tap(tester, find.byKey(const Key('leave-hours-save')));
      for (final k in ['hours-less', 'hours-more']) {
        expect(tester.widget<IconButton>(find.byKey(Key(k))).onPressed, isNull, reason: k);
      }
      await tester.tapAt(const Offset(5, 5)); // 點外面
      await _settle(tester);
      expect(find.byKey(const Key('leave-hours-save')), findsOneWidget, reason: '還沒存好，不能關');
      repo.gate.complete();
      await _settle(tester);
      expect(find.byKey(const Key('leave-hours-save')), findsNothing);
      expect((repo.sent, got), (8.0, 8.0));
      await _done(tester);
    });

    testWidgets('自己加「預支薪水」：自動勾好、寫人事成本照算', (tester) async {
      final repo = DemoRepository();
      late String name;
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        await repo.preparePayroll('yc', month);
        name = (await repo.payrollMonth('yc', month)).firstWhere((x) => x.payType == 'monthly').name;
      });
      await _pump(tester, repo, PayrollScreen(membership: _owner, attendanceEnabled: true, initialMonth: month), size: const Size(420, 4200));
      await _tap(tester, find.widgetWithText(ListTile, name).last);
      await _tap(tester, find.text('修改').first);
      await _tap(tester, find.text('自己加一個支出項目'));
      final box = find.byKey(const Key('pay-item-advance'));
      expect(tester.widget<CheckboxListTile>(box).value, isFalse);
      await tester.enterText(find.widgetWithText(TextField, '項目名稱'), '預支薪水');
      await tester.enterText(find.widgetWithText(TextField, '金額'), '3000');
      await _settle(tester);
      expect(tester.widget<CheckboxListTile>(box).value, isTrue, reason: '看名稱先勾好');
      await _tap(tester, find.widgetWithText(FilledButton, '新增'));
      expect(find.textContaining('預支，人事成本照算'), findsOneWidget);
      await _done(tester);
    });
  });

  testWidgets('電話少了 0：離開那一格才提醒，不擋；改好就不說', (tester) async {
    final c = TextEditingController(), other = TextEditingController();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      HintTextField(controller: c, label: '電話', hint: staffPhoneHint),
      TextField(controller: other),
    ]))));
    await tester.enterText(find.byType(TextField).first, '912345678');
    await tester.pumpAndSettle();
    expect(find.text('好像少了最前面的 0'), findsNothing, reason: '還在打');
    await tester.tap(find.byType(TextField).last);
    await tester.pumpAndSettle();
    expect(find.text('好像少了最前面的 0'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '0912345678');
    await tester.tap(find.byType(TextField).last);
    await tester.pumpAndSettle();
    expect(find.text('好像少了最前面的 0'), findsNothing);
  });

  testWidgets('打卡規則改了沒存：按返回先問', (tester) async {
    final repo = DemoRepository();
    await _pump(tester, repo, Builder(
        builder: (c) => TextButton(
            onPressed: () => Navigator.push<void>(c, MaterialPageRoute(builder: (_) => AttendanceSettingsScreen(membership: _owner))),
            child: const Text('打開'))));
    await _tap(tester, find.text('打開'));
    await tester.enterText(find.widgetWithText(TextField, '差幾分鐘以上算異常').first, '37');
    await _settle(tester);
    await tester.pageBack();
    await _settle(tester);
    expect(find.text('還沒儲存，要離開嗎？'), findsOneWidget);
    await _tap(tester, find.text('留下來'));
    expect(find.text('37'), findsOneWidget);
    await _done(tester);
  });
}
