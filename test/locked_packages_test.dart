// 外部套件一律照 pubspec.lock 鎖定的版本裝（資安檢查 2026-12-22）。漏一個地方，那裡就會自己拿當天最新的：
// 2026-12-29 發現發佈、檢查、預覽一直都是這樣，因為 flutter create（產生 web/）會自己寫一份新的 pubspec.lock 蓋掉
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _install = 'flutter pub get --enforce-lockfile';
const _create =
    'flutter create --platforms web --project-name yincheng_ops --org tw.yincheng .';
const _back = 'git checkout -- pubspec.lock';

/// 裝好 Flutter 到核對鎖定檔之間，只准有這幾行，一個字都不能差（只有步驟的名字、Flutter 版本可以換）。
/// 不去猜哪一種寫法會跳過核對（加條件、|| true、set +e、先跑測試…每次驗收都找得到新的），多出來的一律算錯；
/// 真的要加一行，先確定它不會用到套件、不會動到鎖定檔、也不會讓核對沒跑，再寫進來
final _before = [
  // 流程檔自己的設定
  'with:', 'env:', 'run: |', 'channel: stable', 'cache: true',
  RegExp(r'flutter-version: "[\d.]+"'), RegExp(r'- name: .*'),
  r'NAME: ${{ steps.name.outputs.name }}',
  // 產生 web/：這一行會自己寫一份新的 pubspec.lock，要馬上還原
  'if [ ! -d web ]; then $_create; $_back; fi',
  'if [ ! -d web ]; then $_create > /dev/null; $_back; fi',
  'rm -f test/widget_test.dart',
  'python3 tool/patch_index.py',
  // App 圖示、名字
  'mkdir -p web/icons && cp tool/icons/Icon-*.png tool/icons/apple-touch-icon.png web/icons/ && cp tool/icons/favicon.png web/favicon.png',
  'cp tool/icons/apple-touch-icon.png web/icons/xcw-touch-180-v2.png && cp tool/icons/favicon.png web/icons/xcw-favicon-v2.png',
  for (final color in ['#0A0A09', '#0F1115'])
    'sed -i \'s/"name": ".*"/"name": "小城外"/; s/"short_name": ".*"/"short_name": "小城外"/; '
        's/"background_color": ".*"/"background_color": "$color"/; s/"theme_color": ".*"/"theme_color": "$color"/\' web/manifest.json',
  // 截圖檢查：新、舊兩份一起做
  'sed -i "s/ bool _signedIn = false;/ bool _signedIn = Uri.base.queryParameters.containsKey(\'auto\');/" old/lib/data/demo_repository.dart',
  r'for d in new old; do', r'(cd $d',
];

/// Mac 上的示範預覽（tool/preview_demo.sh）從頭到核對為止，要跟這裡一模一樣：做到一半失敗也會放回鎖定檔
const _script = [
  'set -euo pipefail',
  r'cd "$(dirname "$0")/.."',
  r'port="${1:-8766}"',
  'if [ ! -d web ]; then',
  r'lock=$(mktemp); cp pubspec.lock "$lock"',
  r'''trap 'cp "$lock" pubspec.lock && rm -f "$lock" || echo "鎖定檔放不回去，原本那份在 $lock" >&2; rm -rf web' EXIT''',
  '$_create >/dev/null',
  r'cp "$lock" pubspec.lock',
  'trap - EXIT',
  r'rm -f "$lock"',
  'fi',
  '$_install >/dev/null',
];

bool _isCheck(String line) =>
    RegExp('^(- run: )?$_install( ?> ?/dev/null)?\$').hasMatch(line);

/// 會自己換套件版本、或動到鎖定檔的
bool _changes(String line) => RegExp(
        r'\b(pub|packages) (get|upgrade|add|remove|downgrade)\b|flutter create|\.lock\b')
    .hasMatch(line);

/// 用到套件的：直接叫 flutter、dart（dart run 會自己去裝），或叫 tool/ 底下自己會去叫的程式
/// （日期預演是用 Python 跑測試；它的 --dates 只算日子）
bool _uses(String line) =>
    RegExp(r'\b(flutter|dart)( pub)? (build|test|analyze|run|drive|compile)\b')
        .hasMatch(line) ||
    RegExp(r'\btool/[\w/.-]+\.(py|sh)\b(?! --dates)')
        .allMatches(line)
        .any((m) => _callers.contains(m[0]));

final _callers = {
  for (final f in Directory('tool').listSync(recursive: true).whereType<File>())
    if (RegExp(r'\.(py|sh)$').hasMatch(f.path) &&
        RegExp(r'''['"](flutter|dart)['"]|^\s*(flutter|dart) (build|test|run)\b''',
                multiLine: true)
            .hasMatch(f.readAsStringSync()))
      f.path
};

/// 拿掉註解、多餘的空白。行尾註解裡有引號的不拿：可能是 echo ' # ' 後面還有指令
String _tidy(String line) => line
    .replaceFirst(RegExp(r'''^\s*#.*$|\s#\s[^'"]*$'''), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// 一個流程檔（或腳本）裡，套件會自己換版本、或對不上也不會停的地方；空的＝沒有問題
List<String> lockGaps(String path, String text) {
  final raw = [
    for (final l in text.split('\n'))
      if (_tidy(l).isNotEmpty) l
  ];
  if (path.endsWith('preview_demo.sh')) {
    final lines = raw.map(_tidy).toList();
    return [
      for (var i = 0; i < lines.length; i++)
        if (i < _script.length ? lines[i] != _script[i] : _changes(lines[i]))
          '跟核對過的寫法不一樣：${lines[i]}',
      if (lines.length < _script.length) '少了幾行',
    ];
  }
  // 其他腳本由流程檔叫：流程檔在叫它之前核對好，它自己不能再動
  if (!RegExp(r'\.ya?ml$').hasMatch(path)) {
    return [
      for (final l in raw.map(_tidy))
        if (_changes(l)) '自己動到套件：$l'
    ];
  }
  // 每個工作（jobs 底下那一層）都是全新的機器，要自己核對一次
  final jobs = <List<String>>[[]];
  var inJobs = false;
  for (final l in raw) {
    if (inJobs && RegExp(r'^  [\w-]+:').hasMatch(l)) jobs.add([]);
    if (l.startsWith('jobs:')) inJobs = true;
    jobs.last.add(l);
  }
  final gaps = <String>[
    // GitHub 平常用的 shell 一出錯就停；自己寫 {0} 的不一定
    for (final l in raw)
      if (RegExp(r'^\s*(- )?shell:.*\{0\}').hasMatch(l)) '出錯不一定會停：${_tidy(l)}',
  ];
  for (final job in jobs) {
    final lines = job.map(_tidy).toList();
    final setup = lines.indexWhere((l) => l.contains('flutter-action'));
    if (setup < 0 && !lines.any(_uses) && !lines.any(_changes)) continue;
    final check = lines.indexWhere(_isCheck);
    if (setup < 0 || check < setup) {
      gaps.add('用到套件，卻沒有核對鎖定檔：${lines.first}');
      continue;
    }
    final before = lines.sublist(setup + 1, check);
    gaps.addAll([
      for (final l in before)
        if (!_before
            .any((ok) => ok is RegExp ? ok.stringMatch(l) == l : ok == l))
          '核對之前多了別的：$l',
      for (final l in [...lines.take(setup), ...lines.skip(check + 1)])
        if (_changes(l)) '別的地方又動到套件：$l',
    ]);
    // 核對的那一步：自己一行（- run: …），或寫在 run: | 底下。不准有別的設定（失敗也算過、不一定會跑、換資料夾、換 shell）。
    // 寫在名字、環境變數底下的看起來一樣，其實不會跑；「- run: 核對」下一行縮排接著寫，會接成同一句（Codex P2）
    bool script(String l) => l.startsWith(' ' * 9);
    final head = job.lastIndexWhere((l) => !script(l), check);
    final next = job.indexWhere((l) => l.startsWith('      - '), check + 1);
    final rest = job.sublist(check + 1, next < 0 ? null : next);
    if (!RegExp(head == check ? '^      - run: ' : r'^      (- |  )run: \|$')
        .hasMatch(job[head])) {
      gaps.add('不在 run 底下，不會核對：${_tidy(job[head])}');
    }
    gaps.addAll([
      for (final l in rest)
        if (head == check || !script(l)) '核對的那一步多了別的：${_tidy(l)}',
    ]);
    // 後面設成「前面沒過也照跑」的，不能去建置（跑測試的沒關係，那個工作已經算沒過）
    final steps = job
        .skip(check + 1)
        .join('\n')
        .split(RegExp(r'^      - ', multiLine: true));
    gaps.addAll([
      for (final s in steps)
        if (RegExp(r'^( {8})?if:.*(always|failure|cancelled)\(',
                    multiLine: true)
                .hasMatch(s) &&
            RegExp(r'flutter build|build_demo').hasMatch(s))
          '核對沒過也會建置：${_tidy(s.split('\n').first)}',
    ]);
    // 包在 for、(…) 裡的：外面接 ||、&&、管線的話，裡面出錯就不會停
    if (before.any((l) => l.startsWith('for ') || l.startsWith('('))) {
      final after = rest.join('\n').replaceAll('\\\n', ' ');
      gaps.addAll([
        for (final m in RegExp(r'(\)|\bdone\b)[^;\n]*[|&].*').allMatches(after))
          '外面把核對的失敗吃掉了：${m[0]}'
      ]);
    }
  }
  return gaps;
}

void main() {
  final files = {
    for (final dir in ['.github', 'tool'])
      for (final f
          in Directory(dir).listSync(recursive: true).whereType<File>())
        if (RegExp(r'\.(ya?ml|sh|py)$').hasMatch(f.path))
          f.path: f.readAsStringSync()
  };

  test('發佈、檢查、預覽都照鎖定檔裝套件，對不上就停', () {
    expect(_callers,
        containsAll(['tool/build_demo.sh', 'tool/date_check/run.py']));
    expect({
      for (final MapEntry(key: path, value: text) in files.entries)
        if (lockGaps(path, text) case final gaps when gaps.isNotEmpty)
          path: gaps
    }, isEmpty);
  });

  // 每一種漏掉的寫法，都套到每一個真的地方試一次（GPT 驗收 SP29-04、06，複驗 SP30）
  test('真的流程檔裡，核對那一行換成哪一種漏掉的寫法都抓得到', () {
    const bad = {
      '整行刪掉': <String>[],
      '註解掉': ['# $_install'],
      '沒有核對': ['flutter pub get'],
      '換一個指令': ['dart pub get'],
      '沒過也繼續': ['$_install || true'],
      '後面接 &&：沒過會跳過，往下照做': ['$_install && echo ok'],
      '後面接管線：看的是最後那個': ['$_install | tail -3'],
      '放到背景': ['$_install &'],
      '一行的條件': ['if $_install; then echo ok; fi'],
      '好幾行的條件': [r'if [ -n "$X" ]; then', '  $_install', 'fi'],
      '接在上一行後面': ['true ||', _install],
      '寫成函式、沒有叫': ['check() {', _install, '}'],
      '只是一段文字': ['cat <<EOF', _install, 'EOF'],
      '前面就結束了': ['exit 0', _install],
      '先說失敗也照跑': ['set +e', _install],
      '先建置才核對': ['flutter build web', _install],
      '先跑測試才核對（用 Python 跑的）': [
        r'python3 tool/date_check/run.py "$WHEN"',
        _install
      ],
      '先用 dart run（會自己去裝）': ['dart run tool/x.dart', _install],
      '核對完又升級': [_install, 'flutter pub upgrade'],
      '藏在看起來像註解的後面': [_install, "echo ' # '; flutter pub upgrade"],
      '核對完又產生一次 web/': [_install, _create],
      '核對完把鎖定檔拿掉': [_install, 'rm -f *.lock'],
      '藏在雙引號裡，sed 之前就先建置了': [
        r'sed -i "s/ bool _signedIn = $(flutter build web)/x/" old/lib/data/demo_repository.dart',
        _install
      ],
    };
    // 看起來一樣，其實不會跑
    const hidden = {
      '寫在步驟的名字裡': ['- name: |', '    $_install'],
      '名字下一行縮排接著寫': ['- name: 核對', '    $_install'],
      '寫在環境變數裡': ['- env:', '    X: |', '      $_install'],
    };
    var spots = 0;
    for (final MapEntry(key: path, value: text) in files.entries) {
      final lines = text.split('\n');
      for (var i = 0; i < lines.length; i++) {
        if (!_isCheck(_tidy(lines[i]))) continue;
        spots++;
        void caught(String why, List<String> now) =>
            expect(lockGaps(path, now.join('\n')), isNotEmpty,
                reason: '$path 第 ${i + 1} 行，$why');
        final step = lines[i].startsWith('      - run: ');
        for (final MapEntry(key: why, value: to) in bad.entries) {
          caught(why, [
            ...lines.take(i),
            if (step) ...['      - name: 核對', '        run: |'],
            for (final l in to) '          $l',
            ...lines.skip(i + 1),
          ]);
        }
        if (path.endsWith('.sh')) continue;
        for (final MapEntry(key: why, value: to) in hidden.entries) {
          caught(why, [
            ...lines.take(i),
            for (final l in to) '      $l',
            '        run: |',
            '          echo ok',
            ...lines.skip(i + 1),
          ]);
        }
        if (step) {
          for (final more in ['|| true', '; echo ok', '--offline']) {
            caught(
                '下一行縮排接著寫 $more', [...lines]..insert(i + 1, '          $more'));
          }
        }
        final job =
            lines.indexWhere((l) => RegExp(r'^  [\w-]+:').hasMatch(l), i);
        for (final when in ['always()', r'${{ !cancelled() }}']) {
          caught(
              '後面的步驟沒過也去建置（$when）',
              [...lines]..insertAll(job < 0 ? lines.length : job, [
                  '      - name: 建置',
                  '        if: $when',
                  '        run: flutter build web'
                ]));
        }
        caught(
            '移到這個工作的最後面',
            [...lines]
              ..insert(job < 0 ? lines.length : job, '      - run: $_install')
              ..[i] = '');
        final next = lines.indexWhere((l) => l.startsWith('      - '), i + 1);
        for (final p in [
          'continue-on-error: true',
          'if: inputs.x',
          'shell: bash {0}',
          'working-directory: old',
        ]) {
          caught('那一步加上 $p',
              [...lines]..insert(next < 0 ? lines.length : next, '        $p'));
        }
        // 包在 for、(…) 裡的（截圖檢查：新、舊兩份）
        if (!lines.take(i).any((l) => _tidy(l) == r'(cd $d')) continue;
        for (final end in [RegExp(r'\)$'), RegExp(r'^\s*done$')]) {
          final at = lines.indexWhere(end.hasMatch, i);
          for (final eat in [
            '|| true',
            '&& echo ok',
            '| tee log',
            '\\\n|| true'
          ]) {
            caught('外面接 $eat', [...lines]..[at] = '${lines[at]} $eat');
          }
        }
      }
    }
    expect(spots, greaterThan(7), reason: '檔案搬走了或換了寫法，這支檢查要跟著改');
  });

  test('真的流程檔裡，還原鎖定檔少了、失敗也照做都抓得到', () {
    var spots = 0;
    for (final MapEntry(key: path, value: text) in files.entries) {
      for (final back in [' $_back;', '\n  cp "\$lock" pubspec.lock\n']) {
        for (final m in back.allMatches(text)) {
          spots++;
          final end = back.endsWith('\n') ? '\n' : ';',
              cmd = back.substring(0, back.length - 1);
          for (final to in [
            '',
            '$cmd || true$end',
            '$cmd & $end',
            ' true ||$cmd$end'
          ]) {
            expect(lockGaps(path, text.replaceRange(m.start, m.end, to)),
                isNotEmpty,
                reason: '$path：$to');
          }
        }
      }
    }
    expect(spots, greaterThan(6), reason: '檔案搬走了或換了寫法，這支檢查要跟著改');
  });

  test('多一個工作忘了核對也抓得到', () {
    const job = 'jobs:\n  more:\n    runs-on: ubuntu-latest\n    steps:\n';
    for (final use in [
      '- uses: subosito/flutter-action@x',
      '- run: tool/build_demo.sh site',
      '- run: python3 tool/date_check/run.py',
      '- run: flutter test',
    ]) {
      expect(lockGaps('x.yml', '$job      $use\n'), isNotEmpty, reason: use);
    }
    expect(
        lockGaps('x.yml',
            '$job      - run: python3 tool/date_check/run.py --dates\n'),
        isEmpty,
        reason: '只算日子，沒有用到套件');
  });
}
