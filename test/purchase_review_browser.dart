// 由 payable_manual_note_test.dart 的 Chrome 測試執行。不送照片或進貨到網路。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/number_field.dart';

const _png = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

class _TwoReceipts extends DemoRepository {
  int reads = 0;
  @override
  Future<List<CostCategory>> costCategories() async => [CostCategory('food', '餐食')];

  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async => const [];
  @override
  String get currentUserId => 'test-receipt-review-${identityHashCode(this)}';

  @override
  Future<SlipReading> readSlip(String storeId, String image) async {
    if (++reads == 1) {
      return SlipReading(vendor: '測試甲供應所', vendorSlipNo: 'AAA001', total: 6300, category: '餐食',
        items: [PurchaseItem(name: '測試甲品項', qty: 3, unitPrice: 1900, source: 'ai')]);
    }
    return SlipReading(vendor: '測試乙供應所', vendorSlipNo: 'BBB002', total: 500, items: []);
  }
}

class _RetryReceipts extends _TwoReceipts {
  final attempts = <NewPurchase>[];

  @override
  Future<SlipReading> readSlip(String storeId, String image) async =>
      SlipReading(vendor: '測試供應所', total: 500, category: '餐食', items: []);

  @override
  Future<String> savePurchaseWithItems({
    String? purchaseId,
    required NewPurchase purchase,
    List<PurchaseItem>? items,
    bool negate = false,
    String? expectedUpdatedAt,
    CashSource? cash,
  }) async {
    attempts.add(purchase);
    throw Exception('模擬照片上傳後存檔失敗');
  }
}

void registerPurchaseReviewTests() {
  testWidgets('進貨存檔失敗時重試沿用照片路徑，重拍只換照片路徑、不換表單編號', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _RetryReceipts();
    final m = (await repo.myMemberships()).first;
    await tester.pumpWidget(AppScope(
      state: AppState(repo)..current = m,
      child: MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: PurchaseFormScreen(membership: m, stockReceive: true, selectPhoto: (_) async => _png),
      ),
    ));
    await tester.pumpAndSettle();
    final save = find.byKey(const Key('purchase-save'));
    for (final target in [find.text('拍照'), save, save, find.text('重拍'), save]) {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    final tries = repo.attempts;
    expect(tries, hasLength(3));
    expect(tries.map((p) => p.clientRequestId).toSet(), hasLength(1));
    expect(tries.first.photoRequestId, isNotNull);
    expect(tries[1].photoRequestId, tries.first.photoRequestId);
    expect(tries.last.photoRequestId, isNotNull);
    expect(tries.last.photoRequestId, isNot(tries.first.photoRequestId));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('進貨重拍另一張無品項的單，廠商、單號、金額與明細都重新判斷', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _TwoReceipts();
    final m = (await repo.myMemberships()).first;

    await tester.pumpWidget(AppScope(
      state: AppState(repo)..current = m,
      child: MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: PurchaseFormScreen(membership: m, stockReceive: true, selectPhoto: (_) async => _png),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('purchase-manual')), findsOneWidget);
    expect(find.text('無單據手動記帳'), findsOneWidget);
    expect(find.textContaining('拍好會自動帶入'), findsNothing);
    expect(find.textContaining('沒有單據可以拍'), findsNothing);
    await tester.tap(find.text('拍照'));
    await tester.pumpAndSettle();
    expect(find.text('測試甲品項'), findsOneWidget);
    expect(find.byKey(const Key('purchase-difference')), findsOneWidget);
    expect(find.text('列為其他差額並儲存'), findsOneWidget);
    await tester.tap(find.text('重拍'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('purchase-difference')), findsNothing);
    expect(find.text('測試甲品項'), findsNothing);
    expect(find.text('測試乙供應所'), findsOneWidget);
    final slip = find.byKey(const Key('purchase-vendor-slip-no'));
    expect(tester.widget<TextField>(slip).controller!.text, 'BBB002');
    expect(tester.widget<NumberField>(find.byType(NumberField)).controller!.text, '500');
    expect(find.text('補品項（選填）'), findsOneWidget);
    expect(find.text('只填總額會記帳，不會入庫。'), findsOneWidget);
    await tester.enterText(slip, 'HAND003');
    await tester.tap(find.text('重拍'));
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing,
        reason: '辨識已完成，等候確認時應停止轉圈');
    await tester.tap(find.text('保留手動內容'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(slip).controller!.text, 'HAND003');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  for (final later in [true, false]) {
    testWidgets(later ? '稍後處理保留待入庫' : '只記帳不再提醒入庫', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(390, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _TwoReceipts();
      final m = (await repo.myMemberships()).first;
      final since = bizToday().subtract(const Duration(days: 30));
      final before = await repo.pendingStockPurchases(m.storeId, since);
      await tester.pumpWidget(AppScope(
        state: AppState(repo)..current = m,
        child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: Scaffold(body: Builder(builder: (context) => TextButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute<bool>(
              builder: (_) => PurchaseFormScreen(
                membership: m, stockReceive: true, selectPhoto: (_) async => _png,
              ),
            )),
            child: const Text('新增'),
          ))),
        ),
      ));
      await tester.pumpAndSettle();
      for (final target in [find.text('新增'), find.text('拍照'), find.byKey(const Key('purchase-save'))]) {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const Key('stock-receive-now')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing,
          reason: '畫面詢問入庫時，進貨已經儲存');
      expect(tester.widget<FilledButton>(find.byKey(const Key('purchase-save'))).onPressed, isNull,
          reason: '等候入庫決定期間不能再次記帳');
      await tester.tap(find.byKey(Key(later ? 'stock-receive-later' : 'stock-receive-skip')));
      await tester.pumpAndSettle();
      final pending = await repo.pendingStockPurchases(m.storeId, since);
      expect(pending.length, before.length + (later ? 1 : 0));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }
}
