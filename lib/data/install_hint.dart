/// 加到手機桌面（老闆 2026-12-08，兩家店和公版都有）：這台手機能怎麼把 App 放到桌面。
/// JS 在 tool/patch_index.py（yc-install）；畫面在 lib/widgets/install_app.dart。
enum InstallWay {
  /// 已經從桌面打開
  installed,

  /// Android 的 Chrome、Edge、三星瀏覽器：按一下跳出手機的安裝框
  prompt,

  /// iPhone 的 Safari：從分享選單加
  ios,

  /// iPhone 的 Chrome、Firefox、Edge：也是從分享選單加
  iosOther,

  /// LINE 裡的瀏覽器：加不了，要先改用手機的瀏覽器
  line,

  /// IG、FB 等 App 裡的瀏覽器：加不了，要複製網址到瀏覽器
  inApp,

  /// Android 但還不能一鍵（瀏覽器還沒給安裝提示）：照瀏覽器選單加
  android,

  /// 電腦或不知道
  desktop,
}

InstallWay installWayOf(String? s) => switch (s) {
      'installed' => InstallWay.installed,
      'prompt' => InstallWay.prompt,
      'ios' => InstallWay.ios,
      'ios-other' => InstallWay.iosOther,
      'line' => InstallWay.line,
      'inapp' => InstallWay.inApp,
      'android' => InstallWay.android,
      _ => InstallWay.desktop,
    };

/// 這個網址（拿掉 LINE 的參數和 #）：複製給瀏覽器打開用
String installPageUrl(Uri base) {
  if (!base.isScheme('http') && !base.isScheme('https')) return base.removeFragment().toString(); // 本機測試
  final q = Map.of(base.queryParameters)..remove('openExternalBrowser');
  return '${base.origin}${base.path}${q.isEmpty ? '' : '?${Uri(queryParameters: q).query}'}';
}

/// 選單裡要不要有「加到手機桌面」：已經在桌面、電腦上都不用
bool installEntryShown(InstallWay w) =>
    w != InstallWay.installed && w != InstallWay.desktop;

/// 一打開要不要自動跳一次（每台裝置一次）：示範版、電腦寬螢幕、已經在桌面、看過了都不跳
bool installHintAuto(
        {required InstallWay way,
        required bool seen,
        required bool demo,
        required bool wide}) =>
    !demo && !wide && !seen && installEntryShown(way);

/// 每一種要照著做的步驟（照手機上真的按鈕名字寫；iPhone 依 iOS 26 的 Safari）
List<String> installSteps(InstallWay w) => switch (w) {
      InstallWay.ios => const [
          '點網址列旁的「⋯」再點「分享」（舊版 iPhone 直接點下方的分享按鈕：方框裡一個往上的箭頭）',
          '往下找「加入主畫面」',
          '「以網頁 App 打開」保持開著，按「加入」',
        ],
      InstallWay.iosOther => const [
          '點網址列右邊的分享按鈕',
          '往下找「加入主畫面」',
          '按「加入」',
        ],
      InstallWay.android => const [
          '點瀏覽器右上角的「︙」',
          '點「安裝應用程式」或「加到主畫面」',
          '按「安裝」',
        ],
      InstallWay.inApp => const [
          '按下面「複製網址」',
          '打開 Safari（iPhone）或 Chrome（Android），貼上網址打開',
          '再從瀏覽器加到桌面',
        ],
      _ => const [],
    };

/// 公版：加到桌面會用店家自己的名字和 logo（老闆 2026-12-08）；不是公版、還沒有店＝null
String? homeIconNote(String? storeName, {required bool saas, bool hasLogo = false, bool failed = false}) {
  final n = (storeName ?? '').trim();
  if (!saas || n.isEmpty) return null;
  if (failed) return '「$n」的圖示讀取失敗，請重試後再加入桌面。';
  final icon = hasLogo ? '使用店家 Logo' : '尚未上傳 Logo，會使用掌燈圖示';
  return '桌面名稱是「$n」。$icon。可在「設定 → 店家資料 → 桌面圖示」修改。已經加過的，請刪掉重新加一次。';
}
