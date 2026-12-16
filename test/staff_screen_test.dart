// 修改清單 #30（2026-12-06，兩家店也改）：成員、班表人員、員工資料合成一份「員工」名單，點人一頁看全部；
// 邀請時選加入後班表怎麼辦（新增／對到已有的人／不排班）；有帳號但沒對應的人列在下面，點一下對應。
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/attendance_manage_screen.dart';
import 'package:yincheng_ops/screens/members_screen.dart';
import 'package:yincheng_ops/screens/staff_add_screen.dart';
import 'package:yincheng_ops/screens/staff_screen.dart';
import 'package:yincheng_ops/theme.dart';

Widget _wrap(DemoRepository repo, Widget child) =>
    AppScope(state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: child));

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<DemoRepository> _open(WidgetTester tester, String email, Role role) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = DemoRepository();
  await tester.runAsync(() => repo.signIn(email, 'x'));
  final m = Membership(storeId: 'yc', storeName: '隱城', role: role, displayName: '示範');
  await tester.pumpWidget(_wrap(repo, StaffScreen(membership: m)));
  await _settle(tester);
  return repo;
}

/// 示範版自己開的新店（範例店的人改不了帳號對應）：班表上先有一個還沒對應帳號的「小王」，示範員工用邀請碼加入了
Future<(DemoRepository, String)> _openFresh(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = DemoRepository();
  final store = (await tester.runAsync(() async {
    await repo.signUp('new@demo', 'password123');
    final store = await repo.signupCreateStore('晨光咖啡', '阿光');
    await repo.saveShiftPerson(store, ShiftPerson(id: '', name: '小王', kind: 'full'), isNew: true);
    repo.debugAddMember(
        MemberInfo(userId: 'u3', displayName: '示範員工', role: Role.staff, active: true, email: 'staff@demo'));
    return store;
  }))!;
  final m = Membership(storeId: store, storeName: '晨光咖啡', role: Role.owner, displayName: '阿光');
  await tester.pumpWidget(_wrap(repo, StaffScreen(membership: m)));
  await _settle(tester);
  return (repo, store);
}

String _subtitle(WidgetTester tester, String key) {
  // 員工卡：上面一行身分，下面三個勾（ops 0252）
  return tester
      .widgetList<Text>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text)))
      .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
      .join('\n');
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('一份「店名成員」名單：班表上的人寫 App 帳號連結了沒；只用 App 的人也在同一份', (tester) async {
    await _open(tester, 'owner@x', Role.owner);
    expect(find.text('員工・隱城'), findsOneWidget);
    expect(find.byKey(const Key('staff-check-f1-App 帳號-todo')), findsOneWidget, reason: '還沒有 App 帳號：沒打勾');
    expect(find.byKey(const Key('staff-check-p1-App 帳號-ok')), findsOneWidget);
    expect(_subtitle(tester, 'staff-person-p1'), contains('App：店長'));
    expect(find.textContaining(RegExp(r'^隱城成員（\d+）$')), findsOneWidget, reason: '標題用店名，只有一份名單');
    expect(find.text('有 App 帳號、不在班表上（2）'), findsNothing);
    expect(_subtitle(tester, 'staff-person-f2'), contains('App：正職'), reason: '示範員工已連結到班表上的阿哲：只列一次');
    expect(find.byKey(const Key('staff-member-u3')), findsNothing);
    expect(find.byKey(const Key('staff-member-u-acct')), findsOneWidget, reason: '只用 App 的會計也在同一份名單');
    expect(_subtitle(tester, 'staff-member-u-acct'), contains('不在班表上'));
    expect(find.byKey(const Key('staff-add')), findsOneWidget);
    expect(find.byKey(const Key('staff-invite')), findsNothing, reason: '加人只剩「新增員工」');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('點還沒對應的人 → 邀請他用 App：邀請碼帶著他，加入就是他', (tester) async {
    final repo = await _open(tester, 'owner@x', Role.owner);
    await tester.tap(find.text('陳怡安'));
    await _settle(tester);
    expect(find.text('電話、薪資、身分資料'), findsOneWidget, reason: '員工資料也在同一個地方');
    await tester.tap(find.byKey(const Key('staff-sheet-invite')));
    await _settle(tester);
    expect(find.byType(InviteScreen), findsOneWidget);
    expect(find.text('他是班表上的「陳怡安」'), findsOneWidget);
    expect(find.widgetWithText(TextField, '陳怡安'), findsOneWidget, reason: '名字先帶好');
    await tester.ensureVisible(find.text('產生邀請碼'));
    await tester.tap(find.text('產生邀請碼'));
    await _settle(tester);
    final invite = (await tester.runAsync(() => repo.openInvites('yc')))!.first;
    expect(
        (invite.displayName, invite.role, invite.shiftMode, invite.shiftPersonId), ('陳怡安', Role.staff, 'person', 'f1'),
        reason: '陳怡安是正職：身分預設正職');
    await tester.tap(find.text('完成'));
    await _settle(tester);
    expect(find.byType(StaffScreen), findsOneWidget);
    expect(find.textContaining('加入後就是班表上的「陳怡安」'), findsOneWidget, reason: '等待加入寫著他加入後是誰');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('新增員工：一頁填完，產生打卡密碼和邀請碼，名單上馬上看得到（ops 0252）', (tester) async {
    final repo = await _open(tester, 'owner@x', Role.owner);
    await tester.tap(find.byKey(const Key('staff-add')));
    await _settle(tester);
    expect(find.byType(StaffAddScreen), findsOneWidget, reason: '不用先選邀請還是只加到班表');
    // 老闆 2026-12-16：一家店三選一：排班／只手動排班／只用 App
    expect(find.byKey(const Key('staff-add-store-xc')), findsNothing);
    expect(find.text('不在這家'), findsNothing);
    expect(find.text('只來支援'), findsNothing);
    final shift = find.byKey(const Key('staff-add-shift'));
    expect(find.descendant(of: shift, matching: find.text('只手動排班')), findsOneWidget);
    expect(find.descendant(of: shift, matching: find.text('只用 App')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('staff-add-name')), '新同事');
    await tester.ensureVisible(find.byKey(const Key('staff-add-go')));
    await tester.tap(find.byKey(const Key('staff-add-go')));
    await _settle(tester);
    final pin = tester.widget<SelectableText>(find.byKey(const Key('staff-add-pin'))).data!;
    expect(pin, matches(RegExp(r'^\d{4}$')));
    expect(find.byKey(const Key('staff-add-code')), findsOneWidget);
    final invite = (await tester.runAsync(() => repo.openInvites('yc')))!.first;
    expect((invite.displayName, invite.role), ('新同事', Role.parttime), reason: '兼職預設 App 身分是兼職');
    await tester.tap(find.byKey(const Key('staff-add-done')));
    await _settle(tester);
    expect(find.byType(StaffScreen), findsOneWidget);
    expect(find.text('新同事'), findsWidgets, reason: '名單上有他（等待加入的邀請也寫他的名字）');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('有帳號、不在班表上的人：點一下對應到班表上的人', (tester) async {
    final (repo, store) = await _openFresh(tester);
    await tester.tap(find.byKey(const Key('staff-member-u3')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('staff-account-bind')));
    await _settle(tester);
    await tester.tap(find.text('小王').last);
    await _settle(tester);
    final p = (await tester.runAsync(() => repo.shiftMonth(store, DateTime.now())))!
        .people
        .singleWhere((p) => p.name == '小王');
    expect(p.userId, 'u3');
    expect(_subtitle(tester, 'staff-person-${p.id}'), contains('App：正職'));
    expect(find.byKey(const Key('staff-member-u3')), findsNothing, reason: '連結好就是班表上那個人，不另外列');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('有帳號、不在班表上的人：加到班表（新增一個人並對應）', (tester) async {
    final (repo, store) = await _openFresh(tester);
    await tester.tap(find.byKey(const Key('staff-member-u3')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('staff-account-add')));
    await _settle(tester);
    final people = (await tester.runAsync(() => repo.shiftMonth(store, DateTime.now())))!.people;
    final p = people.singleWhere((p) => p.name == '示範員工');
    expect((p.userId, p.kind), ('u3', 'full'));
    expect(_subtitle(tester, 'staff-person-${p.id}'), contains('App：正職'));
    expect(find.byKey(const Key('staff-member-u3')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('修改人員：排不排班不在這裡改（老闆 2026-12-12 晚上改回排班人員），存了不會動到', (tester) async {
    final (repo, store) = await _openFresh(tester);
    await tester.tap(find.text('小王'));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('staff-sheet-edit')));
    await _settle(tester);
    expect(find.byKey(const Key('staff-edit-mode')), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, '儲存'));
    await _settle(tester);
    final p = (await tester.runAsync(() => repo.shiftMonth(store, DateTime.now())))!.people.singleWhere((p) => p.name == '小王');
    expect((p.active, p.supportOnly), (true, false));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('點人打開員工資料；店長看不到修改身分、停權', (tester) async {
    await _open(tester, 'manager@x', Role.manager);
    await tester.tap(find.textContaining('王凱文'));
    await _settle(tester);
    expect(find.byKey(const Key('staff-sheet-member')), findsNothing, reason: '修改身分、停權只有老闆');
    await tester.tap(find.byKey(const Key('staff-sheet-hr')));
    await _settle(tester);
    expect(find.byType(StaffEditScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('老闆點有帳號的人：修改身分、停權、重設密碼在同一頁', (tester) async {
    await _open(tester, 'owner@x', Role.owner);
    await tester.tap(find.text('王凱文'));
    await _settle(tester);
    expect(find.text('修改身分、停權、重設密碼'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('不用 App 的人：關掉「讓他用手機 App」，只產生打卡密碼；點開就能填員工資料', (tester) async {
    final (repo, store) = await _openFresh(tester);
    await tester.tap(find.byKey(const Key('staff-add')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('staff-add-name')), '林新人');
    await tester.tap(find.byKey(const Key('staff-add-app')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const Key('staff-add-go')));
    await tester.tap(find.byKey(const Key('staff-add-go')));
    await _settle(tester);
    expect(find.byKey(const Key('staff-add-pin')), findsOneWidget);
    expect(find.byKey(const Key('staff-add-code')), findsNothing);
    expect((await tester.runAsync(() => repo.openInvites(store)))!, isEmpty);
    await tester.tap(find.byKey(const Key('staff-add-done')));
    await _settle(tester);
    await tester.tap(find.text('林新人'));
    await _settle(tester);
    expect(find.byKey(const Key('staff-sheet-hr')), findsOneWidget, reason: '員工資料一起重讀了');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('新增員工 → 只用 App：不上班表、不產生打卡密碼，只給邀請碼（老闆 2026-12-16）', (tester) async {
    final repo = await _open(tester, 'owner@x', Role.owner);
    await tester.tap(find.byKey(const Key('staff-add')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('staff-add-name')), '王會計');
    await tester.tap(find.descendant(of: find.byKey(const Key('staff-add-shift')), matching: find.text('只用 App')));
    await _settle(tester);
    expect(find.byKey(const Key('staff-add-kind')), findsNothing, reason: '不上班表就不用分正職兼職');
    expect(find.byKey(const Key('staff-add-app')), findsNothing, reason: '只用 App 一定要 App');
    await tester.ensureVisible(find.byKey(const Key('staff-add-go')));
    await tester.tap(find.byKey(const Key('staff-add-go')));
    await _settle(tester);
    expect(find.byKey(const Key('staff-add-pin')), findsNothing);
    expect(find.byKey(const Key('staff-add-code')), findsOneWidget);
    final invite = (await tester.runAsync(() => repo.openInvites('yc')))!.first;
    expect((invite.displayName, invite.shiftMode), ('王會計', 'none'));
    final people = (await tester.runAsync(() => repo.shiftMonth('yc', DateTime.now())))!.people;
    expect(people.where((p) => p.name == '王會計'), isEmpty, reason: '不會出現在班表上');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('新增員工 → 自訂：要排班的人也能自訂權限，邀請碼帶著稱呼、加入就是他（老闆 2026-12-16）', (tester) async {
    final repo = await _open(tester, 'owner@x', Role.owner);
    await tester.tap(find.byKey(const Key('staff-add')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('staff-add-name')), '新外場');
    await tester.ensureVisible(find.byKey(const Key('staff-add-role-custom')));
    await tester.tap(find.byKey(const Key('staff-add-role-custom')));
    await _settle(tester);
    expect(find.byKey(const Key('staff-add-custom-section')), findsOneWidget);
    // 沒填稱呼：擋下來
    await tester.ensureVisible(find.byKey(const Key('staff-add-go')));
    await tester.tap(find.byKey(const Key('staff-add-go')));
    await _settle(tester);
    expect(find.textContaining('請填稱呼'), findsWidgets);
    await tester.ensureVisible(find.byKey(const Key('staff-add-preset-外場主管')));
    await tester.tap(find.byKey(const Key('staff-add-preset-外場主管')));
    await _settle(tester);
    expect(tester.widget<TextField>(find.byKey(const Key('staff-add-custom-label'))).controller!.text, '外場主管');
    await tester.ensureVisible(find.byKey(const Key('staff-add-go')));
    await tester.tap(find.byKey(const Key('staff-add-go')));
    await _settle(tester);
    expect(find.byKey(const Key('staff-add-pin')), findsOneWidget);
    expect(find.byKey(const Key('staff-add-code')), findsOneWidget);
    expect(find.byKey(const Key('staff-add-invite-failed')), findsNothing);
    final p = (await tester.runAsync(() => repo.shiftMonth('yc', DateTime.now())))!.people.singleWhere((p) => p.name == '新外場');
    final invite = (await tester.runAsync(() => repo.openInvites('yc')))!.first;
    expect((invite.label, invite.shiftMode, invite.shiftPersonId), ('外場主管', 'person', p.id));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('店長新增員工沒有「自訂」', (tester) async {
    await _open(tester, 'manager@x', Role.manager);
    await tester.tap(find.byKey(const Key('staff-add')));
    await _settle(tester);
    expect(find.byKey(const Key('staff-add-role-staff')), findsOneWidget);
    expect(find.byKey(const Key('staff-add-role-custom')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('⋯「邀請成員」直接打開邀請，班表上還沒對應的人可以選（老闆 2026-12-06）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = DemoRepository();
    await tester.runAsync(() => repo.signIn('owner@x', 'x'));
    final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');
    await tester.pumpWidget(_wrap(
        repo,
        Builder(
            builder: (c) =>
                Scaffold(body: TextButton(onPressed: () => openInviteScreen(c, m), child: const Text('邀請成員'))))));
    await tester.tap(find.text('邀請成員'));
    await _settle(tester);
    expect(find.byType(InviteScreen), findsOneWidget);
    expect(find.text('他已經在班表上'), findsOneWidget, reason: '班表上有還沒對應的人可以選');
    await tester.pumpWidget(const SizedBox());
  });
}
