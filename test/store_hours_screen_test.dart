// 營業時間與公休的畫面（ops 0215，修改清單 #37，公版）：選公休、不能每天都公休、清掉營業時間、存檔；店長只能看。
// AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/store_hours_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/store_hours.dart';
import 'package:yincheng_ops/screens/store_hours_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _Repo extends DemoRepository {
  final saved = <(List<int>, String?, String?)>[];
  @override
  Future<StoreHours> setStoreHours(String storeId,
      {required List<int> closed, String? open, String? close}) async {
    saved.add((closed, open, close));
    return StoreHours(closed: closed, open: open, close: close, saas: true);
  }
}

Membership _m(Role r) =>
    Membership(storeId: 'yc', storeName: '示範酒吧', role: r, displayName: '阿本');

Future<void> _pump(
    WidgetTester tester, _Repo repo, Role role, StoreHours h) async {
  SharedPreferences.setMockInitialValues({});
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比內建中文字型高一點
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = const Size(390 * 3, 1200 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: StoreHoursScreen(membership: _m(role), hours: h))));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('老闆：選公休、清掉營業時間、存檔', (tester) async {
    final repo = _Repo();
    await _pump(
        tester,
        repo,
        Role.owner,
        const StoreHours(
            closed: [1], open: '18:00', close: '02:00', saas: true));
    final t = tester.widget<Text>(find.byKey(const Key('hours-text'))).data!.replaceAll('\u2060', '');
    expect(t, '18:00–02:00（隔天）');

    await tester.tap(find.byKey(const Key('hours-closed-2')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('hours-clear')));
    await tester.pump();
    expect(find.text('還沒設定'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('hours-save')));
    await tester.tap(find.byKey(const Key('hours-save')));
    await tester.pumpAndSettle();
    expect(repo.saved, hasLength(1));
    expect(repo.saved.single.$1, [1, 2]);
    expect(repo.saved.single.$2, isNull);
    expect(repo.saved.single.$3, isNull);
    await tester.pump(const Duration(seconds: 4)); // 上方的「已儲存」提示 3 秒後收掉
  });

  testWidgets('不能每天都公休：寫在欄位下面、不送出', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, Role.owner,
        const StoreHours(closed: [1, 2, 3, 4, 5, 6], saas: true));
    await tester.tap(find.byKey(const Key('hours-closed-7')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('hours-save')));
    await tester.tap(find.byKey(const Key('hours-save')));
    await tester.pump();
    expect(find.text('不能每天都公休'), findsOneWidget);
    expect(repo.saved, isEmpty);
  });

  testWidgets('店長只能看：沒有儲存、沒有改營業時間', (tester) async {
    final repo = _Repo();
    await _pump(
        tester,
        repo,
        Role.manager,
        const StoreHours(
            closed: [1], open: '11:00', close: '21:00', saas: true));
    expect(find.text('只有老闆可以改。'), findsOneWidget);
    expect(find.byKey(const Key('hours-save')), findsNothing);
    expect(find.byKey(const Key('hours-set')), findsNothing);
    await tester.tap(find.byKey(const Key('hours-closed-3')));
    await tester.pump();
    expect(repo.saved, isEmpty);
  });
}
