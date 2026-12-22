import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/safe_link.dart';

// 資安檢查 2026-12-22：會在 App 這一頁執行程式的網址不打開
void main() {
  test('一般的網址照舊打得開', () {
    for (final u in [
      'https://claude.ai/api/mcp/auth_callback?code=x',
      'http://localhost:3118/callback',
      'cursor://anysphere.cursor-retrieval/oauth',
      'tel:0227001234',
      'mailto:a@b.tw?subject=x',
      'line://msg/text/x',
      './saas/?s=1',
      'https://example.com/?next=javascript:alert(1)',
    ]) {
      expect(isSafeLink(u), isTrue, reason: u);
    }
  });

  test('javascript: 這類一律不打開，夾空白、換行、大小寫也一樣', () {
    for (final u in [
      'javascript:alert(1)',
      'JavaScript:alert(1)',
      ' javascript:alert(1)',
      'java\nscript:alert(1)',
      'java\tscript\n:alert(1)',
      '\u0001javascript:alert(1)',
      'vbscript:x',
      'data:text/html,<script>alert(1)</script>',
    ]) {
      expect(isSafeLink(u), isFalse, reason: u);
    }
  });
}
