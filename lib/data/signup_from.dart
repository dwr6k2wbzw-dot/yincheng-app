import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';

/// 從哪裡來的（老闆 2027-01-02「官網補三個洞」：分得出試用的店是從 IG、臉書還是 YouTube 來的；只有公版）。
/// 官網的短網址 zhangdeng.app/ig、/fb、/yt…（tool/build_zhangdeng.sh）把代號放在 ?from=，官網接著帶給 App 和示範版。
/// 先記在這個瀏覽器，從點進來那一次算 30 天：隔幾天才回來建立帳號的也認得；之後又從別的地方點進來，用新的那個。
/// 建立帳號、開自己的店時存在帳號上（signupMetaFor），平台後台看得到（ops 0392）。只記代號，不記哪一篇貼文、誰分享的。
/// 官網（tool/seo/zhanggui.html）也寫這一格，跟示範版共用；App 是另一個網址，自己記一份。格式改了兩邊一起改
const _key = 'signup_from';
const _keep = Duration(days: 30);

typedef SignupHit = ({String code, DateTime at});
SignupHit? _hit;

/// 存起來的樣子：「代號 點進來的時間（毫秒）」。代號只收小寫英數字和 - _，最長 20 個字（網址誰都改得到；資料庫讀的時候照同一條規則再擋一次）。
/// 過了 30 天、時間在未來的（差 5 分鐘內當作時鐘誤差）、被改壞的都當沒有
SignupHit? parseSignupHit(String? s, DateTime now) {
  final m = RegExp(r'^([a-z0-9_-]{1,20}) (\d{13})$').firstMatch(s ?? '');
  if (m == null) return null;
  final at = DateTime.fromMillisecondsSinceEpoch(int.parse(m[2]!)), age = now.difference(at);
  return age < _keep && age > const Duration(minutes: -5) ? (code: m[1]!, at: at) : null;
}

String _text(SignupHit h) => '${h.code} ${h.at.millisecondsSinceEpoch}';

/// 打開 App 時叫一次（main.dart）：網址上的跟上次記的，用比較新的那個（從舊分頁按過來，不會蓋掉後來的）
Future<void> rememberSignupFrom(Uri opened, {DateTime? now}) async {
  final t = now ?? DateTime.now();
  _hit = null;
  try {
    final q = opened.queryParameters;
    // 官網、示範版帶過來的有點進來那一次的時間（at），照那個算，換到 App 不會重新起算；沒有的從現在算
    final code = q['from'];
    if (code != null) _hit = parseSignupHit('$code ${q['at'] ?? t.millisecondsSinceEpoch}', t);
    final p = await SharedPreferences.getInstance();
    final old = parseSignupHit(p.getString(_key), t);
    if (old != null && (_hit == null || old.at.isAfter(_hit!.at))) _hit = old;
    await (_hit == null ? p.remove(_key) : p.setString(_key, _text(_hit!)));
  } catch (_) {} // 瀏覽器不給存、網址壞掉：只認這一次網址上的，App 照常開
}

/// 現在還算數的那一次（App 一直開著、過了 30 天也不算）
SignupHit? signupHit({DateTime? now}) => _hit == null ? null : parseSignupHit(_text(_hit!), now ?? DateTime.now());
String? get signupFrom => signupHit()?.code;

/// 示範版「正式試用」的網址：從哪裡來的、什麼時候來的接著帶過去（示範版跟 App 不同網址，各存各的）
String trialUrl({DateTime? now}) => switch (signupHit(now: now)) {
      null => '${AppConfig.saasAppUrl}?start=1',
      final h => '${AppConfig.saasAppUrl}?start=1&from=${h.code}&at=${h.at.millisecondsSinceEpoch}',
    };
