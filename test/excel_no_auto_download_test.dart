import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// excel 套件的 save() 在網頁會自己下載一份 FlutterExcel.xlsx，
/// 匯出一律用 encode() 拿到內容、再由 App 自己下載（只下載一個檔）。
void main() {
  test('匯出 Excel 不用 save()（網頁會多下載一個 FlutterExcel.xlsx）', () {
    final hits = <String>[];
    final pattern = RegExp(r'\b\w*[eE]xcel\w*\s*\.\s*save\s*\(');
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (pattern.hasMatch(lines[i])) hits.add('${f.path}:${i + 1}');
      }
    }
    expect(hits, isEmpty);
  });
}
