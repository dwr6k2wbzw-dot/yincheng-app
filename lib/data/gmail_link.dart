/// 打開 Gmail 原信件（對帳單「原信件」、待匯款「看原信件」）。
///
/// 存下來的網址帶 `authuser=店家信箱`，但瀏覽器（例如 Mac 上加到 Dock 的 App）
/// 沒登入那個信箱時，Gmail 會改開預設的 Google 帳號，打開的就不是店家的信
/// （老闆 2026-12-11：點原信件跳出「將 Gmail 加到您的 Google 帳戶」）。
/// 改成先經過 Google 的帳號選擇：已經登入那個信箱就直接開信；沒登入就請他用那個信箱登入，
/// 登入後一樣回到那封信。網址裡沒寫信箱（authuser 是數字或沒有）就照原本的網址開。
String gmailOpenUrl(String link) {
  final uri = Uri.tryParse(link);
  if (uri == null || uri.scheme != 'https' || uri.host != 'mail.google.com') {
    return link;
  }
  final user = uri.queryParameters['authuser'] ?? '';
  if (!RegExp(r'^[^@\s/?#&]+@[^@\s/?#&]+\.[^@\s/?#&]+$').hasMatch(user)) {
    return link;
  }
  return Uri.https('accounts.google.com', '/AccountChooser',
      {'Email': user, 'continue': link}).toString();
}
