import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';
import 'quote_match.dart';
import 'stock_math.dart';

/// 以前的一行：品名、單位，加進哪個庫存品項（空白＝不入庫存）、一次最多幾個、單據上的 1 個算庫存幾個（每次不一樣就沒有）
class PastReceive {
  PastReceive(this.name, this.unit, this.productId, this.qty, this.rate);
  final String name;
  final String? unit, productId;
  final double? qty, rate;
  late final face = ItemFace(name, unit: unit, vendor: sameVendor);
  late final _key = StockReceiveHistory.keyOf(name, unit);
}

/// 紀錄已經先挑過是同一家廠商的，比名字時當成同一家
const sameVendor = '同一家';

/// 同一家廠商以前每一行怎麼決定的（ops 0379 purchase_stock_history）。
/// 從實際入庫紀錄讀，不另存一份可能失效的對照表：刪單、改配對後會跟著更新
class StockReceiveHistory {
  final past = <PastReceive>[];

  void add(String name, String? unit, String? productId, {double? qty, double? rate}) => past.add(PastReceive(name, unit, productId, qty, rate));

  /// 「6人/箱」「6入/箱」、「btl」「瓶」算同一種寫法。註記裡猜了是哪一樣的（疑似 TEN）照原本的字，不會跟沒有註記的混在一起
  static (String, String) keyOf(String name, String? unit) {
    final u = plainUnit(unit ?? '');
    return (normalizedStockName(guessedItem(name) ? name : cleanItemName(name, unit: u, keepPack: u.isEmpty)), u);
  }

  /// 品名、單位一樣的那幾行
  List<PastReceive> same(StockReceiveLine line) {
    final key = keyOf(line.name, line.unit);
    return key.$1.isEmpty ? const [] : [for (final h in past) if (h._key == key) h];
  }

  /// 品名、單位一樣的以前加進哪些庫存品項
  Set<String> matches(StockReceiveLine line) => {for (final h in same(line)) if (h.productId != null) h.productId!};

  /// 這個庫存品項以前一次最多入幾個
  double? most(String productId) {
    double? max;
    for (final h in past) {
      if (h.productId == productId && h.qty != null && (max == null || h.qty! > max)) max = h.qty;
    }
    return max;
  }

  static Future<StockReceiveHistory> load(PostgrestClient db, String purchaseId) async {
    final history = StockReceiveHistory();
    for (final r in await db.rpc('purchase_stock_history', params: {'p_purchase': purchaseId}) as List) {
      history.add(r['item_name'] as String, r['unit'] as String?, r['product_id'] as String?,
          qty: (r['qty'] as num?)?.toDouble(), rate: (r['rate'] as num?)?.toDouble());
    }
    return history;
  }
}
