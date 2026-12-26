// 第 4 批「做事會卡住的」公版的畫面（測試報告 2026-12-23，ops 0363）：
// 昨天沒完成的單收成一條、全部完成可以復原、收錯付款方式直接改、單子太多講清楚、收好錢就算完成（E-04、E-06、E-33）；
// 邀請店長、改成店長時當場決定看不看得到大家的薪水（A-05）；營收關掉的人薪資頁不列營業額（A-04）。
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/stuck_work_saas_screen_test.dart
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
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/screens/members_screen.dart';
import 'package:yincheng_ops/screens/payroll_screen.dart';
import 'package:yincheng_ops/screens/pos_screen.dart';
import 'package:yincheng_ops/screens/pos_setup_screen.dart';
import 'package:yincheng_ops/screens/staff_add_screen.dart';
import 'package:yincheng_ops/screens/staff_screen.dart';
import 'package:yincheng_ops/theme.dart';

const _store = 'demo-new';

class _Repo extends DemoRepository {
  _Repo({this.perms = const {}, this.role = Role.owner});
  final Role role;
  final Map<String, bool> perms;

  /// 不是 null 時，單子用這一份（可以放昨天的）
  List<PosOrder>? fixed;
  PosSettings? settings;
  final made = <List<PosMakeItem>>[];

  /// 別台剛動過的單：這次改不到（資料庫會跳過）
  final touched = <String>{};
  final paid = <(String, String, String?)>[];
  final invited = <(Role, bool?)>[];
  final roles = <(String, Role, bool?, Role?)>[];

  @override
  Future<List<PosOrder>> posOrders(String storeId, DateTime bizToday) async =>
      fixed == null ? await super.posOrders(storeId, bizToday) : [...fixed!];
  @override
  Future<List<PosOrder>> posOrdersChanged(String storeId, DateTime since) async =>
      fixed == null ? await super.posOrdersChanged(storeId, since) : [...fixed!];
  @override
  Future<PosMenu> posMenu(String storeId) async {
    final m = await super.posMenu(storeId);
    return settings == null ? m : m.copyWith(settings: settings);
  }

  @override
  Future<List<PosMade>> posMakeMany(String storeId, List<PosMakeItem> items) async {
    if (fixed == null) return super.posMakeMany(storeId, items);
    made.add(items);
    final done = {for (final x in items) if (!touched.contains(x.id)) x.id: x.make};
    fixed = [for (final o in fixed!) done.containsKey(o.id) ? _like(o, make: done[o.id]) : o];
    return [for (final id in done.keys) (id: id, at: 'v2-$id')];
  }

  @override
  Future<void> posChangePay(String orderId, String method,
      {required String? expect, List<PosPart> pays = const [], List<PosPart> expectPays = const []}) async {
    paid.add((orderId, method, expect));
    fixed = [for (final o in fixed!) o.id == orderId ? _like(o, method: method) : o];
  }

  @override
  Future<String> createStaffInvite(List<String> storeIds, Role role, String name,
      {String mode = 'new', String? personId, bool? managerPayroll, Perms? perms}) {
    invited.add((role, perms == null ? managerPayroll : perms['payroll']));
    return super.createStaffInvite(storeIds, role, name, mode: mode, personId: personId, managerPayroll: managerPayroll, perms: perms);
  }

  @override
  Future<void> setMemberRole(String storeId, String userId, Role role, {bool? payroll, Role? expect}) {
    roles.add((userId, role, payroll, expect));
    return super.setMemberRole(storeId, userId, role, payroll: payroll, expect: expect);
  }

  @override
  Future<List<Membership>> myMemberships() async => [
        Membership(storeId: 'yc', storeName: '範例店', role: role, displayName: '示範', perms: perms),
      ];
}

PosOrder _like(PosOrder o, {String? make, String? method}) => _order(o.id, o.number, o.createdAt,
    make: make ?? o.makeStatus, method: method ?? o.payMethod, pay: o.payStatus, paidAt: o.paidAt, paidBy: o.paidBy);

PosOrder _order(String id, int number, DateTime at,
        {String make = 'todo', String pay = 'paid', String? method = 'cash', DateTime? paidAt, String? paidBy}) =>
    PosOrder(
        id: id,
        bizDate: DateTime(at.year, at.month, at.day),
        number: number,
        total: 80,
        status: make == 'served' && pay == 'paid' ? 'closed' : 'open',
        makeStatus: make,
        payStatus: pay,
        payMethod: pay == 'paid' ? method : null,
        paidAt: paidAt,
        paidBy: paidBy,
        createdAt: at,
        lines: const []);

Future<void> _settle(WidgetTester tester, [int times = 3]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _tap(WidgetTester tester, Finder f, [int times = 3]) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester, times);
}

Future<void> _pump(WidgetTester tester, _Repo repo, Widget Function(Membership m) home,
    {Size size = const Size(390, 844), bool drink = false, String email = 'owner@x', Future<void> Function()? before}) async {
  SharedPreferences.setMockInitialValues({});
  await initializeDateFormatting('zh_TW');
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比內建中文字型高一點
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await repo.signIn(drink ? 'new@demo' : email, 'demo');
    if (drink) {
      await repo.signupCreateStore('轉角茶飲', '阿茶', kind: 'drink');
      await repo.posMenuTemplate(_store, 'tea');
    }
    await before?.call();
  });
  final state = AppState(repo);
  if (!drink) await tester.runAsync(state.loadMemberships);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
  final m = drink
      ? Membership(storeId: _store, storeName: '轉角茶飲', role: repo.role, displayName: '阿茶')
      : state.current!;
  await tester.pumpWidget(AppScope(state: state, child: MaterialApp(key: UniqueKey(), theme: buildTheme(StorePalette.gold), home: home(m))));
  await _settle(tester);
}

SwitchListTile _switch(WidgetTester tester, String key) => tester.widget<SwitchListTile>(find.byKey(Key(key)));

void main() {
  if (!AppConfig.selfSignup) {
    test('要用 --dart-define=SELF_SIGNUP=true 跑', () {}, skip: '沒加公版的建置參數');
    return;
  }

  group('點單', () {
    final now = DateTime.now();
    final yesterday = posDayStart(now).subtract(const Duration(hours: 4)).toLocal();
    Future<void> board(WidgetTester tester) =>
        _tap(tester, find.descendant(of: find.byKey(const Key('pos-view')), matching: find.textContaining('看單')));

    testWidgets('看單：昨天沒完成的收成一條，不混在今天的單裡；都完成之後可以復原', (tester) async {
      final repo = _Repo()
        ..fixed = [
          _order('y1', 7, yesterday, make: 'doing'),
          _order('y2', 8, yesterday.add(const Duration(minutes: 5))),
          _order('t1', 1, now.subtract(const Duration(minutes: 3))),
        ];
      await _pump(tester, repo, (m) => Scaffold(body: PosScreen(membership: m)), drink: true);
      await board(tester);
      expect(find.text('昨天還沒完成 2 張'), findsOneWidget);
      expect(find.byKey(const Key('pos-order-1')), findsOneWidget);
      expect(find.byKey(const Key('pos-order-7')), findsNothing);

      await _tap(tester, find.byKey(const Key('pos-old-toggle')));
      expect(find.byKey(const Key('pos-order-7')), findsOneWidget);
      expect(find.byKey(const Key('pos-order-1')), findsNothing);
      expect(find.textContaining('分鐘前'), findsNothing, reason: '昨天的寫幾點點的，不寫「1290 分鐘前」');
      await _tap(tester, find.byKey(const Key('pos-old-toggle')));

      await _tap(tester, find.byKey(const Key('pos-old-done')));
      expect(repo.made.single, [(id: 'y1', from: 'doing', make: 'served', at: null), (id: 'y2', from: 'todo', make: 'served', at: null)]);
      expect(find.text('2 張都完成了'), findsOneWidget);
      expect(find.byKey(const Key('pos-old')), findsNothing);
      await _tap(tester, find.text('復原'));
      expect(repo.made.last, [(id: 'y1', from: 'served', make: 'doing', at: 'v2-y1'), (id: 'y2', from: 'served', make: 'todo', at: 'v2-y2')],
          reason: '改回原本的樣子，帶著剛剛改完的版本');
      expect(find.text('昨天還沒完成 2 張'), findsOneWidget);
      await tester.pump(const Duration(seconds: 60));
    });

    testWidgets('⋯ 的「全部完成」：只動今天接了單、還沒完成的', (tester) async {
      final repo = _Repo()
        ..fixed = [
          _order('y1', 7, yesterday),
          _order('t1', 1, now.subtract(const Duration(minutes: 3))),
          _order('t2', 2, now.subtract(const Duration(minutes: 2)), pay: 'unpaid'),
        ];
      await _pump(tester, repo, (m) => Scaffold(body: PosScreen(membership: m)), drink: true);
      await board(tester);
      await _tap(tester, find.byKey(const Key('pos-board-menu')));
      expect(find.text('全部完成（2 張）'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('pos-done-all')));
      expect({for (final x in repo.made.single) x.id}, {'t1', 't2'});
      expect(find.text('昨天還沒完成 1 張'), findsOneWidget, reason: '昨天的不一起動');
      await tester.pump(const Duration(seconds: 60));
    });

    testWidgets('別台先完成了其中一張：只算自己改到的，復原也只改回那幾張（Codex 2026-12-24）', (tester) async {
      final repo = _Repo()
        ..touched.add('t1')
        ..fixed = [
          _order('t1', 1, now.subtract(const Duration(minutes: 3))),
          _order('t2', 2, now.subtract(const Duration(minutes: 2))),
          _order('t3', 3, now.subtract(const Duration(minutes: 1))),
        ];
      await _pump(tester, repo, (m) => Scaffold(body: PosScreen(membership: m)), drink: true);
      await board(tester);
      await _tap(tester, find.byKey(const Key('pos-board-menu')));
      await _tap(tester, find.byKey(const Key('pos-done-all')));
      expect(find.text('2 張都完成了'), findsOneWidget);
      repo.touched.add('t3'); // 完成之後又有人動過
      await _tap(tester, find.text('復原'));
      expect([for (final x in repo.made.last) x.id], ['t2', 't3'], reason: '別台完成的那張不能一起改回去');
      expect(find.text('1 張改回進行中，1 張剛剛有人動過，沒有改'), findsOneWidget);
      await tester.pump(const Duration(seconds: 60));
    });

    testWidgets('單子太多：看單上面寫掃碼先停了', (tester) async {
      final repo = _Repo()
        ..settings = const PosSettings(enabled: true, publicKey: 'x', acceptOnline: true, maxOpenOrders: 2)
        ..fixed = [
          _order('y1', 7, yesterday),
          _order('t1', 1, now.subtract(const Duration(minutes: 3))),
          _order('t2', 2, now.subtract(const Duration(minutes: 2))),
        ];
      await _pump(tester, repo, (m) => Scaffold(body: PosScreen(membership: m)), drink: true);
      await board(tester);
      expect(find.text('單子太多，掃碼先停。按「完成」就恢復'), findsOneWidget, reason: '今天兩張就滿了；昨天的不算');
      await _tap(tester, find.byKey(const Key('pos-board-menu')));
      await _tap(tester, find.byKey(const Key('pos-done-all')));
      expect(find.textContaining('掃碼先停'), findsNothing);
      await tester.pump(const Duration(seconds: 60));
    });

    testWidgets('收錯付款方式：正職自己剛收的可以改，別人收的沒有這一項；老闆都可以', (tester) async {
      final repo = _Repo(role: Role.staff);
      await _pump(tester, repo, (m) => Scaffold(body: PosScreen(membership: m)), drink: true);
      repo.fixed = [
        _order('t1', 1, now.subtract(const Duration(minutes: 3)), paidAt: DateTime.now(), paidBy: repo.currentUserId),
        _order('t2', 2, now.subtract(const Duration(minutes: 2)), paidAt: DateTime.now(), paidBy: '別人'),
      ];
      await tester.runAsync(() => (tester.state(find.byType(PosScreen)) as dynamic).autoRefresh() as Future<void>);
      await _settle(tester);
      await board(tester);
      await _tap(tester, find.byKey(const Key('pos-more-2')));
      expect(find.textContaining('改付款方式'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await _settle(tester);
      await _tap(tester, find.byKey(const Key('pos-more-1')));
      await _tap(tester, find.text('改付款方式（現在是現金）'));
      expect(find.text('第 1 號實際收的是？'), findsOneWidget);
      expect(find.byKey(const Key('pos-fixpay-cash')), findsNothing, reason: '現在這一種不列');
      await _tap(tester, find.byKey(const Key('pos-fixpay-mobile')));
      expect(repo.paid, [('t1', 'mobile', 'cash')], reason: '帶著畫面上看到的，別台改過就擋');
      expect(find.textContaining('第 1 號改成'), findsOneWidget);
      await tester.pump(const Duration(seconds: 60));
    });

    testWidgets('點單設定：收好錢就算完成，打開之後一收款就不留在看單', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, (m) => PosCounterSettingsScreen(membership: m), drink: true, size: const Size(390, 1600));
      expect(_switch(tester, 'pos-habit-autodone').value, isFalse);
      await _tap(tester, find.byKey(const Key('pos-habit-autodone')));
      expect(_switch(tester, 'pos-habit-autodone').value, isTrue);
      final menu = (await tester.runAsync(() => repo.posMenu(_store)))!;
      expect(menu.settings.autoDone, isTrue);
      final it = menu.items.firstWhere((i) => i.name == '紅茶');
      final o = await tester.runAsync(() async {
        await repo.posCheckout(_store, clientKey: 'k1', dine: 'out', pay: 'cash', lines: [
          PosDraftLine(itemId: it.id, name: it.name, unitPrice: 0, optionIds: [
            for (final g in menu.groupsOf(it))
              if (g.isSize || g.mustAsk) g.options.first.id
          ]),
        ]);
        return (await repo.posOrders(_store, await repo.businessDate(_store))).single;
      });
      expect((o!.makeStatus, o.status), ('served', 'closed'));
    });
  });

  group('店長看不看得到大家的薪水（A-05）', () {
    Future<void> invite(WidgetTester tester, _Repo repo, Role viewer) async {
      await _pump(tester, repo, (m) {
        final me = Membership(storeId: 'yc', storeName: '範例店', role: viewer, displayName: '示範');
        return InviteScreen(current: me, ownerStores: [me]);
      }, size: const Size(390, 2400), email: viewer == Role.owner ? 'owner@x' : 'manager@x');
      await tester.enterText(find.byType(TextField).first, '小陳');
      await _tap(tester, find.text('店長').first);
    }

    // ops 0377 起薪資就在身分下面那一排開關裡；老闆沒設過店長的預設時照舊從關開始
    testWidgets('老闆邀請店長：薪資的開關預設關，照選的送出', (tester) async {
      final repo = _Repo();
      await invite(tester, repo, Role.owner);
      expect(_switch(tester, 'perm-switch-payroll').value, isFalse);
      await _tap(tester, find.byKey(const Key('perm-switch-payroll')));
      await _tap(tester, find.text('產生邀請碼'));
      expect(repo.invited, [(Role.manager, true)]);
    });

    testWidgets('沒動開關就是看不到；店長邀請店長沒有開關，寫是老闆設的', (tester) async {
      final repo = _Repo();
      await invite(tester, repo, Role.owner);
      await _tap(tester, find.text('產生邀請碼'));
      expect(repo.invited, [(Role.manager, false)]);

      final mgr = _Repo(role: Role.manager);
      await invite(tester, mgr, Role.manager);
      expect(find.byKey(const Key('perm-switch-payroll')), findsNothing);
      expect(find.textContaining('這是老闆設的，只有老闆能調'), findsOneWidget);
      await _tap(tester, find.text('產生邀請碼'));
      expect(mgr.invited, [(Role.manager, null)]);
    });

    testWidgets('新增員工選店長：同一個開關', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, (m) => StaffAddScreen(current: m), size: const Size(390, 1600));
      await _tap(tester, find.byKey(const Key('staff-add-role-manager')));
      expect(_switch(tester, 'perm-switch-payroll').value, isFalse);
      await tester.enterText(find.byKey(const Key('staff-add-name')), '小陳');
      await _tap(tester, find.byKey(const Key('staff-add-go')), 6);
      expect(repo.invited, [(Role.manager, false)]);
      final i = (await tester.runAsync(() => repo.openInvites('yc')))!.first;
      expect(i.perms, {'payroll': false}, reason: '範例店預設看得到，選了關就記在邀請上');
    });

    testWidgets('把正職改成店長：當場決定，一次存好；本來就是店長的顯示現在的樣子', (tester) async {
      final repo = _Repo();
      await _pump(tester, repo, (m) => StaffScreen(membership: m), size: const Size(1200, 3000));
      await _tap(tester, find.byKey(const Key('staff-person-f2'))); // 示範員工 u3
      await _tap(tester, find.byKey(const Key('staff-sheet-member')));
      expect(find.byKey(const Key('member-payroll')), findsNothing);
      // 店長那一行寫的要跟下面的開關同一件事（ops 0377 起照這家店的預設寫）
      String line() => tester
          .widget<Text>(find
              .descendant(
                  of: find.byWidgetPredicate((w) => w is RadioListTile<Role> && w.value == Role.manager),
                  matching: find.byType(Text))
              .last)
          .data!;
      expect(line(), startsWith('看不到薪資、帳務'));
      await _tap(tester, find.text('店長').last);
      expect(_switch(tester, 'member-payroll').value, isFalse);
      expect(line(), startsWith('看不到薪資、帳務'));
      await _tap(tester, find.byKey(const Key('member-payroll')));
      expect(line(), startsWith('看不到帳務'));
      await _tap(tester, find.byKey(const Key('member-payroll')));
      await _tap(tester, find.byKey(const Key('member-role-save')), 6);
      expect(repo.roles, [('u3', Role.manager, false, Role.staff)]);
      final u3 = (await tester.runAsync(() => repo.storeMembers('yc')))!.firstWhere((m) => m.userId == 'u3');
      expect((u3.role, u3.effective!['payroll']), (Role.manager, false));

      await _tap(tester, find.byKey(const Key('staff-person-f2')));
      await _tap(tester, find.byKey(const Key('staff-sheet-member')));
      expect(_switch(tester, 'member-payroll').value, isFalse);
      expect(tester.widget<FilledButton>(find.byKey(const Key('member-role-save'))).onPressed, isNull, reason: '沒改就不用存');
      await _tap(tester, find.byKey(const Key('member-payroll')));
      await _tap(tester, find.byKey(const Key('member-role-save')), 6);
      expect(repo.roles.last, ('u3', Role.manager, true, Role.manager));
    });

    testWidgets('重發店長的邀請碼：原本選好的照樣帶過去', (tester) async {
      final repo = _Repo();
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        await repo.signIn('owner@x', 'demo');
        await repo.createStaffInvite(['yc'], Role.manager, '小陳', managerPayroll: false);
      });
      await _pump(tester, repo, (m) => StaffScreen(membership: m), size: const Size(1200, 3000));
      await _tap(tester, find.text('重發').first);
      await _tap(tester, find.widgetWithText(FilledButton, '重發'), 6);
      final i = (await tester.runAsync(() => repo.openInvites('yc')))!.where((i) => i.displayName == '小陳').single;
      expect(i.perms, {'payroll': false}, reason: '同一張換一組碼，選好的照舊');
    });
  });

  group('薪資頁的營業額（A-04）', () {
    final month = DateTime(DateTime.now().year, DateTime.now().month);
    Future<void> payroll(WidgetTester tester, _Repo repo) => _pump(
        tester, repo, (m) => PayrollScreen(membership: m, attendanceEnabled: true, initialMonth: month),
        size: const Size(1200, 3000), email: 'manager@x', before: () => repo.preparePayroll('yc', month));

    testWidgets('營收關掉的店長：不列營業額、成本率；開著的照舊', (tester) async {
      await payroll(tester, _Repo(role: Role.manager, perms: const {'revenue': false}));
      expect(find.textContaining('月薪資（扣款後實發）'), findsWidgets);
      expect(find.text('營業額'), findsNothing);
      expect(find.text('人事成本率'), findsNothing);
      expect(find.textContaining('看不到總計和成本率'), findsNothing);
      await payroll(tester, _Repo(role: Role.manager));
      expect(find.text('營業額'), findsOneWidget);
      expect(find.text('人事成本率'), findsOneWidget);
    });
  });
}
