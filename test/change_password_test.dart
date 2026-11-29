import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/screens/change_password_screen.dart';

void main() {
  group('新密碼規則（ops 0172）', () {
    test('少於 8 碼不行', () {
      expect(newPasswordError('abc1234', 'abc1234'), '至少要 8 碼');
    });
    test('兩次不一樣不行', () {
      expect(newPasswordError('abcd1234', 'abcd1235'), '兩次輸入的不一樣');
    });
    test('超過 72 碼不行', () {
      final p = 'a' * 73;
      expect(newPasswordError(p, p), '最多 72 碼');
    });
    test('8 碼、兩次一樣可以', () {
      expect(newPasswordError('abcd1234', 'abcd1234'), isNull);
    });
  });
}
