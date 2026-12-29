// 2026-12-22 產品改名：「掌櫃」→「掌燈」、「小掌櫃」→「小燈」。畫面、頁面上不能再出現舊名字（註解是當時的紀錄，不管）
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 這幾個地方本來就要寫舊名字：改名的說明、搜尋舊名字、條款寫「原名」
const _allowed = {
  'lib/data/help_topics.dart',
  'tool/legal/terms.html',
  'tool/legal/privacy.html',
  'tool/legal/dpa.html',
  'tool/legal/community.html',
  // 以前的版本：全文留著，不能改字
  'tool/legal/terms_2026-12-10.html',
  'tool/legal/privacy_2026-12-10.html',
  'tool/legal/dpa_2026-12-10.html',
  'tool/legal/community_2026-12-23.html',
};

Iterable<File> _files(String dir, List<String> ext) => Directory(dir)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => ext.any(f.path.endsWith) && !_allowed.contains(f.path.replaceAll('\\', '/')));

/// 去掉註解：整行的註解，和行尾「空白＋//」後面的字（網址的 :// 前面沒有空白，不會切到）
String _code(String line) {
  final t = line.trimLeft();
  if (t.startsWith('//') || t.startsWith('#') || t.startsWith('*') || t.startsWith('/*') || t.startsWith('<!--')) return '';
  final i = line.indexOf(RegExp(r'\s//'));
  return i < 0 ? line : line.substring(0, i);
}

void main() {
  test('App 和對外頁面都用新名字', () {
    final hits = <String>[];
    for (final f in [
      ..._files('lib', ['.dart']),
      for (final d in ['book', 'call', 'connect', 'legal', 'order', 'seo']) ..._files('tool/$d', ['.html', '.js', '.webmanifest']),
    ]) {
      for (final (i, line) in f.readAsLinesSync().indexed) {
        final code = _code(line);
        if (code.contains('掌櫃') || code.contains('Zhanggui') && f.path.startsWith('tool')) hits.add('${f.path}:${i + 1}  ${line.trim()}');
      }
    }
    expect(hits, isEmpty, reason: '舊名字「掌櫃」要改成「掌燈」（小掌櫃 → 小燈）：\n${hits.join('\n')}');
  });
}
