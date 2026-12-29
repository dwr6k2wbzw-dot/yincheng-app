// 盤點的純計算（不碰畫面，可以直接單元測試；老闆 2026-11-13 進貨與庫存改善第一版）
import 'models.dart';
import 'quote_match.dart' show plainUnit;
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
      'drink' => const ['包', '瓶', '罐', '公斤', '箱', '條', '個'],
      _ => const ['瓶', '罐', '包', '盒', '顆', '公斤', '箱'],
    };

// ---------------- 進貨加進庫存、叫貨單（0203，公版；老闆 2026-12-06） ----------------

final _measure = RegExp(
  r'((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?|\.\d+)\s*'
  r'(ml|毫升|cc|\u33c4|\u3396|cl|l|公升|升|kg|\u338f|公斤|g|公克|克|台斤|斤)(?:(?![a-z])|(?=x\s*\d))',
);
final _pack = RegExp(r'\d+\s*(入|瓶|罐|箱|包|盒|顆|個)');
final _separators = RegExp(r"[\s\-_·・,、()\[\]【】/'’]");
final _betweenNumbers = RegExp(r"(\d)[\s\-_·・,、()\[\]【】/'’]+(?=\d)");
final _trailingZeros = RegExp(r'\.?0+$');

/// 保留小數點和規格。相同容量的不同寫法統一，品名裡有兩個容量時都要比。
String _canonicalMeasure(Match m) {
  final v = double.parse(m[1]!.replaceAll(',', ''));
  final (n, u) = switch (m[2]) {
    'cl' => (v * 10, 'ml'),
    'l' || '公升' || '升' => (v * 1000, 'ml'),
    'kg' || '\u338f' || '公斤' => (v * 1000, 'g'),
    '台斤' || '斤' => (v * 600, 'g'),
    'g' || '公克' || '克' => (v, 'g'),
    _ => (v, 'ml'),
  };
  if (!n.isFinite || n >= 1e15) return m[0]!;
  return '${n.toStringAsFixed(6).replaceFirst(_trailingZeros, '')}$u';
}

class _StockName {
  _StockName(String raw) {
    final s = String.fromCharCodes(raw.runes.map((r) => r >= 0xff01 && r <= 0xff5e ? r - 0xfee0 : r)).toLowerCase();
    final sizes = <String>[];
    final full = s.replaceAllMapped(_measure, (m) {
      final size = _canonicalMeasure(m);
      sizes.add(size);
      return size;
    });
    specs = sizes.join('/');
    // 兩段數字間留分隔，避免「12 24 入」和「1224 入」變成同一個品項。
    key = full.replaceAllMapped(_betweenNumbers, (m) => '${m[1]}|').replaceAll(_separators, '');
    // 容量、包裝相同不能當成品名相似。這部分只用來找候選，不能直接帶入。
    base = s.replaceAll(_measure, '').replaceAll(_pack, '').replaceAll(_separators, '');
  }

  late final String key;
  late final String specs;
  late final String base;

  bool conflicts(_StockName other) => specs.isNotEmpty && other.specs.isNotEmpty && specs != other.specs;
}

// 同一張進貨單的每一行都要比對整份庫存。Product 的名稱不可變，跟著物件重用解析結果。
final _productNames = Expando<_StockName>();
final _productUnits = Expando<_StockName>();
_StockName _nameOf(Product product) => _productNames[product] ??= _StockName(product.name);

String normalizedStockName(String name) => _StockName(name).key;

bool stockSpecConflict(String a, String b) => _StockName(a).conflicts(_StockName(b));

/// 有些單據把「700ml」寫在單位，另一些寫在品名。任一處有明確規格都要比。
bool stockFitsLine(StockReceiveLine line, Product product) => productsFitting(line, [product]).isNotEmpty;

List<Product> productsFitting(StockReceiveLine line, Iterable<Product> products) {
  final source = _StockName(line.name);
  final unit = _StockName(line.unit ?? '');
  return [
    for (final p in products)
      if ([_nameOf(p), _productUnits[p] ??= _StockName(p.unit)].every((t) => !source.conflicts(t) && !unit.conflicts(t))) p,
  ];
}

Set<String> _bigrams(String x) => {for (var i = 0; i + 1 < x.length; i++) x.substring(i, i + 2)};

/// 單據上的品名跟庫存品項的名字像不像：0～100（一樣 100、一個包含另一個 80、其他照共同的兩字組）
int stockNameScore(String line, String product) => _score(_StockName(line), _StockName(product));

int _score(_StockName line, _StockName product) {
  if (line.conflicts(product)) return 0;
  if (line.key.isNotEmpty && line.key == product.key) return 100;
  final a = line.base, b = product.base;
  if (a.isEmpty || b.isEmpty) return 0;
  final shorter = a.length < b.length ? a : b;
  if (shorter.length >= 2 && (a.contains(b) || b.contains(a))) return 80;
  // 短品名中間一個錯字，可能剛好拆掉所有共同的兩字組。
  if (a.length == b.length && a.length >= 3) {
    var differences = 0;
    for (var i = 0; i < a.length && differences < 2; i++) {
      if (a[i] != b[i]) differences++;
    }
    if (differences == 1) return 60;
  }
  final x = _bigrams(a), y = _bigrams(b);
  if (x.isEmpty || y.isEmpty) return 0;
  return (60 * 2 * x.intersection(y).length / (x.length + y.length)).round();
}

/// 庫存品項照「像不像這一行」排好（最像的在前面；一樣像照名字）
List<Product> productsByLikeness(String line, List<Product> products) => _rank(line, products);

/// 只列可能相同的品項。辨識建議可以把相似的品項排前面，不能把無關品項變成候選。
List<Product> similarStockProducts(String name, List<Product> products, {String? hintProductId}) =>
    _rank(name, products, minimum: 30, hintProductId: hintProductId);

List<Product> _rank(String name, List<Product> products, {int minimum = 0, String? hintProductId}) {
  final line = _StockName(name);
  final scored = <(Product, int)>[];
  for (final p in products) {
    final score = _score(line, _nameOf(p));
    if (score >= minimum) scored.add((p, p.id == hintProductId && score < 100 ? 90 : score));
  }
  scored.sort((a, b) => a.$2 != b.$2 ? b.$2.compareTo(a.$2) : a.$1.name.compareTo(b.$1.name));
  return [for (final s in scored) s.$1];
}

/// 一行預先帶入的決定（店員還是要逐行確認才算）：
/// 只帶入唯一同名同規格，或該店向同一廠商進貨時確認過的對應。兩者有衝突就請人選。
/// 數量：只沿用同一品項的辨識換算。單位不同且沒有換算就留空。
/// 回傳 (品項 id, 數量)；null＝沒有建議。退貨（數量是負的）帶負數。
(String?, double?)? suggestReceive(StockReceiveLine l, List<Product> products,
    {String? hintProductId, double? hintQty, String? rememberedProductId}) {
  if (l.done) return (l.productId, l.stockQty);
  final line = _StockName(l.name);
  if (line.key.isEmpty) return null;
  Product? p;
  for (final product in products) {
    final name = _nameOf(product);
    if ((line.key != name.key && product.id != rememberedProductId) || !stockFitsLine(l, product)) continue;
    if (p != null) return null;
    p = product;
  }
  if (p == null) return null;
  final sign = l.qty < 0 ? -1 : 1;
  double? q = p.id == hintProductId && hintQty != null && hintQty.isFinite && hintQty != 0 ? hintQty.abs() * sign : null;
  final unit = plainUnit(l.unit ?? '');
  q ??= unit.isEmpty || unit == plainUnit(p.unit) ? l.qty : null;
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

/// 刪掉這張單，庫存會怎麼變：「庫存會扣回：海鹽琴酒 3 瓶、檸檬 2」。沒有入過庫的回 null
String? purchaseStockBackText(List<StockReceiveLine> lines) {
  final take = <String>[], give = <String>[];
  for (final l in lines) {
    final q = l.stockQty ?? l.qty;
    if (!l.done || l.productId == null || q == 0) continue;
    // 單位只有跟單據同一個數量時才寫（一箱入庫成 12 瓶的，單據的單位是箱）
    (q > 0 ? take : give).add('${l.name} ${fmtReceiveQty(q.abs())}${q == l.qty && l.unit != null ? ' ${l.unit}' : ''}');
  }
  if (take.isEmpty && give.isEmpty) return null;
  return [
    if (take.isNotEmpty) '庫存會扣回：${take.join('、')}',
    if (give.isNotEmpty) '庫存會加回：${give.join('、')}',
    '之後盤點過的，照盤點的數字，不會變。',
  ].join('\n');
}
