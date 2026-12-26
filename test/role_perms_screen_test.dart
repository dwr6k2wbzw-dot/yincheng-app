// 新增員工、邀請他用 App：身分下面直接是一排權限開關，可以只替這個人調，也可以設為這個身分的預設；
// 員工頁「各身分的預設權限」（老闆 2026-12-26，ops 0377）。兩家店、公版（--dart-define=SELF_SIGNUP=true）都跑
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/staff_add.dart';
import 'package:yincheng_ops/screens/member_perms_screen.dart';
import 'package:yincheng_ops/screens/members_screen.dart';
import 'package:yincheng_ops/screens/role_perms_screen.dart';
import 'package:yincheng_ops/screens/staff_add_screen.dart';
import 'package:yincheng_ops/screens/staff_screen.dart';
import 'package:yincheng_ops/theme.dart';

const saas = AppConfig.selfSignup;

class _Repo extends DemoRepository {
  bool fail = false; // 預設讀不到
  bool old = false; // 資料庫還沒更新（0377）
  bool plain = false; // 更舊的（0313 之前）：只回 11 塊開著還是關著
  String? forgets; // 這一塊存不下來（0364 之前的資料庫會把「完全不給看」當成沒調過）
  Object? saveError;
  final created = <(Role?, bool?, Perms?)>[];
  final invited = <(List<String>, Role, bool?, Perms?)>[];
  final custom = <Perms>[];
  final defaults = <(Role, Perms, bool, Perms?)>[];
  final perms = <Perms?>[];
  final reissued = <String>[];

  @override
  Future<String> reissueInvite(String inviteId) {
    reissued.add(inviteId);
    return super.reissueInvite(inviteId);
  }

  @override
  Future<List<RoleDefault>?> roleDefaults(String storeId) async {
    if (fail) throw Exception('message: 網路斷了,');
    return old ? null : super.roleDefaults(storeId);
  }

  @override
  Future<Perms> setRoleDefault(String storeId, Role role, Perms perms, {required bool everyone, Perms? expect}) async {
    if (saveError case final e?) throw e;
    defaults.add((role, perms, everyone, expect));
    return super.setRoleDefault(storeId, role, perms, everyone: everyone, expect: expect);
  }

  @override
  Future<StaffCreateResult> staffCreate(
      {required String fullName,
      required String kind,
      required List<String> stores,
      List<String> support = const [],
      Role? role,
      bool pin = true,
      bool? managerPayroll,
      Perms? perms}) {
    created.add((role, managerPayroll, perms));
    return super.staffCreate(
        fullName: fullName, kind: kind, stores: stores, support: support, role: role, pin: pin, managerPayroll: managerPayroll, perms: perms);
  }

  @override
  Future<String> createStaffInvite(List<String> storeIds, Role role, String name,
      {String mode = 'new', String? personId, bool? managerPayroll, Perms? perms}) {
    invited.add((storeIds, role, managerPayroll, perms));
    return super.createStaffInvite(storeIds, role, name, mode: mode, personId: personId, managerPayroll: managerPayroll, perms: perms);
  }

  @override
  Future<String> createCustomInvite(List<String> storeIds, String name, String label, Perms perms,
      {String mode = 'none', String? personId}) {
    custom.add(perms);
    return super.createCustomInvite(storeIds, name, label, perms, mode: mode, personId: personId);
  }

  @override
  Future<Map<String, bool>> setMemberPerms(String storeId, String userId, Perms? perms, {String? label, Perms? expect}) async {
    this.perms.add(perms);
    if (forgets != null) perms = {...?perms}..remove(forgets);
    final r = await super.setMemberPerms(storeId, userId, old ? perms ?? const {} : perms, label: label, expect: expect);
    return plain
        ? Map.of(r)
        : old
            ? SavedMemberPerms(Map.of(r), (r as SavedMemberPerms).stored) // 0377 之前沒有回 11 塊的樣子
            : r;
  }

  @override
  Future<List<MemberInfo>> storeMembers(String storeId) async => [
        for (final m in await super.storeMembers(storeId))
          old
              ? MemberInfo(
                  userId: m.userId, displayName: m.displayName, role: m.role, active: m.active, email: m.email,
                  perms: m.perms, effective: m.effective, label: m.label, kiosk: m.kiosk)
              : m,
      ];
}

Membership _me(Role r, {String id = 'yc', String name = '範例店'}) =>
    Membership(storeId: id, storeName: name, role: r, displayName: '示範');

Future<void> _settle(WidgetTester tester, [int times = 6]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<AppState> _pump(WidgetTester tester, _Repo repo, Widget child, {Role role = Role.owner, Size size = const Size(390, 2600)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() => repo.signIn(role == Role.owner ? 'owner@x' : 'manager@x', 'x'));
  final state = AppState(repo);
  await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(StorePalette.gold), home: child)));
  await _settle(tester);
  return state;
}

Future<void> _tap(WidgetTester tester, Finder f, [int times = 6]) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester, times);
}

Finder _k(String k) => find.byKey(Key(k));
SwitchListTile _sw(WidgetTester tester, String key) => tester.widget<SwitchListTile>(_k('perm-switch-$key'));
String _text(WidgetTester tester, Finder f) => tester
    .widgetList<Text>(find.descendant(of: f, matching: find.byType(Text), matchRoot: true))
    .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
    .join('\n');
Finder get _bar => _k('role-perm-diff');

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));
  // 登入前就要有：示範版登入會讀手機上的紀錄，沒有的話會一直等
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('新增員工', () {
    testWidgets('老闆：選身分，下面直接就是這個身分的 11 個開關，從這家店的預設開始', (tester) async {
      final repo = _Repo();
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        await repo.setRoleDefault('yc', Role.parttime, const {'docs': false}, everyone: true);
      });
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner)));
      for (final a in permAreas) {
        expect(_k('perm-switch-${a.key}'), findsOneWidget, reason: a.key);
      }
      expect(_sw(tester, 'stock').value, isTrue);
      expect(_sw(tester, 'docs').value, isFalse, reason: '老闆設的預設');
      expect(_sw(tester, 'revenue').value, isFalse);
      expect(_bar, findsNothing, reason: '沒調過就只有一顆新增');
      expect(_k('role-perm-default'), findsNothing);

      await _tap(tester, _k('staff-add-role-staff'));
      expect(_sw(tester, 'docs').value, isTrue, reason: '正職照正職的預設');
      expect(_sw(tester, 'revenue').value, !saas);
      if (saas) expect(find.text('只看昨天和今天'), findsNWidgets(2));
    });

    testWidgets('只替他調：標出來、下面寫只有他；換身分再回來還在；按恢復就沒了；照畫面上的送出', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']));
      await tester.enterText(_k('staff-add-name'), '小美');
      await _tap(tester, _k('perm-switch-revenue'));
      await _tap(tester, _k('perm-switch-stock'));
      expect(_text(tester, _k('perm-adjusted-revenue')), '跟預設不同');
      expect(_text(tester, _bar), allOf(contains('只有「小美」這樣，其他兼職不變'), contains('多開：營收；關掉：庫存')));
      await _tap(tester, _k('staff-add-role-staff'));
      expect(_bar, findsNothing);
      await _tap(tester, _k('staff-add-role-parttime'));
      expect(_sw(tester, 'revenue').value, isTrue);
      await _tap(tester, _k('role-perm-reset'));
      expect(_sw(tester, 'revenue').value, isFalse);
      expect(_bar, findsNothing);

      await _tap(tester, _k('perm-switch-purchases'));
      await _tap(tester, _k('staff-add-go'), 12);
      expect(repo.created.single.$1, Role.parttime);
      expect(repo.created.single.$2, isNull, reason: '薪資已經在開關裡，不另外送');
      final sent = repo.created.single.$3!;
      expect(sent.length, permAreas.length, reason: '照畫面上看到的 11 塊送');
      expect((sent['purchases'], sent['revenue'], sent['stock']), (true, false, true));
      expect(repo.defaults, isEmpty, reason: '只有他，沒有動到預設');
      final i = (await tester.runAsync(() => repo.openInvites('yc')))!.first;
      expect(i.perms, {'purchases': true});
      expect(find.text('新增好了'), findsOneWidget);
    });

    testWidgets('設為兼職的預設：先確認，寫清楚哪家店、改了什麼、現在的人一起改', (tester) async {
      final repo = _Repo()
        ..debugAddMember(MemberInfo(userId: 'u9', displayName: '工讀生', role: Role.parttime, active: true, email: 'p@demo'));
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']));
      await _tap(tester, _k('perm-switch-revenue'));
      expect(_text(tester, _k('role-perm-default')), '設為兼職的預設');
      await _tap(tester, _k('role-perm-default'));
      final dialog = _k('role-default-dialog');
      expect(dialog, findsOneWidget);
      expect(_text(tester, dialog), allOf(contains('設為兼職的預設？'), contains('範例店'), contains('多開：營收'), contains('現在的 1 位兼職也一起改')));
      // 先不要：什麼都沒存
      await _tap(tester, find.descendant(of: dialog, matching: find.text('取消')));
      expect(repo.defaults, isEmpty);
      expect(_sw(tester, 'revenue').value, isTrue, reason: '調好的還在');

      await _tap(tester, _k('role-perm-default'));
      await _tap(tester, _k('role-default-save'));
      final (role, perms, everyone, expect0) = repo.defaults.single;
      expect((role, everyone), (Role.parttime, true));
      expect(perms['revenue'], isTrue);
      expect(expect0!['revenue'], isFalse, reason: '帶著畫面上看到的舊預設，別台改過就擋');
      expect(_bar, findsNothing, reason: '現在就是預設了');
      expect(_k('perm-adjusted-revenue'), findsNothing);
      expect(find.textContaining('已設為兼職的預設'), findsOneWidget);
      final u9 = (await tester.runAsync(() => repo.storeMembers('yc')))!.firstWhere((m) => m.userId == 'u9');
      expect(u9.state!['revenue'], isTrue);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('設為預設，只有以後新增的：現在的人不動；沒有人的時候不用選', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']));
      await _tap(tester, _k('perm-switch-stock'));
      await _tap(tester, _k('role-perm-default'));
      expect(_k('role-default-new-only'), findsNothing, reason: '示範店沒有一般兼職，不用問');
      await _tap(tester, _k('role-default-save'));
      expect(repo.defaults.single.$3, isTrue);
      await tester.pump(const Duration(seconds: 5));

      await _tap(tester, _k('staff-add-role-staff'));
      await _tap(tester, _k('perm-switch-stock'));
      await _tap(tester, _k('role-perm-default'));
      await _tap(tester, _k('role-default-new-only'));
      await _tap(tester, _k('role-default-save'));
      expect((repo.defaults.last.$1, repo.defaults.last.$3), (Role.staff, false));
      final u3 = (await tester.runAsync(() => repo.storeMembers('yc')))!.firstWhere((m) => m.userId == 'u3');
      expect(u3.state!['stock'], isTrue);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('別台剛改過預設：不存，換成最新的', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']));
      await _tap(tester, _k('perm-switch-stock'));
      await tester.runAsync(() => DemoRepositoryAccess(repo).change());
      await _tap(tester, _k('role-perm-default'));
      await _tap(tester, _k('role-default-save'));
      expect(_k('stale-write'), findsOneWidget);
      await _tap(tester, _k('stale-write-reload'));
      expect(_sw(tester, 'docs').value, isFalse, reason: '別台改的');
      expect(_sw(tester, 'stock').value, isTrue, reason: '剛剛調的要再調一次');
      expect(_bar, findsNothing);
    });

    testWidgets('店長新增：沒有開關，一句話寫照老闆的預設看得到什麼；不送開關', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.manager), takenNames: const ['別人']), role: Role.manager);
      expect(_k('perm-switch-stock'), findsNothing);
      expect(_text(tester, _k('staff-add-role-note')), allOf(contains('看得到交接與提醒、訂位、庫存'), contains('只有老闆能調')));
      await tester.enterText(_k('staff-add-name'), '小美');
      await _tap(tester, _k('staff-add-go'), 12);
      expect(repo.created.single.$3, isNull);
    });

    testWidgets('自訂：從這家店兼職的預設開始，範本照原本的，送完整 11 塊；沒有「設為預設」', (tester) async {
      final repo = _Repo();
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        await repo.setRoleDefault('yc', Role.parttime, const {'docs': false}, everyone: true);
      });
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']), size: const Size(390, 3000));
      await _tap(tester, _k('staff-add-role-custom'));
      expect(_sw(tester, 'docs').value, isFalse);
      expect(_k('perm-adjusted-docs'), findsNothing, reason: '跟這家店的兼職一樣');
      await _tap(tester, _k('staff-add-preset-外場主管'));
      expect(_sw(tester, 'schedule').value, isTrue);
      expect(_sw(tester, 'docs').value, isTrue, reason: '範本是整組的樣子，不跟著這家店的預設變');
      expect(_k('perm-adjusted-docs'), findsOneWidget);
      expect(_k('role-perm-default'), findsNothing);
      await _tap(tester, _k('staff-add-preset-reset'));
      expect(_sw(tester, 'schedule').value, isFalse);
      expect(_sw(tester, 'docs').value, isFalse);
      await _tap(tester, _k('perm-switch-accounts'));
      await tester.enterText(_k('staff-add-name'), '小會');
      await tester.enterText(_k('staff-add-custom-label'), '會計');
      await _tap(tester, _k('staff-add-go'), 12);
      final sent = repo.custom.single;
      expect(sent.length, permAreas.length);
      expect((sent['accounts'], sent['revenue'], sent['docs'], sent['stock']), (true, true, false, true));
    });

    testWidgets('讀不到預設：寫原因、可以重試；照樣能新增，公版選店長照舊問薪水', (tester) async {
      final repo = _Repo()..fail = true;
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']));
      expect(_k('perm-switch-stock'), findsNothing);
      expect(find.textContaining('網路斷了'), findsOneWidget);
      await _tap(tester, _k('staff-add-role-manager'));
      expect(_k('staff-add-payroll'), saas ? findsOneWidget : findsNothing);
      repo.fail = false;
      await _tap(tester, _k('role-perm-retry'));
      expect(_k('perm-switch-stock'), findsOneWidget);
      expect(_k('staff-add-payroll'), findsNothing, reason: '薪資就在開關裡');

      final old = _Repo()..old = true;
      await _pump(tester, old, StaffAddScreen(key: UniqueKey(), current: _me(Role.owner), takenNames: const ['別人']));
      expect(_k('perm-switch-stock'), findsNothing);
      expect(_k('role-perm-retry'), findsNothing, reason: '資料庫還沒更新：跟以前一樣，不嚇人');
      await tester.enterText(_k('staff-add-name'), '小美');
      await _tap(tester, _k('staff-add-role-manager'));
      await _tap(tester, _k('staff-add-go'), 12);
      expect(old.created.single, (Role.manager, saas ? false : null, null));
    });

    testWidgets('窄手機、鍵盤打開：調過開關，新增和設為預設都還看得到、按得到', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']), size: const Size(320, 640));
      await _tap(tester, _k('perm-switch-stock'));
      await tester.drag(find.byType(ListView).first, const Offset(0, 2000)); // 名字在最上面
      await _settle(tester);
      await tester.enterText(_k('staff-add-name'), '名字很長的一位新同事');
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await _settle(tester);
      expect(tester.takeException(), isNull);
      for (final k in ['staff-add-go', 'role-perm-default']) {
        final r = tester.getRect(_k(k));
        expect(r.bottom, lessThanOrEqualTo(640 - 280), reason: k);
        expect(r.height, greaterThanOrEqualTo(44), reason: k);
        expect(r.left >= 0 && r.right <= 320, isTrue, reason: k);
      }
    });

    testWidgets('調過開關還沒新增就離開：先問', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, Builder(builder: (c) => Scaffold(
          body: TextButton(
              onPressed: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => StaffAddScreen(current: _me(Role.owner)))),
              child: const Text('打開')))));
      await _tap(tester, find.text('打開'));
      await _tap(tester, find.byType(BackButton));
      expect(find.byType(StaffAddScreen), findsNothing, reason: '沒動過就直接離開');
      await _tap(tester, find.text('打開'));
      await _tap(tester, _k('perm-switch-stock'));
      await _tap(tester, find.byType(BackButton));
      expect(find.text('還沒儲存，要離開嗎？'), findsOneWidget);
    });
  });

  group('公版：正職的營收、進貨關著分兩種', () {
    testWidgets('關掉先是只看昨天和今天，再選完全不給看', (tester) async {
      if (!saas) return;
      final repo = _Repo();
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        await repo.setRoleDefault('yc', Role.staff, const {'revenue': true, 'purchases': true}, everyone: true);
      });
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']));
      await _tap(tester, _k('staff-add-role-staff'));
      expect(_k('perm-recent-revenue'), findsNothing);
      await _tap(tester, _k('perm-switch-revenue'));
      expect(_text(tester, _bar), contains('只看昨天和今天：營收'));
      await _tap(tester, _k('perm-none-revenue'));
      expect(_text(tester, _bar), contains('關掉：營收'));
      await tester.enterText(_k('staff-add-name'), '小美');
      await _tap(tester, _k('staff-add-go'), 12);
      expect(repo.created.single.$3!['revenue'], isFalse);
      // 設成預設時講清楚 LINE 群組跟著變
      await _pump(tester, repo, StaffAddScreen(key: UniqueKey(), current: _me(Role.owner), takenNames: const ['別人']));
      await _tap(tester, _k('staff-add-role-staff'));
      await _tap(tester, _k('perm-switch-purchases'));
      await _tap(tester, _k('role-perm-default'));
      expect(_text(tester, _k('role-default-dialog')), contains('LINE 群組裡就問不到營業額、進貨了'));
    });

    testWidgets('公版選店長、老闆還沒設過預設：薪資從關開始，標出來', (tester) async {
      if (!saas) return;
      final repo = _Repo();
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']));
      await _tap(tester, _k('staff-add-role-manager'));
      expect(_sw(tester, 'payroll').value, isFalse);
      expect(_text(tester, _bar), contains('關掉：薪資'));
      await tester.enterText(_k('staff-add-name'), '小陳');
      await _tap(tester, _k('staff-add-go'), 12);
      expect(repo.created.single.$3!['payroll'], isFalse);
    });
  });

  group('邀請他用 App', () {
    testWidgets('同一套：身分下面有開關，照畫面上的送；選了別家店就各店照自己的預設', (tester) async {
      final repo = _Repo();
      final me = _me(Role.owner), other = _me(Role.owner, id: 'xc', name: '範例二店');
      await _pump(tester, repo, InviteScreen(current: me, ownerStores: [me, other]), size: const Size(390, 3400));
      expect(_k('perm-switch-stock'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '小陳');
      await _tap(tester, _k('invite-role-staff'));
      await _tap(tester, _k('perm-switch-schedule'));
      expect(_text(tester, _bar), contains('只有「小陳」這樣，其他正職不變'));
      await _tap(tester, find.text('範例二店'));
      expect(_k('perm-switch-stock'), findsNothing);
      expect(find.textContaining('每家店照自己的預設'), findsOneWidget);
      expect(_bar, findsNothing);
      await _tap(tester, find.text('範例二店'));
      expect(_sw(tester, 'schedule').value, isTrue, reason: '調好的還在');
      await _tap(tester, find.text('產生邀請碼'));
      final (stores, role, payroll, perms) = repo.invited.single;
      expect(stores, ['yc']);
      expect((role, payroll), (Role.staff, null));
      expect((perms!['schedule'], perms['stock']), (true, true));
    });
  });

  group('員工頁：各身分的預設權限', () {
    testWidgets('老闆有一列，點進去切身分、改、儲存；店長沒有', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, StaffScreen(membership: _me(Role.owner)), size: const Size(1200, 3000));
      expect(_k('staff-money-switch'), findsNothing, reason: '原本兩顆全店開關換成這一頁');
      expect(_k('staff-payroll-switch'), findsNothing);
      await _tap(tester, _k('staff-role-defaults'));
      expect(find.byType(RolePermsScreen), findsOneWidget);
      expect(_k('role-default-go'), findsNothing, reason: '沒改就不用存');
      await _tap(tester, _k('role-default-tab-staff'));
      await _tap(tester, _k('perm-switch-docs'));
      expect(_text(tester, _bar), allOf(contains('還沒儲存'), contains('關掉：${permArea('docs')!.title}')));
      await _tap(tester, _k('role-default-tab-manager'));
      expect(_bar, findsNothing);
      await _tap(tester, _k('perm-switch-payroll'));
      await _tap(tester, _k('role-default-go'));
      expect(_text(tester, _k('role-default-dialog')), contains('現在的 1 位店長也一起改'));
      await _tap(tester, _k('role-default-save'));
      expect((repo.defaults.single.$1, repo.defaults.single.$2['payroll']), (Role.manager, false));
      await tester.pump(const Duration(seconds: 5));
      // 正職還沒存：離開先問
      await _tap(tester, find.byType(BackButton));
      expect(find.text('還沒儲存，要離開嗎？'), findsOneWidget);
      await _tap(tester, _k('unsaved-stay'));
      await _tap(tester, _k('role-default-tab-staff'));
      expect(_sw(tester, 'docs').value, isFalse);
      await _tap(tester, _k('role-default-go'));
      await _tap(tester, _k('role-default-save'));
      expect(repo.defaults.last.$1, Role.staff);
      await tester.pump(const Duration(seconds: 5));
      // 恢復成一開始的樣子
      await _tap(tester, _k('role-default-builtin'));
      expect(_sw(tester, 'docs').value, isTrue);
      expect(_text(tester, _bar), contains('多開：${permArea('docs')!.title}'));

      final mgr = _Repo();
      await _pump(tester, mgr, StaffScreen(key: UniqueKey(), membership: _me(Role.manager)), role: Role.manager, size: const Size(1200, 3000));
      expect(_k('staff-role-defaults'), findsNothing);
    });

    testWidgets('名單、權限頁跟這家店的預設比：照預設的不算調過；恢復回到預設', (tester) async {
      final repo = _Repo();
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        await repo.setRoleDefault('yc', Role.staff, const {'docs': false}, everyone: true);
      });
      await _pump(tester, repo, StaffScreen(membership: _me(Role.owner)), size: const Size(1200, 3000));
      expect(_text(tester, _k('staff-member-perm-u3')), '權限照「正職」預設');
      await _tap(tester, _k('staff-person-f2'));
      await _tap(tester, _k('staff-sheet-perms'));
      expect(find.byType(MemberPermsScreen), findsOneWidget);
      expect(_text(tester, _k('perm-status')), contains('照「正職」的預設'));
      expect(_sw(tester, 'docs').value, isFalse);
      expect(_k('perm-adjusted-docs'), findsNothing);
      expect(_k('perm-reset'), findsNothing);
      await _tap(tester, _k('perm-switch-docs'));
      expect(_k('perm-adjusted-docs'), findsOneWidget, reason: '跟這家店的預設不一樣了');
      await _tap(tester, _k('perm-switch-stock'));
      expect(_text(tester, _k('perm-status')), contains('調過 2 項'));
      await _tap(tester, _k('perm-reset'));
      await _tap(tester, find.text('恢復'));
      expect(repo.perms.last, isNull, reason: '恢復＝照這家店的預設');
      expect(_sw(tester, 'docs').value, isFalse);
      expect(_sw(tester, 'stock').value, isTrue);
      expect(_text(tester, _k('perm-status')), contains('照「正職」的預設'));
    });

    for (final plain in [false, true]) {
      testWidgets('資料庫還沒更新${plain ? '（更舊的，只回開著還是關著）' : ''}：調一個、全部恢復，畫面照存好的結果（Codex #558）', (tester) async {
        final repo = _Repo()
          ..old = true
          ..plain = plain;
        await tester.runAsync(() async {
          await repo.signIn('owner@x', 'x');
          await repo.setMemberPerms('yc', 'u3', const {'docs': false});
        });
        await _pump(tester, repo, StaffScreen(membership: _me(Role.owner)), size: const Size(1200, 3000));
        expect(_k('staff-role-defaults'), findsNothing);
        await _tap(tester, _k('staff-person-f2'));
        await _tap(tester, _k('staff-sheet-perms'));
        expect(_sw(tester, 'docs').value, isFalse);
        expect(_text(tester, _k('perm-status')), contains('調過 1 項'));
        await _tap(tester, _k('perm-reset'));
        await _tap(tester, find.text('恢復'));
        expect(_sw(tester, 'docs').value, isTrue, reason: '存好了，畫面要跟著回來');
        expect(_k('perm-adjusted-docs'), findsNothing);
        expect(_text(tester, _k('perm-status')), contains('照「正職」的預設'));
        await _tap(tester, _k('perm-switch-stock'));
        expect(_sw(tester, 'stock').value, isFalse);
        expect(_text(tester, _k('perm-status')), contains('調過 1 項'));
        // 再調一個：上一個照樣帶著，不會蓋掉
        await _tap(tester, _k('perm-switch-handover'));
        expect(repo.perms.last, {'stock': false, 'handover': false});
        expect(_text(tester, _k('perm-status')), contains('調過 2 項'));
      });
    }

    testWidgets('存好的跟按的不一樣：照實說，不寫已儲存（舊的資料庫留不住這一塊；Codex #558）', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, StaffScreen(membership: _me(Role.owner)), size: const Size(1200, 3000));
      await _tap(tester, _k('staff-person-f2'));
      await _tap(tester, _k('staff-sheet-perms'));
      final key = saas ? 'perm-none-revenue' : 'perm-switch-docs';
      repo.forgets = saas ? 'revenue' : 'docs';
      await _tap(tester, _k(key));
      expect(find.text('系統正在更新，請過幾分鐘再試一次'), findsOneWidget);
      expect(find.textContaining('已儲存'), findsNothing, reason: '他其實還看得到，不能寫收好了');
      await tester.pump(const Duration(seconds: 8));
      repo.forgets = null;
      await _tap(tester, _k(key));
      expect(find.textContaining('已儲存'), findsOneWidget);
    });

    testWidgets('資料庫還沒更新、這家店的店長看不到薪資：沒調過的店長不會被標成調過', (tester) async {
      final repo = _Repo()..old = true;
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        await repo.setRoleDefault('yc', Role.manager, const {'payroll': false}, everyone: true); // 等於把全店開關關掉
      });
      await _pump(tester, repo, StaffScreen(membership: _me(Role.owner)), size: const Size(1200, 3000));
      await _tap(tester, _k('staff-person-p1'));
      await _tap(tester, _k('staff-sheet-perms'));
      expect(_sw(tester, 'payroll').value, isFalse);
      expect(_text(tester, _k('perm-status')), contains('照「店長」的預設'));
    });

    testWidgets('重發邀請碼：同一張換一組碼，開關照原本那張（ops 0377 invite_reissue）', (tester) async {
      final repo = _Repo();
      late String old;
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        await repo.setRoleDefault('yc', Role.parttime, const {'docs': false}, everyone: true);
        final base = (await repo.roleDefaults('yc'))!.first.base;
        await repo.createStaffInvite(['yc'], Role.parttime, '調過的', perms: {...base, 'docs': true, 'revenue': true});
        old = (await repo.openInvites('yc')).first.id;
      });
      repo.invited.clear();
      await _pump(tester, repo, StaffScreen(membership: _me(Role.owner)), size: const Size(1200, 3000));
      await _tap(tester, find.text('重發').first);
      await _tap(tester, find.widgetWithText(FilledButton, '重發'));
      expect(repo.reissued, [old]);
      expect(repo.invited, isEmpty, reason: '不再自己產生新的、再取消舊的');
      await _tap(tester, find.text('完成'));
      final now = (await tester.runAsync(() => repo.openInvites('yc')))!.where((i) => i.displayName == '調過的').single;
      expect(now.id, isNot(old));
      expect(now.perms, {'revenue': true}, reason: '這家店的預設關著文件庫，他是打開的，不能掉');
    });

    testWidgets('店長重發自己發的：老闆改過預設、選「只有以後新增的」，那張照原本，不會多給（Codex #558）', (tester) async {
      final repo = _Repo();
      await tester.runAsync(() async {
        await repo.signIn('manager@x', 'x');
        await repo.createStaffInvite(['yc'], Role.parttime, '店長邀的');
        await repo.signIn('owner@x', 'x');
        await repo.setRoleDefault('yc', Role.parttime, const {'revenue': true}, everyone: false);
      });
      await _pump(tester, repo, StaffScreen(membership: _me(Role.manager)), role: Role.manager, size: const Size(1200, 3000));
      await _tap(tester, find.text('重發').first);
      await _tap(tester, find.widgetWithText(FilledButton, '重發'));
      final i = (await tester.runAsync(() => repo.openInvites('yc')))!.where((i) => i.displayName == '店長邀的').single;
      expect(i.perms['revenue'] ?? false, isFalse, reason: '他原本看不到營收');
    });
  });
}

/// 另一台裝置剛改過（不經過這支測試的紀錄）
class DemoRepositoryAccess {
  DemoRepositoryAccess(this.repo);
  final _Repo repo;
  Future<void> change() async {
    await repo.setRoleDefault('yc', Role.parttime, const {'docs': false}, everyone: true);
    repo.defaults.clear();
  }
}
