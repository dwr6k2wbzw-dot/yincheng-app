import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/services/export_bundle.dart';

void main() {
  test('全部打包：說明檔在最前面、中文檔名、內容原封不動', () {
    final a = Uint8List.fromList([1, 2, 3]);
    final b = Uint8List.fromList(List.filled(5000, 7));
    final readme = exportZipReadme(
      storeName: '示範酒吧',
      included: ['每日營收（3 天）：示範酒吧_每日營收.xlsx'],
      skipped: ['全部訂位：還沒有資料'],
      elsewhere: ['薪資表：班表 → 薪資 → 匯出薪資表'],
      now: DateTime(2026, 12, 6, 14, 5),
    );
    final zip =
        buildExportZip({'示範酒吧_每日營收.xlsx': a, '班表.xlsx': b}, readme: readme);
    final arc = ZipDecoder().decodeBytes(zip);
    expect(arc.files.map((f) => f.name).toList(),
        ['說明.txt', '示範酒吧_每日營收.xlsx', '班表.xlsx']);
    expect(arc.findFile('示範酒吧_每日營收.xlsx')!.content, a);
    expect(arc.findFile('班表.xlsx')!.content, b);
    final text = arc.findFile('說明.txt')!.content as List<int>;
    expect(text.take(3).toList(), [0xEF, 0xBB, 0xBF]); // 記事本不亂碼
    final s = utf8.decode(text.skip(3).toList());
    expect(s, contains('示範酒吧 全部資料'));
    expect(s, contains('2026/12/6 14:05'));
    expect(s, contains('・每日營收（3 天）'));
    expect(s, contains('沒有放進來的：\n・全部訂位：還沒有資料'));
    expect(s, contains('薪資表：班表 → 薪資 → 匯出薪資表'));
  });

  test('沒有跳過的就不寫那一段', () {
    final s = exportZipReadme(
        storeName: 'A',
        included: ['x'],
        skipped: const [],
        elsewhere: const []);
    expect(s, isNot(contains('沒有放進來的')));
    expect(s, isNot(contains('各自那一頁')));
  });

  test('檔名帶店名和日期', () {
    expect(exportZipName('示範酒吧', now: DateTime(2026, 12, 6)),
        '示範酒吧_全部資料_20261206.zip');
  });
}
