// 總覽打平、淨利目標只給這家店的老闆、店長看，而且要這次打開已經向資料庫確認過身分（複審 2026-12-06 P2）：
// 先用手機裡的店家清單進來、還沒確認時不顯示；設定視窗開著時被降成員工就自己關掉。
// App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/breakeven_role_test.dart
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
import 'package:yincheng_ops/screens/dashboard_screen.dart';
import 'package:yincheng_ops/theme.dart';

/// 「資料庫」那邊的身分：[demoteTo] 設了，就把老闆那家店的身分換掉（模擬老闆在別台裝置降權）
/// [offline] 設了就讀不到（模擬沒網路）；[hold] 設了，每次查詢都等測試自己放行（模擬回應先後顛倒）
class _Repo extends DemoRepository {
  Role? demoteTo;
  bool offline = false;
  bool hold = false;
  final held = <Completer<void>>[];
  @override
  bool get isSignedIn => true;
  @override
  Future<List<Membership>> myMemberships() async {
    final role = demoteTo; // 送出查詢當下的身分
    if (hold) {
      final c = Completer<void>();
      held.add(c);
      await c.future;
    }
    if (offline) throw Exception('沒網路');
    return [
      for (final m in await super.myMemberships()) role != null && m.role == Role.owner ? _as(m, role) : m
    ];
  }
}

Future<AppState> _open(WidgetTester tester, {required bool confirmed, _Repo? repo}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1440, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  repo ??= _Repo();
  final state = AppState(repo);
  state.memberships = await repo.myMemberships();
  state.current = state.memberships.firstWhere((m) => m.role == Role.owner);
  state.rolesConfirmed = confirmed;
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: Scaffold(
            body: Builder(
                builder: (c) => DashboardScreen(membership: AppScope.of(c).current!)),
          ))));
  await tester.pumpAndSettle();
  return state;
}

Membership _as(Membership m, Role role) =>
    Membership(storeId: m.storeId, storeName: m.storeName, role: role, displayName: m.displayName);

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('身分還沒確認：不顯示打平、目標和設定按鈕；確認是老闆之後才出現', (tester) async {
    final state = await _open(tester, confirmed: false);
    expect(find.byKey(const Key('breakeven-edit')), findsNothing);
    expect(find.textContaining('距淨利目標'), findsNothing);
    state.rolesConfirmed = true;
    state.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-edit')), findsOneWidget);
  });

  testWidgets('設定視窗開著時被降成員工：視窗自己關掉，按鈕也不見', (tester) async {
    final state = await _open(tester, confirmed: true);
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsOneWidget);
    state.current = _as(state.current!, Role.staff);
    state.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    expect(find.text('打平・淨利目標'), findsNothing);
  });

  testWidgets('在別台裝置被降權：重新確認身分後，開著的視窗關掉、卡片也不再顯示打平和目標', (tester) async {
    final repo = _Repo();
    final state = await _open(tester, confirmed: true, repo: repo);
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsOneWidget);
    repo.demoteTo = Role.staff;
    await state.refreshRoles();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    expect(find.byKey(const Key('breakeven-edit')), findsNothing);
    expect(find.textContaining('距淨利目標'), findsNothing);
  });

  testWidgets('按設定時先確認身分：資料庫那邊已經降權就不打開視窗', (tester) async {
    final repo = _Repo();
    await _open(tester, confirmed: true, repo: repo);
    repo.demoteTo = Role.staff;
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    expect(find.byKey(const Key('breakeven-edit')), findsNothing);
  });

  testWidgets('確認身分失敗（沒網路）：打平和目標先收起來、開著的視窗關掉；按設定也不打開', (tester) async {
    final repo = _Repo();
    final state = await _open(tester, confirmed: true, repo: repo);
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsOneWidget);
    repo.offline = true;
    expect(await state.refreshRoles(), isFalse);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    expect(find.byKey(const Key('breakeven-edit')), findsNothing);
    expect(find.textContaining('距淨利目標'), findsNothing);
    // 網路回來、身分確認是老闆：重新出現
    repo.offline = false;
    expect(await state.refreshRoles(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-edit')), findsOneWidget);
    // 按下時剛好斷線：不打開，提示稍後再試
    repo.offline = true;
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    expect(find.textContaining('確認不到你的身分'), findsOneWidget);
  });

  testWidgets('先送出的舊查詢比較晚回來：不會蓋掉已經生效的降權', (tester) async {
    final repo = _Repo();
    final state = await _open(tester, confirmed: true, repo: repo);
    repo.hold = true;
    final older = state.refreshRoles(); // 送出時還是老闆
    repo.demoteTo = Role.staff;
    final newer = state.refreshRoles(); // 送出時已降成員工
    repo.held[1].complete();
    expect(await newer, isTrue);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-edit')), findsNothing);
    repo.held[0].complete();
    expect(await older, isFalse);
    await tester.pumpAndSettle();
    expect(state.current!.role, Role.staff);
    expect(find.byKey(const Key('breakeven-edit')), findsNothing);
    expect(find.textContaining('距淨利目標'), findsNothing);
  });

  testWidgets('登出後，登出前送出的查詢才回來：不會把身分套回去', (tester) async {
    final repo = _Repo();
    final state = await _open(tester, confirmed: true, repo: repo);
    repo.hold = true;
    final pending = state.refreshRoles();
    state.clear();
    repo.held[0].complete();
    expect(await pending, isFalse);
    expect(state.memberships, isEmpty);
    expect(state.rolesConfirmed, isFalse);
  });
}
