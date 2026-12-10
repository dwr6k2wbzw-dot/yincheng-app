// 實測 1210（測試分店1210）畫面的部分：會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/r27_screen_test.dart
// #15 新增品項、寫交接打了字要離開先問；#16 停用品項回到庫存頁馬上拿掉
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/handover_screen.dart';
import 'package:yincheng_ops/screens/stock_counts_screen.dart';
import 'package:yincheng_ops/theme.dart';

final _m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');

Future<DemoRepository> _pump(WidgetTester tester, Widget home) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = DemoRepository();
  await tester.runAsync(() => repo.signIn('owner@demo', 'x'));
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: Builder(
              builder: (c) => Scaffold(
                  body: Center(
                      child: TextButton(
                          onPressed: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => home)),
                          child: const Text('open'))))))));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('#15 新增品項：打了字按返回先問；留下來內容還在；沒打字直接離開', (tester) async {
    await _pump(tester, ProductFormScreen(membership: _m, categories: const []));
    await tester.enterText(find.widgetWithText(TextField, '品項名稱'), '測試商品甲');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('還沒儲存，要離開嗎？'), findsOneWidget);
    await tester.tap(find.byKey(const Key('unsaved-stay')));
    await tester.pumpAndSettle();
    expect(find.text('測試商品甲'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('unsaved-leave')));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('#15 新增品項：沒改直接離開不問', (tester) async {
    await _pump(tester, ProductFormScreen(membership: _m, categories: const []));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('還沒儲存，要離開嗎？'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('#15 寫交接：有取消鈕；打了字按取消先問，不會直接清掉', (tester) async {
    await _pump(tester, HandoverScreen(membership: _m));
    await tester.tap(find.text('寫交接'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '冰塊機漏水');
    await tester.tap(find.byKey(const Key('handover-sheet-cancel')));
    await tester.pumpAndSettle();
    expect(find.text('還沒儲存，要離開嗎？'), findsOneWidget);
    await tester.tap(find.byKey(const Key('unsaved-stay')));
    await tester.pumpAndSettle();
    expect(find.text('冰塊機漏水'), findsOneWidget);
    await tester.tap(find.byKey(const Key('handover-sheet-cancel')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('unsaved-leave')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('handover-sheet-cancel')), findsNothing);
  });
}
