// 新增員工、邀請他用 App：身分下面直接是一排權限開關，可以只替這個人調，也可以設為這個身分的預設；
// 員工頁「各身分的預設權限」（老闆 2026-12-26，ops 0377）。兩家店、公版（--dart-define=SELF_SIGNUP=true）都跑
@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:excel/excel.dart' show Excel;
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
import 'package:yincheng_ops/screens/attendance_setup_screen.dart';
import 'package:yincheng_ops/screens/export_center_screen.dart';
import 'package:yincheng_ops/screens/home_shell.dart';
import 'package:yincheng_ops/screens/line_hub_screen.dart';
import 'package:yincheng_ops/screens/member_perms_screen.dart';
import 'package:yincheng_ops/screens/members_screen.dart';
import 'package:yincheng_ops/screens/payables_screen.dart';
import 'package:yincheng_ops/screens/role_perms_screen.dart';
import 'package:yincheng_ops/screens/settings_screen.dart';
import 'package:yincheng_ops/screens/shift_people_screen.dart';
import 'package:yincheng_ops/screens/staff_add_screen.dart';
import 'package:yincheng_ops/screens/staff_screen.dart';
import 'package:yincheng_ops/screens/store_ledger_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/common.dart';

import 'vendor_tick_helper.dart';

const saas = AppConfig.selfSignup;

class _Repo extends DemoRepository {
  Completer<void>? waitDefaults;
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

  Completer<void>? waitLine;
  final lineSaves = <bool>[];

  @override
  Future<LineGroupMoney> saveLineGroupMoney(String storeId, bool on, {required String? version}) async {
    lineSaves.add(on);
    if (waitLine case final gate?) await gate.future;
    if (saveError case final e?) throw e;
    return super.saveLineGroupMoney(storeId, on, version: version);
  }

  @override
  Future<String> reissueInvite(String inviteId) {
    reissued.add(inviteId);
    return super.reissueInvite(inviteId);
  }

  @override
  Future<List<RoleDefault>?> roleDefaults(String storeId) async {
    if (waitDefaults case final gate?) await gate.future;
    if (fail) throw Exception('message: 網路斷了,');
    return old ? null : super.roleDefaults(storeId);
  }

  @override
  Future<SavedRoleDefault> setRoleDefault(String storeId, Role role, Perms perms, {required bool everyone, Perms? expect}) async {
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

/// 公版正職的營收、進貨是三選一：現在選的是哪一個（all 全部、recent 只看昨天和今天、none 完全不給看）
String _choice(WidgetTester tester, String key) =>
    ['all', 'recent', 'none'].singleWhere((v) => tester.widget<SelectChip>(_k('perm-$v-$key')).selected);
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
      if (!saas) return expect(_sw(tester, 'revenue').value, isTrue);
      // 公版正職的營收、進貨有三種：直接三選一，不用看灰色開關猜（GPT 驗收 RP26-10）
      for (final k in ['revenue', 'purchases']) {
        expect(_k('perm-switch-$k'), findsNothing);
        expect(_choice(tester, k), 'recent');
      }
    });

    testWidgets('只替他調：標出來、下面寫只有他；換身分再回來還在；按恢復就沒了；照畫面上的送出', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']));
      await tester.enterText(_k('staff-add-name'), '小美');
      await _tap(tester, _k('perm-switch-revenue'));
      await _tap(tester, _k('perm-switch-stock'));
      expect(_text(tester, _k('perm-adjusted-revenue')), '跟預設不同');
      expect(_text(tester, _bar), allOf(contains('只有他這樣，其他兼職不變'), contains('多開：營收；關掉：庫存')));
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
      expect(_text(tester, _k('staff-add-adjusted')), '只有他這樣，其他兼職不變\n多開：進貨與成本', reason: '存好了再看一次替他調了什麼（RP26-07）');
      expect((i.shiftMode, i.shiftPersonId != null), ('person', true), reason: '加入後就是剛建的這一位');
    });

    testWidgets('照預設新增：結果頁不用多寫權限', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']));
      await tester.enterText(_k('staff-add-name'), '小美');
      await _tap(tester, _k('staff-add-go'), 12);
      expect(find.text('新增好了'), findsOneWidget);
      expect(_k('staff-add-adjusted'), findsNothing);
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

    testWidgets('設為預設：邀請了還沒加入的也寫出來，一起改或不動都照選的（RP26-02）', (tester) async {
      final repo = _Repo();
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        await repo.createStaffInvite(['yc'], Role.parttime, '等加入的');
        await repo.createCustomInvite(['yc'], '等加入的會計', '會計', const {'revenue': true});
      });
      Future<bool?> revenue() async =>
          (await tester.runAsync(() => repo.openInvites('yc')))!.firstWhere((i) => i.displayName == '等加入的').perms['revenue'];
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']));
      await _tap(tester, _k('perm-switch-revenue'));
      await _tap(tester, _k('role-perm-default'));
      final dialog = _k('role-default-dialog');
      expect(_text(tester, dialog), allOf(contains('邀請了還沒加入的 1 位也一起改'), contains('邀請了還沒加入的 1 位維持原本的')),
          reason: '沒有在職的兼職也要問；自訂身分的不算');
      await _tap(tester, _k('role-default-new-only'));
      await _tap(tester, _k('role-default-save'));
      expect(await revenue(), isNull, reason: '選只有以後新增的：發出去的那張不動');
      await tester.pump(const Duration(seconds: 5));

      repo.debugAddMember(MemberInfo(userId: 'u9', displayName: '工讀生', role: Role.parttime, active: true, email: 'p@demo'));
      await _pump(tester, repo, StaffAddScreen(key: UniqueKey(), current: _me(Role.owner), takenNames: const ['別人']));
      await _tap(tester, _k('perm-switch-purchases'));
      await _tap(tester, _k('role-perm-default'));
      expect(_text(tester, dialog), contains('現在的 1 位兼職、邀請了還沒加入的 1 位也一起改'));
      await _tap(tester, _k('role-default-save'));
      expect(find.text('已設為兼職的預設，現在的 1 位兼職、邀請了還沒加入的 1 位也改好了'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('一起改，但有人的營收是單獨關掉的：帳務沒有跟著打開，存完講是哪一位（RP26-05）', (tester) async {
      final repo = _Repo();
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        await repo.setMemberPerms('yc', 'u3', const {'revenue': false});
      });
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']));
      await _tap(tester, _k('staff-add-role-staff'));
      await _tap(tester, _k('perm-switch-accounts'));
      await _tap(tester, _k('role-perm-default'));
      await _tap(tester, _k('role-default-save'));
      expect(_text(tester, _k('role-default-kept')), allOf(contains('已設為正職的預設'), contains('張哲瑋'), contains('維持原樣')));
      expect(_bar, findsNothing, reason: '後面那一頁已經是存好的樣子');
      final u3 = (await tester.runAsync(() => repo.storeMembers('yc')))!.firstWhere((m) => m.userId == 'u3');
      expect((u3.state!['revenue'], u3.state!['accounts']), (false, false));
      await _tap(tester, find.text('知道了'));
      expect(_k('role-default-kept'), findsNothing);
      expect(_bar, findsNothing);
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
      await _tap(tester, _k('staff-add-role-staff'));
      await _tap(tester, find.byType(BackButton));
      expect(find.byType(StaffAddScreen), findsNothing, reason: '只是點別的身分看看，沒有東西會不見');
      await _tap(tester, find.text('打開'));
      await _tap(tester, _k('perm-switch-stock'));
      await _tap(tester, find.byType(BackButton));
      expect(find.text('還沒新增這位員工，要離開嗎？'), findsOneWidget);
      expect(find.textContaining('預設會留著'), findsNothing);
      await _tap(tester, _k('unsaved-stay'));

      // 設成預設就存好了：沒填名字就直接離開，不說「還沒儲存」（RP26-06）
      await _tap(tester, _k('role-perm-default'));
      await _tap(tester, _k('role-default-save'));
      await tester.pump(const Duration(seconds: 5));
      await _tap(tester, find.byType(BackButton));
      expect(find.byType(StaffAddScreen), findsNothing);

      // 填了名字：問的是這位員工，並說預設已經存好
      await _tap(tester, find.text('打開'));
      await tester.enterText(_k('staff-add-name'), '小美');
      await _tap(tester, _k('perm-switch-docs'));
      await _tap(tester, _k('role-perm-default'));
      await _tap(tester, _k('role-default-save'));
      await tester.pump(const Duration(seconds: 5));
      await _tap(tester, find.byType(BackButton));
      expect(find.text('還沒新增這位員工，要離開嗎？'), findsOneWidget);
      expect(find.textContaining('已經設好的預設會留著'), findsOneWidget);
    });
  });

  group('公版：正職的營收、進貨三選一', () {
    testWidgets('全部、只看昨天和今天、完全不給看：選哪個就是哪個，帳務跟著營收', (tester) async {
      if (!saas) return;
      final repo = _Repo();
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        await repo.setRoleDefault('yc', Role.staff, const {'revenue': true, 'purchases': true}, everyone: true);
      });
      await _pump(tester, repo, StaffAddScreen(current: _me(Role.owner), takenNames: const ['別人']));
      await _tap(tester, _k('staff-add-role-staff'));
      expect(_choice(tester, 'revenue'), 'all');
      await _tap(tester, _k('perm-recent-revenue'));
      expect(_text(tester, _bar), contains('只看昨天和今天：營收'));
      await _tap(tester, _k('perm-switch-accounts'));
      expect(_choice(tester, 'revenue'), 'all', reason: '帳務要用到營收，一起打開');
      await _tap(tester, _k('perm-none-revenue'));
      expect(_text(tester, _bar), contains('關掉：營收'));
      expect(_sw(tester, 'accounts').value, isFalse);
      await tester.enterText(_k('staff-add-name'), '小美');
      await _tap(tester, _k('staff-add-go'), 12);
      expect(repo.created.single.$3!['revenue'], isFalse);
      // LINE 群組自己一個開關（ops 0383）：關掉正職的進貨，群組不會跟著關，要講
      await _pump(tester, repo, StaffAddScreen(key: UniqueKey(), current: _me(Role.owner), takenNames: const ['別人']));
      await _tap(tester, _k('staff-add-role-staff'));
      await _tap(tester, _k('perm-recent-purchases'));
      await _tap(tester, _k('role-perm-default'));
      expect(_text(tester, _k('role-default-dialog')), contains('LINE 群組不會跟著關'));
    });

    testWidgets('LINE 群組看營業額、進貨自己一個開關：預設關，正職看得到營收也不會跟著開（ops 0383）', (tester) async {
      if (!saas) return;
      final repo = _Repo();
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        await repo.setRoleDefault('yc', Role.staff, const {'revenue': true, 'purchases': true}, everyone: true);
      });
      await _pump(tester, repo, LineHubScreen(membership: _me(Role.owner)));
      SwitchListTile sw() => tester.widget<SwitchListTile>(_k('line-group-money'));
      String scope() => _text(tester, _k('line-group-scope'));
      expect(sw().value, isFalse);
      expect(scope(), contains('營業額、成本、客人電話、廠商帳號只回答老闆、店長的私訊'));

      // 存好之前再按一次不算
      final gate = repo.waitLine = Completer<void>();
      await _tap(tester, _k('line-group-money'));
      await _tap(tester, _k('line-group-money'));
      expect(sw().value, isTrue);
      expect(repo.lineSaves, [true]);
      gate.complete();
      await _settle(tester);
      expect(sw().value, isTrue);
      expect(scope(), contains('庫存、營業額、進貨。'));
      final saved = (await tester.runAsync(() => repo.lineGroupMoney('yc')))!;
      expect(saved.on, isTrue);

      // 存失敗：開關跳回原本的，不會看起來關掉了、其實還開著
      await tester.pump(const Duration(seconds: 5)); // 上一則提示收掉，下一則才會出來
      await _settle(tester);
      repo.waitLine = null;
      repo.saveError = Exception('message: 網路斷了,');
      await _tap(tester, _k('line-group-money'));
      expect(sw().value, isTrue);
      expect(find.textContaining('網路斷了'), findsOneWidget);
      repo.saveError = null;
      await tester.pump(const Duration(seconds: 5));
      await _settle(tester);

      // 別台剛關掉、又打開過：這台帶的是舊的版本，不存，換成現在的（Codex #565）
      await tester.runAsync(() async {
        final off = await repo.saveLineGroupMoney('yc', false, version: saved.version);
        await repo.saveLineGroupMoney('yc', true, version: off.version);
      });
      await _tap(tester, _k('line-group-money'));
      expect(sw().value, isTrue);
      expect(find.textContaining('剛剛有人改過設定，這次沒有存，請再按一次'), findsOneWidget);
      await _tap(tester, _k('line-group-money'));
      expect(sw().value, isFalse, reason: '再按一次就是照最新的存');
      expect((await tester.runAsync(() => repo.lineGroupMoney('yc')))!.on, isFalse);
      await tester.pumpWidget(const SizedBox());

      // 店長沒有這個開關
      await _pump(tester, repo, LineHubScreen(membership: _me(Role.manager)), role: Role.manager);
      expect(_k('line-group-money'), findsNothing);
      expect(_k('line-group-scope'), findsNothing);
      await tester.pumpWidget(const SizedBox());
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
      expect(_text(tester, _bar), contains('只有他這樣，其他正職不變'));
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

    testWidgets('邀請過、還沒加入的人：點他可以重發，或從之前那張的身分、權限改起重新邀請；只留一組碼（GPT 複驗 RP26B）', (tester) async {
      final repo = _Repo();
      late ShiftPerson p;
      Future<List<MemberInvite>> his() async =>
          [for (final i in (await tester.runAsync(() => repo.openInvites('yc')))!) if (i.shiftPersonId == p.id) i];
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        p = (await repo.shiftMonth('yc', DateTime.now())).people.firstWhere((p) => p.userId == null && !p.isFull);
        final base = (await repo.roleDefaults('yc'))!.firstWhere((d) => d.role == Role.staff).base;
        await repo.createStaffInvite(['yc'], Role.staff, p.label, mode: 'person', personId: p.id, perms: {...base, 'payroll': true, 'stock': false});
      });
      final first = (await his()).single.id;
      repo.invited.clear();
      await _pump(tester, repo, StaffScreen(membership: _me(Role.owner)), size: const Size(1200, 3000));
      await _tap(tester, _k('staff-person-${p.id}'));
      expect(find.text('邀請他用 App'), findsNothing, reason: '不會再多發一張');
      expect(_text(tester, _k('staff-sheet-reissue')), contains('身分、權限不變'));
      await _tap(tester, _k('staff-sheet-invite'));
      expect(find.byType(InviteScreen), findsOneWidget);
      expect(find.textContaining('之前那組馬上不能用'), findsOneWidget);
      expect(tester.widget<ChoiceChip>(_k('invite-role-staff')).selected, isTrue, reason: '從之前那張的身分開始，不是班表上的兼職');
      expect(find.textContaining('先照之前那張邀請'), findsOneWidget);
      await _tap(tester, _k('invite-role-manager'));
      expect(find.textContaining('先照這家店店長的預設'), findsOneWidget, reason: '換一個身分就是照預設');
      await _tap(tester, _k('invite-role-staff'));
      expect((_sw(tester, 'payroll').value, _sw(tester, 'stock').value), (true, false), reason: '之前替他調的還在，不會默默換回預設');
      await _tap(tester, _k('perm-switch-payroll'));
      await _tap(tester, find.text('產生邀請碼'));
      await _tap(tester, find.text('完成'));
      expect(repo.invited.single.$4!['payroll'], isFalse);
      expect([for (final i in await his()) (i.id == first, i.perms['payroll'] ?? false, i.perms['stock'])], [(false, false, false)],
          reason: '只剩新的那張，薪資收回了');
      // 重發：同一張的權限，換一組碼
      await _tap(tester, _k('staff-person-${p.id}'));
      await _tap(tester, _k('staff-sheet-reissue'));
      await _tap(tester, find.widgetWithText(FilledButton, '重發'));
      await _tap(tester, find.text('完成'));
      expect([for (final i in await his()) i.perms['stock']], [false]);

      // 店長：老闆發的不能換掉
      await _pump(tester, repo, StaffScreen(key: UniqueKey(), membership: _me(Role.manager)), role: Role.manager, size: const Size(1200, 3000));
      await _tap(tester, _k('staff-person-${p.id}'));
      expect(find.textContaining('要重發請找老闆'), findsOneWidget);
      expect((_k('staff-sheet-reissue').evaluate().length, _k('staff-sheet-invite').evaluate().length), (0, 0));
    });

    testWidgets('自訂身分的邀請：重新邀請也從原本的稱呼、開關開始', (tester) async {
      final repo = _Repo();
      late ShiftPerson p;
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        p = (await repo.shiftMonth('yc', DateTime.now())).people.firstWhere((p) => p.userId == null);
        final base = (await repo.roleDefaults('yc'))!.firstWhere((d) => d.role == Role.parttime).base;
        await repo.createCustomInvite(['yc'], p.label, '外場', {...base, 'schedule': true}, mode: 'person', personId: p.id);
      });
      await _pump(tester, repo, StaffScreen(membership: _me(Role.owner)), size: const Size(1200, 3400));
      await _tap(tester, _k('staff-person-${p.id}'));
      await _tap(tester, _k('staff-sheet-invite'));
      expect(find.widgetWithText(TextField, '外場'), findsOneWidget);
      expect(_sw(tester, 'schedule').value, isTrue);
    });

    testWidgets('一般身分重新邀請，權限讀不到：先擋下來、請他重試，不會照現在的預設多給他（Codex #558）', (tester) async {
      final repo = _Repo();
      late ShiftPerson p;
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        p = (await repo.shiftMonth('yc', DateTime.now())).people.firstWhere((p) => p.userId == null);
        final base = (await repo.roleDefaults('yc'))!.firstWhere((d) => d.role == Role.staff).base;
        await repo.createStaffInvite(['yc'], Role.staff, p.label, mode: 'person', personId: p.id, perms: {...base, 'stock': false});
      });
      repo.invited.clear();
      repo.fail = true;
      await _pump(tester, repo, StaffScreen(membership: _me(Role.owner)), size: const Size(1200, 3400));
      await _tap(tester, _k('staff-person-${p.id}'));
      final gate = repo.waitDefaults = Completer<void>();
      await _tap(tester, _k('staff-sheet-invite'));
      Finder go() => find.widgetWithText(FilledButton, '產生邀請碼');
      expect(tester.widget<FilledButton>(go()).onPressed, isNull, reason: '權限還沒讀完，不能直接套用目前的預設');
      expect(_k('invite-role-manager'), findsNothing);
      expect(repo.invited, isEmpty);
      gate.complete();
      await _settle(tester);
      expect(find.textContaining('之前那張邀請的權限讀不到'), findsOneWidget);
      expect(tester.widget<FilledButton>(go()).onPressed, isNull);
      await _tap(tester, _k('invite-role-manager'));
      expect(tester.widget<FilledButton>(go()).onPressed, isNotNull, reason: '換成別的身分就是照預設，不用等');
      await _tap(tester, _k('invite-role-staff'));
      repo.fail = false;
      final retry = repo.waitDefaults = Completer<void>();
      await _tap(tester, _k('role-perm-retry'));
      expect(tester.widget<FilledButton>(go()).onPressed, isNull, reason: '重試期間也不能送');
      retry.complete();
      await _settle(tester, 12);
      expect(_sw(tester, 'stock').value, isFalse, reason: '重試好了：照原本那張');
      await _tap(tester, go(), 12);
      expect(repo.invited.single.$4!['stock'], isFalse);
    });

    testWidgets('自訂身分重新邀請，預設讀不到、或資料庫還沒更新：照原本那張的開關，不會退回兼職的預設多給他（Codex #558）', (tester) async {
      for (final old in [true, false]) {
        final repo = _Repo();
        late ShiftPerson p;
        late Perms was;
        await tester.runAsync(() async {
          await repo.signIn('owner@x', 'x');
          p = (await repo.shiftMonth('yc', DateTime.now())).people.firstWhere((p) => p.userId == null);
          final base = (await repo.roleDefaults('yc'))!.firstWhere((d) => d.role == Role.parttime).base;
          await repo.createCustomInvite(['yc'], p.label, '外場', was = {...base, 'reservations': false, 'stock': false}, mode: 'person', personId: p.id);
        });
        old ? repo.old = true : repo.fail = true;
        repo.custom.clear();
        await _pump(tester, repo, StaffScreen(key: UniqueKey(), membership: _me(Role.owner)), size: const Size(1200, 3400));
        await _tap(tester, _k('staff-person-${p.id}'));
        await _tap(tester, _k('staff-sheet-invite'));
        expect(_sw(tester, 'reservations').value, isFalse, reason: 'old=$old');
        expect(_sw(tester, 'stock').value, isFalse, reason: 'old=$old');
        await _tap(tester, find.text('產生邀請碼'), 12);
        expect(repo.custom.single, was, reason: 'old=$old');
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('看不到員工資料的人：班表、打卡那幾頁沒有去「員工」的按鈕（原本點了是錯誤訊息；GPT 複驗 RP26B）', () {
    for (final open in [true, false]) {
      testWidgets(open ? '員工資料開著：有' : '關掉：沒有', (tester) async {
        final repo = _Repo();
        await tester.runAsync(() async {
          await repo.signIn('owner@x', 'x');
          await repo.setRoleDefault('yc', Role.manager, {'staff': open}, everyone: true);
        });
        final me = Membership(storeId: 'yc', storeName: '範例店', role: Role.manager, displayName: '示範', perms: {if (!open) 'staff': false});
        // 班表、打卡頁拿到的是那一塊的身分，要回原本那一筆看
        for (final (page, button) in [
          (ShiftPeopleScreen(key: UniqueKey(), membership: me.withRole(Role.manager)), _k('shift-people-staff')),
          (AttendanceSetupScreen(key: UniqueKey(), membership: me.withRole(Role.manager)), find.text('到員工')),
        ]) {
          final state = await _pump(tester, repo, page, role: Role.manager);
          state.memberships = [me];
          await tester.pump();
          await _settle(tester);
          if (page is AttendanceSetupScreen && open && button.evaluate().isEmpty) continue; // 大家都有密碼：這一步沒有按鈕
          expect(button, open ? findsOneWidget : findsNothing, reason: '${page.runtimeType}');
        }
      });
    }
  });

  group('匯出資料：看得到什麼就匯出什麼（GPT 複驗 RP26B）', () {
    final files = <String>[];
    late Uint8List bytesOf;
    setUp(() {
      files.clear();
      JSPromise<JSString> save(JSUint8Array bytes, JSString name, JSString mime) {
        files.add(name.toDart);
        bytesOf = bytes.toDart;
        return Future<JSString>.value('downloaded'.toJS).toJS;
      }

      globalContext['ycSaveFile'] = save.toJS;
    });
    Future<void> open(WidgetTester tester, Role role, Perms change) async {
      final repo = _Repo();
      await tester.runAsync(() async {
        await repo.signIn('owner@demo.tw', 'x');
        final base = (await repo.roleDefaults('yc'))!.firstWhere((d) => d.role == role).base;
        await repo.setRoleDefault('yc', role, {...base, ...change}, everyone: true);
        await repo.signOut();
        await repo.signIn('${role == Role.manager ? 'manager' : 'staff'}@demo.tw', 'x');
      });
      tester.view.physicalSize = const Size(390, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = AppState(repo);
      await tester.runAsync(state.loadMemberships);
      final m = state.memberships.firstWhere((m) => m.storeId == 'yc');
      await tester.pumpWidget(AppScope(
          state: state, child: MaterialApp(theme: buildTheme(StorePalette.gold), home: ExportCenterScreen(key: UniqueKey(), membership: m))));
      await _settle(tester);
    }

    testWidgets('開了帳務的正職：支出、待匯款匯得出來（原本被零用金擋下來，整份失敗）；沒有廠商資料那幾個字', (tester) async {
      await open(tester, Role.staff, const {'accounts': true, 'revenue': true, 'purchases': true});
      expect(find.text('支出、待匯款'), findsOneWidget);
      expect(find.textContaining('廠商'), findsNothing);
      await _tap(tester, find.text('支出、待匯款'), 40);
      expect(files, hasLength(1));
      expect(find.textContaining('匯出失敗'), findsNothing);
      expect(Excel.decodeBytes(bytesOf).tables.keys, ['支出', '待匯款'], reason: '看不到的廠商資料不留一頁空的');
    });

    testWidgets('「進貨與成本」關掉的店長：沒有廠商資料，品項那一份不寫進貨單價；全部打包沒有讀取失敗', (tester) async {
      await open(tester, Role.manager, const {'purchases': false});
      expect(find.text('廠商資料'), findsNothing);
      expect(find.text('品項、最後盤點量'), findsOneWidget);
      expect(find.textContaining('進貨單價'), findsNothing);
      await _tap(tester, _k('export-all'), 60);
      expect(files, hasLength(1));
      expect(find.textContaining('讀取失敗'), findsNothing);
      await open(tester, Role.manager, const {'purchases': true});
      expect(find.text('廠商資料'), findsOneWidget);
      expect(find.text('品項、最後盤點量、進貨單價'), findsOneWidget);
    });
  });

  testWidgets('設定頁：關掉哪一塊，那一塊的設定就不列（原本關了「訂位」的店長還進得去匯出訂位；GPT 複驗 RP26B）', (tester) async {
    // 掌燈的點單店是同一格開關（reservations），這裡用有訂位的店
    const rows = {
      'reservations': ['訂位設定', '訂位頁的樣子', '桌位', '匯入、匯出訂位'],
      'schedule': ['排班條件', '班別與上班時間'],
      'attendance': ['打卡'],
      'purchases': ['廠商資料'],
      'staff': ['員工'],
    };
    Future<void> open(Perms perms) => _pump(
        tester,
        _Repo(),
        SettingsScreen(
            key: UniqueKey(),
            membership: Membership(storeId: 'yc', storeName: '範例店', role: Role.manager, displayName: '示範', perms: perms)),
        role: Role.manager);
    await open(const {});
    expect(find.text('新增員工、App 帳號、打卡密碼'), findsOneWidget, reason: '不寫薪資：店長不一定看得到');
    for (final t in rows.values.expand((x) => x)) {
      expect(find.text(t), findsOneWidget, reason: '都沒關：$t');
    }
    for (final MapEntry(key: area, value: titles) in rows.entries) {
      await open({area: false});
      for (final MapEntry(key: a, value: ts) in rows.entries) {
        for (final t in ts) {
          expect(find.text(t), a == area ? findsNothing : findsOneWidget, reason: '關掉 $area：$t');
        }
      }
      expect(titles, isNotEmpty);
    }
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

  testWidgets('匯出資料的員工名冊：看不到薪資的店長，不寫有薪資（檔案裡那幾欄是空的；GPT 驗收 RP26-09）', (tester) async {
    for (final (open, want) in [(true, contains('計薪方式與薪資')), (false, allOf(contains('不含薪資'), isNot(contains('計薪方式'))))]) {
      final repo = _Repo();
      await tester.runAsync(() async {
        await repo.signIn('owner@x', 'x');
        await repo.setRoleDefault('yc', Role.manager, {'payroll': open}, everyone: true);
      });
      await _pump(tester, repo, ExportCenterScreen(key: UniqueKey(), membership: _me(Role.manager)), role: Role.manager);
      final sub = _text(tester, find.ancestor(of: find.text('員工名冊'), matching: find.byType(ListTile)));
      expect(sub, allOf(want, contains('電話')), reason: '$open');
    }
  });

  // 開關打開一半的人看損益：少扣一塊的數字不能放出來，或要寫清楚少了什麼（GPT 驗收 RP26-08）
  group('老闆改了開關，換他登入看損益', () {
    /// 老闆改 [role] 的預設、一起改，換 [who] 登入，打開主畫面
    Future<_Repo> home(WidgetTester tester, Role role, Perms change, String who, {Future<void> Function(_Repo repo)? before}) async {
      await tester.pumpWidget(const SizedBox());
      // 測試字型比內建中文字型高一點，班表、時間軸的小格子會多 1～3px；這裡不管（同 saas_nav_test）
      final old = FlutterError.onError;
      FlutterError.onError = (d) => d.exceptionAsString().contains('overflowed') ? null : old?.call(d);
      addTearDown(() => FlutterError.onError = old);
      tester.view.physicalSize = const Size(390, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _Repo();
      await tester.runAsync(() async {
        await repo.signIn('owner@demo.tw', 'x');
        await repo.setRoleDefault('yc', role, change, everyone: true);
        await before?.call(repo);
        await repo.signOut();
        await repo.signIn('$who@demo.tw', 'x');
      });
      final state = AppState(repo);
      await tester.runAsync(state.loadMemberships);
      await tester.pumpWidget(AppScope(
          state: state, child: MaterialApp(theme: buildTheme(StorePalette.gold), home: const HomeShell(saasNav: saas))));
      await _settle(tester, 20);
      return repo;
    }

    Future<void> tab(WidgetTester tester, String label) async {
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
      await _settle(tester, 20);
    }

    testWidgets('正職開了帳務、進貨只看昨天和今天：不放損益、年度報表、月結廠商（讀回來沒有進貨，會以為賺很多）', (tester) async {
      if (!saas) return; // 兩家店的正職沒有「只看昨天和今天」
      await home(tester, Role.staff, const {'revenue': true, 'accounts': true, 'purchases': null}, 'staff');
      expect(find.textContaining('月損益'), findsNothing);
      expect(find.text('進貨成本率'), findsNothing);
      await tab(tester, '帳務');
      expect(_k('ledger-payables'), findsOneWidget, reason: '帳務照樣打得開');
      expect(_k('ledger-report'), findsNothing);
      expect(_k('ledger-vendor'), findsNothing);

      await home(tester, Role.staff, const {'revenue': true, 'accounts': true, 'purchases': true}, 'staff');
      expect(find.textContaining('月損益'), findsOneWidget);
      expect(find.text('進貨成本率'), findsOneWidget);
      await tab(tester, '帳務');
      expect(_k('ledger-report'), findsOneWidget);
      expect(_k('ledger-vendor'), findsOneWidget);
    });

    testWidgets('店長開了帳務、薪資沒開：損益寫明沒有扣薪水，不說「尚未輸入」，也不能點進去填（填了會蓋掉老闆自動算的）', (tester) async {
      await home(tester, Role.manager, const {'accounts': true, 'payroll': false}, 'manager');
      expect(find.textContaining('月損益'), findsOneWidget);
      expect(_text(tester, _k('pl-payroll-hidden')), '沒有扣薪水（薪資沒有開放給你看），實際賺的會比較少');
      expect(find.textContaining('尚未輸入人事'), findsNothing);
      expect(find.text('看不到薪資'), findsOneWidget);
      await _tap(tester, find.text('看不到薪資'));
      expect(find.byType(AlertDialog), findsNothing);
      await tab(tester, '帳務');
      await _tap(tester, _k('ledger-report'), 40);
      expect(find.text('重試'), findsNothing, reason: '打得開，不是一頁錯誤');
      expect(find.textContaining('薪資沒有開放給你看'), findsWidgets);
    });

    testWidgets('店長看不到薪資：鎖帳前寫先問老闆，不說「該做的都做完了」（鎖了薪資就發不出去；GPT 複驗 RP26B）', (tester) async {
      await home(tester, Role.manager, const {'payroll': false}, 'manager');
      await tab(tester, '帳務');
      await _tap(tester, _k('ledger-lock'), 20);
      expect(find.textContaining('薪資沒有開放給你看。先問老闆'), findsOneWidget);
      expect(_k('lock-ready'), findsNothing);
    });

    testWidgets('店長開了帳務、薪資沒開：待匯款的薪資頁沒有「列入待匯款」的開關，寫找老闆（原本按了一直說讀取失敗；GPT 複驗 RP26B-06）', (tester) async {
      for (final open in [false, true]) {
        final repo = await home(tester, Role.manager, {'accounts': true, 'payroll': open}, 'manager');
        final m = (await tester.runAsync(repo.myMemberships))!.firstWhere((m) => m.storeId == 'yc');
        final state = AppState(repo)..memberships = [m];
        await tester.pumpWidget(AppScope(
            state: state, child: MaterialApp(theme: buildTheme(StorePalette.gold), home: PayablesScreen(key: UniqueKey(), membership: m.inArea('accounts')!, openSalary: true))));
        await _settle(tester, 12);
        expect(_k('payable-confirm-salary'), open ? findsOneWidget : findsNothing, reason: '$open');
        expect(_k('payable-salary-hidden'), open ? findsNothing : findsOneWidget, reason: '$open');
      }
    });

    testWidgets('看不到進貨的人：帳務一打開照樣是上個月，不會因為讀不到進貨當成上個月什麼都沒有、跳到這個月', (tester) async {
      final now = bizMonth(), last = DateTime(now.year, now.month - 1);
      Finder month(DateTime m) => find.descendant(of: find.byType(StoreLedgerScreen), matching: find.text('${m.year} 年 ${m.month} 月'));
      for (final buys in [true, false]) {
        await home(tester, Role.manager, {'purchases': buys}, 'manager');
        await tab(tester, '帳務');
        expect(month(last), findsWidgets, reason: '進貨看得到=$buys');
        expect(month(now), findsNothing, reason: '進貨看得到=$buys');
      }
    });

    testWidgets('看不到進貨的人：待匯款只有每一家要付多少，沒有逐筆進貨；不寫「找不到這家的進貨」（GPT 複驗 RP26C-01、02）', (tester) async {
      Finder details() => find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('vendor-detail-'));
      Future<void> open(Role role, Perms perms, String who) async {
        final repo = await home(tester, role, {'accounts': true, 'revenue': true, ...perms}, who,
            before: (repo) => tickVendors(repo, _me(Role.owner), DateTime(bizToday().year, bizToday().month - 1))); // 都核對過，列進待匯款
        final state = AppState(repo);
        await tester.runAsync(state.loadMemberships);
        final m = state.memberships.firstWhere((m) => m.storeId == 'yc');
        await tester.pumpWidget(AppScope(
            state: state, child: MaterialApp(theme: buildTheme(StorePalette.gold), home: PayablesScreen(key: UniqueKey(), membership: m.inArea('accounts')!))));
        await _settle(tester, 12);
        expect(find.text('示範酒商A'), findsWidgets, reason: '要付多少照樣看得到');
      }

      for (final (role, perms, who) in [
        (Role.manager, const {'purchases': false}, 'manager'),
        if (AppConfig.selfSignup) (Role.staff, const {'purchases': null}, 'staff'),
        (Role.staff, const {'purchases': false}, 'staff'),
      ]) {
        await open(role, perms, who);
        expect(details(), findsNothing, reason: '$who $perms');
      }
      await open(Role.manager, const {'purchases': true}, 'manager');
      await _tap(tester, details().first, 20);
      expect(find.textContaining('筆'), findsWidgets);
      expect(find.text('找不到這家的進貨'), findsNothing);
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
