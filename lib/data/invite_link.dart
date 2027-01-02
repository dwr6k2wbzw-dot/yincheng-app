import '../config.dart';
import 'models.dart';

/// 邀請連結（公版試用報告 2026-12-02：邀請訊息的網址沒帶邀請碼、訊息裡的按鈕名稱跟畫面對不起來）。
/// 公版的邀請訊息給「…/?invite=邀請碼」：沒登入的人打開直接到「建立帳號・我有邀請碼」、邀請碼已經填好；
/// 已經登入的人會問一次要不要用這個帳號加入（不自動加入：老闆自己點開檢查時，不能把員工的碼用掉）。

/// 整理成 10 碼（大寫、去掉空白和符號）；不是 10 碼英數字就不算邀請碼。
/// 不帶「-」（老闆 2026-12-28）：資料庫給的碼中間還是有，比對時本來就不看符號，以前發的照樣能用
String? normalizeInviteCode(String? raw) {
  final s = (raw ?? '').replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
  return s.length == 10 ? s : null;
}

/// 給人看、給人複製的邀請碼一律走這個，不要直接放資料庫給的
String inviteCodeText(String code) => normalizeInviteCode(code) ?? code;

/// 邀請連結：這份 App 的網址（不帶其他參數）＋?invite=；openExternalBrowser=1 讓 LINE 改用手機的瀏覽器打開，
/// 才加得到手機桌面（老闆 2026-12-08；App 一打開就把這個參數拿掉，tool/patch_index.py 的 yc-install）
String inviteLinkFor(String code, Uri base) => '${base.origin}${base.path}?invite=${inviteCodeText(code)}&openExternalBrowser=1';

/// 這次打開 App 的網址帶的邀請碼（只有公版）；用掉或使用者不要了就清掉，同一次打開只處理一次
String? _linkCode = AppConfig.selfSignup ? normalizeInviteCode(Uri.base.queryParameters['invite']) : null;
String? get inviteLinkCode => _linkCode;
void consumeInviteLinkCode() => _linkCode = null;

/// 官網、示範版按「免費試用」過來的（?start=1，只有公版）：登入頁直接打開「建立帳號・我要開店」，不用自己找
/// （老闆 2027-01-02，開放前總檢查）。用過了叫 forgetStartLink（services/url_clean.dart）
bool startLink = AppConfig.selfSignup && Uri.base.queryParameters['start'] == '1';

/// 傳給同事的邀請訊息。公版：連結帶邀請碼、按鈕名稱照登入頁（建立帳號並加入）；隱城／小城外這一份照舊
String inviteMessage(
    {required String name,
    required String storeNames,
    required String role,
    required String code,
    required Uri base,
    required bool saas}) {
  final plain = inviteCodeText(code);
  if (!saas) {
    return '$name 你好，邀請你使用$storeNames的營運管理 App（$role）：\n'
        '1. 用手機打開 ${base.origin}${base.path}?openExternalBrowser=1\n'
        '2. 按「第一次使用？用邀請碼建立帳號」\n'
        '3. 輸入你的 Email、設定密碼，邀請碼填 $plain\n'
        '邀請碼 14 天內有效，只能用一次。\n'
        '$inviteInstallSteps';
  }
  // 第四批驗收 2026-12-03：「加入『X』的掌櫃」讀起來像當店裡的掌櫃
  return '$name 你好，邀請你用「掌燈」App 加入「$storeNames」，身分是$role：\n'
      '1. 用手機打開這個連結：${inviteLinkFor(code, base)}\n'
      '2. 輸入你的 Email、設定密碼，按「建立帳號並加入」\n'
      '已經有帳號的話，打開連結登入後，會問你要不要加入。\n'
      '邀請碼 $plain，14 天內有效、只能用一次。\n'
      '$inviteInstallSteps';
}

/// 邀請訊息最後一段：怎麼把 App 放到手機桌面（老闆 2026-12-16「複製給員工的邀請訊息加上怎麼變成手機的 app 的操作說明」）。
/// 步驟跟 install_hint.dart 的 installSteps 同一套按鈕名字（iPhone 依 iOS 26 的 Safari）
const inviteInstallSteps = '\n把 App 放到手機桌面，之後點圖示就能打開：\n'
    '・iPhone：用 Safari 打開連結，點「分享」（網址列旁的「⋯」裡，舊版在下方）→「加入主畫面」→「加入」\n'
    '・Android：用 Chrome 打開連結，點右上角「⋮」→「安裝應用程式」或「加到主畫面」→「安裝」';

/// 班表上這個人有沒有一組還沒用、還沒過期的邀請碼（打卡平板的不算；第四份報告 Q25：選人時標出來、不能再選）
MemberInvite? pendingInviteFor(List<MemberInvite> invites, String personId, {DateTime? now}) {
  final t = now ?? DateTime.now();
  return invites
      .where((i) => !i.kiosk && i.shiftMode == 'person' && i.shiftPersonId == personId && i.expiresAt.isAfter(t))
      .firstOrNull;
}

/// 「已經發過邀請碼，12/20 到期」
String pendingInviteNote(MemberInvite i) => '已經發過邀請碼，${i.expiresAt.month}/${i.expiresAt.day} ${i.expired ? '過期了' : '到期'}';

/// 給過班表上這個人、還沒用掉的那張邀請（過期的也算）：重發、重新邀請從它的身分、開關開始
MemberInvite? lastInviteFor(List<MemberInvite> invites, String personId) =>
    pendingInviteFor(invites, personId) ??
    invites.where((i) => !i.kiosk && i.shiftMode == 'person' && i.shiftPersonId == personId).firstOrNull;
