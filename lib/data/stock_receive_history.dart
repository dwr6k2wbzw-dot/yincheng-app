import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';
import 'stock_math.dart';

/// 一張單只能使用同店、同廠商已經入庫的決定。只記品項，不沿用數量或換算比例。
class StockReceiveHistory {
  final _matches = <(String, String), Set<String>>{};

  void add(String name, String? unit, String? productId) {
    final key = normalizedStockName(name);
    if (key.isEmpty || productId == null) return;
    (_matches[(key, (unit ?? '').trim())] ??= {}).add(productId);
  }

  Set<String> matches(StockReceiveLine line) =>
      _matches[(normalizedStockName(line.name), (line.unit ?? '').trim())] ?? const {};

  /// 從實際入庫紀錄讀取，不另存一份可能失效的對照表。刪單、改配對後會跟著更新。
  static Future<StockReceiveHistory> load(PostgrestClient db, String storeId, String purchaseId) async {
    final history = StockReceiveHistory();
    final source = await db.from('purchases').select('supplier_id,vendor_name')
        .eq('store_id', storeId).eq('id', purchaseId).maybeSingle();
    final supplier = source?['supplier_id'] as String?;
    final vendor = (source?['vendor_name'] as String?)?.trim() ?? '';
    if (supplier == null && vendor.isEmpty) return history;

    const page = 500;
    for (var offset = 0; ; offset += page) {
      var query = db.from('purchase_stock_lines')
          .select('product_id,purchase_items!inner(item_name,unit),purchases!inner(supplier_id,vendor_name)')
          .eq('store_id', storeId).eq('purchases.store_id', storeId)
          .neq('purchase_id', purchaseId)
          .not('product_id', 'is', null)
          .isFilter('purchases.superseded_by', null)
          .isFilter('purchase_items.stock_qty', null);
      query = supplier != null
          ? query.eq('purchases.supplier_id', supplier)
          : query.isFilter('purchases.supplier_id', null).eq('purchases.vendor_name', vendor);
      final rows = await query.order('item_id', ascending: true).range(offset, offset + page - 1);
      for (final row in rows) {
        final related = row['purchase_items'];
        final item = related is List ? related.firstOrNull : related;
        if (item is Map) {
          history.add(item['item_name'] as String, item['unit'] as String?, row['product_id'] as String?);
        }
      }
      if (rows.length < page) break;
    }
    return history;
  }
}
