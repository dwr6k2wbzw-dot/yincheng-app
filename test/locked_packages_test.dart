// 外部套件一律照 pubspec.lock 鎖定的版本裝（資安檢查 2026-12-22）。漏一個地方，那裡就會自己拿當天最新的：
// 2026-12-29 發現發佈、檢查、預覽一直都是這樣，因為 flutter create（產生 web/）會自己寫一份新的 pubspec.lock 蓋掉
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final lines = [
    for (final dir in ['.github/workflows', 'tool'])
      for (final f
          in Directory(dir).listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.yml') || f.path.endsWith('.sh'))
          for (final (i, line) in f.readAsLinesSync().indexed)
            if (!line.trimLeft().startsWith('#'))
              (where: '${f.path}:${i + 1}', line: line),
  ];
  // 有寫 [what] 的那幾行裡，不合 [rule] 的在哪裡
  List<String> wrong(String what, RegExp rule) {
    final all = lines.where((l) => l.line.contains(what)).toList();
    expect(all, isNotEmpty, reason: '一行都沒找到「$what」：檔案搬走了，這支檢查要跟著改');
    return [
      for (final l in all)
        if (!rule.hasMatch(l.line)) l.where
    ];
  }

  test('產生 web/ 之後馬上把鎖定檔還原', () {
    expect(
        wrong('flutter create',
            RegExp(r'flutter create [^;]*; git checkout -- pubspec\.lock;')),
        isEmpty);
  });

  test('裝套件一定帶 --enforce-lockfile：跟鎖定檔對不上就停下來，不會自己換版本', () {
    expect(
        wrong('flutter pub get', RegExp(r'flutter pub get --enforce-lockfile')),
        isEmpty);
    expect([
      for (final l in lines)
        if (RegExp(r'pub (upgrade|add|downgrade)\b').hasMatch(l.line)) l.where
    ], isEmpty);
  });
}
