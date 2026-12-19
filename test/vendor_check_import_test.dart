import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/vendor_check.dart';
import 'package:yincheng_ops/data/vendor_check_import.dart';

final _month = DateTime(2026, 11);

VendorCheckTable _csv(String text) =>
    readVendorCheckTable('對帳單.CSV', Uint8List.fromList(utf8.encode(text)));

List<VendorCheckLine> _read(VendorCheckTable t) =>
    t.lines(_month, date: t.dateColumn!, number: t.numberColumn ?? -1, amount: t.amountColumn!);

Uint8List _book({
  String sheetExtra = '',
  String rowExtra = '',
  String cellExtra = '',
  String bookExtra = '',
  bool date1904 = false,
  String format = '000000',
}) {
  final zip = Archive();
  void add(String path, String value) {
    final bytes = utf8.encode(value);
    zip.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  final serial = DateTime.utc(2026, 11, 3)
      .difference(date1904 ? DateTime.utc(1904) : DateTime.utc(1899, 12, 30)).inDays;
  add('xl/workbook.xml',
      '<workbook xmlns:r="urn:r"><workbookPr date1904="${date1904 ? 1 : 0}"/>'
      '<sheets><sheet r:id="s1" name="月結"/>$bookExtra</sheets></workbook>');
  add('xl/_rels/workbook.xml.rels',
      '<Relationships><Relationship Id="s1" Target="/xl/worksheets/sheet1.xml"/></Relationships>');
  add('xl/sharedStrings.xml',
      '<sst><si><t>單號</t></si><si><t>金額</t></si></sst>');
  add('xl/styles.xml',
      '<styleSheet><numFmts><numFmt numFmtId="164" formatCode="$format"/></numFmts>'
      '<cellXfs><xf numFmtId="0"/><xf numFmtId="164"/></cellXfs></styleSheet>');
  add('xl/worksheets/sheet1.xml',
      '<worksheet><sheetData><row r="1">'
      '<c r="A1" t="inlineStr"><is><t>日期</t></is></c>'
      '<c r="B1" t="s"><v>0</v></c><c r="C1" t="s"><v>1</v></c></row>'
      '<row r="4" $rowExtra><c r="A4"><v>$serial</v></c>'
      '<c r="B4" s="1"><v>123</v></c>'
      '<c r="C4">$cellExtra<v>-12.03</v></c></row></sheetData>$sheetExtra</worksheet>');
  return Uint8List.fromList(ZipEncoder().encode(zip)!);
}

void main() {
  test('CSV 保留前導零和原始列號，日期支援民國、退貨及精確金額', () {
    final t = _csv('\ufeff金額,銷貨單號,日期,說明\r\n'
        '"1,234.56",0000123,民國 115/11/1,"開頭""引號\n續行"\r\n'
        '\r\n(12.03),待補-123,20261102,退貨\r\n');
    final rows = _read(t);
    expect(rows.length, 2);
    expect(rows.first.toJson(), {'row': 2, 'number': '0000123', 'date': '2026-11-01', 'cents': 123456});
    expect(rows.last.toJson(), {'row': 5, 'number': '', 'date': '2026-11-02', 'cents': -1203});
    expect(t.fingerprint, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(t.payload(rows).keys, unorderedEquals(['filename', 'fingerprint', 'lines']));
    expect(VendorCheckStatement.fromJson(t.payload(rows)).lines.last.row, 5);
  });

  test('表頭重複需手動指定，沒有單號則保留空白', () {
    final t = _csv('金額,交易日期,金額\n10,2026年11月3日,20');
    expect(t.amountColumn, isNull);
    expect(t.numberColumn, isNull);
    final l = t.lines(_month, date: 1, number: -1, amount: 2).single;
    expect(l.number, isEmpty);
    expect(l.cents, 2000);
    expect(() => t.lines(_month, date: 1, number: 2, amount: 2), throwsFormatException);
    expect(() => _csv('2026/11/2,100\n2026/11/3,200')
        .lines(_month, date: 0, number: -1, amount: 1), throwsFormatException);
  });

  test('檔案重選保留相同指紋，更正明細則不同', () {
    const s = '日期,單號,金額\n2026/11/1,01,123';
    final t = _csv(s);
    expect(_csv(s).fingerprint, t.fingerprint);
    expect(_csv('${s}4').fingerprint, isNot(t.fingerprint));
  });

  test('跨月、錯日期、小計、公式、壞掉的字元或 CSV 一律整批阻擋', () {
    for (final bad in [
      '2026/10/31,A,10', '2026/11/31,A,10', '2026/11/1,A,12.345',
      '2026/11/1,A,1,000', '2026/11/1,小計,200', '2026/11/1,上期餘款,200',
      '2026/11/1,=1+1,10', '2026/11/1,"A"x,10', '2026/11/1,"A,10',
      '2026/11/1,A,10000000000',
    ]) {
      expect(() => _read(_csv('日期,銷貨單號,金額\n20261101,001,25\n$bad')),
          throwsFormatException, reason: bad);
    }
    expect(() => _read(_csv('日期,單號,金額,運費\n2026/11/1,01,200,15')), throwsFormatException);
    expect(() => readVendorCheckTable('a.csv', Uint8List.fromList([0xff])), throwsFormatException);
  });

  for (final old in [false, true]) {
    test('Excel 日期基準 1904=$old，保留自訂前導零、列號與負數分', () {
      final t = readVendorCheckTable('明細.xlsx', _book(date1904: old));
      expect(_read(t).single.toJson(),
          {'row': 4, 'number': '000123', 'date': '2026-11-03', 'cents': -1203});
    });
  }

  test('Excel 實際編碼的文字單號與不同欄序', () {
    final excel = Excel.createExcel();
    final sh = excel['Sheet1'];
    sh.appendRow([TextCellValue('單號'), TextCellValue('日期'), TextCellValue('金額')]);
    sh.appendRow([TextCellValue('00083'), TextCellValue('2026/11/19'), IntCellValue(500)]);
    final t = readVendorCheckTable('明細.xlsx', Uint8List.fromList(excel.encode()!));
    expect(_read(t).single.number, '00083');
    expect(_read(t).single.cents, 50000);
  });

  test('Excel 加密或損壞、多工作表、隱藏、合併、公式與不確定單號皆拒絕', () {
    for (final bytes in [
      Uint8List.fromList([1, 2, 3]),
      _book(rowExtra: 'hidden="true"'),
      _book(sheetExtra: '<cols><col hidden="1"/></cols>'),
      _book(cellExtra: '<f>1+2</f>'),
      _book(sheetExtra: '<mergeCells><mergeCell ref="A3:B3"/></mergeCells>'),
      _book(bookExtra: '<sheet r:id="s2" name="第二張"/>'),
      _book(format: '0.00'),
    ]) {
      expect(() => _read(readVendorCheckTable('a.xlsx', bytes)), throwsFormatException);
    }
  });
}
