// POS 報表上傳（老闆 2026-12-17）：匯入營收畫面只有酒吧、餐廳、咖啡廳看得到「報表來自」；早餐店、小吃店照舊。
// 畫面要用 AppScope（會載入網頁專用的程式），只能在瀏覽器跑：flutter test --platform chrome test/pos_import_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/store_features.dart';
import 'package:yincheng_ops/screens/revenue_import_screen.dart';
import 'package:yincheng_ops/theme.dart';

Future<void> _pump(WidgetTester tester, Membership m,
    {Size size = const Size(390, 844)}) async {
  await initializeDateFormatting('zh_TW');
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppScope(
      state: AppState(DemoRepository()),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: RevenueImportScreen(membership: m))));
  await tester.pumpAndSettle();
}

Membership _m(String name) => Membership(
    storeId: 's-$name', storeName: name, role: Role.owner, displayName: '示範');

void main() {
  tearDown(() {
    for (final n in ['測試酒吧', '測試咖啡', '測試早餐']) {
      StoreFeatures.remember('s-$n', n, null);
    }
  });

  testWidgets('酒吧：選 POS、看怎麼下載；選 Eats365 不用下載範本', (tester) async {
    StoreFeatures.remember('s-測試酒吧', '測試酒吧', const StoreFeatures(storeKind: 'bar'));
    await _pump(tester, _m('測試酒吧'));
    expect(find.text('匯入營收'), findsOneWidget);
    expect(find.text('報表來自'), findsOneWidget);
    for (final s in ['自動辨識', 'iCHEF', 'Eats365', '肚肚', '其他']) {
      expect(find.widgetWithText(ChoiceChip, s), findsOneWidget);
    }
    expect(find.text('下載範本'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Eats365'));
    await tester.pumpAndSettle();
    expect(find.textContaining('交易報表'), findsOneWidget);
    expect(find.text('下載範本'), findsNothing);
    expect(find.text('選 Eats365 的報表'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('咖啡廳、電腦寬度也一樣有', (tester) async {
    StoreFeatures.remember('s-測試咖啡', '測試咖啡', const StoreFeatures(storeKind: 'cafe'));
    await _pump(tester, _m('測試咖啡'), size: const Size(1280, 800));
    expect(find.text('報表來自'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('早餐店、小吃店：照舊，沒有 POS 報表', (tester) async {
    StoreFeatures.remember('s-測試早餐', '測試早餐', const StoreFeatures(storeKind: 'other'));
    await _pump(tester, _m('測試早餐'));
    expect(find.text('把過去的營收搬過來'), findsOneWidget);
    expect(find.text('報表來自'), findsNothing);
    expect(find.byType(ChoiceChip), findsNothing);
  });
}
