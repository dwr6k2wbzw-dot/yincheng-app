// 發佈前寫的檔案清單（tool/release.py）、手機照清單整套存（tool/sw.js）、網頁最前面那一段：2026-12-28 打開 App 變快。
// 這幾個壞了，手機不是打不開、就是一直開著舊版，所以每個 PR 都跑
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  ProcessResult run(String program, List<String> args) => Process.runSync(program, args, stdoutEncoding: utf8, stderrEncoding: utf8);

  for (final (name, f) in [('手機照清單整套存', 'sw_check.cjs'), ('網頁最前面那一段：一起下載、網址帶版本', 'early_check.cjs')]) {
    test('$name（tool/book_check/$f）', () {
      final r = run('node', ['tool/book_check/$f']);
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    });
  }

  group('檔案清單', () {
    late Directory out;
    String read(String f) => File('${out.path}/$f').readAsStringSync();
    void write(String f, String s) => (File('${out.path}/$f')..createSync(recursive: true)).writeAsStringSync(s);
    ProcessResult release() => run('python3', ['tool/release.py', out.path]);

    setUp(() {
      out = Directory.systemTemp.createTempSync('release');
      addTearDown(() => out.deleteSync(recursive: true));
      write('index.html', '''<link rel="icon" href="icons/a.png"><link rel="manifest" href="manifest.json">
window.ycBuild = /*yc-build*/''; var list = /*yc-early*/{};
<script src="flutter_bootstrap.js?v=0123abcd" async></script>''');
      write('flutter_bootstrap.js', '{"engineRevision":"feed01"}{"mainJsPath":"main.dart.js?v=0123abcd"}\n');
      write('main.dart.js', 'x="https://abcdefghijklmnopqrst.supabase.co"');
      write('main.dart.js_1.part.js', 'part');
      write('assets/FontManifest.json', '[{"family":"A","fonts":[{"asset":"fonts/A.ttf"}]}]');
      for (final f in ['assets/AssetManifest.bin.json', 'assets/AssetManifest.bin', 'assets/NOTICES', 'assets/fonts/A.ttf', 'icons/a.png', 'icons/沒用到.png', 'manifest.json', 'sw.js', 'book/index.html']) {
        write(f, f);
      }
    });

    test('只列 App 會用到的檔案；網頁寫進版本號和一打開就一起下載的檔案', () {
      final r = release();
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
      final list = jsonDecode(read('flutter_bootstrap.js').split('//yc-release ').last) as Map<String, dynamic>;
      expect(list['v'], '0123abcd');
      expect((list['files'] as Map).keys, unorderedEquals([
        'index.html', 'main.dart.js', 'main.dart.js_1.part.js', 'manifest.json', 'icons/a.png',
        'assets/FontManifest.json', 'assets/AssetManifest.bin.json', 'assets/fonts/A.ttf',
      ]));
      expect(read('index.html'), contains("window.ycBuild = '0123abcd'"));
      final early = jsonDecode(RegExp(r'var list = (\{.*\});').firstMatch(read('index.html'))![1]!) as Map<String, dynamic>;
      expect(early['engine'], 'feed01');
      expect(early['db'], 'https://abcdefghijklmnopqrst.supabase.co');
      expect(early['files'], contains('assets/fonts/A.ttf'));
      expect(read('sw.js'), File('tool/sw.js').readAsStringSync());
      expect(release().exitCode, 0, reason: '再跑一次只核對，不會寫兩份');
    });

    test('寫好清單之後又改到檔案：停下來，不要發佈', () {
      release();
      write('main.dart.js', '改過');
      final r = release();
      expect(r.exitCode, isNot(0));
      expect('${r.stderr}', contains('main.dart.js'));
    });
  });

  test('網頁留的記號、deploy.yml 要核對的那一行都在', () {
    final page = File('tool/patch_index.py').readAsStringSync();
    expect('/*yc-early*/{}'.allMatches(page).length, 1);
    expect("/*yc-build*/''".allMatches(page).length, 1);
    expect("const V = '__V__';".allMatches(File('tool/sw.js').readAsStringSync()).length, 1);
  });
}
