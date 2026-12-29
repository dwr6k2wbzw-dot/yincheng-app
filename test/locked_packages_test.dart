// 外部套件一律照 pubspec.lock 鎖定的版本裝（資安檢查 2026-12-22）。漏一個地方，那裡就會自己拿當天最新的：
// 2026-12-29 發現發佈、檢查、預覽一直都是這樣，因為 flutter create（產生 web/）會自己寫一份新的 pubspec.lock 蓋掉
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _install = 'flutter pub get --enforce-lockfile';

/// 一個流程檔（或腳本）裡，套件會自己換版本、或對不上也不會停的地方；空的＝沒有問題。
/// 流程檔一個工作（jobs 底下那一層）一個工作看：每個工作都是全新的機器，要自己裝一次
List<String> lockGaps(String text) {
  final code = [
    for (final line in text.split('\n'))
      if (!line.trimLeft().startsWith('#')) line.trimRight()
  ];
  final start = code.indexOf('jobs:');
  final jobs = <List<String>>[[]];
  for (final line in code.skip(start < 0 ? 0 : start + 1)) {
    if (start >= 0 && RegExp(r'^  [\w-]+:').hasMatch(line)) jobs.add([]);
    jobs.last.add(line);
  }
  final gaps = <String>[];
  for (final job in jobs) {
    var installed = false, unsafe = false; // 這個工作裝好套件了沒；這一步是不是失敗了也照跑
    for (final raw in job) {
      final line = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (RegExp(r'^      - ').hasMatch(raw)) unsafe = false; // 下一步
      if (RegExp(r'\bset \+e\b').hasMatch(line)) unsafe = true;
      if (RegExp(r'\bset -e').hasMatch(line)) unsafe = false;
      if (line.contains('flutter create') &&
          !RegExp(r'flutter create [^;]*; (git checkout -- pubspec\.lock|cp "\$lock" pubspec\.lock);')
              .hasMatch(line)) {
        gaps.add('產生 web/ 之後沒有還原鎖定檔：$line');
      }
      // 把合規的那一種拿掉，剩下的都是會自己換版本的
      final rest = line.replaceAll(_install, '');
      if (RegExp(r'\b(pub|packages) (get|upgrade|add|downgrade)\b')
          .hasMatch(rest)) {
        gaps.add('裝套件沒有核對鎖定檔：$line');
      }
      if (line.contains(_install)) {
        if (unsafe || line.contains('||')) gaps.add('核對沒過也會繼續：$line');
        installed = true;
      } else if (!installed &&
          RegExp(r'\bflutter (build|test|analyze|run|drive)\b|tool/build_demo\.sh')
              .hasMatch(line)) {
        gaps.add('還沒核對鎖定檔就用套件：$line');
        installed = true; // 同一個工作說一次就好
      }
    }
  }
  return gaps;
}

void main() {
  test('發佈、檢查、預覽都照鎖定檔裝套件，對不上就停', () {
    final files = [
      for (final dir in ['.github/workflows', 'tool'])
        for (final f in Directory(dir).listSync(recursive: true).whereType<File>())
          if (RegExp(r'\.(ya?ml|sh)$').hasMatch(f.path)) f
    ];
    expect(files.where((f) => f.readAsStringSync().contains(_install)).length, greaterThan(5),
        reason: '檔案搬走了，這支檢查要跟著改');
    expect({
      for (final f in files)
        // build_demo.sh 只由流程呼叫，流程在叫它之前要先裝好（上面那段會看）
        if (!f.path.endsWith('build_demo.sh') &&
            lockGaps(f.readAsStringSync()).isNotEmpty)
          f.path: lockGaps(f.readAsStringSync())
    }, isEmpty);
  });

  test('這支檢查抓得到漏掉的寫法（GPT 驗收 SP29-04、06）', () {
    const ok = '''
jobs:
  build:
    steps:
      - uses: subosito/flutter-action@x
      - run: |
          if [ ! -d web ]; then flutter create --platforms web .; git checkout -- pubspec.lock; fi
          flutter pub get --enforce-lockfile > /dev/null
          set +e
          flutter build web
''';
    expect(lockGaps(ok), isEmpty);
    const line = '          flutter pub get --enforce-lockfile > /dev/null\n';
    for (final (why, bad) in [
      ('整行刪掉', ok.replaceFirst(line, '')),
      ('沒過也繼續', ok.replaceFirst('> /dev/null', '|| true')),
      ('多一格空白、沒有核對', ok.replaceFirst(line, '          flutter  pub get\n')),
      ('換一個指令', ok.replaceFirst(line, '          dart pub get\n')),
      ('同一行又裝一次', ok.replaceFirst('> /dev/null', '&& flutter pub get')),
      ('舊寫法', ok.replaceFirst(line, '          flutter packages get\n')),
      ('先建置才核對', ok.replaceFirst(line, '          flutter build web\n$line')),
      ('前面先說失敗也照跑', ok.replaceFirst(line, '          set +e\n$line')),
      ('順手升級', '$ok          flutter pub upgrade\n'),
      ('產生 web/ 沒有還原', ok.replaceFirst(' git checkout -- pubspec.lock;', '')),
      (
        '多一個工作忘了核對',
        '$ok  shots:\n    steps:\n      - run: tool/build_demo.sh\n'
      ),
    ]) {
      expect(bad, isNot(ok), reason: why);
      expect(lockGaps(bad), isNotEmpty, reason: why);
    }
  });
}
