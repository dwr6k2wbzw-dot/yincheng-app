// 每一支瀏覽器測試都要列在 pr-check.yml：沒列的不會有任何檢查跑到它，壞了也沒人知道（程式碼檢查 2026-12-25，漏了 48 支）
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('瀏覽器測試都列進 PR 檢查了', () {
    final list = File('.github/workflows/pr-check.yml').readAsStringSync();
    final browser = RegExp(r"^@TestOn\('browser'\)", multiLine: true);
    final missing = [
      for (final f in Directory('test').listSync().whereType<File>())
        if (f.path.endsWith('.dart') && browser.hasMatch(f.readAsStringSync()))
          if (!list.contains('test/${f.uri.pathSegments.last}')) f.uri.pathSegments.last
    ];
    expect(missing, isEmpty, reason: '加進 .github/workflows/pr-check.yml 跑瀏覽器測試的那幾行');
  });
}
