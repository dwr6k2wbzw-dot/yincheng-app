// 員工頁改成 App 成員名單、每個人的權限開關、邀請自訂成員（ops 0275，老闆 2026-12-16）
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/member_perms.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/dashboard_screen.dart';
import 'package:yincheng_ops/screens/member_perms_screen.dart';
import 'package:yincheng_ops/screens/members_screen.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/screens/staff_screen.dart';
import 'package:yincheng_ops/theme.dart';

Widget _wrap(DemoRepository repo, Widget child) => AppScope(
    state: AppState(repo),
    child: MaterialApp(theme: buildTheme(StorePalette.gold), home: child));

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<DemoRepository> _open(
    WidgetTester tester, String email, Role role) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = DemoRepository();
  await tester.runAsync(() => repo.signIn(email, 'x'));
  final m =
      Membership(storeId: 'yc', storeName: '隱城', role: role, displayName: '示範');
  await tester.pumpWidget(_wrap(repo, StaffScreen(membership: m)));
  await _settle(tester);
  return repo;
}

String _texts(WidgetTester tester, Finder f) => tester
    .widgetList<Text>(find.descendant(of: f, matching: find.byType(Text), matchRoot: true))
    .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
    .join('\n');

/// 點名單上只用 App 的人 → 「他能看什麼」
Future<void> _openPerms(WidgetTester tester, String uid) async {
  await tester.tap(find.byKey(Key('staff-member-$uid')));
  await _settle(tester);
  await tester.tap(find.byKey(const Key('staff-account-perms')));
  await _settle(tester);
}

/// 點班表上的人（已連結 App 帳號）→ 「權限：他能看什麼」；示範的隱城「阿哲」(f2) 就是示範員工 u3
Future<void> _openPersonPerms(WidgetTester tester, String personId) async {
  await tester.tap(find.byKey(Key('staff-person-$personId')));
  await _settle(tester);
  await tester.tap(find.byKey(const Key('staff-sheet-perms')));
  await _settle(tester);
}

Membership _mem(Role role, Map<String, bool> perms) => Membership(
    storeId: 'yc', storeName: '隱城', role: role, displayName: 'x', perms: perms);

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  group('開關怎麼算（跟資料庫 0275 同一套）', () {
    test('沒調過＝照身分，跟原本一樣', () {
      final p = _mem(Role.parttime, const {});
      expect(p.customized, isFalse);
      expect(p.sees('revenue'), isFalse);
      expect(p.sees('reservations'), isTrue);
      expect(identical(p.inArea('revenue'), p), isTrue,
          reason: '沒調過的人，每一塊都是原本的身分');
      expect(
          permDefault(Role.manager, 'payroll', managerPayroll: false), isFalse);
      expect(permDefault(Role.staff, 'revenue', staffMoney: false), isFalse);
      expect(permDefault(Role.staff, 'revenue'), isTrue);
    });

    test('打開＝那一塊至少當成某個身分；關掉＝最多當成某個身分或完全看不到', () {
      final acct = _mem(Role.parttime,
          const {'revenue': true, 'accounts': true, 'reservations': false});
      expect(acct.customized, isTrue);
      expect(acct.inArea('revenue')!.role, Role.staff);
      expect(acct.inArea('accounts')!.role, Role.owner);
      expect(acct.inArea('reservations'), isNull);
      expect(acct.sees('revenue'), isTrue);
      expect(acct.sees('reservations'), isFalse);
      expect(acct.inArea('stock')!.role, Role.parttime, reason: '沒調的照原本');

      final mgr = _mem(Role.manager, const {'schedule': false});
      expect(mgr.inArea('schedule')!.role, Role.staff, reason: '排班關掉：只看得到班表');
      expect(mgr.inArea('revenue')!.role, Role.manager);
    });

    test('調酒師打開營收：當正職看，真的看得到（Codex 2026-12-16）', () {
      expect(permDefault(Role.bartender, 'revenue'), isFalse, reason: '調酒師本來就看不到營收');
      expect(permDefault(Role.bartender, 'purchases'), isTrue);
      final bar = _mem(Role.bartender, const {'revenue': true});
      expect(bar.inArea('revenue')!.role, Role.staff);
      expect(bar.sees('revenue'), isTrue);
      expect(_mem(Role.bartender, const {}).sees('revenue'), isFalse);
    });

    test('公版全店開關沒開：單獨打開的那一塊看得到錢（Codex 2026-12-16）', () {
      final s = _mem(Role.staff, const {'purchases': true});
      expect(canSeeMoneyFor(s, staffMoney: false, saas: true, area: 'purchases'), isTrue);
      expect(canSeeMoneyFor(s, staffMoney: false, saas: true, area: 'revenue'), isFalse);
      expect(canSeeMoneyFor(s, staffMoney: false, saas: true), isTrue);
      expect(canSeeMoneyFor(_mem(Role.staff, const {}), staffMoney: false, saas: true), isFalse);
    });

    test('帳務跟營收一起動：開帳務＝營收也開，關營收＝帳務也關（Codex 2026-12-16）', () {
      expect(permLinked('accounts', true), {'accounts': true, 'revenue': true});
      expect(permLinked('revenue', false), {'revenue': false, 'accounts': false});
      expect(permLinked('accounts', false), {'accounts': false});
      expect(permLinked('revenue', true), {'revenue': true});
      expect(permLinkedNote('accounts', true), '（營收也一起打開）');
      expect(permLinkedNote('accounts', true, otherWas: true), '', reason: '營收本來就開著，不用講');
      expect(permLinkedNote('revenue', false), '', reason: '帳務本來就關著，不用講');
      expect(permLinkedNote('revenue', false, otherWas: true), '（帳務也一起關掉）');
      expect(permLinkedNote('stock', false), '');
    });

    test('老闆不能調：開關一律當沒有', () {
      final o = _mem(Role.owner, const {'revenue': false});
      expect(o.customized, isFalse);
      expect(o.sees('revenue'), isTrue);
    });

    test('只算跟預設不一樣的；名單上一句話講調了什麼', () {
      expect(
          permDiff(permsState(Role.parttime, const {'reservations': true, 'revenue': true}), permsState(Role.parttime, const {})),
          {'revenue': true});
      expect(permSummary(const {}), '照身分預設');
      expect(
          permSummary(const {'revenue': true, 'stock': false}), '多開：營收；關掉：庫存');
      expect(parsePerms({'revenue': true, 'bogus': true, 'stock': 'x'}),
          {'revenue': true});
    });
  });

  testWidgets('會計範本（正職＋帳務）：總覽看得到本月損益；訂位關掉，總覽也沒有訂位卡片', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(500, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = DemoRepository();
    await tester.runAsync(() => repo.signIn('staff@x', 'x'));
    final acct = _mem(Role.staff, customPresets.first.$2);
    final rev = acct.inArea('revenue')!;
    Future<void> show({required bool profit, required bool res}) async {
      await tester.pumpWidget(_wrap(
          repo,
          Scaffold(
              body: DashboardScreen(
                  key: ValueKey('$profit$res'), membership: rev, showProfit: profit, showReservations: res))));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await show(profit: acct.inArea('accounts')?.role == Role.owner, res: acct.sees('reservations'));
    expect(find.byType(ReservationSummaryCard), findsNothing, reason: '訂位關掉，總覽不放訂位卡片');
    expect(find.textContaining('本月損益'), findsWidgets, reason: '帳務打開＝看得到本月損益');
    // 對照：一般正職（沒開帳務、訂位照預設）
    await show(profit: false, res: true);
    expect(find.byType(ReservationSummaryCard), findsOneWidget);
    expect(find.textContaining('本月損益'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('員工頁只有一份「店名成員」名單：班表上的人和只用 App 的人在一起，一個「新增員工」', (tester) async {
    await _open(tester, 'owner@x', Role.owner);
    expect(find.byKey(const Key('staff-view')), findsNothing, reason: '不再分 App 成員／班表上的人兩個分頁');
    expect(find.byKey(const Key('staff-invite')), findsNothing, reason: '加人只剩「新增員工」');
    expect(find.byKey(const Key('staff-add')), findsOneWidget);
    expect(find.textContaining(RegExp(r'^隱城成員（\d+）$')), findsOneWidget, reason: '標題用店名');
    expect(find.byKey(const Key('staff-person-p1')), findsOneWidget, reason: '班表上的人在同一份名單');
    expect(find.byKey(const Key('staff-member-u-acct')), findsOneWidget);
    final acct = _texts(tester, find.byKey(const Key('staff-member-u-acct')));
    expect(acct, contains('林會計'));
    expect(acct, contains('會計'), reason: '自訂成員顯示稱呼');
    expect(acct, contains('不在班表上'));
    expect(acct, contains('多開：營收、進貨與成本、薪資、帳務'));
    expect(acct, contains('關掉：交接與提醒、訂位、庫存'));
    expect(find.textContaining('權限照「正職」預設'), findsWidgets, reason: '沒調過的人寫照身分');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('老闆點人 → 開關照身分預設；一按就存，標「已調整」，可以全部恢復', (tester) async {
    final repo = await _open(tester, 'owner@x', Role.owner);
    await _openPersonPerms(tester, 'f2');
    expect(find.byType(MemberPermsScreen), findsOneWidget);
    expect(_texts(tester, find.byKey(const Key('perm-status'))),
        contains('照「正職」的預設'));
    final sw = tester
        .widget<SwitchListTile>(find.byKey(const Key('perm-switch-schedule')));
    expect(sw.value, isFalse, reason: '正職預設不能排班');
    expect(sw.onChanged, isNotNull);

    await tester.tap(find.byKey(const Key('perm-switch-schedule')));
    await _settle(tester);
    expect(find.byKey(const Key('perm-adjusted-schedule')), findsOneWidget);
    expect(find.textContaining('可以排班、改班表'), findsWidgets);
    var members = (await tester.runAsync(() => repo.storeMembers('yc')))!;
    expect(
        members.firstWhere((m) => m.userId == 'u3').perms, {'schedule': true});

    // 再按一次回到預設：不留在已調整
    await tester.tap(find.byKey(const Key('perm-switch-schedule')));
    await _settle(tester);
    expect(find.byKey(const Key('perm-adjusted-schedule')), findsNothing);
    members = (await tester.runAsync(() => repo.storeMembers('yc')))!;
    expect(members.firstWhere((m) => m.userId == 'u3').perms, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('打開帳務，營收也一起開；關掉營收，帳務也一起關（Codex 2026-12-16）', (tester) async {
    final repo = await _open(tester, 'owner@x', Role.owner);
    await _openPersonPerms(tester, 'f2');
    await tester.tap(find.byKey(const Key('perm-switch-revenue')));
    await _settle(tester);
    var members = (await tester.runAsync(() => repo.storeMembers('yc')))!;
    expect(members.firstWhere((m) => m.userId == 'u3').perms, {'revenue': false});
    await tester.tap(find.byKey(const Key('perm-switch-accounts')));
    await _settle(tester);
    members = (await tester.runAsync(() => repo.storeMembers('yc')))!;
    expect(members.firstWhere((m) => m.userId == 'u3').perms, {'accounts': true}, reason: '營收回到正職預設的開著');
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('perm-switch-revenue'))).value, isTrue);
    await tester.tap(find.byKey(const Key('perm-switch-revenue')));
    await _settle(tester);
    members = (await tester.runAsync(() => repo.storeMembers('yc')))!;
    expect(members.firstWhere((m) => m.userId == 'u3').perms, {'revenue': false});
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('perm-switch-accounts'))).value, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('全部恢復成這個身分的預設；稱呼保留', (tester) async {
    final repo = await _open(tester, 'owner@x', Role.owner);
    await _openPerms(tester, 'u-acct');
    expect(find.byKey(const Key('perm-adjusted-revenue')), findsOneWidget);
    await tester.tap(find.byKey(const Key('perm-reset')));
    await _settle(tester);
    await tester.tap(find.text('恢復'));
    await _settle(tester);
    expect(find.byKey(const Key('perm-adjusted-revenue')), findsNothing);
    final m = (await tester.runAsync(() => repo.storeMembers('yc')))!
        .firstWhere((m) => m.userId == 'u-acct');
    expect(m.perms, isEmpty);
    expect(m.label, '會計');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('店長看得到開關但不能調；老闆自己不用調', (tester) async {
    await _open(tester, 'manager@x', Role.manager);
    await _openPerms(tester, 'u-acct');
    expect(_texts(tester, find.byKey(const Key('perm-status'))),
        contains('只有老闆能調整'));
    expect(
        tester
            .widget<SwitchListTile>(
                find.byKey(const Key('perm-switch-revenue')))
            .onChanged,
        isNull);
    expect(find.byKey(const Key('perm-reset')), findsNothing);
    expect(find.byKey(const Key('perm-label')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('邀請成員：老闆多一個「自訂」，填稱呼、套範本、調開關，邀請碼帶著稱呼', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 3600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = DemoRepository();
    await tester.runAsync(() => repo.signIn('owner@x', 'x'));
    final m = Membership(
        storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');
    await tester
        .pumpWidget(_wrap(repo, InviteScreen(current: m, ownerStores: [m])));
    await _settle(tester);
    expect(find.byKey(const Key('invite-custom-section')), findsNothing);
    await tester.tap(find.byKey(const Key('invite-role-custom')));
    await _settle(tester);
    expect(find.byKey(const Key('invite-custom-section')), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '小美');
    // 沒填稱呼：擋下來
    await tester.tap(find.text('產生邀請碼'));
    await _settle(tester);
    expect(find.textContaining('請填稱呼'), findsWidgets);
    await tester.tap(find.byKey(const Key('invite-preset-會計')));
    await _settle(tester);
    expect(
        tester
            .widget<TextField>(find.byKey(const Key('invite-custom-label')))
            .controller!
            .text,
        '會計');
    expect(
        tester
            .widget<SwitchListTile>(
                find.byKey(const Key('perm-switch-accounts')))
            .value,
        isTrue);
    expect(find.byKey(const Key('perm-adjusted-accounts')), findsOneWidget);
    await tester.tap(find.text('產生邀請碼'));
    await _settle(tester);
    expect(find.text('邀請碼已產生'), findsOneWidget);
    expect(
        tester
            .widget<SelectableText>(find.descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(SelectableText)))
            .data,
        matches(RegExp(r'^[A-Z0-9]{10}$')),
        reason: '10 碼，不帶「-」（老闆 2026-12-28）');
    final invites = (await tester.runAsync(() => repo.openInvites('yc')))!;
    expect(invites.first.label, '會計');
    expect(invites.first.shiftMode, 'none', reason: '自訂成員預設不排班');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('店長邀請時沒有「自訂」', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    await tester.runAsync(() => repo.signIn('manager@x', 'x'));
    final m = Membership(
        storeId: 'yc', storeName: '隱城', role: Role.manager, displayName: '示範');
    await tester
        .pumpWidget(_wrap(repo, InviteScreen(current: m, ownerStores: [m])));
    await _settle(tester);
    expect(find.byKey(const Key('invite-role-custom')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
