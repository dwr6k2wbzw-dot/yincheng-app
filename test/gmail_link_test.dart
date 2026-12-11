import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/gmail_link.dart';

void main() {
  group('gmailOpenUrl（原信件先選對信箱）', () {
    test('帶店家信箱的 Gmail 網址：先經過 Google 帳號選擇，回到同一封信', () {
      const link =
          'https://mail.google.com/mail/?authuser=shop%40example.com#all/18c0ffee';
      final out = Uri.parse(gmailOpenUrl(link));
      expect(out.scheme, 'https');
      expect(out.host, 'accounts.google.com');
      expect(out.path, '/AccountChooser');
      expect(out.queryParameters['Email'], 'shop@example.com');
      expect(out.queryParameters['continue'], link);
    });

    test('信箱沒編碼的寫法也認得（待匯款連結）', () {
      const link = 'https://mail.google.com/mail/?authuser=shop@example.com#all/abc';
      final out = Uri.parse(gmailOpenUrl(link));
      expect(out.queryParameters['Email'], 'shop@example.com');
      expect(out.queryParameters['continue'], link);
    });

    test('沒寫信箱（authuser 是數字或沒有）照原本的網址開', () {
      for (final l in [
        'https://mail.google.com/mail/?authuser=0#all/demo1',
        'https://mail.google.com/mail/u/0/#inbox',
      ]) {
        expect(gmailOpenUrl(l), l);
      }
    });

    test('不是 Gmail 的網址不動', () {
      for (final l in [
        'https://evil.example.com/?authuser=shop@example.com',
        'http://mail.google.com/mail/?authuser=shop@example.com',
        'not a url',
      ]) {
        expect(gmailOpenUrl(l), l);
      }
    });
  });
}
