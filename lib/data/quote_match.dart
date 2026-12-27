// 兩個品名是不是同一樣東西（老闆 2026-12-27）：照片讀錯一個字（琴酒→零酒）、「12入/箱」讀成「12人/箱」、
// 品名被裁掉，以前都當成新的品項。進貨報價和掌燈的入庫頁用同一套規則，寧可多問一次也不要併錯。
// 純函式，不碰畫面和資料庫。

/// 讀單的 AI 自己加的註記
final _doubt = RegExp('看不清|看不到|看不出|無法辨識|無法判讀|難以?辨|字跡|潦草|疑似|模糊|不確定|像是|手寫|截斷|遮住|裁掉');
final _bracket = RegExp(r'[（(【\[]([^（()）【\[\]】]*)[)）】\]]');
final _onlyMarks = RegExp(r'^[\s?？.…]*$');
final _tail = RegExp(r'(?:[\s?？…]|\.{2,})+$');
/// 沒有括號、整個品名就在講看不清楚（「手寫看不清，疑似生薑」）。「手寫卡片」是真的商品，不算
final _unreadable = RegExp('看不清|看不到|看不出|無法辨識|無法判讀|難以?辨|字跡|潦草|疑似');
final _letters = RegExp(r'[\u3040-\u30ff\u3400-\u9fffA-Za-zＡ-Ｚａ-ｚ]');
final _placeholder = RegExp(r'^(?:商品|品項|貨品|不明|未知)[\s\d]*$');

/// 照看得到的字寫：拿掉「（品名模糊，編號…）」這種註記，和最後的「?」「…」。(黑牌)、(綠) 這些照留
String tidyItemName(String name) {
  var s = name.trim();
  while (true) {
    final next = s.replaceAllMapped(_bracket, (m) => _doubt.hasMatch(m[1]!) || _onlyMarks.hasMatch(m[1]!) ? '' : m[0]!);
    if (next == s) break;
    s = next;
  }
  return s.replaceFirst(_tail, '').trim();
}

/// 這個品名讀不出來：不進報價，只留在那張進貨單裡
bool unreadableItem(String name) {
  final s = tidyItemName(name);
  return !_letters.hasMatch(s) || _unreadable.hasMatch(s) || _placeholder.hasMatch(s);
}

String _half(String s) => String.fromCharCodes(s.runes.map((r) => r == 0x3000 ? 0x20 : r >= 0xff01 && r <= 0xff5e ? r - 0xfee0 : r));

final _pack = RegExp(r'(\d+)\s*[入人](?:\s*/\s*箱?)?');
final _mark = RegExp(r'[(\[【]\s*(?:活動?|報表|現貨|b)\s*[)\]】]|-\s*活動?$');
final _volume = RegExp(r'(\d+(?:\.\d+)?)\s*(ml|cl|l)(?![a-z])');
final _han = RegExp(r'[\u3400-\u9fff]');
final _endsHan = RegExp(r'[\u3400-\u9fff]$');
final _endsWord = RegExp(r'[a-z]\.?$');
/// 最後是包裝、活動、容量、括號：名字寫完了，再長也不是被裁掉的
final _finished = RegExp(r'(?:\d+\s*[入人](?:\s*/\s*箱?)?|\d+(?:\.\d+)?\s*(?:ml|cl|l)|[)\]】]|-\s*活動?)$');
final _word = RegExp('[a-z]+');
final _number = RegExp(r'\d+(?:\.\d+)?');
const _accents = {'á': 'a', 'à': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
  'ó': 'o', 'ò': 'o', 'ô': 'o', 'ö': 'o', 'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ñ': 'n', 'ç': 'c'};

/// 只多這種字不算不同（GORDON'S、GORDON'S GIN）；兩邊都有但不一樣（GIN、VODKA）還是不同
const _generic = {'gin', 'rum', 'vodka', 'whisky', 'whiskey', 'tequila', 'liqueur', 'brandy', 'wine', 'beer', 'syrup', 'the', 'de', 'la', 'le', 'el', 'of', 'and'};
/// 倫敦琴酒是一種琴酒，不是另一款；年數看前面的數字就好（12年、10 YEARS OLD、10Y）
final _dryGin = RegExp(r'\b(?:london\s+dry|london|dry)\s+gin\b|\blondon\s+dry\b');
final _years = RegExp(r'(\d)\s*(?:年份?|(?:years?(?:\s+ol?d?)?|yrs?|y\.?o\.?|y)(?![a-z]))');

/// 自己就是完整的字，不是「GRAPEFRUIT」裁剩的（Monin Grape、Monin Grapefruit 是兩樣東西）
const _whole = {
  'red', 'blue', 'black', 'white', 'gold', 'green', 'pink', 'rose', 'grape', 'lemon', 'lime', 'orange', 'apple', 'peach', 'pear', 'plum', 'pine', 'mango', 'melon',
  'cherry', 'berry', 'cran', 'straw', 'elder', 'coco', 'corn', 'pea', 'egg', 'mint', 'pepper', 'ginger', 'water', 'honey', 'butter', 'milk', 'cream', 'coffee', 'tea',
  'dry', 'sweet', 'sour', 'malt', 'rye', 'oak', 'old', 'new', 'single', 'double', 'sea', 'star', 'sun', 'beef', 'crab', 'fish', 'gin', 'rum', 'beer', 'wine',
};

/// 兩三個字母、但是在講是哪一支酒的
const _grades = {'xo', 'vs', 'vo', 'no'};

/// 換一個就是另一樣東西的字（顏色、口味、部位、大小、數字、有無）
const _telling = '紅白黑藍綠金銀黃粉紫橙棕灰青褐雙單大中小新老陳特頂初高低全上下前後左右內外一二三四五六七八九十百千萬半有無生熟動植'
    '甜苦酸辣鹹淡乾濕冷熱冰溫軟硬濃薄粗細桃梨莓梅橘柑柚檸檬萊姆蕉蔗草椰莉薑蒜蔥茶咖可巧榛杏栗瓜芒鳳荔葡蘋櫻越焦蜜奶豆麥米粉果花葉根玫桂蘭菊艾香肉月骨腿胸排翅皮牛豬雞鴨羊魚蝦蟹貝男女公母';

/// 名字拿掉包裝寫法（12入/箱）和活動、報表這類記號；整箱算的（箱、件、盒…）一箱幾瓶照留
String cleanItemName(String name, {String? unit}) {
  final tidy = tidyItemName(name);
  var s = tidy.replaceAll(RegExp(_mark.pattern, caseSensitive: false), ' ');
  if (const {'瓶', '罐', '支', ''}.contains(plainUnit(unit ?? ''))) s = s.replaceAll(RegExp(r'\d+\s*[入人](?:\s*[/／]\s*箱?)?'), ' ');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.isEmpty ? tidy : s;
}

/// 照片常讀錯的字，一組裡的互相當成同一個字，第一個是對的。只放換了也不會變成另一樣東西的
const _lookalikes = ['琴零寧', '獅獨', '伯怕', '醇純銑', '干于', '入人', '佛弗'];

/// 同一樣東西有好幾種寫法時，名字挑乾淨的：讀錯字的最不要，再來是帶「12入/箱」「(活動)」、後面被裁掉的
int nameNoise(String name) {
  final s = _half(name).toLowerCase();
  final wrong = _lookalikes.expand((g) => g.split('').skip(1)).where(s.contains).length;
  return wrong * 4 + (_pack.hasMatch(s) ? 1 : 0) + (_mark.hasMatch(s) ? 1 : 0) + (ItemFace._isCut(name) ? 1 : 0);
}

/// 一個品名拆好的樣子，比對時重複用。typed：老闆自己改過的名字（常常會改短）；price 沒有就填 null（庫存品項）
class ItemFace {
  ItemFace(String name, {String? unit, String? vendor, this.price, this.typed = false})
      : unit = _unitOf(unit),
        vendor = (vendor ?? '').trim() {
    var s = _half(tidyItemName(name)).toLowerCase().replaceAllMapped(RegExp('[${_accents.keys.join()}]'), (m) => _accents[m[0]]!);
    final cut = _isCut(name) && !_finished.hasMatch(s);
    cutWord = cut && _endsWord.hasMatch(s);
    cutHan = cut && _endsHan.hasMatch(s);
    pack = int.tryParse(_pack.firstMatch(s)?[1] ?? '');
    s = s.replaceAll(_pack, ' ').replaceAll(_mark, ' ');
    if (_volume.firstMatch(s) case final m?) {
      final v = double.parse(m[1]!);
      ml = (m[2] == 'l' ? v * 1000 : m[2] == 'cl' ? v * 10 : v).round();
      s = s.replaceRange(m.start, m.end, ' ');
    }
    s = s.replaceAll(_dryGin, ' gin ').replaceAllMapped(_years, (m) => '${m[1]} ');
    var h = _han.allMatches(s).map((m) => m[0]).join();
    if (h.length > 2 && h.endsWith('酒')) h = h.substring(0, h.length - 1); // 苦艾、苦艾酒
    han = h;
    words = [for (final m in _word.allMatches(s.replaceAll(RegExp(r"['’.]|\b[a-z](?=\d)"), ''))) m[0]!]; // T10 的 T 是編號，不當成一個字
    // 裁到只剩一兩個字母的最後一個字（「FINO S」「YEARS OL」）看不出是什麼，不比
    if (cutWord && words.length > 1 && words.last.length <= 2 && !_grades.contains(words.last)) words.removeLast();
    numbers = _number.allMatches(s).map((m) => m[0]).join('|');
  }

  final String unit, vendor;
  final double? price;
  final bool typed;
  /// 寫到單據欄位的最後（中文算兩格，約 30 格），後面可能被裁掉：裁在英文；裁在中文的，最後那個字常常只剩一半，看不準
  late final bool cutWord, cutHan;
  late final String han, numbers;
  late final List<String> words;
  int? ml, pack;

  static String _unitOf(String? unit) => plainUnit(_half(unit ?? '')).toLowerCase();
  static bool _isCut(String s) => s.trim().runes.fold(0, (n, r) => n + (r > 0xff ? 2 : 1)) >= 28 || _tail.hasMatch(s.trim());
}

/// 英文單據的「btl」（常讀成 bt1）就是瓶；「瓶(?)」拿掉問號
String plainUnit(String unit) {
  final u = tidyItemName(unit);
  return const {'btl', 'bt', 'bt1', 'bottle'}.contains(u.toLowerCase()) ? '瓶' : u;
}

/// 一個一個算的單位：後面寫的「12入/箱」只是包裝說明
const _single = {'瓶', '罐', '支'};

/// yes＝同一樣，可以自動併；ask＝很像，但要人決定；no＝不是
enum ItemMatch { no, ask, yes }

/// 英文比完的結果：same 一樣、cut 最後一個字只剩前半、more 寫到欄位最後、後面可能還有字、typo 長的字差一個字母、none 有一邊沒寫英文、no 不一樣
enum _Words { same, cut, more, typo, none, no }

/// 兩個品名是不是同一樣東西。老闆 2026-12-27：「Tanqueray」和「Tanqueray Ten」是不同的酒——
/// 英文多一個字、顏色口味年份容量不同，都是不同的東西；只有看得出來是讀錯、被裁掉、包裝寫法不同的才算同一樣。
/// sameSlip：兩個寫法在同一張單上各佔一行（讀錯字不會這樣，多半真的是兩樣東西）
ItemMatch matchItems(ItemFace a, ItemFace b, {bool sameSlip = false}) {
  if (a.vendor.isEmpty || a.vendor != b.vendor) return ItemMatch.no;
  if (a.unit != b.unit && a.unit.isNotEmpty && b.unit.isNotEmpty) return ItemMatch.no;
  if (a.ml != b.ml && a.ml != null && b.ml != null) return ItemMatch.no;
  if (a.numbers != b.numbers) return ItemMatch.no; // 年份、型號
  if (a.pack != b.pack && a.pack != null && b.pack != null && !_single.contains(a.unit)) return ItemMatch.no; // 一箱 24 罐、一箱 12 罐
  final w = _compareWords(a, b);
  if (w == _Words.no || (a.han.isEmpty && b.han.isEmpty && w == _Words.none)) return ItemMatch.no;

  // 價錢：沒有價錢（庫存品項）的只認名字，要靠價錢才能確定的就不自動併
  final pa = a.price, pb = b.price, known = pa != null && pb != null;
  final gap = known ? (pa - pb).abs() / (pa > pb ? pa : pb) : 0.0;
  final samePrice = known && gap < 0.0001;
  final letters = a.words.join().length < b.words.join().length ? a.words.join().length : b.words.join().length;
  bool sure(_Words w) => switch (w) {
        _Words.same => gap <= 0.15,
        _Words.cut => gap <= 0.05 && (a.han.length >= 3 || a.cutWord || b.cutWord),
        _Words.typo => samePrice,
        _Words.more => samePrice && a.han.length >= 5 && letters <= 3, // 「聖杰曼接骨木花利口酒 ST.」：英文幾乎沒印到，看中文
        _Words.none => samePrice && a.han.length >= 3 && (a.words.isEmpty ? a.typed : b.typed),
        _Words.no => false,
      };

  final x = a.han, y = b.han;
  if (x == y) return sure(w) ? ItemMatch.yes : ItemMatch.ask;
  // 中文寫到欄位最後被裁掉：「…單一麥芽威士忌(雪莉」「…(雪莉桶)」
  if ((a.cutHan && x.length >= 6 && y.startsWith(x)) || (b.cutHan && y.length >= 6 && x.startsWith(y))) {
    return w == _Words.same && samePrice ? ItemMatch.yes : ItemMatch.ask;
  }
  final n = x.length < y.length ? x.length : y.length;
  final diff = [for (var i = 0; i < n; i++) if (x[i] != y[i]) (x[i], y[i])];
  // 只差一個常讀錯的字（琴酒、零酒），名字再短也算。沒有價錢可以對的（庫存品項），要英文也對得上
  if (x.length == y.length && diff.length == 1 && _lookalikes.any((g) => g.contains(diff.single.$1) && g.contains(diff.single.$2))) {
    final enough = samePrice || (!known && letters >= 3);
    return enough && !sameSlip && (w == _Words.same || w == _Words.cut) ? ItemMatch.yes : ItemMatch.ask;
  }
  // 有一張沒寫中文、英文一樣：是哪一款常常只寫在中文（GORDON'S、高登粉紅琴酒 GORDON'S）
  if (n == 0 && letters >= 4 && w == _Words.same) return ItemMatch.ask;
  if (n < 3 || (n == 3 && letters < 4)) return ItemMatch.no;
  if (x.length != y.length) {
    final extra = _oneExtra(x, y);
    return extra == null || _telling.contains(extra) ? ItemMatch.no : ItemMatch.ask;
  }
  if (diff.length > 1) return diff.length == 2 && n >= 6 && letters >= 4 && samePrice && !diff.any((d) => _telling.contains(d.$1) || _telling.contains(d.$2)) ? ItemMatch.ask : ItemMatch.no;
  final (p, q) = diff.single;
  return _telling.contains(p) && _telling.contains(q) ? ItemMatch.no : ItemMatch.ask;
}

/// 好幾種寫法算成一項之後，再來的這個合不合：容量、單位、一箱幾瓶，那一項裡有寫過的就要有一個一樣。
/// 「Campari」跟哪個容量都對得上，「Campari 700ml」「Campari 1000ml」不能靠它混成一項
bool fitsGroup(ItemFace a, Iterable<ItemFace> group, {bool unit = true}) {
  bool ok(Object? mine, Iterable<Object?> told) => mine == null || told.nonNulls.isEmpty || told.contains(mine);
  String? unitOf(ItemFace f) => f.unit.isEmpty ? null : f.unit;
  return ok(a.ml, group.map((f) => f.ml)) &&
      (!unit || ok(unitOf(a), group.map(unitOf))) &&
      (_single.contains(a.unit) || ok(a.pack, group.where((f) => f.unit == a.unit).map((f) => f.pack)));
}

/// 入庫頁用：名字看得出來是另一樣東西，不用問「是不是同一樣」：英文不同（Tanqueray、Tanqueray Ten）、數字不同、中文換了字（白可可、茉莉香）。
/// 只有一邊寫中文、一邊的字另一邊都有（白桃汁、白桃果汁）、中文一樣英文只是比較長的，看不出來，還是要問
bool clearlyOther(ItemFace a, ItemFace b) {
  if (matchItems(a, b) != ItemMatch.no) return false;
  if (a.numbers != b.numbers && a.numbers.isNotEmpty && b.numbers.isNotEmpty) return true;
  if (_compareWords(a, b) == _Words.no) {
    final n = a.words.length < b.words.length ? a.words.length : b.words.length;
    return a.han.length < 3 || a.han != b.han || a.words.take(n).join(' ') != b.words.take(n).join(' ');
  }
  if (a.han.length < 2 || b.han.length < 2) return a.han.isEmpty && b.han.isEmpty;
  return !_readings(a).any((x) => _readings(b).any((y) => _within(x, y) || _within(y, x)));
}

/// 中文可能的樣子：常讀錯的字當成同一個；裁在中文的，少了最後那個字也算
List<String> _readings(ItemFace f) {
  final s = f.han.split('').map((c) => _lookalikes.firstWhere((g) => g.contains(c), orElse: () => c)[0]).join();
  return [s, if (f.cutHan && s.length > 3) s.substring(0, s.length - 1)];
}

/// 看不出來是不是同一樣，要問人：很像，或一邊的字另一邊都有（白桃汁、白桃果汁）
bool maybeSame(ItemFace a, ItemFace b) =>
    matchItems(a, b) != ItemMatch.no || (a.han.length >= 3 && b.han.length >= 3 && !clearlyOther(a, b));

/// short 的字照順序都在 long 裡
bool _within(String short, String long) {
  var i = 0;
  for (var j = 0; i < short.length && j < long.length; j++) {
    if (short[i] == long[j]) i++;
  }
  return i == short.length;
}

_Words _compareWords(ItemFace a, ItemFace b) {
  final x = a.words, y = b.words;
  if (x.isEmpty || y.isEmpty) return x.isEmpty && y.isEmpty ? _Words.same : _Words.none;
  if (x.join() == y.join()) return _Words.same;
  var i = 0, j = 0, out = _Words.same;
  var skipA = false, skipB = false; // 少寫了種類字（GIN）
  while (i < x.length && j < y.length) {
    final p = x[i], q = y[j];
    if (p == q) {
      i++;
      j++;
    } else if (i == x.length - 1 && p.length >= 3 && q.startsWith(p) || j == y.length - 1 && q.length >= 3 && p.startsWith(q)) {
      final (short, side) = p.length < q.length ? (p, a) : (q, b);
      if (_whole.contains(short)) {
        if (!side.cutWord) return _Words.no;
        out = _Words.more;
      } else if (out == _Words.same) {
        out = _Words.cut;
      }
      i++;
      j++;
    } else if ((p.length > q.length ? p : q).length >= 8 && _oneOff(p, q)) {
      out = _Words.typo;
      i++;
      j++;
    } else if (_generic.contains(p) && !_generic.contains(q)) {
      i++;
      skipA = true;
    } else if (_generic.contains(q) && !_generic.contains(p)) {
      j++;
      skipB = true;
    } else {
      return _Words.no;
    }
  }
  final left = [...x.skip(i), ...y.skip(j)].where((w) => !_generic.contains(w));
  if (left.isEmpty) return out;
  // 剩下整個字：另一邊是寫到欄位最後的，後面可能還有字；不然就是另一樣東西（Tanqueray、Tanqueray Ten）
  return (i < x.length ? b.cutWord && !skipB : a.cutWord && !skipA) ? _Words.more : _Words.no;
}

/// 長的那個只多一個字：回傳多的是哪個字
String? _oneExtra(String a, String b) {
  final long = a.length > b.length ? a : b, short = a.length > b.length ? b : a;
  if (long.length != short.length + 1) return null;
  for (var i = 0; i < long.length; i++) {
    if (long.replaceRange(i, i + 1, '') == short) return long[i];
  }
  return null;
}

/// 差一個字母（換一個、多一個、少一個）
bool _oneOff(String a, String b) {
  if (a.length != b.length) return _oneExtra(a, b) != null;
  var n = 0;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) n++;
  }
  return n <= 1;
}
