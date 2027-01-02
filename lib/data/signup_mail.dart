import 'invite_link.dart';

/// 註冊確認信（公版，必修 #3，2026-12-17）：Supabase 內建的寄信有次數限制，信不一定收得到，
/// 所以「請到信箱確認」那一頁、還沒確認就登入時，都給「再寄一次」和找信的提示。

/// 按過「再寄一次」（或剛建立帳號）之後要等幾秒才能再按（Supabase 同一個 Email 60 秒內只寄一次）
const resendCooldownSeconds = 60;

/// 找不到信的提示（每個「再寄一次」旁邊都放）
const resendMailHint = '找不到信？看看垃圾郵件或促銷分頁';

/// 「再寄一次」按鈕上的字：倒數中寫還要幾秒
String resendButtonLabel(int secondsLeft) => secondsLeft > 0 ? '再寄一次（$secondsLeft 秒）' : '再寄一次';

/// 登入失敗是不是因為 Email 還沒確認（Supabase 回 Email not confirmed／email_not_confirmed）
bool isEmailNotConfirmed(Object e) {
  final s = e.toString().toLowerCase();
  return s.contains('email not confirmed') || s.contains('email_not_confirmed');
}

/// 再寄一次失敗時給使用者看的話（Supabase Auth 的錯誤訊息、狀態碼）
String resendMailErrorText(String message, {String? statusCode}) {
  final m = message.toLowerCase();
  // 同一個 Email 太快又按（For security purposes, you can only request this after 42 seconds.）
  final wait = RegExp(r'after (\d+) seconds?').firstMatch(m);
  if (wait != null) return '剛剛才寄過，請等 ${wait.group(1)} 秒再按一次。';
  // 整個系統每小時能寄的信有限（over_email_send_rate_limit）
  if (m.contains('rate limit') || m.contains('rate_limit') || statusCode == '429') {
    return '寄信次數太多了，請過一段時間（大約一小時）再試。先看看垃圾郵件或促銷分頁，信可能已經到了。';
  }
  if (m.contains('captcha')) return '機器人驗證沒有通過，請再試一次。';
  if (m.contains('already') && (m.contains('confirm') || m.contains('verified'))) return '這個 Email 已經確認過了，請直接登入。';
  if (m.contains('invalid') && m.contains('email')) return 'Email 格式不對，請檢查一下。';
  return '寄不出去，請確認 Email 再試一次。';
}

/// 帳號資料（建立帳號時存的）讀出邀請碼和開店或加入（必修 #4）。資料是使用者自己改得到的，
/// 所以這裡只拿來「試著用」：真的加入一定經過資料庫的 claim_invite（會檢查碼對不對、用過沒、過期沒）
({String? inviteCode, bool? own}) signupIntentFrom(Map<String, dynamic>? meta) {
  if (meta == null) return (inviteCode: null, own: null);
  final code = normalizeInviteCode(meta['invite_code']?.toString());
  final how = meta['signup']?.toString();
  return (inviteCode: code, own: how == 'own' ? true : (how == 'join' ? false : null));
}

/// 建立帳號時要存在帳號上的資料。[terms]＝註冊頁勾同意時畫面上的條款版本（測試報告 A-02）：
/// 第一次登入就照這個記同意，不用再看一次「條款有更新」。
/// [from]＝從哪裡來的（signup_from.dart），只記自己開店的；用邀請碼加入的是員工，不是從廣告、貼文來的
Map<String, dynamic> signupMetaFor({String? inviteCode, List<String> terms = const [], String? from}) {
  final code = normalizeInviteCode(inviteCode);
  return {
    if (code == null) 'signup': 'own' else ...{'signup': 'join', 'invite_code': code},
    if (terms.isNotEmpty) 'terms': terms.join(','),
    if (code == null && from != null) 'from': from,
  };
}

/// 帳號上記的「註冊時同意過哪幾份、哪一版」；沒有就是空的
Set<String> signupTermsFrom(Map<String, dynamic>? meta) => {
      for (final x in (meta?['terms']?.toString() ?? '').split(','))
        if (RegExp(r'^(terms|privacy|dpa)@[0-9A-Za-z._-]{1,40}$').hasMatch(x)) x
    };
