// 兩家店：離職＝從員工名單拿掉（老闆 2026-12-12「離職人員改為可以刪除，選項為離職，刪除後舊資料不要動」）。
// 不刪資料：最後工作日過了就收進最下面「已離職」，可以復職；以前的班照樣留著。
//   flutter test --platform chrome test/staff_departed_test.dart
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
import 'package:yincheng_ops/screens/members_screen.dart';
import 'package:yincheng_ops/screens/shift_people_screen.dart';
import 'package:yincheng_ops/screens/staff_leave.dart';
import 'package:yincheng_ops/screens/staff_screen.dart';
import 'package:yincheng_ops/theme.dart';

Widget _wrap(DemoRepository repo, Widget child) =>
    AppScope(state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: child));

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

final _m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');

Future<DemoRepository> _repo(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = DemoRepository();
  await tester.runAsync(() => repo.signIn('owner@x', 'x'));
  return repo;
}

Future<void> _open(WidgetTester tester, DemoRepository repo) async {
  await tester.pumpWidget(_wrap(repo, StaffScreen(membership: _m, initialView: 'people')));
  await _settle(tester);
}

DateTime _yesterday() => bizToday().subtract(const Duration(days: 1));

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  test('兩家店才會從名單拿掉（掌櫃照舊）', () {
    expect(leaveRemovesFromList, isTrue);
    final e = StaffEntry(personId: 'a', name: 'a', kind: 'part', active: true, leaveDate: _yesterday());
    expect(isDeparted(e, bizToday()), isTrue);
    expect(isDeparted(StaffEntry(personId: 'a', name: 'a', kind: 'part', active: true, leaveDate: bizToday()), bizToday()),
        isFalse, reason: '最後工作日當天還在');
    expect(isDeparted(null, bizToday()), isFalse);
  });

  testWidgets('最後工作日過了：不在名單上，收在最下面「已離職」，點開還在', (tester) async {
    final repo = await _repo(tester);
    await tester.runAsync(() => repo.saveStaffHr('yc', 'p3', leaveDate: _yesterday()));
    await _open(tester, repo);
    expect(find.byKey(const Key('staff-person-p3')), findsNothing, reason: '收起來時看不到');
    expect(find.text('已離職（1）'), findsOneWidget);
    await tester.tap(find.byKey(const Key('staff-departed')));
    await _settle(tester);
    expect(find.byKey(const Key('staff-person-p3')), findsOneWidget);
    expect(find.byKey(const Key('staff-check-p3-App 帳號-todo')), findsNothing, reason: '離職的人不用再對應帳號');
    expect(find.textContaining('有人離職：點他選「離職」'), findsOneWidget, reason: '下面的說明也改了');
    expect(find.textContaining('人員不會被刪除'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('排班人員：已經離職的人不列（老闆 2026-12-12）', (tester) async {
    final repo = await _repo(tester);
    await tester.runAsync(() => repo.saveStaffHr('yc', 'p3', leaveDate: _yesterday()));
    await tester.runAsync(() => repo.saveStaffHr('yc', 'p2', leaveDate: bizToday()));
    await tester.pumpWidget(_wrap(repo, ShiftPeopleScreen(membership: _m)));
    await _settle(tester);
    expect(find.byKey(const Key('shift-mode-p3')), findsNothing, reason: '最後工作日過了');
    expect(find.byKey(const Key('shift-mode-p2')), findsOneWidget, reason: '最後工作日是今天：還在');
    expect(find.byKey(const Key('shift-mode-p1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('已離職的人點開可以復職，回到名單', (tester) async {
    final repo = await _repo(tester);
    await tester.runAsync(() => repo.saveStaffHr('yc', 'p3', leaveDate: _yesterday()));
    await _open(tester, repo);
    await tester.tap(find.byKey(const Key('staff-departed')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('staff-person-p3')));
    await _settle(tester);
    expect(find.byKey(const Key('staff-sheet-leave')), findsNothing);
    await tester.tap(find.byKey(const Key('staff-sheet-rejoin')));
    await _settle(tester);
    final e = (await tester.runAsync(() => repo.staffDirectory('yc')))!.firstWhere((x) => x.personId == 'p3');
    expect(e.leaveDate, isNull);
    expect(e.active, isTrue);
    expect(find.text('已離職（1）'), findsNothing);
    expect(find.byKey(const Key('staff-person-p3')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('點人選「離職」：寫清楚舊資料都留著；最後工作日是今天，過了今天才拿掉', (tester) async {
    final repo = await _repo(tester);
    await _open(tester, repo);
    await tester.tap(find.byKey(const Key('staff-person-p3')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('staff-sheet-leave')));
    await _settle(tester);
    await tester.tap(find.text('OK'));
    await _settle(tester);
    expect(find.byKey(const Key('leave-keep')), findsOneWidget);
    expect(find.textContaining('以前的班表、打卡、薪資、交接都原樣保留'), findsOneWidget);
    await tester.tap(find.byKey(const Key('leave-go')));
    await _settle(tester);
    final e = (await tester.runAsync(() => repo.staffDirectory('yc')))!.firstWhere((x) => x.personId == 'p3');
    expect(e.leaveDate, bizToday());
    expect(find.byKey(const Key('staff-person-p3')), findsOneWidget, reason: '今天還在班上');
    expect(find.textContaining('最後工作日'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('⋯「邀請成員」也選不到已離職的人（Codex P2）', (tester) async {
    final repo = await _repo(tester);
    await tester.runAsync(() => repo.saveStaffHr('yc', 'p3', leaveDate: _yesterday()));
    await tester.pumpWidget(_wrap(
        repo,
        Builder(
            builder: (c) => Scaffold(
                body: TextButton(onPressed: () => openInviteScreen(c, _m), child: const Text('邀請'))))));
    await tester.tap(find.text('邀請'));
    await _settle(tester);
    final people = tester.widget<InviteScreen>(find.byType(InviteScreen)).people;
    expect(people.any((p) => p.id == 'p3'), isFalse);
    expect(people.any((p) => p.id == 'p2'), isTrue, reason: '其他還沒對應的人照樣能選');
    await tester.pumpWidget(const SizedBox());
  });

  test('最後工作日選得比較早：已經過去的班不動，只清今天起的', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'demo');
    final store = (await repo.myMemberships()).first.storeId;
    final today = bizToday();
    final month = await repo.shiftMonth(store, today);
    final p = month.people.firstWhere((x) => x.active);
    final last = today.subtract(const Duration(days: 20));
    final past = today.subtract(const Duration(days: 3));
    await repo.setShift(store, p.id, past, 'A');
    final r = await laterShifts(repo, store, p.id, last, today, onlyFromToday: true);
    expect(r.shifts.any((s) => s.date == past), isFalse, reason: '過去的班是舊資料，不清');
    expect(r.shifts.every((s) => !s.date.isBefore(today)), isTrue);
    final all = await laterShifts(repo, store, p.id, last, today);
    expect(all.shifts.any((s) => s.date == past), isTrue, reason: '公版照舊');
  });
}
