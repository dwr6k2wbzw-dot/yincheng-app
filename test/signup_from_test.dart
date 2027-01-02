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
  Uri from(String v, [DateTime? at]) =>
      app.replace(queryParameters: {'from': v, if (at != null) 'at': '${at.millisecondsSinceEpoch}'});
  final t0 = DateTime(2027, 1, 18, 12);
  DateTime day(int n) => t0.add(Duration(days: n));
  Future<String?> saved() async => (await SharedPreferences.getInstance()).getString('signup_from');
  String cell(String code, DateTime at) => '$code ${at.millisecondsSinceEpoch}';

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('代號只收小寫英數字和 - _，最長 20 個字；過了 30 天、在未來的、被改壞的都當沒有', () {
    SignupHit? hit(String s, [int after = 0]) => parseSignupHit(s, day(after));
    for (final x in ['ig', 'fb', 'yt', 'spring-2027', 'a_b', 'x' * 20]) {
      expect(hit(cell(x, t0))?.code, x);
    }
    for (final x in ['', 'IG', '臉書', 'a b', '<script>', "a'b", 'ig\n', 'x' * 21]) {
      expect(hit(cell(x, t0)), isNull, reason: x);
    }
    for (final x in ['ig', 'ig 17', 'null 1', '${cell('ig', t0)} x', '<img src=x>']) {
      expect(hit(x), isNull, reason: x);
    }
    expect(parseSignupHit(null, t0), isNull);
    expect(hit(cell('ig', t0), 29)?.code, 'ig');
    expect(hit(cell('ig', t0), 30), isNull);
    expect(hit(cell('ig', day(31))), isNull, reason: '時間在未來');
    expect(hit(cell('ig', t0.add(const Duration(minutes: 1))))?.code, 'ig', reason: '時鐘差一點點不算錯');
  });

  test('過幾天才回來的也認得；又從別的地方點進來，用新的；過了 30 天就忘記', () async {
    await rememberSignupFrom(app, now: t0);
    expect((signupHit(now: t0), await saved()), (null, null), reason: '直接打網址的沒有紀錄');
    await rememberSignupFrom(from('ig'), now: t0);
    expect((signupHit(now: t0)?.code, await saved()), ('ig', cell('ig', t0)));
    await rememberSignupFrom(app, now: day(20));
    expect((signupHit(now: day(20))?.code, await saved()), ('ig', cell('ig', t0)), reason: '用上次記的，不會重新起算');
    await rememberSignupFrom(from('yt'), now: day(25));
    expect(signupHit(now: day(25))?.code, 'yt');
    await rememberSignupFrom(app, now: day(54));
    expect(signupHit(now: day(54))?.code, 'yt', reason: '從最近一次點進來開始算');
    expect(signupHit(now: day(55)), isNull, reason: 'App 一直開著，過了也不算');
    await rememberSignupFrom(app, now: day(55));
    expect((signupHit(now: day(55)), await saved()), (null, null));
  });

  test('官網、示範版帶過來的照點進來那一次算，不會重新起算（GPT 驗收 SITE-08）', () async {
    await rememberSignupFrom(from('ig', t0), now: day(29));
    expect(await saved(), cell('ig', t0));
    expect(signupHit(now: day(30)), isNull);
    await rememberSignupFrom(from('ig', t0), now: day(31));
    expect((signupHit(now: day(31)), await saved()), (null, null), reason: '帶過來就已經過期的');
    await rememberSignupFrom(from('ig', day(40)), now: t0);
    expect(signupHit(now: t0), isNull, reason: '時間在未來');
  });

  test('從舊分頁按過來，不會蓋掉比較新的（SITE-09）', () async {
    await rememberSignupFrom(from('ig', day(2)), now: day(2));
    await rememberSignupFrom(from('yt', t0), now: day(3));
    expect((signupHit(now: day(3))?.code, await saved()), ('ig', cell('ig', day(2))));
  });

  test('亂填的網址、瀏覽器裡被改壞的都當沒有，App 照常開', () async {
    await rememberSignupFrom(from('<img src=x>'), now: t0);
    expect((signupHit(now: t0), await saved()), (null, null));
    SharedPreferences.setMockInitialValues({'signup_from': '<img src=x>'});
    await rememberSignupFrom(app, now: t0);
    expect((signupHit(now: t0), await saved()), (null, null));
    await rememberSignupFrom(Uri.parse('https://app.zhangdeng.app/?from=%ff'), now: t0);
    expect(signupHit(now: t0), isNull);
  });

  test('示範版按「正式試用」接著帶過去，連點進來的時間一起', () async {
    await rememberSignupFrom(app, now: t0);
    expect(trialUrl(now: t0), '${AppConfig.saasAppUrl}?start=1', reason: '直接到建立帳號');
    await rememberSignupFrom(from('fb'), now: t0);
    expect(trialUrl(now: day(1)), 'https://app.zhangdeng.app/?start=1&from=fb&at=${t0.millisecondsSinceEpoch}');
  });

  test('存在帳號上：只記自己開店的，用邀請碼加入的員工不記', () {
    expect(signupMetaFor(from: 'ig'), {'signup': 'own', 'from': 'ig'});
    expect(signupMetaFor(from: 'ig', inviteCode: 'ABCDE-FGHIJ'), {'signup': 'join', 'invite_code': 'ABCDEFGHIJ'});
    expect(signupMetaFor(), {'signup': 'own'});
  });

  test('短網址、平台後台的中文名稱是同一組；官網存的格式跟 App 一樣', () {
    String file(String p) => File(p).readAsStringSync();
    final codes = RegExp(r"for x in ([a-z ]+); do printf '/%s /\?from=").firstMatch(file('tool/build_zhangdeng.sh'))![1]!.split(' ');
    expect(codes, containsAll(['ig', 'fb', 'yt']));
    final names = RegExp(r'var FROM = \{ (.+?) \}').firstMatch(file('tool/seo/zg-admin.html'))![1]!;
    expect([for (final m in RegExp(r"(\w+): '").allMatches(names)) m[1]], unorderedEquals(codes));
    for (final c in codes) {
      expect(parseSignupHit(cell(c, t0), t0)?.code, c);
    }
    final site = file('tool/seo/zhanggui.html');
    expect(site, contains(r"KEY = 'flutter.signup_from', CODE = /^[a-z0-9_-]{1,20}$/"), reason: '跟示範版共用同一格');
    expect(site, contains(r'/^([a-z0-9_-]{1,20}) (\d{13})$/'));
    expect(site, contains('age > -3e5 && age < 30 * 864e5'), reason: '一樣記 30 天、未來的不算');
    expect(site, contains(r"${to.includes('?') ? '&' : '?'}from=${from}&at=${at}"), reason: '連結本來就有參數的接在後面');
  });

  test('官網「免費試用」直接到建立帳號（?start=1），「登入」照舊；放上新網址時兩種都換得過去', () {
    final site = File('tool/seo/zhanggui.html').readAsStringSync();
    final links = [for (final m in RegExp('<a [^>]*href="(\\./saas/[^"]*)"[^>]*>([^<]+)</a>').allMatches(site)) '${m[2]} ${m[1]}'];
    expect(links.where((x) => x.startsWith('免費試用')), hasLength(4));
    expect(links.where((x) => x.startsWith('免費試用')), everyElement(endsWith(' ./saas/?start=1')));
    expect(links.where((x) => x.startsWith('登入')), ['登入 ./saas/']);
    // 建置時換網址的那一行（只換這兩種寫法，換不掉的最後會擋下來）
    final build = File('tool/build_zhangdeng.sh').readAsStringSync();
    final sed = RegExp(r'sed "([^\n]+)" tool/seo/zhanggui\.html').firstMatch(build)![1]!.replaceAll(r'\"', '"').replaceAll(r'$app', 'https://app.zhangdeng.app/');
    final out = Process.runSync('sed', [sed, 'tool/seo/zhanggui.html']).stdout as String;
    expect(RegExp('href="https://app\\.zhangdeng\\.app/\\?start=1"').allMatches(out), hasLength(4));
    expect(RegExp('href="https://app\\.zhangdeng\\.app/"').allMatches(out), hasLength(1));
    expect(out, isNot(contains('"./saas/')));
  });
}
