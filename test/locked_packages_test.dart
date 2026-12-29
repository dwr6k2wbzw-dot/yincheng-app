// 外部套件一律照 pubspec.lock 鎖定的版本裝（資安檢查 2026-12-22）。漏一個地方，那裡就會自己拿當天最新的：
// 2026-12-29 發現發佈、檢查、預覽一直都是這樣，因為 flutter create（產生 web/）會自己寫一份新的 pubspec.lock 蓋掉
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _install = 'flutter pub get --enforce-lockfile';

/// 一個流程檔（或腳本）裡，套件會自己換版本、或對不上也不會停的地方；空的＝沒有問題。
/// 流程檔一個工作（jobs 底下那一層）一個工作看：每個工作都是全新的機器，要自己核對一次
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
    final steps = <List<String>>[[]];
    for (final line in job) {
      if (RegExp(r'^      - ').hasMatch(line)) steps.add([]);
      steps.last.add(line);
    }
    var installed = false; // 這個工作核對過了沒
    var dirty = false; // 產生過 web/，鎖定檔還沒還原
    for (final step in steps) {
      // 這一步沒過也照跑，或不一定會跑
      final soft = step.any((l) =>
          RegExp(r'^\s+(- )?(continue-on-error:|if:|shell:.*\{0\})')
              .hasMatch(l));
      var unsafe = soft;
      for (final raw in step) {
        final line = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (RegExp(r'\bset \+(\w*e|o errexit)').hasMatch(line)) unsafe = true;
        if (RegExp(r'\bset -\w*e').hasMatch(line)) unsafe = soft;
        final made = line.indexOf('flutter create');
        if (made >= 0) dirty = true;
        if (RegExp(r'(git checkout -- |cp "\$lock" )pubspec\.lock')
            .hasMatch(line.substring(made < 0 ? 0 : made))) {
          dirty = false;
        }
        // 把合規的那一種拿掉，剩下的都是會自己換版本的
        if (RegExp(r'\b(pub|packages) (get|upgrade|add|downgrade)\b')
            .hasMatch(line.replaceAll(_install, ''))) {
          gaps.add('裝套件沒有核對鎖定檔：$line');
        }
        final check = line.contains(_install);
        final use = RegExp(
                r'\bflutter (build|test|analyze|run|drive)\b|tool/build_demo\.sh')
            .hasMatch(line);
        if (dirty && (check || use)) {
          gaps.add('產生 web/ 之後沒有還原鎖定檔就往下做：$line');
          dirty = false; // 說一次就好
        }
        if (check) {
          // 只認這一種寫法：前後接了別的（|| true、&& …、| tee、if …），沒過就不一定會停
          final alone = RegExp('^(- )?(run: )?$_install( ?> ?/dev/null)?\$')
              .hasMatch(line);
          if (unsafe || !alone) gaps.add('核對沒過也會繼續，或不一定會核對：$line');
          installed = true;
        } else if (!installed && use) {
          gaps.add('還沒核對鎖定檔就用套件：$line');
          installed = true; // 同一個工作說一次就好
        }
      }
    }
    if (dirty) gaps.add('產生 web/ 之後沒有還原鎖定檔');
    // 不管後面用什麼去跑（日期預演是用 Python 叫 flutter test）：裝了 Flutter 就要核對
    if (!installed && job.any((l) => l.contains('flutter-action'))) {
      gaps.add('這個工作裝了 Flutter，卻沒有核對鎖定檔：${job.first.trim()}');
    }
  }
  return gaps;
}

void main() {
  final files = [
    for (final dir in ['.github', 'tool'])
      for (final f
          in Directory(dir).listSync(recursive: true).whereType<File>())
        if (RegExp(r'\.(ya?ml|sh)$').hasMatch(f.path) &&
            // build_demo.sh 只由流程呼叫，流程在叫它之前要先核對好（lockGaps 會看）
            !f.path.endsWith('build_demo.sh'))
          f
  ];

  test('發佈、檢查、預覽都照鎖定檔裝套件，對不上就停', () {
    expect({
      for (final f in files)
        if (lockGaps(f.readAsStringSync()) case final gaps when gaps.isNotEmpty)
          f.path: gaps
    }, isEmpty);
  });

  test('真的流程檔裡，核對、還原鎖定檔隨便少一行都抓得到（GPT 複驗 SP30）', () {
    var tried = 0;
    for (final f in files) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        if (line.trimLeft().startsWith('#')) continue;
        for (final less in [
          if (line.contains(_install) ||
              line.trim() == r'cp "$lock" pubspec.lock')
            '',
          if (line.contains(' git checkout -- pubspec.lock;'))
            line.replaceFirst(' git checkout -- pubspec.lock;', ''),
        ]) {
          tried++;
          expect(lockGaps(([...lines]..[i] = less).join('\n')), isNotEmpty,
              reason: '${f.path} 第 ${i + 1} 行：$line');
        }
      }
    }
    expect(tried, greaterThan(14), reason: '檔案搬走了或換了寫法，這支檢查要跟著改');
  });

  test('這支檢查抓得到漏掉的寫法（GPT 驗收 SP29-04、06，複驗 SP30）', () {
    const ok = '''
jobs:
  build:
    steps:
      - uses: subosito/flutter-action@x
      - name: 建置
        run: |
          if [ ! -d web ]; then flutter create --platforms web .; git checkout -- pubspec.lock; fi
          flutter pub get --enforce-lockfile > /dev/null
          set +e
          flutter build web
''';
    expect(lockGaps(ok), isEmpty);
    const line = '          flutter pub get --enforce-lockfile > /dev/null\n';
    String swap(String to) => ok.replaceFirst(line, '          $to\n');
    for (final (why, bad) in [
      ('整行刪掉', ok.replaceFirst(line, '')),
      ('沒過也繼續', ok.replaceFirst('> /dev/null', '|| true')),
      ('後面接 &&：沒過會跳過這一行，往下照做', swap('$_install && echo ok')),
      ('後面接管線：看的是管線最後那個', swap('$_install | tail -3')),
      ('包在 if 裡', swap('if $_install; then echo ok; fi')),
      ('多一格空白、沒有核對', swap('flutter  pub get')),
      ('換一個指令', swap('dart pub get')),
      ('同一行又裝一次', ok.replaceFirst('> /dev/null', '&& flutter pub get')),
      ('舊寫法', swap('flutter packages get')),
      ('先建置才核對', ok.replaceFirst(line, '          flutter build web\n$line')),
      ('前面先說失敗也照跑', ok.replaceFirst(line, '          set +e\n$line')),
      ('失敗也照跑的另一種寫法', ok.replaceFirst(line, '          set +ex\n$line')),
      ('整步失敗也算過', '$ok        continue-on-error: true\n'),
      (
        '這一步不一定會跑',
        ok.replaceFirst('        run:', '        if: inputs.x\n        run:')
      ),
      (
        '換一種沒有 -e 的 shell',
        ok.replaceFirst('        run:', '        shell: bash {0}\n        run:')
      ),
      ('順手升級', '$ok          flutter pub upgrade\n'),
      ('產生 web/ 沒有還原', ok.replaceFirst(' git checkout -- pubspec.lock;', '')),
      (
        '核對完才還原',
        ok
            .replaceFirst(' git checkout -- pubspec.lock;', '')
            .replaceFirst(line, '$line          git checkout -- pubspec.lock\n')
      ),
      (
        '多一個工作忘了核對',
        '$ok  shots:\n    steps:\n      - run: tool/build_demo.sh\n'
      ),
      (
        '多一個工作忘了核對，而且是用別的程式去跑測試（日期預演）',
        '$ok  rehearse:\n    steps:\n      - uses: subosito/flutter-action@x\n'
            '      - run: python3 tool/date_check/run.py\n'
      ),
    ]) {
      expect(bad, isNot(ok), reason: why);
      expect(lockGaps(bad), isNotEmpty, reason: why);
    }
  });
}
