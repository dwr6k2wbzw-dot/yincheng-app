// 進貨品項明細的計算（0087，老闆 2026-11-01：拍照辨識送貨單 → 品項）
// 老闆 2026-11-13：新增進貨的畫面不再顯示品項明細，照片讀到的品項在背後存起來，用來更新「進貨報價」。
// 純函式，方便測試（不依賴畫面）
import 'models.dart';
import 'quote_match.dart';
import '../config.dart';

double round2(double v) => (v * 100).round() / 100;

/// 數量存兩位小數；小到會變 0 的存 0.01（資料庫不收 0）
double roundQty(double v) {
  final r = round2(v);
  return r == 0 && v != 0 ? (v < 0 ? -0.01 : 0.01) : r;
}

/// 品項小計加總（每行先四捨五入到分，同資料庫 amount 欄）
double itemsTotal(Iterable<PurchaseItem> items) => round2(items.fold<double>(0, (a, it) => a + it.amount));

const diffItemName = '其他差額（運費、稅、折讓）';

/// 存檔用的明細：品項加總跟單據金額不同時，補一行「其他差額」（不入庫存），
/// 讓明細合計＝進貨金額（老闆／店長核銷時資料庫會檢查，0006）。沒有品項就回傳空清單。
List<PurchaseItem> itemsForSave(List<PurchaseItem> items, double total) {
  final rows = [for (final it in items) if (it.name.trim().isNotEmpty && it.qty != 0) it.copy()];
  if (rows.isEmpty) return const [];
  for (final it in rows) {
    it.unitPrice = round2(it.unitPrice ?? 0);
    // 資料庫數量只存兩位小數：先照同樣的位數算小計，明細合計才會等於進貨金額、核銷得了（GPT CR-AC-28）
    it.qty = roundQty(it.qty);
    if (!it.toStock) {
      it.productId = null;
      it.stockQty = null;
    } else {
      it.stockQty = roundQty(it.stockQty!);
    }
  }
  final diff = round2(total - itemsTotal(rows));
  if (diff != 0) rows.add(PurchaseItem(name: diffItemName, qty: 1, unitPrice: diff, decided: true));
  return rows;
}

bool isDiffLine(String name) => name == diffItemName;

/// 已存的明細讀回來時，把「其他差額」那一行拿掉（存檔時重新算）
List<PurchaseItem> withoutDiffLine(List<PurchaseItem> items) => [for (final it in items) if (!isDiffLine(it.name)) it];

final _marks = RegExp(r'[\s\-_.·・()（）/]+'), _digit = RegExp(r'\d');
/// 兩個數字中間的符號要留著：拿掉的話「沙拉油 1.8L」跟「沙拉油 18L」是同一個鍵，會混成一項
String _norm(String name, {bool numbers = true}) {
  final s = numbers ? leadingZero(halfWidth(name).toLowerCase()) : name.toLowerCase();
  return s.replaceAllMapped(_marks, (m) {
    final between = numbers && m.start > 0 && m.end < s.length && _digit.hasMatch(s[m.start - 1]) && _digit.hasMatch(s[m.end]);
    return !between ? '' : m[0]!.contains('.') ? '.' : '-';
  });
}

// ---------------- 進貨報價（老闆 2026-11-13：本月進貨總表改成進貨報價）----------------
// 每個品項最近一次的進貨單價，分酒類、餐食（雜項不列）。資料來自進貨的品項明細；
// 老闆、店長可以手動改品名／單位／單價，或把某一項拿掉（purchase_quote_edits，0105）。

/// 報價的品項鍵：品名（去空白、符號、不分大小寫）＋單位。手動修改也用這個鍵對回去。
String quoteKey(String name, String? unit) => '${_norm(name)}|${(unit ?? '').trim()}';
/// 2026-12-27 以前存的鍵沒有留數字中間的符號
String _oldKey(String name, String? unit) => '${_norm(name, numbers: false)}|${(unit ?? '').trim()}';

/// 進貨的這一行在報價表的哪一項
ItemQuote? quoteOf(Iterable<ItemQuote> quotes, QuoteLine line) {
  ItemQuote? at(String key) => quotes.where((q) => q.keys.contains(key)).firstOrNull;
  return at(quoteKey(line.name, line.unit)) ?? at(_oldKey(line.name, line.unit));
}

/// 進貨品項明細的一行（帶上那筆進貨的日期、廠商、類別）
class QuoteLine {
  const QuoteLine({required this.name, this.unit, required this.unitPrice, required this.qty, required this.date,
      this.at, this.vendor, required this.categoryCode, this.stocked = false, this.stockName});
  final String name;
  final String? unit;
  final double? unitPrice;
  final double qty; // 退貨是負數（不拿來當報價）
  final DateTime date;
  final DateTime? at; // 那筆進貨登記的時間（同一天進兩次時分先後）
  final String? vendor;
  final String categoryCode;
  final bool stocked; // 掌燈：確認過要入庫存
  final String? stockName; // …入到哪個庫存品項

  /// 單子上沒把握是哪一樣（疑似 Ten）、入庫時人已經選好的：照他選的
  QuoteLine get told => stockName == null || !guessedItem(name)
      ? this
      : QuoteLine(name: stockName!, unit: unit, unitPrice: unitPrice, qty: qty, date: date, at: at, vendor: vendor, categoryCode: categoryCode, stocked: stocked);
}

/// 手動改過的報價（purchase_quote_edits）
class QuoteEdit {
  const QuoteEdit(
      {required this.key,
      this.name,
      this.unit,
      this.unitPrice,
      this.asOf,
      this.asOfAt,
      this.hidden = false,
      this.by,
      this.group,
      this.manual = false,
      this.sameAs,
      this.seen});
  final String key;
  final String? name;
  final String? unit;
  final double? unitPrice;
  final DateTime? asOf; // 改價當時最新一筆進貨的日期
  final DateTime? asOfAt; // …和那筆進貨登記的時間（同一天後來又進一次，手動改的單價也要讓位；Codex 審查）
  final bool hidden;
  final String? by;
  final String? group; // 搬到哪一類（drink／food／misc；null＝照進貨類別，0107）
  final bool manual; // 手動新增的品項（品項鍵 manual: 開頭，0107）
  /// 跟哪一項是同一樣（那一項的品項鍵，0379）；填自己的鍵＝自己一項，不要自動併到別項
  final String? sameAs;
  final String? seen; // 讀到的時候這一列的版本（updated_at 原字串），存的時候帶回去比

  /// 拿掉（hidden）：品名、單位、類別這些修改照樣留著，放回去時還在
  QuoteEdit copyWithHidden([bool hidden = true]) => QuoteEdit(
      key: key, name: name, unit: unit, unitPrice: unitPrice, asOf: asOf, asOfAt: asOfAt,
      hidden: hidden, by: by, group: group, manual: manual, sameAs: sameAs);
  /// 除了「拿掉」以外有沒有其他修改
  bool get hasChanges => name != null || unit != null || unitPrice != null || group != null;

  QuoteEdit copyWith({String? group, String? seen}) => QuoteEdit(
      key: key, name: name, unit: unit, unitPrice: unitPrice, asOf: asOf, asOfAt: asOfAt,
      hidden: hidden, by: by, group: group ?? this.group, manual: manual, sameAs: sameAs, seen: seen ?? this.seen);
}

const quoteGroups = [('drink', '酒類'), ('food', '餐食'), ('misc', '雜項')];

/// 報價表的三類，照店型叫，跟 App 其他地方同一套（公版：酒吧＝酒水、餐食；咖啡廳＝飲品、餐點；餐廳、其他＝飲料、餐點）；
/// 兩家店（沒有店型）照老闆 2026-11-13 定的叫法：酒類、餐食；公版沒選店型的店跟其他地方一樣叫酒水、餐食
/// （試用報告 2026-12-02：進貨類別叫「酒水」、報價卻寫「酒類」）。
List<(String, String)> quoteGroupsFor(String? storeKind, {bool saas = AppConfig.selfSignup}) {
  if (storeKind == null && !saas) return quoteGroups;
  final n = costGroupNames(storeKind);
  return [('drink', n.drink), ('food', n.food), ('misc', '雜項')];
}

String quoteGroupLabel(String g, [String? storeKind]) =>
    quoteGroupsFor(storeKind).firstWhere((x) => x.$1 == g, orElse: () => (g, g)).$2;

/// 報價表的一列
class ItemQuote {
  ItemQuote({required this.key, required this.name, required this.unit, required this.group, required this.price,
      required this.date, this.at, this.vendor, this.previous, this.manual = false, this.edited = false, this.hidden = false,
      required this.rawName, required this.rawUnit, required this.rawPrice, this.custom = false, this.edit,
      this.pending = false, Set<String>? keys, this.also = const [], this.like, String? shownKey, this.seen = const {}})
      : keys = keys ?? {key}, shownKey = shownKey ?? key;
  final String key;
  final String name;
  final String? unit;
  final String group; // drink 酒類／food 餐食／misc 雜項
  final double price;
  final DateTime date; // 最近一次進貨的日期
  final DateTime? at; // 最近一次進貨登記的時間
  final String? vendor;
  final double? previous; // 上一次不同的進貨單價（漲跌用）
  final bool manual; // 現在顯示的單價是手動改的
  final bool edited; // 有手動改過（品名、單位或單價）
  final bool hidden; // 已經從報價表拿掉
  final String rawName; // 進貨資料上的品名、單位、單價（還原用）
  final String? rawUnit;
  final double rawPrice;
  final bool custom; // 手動新增的（不是從進貨算出來的）
  final QuoteEdit? edit; // 目前的手動修改（搬移類別時保留其他修改用）
  final bool pending; // 第一次進，還沒決定要不要放（老闆 2026-12-27）
  final Set<String> keys; // 算成這一項的所有寫法（含自己）
  final String shownKey; // 名字、單位用的是哪個寫法
  final List<QuoteRef> also; // 其中跟畫面上不一樣的寫法（讀錯字、包裝寫法不同）
  final QuoteRef? like; // 很像但沒有自動併的那一項
  final Map<String, String?> seen; // 每種寫法讀到時的版本；存的時候一起帶，別台剛改過就整批不存
  bool get listed => !hidden && !pending; // 真的在報價表上的

  // ---- 按下去要記哪幾列（purchase_quote_edits）。其他寫法一律跟著主要的那個走，才不會拿掉之後又從別的寫法冒出來 ----
  QuoteEdit get _own => edit ?? QuoteEdit(key: key);
  List<QuoteEdit> _with(QuoteEdit main) => [main, for (final k in keys) if (k != key) QuoteEdit(key: k, sameAs: key)];

  /// 改品名、單位、單價、類別
  List<QuoteEdit> toEdit(QuoteEdit changed) => _with(changed);
  /// 加入（放回去）；name＝順手改的品名；alone＝有很像的、人說是新的：記住自己一項，之後不自動併過去
  List<QuoteEdit> toList({String? name, bool alone = false}) {
    final was = _own, renamed = name != null && name != rawName;
    return _with(QuoteEdit(
        key: key, name: renamed ? name : was.name, unit: was.unit, group: was.group, sameAs: alone ? key : was.sameAs, manual: was.manual,
        unitPrice: renamed ? null : was.unitPrice, asOf: renamed ? null : was.asOf, asOfAt: renamed ? null : was.asOfAt));
  }
  /// 不用、從報價表拿掉
  List<QuoteEdit> toHide() => _with(_own.copyWithHidden());
  /// 跟 target 是同一樣
  List<QuoteEdit> toMerge(String target) => [for (final k in keys) QuoteEdit(key: k, sameAs: target)];
  /// 這個寫法其實是另一樣東西：自己一項。拆掉的剛好是主要的那個，改過的名字、單價留給畫面上那一項
  List<QuoteEdit> toSplit(String k) {
    final own = QuoteEdit(key: k, sameAs: k);
    if (k != key) return [own];
    final rest = {shownKey, ...keys}..remove(k);
    final main = rest.first, was = _own;
    return [
      own,
      QuoteEdit(key: main, name: was.name, unit: was.unit, unitPrice: was.unitPrice, asOf: was.asOf, asOfAt: was.asOfAt, hidden: was.hidden, group: was.group),
      for (final x in rest) if (x != main) QuoteEdit(key: x, sameAs: main),
    ];
  }
  /// 還原成進貨資料：改過的都不要，但還是決定過的（不再問一次）
  List<QuoteEdit> toRestore() => _with(QuoteEdit(key: key, sameAs: edit?.sameAs));
}

/// 報價表上的一種寫法
typedef QuoteRef = ({String key, String name, String? unit});

/// 一種寫法（同一個品項鍵）的所有進貨
class _Reading {
  _Reading(this.key, this.edit);
  final String key;
  final QuoteEdit? edit;
  final lines = <(int, QuoteLine)>[];
  final joined = <_Reading>[]; // 算成這一項的其他寫法
  QuoteRef? like;
  late final QuoteLine last = lines.last.$2;
  bool before = false; // 開始問之前就買過，只是那幾次已經不在最近一年的明細裡
  // 沒有自己的進貨（最近一年只剩別的寫法）：當成很早以前就有的
  late final DateTime first = before || lines.isEmpty ? DateTime(2000) : lines.map((l) => l.$2.at ?? l.$2.date).reduce((a, b) => a.isBefore(b) ? a : b);
  late final bool stocked = lines.any((l) => l.$2.stocked);
  late final Set<DateTime> slips = {for (final (_, l) in lines) if (l.at != null) l.at!};
  // 自己沒有進貨的，用掛過來的寫法。註記裡猜了是哪一樣、還沒有人選過的（疑似 Ten）照留，不然表上會有兩個同名的
  late final String name = lines.isEmpty ? joined.first.name : guessedItem(last.name) ? last.name.trim() : tidyItemName(last.name);
  List<ItemFace> faces = []; // 進貨單上的名字；老闆改過的名字、按過「同一樣」的寫法也拿來認
}

/// 把品項明細整理成報價表。groupOf：進貨類別代碼 → drink／food／其他（其他不列）。
/// 單價：最近一次進貨（同一天照登記時間，取後面那一行）；手動改的單價在「之後沒有更新的進貨」時才算數
/// （之後＝進貨日期比較新，或同一天但登記得比較晚）。
/// 回傳含已拿掉的（hidden）、還沒決定的（pending），畫面自己分開顯示；單價高到低排（一樣價錢照品名）。
/// 0107：手動搬過的照搬過去的類別（可以搬到雜項）；手動新增的品項（manual）也列進來。
/// 從進貨自動帶進來的只有酒類、餐食（老闆 2026-11-13「雜項品項不用列」）。
///
/// 老闆 2026-12-27：
/// ・看不清楚的、運費這類費用、[skipVendor] 的廠商（手寫單）不進報價；老闆自己改過、加入過的留著。
/// ・讀錯字、包裝寫法不同的併成一項（[matchItems]；按過「同一樣」「拆開」的照人說的）。
/// ・單子上寫「（疑似 Ten）」、入庫時人選好是哪一樣的，用他選的庫存品名（[QuoteLine.told]）；還沒選的照單子上寫的。
/// ・[askSince] 以後第一次進的先放待確認；加入、拿掉過的（資料庫有那一列）、掌燈確認入庫過的不再問。null＝都不問。
///   [past]＝askSince 之前、已經不在 lines 裡的進貨：只拿來知道不是第一次進，不列、單價也不看。
List<ItemQuote> buildQuotes(Iterable<QuoteLine> lines, Iterable<QuoteEdit> edits, String? Function(String code) groupOf,
    {DateTime? askSince, bool Function(String? vendor)? skipVendor, String Function(String? vendor)? vendorOf, Iterable<QuoteLine> past = const []}) {
  final editOf = {for (final e in edits) e.key: e};
  lines = [for (final l in lines) editOf.containsKey(quoteKey(l.name, l.unit)) ? l : l.told];
  final taken = {for (final l in lines) quoteKey(l.name, l.unit)};
  // 以前用舊的鍵存過修改的照舊用那個鍵，除非那個鍵現在是別樣東西（1.8L 的舊鍵是 18L）
  String keyOf(QuoteLine l) {
    final key = quoteKey(l.name, l.unit), old = _oldKey(l.name, l.unit);
    return old == key || editOf.containsKey(key) || !editOf.containsKey(old) || taken.contains(old) ? key : old;
  }

  final readings = <String, _Reading>{};
  for (final (i, l) in lines.indexed) {
    final price = l.unitPrice;
    if (isDiffLine(l.name) || l.name.trim().isEmpty || l.qty <= 0 || price == null || price <= 0) continue;
    final g = groupOf(l.categoryCode);
    if (g != 'drink' && g != 'food') continue;
    final key = keyOf(l), ed = editOf[key];
    if ((ed == null || ed.hidden) && (unreadableItem(l.name) || feeItem(l.name) || (skipVendor?.call(l.vendor) ?? false))) continue;
    (readings[key] ??= _Reading(key, ed)).lines.add((i, l));
  }
  // 依日期舊→新（同一天照登記時間，再照原本順序）
  int older((int, QuoteLine) a, (int, QuoteLine) b) {
    var c = a.$2.date.compareTo(b.$2.date);
    if (c == 0 && a.$2.at != null && b.$2.at != null) c = a.$2.at!.compareTo(b.$2.at!);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  }

  final old = {
    for (final l in past.map((l) => l.told))
      if ((l.unitPrice ?? 0) > 0) quoteKey(l.name, l.unit): ItemFace(l.name, unit: l.unit, vendor: vendorOf?.call(l.vendor) ?? l.vendor, price: round2(l.unitPrice!))
  };
  for (final r in readings.values) {
    r.lines.sort(older);
    final vendor = vendorOf?.call(r.last.vendor) ?? r.last.vendor, renamed = r.edit?.name?.trim() ?? '';
    ItemFace face(String name, [ItemFace? slip]) =>
        ItemFace(name, unit: r.edit?.unit ?? r.last.unit, vendor: vendor, price: round2(r.last.unitPrice!), slip: slip);
    final slip = face(r.last.name);
    r.faces = [slip, if (renamed.isNotEmpty) face(renamed, slip)];
    r.before = old.containsKey(r.key) || old.values.any((o) => matchItems(slip, o) == ItemMatch.yes);
  }

  // 按過「同一樣」的：一路找到底是哪一項；繞圈、那一項不見了就自己一項
  final mains = <String, _Reading>{};
  final waiting = <_Reading>[];
  final gone = <String, _Reading>{}; // 掛過去的那一項最近一年沒進：照舊用那一項的名字
  for (final r in readings.values) {
    final seen = {r.key};
    var to = r.edit?.sameAs;
    while (to != null && seen.add(to)) {
      final next = editOf[to]?.sameAs;
      if (next == null || next == to) break;
      to = next;
    }
    final ed = editOf[to];
    final target = to == null || to == r.key
        ? null
        : readings[to] ?? (ed == null || ed.manual ? null : gone[to] ??= _Reading(to, ed));
    if (target == null) {
      waiting.add(r);
    } else {
      target.joined.add(r);
      target.faces.addAll(r.faces);
    }
  }
  waiting.addAll(gone.values);

  // 其他的照先後：決定要放的 → 本來就在表上的 → 拿掉的 → 還沒決定的；後面的跟前面某一項是同一樣就併過去
  int rank(_Reading r) => r.edit == null
      ? (askSince == null || r.first.isBefore(askSince) || r.stocked ? 1 : 3)
      : r.edit!.hidden ? 2 : 0;
  waiting.sort((a, b) {
    final c = rank(a).compareTo(rank(b));
    if (c != 0) return c;
    if (rank(a) == 1 && a.lines.length != b.lines.length) return b.lines.length.compareTo(a.lines.length);
    return a.first.compareTo(b.first);
  });
  final byVendor = <String, List<_Reading>>{};
  for (final r in waiting) {
    final peers = byVendor[r.faces.first.vendor] ??= [];
    final same = <_Reading>[], maybe = <_Reading>[];
    if (r.edit?.sameAs != r.key) {
      for (final m in peers) {
        final all = [...m.faces, for (final x in m.joined) ...x.faces];
        if (!r.faces.every((f) => fitsGroup(f, all))) continue;
        final slip = m.slips.any(r.slips.contains);
        var best = ItemMatch.no;
        for (final f in m.faces) {
          final x = matchItems(r.faces.first, f, sameSlip: slip);
          if (x.index > best.index) best = x;
        }
        if (best == ItemMatch.yes && m.edit?.sameAs == m.key) best = ItemMatch.ask; // 拆開過的：別的寫法也不自己併過來
        if (best == ItemMatch.yes) same.add(m);
        if (best == ItemMatch.ask) maybe.add(m);
      }
    }
    // 兩項都動過的（改名、搬類別）不自己併；同時像兩項的也不猜
    if (same.length == 1 && !(rank(r) == 0 && rank(same.first) == 0)) {
      same.first.joined.addAll([r, ...r.joined]);
      continue;
    }
    final near = [...same, ...maybe].where((m) => rank(m) < 2).firstOrNull;
    if (near != null) r.like = (key: near.key, name: _shown(near), unit: near.edit?.unit ?? (near.lines.isEmpty ? null : near.last.unit));
    peers.add(r);
    mains[r.key] = r;
  }

  final out = <ItemQuote>[];
  for (final r in mains.values) {
    final all = [r, ...r.joined];
    final list = [for (final x in all) ...x.lines]..sort(older);
    if (list.isEmpty) continue;
    final last = list.last.$2;
    final lastPrice = round2(last.unitPrice!);
    double? prev;
    for (final x in list.reversed.skip(1)) {
      if (round2(x.$2.unitPrice!) != lastPrice) {
        prev = round2(x.$2.unitPrice!);
        break;
      }
    }
    final ed = r.edit;
    final newer = ed?.asOf != null &&
        (last.date.isAfter(ed!.asOf!) ||
            (!last.date.isBefore(ed.asOf!) && ed.asOfAt != null && last.at != null && last.at!.isAfter(ed.asOfAt!)));
    final manual = ed?.unitPrice != null && !newer;
    // 名字、單位挑乾淨的那個寫法（沒讀錯字、沒有包裝和活動記號），再看哪個常出現、哪個比較近。
    // 人按過「同一樣」掛過來的不拿來當名字：他選的是原本那一項
    final own = [for (final x in all) if (x.lines.isNotEmpty && (x == r || x.edit?.sameAs == null)) x];
    final usual = ((own.isEmpty ? [for (final x in all) if (x.lines.isNotEmpty) x] : own)
          ..sort((a, b) {
            var c = nameNoise(a.last.name).compareTo(nameNoise(b.last.name));
            if (c == 0) c = b.lines.length.compareTo(a.lines.length);
            return c != 0 ? c : older(b.lines.last, a.lines.last);
          }))
        .first;
    String? clean(String? unit) => (unit ?? '').trim().isEmpty ? null : plainUnit(unit!);
    final unit = clean(usual.last.unit) ?? all.map((x) => x.lines.isEmpty ? null : clean(x.last.unit)).nonNulls.firstOrNull;
    final edName = ed?.name?.trim() ?? '';
    // 單位和單價一起改的（一箱 720 改成一罐 30）：之後又整箱進，單價換回來，單位也要一起換回來
    final edUnit = newer && ed.unitPrice != null ? null : clean(ed?.unit);
    out.add(ItemQuote(
      key: r.key,
      name: edName.isNotEmpty ? edName : usual.name,
      unit: edUnit ?? unit,
      group: ed?.group ?? groupOf(last.categoryCode)!,
      price: manual ? round2(ed!.unitPrice!) : lastPrice,
      date: last.date,
      at: last.at,
      vendor: last.vendor,
      previous: !manual ? prev : round2(ed!.unitPrice!) == lastPrice || (edUnit ?? unit) != unit ? null : lastPrice, // 單位不同的不能比漲跌
      manual: manual,
      edited: ed != null && !ed.hidden && (ed.name != null || ed.unit != null || manual || ed.group != null),
      hidden: ed != null && ed.hidden,
      rawName: usual.name,
      rawUnit: unit,
      rawPrice: lastPrice,
      edit: ed,
      pending: ed == null && askSince != null && !r.first.isBefore(askSince) && !all.any((x) => x.stocked),
      keys: {for (final x in all) if (x.lines.isNotEmpty || x == r) x.key},
      shownKey: usual.key,
      also: [for (final x in all) if (x != usual && x.lines.isNotEmpty) (key: x.key, name: x.name, unit: clean(x.last.unit))],
      like: r.like,
      seen: {for (final x in all) x.key: x.edit?.seen},
    ));
  }
  for (final ed in edits) {
    if (!ed.manual || ed.name == null || ed.unitPrice == null) continue;
    final day = ed.asOf ?? DateTime(2000);
    final unit = ed.unit?.trim().isEmpty ?? true ? null : ed.unit!.trim();
    out.add(ItemQuote(
      key: ed.key,
      name: ed.name!.trim(),
      unit: unit,
      group: ed.group ?? 'misc',
      price: round2(ed.unitPrice!),
      date: day,
      at: ed.asOfAt,
      rawName: ed.name!.trim(),
      rawUnit: unit,
      rawPrice: round2(ed.unitPrice!),
      custom: true,
      edit: ed,
      seen: {ed.key: ed.seen},
    ));
  }
  // 單價高的在上面（老闆 2026-11-13 18:37）；一樣價錢照品名
  out.sort((a, b) => a.price != b.price ? b.price.compareTo(a.price) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return out;
}

String _shown(_Reading r) => (r.edit?.name?.trim() ?? '').isNotEmpty ? r.edit!.name!.trim() : r.name;

/// 進貨類別代碼 → 報價表的分區（drink 酒類／food 餐食；其他不列）。照進貨頁合併後的類別判斷（0047／0048）
String? Function(String) quoteGroupOf(List<CostCategory> cats) {
  final by = {for (final c in cats) c.code: c};
  return (code) {
    final c = by[by[code]?.displayAs ?? code] ?? by[code];
    return switch (c?.costGroup) {
      'drink' => 'drink',
      'food' || 'coffee' || 'ramen' => 'food',
      _ => null,
    };
  };
}
