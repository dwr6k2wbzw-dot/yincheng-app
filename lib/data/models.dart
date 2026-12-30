import '../services/clock.dart';
import 'person_names.dart';
import 'biz_cutoff.dart';
import 'store_features.dart';
import 'revenue_lines.dart';
export 'revenue_lines.dart';
import 'member_perms.dart';
export 'member_perms.dart';
import 'cash_source.dart';
export 'cash_source.dart';
import 'shift_span.dart';
export 'shift_span.dart';
import 'dart:typed_data';

/// 資料模型（欄位名稱對應資料庫）
double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse(v.toString()) ?? 0);
double? _dn(dynamic v) => v == null ? null : _d(v);
DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse(v.toString());

enum Role { owner, manager, bartender, staff, parttime }

Role roleFrom(String s) => Role.values.firstWhere((r) => r.name == s, orElse: () => Role.staff);

/// 自己在這家店叫什麼：老闆取的稱呼（會計、外場主管），沒有就是身分
String membershipTitle(Membership m) => (m.label ?? '').isNotEmpty ? m.label! : roleLabel(m.role);

String roleLabel(Role r) => switch (r) {
      Role.owner => '老闆',
      Role.manager => '店長',
      Role.bartender => '調酒師',
      Role.staff => '正職',
      Role.parttime => '兼職',
    };

/// 讀到成員資格時順便記下這家店的功能開關（0116；資料庫沒給就照以前寫死的）
String _storeName(Map<String, dynamic> r) {
  final store = r['stores'] as Map?;
  final name = store?['name'] as String? ?? '';
  StoreFeatures.remember(r['store_id'] as String? ?? '', name, StoreFeatures.fromRow(store?['store_features']));
  return name;
}

class Membership {
  final String storeId;
  final String storeName;
  final Role role;
  final String displayName;

  /// 權限開關（ops 0275）：只記跟身分原本不一樣的那幾塊；空的＝照身分（兩家店原本的樣子）
  final Perms perms;

  /// 自訂成員的稱呼（例如「會計」）；沒有就照身分
  final String? label;
  Membership(
      {required this.storeId,
      required this.storeName,
      required this.role,
      required this.displayName,
      this.perms = const {},
      this.label});

  /// 同一個人、換一個身分看某一塊（member_perms.dart 的 inArea 用）
  Membership withRole(Role r) =>
      Membership(storeId: storeId, storeName: storeName, role: r, displayName: displayName, perms: perms, label: label);

  bool get isManager => role == Role.owner || role == Role.manager;
  /// 看得到營收：老闆、店長、員工（員工只能看，資料庫 0020）；調酒師看不到
  bool get canSeeRevenue => isManager || role == Role.staff;
  /// 兼職：只看得到班表與交接、提醒（資料庫 0033）
  bool get isPartTime => role == Role.parttime;

  factory Membership.fromRow(Map<String, dynamic> r) {
    // ops 0273：每家店自己的換日時間（用店家 id 記，店名可以改；Codex P2）
    rememberBizCutoff(r['store_id'] as String, (r['stores'] as Map?)?['business_day_cutoff']);
    return Membership(
      storeId: r['store_id'] as String,
      storeName: _storeName(r),
      role: roleFrom(r['role'] as String),
      displayName: r['display_name'] as String? ?? '',
      perms: parsePerms(r['perms']),
      label: r['label'] as String?,
    );
  }
}

/// 看得到全店營收、成本率、進貨單價（ops 0209，第四份報告 Q09）：老闆、店長一律；正職照他自己的開關（ops 0275；
/// 0377 起可以單獨設成只看昨天和今天），沒有就照這家店的開關（兩家店一律算打開）。
/// [area] 是 null＝營收或進貨有一個看得到就算；跟資料庫 my_money_store_ids、money_ok 一樣
bool canSeeMoneyFor(Membership m, {required bool staffMoney, required bool saas, String? area}) {
  bool ok(String a) => m.perms.containsKey(a) ? m.perms[a] == true : (!saas || staffMoney);
  return m.isManager || (m.role == Role.staff && (area == null ? ok('revenue') || ok('purchases') : ok(area)));
}

class MonthlySummary {
  final DateTime month;
  final double revenue;
  final int guests;
  final double? avgTicket;
  final double? dailyAvgTicket;
  final double drinksRevenue;
  final double foodRevenue;
  final double projectAmount; // 專案（另計收入，Excel 計成本率時併入酒水）
  final double cash; // 收款：現金
  final double card; // 收款：刷卡（信用卡＋AE卡）
  final double deposit; // 收款：訂金
  final double coffeeRevenue; // 小城外：咖啡
  final double ramenRevenue; // 小城外：拉麵
  final double? targetAmount;
  final double? targetRate;
  final double? drinkCostRate;
  final double? foodCostRate;
  final double? totalCostRate;
  final double? miscCostRate; // 雜項成本率（不計入總進貨）
  final double purchaseCost; // 損益用進貨金額：酒水＋餐食，但不含計入雜項的類別（酒水副材料-雜項只算雜項）
  final double miscCost; // 雜項總金額（零用金-其他雜支＋酒水副材料-雜項）
  final double drinkCost; // 酒水進貨金額
  final double foodCost; // 餐食進貨金額
  final double totalCost; // 總進貨金額（酒水＋餐食＋咖啡＋拉麵，與總進貨成本率同一算法）
  final bool hasCostRecords;
  /// 用自己分類的店（ops 0185）：這個月每個收款方式、營收分類的合計 {id: 金額}；其他店 null
  final Map<String, double>? lineAmounts;
  /// 用自己分類的店（ops 0237）：這個月外送平台抽成合計、現金溢短收合計（溢收正、短收負）、有填實點現金的天數
  final double deliveryFee;
  final double cashDiff;
  final int cashDays;
  /// 用自己分類的店（ops 0288）：這個月的退款／折讓合計（手記＋點單跨日退款）。[revenue] 已經扣掉了
  final double refund;
  /// 有填自己手續費率的刷卡、行動支付（ops 0370）：這個月收了多少（含在 [card] 裡）、手續費多少
  final double cardOwn, cardFee;
  MonthlySummary({
    required this.month,
    required this.revenue,
    required this.guests,
    this.avgTicket,
    this.dailyAvgTicket,
    required this.drinksRevenue,
    required this.foodRevenue,
    this.projectAmount = 0,
    this.cash = 0,
    this.card = 0,
    this.deposit = 0,
    this.coffeeRevenue = 0,
    this.ramenRevenue = 0,
    this.targetAmount,
    this.targetRate,
    this.drinkCostRate,
    this.foodCostRate,
    this.totalCostRate,
    this.miscCostRate,
    this.purchaseCost = 0,
    this.miscCost = 0,
    this.drinkCost = 0,
    this.foodCost = 0,
    this.totalCost = 0,
    this.hasCostRecords = false,
    this.lineAmounts,
    this.deliveryFee = 0,
    this.cashDiff = 0,
    this.cashDays = 0,
    this.refund = 0,
    this.cardOwn = 0,
    this.cardFee = 0,
  });
}

class DailyRevenue {
  final DateTime date;
  final double revenue;
  final int guests;
  final bool event; // 活動收入（kind = event）；只有 withEvents 的查詢會有
  DailyRevenue(this.date, this.revenue, this.guests, {this.event = false});
}

class Issue {
  final String checkName;
  final String severity; // error / warning / info
  final String detail;
  Issue(this.checkName, this.severity, this.detail);
}

class CostCategory {
  final String code;
  final String name;
  final String? storeName; // 這個類別屬於哪家店（隱城／小城外）
  final String costGroup; // drink／food／coffee／ramen／other
  final bool inMiscRate; // 算進雜項成本率
  final bool selectable; // 新增進貨可不可以選（0046：停用的類別歷史資料照常顯示）
  final String? displayAs; // 進貨頁顯示時併入哪個類別（0047：小城外三個餐食→餐食、三個雜支→其他雜支）
  final String? storeId; // ops 0165：類別跟著店（舊資料庫沒有這欄時是空的，改看店名）
  CostCategory(this.code, this.name, [this.storeName])
      : costGroup = 'other', inMiscRate = false, selectable = true, displayAs = null, storeId = null;
  CostCategory.full(this.code, this.name, this.storeName,
      {required this.costGroup, required this.inMiscRate, this.selectable = true, this.displayAs, this.storeId});

  /// 這個類別是不是這家店的：有店的 id 就比 id，沒有就照舊比店名（店名空白＝每家店都能用，示範資料）
  bool belongsTo(String id, String name) =>
      storeId != null ? storeId == id : (storeName == null || storeName == name);

  /// 公版的類別只分三種（ops 0165）
  static const groupLabels = {'drink': '酒水', 'food': '餐食', 'other': '雜項'};
}

/// 只留這家店的類別（ops 0165）：同時是兩家店成員的人，資料庫兩家店的類別都讀得到，
/// 進貨表單只能用這家店的（資料庫的複合外鍵也只收同一家店的類別）。
List<CostCategory> categoriesOfStore(Iterable<CostCategory> all, String storeId, String storeName) =>
    [for (final c in all) if (c.belongsTo(storeId, storeName)) c];

/// 銷貨單分組（老闆 2026-10-12 改）：依當初新增進貨的付款方式分「月結銷貨單」「零用金發票／收據」。
/// 對不到進貨的（舊 Dropbox 廠商進貨單、老闆／店長手動新增）都是廠商單據，歸月結銷貨單。
const slipGroups = ['月結銷貨單', '現金發票／收據']; // 老闆 2026-12-19：零用金改叫現金
String slipGroupOf(String? paidBy) => paidBy == 'petty_cash' ? '現金發票／收據' : '月結銷貨單';

class Supplier {
  final String id;
  final String name;
  final String? defaultCategory;
  Supplier(this.id, this.name, this.defaultCategory);
}

class Purchase {
  final String id;
  final DateTime purchaseDate;
  final String categoryCode;
  final String? supplierName;
  /// 廠商印在銷貨單的原始編號，保留前導零，跟銷貨單草稿的暫號分開。
  final String? vendorSlipNo;
  final String? memo;
  final double amount;
  final String paidBy; // vendor / petty_cash
  final bool reconciled;
  final String source; // app / import
  final String? supersededBy; // App 暫記已被 Excel 同一筆取代（不再計入）
  final bool excelCovered; // App 暫記：日報表已涵蓋那天，以日報表為準（不再計入，0035）
  final String? createdBy;
  final bool noReceipt; // 新增時沒附照片、選了「缺憑」（0043）
  /// 送貨單／發票照片（老闆 2026-10-16：銷貨單照片併進進貨）。日報表那筆會帶上被它取代的 App 暫記的照片
  String? photoPath;
  /// 歸屬月份（日報表的月份；進貨頁、對帳照這個月）。沒讀到就用進貨日的月份
  final DateTime? periodMonth;
  /// 成本算到下個月（ops 0187，老闆 2026-12-03）：只影響成本率、損益，進貨頁照原本的月份
  bool nextMonth;
  /// 貨款算在哪個月的帳（ops 0370，公版）：廠商設了每月結到幾號，之後進的貨才有；空的＝照歸屬月份。成本不受影響
  DateTime? billMonth;
  /// 有沒有讀到「算到下個月」的記號（GPT63D-01）：讀記號失敗時改走不含記號的讀法，這時不能說成本算在當月
  final bool costMonthKnown;
  /// 讀到時的修改時間原字串（ops 0308）：修改時帶著比，跟畫面上的內容是同一次讀的（GPT CR-AC-04、Codex P2）
  final String? updatedAtRaw;
  DateTime get bookMonth => periodMonth ?? DateTime(purchaseDate.year, purchaseDate.month);
  DateTime get costMonth => nextMonth ? DateTime(bookMonth.year, bookMonth.month + 1) : bookMonth;
  bool get superseded => supersededBy != null;
  /// 有沒有計入成本、零用金（被 Excel 取代或以日報表為準的 App 暫記不計入）
  bool get counted => supersededBy == null && !excelCovered;
  bool get fromExcel => source == 'import';
  Purchase({
    required this.id,
    required this.purchaseDate,
    required this.categoryCode,
    this.supplierName,
    this.vendorSlipNo,
    this.memo,
    required this.amount,
    required this.paidBy,
    required this.reconciled,
    required this.source,
    this.supersededBy,
    this.excelCovered = false,
    this.createdBy,
    this.noReceipt = false,
    this.photoPath,
    this.periodMonth,
    this.nextMonth = false,
    this.billMonth,
    this.costMonthKnown = true,
    this.updatedAtRaw,
  });

  factory Purchase.fromRow(Map<String, dynamic> r) => Purchase(
        id: r['id'] as String,
        purchaseDate: _date(r['purchase_date'])!,
        categoryCode: r['category_code'] as String,
        supplierName: (r['suppliers'] as Map?)?['name'] as String? ?? r['vendor_name'] as String?,
        vendorSlipNo: r['vendor_slip_no'] as String?,
        memo: r['memo'] as String?,
        amount: _d(r['amount']),
        paidBy: r['paid_by'] as String,
        reconciled: r['reconciled'] as bool? ?? false,
        source: r['source'] as String? ?? 'app',
        supersededBy: r['superseded_by'] as String?,
        excelCovered: r['excel_covered_at'] != null,
        createdBy: r['created_by'] as String?,
        noReceipt: r['no_receipt'] as bool? ?? false,
        photoPath: r['photo_path'] as String?,
        periodMonth: _date(r['period_month']),
        // 0187：一對一的關聯，PostgREST 回物件或陣列都接
        nextMonth: switch (r['purchase_cost_shifts']) { final List l => l.isNotEmpty, final Map _ => true, _ => false },
        billMonth: switch (r['purchase_bill_shifts']) {
          [final Map m, ...] || final Map m => _date(m['bill_month']),
          _ => null,
        },
        // 查詢有帶記號欄位（沒有記號是 null）才算讀到；退回不含記號的讀法時這一欄整個不在（GPT63D-01）
        costMonthKnown: r.containsKey('purchase_cost_shifts'),
        updatedAtRaw: r['updated_at'] as String?,
      );
}

class NewPurchase {
  final String storeId;
  final DateTime purchaseDate;
  final String categoryCode;
  final String? supplierId;
  final String? vendorName; // 自行輸入的廠商名稱（不是既有廠商時）
  final String? memo;
  final double amount;
  final String paidBy;
  final String clientRequestId; // 防止網路重送造成重複
  final String? photoRequestId; // 補登時的照片各自存放，避免兩台共用一個照片路徑
  final Map<String, dynamic>? vendorCheck; // 0325 僅補登傳入，與進貨同交易重驗來源及版本
  final Uint8List? photoJpeg; // 送貨單照片（存到 receipts/{店家}/slips/）
  final bool slipDraft; // 照片要不要辨識成銷貨單草稿（有銷貨單分頁的店）
  /// 修改時 null 表示未讀取此欄、保留原值，空字串表示明確清除。
  final String? vendorSlipNo;
  final String? slipVendor; // 銷貨單草稿用的廠商名稱（選既有廠商時也帶名稱）
  final bool noReceipt; // 沒有照片、選了「缺憑」（0043）
  NewPurchase({
    required this.storeId,
    required this.purchaseDate,
    required this.categoryCode,
    this.supplierId,
    this.vendorName,
    this.memo,
    required this.amount,
    required this.paidBy,
    required this.clientRequestId,
    this.photoRequestId,
    this.vendorCheck,
    this.photoJpeg,
    this.slipDraft = false,
    this.slipVendor,
    this.vendorSlipNo,
    this.noReceipt = false,
  });
}

class Product {
  final String id;
  final String name;
  final String category; // 酒水／餐食／雜項（舊資料可能是其他字）
  final String unit;
  final double? parLevel; // 安全量：低於就提醒（老闆 2026-10-16）
  /// 重點品項多久盤一次（0104，老闆 2026-11-13）：daily 每天／weekly 每週／null 不追蹤；只有老闆、店長能設
  final String? countCycle;
  Product(this.id, this.name, this.category, this.unit, {this.parLevel, this.countCycle});
}

/// 某品項最後一次盤點（0104，老闆 2026-11-13：庫存只看「最後盤點量」，不加之後的進貨、不扣銷售）
class LastCount {
  final double qty;
  final DateTime date; // 盤點的營業日
  final DateTime? at; // 盤點時間（資料庫的時間）
  final String? by; // 誰盤的
  const LastCount(this.qty, this.date, {this.at, this.by});
}

/// 盤點送出的結果（0104：一次存完）
class StockSubmitResult {
  final int lines;
  final List<String> overlapped; // 開始盤之後別人也盤過的品項（仍以這次送出的為準）
  final bool repeat; // 同一次重送（之前其實已經存好了）
  const StockSubmitResult(this.lines, {this.overlapped = const [], this.repeat = false});
}

/// 進貨待確認清單的一筆（0104，只有老闆、店長）：
/// pair＝App 那筆已經配到日報表某一筆，但日期、名稱或類別不一樣；unmatched＝日報表已經記過那幾天，卻沒有這一筆
class PurchaseMatch {
  final String kind; // pair / unmatched
  final String appId;
  final DateTime appDate;
  final double amount;
  final String paidBy;
  final String appName;
  final String appCategory;
  final String? photoPath;
  final String? createdName;
  final String? importId;
  final DateTime? importDate;
  final String? importName;
  final String? importCategory;
  final List<String> reasons;
  final bool waiting; // 已經按了「不是同一筆」，等後台重新比對
  const PurchaseMatch({
    required this.kind,
    required this.appId,
    required this.appDate,
    required this.amount,
    required this.paidBy,
    required this.appName,
    required this.appCategory,
    this.photoPath,
    this.createdName,
    this.importId,
    this.importDate,
    this.importName,
    this.importCategory,
    this.reasons = const [],
    this.waiting = false,
  });
  bool get isPair => kind == 'pair';
  /// 只差日期（名稱、類別都對得上）：風險最低，可以一次確認
  bool get dateOnly => isPair && !waiting && reasons.length == 1 && reasons.first == '日期不同';

  factory PurchaseMatch.fromRow(Map<String, dynamic> r) => PurchaseMatch(
        kind: r['kind'] as String,
        appId: r['app_id'] as String,
        appDate: _date(r['app_date'])!,
        amount: _d(r['amount']),
        paidBy: r['paid_by'] as String? ?? 'vendor',
        appName: r['app_name'] as String? ?? '',
        appCategory: r['app_category'] as String? ?? '',
        photoPath: r['photo_path'] as String?,
        createdName: r['created_name'] as String?,
        importId: r['import_id'] as String?,
        importDate: _date(r['import_date']),
        importName: r['import_name'] as String?,
        importCategory: r['import_category'] as String?,
        reasons: [for (final x in (r['reasons'] as List? ?? const [])) x as String],
        waiting: r['waiting'] as bool? ?? false,
      );
}

/// 某品項目前的庫存（老闆 2026-10-16：盤點只看庫存、缺貨提醒）
/// 0087（老闆 2026-11-01）：庫存＝最近一次盤點＋那次盤點之後進貨明細加進來的數量
class StockLevel {
  final double qty; // 目前＝盤點＋之後進貨
  final DateTime? date; // 最近一次盤點的營業日（沒盤過＝null）
  final double purchased; // 盤點之後進貨加進來的
  /// 盤點之後有沒有任何進貨／入庫（進了又全退掉也算有；0203：分得出「不知道」和「剩 0」）
  final bool moved;
  const StockLevel(this.qty, this.date, {this.purchased = 0, bool? moved}) : moved = moved ?? purchased != 0;
  double? get counted => date == null ? null : qty - purchased;
}

/// 進貨的一行品項（purchase_items，0087）
class PurchaseItem {
  String name;
  double qty;
  String? unit;
  double? unitPrice;
  String? productId; // 對應的庫存品項（null＝不入庫存）
  double? stockQty; // 加進庫存幾個「品項單位」（null＝不入庫存）
  String source; // ai＝拍照辨識、manual＝手動
  // 僅表單使用。修正辨識值不改品項來源，換照片時另外判斷哪些手動修改要保留。
  final bool editedInReview;
  bool sure; // 辨識有把握（只在畫面上用，不存）
  bool decided; // 店員已決定要不要入庫存（只在畫面上用；辨識有對應、或讀回已存的＝true）
  /// 拍照辨識建議對應的庫存品項、加幾個（0203 公版「加進庫存」預先帶入用；只在畫面上用，不存）
  String? hintProductId;
  double? hintStockQty;
  PurchaseItem({
    required this.name,
    required this.qty,
    this.unit,
    this.unitPrice,
    this.productId,
    this.stockQty,
    this.source = 'manual',
    this.editedInReview = false,
    this.sure = true,
    bool? decided,
    this.hintProductId,
    this.hintStockQty,
  }) : decided = decided ?? productId != null;
  /// 小計：同資料庫 amount（qty × unit_price，四捨五入到分）
  double get amount => ((unitPrice ?? 0) * qty * 100).round() / 100;
  PurchaseItem copy() => PurchaseItem(
      name: name, qty: qty, unit: unit, unitPrice: unitPrice, productId: productId, stockQty: stockQty,
      source: source, editedInReview: editedInReview, sure: sure, decided: decided,
      hintProductId: hintProductId, hintStockQty: hintStockQty);
  bool get toStock => productId != null && stockQty != null && stockQty != 0;

  /// negate＝退貨：數量、庫存都用負數（明細合計才會等於進貨的負數金額，0006 核銷檢查）
  Map<String, dynamic> toJson({bool negate = false}) => {
        'name': name.trim(),
        'qty': negate ? -qty.abs() : qty.abs(),
        'unit': (unit?.trim().isEmpty ?? true) ? null : unit!.trim(),
        'unit_price': unitPrice ?? 0,
        'product_id': toStock ? productId : null,
        'stock_qty': toStock ? (negate ? -stockQty!.abs() : stockQty!.abs()) : null,
        'source': source,
      };

  factory PurchaseItem.fromRow(Map<String, dynamic> r) => PurchaseItem(
        name: r['item_name'] as String,
        qty: _d(r['qty']).abs(),
        unit: r['unit'] as String?,
        unitPrice: r['unit_price'] == null ? null : _d(r['unit_price']),
        productId: r['product_id'] as String?,
        stockQty: r['stock_qty'] == null ? null : _d(r['stock_qty']).abs(),
        source: r['source'] as String? ?? 'manual',
        decided: true,
      );
}

/// 拍照辨識送貨單的結果（Edge Function slip-read）
class SlipReading {
  final String? vendor;
  final String? vendorSlipNo;
  final DateTime? date;
  final double? total;
  final String? category; // 酒水／餐食／雜項
  final List<PurchaseItem> items;
  final String? notes;
  /// 示範版沒有真的讀照片（只有說明，不是讀不出來）：畫面用一般的提示，不顯示「再讀一次」
  final bool demoOnly;
  SlipReading({this.vendor, this.vendorSlipNo, this.date, this.total, this.category, required this.items, this.notes, this.demoOnly = false});

  static String? _readSlipNo(Object? value) {
    if (value is! String) return null;
    final no = value.trim();
    if (no.runes.length > 100 || no.startsWith('待補-') ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(no) || !RegExp('[0-9０-９]').hasMatch(no)) return null;
    return no;
  }

  factory SlipReading.fromJson(Map<String, dynamic> j) => SlipReading(
        vendorSlipNo: _readSlipNo(j['vendor_slip_no']),
        vendor: j['vendor'] as String?,
        date: j['date'] is String ? DateTime.tryParse(j['date'] as String) : null,
        total: j['total'] == null ? null : _d(j['total']),
        category: j['category'] as String?,
        notes: j['notes'] as String?,
        items: [
          for (final it in (j['items'] as List? ?? const []))
            PurchaseItem(
              name: (it as Map)['name'] as String,
              qty: _d(it['qty']),
              unit: it['unit'] as String?,
              unitPrice: it['unit_price'] == null ? null : _d(it['unit_price']),
              // 老闆 2026-11-06：辨識後直接列進總表，不再問要不要加進庫存
              source: 'ai',
              sure: it['sure'] == true,
              decided: true,
              // 公版「加進庫存」（0203）：辨識建議的品項先帶進確認畫面，店員確認才算
              hintProductId: it['product_id'] as String?,
              hintStockQty: it['stock_qty'] == null ? null : _d(it['stock_qty']),
            ),
        ],
      );
}

/// 進貨的一行品項，加進庫存用（0203 公版）
class StockReceiveLine {
  final String itemId;
  final String name;
  final double qty; // 單據上的數量（退貨是負數）
  final String? unit;
  final bool done; // 已經決定過（加進庫存或不入庫存）
  final String? productId; // 已經加進哪個庫存品項（done 而且 null＝不入庫存）
  final double? stockQty;
  const StockReceiveLine({
    required this.itemId,
    required this.name,
    required this.qty,
    this.unit,
    this.done = false,
    this.productId,
    this.stockQty,
  });
}

/// 一行的決定：productId＝null 是「不入庫存」
class StockReceiveDecision {
  final String itemId;
  final String? productId;
  final double? qty;
  const StockReceiveDecision(this.itemId, this.productId, this.qty);
  Map<String, dynamic> toJson() => {'item': itemId, 'product': productId, 'qty': productId == null ? null : qty};
}

/// 還有品項沒決定要不要加進庫存的進貨（0203 purchase_stock_pending）
class PendingStockPurchase {
  final String id;
  final DateTime date;
  final String? vendor;
  final String categoryCode;
  final double amount;
  final int items; // 還沒決定的品項數
  const PendingStockPurchase({
    required this.id,
    required this.date,
    this.vendor,
    required this.categoryCode,
    required this.amount,
    required this.items,
  });
  factory PendingStockPurchase.fromRow(Map<String, dynamic> r) => PendingStockPurchase(
        id: r['purchase_id'] as String,
        date: DateTime.parse(r['purchase_date'] as String),
        vendor: r['vendor_name'] as String?,
        categoryCode: r['category_code'] as String,
        amount: _d(r['amount']),
        items: (r['items'] as num).toInt(),
      );
}

enum CountStatus { draft, submitted, approved, rejected, voided }

class StockCount {
  final String id;
  final DateTime bizDate;
  final String countedBy;
  final CountStatus status;
  final String? note;
  final int lineCount;
  /// 盤點的時間（GPT63D-11：同一天兩次盤點，列表只寫日期和項數分不出來）
  final DateTime? countedAt;
  StockCount({
    required this.id,
    required this.bizDate,
    required this.countedBy,
    required this.status,
    this.note,
    required this.lineCount,
    this.countedAt,
  });

  factory StockCount.fromRow(Map<String, dynamic> r) => StockCount(
        id: r['id'] as String,
        bizDate: _date(r['biz_date'])!,
        countedBy: r['counted_by'] as String,
        status: CountStatus.values.firstWhere((s) => s.name == r['status'], orElse: () => CountStatus.draft),
        note: r['note'] as String?,
        lineCount: ((r['stock_count_lines'] as List?)?.isNotEmpty ?? false)
            ? ((r['stock_count_lines'] as List).first as Map)['count'] as int? ?? 0
            : 0,
        countedAt: r['counted_at'] == null ? null : DateTime.tryParse(r['counted_at'].toString())?.toLocal(),
      );
}

class CountLine {
  final String productId;
  final String productName;
  final String unit;
  final double qty;
  CountLine(this.productId, this.productName, this.unit, this.qty);
}

/// 資料庫沒給比率（營收 0、沒有資料）照舊是 null；有給就用金額除營收，不用四捨五入過的比率
double? _exactRate(dynamic db, double amount, double revenue) =>
    db == null ? null : (revenue > 0 ? amount / revenue : _dn(db));

/// 有退款時用扣掉退款的營收算；沒有退款照舊（[_exactRate]）
double? _netRate(dynamic db, double amount, Map<String, dynamic>? rev, Map<String, dynamic>? lines) {
  final refund = _d(lines?['refund']);
  if (refund <= 0) return _exactRate(db, amount, _d(rev?['revenue']));
  final net = _d(rev?['revenue']) - refund;
  return net > 0 ? amount / net : null;
}

MonthlySummary summaryFromRows(Map<String, dynamic>? rev, Map<String, dynamic>? cost, DateTime month,
        {Map<String, dynamic>? lines}) =>
    MonthlySummary(
      month: month,
      // 退款／折讓（ops 0288，公版）從營收扣：總覽、損益、打平、Excel 都用扣過的
      revenue: _d(rev?['revenue']) - _d(lines?['refund']),
      guests: (_d(rev?['guests'])).round(),
      avgTicket: _dn(rev?['avg_ticket']),
      dailyAvgTicket: _dn(rev?['daily_avg_ticket']),
      drinksRevenue: _d(rev?['drinks_revenue']),
      foodRevenue: _d(rev?['food_revenue']),
      projectAmount: _d(rev?['project_amount']),
      cash: _d(rev?['cash']),
      card: _d(rev?['credit_card']) + _d(rev?['amex']),
      deposit: _d(rev?['deposit']),
      coffeeRevenue: _d(rev?['coffee_revenue']),
      ramenRevenue: _d(rev?['ramen_revenue']),
      targetAmount: _dn(rev?['target_amount']),
      targetRate: _dn(rev?['target_rate']),
      // 酒水也用金額算（GPT63E-02：總成本率 15.5%、同一頁酒水寫 15.4%）；分母跟資料庫一樣是酒水營收＋專案
      drinkCostRate: _exactRate(cost?['drink_cost_rate'], _d(cost?['drink_cost']), _d(rev?['drinks_revenue']) + _d(rev?['project_amount'])),
      foodCostRate: _dn(cost?['food_cost_rate']),
      // 資料庫的比率已經四捨五入到萬分位（0.1545），App 再四捨五入一次會變 15.4%；
      // 同一頁用金額算的是 15.5%（GPT63D-02）。分母同是 v_monthly_revenue 的營收，改用金額自己算，只在顯示時四捨五入一次
      // 總成本率、雜項率的分母用扣掉退款／折讓的營收（CR-AC-21，跟小掌櫃一樣）；扣完沒有營收就不算比率
      totalCostRate: _netRate(cost?['total_cost_rate'],
          _d(cost?['drink_cost']) + _d(cost?['food_cost']) + _d(cost?['coffee_cost']) + _d(cost?['ramen_cost']), rev, lines),
      miscCostRate: _netRate(cost?['misc_cost_rate'], _d(cost?['misc_cost']), rev, lines),
      purchaseCost: _d(cost?['purchase_cost_excl_misc']),
      miscCost: _d(cost?['misc_cost']),
      drinkCost: _d(cost?['drink_cost']),
      foodCost: _d(cost?['food_cost']),
      totalCost: _d(cost?['drink_cost']) + _d(cost?['food_cost']) + _d(cost?['coffee_cost']) + _d(cost?['ramen_cost']),
      hasCostRecords: cost?['has_cost_records'] as bool? ?? false,
      lineAmounts: lines == null ? null : linesFromJson(lines['lines']) ?? const {},
      deliveryFee: (lines?['delivery_fee'] as num?)?.toDouble() ?? 0,
      cashDiff: (lines?['cash_diff'] as num?)?.toDouble() ?? 0,
      cashDays: (lines?['cash_days'] as num?)?.toInt() ?? 0,
      refund: _d(lines?['refund']),
      cardOwn: _d(lines?['card_own']),
      cardFee: _d(lines?['card_fee']),
    );

DailyRevenue dailyFromRow(Map<String, dynamic> r) =>
    // 退款／折讓（ops 0288，公版才有這兩欄）從那天的營收扣
    DailyRevenue(_date(r['biz_date'])!, _d(r['revenue']) - _d(r['refund']) - _d(r['pos_refund']), (_d(r['guests'])).round(),
        event: r['kind'] == 'event');

double toDouble(dynamic v) => _d(v);
DateTime? toDate(dynamic v) => _date(v);

/// 兩個資料庫給的時間文字是不是同一刻（營收存檔比對「打開之後有沒有人改過」用）。
/// 文字一樣最準；不一樣再換成時間比（網頁版只到毫秒）
bool sameInstant(String? a, String? b) {
  if (a == null || b == null) return a == b;
  if (a == b) return true;
  final x = DateTime.tryParse(a), y = DateTime.tryParse(b);
  return x != null && y != null && x.isAtSameMomentAs(y);
}

/// 那天從收銀機拿走的現金（ops 0361）：合計、幾筆；[parts]＝分幾種（ops 0366：買東西、還員工代墊、放進零用金；
/// 資料庫還沒更新是空的，全部當作買東西）
typedef DrawerOut = ({double amount, int count, List<DrawerPart> parts});

/// 某營業日的 iCHEF：現金，和分得出來的酒水、餐食（只有關帳信、還沒有品項時是 null）
typedef IchefDay = ({double cash, double? drinks, double? food});

/// 日報表那天原本的現金、刷卡、咖啡，不含拉麵、訂金（ops 0388）
typedef DayReport = ({double cash, double card, double coffee});

/// iCHEF 已經含咖啡的日子，酒水、餐食扣掉咖啡之後是多少（不夠扣的從餐食扣，合計不變；跟資料庫 0388 同一套）
({double drinks, double food}) withoutCoffee(double drinks, double food, double coffee) {
  final short = coffee - drinks;
  if (short <= 0) return (drinks: drinks - coffee, food: food);
  return (drinks: 0, food: food > short ? food - short : 0);
}

/// 一天的營收（對應 daily_revenue 的一列，kind = daily）
class RevenueEntry {
  final String? id; // null：新的一天
  final DateTime bizDate;
  final double cash;
  final double creditCard;
  final double amex;
  final double deposit; // 訂金
  final int guests;
  final double drinks;
  final double food;
  final double project; // 專案（成本率計算時併入酒水，與 Excel 相同）
  final double coffee; // 小城外：咖啡
  final double ramen; // 小城外：拉麵
  /// 不算成本率的營收分類合計（ops 0185；只有用自己分類的店，資料庫照 lines 算）
  final double other;
  /// 用自己分類的店（ops 0185）：這一天每個收款方式、營收分類的金額 {id: 金額}；其他店 null。
  /// 有 lines 時，上面的固定欄位是資料庫照「算在哪一格」加總出來的（App 送出時只送 lines）
  final Map<String, double>? lines;
  final String? note;
  final String source; // app / import
  /// 搬家匯入的是哪一批（ops 0168；只有匯出時讀，其他地方是 null）
  final String? fileImportId;
  /// 收款合計跟明細對不上時的差額原因、待核對（ops 0197，修改清單 #33；只有公版讀寫）
  final String? gapReason;
  final bool gapPending;
  /// 打烊實點現金（ops 0237，只有公版；null＝沒填）
  final double? cashCounted;
  /// 點現金時扣掉的找零金（ops 0368，只有點單的店存檔時送；[cashCounted] 已經扣過）
  final double? cashFloat;
  /// 應有現金（「現金」那一個收款方式的金額，資料庫算；只讀）、這天外送平台的抽成（資料庫照當時的抽成 % 算；只讀）。
  /// 點過現金的那天＝點的那時候應該有多少（ops 0387）：之後再收、再退不會讓差額跟著變
  final double? cashExpected;
  final double? deliveryFee;
  /// 有填自己手續費率的刷卡、行動支付（ops 0370，只讀）：這天收了多少、手續費多少，照存的時候的 % 算
  final double cardOwn, cardFee;
  /// 退款／折讓（ops 0288，只有公版）：手記的，記在退款那天、從當天營收扣；點單跨日退款（只讀，點單自己寫）
  final double refund;
  final double posRefund;
  /// 點單跨日退款裡從收銀機退現金的部分（只讀）：應有現金要扣掉
  final double posRefundCash;
  /// 手記退款裡從收銀機退現金的部分（ops 0295，只有公版）：應有現金也要扣掉，不然同一筆退款會再被算成短收
  final double refundCash;
  /// 那天從收銀機拿現金付的貨款（ops 0361，只有公版；另外讀，不會存回去）：應有現金扣掉它，不然會變成短收、損益扣兩次
  final double drawerOut;
  final int drawerCount;
  final List<DrawerPart> drawerParts;
  /// 分開付先收的現金，單還沒收滿、不在營收裡（ops 0387，只讀）：錢已經在抽屜裡。負的＝今天收滿、錢是前一天先收的
  final double posOpenCash;
  /// 點完現金之後，點單又收進來（正）、退出去（負）的現金（ops 0387，只讀）
  final double cashSince;
  /// 什麼時候點的（ops 0387；以前點的沒有）
  final DateTime? cashCountedAt;
  /// 這次存檔是重新點過：打烊點現金，或改了點到的金額（ops 0387，只送不讀）
  final bool recount;
  /// 日報表那天原本的數字（ops 0388，只讀）：只有咖啡該打進 iCHEF 的日子有，拿來跟 iCHEF 比
  final DayReport? report;
  /// iCHEF 的「咖啡」類別那天賣多少（ops 0388，只讀）：只有咖啡該打進 iCHEF、有品項的日子有
  final double? ichefCoffee;
  /// 這天的咖啡整份忘了打進 iCHEF，現金、刷卡照日報表（ops 0388，只讀）
  final bool coffeeOutside;
  /// 這筆最後修改的時間，照資料庫給的文字原樣留著（網頁版的 DateTime 只到毫秒，轉了會對不上）。
  /// 存檔時帶著：打開之後有人改過就存不進去，跳「剛剛有人改過」（收費前報告 資料準確性 8）；null＝不檢查
  final String? updatedAt;
  RevenueEntry({
    this.id,
    required this.bizDate,
    this.cash = 0,
    this.creditCard = 0,
    this.amex = 0,
    this.deposit = 0,
    this.guests = 0,
    this.drinks = 0,
    this.food = 0,
    this.project = 0,
    this.coffee = 0,
    this.ramen = 0,
    this.other = 0,
    this.lines,
    this.note,
    this.source = 'app',
    this.fileImportId,
    this.gapReason,
    this.gapPending = false,
    this.cashCounted,
    this.cashFloat,
    this.cashExpected,
    this.deliveryFee,
    this.cardOwn = 0,
    this.cardFee = 0,
    this.refund = 0,
    this.posRefund = 0,
    this.posRefundCash = 0,
    this.refundCash = 0,
    this.drawerOut = 0,
    this.drawerCount = 0,
    this.drawerParts = const [],
    this.posOpenCash = 0,
    this.cashSince = 0,
    this.cashCountedAt,
    this.recount = false,
    this.report,
    this.ichefCoffee,
    this.coffeeOutside = false,
    this.updatedAt,
  });

  /// 日報表比這裡多（正）、少（負）多少；一樣（或沒有日報表）＝0。有 iCHEF 的日子照 iCHEF，不一樣要有人看一下
  double get reportDiff {
    final r = report;
    if (r == null) return 0;
    final d = r.cash + r.card - (cash + creditCard + amex - ramen);
    return d.abs() < 1 ? 0 : d;
  }

  /// iCHEF 的咖啡比咖啡收入少：漏打，或品項沒放在「咖啡」類別（服務費是照比例分的，差不到 2% 不算）。
  /// 日報表填了咖啡、合計也一樣＝沒有少算，不用提醒
  bool get coffeeShort =>
      !coffeeOutside && ichefCoffee != null && ichefCoffee! < coffee * .98 && ((report?.coffee ?? 0) <= 0 || reportDiff != 0);

  /// 這天要從營收扣的退款（手記＋點單）
  double get refundTotal => refund + posRefund;

  /// 抽屜裡應該剩多少：收的現金 − 退給客人的 − 拿去付貨款的
  double? get cashDue => cashExpected == null ? null : cashExpected! - drawerOut;

  /// 現金溢收（正）／短收（負）：有填實點現金才有
  double? get cashDiff => cashCounted == null || cashDue == null ? null : cashCounted! - cashDue!;

  /// 用自己分類的店：照 [set] 的「算在哪一格」把固定欄位算好（跟資料庫 0185 的觸發器同一套）
  factory RevenueEntry.withLines({
    String? id,
    required DateTime bizDate,
    required Map<String, double> lines,
    required RevenueLineSet set,
    int guests = 0,
    String? note,
    String source = 'app',
    String? fileImportId,
    String? gapReason,
    bool gapPending = false,
    double? cashCounted,
    double? cashFloat,
    double refund = 0,
    double posRefund = 0,
    double posRefundCash = 0,
    double refundCash = 0,
    double posOpenCash = 0,
    double cashSince = 0,
    DateTime? cashCountedAt,
    bool recount = false,
    DrawerOut? drawer,
    String? updatedAt,
  }) {
    final b = set.buckets(lines), own = set.cardOwn(lines);
    return RevenueEntry(
      id: id,
      bizDate: bizDate,
      cash: b.cash,
      creditCard: b.card,
      drinks: b.drink,
      food: b.food,
      other: b.other,
      lines: linesToJson(lines),
      guests: guests,
      note: note,
      source: source,
      fileImportId: fileImportId,
      gapReason: gapReason,
      gapPending: gapPending,
      cashCounted: cashCounted,
      cashFloat: cashFloat,
      // 應有現金跟資料庫一樣扣掉從收銀機退的現金：點單跨日退（ops 0288）＋手記退（ops 0295）；
      // 分開付先收的加進來，點完之後才進出的不算（ops 0387）
      cashExpected: set.cashExpected(lines) - posRefundCash - refundCash + posOpenCash - cashSince,
      deliveryFee: set.deliveryFee(lines),
      cardOwn: own.amount,
      cardFee: own.fee,
      refund: refund,
      posRefund: posRefund,
      posRefundCash: posRefundCash,
      refundCash: refundCash,
      drawerOut: drawer?.amount ?? 0,
      drawerCount: drawer?.count ?? 0,
      drawerParts: drawer?.parts ?? const [],
      posOpenCash: posOpenCash,
      cashSince: cashSince,
      cashCountedAt: cashCountedAt,
      recount: recount,
      updatedAt: updatedAt,
    );
  }

  /// 換掉差額原因、待核對（其他照舊；存檔時沒有差額就清掉）
  RevenueEntry withGap({String? reason, bool pending = false}) =>
      _with((reason?.trim().isEmpty ?? true) ? null : reason!.trim(), pending, (amount: drawerOut, count: drawerCount, parts: drawerParts));

  /// 加上那天從收銀機拿走的現金（沒有＝null）
  RevenueEntry withDrawer(DrawerOut? o) => _with(gapReason, gapPending, o ?? (amount: 0, count: 0, parts: const []));

  RevenueEntry _with(String? gapReason, bool gapPending, DrawerOut drawer) => RevenueEntry(
        id: id,
        bizDate: bizDate,
        cash: cash,
        creditCard: creditCard,
        amex: amex,
        deposit: deposit,
        guests: guests,
        drinks: drinks,
        food: food,
        project: project,
        coffee: coffee,
        ramen: ramen,
        other: other,
        lines: lines,
        note: note,
        source: source,
        fileImportId: fileImportId,
        gapReason: gapReason,
        gapPending: gapPending,
        cashCounted: cashCounted,
        cashFloat: cashFloat,
        cashExpected: cashExpected,
        deliveryFee: deliveryFee,
        cardOwn: cardOwn,
        cardFee: cardFee,
        refund: refund,
        posRefund: posRefund,
        posRefundCash: posRefundCash,
        refundCash: refundCash,
        drawerOut: drawer.amount,
        drawerCount: drawer.count,
        drawerParts: drawer.parts,
        posOpenCash: posOpenCash,
        cashSince: cashSince,
        cashCountedAt: cashCountedAt,
        recount: recount,
        report: report,
        ichefCoffee: ichefCoffee,
        coffeeOutside: coffeeOutside,
        updatedAt: updatedAt,
      );

  /// 差額標記（ops 0197）、實點現金（ops 0237）、退款／折讓（ops 0288）、手記退現金（ops 0295）要送的欄位；只有公版送
  Map<String, dynamic> gapValues() => {
        'gap_reason': gapReason,
        'gap_pending': gapPending,
        'cash_counted': cashCounted,
        if (cashFloat != null) 'cash_float': cashFloat,
        'refund': refund,
        'refund_cash': refundCash > refund ? refund : refundCash,
      };

  /// 收款合計（＝資料庫的 revenue）
  double get received => cash + creditCard + amex + deposit;

  /// 退款記在退款日，當天只有退款時淨收可為負數。分類差額仍用原收款核對。
  double get netReceived => received - refundTotal;

  /// 營業收入明細合計
  double get detailTotal => drinks + food + project + coffee + ramen + other;

  factory RevenueEntry.fromRow(Map<String, dynamic> r) => RevenueEntry(
        id: r['id'] as String,
        bizDate: _date(r['biz_date'])!,
        cash: _d(r['cash']),
        creditCard: _d(r['credit_card']),
        amex: _d(r['amex']),
        deposit: _d(r['deposit']),
        guests: _d(r['guests']).round(),
        drinks: _d(r['drinks_revenue']),
        food: _d(r['food_revenue']),
        project: _d(r['project_amount']),
        coffee: _d(r['coffee_revenue']),
        ramen: _d(r['ramen_revenue']),
        other: _d(r['other_revenue']),
        lines: linesFromJson(r['lines']),
        note: r['note'] as String?,
        source: r['source'] as String? ?? 'app',
        fileImportId: r['file_import_id'] as String?,
        gapReason: r['gap_reason'] as String?,
        gapPending: r['gap_pending'] == true,
        cashCounted: (r['cash_counted'] as num?)?.toDouble(),
        cashExpected: (r['cash_expected'] as num?)?.toDouble(),
        deliveryFee: (r['delivery_fee'] as num?)?.toDouble(),
        cardOwn: _d(r['card_own']),
        cardFee: _d(r['card_fee']),
        refund: _d(r['refund']),
        posRefund: _d(r['pos_refund']),
        posRefundCash: _d(r['pos_refund_cash']),
        refundCash: _d(r['refund_cash']),
        posOpenCash: _d(r['pos_open_cash']),
        cashSince: _d(r['cash_since']),
        cashCountedAt: DateTime.tryParse('${r['cash_counted_at']}')?.toLocal(),
        report: switch (r['report']) {
          final Map m => (cash: _d(m['cash']), card: _d(m['card']), coffee: _d(m['coffee'])),
          _ => null,
        },
        ichefCoffee: (r['ichef_coffee'] as num?)?.toDouble(),
        coffeeOutside: r['coffee_outside'] == true,
        updatedAt: r['updated_at'] as String?,
      );

  /// 用自己分類的店只送 lines（固定欄位由資料庫算；送了舊值會被當成舊版 App 擋下，ops 0185）
  Map<String, dynamic> toValues() => lines != null
      ? {
          'lines': linesToJson(lines!),
          'guests': guests,
          'note': (note?.trim().isEmpty ?? true) ? null : note!.trim(),
        }
      : {
        'cash': cash,
        'credit_card': creditCard,
        'amex': amex,
        'deposit': deposit,
        'guests': guests,
        'drinks_revenue': drinks,
        'food_revenue': food,
        'project_amount': project,
        'coffee_revenue': coffee,
        'ramen_revenue': ramen,
        'note': (note?.trim().isEmpty ?? true) ? null : note!.trim(),
      };
}

/// 某月的租金與人事成本（老闆手動輸入；null＝尚未輸入）
class FixedCosts {
  final double? rent;
  final double? payroll;
  const FixedCosts({this.rent, this.payroll});
}

/// 外送抽成、各自的手續費跟現在的 % 對不上的日子（BIZ-1218 #01、A-19）：每天的抽成照「新增、或金額改了那天」的 % 存（ops 0237、0370），
/// 之後才設或改 %，以前的日子不會自己變。回（那天、存的、照現在的 % 算的），差不到 1 元的不算。
/// [sharedRate]＝那個月全店共用的刷卡費率：那天還沒有自己費率的那幾種，原本是照它算的。
/// 讀不到（店長看不到損益設定）給 null：要用到它的那幾天先不比，不拿別的費率猜（Codex P2）
List<(RevenueEntry, double, double)> deliveryFeeMismatches(List<RevenueEntry> entries, RevenueLineSet set, {double? sharedRate = 0}) {
  if (!set.inUse) return const [];
  (double, double) fees(RevenueEntry e) {
    final own = set.cardOwn(e.lines!), more = own.amount - e.cardOwn;
    if (more != 0 && sharedRate == null) return (0, 0);
    return (
      (e.deliveryFee ?? 0) + e.cardFee + (more > 0 ? more * sharedRate! : 0),
      set.deliveryFee(e.lines!) + own.fee + (more < 0 ? -more * sharedRate! : 0)
    );
  }

  return [
    for (final e in entries)
      if (e.lines != null)
        if (fees(e) case (final had, final now) when (had - now).abs() >= 1) (e, had, now)
  ]..sort((a, b) => a.$1.bizDate.compareTo(b.$1.bizDate));
}

/// 修改營收時，存下去之後這天的抽成會是多少（BIZ-1218 #01：畫面原本照現在的 % 算，存了卻沒變）：
/// 金額跟原本一樣（只改備註、來客數）照原本存的；新增、或金額改了照現在的 %
double deliveryFeeAfterSave(RevenueEntry? existing, Map<String, double> lines, RevenueLineSet set) {
  final now = set.deliveryFee(lines);
  if (existing == null || existing.lines == null) return now;
  Map<String, double> nz(Map<String, double> m) => {for (final e in m.entries) if (e.value != 0) e.key: e.value};
  final a = nz(existing.lines!), b = nz(lines);
  final same = a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
  return same ? existing.deliveryFee ?? 0 : now;
}

/// 損益手動支出明細（0037，老闆專屬）。category：rent 租金／payroll 人事／misc 雜項
class ExpenseItem {
  final String id;
  final String name;
  final String category; // rent / payroll / misc
  final double amount;
  final String? accountId; // 會計科目（ops 0142）
  final String? note; // 備註（損益表上看得到）
  /// 打平自動算怎麼算這筆（ops 0207）：normal 一般固定／one_off 一次性不算／
  /// bimonthly 兩個月繳一次攤一半／sales_tax 營業稅算變動、攤一半。資料庫還沒 0207 時一律 normal
  final String breakevenKind;
  /// 列入待匯款（ops 0262）：null 不列入／rent 租金分頁／salary 薪資分頁（ops 0381）／misc 其他分頁（雜項）。只列這筆所在那個月的帳
  final String? payableKind;
  /// 列入待匯款時下個月幾號匯（ops 0263，1–31，大於那個月天數＝月底）；null＝照待匯款設定的那天（[PayableSettings.dayOf]）
  final int? payableDay;
  /// 同一個月就要付（ops 0364，第 5 批 C-22）：11 月 15 日要繳的營業稅。false＝照舊下個月付
  final bool payableThisMonth;
  /// 有進項發票（ops 0366，第 6 批 C-23；公版一般營業人）：算進這個月的進項稅額
  final bool inputInvoice;
  /// 讀到時的修改時間（改的時候帶著比，打開之後被改過就不存；GPT CR-AC-04）
  final String? updatedAt;
  ExpenseItem(
      {this.updatedAt,
      required this.id,
      required this.name,
      required this.category,
      required this.amount,
      this.accountId,
      this.note,
      this.breakevenKind = 'normal',
      this.payableKind,
      this.payableDay,
      this.payableThisMonth = false,
      this.inputInvoice = false});
  factory ExpenseItem.fromRow(Map<String, dynamic> r) => ExpenseItem(
        id: r['id'] as String,
        name: r['name'] as String,
        category: r['category'] as String,
        amount: (r['amount'] as num).toDouble(),
        accountId: r['account_id'] as String?,
        note: r['note'] as String?,
        breakevenKind: breakevenKindLabels.containsKey(r['breakeven_kind']) ? r['breakeven_kind'] as String : 'normal',
        payableKind: payableKindOf(r['payable_kind']),
        payableDay: payableDayOf(r['payable_day']),
        payableThisMonth: r['payable_this_month'] as bool? ?? false,
        inputInvoice: r['input_invoice'] as bool? ?? false,
        updatedAt: r['updated_at'] as String?,
      );
  /// 匯款日（ops 0263）：1–31 才算，其他當沒填
  static int? payableDayOf(Object? v) => v is num && v >= 1 && v <= 31 ? v.toInt() : null;
  static const categoryLabels = {'rent': '租金', 'payroll': '人事', 'misc': '雜項'};
  /// 「列入待匯款」的選項（ops 0262；列入薪資 ops 0381，老闆 2026-12-27）：null＝不列入
  static const payableKindLabels = {'rent': '列入租金', 'salary': '列入薪資', 'misc': '列入雜項'};
  static String? payableKindOf(Object? v) => payableKindLabels.containsKey(v) ? v as String : null;
  static const breakevenKindLabels = {
    'normal': '一般',
    'one_off': '一次性',
    'bimonthly': '兩個月繳一次',
    'sales_tax': '營業稅',
  };

  /// 新增支出時「打平怎麼算」的預設：名稱有營業稅就選營業稅，其他一般
  static String defaultBreakevenKind(String name) => name.contains('營業稅') ? 'sales_tax' : 'normal';
  /// 常見支出項（可自行輸入其他）。刷卡手續費已改為自動計算（0039），不再放這裡
  static const commonNames = [
    '勞保', '健保', '勞退', '電費', '水費', '電信費', '營業稅', '會計費', '租賃稅', '其他',
  ];
}

/// 損益表的會計科目（ops 0142，老闆專屬）：每家店一份，順序照老闆的損益表
class PlAccount {
  final String id;
  final String name;
  final String category; // 算進損益卡片的哪一大項：rent / payroll / misc
  final String? autoKind; // 自動進來的歸這裡：payroll_base 人事基底、rent_base 租金基底、card_fee 刷卡手續費、purchase_misc 進貨雜項
  final int sortOrder;
  final bool active;
  const PlAccount(
      {required this.id, required this.name, required this.category, this.autoKind, this.sortOrder = 0, this.active = true});
  factory PlAccount.fromRow(Map<String, dynamic> r) => PlAccount(
        id: r['id'] as String,
        name: r['name'] as String,
        category: r['category'] as String,
        autoKind: r['auto_kind'] as String?,
        sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
        active: r['active'] as bool? ?? true,
      );
}

/// 新增支出時點了常用項目（勞保、電費…）要帶入的會計科目：照科目名稱找第一個對得上的（停用的不算）。
/// 找不到回傳 null（不動原本選的）。三份報告 2026-12-04：點「電費」只帶名稱，科目變「未選」。
PlAccount? suggestPlAccount(String item, List<PlAccount> accounts) {
  const keys = {
    '勞保': ['勞健保', '勞保'],
    '健保': ['勞健保', '健保'],
    '勞退': ['退休金', '勞退', '勞健保'],
    '電費': ['水電', '電費'],
    '水費': ['水電', '水費'],
    '瓦斯費': ['水電', '瓦斯'],
    '水電費': ['水電'],
    '電信費': ['郵電', '電信'],
    '網路費': ['郵電', '電信', '網路'],
    '電話費': ['郵電', '電信', '電話'],
    '營業稅': ['營業稅'],
    '會計費': ['會計'],
    '記帳費': ['記帳', '會計'],
    '保全': ['保全'],
    '租賃稅': ['租賃稅'],
    '其他': ['雜項'],
  };
  for (final k in keys[item.trim()] ?? const <String>[]) {
    for (final a in accounts) {
      if (a.active && a.name.contains(k)) return a;
    }
  }
  return null;
}

/// 每月固定支出列入待匯款的月份（ops 0262 payable_months）：幾段 [起, 止)，起空白＝一開始就列、止空白＝一直列。
/// 從某月起列＝補上那個月以後；從某月起不列＝拿掉那個月以後（之前的照舊，所以可以中間停一段再接著列）。
class PayableMonths {
  /// 照時間排好、不重疊也不相連的幾段；止那個月不算
  final List<(DateTime?, DateTime?)> spans;
  const PayableMonths(this.spans);
  static const all = PayableMonths([(null, null)]);
  static const none = PayableMonths([]);
  static DateTime _m(DateTime d) => DateTime(d.year, d.month);

  bool get isEmpty => spans.isEmpty;

  bool contains(DateTime month) {
    final m = _m(month);
    return spans.any((s) => (s.$1 == null || !s.$1!.isAfter(m)) && (s.$2 == null || s.$2!.isAfter(m)));
  }

  /// 從 [month] 起每個月都列
  PayableMonths addFrom(DateTime month) {
    final m = _m(month);
    final keep = [for (final s in spans) if (s.$2 != null && s.$2!.isBefore(m)) s];
    DateTime? start = m;
    for (final s in spans) {
      if (s.$2 != null && s.$2!.isBefore(m)) continue;
      if (s.$1 == null) {
        start = null;
        break;
      }
      if (s.$1!.isBefore(start!)) start = s.$1;
    }
    return PayableMonths([...keep, (start, null)]);
  }

  /// 從 [month] 起都不列（之前的照舊）
  PayableMonths removeFrom(DateTime month) {
    final m = _m(month);
    return PayableMonths([
      for (final s in spans)
        if (s.$1 == null || s.$1!.isBefore(m)) (s.$1, s.$2 == null || s.$2!.isAfter(m) ? m : s.$2),
    ]);
  }

  static String _d(DateTime? d) =>
      d == null ? '' : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-01';

  /// 資料庫的寫法，例如 {[2031-03-01,2031-06-01),[2031-08-01,)}
  String toPg() => '{${spans.map((s) => '${s.$1 == null ? '(' : '['}${_d(s.$1)},${_d(s.$2)})').join(',')}}';

  static final _span = RegExp(r'[\[(]\s*"?([0-9-]*)"?\s*,\s*"?([0-9-]*)"?\s*[\])]');

  /// 讀資料庫的 payable_months（沒有這欄或空白回 null）
  static PayableMonths? parse(Object? v) {
    if (v is! String) return null;
    DateTime? d(String s) => s.isEmpty ? null : _m(DateTime.parse(s));
    return PayableMonths([for (final x in _span.allMatches(v)) (d(x.group(1)!), d(x.group(2)!))]);
  }

  @override
  bool operator ==(Object other) => other is PayableMonths && other.toPg() == toPg();
  @override
  int get hashCode => toPg().hashCode;
}

/// 每月固定支出（0039，老闆專屬）：設一次每個月自動帶入損益明細。category 同 ExpenseItem
class RecurringExpenseItem {
  final String id;
  final String name;
  final String category; // rent / payroll / misc
  final double amount; // 原本的金額（還沒在任何月份改過金額前，每個月都用這個）
  /// 0090（老闆 2026-11-04）：某月起改成的金額（月初 → 金額）。改金額只從那個月起生效，過去月份不變。
  final Map<DateTime, double> amountsFrom;
  final String? accountId; // 會計科目（ops 0142）
  final String? note; // 備註（損益表上看得到）
  /// 列入待匯款（ops 0262）：null 不列入／rent 租金分頁／salary 薪資分頁（ops 0381）／misc 其他分頁（雜項）。
  /// [payableMonths] 是哪幾個月的帳自動列進待匯款（可以中間停一段再接著列）
  final String? payableKind;
  final PayableMonths? payableMonths;
  /// 列入待匯款時每個月幾號匯（ops 0263）；null＝照待匯款設定的那天
  final int? payableDay;
  /// 哪幾個月有進項發票（ops 0366）：從打勾的那個月起；null＝沒有
  final PayableMonths? invoiceMonths;
  RecurringExpenseItem(
      {required this.id,
      required this.name,
      required this.category,
      required this.amount,
      this.amountsFrom = const {},
      this.accountId,
      this.note,
      this.payableKind,
      this.payableMonths,
      this.payableDay,
      this.invoiceMonths});
  factory RecurringExpenseItem.fromRow(Map<String, dynamic> r) => RecurringExpenseItem(
        id: r['id'] as String,
        name: r['name'] as String,
        category: r['category'] as String,
        amount: (r['amount'] as num).toDouble(),
        accountId: r['account_id'] as String?,
        note: r['note'] as String?,
        amountsFrom: {
          for (final a in (r['recurring_expense_amounts'] as List? ?? const []))
            DateTime.parse(a['from_month'] as String): (a['amount'] as num).toDouble(),
        },
        payableKind: ExpenseItem.payableKindOf(r['payable_kind']),
        payableMonths: PayableMonths.parse(r['payable_months']),
        payableDay: ExpenseItem.payableDayOf(r['payable_day']),
        invoiceMonths: PayableMonths.parse(r['input_invoice_months']),
      );

  /// 這個月有沒有進項發票（ops 0366）
  bool invoiceIn(DateTime month) => invoiceMonths?.contains(month) ?? false;

  /// 這個月的帳有沒有列進待匯款（ops 0262）：回租金／薪資／雜項，沒列回 null
  String? payableIn(DateTime month) {
    if (payableKind == null || payableMonths == null) return null;
    return payableMonths!.contains(month) ? payableKind : null;
  }

  /// 這個月沒列、之後從哪個月起又列（ops 0262，中間停一段的情況）；沒有回 null
  DateTime? payableResumesAfter(DateTime month) {
    if (payableKind == null || payableMonths == null) return null;
    final m = DateTime(month.year, month.month);
    if (payableMonths!.contains(m)) return null;
    DateTime? next;
    for (final s in payableMonths!.spans) {
      if (s.$1 != null && s.$1!.isAfter(m) && (next == null || s.$1!.isBefore(next))) next = s.$1;
    }
    return next;
  }

  /// 這個月還沒開始算（新增時選了從哪個月起，之前的月份不列；第四份報告 #13）
  bool notStartedBy(DateTime month) {
    if (amount != 0 || amountsFrom.isEmpty) return false;
    final m = DateTime(month.year, month.month);
    return amountsFrom.keys.every((k) => k.isAfter(m));
  }

  /// 這幾項最早寫了「從哪個月起」的那個月（有金額的才算）；沒寫的每個月都算、看不出從哪時候開始，不列入
  static DateTime? firstMonthOf(Iterable<RecurringExpenseItem> items) {
    DateTime? first;
    for (final x in items) {
      for (final MapEntry(key: m, value: amount) in x.amountsFrom.entries) {
        if (amount != 0 && (first == null || m.isBefore(first))) first = m;
      }
    }
    return first;
  }

  /// 某個月的金額＝那個月（含）以前最近一次改的金額；都沒改過就用原本的金額
  double amountFor(DateTime month) {
    final m = DateTime(month.year, month.month);
    DateTime? best;
    for (final k in amountsFrom.keys) {
      if (!k.isAfter(m) && (best == null || k.isAfter(best))) best = k;
    }
    return best == null ? amount : amountsFrom[best]!;
  }
}

/// 成員管理：店家成員（含 Email，只有老闆看得到）
class MemberInfo {
  final String userId;
  final String displayName;
  final Role role;
  final bool active;
  final String email;

  /// 權限開關（ops 0275 member_perm_list；舊的 store_member_list 沒有＝照身分）：
  /// [perms] 存在資料庫的那幾塊、[effective] 11 塊現在實際開著還是關著（null＝資料庫還沒更新）
  final Perms perms;
  final Map<String, bool>? effective;

  /// 11 塊現在的樣子、這家店他這個身分的預設（ops 0377；null＝資料庫還沒更新）
  final Perms? state, base;

  /// 跟預設不一樣的那幾塊＝老闆替他單獨調過的
  Perms get adjustedPerms => state == null || base == null ? perms : permDiff(state!, base!);
  Set<String> get adjusted => adjustedPerms.keys.toSet();
  final String? label;
  final bool kiosk; // 店裡打卡平板的公用帳號：只能打卡，不調權限
  MemberInfo(
      {required this.userId,
      required this.displayName,
      required this.role,
      required this.active,
      required this.email,
      this.perms = const {},
      this.effective,
      this.state,
      this.base,
      this.label,
      this.kiosk = false});
  factory MemberInfo.fromRow(Map<String, dynamic> r) => MemberInfo(
        userId: r['user_id'] as String,
        displayName: r['display_name'] as String? ?? '',
        role: roleFrom(r['role'] as String),
        active: r['active'] as bool? ?? true,
        email: r['email'] as String? ?? '',
        perms: parsePerms(r['perms']),
        effective: r['effective'] is Map ? {for (final e in parsePerms(r['effective']).entries) e.key: e.value == true} : null,
        state: r['state'] is Map ? parsePerms(r['state']) : null,
        base: r['base'] is Map ? parsePerms(r['base']) : null,
        label: r['label'] as String?,
        kiosk: r['kiosk'] == true,
      );

  /// 名單上顯示的身分：自訂成員顯示稱呼（例如「會計」）
  String get roleText => label ?? roleLabel(role);

  MemberInfo withPerms(Perms p, String? lbl, {Perms? state, Perms? base}) => MemberInfo(
      userId: userId,
      displayName: displayName,
      role: role,
      active: active,
      email: email,
      perms: p,
      effective: state == null ? effective : {for (final e in state.entries) e.key: e.value == true},
      state: state ?? this.state,
      base: base ?? this.base,
      label: lbl,
      kiosk: kiosk);
}

/// 成員管理：還沒被使用的邀請
class MemberInvite {
  final String id;
  final String displayName;
  final Role role;
  final DateTime createdAt;
  final DateTime expiresAt;
  final String? invitedBy; // 誰發的（0068：店長只能取消自己發的）
  final bool kiosk; // 打卡用帳號的邀請碼（0164）：在「打卡開始使用」重新產生，不從成員管理重發
  /// 加入後班表怎麼辦（ops 0204）：new 新增到班表／person 對到 [shiftPersonId]／none 或 null 不動班表
  final String? shiftMode;
  final String? shiftPersonId;

  /// 自訂成員的邀請（ops 0275）：稱呼，例如「會計」
  final String? label;

  /// 這張邀請的開關（ops 0275；0377 起一般身分的也有）：跟身分原本不一樣的那幾塊；重發時照樣帶過去
  final Perms perms;
  MemberInvite(
      {required this.id,
      required this.displayName,
      required this.role,
      required this.createdAt,
      required this.expiresAt,
      this.invitedBy,
      this.kiosk = false,
      this.shiftMode,
      this.shiftPersonId,
      this.label,
      this.perms = const {}});
  bool get expired => expiresAt.isBefore(DateTime.now());
  MemberInvite withPerms(Perms p) => MemberInvite(
      id: id,
      displayName: displayName,
      role: role,
      createdAt: createdAt,
      expiresAt: expiresAt,
      invitedBy: invitedBy,
      kiosk: kiosk,
      shiftMode: shiftMode,
      shiftPersonId: shiftPersonId,
      label: label,
      perms: p);
  factory MemberInvite.fromRow(Map<String, dynamic> r) => MemberInvite(
        id: r['id'] as String,
        displayName: r['display_name'] as String? ?? '',
        role: roleFrom(r['role'] as String),
        createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
        expiresAt: DateTime.parse(r['expires_at'] as String).toLocal(),
        invitedBy: r['invited_by'] as String?,
        kiosk: r['kiosk'] == true,
        shiftMode: r['shift_mode'] as String?,
        shiftPersonId: r['shift_person_id'] as String?,
        label: r['label'] as String?,
        perms: parsePerms(r['perms']));
}

/// 廠商銷貨單（小城外：掃描單據整理；只是明細參考，不影響成本率）
class VendorSlipLine {
  final int lineNo;
  final String? itemCode;
  final String itemName;
  final double qty;
  final String? unit;
  final double? unitPrice;
  final double amount;
  VendorSlipLine(this.lineNo, this.itemCode, this.itemName, this.qty, this.unit, this.unitPrice, this.amount);
}

class VendorSlip {
  final String id;
  final String vendor;
  final String slipNo;
  final DateTime date;
  final double total;
  final String? note;
  final List<VendorSlipLine> lines;
  final String status; // draft＝文字辨識草稿待確認、confirmed＝已確認
  final String source; // manual／ocr／app
  final String? sourceFile;
  final DateTime? periodMonth; // 歸屬月份（Dropbox「M月份」資料夾）；修改時 null＝維持原本
  final String? photoPath; // App 拍的送貨單照片（0034）
  /// 當初那筆進貨的類別、付款方式、填表人／請款人（由 photo_path 對回 purchases；對不到是 null）
  String? categoryCode;
  String? paidBy;
  String? filer;
  VendorSlip(this.id, this.vendor, this.slipNo, this.date, this.total, this.note, this.lines,
      {this.status = 'confirmed', this.source = 'manual', this.sourceFile, this.periodMonth, this.photoPath});
  bool get isDraft => status == 'draft';
  factory VendorSlip.fromRow(Map<String, dynamic> r) => VendorSlip(
        r['id'] as String,
        r['vendor'] as String,
        r['slip_no'] as String,
        _date(r['slip_date'])!,
        _d(r['total']),
        r['note'] as String?,
        ((r['vendor_slip_lines'] as List?) ?? [])
            .map((l) => VendorSlipLine(
                  (l['line_no'] as num).toInt(),
                  l['item_code'] as String?,
                  l['item_name'] as String,
                  _d(l['qty']),
                  l['unit'] as String?,
                  l['unit_price'] == null ? null : _d(l['unit_price']),
                  _d(l['amount']),
                ))
            .toList()
          ..sort((a, b) => a.lineNo.compareTo(b.lineNo)),
        status: r['status'] as String? ?? 'confirmed',
        source: r['source'] as String? ?? 'manual',
        sourceFile: r['source_file'] as String?,
        photoPath: r['photo_path'] as String?,
      );
}


/// 從進貨紀錄統計各類別常用廠商：廠商資料的名稱 > 自行輸入的名稱 > 摘要「廠商(品項)」括號前的名稱 >
/// 出現 2 次以上、像店名的摘要。每類取次數最多的 4 個
/// paidBy 有給時只統計該付款方式的進貨（月結廠商／零用金分開提示，Codex 審查）
Map<String, List<String>> vendorHintsFromRows(List<Map<String, dynamic>> rows, {String? paidBy}) {
  final strong = <String, Map<String, int>>{}; // 確定是廠商
  final weak = <String, Map<String, int>>{}; // 可能是品項，出現 2 次以上才採用
  for (final r in rows) {
    if (paidBy != null && (r['paid_by'] as String? ?? 'vendor') != paidBy) continue;
    final cat = r['category_code'] as String;
    final sup = (r['suppliers'] as Map?)?['name'] as String?;
    final vn = r['vendor_name'] as String?;
    final memo = (r['memo'] as String?)?.trim() ?? '';
    String? name;
    var sure = true;
    if (sup != null && sup.isNotEmpty) {
      name = sup;
    } else if (vn != null && vn.trim().isNotEmpty) {
      name = vn.trim();
    } else {
      final m = RegExp(r'^([^()（）]{2,10})\s*[(（]').firstMatch(memo);
      if (m != null) {
        name = m.group(1)!.trim();
      } else if (memo.length >= 2 && memo.length <= 8 && !RegExp(r'[\s.\d@*/]').hasMatch(memo)) {
        name = memo;
        sure = false;
      }
    }
    if (name == null) continue;
    // 「德哥(水果)」→「德哥」
    name = name.replaceAll(RegExp(r'\s*[(（].*$'), '').trim();
    if (name.length < 2) continue;
    final bucket = (sure ? strong : weak).putIfAbsent(cat, () => {});
    bucket[name] = (bucket[name] ?? 0) + 1;
  }
  final out = <String, List<String>>{};
  for (final cat in {...strong.keys, ...weak.keys}) {
    final counts = <String, int>{...?strong[cat]};
    weak[cat]?.forEach((k, v) {
      if (v >= 2 && !counts.containsKey(k)) counts[k] = v;
    });
    final list = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    if (list.isNotEmpty) out[cat] = list.take(4).map((e) => e.key).toList();
  }
  return out;
}

/// 日報表月結廠商名稱（老闆 2026-10-13：新增進貨的月結廠商可以從清單選）：
/// 取匯入進貨的摘要，去掉括號說明（「信功(五花肉)」→「信功」），依出現次數排序
List<String> excelVendorNamesFromRows(List<Map<String, dynamic>> rows) {
  final counts = <String, int>{};
  for (final r in rows) {
    final memo = (r['memo'] as String?)?.trim() ?? '';
    final name = memo.replaceAll(RegExp(r'\s*[(（].*$'), '').trim();
    if (name.length < 2 || name.length > 20 || RegExp(r'^[\d\s.,/~-]+$').hasMatch(name)) continue;
    counts[name] = (counts[name] ?? 0) + 1;
  }
  final list = counts.entries.toList()..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
  return [for (final e in list) e.key];
}

/// 常用廠商提示，月結廠商與零用金分開
typedef VendorHints = ({Map<String, List<String>> vendor, Map<String, List<String>> petty});

/// 班表上的人（正職 full／兼職 part）
class ShiftPerson {
  final String id;
  final String name; // 班表上的稱呼（暱稱）；照片辨識、排班都靠它
  final String? fullName; // 全名（0125，老闆、店長填）
  final String kind; // full / part
  final int sortOrder;
  final DateTime? hireDate;
  final bool active;
  final String? roleCode; // 班別（例 B／R）
  final String? userId; // 對應的 App 帳號（0125：由老闆、店長指定）
  final bool userVerified; // 對應已經生效（老闆指定、店長替別人指定）；0125 之前自己選的要重新指定一次才算
  final String? linkId; // 0098：兩家店是同一個人（同一個 link_id）；連結只有老闆能做（shift_link_people）
  final bool supportOnly; // ops 0252：只來支援＝在名單上、能打卡，自動排班不排他（手動排的照舊）
  ShiftPerson(
      {required this.id,
      required this.name,
      this.fullName,
      this.kind = 'full',
      this.sortOrder = 0,
      this.hireDate,
      this.active = true,
      this.roleCode,
      this.userId,
      this.userVerified = false,
      this.linkId,
      this.supportOnly = false}) {
    if (id.isNotEmpty) {
      rememberPersonLabel(id, label);
      rememberPersonFullName(id, (fullName ?? '').isEmpty ? name : fullName!);
    }
  }
  bool get isFull => kind == 'full';

  /// 同一個人、不再加入排班（員工離職：lib/screens/staff_leave.dart）
  ShiftPerson asInactive() => ShiftPerson(
      id: id,
      name: name,
      fullName: fullName,
      kind: kind,
      sortOrder: sortOrder,
      hireDate: hireDate,
      active: false,
      roleCode: roleCode,
      userId: userId,
      userVerified: userVerified,
      linkId: linkId,
      supportOnly: supportOnly);

  /// 離職的人回到名單（lib/screens/staff_leave.dart 的 rejoinStaff）
  ShiftPerson asActive() => ShiftPerson(
      id: id,
      name: name,
      fullName: fullName,
      kind: kind,
      sortOrder: sortOrder,
      hireDate: hireDate,
      active: true,
      roleCode: roleCode,
      userId: userId,
      userVerified: userVerified,
      linkId: linkId,
      supportOnly: supportOnly);

  /// 顯示用：有全名只顯示全名（老闆 2026-11-18）；同店有人同名才加稱呼（第 5 批 D-12）
  String get label => personLabel(name, fullName, twin: isNameTwin(id));

  /// 窄的地方（班表格子的名字欄）只放全名；同店有人同名就放稱呼（同一家店的稱呼不會重複）
  String get shortLabel => (fullName == null || fullName!.isEmpty || isNameTwin(id)) ? name : fullName!;
  factory ShiftPerson.fromRow(Map<String, dynamic> r) => ShiftPerson(
        id: r['id'] as String,
        name: r['name'] as String,
        fullName: r['full_name'] as String?,
        kind: r['kind'] as String? ?? 'full',
        sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
        hireDate: _date(r['hire_date']),
        active: r['active'] as bool? ?? true,
        roleCode: r['role_code'] as String?,
        userId: r['user_id'] as String?,
        userVerified: r['user_verified_at'] != null,
        linkId: r['link_id'] as String?,
        supportOnly: r['support_only'] as bool? ?? false,
      );

  /// 改「這家店排班／只來支援」（ops 0252）
  ShiftPerson withSupportOnly(bool v) => ShiftPerson(
      id: id,
      name: name,
      fullName: fullName,
      kind: kind,
      sortOrder: sortOrder,
      hireDate: hireDate,
      active: active,
      roleCode: roleCode,
      userId: userId,
      userVerified: userVerified,
      linkId: linkId,
      supportOnly: v);
}

/// 班別與上班時間清單的一項（0075）：kind code＝班別（例 B＝17:00-00:30）、range＝兼職時段
class ShiftMarkOption {
  final String id;
  final String kind;
  final String mark;
  final String? timeRange;
  final int sortOrder;
  final bool hidden; // 0113：停用（排過的班別不能刪、不能改時段；選單不出現，舊格子時數照算）
  final String? label; // ops 0196：中文名稱（例「午班」；公版畫面有就顯示名稱，代碼照舊）
  final int breakMinutes; // ops 0367：中間休息幾分鐘，不算工時
  final String? breakStart; // ops 0367：兩頭班從幾點開始空班（例 14:00）；null＝幾點休看現場
  const ShiftMarkOption(
      {this.id = '',
      required this.kind,
      required this.mark,
      this.timeRange,
      this.sortOrder = 0,
      this.hidden = false,
      this.label,
      this.breakMinutes = 0,
      this.breakStart});
  bool get isCode => kind == 'code';

  /// 時段連休息寫成一個字串（[ShiftSpan]）：算時數、顯示都用這個；[timeRange] 只有起訖
  String? get span => timeRange == null ? null : shiftSpanCode(timeRange!, breakMinutes, breakStart);
  factory ShiftMarkOption.fromRow(Map<String, dynamic> r) => ShiftMarkOption(
        id: r['id'] as String,
        kind: r['kind'] as String,
        mark: r['mark'] as String,
        timeRange: r['time_range'] as String?,
        sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
        hidden: r['hidden'] == true,
        label: (r['label'] as String?)?.trim().isEmpty == true ? null : r['label'] as String?,
        breakMinutes: (r['break_minutes'] as num?)?.toInt() ?? 0,
        breakStart: r['break_start'] as String?,
      );
}

class ShiftOptions {
  final List<ShiftMarkOption> items;
  const ShiftOptions(this.items);
  /// 選單用：停用的班別不列
  List<ShiftMarkOption> get codes => items.where((x) => x.isCode && !x.hidden).toList();
  /// 算時數、說明用：含停用的（舊格子時數照算）
  List<ShiftMarkOption> get allCodes => items.where((x) => x.isCode).toList();
  List<String> get ranges => [for (final x in items) if (!x.isCode && !x.hidden) x.mark];
}

/// 班表一格的修改紀錄（0113；只有老闆店長讀得到）
class ShiftChange {
  final String changeId; // 同一次修改（App 一次請求）
  final DateTime at;
  final String? actorName;
  final String source; // manual／plan（自動排班公布）／photo（照片套用）／undo（還原）
  final String personId;
  final DateTime workDate;
  final String? before;
  final String? after;
  const ShiftChange(
      {required this.changeId,
      required this.at,
      this.actorName,
      required this.source,
      required this.personId,
      required this.workDate,
      this.before,
      this.after});
  factory ShiftChange.fromRow(Map<String, dynamic> r) => ShiftChange(
        changeId: r['change_id'] as String,
        at: DateTime.parse(r['at'] as String),
        actorName: r['actor_name'] as String?,
        source: r['source'] as String? ?? 'manual',
        personId: r['person_id'] as String,
        workDate: DateTime.parse(r['work_date'] as String),
        before: r['before_mark'] as String?,
        after: r['after_mark'] as String?,
      );
}

/// 老闆替班表人員指定帳號時可以選的人（0113）
class ShiftAccountCandidate {
  final String userId;
  final String name;
  final String role;
  final String? personId; // 目前綁在誰身上
  final String? personName;
  final bool verified;
  const ShiftAccountCandidate(
      {required this.userId, required this.name, required this.role, this.personId, this.personName, this.verified = false});
  factory ShiftAccountCandidate.fromRow(Map<String, dynamic> r) => ShiftAccountCandidate(
        userId: r['user_id'] as String,
        name: (r['display_name'] as String?) ?? '',
        role: r['role'] as String? ?? '',
        personId: r['person_id'] as String?,
        personName: r['person_name'] as String?,
        verified: r['verified'] == true,
      );
}

/// 每人每月手動填的數字
class ShiftStats {
  final double? shouldOff; // 本月應休
  final double? prevUnused; // 原未休特休
  final double? compUnused; // 未休／補休（小城外）
  final double? specialTotal; // 累計特休（小城外）
  const ShiftStats({this.shouldOff, this.prevUnused, this.compUnused, this.specialTotal});
  factory ShiftStats.fromRow(Map row) => ShiftStats(
      shouldOff: _dn(row['should_off']), prevUnused: _dn(row['prev_unused_special']),
      compUnused: _dn(row['comp_unused']), specialTotal: _dn(row['special_total']));
  List<double?> get values => [shouldOff, prevUnused, compUnused, specialTotal];
}

/// 一張原始班表照片
class ShiftPhoto {
  final String id;
  final String path;
  final DateTime? uploadedAt;
  const ShiftPhoto(this.id, this.path, this.uploadedAt);
}

/// 照片辨識草稿（0070）：pending 辨識中、ready 待確認、failed 失敗
class ShiftDraft {
  final String id;
  final String status;
  final DateTime createdAt;
  final String? processedAtRaw; // 原字串，套用時原樣送回（資料庫比對用）
  final String? message;
  final int? photoCount;
  final List<ShiftDraftPerson> people;
  final Map<String, Map<int, String>> entries; // 人名 → 日 → 記號
  final Map<int, String> notes;
  final Map<String, ShiftStats> stats;
  final List<String> warnings;
  ShiftDraft({
    required this.id,
    required this.status,
    required this.createdAt,
    this.processedAtRaw,
    this.message,
    this.photoCount,
    this.people = const [],
    this.entries = const {},
    this.notes = const {},
    this.stats = const {},
    this.warnings = const [],
  });
  bool get isPending => status == 'pending';
  bool get isReady => status == 'ready';
  bool get isFailed => status == 'failed';
  int get cellCount => entries.values.fold(0, (a, e) => a + e.length);

  factory ShiftDraft.fromRow(Map<String, dynamic> r) {
    final d = (r['draft'] as Map?)?.cast<String, dynamic>() ?? const {};
    Map<int, String> days(dynamic m) => {
          for (final e in ((m as Map?) ?? const {}).entries)
            if (int.tryParse('${e.key}') != null) int.parse('${e.key}'): '${e.value}'
        };
    final people = [
      for (final p in (d['people'] as List?) ?? const [])
        if (p is Map && (p['name'] ?? '').toString().trim().isNotEmpty)
          ShiftDraftPerson(p['name'].toString().trim(), p['kind'] == 'part' ? 'part' : 'full')
    ];
    final entries = {
      for (final e in ((d['entries'] as Map?) ?? const {}).entries) e.key.toString().trim(): days(e.value)
    };
    for (final n in entries.keys) {
      if (!people.any((p) => p.name == n)) people.add(ShiftDraftPerson(n, 'full'));
    }
    return ShiftDraft(
      id: r['id'] as String,
      status: r['status'] as String,
      createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
      processedAtRaw: r['processed_at'] as String?,
      message: r['message'] as String?,
      photoCount: (r['photo_count'] as num?)?.toInt(),
      people: people,
      entries: entries,
      notes: days(d['notes']),
      stats: {
        for (final e in ((d['stats'] as Map?) ?? const {}).entries)
          if (e.value is Map) e.key.toString().trim(): ShiftStats.fromRow(e.value as Map),
      },
      warnings: [for (final w in (d['warnings'] as List?) ?? const []) '$w'],
    );
  }
}

class ShiftDraftPerson {
  final String name;
  final String kind;
  const ShiftDraftPerson(this.name, this.kind);
}

/// 一個月的班表
/// 離職日（最後工作日）在 [month] 之前的人，這個月當成不再加入排班：沒有班就不列、自動排班不排
/// （重測 12/10：小白最後工作日 12/31，明年 1 月班表還列著他）。之前有班的月份照樣列。
List<ShiftPerson> withLeaveDates(List<ShiftPerson> people, Map<String, DateTime> leave, DateTime month) {
  final start = DateTime(month.year, month.month);
  return [
    for (final p in people)
      if (p.active && (leave[p.id]?.isBefore(start) ?? false)) p.asInactive() else p,
  ];
}

class ShiftMonth {
  final DateTime month;
  final List<ShiftPerson> people;
  final Map<String, Map<int, String>> marks; // 人 → 日 → 記號（V／休／指休／O）
  final Map<int, String> notes; // 日 → 備註
  final Map<String, ShiftStats> stats; // 人 → 手動填的數字
  final List<ShiftPhoto> photos; // 原始班表照片（0070 起一個月可以多張，依上傳順序）
  final ShiftDraft? draft; // 照片辨識草稿（只有老闆／店長讀得到；沒有或已處理是 null）
  final ShiftOptions? options; // 班別與上班時間清單（0075）
  ShiftMonth(this.month, this.people, this.marks, this.notes, this.stats, this.photos, [this.draft, this.options]) {
    rememberNameTwins([for (final p in people) (id: p.id, name: p.name, fullName: p.fullName)]);
  }

  int get days => DateTime(month.year, month.month + 1, 0).day;
  String? mark(String personId, int day) => marks[personId]?[day];
  bool hasActivePerson(String? personId) => people.any((p) => p.active && p.id == personId);
  /// 這個月的班表要不要列這個人：顯示中的人，或已隱藏但這個月有排班（2026-12-01：
  /// 隱藏只是之後不再列，已經排好的月份照樣看得到、照樣算統計和時數）
  bool shows(ShiftPerson p) => p.active || (marks[p.id]?.isNotEmpty ?? false);
  /// 月休（休＋指休）；特休另計、不算月休（老闆紙本班表的算法，0072）
  static bool isOff(String? m) => m == '休' || m == '指休';
  static bool isLeave(String? m) => m == '特休';
  /// 請假（病假、事假；[absenceMarks]）
  static bool isAbsence(String? m) => absenceMarks.contains(m);
  /// 當天沒上班（休、指休、特休、病假、事假）
  static bool isAway(String? m) => awayMarks.contains(m);
  /// 有排班（V、O、班別代碼、時段）＝上班；休假、請假、空白＝沒上班
  static bool isOn(String? m) => m != null && m.isNotEmpty && !isAway(m);
  static bool isRange(String? m) => m != null && m.contains(':') && m.contains('-');

  /// 一格的時數：時段照實際（過午夜算隔天，扣掉中間的休息；[ShiftSpan]）；班別代碼查表；其他 0
  static double hoursOf(String? m, Map<String, double> codeHours) =>
      m == null ? 0 : isRange(m) ? ShiftSpan.parse(m)?.hours ?? 0 : codeHours[m] ?? 0;

  double hours(String personId, Map<String, double> codeHours, {int? throughDay}) => (marks[personId] ?? {})
      .entries
      .where((e) => throughDay == null || e.key <= throughDay)
      .fold(0.0, (a, e) => a + hoursOf(e.value, codeHours));
  /// 人力＝當天 V＋O 的人數
  int staffing(int day) => people.where((p) => isOn(mark(p.id, day))).length;
  int offDays(String personId) => (marks[personId] ?? {}).values.where(isOff).length;
  int leaveDays(String personId) => (marks[personId] ?? {}).values.where(isLeave).length;
  int workDays(String personId) => (marks[personId] ?? {}).values.where(isOn).length;
}

// ---------------- 交接事項與工作提醒（0031） ----------------

/// 營業日：換日時間（這家店的設定，預設凌晨 6 點；ops 0273）前算前一天（酒吧凌晨還在營業）
DateTime bizToday([DateTime? now]) {
  final n = now ?? taipeiNow(); // 台北時間，不用手機時間（健檢 2026-11-01）
  // 用年月日推前一天（DateTime 會自動處理月初、年初），不用減 24 小時：換季那天手機本地的一天不是 24 小時
  return beforeBizCutoff(n.hour * 60 + n.minute) ? DateTime(n.year, n.month, n.day - 1) : DateTime(n.year, n.month, n.day);
}

/// [d] 是不是今天這個營業日（訂位的日期就是營業日：凌晨的時段也記在前一天）
bool isSameBizDay(DateTime d, [DateTime? now]) {
  final t = bizToday(now);
  return d.year == t.year && d.month == t.month && d.day == t.day;
}

/// 營業日所在的月份（1 號）：每月 1 號凌晨 6 點前還算上個月最後一天，班表要先看到「今天」那個月
DateTime bizMonth([DateTime? now]) {
  final t = bizToday(now);
  return DateTime(t.year, t.month);
}

class HandoverNote {
  final String id;
  final String body;
  final String? photoPath;
  final String authorId;
  final String authorName;
  final DateTime createdAt;
  final DateTime? resolvedAt;
  final String? resolvedName;
  final Map<String, String> readers; // userId → 名字
  final DateTime? editedAt; // 內容最後修改時間（0044：任何成員都能改）
  final String? editedName;
  final List<HandoverItem> items; // 打勾清單（0060）；舊的交接沒有清單
  final bool important; // ⚠ 重要：會發到 LINE 群組（0079）
  final HandoverFor target; // 給誰、哪一班（ops 0199，選填）
  /// 內容被改寫的紀錄（ops 0265，驗收報告 GPT63C 03）：改之前的內容、誰、幾點改的；舊的在前
  final List<HandoverRevision> revisions;
  HandoverNote({
    required this.id,
    required this.body,
    this.photoPath,
    required this.authorId,
    required this.authorName,
    required this.createdAt,
    this.resolvedAt,
    this.resolvedName,
    this.readers = const {},
    this.editedAt,
    this.editedName,
    this.items = const [],
    this.important = false,
    this.target = HandoverFor.none,
    this.revisions = const [],
  });
  bool get resolved => resolvedAt != null;
  /// 最後一次改內容（說明或清單）：只改清單時交接本身的修改時間不會動，看修改紀錄
  DateTime? get lastEditedAt {
    final r = revisions.isEmpty ? null : revisions.last.editedAt;
    if (editedAt == null) return r;
    if (r == null) return editedAt;
    return r.isAfter(editedAt!) ? r : editedAt;
  }
  String? get lastEditedName {
    final at = lastEditedAt;
    if (at == null) return null;
    if (revisions.isNotEmpty && revisions.last.editedAt == at) return revisions.last.editedName;
    return editedName;
  }
  int get itemsLeft => items.where((i) => !i.done).length;
  /// 對我來說是未讀：不是我寫的、我沒讀過、還沒處理
  bool unreadFor(String? me) => !resolved && me != null && authorId != me && !readers.containsKey(me);

  factory HandoverNote.fromRow(Map<String, dynamic> r) => HandoverNote(
        id: r['id'] as String,
        body: r['body'] as String,
        photoPath: r['photo_path'] as String?,
        authorId: r['author_id'] as String,
        authorName: r['author_name'] as String? ?? '',
        createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
        resolvedAt: r['resolved_at'] == null ? null : DateTime.parse(r['resolved_at'] as String).toLocal(),
        resolvedName: r['resolved_name'] as String?,
        editedAt: r['edited_at'] == null ? null : DateTime.parse(r['edited_at'] as String).toLocal(),
        editedName: r['edited_name'] as String?,
        important: r['important'] as bool? ?? false,
        target: HandoverFor(
            personId: r['for_person_id'] as String?,
            date: r['for_date'] == null ? null : DateTime.parse(r['for_date'] as String),
            mark: r['for_mark'] as String?),
        items: ([for (final x in (r['handover_items'] as List? ?? const [])) HandoverItem.fromRow(x as Map<String, dynamic>)]
          ..sort((a, b) => a.position.compareTo(b.position))),
        readers: {
          for (final x in (r['handover_reads'] as List? ?? const []))
            (x as Map)['user_id'] as String: x['user_name'] as String? ?? '',
        },
        revisions: ([for (final x in (r['handover_revisions'] as List? ?? const [])) HandoverRevision.fromRow(x as Map<String, dynamic>)]
          ..sort((a, b) => a.editedAt.compareTo(b.editedAt))),
      );
}

/// 交接被改寫的一筆紀錄（ops 0265）：[oldBody] 是改之前的內容
class HandoverRevision {
  final String oldBody;
  final List<String> oldItems; // 改之前的清單項目（只改清單也算改寫，Codex P2）
  final String editedName;
  final DateTime editedAt;
  const HandoverRevision(this.oldBody, this.editedName, this.editedAt, {this.oldItems = const []});
  factory HandoverRevision.fromRow(Map<String, dynamic> r) => HandoverRevision(
        r['old_body'] as String? ?? '',
        r['edited_name'] as String? ?? '',
        DateTime.parse(r['edited_at'] as String).toLocal(),
        oldItems: [for (final x in (r['old_items'] as List? ?? const [])) x as String],
      );
}

/// 交接「給誰、哪一班」（ops 0199，修改清單 #53；老闆 2026-12-05：兩家店和公版都開、選日子＋班別）。
/// 都是選填；班別一定要有日子（資料庫也擋）。
class HandoverFor {
  final String? personId; // 班表上的人（shift_people）
  final DateTime? date; // 營業日
  final String? mark; // 班別代碼（例 B）；看天數的店（V／O）不選
  const HandoverFor({this.personId, this.date, this.mark});
  static const none = HandoverFor();
  bool get isEmpty => personId == null && date == null && mark == null;
  @override
  bool operator ==(Object o) =>
      o is HandoverFor &&
      o.personId == personId &&
      o.mark == mark &&
      _day(o.date) == _day(date);
  @override
  int get hashCode => Object.hash(personId, mark, _day(date));
  static String? _day(DateTime? d) => d == null ? null : '${d.year}-${d.month}-${d.day}';

  /// 卡片上那一行：「給 王小明・12/6（六）晚班」；[nameOf] 找不到人回 null，[markLabel] 班別說法
  String? describe({required String? Function(String id) nameOf, String Function(String mark)? markLabel}) {
    if (isEmpty) return null;
    final who = personId == null ? null : (nameOf(personId!) ?? '已不在班表上的人');
    final d = date;
    final when = d == null
        ? null
        : '${d.month}/${d.day}（${const ['一', '二', '三', '四', '五', '六', '日'][d.weekday - 1]}）'
            '${mark == null ? '' : (markLabel?.call(mark!) ?? mark!)}';
    return [if (who != null) '給 $who', if (when != null) when].join('・');
  }
}

/// 交接清單的一項（0060）：一項一項打勾，全部勾完才能按已處理
class HandoverItem {
  final String id;
  final int position;
  final String body;
  final DateTime? doneAt;
  final String? doneName;
  const HandoverItem({required this.id, required this.position, required this.body, this.doneAt, this.doneName});
  bool get done => doneAt != null;
  factory HandoverItem.fromRow(Map<String, dynamic> r) => HandoverItem(
        id: r['id'] as String,
        position: (r['position'] as num).toInt(),
        body: r['body'] as String,
        doneAt: r['done_at'] == null ? null : DateTime.parse(r['done_at'] as String).toLocal(),
        doneName: r['done_name'] as String?,
      );
}

/// App 內通知（小鈴鐺，0042）：新交接、新提醒、班表修改；由資料庫觸發器產生
class AppNotification {
  final int id;
  final String kind; // handover／reminder／schedule
  final String title;
  final String? body;
  final DateTime? refMonth;
  /// 訂位、交接、提醒的 id（訂位通知用來讀最新狀態，實測 1210 #7）
  final String? refId;
  final String? actorId;
  final String actorName;
  final DateTime createdAt;
  final int? partyRequestSeq;
  AppNotification({
    this.partyRequestSeq,
    required this.id,
    required this.kind,
    required this.title,
    this.body,
    this.refMonth,
    this.refId,
    this.actorId,
    this.actorName = '',
    required this.createdAt,
  });
  factory AppNotification.fromRow(Map<String, dynamic> r) => AppNotification(
        partyRequestSeq: (r['party_request_seq'] as num?)?.toInt(),
        id: (r['id'] as num).toInt(),
        kind: r['kind'] as String,
        title: r['title'] as String,
        // 0092 網路訂位沒有來源寫「來源 不明」：客人是直接打開訂位頁訂的，寫「訂位頁」（實測 12/9）
        body: (r['body'] as String?)?.replaceAll('・來源 不明', '・來源 訂位頁'),
        refMonth: r['ref_month'] == null ? null : DateTime.parse(r['ref_month'] as String),
        refId: r['ref_id'] as String?,
        actorId: r['actor_id'] as String?,
        // 功能許願的通知：Claude 一律顯示成「後臺」（老闆 2026-10-27）
        actorName: (r['actor_name'] as String? ?? '').replaceAll('Claude', '後臺'),
        createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
      );
}

/// 通知清單（已排除自己做的事）＋上次查看時間；查看時間之後的算未讀
/// 點開過的那幾則另外記時間（ops 0246，ZG-03：打開清單不算已讀，點開那一則才算）。
/// 班表通知會併進同一則、時間往後：通知比點開的時間新，就再算未讀（Codex P2）
class NotificationFeed {
  final List<AppNotification> items;
  final DateTime? seenAt;
  final Map<int, DateTime> readAt;
  NotificationFeed(this.items, this.seenAt, {this.readAt = const {}});
  bool isUnread(AppNotification n) {
    if (seenAt != null && !n.createdAt.isAfter(seenAt!)) return false;
    final r = readAt[n.id];
    return r == null || n.createdAt.isAfter(r);
  }
  int get unreadCount => items.where(isUnread).length;
}

/// 指定日期的提醒：到那天下午 3 點主動通知（ops 0228，老闆 2026-12-09）
const reminderDueNote = '到這天下午 3 點會通知（小鈴鐺；LINE 照「LINE 通知」的勾選；有開手機通知的也會推播）。';

/// 指定日期提醒的小字，照台北時間判斷（GPT63U #11）：通知只在當天下午 3 點送一次、過了不補送，
/// 所以今天下午 3 點以後才加今天的（或選了過去的日子），寫清楚只會列在提醒清單、不會再通知。
/// [nowTaipei] 用 taipeiNow()。
String reminderDueNoteFor(DateTime due, DateTime nowTaipei) {
  final d = DateTime(due.year, due.month, due.day);
  final today = DateTime(nowTaipei.year, nowTaipei.month, nowTaipei.day);
  if (d.isBefore(today)) {
    // 過了半夜、還沒換日（BIZ-1218 #07）：選的是營業日的今天，會列在這一班的提醒清單，只是下午 3 點的通知已經過了
    if (d == bizToday(nowTaipei)) {
      return '列在今晚這一班的提醒清單；下午 3 點的通知已經過了，不會再通知。'
          '要提醒的話，選 ${today.month}/${today.day}，那天下午 3 點通知。';
    }
    return '這天已經過了，不會再通知。';
  }
  if (d == today && nowTaipei.hour >= 15) {
    return '今天下午 3 點已經過了，這則只會列在今天的提醒清單，不會再通知。';
  }
  return reminderDueNote;
}

class WorkReminder {
  final String id;
  final String title;
  final String? detail;
  final String repeat; // once / daily / weekly / monthly
  final DateTime? dueDate;
  final int? weekday; // 0＝週日
  /// 每週選了兩天以上時是哪幾天（ops 0369，0＝週日，由小到大）；只有一天的是空的，看 [weekday]
  final List<int> weekdays;
  final int? monthDay;
  final DateTime startDate;
  final String? assignPersonId;
  final bool assignOnShift;
  final bool active;
  final String? createdBy; // 建立者（0041 起任何成員都能新增；建立者可改、刪自己的）
  WorkReminder({
    required this.id,
    required this.title,
    this.detail,
    required this.repeat,
    this.dueDate,
    this.weekday,
    this.weekdays = const [],
    this.monthDay,
    required this.startDate,
    this.assignPersonId,
    this.assignOnShift = false,
    this.active = true,
    this.createdBy,
  });

  factory WorkReminder.fromRow(Map<String, dynamic> r) => WorkReminder(
        id: r['id'] as String,
        title: r['title'] as String,
        detail: r['detail'] as String?,
        repeat: r['repeat'] as String,
        dueDate: r['due_date'] == null ? null : DateTime.parse(r['due_date'] as String),
        weekday: (r['weekday'] as num?)?.toInt(),
        weekdays: [for (final x in (r['weekdays'] as List?) ?? const []) (x as num).toInt()],
        monthDay: (r['month_day'] as num?)?.toInt(),
        startDate: DateTime.parse(r['start_date'] as String),
        assignPersonId: r['assign_person_id'] as String?,
        assignOnShift: r['assign_on_shift'] as bool? ?? false,
        active: r['active'] as bool? ?? true,
        createdBy: r['created_by'] as String?,
      );

  static const weekdayNames = ['日', '一', '二', '三', '四', '五', '六'];

  /// 每週的是哪幾天（0＝週日）
  List<int> get days => weekdays.length > 1 ? weekdays : [weekday ?? 0];

  /// 一、三、五：從週一排起，週日放最後
  static String daysLabel(Iterable<int> days) =>
      ([...days]..sort((a, b) => (a + 6) % 7 - (b + 6) % 7)).map((d) => weekdayNames[d]).join('、');

  String get repeatLabel => switch (repeat) {
        'daily' => '每天',
        'weekly' => '每週${daysLabel(days)}',
        'monthly' => '每月 $monthDay 號',
        _ => dueDate == null ? '指定日期' : '${dueDate!.month}/${dueDate!.day}',
      };

  /// 到 today 為止最近的一次（還沒開始、或一次性的日子還沒到 → null）
  DateTime? lastOccurrence(DateTime today) {
    DateTime? d;
    switch (repeat) {
      case 'once':
        d = dueDate;
        if (d != null && d.isAfter(today)) return null;
        return d; // 一次性的不受開始日限制
      case 'daily':
        d = today;
      case 'weekly':
        // 選了好幾天：最近的那一天
        d = today.subtract(Duration(days: [for (final w in days) (today.weekday % 7 - w + 7) % 7].reduce((a, b) => a < b ? a : b)));
      case 'monthly':
        DateTime inMonth(int y, int m) {
          final last = DateTime(y, m + 1, 0).day;
          return DateTime(y, m, (monthDay ?? 1).clamp(1, last));
        }
        d = inMonth(today.year, today.month);
        if (d.isAfter(today)) d = inMonth(today.year, today.month - 1);
    }
    if (d == null || d.isBefore(DateTime(startDate.year, startDate.month, startDate.day))) return null;
    return d;
  }

  /// 下一次（今天之後）；一次性的已過就是 null
  DateTime? nextOccurrence(DateTime today) {
    for (var i = 1; i <= 62; i++) {
      final d = today.add(Duration(days: i));
      final ok = switch (repeat) {
        'once' => dueDate != null && _same(dueDate!, d),
        'daily' => true,
        'weekly' => days.contains(d.weekday % 7),
        'monthly' => d.day == (monthDay ?? 1).clamp(1, DateTime(d.year, d.month + 1, 0).day),
        _ => false,
      };
      if (ok) return d;
    }
    return null;
  }

  static bool _same(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
}

class ReminderDone {
  final String reminderId;
  final DateTime occurrence;
  final String doneBy;
  final String doneName;
  final DateTime doneAt;
  /// 打勾時提醒的標題、說明（ops 0265）；舊資料庫沒有＝null，當作跟現在一樣
  final String? doneTitle;
  final String? doneDetail;
  /// 內容改過、有人決定這次不用重做（老闆、店長或建立者）
  final String? keptName;
  ReminderDone(this.reminderId, this.occurrence, this.doneBy, this.doneName, this.doneAt,
      {this.doneTitle, this.doneDetail, this.keptName});
  factory ReminderDone.fromRow(Map<String, dynamic> r) => ReminderDone(
        r['reminder_id'] as String,
        DateTime.parse(r['occurrence'] as String),
        r['done_by'] as String,
        r['done_name'] as String? ?? '',
        DateTime.parse(r['done_at'] as String).toLocal(),
        doneTitle: r['done_title'] as String?,
        doneDetail: r['done_detail'] as String?,
        keptName: r['kept_name'] as String?,
      );

  /// 做完的是改之前的內容（驗收報告 GPT63C 02）：這次的打勾不算新的內容，要照新內容再做一次
  bool changedFrom(WorkReminder r) =>
      doneTitle != null && (doneTitle!.trim() != r.title.trim() || (doneDetail ?? '').trim() != (r.detail ?? '').trim());
  String get key => '$reminderId|${occurrence.year}-${occurrence.month}-${occurrence.day}';
  static String keyOf(String id, DateTime d) => '$id|${d.year}-${d.month}-${d.day}';
}

/// 交接・提醒一次載入的資料
class HandoverBoard {
  final List<HandoverNote> notes;
  final List<WorkReminder> reminders;
  final Map<String, ReminderDone> done; // key → 完成紀錄
  final List<ShiftPerson> people;
  final Map<String, String?> todayMarks; // personId → 今天的班表記號
  final ShiftOptions? options; // 班別清單（交接「哪一班」用；ops 0199）
  HandoverBoard(this.notes, this.reminders, this.done, this.people, this.todayMarks, [this.options]);

  /// 我在班表上是誰（帳號對應到、而且對應已經生效的人；沒有回 null。Codex P2）
  String? myPersonId(String? userId) => userId == null
      ? null
      : people.where((p) => p.active && p.userVerified && p.userId == userId).firstOrNull?.id;

  /// 今天要看的提醒：最近一次（今天或之前）還沒做的，或今天剛做完的
  List<(WorkReminder, DateTime, ReminderDone?)> todayItems(DateTime today) {
    final out = <(WorkReminder, DateTime, ReminderDone?)>[];
    for (final r in reminders.where((r) => r.active)) {
      final occ = r.lastOccurrence(today);
      if (occ == null) continue;
      final dn = done[ReminderDone.keyOf(r.id, occ)];
      // 之前那次已做完 → 今天沒事；做完之後內容改過、要照新內容重做的不算（Codex P2：過了那天也要留著）
      if (dn != null && !dn.changedFrom(r) && occ.isBefore(today)) continue;
      out.add((r, occ, dn));
    }
    // 沒做的在前（過期的最前面），做完的在後
    out.sort((a, b) {
      int rank((WorkReminder, DateTime, ReminderDone?) x) =>
          x.$3 != null && !x.$3!.changedFrom(x.$1) ? 2 : (x.$2.isBefore(today) ? 0 : 1);
      return rank(a).compareTo(rank(b));
    });
    return out;
  }

  /// 要讀哪幾天的打勾：每個提醒「最近一次」是哪天。
  /// 原本固定讀最近 62 天：指定日期的提醒做完 62 天以後會變回「沒做」；每天的提醒多的店，整包也太大（100 家店壓力測試）
  static Set<DateTime> doneDays(Iterable<WorkReminder> reminders, DateTime today) =>
      {for (final r in reminders) if (r.active) r.lastOccurrence(today)}.whereType<DateTime>().toSet();

  int pendingCount(DateTime today) => todayItems(today).where((x) => x.$3 == null || x.$3!.changedFrom(x.$1)).length;
  int unreadCount(String? me) => notes.where((n) => n.unreadFor(me)).length;
}


/// 廠商資料（0076，老闆 2026-10-29）：進貨分頁的廠商通訊錄，只有老闆、店長看得到、能改。
/// kind：monthly＝月結廠商、other＝其他廠商
class VendorContact {
  final String? id; // null：新的一筆
  final String kind;
  final String name;
  final String items; // 品項
  final String contact; // 聯絡方式
  final String bank; // 匯款銀行
  final String account; // 匯款帳號
  final String note; // 備註
  final String billingDay; // 結帳日、幾號付款（一句話；拆開看 data/billing_day.dart）
  /// 每月結到幾號，之後的貨算下個月的帳（ops 0370，公版）；空的＝月底結。[closeFrom]：從哪個月的進貨開始這樣算（1 號）
  final int? closeDay;
  final DateTime? closeFrom;
  final bool closeSupported; // 資料庫已經更新到 0370
  final String? updatedAt; // 讀到時的修改時間：存的時候帶上，打開之後別人改過就不存
  const VendorContact({
    this.id,
    required this.kind,
    required this.name,
    this.items = '',
    this.contact = '',
    this.bank = '',
    this.account = '',
    this.note = '',
    this.billingDay = '',
    this.closeDay,
    this.closeFrom,
    this.closeSupported = false,
    this.updatedAt,
  });

  static const kinds = {'monthly': '月結廠商', 'other': '其他廠商'};
  String get kindLabel => kinds[kind] ?? kind;

  factory VendorContact.fromRow(Map<String, dynamic> r) {
    String s(String k) => (r[k] as String?) ?? '';
    return VendorContact(
      id: r['id'] as String,
      kind: r['kind'] as String,
      name: s('name'),
      items: s('items'),
      contact: s('contact'),
      bank: s('bank'),
      account: s('account'),
      note: s('note'),
      billingDay: s('billing_day'),
      closeDay: (r['close_day'] as num?)?.toInt(),
      closeFrom: _date(r['close_from']),
      closeSupported: r.containsKey('close_from'),
      updatedAt: r['updated_at'] as String?,
    );
  }

  /// 寫回資料庫的欄位（空字串存成 null）
  Map<String, dynamic> toRow() {
    String? n(String v) => v.trim().isEmpty ? null : v.trim();
    return {
      'kind': kind,
      'name': name.trim(),
      'items': n(items),
      'contact': n(contact),
      'bank': n(bank),
      'account': n(account),
      'note': n(note),
      'billing_day': n(billingDay),
      // 沒用過這個設定的不送（資料庫還沒更新也存得了）
      if (closeFrom != null) ...{'close_day': closeDay, 'close_from': closeFrom!.toIso8601String().substring(0, 10)},
    };
  }
}

/// iCHEF 每營業日品項銷售（0096，老闆 2026-11-11）：品項、類別、數量、金額（不含服務費）
class ItemSale {
  final String name;
  final String category;
  final bool isDrink; // grp=drink（酒水）；否則餐食
  final double qty;
  /// 含服務費與折扣（ops 0101 amount_net）：同區加總＝每日營收的酒水／餐食；舊資料庫沒有就是原價
  final double amount;
  /// iCHEF 原價（不含服務費）
  final double listAmount;
  /// 當月累計（ops 0102 v_ichef_item_month）：這個月有賣的天數；單日品項為 1
  final int days;
  /// [amount] 是不是含服務費（審查 P2）：鎖帳月份沒回填 amount_net（ops 0101）、舊資料庫沒有這欄時是 false，
  /// 這時 [amount] 只是原價。畫面用 [pricedItems] 決定整份用哪一種，不混著加。
  final bool net;
  const ItemSale(
      {required this.name,
      this.category = '',
      this.isDrink = true,
      required this.qty,
      required this.amount,
      double? listAmount,
      this.days = 1,
      this.net = true})
      : listAmount = listAmount ?? amount;
  /// ichef_item_sales（單日）與 v_ichef_item_month（月累計）欄位相同：amount_net 含服務費（可能是 null）、amount 原價
  factory ItemSale.fromRow(Map<String, dynamic> r) => ItemSale(
        name: r['name'] as String,
        category: (r['category'] as String?) ?? '',
        isDrink: r['grp'] == 'drink',
        qty: _d(r['qty']),
        amount: _d(r['amount_net'] ?? r['amount']),
        listAmount: _d(r['amount']),
        days: (r['days'] as num?)?.toInt() ?? 1,
        net: r['amount_net'] != null,
      );

  /// 改用原價顯示
  ItemSale atListPrice() =>
      ItemSale(name: name, category: category, isDrink: isDrink, qty: qty, amount: listAmount, days: days, net: false);
}


/// 提醒通知的內文照提醒現在的樣子（GPT63D-15）：刪掉了寫「已刪除，不用做」，改過名字寫新的
String? reminderNoticeBody(String? body, String? currentTitle) {
  if (currentTitle == null) return '${body ?? ''}（這個提醒已經刪掉了，不用做）';
  final b = body?.trim() ?? '';
  // 通知只存了名字的前 80 個字：名字很長、前 80 個字一樣，不算改過
  final same = b == currentTitle.trim() || (b.length >= 80 && currentTitle.startsWith(b));
  return same || b.isEmpty ? body : '$currentTitle（改過名字，原本是「$b」）';
}
