// 公版的庫存頁：待入庫、一行一行確認加進庫存、目前庫存＝盤點＋之後入庫、叫貨單（ops 0203，修改清單 #50）。
// 兩家店（saas: false）照舊只看最後盤點量、沒有待入庫和叫貨單。品項、廠商都是虛構。
// AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/stock_receive_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/subscription.dart';
import 'package:yincheng_ops/screens/product_import_screen.dart';
import 'package:yincheng_ops/screens/stock_counts_screen.dart';
import 'package:yincheng_ops/screens/stock_order_screen.dart';
import 'package:yincheng_ops/screens/stock_receive_screen.dart';
import 'package:yincheng_ops/theme.dart';

/// 還沒有任何庫存品項的店
class _NoProducts extends DemoRepository {
  @override
  Future<List<Product>> products(String storeId) async => const [];
}

final _owner = Membership(
    storeId: 'yc', storeName: '示範酒吧', role: Role.owner, displayName: '阿本');

Future<String> _buy(DemoRepository repo) => repo.savePurchaseWithItems(
      purchase: NewPurchase(
        storeId: 'yc',
        purchaseDate: bizToday(),
        categoryCode: 'yc_drink',
        vendorName: '示範酒商C',
        amount: 1500,
        paidBy: 'vendor',
        clientRequestId: 'stock-receive-screen',
      ),
      items: [
        PurchaseItem(name: "Hendrick's Gin", qty: 3, unit: '瓶', unitPrice: 400),
        PurchaseItem(name: '大紙箱', qty: 1, unitPrice: 50),
        PurchaseItem(name: '其他差額（運費、稅、折讓）', qty: 1, unitPrice: 250),
      ],
    );

Future<void> _pump(
    WidgetTester tester, DemoRepository repo, Widget home, {bool readOnly = false}) async {
  SharedPreferences.setMockInitialValues({});
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比內建中文字型高一點
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = const Size(390 * 3, 1600 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final state = AppState(repo);
  if (readOnly) state.sub = const SubscriptionStatus(managed: true, access: 'readonly');
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(key: UniqueKey(), theme: buildTheme(StorePalette.gold), home: home)));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('盤點預填標出上次和估計，未知留空，手動輸入 0 和確認估計才列入送出', (tester) async {
    final repo = DemoRepository();
    await _pump(tester, repo, StockCountScreen(
      membership: _owner,
      saas: true,
      products: [
        Product('p2', '白桃果汁', '酒水', '瓶'),
        Product('p4', '糖漿', '酒水', '瓶'),
        Product('p1', '奶油', '餐食', '盒', countCycle: 'daily'),
        Product('p5', '檸檬', '餐食', '顆', countCycle: 'weekly'),
      ],
      last: {
        'p2': LastCount(3, bizToday()),
        'p1': LastCount(1.4, bizToday().subtract(const Duration(days: 2))),
        'p5': LastCount(34, bizToday().subtract(const Duration(days: 2))),
      },
      current: const {'p2': 5},
    ));
    expect(find.text('未盤・上次 3 瓶・估計 5 瓶'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('count-type-p4')), matching: find.text('0')), findsNothing);
    expect(find.text('完成盤點（已盤 0 項）'), findsOneWidget);
    await tester.tap(find.text('填實際數量'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('完成盤點（已盤 0 項）'), findsOneWidget);
    await tester.tap(find.text('填實際數量'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '0');
    await tester.tap(find.text('確定'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('照 5 瓶'));
    await tester.pumpAndSettle();
    expect(find.text('已盤'), findsNWidgets(2));
    await tester.tap(find.text('完成盤點（已盤 2 項）'));
    await tester.pumpAndSettle();
    expect(find.text('重點品項還有 1 項該盤。'), findsOneWidget);
    expect(find.text('這次會更新 2 項。其餘 2 項維持原數量。'), findsOneWidget);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    final saved = await repo.countLines((await repo.stockCounts('yc')).first.id);
    expect({for (final row in saved) row.productId: row.qty}, {'p2': 5, 'p4': 0});
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('公版重點進度與開瓶餘量，切換成數保留整瓶數', (tester) async {
    await _pump(tester, DemoRepository(), StockCountsScreen(membership: _owner, saas: true));
    expect(find.text('已盤 1／4'), findsOneWidget);
    await tester.tap(find.text('開始盤點'));
    await tester.pumpAndSettle();
    expect(find.text('開瓶剩幾成'), findsWidgets);
    await tester.tap(find.byKey(const Key('count-fraction-p2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('＋4 成').last);
    await tester.pumpAndSettle();
    expect(find.text('3.4'), findsOneWidget);
    expect(find.text('已盤'), findsOneWidget);
    expect(find.text('完成盤點（已盤 1 項）'), findsOneWidget);
  });

  testWidgets('公版空庫存可直接開新增品項及匯入，正職不顯示匯入', (tester) async {
    final repo = _NoProducts();
    await _pump(tester, repo, StockCountsScreen(membership: _owner, saas: true));
    await tester.tap(find.text('新增品項'));
    await tester.pumpAndSettle();
    expect(find.byType(ProductFormScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('匯入 Excel'));
    await tester.pumpAndSettle();
    expect(find.byType(ProductImportScreen), findsOneWidget);
    await _pump(tester, repo, StockCountsScreen(membership: _owner.withRole(Role.staff), saas: true));
    expect(find.text('新增品項'), findsOneWidget);
    expect(find.text('匯入 Excel'), findsNothing);
    await _pump(tester, repo, StockCountsScreen(membership: _owner, saas: false));
    expect(find.text('新增品項'), findsNothing);
    expect(find.text('匯入 Excel'), findsNothing);
  });

  testWidgets('空庫存只能看時，捷徑不會開啟寫入表單', (tester) async {
    await _pump(tester, _NoProducts(), StockCountsScreen(membership: _owner, saas: true), readOnly: true);
    for (final label in ['新增品項', '匯入 Excel']) {
      // 點到的是上層的唯讀遮罩，不會直接命中按鈕。
      await tester.tapAt(tester.getCenter(find.text(label)));
      await tester.pumpAndSettle();
      expect(find.textContaining('只能看、不能新增或修改'), findsOneWidget);
      expect(find.byType(ProductFormScreen), findsNothing);
      expect(find.byType(ProductImportScreen), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('收貨量已超過手動輸入上限，減 1 不會截掉超過 9999 的部分', (tester) async {
    await _pump(tester, DemoRepository(), StockCountScreen(
      membership: _owner,
      products: [Product('large', '散裝食材', '餐食', '克')],
      last: const {},
      current: const {'large': 25000.25},
    ));
    final add = find.ancestor(of: find.byIcon(Icons.add_circle_outline), matching: find.byType(IconButton));
    expect(tester.widget<IconButton>(add).onPressed, isNull);
    await tester.tap(find.byTooltip('減 1'));
    await tester.pumpAndSettle();
    expect(find.text('24999.25'), findsWidgets);
  });

  testWidgets('待入庫 → 一行一行確認 → 庫存加上去、待入庫消失', (tester) async {
    final repo = DemoRepository();
    final id = await tester.runAsync(() => _buy(repo));
    await _pump(
        tester, repo, StockCountsScreen(membership: _owner, saas: true));
    expect(find.text('估計庫存'), findsOneWidget);
    expect(find.text('待入庫・1 筆進貨、2 項'), findsOneWidget);
    expect(find.textContaining('點開進貨單'), findsNothing);
    // Hendrick's 盤了 1.4 瓶，低於安全量 2
    expect(find.text('低於安全量・2 項'), findsOneWidget);

    await tester.tap(find.byKey(Key('stock-pending-$id')));
    await tester.pumpAndSettle();
    expect(find.byType(StockReceiveScreen), findsOneWidget);
    // 名字對得到：預先帶入，但還沒確認
    expect(find.text("加進「Hendrick's Gin」 3\u00a0瓶"), findsOneWidget);
    expect(find.text('新品・沒寫單位，點開填好'), findsOneWidget);
    expect(find.text('打勾後就能存'), findsOneWidget);

    await tester.tap(find.byKey(Key('stock-receive-check-$id#0')));
    await tester.pumpAndSettle();
    expect(find.text('加進庫存・已確認 1／2 行'), findsOneWidget);

    // 大紙箱：不入庫存
    await tester.tap(find.byKey(Key('stock-receive-line-$id#1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不入庫存').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('stock-receive-line-ok')));
    await tester.pumpAndSettle();
    expect(find.text('加進庫存・已確認 2／2 行'), findsOneWidget);

    await tester.tap(find.byKey(const Key('stock-receive-save')));
    await tester.pumpAndSettle();
    expect(find.byType(StockReceiveScreen), findsNothing);
    expect(find.byKey(const Key('stock-pending-card')), findsNothing);
    // 1.4 ＋ 3 ＝ 4.4，不缺了
    expect(find.text('4.4 瓶', findRichText: true), findsOneWidget);
    expect(find.textContaining('＋入庫 3'), findsOneWidget);
    expect(find.text('低於安全量・1 項'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5)); // 上方的「已加進庫存」提示收起來
    await tester.tap(find.text('4.4 瓶', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.text('上次 1.4 瓶・估計 4.4 瓶'), findsOneWidget);
  });

  testWidgets('退貨頁標題、提示、數量一致，7 瓶退 1 瓶剩 6 瓶', (tester) async {
    final repo = DemoRepository();
    Future<String> slip(String ref, double qty, bool returning) =>
        repo.savePurchaseWithItems(
          purchase: NewPurchase(
            storeId: 'yc', purchaseDate: bizToday(), categoryCode: 'yc_drink',
            vendorName: '示範酒商C', amount: returning ? -100 : 560,
            paidBy: 'vendor', clientRequestId: ref,
          ),
          items: [PurchaseItem(name: "Hendrick's Gin", qty: qty, unit: '瓶', unitPrice: 100)],
          negate: returning,
        );
    final id = await tester.runAsync(() async {
      final incoming = await slip('receive-gin', 5.6, false);
      final line = (await repo.stockReceiveLines(incoming)).single;
      await repo.receiveStock(incoming, [StockReceiveDecision(line.itemId, 'p1', 5.6)]);
      expect((await repo.latestStock('yc'))['p1']!.qty, closeTo(7, .0001));
      return slip('return-gin', 1, true);
    });
    await _pump(tester, repo, StockCountsScreen(membership: _owner, saas: true));
    expect(find.text('退貨待扣庫存・1 筆、1 項'), findsOneWidget);
    expect(find.textContaining('點開退貨單'), findsNothing);
    expect(find.byKey(const Key('stock-pending-card')), findsNothing);
    await tester.tap(find.byKey(Key('stock-pending-$id')));
    await tester.pumpAndSettle();
    expect(find.text('退貨扣庫存'), findsOneWidget);
    await tester.tap(find.byKey(Key('stock-receive-check-$id#0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('stock-receive-save')));
    await tester.pumpAndSettle();
    expect(find.text('已扣除 1 瓶'), findsOneWidget);
    expect(find.text('6 瓶', findRichText: true), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('庫存分類會帶進盤點，離開未送出後顯示進度', (tester) async {
    final repo = DemoRepository();
    await _pump(tester, repo, StockCountsScreen(membership: _owner, saas: true));
    await tester.tap(find.text('餐食').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('盤點餐食 2 項'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('count-keep-p1')), findsNothing);
    await tester.tap(find.byKey(const Key('count-keep-p5')));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('回庫存頁按「繼續盤點」'), findsOneWidget);
    await tester.tap(find.byKey(const Key('unsaved-leave')));
    await tester.pumpAndSettle();
    expect(find.text('繼續盤點 1/6'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('繼續盤點 1/6'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('酒水 0/4'));
    await tester.pumpAndSettle();
    expect(find.text('另有 1 項已盤，完成時會一起送出。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('count-keep-p1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成盤點（已盤 2 項）'));
    await tester.pumpAndSettle();
    expect(find.text('這次會更新 2 項。其餘 4 項維持原數量。'), findsOneWidget);
    expect(find.text('其中 1 項已盤，但目前清單沒顯示。'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '完成'));
    await tester.pumpAndSettle();
    expect(find.byType(StockCountScreen), findsNothing);
    final submitted = (await repo.stockCounts('yc')).first;
    expect(submitted.status, CountStatus.submitted);
    final saved = await repo.countLines(submitted.id);
    expect({for (final row in saved) row.productId: row.qty}, {'p5': 34.0, 'p1': 1.4});
    expect(find.text('繼續盤點 1/6'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('一行設定：單位不同不帶數量、要換算；新增成庫存品項', (tester) async {
    final repo = DemoRepository();
    final id = await tester.runAsync(() => repo.savePurchaseWithItems(
          purchase: NewPurchase(
              storeId: 'yc',
              purchaseDate: bizToday(),
              categoryCode: 'yc_drink',
              vendorName: '示範酒商D',
              amount: 960,
              paidBy: 'vendor',
              clientRequestId: 'tonic'),
          items: [
            PurchaseItem(name: '通寧水 200ml', qty: 2, unit: '箱', unitPrice: 480)
          ],
        ));
    await _pump(
        tester, repo, StockReceiveScreen(membership: _owner, purchaseId: id!));
    expect(find.text('選擇類別，新增品項'), findsOneWidget);
    await tester.tap(find.byKey(Key('stock-receive-line-$id#0')));
    await tester.pumpAndSettle();
    // 找不到品項就直接選類別，畫面不列出無關品項。
    expect(find.text('檸檬'), findsNothing);
    await tester.tap(find.byKey(const Key('stock-receive-line-ok')));
    await tester.pumpAndSettle();
    expect(find.text('請選擇類別'), findsOneWidget);
    await tester.tap(find.text('酒水'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('stock-receive-unit')), '罐');
    await tester.pumpAndSettle();
    expect(find.text('單據寫「箱」，庫存用「罐」算，請換算成幾罐'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('stock-receive-qty')), '48');
    await tester.tap(find.byKey(const Key('stock-receive-line-ok')));
    await tester.pumpAndSettle();
    expect(find.text('新品・加到「酒水」 48\u00a0罐'), findsOneWidget);
    expect(find.text('加進庫存・已確認 1／1 行'), findsOneWidget);
    expect((await repo.products('yc')).any((p) => p.name == '通寧水 200ml'), isFalse);
    await tester.tap(find.byKey(const Key('stock-receive-save')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    final made = (await tester.runAsync(() => repo.products('yc')))!
        .where((p) => p.name == '通寧水 200ml')
        .single;
    expect(made.unit, '罐');
    expect(made.category, '酒水');
    expect((await repo.stockReceiveLines(id)).single.stockQty, 48);
  });

  testWidgets('叫貨單：補到安全量、照之前的廠商分、改數量和廠商、複製文字', (tester) async {
    final repo = DemoRepository();
    await _pump(
        tester, repo, StockCountsScreen(membership: _owner, saas: true));
    await tester.tap(find.byKey(const Key('stock-order-open')));
    await tester.pumpAndSettle();
    expect(find.byType(StockOrderScreen), findsOneWidget);
    expect(find.text('示範酒商A'), findsOneWidget);
    expect(find.text('示範酒商B'), findsOneWidget);
    expect(find.textContaining("・Hendrick's Gin 1 瓶"), findsOneWidget);
    expect(find.textContaining('・Campari 1 瓶'), findsOneWidget);
    expect(find.byKey(const Key('stock-order-copy-示範酒商A')), findsOneWidget);

    // Campari 改成 3 瓶、改跟示範酒商A 叫 → 兩項併成一段
    await tester.tap(find.byKey(const Key('stock-order-item-p3')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('stock-order-qty')), '3');
    await tester.enterText(
        find.byKey(const Key('stock-order-vendor')), '示範酒商A');
    await tester.tap(find.byKey(const Key('stock-order-line-ok')));
    await tester.pumpAndSettle();
    expect(find.text('示範酒商B'), findsNothing);
    expect(
      find.text(
          "示範酒商A 您好，這裡是示範酒吧，想跟您叫貨：\n・Campari 3 瓶\n・Hendrick's Gin 1 瓶\n麻煩回覆可以送貨的時間，謝謝！"),
      findsOneWidget,
    );
  });

  testWidgets('同一張單兩行同名：辨識建議照順序各用各的（Codex P2）', (tester) async {
    final repo = DemoRepository();
    final tonic = await tester.runAsync(() => repo.saveProduct('yc', Product('', '通寧水', '酒水', '罐')));
    final id = await tester.runAsync(() => repo.savePurchaseWithItems(
          purchase: NewPurchase(
              storeId: 'yc',
              purchaseDate: bizToday(),
              categoryCode: 'yc_drink',
              vendorName: '示範酒商D',
              amount: 1440,
              paidBy: 'vendor',
              clientRequestId: 'tonic-twice'),
          items: [
            PurchaseItem(name: '通寧水', qty: 1, unit: '箱', unitPrice: 480),
            PurchaseItem(name: '通寧水', qty: 2, unit: '箱', unitPrice: 480),
          ],
        ));
    await _pump(
        tester,
        repo,
        StockReceiveScreen(
            membership: _owner, purchaseId: id!, hints: [('通寧水', tonic, 24), ('通寧水', tonic, 48)]));
    expect(find.text('加進「通寧水」 24\u00a0罐'), findsOneWidget);
    expect(find.text('加進「通寧水」 48\u00a0罐'), findsOneWidget);
  });

  testWidgets('換成單位不同的品項：數量清空要重打；換回同單位的帶單據數量（Codex P2）', (tester) async {
    final repo = DemoRepository();
    final id = await tester.runAsync(() => _buy(repo));
    await _pump(tester, repo, StockReceiveScreen(membership: _owner, purchaseId: id!));
    await tester.tap(find.byKey(Key('stock-receive-line-$id#0')));
    await tester.pumpAndSettle();
    String qty() => tester
        .widget<TextField>(find.descendant(of: find.byKey(const Key('stock-receive-qty')), matching: find.byType(TextField)))
        .controller!
        .text;
    expect(qty(), '3');
    await tester.tap(find.byKey(const Key('stock-receive-find')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('stock-receive-search')), '檸');
    await tester.pumpAndSettle();
    await tester.tap(find.text('檸檬'));
    await tester.pumpAndSettle();
    expect(qty(), '', reason: '檸檬用「顆」算，3 瓶不能變成 3 顆');
    await tester.tap(find.byKey(const Key('stock-receive-find')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('stock-receive-search')), 'Camp');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Campari'));
    await tester.pumpAndSettle();
    expect(qty(), '3');
    // 全形的小數點照樣認得、兩位小數照實記：０．２５ → 0.25，不會變成 25 或 0.3（Codex P2）
    await tester.enterText(find.byKey(const Key('stock-receive-qty')), '０．２５');
    await tester.pumpAndSettle();
    expect(qty(), '0.25');
    await tester.tap(find.byKey(const Key('stock-receive-line-ok')));
    await tester.pumpAndSettle();
    expect(find.text('加進「Campari」 0.25\u00a0瓶'), findsOneWidget);
    // 再打開不改就確認：數量不變
    await tester.tap(find.byKey(Key('stock-receive-line-$id#0')));
    await tester.pumpAndSettle();
    expect(qty(), '0.25');
  });

  testWidgets('還沒有任何庫存品項：待入庫照樣列，可以回去用單據上的品項新增（Codex P2）', (tester) async {
    final repo = _NoProducts();
    final id = await tester.runAsync(() => _buy(repo));
    await _pump(tester, repo, StockCountsScreen(membership: _owner, saas: true));
    expect(find.text('還沒有盤點品項'), findsOneWidget);
    expect(find.text('新增品項'), findsNothing);
    expect(find.text('匯入 Excel'), findsNothing);
    expect(find.byKey(Key('stock-pending-$id')), findsOneWidget);
  });

  testWidgets('讀螢幕軟體：整行念出品名和決定；打勾是核取方塊，點了只打勾、不打開設定', (tester) async {
    final handle = tester.ensureSemantics();
    final repo = DemoRepository();
    final id = await tester.runAsync(() => _buy(repo));
    await _pump(tester, repo, StockReceiveScreen(membership: _owner, purchaseId: id!));
    expect(find.bySemanticsLabel("Hendrick's Gin，單據 3 瓶，加進「Hendrick's Gin」 3\u00a0瓶"), findsOneWidget);
    tester.semantics.tap(find.semantics.byLabel("確認：Hendrick's Gin"));
    await tester.pumpAndSettle();
    expect(find.text('加進庫存・已確認 1／2 行'), findsOneWidget);
    expect(find.byKey(const Key('stock-receive-line-ok')), findsNothing);
    handle.dispose();
  });

  Future<String> slip(DemoRepository repo, String ref, List<String> names, {String unit = '瓶', String vendor = '示範酒商D'}) =>
      repo.savePurchaseWithItems(
        purchase: NewPurchase(
          storeId: 'yc', purchaseDate: bizToday(), categoryCode: 'yc_drink',
          vendorName: vendor, amount: 100, paidBy: 'vendor', clientRequestId: ref,
        ),
        items: [for (final name in names) PurchaseItem(name: name, qty: 2, unit: unit, unitPrice: 50)],
      );

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('新品取消或取消勾選不建檔，同張單同規格兩行只建一個品項', (tester) async {
    final repo = DemoRepository();
    final id = await tester.runAsync(() => slip(repo, 'syrup', ['糖漿 700ml', '糖漿 0.7L']));
    await _pump(tester, repo, StockReceiveScreen(membership: _owner, purchaseId: id!));
    Future<void> start() async {
      await tapKey(tester, 'stock-receive-line-$id#0');
      await tester.tap(find.text('酒水'));
      await tester.pumpAndSettle();
    }
    await start();
    Navigator.of(tester.element(find.byKey(const Key('stock-receive-line-ok')))).pop();
    await tester.pumpAndSettle();
    await start();
    await tapKey(tester, 'stock-receive-line-ok');
    await tapKey(tester, 'stock-receive-check-$id#0');
    expect(find.text('選擇類別，新增品項'), findsNWidgets(2));
    expect((await repo.products('yc')).any((p) => p.name.startsWith('糖漿')), isFalse);
    await start();
    await tapKey(tester, 'stock-receive-line-ok');
    await tapKey(tester, 'stock-receive-check-$id#1');
    await tapKey(tester, 'stock-receive-save');
    await tester.pump(const Duration(seconds: 5));
    final product = (await repo.products('yc')).singleWhere((p) => p.name.startsWith('糖漿'));
    expect((await repo.stockReceiveLines(id)).map((l) => l.productId), [product.id, product.id]);
    expect((await repo.latestStock('yc'))[product.id]?.qty, 4);
  });

  testWidgets('相似品名要先選，入庫後同廠商才會沿用，不會帶入舊數量', (tester) async {
    final repo = DemoRepository();
    const name = '香水檸檬';
    final id = await tester.runAsync(() => slip(repo, 'fruit', [name], unit: '顆'));
    await _pump(tester, repo, StockReceiveScreen(membership: _owner, purchaseId: id!, hints: const [(name, 'p5', 8)]));
    expect(find.text('有相似品項，請確認'), findsOneWidget);
    await tapKey(tester, 'stock-receive-check-$id#0');
    expect(find.text('可能是同一品項'), findsOneWidget);
    expect(find.text('Campari'), findsNothing);
    expect(find.byKey(const Key('stock-receive-qty')), findsNothing);
    await tester.tap(find.text('檸檬'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('stock-receive-qty')), '5');
    await tapKey(tester, 'stock-receive-line-ok');
    await tapKey(tester, 'stock-receive-save');
    await tester.pump(const Duration(seconds: 5));
    final next = await tester.runAsync(() => slip(repo, 'fruit2', [name], unit: '顆'));
    await _pump(tester, repo, StockReceiveScreen(key: ValueKey(next), membership: _owner, purchaseId: next!));
    expect(find.text('加進「檸檬」 2\u00a0顆'), findsOneWidget);
    expect(find.text('打勾後就能存'), findsOneWidget, reason: '上次改過數量（單據 2、收 5），這次先看一眼');
    await tapKey(tester, 'stock-receive-check-$next#0');
    await tapKey(tester, 'stock-receive-save');
    await tester.pump(const Duration(seconds: 5));
    expect((await repo.stockReceiveLines(next)).single.stockQty, 2);
    final other = await tester.runAsync(() => slip(repo, 'fruit3', [name], unit: '顆', vendor: '其他水果行'));
    await _pump(tester, repo, StockReceiveScreen(key: ValueKey(other), membership: _owner, purchaseId: other!));
    expect(find.text('有相似品項，請確認'), findsOneWidget);
  });

  testWidgets('不同容量不會跟著辨識建議，也不會出現在可選清單', (tester) async {
    final repo = DemoRepository();
    const name = '果汁 1000ml';
    final small = await repo.saveProduct('yc', Product('', '果汁 700ml', '酒水', '瓶'));
    final id = await tester.runAsync(() => slip(repo, 'juice', [name]));
    await _pump(tester, repo, StockReceiveScreen(membership: _owner, purchaseId: id!, hints: [(name, small, 2)]));
    expect(find.text('選擇類別，新增品項'), findsOneWidget);
    await tapKey(tester, 'stock-receive-line-$id#0');
    await tapKey(tester, 'stock-receive-find');
    await tester.enterText(find.byKey(const Key('stock-receive-search')), '果汁');
    await tester.pumpAndSettle();
    expect(find.text('沒有符合的品項'), findsOneWidget);
  });

  testWidgets('儲存前另一位店員建了同名商品，先重新確認再入庫', (tester) async {
    final repo = DemoRepository();
    final id = await tester.runAsync(() => slip(repo, 'tea', ['茶葉 500g']));
    await _pump(tester, repo, StockReceiveScreen(membership: _owner, purchaseId: id!));
    await tapKey(tester, 'stock-receive-line-$id#0');
    await tester.tap(find.text('餐食'));
    await tapKey(tester, 'stock-receive-line-ok');
    final existing = await repo.saveProduct('yc', Product('', '茶葉 0.5kg', '餐食', '瓶'));
    await tapKey(tester, 'stock-receive-save');
    expect((await repo.stockReceiveLines(id)).single.done, isFalse);
    expect(find.text('打勾後就能存'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tapKey(tester, 'stock-receive-check-$id#0');
    await tapKey(tester, 'stock-receive-save');
    await tester.pump(const Duration(seconds: 5));
    expect((await repo.stockReceiveLines(id)).single.productId, existing);
    expect((await repo.products('yc')).where((p) => p.name.startsWith('茶葉')), hasLength(1));
  });

  testWidgets('新品可以再改類別，儲存失敗後重試只建一次', (tester) async {
    final repo = _FailOnce();
    final id = await tester.runAsync(() => slip(repo, 'lime', ['萊姆糖漿']));
    await _pump(tester, repo, StockReceiveScreen(membership: _owner, purchaseId: id!));
    await tapKey(tester, 'stock-receive-line-$id#0');
    await tester.tap(find.text('雜項'));
    await tapKey(tester, 'stock-receive-line-ok');
    await tapKey(tester, 'stock-receive-line-$id#0');
    await tester.tap(find.text('酒水'));
    await tapKey(tester, 'stock-receive-line-ok');
    await tapKey(tester, 'stock-receive-save');
    expect((await repo.stockReceiveLines(id)).single.done, isFalse);
    await tester.pump(const Duration(seconds: 5));
    await tapKey(tester, 'stock-receive-save');
    await tester.pump(const Duration(seconds: 5));
    final product = (await repo.products('yc')).singleWhere((p) => p.name == '萊姆糖漿');
    expect(product.category, '酒水');
    expect((await repo.stockReceiveLines(id)).single.productId, product.id);
  });

  testWidgets('從整箱改選另一款同樣用罐計的商品，要重新換算', (tester) async {
    final repo = DemoRepository();
    final first = await repo.saveProduct('yc', Product('', '蘋果汁', '酒水', '罐'));
    await repo.saveProduct('yc', Product('', '芭樂汁', '酒水', '罐'));
    final id = await tester.runAsync(() => slip(repo, 'juice-box', ['蘋果汁'], unit: '箱'));
    await _pump(tester, repo, StockReceiveScreen(membership: _owner, purchaseId: id!, hints: [('蘋果汁', first, 48)]));
    await tapKey(tester, 'stock-receive-line-$id#0');
    await tapKey(tester, 'stock-receive-find');
    await tester.enterText(find.byKey(const Key('stock-receive-search')), '芭樂');
    await tester.pumpAndSettle();
    await tester.tap(find.text('芭樂汁'));
    await tester.pumpAndSettle();
    final input = find.descendant(of: find.byKey(const Key('stock-receive-qty')), matching: find.byType(TextField));
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
  });

  testWidgets('兩家店照舊：最後盤點量、沒有待入庫和叫貨單', (tester) async {
    final repo = DemoRepository();
    await tester.runAsync(() => _buy(repo));
    await _pump(
        tester, repo, StockCountsScreen(membership: _owner, saas: false));
    expect(find.text('最後盤點量'), findsOneWidget);
    expect(find.byKey(const Key('stock-pending-card')), findsNothing);
    expect(find.byKey(const Key('stock-order-open')), findsNothing);
    expect(find.text('1.4 瓶', findRichText: true), findsOneWidget);
  });
}

class _FailOnce extends DemoRepository {
  bool fail = true;

  @override
  Future<int> receiveStock(String purchaseId, List<StockReceiveDecision> lines) {
    if (fail) {
      fail = false;
      throw Exception('中斷');
    }
    return super.receiveStock(purchaseId, lines);
  }
}
