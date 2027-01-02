// 從哪裡來的（老闆 2027-01-02「官網補三個洞」）：zhangdeng.app/ig → 官網 → App 或示範版 → 建立帳號，代號一路帶著
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/signup_from.dart';
import 'package:yincheng_ops/data/signup_mail.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final app = Uri.parse('https://app.zhangdeng.app/');
  Uri from(String v) => app.replace(queryParameters: {'from': v});
  final t0 = DateTime(2027, 1, 18, 12);
  Future<String?> saved() async => (await SharedPreferences.getInstance()).getString('signup_from');

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('代號只收小寫英數字和 - _，最長 20 個字', () {
    for (final x in ['ig', 'fb', 'yt', 'spring-2027', 'a_b', 'x' * 20]) {
      expect(signupFromCode(x), x);
    }
    for (final x in [null, '', 'IG', '臉書', 'a b', '<script>', "a'b", 'ig\n', 'x' * 21]) {
      expect(signupFromCode(x), isNull, reason: '$x');
    }
  });

  test('過幾天才回來的也認得；又從別的地方點進來，用新的', () async {
    await rememberSignupFrom(app, now: t0);
    expect((signupFrom, await saved()), (null, null), reason: '直接打網址的沒有紀錄');
    await rememberSignupFrom(from('ig'), now: t0);
    expect((signupFrom, await saved()), ('ig', 'ig ${t0.millisecondsSinceEpoch}'));
    await rememberSignupFrom(app, now: t0.add(const Duration(days: 29)));
    expect(signupFrom, 'ig', reason: '網址上沒有，用上次記的');
    await rememberSignupFrom(from('yt'), now: t0.add(const Duration(days: 29)));
    expect(signupFrom, 'yt');
    await rememberSignupFrom(app, now: t0.add(const Duration(days: 58)));
    expect(signupFrom, 'yt', reason: '從最近一次點進來開始算');
  });

  test('記 30 天，過了就忘記、也從瀏覽器拿掉', () async {
    await rememberSignupFrom(from('ig'), now: t0);
    await rememberSignupFrom(app, now: t0.add(const Duration(days: 30)));
    expect((signupFrom, await saved()), (null, null));
  });

  test('亂填的網址、瀏覽器裡被改壞的都當沒有', () async {
    await rememberSignupFrom(from('<img src=x>'));
    expect((signupFrom, await saved()), (null, null));
    for (final x in ['<img src=x>', 'ig', 'IG 1798000000000', 'ig 17', 'ig 1798000000000 x']) {
      expect(savedSignupFrom(x, DateTime.fromMillisecondsSinceEpoch(1798000000001)), isNull, reason: x);
    }
    expect(savedSignupFrom('ig 1798000000000', DateTime.fromMillisecondsSinceEpoch(1798000000001)), 'ig');
    await rememberSignupFrom(Uri.parse('https://app.zhangdeng.app/?from=%ff'));
    expect(signupFrom, isNull, reason: '網址壞掉，App 照常開');
  });

  test('示範版按「正式試用」接著帶過去', () async {
    await rememberSignupFrom(app);
    expect(trialUrl, AppConfig.saasAppUrl);
    await rememberSignupFrom(from('fb'));
    expect(trialUrl, 'https://app.zhangdeng.app/?from=fb');
  });

  test('存在帳號上：只記自己開店的，用邀請碼加入的員工不記', () {
    expect(signupMetaFor(from: 'ig'), {'signup': 'own', 'from': 'ig'});
    expect(signupMetaFor(from: 'ig', inviteCode: 'ABCDE-FGHIJ'), {'signup': 'join', 'invite_code': 'ABCDEFGHIJ'});
    expect(signupMetaFor(), {'signup': 'own'});
  });

  test('短網址、平台後台的中文名稱是同一組；官網和 App 收一樣的代號', () {
    String file(String p) => File(p).readAsStringSync();
    final codes = RegExp(r"for x in ([a-z ]+); do printf '/%s /\?from=").firstMatch(file('tool/build_zhangdeng.sh'))![1]!.split(' ');
    expect(codes, containsAll(['ig', 'fb', 'yt']));
    final names = RegExp(r'var FROM = \{ (.+?) \}').firstMatch(file('tool/seo/zg-admin.html'))![1]!;
    expect([for (final m in RegExp(r"(\w+): '").allMatches(names)) m[1]], unorderedEquals(codes));
    for (final c in codes) {
      expect(signupFromCode(c), c);
    }
    final site = file('tool/seo/zhanggui.html');
    expect(site, contains(r"KEY = 'flutter.signup_from', CODE = /^[a-z0-9_-]{1,20}$/"), reason: '跟示範版共用同一格');
    expect(site, contains(r'/^([a-z0-9_-]{1,20}) (\d{13})$/'));
    expect(site, contains('30 * 864e5'), reason: '一樣記 30 天');
  });
}
