/// 這個網址可不可以打開（資安檢查 2026-12-22）。
/// `javascript:` 這類不是去別的地方，是在 App 這一頁執行程式，會拿到登入，一律不打開；
/// 其他（https、tel、mailto、相對網址、AI 程式自己的網址開頭）照舊。
/// 瀏覽器讀網址會略過空白、換行，所以先拿掉再看開頭。
bool isSafeLink(String url) {
  final head = url.replaceAll(RegExp(r'[\x00-\x20]'), '').toLowerCase();
  return !RegExp(r'^(javascript|vbscript|data):').hasMatch(head);
}
