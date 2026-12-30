import '../config.dart';
/// 每家店的功能開關（資料庫 0116 `store_features`，一家店一列；只有後臺能改）。
/// 以前是用店名寫死在 `lib/config.dart`；公版的店名是客戶自己取的，不能再靠店名判斷。
class StoreFeatures {
  /// 有「班表」分頁、交接頁可以指定班表人員
  final bool schedule;

  /// 營收、進貨以日報表為準（顯示同步狀態、匯入的資料不能改）
  final bool excelSynced;

  /// 營收分「咖啡／調酒／拉麵／訂金」四項（調酒＝酒水＋餐食；客單＝調酒收入 ÷ 來客數）
  final bool multiLineRevenue;

  /// 新增進貨拍照時順便建立銷貨單草稿
  final bool vendorSlips;

  /// 班表用班別代碼＋時段、照時數統計（關＝用 V／休 記號）
  final bool shiftCodes;

  /// 新增進貨時，依付款方式隱藏不適用的舊類別
  final bool paidByCategories;

  /// 班表週格顯示兼職當初填「不能上」的日子（ops 0183，老闆 2026-12-02 只開隱城）
  final bool showPartUnavailable;

  /// 待匯款：房租每月自動列、其他支出可填匯款日（ops 0263，老闆 2026-12-13：小城外不用改）
  final bool payableExtras;

  /// 公版：店家設定「不記來客數」（ops 0285，收費前報告 操作便利性 1）——日結不顯示來客數、客單價跟相關提醒
  final bool noGuests;

  /// 這家店的 iCHEF 從哪一天（營業日）起也含咖啡（ops 0388，小城外 2027/1/1）；null＝沒有含，咖啡另外加進現金
  final DateTime? ichefCoffeeFrom;

  /// App 內建 logo 的代號（沒有＝不顯示 logo）
  final String? logo;

  /// 建店時選的店型（ops 0185）：bar 酒吧／cafe 咖啡廳／restaurant 餐廳／other 早餐店、小吃店／drink 飲料店（ops 0343）；
  /// 兩家店、舊的店是 null
  final String? storeKind;

  const StoreFeatures({
    this.schedule = false,
    this.excelSynced = false,
    this.multiLineRevenue = false,
    this.vendorSlips = false,
    this.shiftCodes = false,
    this.paidByCategories = false,
    this.showPartUnavailable = false,
    this.payableExtras = true,
    this.noGuests = false,
    this.ichefCoffeeFrom,
    this.logo,
    this.storeKind,
  });

  /// 資料庫讀不到開關時（0116 還沒套用、示範資料）照以前寫死的內容；之後可以拿掉
  factory StoreFeatures.legacy(String storeName) => AppConfig.selfSignup
      ? const StoreFeatures() // 公版：不認兩家店的名字（建置出來的程式裡也不留）
      : switch (storeName) {
        '隱城' => const StoreFeatures(
            schedule: true,
            excelSynced: true,
            vendorSlips: true,
            paidByCategories: true,
            showPartUnavailable: true,
            logo: 'yincheng'),
        '小城外' => const StoreFeatures(
            schedule: true,
            excelSynced: true,
            vendorSlips: true,
            multiLineRevenue: true,
            shiftCodes: true,
            payableExtras: false,
            logo: 'xcw'),
        _ => const StoreFeatures(),
      };

  /// 資料庫的一列（PostgREST 可能回物件，也可能回只有一筆的陣列）；讀不到回 null
  static StoreFeatures? fromRow(dynamic raw) {
    if (raw is List) raw = raw.isEmpty ? null : raw.first;
    if (raw is! Map) return null;
    return StoreFeatures(
      schedule: raw['schedule'] == true,
      excelSynced: raw['excel_synced'] == true,
      multiLineRevenue: raw['multi_line_revenue'] == true,
      vendorSlips: raw['vendor_slips'] == true,
      shiftCodes: raw['shift_codes'] == true,
      paidByCategories: raw['paid_by_categories'] == true,
      showPartUnavailable: raw['show_part_unavailable'] == true,
      // 資料庫還沒有 0263 時沒有這一欄：當開著（畫面另外看匯款日那欄有沒有，App 不會多寫）
      payableExtras: raw['payable_extras'] != false,
      // 資料庫還沒有 0285 時沒有這一欄：當沒開（照舊記來客數）
      noGuests: raw['no_guests'] == true,
      ichefCoffeeFrom: DateTime.tryParse(raw['ichef_coffee_from'] as String? ?? ''),
      logo: raw['logo'] as String?,
      storeKind: raw['store_kind'] as String?,
    );
  }

  // 店的 id → 開關。以前用店名當鍵（ops 0291 起店名只在同一個老闆底下不重複：
  // 不同老闆可以同名，同一個人在兩家同名店都有成員資格時，用店名會拿錯另一家的開關）
  static final _loaded = <String, StoreFeatures>{};
  // 店的 id → 店名：只給資料庫讀不到開關時的 [legacy] 用（兩家店那一份）
  static final _names = <String, String>{};

  /// 讀到成員資格時記下這家店的開關（[f] 是 null＝資料庫沒給，改用寫死的內容）
  static void remember(String storeId, String storeName, StoreFeatures? f) {
    _names[storeId] = storeName;
    if (f == null) {
      _loaded.remove(storeId);
    } else {
      _loaded[storeId] = f;
    }
  }

  /// 這家店（店的 id）的開關
  static StoreFeatures ofStore(String? storeId) => storeId == null
      ? const StoreFeatures()
      : _loaded[storeId] ?? StoreFeatures.legacy(_names[storeId] ?? '');

  /// 這一天（營業日）的咖啡該打進 iCHEF 了沒（忘了打的那天看 [RevenueEntry.coffeeOutside]）
  bool ichefHasCoffee(DateTime day) =>
      ichefCoffeeFrom != null && !DateTime(day.year, day.month, day.day).isBefore(ichefCoffeeFrom!);

  /// 改了「不記來客數」之後先記在 App 裡，不用重新登入就生效
  static void setNoGuests(String storeId, bool on) {
    final f = ofStore(storeId);
    _loaded[storeId] = StoreFeatures(
      schedule: f.schedule,
      excelSynced: f.excelSynced,
      multiLineRevenue: f.multiLineRevenue,
      vendorSlips: f.vendorSlips,
      shiftCodes: f.shiftCodes,
      paidByCategories: f.paidByCategories,
      showPartUnavailable: f.showPartUnavailable,
      payableExtras: f.payableExtras,
      noGuests: on,
      ichefCoffeeFrom: f.ichefCoffeeFrom,
      logo: f.logo,
      storeKind: f.storeKind,
    );
  }

  /// 公版而且店家選了不記來客數（兩家店一律照舊記）
  static bool guestsOff(String? storeId) => AppConfig.selfSignup && ofStore(storeId).noGuests;
}
