import 'dart:js_interop';

import '../config.dart';

/// 登入／註冊前的機器人驗證（公版，Cloudflare Turnstile）：JS ycCaptcha 在 tool/patch_index.py
@JS('ycCaptcha')
external JSPromise<JSString> _ycCaptcha(JSString siteKey);

/// 沒有 site key（隱城／小城外那一份、示範版）回 null，什麼都不載入。
/// 有的話回一次性 token；使用者取消、逾時、沒通過會丟 [AuthCaptchaError]（訊息是中文）。
Future<String?> authCaptchaToken() async {
  if (AppConfig.authCaptchaKey.isEmpty) return null;
  try {
    return (await _ycCaptcha(AppConfig.authCaptchaKey.toJS).toDart).toDart;
  } catch (e) {
    final m = RegExp(r'(已取消|驗證[^\n]*)').firstMatch(e.toString())?.group(1);
    throw AuthCaptchaError(m ?? '驗證沒有通過，請再試一次');
  }
}

class AuthCaptchaError implements Exception {
  final String message;
  const AuthCaptchaError(this.message);
  @override
  String toString() => message;
}
