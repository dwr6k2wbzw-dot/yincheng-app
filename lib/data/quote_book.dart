import 'models.dart';
import 'purchase_items_math.dart';
import 'repository.dart';
import 'vendor_rules.dart';

/// 台北 2026-12-27 起第一次進的品項，先問要不要放進進貨報價；之前就在表上的照舊
final quoteAskSince = DateTime.utc(2026, 12, 26, 16);

/// 一家店的進貨報價：報價卡片、存好進貨後的詢問、匯出、補品項的建議都從這裡拿，認法才會一樣
class QuoteBook {
  QuoteBook(this.lines, this.edits, this.groupOf, this.rules);
  final List<QuoteLine> lines;
  final List<QuoteEdit> edits;
  final String? Function(String code) groupOf;
  final VendorRules rules;

  static Future<QuoteBook> load(Repository repo, Membership m) async {
    final r = await Future.wait<dynamic>([
      repo.purchaseQuoteLines(m.storeId),
      repo.purchaseQuoteEdits(m.storeId),
      repo.costCategories(),
      VendorRules.load(repo, m.storeId, m.storeName),
    ]);
    return QuoteBook(r[0] as List<QuoteLine>, r[1] as List<QuoteEdit>, quoteGroupOf(r[2] as List<CostCategory>), r[3] as VendorRules);
  }

  late final List<ItemQuote> quotes = withLines(const []);

  /// 加上剛存好、還沒讀回來的那一張
  List<ItemQuote> withLines(Iterable<QuoteLine> more) => buildQuotes([...lines, ...more], edits, groupOf,
      askSince: quoteAskSince, skipVendor: rules.skipsQuotes, vendorOf: (v) => normalizeVendorName(v ?? '', rules) ?? '');
}
