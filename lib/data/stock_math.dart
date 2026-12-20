// 盤點的純計算（不碰畫面，可以直接單元測試；老闆 2026-11-13 進貨與庫存改善第一版）
import 'models.dart';
import 'revenue_lines.dart';
import 'store_features.dart';

int _daysSince(DateTime d) => bizToday().difference(DateTime(d.year, d.month, d.day)).inDays;

/// 「昨天盤・小明」「6 天前盤」「還沒盤過」
String countAge(LastCount? s, {bool who = true}) {
  if (s == null) return '還沒盤過';
  final n = _daysSince(s.date);
  final when = n <= 0 ? '今天盤' : (n == 1 ? '昨天盤' : '$n 天前盤');
  return !who || (s.by ?? '').isEmpty ? when : '$when・${s.by}';
}

/// 重點品項該盤了沒：每天盤的今天（營業日）還沒盤、每週盤的超過 7 天沒盤
bool isCountDue(Product p, LastCount? s) => switch (p.countCycle) {
      'daily' => s == null || _daysSince(s.date) >= 1,
      'weekly' => s == null || _daysSince(s.date) >= 7,
      _ => false,
    };

/// 很久沒盤（超過兩週）：數字可能不準，用淡色提醒
bool isStaleCount(LastCount? s) => s != null && _daysSince(s.date) > 14;

String cycleLabel(String? c) => switch (c) { 'daily' => '每天盤', 'weekly' => '每週盤', _ => '' };

/// 盤點跟收貨、資料庫的精度一致。多打小數位就讓使用者確認，不默默四捨五入。
double? parseCountQty(String text) {
  final value = text.trim();
  if (!RegExp(r'^([0-9]+(\.[0-9]{0,2})?|\.[0-9]{1,2})$').hasMatch(value)) return null;
  final qty = double.tryParse(value);
  return qty != null && qty.isFinite && qty >= 0 && qty <= 9999 ? qty : null;
}

/// 打數量：可以打小數（3.4＝3 瓶又剩 4 成），四捨五入到 0.1。不合理的回傳 null
double? parseQty(String text) {
  final v = double.tryParse(text.trim());
  if (v == null || v < 0 || v > 9999) return null;
  return (v * 10).round() / 10;
}

/// 兩家店（沒有店型）與酒吧的庫存固定類別
const barStockCategories = ['酒水', '餐食', '雜項'];

/// 庫存的固定類別照店型（試用報告 2026-12-04：咖啡廳的品項管理還是「酒水・0 項」，鮮奶被歸在酒水）。
/// 兩家店沒有店型、酒吧：酒水、餐食、雜項（照舊）；公版的其他店型用建店時帶入的進貨類別名稱（ops 0185 範本）
List<String> stockCategoriesOf(Membership m) {
  final kind = StoreFeatures.ofStore(m.storeId).storeKind;
  return kind == null || kind == 'bar' ? barStockCategories : [for (final t in costCategoryTemplate(kind)) t.name];
}

/// 新增品項的單位按鈕（第一個是預設）：照店型
List<String> stockUnitsOf(Membership m) => switch (StoreFeatures.ofStore(m.storeId).storeKind) {
      'cafe' => const ['包', '瓶', '罐', '盒', '個', '條', '箱'],
      'restaurant' => const ['公斤', '台斤', '包', '盒', '罐', '顆', '箱'],
      'other' => const ['個', '包', '瓶', '盒', '罐', '公斤', '箱'],
      _ => const ['瓶', '罐', '包', '盒', '顆', '公斤', '箱'],
    };

// ---------------- 進貨加進庫存、叫貨單（0203，公版；老闆 2026-12-06） ----------------

String _normStock(String s) => s.toLowerCase().replaceAll(RegExp(r"[\s\-_.·・,，、()（）\[\]/'’]"), '');

Set<String> _bigrams(String x) => {for (var i = 0; i + 1 < x.length; i++) x.substring(i, i + 2)};

/// 單據上的品名跟庫存品項的名字像不像：0～100（一樣 100、一個包含另一個 80、其他照共同的兩字組）
int stockNameScore(String line, String product) {
  final a = _normStock(line), b = _normStock(product);
  if (a.isEmpty || b.isEmpty) return 0;
  if (a == b) return 100;
  final shorter = a.length < b.length ? a : b;
  if (shorter.length >= 2 && (a.contains(b) || b.contains(a))) return 80;
  final x = _bigrams(a), y = _bigrams(b);
  if (x.isEmpty || y.isEmpty) return 0;
  return (60 * 2 * x.intersection(y).length / (x.length + y.length)).round();
}

/// 庫存品項照「像不像這一行」排好（最像的在前面；一樣像照名字）
List<Product> productsByLikeness(String line, List<Product> products) {
  final scored = [for (final p in products) (p, stockNameScore(line, p.name))];
  scored.sort((a, b) => a.$2 != b.$2 ? b.$2.compareTo(a.$2) : a.$1.name.compareTo(b.$1.name));
  return [for (final s in scored) s.$1];
}

/// 一行預先帶入的決定（店員還是要逐行確認才算）：
/// 已經決定過的照舊；拍照辨識建議的品項（還在用的）；名字對得到的品項（80 分以上）。
/// 數量：辨識有換算就用它；單位一樣（或單據沒寫單位）帶單據上的數量；單位不同留空，請店員換算。
/// 回傳 (品項 id, 數量)；null＝沒有建議。退貨（數量是負的）帶負數。
(String?, double?)? suggestReceive(StockReceiveLine l, List<Product> products, {String? hintProductId, double? hintQty}) {
  if (l.done) return (l.productId, l.stockQty);
  final sign = l.qty < 0 ? -1 : 1;
  Product? p = products.where((x) => x.id == hintProductId).firstOrNull;
  double? q = p != null && hintQty != null && hintQty != 0 ? hintQty.abs() * sign : null;
  if (p == null) {
    final best = productsByLikeness(l.name, products).firstOrNull;
    if (best != null && stockNameScore(l.name, best.name) >= 80) p = best;
  }
  if (p == null) return null;
  final unit = (l.unit ?? '').trim();
  q ??= unit.isEmpty || unit == p.unit.trim() ? l.qty : null;
  return (p.id, q);
}

/// 庫存現在大概剩多少：最後盤點量＋之後加進庫存的進貨（不扣賣掉的）；不知道（沒盤過也沒進過）＝null
double? currentStockQty(LastCount? last, StockLevel? level) {
  if (level != null && (level.date != null || level.moved)) return level.qty;
  return last?.qty;
}

/// 叫貨建議：補到安全量（無條件進位到整數）；沒設安全量、不知道剩多少、還夠的不叫（null）
int? suggestOrderQty(double? par, double? current) {
  if (par == null || current == null || current >= par) return null;
  final n = (par - current - 1e-9).ceil();
  return n < 1 ? 1 : n;
}

/// 叫貨單要複製給廠商的文字
String stockOrderText(String storeName, String? vendor, List<(String, num, String)> lines) {
  String fmt(num n) => n == n.roundToDouble() ? n.toInt().toString() : n.toString();
  final who = (vendor ?? '').trim();
  return [
    '${who.isEmpty ? '' : '$who '}您好，這裡是$storeName，想跟您叫貨：',
    for (final (name, qty, unit) in lines) '・$name ${fmt(qty)} $unit',
    '麻煩回覆可以送貨的時間，謝謝！',
  ].join('\n');
}

/// 加進庫存的數量：最多兩位小數（同資料庫 numeric(12,2)），0～100000；打錯的回 null。
/// 盤點用的 [parseQty] 只到 0.1（瓶的幾成），收貨的 0.25 公斤要照實記（Codex P2）
double? parseReceiveQty(String text) {
  final v = double.tryParse(text.trim());
  if (v == null || v < 0 || v > 100000) return null;
  return (v * 100).round() / 100;
}

/// 加進庫存的數量顯示：最多兩位小數，後面的 0 不寫（1.50 → 1.5、2.00 → 2）
String fmtReceiveQty(double q) {
  final r = (q * 100).round() / 100;
  if (r == r.roundToDouble()) return r.toInt().toString();
  final s = r.toStringAsFixed(2);
  return s.endsWith('0') ? s.substring(0, s.length - 1) : s;
}
