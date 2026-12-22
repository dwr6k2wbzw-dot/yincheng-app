// 外流過的密碼不能用（公版登入設定，ops deploy/saas_admin.py auth-secure）：建立帳號、改密碼都要說得出原因
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:yincheng_ops/data/repository.dart';

void main() {
  test('外流過的密碼：說原因，不是英文', () {
    final e = AuthWeakPasswordException(
        message: 'Password is known to be weak and easy to guess, please choose a different one.', statusCode: '422', reasons: ['pwned']);
    expect(friendlyError(e), leakedPasswordText);
    expect(isLeakedPassword('$e'), isTrue);
  });

  test('只是太短：照舊說太短', () {
    final e = AuthWeakPasswordException(message: 'Password should be at least 8 characters.', statusCode: '422', reasons: ['length']);
    expect(friendlyError(e), '密碼太短，請至少 8 個字。');
    expect(isLeakedPassword('$e'), isFalse);
  });

  test('別的錯誤不受影響', () {
    expect(friendlyError(const AuthException('Invalid login credentials')), '帳號或密碼錯誤。');
  });
}
