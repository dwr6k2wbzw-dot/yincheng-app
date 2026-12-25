// 讀 .xlsx（測試報告 B-19、C-11、D-13）：別的系統匯出的檔案，寫法跟 Excel 存的不太一樣也要讀得進來；真的讀不懂講中文
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/booking_import.dart';
import 'package:yincheng_ops/services/reservation_xlsx.dart';
import 'package:yincheng_ops/services/xlsx_cells.dart';

const _main = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const _r = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

Uint8List _zip(Map<String, String> files, {List<String> folders = const []}) {
  final a = Archive();
  for (final f in folders) {
    a.addFile(ArchiveFile(f, 0, const <int>[])..isFile = false);
  }
  for (final e in files.entries) {
    final b = utf8.encode(e.value);
    a.addFile(ArchiveFile(e.key, b.length, b));
  }
  return Uint8List.fromList(ZipEncoder().encode(a)!);
}

/// 一個工作表的檔案；[target]＝連到工作表那一行怎麼寫
Uint8List _book(String rows, {String target = 'worksheets/sheet1.xml', String? strings, String? styles, String workbookPr = '', String after = '', List<String> folders = const []}) =>
    _zip({
      'xl/workbook.xml': '<?xml version="1.0"?><workbook xmlns="$_main" xmlns:r="$_r">$workbookPr<sheets><sheet name="訂位 &amp; 其他" sheetId="1" r:id="rId1"/></sheets></workbook>',
      'xl/_rels/workbook.xml.rels': '<Relationships><Relationship Id="rId1" Type="$_r/worksheet" Target="$target"/>'
          '${strings == null ? '' : '<Relationship Id="rId2" Type="$_r/sharedStrings" Target="/xl/sharedStrings.xml"/>'}'
          '${styles == null ? '' : '<Relationship Id="rId3" Type="$_r/styles" Target="/xl/styles.xml"/>'}</Relationships>',
      'xl/worksheets/sheet1.xml': '<worksheet xmlns="$_main"><sheetData>$rows</sheetData>$after</worksheet>',
      if (strings != null) 'xl/sharedStrings.xml': '<sst xmlns="$_main">$strings</sst>',
      if (styles != null) 'xl/styles.xml': '<styleSheet xmlns="$_main">$styles</styleSheet>',
    }, folders: folders);

String _s(String ref, String text) => '<c r="$ref" t="inlineStr"><is><t>$text</t></is></c>';
List<List<String>> _rows(Uint8List b, {bool fullTime = false}) => readXlsxSheets(b, fullTime: fullTime).single.rows;
final _says = (String m) => throwsA(isA<FormatException>().having((e) => e.message, 'message', m));

void main() {
  final head = '<row r="1">${_s('A1', '日期')}${_s('B1', '時間')}${_s('C1', '人數')}${_s('D1', '姓名')}</row>'
      '<row r="2">${_s('A2', '2026-12-24')}${_s('B2', '19:30')}<c r="C2"><v>4</v></c>${_s('D2', '王 先生')}</row>';

  test('工作表位置寫絕對路徑（很多網站後台、Python 匯出的都這樣）、沒有樣式檔、壓縮檔有資料夾項目：讀得進來', () {
    for (final t in ['/xl/worksheets/sheet1.xml', 'worksheets/sheet1.xml', './worksheets/sheet1.xml', '../xl/worksheets/sheet1.xml']) {
      final x = readXlsxCells(_book(head, target: t, folders: ['xl/', 'xl/worksheets/']));
      final r = readImportTable(x.cells).rows.single;
      expect([x.problem, r.date, r.time, r.party, r.name], [null, '2026-12-24', '19:30', '4', '王 先生'], reason: t);
    }
    expect(readXlsxSheets(_book(head)).single.name, '訂位 & 其他');
  });

  test('標籤帶 x: 前綴、路徑用反斜線、檔名大小寫不同（.NET 系統匯出的）', () {
    final b = _zip({
      '_rels/.rels': '<Relationships><Relationship Id="R1" Type="$_r/officeDocument" Target="/xl/Workbook.xml"/></Relationships>',
      r'xl\workbook.xml': '\u{FEFF}<?xml version="1.0"?><x:workbook xmlns:x="$_main" xmlns:rel="$_r"><x:sheets><x:sheet name="A" sheetId="1" rel:id="Rab12"/></x:sheets></x:workbook>',
      'xl/_rels/workbook.xml.rels': '<Relationships><Relationship Id="Rab12" Type="$_r/worksheet" Target="/xl/worksheets/Sheet1.xml"/></Relationships>',
      'xl/worksheets/sheet1.xml': '<x:worksheet xmlns:x="$_main"><x:sheetData><x:row r="1"><x:c r="A1" t="str"><x:v>日期</x:v></x:c><x:c r="B1" t="inlineStr"><x:is><x:t>姓名</x:t></x:is></x:c></x:row></x:sheetData></x:worksheet>',
    });
    expect(_rows(b), [['日期', '姓名']]);
  });

  test('格子、列沒寫位置：照順序排，不會默默少幾列', () {
    expect(_rows(_book('<row><c t="inlineStr"><is><t>日期</t></is></c><c t="inlineStr"><is><t>姓名</t></is></c></row><row/><row><c><v>1</v></c><c><v>2.50</v></c></row>')),
        [['日期', '姓名'], ['', ''], ['1', '2.5']]);
    // 有寫位置的：中間空的欄、列照原來的位置
    expect(_rows(_book('<row r="1">${_s('B1', 'x')}</row><row r="3">${_s('D3', 'y')}</row>')), [['', 'x', '', ''], ['', '', '', ''], ['', '', '', 'y']]);
  });

  test('共用文字：一格分好幾段的接起來、注音不算、跳脫字元還原；代號對不到就空白', () {
    final b = _book('<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>2</v></c><c r="D1" t="s"><v>9</v></c><c r="E1"><v>7</v></c></row>',
        strings: '<si><r><t>王</t></r><r><t xml:space="preserve"> 先生</t></r><rPh sb="0" eb="1"><t>ㄨㄤˊ</t></rPh></si><si/><si><t>A &amp; B_x000D_</t></si>');
    expect(_rows(b), [['王 先生', '', 'A & B', '', '7']]);
  });

  group('日期、時間、數字', () {
    // 0 一般、1 內建日期、2 台灣版 Excel 的日期（27～36）、3 自訂日期、4 自訂時間、5 紅字金額、6 台幣、7 累計時數、8 大寫、9 百分比
    const styles = '<numFmts><numFmt numFmtId="164" formatCode="[\$-404]e/m/d;@"/><numFmt numFmtId="165" formatCode="h:mm&quot;分&quot;"/>'
        '<numFmt numFmtId="166" formatCode="[Red]#,##0"/><numFmt numFmtId="60" formatCode="&quot;NT\$ &quot;#,##0_ ;[Red]\\-#,##0"/><numFmt numFmtId="167" formatCode="[h]:mm"/>'
        '<numFmt numFmtId="168" formatCode="YYYY/MM/DD HH:MM:SS"/><numFmt numFmtId="169" formatCode="General"/></numFmts>'
        '<cellStyleXfs><xf numFmtId="14"/></cellStyleXfs>'
        '<cellXfs><xf numFmtId="0"/><xf numFmtId="14"/><xf numFmtId="30"/><xf numFmtId="164"/><xf numFmtId="165"/><xf numFmtId="166"/><xf numFmtId="60"/><xf numFmtId="167"/><xf numFmtId="168"/><xf numFmtId="169"/></cellXfs>';
    String one(int s, String v, {bool fullTime = false, String pr = ''}) => _rows(_book('<row r="1"><c r="A1" s="$s"><v>$v</v></c></row>', styles: styles, workbookPr: pr), fullTime: fullTime).single.single;

    test('日期格換成 2026-12-24，不是一串天數', () {
      expect([for (final s in [1, 2, 3, 8]) one(s, '46380')], List.filled(4, '2026-12-24'));
      expect([one(8, '46380.8125'), one(4, '0.8125'), one(7, '0.5')], ['2026-12-24 19:30', '19:30', '12:00']);
      expect(one(8, '46380.812499999'), '2026-12-24 19:30', reason: '存的小數差一點點，不會變成 19:29');
      expect(one(1, '44918', pr: '<workbookPr date1904="1"/>'), '2026-12-24', reason: '舊的 Mac Excel 從 1904 年算');
    });
    test('要秒數的（iCHEF 關帳時間）一律寫到秒', () {
      expect([one(1, '46380', fullTime: true), one(8, '46380.8125', fullTime: true)], ['2026-12-24 00:00:00', '2026-12-24 19:30:00']);
    });
    test('金額不會被當成日期：紅字、台幣、一般', () {
      expect([one(5, '46380'), one(6, '1200'), one(0, '1200.0'), one(9, '3'), one(0, '1.5E3'), one(0, '0912345678901234')], ['46380', '1200', '1200', '3', '1500', '0912345678901234']);
    });
    test('直接存日期文字的（t="d"）、是非', () {
      expect(
          _rows(_book('<row r="1"><c r="A1" t="d"><v>2026-12-24T19:30:00</v></c><c r="B1" t="d"><v>2026-12-24</v></c><c r="C1" t="b"><v>1</v></c></row>')), [['2026-12-24 19:30', '2026-12-24', 'true']]);
    });
  });

  test('合併的格子只算左上角那一格', () {
    final b = _book('<row r="1">${_s('A1', '標題')}${_s('B1', '舊的')}${_s('C1', 'x')}</row><row r="2">${_s('A2', '舊的')}${_s('C2', 'y')}</row>',
        after: '<mergeCells><mergeCell ref="A1:B2"/></mergeCells>');
    expect(_rows(b), [['標題', '', 'x'], ['', '', 'y']]);
  });

  test('公式沒存結果、算出來是錯誤：說是哪一格；文字公式有結果照用', () {
    String? problem(String cell) => readXlsxSheets(_book('<row r="1">${_s('A1', 'a')}$cell</row>')).single.problem;
    expect(problem('<c r="C1"><f>1+1</f></c>'), '第 1 列 C 欄是公式，請先複製後「貼上值」再匯入');
    expect(problem('<c r="C1" t="e"><f>1/0</f><v>#DIV/0!</v></c>'), '第 1 列 C 欄是錯誤（#DIV/0!），請改好或清空再匯入');
    expect(problem('<c r="C1" t="str"><f>"a"&amp;"b"</f><v>ab</v></c>'), isNull);
    expect(problem('<c r="C1"><f>1+1</f><v>2</v></c>'), isNull);
  });

  test('讀不懂的檔案講中文，不會跳英文錯誤', () {
    expect(() => readXlsxCells(Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 1, 2, 3])), _says(xlsxNotXlsx)); // 舊的 .xls、有密碼的
    expect(() => readXlsxCells(Uint8List.fromList(utf8.encode('<html><table></table></html>'))), _says(xlsxNotXlsx));
    expect(() => readXlsxCells(Uint8List(0)), _says(xlsxNotXlsx));
    expect(() => readXlsxCells(_zip({'a.txt': 'x'})), _says(xlsxUnreadable));
    expect(() => readXlsxCells(Uint8List.fromList([0x50, 0x4B, 3, 4, 0, 0, 0])), _says(xlsxUnreadable)); // 沒下載完的檔案
    expect(() => readXlsxCells(_zip({'xl/workbook.xml': '<workbook><sheets>', 'xl/worksheets/sheet1.xml': '<oops'})), _says(xlsxUnreadable));
  });
}
