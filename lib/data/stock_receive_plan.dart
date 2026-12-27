// 入庫頁（掌燈）每一行先帶好什麼（老闆 2026-12-27：已經有入過庫存的就不用再重複手動選分類）。
// 純函式，不碰畫面和資料庫。
import 'models.dart';
import 'quote_match.dart';
import 'stock_math.dart';
import 'stock_receive_history.dart';

enum ReceiveFill {
  known, // 同一家以前入過的：先打好勾
  guess, // 認得出是哪一項（這次讀法不同、庫存有同名的、數量突然變多）：帶好，點一下確認
  fresh, // 沒見過：照這張單的類別新增，點一下確認
  skip, // 以前選不入庫存：帶好，點一下確認
  fee, // 第一次出現的運費、服務費：不是貨，帶「不入庫存」，點一下確認
  ask, // 很像但不確定、單位要換算、品名看不清楚：要人選
}

class ReceivePlan {
  const ReceivePlan(this.fill, {this.productId, this.qty, this.rate, this.most, this.usual, this.draft, this.candidates = const []});
  final ReceiveFill fill;
  final String? productId;
  final double? qty;
  final double? rate; // 照以前單據上的 1 個（箱）算庫存幾個（罐）
  final double? most; // 數量比以前多很多：以前一次最多幾個。不跟著一次打勾，要自己看一眼
  final double? usual; // 單據、庫存都寫瓶，以前 1 瓶卻都入這麼多瓶（單子上其實是一箱）：同樣要自己看一眼
  final Product? draft; // 要新增的品項（還沒建）
  final List<Product> candidates; // 要人選的：可能是哪幾項
  bool get look => most != null || usual != null;
}

/// 整箱進的，庫存多半一瓶一瓶算：單位要人決定
const _bulk = {'箱', '件', '打', '手', '組', '籃'};

/// 瓶裝的跟論顆、論斤的不會是同一樣（檸檬香甜酒、檸檬）
const _bottled = {'瓶', '罐', '支'};
const _loose = {'顆', '粒', '個', '公斤', '台斤', '斤', '克', '公克', 'kg', 'g', '把', '條', '片', '根', '隻', '尾'};
bool _otherKind(String a, String b) => (_bottled.contains(a) && _loose.contains(b)) || (_loose.contains(a) && _bottled.contains(b));

final _faces = Expando<ItemFace>();
ItemFace _faceOf(Product p) => _faces[p] ??= ItemFace(p.name, unit: p.unit, vendor: sameVendor);

/// category：新品先放哪一類（照這張進貨單的類別）；null＝要自己選
ReceivePlan planReceive(StockReceiveLine line, List<Product> products, StockReceiveHistory history,
    {String? hintProductId, double? hintQty, String? category}) {
  if (unreadableItem(line.name)) return const ReceivePlan(ReceiveFill.ask);
  final past = history.same(line);
  final prior = {for (final h in past) if (h.productId != null) h.productId!};
  if (past.isNotEmpty && prior.isEmpty) return const ReceivePlan(ReceiveFill.skip);

  final unit = plainUnit(line.unit ?? '');
  ReceivePlan use(Product p, double? read, Iterable<PastReceive> rows, {required bool exact}) {
    final sameUnit = unit.isNotEmpty && unit == plainUnit(p.unit);
    final rates = {for (final h in rows) if (h.productId == p.id) h.rate};
    final steady = rates.length == 1 ? rates.single : null; // 以前每次都一樣
    final rate = sameUnit ? null : steady;
    final usual = sameUnit && steady != null && steady > 1 && steady == steady.roundToDouble() ? steady : null;
    final qty = rate == null ? read : (line.qty * rate * 100).round() / 100;
    if (qty == null) return ReceivePlan(ReceiveFill.ask, productId: p.id);
    final most = history.most(p.id);
    final many = most != null && qty.abs() > 3 && qty.abs() > most * 3;
    // 單位不同、以前 1 個算 1 個的（支、瓶）不先打勾：庫存的單位後來可能改過
    // 單位一樣、以前卻改過數量的也是（Codex #560）
    final known = exact && !many && qty > 0 &&
        (sameUnit ? qty == line.qty && rates.every((r) => r == 1) : rate != null && (unit.isEmpty || rate != 1));
    return ReceivePlan(known ? ReceiveFill.known : ReceiveFill.guess,
        productId: p.id, qty: qty, rate: rate == 1 ? null : rate, most: many ? most : null, usual: usual);
  }

  // 品名一模一樣的：以前入過，或庫存有同名的
  final exact = prior.length > 1
      ? null
      : suggestReceive(line, products, hintProductId: hintProductId, hintQty: hintQty, rememberedProductId: prior.firstOrNull);
  if (exact case (final String id, final read)) {
    return use(products.firstWhere((p) => p.id == id), read, past, exact: prior.contains(id));
  }

  if (prior.isEmpty && feeItem(line.name)) return const ReceivePlan(ReceiveFill.fee);

  // 寫法不同、看得出來是同一樣：先看同一家以前入過的，再看庫存品項的名字
  final mine = ItemFace(line.name, unit: line.unit, vendor: sameVendor);
  final fits = productsFitting(line, products);
  if (prior.isEmpty) {
    final rows = [for (final h in history.past) if (h.productId != null && matchItems(mine, h.face) == ItemMatch.yes) h];
    final before = {for (final h in rows) h.productId};
    bool fitsPast(Product p) => fitsGroup(mine, [_faceOf(p), for (final h in history.past) if (h.productId == p.id) h.face], unit: false);
    var same = [for (final p in fits) if (before.contains(p.id) && fitsPast(p)) p];
    if (same.isEmpty) same = [for (final p in fits) if (matchItems(mine, _faceOf(p)) == ItemMatch.yes && fitsPast(p)) p];
    if (same.length == 1) {
      final p = same.single;
      return use(p, unit.isEmpty || unit == plainUnit(p.unit) ? line.qty : null, rows, exact: false);
    }
  }

  bool other(Product p) => clearlyOther(mine, _faceOf(p)) || _otherKind(unit, plainUnit(p.unit));
  final candidates = {
    for (final p in similarStockProducts(line.name, fits, hintProductId: hintProductId)) if (prior.contains(p.id) || !other(p)) p,
    // 讀單的時候認出來的（單據寫中文、庫存寫英文），名字對不上也列出來問，不直接當新品
    for (final p in fits) if (prior.contains(p.id) || (!other(p) && (p.id == hintProductId || maybeSame(mine, _faceOf(p))))) p,
  }.toList();
  final draft = newStockProduct(line, category);
  if (candidates.isNotEmpty || prior.isNotEmpty || mine.guessed || line.qty <= 0 ||
      draft.name.isEmpty || draft.category.isEmpty || draft.unit.isEmpty || _bulk.contains(draft.unit)) {
    return ReceivePlan(ReceiveFill.ask, candidates: candidates);
  }
  return ReceivePlan(ReceiveFill.fresh, qty: line.qty, draft: draft);
}

/// 要新增的話先填好：名字清乾淨（看不清楚的空著讓人填）、類別照這張單（不知道就空著）、單位照單據
Product newStockProduct(StockReceiveLine line, String? category) => Product(
    '', unreadableItem(line.name) ? '' : cleanItemName(line.name, unit: line.unit), category ?? '', plainUnit(line.unit ?? ''));

/// 整箱的新品：點開確認要用什麼單位算
bool isBulkUnit(String unit) => _bulk.contains(plainUnit(unit));

/// 新品先放哪一類：這張進貨單的類別名稱庫存也有就用它，沒有就照大類（酒水、餐食、雜項）；認不出來回 null
String? stockCategoryFor(Membership m, CostCategory? c) {
  if (c == null) return null;
  final all = stockCategoriesOf(m);
  if (all.contains(c.name)) return c.name;
  final group = switch (c.costGroup) { 'drink' => '酒水', 'food' || 'coffee' || 'ramen' => '餐食', _ => '雜項' };
  return all.contains(group) ? group : null;
}
