import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 跟資料庫要清單時，排序沒寫方向＝**由大到小**（postgrest 套件的預設，跟資料庫、跟一般想的相反）。
/// 測試報告 2026-12-23 F-05：進貨類別、桌號、班別整個倒過來，就是 72 個地方沒寫。
/// 這裡直接看程式：每一個 .order(…) 都要寫 ascending。
void main() {
  test('每一個排序都有寫由小到大還是由大到小', () {
    final bad = <String>[];
    var seen = 0;
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final text = f.readAsStringSync();
      for (final m in '.order('.allMatches(text)) {
        seen++;
        // 找到對應的右括號
        var depth = 1, i = m.end;
        while (i < text.length && depth > 0) {
          if (text[i] == '(') depth++;
          if (text[i] == ')') depth--;
          i++;
        }
        final args = text.substring(m.end, i - 1);
        if (!RegExp(r'\bascending\s*:').hasMatch(args)) {
          bad.add('${f.path}:${'\n'.allMatches(text.substring(0, m.start)).length + 1} .order($args)');
        }
      }
    }
    expect(seen, greaterThan(50), reason: '沒有掃到排序：檢查這支測試的找法');
    expect(bad, isEmpty, reason: '補上 ascending: true（由小到大）或 false（由大到小）');
  });
}
