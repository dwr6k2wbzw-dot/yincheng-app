import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import 'vendor_check.dart';

/// 只解析逐張明細。錯一列就停下來，不能少算一列卻顯示已核對。
const _maxLines = 5000;
const _maxCols = 64;
const _mb = 1024 * 1024;

Never _error(String message) => throw FormatException(message);
Never _invalid() => _error('無法讀取這份 Excel。請取消密碼，另存成單一工作表或 UTF-8 CSV。');
Never _tooMany() => _error('一份帳單最多 $_maxLines 筆，請只保留這家廠商當月的單據。');
Never _at(int row, String problem) => _error('第 $row 列，$problem');

class _Cell {
  const _Cell(this.text, {this.numeric = false, this.numberFormat = ''});
  final String text;
  final bool numeric;
  final String numberFormat;
}

typedef _Row = ({int row, List<_Cell> cells});

class VendorCheckTable {
  VendorCheckTable._(this.filename, this.fingerprint, this._rows, this._date1904);
  final String filename;
  final String fingerprint;
  final List<_Row> _rows;
  final bool _date1904;

  late final List<String> headers = [
    for (final c in _rows.first.cells) c.text,
  ];
  String example(int column) => _rows[1].cells[column].text;

  static const _dateNames = {
    '日期', '銷貨日期', '銷貨日', '送貨日期', '出貨日期', '出貨日', '進貨日期', '進貨日',
    '交易日期', '單據日期', '發票日期', '開單日期', 'date', 'slipdate', 'invoicedate',
    'salesdate', 'deliverydate', 'transactiondate',
  };
  static const _numberNames = {
    '銷貨單號', '銷貨單編號', '銷貨號碼', '單號', '單據號碼', '單據編號', '發票號碼', '發票號',
    '出貨單號', '送貨單號', '送貨單編號', '進貨單號', 'no', 'number', 'slipno', 'slipnumber',
    'salesno', 'documentno', 'invoiceno', 'invoicenumber', 'deliveryno',
  };
  static const _amountNames = {
    '金額', '金額(元)', r'金額(nt$)', '金額(含稅)', '含稅金額', '銷貨金額', '交易金額',
    '應付金額', '總額', '總金額', '本期金額', 'amount', r'amount(nt$)', 'total',
    'totalamount', 'ntd', 'invoicetotal',
  };

  int? _suggest(Set<String> names) {
    final hits = [
      for (final (i, header) in headers.indexed)
        if (names.contains(header.toLowerCase().replaceAll(RegExp(r'[\s_.-]'), ''))) i,
    ];
    return hits.length == 1 ? hits.first : null;
  }

  int? get dateColumn => _suggest(_dateNames);
  int? get amountColumn => _suggest(_amountNames);
  int? get numberColumn => _suggest(_numberNames);

  /// 保留原始列號。欄名相同、順序改變或不認得，都由使用者指定後再預覽。
  List<VendorCheckLine> lines(DateTime month, {
    required int date,
    required int number, // -1 = 檔案沒有單號
    required int amount,
    DateTime? from, // 廠商這一期從哪天的單子開始（ops 0370）；空的＝照月份
  }) {
    if ({date, number, amount}.length != 3 ||
        date < 0 || amount < 0 || number < -1 ||
        [date, number, amount].any((i) => i >= headers.length)) {
      _error('日期、單號和金額請選不同的欄位。');
    }
    if ([date, amount, if (number >= 0) number].any((i) => headers[i].isEmpty) ||
        parseVendorCents(headers[amount]) != null ||
        RegExp(r'^(?:民國\s*)?\d{3,}(?:[./年-]|$)').hasMatch(headers[date])) {
      _error('第一列需要欄位名稱。請確認沒有把第一張單當成表頭。');
    }
    final result = <VendorCheckLine>[];
    var absolute = 0;
    for (final record in _rows.skip(1)) {
      final row = record.row;
      final cells = record.cells;
      final d = _date(cells[date], row, _date1904);
      if (!inBillPeriod(d, month, from)) {
        final p = billPeriod(month, from);
        _at(row, from == null ? '日期不在 ${month.year} 年 ${month.month} 月，請先確認帳期。'
            : '日期不在 ${p.from.month}/${p.from.day}～${p.to.month}/${p.to.day}，請先確認帳期。');
      }
      final no = number == -1 ? '' : _number(cells[number], row);
      final cents = _amount(cells[amount], row);
      absolute += cents.abs();
      if (absolute > 4503599627370495) _at(row, '金額合計太大，請確認。');
      result.add(VendorCheckLine(row: row, date: d, number: no, cents: cents));
    }
    return result;
  }

  Map<String, dynamic> payload(List<VendorCheckLine> lines) => {
    'filename': filename,
    'fingerprint': fingerprint,
    'lines': [for (final line in lines) line.toJson()],
  };
}

final _summary = RegExp(
  r'^(?:(?:本月|本期|當月|當期|本頁|本日|全月|全期|上期|前期|累計|銷貨|含稅|未稅)?'
  r'(?:合計|總計|小計|總額|總和|請款總額)|(?:本期|前期|上期|期初|期末)'
  r'(?:餘額|餘款|結餘|未付|未收|應付|應收|結轉|欠款)|預付|折讓|運費|'
  r'(?:(?:grand|sub)?total|balance(?:forward|broughtforward)?)(?:[:$\d(]|$))',
  caseSensitive: false,
);

VendorCheckTable readVendorCheckTable(String filename, Uint8List bytes) {
  if (filename.length > 180 || RegExp(r'[\x00-\x1f\x7f/\\]').hasMatch(filename)) {
    _error('請縮短檔名並移除特殊符號。');
  }
  final lower = filename.toLowerCase();
  if (bytes.isEmpty || bytes.length > 4 * _mb) _error('請選擇有資料、4 MB 以內的檔案。');
  var date1904 = false;
  final List<_Row> rows;
  if (lower.endsWith('.csv')) {
    if (bytes.length > 2 * _mb) _error('CSV 超過 2 MB，請只保留當月資料。');
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      _error('請把檔案另存成 UTF-8 CSV。');
    }
    rows = _csv(text);
  } else if (lower.endsWith('.xlsx')) {
    try {
      final book = _xlsx(bytes);
      rows = book.rows;
      date1904 = book.date1904;
    } on FormatException catch (e) {
      if (!RegExp(r'^[\u4e00-\u9fff]').hasMatch(e.message)) _invalid();
      rethrow;
    } catch (_) {
      _invalid();
    }
  } else {
    _error('請選擇 Excel（.xlsx）或 UTF-8 CSV 明細。');
  }
  if (rows.length < 2 || rows.first.row != 1) _error('第一列請放欄位名稱，下面至少要有一筆明細。');
  final width = rows.first.cells.length;
  if (width < 2) _error('請提供日期和金額兩欄。');
  final adjustments = [
    for (final (i, header) in rows.first.cells.indexed)
      if (RegExp(r'^(?:上期餘額|上期餘款|前期餘額|預付款?|折讓|運費|結轉)').hasMatch(header.text)) i,
  ];
  for (final record in rows) {
    if (record.row > 1048576) _at(record.row, '超過可接受的列數。');
    if (record.cells.length != width) {
      _at(record.row, '欄數和第一列不同。CSV 金額有千分位逗號時，請用雙引號包起來。');
    }
    for (final i in adjustments) {
      final value = record.cells[i].text;
      if (record.row > 1 && value.isNotEmpty && parseVendorCents(value) != 0) {
        _at(record.row, '有其他費用或前期款項，請先和廠商確認本期要比對的金額。');
      }
    }
    for (final cell in record.cells) {
      final value = cell.text;
      if (value.length > 2048 || RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f\ufffd]').hasMatch(value)) {
        _at(record.row, '內容太長或含有無法辨識的字元。');
      }
      if (RegExp(r'^[=@]|^[+-][^\d$\s]').hasMatch(value) &&
          parseVendorCents(value) == null &&
          !RegExp(r'^[—–-]+$').hasMatch(value)) {
        _at(record.row, '請把公式改成文字或數值。');
      }
      if (record.row > 1 && _summary.hasMatch(value.replaceAll(RegExp(r'\s+'), ''))) {
        _at(record.row, '可能有合計、餘款或其他費用，請移除後只保留逐張明細。');
      }
    }
  }
  return VendorCheckTable._(filename, sha256.convert(bytes).toString(), rows, date1904);
}

DateTime _date(_Cell cell, int row, bool date1904) {
  Never invalid() => _at(row, '請填完整日期，例如 2026/11/01。');
  var s = cell.text;
  if (cell.numeric && RegExp(r'^\d{4,5}(?:\.0+)?$').hasMatch(s)) {
    final serial = int.parse(s.split('.').first);
    final d = DateTime.utc(date1904 ? 1904 : 1899, date1904 ? 1 : 12, date1904 ? 1 : 30)
        .add(Duration(days: serial));
    return DateTime(d.year, d.month, d.day);
  }
  final roc = s.startsWith('民國');
  if (roc) s = s.substring(2).trim();
  s = s.replaceFirstMapped(RegExp(r'^(\d{3,4})(\d\d)(\d\d)$'),
      (m) => '${m[1]}/${m[2]}/${m[3]}');
  s = s.replaceFirstMapped(RegExp(r'^(\d{3,4})年(\d{1,2})月(\d{1,2})日?$'),
      (m) => '${m[1]}/${m[2]}/${m[3]}');
  final m = RegExp(r'^(\d{3,4})([-./])(\d{1,2})\2(\d{1,2})$').firstMatch(s);
  if (m == null || (roc && m[1]!.length != 3)) invalid();
  final y = int.parse(m[1]!) + (m[1]!.length == 3 ? 1911 : 0);
  final month = int.parse(m[3]!);
  final day = int.parse(m[4]!);
  final d = DateTime(y, month, day);
  if (d.year != y || d.month != month || d.day != day) invalid();
  return d;
}

String _number(_Cell cell, int row) {
  var no = cell.text;
  if (normalizeVendorNumber(no).isEmpty || RegExp(r'^[-—–]+$').hasMatch(no)) return '';
  if (cell.numeric) {
    final format = cell.numberFormat;
    if (!RegExp(r'^\d{1,15}(?:\.0+)?$').hasMatch(no) ||
        (format.isNotEmpty && !RegExp(r'^0{1,40}$').hasMatch(format))) {
      _at(row, '單號請用文字格式，保留開頭的 0。');
    }
    no = no.split('.').first.padLeft(format.length, '0');
  }
  if (no.length > 100 || RegExp(r'[<>\x00-\x1f\x7f]|^[=+@]').hasMatch(no)) {
    _at(row, '單號格式不符，請用文字。');
  }
  return no;
}

int _amount(_Cell cell, int row) {
  Never invalid() => _at(row, '請填金額，最多兩位小數，退貨請填負數。');
  if (cell.numeric && (cell.numberFormat.contains('%') || cell.numberFormat == 'date')) {
    _at(row, '請把金額欄改為數字格式，移除百分比或日期。');
  }
  final cents = parseVendorCents(cell.text);
  if (cents == null || cents.abs() > 999999999999) invalid();
  return cents;
}

// 拒絕缺少結尾引號、關引號後還有資料等情況。保留 CSV 原始實體行號。
List<_Row> _csv(String text) {
  final s = '${text.replaceAll(RegExp(r'\r\n?'), '\n')}\n';
  final rows = <_Row>[];
  var cells = <_Cell>[];
  final field = StringBuffer();
  var inside = false, closed = false;
  var line = 1, start = 1;
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (inside) {
      if (c == '"') {
        if (i + 1 < s.length && s[i + 1] == '"') {
          i++;
          field.write(c);
        } else {
          inside = false;
          closed = true;
        }
      } else {
        field.write(c);
        if (c == '\n') line++;
      }
    } else if (c == ',' || c == '\n') {
      cells.add(_Cell(field.toString().trim()));
      if (cells.length > _maxCols) _at(start, '超過 $_maxCols 欄，請只保留明細欄位。');
      closed = false;
      field.clear();
      if (c == '\n') {
        if (cells.any((c) => c.text.isNotEmpty)) {
          rows.add((row: start, cells: cells));
          if (rows.length > _maxLines + 1) _tooMany();
        }
        cells = [];
        start = ++line;
      }
    } else if (closed || (c == '"' && field.isNotEmpty)) {
      _at(start, 'CSV 引號的位置有誤。');
    } else if (c == '"') {
      inside = true;
    } else {
      field.write(c);
    }
    if (field.length > 2048) _at(start, '這格內容太長，請只保留明細。');
  }
  if (inside) _at(start, 'CSV 引號沒有結束。');
  return rows;
}

// 先檢查壓縮檔目錄與容量，不解開無關的圖片、物件或巨集。
void _checkArchive(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  int u16(int p) => data.getUint16(p, Endian.little);
  int u32(int p) => data.getUint32(p, Endian.little);
  final end = bytes.length - 22;
  if (end < 0 || u32(end) != 0x06054b50 || u32(end + 4) != 0 ||
      u16(end + 20) != 0 || u16(end + 10) > 300) _invalid();
  final paths = <String>{};
  var offset = u32(end + 16), total = 0;
  if (offset + u32(end + 12) != end) _invalid();
  for (var i = 0; i < u16(end + 10); i++) {
    if (offset + 46 > end || u32(offset) != 0x02014b50 ||
        u16(offset + 8).isOdd || ![0, 8].contains(u16(offset + 10))) _invalid();
    final length = u16(offset + 28);
    final name = utf8.decode(bytes.sublist(offset + 46, offset + 46 + length));
    if (name.contains('..') || name.contains('\\') || !paths.add(name.toLowerCase()) ||
        name.toLowerCase().endsWith('.bin')) _invalid();
    final size = u32(offset + 24);
    total += size;
    if (size > 5 * _mb || total > 10 * _mb) _error('工作表太大，請只保留當月資料。');
    final local = u32(offset + 42);
    if (local + 30 > end || u32(local) != 0x04034b50 || u16(local + 6).isOdd ||
        u16(local + 8) != u16(offset + 10) || u16(local + 26) != length ||
        utf8.decode(bytes.sublist(local + 30, local + 30 + length)) != name ||
        local + 30 + length + u16(local + 28) + u32(offset + 20) > u32(end + 16)) {
      _invalid();
    }
    offset += 46 + length + u16(offset + 30) + u16(offset + 32);
  }
  if (offset != end) _invalid();
}

Iterable<XmlElement> _nodes(XmlNode? node, String name) =>
    node?.descendants.whereType<XmlElement>().where((e) => e.name.local == name) ??
    const <XmlElement>[];

bool _on(XmlElement? node, String key) =>
    ['1', 'true'].contains(node?.getAttribute(key)?.toLowerCase());

String _text(XmlNode container) => _nodes(container, 't')
    .where((e) => e.parent is XmlElement && (e.parent as XmlElement).name.local != 'rPh')
    .map((e) => e.innerText).join();

/// 直接取文字與十進位原值。既有訂位匯入允許公式的快取結果，這裡必須拒絕。
({List<_Row> rows, bool date1904}) _xlsx(Uint8List bytes) {
  _checkArchive(bytes);
  final zip = ZipDecoder().decodeBytes(bytes, verify: true);
  XmlDocument? xml(String path, {bool optional = false}) {
    final entry = zip.findFile(path);
    if (entry == null && optional) return null;
    if (entry == null) _invalid();
    try {
      final raw = entry.content as List<int>;
      if (raw.length != entry.size) _invalid();
      final text = utf8.decode(raw);
      if (RegExp(r'<!DOCTYPE|<!ENTITY|<\?xml-stylesheet', caseSensitive: false).hasMatch(text)) {
        _invalid();
      }
      return XmlDocument.parse(text);
    } catch (_) {
      _invalid();
    }
  }

  final book = xml('xl/workbook.xml');
  final sheets = _nodes(book, 'sheet').toList();
  if (sheets.length != 1 || (sheets.single.getAttribute('state') ?? 'visible') != 'visible') {
    _error('請只保留一張看得到的月結工作表。');
  }
  final id = sheets.single.attributes.singleWhere((a) => a.name.local == 'id').value;
  final rel = _nodes(xml('xl/_rels/workbook.xml.rels'), 'Relationship')
      .singleWhere((r) => r.getAttribute('Id') == id);
  final target = rel.getAttribute('Target') ?? '';
  if (rel.getAttribute('TargetMode') == 'External' ||
      !RegExp(r'^(?:/?xl/)?worksheets/sheet\d+\.xml$').hasMatch(target)) _invalid();
  final sheet = xml('xl/${target.replaceFirst(RegExp(r'^/?xl/'), '')}');
  if (_nodes(sheet, 'mergeCell').isNotEmpty || _nodes(sheet, 'f').isNotEmpty) {
    _error('請先取消合併儲存格，再把公式貼成值。');
  }
  if (_nodes(sheet, 'col').any((c) => _on(c, 'hidden')) ||
      _nodes(sheet, 'sheetFormatPr').any((e) => _on(e, 'zeroHeight'))) {
    _error('請先取消隱藏欄位或列。');
  }
  final shared = xml('xl/sharedStrings.xml', optional: true);
  final strings = _nodes(shared, 'si').map(_text).toList();
  final styles = xml('xl/styles.xml', optional: true);
  final formats = <String, String>{
    for (final f in _nodes(styles, 'numFmt'))
      f.getAttribute('numFmtId')!: f.getAttribute('formatCode')!,
  };
  final xfs = _nodes(_nodes(styles, 'cellXfs').firstOrNull, 'xf').toList();
  final date1904 = _on(_nodes(book, 'workbookPr').firstOrNull, 'date1904');
  final rows = <_Row>[];
  var seen = 0, chars = 0, last = 0;
  for (final row in _nodes(sheet, 'row')) {
    if (_on(row, 'hidden') || double.tryParse(row.getAttribute('ht') ?? '') == 0) _error('請先取消隱藏列。');
    final index = int.parse(row.getAttribute('r')!);
    if (index <= last || index > 1048576) _invalid();
    last = index;
    final cells = <_Cell>[];
    for (final c in _nodes(row, 'c')) {
      final ref = RegExp(r'^([A-Z]{1,2})([1-9]\d*)$').firstMatch(c.getAttribute('r') ?? '');
      if (ref == null || ref[2] != '$index' || ++seen > 50000) _invalid();
      final column = ref[1]!.codeUnits.fold<int>(0, (n, code) => 26 * n + code - 64) - 1;
      if (column >= _maxCols || column < cells.length) _invalid();
      while (cells.length < column) {
        cells.add(const _Cell(''));
      }
      final type = c.getAttribute('t') ?? 'n';
      var value = _nodes(c, 'v').firstOrNull?.innerText ?? '';
      var format = '';
      if (type == 'inlineStr') {
        value = _text(c);
      } else if (type == 's') {
        value = strings[int.parse(value)];
      } else if (type == 'n' && value.isNotEmpty) {
        final style = int.parse(c.getAttribute('s') ?? '0');
        final fmt = xfs.isEmpty && style == 0 ? '0' : xfs[style].getAttribute('numFmtId') ?? '0';
        final code = int.parse(fmt);
        if (code == 9 || code == 10) {
          format = '%';
        } else if ((code >= 14 && code <= 22) || (code >= 27 && code <= 36) ||
            (code >= 45 && code <= 47) || (code >= 50 && code <= 58)) {
          format = 'date';
        } else {
          format = formats[fmt] ?? (['0', '1', '49'].contains(fmt) ? '' : '?');
        }
      } else if (type == 'd') {
        value = value.replaceFirst(RegExp(r'T00:00:00(?:\.0+)?Z?$'), '');
      } else if (type != 'str' && type != 'n') {
        _at(index, '請移除工作表中的錯誤值或不支援的格式。');
      }
      chars += value.length;
      if (chars > 2000000) _error('明細太長，請只保留日期、單號和金額。');
      cells.add(_Cell(value.trim(), numeric: type == 'n', numberFormat: format));
    }
    if (cells.every((c) => c.text.isEmpty)) continue;
    if (rows.isNotEmpty) {
      final width = rows.first.cells.length;
      if (cells.skip(width).any((c) => c.text.isNotEmpty)) _at(index, '欄數超過表頭。');
      while (cells.length < width) {
        cells.add(const _Cell(''));
      }
      cells.length = width;
    }
    rows.add((row: index, cells: cells));
    if (rows.length > _maxLines + 1) _tooMany();
  }
  return (rows: rows, date1904: date1904);
}
