// 由 payable_manual_note_test.dart 在 Chrome 執行。使用示範資料，驗證從進貨切回帳單月份。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/vendor_check_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _PurchaseDemo extends DemoRepository {
  @override
  String get currentUserId => 'purchase-test';
}

class _FirstPurchaseDemo extends _PurchaseDemo {
  int scans = 0;
  @override
  Future<SlipReading> readSlip(String storeId, String image) async {
    scans++;
    return SlipReading(vendor: '範例商行', vendorSlipNo: 'TEST101', total: 620, items: []);
  }

  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async => const [];
}

void registerVendorPurchaseEntryBrowserTests() {
  if (AppConfig.selfSignup) {
    testWidgets('進貨空頁照片只讀一次，帶回未儲存草稿時不覆蓋舊單', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final repo = _FirstPurchaseDemo();
      final member = Membership(storeId: 'camera-store', storeName: '測試店', role: Role.owner, displayName: '測試者');
      const photo = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
      for (var i = 0; i < 2; i++) {
        await tester.pumpWidget(AppScope(
          state: AppState(repo)..current = member,
          child: MaterialApp(theme: buildTheme(StorePalette.gold),
              home: PurchaseFormScreen(membership: member, initialPhoto: photo)),
        ));
        await tester.pumpAndSettle();
        expect(repo.scans, 1);
        expect(find.text('重拍'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      }
    });

    testWidgets('進貨空頁有拍送貨單、手動新增及月結進度，手動新增不直接記帳', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(960, 1704);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final repo = _FirstPurchaseDemo();
      final member = Membership(storeId: 'new-store', storeName: '測試店', role: Role.owner, displayName: '測試者');
      await tester.pumpWidget(AppScope(
        state: AppState(repo)..current = member,
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: PurchasesScreen(membership: member)),
      ));
      await tester.pumpAndSettle();
      final now = DateTime.now();
      if (DateTime(now.year, now.month) != bizMonth(now)) {
        await tester.tap(find.byTooltip('上個月').first);
        await tester.pumpAndSettle();
      }
      expect(find.text('拍送貨單'), findsOneWidget);
      expect(find.text('新增進貨'), findsNothing);
      expect(find.textContaining('尚無月結進貨'), findsOneWidget);
      await tester.tap(find.text('手動新增'));
      await tester.pumpAndSettle();
      expect(find.byType(PurchaseFormScreen), findsOneWidget);
      expect(tester.widget<PurchaseFormScreen>(find.byType(PurchaseFormScreen)).initialPhoto, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }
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
