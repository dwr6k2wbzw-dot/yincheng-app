import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestClient, PostgrestException;

import '../config.dart';
import 'models.dart';
import 'purchase_items_math.dart';
import 'repository.dart';
import 'vendor_rules.dart';

/// 台北 2026-12-27 起第一次進的品項，先問要不要放進進貨報價；之前就在表上的照舊
final quoteAskSince = DateTime.utc(2026, 12, 26, 16);

/// 進貨報價要看的品項明細：最近一年的進貨。
/// past＝開始問之前就買過、但已經超過一年的：只有那時候登記的（筆數固定，不會越讀越多）；
/// 品項明細從 2026-10 才有，還沒滿一年以前不用讀
Future<List<QuoteLine>> readQuoteLines(PostgrestClient db, String storeId, {required DateTime now, bool past = false}) async {
  final from = DateTime(now.year - 1, now.month, 1);
  if (past && !from.isAfter(DateTime(2026, 10))) return const [];
  final day = from.toIso8601String().substring(0, 10);
  final out = <QuoteLine>[];
  const page = 1000;
  for (var start = 0; start < page * 20; start += page) {
    final all = db
        .from('purchase_items')
        .select('item_name, qty, unit, unit_price${AppConfig.selfSignup ? ', purchase_stock_lines(product_id, products!purchase_stock_lines_product_fk(name))' : ''}, '
            'purchases!inner(store_id, purchase_date, created_at, category_code, vendor_name, suppliers!purchases_supplier_same_store(name))')
        .eq('purchases.store_id', storeId);
    final rows = await (past
            ? all.lt('purchases.purchase_date', day).lt('purchases.created_at', quoteAskSince.toIso8601String())
            : all.gte('purchases.purchase_date', day))
        .order('id', ascending: true)
        .range(start, start + page - 1);
    for (final r in rows) {
      final p = r['purchases'] as Map;
      final received = r['purchase_stock_lines'], stock = received is List ? received.firstOrNull : received; // 一行最多一筆
      out.add(QuoteLine(
        name: r['item_name'] as String,
        qty: toDouble(r['qty']), // 退貨是負數
        unit: r['unit'] as String?,
        unitPrice: r['unit_price'] == null ? null : toDouble(r['unit_price']),
        date: DateTime.parse(p['purchase_date'] as String),
        at: p['created_at'] == null ? null : DateTime.parse(p['created_at'] as String),
        vendor: (p['suppliers'] as Map?)?['name'] as String? ?? p['vendor_name'] as String?,
        categoryCode: p['category_code'] as String,
        stocked: stock?['product_id'] != null,
        stockName: stock?['products']?['name'] as String?,
      ));
    }
    if (rows.length < page) break;
  }
  return out;
}

/// 一次存好幾列（ops 0379 purchase_quote_save）：有一列剛被別台改過就整批不存。回傳存好之後每一列的版本
Future<Map<String, String>> saveQuoteEdits(PostgrestClient db, String storeId, List<QuoteEdit> edits,
    {Map<String, String?> seen = const {}, List<String> gone = const []}) async {
  if (edits.isEmpty && gone.isEmpty) return const {};
  Map<String, String> versions(dynamic rows) => {for (final r in rows as List) r['item_key'] as String: r['updated_at'] as String};
  Map<String, Object?> columns(QuoteEdit e) => {
        'name': e.name,
        'unit': e.unit,
        'unit_price': e.unitPrice,
        'as_of': e.asOf?.toIso8601String().substring(0, 10),
        'as_of_at': e.asOfAt?.toUtc().toIso8601String(),
        'hidden': e.hidden,
      };
  try {
    return versions(await db.rpc('purchase_quote_save', params: {
      'p_store': storeId,
      'p_rows': [
        for (final e in edits) {...columns(e), 'key': e.key, 'seen': seen[e.key], 'grp': e.group, 'manual': e.manual, 'same_as': e.sameAs},
        for (final k in gone) {'key': k, 'seen': seen[k], 'gone': true},
      ],
    }));
  } on PostgrestException catch (e) {
    if (staleWriteOf(e) case final s?) throw s;
    if (e.code != 'PGRST202' && e.code != '42883') rethrow;
  }
  // 資料庫還沒更新：照原本的寫法一列一列存。沒有地方記「同一樣」，其他寫法只跟著拿掉，其餘讀的時候照名字併
  bool follows(QuoteEdit e) => e.sameAs != null && e.sameAs != e.key;
  if (edits.isNotEmpty && edits.every(follows)) throw Exception('message: 系統正在更新，請過幾分鐘再試一次,');
  final hidden = {for (final e in edits) if (e.hidden) e.key};
  final out = <String, String>{};
  for (final e in edits) {
    if (follows(e) && !hidden.contains(e.sameAs)) continue;
    final rows = await db.from('purchase_quote_edits').upsert({
      ...columns(e),
      'store_id': storeId,
      'item_key': e.key,
      'hidden': e.hidden || follows(e),
      if (e.group != null || e.manual) 'grp': e.group,
      if (e.manual) 'manual': true,
    }, onConflict: 'store_id,item_key').select('item_key, updated_at');
    if (rows.isEmpty) throw Exception('message: 只有老闆或店長可以修改進貨報價,');
    out.addAll(versions(rows));
  }
  if (gone.isNotEmpty) await db.from('purchase_quote_edits').delete().eq('store_id', storeId).inFilter('item_key', gone);
  return out;
}

/// 一家店的進貨報價：報價卡片、存好進貨後的詢問、匯出、補品項的建議都從這裡拿，認法才會一樣
class QuoteBook {
  QuoteBook(this.lines, this.edits, this.groupOf, this.rules, {this.past = const []});
  final List<QuoteLine> lines;
  final List<QuoteLine> past; // 問之前就買過、超過一年的
  final List<QuoteEdit> edits;
  final String? Function(String code) groupOf;
  final VendorRules rules;

  static Future<QuoteBook> load(Repository repo, Membership m) async {
    final r = await Future.wait<dynamic>([
      repo.purchaseQuoteLines(m.storeId),
      repo.purchaseQuoteEdits(m.storeId),
      repo.costCategories(),
      VendorRules.load(repo, m.storeId, m.storeName),
      repo.purchaseQuotePast(m.storeId),
    ]);
    return QuoteBook(r[0] as List<QuoteLine>, r[1] as List<QuoteEdit>, quoteGroupOf(r[2] as List<CostCategory>), r[3] as VendorRules,
        past: r[4] as List<QuoteLine>);
  }

  late final List<ItemQuote> quotes = withLines(const []);

  /// 加上剛存好、還沒讀回來的那一張
  List<ItemQuote> withLines(Iterable<QuoteLine> more) => buildQuotes([...lines, ...more], edits, groupOf,
      askSince: quoteAskSince, past: past, skipVendor: rules.skipsQuotes, vendorOf: (v) => normalizeVendorName(v ?? '', rules) ?? '');
}
