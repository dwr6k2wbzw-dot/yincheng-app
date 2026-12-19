import 'vendor_check.dart';

const _largest = 999999999999; // 與 app.vendor_check_import 的 12 位整數分一致。
const _largestTotal = 999999999999999;
final _unsafe = RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]');
final _summary = RegExp(
  r'^(?:(?:本月|本期|當月|當期|本頁|本日|全月|全期|上期|前期|累計|銷貨|含稅|未稅)?'
  r'(?:合計|總計|小計|總額|總和|請款總額)|(?:本期|前期|上期|期初|期末)'
  r'(?:餘額|餘款|結餘|未付|未收|應付|應收|結轉|欠款)|預付|折讓|運費|'
  r'(?:(?:grand|sub)?total|balance(?:forward|broughtforward)?)(?:[:$\d(]|$))',
  caseSensitive: false,
);

/// 輸入框只收絕對金額，避免退貨開關與手打負號互相抵銷。
int statementEditCents(String value, {required bool credit, bool total = false}) {
  final text = value.trim();
  final cents = parseVendorCents(text);
  if (!RegExp(r'^[0-9,.]+$').hasMatch(text) || cents == null || cents < 0 ||
      cents > (total ? _largestTotal : _largest)) {
    throw const FormatException('請填正確金額，最多兩位小數。退貨請用下方開關。');
  }
  return credit ? -cents : cents;
}

String _number(String input) {
  final number = input.trim();
  if (number.runes.length > 100 || _unsafe.hasMatch(number) || number.startsWith('=')) {
    throw const FormatException('請確認單號，限 100 字，不能含公式或特殊控制字元。');
  }
  if (_summary.hasMatch(number.replaceAll(RegExp(r'\s+'), ''))) {
    throw const FormatException('單號看起來像小計或調整項目，請回原帳單確認。');
  }
  return normalizeVendorNumber(number).isEmpty ? '' : number;
}

DateTime? _date(Object? value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
  final date = DateTime.tryParse(value);
  return date != null && date.toIso8601String().split('T').first == value ? date : null;
}

bool _inPeriod(DateTime? date, DateTime month) =>
    date != null && date.year == month.year && date.month == month.month;

/// 未讀清的欄位留空；空白日期或金額絕不補今天、零元或掌櫃的值。
class StatementItem {
  final int row, page;
  final DateTime? date;
  final String number;
  final int? cents;
  final bool uncertain;
  final bool reviewed;

  const StatementItem._({
    required this.row, required this.page, required this.date, required this.number, required this.cents,
    required this.uncertain, this.reviewed = false,
  });

  String get source => '第 $page 頁・明細第 ${row - 1} 筆';

  StatementItem confirm(DateTime month, {
    required DateTime? day, required String slip, required int amount,
  }) {
    if (!_inPeriod(day, month)) {
      throw const FormatException('請對照原單，選擇本月的日期。跨月的單據請分開核對。');
    }
    if (amount.abs() > _largest) throw const FormatException('單筆金額過大，請確認單位是元。');
    return StatementItem._(
      row: row, page: page, date: day, number: _number(slip), cents: amount,
      uncertain: uncertain, reviewed: true,
    );
  }

  VendorCheckLine _line(DateTime month) {
    if (cents == null) throw const FormatException('請補上原單金額。');
    final item = confirm(month, day: date, slip: number, amount: cents!);
    return VendorCheckLine(row: row, date: item.date!, number: item.number, cents: item.cents!);
  }
}


Never _invalid() => throw const FormatException('辨識結果不完整，請重新辨識或改用紙本核對。');

int? _cents(Object? value, {bool total = false}) {
  if (value == null) return null;
  if (value is! int || value.abs() > (total ? _largestTotal : _largest)) _invalid();
  return value;
}

String? _name(Object? value) {
  if (value == null) return null;
  if (value is! String || value.runes.length > 600 || _unsafe.hasMatch(value)) _invalid();
  return value.trim().isEmpty ? null : value.trim();
}

/// 保留最初的結果。每次修改只替換同一列，不能刪掉有問題的明細來湊總額。
class VendorStatement {
  final String filename, fingerprint, mode;
  final String? vendor, store;
  final DateTime? month;
  final int pages;
  final List<String> pageKinds;
  final int? total, count;
  final List<String> warnings;
  final List<StatementItem> items;

  VendorStatement._({
    required this.filename, required this.fingerprint, required this.mode, required this.pages,
    required this.pageKinds,
    required this.store, required this.vendor, required this.month, required this.total,
    required this.count, required this.warnings, required this.items,
  });

  factory VendorStatement.fromJson(Map json, {required String filename, required String fingerprint}) {
    final mode = json['mode'];
    final pages = json['pages'];
    final lines = json['lines'];
    final notes = json['warnings'];
    final count = json['count'];
    final month = _date(json['month']);
    if (json['ok'] != true || json['complete'] is! bool ||
        filename.trim().isEmpty || filename.runes.length > 180 || _unsafe.hasMatch(filename) ||
        filename.contains(RegExp(r'[/\\]')) || !RegExp(r'^[0-9a-f]{64}$').hasMatch(fingerprint) ||
        mode is! String || !const {'text', 'scan', 'image'}.contains(mode) ||
        pages is! int || pages < 1 || pages > 8 || (mode == 'image' && pages != 1) ||
        (json['month'] != null && month?.day != 1) ||
        (count != null && (count is! int || count < 0 || count > 99999)) ||
        lines is! List || lines.length > 150 || notes is! List) {
      _invalid();
    }
    final warnings = <String>[
      if (json['complete'] != true) '辨識不完整，請補齊頁面或改用紙本核對。',
      for (final note in notes) _name(note) ?? '有未釐清的帳單內容。',
    ];
    var lastPage = 1;
    final items = <StatementItem>[];
    for (final line in lines) {
      if (line is! Map) _invalid();
      final page = line['page'];
      final number = line['number'];
      if (page is! int || page < lastPage || page > pages || number is! String ||
          line['uncertain'] is! bool || _unsafe.hasMatch(number)) {
        _invalid();
      }
      lastPage = page;
      if (_summary.hasMatch(number.replaceAll(RegExp(r'\s+'), ''))) {
        warnings.add('第 $page 頁疑似混入小計或調整項目。請另取只有單據明細的帳單。');
      }
      items.add(StatementItem._(
        row: items.length + 2, page: page, date: _date(line['date']), number: number.trim(),
        cents: _cents(line['cents']), uncertain: line['uncertain'] as bool,
      ));
    }
    final rawKinds = json['page_kinds'] ?? List.filled(pages,
        items.isEmpty && pages == 1 ? 'summary' : 'details');
    if (rawKinds is! List || rawKinds.length != pages || rawKinds.any((kind) => kind is! String)) _invalid();
    final kinds = List<String>.unmodifiable(rawKinds);
    final seen = items.map((item) => item.page).toSet();
    for (var page = 1; page <= pages; page++) {
      final kind = kinds[page - 1];
      if (seen.contains(page)) {
        if (kind != 'details') warnings.add('第 $page 頁的類型跟明細不符。');
      } else if (!(kind == 'cover' && page == 1 && pages > 1 || kind == 'summary' && page == pages)) {
        warnings.add('第 $page 頁缺少明細，請核對原件。');
      }
    }
    return VendorStatement._(
      filename: filename, fingerprint: fingerprint, mode: mode, pages: pages,
      pageKinds: kinds, store: _name(json['store']), vendor: _name(json['vendor']), month: month,
      total: _cents(json['total'], total: items.isNotEmpty),
      count: count as int?, warnings: List.unmodifiable(warnings.toSet()), items: List.unmodifiable(items),
    );
  }

  /// 整份重新檢查，連同人工更正後產生的新重號與舊帳單待回覆項目一起驗證。
  StatementPreview preview({
    required VendorCheck current,
    required String storeName,
    required DateTime period,
    Map<int, StatementItem> edits = const {},
    int? manualTotal,
  }) {
    final declared = total ?? (items.isEmpty ? null : _cents(manualTotal, total: true));
    final blockers = <String>[
      ...warnings,
      if (store != null && store != storeName.trim()) '帳單上的店名與所選店家不同。',
      if (vendor != null && vendor != current.vendor.trim()) '帳單上的廠商與所選廠商不同。',
      if ((month != null && !_inPeriod(month, period)) ||
          (current.month != null && !_inPeriod(current.month, period))) '帳期與所選月份不同。',
      if (current.done || current.locked) '這期已完成對帳或鎖帳。',
      if (declared == null) items.isEmpty ? '沒有讀到總額或明細。' : '請照原件填本期總額。原件沒列總額時，請改用紙本核對。',
      if (items.isNotEmpty && count != null && count != items.length) '廠商列出 $count 筆，實際讀到 ${items.length} 筆，請確認有沒有漏頁或重複。',
      if (items.isEmpty && (current.statement != null || current.total != null || current.count != null))
        '已有電子明細或紙本數字，不能只用總額取代。',
    ];
    final rows = <StatementItem>[];
    final numbers = <String, int>{};
    for (final raw in items) {
      final item = edits[raw.row] ?? raw;
      if (item.row != raw.row || item.page != raw.page) _invalid();
      rows.add(item);
      final number = normalizeVendorNumber(item.number);
      numbers[number] = (numbers[number] ?? 0) + 1;
    }
    final pending = <int, String>{};
    final lines = <Map<String, dynamic>>[];
    int? sum = items.isEmpty ? null : 0;
    for (final item in rows) {
      sum = sum == null || item.cents == null ? null : sum + item.cents!;
      try {
        final line = item._line(period);
        lines.add({...line.toJson(), 'page': item.page});
        if (item.reviewed) continue;
        if (line.normalized.isEmpty) {
          pending[item.row] = '沒有單號，請照原單確認。';
        } else if (numbers[line.normalized]! > 1) {
          pending[item.row] = '單號重複，請確認是不同單據，重複掃描請換檔。';
        } else if (item.uncertain) {
          pending[item.row] = '辨識不確定，請核對原單。';
        }
      } on FormatException catch (e) {
        pending[item.row] = e.message;
      }
    }
    if (sum != null && declared != null && sum != declared) {
      blockers.add('明細加總和廠商總額不符，請核對原單、更正明細或補齊頁面。');
    }
    VendorCheck? trial;
    VendorCheckResult? comparison;
    Map<String, dynamic>? data;
    if (blockers.isEmpty && pending.isEmpty) {
      final paper = items.isEmpty;
      final payload = <String, dynamic>{
        'total': declared, 'count': count,
        if (!paper) ...{
          'filename': filename, 'fingerprint': fingerprint, 'lines': lines,
          'source': mode, 'pages': pages, 'page_kinds': pageKinds, 'reviewed': true,
        },
      };
      try {
        trial = applyVendorCheckDemo(current, paper ? 'paper' : 'import', payload);
        comparison = evaluateVendorCheck(trial, month: period);
        if (!identical(trial, current)) data = {if (paper) 'paper_only': true, ...payload};
      } on FormatException catch (e) {
        blockers.add(e.message);
      }
    }
    return StatementPreview._(
      items: List.unmodifiable(rows), pending: Map.unmodifiable(pending),
      blockers: List.unmodifiable(blockers), total: declared, sum: sum, comparison: comparison, trial: trial,
      unchanged: identical(trial, current), data: data,
    );
  }
}

class StatementPreview {
  final List<StatementItem> items;
  final Map<int, String> pending;
  final List<String> blockers;
  final int? total, sum;
  final VendorCheckResult? comparison;
  final VendorCheck? trial;
  final bool unchanged;
  final Map<String, dynamic>? _data;

  StatementPreview._({
    required this.items, required this.pending, required this.blockers,
    required this.total, required this.sum, required this.comparison, required this.trial,
    required this.unchanged, required Map<String, dynamic>? data,
  }) : _data = data;

  bool get ready => _data != null;
  bool get paperOnly => items.isEmpty;

  Map<String, dynamic> submit({required bool confirmed}) {
    if (!confirmed || !ready) throw const FormatException('請先核對整份帳單。');
    return _data!;
  }
}
