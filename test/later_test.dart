// 一打開就要讀的程式越少越快（老闆 2026-12-28）：這些檔案一打開就會用到，要開別的畫面一律走 lib/later.dart。
// 直接寫 SomeScreen(…)，會把那個畫面整份拉回一打開就要讀的那一塊
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _atLaunch = [
  'main.dart', 'app_state.dart',
  'screens/home_shell.dart', 'screens/dashboard_screen.dart', 'screens/login_screen.dart', 'screens/more_screen.dart',
  'screens/support_start_card.dart', 'widgets/install_app.dart', 'widgets/pos_month_stats.dart', 'widgets/auto_updater.dart',
  'screens/handover_screen.dart', 'screens/reservations_screen.dart', // 標題列的交接按鈕、總覽的今日訂位卡寫在這兩個檔案裡
];

void main() {
  test('一打開就會用到的檔案，不直接用晚一點才載入的畫面', () {
    final later = {
      for (final f in ['later_desk.dart', 'later_pos.dart', 'later_rest.dart'])
        for (final m in RegExp(r'show ([\w, ]+);').allMatches(File('lib/$f').readAsStringSync())) ...m[1]!.split(', '),
    };
    expect(later.length, greaterThan(35));
    final wrong = <String>[];
    for (final f in _atLaunch) {
      final lines = File('lib/$f').readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final code = lines[i].split('//').first;
        for (final m in RegExp(r'(?<![\w.])([A-Za-z]\w+)\((?!\{)').allMatches(code)) {
          if (later.contains(m[1])) wrong.add('$f:${i + 1} ${m[1]}（改用 later.${m[1]![0].toLowerCase()}${m[1]!.substring(1)}）');
        }
      }
    }
    expect(wrong, isEmpty);
  });

  test('晚一點才載入的程式只從 lib/later.dart 引用', () {
    final wrong = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path != 'lib/later.dart' && RegExp(r"import '[^']*later_(desk|pos|rest)\.dart'").hasMatch(f.readAsStringSync())) f.path,
    ];
    expect(wrong, isEmpty);
  });
}
