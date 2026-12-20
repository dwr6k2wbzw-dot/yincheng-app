// 由 payable_manual_note_test.dart 在 Chrome 執行。使用示範資料，驗證從進貨切回帳單月份。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/vendor_check_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _PurchaseDemo extends DemoRepository {
  @override
  String get currentUserId => 'purchase-test';
}

void registerVendorPurchaseEntryBrowserTests() {
  test('說明能找到輸入總額和進貨核銷的差別', () {
    expect(searchFaq('只填總額').first.$2, contains('廠商名稱旁的「輸入廠商請款金額」'));
    expect(searchFaq('輸入廠商請款金額').first.$2, contains('進貨合計'));
    expect(searchFaq('進貨已核銷').first.$2, contains('不會自動轉帳'));
  });

  testWidgets('手機上不必展開月結廠商就能開始，切到上個月後返回進貨沿用該月', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repo = _PurchaseDemo();
    final members = await repo.myMemberships();
    final now = DateTime.now();
    final prev = DateTime(now.year, now.month - 1);
    final label = '${prev.year} 年 ${prev.month} 月';
    await tester.pumpWidget(AppScope(
      state: AppState(repo)..memberships = members,
      child: MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: PurchasesScreen(membership: members.first),
      ),
    ));
    await tester.pumpAndSettle();
    final start = find.byKey(const ValueKey('vendor-monthly-check'));
    expect(start, findsOneWidget);
    await tester.ensureVisible(start);
    await tester.pumpAndSettle();
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(find.byType(VendorCheckScreen), findsOneWidget);
    expect(tester.widget<VendorCheckScreen>(find.byType(VendorCheckScreen)).membership.storeId,
        members.first.storeId);
    await tester.tap(find.byTooltip('上個月').first);
    await tester.pumpAndSettle();
    expect(find.text(label), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(PurchasesScreen), findsOneWidget);
    expect(find.text(label), findsOneWidget);
    expect(start, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
