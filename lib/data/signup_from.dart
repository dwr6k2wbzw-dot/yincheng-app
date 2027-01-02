import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';

/// 從哪裡來的（老闆 2027-01-02「官網補三個洞」：分得出試用的店是從 IG、臉書還是 YouTube 來的；只有公版）。
/// 官網的短網址 zhangdeng.app/ig、/fb、/yt…（tool/build_zhangdeng.sh）把代號放在 ?from=，官網接著帶給 App 和示範版。
/// 先記在這個瀏覽器：過幾天才回來建立帳號的也認得；之後又從別的地方點進來，用新的那個。
/// 建立帳號、開自己的店時存在帳號上（signupMetaFor），平台後台看得到（ops 0392）。只記代號，不記哪一篇貼文、誰分享的。
const _key = 'signup_from';

String? _from;
String? get signupFrom => _from;

/// 小寫英數字和 - _，最長 20 個字，其他的都當沒有（網址誰都改得到；資料庫讀的時候照同一條規則再擋一次）
String? signupFromCode(String? raw) => raw != null && RegExp(r'^[a-z0-9_-]{1,20}$').hasMatch(raw) ? raw : null;

/// 打開 App 時叫一次（main.dart）：網址上有就記下來，沒有就用上次記的
Future<void> rememberSignupFrom(Uri opened) async {
  try {
    _from = signupFromCode(opened.queryParameters['from']);
    final p = await SharedPreferences.getInstance();
    if (_from == null) {
      _from = signupFromCode(p.getString(_key));
    } else {
      await p.setString(_key, _from!);
    }
  } catch (_) {} // 瀏覽器不給存、網址壞掉：當作不知道從哪來，App 照常開
}

/// 示範版「正式試用」的網址：從哪裡來的接著帶過去（示範版跟 App 不同網址，各存各的）
String get trialUrl => _from == null ? AppConfig.saasAppUrl : '${AppConfig.saasAppUrl}?from=$_from';
