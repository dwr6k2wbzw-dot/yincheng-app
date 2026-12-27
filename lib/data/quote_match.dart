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
final _letters = RegExp(r'\p{L}', unicode: true);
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

/// 運費、服務費、押金、折扣這種整行都不是貨的：不進報價，入庫頁先帶「不入庫存」。
/// 貨的名字後面寫「免費」「含運費」「免運費」「含稅」的還是貨
final _fee = RegExp(r'^(?!.*[免含]\S{0,3}費)[^\d]{0,12}(?:費用?|押金|保證金|折扣|折讓)[\s\dx×*.]*$|^(?:營業|加值型營業|進口)?稅[金額]?$|^(?:shipping|freight|delivery|handling)$|^[a-z ]{0,20}\b(?:fee|charge)s?$', caseSensitive: false);
bool feeItem(String name) => _fee.hasMatch(name.replaceAll(_bracket, '').trim());

String halfWidth(String s) => String.fromCharCodes(s.runes.map((r) => r == 0x3000 ? 0x20 : r >= 0xff01 && r <= 0xff5e ? r - 0xfee0 : r));

final _point = RegExp(r'(^|[^a-z\d.])\.(?=\d)|([a-z])\.(?=\d+\s*(?:(?:ml|cl|dl|l|cc|kg|g)(?![a-z])|公升|毫升|公斤|台斤|升|斤|克))');
/// 「.5L」就是 0.5L，補上前面的 0 才不會跟 5L 混在一起。「No.5」的點不是小數點，「Cola.5L」的是（s 是小寫）
String leadingZero(String s) => s.replaceAllMapped(_point, (m) => '${m[1] ?? m[2]}0.');
final _thousands = RegExp(r'(\d),(?=\d{3}(?!\d))');
String _plainNumber(String n) => n.contains('.') ? n.replaceFirst(RegExp(r'\.?0+$'), '') : n; // 5.0 就是 5

final _pack = RegExp(r'(\d+)\s*[入人](?!份)(?:\s*[/／]\s*箱?)?');
/// 廠商自己的記號：(活動)、(報表)、最前面或寫在「12入/箱」前面的 (B)
final _mark = RegExp(r'^\s*[(\[【]\s*b\s*[)\]】]|[(\[【]\s*b\s*[)\]】](?=\s*\d+\s*[入人])|[(\[【]\s*(?:活動?|報表|現貨)\s*[)\]】]|-\s*活動?$');
final _volume = RegExp(r'(\d+(?:\.\d+)?)\s*(ml|cl|dl|l)(?![a-z])');
const _perMl = {'ml': 1, 'cl': 10, 'dl': 100, 'l': 1000};
/// 英文以外的字，照順序比：中文、日文、韓文、①。只看漢字的話，「ポッキー」「プリッツ」是兩個空白，會變成同一樣
final _han = RegExp(r'(?![a-zß-ɏ])[\p{L}\p{M}\p{Nl}\p{No}]', unicode: true);
final _endsHan = RegExp(r'[\u3040-\u9fff]$');
final _endsWord = RegExp(r'[a-z]\.?$');
/// 最後是包裝、活動、容量、括號：名字寫完了，再長也不是被裁掉的
final _finished = RegExp(r'(?:\d+\s*[入人](?:\s*/\s*箱?)?|\d+(?:\.\d+)?\s*(?:ml|cl|dl|l)|[)\]】]|-\s*活動?)$');
/// 括號開了沒關，後面被裁掉了：「…威士忌(雪莉」
final _openBracket = RegExp(r'[(\[【][^()\[\]【】]*$');
final _word = RegExp(r'[a-zß-ɏ]+|\+'); // A、A+ 是兩種等級
/// 數字，和前面黏著的一個字母：T10、V8、A5
final _number = RegExp(r'(?:\b([a-z]))?(\d+(?:\.\d+)?)');
const _accents = {'á': 'a', 'à': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
  'ó': 'o', 'ò': 'o', 'ô': 'o', 'ö': 'o', 'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ñ': 'n', 'ç': 'c'};

/// 種類字，少寫一個不算不同，但中文也要看得出是那一種：「高登琴酒 GORDON'S」少了 GIN 還是琴酒；
/// 「MONIN BLUE CURACAO」和「MONIN BLUE CURACAO LIQUEUR」可能一個是糖漿、一個是酒，要問
final _kinds = {
  for (final MapEntry(:key, :value) in const {
    'gin': '琴', 'rum': '蘭姆', 'vodka': '伏特加', 'whisky': '威士忌', 'tequila': '龍舌蘭', 'brandy': '白蘭地',
    'liqueur': '利口|香甜', 'wine': '[萄紅白泡]酒', 'beer': '啤酒', 'syrup': '糖漿|果露',
  }.entries) key: RegExp(value),
};
const _little = {'the', 'de', 'la', 'le', 'el', 'of', 'and'};
/// 名字只印到這裡的，後面一定還有字（ST. GERMAIN）；「XO」「RED」自己就是完整的
const _opener = {'the', 'de', 'la', 'le', 'el', 'st', 'san', 'dr', 'mr'};
/// 這幾種少寫最後的「酒」還是同一樣；「葡萄」「葡萄酒」、「薄荷」「薄荷酒」不是
final _liquor = RegExp(r'(苦艾|香艾|威士忌|伏特加|蘭姆|龍舌蘭|白蘭地|利口|香甜)酒$');
/// 倫敦琴酒是一種琴酒，不是另一款；年數看前面的數字就好（12年、10 YEARS OLD、10Y）
final _dryGin = RegExp(r'\b(?:london\s+dry|london|dry)\s+gin\b|\blondon\s+dry\b');
final _years = RegExp(r'(\d)\s*(?:年份?|(?:years?(?:\s+ol?d?)?|yrs?|y\.?o\.?|y)(?![a-z]))');

/// 自己就是完整的字，不是「GRAPEFRUIT」裁剩的（Monin Grape、Monin Grapefruit 是兩樣東西）；多出來的那一段是這些字的（…MINT），也不自動併。
/// 五百多個食物、酒的英文兩兩比，前半段剛好是另一個字的都在這裡
const _whole = {
  'fruit', 'ade', 'flower', 'grass', 'leaf', 'seed', 'bean', 'root', 'cake', 'bread', 'juice', 'sauce', 'powder', 'oil', 'latte', 'mocha', 'soda', 'tonic', 'light', 'lite', 'zero', 'free', 'plus',
  'vanilla', 'caramel', 'chocolate', 'cocoa', 'hazelnut', 'coconut', 'banana', 'almond', 'maple', 'cinnamon', 'smoke', 'spice', 'ale', 'stout', 'lager', 'cider', 'spritz',
  'red', 'blue', 'black', 'white', 'gold', 'green', 'pink', 'rose', 'tan', 'grape', 'lemon', 'lime', 'orange', 'apple', 'peach', 'pear', 'plum', 'pine', 'mango', 'melon',
  'cherry', 'berry', 'cran', 'straw', 'elder', 'goose', 'star', 'dragon', 'jack', 'coco', 'cola', 'corn', 'pea', 'nut', 'oat', 'soy', 'beet', 'egg', 'yam', 'jam', 'mint', 'pepper',
  'ginger', 'nectar', 'water', 'honey', 'sugar', 'butter', 'milk', 'cream', 'cheese', 'coffee', 'tea', 'pie', 'dry', 'sweet', 'sour', 'bitter', 'bitters', 'malt', 'rye', 'oak', 'wood',
  'cask', 'port', 'old', 'new', 'single', 'double', 'super', 'sea', 'sun', 'spring', 'bull', 'bush', 'bubble', 'beef', 'crab', 'fish', 'gin', 'rum', 'beer', 'wine', 'sec', 'blanc', 'martin', 'american',
};
final _roman = RegExp(r'^[ivx]+$');

/// 換一個就是另一樣東西的字（顏色、口味、部位、大小、數字、有無）
const _telling = '紅白黑藍綠金銀黃粉紫橙棕灰青褐雙單大中小新老陳特頂初高低全上下前後左右內外一二三四五六七八九十百千萬半有無生熟動植'
    '甜苦酸辣鹹淡乾濕冷熱冰溫軟硬濃薄粗細桃梨莓梅橘柑柚檸檬萊姆蕉蔗草椰莉薑蒜蔥茶咖可巧榛杏栗瓜芒鳳荔葡蘋櫻越焦蜜奶豆麥米粉果花葉根玫桂蘭菊艾香肉月骨腿胸排翅皮牛豬雞鴨羊魚蝦蟹貝男女公母';

/// 名字拿掉活動、報表這類記號；論瓶、罐、支進的，「12入/箱」只是一箱幾瓶，也拿掉。
/// 整箱算的（箱、盒…）和沒寫單位的照留：手套 100入、200入是兩樣
String cleanItemName(String name, {String? unit}) {
  final tidy = tidyItemName(name);
  var s = tidy.replaceAll(RegExp(_mark.pattern, caseSensitive: false), ' ');
  if (_single.contains(plainUnit(unit ?? ''))) s = s.replaceAll(_pack, ' ');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.isEmpty ? tidy : s;
}

/// 照片常讀錯的字，一組裡的互相當成同一個字，第一個是對的。只放換了也不會變成另一樣東西的
const _lookalikes = ['琴零寧', '獅獨', '伯怕', '醇純銑', '干于', '入人', '佛弗'];

/// 同一樣東西有好幾種寫法時，名字挑乾淨的：讀錯字的最不要，再來是帶「12入/箱」「(活動)」、後面被裁掉的
int nameNoise(String name) {
  final s = halfWidth(name).toLowerCase();
  final wrong = _lookalikes.expand((g) => g.split('').skip(1)).where(s.contains).length;
  return wrong * 4 + (_pack.hasMatch(s) ? 1 : 0) + (_mark.hasMatch(s) ? 1 : 0) + (ItemFace._isCut(name) ? 1 : 0);
}

/// 讀單的 AI 註記裡這些只是在說看不清楚；還寫了別的（「疑似 TEN」「像是10號」），就是它自己也沒把握是哪一樣
final _justBlur = RegExp(r'看不清楚?|看不到|看不出來?|無法辨識|無法判讀|難以?辨識?|字跡|潦草|模糊|疑似|像是|不太?確定|無法確定|手寫|截斷|[被有]?(?:遮住|裁掉)|品名|品項|文字|部分|[\s,，、。?？.…]');

/// 註記裡猜了是哪一樣（疑似 TEN）：不能當成就是前面寫的那個
bool guessedItem(String name) => _bracket.allMatches(name).any((m) => _doubt.hasMatch(m[1]!) && m[1]!.replaceAll(_justBlur, '').isNotEmpty);

/// 一個品名拆好的樣子，比對時重複用。price 沒有就填 null（庫存品項）。
/// slip：老闆改過的名字，原本單子上的樣子；他沒寫英文的，英文照單子上的比（改短成「高登琴酒」，也不會跟「高登琴酒 GORDON PINK」變同一樣）
class ItemFace {
  ItemFace(String name, {String? unit, String? vendor, this.price, ItemFace? slip})
      : unit = _unitOf(unit),
        vendor = (vendor ?? '').trim(),
        guessed = guessedItem(name) {
    final raw = halfWidth(tidyItemName(name));
    var s = leadingZero(_lower(raw)).replaceAllMapped(_thousands, (m) => m[1]!).replaceAll('whiskey', 'whisky');
    heads = {
      for (final m in _joined.allMatches(raw.replaceAll(RegExp("['’.]"), '')))
        for (var i = 1; i < m[0]!.length; i++)
          if (_isUpper(m[0]![i]) && !_isUpper(m[0]![i - 1])) _lower(m[0]!.substring(0, i)),
    };
    final cut = _isCut(name) && !_finished.hasMatch(s);
    cutWord = cut && _endsWord.hasMatch(s);
    cutHan = cut && _endsHan.hasMatch(s);
    open = _openBracket.hasMatch(s);
    pack = int.tryParse(_pack.firstMatch(s)?[1] ?? '');
    s = s.replaceAll(_mark, ' ').replaceAll(_pack, ' ');
    if (_volume.firstMatch(s) case final m?) {
      size = (double.parse(m[1]!) * _perMl[m[2]]! * 100).round();
      s = s.replaceRange(m.start, m.end, ' ');
    }
    s = s.replaceAll(_dryGin, ' gin ').replaceAllMapped(_years, (m) => '${m[1]} ');
    han = _han.allMatches(s).map((m) => m[0]).join().replaceFirstMapped(_liquor, (m) => m[1]!);
    final n = _number.allMatches(s);
    numbers = n.map((m) => _plainNumber(m[2]!)).join('|');
    codes = [for (final m in n) m[1] ?? ''];
    final w = [for (final m in _word.allMatches(s.replaceAll(RegExp(r"['’.]|\b[a-z](?=\d)"), ''))) m[0]!];
    words = w.isEmpty ? slip?.words ?? w : w;
  }

  final String unit, vendor;
  final double? price;
  /// 註記裡猜了是哪一樣
  final bool guessed;
  /// 寫到單據欄位的最後（中文算兩格，約 30 格），後面可能被裁掉：裁在英文；裁在中文的，最後那個字常常只剩一半，看不準
  late final bool cutWord, cutHan;
  /// 括號還沒關就沒了
  late final bool open;
  late final String han, numbers;
  late final List<String> words, codes;
  /// 英文兩個字連在一起寫的（ChocolateMint），前面那個字：是完整的字，不是裁剩的
  late final Set<String> heads;
  int? size, pack; // 容量，百分之一毫升（118.3ml 和 118ml 不一樣）

  static final _joined = RegExp(r'\p{L}+', unicode: true), _accent = RegExp('[${_accents.keys.join()}]'), _marksOnly = RegExp('[\u0300-\u036f]');
  static String _lower(String s) => s.toLowerCase().replaceAllMapped(_accent, (m) => _accents[m[0]]!).replaceAll(_marksOnly, '');
  static bool _isUpper(String c) => c != c.toLowerCase();
  static String _unitOf(String? unit) => plainUnit(halfWidth(unit ?? '')).toLowerCase();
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

/// 英文比完的結果：same 一樣、cut 最後一個字只剩前半、tail 兩張都寫到欄位最後、一張多印出一個字母、typo 長的字差一個字母、
/// unsure 少一個種類字（SYRUP、LIQUEUR）而且中文看不出來、裁剩的太短、more 寫到欄位最後、後面可能還有字、none 有一邊沒寫英文、no 不一樣
enum _Words { same, cut, tail, typo, unsure, more, none, no }

/// 兩個品名是不是同一樣東西。老闆 2026-12-27：「Tanqueray」和「Tanqueray Ten」是不同的酒——
/// 字、數字、容量都要對得上，只有這裡列得出來的寫法差異才算同一樣：讀錯的字、包裝和活動記號、年數寫法、裁在一半的字。其他的一律問人或分開。
/// 價錢一樣不能證明是同一樣（同一家的糖漿每一種都同價），只拿來多擋一層。
/// sameSlip：兩個寫法在同一張單上各佔一行（讀錯字不會這樣，多半真的是兩樣東西）
ItemMatch matchItems(ItemFace a, ItemFace b, {bool sameSlip = false}) {
  if (a.vendor.isEmpty || a.vendor != b.vendor) return ItemMatch.no;
  if (a.unit != b.unit && a.unit.isNotEmpty && b.unit.isNotEmpty) return ItemMatch.no;
  if (a.size != b.size && a.size != null && b.size != null) return ItemMatch.no;
  if (a.numbers != b.numbers) return ItemMatch.no; // 年份、型號
  for (final (i, c) in a.codes.indexed) {
    if (c != b.codes[i] && c.isNotEmpty && b.codes[i].isNotEmpty) return ItemMatch.no; // A5、B5
  }
  final boxed = !_single.contains(a.unit), packs = a.pack != b.pack && a.pack != null && b.pack != null;
  if (boxed && packs) return ItemMatch.no; // 一箱 24 罐、一箱 12 罐
  final m = _compare(a, b, sameSlip, blank: a.size != b.size || a.unit != b.unit || boxed && a.pack != b.pack);
  final doubt = packs || a.guessed || b.guessed || a.codes.join('|') != b.codes.join('|');
  return m == ItemMatch.yes && doubt ? ItemMatch.ask : m;
}

/// blank：有一張沒寫容量、單位或一箱幾瓶，價錢也要一樣才算
ItemMatch _compare(ItemFace a, ItemFace b, bool sameSlip, {required bool blank}) {
  final w = _compareWords(a, b);
  final x = a.han, y = b.han;
  if (w == _Words.no || (x.isEmpty && y.isEmpty && w == _Words.none)) return ItemMatch.no;

  // 價錢：沒有價錢（庫存品項）的只認名字，要靠價錢才能確定的就不自動併
  final pa = a.price, pb = b.price, known = pa != null && pb != null;
  final gap = known ? (pa - pb).abs() / (pa > pb ? pa : pb) : 0.0;
  final samePrice = known && gap < 0.0001;
  final few = a.words.join().length < b.words.join().length ? a.words : b.words, letters = few.join().length;

  if (x == y) {
    final sure = switch (w) {
      _Words.same => blank ? samePrice || !known : gap <= 0.15,
      _Words.cut => samePrice && (x.length >= 3 || a.cutWord || b.cutWord) || !known && x.length >= 5,
      _Words.tail => (samePrice || !known) && x.length >= 5,
      _Words.typo => samePrice,
      _Words.more => samePrice && x.length >= 5 && few.length == 1 && _opener.contains(few.single), // 「聖杰曼接骨木花利口酒 ST.」：英文幾乎沒印到，看中文
      _ => false,
    };
    return sure ? ItemMatch.yes : ItemMatch.ask;
  }
  // 中文寫到欄位最後被裁掉：括號沒關、只少一個字的才確定（「…威士忌(雪莉」「…(雪莉桶)」）；「…葡萄」「…葡萄柚」要問
  final (short, long, side) = x.length < y.length ? (x, y, a) : (y, x, b);
  if (side.cutHan && short.length >= 6 && long.startsWith(short)) {
    return side.open && long.length == short.length + 1 && w == _Words.same && samePrice ? ItemMatch.yes : ItemMatch.ask;
  }
  final n = short.length;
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
  return ok(a.size, group.map((f) => f.size)) &&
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
  void slip(_Words w) => out = out == _Words.same ? w : _Words.unsure; // 兩種小差別加在一起：問人
  bool loose(String w) => _little.contains(w) || _kinds.containsKey(w);
  void drop(String w) {
    final kind = _kinds[w];
    if (kind != null && !(kind.hasMatch(a.han) && kind.hasMatch(b.han))) out = _Words.unsure;
  }

  var skipA = false, skipB = false; // 少寫了種類字（GIN）
  while (i < x.length && j < y.length) {
    final p = x[i], q = y[j];
    if (p == q) {
      i++;
      j++;
    } else if (i == x.length - 1 && q.startsWith(p) || j == y.length - 1 && p.startsWith(q)) {
      final (short, long, side, other) = p.length < q.length ? (p, q, a, b) : (q, p, b, a);
      final rest = long.substring(short.length);
      if (rest.length == 1 && long.length >= 8) {
        slip(_Words.typo);
      } else if (rest == 's') {
        slip(_Words.unsure); // ROSE、ROSES
      } else {
        final whole = short.length < 3 || _whole.contains(short) || other.heads.contains(short) || _roman.hasMatch(short);
        if (whole && !side.cutWord) return _Words.no;
        // 要看得出真的是被裁掉的：寫到欄位最後，或中文夠長、對得上；多出來的不是另一個字（…MINT）；
        // 而且至少剩四個字母、一半以上：CAR 可能是 CARAMEL，也可能是 CARDAMOM
        final cut = (side.cutWord || side.han.length >= 6) && !_whole.contains(rest) && short.length >= 4 && short.length * 2 >= long.length;
        slip(whole ? _Words.more : cut ? _Words.cut : _Words.unsure);
      }
      i++;
      j++;
    } else if ((p.length > q.length ? p : q).length >= 8 && _oneOff(p, q)) {
      slip(_Words.typo);
      i++;
      j++;
    } else if (loose(p) && !loose(q)) {
      drop(p);
      i++;
      skipA = true;
    } else if (loose(q) && !loose(p)) {
      drop(q);
      j++;
      skipB = true;
    } else {
      return _Words.no;
    }
  }
  final left = [...x.skip(i), ...y.skip(j)];
  if (left.every(loose)) {
    left.forEach(drop);
    return out;
  }
  // 兩張都寫到欄位最後，一張少空一格、多印出下一個字的頭（「FINO」「FINO S」）
  if (out == _Words.same && left.length == 1 && left.single.length == 1 && a.cutWord && b.cutWord) return _Words.tail;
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
