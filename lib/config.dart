/// 連線設定。可用 --dart-define 覆寫：
///   flutter run --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=... --dart-define=DEMO=false
/// publishable／anon key 本來就會放在 App 裡，屬於公開金鑰；service_role key 絕對不要放進 App。
class AppConfig {
  // 公版那一份（含示範版、預覽）沒給就是假的網址：建置出來的程式裡不留兩家店資料庫的網址、金鑰（試用報告 2026-12-02）
  static const supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: selfSignup ? 'https://demo.invalid' : 'https://yfulcyeoqavqarpfnznw.supabase.co', // Staging
  );
  static const supabaseKey = String.fromEnvironment(
    'SUPABASE_KEY',
    defaultValue: selfSignup ? 'demo' : 'sb_publishable_qRkNUf71em4UTxNaUuJ4DA_iu_KyN6Y', // Staging publishable key
  );

  /// true：使用內建示範資料（不連線），方便先看畫面
  static const demo = bool.fromEnvironment('DEMO', defaultValue: false);

  /// true：公版那一份 App——登入頁可以不用邀請碼註冊，沒有任何店的帳號可以自己建立一家店（ops 0119）。
  /// 隱城／小城外這一份不開（資料庫那邊的開關也是關的，開了這個參數也建不了）。
  static const selfSignup = bool.fromEnvironment('SELF_SIGNUP', defaultValue: false);

  /// 公版登入／註冊的機器人驗證（Cloudflare Turnstile 的 site key，公開值）。只有公版那一份建置時給
  /// （deploy.yml 讀 repo 變數 SAAS_TURNSTILE_SITE_KEY）；空的＝不驗證（隱城／小城外、示範版）。
  static const authCaptchaKey = String.fromEnvironment('TURNSTILE_SITE_KEY');

  /// 公版客人看的頁面（訂位、點餐、叫號）放在哪個網址底下。新網址那一份建置時給 https://zhangdeng.app/（tool/build_zhangdeng.sh，
  /// 老闆 2026-12-30）；沒給＝舊網址，原本的店家照舊用，不用重新登入、重新加到桌面。
  static const saasSite = String.fromEnvironment('SAAS_SITE', defaultValue: 'https://dwr6k2wbzw-dot.github.io/yincheng-app/saas/');

  /// 客人訂位頁：公版在上面那個網址底下（連公版的資料庫；2026-12-02 公版測試環境），兩家店這一份照舊 …/yincheng-app/book/。
  static const bookBase = selfSignup ? '${saasSite}book/' : 'https://dwr6k2wbzw-dot.github.io/yincheng-app/book/';

  /// 客人掃碼點餐頁（早餐店、小吃店，ops 0278；只有公版）
  static const orderBase = '${saasSite}order/';

  /// 取餐叫號螢幕（ops 0285；只有公版）
  static const callBase = '${saasSite}call/';

  /// 公版正式試用（資料存在資料庫）；示範版的歡迎視窗連過去（試用報告 2026-12-04）。新網址那一份是 https://app.zhangdeng.app/
  static const saasAppUrl = String.fromEnvironment('SAAS_APP', defaultValue: 'https://dwr6k2wbzw-dot.github.io/yincheng-app/saas/');

  // 每家店的功能開關（班表分頁、以日報表為準、營收四項、銷貨單…）改放資料庫（0116），見 data/store_features.dart

  // 班表的記號、班別時段與時數不寫在這裡：記號看功能開關 shiftCodes，班別與上班時間在資料庫 shift_mark_options（見 data/shift_marks.dart）

  /// 進貨類別的顯示順序（老闆指定；沒列到的照原本順序排在後面）
  static const categoryOrder = [
    'xc_bar_liquor', 'xc_bar_supply', 'xc_bar_food', 'xc_bar_misc', // 酒吧：酒水、酒水副材料、食材、雜項
    'xc_cafe_food', 'xc_cafe_misc', // 咖啡吧：食材、雜項
    'xc_ramen_broth', 'xc_ramen_food', 'xc_ramen_misc', // 布布拉麵：高湯、食材、雜項
  ];

  /// 新增進貨類別後面的說明（老闆 2026-10-13：移除所有常用廠商提示，只留雜項的說明）
  static const categoryNote = {
    'yc_misc': '非酒材與食材的項目皆列為雜項',
    'xc_bar_misc': '非酒材與食材的項目皆列為雜項',
  };

  // 只在「零用金」付款時套用（老闆 2026-10-11；月結廠商維持原樣）：
  // 小城外 酒吧-酒水 顯示為「現結酒商」（只改顯示，類別代碼不變，匯入與成本率不受影響）
  static const pettyCashCategoryLabel = <String, String>{}; // 0048 起兩種付款都叫「酒水」，不再改名
  // 廠商名稱的調整（同一家的不同寫法、「選擇廠商」清單的改名／不顯示／一定列出、常用廠商提示、零用金不帶廠商的類別）
  // 改放資料庫每家店一份（ops 0166 vendor_name_rules），見 data/vendor_rules.dart；以前寫在這裡的內容在 VendorRules.legacy
}
