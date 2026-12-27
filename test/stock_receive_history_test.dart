import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestClient;
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/stock_receive_history.dart';

const _line = StockReceiveLine(itemId: 'new', name: '果汁 0.7L', unit: '瓶', qty: 3);

void main() {
  test('跟資料庫要這張單的廠商以前怎麼決定的（ops 0379），用假回應驗證', () async {
    final client = MockClient((req) async {
      expect(req.method, 'POST');
      expect(req.url.path, '/rpc/purchase_stock_history');
      expect(jsonDecode(req.body), {'p_purchase': 'current'});
      final rows = [
        {'item_name': '果汁700ml', 'unit': '瓶', 'product_id': 'a', 'qty': 6, 'rate': 1},
        {'item_name': '果汁700ml 6人/箱', 'unit': 'btl', 'product_id': 'b', 'qty': 2.5, 'rate': null},
        {'item_name': '運費', 'unit': null, 'product_id': null, 'qty': null, 'rate': null},
      ];
      return http.Response.bytes(utf8.encode(jsonEncode(rows)), 200, request: req, headers: {'content-type': 'application/json'});
    });
    final db = PostgrestClient('https://demo.invalid', httpClient: client);
    addTearDown(() async {
      await db.dispose();
      client.close();
    });
    final history = await StockReceiveHistory.load(db, 'current');
    expect(history.matches(_line), {'a', 'b'}, reason: '容量、包裝、瓶的寫法不同都算同一個');
    expect([for (final h in history.same(_line)) h.rate], [1, null]);
    expect((history.most('a'), history.most('b'), history.most('c')), (6, 2.5, null));
    expect(history.same(const StockReceiveLine(itemId: 'f', name: '運費', qty: 1)).single.productId, isNull);
  });

  test('示範店只沿用同店、同廠商、同單位的決定，修改或取消入庫後跟著更新', () async {
    final repo = DemoRepository();
    var sequence = 0;
    Future<String> buy({String store = 'yc', String vendor = '示範甲', String unit = '瓶'}) => repo.savePurchaseWithItems(
      purchase: NewPurchase(
        storeId: store, purchaseDate: bizToday(), categoryCode: 'yc_drink',
        vendorName: vendor, amount: 100, paidBy: 'vendor', clientRequestId: 'slip-${sequence++}',
      ),
      items: [
        PurchaseItem(name: '果汁700ml', qty: 2, unit: unit, unitPrice: 40),
        PurchaseItem(name: '運費', qty: 1, unitPrice: 20),
      ],
    );
    final first = await buy();
    final current = await buy();
    final lines = await repo.stockReceiveLines(first);
    Future<int> decide(int line, String? id, [double qty = 2]) =>
        repo.receiveStock(first, [StockReceiveDecision(lines[line].itemId, id, id == null ? null : qty)]);
    Future<StockReceiveHistory> read() => repo.stockReceiveHistory('yc', current);

    expect((await read()).past, isEmpty);
    await decide(1, null);
    expect((await read()).past, isEmpty, reason: '整張都不入庫存＝只記帳，不算每個品項的習慣');
    await decide(0, 'p1', 12);
    final h = await read();
    expect(h.matches(_line), {'p1'});
    expect((h.most('p1'), h.same(_line).single.rate), (12, 6));
    expect([for (final x in h.past) if (x.productId == null) x.name], ['運費']);
    expect(h.matches(const StockReceiveLine(itemId: 'x', name: '果汁700ml', qty: 1, unit: '箱')), isEmpty);
    expect((await repo.stockReceiveHistory('yc', first)).matches(_line), isEmpty);
    expect((await repo.stockReceiveHistory('yc', await buy(vendor: '示範乙'))).matches(_line), isEmpty);
    expect((await repo.stockReceiveHistory('other', await buy(store: 'other'))).matches(_line), isEmpty);
    await decide(0, 'p3');
    expect((await read()).matches(_line), {'p3'});
    await decide(0, null);
    expect((await read()).matches(_line), isEmpty);
  });
}
