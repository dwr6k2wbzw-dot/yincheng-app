/// 營收搬家（ops 0168，公版階段 6）：把過去的每日營收從 Excel／CSV 讀進來，交給資料庫檢查、匯入。
/// 跟訂位搬家（booking_import.dart）同一個做法：這裡只管「看懂檔案」（找出每一欄是什麼、把日期和數字整理好），
/// 對不對（日期過了沒、金額範圍、這家店有沒有分咖啡拉麵…）一律由資料庫的 revenue_import 檢查，App 不重複判斷。
library;

import '../services/reservation_xlsx.dart' show columnLetter;
import 'booking_import.dart' show ImportIssue, normDate;
import 'revenue_lines.dart';
import 'biz_cutoff.dart';
import 'pay_method_map.dart';
import 'pos_report_import.dart' show isPayColumn, ownPayNames;

/// 範本的欄位（順序就是範本的順序）；[multi]＝這家店的營收有分咖啡、拉麵（功能開關 multi_line_revenue）。
/// [lines]：用自己分類的店（ops 0185）照自己使用中的收款方式、營收分類
List<String> revenueImportColumns({required bool multi, RevenueLineSet lines = RevenueLineSet.empty}) => lines.inUse
    ? ['日期', '來客數', for (final l in lines.shown('pay')) l.name, for (final l in lines.shown('sale')) l.name, '備註']
    : [
        '日期',
        '來客數',
        '現金',
        '刷卡',
        'AE',
        '訂金',
        '酒水',
        '餐食',
        '專案',
        if (multi) ...['咖啡', '拉麵'],
        '備註',
      ];

/// 一次最多幾天（資料庫也擋）
const revenueImportMax = 800;

/// 每一欄認得的表頭寫法（不分大小寫、去掉空白）；key 就是送給資料庫的欄位名稱
const _headerAliases = <String, List<String>>{
  'date': ['日期', '營業日', '營業日期', '日', 'date', 'day'],
  'guests': ['來客數', '來客', '客數', '人數', '來客人數', 'guests', 'pax', 'covers'],
  'cash': ['現金', '現金收入', 'cash'],
  'credit_card': ['刷卡', '信用卡', '刷卡收入', 'card', 'creditcard', 'credit'],
  'amex': ['ae', 'amex', '美國運通', '運通'],
  'deposit': ['訂金', '定金', 'deposit'],
  'drinks_revenue': [
    '酒水',
    '酒吧',
    '調酒',
    '飲料',
    '酒水收入',
    'drinks',
    'drink',
    'bar',
    'beverage',
  ],
  'food_revenue': ['餐食', '餐點', '食物', '餐食收入', 'food'],
  'project_amount': ['專案', '活動', 'project'],
  'coffee_revenue': ['咖啡', 'coffee'],
  'ramen_revenue': ['拉麵', 'ramen'],
  'note': ['備註', '說明', 'note', 'notes', 'memo', 'remark'],
};

const _moneyKeys = [
  'cash',
  'credit_card',
  'amex',
  'deposit',
  'drinks_revenue',
  'food_revenue',
  'project_amount',
  'coffee_revenue',
  'ramen_revenue',
];

/// 退款／折讓（ops 0361，只有用自己分類的店）：從營收扣的，另外一欄
const _refundAliases = ['退款／折讓', '退款', '折讓', '退貨', 'refund', 'refunds'];

/// 日期那一格寫這些的是合計列（舊報表最下面常有），不是一天
const _totalWords = {'合計', '總計', '小計', '總和', '加總', 'total', 'sum', 'subtotal'};

String _norm(String s) => s.replaceAll(RegExp(r'\s+'), '').toLowerCase();

// ---- 不用匯入的欄位（測試報告 2026-12-23 C-12：多一欄「合計」就看不懂，酒水、餐食的分類全部不見）----

/// 算得出來的：星期、客單、平均、來源（自己匯出的檔案就有這幾欄）
const _derivedHeads = {
  '星期', '星期幾', '禮拜', '週', '周', '週幾', '周幾', '客單', '客單價', '平均客單', '平均客單價', '人均', '人均消費', '平均', '平均每天', '來源', //
  'weekday', 'dayofweek', 'averagecheck', 'avgcheck', 'average', 'source',
};

/// 合計：幾欄加起來的，拿來核對帶進來的金額有沒有少
const _totalHeads = {
  '合計', '總計', '小計', '總和', '加總', '總額', '總金額', '合計金額', '收款合計', '收款總計', '收款總額', '付款合計', '實收合計', '營收合計', //
  '營收分類合計', '營業額合計', '總收入', '收入合計', '營收扣掉退款', 'total', 'sum', 'subtotal', 'grandtotal',
};

/// 整天的營業額：檔案自己有分營收分類時就是合計；沒有分類時是唯一的營業額，不能略過
const _salesHeads = {
  '營業額', '營收', '總營收', '總營業額', '營業收入', '營業總額', '收入', '銷售額', '總銷售額', '當日營收', '當日營業額', '日營收', '日營業額', //
  '營業淨額', '淨營業額', '淨營收', '淨銷售額', '銷售淨額', '實收', '實收金額', 'revenue', 'sales', 'netsales',
};

final _brackets = RegExp(r'[（(]([^（()）]*)[）)]');

/// 括號裡只寫單位（「現金 (NT\$)」「來客數（人）」「營業額（單位：元）」；\u5e63 是「幣」，畫面沒用到這個字，寫成代碼就不用多帶字型）
final _unitOnly = RegExp(r'^(?:單位|金額|含稅|新?[台臺]\u5e63|nt\$?d?|twd|\$|元|圓|整|人數|人次|人|位|[\s:：,，、.])*$');

/// 表頭比對用：去掉空白、標點和括號裡的單位（「現金 (NT\$)」→「現金」），英文小寫。括號裡寫別的就留著：
/// 「信用卡（手續費）」「現金（退款）」不是收到的錢，留著才會問這欄是什麼（Codex P2）。「服務費（10%）」就是服務費
String _headKey(String s) => s
    .toLowerCase()
    .replaceAllMapped(_brackets, (m) => _unitOnly.hasMatch(m[1]!) ? '' : m[1]!)
    .replaceAll(RegExp(r'[\s_\-.:：/／・、*（）()]+'), '')
    .replaceFirst(RegExp(r'^服務費\d+[%％]$'), '服務費');

/// 再拿掉字尾的「收入」「營收」「金額」：「餐點收入」「餐點營收」跟「餐點」是同一欄
String _stem(String s) {
  final k = _headKey(s);
  return RegExp(r'^(.+?)(?:營業收入|營業額|銷售金額|銷售額|收款金額|收入|營收|金額|收款|銷售|實收)$').firstMatch(k)?[1] ?? k;
}

/// 欄名前加「#」或「略過」＝這一欄不要（例如舊系統的合計欄）
bool _ignoredHeader(String h) => h.startsWith('#') || h.startsWith('＃') || h.startsWith('略過');

/// 用自己分類的店（ops 0185）：values 的 key 是「pay:<id>」「sale:<id>」
bool _isLineKey(String k) => k.startsWith('pay:') || k.startsWith('sale:');

/// 營收分類（賣了什麼）
bool _isSaleKey(String k) => k.startsWith('sale:') || k.endsWith('_revenue') || k == 'project_amount';

bool _isMoneyKey(String k) => _moneyKeys.contains(k) || _isLineKey(k);

/// 檔案裡的一天（line＝在檔案裡是第幾列，給人看的）；values 的 key＝資料庫的欄位名稱（沒有這一欄就沒有 key）
class RevenueImportRow {
  final int line;
  final String date;
  final Map<String, String> values;
  const RevenueImportRow({
    required this.line,
    required this.date,
    this.values = const {},
  });

  String v(String k) => values[k] ?? '';

  /// 收款合計（預覽用；看不懂的格子當 0）
  double get received => [
        for (final k in ['cash', 'credit_card', 'amex', 'deposit']) _num(v(k)),
        for (final e in values.entries)
          if (e.key.startsWith('pay:')) _num(e.value),
      ].fold(0, (a, b) => a + b);

  /// 退款／折讓（從營收扣的；沒有這一欄＝0）
  double get refund => _num(v('refund'));

  /// 營收分類合計
  double get sold => [
        for (final e in values.entries)
          if (_isSaleKey(e.key)) _num(e.value),
      ].fold(0, (a, b) => a + b);

  /// 用自己分類的店：收款方式、營收分類放進 lines {"<id>": "金額"}（資料庫 0185 的 revenue_import）
  Map<String, dynamic> toJson() {
    final lines = {
      for (final e in values.entries)
        if (_isLineKey(e.key)) e.key.substring(e.key.indexOf(':') + 1): e.value,
    };
    return {
      'date': date,
      for (final e in values.entries)
        if (!_isLineKey(e.key)) e.key: e.value,
      if (lines.isNotEmpty) 'lines': lines,
    };
  }
}

double _num(String s) => double.tryParse(s) ?? 0;

/// 讀檔的結果
class RevenueImportTable {
  final List<RevenueImportRow> rows;
  final String? problem;

  /// 合計列（不送資料庫）
  final List<ImportIssue> skipped;

  /// 認得的欄位（資料庫的欄位名稱，含 date）
  final List<String> columns;

  /// 檔案裡的付款方式記在哪個收款方式（ops 0282；只有用自己分類的店才有）。
  /// 有對不到的（lineId 是 null）時 rows 是空的、problem 說要選，畫面請老闆選完再讀一次
  final List<PayMethodUse> payMethods;

  /// 預覽要說的：哪些欄沒帶進來、要留意什麼
  final RevenueImportInfo info;
  const RevenueImportTable(
    this.rows, [
    this.problem,
    this.skipped = const [],
    this.columns = const [],
    this.payMethods = const [],
    this.info = const RevenueImportInfo(),
  ]);

  /// 有付款方式還沒選要記在哪
  bool get needsPayMap => payMethods.any((u) => u.lineId == null);
}

/// 讀檔時要讓人看到的事（測試報告 2026-12-23 C-12：分類、備註沒帶進來，畫面只寫成功，店家不會發現）
class RevenueImportInfo {
  /// 底下有資料、但沒帶進來的欄（照檔案的欄名）
  final List<String> unused;

  /// 看不懂的欄（「值班」這種）：有的話先停下來問，按「這幾欄不用」就略過（[readRevenueTable] 的 skipUnknown）
  final List<String> unknown;

  /// 預覽上面一行一行說的（「餐點收入」記在餐點、同一天有好幾列已經加總…）；要留意的看 [importNoteWarns]
  final List<String> notes;

  /// 檔案自己有分營收分類，而且分類是整天的營業額（不是只有一欄服務費）：照範本讀，不能改走 POS 的讀法
  final bool categories;

  /// 有合計、營業額這種欄
  final bool hasTotal;

  /// 同一天有好幾列（已經加總）的有幾天
  final int mergedDays;
  const RevenueImportInfo(
      {this.unused = const [],
      this.unknown = const [],
      this.notes = const [],
      this.categories = false,
      this.hasTotal = false,
      this.mergedDays = 0});
}

/// 這一行說明是不是要留意的（畫面用提醒的顏色）
bool importNoteWarns(String note) => note.startsWith('報表沒有') || note.startsWith('檔案沒有') || note.startsWith('有 ');

/// 自己對應欄位（#32，三份報告 2026-12-04：舊系統匯出的欄名不一樣就整個看不懂）：
/// [headerRow]＝表頭在第幾列（0 起算），[columns]＝哪一欄是什麼（資料庫的欄位名稱，跟 [revenueImportTargets] 同一套）。
/// 金額可以好幾欄選同一個（LINE Pay、街口都記在行動支付）＝加起來；沒有對應的欄位一律不要（不會說看不懂）。
class RevenueColumnMap {
  final int headerRow;
  final Map<int, String> columns;
  const RevenueColumnMap(this.headerRow, this.columns);
}

/// 自己對應欄位時可以選的（key, 名稱）；順序照範本
List<(String, String)> revenueImportTargets({required bool multi, RevenueLineSet lines = RevenueLineSet.empty}) =>
    lines.inUse
        ? [
            ('date', '日期'),
            ('guests', '來客數'),
            for (final l in lines.shown('pay')) ('pay:${l.id}', l.name),
            for (final l in lines.shown('sale')) ('sale:${l.id}', l.name),
            ('refund', '退款／折讓'),
            ('note', '備註'),
          ]
        : [
            ('date', '日期'),
            ('guests', '來客數'),
            ('cash', '現金'),
            ('credit_card', '刷卡'),
            ('amex', 'AE'),
            ('deposit', '訂金'),
            ('drinks_revenue', '酒水'),
            ('food_revenue', '餐食'),
            ('project_amount', '專案'),
            if (multi) ...[('coffee_revenue', '咖啡'), ('ramen_revenue', '拉麵')],
            ('note', '備註'),
          ];

/// 自己對應欄位時，猜表頭在哪一列：前 20 列裡第一個「有字的格子最多」的列
int guessHeaderRow(List<List<String>> cells) {
  var best = 0, bestN = -1;
  for (var i = 0; i < cells.length && i < 20; i++) {
    final n = cells[i].where((c) => c.trim().isNotEmpty).length;
    if (n > bestN) {
      best = i;
      bestN = n;
    }
  }
  return best;
}

/// 每一欄認得的寫法；用自己分類的店（ops 0185）照自己的收款方式、營收分類的名字
Map<String, List<String>> _aliasesOf(RevenueLineSet lines) {
  if (!lines.inUse) return _headerAliases;
  final all = [...lines.pay, ...lines.sale];
  final names = {for (final l in all) _norm(l.name)};
  return {
    'date': _headerAliases['date']!,
    'guests': _headerAliases['guests']!,
    for (final l in all) '${l.kind}:${l.id}': [l.name],
    // 店裡剛好有一類叫「退款」「折讓」的：那一欄照店裡的分類
    'refund': [for (final a in _refundAliases) if (!names.contains(_norm(a))) a],
    'note': _headerAliases['note']!,
  };
}

/// 表頭這一列每一欄是什麼（第幾欄 → 項目；每個項目最多一欄）：先找一模一樣的，
/// 再找拿掉「收入」「金額」、括號裡的單位之後一樣的（只對得到一個項目才算，[loose] 記是哪幾欄）
Map<int, String> _matchHeads(List<String> row, Map<String, List<String>> aliases, {Set<int>? loose}) {
  final out = <int, String>{};
  final used = <String>{};
  for (var c = 0; c < row.length; c++) {
    final h = _norm(row[c]);
    if (h.isEmpty) continue;
    for (final e in aliases.entries) {
      if (!used.contains(e.key) && e.value.any((a) => _norm(a) == h)) {
        out[c] = e.key;
        used.add(e.key);
        break;
      }
    }
  }
  final stems = <String, Set<String>>{};
  for (final e in aliases.entries) {
    for (final a in e.value) {
      (stems[_stem(a)] ??= {}).add(e.key);
    }
  }
  Set<String>? find(String h) {
    final k = _stem(h);
    return k.isEmpty ? null : stems[k];
  }

  for (var c = 0; c < row.length; c++) {
    if (out.containsKey(c) || _ignoredHeader(row[c].trim())) continue;
    var hit = find(row[c]);
    // 日期、備註後面的括號寫什麼都沒關係（「日期（年/月/日）」）；金額的不行（「信用卡（手續費）」）
    if (hit == null) {
      final plain = find(row[c].replaceAll(_brackets, ''));
      if (plain != null && plain.every(const {'date', 'note'}.contains)) hit = plain;
    }
    if (hit == null || hit.length != 1 || used.contains(hit.first)) continue;
    out[c] = hit.first;
    used.add(hit.first);
    if (!const {'date', 'note'}.contains(hit.first)) loose?.add(c);
  }
  return out;
}

/// 自己對應欄位時先選好的（跟自動讀檔同一套；付款方式照之前選過的、名字猜記在哪個收款方式）
Map<int, String> guessRevenueColumns(List<String> row,
    {RevenueLineSet lines = RevenueLineSet.empty, Map<String, String> payMap = const {}}) {
  final out = _matchHeads(row, _aliasesOf(lines));
  if (!lines.inUse) return out;
  final own = ownPayNames(lines, payMap);
  for (var c = 0; c < row.length; c++) {
    if (out.containsKey(c) || _ignoredHeader(row[c].trim()) || !isPayColumn(row[c], own: own)) continue;
    final id = resolvePayLine(row[c], lines, payMap).$1;
    if (id != null) out[c] = 'pay:$id';
  }
  return out;
}

/// 兩列同一天的金額加起來；有一邊看不懂就留著看不懂的那個（資料庫會說是哪一列、哪一格）
String _addMoney(String a, String b) {
  if (a.isEmpty || b.isEmpty) return a.isEmpty ? b : a;
  final x = double.tryParse(a), y = double.tryParse(b);
  if (x == null || y == null) return x == null ? a : b;
  return _fmt(x + y);
}

/// 兩列同一天的備註接起來（一樣的只留一個；資料庫最多 200 個字）
String _joinNotes(String a, String b) {
  if (a.isEmpty || b.isEmpty || a.split('；').contains(b)) return a.isEmpty ? b : a;
  final s = '$a；$b';
  return s.length <= 200 ? s : '${s.substring(0, 199)}…';
}

String _fmt(double v) => v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(2);

/// 第一個有「日期」和至少一個營收欄位的列當表頭（前面幾列可以是標題、說明）；表頭之後的空白列跳過。
/// cells：每一列每一格的文字（Excel 的日期格已經換成 2026-10-24）。
/// [lines]：用自己分類的店（ops 0185），欄名照自己的收款方式、營收分類（範本的寫法）
/// [mapping]：自己對應的欄位（不看表頭寫什麼）
/// [payMap]：用自己分類的店，老闆選過的付款方式 → 收款方式（ops 0282）；檔案裡「LINE Pay」「街口」這種欄照它記
/// [skipUnknown]：看不懂的欄不用（預覽照樣列出來），不停下來問
RevenueImportTable readRevenueTable(List<List<String>> cells,
    {RevenueLineSet lines = RevenueLineSet.empty,
    RevenueColumnMap? mapping,
    Map<String, String> payMap = const {},
    bool skipUnknown = false}) {
  final aliases = _aliasesOf(lines);
  // 兩個欄位同名（例如收款方式和營收分類、或分類叫「備註」）就分不清楚該填哪一個：不讀，請先改名（Codex P2）
  if (lines.inUse) {
    final seen = <String, String>{};
    for (final e in aliases.entries) {
      for (final a in e.value) {
        final n = _norm(a);
        if (seen.containsKey(n) && seen[n] != e.key) {
          return RevenueImportTable(const [], '欄位「$a」同時對到兩個地方（收款方式、營收分類，或日期、來客數、備註同名）。請先到「收款方式、營收分類」改名，再重新下載範本。');
        }
        seen[n] = e.key;
      }
    }
  }
  int? head;
  final col = <String, List<int>>{}; // 項目 → 第幾欄（自己對應的可以好幾欄，加起來）
  final loose = <int>{};
  if (mapping != null) {
    for (final e in mapping.columns.entries) {
      if (col.containsKey(e.value) && !_isMoneyKey(e.value)) {
        return const RevenueImportTable([], '日期、來客數、退款和備註各只能選一欄，現在有一個選了兩欄');
      }
      (col[e.value] ??= []).add(e.key);
    }
    if (!col.containsKey('date')) return const RevenueImportTable([], '請選哪一欄是日期');
    if (!col.keys.any((k) => k == 'guests' || _isMoneyKey(k))) {
      return const RevenueImportTable([], '請至少選一欄金額（現金、刷卡或營收分類）');
    }
    head = mapping.headerRow;
  }
  for (var i = 0; mapping == null && i < cells.length && i < 20; i++) {
    final near = <int>{};
    final found = _matchHeads(cells[i], aliases, loose: near);
    if (found.values.contains('date') && found.values.any((k) => k == 'guests' || _isMoneyKey(k))) {
      head = i;
      for (final e in found.entries) {
        (col[e.value] ??= []).add(e.key);
      }
      loose.addAll(near);
      break;
    }
  }
  final names = lines.inUse ? revenueImportColumns(multi: false, lines: lines).join('、') : null;
  if (head == null) {
    return RevenueImportTable(
      const [],
      names != null
          ? '找不到「日期」和營收的欄位。可以按「自己對應欄位」選每一欄是什麼，或用 App 下載的範本、把第一列改成：$names'
          : '找不到「日期」和營收的欄位。可以按「自己對應欄位」選每一欄是什麼，或用範本、把第一列改成：日期、來客數、現金、刷卡、訂金、酒水、餐食',
    );
  }
  final header = cells[head], body = cells.skip(head + 1).toList();
  String cell(List<String> r, int c) => c < r.length ? r[c].trim() : '';

  // 底下有資料、表頭卻沒對到的欄位：星期、合計這種算得出來的略過（預覽會列出來）；付款方式照名字、之前選過的記；
  // 其他的不默默丟掉（例如「刷卡手續費」沒對上），先問使用者要不要；欄名前加「#」＝這欄不要
  final mapped = {for (final c in col.values) ...c};
  final width = [header, ...body].fold<int>(0, (w, r) => r.length > w ? r.length : w);
  final hasSale = col.keys.any(_isSaleKey);
  final own = lines.inUse ? ownPayNames(lines, payMap) : const <String>{};
  final unknown = <String>[], unused = <String>[];
  final methodCols = <int>[], totalCols = <int>[];
  for (var c = 0; c < width; c++) {
    if (mapped.contains(c) || !body.any((r) => cell(r, c).isNotEmpty)) continue;
    final h = cell(header, c), k = _headKey(h);
    final where = h.isEmpty ? '第 ${columnLetter(c)} 欄（沒有欄名）' : '「$h」（第 ${columnLetter(c)} 欄）';
    final total = _totalHeads.contains(k) || (hasSale && _salesHeads.contains(k));
    if (total) totalCols.add(c);
    if (mapping != null || _ignoredHeader(h) || _derivedHeads.contains(k) || _derivedHeads.contains(_headKey(h.replaceAll(_brackets, ''))) || total) {
      unused.add(h.isEmpty ? '第 ${columnLetter(c)} 欄' : h.replaceFirst(RegExp(r'^[#＃]\s*'), ''));
    } else if (lines.inUse && isPayColumn(h, own: own) && !mapped.any((x) => _norm(cell(header, x)) == _norm(h))) {
      methodCols.add(c); // 跟已經對到的欄同名（第二個「現金」）不知道是什麼，不加進去
    } else if (skipUnknown) {
      unused.add(h.isEmpty ? '第 ${columnLetter(c)} 欄' : h);
    } else {
      unknown.add(where);
    }
  }

  final rows = <RevenueImportRow>[];
  final methods = <Map<String, double>>[]; // 跟 rows 同一個順序：付款方式 → 金額
  final badMethods = <Map<String, String>>[]; // 付款方式那一格看不懂的字
  final skipped = <ImportIssue>[];
  final at = <String, int>{}; // 日期 → 在 rows 的第幾個
  final merged = <String, List<int>>{}; // 同一天有好幾列：日期 → 檔案裡的列號
  var paySum = 0.0, saleSum = 0.0, totalSum = 0.0;
  final off = <int, int>{}; // 合計欄 → 跟帶進來的對不上的有幾列
  for (var i = 0; i < body.length; i++) {
    final r = body[i], line = head + i + 2;
    if (r.every((v) => v.trim().isEmpty)) continue;
    String one(String k) => cell(r, col[k]!.first);
    final rawDate = one('date');
    if (_totalWords.contains(_norm(rawDate))) {
      skipped.add(ImportIssue(line, '合計列'));
      continue;
    }
    final values = <String, String>{
      for (final k in col.keys)
        if (k == 'guests')
          k: normGuests(one(k))
        else if (k == 'note')
          k: one(k)
        else if (k == 'refund')
          k: normMoney(one(k)).replaceFirst(RegExp('^-'), '') // 有的報表退款寫成負的；只拿開頭的負號，「100-200」留給資料庫擋（Codex P2）
        else if (k != 'date')
          k: [for (final c in col[k]!) normMoney(cell(r, c))].reduce(_addMoney),
    };
    final paid = <String, double>{};
    final bad = <String, String>{};
    for (final c in methodCols) {
      final name = cell(header, c), text = normMoney(cell(r, c));
      final v = text.isEmpty ? 0.0 : double.tryParse(text);
      if (v == null) {
        bad[name] = text;
      } else {
        paid[name] = (paid[name] ?? 0) + v;
      }
    }
    final row = RevenueImportRow(line: line, date: normDate(rawDate), values: values);
    final pay = row.received + paid.values.fold(0.0, (a, b) => a + b);
    paySum += pay;
    saleSum += row.sold;
    for (final c in totalCols) {
      final t = double.tryParse(normMoney(cell(r, c)));
      if (t == null) continue;
      if (c == totalCols.first) totalSum += t;
      if (![pay, row.sold, pay - row.refund, row.sold - row.refund].any((x) => (x - t).abs() < 1)) off[c] = (off[c] ?? 0) + 1;
    }
    // 同一天有好幾列（午餐、晚餐分開記）：加起來變一天。原本第二列會被資料庫當成重複略過
    final had = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(row.date) ? at[row.date] : null;
    if (had == null) {
      at[row.date] = rows.length;
      rows.add(row);
      methods.add(paid);
      badMethods.add(bad);
      continue;
    }
    (merged[row.date] ??= [rows[had].line]).add(line);
    final before = rows[had];
    rows[had] = RevenueImportRow(line: before.line, date: row.date, values: {
      for (final k in before.values.keys)
        k: k == 'note' ? _joinNotes(before.v(k), row.v(k)) : _addMoney(before.v(k), row.v(k)),
    });
    for (final e in paid.entries) {
      methods[had][e.key] = (methods[had][e.key] ?? 0) + e.value;
    }
    badMethods[had].addAll(bad);
  }

  // 自己匯出的檔案一定照範本讀；其他的看分類是不是整天的營業額（只有一欄「服務費」的 POS 日報表不算有分類）
  final heads = {for (final h in header) _headKey(h)};
  final ownExport = const {'收款合計', '來源', '星期'}.every(heads.contains);
  final base = totalSum > 0 ? totalSum : paySum;
  final worst = off.isEmpty ? null : off.entries.reduce((a, b) => b.value > a.value ? b : a);
  String day(String d) => d.length == 10 ? '${int.parse(d.substring(5, 7))}/${int.parse(d.substring(8))}' : d;
  final info = RevenueImportInfo(
    unused: unused,
    unknown: unknown,
    categories: hasSale && (ownExport || base <= 0 || saleSum * 2 >= base),
    hasTotal: totalCols.isNotEmpty,
    mergedDays: merged.length,
    notes: [
      if (loose.isNotEmpty)
        [for (final c in loose) '「${cell(header, c)}」記在${_targetName(col.entries.firstWhere((e) => e.value.contains(c)).key, lines)}'].join('、'),
      if (merged.isNotEmpty)
        '有 ${merged.length} 天在檔案裡分成好幾列，已經加總（${merged.entries.take(3).map((e) => '${day(e.key)} 是第 ${e.value.join('、')} 列').join('；')}'
            '${merged.length > 3 ? '…' : ''}）。不是分時段記的話，請檢查日期有沒有打錯',
      if (worst != null)
        '有 ${worst.value} 天檔案的「${cell(header, worst.key)}」跟帶進來的金額不一樣，可能有一欄沒帶到或填錯',
      if (!hasSale && paySum > 0) '檔案沒有營收分類：成本率會算不出來，匯入後可以到營收頁補',
      if (!col.containsKey('guests')) '檔案沒有來客數：匯入後到營收頁補，客單價才算得出來',
    ],
  );

  if (unknown.isNotEmpty) {
    return RevenueImportTable(
      const [],
      '${unknown.join('、')}。'
      '用不到就按「這幾欄不用」，其他的照樣帶進來；要用的按「自己對應欄位」選它是什麼。',
      const [],
      const [],
      const [],
      info,
    );
  }
  if (rows.isEmpty && skipped.isEmpty) {
    return const RevenueImportTable([], '表頭下面沒有任何一天的營收');
  }

  // 付款方式對到收款方式（ops 0282）；有對不到的先請老闆選
  final m = methodCols.isEmpty
      ? null
      : mapPayMethods({for (var i = 0; i < rows.length; i++) '$i': methods[i]}, lines, payMap,
          unreadable: {for (final b in badMethods) ...b.keys});
  if (m != null && unmatchedPay(m.uses).isNotEmpty) {
    return RevenueImportTable(const [], unmatchedPayText(m.uses), skipped, const [], m.uses, info);
  }
  if (m != null) {
    for (var i = 0; i < rows.length; i++) {
      final v = {...rows[i].values};
      for (final e in m.byDay['$i']!.entries) {
        v['pay:${e.key}'] = _addMoney(v['pay:${e.key}'] ?? '', _fmt(e.value));
      }
      for (final e in badMethods[i].entries) {
        final id = resolvePayLine(e.key, lines, payMap).$1;
        if (id != null) v['pay:$id'] = e.value;
      }
      rows[i] = RevenueImportRow(line: rows[i].line, date: rows[i].date, values: v);
    }
  }
  return RevenueImportTable(rows, null, skipped, [for (final k in col.keys) k], m?.uses ?? const [], info);
}

/// 項目給人看的名字（「sale:<id>」→ 餐點）
String _targetName(String key, RevenueLineSet lines) => _isLineKey(key)
    ? lines.byId(key.substring(key.indexOf(':') + 1))?.name ?? ''
    : [...revenueImportTargets(multi: true, lines: lines), ('refund', '退款／折讓')].firstWhere((t) => t.$1 == key, orElse: () => (key, key)).$2;

// ---------- iCHEF「小結／關帳」報表（#32，三份報告 2026-12-04：已經用 POS 的店每天要重打一次營收） ----------
// iCHEF 後台 → 小結／關帳 → 選日期區間 → 下載報表。第一列是表頭：
//   類型（小結／關帳）、操作完成時間（2026/11/10 23:58:01）、營業淨額、…、
//   「現金(現金支付模組)期間系統營收」「信用卡(信用卡支付模組)期間系統營收」…（每種付款方式一欄）
// 同 ops sync/ichef_payload.py：只算「關帳」列；營業日照這家店的換日時間切（預設早上 6 點：凌晨 1 點關帳算前一天；ops 0273）；
// 固定欄位的店（隱城、小城外）：信用卡＝刷卡、AE／美國運通＝AE、其他付款方式一律算現金（同日報表的算法）。
// 用自己分類的店（ops 0282）：每種付款方式照名字對到店自己的收款方式（pay_method_map.dart），對不到的請老闆選一次。
// 報表沒有來客數，也沒有分酒水、餐食：營業淨額整筆記在使用者選的那一類，來客數匯入後再補。

/// 表頭在第幾列（前 5 列裡有「操作完成時間」和「營業淨額」）；不是 iCHEF 關帳報表回傳 null
int? ichefCloseHeader(List<List<String>> cells) {
  for (var i = 0; i < cells.length && i < 5; i++) {
    final h = [for (final c in cells[i]) _norm(c)];
    if (h.contains('操作完成時間') && h.contains('營業淨額')) return i;
  }
  return null;
}

bool isIchefCloseReport(List<List<String>> cells) => ichefCloseHeader(cells) != null;

/// 「2026/11/10 23:58:01」「2026-11-10 23:58」「2026-11-10」、Excel 的日期時間序號 → 時間（看不懂回 null）
DateTime? _closeTime(String s) {
  final v = _ascii(s.trim());
  // 整格都要是日期（時間）；11/31、25 點這種不存在的不收（DateTime 會自己進位成別天，Codex P2）
  final m = RegExp(r'^(\d{4})[/\-.](\d{1,2})[/\-.](\d{1,2})(?:[\sT]+(\d{1,2}):(\d{2})(?::(\d{2}))?)?$').firstMatch(v);
  if (m != null) {
    final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
    final hh = int.parse(m[4] ?? '12'), mi = int.parse(m[5] ?? '0'), ss = int.parse(m[6] ?? '0');
    if (hh > 23 || mi > 59 || ss > 59) return null;
    final t = DateTime(y, mo, d, hh, mi, ss);
    if (t.year != y || t.month != mo || t.day != d) return null;
    return t;
  }
  final serial = RegExp(r'^\d{5}(?:\.\d+)?$').hasMatch(v) ? double.parse(v) : null;
  if (serial != null && serial >= 36526 && serial < 73051) {
    // 算到秒（算到分鐘會把 05:59:30 以後進位成 06:00，跑到下一個營業日；Codex P2）；用 UTC 算、不受時區日光節約影響
    final u = DateTime.utc(1899, 12, 30).add(Duration(seconds: (serial * 86400).round()));
    return DateTime(u.year, u.month, u.day, u.hour, u.minute, u.second);
  }
  return null;
}

/// iCHEF 的付款方式欄名「信用卡(信用卡支付模組)期間系統營收」→ 「信用卡」
String _ichefPayName(String header) {
  final h = header.trim();
  final m = RegExp(r'^(.+?)\((.+?)支付模組\)').firstMatch(h);
  return (m?[1] ?? h.replaceAll('期間系統營收', '')).trim();
}

/// 付款方式算哪一種：card 刷卡、amex、其他（現金）
String _ichefPayKind(String name) {
  if (RegExp(r'(AE|AMEX|美國運通|American\s*Express)', caseSensitive: false).hasMatch(name)) return 'amex';
  if (name.contains('信用卡') || name.contains('刷卡')) return 'card';
  return 'cash';
}

/// 讀 iCHEF 關帳報表：一個營業日一列。
/// [saleKey]：營業淨額記在哪一欄（固定欄位的店：drinks_revenue／food_revenue…；用自己分類的店：sale:<id>）。
/// 用自己分類的店：每種付款方式照 [payMap]（老闆選過的，payMethodKey → 收款方式 id）、同名、類別對到收款方式
/// （ops 0282）；對不到的列在 payMethods，rows 先不給。
RevenueImportTable readIchefCloseReport(List<List<String>> cells,
    {RevenueLineSet lines = RevenueLineSet.empty,
    required String saleKey,
    int? cutoffMinutes,
    Map<String, String> payMap = const {}}) {
  final head = ichefCloseHeader(cells);
  if (head == null) return const RevenueImportTable([], '不是 iCHEF 的關帳報表');
  final h = cells[head];
  int? find(bool Function(String) f) {
    for (var c = 0; c < h.length; c++) {
      if (f(_norm(h[c]))) return c;
    }
    return null;
  }

  final timeCol = find((x) => x == '操作完成時間')!;
  final netCol = find((x) => x == '營業淨額')!;
  final typeCol = find((x) => x == '類型' || x == '種類' || x == '小結/關帳' || x == '小結／關帳') ?? 0;
  final pays = <(int, String)>[
    for (var c = 0; c < h.length; c++)
      if (h[c].trim().endsWith('期間系統營收')) (c, _ichefPayKind(_ichefPayName(h[c]))),
  ];
  // 用自己分類的店：每天每種付款方式的金額（日期 → 付款方式 → 金額）
  final methods = <String, Map<String, double>>{};
  String at(List<String> r, int c) => c < r.length ? r[c].trim() : '';
  // 空白＝0；有字卻不是數字＝看不懂（回 null），那一天整天先不匯入，不當成 0（Codex P2）
  double? money(String s) => s.trim().isEmpty ? 0 : double.tryParse(normMoney(s));

  if (lines.inUse && lines.pay.every((l) => !l.active)) {
    return const RevenueImportTable([], '這家店還沒有使用中的收款方式，請先到「收款方式、營收分類」新增，才能讀 iCHEF 的報表');
  }

  final days = <String, ({int line, double cash, double card, double amex, double net, int closes})>{};
  final skipped = <ImportIssue>[];
  final badDays = <String>{};
  for (var i = head + 1; i < cells.length; i++) {
    final r = cells[i];
    if (r.every((v) => v.trim().isEmpty)) continue;
    final type = at(r, typeCol);
    if (type != '關帳') continue; // 「小結」是中途結算，不算
    final t = _closeTime(at(r, timeCol));
    if (t == null) {
      skipped.add(ImportIssue(i + 1, '操作完成時間看不懂：${at(r, timeCol)}'));
      continue;
    }
    final biz = (t.hour * 60 + t.minute) < (cutoffMinutes ?? bizCutoffMinutes) ? DateTime(t.year, t.month, t.day - 1) : DateTime(t.year, t.month, t.day);
    final date = '${biz.year}-${biz.month.toString().padLeft(2, '0')}-${biz.day.toString().padLeft(2, '0')}';
    final net = money(at(r, netCol));
    String? bad = net == null ? '營業淨額「${at(r, netCol)}」' : null;
    var cash = 0.0, card = 0.0, amex = 0.0;
    final rowMethods = <String, double>{};
    for (final (c, kind) in pays) {
      final v = money(at(r, c));
      if (v == null) {
        bad ??= '${_ichefPayName(h[c])}「${at(r, c)}」';
        continue;
      }
      final name = _ichefPayName(h[c]);
      rowMethods[name] = (rowMethods[name] ?? 0) + v;
      if (kind == 'card') {
        card += v;
      } else if (kind == 'amex') {
        amex += v;
      } else {
        cash += v;
      }
    }
    if (bad != null) {
      skipped.add(ImportIssue(i + 1, '$bad 不是金額，$date 這天先不匯入'));
      badDays.add(date);
      continue;
    }
    final dm = methods.putIfAbsent(date, () => <String, double>{});
    for (final e in rowMethods.entries) {
      dm[e.key] = (dm[e.key] ?? 0) + e.value;
    }
    final prev = days[date];
    days[date] = (
      line: prev?.line ?? i + 1,
      cash: (prev?.cash ?? 0) + cash,
      card: (prev?.card ?? 0) + card,
      amex: (prev?.amex ?? 0) + amex,
      net: (prev?.net ?? 0) + net!,
      closes: (prev?.closes ?? 0) + 1,
    );
  }
  // 同一天有一筆看不懂，整天都不匯入（只加總看得懂的會少算）
  days.removeWhere((k, _) => badDays.contains(k));
  methods.removeWhere((k, _) => !days.containsKey(k));
  if (days.isEmpty) {
    return RevenueImportTable(const [], skipped.isEmpty ? '報表裡沒有「關帳」的紀錄（只有小結，或日期區間沒有營業）' : skipped.first.text, skipped);
  }
  // 用自己分類的店：付款方式對到收款方式；有對不到的先請老闆選
  final mapped = lines.inUse ? mapPayMethods(methods, lines, payMap) : null;
  if (mapped != null && unmatchedPay(mapped.uses).isNotEmpty) {
    return RevenueImportTable(const [], unmatchedPayText(mapped.uses), skipped, const [], mapped.uses);
  }
  String fmt(double v) => v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(2);
  final keys = days.keys.toList()..sort();
  final rows = <RevenueImportRow>[
    for (final k in keys)
      RevenueImportRow(
        line: days[k]!.line,
        date: k,
        values: lines.inUse
            ? {
                for (final e in mapped!.byDay[k]!.entries) 'pay:${e.key}': fmt(e.value),
                saleKey: fmt(days[k]!.net),
                if (days[k]!.closes > 1) 'note': 'iCHEF 這天關帳 ${days[k]!.closes} 次，已加總',
              }
            : {
                'cash': fmt(days[k]!.cash),
                'credit_card': fmt(days[k]!.card),
                'amex': fmt(days[k]!.amex),
                saleKey: fmt(days[k]!.net),
                if (days[k]!.closes > 1) 'note': 'iCHEF 這天關帳 ${days[k]!.closes} 次，已加總',
              },
      ),
  ];
  return RevenueImportTable(rows, null, skipped, [
    'date',
    // 用自己分類的店：每天用到的收款方式可能不一樣，全部列出來
    ...(lines.inUse ? {for (final r in rows) ...r.values.keys} : rows.first.values.keys),
  ], mapped?.uses ?? const []);
}

/// 全形數字換成半形
String _ascii(String s) => s.replaceAllMapped(RegExp('[０-９．，]'), (m) {
      final c = m[0]!;
      if (c == '．') return '.';
      if (c == '，') return ',';
      return String.fromCharCode(c.codeUnitAt(0) - 0xFF10 + 0x30);
    });

/// 「NT$ 12,345」「$12,345.0」「12,345 元」「－」→ 12345（「-」「－」「—」單獨一格＝0 元，報表常這樣寫）；其他照原樣交給資料庫（會說看不懂）
String normMoney(String s) {
  var v = _ascii(s.trim());
  if (RegExp(r'^[-－—–]$').hasMatch(v)) return '';
  v = v.replaceAll(
    RegExp(r'(?:NT\$|NTD|TWD|\$|元|圓|,|\s)', caseSensitive: false),
    '',
  );
  // 會計格式的負數「(1234)」＝-1234（Eats365 可以設定負數用括號顯示）；全形、數學減號換成半形
  final neg = RegExp(r'^[(（](.+)[)）]$').firstMatch(v);
  if (neg != null) v = '-${neg[1]}';
  v = v.replaceFirst(RegExp(r'^[－−]'), '-');
  final m = RegExp(r'^(-?\d+)\.0+$').firstMatch(v);
  return m == null ? v : m[1]!;
}

/// 「12」「12 位」「12人」「12.0」→ 12；其他照原樣
String normGuests(String s) {
  final v = _ascii(s.trim()).replaceAll(',', '');
  if (RegExp(r'^[-－—–]$').hasMatch(v)) return '';
  final m = RegExp(r'^(\d+)(?:\.0+)?\s*(位|人|組)?$').firstMatch(v);
  return m == null ? v : m[1]!;
}

/// 資料庫 revenue_import 回的結果（預覽或真的匯入）
class RevenueImportResult {
  final String? batchId;
  final int inserted;
  final int ready; // 預覽：可以匯入幾天
  final List<ImportIssue> errors;
  final List<ImportIssue> skipped;
  final List<ImportIssue> warnings;
  final DateTime? dateFrom, dateTo;
  final bool repeat;

  /// ops 0193：同一天已經有營收的有幾天（沒選取代時略過的）；選了取代時預覽會取代幾天、真的取代了幾天
  final int existing, replace, replaced;

  /// ops 0285：略過的日子裡，之前用檔案匯入過的有幾天（可以選「取代這幾天」）
  final int imported;

  /// ops 0308：預覽時每一天的樣子（日期 → 要取代的那筆的修改時間，沒有＝null）；
  /// 正式匯入帶回去，預覽之後有人登記或改過的那天就不蓋（GPT CR-AC-07）。資料庫還沒 0308＝null
  final Map<String, dynamic>? expect;
  const RevenueImportResult({
    this.batchId,
    this.inserted = 0,
    this.ready = 0,
    this.errors = const [],
    this.skipped = const [],
    this.warnings = const [],
    this.dateFrom,
    this.dateTo,
    this.repeat = false,
    this.existing = 0,
    this.replace = 0,
    this.replaced = 0,
    this.imported = 0,
    this.expect,
  });

  /// 加上 App 讀檔時就略過的列（合計列），照列號排好
  RevenueImportResult withLocal(List<ImportIssue> localSkipped) => RevenueImportResult(
        batchId: batchId,
        inserted: inserted,
        ready: ready,
        errors: errors,
        skipped: [...localSkipped, ...skipped]..sort((a, b) => a.line.compareTo(b.line)),
        warnings: warnings,
        dateFrom: dateFrom,
        dateTo: dateTo,
        repeat: repeat,
        existing: existing,
        replace: replace,
        replaced: replaced,
        imported: imported,
        expect: expect,
      );

  /// rows：送出去的那些列（資料庫回的 row 是第幾個，從 1 開始；換成檔案裡的列號；0＝整個檔案）
  factory RevenueImportResult.fromJson(
    Map<String, dynamic> j,
    List<RevenueImportRow> rows,
  ) {
    int line(dynamic r) {
      final n = (r as num?)?.toInt() ?? 0;
      if (n <= 0) return 0;
      return n <= rows.length ? rows[n - 1].line : n;
    }

    List<ImportIssue> list(String k, String field) => [
          for (final e in (j[k] is List ? j[k] as List : const []))
            ImportIssue(line((e as Map)['row']), '${e[field] ?? ''}'),
        ];
    DateTime? day(dynamic v) => v == null ? null : DateTime.tryParse('$v');
    return RevenueImportResult(
      batchId: j['batch'] as String?,
      inserted: (j['inserted'] as num?)?.toInt() ?? 0,
      ready: (j['ready'] as num?)?.toInt() ?? 0,
      errors: list('errors', 'message'),
      skipped: list('skipped', 'reason'),
      warnings: list('warnings', 'message'),
      dateFrom: day(j['date_from']),
      dateTo: day(j['date_to']),
      repeat: j['repeat'] == true,
      existing: [for (final e in (j['skipped'] is List ? j['skipped'] as List : const [])) if ((e as Map)['exists'] == true) e].length,
      replace: (j['replace'] as num?)?.toInt() ?? 0,
      replaced: (j['replaced'] as num?)?.toInt() ?? 0,
      imported: [for (final e in (j['skipped'] is List ? j['skipped'] as List : const [])) if ((e as Map)['imported'] == true) e].length,
      expect: j['expect'] is Map ? Map<String, dynamic>.from(j['expect'] as Map) : null,
    );
  }
}

/// 匯入過的一批營收
class RevenueImportBatch {
  final String id;
  final DateTime createdAt;
  final String? fileName;
  final int total, inserted, skipped;
  final DateTime dateFrom, dateTo;
  final DateTime? undoneAt;

  /// 復原時刪掉幾天、留下幾天（匯入後改過的、鎖帳月份的）
  final int? undoneCount, undoneKept;
  const RevenueImportBatch({
    required this.id,
    required this.createdAt,
    this.fileName,
    required this.total,
    required this.inserted,
    required this.skipped,
    required this.dateFrom,
    required this.dateTo,
    this.undoneAt,
    this.undoneCount,
    this.undoneKept,
  });

  factory RevenueImportBatch.fromRow(Map<String, dynamic> r) => RevenueImportBatch(
        id: r['id'] as String,
        createdAt: DateTime.parse(r['created_at'] as String),
        fileName: r['file_name'] as String?,
        total: (r['total_rows'] as num).toInt(),
        inserted: (r['inserted'] as num).toInt(),
        skipped: (r['skipped'] as num).toInt(),
        dateFrom: DateTime.parse(r['date_from'] as String),
        dateTo: DateTime.parse(r['date_to'] as String),
        undoneAt: r['undone_at'] == null ? null : DateTime.parse(r['undone_at'] as String),
        undoneCount: (r['undone_count'] as num?)?.toInt(),
        undoneKept: (r['undone_kept'] as num?)?.toInt(),
      );
}
