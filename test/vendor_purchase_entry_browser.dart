// 由 payable_manual_note_test.dart 在 Chrome 執行，使用示範資料。進貨頁只記進貨、看明細，核對在帳務（老闆 2026-12-22）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _PurchaseDemo extends DemoRepository {
  @override
  String get currentUserId => 'purchase-test';
}

class _EmptyPurchaseDemo extends _PurchaseDemo {
  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async => const [];
}

/// 兩家店、掌燈兩種建置都跑（掌燈的從 saas_small_7_3_screen_test.dart）
void registerPurchaseButtonTest() {
  // 掌燈原本另外放一張「拍送貨單／手動新增」的卡片，跟兩家店不一樣（老闆 2026-12-30：為什麼不一樣）
  testWidgets('這個月還沒有進貨：掌燈跟兩家店一樣，右下角「新增進貨」', (tester) async {
    await initializeDateFormatting('zh_TW');
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(960, 1704);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final member = Membership(storeId: 'new-store', storeName: '測試店', role: Role.owner, displayName: '測試者');
    await tester.pumpWidget(AppScope(
      state: AppState(_EmptyPurchaseDemo())..current = member,
      child: MaterialApp(theme: buildTheme(StorePalette.gold), home: PurchasesScreen(membership: member)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('本月還沒有進貨'), findsNothing);
    expect(find.text('拍送貨單'), findsNothing);
    expect(find.widgetWithText(FloatingActionButton, '新增進貨'), findsOneWidget);
    await tester.tap(find.text('新增進貨'));
    await tester.pumpAndSettle();
    expect(find.byType(PurchaseFormScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}

void registerVendorPurchaseEntryBrowserTests() {
  registerPurchaseButtonTest();
  test('說明找得到怎麼對帳、勾為什麼不見、核銷跟付款的差別', () {
    expect(searchFaq('怎麼對帳').first.$2, contains('就勾「已核對」'));
    expect(searchFaq('廠商請款金額').first.$2, contains('差多少'));
    expect(searchFaq('已核對不見了').first.$2, contains('自動取消「已核對」'));
    expect(searchFaq('進貨已核銷').first.$2, contains('不會自動轉帳'));
    expect(helpGuides.any((g) => g.steps.any((x) => x.$2.contains('月結對帳'))), isFalse);
  });

  testWidgets('進貨頁、點進廠商都沒有對帳入口，明細照樣看得到', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repo = _PurchaseDemo();
    final members = await repo.myMemberships();
    await tester.pumpWidget(AppScope(
      state: AppState(repo)..memberships = members,
      child: MaterialApp(theme: buildTheme(StorePalette.gold), home: PurchasesScreen(membership: members.first)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('上個月').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('對帳'), findsNothing);
    await tester.tap(find.text('月結廠商'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('酒水').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('對帳'), findsNothing);
    await tester.tap(find.text('示範酒商A').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('對帳'), findsNothing);
    expect(find.textContaining('月合計'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
