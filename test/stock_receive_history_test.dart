import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestClient;
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/stock_receive_history.dart';

const _line = StockReceiveLine(itemId: 'new', name: '果汁 0.7L', unit: '瓶', qty: 3);

/// 檢查實際送出的查詢條件，用假回應驗證回傳資料，不連線到正式資料庫。
Future<StockReceiveHistory> _read(Map<String, String?> source, List Function(Map<String, String>) rows) async {
  final client = MockClient((req) async {
    final q = req.url.queryParameters;
    expect(req.method, 'GET');
    expect(q['store_id'], 'eq.store-a');
    final List response;
    if (req.url.path == '/purchases') {
      expect(q['id'], 'eq.current');
      response = [source];
    } else {
      expect(req.url.path, '/purchase_stock_lines');
      expect(q['select'], contains('purchases!inner'));
      expect(q['select'], contains('purchase_items!inner'));
      expect(q['purchases.store_id'], 'eq.store-a');
      expect(q['purchase_id'], 'neq.current');
      expect(q['product_id'], 'not.is.null');
      expect(q['purchases.superseded_by'], 'is.null');
      expect(q['purchase_items.stock_qty'], 'is.null');
      response = rows(q);
    }
    return http.Response.bytes(utf8.encode(jsonEncode(response)), 200, request: req, headers: {'content-type': 'application/json'});
  });
  final db = PostgrestClient('https://demo.invalid', httpClient: client);
  try {
    return await StockReceiveHistory.load(db, 'store-a', 'current');
  } finally {
    await db.dispose();
    client.close();
  }
}

void main() {
  test('以廠商編號為準，翻頁後有不同配對時保留兩種選擇', () async {
    const item = {'item_name': '果汁700ml', 'unit': '瓶'};
    final history = await _read({'supplier_id': 's1', 'vendor_name': '舊名'}, (q) {
      expect(q['purchases.supplier_id'], 'eq.s1');
      expect(q.containsKey('purchases.vendor_name'), isFalse);
      final limit = int.parse(q['limit']!);
      final offset = int.parse(q['offset']!);
      if (offset == 0) return List.filled(limit, {'product_id': 'a', 'purchase_items': item});
      expect(offset, limit);
      return [
        {'product_id': 'b', 'purchase_items': [item]},
      ];
    });
    expect(history.matches(_line), {'a', 'b'});
  });

  test('手填廠商只找同名且沒有廠商編號的紀錄', () async {
    final history = await _read({'supplier_id': null, 'vendor_name': ' 示範果汁行 '}, (q) {
      expect(q['purchases.supplier_id'], 'is.null');
      expect(q['purchases.vendor_name'], 'eq.示範果汁行');
      return [
        {'product_id': 'a', 'purchase_items': {'item_name': '果汁700ml', 'unit': '瓶'}},
      ];
    });
    expect(history.matches(_line), {'a'});
  });

  test('沒有廠商就不讀其他進貨', () async {
    final history = await _read({'supplier_id': null, 'vendor_name': '  '}, (_) => fail('不該查詢歷史'));
    expect(history.matches(_line), isEmpty);
  });

  test('示範店只沿用同店、同廠商、同單位且已入庫的配對，修改或取消入庫後跟著更新', () async {
    final repo = DemoRepository();
    var sequence = 0;
    Future<String> buy({String store = 'yc', String vendor = '示範甲'}) => repo.savePurchaseWithItems(
      purchase: NewPurchase(
        storeId: store, purchaseDate: bizToday(), categoryCode: 'yc_drink',
        vendorName: vendor, amount: 100, paidBy: 'vendor', clientRequestId: 'slip-${sequence++}',
      ),
      items: [PurchaseItem(name: '果汁700ml', qty: 1, unit: '瓶', unitPrice: 100)],
    );
    final first = await buy();
    final current = await buy();
    final line = (await repo.stockReceiveLines(first)).single;
    Future<int> decide(String? id) =>
        repo.receiveStock(first, [StockReceiveDecision(line.itemId, id, id == null ? null : 1)]);
    Future<StockReceiveHistory> read() => repo.stockReceiveHistory('yc', current);

    expect((await read()).matches(_line), isEmpty);
    await decide('p1');
    expect((await read()).matches(_line), {'p1'});
    expect((await read()).matches(const StockReceiveLine(itemId: 'x', name: '果汁700ml', qty: 1, unit: '箱')), isEmpty);
    expect((await repo.stockReceiveHistory('yc', first)).matches(_line), isEmpty);
    expect((await repo.stockReceiveHistory('yc', await buy(vendor: '示範乙'))).matches(_line), isEmpty);
    expect((await repo.stockReceiveHistory('other', await buy(store: 'other'))).matches(_line), isEmpty);
    await decide('p3');
    expect((await read()).matches(_line), {'p3'});
    await decide(null);
    expect((await read()).matches(_line), isEmpty);
  });
}
