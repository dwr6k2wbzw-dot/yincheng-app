// 班表和薪資的畫面（第 6 批之 3，ops 0367）：兩頭班和中間休息、病假事假、請假扣薪可以改、
// 補登和加班「等你核准」、薪資單發布的通知。人名、金額都是虛構的。兩家店和公版都跑。
// 畫面會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome [--dart-define=SELF_SIGNUP=true] test/shift_payroll_screen_test.dart
@TestOn('browser')
library;

import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/screens/attendance_check_screen.dart';
import 'package:yincheng_ops/screens/attendance_manage_screen.dart';
import 'package:yincheng_ops/screens/attendance_screen.dart';
import 'package:yincheng_ops/screens/notifications_screen.dart';
import 'package:yincheng_ops/screens/payroll_screen.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/screens/shift_plan_screen.dart';
import 'package:yincheng_ops/theme.dart';

final _owner = Membership(storeId: 'yc', storeName: '示範酒吧', role: Role.owner, displayName: '示範');

class _Repo extends DemoRepository {
  AttendancePending? wait;
  List<AppNotification>? bell;
  final adjusts = <PayrollAdjust?>[];

  @override
  Future<AttendancePending?> attendancePending(String storeId, {DateTime? month}) async => wait;
  @override
  Future<NotificationFeed> notifications(String storeId) async =>
      bell == null ? await super.notifications(storeId) : NotificationFeed(bell!, null);
  @override
  Future<double?> savePayrollEntry(String storeId, String personId, DateTime month,
      {double? days, double? hours, double otHours = 0, double otHours2 = 0, double bonus = 0, double insurance = 0,
      double deduction = 0, PayExtras? extras, LsaHours? lsa, PayrollAdjust? adjust, String? note, String? reason,
      String? expectUpdatedAt}) async {
    adjusts.add(adjust);
    return 0;
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
  }

  Future<void> show(WidgetTester tester, _Repo repo, Widget home, {Size size = const Size(390, 1400)}) async {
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
    await tester.runAsync(() => repo.signIn('owner@x', 'x'));
    await tester.pumpWidget(AppScope(
        key: UniqueKey(),
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: home)));
    await settle(tester);
  }

  Finder field(String label) => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);

  group('班別的時間', () {
    testWidgets('再加一段（兩頭班）：中間空班不算工時；對不起來的不能存', (tester) async {
      final repo = _Repo();
      await show(tester, repo, ShiftMarkOptionsScreen(membership: _owner, markBg: scheduleMarkBg));
      await tester.tap(find.text('新增班別'));
      await settle(tester);
      await tester.enterText(field('班別代碼'), 'F');
      await tester.tap(find.byKey(const Key('shift-time-two')));
      await settle(tester);
      expect(find.text('第一段'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('shift-time-1')), '11:00-14:00');
      await tester.enterText(find.byKey(const Key('shift-time-2')), '14:00-21:00');
      await tester.tap(find.text('儲存'));
      await settle(tester);
      expect(find.text('第二段要在第一段之後，中間空一段'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('shift-time-2')), '17:00-21:00');
      await tester.pump();
      expect(find.text('算 7 小時，14:00–17:00 空班不算。'), findsOneWidget);
      await tester.tap(find.text('儲存'));
      await settle(tester);
      expect(find.textContaining('11:00～14:00、17:00～21:00'), findsOneWidget);
      expect(find.text('7 小時'), findsOneWidget);
      final o = (await tester.runAsync(() => repo.shiftMonth('yc', bizMonth())))!.options!.codes.firstWhere((c) => c.mark == 'F');
      expect((o.timeRange, o.breakMinutes, o.breakStart), ('11:00-21:00', 180, '14:00'));

      // 打開來改：兩段都在；拿掉第二段、改成中間休息 30 分
      await tester.tap(find.textContaining('11:00～14:00、17:00～21:00'));
      await settle(tester);
      expect(find.text('17:00-21:00'), findsOneWidget);
      await tester.tap(find.byKey(const Key('shift-time-one')));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('shift-time-1')), '11:00-21:00');
      await tester.enterText(find.byKey(const Key('shift-time-rest')), '600');
      await tester.tap(find.text('儲存'));
      await settle(tester);
      expect(find.textContaining('扣掉之後至少要剩半小時'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('shift-time-rest')), '30');
      await tester.pump();
      expect(find.text('扣掉休息，算 9.5 小時'), findsOneWidget);
      await tester.tap(find.text('儲存'));
      await settle(tester);
      expect(find.textContaining('11:00～21:00（休 30 分）'), findsOneWidget);
      expect(find.text('9.5 小時'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('上班（V）的時間也可以設休息；一格裡直接打兩段也收', (tester) async {
      final repo = _Repo();
      await show(tester, repo, Scaffold(body: Builder(
          builder: (c) => TextButton(onPressed: () => editShiftMarkTimes(c, 'yc'), child: const Text('打開')))));
      await tester.tap(find.text('打開'));
      await settle(tester);
      await tester.tap(find.text('平常').first);
      await settle(tester);
      await tester.enterText(find.byKey(const Key('shift-time-1')), '11:00-14:00、17:00-21:00');
      await tester.tap(find.byKey(const Key('shift-time-save')));
      await settle(tester);
      expect(find.text('11:00–14:00、17:00–21:00'), findsWidgets);
      final v = (await tester.runAsync(() => repo.shiftMarkTimes('yc')))!.firstWhere((t) => t.mark == 'V' && t.weekday == 0);
      expect(v.span, '11:00-21:00|180@14:00');
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('班表：點格子選病假；今天的卡片寫得出來，月統計列出誰請了幾天', (tester) async {
    final repo = _Repo();
    final today = bizToday();
    await tester.runAsync(() => repo.setShift('yc', 'f1', today, 'V'));
    await show(tester, repo, Scaffold(body: ScheduleScreen(membership: _owner, attendanceMembership: _owner)), size: const Size(390, 6000));
    final sm = (await tester.runAsync(() => repo.shiftMonth('yc', bizMonth())))!;
    final name = sm.people.firstWhere((p) => p.id == 'f1').shortLabel;
    await tester.runAsync(() => repo.setShift('yc', 'f1', today, '事假'));
    await show(tester, repo, Scaffold(body: ScheduleScreen(membership: _owner, attendanceMembership: _owner)), size: const Size(390, 6000));
    expect(find.textContaining('$name（事假）'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('month-absence'))).data, contains('$name 事假 1 天'));
    await tester.pumpWidget(const SizedBox());
  });

  group('薪資', () {
    final month = DateTime(2026, 12);
    PayrollRow row({String type = 'monthly', double base = 36000, Object? override}) => PayrollRow.fromRow({
          'person_id': 'm', 'name': '小美', 'kind': 'full', 'pay_type': type, 'base_amount': base, 'schedule_based': true,
          'editable': true, 'status': 'draft', 'sick_days': 1, 'personal_days': 2,
          'leave_cut': type == 'monthly' ? override ?? 3000 : 0, 'leave_cut_override': override, 'auto_hours': type == 'hourly' ? 100 : null,
          'hours': type == 'hourly' ? 100 : null, 'gross': type == 'monthly' ? 33000 : 20000, 'updated_at': '2026-12-23T00:00:00Z',
        });
    Future<void> open(WidgetTester tester, _Repo repo, PayrollRow r) async {
      await show(tester, repo, PayrollEditScreen(membership: _owner, month: month, row: r), size: const Size(390, 2600));
      await tester.tap(find.text('修改').first);
      await settle(tester);
    }

    testWidgets('請假扣薪：先照自動算的，改了實發跟著變、可以改回；薪資單上看得到', (tester) async {
      final repo = _Repo();
      await open(tester, repo, row());
      expect(tester.widget<TextField>(field('請假扣薪')).controller!.text, '3000');
      expect(find.textContaining('班表上病假 1 天、事假 2 天'), findsOneWidget);
      expect(find.text('實際入帳金額 \$33,000'), findsOneWidget);
      await tester.enterText(field('請假扣薪'), '2000');
      await tester.pump();
      expect(find.text('實際入帳金額 \$34,000'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '儲存'));
      await settle(tester);
      expect(repo.adjusts.single!.toJson(), {'leave_cut': 2000.0});

      await open(tester, repo, row(override: 2000));
      expect(find.text('改回自動算的 \$3,000'), findsOneWidget);
      await tester.tap(find.byKey(const Key('leave-cut-reset')));
      await tester.pump();
      expect(find.text('實際入帳金額 \$33,000'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '儲存'));
      await settle(tester);
      expect(repo.adjusts.last!.toJson(), {'leave_cut': null});

      await show(tester, repo, PayrollEditScreen(membership: _owner, month: month, row: row()), size: const Size(390, 2600));
      expect(find.text('請假扣薪'), findsOneWidget, reason: '員工會看到的薪資單');
      expect(find.text('36000÷30 × 2.5 天（事假 2 天、病假 1 天算一半）'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('時薪的人請假：不另外扣，寫清楚就好', (tester) async {
      await open(tester, _Repo(), row(type: 'hourly', base: 200));
      expect(field('請假扣薪'), findsNothing);
      expect(find.byKey(const Key('leave-note')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('等你核准', () {
    testWidgets('「打卡・薪資」卡片收起來也看得到幾筆；只有加班就直接到加班那一頁', (tester) async {
      final repo = _Repo()..wait = const AttendancePending(0, 2);
      final sm = (await tester.runAsync(() => repo.shiftMonth('yc', bizMonth())))!;
      await show(tester, repo, Scaffold(body: AttendanceCard(membership: _owner, data: sm, codeTimes: const {})));
      expect(find.text('等你核准：加班 2 筆'), findsOneWidget);
      await tester.tap(find.byKey(const Key('attendance-pending')));
      await settle(tester);
      expect(find.byType(OvertimeTab), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('沒有在等的就不放', (tester) async {
      final repo = _Repo()..wait = const AttendancePending(0, 0);
      final sm = (await tester.runAsync(() => repo.shiftMonth('yc', bizMonth())))!;
      await show(tester, repo, Scaffold(body: AttendanceCard(membership: _owner, data: sm, codeTimes: const {})));
      expect(find.byKey(const Key('attendance-pending')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('小鈴鐺：補登等你核准 → 出勤管理；薪資單可以看了 → 我的薪資單', (tester) async {
      AppNotification n(int id, String kind, String title, {String body = '小美', String who = '小美'}) =>
          AppNotification(id: id, kind: kind, title: title, body: body, actorName: who, createdAt: zgNow());
      final repo = _Repo()
        ..wait = const AttendancePending(1, 0)
        ..bell = [n(1, 'attendance', '補登打卡等你核准'), n(2, 'payslip', '薪資單可以看了', body: '12 月的薪資單發布了。', who: '阿光')];
      await show(tester, repo, NotificationsScreen(membership: _owner));
      expect(find.text('薪資單可以看了'), findsOneWidget); // 後面不接發布的人，不然像是他的薪資單
      expect(find.text('補登打卡等你核准'), findsOneWidget); // 內文已經有名字
      await tester.tap(find.textContaining('補登打卡等你核准'));
      await settle(tester);
      expect(find.byType(AttendanceManageScreen), findsOneWidget);
      await show(tester, repo, NotificationsScreen(membership: _owner));
      await tester.tap(find.textContaining('薪資單可以看了'));
      await settle(tester);
      expect(find.byType(MyPayslipsScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
