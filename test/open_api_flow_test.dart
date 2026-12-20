// Flutter Web 的 AppState 用到 JS 橋接。
// flutter test --platform chrome --dart-define=SELF_SIGNUP=true --dart-define=DEMO=true test/open_api_flow_test.dart
// DEMO=false 也只用記憶體測試替身，不建立任何 Supabase 連線或登入。
@TestOn('browser')
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/open_api.dart';
import 'package:yincheng_ops/screens/more_screen.dart';
import 'package:yincheng_ops/screens/open_api_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _StoreRepo extends DemoRepository {
  String? viewer = 'owner1';
  Role role = Role.owner;
  bool fail = false;
  bool samples = false;
  bool useDemoMemberships = false;
  bool kioskAccount = false;
  bool missing = false;
  bool allowed = true;
  Completer<bool>? delayed;
  @override
  bool get isPairedKioskAccount => kioskAccount;
  @override
  bool get isSignedIn => viewer != null;
  @override
  String? get currentUserId => viewer;
  @override
  String? get currentUserEmail => viewer == null ? null : '$viewer@demo.invalid';

  @override
  Future<List<Membership>> myMemberships() async {
    if (fail) throw StateError('offline');
    if (missing) return [];
    if (useDemoMemberships) return super.myMemberships();
    return [
      Membership(storeId: 'api-first', storeName: '甲店', role: role, displayName: '測試'),
      Membership(storeId: 'api-second', storeName: '乙店', role: Role.owner, displayName: '測試'),
    ];
  }

  @override
  bool isSampleStore(String storeId) => samples;
}

class _Gate extends OpenApiClient {
  const _Gate(this.gate);
  final Future<bool> gate;
  @override
  Future<bool> visible() => gate;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('只有權限檢查可以到這裡');
}

class _DemoState extends AppState {
  _DemoState(this.fake) : super(fake);
  final _StoreRepo fake;
  @override
  Future<void> loadCommunity() async {
    if (AppConfig.demo) await super.loadCommunity();
  }

  @override
  OpenApiClient openApiFor(Membership member) {
    if (!fake.allowed) return _Gate(Future.value(false));
    if (member.storeId == 'api-first' && fake.delayed != null) return _Gate(fake.delayed!.future);
    if (AppConfig.demo) return super.openApiFor(member);
    return OpenApiClient.demo(member.storeId);
  }
}

Future<_DemoState> _mount(WidgetTester t, _StoreRepo repo) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final state = _DemoState(repo);
  await state.loadMemberships();
  await t.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: Builder(builder: (context) {
          final m = AppScope.of(context).current;
          return Scaffold(appBar: AppBar(actions: [if (m != null) MoreMenuButton(membership: m)]));
        }),
      )));
  await t.pumpAndSettle();
  return state;
}

Finder _key(String name) => find.byKey(Key(name));
Future<void> _tap(WidgetTester t, String id) async {
  await t.ensureVisible(_key(id));
  await t.pumpAndSettle();
  await t.tap(_key(id));
  await t.pumpAndSettle();
}

Future<void> _back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await t.pumpAndSettle();
}

Future<void> _open(WidgetTester t) async {
  await _tap(t, 'more-menu');
  await _tap(t, 'more-open-api');
  expect(find.byType(OpenApiScreen), findsOneWidget);
}

void main() {
  testWidgets('老闆從更多進入，切店時確認視窗一併關閉', (t) async {
    final state = await _mount(t, _StoreRepo());
    await _open(t);
    await _tap(t, 'open-api-tab-pos');
    await t.tap(find.text('完成核對').first);
    await t.pumpAndSettle();
    expect(_key('open-api-confirm'), findsOneWidget);
    await state.switchStore(state.memberships.last);
    await t.pumpAndSettle();
    expect(_key('open-api-confirm'), findsNothing);
    expect(find.textContaining('權限或分店已變更'), findsOneWidget);
  });

  testWidgets('示範名單甲店老闆、乙店正職，切回後可重新進入', (t) async {
    final repo = _StoreRepo()..useDemoMemberships = true;
    final state = await _mount(t, repo);
    expect(state.current!.role, Role.owner);
    await _open(t);
    await _back(t);
    await state.switchStore(state.memberships.last);
    await t.pumpAndSettle();
    expect(state.current!.role, Role.staff);
    await _tap(t, 'more-menu');
    expect(_key('more-open-api'), findsNothing);
    await _back(t);
    await state.switchStore(state.memberships.first);
    await t.pumpAndSettle();
    await _open(t);
    expect(find.text(state.current!.storeName), findsOneWidget);
  });

  testWidgets('從更多發金鑰，返回並重新進入後顯示名稱但不能再看完整金鑰；另一店不共用', (t) async {
    final state = await _mount(t, _StoreRepo());
    await _open(t);
    await _tap(t, 'open-api-add');
    await _back(t);
    expect(_key('open-api-add'), findsOneWidget);
    await _tap(t, 'open-api-add');
    await t.enterText(_key('open-api-input'), '甲店專屬連線');
    await _tap(t, 'open-api-pos:write');
    await _tap(t, 'open-api-save');
    await _tap(t, 'open-api-reveal');
    expect(_key('open-api-secret'), findsOneWidget);
    await _tap(t, 'open-api-done');
    await _back(t);
    await _open(t);
    expect(find.text('甲店專屬連線'), findsOneWidget);
    expect(_key('open-api-reveal'), findsNothing);
    await state.switchStore(state.memberships.last);
    await t.pumpAndSettle();
    expect(find.text('甲店專屬連線'), findsNothing);
    await _back(t);
    await _open(t);
    expect(find.text('乙店'), findsOneWidget);
    expect(find.text('甲店專屬連線'), findsNothing);
    await _back(t);
    await state.switchStore(state.memberships.first);
    await t.pumpAndSettle();
    await _open(t);
    expect(find.text('甲店專屬連線'), findsOneWidget);
  });

  testWidgets('老闆降權成店長或正職，原先開啟的授權表單及入口都消失', (t) async {
    final repo = _StoreRepo();
    final state = await _mount(t, repo);
    await _open(t);
    await _tap(t, 'open-api-add');
    await t.enterText(_key('open-api-input'), '不保留的暫填名稱');
    for (final role in [Role.manager, Role.staff]) {
      repo.role = role;
      await state.refreshRoles();
      await t.pumpAndSettle();
      expect(find.text('不保留的暫填名稱'), findsNothing);
      expect(_key('open-api-input'), findsNothing);
      if (role == Role.manager) await _back(t);
      await _tap(t, 'more-menu');
      expect(_key('more-open-api'), findsNothing);
      await _back(t);
    }
    repo.role = Role.owner;
    await state.refreshRoles();
    await t.pumpAndSettle();
    await _open(t);
    expect(_key('open-api-input'), findsNothing);
  });

  testWidgets('換帳號不能沿用同分店的入口；登出後立即移除日報', (t) async {
    final repo = _StoreRepo();
    final state = await _mount(t, repo);
    await _open(t);
    await _tap(t, 'open-api-tab-pos');
    repo.viewer = 'owner2';
    expect(state.openApiVisible, isFalse);
    await state.refreshRoles();
    await t.pumpAndSettle();
    expect(find.byType(OpenApiScreen), findsNothing);
    await _back(t);
    await _open(t);
    await _tap(t, 'open-api-tab-pos');
    expect(find.text('完成核對'), findsWidgets);
    repo.viewer = null;
    state.clear();
    await t.pumpAndSettle();
    expect(find.text('完成核對'), findsNothing);
    expect(_key('open-api-add'), findsNothing);
    expect(state.openApiVisible, isFalse);
  });

  testWidgets('分店資格查詢晚回來不會覆蓋另一家店；停用串接後也不能沿用', (t) async {
    final gate = Completer<bool>();
    final repo = _StoreRepo()..delayed = gate;
    final state = await _mount(t, repo);
    expect(state.openApiVisible, isFalse);
    await state.switchStore(state.memberships.last);
    await t.pumpAndSettle();
    expect(state.openApiVisible, isTrue);
    gate.complete(false);
    await t.pumpAndSettle();
    await _open(t);
    expect(find.text('乙店'), findsOneWidget);
    repo.allowed = false;
    await state.refreshRoles();
    await t.pumpAndSettle();
    expect(find.byType(OpenApiScreen), findsNothing);
    expect(state.openApiVisible, isFalse);
  });

  testWidgets('無法重新確認角色時關閉金鑰頁，恢復後先重查資格，移除店家也立即隱藏', (t) async {
    final repo = _StoreRepo();
    final state = await _mount(t, repo);
    await _open(t);
    repo.fail = true;
    expect(await state.refreshRoles(), isFalse);
    await t.pumpAndSettle();
    expect(state.openApiVisible, isFalse);
    expect(find.byType(OpenApiScreen), findsNothing);
    repo
      ..fail = false
      ..delayed = Completer<bool>();
    await state.refreshRoles();
    await t.pumpAndSettle();
    expect(state.openApiVisible, isFalse);
    repo.delayed!.complete(true);
    repo.delayed = null;
    await t.pumpAndSettle();
    expect(state.openApiVisible, isTrue);
    repo.missing = true;
    await state.reloadMembershipsKeep();
    await t.pumpAndSettle();
    expect(state.openApiVisible, isFalse);
    expect(find.byType(OpenApiScreen), findsNothing);
  });

  testWidgets('打卡平板不顯示入口，樣本店僅在示範模式可用', (t) async {
    final repo = _StoreRepo()..samples = true;
    final state = await _mount(t, repo);
    expect(state.openApiVisible, AppConfig.demo);
    repo
      ..samples = false
      ..kioskAccount = true;
    await state.refreshRoles();
    await t.pumpAndSettle();
    expect(state.openApiVisible, isFalse);
    await _tap(t, 'more-menu');
    expect(_key('more-open-api'), findsNothing);
  });
}
