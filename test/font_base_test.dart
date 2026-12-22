import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 按鈕、標籤、選單的文字樣式會整個換掉主題的樣式，不是合併：沒帶字型家族時，Google 字型還沒下載完
/// 那幾個字就是空白（驗收 2026-12-22：總覽的按鈕、盤點的「開瓶剩幾成」、商圈的分頁）。
/// 這裡直接看程式：這幾個參數要用 AppFont.base.copyWith(…)，不能是空的 TextStyle(…)
void main() {
  final bare = RegExp(
      r'\b(labelStyle|unselectedLabelStyle|secondaryLabelStyle|labelTextStyle|textStyle|contentTextStyle|titleTextStyle|extendedTextStyle)'
      r'\s*:\s*(const\s+)?TextStyle\(');

  test('按鈕、標籤、提示條的文字樣式都有帶字型', () {
    final bad = <String>[];
    for (final f
        in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final text = f.readAsStringSync();
      for (final m in bare.allMatches(text)) {
        bad.add(
            '${f.path}:${'\n'.allMatches(text.substring(0, m.start)).length + 1} ${m[1]}');
      }
      // 先放進變數再給按鈕用的（例如看單的「完成」）：那個變數也不能是空的 TextStyle(…)
      for (final m in RegExp(r'\btextStyle\s*:\s*([a-z_]\w*)\b(?!\s*[.(])')
          .allMatches(text)) {
        final name = m[1]!;
        if (RegExp('\\b$name\\s*=\\s*(const\\s+)?TextStyle\\(').hasMatch(text)) {
          bad.add(
              '${f.path}:${'\n'.allMatches(text.substring(0, m.start)).length + 1} textStyle: $name');
        }
      }
    }
    expect(bad, isEmpty, reason: '改成 AppFont.base.copyWith(…)，不然字型還沒下載完會空白');
  });

  test('下拉選單自己設的樣式也有帶字型', () {
    final bad = <String>[];
    for (final f
        in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final text = f.readAsStringSync();
      for (final m in RegExp(r'\bDropdownButton(FormField)?(<[^>(]*>)?\(')
          .allMatches(text)) {
        // 只看這個下拉選單自己的參數（最外層），選項裡面 Text 的樣式會跟外層合併，不用管
        var depth = 1;
        final top = StringBuffer();
        for (var i = m.end; i < text.length && depth > 0; i++) {
          final c = text[i];
          if ('([{'.contains(c)) depth++;
          if (')]}'.contains(c)) depth--;
          if (depth == 1 || (depth == 2 && '([{'.contains(c))) top.write(c);
        }
        for (final s
            in RegExp(r'\bstyle\s*:([^,]*)').allMatches(top.toString())) {
          if (s[1]!.contains('TextStyle(')) {
            bad.add(
                '${f.path}:${'\n'.allMatches(text.substring(0, m.start)).length + 1}');
          }
        }
      }
    }
    expect(bad, isEmpty, reason: '改成 AppFont.base.copyWith(…)，不然字型還沒下載完會空白');
  });
}
