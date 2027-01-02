// 第 5 批「更好懂」公版的畫面（測試報告 2026-12-23，ops 0364）：
// 菜單排順序、一次改價錢（E-17、E-34）；看單把平板的寬度排滿、短單上下疊（E-30）；
// 用了一陣子的店，新手待辦收成一條（F-14）；正職看不看得到昨天今天的營收（A-06）。
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/easier_saas_screen_test.dart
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
import 'package:yincheng_ops/data/pending_invite.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/screens/member_perms_screen.dart';
import 'package:yincheng_ops/screens/pos_menu_screen.dart';
import 'package:yincheng_ops/screens/pos_screen.dart';
import 'package:yincheng_ops/screens/start_todo.dart';
import 'package:yincheng_ops/theme.dart';

import 'manager_booking_browser.dart';
import 'start_link_browser.dart';

const _store = 'demo-new';

class _Repo extends DemoRepository {
  /// 記過營收幾天（照資料庫回的）；null＝照示範版
  int? days;
  final patches = <Map<String, dynamic>>[];
  List<PosOrder>? fixed;

  @override
  Future<StartTodoRemote?> startTodoState(String storeId) async {
    final r = await super.startTodoState(storeId);
    return days == null
        ? r
        : (state: r?.state ?? <String, dynamic>{}, revenueDays: days!);
  }

  @override
  Future<void> setStartTodoState(
      String storeId, Map<String, dynamic> patch) async {
    patches.add(patch);
    await super.setStartTodoState(storeId, patch);
  }

  @override
  Future<List<PosOrder>> posOrders(String storeId, DateTime bizToday) async =>
      fixed == null ? await super.posOrders(storeId, bizToday) : [...fixed!];
  @override
  Future<List<PosOrder>> posOrdersChanged(
          String storeId, DateTime since) async =>
      fixed == null
          ? await super.posOrdersChanged(storeId, since)
          : [...fixed!];
}

/// 用邀請碼建好帳號、已經在店裡；那組碼用掉了（示範版的 claimInvite 一律回 -1）
class _JoinedRepo extends DemoRepository {
  @override
  Future<List<Membership>> myMemberships() async => [
        Membership(
            storeId: 'yc',
            storeName: '轉角小店',
            role: Role.staff,
            displayName: '阿茶')
      ];
}

PosOrder _order(int n, DateTime at) => PosOrder(
      id: 'o$n',
      bizDate: DateTime(at.year, at.month, at.day),
      number: n,
      total: 50,
      status: 'open',
      makeStatus: 'todo',
      payStatus: 'paid',
      payMethod: 'cash',
      createdAt: at,
      lines: [
        PosOrderLine(
            id: 'l$n', name: '紅茶', unitPrice: 50, qty: 1, lineTotal: 50)
      ],
    );

Future<void> _settle(WidgetTester tester, [int times = 3]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester);
}

/// [kind]＝新開一家這個店型的店（飲料店順便帶範本菜單）；null＝範例店
Future<void> _pump(
    WidgetTester tester, _Repo repo, Widget Function(Membership m) home,
    {String? kind, Size size = const Size(390, 844)}) async {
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
    await repo.signIn(kind == null ? 'owner@x' : 'new@demo', 'demo');
    if (kind != null) {
      await repo.signupCreateStore('轉角小店', '阿茶', kind: kind);
      if (kind == 'drink') await repo.posMenuTemplate(_store, 'tea');
    }
  });
  final state = AppState(repo);
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
  final m = Membership(
      storeId: kind == null ? 'yc' : _store,
      storeName: '轉角小店',
      role: Role.owner,
      displayName: '阿茶');
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          key: UniqueKey(),
          theme: buildTheme(StorePalette.gold),
          home: home(m))));
  await _settle(tester);
}

void main() {
  if (!AppConfig.selfSignup) {
    test('要用 --dart-define=SELF_SIGNUP=true 跑', () {}, skip: '沒加公版的建置參數');
    return;
  }
  startLinkTests(); // 要最先跑：網址只在第一次用到時讀
  registerManagerBookingTests();

  testWidgets('建立帳號時記的邀請碼在別台用過了：已經在店裡就不說「無效」；以前帶「-」的碼也一樣', (tester) async {
    for (final typed in ['ABCDEFGHIJ', 'ABCDE-FGHIJ']) {
      SharedPreferences.setMockInitialValues({
        AppState.pendingCodeKey: pendingInviteValue(typed, 'join@demo')
      });
      final state = (await tester.runAsync(() async {
        final repo = _JoinedRepo();
        await repo.signUp('join@demo', 'password123', inviteCode: typed);
        final s = AppState(repo);
        await s.loadMemberships();
        return s;
      }))!;
      expect(state.current?.storeName, '轉角小店', reason: typed);
      expect(state.inviteResult, isNull, reason: typed);
    }
  });

  testWidgets('菜單排順序：移到第一個、存好，菜單和點單都照新的先後', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, (m) => PosMenuScreen(membership: m),
        kind: 'drink');
    Future<List<PosItem>> tea() async {
      final m = (await tester.runAsync(() => repo.posMenu(_store)))!;
      final c = m.categories.firstWhere((c) => c.name == '茶').id;
      return [for (final i in m.items) if (i.categoryId == c) i]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    }

    final last = (await tea()).last;
    await _tap(tester, find.byKey(const Key('pos-sort-茶')));
    await _tap(tester, find.byKey(Key('pos-fav-top-${last.id}')));
    await _tap(tester, find.byKey(const Key('pos-fav-save')));
    expect((await tea()).first.id, last.id);
    expect(find.text('「茶」的順序存好了'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('一次改價錢：手機上中杯、大杯的價錢看得到全部，存好就回菜單', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, (m) => PosMenuScreen(membership: m),
        kind: 'drink');
    await _tap(tester, find.byKey(const Key('pos-prices-all')));
    final mid = find.byKey(const Key('pos-price-紅茶-中杯'));
    expect(tester.getSize(mid).width, greaterThanOrEqualTo(88),
        reason: r'$105 要看得到');
    final name = find.byKey(const Key('pos-sell-紅茶'));
    expect(tester.getRect(mid).top, greaterThan(tester.getRect(name).center.dy),
        reason: '手機上價錢自己一行');
    await tester.enterText(
        find.descendant(of: mid, matching: find.byType(TextField)), '105');
    await tester.pump();
    await _tap(tester, find.byKey(const Key('pos-prices-next')));
    final m = (await tester.runAsync(() => repo.posMenu(_store)))!,
        it = m.items.firstWhere((i) => i.name == '紅茶');
    expect(m.sizesOf(it).first.price, 105);
    expect(find.byKey(const Key('pos-prices-all')), findsOneWidget,
        reason: '回到菜單');
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('一次改價錢：存的時候別台剛改過，那一樣換成最新的給你看，其他改的留著再存（Codex P1）', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, (m) => PosMenuScreen(membership: m),
        kind: 'drink');
    await _tap(tester, find.byKey(const Key('pos-prices-all')));
    Finder box(String k) => find.descendant(
        of: find.byKey(Key('pos-price-$k')), matching: find.byType(TextField));
    String shown(String k) =>
        tester.widget<TextField>(box(k)).controller!.text;
    Future<PosMenu> menu() async =>
        (await tester.runAsync(() => repo.posMenu(_store)))!;
    List<int> cups(PosMenu m, String name) => [
          for (final z in m.sizesOf(m.items.firstWhere((i) => i.name == name)))
            z.price
        ];

    await tester.enterText(box('紅茶-中杯'), '31');
    await tester.enterText(box('綠茶-中杯'), '33');
    await tester.pump();
    final black = (await menu()).items.firstWhere((i) => i.name == '紅茶').id;
    await tester.runAsync(() => repo.posMenuQuickSave(_store, [
          {
            'id': black,
            'sizes': [
              ['中杯', 77],
              ['大杯', 88]
            ]
          }
        ]));

    await _tap(tester, find.byKey(const Key('pos-prices-next')));
    expect(find.byKey(const Key('pos-prices-stale')), findsOneWidget);
    expect(find.textContaining('有人在別台改了「紅茶」，已經換成最新的'), findsOneWidget);
    expect(cups(await menu(), '綠茶'), [30, 35], reason: '還沒存');
    await _tap(tester, find.text('知道了'));
    expect((shown('紅茶-中杯'), shown('紅茶-大杯'), shown('綠茶-中杯')),
        ('77', '88', '33'));

    await _tap(tester, find.byKey(const Key('pos-prices-next')));
    final m = await menu();
    expect(cups(m, '紅茶'), [77, 88], reason: '別台的價錢沒有被蓋掉');
    expect(cups(m, '綠茶'), [33, 35]);
    expect(find.byKey(const Key('pos-prices-all')), findsOneWidget,
        reason: '回到菜單');
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('看單：平板把寬度排滿、一排三張；全螢幕短單上下疊兩張', (tester) async {
    final now = DateTime.now();
    _Repo busy() => _Repo()
      ..fixed = [
        for (var n = 1; n <= 9; n++)
          _order(n, now.subtract(Duration(minutes: 10 - n)))
      ];
    await _pump(tester, busy(), (m) => Scaffold(body: PosScreen(membership: m)),
        kind: 'drink', size: const Size(960, 820));
    await _tap(
        tester,
        find.descendant(
            of: find.byKey(const Key('pos-view')),
            matching: find.textContaining('看單')));
    Rect card(int n) => tester.getRect(find.byKey(Key('pos-order-$n')));
    expect(card(3).top, card(1).top, reason: '第三張還在第一排');
    expect(card(4).top, greaterThan(card(1).bottom - 1));
    expect(card(3).right, greaterThan(930), reason: '右邊不留一大塊空白');
    await tester.pumpWidget(const SizedBox());

    await _pump(tester, busy(),
        (m) => Scaffold(body: PosScreen(membership: m, full: true)),
        kind: 'drink', size: const Size(1180, 820));
    expect(card(2).left, card(1).left, reason: '第二張疊在第一張下面');
    expect(card(2).top, greaterThan(card(1).bottom - 1));
    expect(card(3).left, greaterThan(card(1).right));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('新手待辦：新店是卡片；記過 7 天營收就收成一條，按 ✕ 收起來、存進資料庫', (tester) async {
    final fresh = _Repo();
    await _pump(
        tester,
        fresh,
        (m) =>
            Scaffold(body: ListView(children: [StartTodoCard(membership: m)])),
        kind: 'restaurant');
    expect(find.text('新手待辦'), findsOneWidget);
    expect(find.byKey(const Key('start-todo-line')), findsNothing);

    final repo = _Repo()..days = 7;
    await _pump(
        tester,
        repo,
        (m) =>
            Scaffold(body: ListView(children: [StartTodoCard(membership: m)])),
        kind: 'restaurant');
    expect(find.textContaining('新手待辦還有'), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('start-todo-line'))).height,
        lessThan(60),
        reason: '只佔一行');
    await _tap(tester, find.byKey(const Key('start-todo-line-hide')));
    expect(find.byKey(const Key('start-todo-line')), findsNothing);
    expect(repo.patches.any((p) => p['hidden'] == true), isTrue,
        reason: '換一支手機也是收起來的');
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('正職的營收：分「只看昨天和今天」「完全不給看」兩種，選了留得住（A-06）', (tester) async {
    final repo = _Repo();
    late MemberInfo staff;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      await repo.signIn('owner@x', 'demo');
      staff =
          (await repo.storeMembers('yc')).firstWhere((m) => m.userId == 'u3');
    });
    await _pump(tester, repo,
        (m) => MemberPermsScreen(viewer: m, member: staff, canManage: true),
        size: const Size(390, 2400));
    expect(find.text('可以記日結，只看得到昨天和今天的'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('perm-none-revenue')));
    expect(find.text('完全看不到營收，也不能記日結'), findsOneWidget);
    Future<Perms> saved() async =>
        (await tester.runAsync(() => repo.storeMembers('yc')))!
            .firstWhere((m) => m.userId == 'u3')
            .perms;
    expect(await saved(), {'revenue': false});
    await _tap(tester, find.byKey(const Key('perm-recent-revenue')));
    expect(await saved(), isEmpty, reason: '回到預設，不另外存');
    await tester.pump(const Duration(seconds: 6));
  });
}
