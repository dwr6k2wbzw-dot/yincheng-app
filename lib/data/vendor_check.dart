import 'package:yincheng_ops/zg_now.dart';
// 月結對帳的單據比對與結案檢查。只處理同一店、廠商、帳期的快照，
// 不修改進貨、核銷、庫存或待匯款。所有金額皆為有正負號的整數分。
const _safeInt = 9007199254740991; // Flutter web 可精確表示的最大整數。

/// 待匯款以整元列款。這裡只接受正整元，避免自行捨入或把折讓轉成正數。
bool validQuickCents(int? value) =>
    value != null && value > 0 && value <= 999999999900 && value % 100 == 0;

int _quickAmount(Object? raw) {
  if (raw is int && validQuickCents(raw)) return raw;
  throw const FormatException('應付金額請填正整數，最多 9,999,999,999 元');
}

String _narrow(String s) => String.fromCharCodes(s.runes.map((r) =>
    r >= 0xff01 && r <= 0xff5e ? r - 0xfee0 : r == 0x3000 ? 32 : r));

final _money = RegExp(
    r'^([+-]?)\s*(?:NT\$|TWD|NTD|\$)?\s*([+-]?)\s*(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d{1,2}))?$',
    caseSensitive: false);

/// 直接從十進位字串讀到分，不經浮點數計算。負數及括號表示退貨。
int? parseVendorCents(String raw) {
  var s = _narrow(raw).trim().replaceAll('−', '-');
  if (s.endsWith('元')) s = s.substring(0, s.length - 1).trim();
  final parens = s.startsWith('(') && s.endsWith(')');
  if (parens) s = s.substring(1, s.length - 1).trim();
  final m = _money.firstMatch(s);
  if (m == null) return null;
  final sign = m[1]! + m[2]!;
  if (sign.length > 1 || (parens && sign.isNotEmpty)) return null;
  final digits = m[3]!.replaceAll(',', '') + (m[4] ?? '').padRight(2, '0');
  final cents = int.tryParse(digits);
  if (cents == null || cents < 0 || cents > _safeInt) return null;
  return parens || sign == '-' ? -cents : cents;
}

const _unknownNumbers = {'-', 'N/A', 'NA', '無', '無單號', '未填', '不詳'};
final _spaces = RegExp(r'^ +| +$');
final _asciiLowercase = RegExp(r'[a-z]');

/// 保留原文另供顯示。比較時不刪開頭的零、不合併不同標點的單號。
String normalizeVendorNumber(String? raw) {
  // 同資料庫的 btrim 與 ASCII translate。避免 Unicode 大寫或全形轉換造成誤配。
  final s = (raw ?? '').replaceAll(_spaces, '').replaceAllMapped(_asciiLowercase, (m) => m[0]!.toUpperCase());
  return s.startsWith('待補') || _unknownNumbers.contains(s) ? '' : s;
}

String _dateKey(DateTime date) => '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

DateTime _date(Object? raw) {
  final date = raw is String ? DateTime.tryParse(raw) : null;
  if (date == null || _dateKey(date) != raw) {
    throw const FormatException('對帳日期格式不正確，請重新讀取');
  }
  return date;
}

int _integer(Object? raw) {
  if (raw is int && raw >= -_safeInt && raw <= _safeInt) return raw;
  throw const FormatException('對帳數字不正確，請重新讀取');
}

/// 帳單原始列號用於回查檔案。相同單號甚至完全相同的列都不能自行去重。
class VendorCheckLine {
  final int row;
  final int? page;
  final DateTime date;
  final String number;
  final int cents;
  const VendorCheckLine({required this.row, this.page, required this.date, required this.number, required this.cents});

  String get sourceLabel => page == null ? '第 $row 列' : '第 $page 頁・明細第 ${row - 1} 筆';

  String get normalized => normalizeVendorNumber(number);

  factory VendorCheckLine.fromJson(Map json) => VendorCheckLine(
    row: _integer(json['row']),
    page: json['page'] == null ? null : _integer(json['page']),
    date: _date(json['date']),
    number: (json['number'] as String?) ?? '',
    cents: _integer(json['cents']),
  );

  Map<String, dynamic> toJson() => {
    'row': row,
    if (page != null) 'page': page,
    'date': _dateKey(date),
    'number': number,
    'cents': cents,
  };
}

int _add(int left, int right) {
  if ((right > 0 && left > _safeInt - right) || (right < 0 && left < -_safeInt - right)) {
    throw const FormatException('金額合計過大，請檢查明細');
  }
  return left + right;
}

bool _sameMonth(DateTime date, DateTime? month) =>
    month == null || (date.year == month.year && date.month == month.month);

/// 一家廠商這個月的帳從哪天到哪天：平常是整個月；設了「每月結到幾號」的是上個月結帳日的隔天～這個月結帳日（ops 0370）。
/// [from]、[to]：資料庫說這一期從哪一天到哪一天（空的＝1 號、月底）
({DateTime from, DateTime to}) billPeriod(DateTime month, DateTime? from, [DateTime? to]) => (
      from: from ?? DateTime(month.year, month.month),
      to: to ?? DateTime(month.year, month.month + 1, 0),
    );

/// 這個日期的單子能不能放進這一期（結帳日之後、還在同一個月的照樣收，跟資料庫一樣）
bool inBillPeriod(DateTime date, DateTime month, DateTime? from) =>
    !date.isBefore(billPeriod(month, from).from) && date.isBefore(DateTime(month.year, month.month + 1));

String _required(Object? value) {
  if (value is String && value.trim().isNotEmpty) return value;
  throw const FormatException('對帳資料不完整，請重新讀取');
}

class VendorCheckStatement {
  final String filename;
  final String fingerprint;
  final String? source;
  final int? pages;
  final List<String>? pageKinds;
  final int? total, count;
  final List<VendorCheckLine> lines;
  VendorCheckStatement({required this.filename, required this.fingerprint, required List<VendorCheckLine> lines,
      this.source, this.pages, this.pageKinds, this.total, this.count})
      : lines = List.unmodifiable(lines) {
    final rows = <int>{};
    if (lines.isEmpty || lines.length > 5000 ||
        lines.any((l) => l.row < 2 || l.row > 1048576 || !rows.add(l.row))) {
      throw const FormatException('帳單缺少明細或原始列號重複，請確認檔案');
    }
  }

  factory VendorCheckStatement.fromJson(Map json) => VendorCheckStatement(
    filename: _required(json['filename']),
    fingerprint: _required(json['fingerprint']),
    source: json['source'] as String?,
    pages: json['pages'] as int?,
    pageKinds: json['page_kinds'] == null ? null : List<String>.unmodifiable(json['page_kinds'] as List),
    total: json['total'] as int?,
    count: json['count'] as int?,
    lines: [for (final line in json['lines'] as List) VendorCheckLine.fromJson(line as Map)],
  );

  Map<String, dynamic> toJson() => {
    'filename': filename,
    'fingerprint': fingerprint,
    if (source != null) ...{
      'source': source, 'pages': pages, 'total': total, 'count': count, 'reviewed': true,
      if (pageKinds != null) 'page_kinds': pageKinds,
    },
    'lines': [for (final line in lines) line.toJson()],
  };
}

/// 排序或插列不算變動。先逐一抵銷內容完全相同的列（含重複次數），再用
/// 兩版都唯一的非空單號認定更正。無法追溯的舊列及新列分開列為消失與新增。
({int added, int removed, int changed, int unchanged}) vendorCheckDiff(
    List<VendorCheckLine> before, List<VendorCheckLine> after) {
  (String, String, int) key(VendorCheckLine l) => (l.normalized, _dateKey(l.date), l.cents);
  final counts = <(String, String, int), int>{};
  final old = <String, int>{};
  final next = <String, int>{};
  final remaining = <String>{};
  var unchanged = 0;
  for (final line in before) {
    final k = key(line);
    counts[k] = (counts[k] ?? 0) + 1;
    old[k.$1] = (old[k.$1] ?? 0) + 1;
  }
  for (final line in after) {
    final k = key(line);
    next[k.$1] = (next[k.$1] ?? 0) + 1;
    if ((counts[k] ?? 0) > 0) {
      counts[k] = counts[k]! - 1;
      unchanged++;
    } else if (k.$1.isNotEmpty) {
      remaining.add(k.$1);
    }
  }
  final changed = remaining.where((id) => old[id] == 1 && next[id] == 1).length;
  return (
    added: after.length - unchanged - changed,
    removed: before.length - unchanged - changed,
    changed: changed,
    unchanged: unchanged,
  );
}

class VendorCheckRow {
  final String id;
  final DateTime day;
  final String? slip;
  final int cents;
  final String stamp;
  final String? photo;
  final String source;
  final String category;
  final String vendor;
  final String? memo;
  const VendorCheckRow({
    required this.id, required this.day, this.slip, required this.cents, required this.stamp,
    this.photo, this.source = 'app', this.category = '', this.vendor = '', this.memo,
  });

  String get normalized => normalizeVendorNumber(slip);

  factory VendorCheckRow.fromJson(Map json) => VendorCheckRow(
    id: _required(json['id']),
    day: _date(json['day']),
    slip: json['slip'] as String?,
    cents: _integer(json['cents']),
    stamp: _required(json['stamp']),
    photo: json['photo'] as String?,
    source: json['source'] as String? ?? '',
    category: json['category'] as String? ?? '',
    vendor: json['vendor'] as String? ?? '',
    memo: json['memo'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'id': id, 'day': _dateKey(day), 'slip': slip, 'cents': cents, 'stamp': stamp,
    'photo': photo, 'source': source, 'category': category, 'vendor': vendor, 'memo': memo,
  };
}

class VendorCheckExtra {
  final String id;
  final DateTime date;
  final String number;
  final int cents;
  final String note;
  final bool waiting;
  const VendorCheckExtra({
    required this.id, required this.date, required this.number, required this.cents,
    this.note = '', this.waiting = false,
  });
  factory VendorCheckExtra.fromJson(Map json) => VendorCheckExtra(
    id: _required(json['id']),
    date: _date(json['date']),
    number: json['number'] as String? ?? '',
    cents: _integer(json['cents']),
    note: json['note'] as String? ?? '',
    waiting: json['waiting'] as bool? ?? false,
  );
  Map<String, dynamic> toJson() => {
    'id': id, 'date': _dateKey(date), 'number': number, 'cents': cents, 'note': note, 'waiting': waiting,
  };
}

class VendorCheckMark {
  final String status;
  final String stamp;
  final String note;
  const VendorCheckMark({required this.status, required this.stamp, this.note = ''});
  factory VendorCheckMark.fromJson(Map json) => VendorCheckMark(
    status: _required(json['status']), stamp: _required(json['stamp']), note: json['note'] as String? ?? '',
  );
  Map<String, dynamic> toJson() => {'status': status, 'stamp': stamp, 'note': note};
}

class VendorCheckLink {
  final int row;
  final String stamp;
  final String note;
  const VendorCheckLink({required this.row, required this.stamp, required this.note});
  factory VendorCheckLink.fromJson(Map json) => VendorCheckLink(
    row: _integer(json['row']), stamp: _required(json['stamp']), note: _required(json['note']),
  );
  Map<String, dynamic> toJson() => {'row': row, 'stamp': stamp, 'note': note};
}

/// 由伺服器一次取得一個範圍的有效進貨，沿用歸屬月及廠商別名規則。
/// 版本字串完整保留，不經 DateTime 或金額換算。帳期由呼叫端帶入。
class VendorCheck {
  final String vendor;
  final DateTime? month;

  /// 設了「每月結到幾號」的廠商：這一期從哪一天到哪一天的單子（ops 0370）；空的＝照月份
  final DateTime? from, to;
  final int revision;
  final String snapshot;
  final bool done;
  final String? completedName;
  final DateTime? completedAt;
  final bool locked;

  /// 勾過「已核對」之後進貨金額變了，要重新核對；[fromCents] 是打勾當下的進貨合計（ops 0342）
  final bool changed;
  final int? fromCents;

  /// 已經標記匯款（只有老闆讀得到；店長一律 false，由資料庫擋）
  final bool paid;

  /// 老闆照請款付的金額，與只是填著看差額的請款金額分開存；只有 done 為真時才用於待匯款。
  final int? quickCents;
  final int? quickDraftCents;
  final List<VendorCheckRow> rows;
  final VendorCheckStatement? statement;
  final Map<String, VendorCheckMark> marks;
  final Map<String, VendorCheckLink> links;
  final Set<int> waits;
  final List<VendorCheckExtra> extras;
  final int? total;
  final int? count;

  VendorCheck({
    required this.vendor, this.month, this.from, this.to, this.revision = 0, required this.snapshot, this.done = false,
    this.completedName, this.completedAt, this.locked = false,
    this.changed = false, this.fromCents, this.paid = false,
    this.quickCents, this.quickDraftCents,
    required List<VendorCheckRow> rows, this.statement, Map<String, VendorCheckMark> marks = const {},
    Map<String, VendorCheckLink> links = const {}, Set<int> waits = const {}, List<VendorCheckExtra> extras = const [],
    this.total, this.count,
  }) : rows = List.unmodifiable(rows), marks = Map.unmodifiable(marks), links = Map.unmodifiable(links),
       waits = Set.unmodifiable(waits), extras = List.unmodifiable(extras) {
    if (rows.map((r) => r.id).toSet().length != rows.length || extras.map((e) => e.id).toSet().length != extras.length) {
      throw const FormatException('對帳單據代號重複，請重新讀取');
    }
    if (rows.any((r) => r.vendor.isNotEmpty && r.vendor != vendor)) {
      throw const FormatException('進貨廠商與對帳範圍不符，請重新讀取');
    }
  }

  factory VendorCheck.fromJson(Map json, {DateTime? month}) {
    final state = json['state'] as Map? ?? const {};
    return VendorCheck(
      vendor: _required(json['vendor']),
      month: month,
      from: json['bill_from'] == null ? null : _date(json['bill_from']),
      to: json['bill_to'] == null ? null : _date(json['bill_to']),
      revision: _integer(json['revision']),
      snapshot: _required(json['snapshot']),
      done: json['done'] == true,
      completedName: json['completed_name'] as String?,
      completedAt: json['completed_at'] == null ? null : DateTime.parse(json['completed_at'] as String).toLocal(),
      locked: json['locked'] == true,
      changed: json['changed'] == true,
      fromCents: json['from_cents'] == null ? null : _integer(json['from_cents']),
      paid: json['paid'] == true,
      quickCents: state['quick_cents'] == null ? null : _quickAmount(state['quick_cents']),
      quickDraftCents: state['quick_draft_cents'] == null ? null : _quickAmount(state['quick_draft_cents']),
      rows: [for (final r in json['rows'] as List) VendorCheckRow.fromJson(r as Map)],
      statement: state['statement'] == null ? null : VendorCheckStatement.fromJson(state['statement'] as Map),
      marks: {
        for (final e in (state['marks'] as Map? ?? const {}).entries)
          e.key as String: VendorCheckMark.fromJson(e.value as Map),
      },
      links: {
        for (final e in (state['links'] as Map? ?? const {}).entries)
          e.key as String: VendorCheckLink.fromJson(e.value as Map),
      },
      waits: {for (final row in (state['waits'] as List? ?? const [])) _integer(row)},
      extras: [for (final e in (state['extras'] as List? ?? const [])) VendorCheckExtra.fromJson(e as Map)],
      total: state['total'] == null ? null : _integer(state['total']),
      count: state['count'] == null ? null : _integer(state['count']),
    );
  }

  /// 這家這個月的進貨合計（分）
  int get bookCents => rows.fold<int>(0, (total, row) => _add(total, row.cents));

  // 逐張打的勾、人工連結只對當時的那張進貨有效（日期、單號、金額變了就要重看）。
  VendorCheckMark? markFor(VendorCheckRow row) {
    final mark = marks[row.id];
    return mark?.stamp == row.stamp ? mark : null;
  }

  VendorCheckLink? linkFor(VendorCheckRow row) {
    final link = links[row.id];
    return link?.stamp == row.stamp ? link : null;
  }

  Map<String, dynamic> toJson() => {
    'vendor': vendor, 'revision': revision, 'snapshot': snapshot, 'done': done,
    'completed_name': completedName, 'completed_at': completedAt?.toUtc().toIso8601String(),
    'locked': locked, 'changed': changed, 'from_cents': fromCents, 'paid': paid,
    if (from != null) 'bill_from': _dateKey(from!),
    if (to != null) 'bill_to': _dateKey(to!),
    'rows': [for (final row in rows) row.toJson()],
    'state': <String, dynamic>{
      if (quickCents != null) 'quick_cents': quickCents,
      if (quickDraftCents != null) 'quick_draft_cents': quickDraftCents,
      if (statement != null) 'statement': statement!.toJson(),
      'marks': {for (final e in marks.entries) e.key: e.value.toJson()},
      'links': {for (final e in links.entries) e.key: e.value.toJson()},
      'waits': waits.toList(),
      'extras': [for (final e in extras) e.toJson()],
      'total': total, 'count': count,
    },
  };
}

class VendorCheckMatch {
  final VendorCheckRow? book;
  final VendorCheckLine? line;
  final VendorCheckExtra? extra;
  final String type;
  final bool waiting;
  final bool manual;
  const VendorCheckMatch({this.book, this.line, this.extra, required this.type, this.waiting = false, this.manual = false});

  bool get matched => !waiting && (type == 'exact' || type == 'linked' || type == 'paper');
  String get label => switch (type) {
    'exact' => '單號、日期及金額相符',
    'linked' => '已人工確認',
    'paper' => '紙本相符',
    'different' => '同號但日期或金額不同',
    'suggest' => '同日同額，請確認單號',
    'ambiguous' => '重號或有多筆可能相符',
    'bookOnly' => '只有掌燈有這張',
    'lineOnly' => '只有廠商有這張',
    'conflict' => waiting ? '待廠商回覆' : '紙本有差異',
    'extra' => '紙本多一張',
    'crossPeriod' => '日期不在本帳期',
    _ => '尚未核對',
  };
}

class VendorCheckResult {
  final int bookCents;
  final int? vendorCents;
  final int? gapCents;
  final List<VendorCheckMatch> matched;
  final List<VendorCheckMatch> issues;
  final List<VendorCheckMatch> pending;
  final List<VendorCheckMatch> waiting;
  final List<String> blockers;
  final bool canFinish;

  /// 僅略過「已翻完整疊」這個最後的人工確認，供畫面決定是否開啟確認框。
  bool get ready => blockers.isEmpty;

  VendorCheckResult._({
    required this.bookCents, required this.vendorCents, required this.gapCents,
    required List<VendorCheckMatch> matched, required List<VendorCheckMatch> pending,
    required List<VendorCheckMatch> waiting, required List<String> blockers, required this.canFinish,
  }) : matched = List.unmodifiable(matched), pending = List.unmodifiable(pending), waiting = List.unmodifiable(waiting),
       issues = List.unmodifiable([...pending, ...waiting]), blockers = List.unmodifiable(blockers);
}

typedef _DayAmount = (String, int);

/// 配對時以完整資料判斷唯一性。就算另一張重號單經人工配對，也不能讓剩下的變成唯一。
class _Index<T> {
  final numbers = <String, List<T>>{};
  final amounts = <_DayAmount, List<T>>{};
  final missingNumber = <_DayAmount>{};
  void add(T item, String number, DateTime date, int cents) {
    final key = (_dateKey(date), cents);
    if (number.isEmpty) {
      missingNumber.add(key);
    } else {
      (numbers[number] ??= []).add(item);
    }
    (amounts[key] ??= []).add(item);
  }
}

/// 不用總額或陣列位置推定配對。手動確認先保留兩側，再處理唯一單號，
/// 最後才找同日同額的候選。候選仍是差異，須由人確認。
VendorCheckResult evaluateVendorCheck(VendorCheck check, {DateTime? month, bool allSeen = false}) {
  final period = month ?? check.month;
  final from = check.from;
  bool inside(DateTime d) => from == null || period == null ? _sameMonth(d, period) : inBillPeriod(d, period, from);
  final rows = check.rows;
  final lines = check.statement?.lines;
  final matched = <VendorCheckMatch>[];
  final pending = <VendorCheckMatch>[];
  final waiting = <VendorCheckMatch>[];
  final blockers = <String>[];

  final bookCents = check.bookCents;
  final vendorCents = lines == null ? check.total : lines.fold<int>(0, (total, line) => _add(total, line.cents));
  final gap = vendorCents == null ? null : _add(vendorCents, -bookCents);

  void record(String reason, {VendorCheckRow? book, VendorCheckLine? line, VendorCheckExtra? extra}) {
    final mark = book == null ? null : check.markFor(book);
    final wait = mark?.status == 'waiting' || extra?.waiting == true ||
        (line != null && check.waits.contains(line.row));
    final conflict = mark != null && mark.status != 'ok';
    final type = conflict || (wait && (reason == 'linked' || reason == 'exact')) ? 'conflict' : reason;
    final match = VendorCheckMatch(
      book: book, line: line, extra: extra, type: type, waiting: wait,
      manual: reason == 'linked' || reason == 'paper',
    );
    if (match.matched) {
      matched.add(match);
    } else if (wait) {
      waiting.add(match);
    } else {
      pending.add(match);
    }
  }

  if (lines == null) {
    for (final book in rows) {
      record(check.markFor(book)?.status == 'ok' ? 'paper' : 'unmarked', book: book);
    }
  } else {
    final books = _Index<VendorCheckRow>();
    final bills = _Index<VendorCheckLine>();
    final byRow = <int, VendorCheckLine>{};
    for (final b in rows) {
      books.add(b, b.normalized, b.day, b.cents);
    }
    for (final l in lines) {
      bills.add(l, l.normalized, l.date, l.cents);
      byRow[l.row] = l;
    }
    bool duplicate(String number) =>
        (books.numbers[number]?.length ?? 0) > 1 || (bills.numbers[number]?.length ?? 0) > 1;
    bool cross(VendorCheckRow b, VendorCheckLine l) =>
        (from == null && !_sameMonth(b.day, l.date)) || !inside(b.day) || !inside(l.date);
    final usedBooks = <String>{};
    final usedLines = <int>{};
    void pair(String type, VendorCheckRow b, VendorCheckLine l) {
      usedBooks.add(b.id);
      usedLines.add(l.row);
      record(type, book: b, line: l);
    }

    // 只有有效版本、當月、同額、未重用的人工確認能作為依據。
    for (final book in rows) {
      final link = check.linkFor(book);
      if (link == null) continue;
      final line = byRow[link.row];
      if (line == null || usedLines.contains(link.row) || book.cents != line.cents ||
          cross(book, line) || link.note.trim().isEmpty) {
        blockers.add('人工確認的明細已變動，請取消連結後重核');
        continue;
      }
      pair('linked', book, line);
    }

    for (final line in lines) {
      final no = line.normalized;
      if (usedLines.contains(line.row) || no.isEmpty || duplicate(no)) continue;
      final book = books.numbers[no]?.single;
      if (book == null || usedBooks.contains(book.id)) continue;
      final same = _dateKey(book.day) == _dateKey(line.date) && book.cents == line.cents;
      pair(cross(book, line) ? 'crossPeriod' : same ? 'exact' : 'different', book, line);
    }

    for (final line in lines) {
      if (usedLines.contains(line.row)) continue;
      final no = line.normalized;
      final key = (_dateKey(line.date), line.cents);
      final candidates = books.amounts[key];
      if (candidates != null && candidates.length == 1 && bills.amounts[key]!.length == 1) {
        final book = candidates.single;
        if (!usedBooks.contains(book.id) && (no.isEmpty || book.normalized.isEmpty) &&
            !duplicate(no) && !duplicate(book.normalized)) {
          pair(cross(book, line) ? 'crossPeriod' : 'suggest', book, line);
          continue;
        }
      }
      final ambiguous = duplicate(no) || (candidates != null && (no.isEmpty || books.missingNumber.contains(key)));
      record(!inside(line.date) ? 'crossPeriod' : ambiguous ? 'ambiguous' : 'lineOnly', line: line);
    }

    for (final book in rows) {
      if (usedBooks.contains(book.id)) continue;
      final no = book.normalized;
      final key = (_dateKey(book.day), book.cents);
      final ambiguous = duplicate(no) || (bills.amounts.containsKey(key) && (no.isEmpty || bills.missingNumber.contains(key)));
      record(!inside(book.day) ? 'crossPeriod' : ambiguous ? 'ambiguous' : 'bookOnly', book: book);
    }
  }

  // 多出的紙本是待釐清的證據，不加進帳單總額或進貨金額。
  for (final extra in check.extras) {
    record('extra', extra: extra);
  }
  if (check.locked) blockers.add('這個月已鎖帳');
  if (check.vendor.trim().isEmpty || check.vendor == '未填廠商') blockers.add('請先指定廠商');
  if (rows.isEmpty) blockers.add('沒有可核對的進貨');
  if (pending.isNotEmpty) blockers.add('還有 ${pending.length} 筆待確認');
  if (waiting.isNotEmpty || check.waits.isNotEmpty) blockers.add('還有待廠商回覆的單據');
  if (check.count != null && check.count != rows.length) blockers.add('紙本張數與進貨筆數不符');
  if (check.total != null && check.total != bookCents) blockers.add('紙本總額與進貨不符');
  if (lines != null && gap != 0) blockers.add('電子帳單金額與進貨不符');

  return VendorCheckResult._(
    bookCents: bookCents, vendorCents: vendorCents, gapCents: gap,
    matched: matched, pending: pending, waiting: waiting, blockers: blockers,
    canFinish: !check.done && blockers.isEmpty && (lines != null || allSeen),
  );
}

const _maxCents = 999999999999;

void _validateCents(int cents) {
  if (cents < -_maxCents || cents > _maxCents) throw const FormatException('金額超過上限');
}

void _validateDate(DateTime date, VendorCheck check) {
  final month = check.month;
  if (month != null && !inBillPeriod(date, month, check.from)) throw const FormatException('單據日期不在所選月份');
}

bool _sameLines(List<VendorCheckLine> old, List<VendorCheckLine> next) {
  if (old.length != next.length) return false;
  for (var i = 0; i < old.length; i++) {
    final a = old[i], b = next[i];
    if (a.row != b.row || a.page != b.page || a.number != b.number || a.cents != b.cents || _dateKey(a.date) != _dateKey(b.date)) return false;
  }
  return true;
}

/// 與 0323 同步。原始單號、日期及金額完全相同才移交已核對的依據；
/// 有多張一模一樣的單時，整組列號也須相同，否則無法分辨是哪一張。
Map<int, int> _retainedRows(List<VendorCheckLine> previous, List<VendorCheckLine> next) {
  Map<(String, String, int), Set<int>> group(List<VendorCheckLine> lines) {
    final groups = <(String, String, int), Set<int>>{};
    for (final line in lines) {
      final key = (line.number, _dateKey(line.date), line.cents);
      (groups[key] ??= <int>{}).add(line.row);
    }
    return groups;
  }

  final current = group(next);
  final out = <int, int>{};
  for (final entry in group(previous).entries) {
    final oldRows = entry.value;
    final newRows = current[entry.key];
    if (newRows == null || newRows.length != oldRows.length) continue;
    if (newRows.length == 1) {
      out[oldRows.single] = newRows.single;
    } else if (newRows.containsAll(oldRows)) {
      for (final row in oldRows) {
        out[row] = row;
      }
    }
  }
  return out;
}

/// 示範版沿用正式版的動作與限制。呼叫端檢查請求重送、對帳版號及最新進貨快照。
/// 每次回傳新值，原快照可用於顯示差異或撤回，沒有任何付款、核銷或進貨寫入。
VendorCheck applyVendorCheckDemo(VendorCheck check, String action, Map<String, dynamic> data,
    {String? completedName}) {
  if (check.locked) throw const FormatException('這個月已鎖帳');
  if (check.vendor.trim().isEmpty || check.vendor == '未填廠商' || check.vendor.runes.length > 600) {
    throw const FormatException('請先指定廠商');
  }
  final marks = {...check.marks};
  final links = {...check.links};
  final extras = [...check.extras];
  final waits = {...check.waits};
  var total = check.total;
  var count = check.count;
  var statement = check.statement;
  final note = (data['note'] as String? ?? '').trim();
  if (note.runes.length > 500) throw const FormatException('說明最多 500 個字');

  VendorCheckRow selectedBook() {
    final row = check.rows.where((r) => r.id == data['id']).firstOrNull;
    if (row == null) throw const FormatException('這筆進貨已變動，請重新讀取');
    return row;
  }

  VendorCheckLine selectedLine() {
    final line = statement?.lines.where((l) => l.row == data['row']).firstOrNull;
    if (line == null) throw const FormatException('帳單明細已變動，請重新讀取');
    return line;
  }

  if (action == 'import') {
    final next = VendorCheckStatement.fromJson(data);
    if (next.filename.runes.length > 180 || !RegExp(r'^[0-9a-f]{64}$').hasMatch(next.fingerprint)) {
      throw const FormatException('帳單格式或筆數不符，請重新選取');
    }
    for (final line in next.lines) {
      if (line.number.runes.length > 100) {
        throw const FormatException('請確認帳單列號與單號');
      }
      _validateDate(line.date, check);
      _validateCents(line.cents);
    }
    final previous = statement;
    if (previous != null && _sameLines(previous.lines, next.lines)) {
      if (previous.fingerprint == next.fingerprint) return check;
    } else if (waits.isNotEmpty || links.isNotEmpty) {
      final mapping = _retainedRows(previous?.lines ?? const [], next.lines);
      if (!waits.every(mapping.containsKey)) {
        throw const FormatException('待回覆的單據有變動，請先確認回覆再換帳單');
      }
      final moved = waits.map((row) => mapping[row]!).toList();
      waits..clear()..addAll(moved);
      links.removeWhere((_, link) => !mapping.containsKey(link.row));
      links.updateAll((_, link) => VendorCheckLink(
        row: mapping[link.row]!, stamp: link.stamp, note: link.note,
      ));
    }
    statement = next;
  }

  if (check.done && action != 'reopen') throw const FormatException('請先取消核對再修改');
  final done = action == 'finish' || action == 'quick';
  int? quick;
  int? quickDraft = check.quickCents ?? check.quickDraftCents;
  switch (action) {
    case 'quick':
      quick = _quickAmount(data['cents']);
    case 'quick_draft':
      quickDraft = _quickAmount(data['cents']);
    case 'quick_clear':
      if ((quickDraft ?? total ?? count) == null && extras.isEmpty) throw const FormatException('找不到這份總額草稿');
      quickDraft = total = count = null;
      if (check.rows.isEmpty) extras.clear();
    case 'import':
      break;
    case 'withdraw':
      if (statement == null || data['fingerprint'] != statement.fingerprint ||
          note.isEmpty || (data['note'] as String).runes.length > 500) {
        throw const FormatException('請確認目前帳單並填寫撤回原因，限 500 字');
      }
      if (waits.isNotEmpty) throw const FormatException('請先確認帳單上待回覆的單據，再撤回帳單');
      statement = null;
      links.clear();
    case 'mark':
      final marked = selectedBook();
      final status = data['status'];
      if (status == 'clear') {
        marks.remove(marked.id);
      } else if (status == 'ok' || status == 'issue' || status == 'waiting') {
        marks[marked.id] = VendorCheckMark(status: status as String, stamp: marked.stamp, note: note);
      } else {
        throw const FormatException('請確認紙本核對狀態');
      }
    case 'wait':
      final key = selectedLine().row;
      if (data['waiting'] is! bool) throw const FormatException('請確認待回覆狀態');
      if (data['waiting'] == true) {
        waits.add(key);
      } else {
        waits.remove(key);
      }
    case 'link':
      final book = selectedBook();
      final line = selectedLine();
      if (check.from == null && !_sameMonth(book.day, line.date)) throw const FormatException('單據日期不在所選月份');
      _validateDate(line.date, check);
      if (note.isEmpty || book.cents != line.cents) throw const FormatException('需同額且填寫確認原因');
      if (check.linkFor(book) != null || check.rows.any((r) => check.linkFor(r)?.row == line.row)) {
        throw const FormatException('已連結其他單據，請先取消原本的連結');
      }
      links[book.id] = VendorCheckLink(row: line.row, stamp: book.stamp, note: note);
    case 'unlink':
      links.remove(selectedBook().id);
    case 'extra':
      final extra = VendorCheckExtra.fromJson({...data, 'waiting': false});
      _validateCents(extra.cents);
      _validateDate(extra.date, check);
      if (extra.number.runes.length > 100) throw const FormatException('單號最多 100 個字');
      if (extras.any((e) => e.id == extra.id)) throw const FormatException('這張紙本已經記下了');
      extras.add(extra);
    case 'wait_extra':
    case 'remove_extra':
      final id = _required(data['id']);
      final index = extras.indexWhere((e) => e.id == id);
      if (index < 0) throw const FormatException('找不到這張紙本');
      if (action == 'remove_extra') {
        extras.removeAt(index);
      } else {
        if (data['waiting'] is! bool) throw const FormatException('請確認待回覆狀態');
        extras[index] = VendorCheckExtra.fromJson({...extras[index].toJson(), 'waiting': data['waiting']});
      }
    case 'paper':
      total = data['total'] == null ? null : _integer(data['total']);
      count = data['count'] == null ? null : _integer(data['count']);
      if (total != null) _validateCents(total);
      if (count != null && (count < 0 || count > 99999)) throw const FormatException('請填寫正確張數');
    case 'finish':
      final result = evaluateVendorCheck(check, allSeen: data['all_seen'] == true);
      if (!result.canFinish) {
        throw FormatException(result.blockers.firstOrNull ?? '請先確認紙本已全部翻完');
      }
    case 'reopen':
      if (!check.done) throw const FormatException('這份對帳尚未完成');
    default:
      throw const FormatException('無法辨認對帳操作，請重新讀取');
  }
  return VendorCheck(
    vendor: check.vendor, month: check.month, from: check.from, to: check.to, revision: check.revision + 1, snapshot: check.snapshot,
    rows: check.rows, statement: statement, marks: marks, links: links, waits: waits,
    extras: extras, total: total, count: count, done: done,
    quickCents: quick, quickDraftCents: done ? null : quickDraft, paid: check.paid,
    changed: !done && action != 'reopen' && check.changed, fromCents: done || action == 'reopen' ? null : check.fromCents,
    completedAt: done ? zgNow() : null, completedName: done ? completedName : null,
  );
}
