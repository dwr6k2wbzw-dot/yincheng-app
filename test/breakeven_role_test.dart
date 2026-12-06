// 總覽打平、淨利目標只給這家店的老闆、店長看，而且要這次打開已經向資料庫確認過身分（複審 2026-12-06 P2）：
// 先用手機裡的店家清單進來、還沒確認時不顯示；設定視窗開著時被降成員工就自己關掉。
// App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/breakeven_role_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/dashboard_screen.dart';
import 'package:yincheng_ops/theme.dart';

Future<AppState> _open(WidgetTester tester, {required bool confirmed}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1440, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = DemoRepository();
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
}
