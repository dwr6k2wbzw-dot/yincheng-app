// 新增進貨後「要加進庫存嗎？」選「不入庫存」（老闆 2026-12-09）：這張單每一行記成不入庫存，不再留在「待入庫」。
// AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/stock_skip_receive_test.dart
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';

Future<String> _buy(DemoRepository repo, String key) => repo.savePurchaseWithItems(
      purchase: NewPurchase(
        storeId: 'yc',
        purchaseDate: bizToday(),
        categoryCode: 'yc_drink',
        vendorName: '示範酒商C',
        amount: 1000,
        paidBy: 'vendor',
        clientRequestId: 'skip-$key',
      ),
      items: [PurchaseItem(name: '君度橙酒', qty: 1, unit: '瓶'), PurchaseItem(name: '蘭姆酒', qty: 2, unit: '瓶')],
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final since = bizToday().subtract(const Duration(days: 30));

  test('不入庫存：每一行都記成不入庫存、待入庫拿掉、庫存頁會重讀', () async {
    final repo = DemoRepository();
    final id = await _buy(repo, 'a');
    expect((await repo.pendingStockPurchases('yc', since)).any((p) => p.id == id), isTrue);
    final app = AppState(repo);
    final rev = app.stockRevision.value;
    await skipStockReceive(app, id);
    final lines = await repo.stockReceiveLines(id);
    expect(lines.length, 2);
    expect(lines.every((l) => l.done && l.productId == null && l.stockQty == null), isTrue);
    expect((await repo.pendingStockPurchases('yc', since)).any((p) => p.id == id), isFalse);
    expect(app.stockRevision.value, rev + 1);
  });

  test('只能看的時候：寫不進去也不會出錯，照樣留在待入庫', () async {
    final repo = DemoRepository();
    final id = await _buy(repo, 'b');
    DemoRepository.debugReadOnly = true;
    addTearDown(() => DemoRepository.debugReadOnly = null);
    await skipStockReceive(AppState(repo), id);
    expect((await repo.pendingStockPurchases('yc', since)).any((p) => p.id == id), isTrue);
  });
}
