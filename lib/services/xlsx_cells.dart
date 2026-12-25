/// 讀 .xlsx 每一格的文字：訂位、營收、員工、品項匯入共用（測試報告 B-19、C-11、D-13）。
/// 不用 excel 套件讀：別的系統匯出的檔案，工作表位置寫絕對路徑、標籤帶 x: 前綴、沒有樣式檔的它整個讀不進來（英文錯誤），
/// 格子沒寫位置的會默默少幾列。這裡直接看檔案內容，只拿文字；真的看不懂就丟中文的 [FormatException]。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml_events.dart';

const xlsxUnreadable = '這個檔案的格式比較特殊，讀不到內容。請用 Excel 或 Google 試算表打開，另存成新的 .xlsx 檔，再選一次';
const xlsxNotXlsx = '這個檔案不是 .xlsx（可能是舊的 .xls 改了檔名，或有設密碼）。請用 Excel 打開、拿掉密碼，另存成 .xlsx 再選一次';

/// 一個工作表。[problem]：公式沒有存計算結果、或算出來是錯誤的第一格（不默默當成空白）
class XlsxSheet {
  const XlsxSheet(this.name, this.rows, [this.problem]);
  final String name;
  final List<List<String>> rows;
  final String? problem;
}

String _two(int n) => n.toString().padLeft(2, '0');

/// 欄位代號：0 → A、25 → Z、26 → AA
String columnLetter(int c) {
  var n = c + 1, out = '';
  while (n > 0) {
    final r = (n - 1) % 26;
    out = String.fromCharCode(65 + r) + out;
    n = (n - 1) ~/ 26;
  }
  return out;
}

/// 「B12」→（第 12 列、第 2 欄，從 0 算）；看不懂＝null
(int row, int col)? _place(String? ref) {
  final m = ref == null ? null : RegExp(r'^\$?([A-Za-z]{1,3})\$?(\d{1,7})$').firstMatch(ref);
  if (m == null) return null;
  var c = 0;
  for (final u in m[1]!.toUpperCase().codeUnits) {
    c = c * 26 + (u - 64);
  }
  return (int.parse(m[2]!) - 1, c - 1);
}

/// 數字去掉 .0
String numText(double d) => d == d.roundToDouble() && d.abs() < 1e15 ? '${d.round()}' : '$d';

/// 日期、時間格存的是天數（46010.8125）→ 2025-12-19 19:30；只有時間 → 19:30。
/// [fullTime]：一律寫到秒（iCHEF 關帳時間：半夜 00:00:00 不能變成只有日期）
String serialText(String raw, {bool fullTime = false, bool date1904 = false}) {
  final n = double.tryParse(raw);
  if (n == null || n < 0 || n > 2958466) return raw;
  final secs = (n * 86400).round();
  if (n < 1) return '${_two(secs ~/ 3600 % 24)}:${_two(secs % 3600 ~/ 60)}';
  final t = DateTime.utc(1899, 12, 30).add(Duration(days: date1904 ? 1462 : 0, seconds: secs));
  final day = '${t.year}-${_two(t.month)}-${_two(t.day)}', hm = '${_two(t.hour)}:${_two(t.minute)}';
  if (fullTime) return '$day $hm:${_two(t.second)}';
  if (secs % 86400 == 0) return day;
  return t.year <= 1900 ? hm : '$day $hm';
}

/// 這種格式是不是日期、時間。內建的編號（27～36、50～58 是中文、日文版的日期）；自訂的看有沒有年月日時分秒
bool _isDateFormat(int id, String? code) {
  if (code == null) return id >= 14 && id <= 22 || id >= 27 && id <= 36 || id >= 45 && id <= 47 || id >= 50 && id <= 58;
  final bare = code
      .split(';')
      .first
      .replaceAll(RegExp(r'"[^"]*"?|\\.|_.|\*.'), '')
      .replaceAll(RegExp(r'\[(?![hms]+\])[^\]]*\]', caseSensitive: false), '') // [Red]、[$-404]；[h] 是累計時數，要留
      .toLowerCase();
  return bare != 'general' && RegExp('[ymdhs]').hasMatch(bare);
}

class _Styles {
  final formats = <int, String>{};
  final cells = <int>[];
  late final List<bool> dates = [for (final id in cells) _isDateFormat(id, formats[id])];
  bool isDate(int? s) => s != null && s >= 0 && s < dates.length && dates[s];
}

String _attr(XmlStartElementEvent e, String name) => [
      for (final a in e.attributes)
        if (a.localName == name) a.value,
    ].firstOrNull ?? '';

/// 一格（或一個共用字串）裡的字：<t> 接起來；注音（rPh）不算；_x000D_ 是換行的控制字
class _Text {
  final _out = StringBuffer();
  var _in = false, _ph = 0;
  void open(XmlStartElementEvent e) {
    if (e.isSelfClosing) return;
    if (e.localName == 'rPh') _ph++;
    if (e.localName == 't' && _ph == 0) _in = true;
  }

  void close(String name) {
    if (name == 'rPh' && _ph > 0) _ph--;
    if (name == 't') _in = false;
  }

  void add(String s) {
    if (_in) _out.write(s);
  }

  String take() {
    final s = _out.toString().replaceAll('_x000D_', '').trim();
    _out.clear();
    _in = false;
    _ph = 0;
    return s;
  }
}

String? _chars(XmlEvent e) => switch (e) { XmlTextEvent() => e.value, XmlCDATAEvent() => e.value, _ => null };

class _Book {
  _Book(Uint8List bytes) {
    // 舊的 .xls、有密碼的 .xlsx 是另一種檔案；網頁表格存成 .xlsx 的也不是
    if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) throw const FormatException(xlsxNotXlsx);
    for (final f in ZipDecoder().decodeBytes(bytes).files) {
      if (f.isFile) _files[_clean(f.name)] = f; // 有的檔案路徑用反斜線、開頭多一條斜線、大小寫不一樣
    }
  }

  final _files = <String, ArchiveFile>{};

  static String _clean(String p) {
    final out = <String>[];
    for (final x in p.replaceAll(r'\', '/').split('/')) {
      if (x == '..') {
        if (out.isNotEmpty) out.removeLast();
      } else if (x.isNotEmpty && x != '.') {
        out.add(x);
      }
    }
    return out.join('/').toLowerCase();
  }

  /// 「/xl/worksheets/sheet1.xml」從最上層算、「worksheets/sheet1.xml」從 [dir] 算
  static String _join(String dir, String target) => target.startsWith('/') ? _clean(target) : _clean('$dir/$target');

  Iterable<XmlEvent>? events(String path) {
    final f = _files[_clean(path)];
    if (f == null) return null;
    final b = f.content as List<int>;
    final wide = b.length > 1 && (b[0] == 0xFF && b[1] == 0xFE || b[0] == 0xFE && b[1] == 0xFF); // UTF-16
    final text = wide
        ? String.fromCharCodes([for (var i = 2; i + 1 < b.length; i += 2) b[0] == 0xFF ? b[i] | b[i + 1] << 8 : b[i] << 8 | b[i + 1]])
        : utf8.decode(b, allowMalformed: true);
    return parseEvents(text);
  }

  /// 這份檔案連到哪些檔：代號 → (種類, 路徑)
  Map<String, (String, String)> links(String path) {
    final i = path.lastIndexOf('/'), dir = i < 0 ? '' : path.substring(0, i);
    return {
      for (final e in events('$dir/_rels/${path.substring(i + 1)}.rels') ?? const <XmlEvent>[])
        if (e is XmlStartElementEvent && e.localName == 'Relationship' && _attr(e, 'Target').isNotEmpty)
          _attr(e, 'Id'): (_attr(e, 'Type').split('/').last.toLowerCase(), _join(dir, _attr(e, 'Target'))),
    };
  }

  String? _linked(Map<String, (String, String)> links, String type) => [
        for (final l in links.values)
          if (l.$1 == type) l.$2,
      ].firstOrNull;

  List<XlsxSheet> read(bool fullTime) {
    final main = _linked(links(''), 'officedocument') ?? 'xl/workbook.xml';
    final rel = links(main), dir = main.contains('/') ? main.substring(0, main.lastIndexOf('/')) : '';
    final sheets = <(String, String)>[];
    var date1904 = false;
    for (final e in events(main) ?? const <XmlEvent>[]) {
      if (e is! XmlStartElementEvent) continue;
      if (e.localName == 'workbookPr') date1904 = const {'1', 'true'}.contains(_attr(e, 'date1904').toLowerCase());
      if (e.localName != 'sheet') continue;
      final id = [for (final a in e.attributes) if (a.localName == 'id' && a.namespacePrefix != null) a.value].firstOrNull;
      sheets.add((_attr(e, 'name'), rel[id]?.$2 ?? '$dir/worksheets/sheet${sheets.length + 1}.xml'));
    }
    final strings = _strings(events(_linked(rel, 'sharedstrings') ?? '$dir/sharedStrings.xml'));
    final styles = _stylesOf(events(_linked(rel, 'styles') ?? '$dir/styles.xml'));
    return [
      for (final (name, path) in sheets)
        if (events(path) case final x?) _sheet(name, x, strings, styles, fullTime, date1904),
    ];
  }

  static List<String> _strings(Iterable<XmlEvent>? x) {
    final out = <String>[], t = _Text();
    for (final e in x ?? const <XmlEvent>[]) {
      if (e is XmlStartElementEvent) {
        e.localName == 'si' && e.isSelfClosing ? out.add('') : t.open(e);
      } else if (e is XmlEndElementEvent) {
        e.localName == 'si' ? out.add(t.take()) : t.close(e.localName);
      } else if (_chars(e) case final s?) {
        t.add(s);
      }
    }
    return out;
  }

  static _Styles _stylesOf(Iterable<XmlEvent>? x) {
    final out = _Styles();
    var inCells = false;
    for (final e in x ?? const <XmlEvent>[]) {
      if (e is XmlStartElementEvent) {
        if (e.localName == 'numFmt') {
          if (int.tryParse(_attr(e, 'numFmtId')) case final id?) out.formats[id] = _attr(e, 'formatCode');
        }
        if (e.localName == 'cellXfs') inCells = !e.isSelfClosing;
        if (e.localName == 'xf' && inCells) out.cells.add(int.tryParse(_attr(e, 'numFmtId')) ?? 0);
      } else if (e is XmlEndElementEvent && e.localName == 'cellXfs') {
        inCells = false;
      }
    }
    return out;
  }

  static XlsxSheet _sheet(String name, Iterable<XmlEvent> x, List<String> strings, _Styles styles, bool fullTime, bool date1904) {
    final cells = <int, Map<int, String>>{}, merged = <String>[], text = _Text(), value = StringBuffer();
    String? problem;
    var row = -1, col = -1, type = '', inValue = false, hasValue = false, formula = false;
    int? style;

    void put() {
      final raw = value.toString().trim(), at = '第 ${row + 1} 列 ${columnLetter(col)} 欄';
      final s = switch (type) {
        's' => strings.elementAtOrNull(int.tryParse(raw) ?? -1) ?? '',
        'inlineStr' => text.take(),
        'str' => value.toString().replaceAll('_x000D_', '').trim(),
        'b' => raw.isEmpty ? '' : raw == '1' || raw.toLowerCase() == 'true' ? 'true' : 'false',
        'd' => _isoText(raw, fullTime),
        'e' => '',
        _ => raw.isEmpty
            ? ''
            : styles.isDate(style)
                ? serialText(raw, fullTime: fullTime, date1904: date1904)
                : RegExp(r'^-?\d+$').hasMatch(raw)
                    ? raw
                    : double.tryParse(raw) == null
                        ? raw
                        : numText(double.parse(raw)),
      };
      // 沒有結果、或數字格存了空的結果（沒算過）的公式；文字公式算出空字串是正常的
      if (type == 'e') {
        problem ??= '$at是錯誤（${raw.isEmpty ? '#N/A' : raw}），請改好或清空再匯入';
      } else if (formula && type != 'inlineStr' && (!hasValue || raw.isEmpty && type != 'str')) {
        problem ??= '$at是公式，請先複製後「貼上值」再匯入';
      }
      if (s.isNotEmpty && row >= 0 && col >= 0) (cells[row] ??= {})[col] = s;
    }

    for (final e in x) {
      if (e is XmlStartElementEvent) {
        switch (e.localName) {
          case 'row':
            row = (int.tryParse(_attr(e, 'r')) ?? row + 2) - 1; // 沒寫第幾列＝上一列的下一列
            col = -1;
          case 'c':
            final at = _place(_attr(e, 'r'));
            col = at?.$2 ?? col + 1;
            if (at != null) row = at.$1;
            type = _attr(e, 't');
            style = int.tryParse(_attr(e, 's'));
            value.clear();
            text.take();
            hasValue = formula = false;
          case 'v':
            inValue = hasValue = !e.isSelfClosing;
          case 'f':
            formula = true;
          case 'mergeCell':
            merged.add(_attr(e, 'ref'));
          default:
            text.open(e);
        }
      } else if (e is XmlEndElementEvent) {
        if (e.localName == 'v') inValue = false;
        if (e.localName == 'c') put();
        text.close(e.localName);
      } else if (_chars(e) case final s?) {
        inValue ? value.write(s) : text.add(s);
      }
    }
    // 合併的格子只算左上角那一格
    for (final m in merged) {
      final p = m.split(':'), a = _place(p.first), b = p.length == 2 ? _place(p.last) : null;
      if (a == null || b == null) continue;
      for (final r in cells.entries) {
        if (r.key < a.$1 || r.key > b.$1) continue;
        r.value.removeWhere((c, _) => c >= a.$2 && c <= b.$2 && (r.key != a.$1 || c != a.$2));
      }
    }
    var width = 0, last = -1;
    for (final MapEntry(key: r, value: v) in cells.entries) {
      for (final c in v.keys) {
        if (c >= width) width = c + 1;
        if (r > last) last = r;
      }
    }
    final blank = List.filled(width, '');
    return XlsxSheet(name, [
      for (var r = 0; r <= last; r++)
        if (cells[r] case final v?) [for (var c = 0; c < width; c++) v[c] ?? ''] else blank,
    ], problem);
  }

  /// 2026-12-24T19:30:00（少數系統直接存日期文字）
  static String _isoText(String raw, bool fullTime) {
    final m = RegExp(r'^(\d{4}-\d{2}-\d{2})(?:T(\d{2}:\d{2})(?::(\d{2}))?)?').firstMatch(raw);
    if (m == null) return raw;
    if (fullTime) return '${m[1]} ${m[2] ?? '00:00'}:${m[3] ?? '00'}';
    return m[2] == null || m[2] == '00:00' && (m[3] ?? '00') == '00' ? m[1]! : '${m[1]} ${m[2]}';
  }
}

/// 每一個工作表的文字，照檔案裡的順序
List<XlsxSheet> readXlsxSheets(Uint8List bytes, {bool fullTime = false}) {
  final List<XlsxSheet> out;
  try {
    out = _Book(bytes).read(fullTime);
  } on FormatException catch (e) {
    if (e.message == xlsxNotXlsx) rethrow;
    throw const FormatException(xlsxUnreadable);
  } catch (_) {
    throw const FormatException(xlsxUnreadable);
  }
  if (out.isEmpty) throw const FormatException(xlsxUnreadable);
  return out;
}
