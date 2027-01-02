import 'dart:math' as math;
import 'ai_connect.dart';
import 'store_docs.dart';
import 'support_ticket.dart' show SupportTicket, validateSupportTicket;
import 'shift_off_rules.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb, listEquals, mapEquals, visibleForTesting;

import 'package:intl/intl.dart' show NumberFormat;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import 'attendance_setup.dart';
import 'attendance_todo.dart' show mergeTodos;
import 'billing_day.dart' show billingPayDay;
import 'booking_import.dart';
import 'booking_profile.dart';
import 'home_icon_settings.dart';
import 'comp_leave.dart';
import 'help_topics.dart' show searchFaq;
import 'insurance.dart' show insuredPayType, calcEmployerInsurance, pensionSelfMonth;
import 'line_notify_events.dart';
import 'demo_books.dart';
import 'models.dart';
import 'push_open.dart' show PushPref;
import 'staff_add.dart';
import 'store_hours.dart';
import 'pl_template.dart';
import 'onboarding.dart';
import 'product_import.dart';
import 'person_names.dart';
import 'purchase_export.dart';
import 'purchase_items_math.dart';
import 'stock_receive_history.dart';
import 'rent_base.dart';
import 'repository.dart';
import 'vendor_rules.dart';
import 'vendor_check.dart' show VendorCheck;
import 'vendor_check_service.dart' show VendorPayableDemoSource, VendorCheckService;
import 'vendor_ticks.dart' show wholeCents;
import 'pay_method_map.dart' show cardFallbackLine;
import 'shift_links.dart';
import 'shift_templates.dart';
import 'staff_import.dart';
import 'staff_leave_todo.dart';
import 'store_features.dart';
import 'account_delete.dart';
import 'sales_tax.dart';
import 'saas_words.dart';
import 'subscription.dart';
import '../services/clock.dart';
import 'schedule_publish.dart';
import 'biz_cutoff.dart';
import 'pos.dart';
import 'pos_menu_photo.dart';
import 'pos_preset.dart';
import 'pos_templates.dart';
import 'store_owner.dart';
import 'invite_link.dart' show normalizeInviteCode;

/// 示範資料：不連線，數字全部是虛構的示範值（不是真實營收），只用來看畫面與操作流程。
/// 登入任何帳號都會以「老闆」身分進入；帳號含 staff 則以員工身分進入（可測試權限差異）。
class DemoRepository with DemoBooks implements Repository, VendorPayableDemoSource {
  /// [paidMonth]＝有一份已經發布過的薪資（前兩個月那一份）。打開示範版的都有；測試自己建的沒有，每個月都還沒建立
  DemoRepository({this.paidMonth = false}) {
    if (AppConfig.selfSignup) {
      // 公版的範例店跟一般公版的店一樣：以 App 登記為準（沒有日報表、iCHEF），沒有內建 logo
      StoreFeatures.remember('yc', _ycName, const StoreFeatures(schedule: true, storeKind: 'bar'));
      StoreFeatures.remember('xc', _xcName, const StoreFeatures(schedule: true, shiftCodes: true, storeKind: 'cafe'));
      // ops 0185：營收照店自己的收款方式、營收分類記（範例店照店型帶入）
      _storeKinds['yc'] = 'bar';
      _storeKinds['xc'] = 'cafe';
      if (Uri.base.queryParameters['tablets'] == '1') demoSeedTablets();
      _revLines['yc'] = _templateLines('bar');
      // 示範咖啡館的外送平台抽 30%（ops 0237）
      _revLines['xc'] = [for (final l in _templateLines('cafe')) l.isDelivery ? l.copyWith(feeRate: () => 30) : l];
      // 範例酒吧月總表用到的分類：建好當下記住 id（老闆之後改名、刪掉也不會找不到；Codex P2）
      // 範例酒吧也有外送平台（抽 30%），看得到損益的外送抽成、現金溢短收、差額待核對（ops 0237）
      _revLines['yc']!.add(RevenueLine(
          id: 'demo-line-${++_lineSeq}', kind: 'pay', name: '外送平台', bucket: 'delivery', sortOrder: 50, feeRate: 30));
      _ycSampleIds = {for (final l in _revLines['yc']!) l.name: l.id};
      final set = RevenueLineSet(_revLines['yc']!);
      _revenue['yc'] = [for (final e in _revenue['yc']!) _sampleToLines(e, set)];
      _revenue['yc'] = _sampleCashAndDelivery(_revenue['yc']!, set);
      _revenue['xc'] = _cafeSampleRevenue(RevenueLineSet(_revLines['xc']!));
      _seedCafe();
      _seedBooks();
    } else {
      // 兩家店那一份：開關照以前寫死的（StoreFeatures.legacy 用店名查，開關本身用店的 id 記，ops 0291）
      StoreFeatures.remember('yc', _ycName, null);
      StoreFeatures.remember('xc', _xcName, null);
    }
    if (_email.contains('new')) _startFresh();
  }
  // 範例店的名字：公版的示範版用虛構的店（老闆 2026-12-02：看不出是哪兩家；logo、照片、廠商也不用兩家店的）。
  // 兩家店自己的示範（測試、截圖）照舊
  static const _ycName = AppConfig.selfSignup ? '示範酒吧' : '隱城';
  static const _xcName = AppConfig.selfSignup ? '示範咖啡館' : '小城外';

  /// 公版的範例店「示範咖啡館」：班表、訂位都照咖啡廳（白天）；兩家店的示範照舊
  static bool _cafeDemo(String storeId) => AppConfig.selfSignup && storeId == 'xc';

  // ---------------- 範例咖啡館自己的進貨、廠商、品項、盤點（試用報告 2026-12-04） ----------------
  // 之前範例咖啡館跟範例酒吧共用一份，咖啡館裡出現琴酒、Campari、示範酒商。只有公版的示範版分開；
  // 兩家店自己的示範（測試、截圖）照舊共用。
  static const _cafeCats = [
    ('demo-cafe-beans', '咖啡豆', 'drink', false),
    ('demo-cafe-milk', '乳品', 'drink', false),
    ('demo-cafe-drink', '飲品原料', 'drink', false),
    ('demo-cafe-food', '甜點輕食', 'food', false),
    ('demo-cafe-misc', '包材耗材', 'other', true),
  ];
  final _cafeSuppliers = [
    Supplier('cs1', '示範咖啡豆商', 'demo-cafe-beans'),
    Supplier('cs2', '示範乳品行', 'demo-cafe-milk'),
    Supplier('cs3', '示範烘焙坊', 'demo-cafe-food'),
  ];
  final _cafeProducts = [
    Product('cp1', '配方咖啡豆', '咖啡豆', '包', parLevel: 4, countCycle: 'daily'),
    Product('cp2', '單品咖啡豆', '咖啡豆', '包', parLevel: 2, countCycle: 'weekly'),
    Product('cp3', '鮮奶', '乳品', '瓶', parLevel: 6, countCycle: 'daily'),
    Product('cp4', '燕麥奶', '乳品', '瓶', parLevel: 3),
    Product('cp5', '可頌', '甜點輕食', '個', parLevel: 10, countCycle: 'daily'),
    Product('cp6', '外帶紙杯', '包材耗材', '條', parLevel: 2),
  ];
  /// 範例咖啡館的進貨、盤點（id）；其他店看不到，範例咖啡館也只看得到這些
  final _cafePurchaseIds = <String>{};
  final _cafeCountIds = <String>{};
  bool _purchaseIn(Purchase p, String storeId) => _cafeDemo(storeId) == _cafePurchaseIds.contains(p.id);
  List<Product> _productsOf(String storeId) => _cafeDemo(storeId) ? _cafeProducts : _products;

  void _seedCafe() {
    // 範例酒吧的類別只給範例酒吧（照店名），範例咖啡館用咖啡廳的類別（同資料庫 0185 照店型帶入）
    for (var i = 0; i < _categories.length; i++) {
      final c = _categories[i];
      _categories[i] = CostCategory.full(c.code, c.name, _ycName,
          costGroup: c.costGroup, inMiscRate: c.inMiscRate, selectable: c.selectable, displayAs: c.displayAs);
    }
    for (final (code, name, group, misc) in _cafeCats) {
      _categories.add(CostCategory.full(code, name, null, costGroup: group, inMiscRate: misc, storeId: 'xc'));
    }
    Purchase p(String id, int daysAgo, String cat, String? vendor, double amount,
            {String? memo, String paidBy = 'vendor', bool reconciled = false}) =>
        Purchase(
          id: id,
          purchaseDate: _daysAgo(daysAgo),
          categoryCode: cat,
          supplierName: vendor,
          memo: memo,
          amount: amount,
          paidBy: paidBy,
          reconciled: reconciled,
          source: 'app',
        );
    final seeds = [
      p('cx1', 1, 'demo-cafe-beans', '示範咖啡豆商', 4800),
      p('cx2', 2, 'demo-cafe-milk', '示範乳品行', 1680),
      p('cx3', 3, 'demo-cafe-food', '示範烘焙坊', 2250),
      p('cx4', 5, 'demo-cafe-misc', null, 980, memo: '外帶杯、杯蓋', paidBy: 'petty_cash'),
      p('cx5', 8, 'demo-cafe-beans', '示範咖啡豆商', 5200, reconciled: true),
    ];
    _purchases.addAll(seeds);
    _cafePurchaseIds.addAll(seeds.map((s) => s.id));
    _demoLast.addAll({
      'cp1': LastCount(3, _daysAgo(0), at: DateTime.now().subtract(const Duration(hours: 3)), by: '示範正職'),
      'cp3': LastCount(4, _daysAgo(0), at: DateTime.now().subtract(const Duration(hours: 3)), by: '示範正職'),
      'cp5': LastCount(12, _daysAgo(1), at: DateTime.now().subtract(const Duration(days: 1)), by: '示範店長'),
    });
  }
  final _auth = StreamController<bool>.broadcast();
  // 截圖檢查用（ui-shots.yml）：示範版網址加 ?auto=1 直接登入。
  // 第四份報告 #07：客人直接打開 …/demo/、或只帶 ?as=、?trial= 時停在 Email／密碼登入頁，
  // 示範版不用帳號，這幾種也直接進去（as＝哪一種身分、trial＝試用狀態照帶）
  bool _signedIn = demoAutoSignIn(Uri.base, web: kIsWeb);
  @visibleForTesting
  static bool demoAutoSignIn(Uri u, {required bool web}) {
    final q = u.queryParameters;
    return q.containsKey('auto') || q.containsKey('as') || q.containsKey('trial') || (web && u.path.endsWith('/demo/'));
  }
  // 再加 &as=kiosk 直接以隱城的打卡用帳號登入（as=kiosk-xc：小城外，打卡還沒開）；
  // &as=tablet＝用配對碼設好的「店裡共用」平板（公版，ops 0384）
  String _email = Uri.base.queryParameters['as'] ?? '';
  int _seq = 0;

  /// 範例資料的類別：兩家店的示範照正式資料庫（舊類別停用、顯示併入）；公版的店沒有舊報表，
  /// 範例酒吧只放酒水、餐食、雜項，設定頁才不會列出一長串「已停用」（操作驗收 2026-12-22）
  static String _seedCat(String code) => !AppConfig.selfSignup
      ? code
      : const {
          'liquor_monthly': 'yc_drink', 'liquor_cash': 'yc_drink', 'fruit': 'yc_drink', 'ice': 'yc_drink',
          'bar_misc': 'yc_misc', 'food': 'yc_food', 'petty_misc': 'yc_misc',
        }[code] ?? code;

  late final _categories = [
    for (final c in _allCategories)
      if (!AppConfig.selfSignup || c.displayAs == null) c,
  ];
  static final _allCategories = [
    // 0048：可選只有 酒水／餐食／雜項；舊類別停用、顯示併入（與正式資料庫相同）
    CostCategory.full(
      'yc_drink',
      '酒水',
      null,
      costGroup: 'drink',
      inMiscRate: false,
    ),
    CostCategory.full(
      'yc_food',
      '餐食',
      null,
      costGroup: 'food',
      inMiscRate: false,
    ),
    CostCategory.full(
      'yc_misc',
      '雜項',
      null,
      costGroup: 'other',
      inMiscRate: true,
    ),
    CostCategory.full(
      'liquor_monthly',
      '月結酒商',
      null,
      costGroup: 'drink',
      inMiscRate: false,
      selectable: false,
      displayAs: 'yc_drink',
    ),
    CostCategory.full(
      'liquor_cash',
      '現結酒商',
      null,
      costGroup: 'drink',
      inMiscRate: false,
      selectable: false,
      displayAs: 'yc_drink',
    ),
    CostCategory.full(
      'fruit',
      '酒水副材料-水果',
      null,
      costGroup: 'drink',
      inMiscRate: false,
      selectable: false,
      displayAs: 'yc_drink',
    ),
    CostCategory.full(
      'ice',
      '酒水副材料-冰塊',
      null,
      costGroup: 'drink',
      inMiscRate: false,
      selectable: false,
      displayAs: 'yc_drink',
    ),
    CostCategory.full(
      'bar_misc',
      '酒水副材料-雜項',
      null,
      costGroup: 'drink',
      inMiscRate: true,
      selectable: false,
      displayAs: 'yc_misc',
    ),
    CostCategory.full(
      'food',
      '餐食進貨',
      null,
      costGroup: 'food',
      inMiscRate: false,
      selectable: false,
      displayAs: 'yc_food',
    ),
    CostCategory.full(
      'petty_misc',
      '零用金-其他雜支',
      null,
      costGroup: 'other',
      inMiscRate: true,
      selectable: false,
      displayAs: 'yc_misc',
    ),
  ];
  final _suppliers = [
    Supplier('s1', '示範酒商A', _seedCat('liquor_monthly')),
    Supplier('s2', '示範酒商B', _seedCat('liquor_monthly')),
    Supplier('s3', '示範水果行', _seedCat('fruit')),
    Supplier('s4', '示範冷凍食品', _seedCat('food')),
    Supplier('s5', '示範食材行', _seedCat('food')),
  ];
  final _products = [
    Product(
      'p1',
      "Hendrick's Gin",
      '酒水',
      '瓶',
      parLevel: 2,
      countCycle: 'daily',
    ),
    Product('p2', 'Bombay Sapphire', '酒水', '瓶', countCycle: 'weekly'),
    Product('p3', 'Campari', '酒水', '瓶', parLevel: 1),
    Product('p4', 'Chartreuse', '酒水', '瓶'),
    Product('p5', '檸檬', '餐食', '顆', parLevel: 20, countCycle: 'daily'),
    Product('p6', '薄荷葉', '餐食', '盒', countCycle: 'daily'),
  ];
  // 示範：之前盤過的（幾天前、誰盤的）
  late final Map<String, LastCount> _demoLast = {
    'p1': LastCount(
      1.4,
      _daysAgo(1),
      at: DateTime.now().subtract(const Duration(days: 1)),
      by: '示範正職',
    ),
    'p2': LastCount(
      3,
      _daysAgo(9),
      at: DateTime.now().subtract(const Duration(days: 9)),
      by: '示範店長',
    ),
    'p3': LastCount(
      0.6,
      _daysAgo(3),
      at: DateTime.now().subtract(const Duration(days: 3)),
      by: '示範正職',
    ),
    'p5': LastCount(
      34,
      _daysAgo(0),
      at: DateTime.now().subtract(const Duration(hours: 2)),
      by: '示範兼職',
    ),
  };
  /// 營業日往前 n 天。跟畫面一樣照台北時間：手機不在台灣時區時，「今天盤過」會變成昨天、又被列成該盤
  static DateTime _daysAgo(int n) {
    final t = bizToday();
    return DateTime(t.year, t.month, t.day - n);
  }

  late final List<Purchase> _purchases = [
    Purchase(
      id: 'x1',
      purchaseDate: DateTime(2026, 9, 25),
      categoryCode: _seedCat('liquor_monthly'),
      supplierName: '示範酒商',
      amount: 2000,
      paidBy: 'vendor',
      reconciled: true,
      source: 'import',
    ),
    Purchase(
      id: 'x2',
      purchaseDate: DateTime(2026, 9, 24),
      categoryCode: _seedCat('food'),
      supplierName: null,
      memo: '示範食材',
      amount: 3000,
      paidBy: 'vendor',
      reconciled: true,
      source: 'import',
    ),
    Purchase(
      id: 'x3',
      purchaseDate: DateTime(2026, 9, 30),
      categoryCode: _seedCat('petty_misc'),
      memo: '運費',
      amount: 300,
      paidBy: 'petty_cash',
      reconciled: false,
      source: 'import',
    ),
    // 月結廠商區塊的示範（同一類別多家廠商、同一家多筆）
    Purchase(
      id: 'x4',
      purchaseDate: DateTime(2026, 9, 12),
      categoryCode: _seedCat('food'),
      supplierName: '示範水果行',
      amount: 1200,
      paidBy: 'vendor',
      reconciled: true,
      source: 'import',
    ),
    Purchase(
      id: 'x5',
      purchaseDate: DateTime(2026, 9, 26),
      categoryCode: _seedCat('food'),
      supplierName: '示範水果行',
      amount: 800,
      paidBy: 'vendor',
      reconciled: false,
      source: 'import',
    ),
    Purchase(
      id: 'x6',
      purchaseDate: DateTime(2026, 9, 18),
      categoryCode: _seedCat('liquor_monthly'),
      supplierName: '示範酒商',
      amount: 5400,
      paidBy: 'vendor',
      reconciled: false,
      source: 'import',
    ),
    Purchase(
      id: 'x8',
      purchaseDate: DateTime(2026, 9, 20),
      categoryCode: _seedCat('liquor_monthly'),
      supplierName: '示範酒商(退酒)',
      amount: -580,
      paidBy: 'vendor',
      reconciled: true,
      source: 'import',
    ),
    Purchase(
      id: 'x7',
      purchaseDate: DateTime(2026, 9, 20),
      categoryCode: _seedCat('food'),
      supplierName: '示範肉品行',
      amount: 4600,
      paidBy: 'vendor',
      reconciled: false,
      source: 'import',
    ),
    // 這個月的示範（依日期看每一筆、待確認用）
    Purchase(
      id: 'y1',
      purchaseDate: _daysAgo(1),
      categoryCode: 'yc_drink',
      supplierName: '示範酒商A',
      memo: '示範正職',
      amount: 6300,
      paidBy: 'vendor',
      reconciled: false,
      source: 'app',
    ),
    Purchase(
      id: 'y2',
      purchaseDate: _daysAgo(1),
      categoryCode: 'yc_food',
      supplierName: '全聯 檸檬',
      memo: '示範正職',
      amount: 186,
      paidBy: 'petty_cash',
      reconciled: false,
      source: 'app',
      noReceipt: true,
    ),
    Purchase(
      id: 'y3',
      purchaseDate: _daysAgo(4),
      categoryCode: 'yc_drink',
      supplierName: '示範酒商B',
      amount: 4200,
      paidBy: 'vendor',
      reconciled: true,
      source: 'import',
    ),
    Purchase(
      id: 'y4',
      purchaseDate: _daysAgo(5),
      categoryCode: 'yc_food',
      supplierName: '示範水果行',
      amount: 1260,
      paidBy: 'vendor',
      reconciled: false,
      source: 'import',
    ),
    Purchase(
      id: 'y5',
      purchaseDate: _daysAgo(9),
      categoryCode: 'yc_misc',
      supplierName: '衛生廚房用品',
      memo: '示範正職',
      amount: 628,
      paidBy: 'petty_cash',
      reconciled: false,
      source: 'app',
      excelCovered: true,
    ),
    // 範例酒吧每週的進貨（跟每日營收同一份資料算，總覽的成本率、損益從這裡加總）
    ..._sampleBarInvoices(),
  ];
  final _counts = <StockCount>[];
  final _lines = <String, Map<String, double>>{};

  /// 登入的是哪個示範帳號（看 Email）：正職＝阿哲、店長＝班表上的阿凱（p1），看不到自己那列、兼職＝[_isPart]
  bool get _staffAcct => !_signedUpHere && _email.contains('staff');
  bool get _managerAcct => !_staffAcct && !_signedUpHere && _email.contains('manager');

  /// 這個示範帳號現在的身分，照成員名單：老闆在名單上改了，他登出再登入就是新的
  /// （原本只看 Email，降成兼職的店長照樣看得到營收和月薪；GPT 驗收 RP26-03）。老闆、新帳號、打卡平板＝null
  Role? get _acctRole => _isPart
      ? Role.parttime
      : _staffAcct || _managerAcct
          ? _demoMembers.where((m) => m.userId == _myUid).firstOrNull?.role ?? (_managerAcct ? Role.manager : Role.staff)
          : null;

  /// 正職以下（兼職也算：看得到的更少，老闆另外打開的那幾塊照 [_can]）
  bool get _isStaff => _acctRole != null && _acctRole != Role.owner && _acctRole != Role.manager;
  bool get _isManager => _acctRole == Role.manager;
  /// 照「這家店的身分」判斷（同 myMemberships）：範例咖啡館（xc）裡示範帳號一律是正職、打卡用帳號是兼職。
  /// 試用報告 2026-12-04：在範例咖啡館當正職，班表頁卻有「員工資料」「薪資」、看得到全店名冊（正式版看的是那家店的身分）
  bool _staffAt(String storeId) => _isStaff || _isKiosk || (storeId == 'xc' && !_isNew);
  bool get _isKiosk => // 示範打卡用帳號（兼職權限）：用配對碼登入的平板、帳號含 kiosk（含 xc＝小城外）
      _demoPaired || (!_signedUpHere && _email.contains('kiosk'));
  /// 示範兼職＝班表上的小魚（p0）：照這家店兼職的預設權限（像剛加入的人；打卡用帳號不跟著預設走，看不出來）
  bool get _isPart => !_staffAcct && !_managerAcct && !_isKiosk && !_signedUpHere && _email.contains('part');

  /// 登入的人在這家店調過的開關（老闆在「各身分的預設權限」「成員權限」改的）。範例酒吧才有得調
  Perms _permsAt(String storeId) => storeId != 'yc'
      ? const {}
      : _isPart
          ? _roleTemplate(storeId, Role.parttime)
          : _demoMembers.where((m) => m.userId == _myUid).firstOrNull?.perms ?? const {};

  /// 這一塊開著沒有：身分原本的＋調過的（同資料庫 app.has_role 照開關換身分）。
  /// 原本只看身分：老闆改了開關、登出換店長或正職登入，看到的還是舊的，驗不出開關有沒有用（GPT 驗收前補上 2026-12-26）
  bool _can(String area, [String storeId = 'yc']) {
    final role = _roleAt(storeId);
    if (role == Role.owner) return true;
    final mine = _permsAt(storeId);
    return (mine.containsKey(area) ? mine[area] : _roleBuiltin(storeId, role)[area]) == true;
  }

  /// 這一塊被關掉的正職、店長：資料庫整塊擋下來（zz_perm_area_guard），讀回來是空的
  bool _closed(String area, String storeId) => (_isStaff || _isManager) && !_can(area, storeId);

  /// 這一塊一筆都讀不到：資料表回空的、函式丟 42501（[_deny]），跟資料庫 app.perm_objects 同一份對照。
  /// 原本示範版只靠畫面藏起來，從別的頁面走進去還是讀得到（GPT 三輪驗收 RP26B-01、02、RP26C-01 都是這樣）。
  /// 公版的正職沒打開營收、進貨、也沒選「完全不給看」：看得到昨天和今天的，另外由 [_moneyLimited] 管。
  /// **之後新增讀資料的方法，照這個擋**；`test/demo_perm_reads_test.dart` 會逐個檢查
  bool _barred(String area, String storeId) {
    if (_whole || _can(area, storeId)) return false;
    final recent = AppConfig.selfSignup && permHasRecent(_roleAt(storeId), area) && _permsAt(storeId)[area] != false;
    return !recent;
  }

  void _deny(String area, String storeId) {
    if (_barred(area, storeId)) throw Exception('message: 沒有權限, code: 42501,');
  }

  // ---------------- 自己開的新店：從空白開始（公版試用報告 2026-12-02） ----------------
  // 新帳號（網址 as=new@demo，或在示範版的登入頁「建立帳號」）只有自己開的那一家店，
  // 一開始就把內建的示範資料全部清掉，畫面上只有自己登記的東西。範例資料在老闆示範帳號的兩家店（標「範例」）。
  // 資料一樣只放在這個分頁的記憶體裡，重新整理就回到一開始（老闆 12/2：一進來就講明）。
  bool _fresh = false;
  bool _signedUpHere = false;
  @override
  bool isSampleStore(String storeId) => !_fresh && storeId != _demoNewStoreId;
  /// 現在登入的人在畫面上的名字（交接、處理人…）：新店用建店時填的名字
  String get _myName {
    if (_demoPaired) return _demoPairName;
    final n = _newStore?.displayName.trim() ?? '';
    if (n.isNotEmpty) return n;
    // 署名跟著登入的身分（三份報告 2026-12-04：用店長登入寫交接、盤點，都署名「示範老闆」）
    if (_isKiosk) return '打卡平板';
    if (_isPart) return '示範兼職';
    if (_staffAcct) return '示範員工';
    if (_managerAcct) return '示範店長';
    return '示範老闆';
  }

  void _startFresh() {
    if (_fresh) return;
    _fresh = true;
    // 進貨、廠商、品項、盤點
    _categories.clear();
    _suppliers.clear();
    _products.clear();
    _demoLast.clear();
    _purchases.clear();
    clearBooks();
    _inputInvoices.clear();
    _counts.clear();
    _lines.clear();
    _requestIds.clear();
    _purchaseMeta.clear();
    _stockSources.clear();
    _stockLines.clear();
    _items.clear();
    _itemNegate.clear();
    _quoteEdits.clear();
    _matches.clear();
    _inactive.clear();
    _countedAt.clear();
    _stockRequests.clear();
    _vendors.clear();
    _vendorRules.clear();
    _demoCosts.clear();
    // 營收、損益
    _revenue.clear();
    _fixed.clear();
    _expItems.clear();
    _cardFeeRate.clear();
    _recurring.clear();
    _plAccounts.clear();
    _plTitles.clear();
    _demoRevImports.clear();
    // 班表、排班（店型範本在建店時另外帶入）
    _demoShifts.clear();
    _demoOff.clear();
    _markOpts.clear();
    _staffing = {};
    _demoLinks.clear();
    _demoPhotos.clear();
    _demoDrafts.clear();
    _shiftReq.clear();
    _shiftRules.clear();
    _staffDays.clear();
    _pairRules.clear();
    _leaveAdj.clear();
    _leaveUsed.clear();
    _planDrafts.clear();
    _changedCells.clear();
    _published.clear();
    _sampleShiftEdits.clear();
    _sampleShiftLog.clear();
    _partWeekdayMarks = {};
    _demoStaffPeople.clear();
    _demoStaffBatches.clear();
    _demoStaffSeeded.add(_demoNewStoreId);
    // 交接、提醒、通知、成員
    _notes.clear();
    _reminders.clear();
    _done.clear();
    _lineEvents.clear();
    _demoMembers.clear();
    _demoInvites.clear();
    // 訂位（訂位設定、訂位頁要在開店設定建立）
    _demoRes[_demoNewStoreId] = [];
    _demoTables[_demoNewStoreId] = [];
    _demoDaysOff.clear();
    _demoResSettings.clear();
    _demoProfiles.clear();
    _demoSpecial.clear();
    _demoGuests.clear();
    _demoNoShowAt.clear();
    _demoAssist.clear();
    _demoShiftAssist.clear();
    _demoSupportFixes.clear();
    _demoImports.clear();
    _demoProductImports.clear();
    _demoWishes[_demoNewStoreId] = [];
    _changes.clear();
    _changeMsgs.clear();
    // 打卡、員工資料、薪資
    _att.clear();
    _kiosks.clear();
    _hr.clear();
    _hire.clear();
    _rates.clear();
    _ident.clear();
    _bound.clear();
    _verified.clear();
    _reviews.clear();
    _markTimes.clear();
    _ot.clear();
    _attEnabled.clear();
    _pins.clear();
    _pinLast.clear();
    _pinPunches.clear();
    _pinPerson.clear();
    _punchExempt.clear();
    _payRows.clear();
    _payPendingSelf.clear();
    _payStatus.clear();
    _paidSeed = null;
    _payExempt.clear();
    // 資料庫（文件）
    _docs[_demoNewStoreId] = [];
    _docDates[_demoNewStoreId] = [];
    _docItems[_demoNewStoreId] = [];
  }
  bool get _kioskXc => _isKiosk && !_demoPaired && _email.contains('xc');

  @override
  Stream<bool> get signedInChanges => _auth.stream;
  @override
  bool get isSignedIn => _signedIn;
  @override
  String? get currentUserId => _signedIn ? _myUid : null;
  /// 登入的帳號（掌櫃全 10 情境重測 P0 #2、P2 #5：原本店長、正職登入也當成老闆的帳號，
  /// 員工頁把老闆標成「（你）」、正職的打卡和薪資單抓到老闆那一位）。跟 _demoMembers 同一份
  String get _myUid => _isKiosk ? 'demo-kiosk' : _isPart ? 'demo-part' : _managerAcct ? 'u2' : _staffAcct ? 'u3' : 'demo-user';
  /// 登入的人在範例店班表上是誰：老闆＝阿明（f0）、店長＝阿凱（p1）、正職＝阿哲（f2）。
  /// 跟正式版一樣，打卡、我的薪資單、自己的員工資料都只看這一位（ops payroll_my_slips、attendance_me 綁 auth.uid()）
  String get _mePid => _isPart ? 'p0' : _managerAcct ? 'p1' : _staffAcct ? 'f2' : 'f0';
  String get _meShort => switch (_mePid) { 'p0' => '小魚', 'p1' => '阿凱', 'f2' => '阿哲', _ => '阿明' };
  @override
  String? get currentUserEmail => _email;

  @override
  Future<void> signIn(String email, String password, {String? captchaToken}) async {
    await Future.delayed(const Duration(milliseconds: 300));
    if (_unconfirmed.contains(email.trim().toLowerCase())) throw Exception('message: Email not confirmed,');
    // 換身分進來一律從範例的第一家店開始（掌櫃功能測試第二輪 #8：上次切到示範咖啡館，
    // 再用店長的連結進來會停在咖啡館、身分變正職，看起來像店長權限壞掉）
    try {
      await (await SharedPreferences.getInstance()).remove('last_store_id');
    } catch (_) {}
    _email = email;
    if (email != _pairedEmail) _demoPaired = false; // 換別人登入（沒有先登出）
    _signedIn = true;
    _auth.add(true);
  }

  @override
  Future<List<VendorSlip>> vendorSlips(String storeId, DateTime month) async =>
      _fresh || _barred('purchases', storeId) ? [] : [
        VendorSlip(
            'v1',
            '示範酒商',
            'D-001',
            DateTime(month.year, month.month, 1),
            1300,
            null,
            [
              VendorSlipLine(1, 'A01', '示範琴酒 700ML', 1, '瓶', 900, 900),
              VendorSlipLine(2, 'A02', '示範蘇打水 24入', 1, '箱', 400, 400),
            ],
          )
          ..categoryCode = _seedCat('liquor_monthly')
          ..filer = '阿明',
        VendorSlip(
          'v2',
          '示範食材行',
          'F-002',
          DateTime(month.year, month.month, 2),
          850,
          null,
          [VendorSlipLine(1, null, '示範牛肉片', 2, '包', 425, 850)],
        )..categoryCode = _seedCat('food'),
        VendorSlip(
            'v3',
            '示範雜貨',
            'M-003',
            DateTime(month.year, month.month, 3),
            320,
            null,
            [],
          )
          ..categoryCode = _seedCat('petty_misc')
          ..paidBy = 'petty_cash'
          ..filer = '阿凱',
      ];
  @override
  Future<List<String>> excelVendorNames(String storeId) async => _fresh || _barred('purchases', storeId) ? [] : [
    '示範酒商A',
    '示範酒商B',
    '示範水果行',
  ];
  @override
  Future<List<String>> memberNames(String storeId) async => _fresh ? [_myName] : [
    '示範老闆',
    '示範店長',
    '示範正職',
  ];
  @override
  Future<VendorHints> vendorHints(String storeId) async => _fresh || _barred('purchases', storeId) ? (vendor: <String, List<String>>{}, petty: <String, List<String>>{}) : (
    vendor: {
      'yc_drink': ['示範酒商A', '示範酒商B'],
    },
    petty: {
      'yc_misc': ['示範五金行'],
    },
  );

  @override
  Future<ShiftMonth> shiftMonth(String storeId, DateTime month) async {
    if (_fresh) return _freshShiftMonth(month);
    // 示範班表：這個月以前排好了；下個月以後是空的，可以試「自動排班」
    final m = DateTime(month.year, month.month, 1);
    final now = DateTime.now();
    final future = m.isAfter(DateTime(now.year, now.month, 1));
    final days = DateTime(m.year, m.month + 1, 0).day;
    final key = '${m.year}-${m.month}';
    const fulls = ['阿明', '小安', '阿哲'];
    const parts = {
      '小魚': {5, 6},
      '阿凱': {6, 7},
      '芳芳': {3, 4},
      '小白': {5, 6, 7},
      '阿樂': {1, 2, 4},
    };
    final marks = <String, Map<int, String>>{};
    if (_demoShifts.containsKey(key)) {
      marks.addAll({
        for (final e in _demoShifts[key]!.entries) e.key: {...e.value},
      });
    } else if (!future && _cafeDemo(storeId)) {
      // 公版「示範咖啡館」：白天的早班（AM）、晚班（PM），兼職排白天的時段
      for (final (i, _) in fulls.indexed) {
        marks['f$i'] = {
          for (var d = 1; d <= days; d++) d: ((d + i * 2) % 7) < 2 ? '休' : ((d + i) % 2 == 0 ? 'AM' : 'PM'),
        };
      }
      const ranges = ['08:00-12:00', '12:00-16:00', '16:00-20:00'];
      for (final (i, wds) in parts.values.indexed) {
        marks['p$i'] = {
          for (var d = 1; d <= days; d++)
            if (wds.contains(DateTime(m.year, m.month, d).weekday) && (d + i) % 3 != 0) d: ranges[(d + i) % ranges.length],
        };
      }
    } else if (!future) {
      for (final (i, _) in fulls.indexed) {
        marks['f$i'] = {
          for (var d = 1; d <= days; d++) d: ((d + i * 2) % 7) < 2 ? '休' : 'V',
        };
      }
      for (final (i, wds) in parts.values.indexed) {
        marks['p$i'] = {
          for (var d = 1; d <= days; d++)
            if (wds.contains(DateTime(m.year, m.month, d).weekday) &&
                (d + i) % 3 != 0)
              // 兼職排時段（ops 0174 的預設：日～四 18:00-01:30、五六 18:00-02:30）
              d: const {5, 6}.contains(DateTime(m.year, m.month, d).weekday) ? '18:00-02:30' : '18:00-01:30',
        };
      }
    }
    // 範例店改過的格子（三份報告 2026-12-04：改了班表、看完修改紀錄回來就不見）
    for (final e in (_sampleShiftEdits['$storeId|$key'] ?? const <String, Map<int, String?>>{}).entries) {
      final cells = marks.putIfAbsent(e.key, () => {});
      for (final d in e.value.entries) {
        if (d.value == null) {
          cells.remove(d.key);
        } else {
          cells[d.key] = d.value!;
        }
      }
    }
    return ShiftMonth(
      m,
      withLeaveDates(_ordered([
        // 示範全名（虛構）；小白、阿樂故意沒填，示範「沒填全名」的樣子。阿明＝登入的示範帳號，阿凱已經對應好
        for (final (i, n) in fulls.indexed)
          _sampleEdited(storeId, ShiftPerson(
            id: 'f$i',
            name: n,
            fullName: _demoFullNames[n],
            sortOrder: i,
            // 阿明＝老闆帳號、阿哲＝正職帳號（staff@demo），都已經確認
            userId: i == 0 && !_isKiosk ? 'demo-user' : (i == 2 ? 'u3' : null),
            userVerified: (i == 0 && !_isKiosk) || i == 2,
            linkId: _demoLinks['f$i'],
          )),
        for (final (i, n) in parts.keys.indexed)
          _sampleEdited(storeId, ShiftPerson(
            id: 'p$i',
            name: n,
            fullName: _demoFullNames[n],
            kind: 'part',
            sortOrder: 10 + i,
            // 兼職的示範帳號登入時，小魚就是他：原本班表頁寫「你的帳號還沒連到班表」，同一頁打卡卻認得他
            // （第三份報告 2026-12-30 三-7）；老闆那邊照舊還沒對應，留給人試「對應帳號」
            userId: i == 1 ? 'u2' : (i == 0 && _isPart ? 'demo-part' : null),
            userVerified: i == 1 || (i == 0 && _isPart),
            linkId: _demoLinks['p$i'],
          )),
        // 公版示範：名冊匯入的人（ops 0170）
        if (AppConfig.selfSignup) ...[for (final x in _demoStaffPeople) x.p],
        // 範例店自己加的人（三份報告 2026-12-04：在範例店新增員工，清單找不到）
        ...?_samplePeople[storeId],
      ]), {
        // 員工離職設的最後工作日（重測 12/10：之後的月份不再列）
        for (final e in _hr.entries)
          if (e.value['leave'] case final DateTime d) e.key: d,
      }, m),
      marks,
      // 「月會日」是隱城自己的；公版的範例店用一般的說法
      future ? const {} : const {3: AppConfig.selfSignup ? '盤點日' : '月會日'},
      {
        if (!future || _demoOff.containsKey(key))
          for (final (i, _) in fulls.indexed)
            'f$i': ShiftStats(
              shouldOff: _demoOff[key]?['f$i'] ?? 9,
              prevUnused: 3,
            ),
      },
      [...?_demoPhotos[key]],
      _demoDrafts[key],
      ShiftOptions([..._optsOf(storeId)]),
    );
  }

  final _demoShifts =
      <String, Map<String, Map<int, String>>>{}; // 示範：公布過的班表（只存在記憶體）
  // 範例店在畫面上改的格子（'店|年-月' → 人 → 日 → 記號，null＝清掉）、加的人、修改紀錄（只存在記憶體）
  final _sampleShiftEdits = <String, Map<String, Map<int, String?>>>{};
  final _samplePeople = <String, List<ShiftPerson>>{};
  final _sampleEdits = <String, ShiftPerson>{}; // 範例店原本的人改過的身份、加入排班（'店|人' → 改過的那筆）
  ShiftPerson _sampleEdited(String storeId, ShiftPerson p) {
    final e = _sampleEdits['$storeId|${p.id}'];
    if (e == null) return p;
    return ShiftPerson(
      id: p.id,
      name: p.name,
      fullName: (e.fullName ?? '').trim().isEmpty ? p.fullName : e.fullName!.trim(),
      kind: e.kind,
      sortOrder: p.sortOrder,
      active: e.active,
      hireDate: e.hireDate ?? p.hireDate,
      roleCode: p.roleCode,
      userId: p.userId,
      userVerified: p.userVerified,
      linkId: p.linkId,
      supportOnly: e.supportOnly,
    );
  }
  final _sampleShiftLog = <String, List<ShiftChange>>{};
  // 自己開的新店：自己加的班表人員、自己排的格子、每天的備註、統計（只存在記憶體）
  final _freshPeople = <ShiftPerson>[];

  /// 班表人員拖曳排序（修改清單 #40）：示範版範例店原本的人不能改，只記順序；有拖過才照順序排（正職在前）
  final _demoSort = <String, int>{};
  List<ShiftPerson> _ordered(List<ShiftPerson> l) {
    // 跟正式版一樣正職一定在前（名冊匯入、自己加的人可能混在一起；Codex P2）；沒拖過就照原本的先後
    if (_demoSort.isEmpty) return [...l.where((p) => p.isFull), ...l.where((p) => !p.isFull)];
    ShiftPerson withOrder(ShiftPerson p, int o) => ShiftPerson(
        id: p.id, name: p.name, fullName: p.fullName, kind: p.kind, sortOrder: o, hireDate: p.hireDate,
        active: p.active, roleCode: p.roleCode, userId: p.userId, userVerified: p.userVerified, linkId: p.linkId,
        supportOnly: p.supportOnly);
    final out = [for (final p in l) _demoSort[p.id] == null ? p : withOrder(p, _demoSort[p.id]!)];
    final idx = {for (final (i, p) in out.indexed) p.id: i};
    out.sort((a, b) {
      if (a.isFull != b.isFull) return a.isFull ? -1 : 1;
      final c = a.sortOrder.compareTo(b.sortOrder);
      return c != 0 ? c : idx[a.id]!.compareTo(idx[b.id]!);
    });
    return out;
  }
  final _freshNotes = <String, Map<int, String>>{};
  final _freshStats = <String, Map<String, ShiftStats>>{};
  ShiftMonth _freshShiftMonth(DateTime month) {
    final m = DateTime(month.year, month.month, 1);
    final key = '${m.year}-${m.month}';
    return ShiftMonth(
      m,
      _ordered([..._freshPeople, ..._demoStaffPeople.map((x) => x.p)]),
      {for (final e in (_demoShifts[key] ?? const <String, Map<int, String>>{}).entries) e.key: {...e.value}},
      {...?_freshNotes[key]},
      {
        for (final e in (_freshStats[key] ?? const <String, ShiftStats>{}).entries) e.key: e.value,
        for (final e in (_demoOff[key] ?? const <String, double>{}).entries)
          if (!(_freshStats[key]?.containsKey(e.key) ?? false)) e.key: ShiftStats(shouldOff: e.value),
      },
      [...?_demoPhotos[key]],
      _demoDrafts[key],
      ShiftOptions([..._markOpts]),
    );
  }
  final _demoOff = <String, Map<String, double>>{};
  // 公版「示範咖啡館」的班別與時段（同開店時咖啡廳的範本）
  final _cafeMarkOpts = <ShiftMarkOption>[
    const ShiftMarkOption(id: 'c1', kind: 'code', mark: 'AM', timeRange: '08:00-16:00', sortOrder: 1, label: '早班'),
    const ShiftMarkOption(id: 'c2', kind: 'code', mark: 'PM', timeRange: '12:00-20:00', sortOrder: 2, label: '午班'),
    const ShiftMarkOption(id: 'c3', kind: 'range', mark: '08:00-12:00', sortOrder: 3),
    const ShiftMarkOption(id: 'c4', kind: 'range', mark: '12:00-16:00', sortOrder: 4),
    const ShiftMarkOption(id: 'c5', kind: 'range', mark: '16:00-20:00', sortOrder: 5),
  ];
  List<ShiftMarkOption> _optsOf(String storeId) => _cafeDemo(storeId) ? _cafeMarkOpts : _markOpts;
  // 刪除、停用只帶代號：兩份都找
  List<ShiftMarkOption> _optsHaving(String id) => _cafeMarkOpts.any((x) => x.id == id) ? _cafeMarkOpts : _markOpts;
  final _markOpts = <ShiftMarkOption>[
    const ShiftMarkOption(id: 'r1', kind: 'range', mark: '18:00-00:30'),
    const ShiftMarkOption(id: 'r2', kind: 'range', mark: '19:00-01:30'),
    const ShiftMarkOption(id: 'r3', kind: 'range', mark: '18:00-01:30'),
    const ShiftMarkOption(id: 'r4', kind: 'range', mark: '18:00-02:30'),
  ];
  @override
  Future<void> saveShiftMarkOption(String storeId, ShiftMarkOption o) async {
    _roGuard();
    final opts = _optsOf(storeId);
    opts.removeWhere((x) => x.id == o.id && o.id.isNotEmpty);
    opts.add(
      ShiftMarkOption(
        id: o.id.isEmpty ? '${DateTime.now().microsecondsSinceEpoch}' : o.id,
        kind: o.kind,
        mark: o.mark,
        timeRange: o.timeRange,
        breakMinutes: o.breakMinutes,
        breakStart: o.breakStart,
        label: o.label,
      ),
    );
  }

  @override
  Future<void> deleteShiftMarkOption(String id) async {
    _roGuard();
    return _optsHaving(id).removeWhere((x) => x.id == id);
  }
  @override
  Future<void> setShiftMarkOptionHidden(String id, bool hidden) async {
    _roGuard();
    final opts = _optsHaving(id);
    final i = opts.indexWhere((x) => x.id == id);
    if (i < 0) return;
    final o = opts[i];
    opts[i] = ShiftMarkOption(
      id: o.id,
      kind: o.kind,
      mark: o.mark,
      timeRange: o.timeRange,
      breakMinutes: o.breakMinutes,
      breakStart: o.breakStart,
      sortOrder: o.sortOrder,
      hidden: hidden,
      label: o.label,
    );
  }

  // 0113 示範：修改紀錄、還原、指定帳號
  @override
  Future<List<ShiftChange>> shiftChangeHistory(
    String storeId,
    DateTime month,
  ) async {
    if (_fresh) return const [];
    final at = DateTime(month.year, month.month, 1, 13, 12);
    return [
      ...?_sampleShiftLog['$storeId|${month.year}-${month.month}']?.reversed,
      ShiftChange(
        changeId: 'c2',
        at: at.add(const Duration(days: 6, hours: 3)),
        actorName: '示範店長',
        source: 'manual',
        personId: 'f1',
        workDate: DateTime(month.year, month.month, 19),
        before: 'V',
        after: '休',
      ),
      for (var d = 1; d <= 3; d++)
        ShiftChange(
          changeId: 'c1',
          at: at,
          actorName: '示範老闆',
          source: 'photo',
          personId: 'f0',
          workDate: DateTime(month.year, month.month, d),
          before: null,
          after: 'V',
        ),
    ];
  }

  @override
  Future<int> undoShiftChange(String storeId, String changeId) async {
    _roGuard();
    return 1;
  }
  @override
  Future<void> assignShiftAccount(String personId, String? userId) async {
    _roGuard();
    if (!_fresh) return;
    ShiftPerson withUser(ShiftPerson p, String? u) => ShiftPerson(
        id: p.id, name: p.name, fullName: p.fullName, kind: p.kind, sortOrder: p.sortOrder, hireDate: p.hireDate,
        active: p.active, roleCode: p.roleCode, userId: u, userVerified: u != null, linkId: p.linkId,
        supportOnly: p.supportOnly);
    ShiftPerson? next(ShiftPerson p) => p.id == personId
        ? withUser(p, userId)
        : (userId != null && p.userId == userId ? withUser(p, null) : null); // 同一個帳號原本對應別人：先解除
    for (var i = 0; i < _freshPeople.length; i++) {
      final n = next(_freshPeople[i]);
      if (n != null) _freshPeople[i] = n;
    }
    // 名冊匯入的人也一樣（Codex 審查）
    for (var k = 0; k < _demoStaffPeople.length; k++) {
      final n = next(_demoStaffPeople[k].p);
      if (n != null) _demoStaffPeople[k] = (p: n, batch: _demoStaffPeople[k].batch);
    }
  }

  // 0098 示範：兩家店同一個人。隱城的「小安」已經連到小城外的「陳怡安」，其他人可以試著連
  final _demoLinks = <String, String>{'f1': 'L1', 'xf1': 'L1'};
  static const _demoXcPeople = [
    ('xf0', '阿豪', '吳俊豪', 'full'),
    ('xf1', '怡安', '陳怡安', 'full'),
    ('xf2', '小魚', '余曉雯', 'part'),
    ('xf3', '阿德', null, 'part'),
  ];
  @override
  Future<List<ShiftLinkStore>> shiftLinkStores(String storeId) async {
    // 只有兩家店都是老闆的人看得到（示範：隱城老闆身分；正職、店長、打卡帳號、新開的店都沒有）
    if (storeId != 'yc' || _isStaff || _isManager || _isKiosk || _isNew)
      return const [];
    return [
      ShiftLinkStore(
        storeId: 'xc',
        storeName: _xcName,
        people: [
          for (final (i, (id, nick, full, kind)) in _demoXcPeople.indexed)
            ShiftPerson(
              id: id,
              name: nick,
              fullName: full,
              kind: kind,
              sortOrder: i,
              linkId: _demoLinks[id],
            ),
        ],
      ),
    ];
  }

  @override
  Future<void> linkShiftPeople(String personId, String otherPersonId) async {
    _roGuard();
    if (_isStaff || _isManager) throw Exception('message: 只有兩家店的老闆能連結,');
    final a = _demoLinks[personId], b = _demoLinks[otherPersonId];
    if (a != null && b != null && a != b)
      throw Exception('message: 同一家店已經有另一個人連到這個人了，請先解除,');
    final v = a ?? b ?? 'L${DateTime.now().microsecondsSinceEpoch}';
    _demoLinks[personId] = v;
    _demoLinks[otherPersonId] = v;
  }

  @override
  Future<void> unlinkShiftPerson(String personId) async {
    _roGuard();
    if (_isStaff || _isManager) throw Exception('message: 只有老闆能解除連結,');
    final v = _demoLinks.remove(personId);
    if (v == null) return;
    final rest = [
      for (final e in _demoLinks.entries)
        if (e.value == v) e.key,
    ];
    if (rest.length < 2) rest.forEach(_demoLinks.remove);
  }

  /// 示範資料裡寫死的暱稱 → 顯示用的名字（全名），跟正式版從資料庫讀回來後的換法一樣
  String _dn(String id, String nick) => personLabel(nick, _demoFullNames[nick]);
  static const _demoFullNames = {
    '阿明': '林志明',
    '小安': '陳怡安',
    '阿哲': '張哲瑋',
    '小魚': '余曉雯',
    '阿凱': '王凱文',
    '芳芳': '李芳芳',
  };
  @override
  Future<List<ShiftAccountCandidate>> shiftAccountCandidates(
    String storeId,
  ) async => _fresh
      ? [
          () {
            final me = [..._freshPeople, ..._demoStaffPeople.map((x) => x.p)]
                .where((p) => p.userId == 'demo-user')
                .firstOrNull; // 名冊匯入的人也可能對應到自己
            return ShiftAccountCandidate(
              userId: 'demo-user',
              name: _myName,
              role: 'owner',
              personId: me?.id,
              personName: me?.name,
              verified: me != null,
            );
          }(),
        ]
      : [
    ShiftAccountCandidate(
      userId: 'demo-user',
      name: _isManager ? '示範店長' : '示範帳號',
      role: _isManager ? 'manager' : 'owner',
      personId: 'f0',
      personName: '阿明',
      verified: true,
    ),
    const ShiftAccountCandidate(userId: 'u3', name: '小安的帳號', role: 'staff'),
    const ShiftAccountCandidate(userId: 'u4', name: '阿哲的帳號', role: 'staff'),
    const ShiftAccountCandidate(
      userId: 'u2',
      name: '阿凱的帳號',
      role: 'parttime',
      personId: 'p1',
      personName: '阿凱',
      verified: true,
    ),
    const ShiftAccountCandidate(userId: 'u5', name: '小魚的帳號', role: 'parttime'),
  ];
  @override
  Future<void> swapShift(String storeId, String aPerson, DateTime aDate, String bPerson, DateTime bDate,
      String? aExpected, String? bExpected) async {
    _roGuard();
    // 示範版：照資料庫（ops 0200）的規則比對畫面上看到的，再兩格各改一次
    final a = (await shiftMonth(storeId, aDate)).mark(aPerson, aDate.day);
    final b = (await shiftMonth(storeId, bDate)).mark(bPerson, bDate.day);
    if (a != aExpected || b != bExpected) {
      throw Exception('message: SHIFT_CHANGED：這兩格剛被別人改過了，請重新載入再換,');
    }
    await setShift(storeId, aPerson, aDate, b);
    await setShift(storeId, bPerson, bDate, a);
  }

  @override
  Future<void> setShift(
    String storeId,
    String personId,
    DateTime date,
    String? mark, {
    bool compare = false,
    String? expected,
  }) async {
    _roGuard();
    if (!_fresh) {
      // 範例店：班表是算出來的，改過的格子另外記，讀的時候蓋上去；修改紀錄照實記一筆
      final key = '${date.year}-${date.month}';
      final before = (await shiftMonth(storeId, date)).mark(personId, date.day);
      final after = (mark == null || mark.isEmpty) ? null : mark;
      if ((before ?? '') == (after ?? '')) return;
      _noteChangedCell(storeId, personId, date);
      _sampleShiftEdits.putIfAbsent('$storeId|$key', () => {}).putIfAbsent(personId, () => {})[date.day] = after;
      _sampleShiftLog.putIfAbsent('$storeId|$key', () => []).add(ShiftChange(
            changeId: 's${_seq++}',
            at: DateTime.now(),
            actorName: _myName,
            source: 'manual',
            personId: personId,
            workDate: DateTime(date.year, date.month, date.day),
            before: before,
            after: after,
          ));
      return;
    }
    final cells = _demoShifts.putIfAbsent('${date.year}-${date.month}', () => {}).putIfAbsent(personId, () => {});
    if ((cells[date.day] ?? '') == (mark ?? '')) return;
    _noteChangedCell(storeId, personId, date);
    if (mark == null || mark.isEmpty) {
      cells.remove(date.day);
    } else {
      cells[date.day] = mark;
    }
  }
  @override
  Future<void> setShiftNote(
    String storeId,
    DateTime date,
    String? note,
  ) async {
    _roGuard();
    if (!_fresh) return;
    final notes = _freshNotes.putIfAbsent('${date.year}-${date.month}', () => {});
    if (note == null || note.trim().isEmpty) {
      notes.remove(date.day);
    } else {
      notes[date.day] = note.trim();
    }
  }
  @override
  Future<void> saveShiftPerson(
    String storeId,
    ShiftPerson p, {
    bool isNew = false,
  }) async {
    _roGuard();
    if (!isNew && p.id.isNotEmpty) _demoSort[p.id] = p.sortOrder;
    if (!_fresh) {
      // 範例店也存得進去（三份報告 2026-12-04：新增員工後清單找不到）；範例店原本的人照舊不能改
      final name = p.name.trim();
      if (name.isEmpty) throw Exception('message: 請填名字,');
      final list = _samplePeople.putIfAbsent(storeId, () => []);
      final i = list.indexWhere((x) => x.id == p.id);
      if (i < 0 && !isNew) {
        // 範例店原本的人：記下改過的排班身份、加入排班、全名、到職日（第四份報告 #08：畫面寫「改了馬上存」，
        // 重進又變回原樣、自動排班照排）。名字、帳號連結照舊
        if (_seedPerson(p.id)) _sampleEdits['$storeId|${p.id}'] = p;
        return;
      }
      final row = ShiftPerson(
        id: i < 0 ? 'sp${++_seq}' : p.id,
        name: name,
        fullName: (p.fullName ?? '').trim().isEmpty ? null : p.fullName!.trim(),
        kind: p.kind,
        roleCode: p.roleCode,
        sortOrder: i < 0 ? 100 + list.length : p.sortOrder,
        active: p.active,
        hireDate: p.hireDate,
        userId: p.userId,
        userVerified: p.userVerified,
        linkId: p.linkId,
        supportOnly: p.supportOnly,
      );
      if (i < 0) {
        list.add(row);
      } else {
        list[i] = row;
      }
      return;
    }
    final name = p.name.trim();
    if (name.isEmpty) throw Exception('message: 請填名字,');
    // 名冊匯入的人（_demoStaffPeople）跟自己加的（_freshPeople）是同一份名單：同名一樣擋、改的時候改原本那筆（Codex 審查）
    final everyone = [..._freshPeople, ..._demoStaffPeople.map((x) => x.p)];
    if (everyone.any((x) => x.name == name && x.id != p.id)) {
      throw Exception('message: duplicate key value violates unique constraint "shift_people_store_id_name_key",');
    }
    final row = ShiftPerson(
      id: isNew || p.id.isEmpty ? 'fp${++_seq}' : p.id,
      name: name,
      fullName: (p.fullName ?? '').trim().isEmpty ? null : p.fullName!.trim(),
      kind: p.kind,
      roleCode: p.roleCode,
      sortOrder: isNew ? everyone.length : p.sortOrder,
      active: p.active,
      hireDate: p.hireDate,
      userId: p.userId,
      userVerified: p.userVerified,
      linkId: p.linkId,
      supportOnly: p.supportOnly,
    );
    final k = _demoStaffPeople.indexWhere((x) => x.p.id == row.id);
    if (k >= 0) {
      _demoStaffPeople[k] = (p: row, batch: _demoStaffPeople[k].batch);
      return;
    }
    final i = _freshPeople.indexWhere((x) => x.id == row.id);
    if (i < 0) {
      _freshPeople.add(row);
    } else {
      _freshPeople[i] = row;
    }
  }
  @override
  Future<void> saveShiftStats(
    String storeId,
    String personId,
    DateTime month,
    ShiftStats s,
  ) async {
    _roGuard();
    if (_fresh) _freshStats.putIfAbsent('${month.year}-${month.month}', () => {})[personId] = s;
    if (s.shouldOff != null)
      _demoOff.putIfAbsent('${month.year}-${month.month}', () => {})[personId] =
          s.shouldOff!;
  }
  // 示範：未休／補休只往回算上個月（應休 − 已休），更早的當 0
  @override
  Future<Map<String, double>> compLeaveCarry(String storeId, DateTime month) async {
    final prev = await shiftMonth(storeId, DateTime(month.year, month.month - 1));
    return {
      for (final p in prev.people.where((p) => p.isFull))
        if (compLeaveEnd(null,
                manual: prev.stats[p.id]?.compUnused,
                shouldOff: prev.stats[p.id]?.shouldOff,
                taken: prev.offDays(p.id))
            case final b?)
          p.id: b,
    };
  }
  // 示範：上傳的班表照片與辨識草稿（只存在記憶體）。公版那一份（SELF_SIGNUP）示範 api 模式：上傳完直接辨識
  final _demoPhotos = <String, List<ShiftPhoto>>{};
  final _demoDrafts = <String, ShiftDraft>{};
  @override
  Future<void> uploadShiftPhoto(String storeId, DateTime month, Uint8List jpeg) async {
    _roGuard();
    final key = '${month.year}-${month.month}';
    final list = _demoPhotos.putIfAbsent(key, () => []);
    list.add(ShiftPhoto('ph${list.length + 1}', 'demo/schedules/$key-${list.length + 1}.jpg', DateTime.now()));
    _demoDrafts[key] = ShiftDraft(id: 'dr-$key-${list.length}', status: 'pending', createdAt: DateTime.now(),
        message: AppConfig.selfSignup ? '' : null);
  }
  @override
  Future<String> shiftPhotoAiMode(String storeId) async => AppConfig.selfSignup ? 'api' : 'subscription';
  @override
  Future<int?> readShiftPhotos(String storeId, DateTime month) async {
    final key = '${month.year}-${month.month}';
    final old = _demoDrafts[key];
    if (old == null || !old.isPending) throw Exception('message: 這個月沒有待辨識的照片,');
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    final days = DateTime(month.year, month.month + 1, 0).day;
    // 用班別的店讀成這家店的班別（不然格子裡出現圖例沒有的 V，試用報告 2026-12-02）
    final codes = StoreFeatures.ofStore(storeId).shiftCodes
        ? [for (final o in _optsOf(storeId)) if (o.isCode && !o.hidden) o.mark]
        : const <String>[];
    final w = codes.isEmpty ? 'V' : codes.first;
    final entries = <String, Map<int, String>>{
      '阿明': {for (var d = 1; d <= days; d++) d: d % 7 < 2 ? '休' : w},
      '小安': {for (var d = 1; d <= days; d++) d: (d + 3) % 7 < 2 ? '休' : w},
      '小魚': {for (var d = 1; d <= days; d++) if (d % 3 == 0) d: w},
    };
    _demoDrafts[key] = ShiftDraft(
      id: old.id,
      status: 'ready',
      createdAt: old.createdAt,
      processedAtRaw: DateTime.now().toUtc().toIso8601String(),
      photoCount: _demoPhotos[key]?.length ?? 1,
      people: const [ShiftDraftPerson('阿明', 'full'), ShiftDraftPerson('小安', 'full'), ShiftDraftPerson('小魚', 'part')],
      entries: entries,
      warnings: const ['示範版不會真的讀照片：下面是固定的範例結果，跟你傳的照片無關', '小魚 12 號看不清楚'],
    );
    // 舊版示範流程直接拿辨識好的草稿套用。記下當時的正式班表，套用仍要比版本。
    final ready = _demoDrafts[key]!;
    final base = await shiftMonth(storeId, month);
    _legacyPhotoVersions[ready] = (storeId, month, _photoMarks(base), _photoNotes(base));
    return entries.values.fold<int>(0, (a, e) => a + e.length);
  }
  @override
  Future<void> deleteShiftPhoto(String photoId) async {
    _roGuard();
    for (final e in _demoPhotos.entries) {
      e.value.removeWhere((p) => p.id == photoId);
    }
  }
  String _photoNotes(ShiftMonth m) => jsonEncode([
    [for (final e in m.notes.entries) [e.key, e.value]],
    [for (final e in m.stats.entries) [e.key, ...e.value.values]],
  ]);
  String _photoMarks(ShiftMonth m) => jsonEncode([
    for (final p in m.marks.entries)
      for (final e in p.value.entries) [p.key, e.key, e.value],
  ]);
  final _photoStores = <String, (String, DateTime)>{};
  final _legacyPhotoVersions = Expando<(String, DateTime, String, String)>();
  @override
  Future<String?> shiftNotesVersion(String storeId, DateTime month) async => _photoNotes(await shiftMonth(storeId, month));
  @override
  Future<ShiftPhotoPreview> shiftPhotoPreview(String storeId, DateTime month, String draftId) async {
    final m = await shiftMonth(storeId, month);
    final d = m.draft;
    if (d == null || d.id != draftId || !d.isReady) throw const StaleWrite('照片草稿已變更，請重新整理。');
    _photoStores[d.id] = (storeId, month);
    return ShiftPhotoPreview(m, d, _photoMarks(m), _photoNotes(m));
  }
  @override
  Future<int> applyShiftDraft(ShiftDraft d, {String? monthVersion, String? notesVersion}) async {
    _roGuard();
    var scope = _photoStores[d.id];
    final legacy = _legacyPhotoVersions[d];
    if (scope == null && monthVersion == null && notesVersion == null && legacy != null) {
      scope = (legacy.$1, legacy.$2);
      monthVersion = legacy.$3;
      notesVersion = legacy.$4;
    }
    if (scope == null) throw const StaleWrite('請先重讀照片草稿。');
    final current = await shiftPhotoPreview(scope.$1, scope.$2, d.id);
    if (monthVersion != current.monthVersion || notesVersion != current.notesVersion ||
        d.processedAtRaw != current.draft.processedAtRaw) {
      throw const StaleWrite('班表、備註或統計已改過，請重新打開預覽。');
    }
    _photoStores.remove(d.id);
    _demoDrafts.removeWhere((_, v) => v.id == d.id);
    return d.cellCount;
  }
  @override
  Future<void> dismissShiftDraft(String draftId) async {
    _roGuard();
    return _demoDrafts.removeWhere((_, v) => v.id == draftId);
  }
  @override
  int _photoAsk = 0;
  // 只給驗收用：照片放在這個預覽自己的資料夾（tool/qa/photos.py 產生的假照片），一筆一張
  Future<String> shiftPhotoUrl(String path) async {
    final id = path.split('/').last.replaceAll('.jpg', '');
    final i = _purchases.indexWhere((p) => p.id == id);
    final n = i >= 0 ? i + 1 : 60 + id.codeUnits.fold(0, (a, b) => (a * 31 + b) % 20);
    final old = Uri.base.queryParameters['old'] == '1' ? '&old=1' : '';
    return '${Uri.base.resolve('qa/storage/v1/object/sign/receipts/')}$n.jpg?token=t${_photoAsk++}x${DateTime.now().microsecondsSinceEpoch}$old';
  }

  // 自動排班（示範：只存在記憶體）
  // 用完整的日期記：原本只記幾號，填二月的，一月、三月也跟著變（全店實測 2026-12-30 C01）
  final _shiftReq = <String, Map<DateTime, String>>{};
  final _shiftRules = <String, ShiftRule>{};
  var _staffing = <int, StaffingNeed>{
    for (var w = 1; w <= 7; w++) w: StaffingNeed(w >= 5 && w <= 6 ? 4 : 3, 1),
  };
  final _staffDays = <DateTime, int>{};
  static Map<int, T> _inMonth<T>(Map<DateTime, T> all, DateTime month) =>
      {for (final e in all.entries) if (e.key.year == month.year && e.key.month == month.month) e.key.day: e.value};
  var _deadline = 20;
  Set<String> _departedBefore(DateTime month) => {
    for (final e in _hr.entries)
      if (e.value['leave'] case final DateTime d when d.isBefore(DateTime(month.year, month.month))) e.key,
  };

  @override
  Future<ShiftRequestIds> shiftRequestIds(String storeId, DateTime month) async {
    final setup = await shiftPlanSetup(storeId, month);
    return (
      available: {for (final e in setup.requests.entries) if (e.value.containsValue('on')) e.key},
      departed: _departedBefore(month),
    );
  }

  @override
  Future<bool> hasScheduleStaff(String storeId, DateTime month) async {
    final departed = _departedBefore(month);
    return (await shiftMonth(storeId, month)).people
        .any((p) => p.active && !p.supportOnly && !departed.contains(p.id));
  }

  @override
  Future<ShiftPlanSetup> shiftPlanSetup(String storeId, DateTime month) async =>
      // 都給複本：畫面會先改自己拿到的那份再存（只能看的時候存不進去），給同一份的話示範資料會跟著被改掉
      ShiftPlanSetup(
        staffing: Map.of(_staffing),
        specialDays: _inMonth(_staffDays, month),
        deadline: _deadline,
        rules: Map.of(_shiftRules),
        requests: {
          for (final e in _shiftReq.entries)
            if (_inMonth(e.value, month) case final days when days.isNotEmpty) e.key: days
        },
        pairRules: [..._pairRules],
        preferRun: _preferRun,
        offPerDay: _offPerDay,
        offMonthMax: _offMonthMax,
        partWeekdayMarks: Map.of(_partWeekdayMarks),
      );
  final _pairRules = <PairRule>[];
  @override
  Future<void> addShiftPairRule(
    String storeId,
    String a,
    String b,
    String kind,
  ) async {
    _roGuard();
    return _pairRules.add(
    PairRule(
      id: '${DateTime.now().microsecondsSinceEpoch}',
      a: a,
      b: b,
      kind: kind,
    ),
  );
  }
  @override
  Future<void> deleteShiftPairRule(String id) async {
    _roGuard();
    return _pairRules.removeWhere((r) => r.id == id);
  }
  @override
  Future<Map<int, Set<String>>?> shiftOffTaken(
    String storeId,
    DateTime month,
  ) async => null; // App 自己算
  // 人 → 月份 → 那個月記的調整（同 ops 0175：記在那個月，之後的月份往後帶）
  final Map<String, Map<DateTime, double>> _leaveAdj = {};
  // 人 → 月份 → 那個月排了幾天特休（讀月份時記下，調整時拿來即時算月底餘額）
  final Map<String, Map<DateTime, int>> _leaveUsed = {};
  double _leaveEnd(String id, DateTime month) =>
      _leaveBase(id, month) - (_leaveUsed[id]?[month] ?? 0);
  // 範例店的人起算 7 天；自己新增（含在範例店新增的）、名冊匯入的人從 0 開始（第四批驗收 2026-12-03：剛加的人就有 7 天特休，看起來像算錯）
  bool _addedByUser(String id) =>
      _freshPeople.any((x) => x.id == id) ||
      _demoStaffPeople.any((x) => x.p.id == id) ||
      _samplePeople.values.any((l) => l.any((x) => x.id == id));
  double _leaveBase(String id, DateTime month) =>
      (_addedByUser(id) ? 0 : 7) +
      (_leaveAdj[id]?.entries
              .where((e) => !e.key.isAfter(month))
              .fold<double>(0, (s, e) => s + e.value) ??
          0);
  @override
  Future<Map<String, SpecialLeave>?> specialLeaveStatus(
    String storeId,
    DateTime month,
  ) async {
    final d = await shiftMonth(storeId, month);
    final now = DateTime.now();
    final m = DateTime(month.year, month.month);
    for (final p in d.people.where((p) => p.isFull)) {
      _leaveUsed.putIfAbsent(p.id, () => {})[m] = d.leaveDays(p.id);
    }
    return {
      for (final p in d.people.where((p) => p.isFull))
        p.id: SpecialLeave(
          start: DateTime(2026, 11, 1),
          balance: _leaveEnd(p.id, m),
          usedInMonth: d.leaveDays(p.id),
          nextGrantDate: p.hireDate == null
              ? null
              : lsaSpecialGrants(p.hireDate!)
                    .map((g) => g.$1)
                    .where((x) => x.isAfter(now))
                    .firstOrNull,
          nextGrantDays: p.hireDate == null
              ? null
              : lsaSpecialGrants(p.hireDate!)
                    .where((g) => g.$1.isAfter(now))
                    .firstOrNull
                    ?.$2
                    .toDouble(),
        ),
    };
  }

  @override
  Future<bool> payrollAccess(String storeId) async => _can('payroll', storeId);

  /// 同資料庫 0363：自己新增的正職，到職滿半年、還沒調過特休的
  @override
  Future<List<SpecialLeaveHint>?> specialLeaveHints(String storeId) async {
    if (!_can('attendance', storeId)) return const [];
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);
    final d = await shiftMonth(storeId, now);
    return [
      for (final p in d.people)
        if (p.isFull && p.active && p.hireDate != null && _addedByUser(p.id) && !_leaveAdj.containsKey(p.id))
          if (lsaSpecialGrants(p.hireDate!, years: 60).where((g) => !g.$1.isAfter(today)).lastOrNull case final g?)
            SpecialLeaveHint(
                personId: p.id,
                name: p.label,
                hireDate: p.hireDate!,
                from: g.$1,
                to: switch (lsaSpecialGrants(p.hireDate!, years: 60).firstWhere((x) => x.$1.isAfter(today)).$1) {
                  final n => DateTime(n.year, n.month, n.day - 1)
                },
                days: g.$2.toDouble(),
                marked: d.leaveDays(p.id).toInt()),
    ];
  }

  @override
  Future<double> beginSpecialLeave(String personId, double used, {required double days}) async {
    _roGuard();
    if (used > days) throw Exception('message: 已經用了幾天請填 0～${dayText(days)}，可以有半天（0.5）,');
    final now = DateTime.now();
    await setSpecialLeave(personId, days - used, month: DateTime(now.year, now.month));
    return days - used;
  }

  @override
  Future<void> setSpecialLeave(
    String personId,
    double balance, {
    required DateTime month,
    String? note,
  }) async {
    _roGuard();
    final m = DateTime(month.year, month.month);
    final adj = _leaveAdj.putIfAbsent(personId, () => {});
    adj[m] = (adj[m] ?? 0) + balance - _leaveEnd(personId, m);
  }
  @override
  Future<void> setShiftRequest(
    String storeId,
    String personId,
    DateTime date,
    String? kind,
  ) async {
    _roGuard();
    final day = DateTime(date.year, date.month, date.day), now = DateTime.now();
    // 員工過了截止日不能改（同資料庫 app.shift_request_ok）；老闆、店長可以替他改
    if ((_isStaff || _isPart) &&
        DateTime(now.year, now.month, now.day).isAfter(ShiftPlanSetup.deadlineFor(DateTime(day.year, day.month), _deadline))) {
      throw Exception('message: 已經過了填寫截止日，請找老闆或店長改,');
    }
    final m = _shiftReq.putIfAbsent(personId, () => {});
    if (kind == null) {
      m.remove(day);
    } else {
      m[day] = kind;
    }
  }

  @override
  Future<void> saveShiftRule(String storeId, ShiftRule r) async {
    _roGuard();
    _shiftRules[r.personId] = r;
  }
  @override
  Future<void> saveShiftStaffing(
    String storeId,
    Map<int, StaffingNeed> staffing,
  ) async {
    _roGuard();
    _staffing = {...staffing};
  }
  @override
  Future<void> setShiftStaffingDay(
    String storeId,
    DateTime day,
    int? need,
  ) async {
    _roGuard();
    final d = DateTime(day.year, day.month, day.day);
    if (need == null) {
      _staffDays.remove(d);
    } else {
      _staffDays[d] = need;
    }
  }

  @override
  Future<void> saveShiftDeadline(String storeId, int day) async {
    _roGuard();
    _deadline = day;
  }
  @override
  Future<int> applyShiftPlan(
    String storeId,
    DateTime month,
    Map<String, Map<int, String>> plan, {
    String? expected,
    bool draftCheck = false,
    String? draftAt,
  }) async {
    _roGuard();
    final dk = '$storeId|${month.year}-${month.month}';
    if (!draftCheck || _planDrafts[dk]?.updatedAtRaw == draftAt) _planDrafts.remove(dk);
    _changedCells.remove('$storeId|${month.year}-${month.month}');
    _published['$storeId|${month.year}-${month.month}'] = ShiftMonthStatus(publishedAt: DateTime.now(), by: _myName);
    _demoShifts['${month.year}-${month.month}'] = {
      for (final e in plan.entries) e.key: {...e.value},
    };
    // 公布＝列出的人整個月換掉：範例店之前手動改的格子也一起換掉，不然會蓋回公布的班表（Codex P2）
    final edits = _sampleShiftEdits['$storeId|${month.year}-${month.month}'];
    if (edits != null) {
      for (final id in plan.keys) {
        edits.remove(id);
      }
    }
    return plan.values.fold<int>(0, (a, m) => a + m.length);
  }

  final _planDrafts = <String, ShiftPlanDraft>{};
  // 班表公布（ops 0247）：示範版存在記憶體
  final _published = <String, ShiftMonthStatus>{};
  final _changedCells = <String, Set<(String, int)>>{};
  void _noteChangedCell(String storeId, String personId, DateTime date) {
    final key = '$storeId|${date.year}-${date.month}';
    final status = _published[key];
    if (status == null) return;
    final changes = _changedCells.putIfAbsent(key, () => <(String, int)>{});
    changes.add((personId, date.day));
    _published[key] = ShiftMonthStatus(publishedAt: status.publishedAt, by: status.by, changedAfter: changes.length);
  }

  @override
  Future<ShiftMonthStatus?> shiftMonthStatus(String storeId, DateTime month) async =>
      _published['$storeId|${month.year}-${month.month}'] ?? const ShiftMonthStatus();
  @override
  Future<void> publishShiftMonth(String storeId, DateTime month) async {
    _roGuard();
    _changedCells.remove('$storeId|${month.year}-${month.month}');
    _published['$storeId|${month.year}-${month.month}'] = ShiftMonthStatus(publishedAt: DateTime.now(), by: _myName);
  }
  int? _preferRun = 5;
  @override
  Future<String> shiftMonthVersion(String storeId, DateTime month) async => '';
  @override
  Future<ShiftPlanDraft?> shiftPlanDraft(
    String storeId,
    DateTime month,
  ) async => _planDrafts['$storeId|${month.year}-${month.month}'];
  @override
  Future<String?> saveShiftPlanDraft(
    String storeId,
    DateTime month,
    Map<String, Map<int, String>> plan,
    Map<String, Set<int>> locked, {
    bool check = false,
    String? expectedAt,
  }) async {
    _roGuard();
    final dk = '$storeId|${month.year}-${month.month}';
    if (check && _planDrafts[dk]?.updatedAtRaw != expectedAt) {
      throw const StaleWrite('你打開之後，有人另外存了這個月的排班草稿。為了不蓋掉，這次沒有存');
    }
    final at = DateTime.now().toUtc().toIso8601String();
    _planDrafts[dk] = ShiftPlanDraft(
        {
          for (final e in plan.entries) e.key: {...e.value},
        },
        {
          for (final e in locked.entries) e.key: {...e.value},
        },
        _myName,
        DateTime.now(),
        updatedAtRaw: at,
      );
    return at;
  }
  @override
  Future<void> deleteShiftPlanDraft(String storeId, DateTime month, {bool check = false, String? expectedAt}) async {
    _roGuard();
    final dk = '$storeId|${month.year}-${month.month}';
    if (check && _planDrafts[dk] != null && _planDrafts[dk]?.updatedAtRaw != expectedAt) {
      throw const StaleWrite('你打開之後，有人另外存了這個月的排班草稿，這次沒有丟掉。請關掉排班頁重新打開，看最新的草稿');
    }
    _planDrafts.remove(dk);
  }
  @override
  Future<void> saveShiftPreferRun(String storeId, int? days) async {
    _roGuard();
    _preferRun = days;
  }
  Map<int, String> _partWeekdayMarks = {
    for (var w = 1; w <= 7; w++) w: w == 5 || w == 6 ? '18:00-02:30' : '18:00-01:30',
  };
  @override
  Future<void> saveShiftPartWeekdayMarks(String storeId, Map<int, String> marks) async {
    _roGuard();
    _partWeekdayMarks = {...marks};
  }
  int? _offPerDay = shiftOffPerDayDefault;
  int? _offMonthMax = shiftOffMonthMaxDefault;
  @override
  Future<void> saveShiftOffLimits(
    String storeId,
    int? perDay,
    int? monthMax,
  ) async {
    _roGuard();
    _offPerDay = perDay;
    _offMonthMax = monthMax;
  }

  @override
  Future<String> remindShiftRequests(String storeId, DateTime month) async =>
      '（示範）${month.month} 月班表要開始排了';

  // 交接・提醒（示範：只存在記憶體）
  // 範例店一開始就有一則店長寫的交接（還沒讀）、一個每天的提醒（還沒做），標題列的交接圖示有數字（重測 12/10：
  // 示範版交接圖示從來沒出現數字，看不出有這個功能）。新店（開店設定那條）會清空
  late final _notes = <HandoverNote>[
    HandoverNote(
      id: 'seed-note',
      body: '昨晚冰箱溫度偏高，已經請廠商明天下午來看；今天先把奶油、鮮奶油移到二號冰箱。',
      authorId: 'u2',
      authorName: '示範店長',
      createdAt: DateTime.now().subtract(const Duration(hours: 14)),
    ),
  ];
  late final _reminders = <WorkReminder>[
    WorkReminder(
      id: 'seed-rem',
      title: '開店前確認冰塊、檸檬夠不夠',
      repeat: 'daily',
      startDate: DateTime(2026, 1, 1),
      createdBy: 'u2',
    ),
  ];
  final _done = <String, ReminderDone>{};
  // 交接、提醒是哪家店的（三份報告 2026-12-04：在範例酒吧寫的交接，切到範例咖啡館也看得到）
  final _noteStore = <String, String>{'seed-note': 'yc'};
  final _reminderStore = <String, String>{'seed-rem': 'yc'};
  @override
  Future<String?> handoverStamp(String storeId) async => null; // 示範版不省流量：每次都讀記憶體裡的
  @override
  Future<String?> notificationStamp(String storeId) async => null;
  @override
  Future<HandoverBoard> handoverBoard(
    String storeId, {
    bool withSchedule = false,
  }) async {
    final sm = withSchedule ? await shiftMonth(storeId, bizToday()) : null;
    final seen = !_barred('handover', storeId);
    return HandoverBoard(
      [for (final n in _notes.reversed) if (seen && (_noteStore[n.id] ?? storeId) == storeId) n],
      [for (final r in _reminders) if (seen && (_reminderStore[r.id] ?? storeId) == storeId) r],
      {..._done},
      sm?.people ?? const [],
      {
        for (final p in sm?.people ?? const <ShiftPerson>[])
          p.id: sm!.mark(p.id, bizToday().day),
      },
      sm?.options,
    );
  }

  HandoverNote _copyNote(
    HandoverNote n, {
    String? body,
    List<HandoverItem>? items,
    DateTime? resolvedAt,
    bool setResolved = false,
    bool edited = false,
    bool? important,
    HandoverFor? target,
    Map<String, String>? readers,
    List<HandoverRevision>? revisions,
  }) => HandoverNote(
    id: n.id,
    body: body ?? n.body,
    photoPath: n.photoPath,
    authorId: n.authorId,
    authorName: n.authorName,
    createdAt: n.createdAt,
    resolvedAt: setResolved ? resolvedAt : n.resolvedAt,
    resolvedName: setResolved
        ? (resolvedAt == null ? null : _myName)
        : n.resolvedName,
    readers: readers ?? n.readers,
    editedAt: edited ? DateTime.now() : n.editedAt,
    editedName: edited ? _myName : n.editedName,
    items: items ?? n.items,
    important: important ?? n.important,
    target: target ?? n.target,
    revisions: revisions ?? n.revisions,
  );
  @override
  Future<void> addHandover(
    String storeId,
    String body,
    List<String> items,
    Uint8List? jpeg, {
    bool important = false,
    HandoverFor target = HandoverFor.none,
  }) async {
    _roGuard();
    _checkHandoverFor(target);
    final id = 'n${_seq++}';
    _noteStore[id] = storeId;
    _notes.add(
    HandoverNote(
      id: id,
      body: body,
      authorId: 'demo-user',
      authorName: _myName,
      createdAt: DateTime.now(),
      important: important,
      target: target,
      items: [
        for (var i = 0; i < items.length; i++)
          HandoverItem(id: 'i${_seq++}', position: i + 1, body: items[i]),
      ],
    ),
  );
  }

  /// 示範版照資料庫（ops 0199）的規則擋：班別要有日子、日子在 7 天前到兩個月內
  void _checkHandoverFor(HandoverFor t) {
    if (t.mark != null && t.date == null) throw Exception('message: 選了班別也要選日子,');
    final d = t.date;
    if (d != null) {
      final today = bizToday();
      if (d.isBefore(today.subtract(const Duration(days: 7))) || d.isAfter(today.add(const Duration(days: 62)))) {
        throw Exception('message: 日子要在 7 天前到兩個月內,');
      }
    }
  }
  final _lineOn = <String, bool>{};
  var _lineLinks = 0;
  @override
  Future<int> lineOwnerLinks() async => _lineLinks;
  @override
  Future<void> linkLineOwner(String code) async {
    _roGuard();
    if (code.trim().length != 6)
      throw Exception('message: 代碼不對或已過期，請在 LINE 私訊機器人重新打「綁定」,');
    _lineLinks = 1;
  }

  @override
  Future<void> unlinkLineOwner() async {
    _roGuard();
    _lineLinks = 0;
    _lineLinksVia.clear();
  }

  // 0161：示範版——透過店家自己的官方帳號綁的私訊（代碼 6 位數就算綁上；這家店要先接上官方帳號）
  final _lineLinksVia = <String>{};
  @override
  Future<bool> lineOwnerLinkedVia(String storeId) async => _lineLinksVia.contains(storeId);
  @override
  Future<void> unlinkLineOwnerVia(String storeId) async {
    _roGuard();
    _lineLinksVia.remove(storeId);
  }
  @override
  Future<bool> linkLineOwnerVia(String storeId, String code) async {
    _roGuard();
    if (code.trim().length != 6 || _storeLine[storeId]?.connected != true) {
      throw Exception('message: 代碼不對或已過期，請在 LINE 私訊機器人重新打「綁定」,');
    }
    _lineLinksVia.add(storeId);
    return true;
  }
  // 0156：示範版——小城外假裝已經綁好群組，其他店還沒綁
  @override
  Future<bool> lineGroupBound(String storeId) async => storeId == 'xc';
  @override
  Future<bool?> lineGroupOn(String storeId) => lineGroupBound(storeId);
  // ops 0194：示範版的用量是假的（公版那一份才有每月額度）
  @override
  Future<AiMonthUsage?> aiMonthUsage(String storeId) async {
    if (!AppConfig.selfSignup) return null;
    final n = DateTime.now();
    return AiMonthUsage(limit: aiMonthLimitDefault, used: 37, resetsOn: DateTime(n.year, n.month + 1, 1));
  }
  @override
  Future<bool?> handoverLineOn(String storeId) async =>
      await lineGroupBound(storeId) &&
      await lineNotifyEnabled(storeId) &&
      (await lineNotifyEvents(storeId)).contains('handover_important');
  @override
  Future<LineBindCode> createLineGroupBindCode(String storeId) async {
    _roGuard();
    return LineBindCode((DateTime.now().millisecondsSinceEpoch % 100000000).toString().padLeft(8, '0'),
        DateTime.now().add(const Duration(minutes: 10)));
  }
  @override
  Future<bool> lineNotifyEnabled(String storeId) async =>
      _lineOn[storeId] ?? true;
  @override
  Future<void> saveLineNotifyEnabled(String storeId, bool on) async {
    _roGuard();
    _lineOn[storeId] = on;
  }
  // ops 0383：新的店預設關；版本不對照正式版擋
  final _lineMoney = <String, LineGroupMoney>{};
  var _lineMoneySeq = 0;
  @override
  Future<LineGroupMoney> lineGroupMoney(String storeId) async => _lineMoney[storeId] ?? (on: false, version: null);
  @override
  Future<LineGroupMoney> saveLineGroupMoney(String storeId, bool on, {required String? version}) async {
    _roGuard();
    if (version != _lineMoney[storeId]?.version) throw const StaleWrite('剛剛有人改過設定，這次沒有存');
    return _lineMoney[storeId] = (on: on, version: '${++_lineMoneySeq}');
  }
  // 0162：示範版——小城外假裝另外勾了新網路訂位、訂位取消
  final _lineEvents = <String, Set<String>>{
    'xc': {'handover_important', 'reservation_new', 'reservation_cancel'},
  };
  @override
  Future<Set<String>> lineNotifyEvents(String storeId) async =>
      {...(_lineEvents[storeId] ?? lineNotifyDefault)};
  @override
  Future<void> saveLineNotifyEvents(String storeId, Set<String> events) async {
    _roGuard();
    _lineEvents[storeId] = {...events};
  }
  @override
  Future<void> updateHandover(
    String noteId,
    String body,
    List<String> items, {
    bool? important,
    HandoverFor? target,
  }) async {
    _roGuard();
    if (target != null) _checkHandoverFor(target);
    final i = _notes.indexWhere((n) => n.id == noteId);
    final n = _notes[i];
    final left = [...n.items];
    final next = <HandoverItem>[];
    for (var k = 0; k < items.length; k++) {
      final j = left.indexWhere((x) => x.body == items[k]);
      final old = j < 0 ? null : left.removeAt(j);
      next.add(
        HandoverItem(
          id: old?.id ?? 'i${_seq++}',
          position: k + 1,
          body: items[k],
          doneAt: old?.doneAt,
          doneName: old?.doneName,
        ),
      );
    }
    // 只改清單也算改寫（Codex P2）；排順序不算
    final oldItems = [for (final x in n.items) x.body];
    final rewritten = body != n.body || !listEquals([...oldItems]..sort(), [...items]..sort());
    _notes[i] = _copyNote(
      n,
      body: body,
      items: next,
      edited: rewritten,
      important: important,
      target: target,
      // 同 ops 0265：內容改了留一筆紀錄、已讀清掉（改的人以外）
      revisions: rewritten ? [...n.revisions, HandoverRevision(n.body, _myName, DateTime.now(), oldItems: oldItems)] : null,
      readers: rewritten ? {for (final e in n.readers.entries) if (e.key == currentUserId) e.key: e.value} : null,
    );
  }

  @override
  Future<void> setHandoverItemDone(String itemId, bool done) async {
    _roGuard();
    final i = _notes.indexWhere((n) => n.items.any((x) => x.id == itemId));
    final n = _notes[i];
    if (n.resolved) throw Exception('message: 這則交接已處理，要改清單請先按「改回未處理」,');
    _notes[i] = _copyNote(
      n,
      items: [
        for (final x in n.items)
          x.id == itemId
              ? HandoverItem(
                  id: x.id,
                  position: x.position,
                  body: x.body,
                  doneAt: done ? DateTime.now() : null,
                  doneName: done ? _myName : null,
                )
              : x,
      ],
    );
  }

  @override
  Future<void> setHandoverResolved(String noteId, bool resolved) async {
    _roGuard();
    final i = _notes.indexWhere((n) => n.id == noteId);
    final n = _notes[i];
    if (resolved && n.itemsLeft > 0)
      throw Exception('message: 清單還有 ${n.itemsLeft} 項沒打勾，全部完成才能按已處理,');
    _notes[i] = _copyNote(
      n,
      resolvedAt: resolved ? DateTime.now() : null,
      setResolved: true,
    );
  }

  @override
  Future<void> markHandoverRead(String storeId, List<String> noteIds) async {
    final me = currentUserId;
    if (me == null) return;
    for (final id in noteIds) {
      final i = _notes.indexWhere((n) => n.id == id);
      if (i < 0 || _notes[i].readers.containsKey(me)) continue;
      _notes[i] = _copyNote(_notes[i], readers: {..._notes[i].readers, me: _myName});
    }
  }
  @override
  Future<void> deleteHandover(String noteId) async {
    _roGuard();
    return _notes.removeWhere((n) => n.id == noteId);
  }
  // 每家店各自的已讀（三份報告 2026-12-04：在範例咖啡館看過，範例酒吧的未讀也跟著清掉）
  final _notifSeen = <String, DateTime>{};
  final _notifRead = <int, DateTime>{};

  /// 示範通知的 id：跨店唯一、同一件事每次都一樣（交接、提醒照它們自己的 id），
  /// 點開一則的已讀才不會跑到別家店、別則上（Codex P2，#413 補審）
  List<AppNotification> _stableIds(String storeId, List<AppNotification> list) => [
        for (final (i, n) in list.indexed)
          AppNotification(
            id: Object.hash(storeId, n.kind, n.kind == 'handover' || n.kind == 'reminder' ? (n.refId ?? '$i') : n.id) & 0x3fffffff,
            kind: n.kind,
            title: n.title,
            body: n.body,
            refMonth: n.refMonth,
            refId: n.refId,
            actorId: n.actorId,
            actorName: n.actorName,
            createdAt: n.createdAt,
          ),
      ];

  @override
  Future<NotificationFeed> notifications(String storeId) async {
    // 示範訂位頁（demo/book/）客人訂的位也進小鈴鐺，跟正式版一樣（正式版由資料庫觸發器產生「新訂位」）
    await _pullWebBookings(storeId);
    final web = [...?_webEvents[storeId]];
    if (_fresh) {
      return NotificationFeed(_stableIds(storeId, web..sort((a, b) => b.createdAt.compareTo(a.createdAt))), _notifSeen[storeId],
          readAt: {..._notifRead});
    }
    final now = DateTime.now();
    // 交接、提醒照這家店交接頁上真的有的列（第四份報告 Q29：原本固定三則假資料，數字跟交接頁對不起來、
    // 切到別家店也還是同樣幾則）；班表那則照舊
    final board = await handoverBoard(storeId);
    final talk = _can('handover', storeId); // 關掉那一塊的人，小鈴鐺也沒有（同資料庫 zz_notif_area）
    var id = 1000;
    final list = [
      AppNotification(
        id: 3,
        kind: 'schedule',
        title: '班表更新',
        body: '${now.month} 月班表有 3 處修改',
        refMonth: DateTime(now.year, now.month),
        actorName: '示範店長',
        createdAt: now.subtract(const Duration(minutes: 20)),
      ),
      // 自己寫的不通知自己（跟正式版資料庫一樣；實測 12/9：老闆自己發的交接也收到「新交接」）
      for (final n in talk ? board.notes : const <HandoverNote>[])
        if (n.authorId != _myUid)
          AppNotification(
              id: id++, kind: 'handover', title: '新交接', body: n.body, refId: n.id, actorName: n.authorName, createdAt: n.createdAt),
      for (final r in talk ? board.reminders : const <WorkReminder>[])
        if (r.createdBy != _myUid)
        AppNotification(
            id: id++, kind: 'reminder', title: '新提醒', body: r.title, refId: r.id,
            // 範例提醒是店長建的；原本寫成自己、時間是 1/1 00:00（操作驗收 2026-12-22）
            actorName: r.id == 'seed-rem' ? '示範店長' : _myName,
            createdAt: r.id == 'seed-rem' ? DateTime.now().subtract(const Duration(days: 3)) : r.startDate),
      if (_can('reservations', storeId)) ...[...web, ..._sampleReservationEvents(storeId)],
      // 需求單回覆了（公版；正式版由資料庫寫，只有老闆、店長看得到）
      if (AppConfig.selfSignup && !_staffAt(storeId))
        for (final w in _wishesOf(storeId))
          if (w.reply != null && w.status == PlatformWishStatus.planned)
            AppNotification(
                id: id++, kind: 'platform_wish', title: '需求單：排進待辦了', body: '${w.title}・${w.reply}', refId: w.id, actorName: '平台', createdAt: w.repliedAt!),
    ];
    return NotificationFeed(_stableIds(storeId, list..sort((a, b) => b.createdAt.compareTo(a.createdAt))), _notifSeen[storeId],
        readAt: {..._notifRead});
  }

  @override
  Future<void> markNotificationRead(int id) async => _notifRead[id] = DateTime.now();

  @override
  Future<void> markNotificationsSeen(String storeId) async =>
      _notifSeen[storeId] = DateTime.now();
  @override
  Future<void> saveReminder(
    String storeId,
    WorkReminder r, {
    bool isNew = false,
  }) async {
    _roGuard();
    final x = WorkReminder(
      id: isNew ? 'r${_seq++}' : r.id,
      title: r.title,
      detail: r.detail,
      repeat: r.repeat,
      dueDate: r.dueDate,
      weekday: r.weekday,
      weekdays: r.weekdays,
      monthDay: r.monthDay,
      startDate: isNew ? bizToday() : r.startDate,
      assignPersonId: r.assignPersonId,
      assignOnShift: r.assignOnShift,
      active: r.active,
      // 建立者照原本那一筆（GPT63B-07：改的時候畫面送的 createdBy 是空的，改一次之後就不能再改、刪）
      createdBy: isNew ? currentUserId : (_reminders.where((e) => e.id == r.id).firstOrNull?.createdBy ?? r.createdBy),
    );
    _reminders.removeWhere((e) => e.id == x.id);
    _reminders.add(x);
    _reminderStore[x.id] ??= storeId;
  }

  @override
  Future<void> deleteReminder(String reminderId) async {
    _roGuard();
    return _reminders.removeWhere((e) => e.id == reminderId);
  }
  @override
  Future<void> setReminderDone(
    String storeId,
    String reminderId,
    DateTime occurrence,
    bool done,
  ) async {
    _roGuard();
    final k = ReminderDone.keyOf(reminderId, occurrence);
    if (done) {
      final r = _reminders.where((e) => e.id == reminderId).firstOrNull;
      _done[k] = ReminderDone(
        reminderId,
        occurrence,
        'demo-user',
        _myName,
        DateTime.now(),
        doneTitle: r?.title,
        doneDetail: r?.detail,
      );
    } else {
      _done.remove(k);
    }
  }

  @override
  Future<void> refreshReminderDone(String reminderId, DateTime occurrence, {required bool keep}) async {
    _roGuard();
    final k = ReminderDone.keyOf(reminderId, occurrence);
    final d = _done[k];
    final r = _reminders.where((e) => e.id == reminderId).firstOrNull;
    if (d == null || r == null || !d.changedFrom(r)) return;
    _done[k] = ReminderDone(
      reminderId,
      occurrence,
      keep ? d.doneBy : 'demo-user',
      keep ? d.doneName : _myName,
      keep ? d.doneAt : DateTime.now(),
      doneTitle: r.title,
      doneDetail: r.detail,
      keptName: keep ? _myName : null,
    );
  }

  @override
  Future<bool> signUp(String email, String password,
      {String? captchaToken, String? inviteCode, List<String> terms = const []}) async {
    // 畫面預覽（必修 #3）：網址加 ?verify=1＝跟正式版一樣要先到信箱確認，看得到「再寄一次」那一頁；
    // 用這個 Email 直接登入會說還沒確認
    if (Uri.base.queryParameters.containsKey('verify')) {
      await Future.delayed(const Duration(milliseconds: 300));
      _unconfirmed.add(email.trim().toLowerCase());
      return false;
    }
    _signedUpHere = true;
    _signupInvite = normalizeInviteCode(inviteCode);
    _signupTerms = {...terms};
    _startFresh();
    await signIn(email, password);
    return true;
  }

  final _unconfirmed = <String>{};
  String? _signupInvite;
  Set<String> _signupTerms = const {};
  @override
  Set<String> get signupTerms => _signupTerms;

  @override
  Future<void> resendSignupEmail(String email, {String? captchaToken}) async {
    await Future.delayed(const Duration(milliseconds: 400)); // 示範版不會真的寄信
  }

  /// 示範版：自己在這裡按「我要開店」建立的帳號＝自己開店（直接到取店名）；?as=new 這種沒說的＝先問要開店還是加入
  @override
  ({String? inviteCode, bool? own}) get signupIntent =>
      (inviteCode: _signupInvite, own: _signedUpHere ? _signupInvite == null : null);

  @override
  Future<void> clearSignupInviteCode() async => _signupInvite = null;

  final _demoMembers = [
    MemberInfo(
      userId: 'demo-user',
      displayName: '示範老闆',
      role: Role.owner,
      active: true,
      email: 'owner@demo',
    ),
    MemberInfo(
      userId: 'u2',
      displayName: '示範店長',
      role: Role.manager,
      active: true,
      email: 'manager@demo',
    ),
    MemberInfo(
      userId: 'u3',
      displayName: '示範員工',
      role: Role.staff,
      active: true,
      email: 'staff@demo',
    ),
    // 自訂成員（ops 0275）：身分是兼職，老闆幫他打開營收、進貨、薪資、帳務，關掉交接、訂位、庫存
    MemberInfo(
      userId: 'u-acct',
      displayName: '林會計',
      role: Role.parttime,
      active: true,
      email: 'acct@demo',
      label: '會計',
      perms: {'handover': false, 'reservations': false, 'stock': false, 'revenue': true, 'purchases': true, 'payroll': true, 'accounts': true},
    ),
  ];
  final _demoInvites = <MemberInvite>[];
  @override
  Future<int> claimInvite(String code) async => -1;
  // 示範自助註冊：帳號含 new＝還沒有任何店；建好之後這次登入就有一家店
  bool get _isNew => _signedUpHere || _email.contains('new');
  Membership? _newStore;
  // 畫面預覽：網址再加 &store=店名＝這個新帳號已經開好一家店（自助註冊的店，有預設的進貨類別）
  Membership? _demoNewStore() {
    final name = Uri.base.queryParameters['store']?.trim() ?? '';
    if (_newStore == null && name.isNotEmpty) {
      _newStore = Membership(storeId: 'demo-new', storeName: name, role: Role.owner, displayName: '示範老闆');
      // ops 0185：&kind=cafe 之類的選店型（沒給＝酒吧）
      final kind = Uri.base.queryParameters['kind'];
      _storeKinds['demo-new'] = kind;
      if (AppConfig.selfSignup) {
        _revLines['demo-new'] = _templateLines(kind);
        StoreFeatures.remember('demo-new', name,
            StoreFeatures(storeKind: kind, schedule: isPosKind(kind), shiftCodes: isPosKind(kind), noGuests: isPosKind(kind)));
      }
      _seedCats('demo-new');
      final c = _storeCats['demo-new']!;
      c.add(CostCategory.full('demo-c${++_catSeq}', '咖啡豆', name, costGroup: 'food', inMiscRate: false, storeId: 'demo-new'));
      c.add(CostCategory.full('demo-c${++_catSeq}', '外帶杯', name,
          costGroup: 'other', inMiscRate: true, selectable: false, storeId: 'demo-new'));
      if (AppConfig.selfSignup && _posMode('demo-new')) {
        rememberBizCutoff('demo-new', kind == 'other' ? '03:00' : null);
        // 這時候還沒切到這家店：照它自己的換日時間算今天，凌晨 3～6 點打開才不會變成「今天還沒有點單」
        final was = bizCutoffMinutes;
        setBizCutoff(bizCutoffOf('demo-new'));
        _posOrdersOf('demo-new'); // 範例單先放好，總覽的營收才對得起來
        if (Uri.base.queryParameters['tables'] == '1' && kind == 'other') demoSeedTables('demo-new'); // 看桌況、一起收
        setBizCutoff(was);
      }
    }
    return _newStore;
  }
  @override
  /// 示範版只模擬一家自己開的店（各種資料都照「demo-new」這家算），分店不真的建：畫面看得到、按下去說明正式版會怎樣
  @override
  Future<String> addBranchStore(String fromStoreId, String storeName, {String? kind, List<String> copy = const []}) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (const [_ycName, _xcName].contains(storeName.trim()) || storeName.trim() == _newStore?.storeName) {
      throw Exception('message: BRANCH_TAKEN：這個店名已經有人用了，請換一個（例如加上地區或分店名）');
    }
    throw Exception('message: BRANCH_DEMO：示範版只能開一家店，分店不會真的建立。正式試用時按「建立分店」就會多一家，店名旁邊可以切換。');
  }

  /// 改店名（ops 0202）：示範版只改自己開的那家店（記憶體），範例店不能改；30 天 3 次照算
  int _renames = 0;
  @override
  Future<void> setStoreDayCutoff(String storeId, int minutes) async {
    _roGuard();
    final m = [...await myMemberships()].where((x) => x.storeId == storeId).firstOrNull;
    if (m == null || m.role != Role.owner) throw Exception('只有老闆能改營業日幾點換日');
    if (minutes < 0 || minutes > 360 || minutes % 30 != 0) throw Exception('DAY_CUTOFF：換日時間只能是 00:00～06:00 的整點或半點');
    rememberBizCutoff(storeId, '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}');
  }

  @override
  Future<String> renameStore(String storeId, String name) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final n = name.trim();
    final cur = _newStore;
    if (cur == null || storeId != cur.storeId) {
      throw Exception('message: RENAME_DEMO：範例店的店名不能改。自己開一家試用店，就可以試改店名。');
    }
    if (n.isEmpty || n.runes.length > 40) throw Exception('message: RENAME_NAME：店名請填 1 到 40 個字');
    if (n == cur.storeName) return n;
    if (const [_ycName, _xcName].contains(n)) {
      throw Exception('message: RENAME_TAKEN：這個店名已經有人用了，請換一個（例如加上地區或分店名）');
    }
    if (_renames >= 3) throw Exception('message: RENAME_LIMIT：店名 30 天內最多改 3 次，請晚一點再改');
    _renames++;
    StoreFeatures.remember(cur.storeId, n, StoreFeatures.ofStore(cur.storeId));
    _newStore = Membership(storeId: cur.storeId, storeName: n, role: cur.role, displayName: cur.displayName);
    return n;
  }

  @override
  Future<String> signupCreateStore(String storeName, String displayName, {String? kind}) async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (const [_ycName, _xcName].contains(storeName.trim())) {
      throw Exception('message: SIGNUP_TAKEN：這個店名已經有人用了，請換一個（例如加上地區或分店名）');
    }
    // 這個瀏覽器之前試過的那家新店留下的記號（開店設定打開過、卡片收起來、看過的訂位…）清掉：
    // 重新整理後再建一次要跟第一次一樣（試用報告 2026-12-02：第二次建店沒有自動進開店設定）
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys().where((k) => k.contains('demo-new')).toList()) {
        await prefs.remove(k);
      }
    } catch (_) {}
    // 示範新店會重用同一個 id，不能帶回上一家店的圖片或底色。
    _homeIcons.remove(_demoNewStoreId);
    _demoProfiles.remove(_demoNewStoreId);
    demoBookingAssets.removeWhere((path, _) => _assetStores[path] == _demoNewStoreId);
    _assetStores.removeWhere((_, id) => id == _demoNewStoreId);
    _newStore = Membership(storeId: 'demo-new', storeName: storeName.trim(), role: Role.owner, displayName: displayName.trim());
    _newStoreAt = DateTime.now();
    // ops 0185：記下店型；進貨類別、收款方式、營收分類照店型帶入
    _storeKinds['demo-new'] = kind;
    // 點單（ops 0278 簡化）：示範開的早餐店從空菜單開始，點單分頁帶著走 3 步
    _posEmptyStart.add('demo-new');
    _posMenus.remove('demo-new');
    _posOrdersBy.remove('demo-new');
    // ops 0273：早餐店、小吃店開店時凌晨 3 點換日（跟資料庫 new_store_setup 一樣）；飲料店晚打烊，照一般的 6 點
    rememberBizCutoff('demo-new', kind == 'other' ? '03:00' : null);
    _storeCats.remove('demo-new');
    _seedCats('demo-new');
    _revLines['demo-new'] = AppConfig.selfSignup ? _templateLines(kind) : [];
    // 損益的會計科目也照店型帶入（同資料庫 0185：用 0169 的範本，不用再到損益設定選一次）
    _plAccounts.remove('demo-new');
    final plt = kind == null ? null : demoPlTemplates.where((x) => x.kind == kind).firstOrNull;
    if (plt != null) {
      _plAccounts['demo-new'] = [
        for (final (i, a) in plt.accounts.indexed)
          PlAccount(id: 'pla${_seq++}', name: a.name, category: a.category, autoKind: a.autoKind, sortOrder: i + 1),
      ];
    }
    if (_fresh) {
      _demoMembers
        ..clear()
        ..add(MemberInfo(userId: 'demo-user', displayName: displayName.trim(), role: Role.owner, active: true, email: _email));
    }
    if (kind != null) {
      // 示範：新店照範本帶入（同資料庫 0152：人力、班別與上班時間、設定，打開班表分頁）
      _staffing = {};
      _markOpts.clear();
      await applyShiftTemplate('demo-new', kind);
    }
    return 'demo-new';
  }

  // 改店型（ops 0372）：示範版自己開的那家店，記過進貨、營收的那兩樣照舊
  final _retiredBooking = <String>{};
  bool _kindUsed(String storeId, String what) => switch (what) {
        'categories' => _purchases.any((p) => _purchaseSeen(p, storeId)),
        'lines' => _revenue[storeId]?.isNotEmpty ?? false,
        _ => false,
      };
  @override
  Future<StoreKindPlan> storeKindPlan(String storeId, String kind) async {
    final from = _storeKinds[storeId], pos = _posMode(storeId);
    return StoreKindPlan.fromRpc({
      'to': kind,
      'from': from,
      'mode': isPosKind(kind) && !isPosKind(from) && !pos ? 'pos' : (!isPosKind(kind) && pos ? 'booking' : null),
      'swap': [for (final w in ['categories', 'lines', 'accounts', 'shifts']) if (!_kindUsed(storeId, w)) w],
      'keep': [for (final w in ['categories', 'lines']) if (_kindUsed(storeId, w)) {'what': w, 'why': 'used'}],
      'cutoff': kind == 'other' ? '03:00' : (from == 'other' ? '06:00' : null),
    });
  }

  @override
  Future<void> changeStoreKind(String storeId, StoreKindPlan seen) async {
    _roGuard();
    final kind = seen.to;
    _storeKinds[storeId] = kind;
    if (seen.mode == 'pos') _retiredBooking.add(storeId);
    if (seen.mode == 'booking') _retiredBooking.remove(storeId);
    if (seen.swap.contains('categories')) {
      _storeCats.remove(storeId);
      _seedCats(storeId);
    }
    if (seen.swap.contains('lines')) _revLines[storeId] = _templateLines(kind);
    if (seen.cutoff != null) rememberBizCutoff(storeId, kind == 'other' ? '03:00' : null);
    _staffing = {};
    _markOpts.clear();
    await applyShiftTemplate(storeId, kind);
  }

  // 老闆與移交（ops 0372）：示範版沒有另一個人可以按接受，送出去就停在「等他回覆」
  OwnerOffer? _ownerOffer;
  Future<OwnerState> _ownerNow() async => OwnerState(
      holderId: currentUserId, meHolder: true, owners: 1, stores: (await myMemberships()).length, linked: const ['cloud'], offer: _ownerOffer);
  bool get _demoOwner => !_isStaff && !_isManager;
  @override
  Future<OwnerState?> ownerState(String storeId) async => _demoOwner ? await _ownerNow() : null;
  @override
  Future<OwnerState> offerOwner(String storeId, String userId, {required bool transfer}) async {
    _roGuard();
    final m = _demoMembers.where((m) => m.userId == userId && m.active && m.role == Role.manager).firstOrNull;
    if (m == null) throw Exception('message: OWNER_MANAGER：要先是這家店的店長，才能加成老闆或接手');
    _ownerOffer = OwnerOffer(
        id: 'offer', transfer: transfer, toUserId: userId, toName: m.displayName, fromName: '示範老闆', expiresAt: DateTime.now().add(const Duration(days: 7)));
    return _ownerNow();
  }

  @override
  Future<OwnerState> cancelOwnerOffer(String storeId, String offerId) async {
    _ownerOffer = null;
    return _ownerNow();
  }

  @override
  Future<List<OwnerInvite>> myOwnerInvites() async => const [];
  @override
  Future<void> answerOwnerInvite(String id, bool accept) async {}
  @override
  Future<void> stepDownOwner(String storeId) async => throw Exception('message: OWNER_LAST：這家店只有你一位老闆，要先移交或加一位老闆');
  @override
  Future<OwnerState> removeOwner(String storeId, String userId) => _ownerNow();

  @override
  Future<void> applyShiftTemplate(String storeId, String kind) async {
    _roGuard();
    final t = shiftTemplates.where((x) => x.kind == kind).firstOrNull;
    if (t == null) throw Exception('message: SHIFT_TEMPLATE_KIND：不認得這種店的類型');
    if (_staffing.isNotEmpty || _markOpts.isNotEmpty) {
      throw Exception('message: SHIFT_TEMPLATE_USED：這家店已經有班表或排班設定了，範本只能套在全新的店（請直接在排班條件裡改）');
    }
    _staffing = {
      for (var w = 1; w <= 7; w++)
        w: t.marks.isEmpty ? StaffingNeed(t.staffing[w - 1].$1, t.staffing[w - 1].$2) : StaffingNeed.byMarks(t.marks[w - 1], t.staffing[w - 1].$2),
    };
    var n = 0;
    for (final c in t.codes) {
      n++;
      final s = ShiftSpan.parse(c.$2)!; // 兩頭班的空班跟著帶（ops 0367）
      _markOpts.add(ShiftMarkOption(
          id: 'tpl$n', kind: 'code', mark: c.$1, timeRange: s.range, breakMinutes: s.rest, breakStart: s.restStart, sortOrder: n, label: t.labels[c.$1]));
    }
    for (final r in t.ranges) {
      n++;
      _markOpts.add(ShiftMarkOption(id: 'tpl$n', kind: 'range', mark: r, sortOrder: n));
    }
    _preferRun = 5; // 每種範本都是 5（ops 0272 起早餐店、小吃店也有班別）
    final name = _newStore?.storeId == storeId ? _newStore!.storeName : null;
    if (name != null) {
      StoreFeatures.remember(
          storeId,
          name,
          // 不記來客數：點單的店看張數（ops 0343 new_store_setup）
          StoreFeatures(
              schedule: true,
              shiftCodes: t.codes.isNotEmpty,
              storeKind: _storeKinds[storeId],
              noGuests: isPosKind(_storeKinds[storeId])));
    }
  }
  @override
  Future<String> createStaffInvite(List<String> storeIds, Role role, String name,
      {String mode = 'new', String? personId, bool? managerPayroll, Perms? perms}) async {
    _roGuard();
    if (mode == 'person' && (personId == null || storeIds.length != 1)) {
      throw Exception('message: 對到班表上已經有的人，一次只能邀一家店,');
    }
    final stored = _invitePerms(storeIds.first, role, managerPayroll, perms);
    // 班表上同一個人只留一組碼（同資料庫 0377 create_staff_invite）：之前那組馬上不能用；別人發的店長不能換掉
    final old = [for (final i in _demoInvites) if (mode == 'person' && i.shiftMode == 'person' && i.shiftPersonId == personId) i];
    if ((_isStaff || _isManager) && old.any((i) => !i.expired && i.invitedBy != currentUserId)) {
      throw Exception('message: 「$name」已經有邀請碼了，要重發請找老闆,');
    }
    final code = await createInvite(storeIds, role, name);
    _demoInvites.removeWhere(old.contains);
    // 示範版沒有人真的用碼加入：只記在等待加入的那一張上，畫面看得到會怎麼對應
    final i = _demoInvites.first;
    _demoInvites[0] = MemberInvite(
        id: i.id,
        displayName: i.displayName,
        role: i.role,
        createdAt: i.createdAt,
        expiresAt: i.expiresAt,
        invitedBy: currentUserId,
        shiftMode: mode,
        shiftPersonId: personId,
        perms: stored);
    return code;
  }

  /// 邀請上記的開關（同資料庫 0363 app.invite_payroll_set、0377 app.invite_perms_set）：
  /// 這家店這個身分的預設，加上老闆替這個人另外調的
  Perms _invitePerms(String storeId, Role role, bool? payroll, Perms? perms) {
    final owner = !_isStaff && !_isManager;
    if (payroll != null) {
      if (role != Role.manager) throw Exception('message: 「看得到大家的薪水」只有邀請店長時才能選,');
      if (!owner) throw Exception('message: 店長看不看得到薪資，只有老闆能決定,');
    }
    if (perms != null) {
      if (!owner) throw Exception('message: 只有老闆可以調整權限,');
      _permsCheck(role, perms);
    }
    return permDiff({..._roleBase(storeId, role), if (payroll != null) 'payroll': payroll, ...?perms}, _roleBuiltin(storeId, role));
  }

  // 0377：老闆設的身分預設，只記跟原本不一樣的（同資料庫 app.role_perms）；有列＝設過
  final Map<(String, Role), Perms> _rolePerms = {};
  Perms _roleBuiltin(String storeId, Role role) => permsState(role, const {},
      staffMoney: _staffMoneyOk(storeId), managerPayroll: _managerPayrollOf(storeId));
  Perms _roleTemplate(String storeId, Role role) => _rolePerms[(storeId, role)] ?? const {};
  Perms _roleBase(String storeId, Role role) => {..._roleBuiltin(storeId, role), ..._roleTemplate(storeId, role)};

  /// 跟著身分的預設走的人：自訂身分（兼職＋稱呼）、打卡平板不算
  bool _followsRole(MemberInfo m) => !m.kiosk && !(m.role == Role.parttime && m.label != null);
  bool _inviteFollows(MemberInvite i) => !i.kiosk && !(i.role == Role.parttime && i.label != null);

  void _permsCheck(Role role, Perms perms) {
    if (perms.entries.any((e) => e.value == null && !permHasRecent(role, e.key, saas: true))) {
      throw Exception('message: 「只看昨天和今天」只有正職的營收、進貨才能選,');
    }
  }

  @override
  Future<List<RoleDefault>?> roleDefaults(String storeId) async {
    if (_isStaff && !_can('staff', storeId)) throw Exception('message: 只有這家店的老闆或店長可以看身分的預設權限,');
    return [
      for (final r in defaultRoles)
        RoleDefault(
            role: r,
            base: _roleBase(storeId, r),
            builtin: _roleBuiltin(storeId, r),
            isSet: _rolePerms.containsKey((storeId, r)),
            people: _demoMembers.where((m) => m.role == r && m.active && _followsRole(m)).length,
            invites: _demoInvites.where((i) => i.role == r && _inviteFollows(i)).length),
    ];
  }

  @override
  Future<SavedRoleDefault> setRoleDefault(String storeId, Role role, Perms perms, {required bool everyone, Perms? expect}) async {
    _roGuard();
    if (_isStaff || _isManager) throw Exception('message: 只有老闆可以改身分的預設權限,');
    if (!defaultRoles.contains(role)) throw Exception('message: 只有店長、正職、兼職可以設預設權限,');
    _permsCheck(role, perms);
    final oldBase = _roleBase(storeId, role), oldBuiltin = _roleBuiltin(storeId, role);
    if (expect != null && !mapEquals(expect, oldBase)) throw const StaleWrite('這個身分的預設剛剛在別的地方改過了，請重新整理再改');
    final newBase = {...oldBase, ...perms};
    if (newBase['accounts'] == true && newBase['revenue'] != true) throw Exception('message: 打開「帳務」要一起打開「營收」，看損益要用到,');
    // 原本就有的全店開關寫在原本的地方，兩邊是同一份
    if (role == Role.manager && newBase['payroll'] != oldBuiltin['payroll']) {
      _attSettings[storeId] = (await attendanceSettings(storeId)).copyWith(managerPayroll: newBase['payroll'] == true);
    } else if (role == Role.staff && AppConfig.selfSignup) {
      _staffMoney[storeId] = newBase['revenue'] == true && newBase['purchases'] == true;
    }
    final newBuiltin = _roleBuiltin(storeId, role);
    _rolePerms[(storeId, role)] = permDiff(newBase, newBuiltin);
    final kept = <String>[]; // 營收、帳務沒有跟著變的人
    Perms rebase(Perms p, bool follow, String name) {
      if (permPairKept({...oldBuiltin, ...p}, follow: everyone && follow, oldBase: oldBase, newBase: newBase)) kept.add(name);
      return permsRebase(p,
          follow: everyone && follow, oldBase: oldBase, newBase: newBase, oldBuiltin: oldBuiltin, newBuiltin: newBuiltin);
    }

    final names = {for (final p in (await shiftMonth(storeId, bizMonth())).people) if (p.userId != null) p.userId!: p.label};
    for (final (i, m) in _demoMembers.indexed) {
      if (m.role == role) {
        _demoMembers[i] = m.withPerms(rebase(m.perms, _followsRole(m), names[m.userId] ?? m.displayName), m.label);
      }
    }
    for (final (i, v) in _demoInvites.indexed) {
      if (v.role == role) _demoInvites[i] = v.withPerms(rebase(v.perms, _inviteFollows(v), v.displayName));
    }
    return (base: newBase, kept: kept);
  }

  bool _managerPayrollOf(String storeId) => _attSettings[storeId]?.managerPayroll ?? storeId != 'demo-new'; // 新開的店預設關（ops 0363）

  @override
  Future<StaffCreateResult> staffCreate(
      {required String fullName,
      required String kind,
      required List<String> stores,
      List<String> support = const [],
      Role? role,
      bool pin = true,
      bool? managerPayroll,
      Perms? perms}) async {
    _roGuard();
    if (_isStaff && ![...stores, ...support].every((s) => _can('staff', s))) throw Exception('message: 只有老闆或店長可以新增員工,');
    if (role != null) _invitePerms([...stores, ...support].first, role, managerPayroll, perms); // 不能選的先擋，不建人
    final full = fullName.trim();
    if (full.isEmpty) throw Exception('message: 請填名字,');
    final all = [...stores, ...support.where((s) => !stores.contains(s))];
    if (all.isEmpty) throw Exception('message: 請至少勾一家店,');
    final link = all.length > 1 ? 'lk${++_seq}' : null;
    final people = <String, String>{};
    for (final s in all) {
      // 暱稱同一家店不能重複：後面加 2、3…（同正式版）
      final base = full.length > 20 ? full.substring(0, 20) : full;
      var nick = base;
      for (var n = 2;; n++) {
        try {
          await saveShiftPerson(
              s,
              ShiftPerson(id: '', name: nick, fullName: full, kind: kind, linkId: link, supportOnly: support.contains(s)),
              isNew: true);
          break;
        } catch (e) {
          if (!'$e'.contains('duplicate') || n > 20) rethrow;
          nick = '${base.length > 18 ? base.substring(0, 18) : base}$n';
        }
      }
      final made = (await shiftMonth(s, DateTime.now())).people.where((p) => p.name == nick).lastOrNull;
      if (made != null) people[s] = made.id;
    }
    String? thePin;
    if (pin && people.isNotEmpty) {
      final first = people.values.first;
      thePin = (await pinSet(first, null)).pin;
      for (final id in people.values) {
        if (thePin != null) _pins[id] = thePin;
      }
    }
    // 加入後就是剛剛建的那一位（同正式版 staff_create；原本名單上寫「加入後新增到班表」，像會多一個人；GPT 驗收 RP26-07）
    final code = role == null
        ? null
        : await createStaffInvite(all, role, full,
            mode: all.length == 1 ? 'person' : 'new', personId: all.length == 1 ? people[all.first] : null, managerPayroll: managerPayroll, perms: perms);
    return StaffCreateResult(people: people, pin: thePin, code: code);
  }

  @override
  Future<String> createInvite(List<String> storeIds, Role role, String name) async {
    _roGuard();
    _onboardInvites++;
    // 每次一組新的（重發邀請碼時看得出換了；id 不重複，取消舊的才不會連新的一起拿掉）
    final n = ++_seq;
    _demoInvites.insert(0, MemberInvite(id: 'i$n', displayName: name, role: role,
        createdAt: DateTime.now(), expiresAt: DateTime.now().add(const Duration(days: 14))));
    return 'DEMO${n % 10}-CODE${(n * 7 + 2) % 10}';
  }

  @override
  Future<List<MemberInfo>> storeMembers(String storeId) async {
    if (_closed('staff', storeId)) throw Exception('message: 只有這家店的老闆或店長可以查看成員, code: 42501,');
    return [
      for (final m in _demoMembers)
        m.withPerms(m.perms, m.label,
            state: m.role == Role.owner ? permsState(m.role, const {}) : {..._roleBuiltin(storeId, m.role), ...m.perms},
            base: _roleBase(storeId, m.role)),
    ];
  }

  @override
  Future<Map<String, bool>> setMemberPerms(String storeId, String userId, Perms? perms, {String? label, Perms? expect}) async {
    _roGuard();
    if (_isStaff || _isManager) throw Exception('message: 只有老闆可以調整成員的權限,');
    final i = _demoMembers.indexWhere((m) => m.userId == userId);
    if (i < 0) throw Exception('message: 找不到這位成員，請重新整理,');
    final m = _demoMembers[i];
    if (expect != null && !mapEquals(expect, m.perms)) {
      throw Exception('message: MEMBER_PERMS_STALE：這位成員的權限剛剛在別的地方改過了，請重新整理再改,');
    }
    if (m.role == Role.owner) throw Exception('message: 老闆的權限不能調整,');
    final lbl = (label ?? '').trim();
    if (lbl.length > 12) throw Exception('message: 稱呼最多 12 個字,');
    if (perms != null) _permsCheck(m.role, perms);
    final builtin = _roleBuiltin(storeId, m.role);
    final p = perms == null ? _roleTemplate(storeId, m.role) : permDiff({...builtin, ...perms}, builtin);
    final state = {...builtin, ...p};
    _demoMembers[i] = m.withPerms(p, lbl.isEmpty ? null : lbl, state: state);
    return SavedMemberPerms({for (final e in state.entries) e.key: e.value == true}, p, state);
  }

  @override
  Future<String> createCustomInvite(List<String> storeIds, String name, String label, Perms perms,
      {String mode = 'none', String? personId}) async {
    _roGuard();
    if (_isStaff || _isManager) throw Exception('message: 只有老闆可以邀請自訂成員,');
    final lbl = label.trim();
    if (lbl.isEmpty || lbl.length > 12) throw Exception('message: 請填這位成員的稱呼（例如「會計」，最多 12 個字）,');
    _permsCheck(Role.parttime, perms);
    final code = await createStaffInvite(storeIds, Role.parttime, name, mode: mode, personId: personId);
    final i = _demoInvites.first;
    final builtin = _roleBuiltin(storeIds.first, Role.parttime);
    _demoInvites[0] = MemberInvite(
        id: i.id,
        displayName: i.displayName,
        role: i.role,
        createdAt: i.createdAt,
        expiresAt: i.expiresAt,
        invitedBy: i.invitedBy,
        shiftMode: i.shiftMode,
        shiftPersonId: i.shiftPersonId,
        label: lbl,
        perms: permDiff({...builtin, ...perms}, builtin));
    return code;
  }

  /// 測試用：有人用邀請碼加入了（示範版沒有真的加入）
  @visibleForTesting
  void debugAddMember(MemberInfo m) => _demoMembers.add(m);
  @override
  Future<List<MemberInvite>> openInvites(String storeId) async => _isStaff ? [] : List.of(_demoInvites);
  @override
  Future<void> revokeInvite(String inviteId) async {
    _roGuard();
    return _demoInvites.removeWhere((i) => i.id == inviteId);
  }
  @override
  Future<String> reissueInvite(String inviteId) async {
    _roGuard();
    final i = _demoInvites.where((x) => x.id == inviteId && !x.kiosk).firstOrNull;
    if (i == null) throw Exception('message: 這張邀請已經用掉或取消了，請重新整理,');
    if ((_isStaff || _isManager) && i.invitedBy != currentUserId) {
      throw Exception('message: 只有老闆，或發出這組邀請碼的店長可以重發,');
    }
    final code = await createInvite(const [], i.role, i.displayName);
    final n = _demoInvites.first;
    _demoInvites[0] = MemberInvite(
        id: n.id,
        displayName: i.displayName,
        role: i.role,
        createdAt: n.createdAt,
        expiresAt: n.expiresAt,
        invitedBy: currentUserId,
        shiftMode: i.shiftMode,
        shiftPersonId: i.shiftPersonId,
        label: i.label,
        perms: i.perms);
    await revokeInvite(inviteId);
    return code;
  }
  @override
  Future<void> updateMember(
    String storeId,
    String userId, {
    Role? role,
    bool? active,
  }) async {
    _roGuard();
    final i = _demoMembers.indexWhere((m) => m.userId == userId);
    final m = _demoMembers[i];
    // 改身分：調過的開關清掉、照新身分（同資料庫 0275 的觸發器）；只停權、恢復不動開關
    final changed = role != null && role != m.role;
    _demoMembers[i] = MemberInfo(
      userId: m.userId,
      displayName: m.displayName,
      role: role ?? m.role,
      active: active ?? m.active,
      email: m.email,
      // 0377：換成這家店新身分的預設
      perms: changed ? (role == Role.owner ? const {} : _roleTemplate(storeId, role)) : m.perms,
      label: changed ? null : m.label,
    );
  }

  @override
  Future<void> setMemberRole(String storeId, String userId, Role role, {bool? payroll, Role? expect}) async {
    _roGuard();
    if (_isStaff || _isManager) throw Exception('message: 只有老闆可以修改成員的身分,');
    final m = _demoMembers.where((m) => m.userId == userId).firstOrNull;
    if (m == null) throw Exception('message: 找不到這位成員，請重新整理,');
    if (expect != null && m.role != expect) throw Exception('message: 這位成員的身分剛剛被改過，請重新整理,');
    if (m.role != role) await updateMember(storeId, userId, role: role);
    if (payroll == null) return;
    final now = _demoMembers.firstWhere((m) => m.userId == userId);
    await setMemberPerms(storeId, userId, {...now.perms, 'payroll': payroll}, label: now.label);
  }

  @override
  Future<void> signOut() async {
    _signedIn = false;
    _demoPaired = false;
    _newStore = null;
    _auth.add(false);
  }

  // 登入密碼（ops 0172）：示範帳號含 reset＝老闆剛幫他重設過（登入後要先設新密碼）
  bool _pwChanged = false;
  @override
  bool get mustResetPassword => _signedIn && _email.contains('reset') && !_pwChanged;
  // 示範版不寄信：假裝寄出了（畫面跟正式版一樣）
  @override
  bool get recoveringPassword => false;
  @override
  Future<void> sendPasswordReset(String email, {String? captchaToken}) async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!email.contains('@')) throw const PasswordResetError('請確認 Email 再試一次');
  }
  @override
  Future<void> changeMyPassword(String password) async {
    await Future.delayed(const Duration(milliseconds: 300));
    _pwChanged = true;
  }

  @override
  Future<String> resetLoginPassword(String storeId, String userId) async {
    await Future.delayed(const Duration(milliseconds: 500));
    return 'Hk7m2QwX9p';
  }

  // 示範模式不存上次資料
  @override
  List<Membership>? peekMemberships() => null;
  @override
  MonthlySummary? peekMonthlySummary(String storeId, DateTime month) => null;
  @override
  List<DailyRevenue>? peekDailyRevenueBetween(
    String storeId,
    DateTime from,
    DateTime to, {
    bool withEvents = false,
  }) => null;
  @override
  FixedCosts? peekFixedCosts(String storeId, DateTime month) => null;
  @override
  List<ExpenseItem>? peekExpenseItems(String storeId, DateTime month) => null;
  @override
  List<RecurringExpenseItem>? peekRecurringExpenseItems(String storeId) => null;
  @override
  double? peekCardFeeRate(String storeId) => null;
  @override
  PlMonthSettings? peekPlMonthSettings(String storeId, DateTime month) => null;
  @override
  ((double, DateTime)?,)? peekRentBarRate(String storeId) => null;
  @override
  (double?,)? peekPettyCashBalance(String storeId) => null;

  @override
  Future<List<Membership>> myMemberships() async => _demoPaired
      ? [if (!_demoPairOut) _demoPairAt]
      : _isNew
      ? [if (_demoNewStore() != null) _newStore!]
      : _isKiosk
      ? [
          _kioskXc
              ? Membership(
                  storeId: 'xc',
                  storeName: _xcName,
                  role: Role.parttime,
                  displayName: '示範公用帳號',
                )
              : Membership(
                  storeId: 'yc',
                  storeName: _ycName,
                  role: Role.parttime,
                  displayName: '示範公用帳號',
                ),
        ]
      : [
          Membership(
            storeId: 'yc',
            storeName: _ycName,
            role: _roleAt('yc'),
            displayName: '示範',
            perms: _permsAt('yc'),
            label: _demoMembers.where((m) => m.userId == _myUid).firstOrNull?.label,
          ),
          Membership(
            storeId: 'xc',
            storeName: _xcName,
            role: _isPart ? Role.parttime : Role.staff,
            displayName: '示範',
          ),
        ];

  // 依店別分開存（示範用）：範例酒吧（yc）前三個月 1 號到昨天每天都有；xc 一開始沒有
  final _revenue = <String, List<RevenueEntry>>{
    'yc': [..._sampleBar],
    'xc': [],
  };

  /// 範例酒吧的每日營收（三份報告 2026-12-04：總覽寫本月營收 $723,000，清單加起來只有 5 萬）。
  /// 前三個月的 1 號到昨天，每天一筆；數字照星期幾、日期算出來（每次打開都一樣），
  /// 總覽、清單、損益、成本率、AI 助理都從這一份加總，不再另外寫死月合計。
  /// id 是 rc＋幾天前（rc1＝昨天）：最近 4 天有 iCHEF 品項（[_ichefIds]）。
  static final _sampleBar = _sampleBarDays();
  static List<RevenueEntry> _sampleBarDays() {
    final today = bizToday();
    final start = DateTime(today.year, today.month - 3, 1);
    const wf = {1: 0.6, 2: 0.65, 3: 0.75, 4: 0.9, 5: 1.45, 6: 1.55, 7: 0.95}; // 週一～週日
    final out = <RevenueEntry>[];
    for (var i = 1;; i++) {
      final d = DateTime(today.year, today.month, today.day - i);
      if (d.isBefore(start)) break;
      // 不用位元運算：網頁版的整數是 JS 數字，位元運算只看 32 位元，跟測試算出來的會不一樣
      final h = ((d.year * 372 + d.month * 31 + d.day) * 7919) % 100003;
      final r1 = (h % 1000) / 1000, r2 = ((h * 31) % 997) / 997;
      final guests = (22 * wf[d.weekday]! * (0.85 + 0.3 * r1)).round().clamp(6, 80);
      final ticket = (90 + (r2 * 20).round()) * 10.0;
      final revenue = guests * ticket;
      final drinks = (revenue * 0.84 / 10).round() * 10.0;
      final cash = (revenue * 0.32 / 10).round() * 10.0;
      out.add(RevenueEntry(
        id: 'rc$i',
        bizDate: d,
        cash: cash,
        creditCard: revenue - cash,
        guests: guests,
        drinks: drinks,
        food: revenue - drinks,
        source: 'import',
      ));
    }
    return out;
  }

  /// 範例酒吧的進貨：每週一張酒水、一張餐食、一張雜項，照那週營收的 22%、40%、2%（跟營收同一份資料算）
  static List<Purchase> _sampleBarInvoices() {
    final weeks = <DateTime, List<RevenueEntry>>{};
    for (final e in _sampleBar) {
      final mon = DateTime(e.bizDate.year, e.bizDate.month, e.bizDate.day - (e.bizDate.weekday - 1));
      // 跨月的那一週拆成兩張（成本才算在對的月份）
      final key = mon.month == e.bizDate.month ? mon : DateTime(e.bizDate.year, e.bizDate.month, 1);
      weeks.putIfAbsent(key, () => []).add(e);
    }
    double r10(double v) => (v / 10).round() * 10.0;
    final old = bizToday().subtract(const Duration(days: 14));
    return [
      for (final (k, w) in weeks.entries.indexed) ...[
        Purchase(
          id: 'yw$k-d',
          purchaseDate: w.key,
          categoryCode: 'yc_drink',
          supplierName: '示範酒商A',
          amount: r10(w.value.fold<double>(0, (a, e) => a + e.drinks) * 0.22),
          paidBy: 'vendor',
          reconciled: w.key.isBefore(old),
          source: 'import',
        ),
        Purchase(
          id: 'yw$k-f',
          purchaseDate: w.key,
          categoryCode: 'yc_food',
          supplierName: '示範食材行',
          amount: r10(w.value.fold<double>(0, (a, e) => a + e.food) * 0.40),
          paidBy: 'vendor',
          reconciled: w.key.isBefore(old),
          source: 'import',
        ),
        Purchase(
          id: 'yw$k-m',
          purchaseDate: w.key,
          categoryCode: 'yc_misc',
          supplierName: '示範五金行',
          amount: r10(w.value.fold<double>(0, (a, e) => a + e.received) * 0.02),
          paidBy: 'petty_cash',
          reconciled: w.key.isBefore(old),
          source: 'import',
        ),
      ],
    ];
  }
  // 範例店（隱城）內建、有 iCHEF 品項的那幾天；手動登記的一律不算 iCHEF（試用報告 2026-12-02）
  static const _ichefIds = {'rc1', 'rc2', 'rc3', 'rc4', 'r1', 'r2'};
  List<RevenueEntry> _revList(String storeId) => _revenue[storeId] ??= [];

  @override
  Future<List<RevenueEntry>> revenueEntries(
    String storeId, {
    int limit = 60,
  }) async {
    // 0020：正職也看得到營收；公版的正職、開關關著只看得到昨天以後（0209）
    return [for (final e in _revList(storeId)) if (_revenueSeen(storeId, e)) e]
      ..sort((a, b) => b.bizDate.compareTo(a.bizDate));
  }

  @override
  Future<List<DateTime>> revenueGapPendingDays(String storeId) async => !AppConfig.selfSignup
      ? const []
      : [for (final e in await revenueEntries(storeId)) if (e.gapPending) e.bizDate].take(62).toList();

  @override
  Future<List<RevenueEntry>> revenueEntriesBetween(
    String storeId,
    DateTime from,
    DateTime to,
  ) async => [
    for (final e in await revenueEntries(storeId))
      if (!e.bizDate.isBefore(from) && !e.bizDate.isAfter(to)) e,
  ];

  @override
  Future<DateTime?> firstRevenueDate(String storeId) async =>
      (await revenueEntries(storeId))
          .map((e) => e.bizDate)
          .fold<DateTime?>(null, (a, d) => a == null || d.isBefore(a) ? d : a);

  @override
  Future<DateTime?> firstBooksMonth(String storeId) async {
    bool same(DateTime a, DateTime b) => a.year == b.year && a.month == b.month;
    final recurring = RecurringExpenseItem.firstMonthOf(await recurringExpenseItems(storeId));
    for (var m = DateTime(bizMonth().year - 3, bizMonth().month); !m.isAfter(bizMonth()); m = DateTime(m.year, m.month + 1)) {
      final f = await fixedCosts(storeId, m);
      if (recurring != null && !m.isBefore(recurring) ||
          _revList(storeId).any((e) => same(e.bizDate, m)) ||
          booksPurchases(storeId).any((p) => same(p.purchaseDate, m)) ||
          f.rent != null ||
          f.payroll != null ||
          (_payRows[_payKey(storeId, m)] ?? const {}).isNotEmpty ||
          (await expenseItems(storeId, m)).isNotEmpty) return m;
    }
    return null;
  }

  @override
  Future<RevenueEntry?> revenueEntryFor(
    String storeId,
    DateTime bizDate,
  ) async {
    for (final e in _revList(storeId)) {
      if (e.bizDate.year == bizDate.year &&
          e.bizDate.month == bizDate.month &&
          e.bizDate.day == bizDate.day)
        return _revenueSeen(storeId, e) ? e : null;
    }
    return null;
  }

  @override
  Future<void> deleteRevenueEntry(String storeId, String id, {String? updatedAt}) async {
    _roGuard();
    await Future.delayed(const Duration(milliseconds: 300));
    final list = _revList(storeId);
    final e = list.where((x) => x.id == id).firstOrNull;
    // 同資料庫：正職只能刪自己手動登記的
    if (e == null || (_isStaff && e.source != 'app')) {
      throw Exception('message: 沒有權限刪除這一天的營收（匯入的只有老闆、店長能刪）,');
    }
    lockGuard(storeId, [e.bizDate]);
    list.remove(e);
  }

  @override
  Future<void> saveRevenueEntry(String storeId, RevenueEntry e) async {
    _roGuard();
    await Future.delayed(const Duration(milliseconds: 300));
    // 0038：正職只能動自己手動登記的（source=app），不能改 Excel 匯入的那筆
    if (_isStaff && e.source == 'import')
      throw Exception('message: 沒有權限執行這個動作。,');
    lockGuard(storeId, [e.bizDate, if (e.id != null) _revList(storeId).where((x) => x.id == e.id).firstOrNull?.bizDate]);
    // 同資料庫（收費前報告 資料準確性 8）：帶著打開時的修改時間，打開之後被改過、刪掉就不存
    if (e.id != null && e.updatedAt != null) {
      final cur = _revList(storeId).where((x) => x.id == e.id).firstOrNull;
      if (cur == null) throw const RevenueConflict(RevenueConflictKind.deleted);
      if (cur.updatedAt != null && !sameInstant(cur.updatedAt, e.updatedAt)) {
        throw const RevenueConflict(RevenueConflictKind.changed);
      }
    }
    final stamp = DateTime.now().toUtc().toIso8601String();
    final lineSet = RevenueLineSet(_linesOf(storeId));
    if (lineSet.inUse || e.lines != null) {
      final saved = _withLines(storeId, e, lineSet, updatedAt: stamp);
      final list = _revList(storeId);
      list.removeWhere((x) => x.id == saved.id);
      list.add(saved);
      return;
    }
    final saved = RevenueEntry(
      id: e.id ?? 'rev${++_seq}',
      bizDate: e.bizDate,
      cash: e.cash,
      creditCard: e.creditCard,
      amex: e.amex,
      deposit: e.deposit,
      guests: e.guests,
      drinks: e.drinks,
      food: e.food,
      project: e.project,
      coffee: e.coffee,
      ramen: e.ramen,
      note: e.note,
      source: e.source,
      gapReason: e.gapReason,
      gapPending: e.gapPending,
      updatedAt: stamp,
    );
    final list = _revList(storeId);
    list.removeWhere((x) => x.id == saved.id);
    list.add(saved);
  }

  // 示範：最近 7 筆營收有 iCHEF 品項（假資料）
  @override
  Future<Set<DateTime>> ichefDays(
    String storeId, {
    int limit = 120,
    DateTime? from,
    DateTime? to,
  }) async {
    if (_fresh || storeId != 'yc' || AppConfig.selfSignup || _barred('revenue', storeId)) return {}; // 公版的店沒有接 iCHEF
    final list = List.of(_revList(storeId))
      ..sort((a, b) => b.bizDate.compareTo(a.bizDate));
    return {
      for (final e in list.where((e) => _ichefIds.contains(e.id)))
        if ((from == null || !e.bizDate.isBefore(from)) &&
            (to == null || !e.bizDate.isAfter(to)))
          DateTime(e.bizDate.year, e.bizDate.month, e.bizDate.day),
    };
  }

  // 示範：iCHEF 現金＝那天記的現金扣掉咖啡、拉麵（表單會再加回去，跟正式資料庫一樣）
  @override
  Future<IchefDay?> ichefDay(String storeId, DateTime bizDate) async {
    final day = DateTime(bizDate.year, bizDate.month, bizDate.day);
    if (!(await ichefDays(storeId)).contains(day)) return null;
    final e = await revenueEntryFor(storeId, day);
    return e == null
        ? null
        : (cash: (e.cash - e.coffee - e.ramen).clamp(0, double.infinity).toDouble(), drinks: e.drinks, food: e.food);
  }

  @override
  Future<List<ItemSale>> itemSales(String storeId, DateTime bizDate) async {
    if (_barred('revenue', storeId) || _moneyLimited(storeId, 'revenue')) return const [];
    const base = AppConfig.selfSignup
        ? [
            ('Long Island Iced Tea', '調酒', true, 450.0),
            ('Mojito', '調酒', true, 380.0),
            ('Gin Tonic', '調酒', true, 350.0),
            ("Bee's Knees", '調酒', true, 390.0),
            ('Whisky Sour', '調酒', true, 400.0),
            ('炸薯條', '餐點', false, 220.0),
            ('Margarita', '調酒', true, 380.0),
            ('Old Fashioned', '調酒', true, 420.0),
            ('Highball', '調酒', true, 320.0),
            ('炸雞', '餐點', false, 260.0),
            ('Negroni', '調酒', true, 400.0),
            ('起司拼盤', '餐點', false, 280.0),
          ]
        : [
            ('Long Island Iced Tea', '調酒', true, 450.0),
            ('first contact', '調酒', true, 400.0),
            ('茶徑', '調酒', true, 365.0),
            ("Bee's Knees", '調酒', true, 390.0),
            ('lychee vesper', '調酒', true, 406.0),
            ('鴨油薯條', '主廚餐點', false, 238.0),
            ('煙波', '調酒', true, 380.0),
            ('梅園', '調酒', true, 420.0),
            ('Gin Fizz', '調酒', true, 385.0),
            ('關東煮', '主廚餐點', false, 280.0),
            ('Negroni', '調酒', true, 400.0),
            ('瑞士修道院起司', '起司', false, 280.0),
          ];
    final raw = [
      for (var i = 0; i < base.length; i++)
        (base[i], ((bizDate.day * 7 + i * 3) % 7 + 1).toDouble()),
    ];
    // 同正式資料庫 0101：含服務費金額依原價比例分，同區加總＝那天的酒水／餐食（最大餘數法）
    final day = DateTime(bizDate.year, bizDate.month, bizDate.day);
    final e = _revList(storeId)
        .where(
          (x) =>
              DateTime(x.bizDate.year, x.bizDate.month, x.bizDate.day) == day,
        )
        .firstOrNull;
    final list = <ItemSale>[];
    for (final drink in [true, false]) {
      final g = [
        for (final r in raw)
          if (r.$1.$3 == drink) r,
      ];
      final listSum = g.fold<double>(0, (a, r) => a + r.$1.$4 * r.$2);
      final target = e == null
          ? listSum
          : (drink ? e.drinks : e.food).roundToDouble();
      final exact = [
        for (final r in g)
          listSum == 0 ? 0.0 : target * r.$1.$4 * r.$2 / listSum,
      ];
      final net = [for (final v in exact) v.floorToDouble()];
      final order = List.generate(g.length, (i) => i)
        ..sort((a, b) => (exact[b] - net[b]).compareTo(exact[a] - net[a]));
      var rem = (target - net.fold<double>(0, (a, v) => a + v)).round();
      for (final i in order) {
        if (rem-- <= 0) break;
        net[i] += 1;
      }
      for (var i = 0; i < g.length; i++) {
        list.add(
          ItemSale(
            name: g[i].$1.$1,
            category: g[i].$1.$2,
            isDrink: drink,
            qty: g[i].$2,
            amount: net[i],
            listAmount: g[i].$1.$4 * g[i].$2,
          ),
        );
      }
    }
    return list..sort((a, b) => b.amount.compareTo(a.amount));
  }

  @override
  Future<List<ItemSale>> monthItemSales(String storeId, DateTime month) async {
    final sums = <String, ItemSale>{};
    for (final d in await ichefDays(storeId)) {
      if (d.year != month.year || d.month != month.month) continue;
      for (final x in await itemSales(storeId, d)) {
        final o = sums[x.name];
        sums[x.name] = ItemSale(
          name: x.name,
          category: x.category,
          isDrink: x.isDrink,
          qty: x.qty + (o?.qty ?? 0),
          amount: x.amount + (o?.amount ?? 0),
          listAmount: x.listAmount + (o?.listAmount ?? 0),
          days: 1 + (o?.days ?? 0),
          net: x.net && (o?.net ?? true),
        );
      }
    }
    return sums.values.toList()..sort((a, b) => b.amount.compareTo(a.amount));
  }

  @override
  Future<DateTime?> lastExcelSync(String storeId) async => storeId == 'yc'
      ? DateTime.now().subtract(const Duration(minutes: 25))
      : null;

  // 公版的範例店：4 個月前填過一次房租，之後的月份沿用（虛構）。沒有房租，打平算不出來、損益也少一大筆（第 5 批 C-18）
  late final _fixed = <String, double>{
    if (AppConfig.selfSignup)
      if (DateTime(taipeiNow().year, taipeiNow().month - 4) case final m) 'yc-${m.year}-${m.month}-rent': 45000,
  };

  @override
  Future<FixedCosts> fixedCosts(String storeId, DateTime month) async {
    if (_barred('accounts', storeId)) return const FixedCosts();
    final k = '$storeId-${month.year}-${month.month}';
    return FixedCosts(rent: _fixed['$k-rent'], payroll: _fixed['$k-payroll']);
  }

  @override
  ((double, DateTime)?,)? peekLatestRent(String storeId, DateTime month) => null;

  @override
  Future<(double, DateTime)?> latestRent(String storeId, DateTime month) async {
    if (_barred('accounts', storeId)) return null;
    for (var back = 0; back < 120; back++) {
      final c = DateTime(month.year, month.month - back);
      final v = _fixed['$storeId-${c.year}-${c.month}-rent'];
      if (v != null) return (v, c);
    }
    return null;
  }

  @override
  Future<void> saveFixedCost(
    String storeId,
    DateTime month,
    String category,
    double amount,
  ) async {
    _roGuard();
    if (_barred('accounts', storeId)) throw Exception('message: 沒有權限執行這個動作。,');
    _fixed['$storeId-${month.year}-${month.month}-$category'] = amount;
  }

  @override
  Future<void> clearFixedCost(
    String storeId,
    DateTime month,
    String category,
  ) async {
    _roGuard();
    if (_barred('accounts', storeId)) throw Exception('message: 沒有權限執行這個動作。,');
    _fixed.remove('$storeId-${month.year}-${month.month}-$category');
  }

  final _expItems = <String, List<ExpenseItem>>{}; // 店家-年月 → 明細
  String _ek(String s, DateTime m) => '$s-${m.year}-${m.month}';
  // 0076 廠商資料（示範資料，只有老闆、店長看得到）
  final _vendors = <String, List<VendorContact>>{
    'yc': [
      const VendorContact(
        id: 'v1',
        kind: 'monthly',
        name: '示範酒商',
        items: '琴酒、伏特加、蘭姆酒',
        contact: '02-0000-0000 業務 王先生',
        bank: '示範銀行 000',
        account: '000-000-000000',
        note: '週三送貨',
        billingDay: '每月 25 號結帳，下個月 10 號付款',
      ),
      const VendorContact(
        id: 'v2',
        kind: 'monthly',
        name: '示範水果行',
        items: '檸檬、萊姆、柳橙',
        contact: 'LINE：demo-fruit',
        bank: '示範銀行 000',
        account: '000-000-111111',
        billingDay: '月底',
      ),
      const VendorContact(
        id: 'v3',
        kind: 'other',
        name: '示範冰塊',
        items: '方冰、碎冰',
        contact: '0900-000-000',
      ),
    ],
  };

  @override
  Future<List<VendorContact>> vendorContacts(String storeId) async =>
      !_whole && (_isStaff || _closed('purchases', storeId)) ? [] : _contactsOf(storeId);
  List<VendorContact> _contactsOf(String storeId) {
    return [
      for (final v in _vendors[storeId] ?? const <VendorContact>[])
        v.closeSupported
            ? v
            : VendorContact(
                id: v.id, kind: v.kind, name: v.name, items: v.items, contact: v.contact, bank: v.bank, account: v.account,
                note: v.note, billingDay: v.billingDay, closeSupported: true, updatedAt: v.updatedAt),
    ];
  }

  @override
  Future<VendorContact> saveVendorContact(String storeId, VendorContact v) async {
    _roGuard();
    if (_isStaff) throw Exception('message: 沒有權限修改（只有老闆、店長可以）,');
    final list = _vendors[storeId] ??= [];
    if (v.id != null) {
      final cur = list.where((x) => x.id == v.id).firstOrNull;
      if (cur == null) throw const StaleWrite(vendorGoneText);
      if (cur.updatedAt != v.updatedAt) throw const StaleWrite(vendorStaleText);
    }
    if (list.any((x) => x.name == v.name.trim() && x.id != v.id))
      throw Exception('message: 已經有同名的廠商,');
    final saved = VendorContact(
      id: v.id ?? 'vendor-${++_seq}',
      kind: v.kind,
      name: v.name.trim(),
      items: v.items,
      contact: v.contact,
      bank: v.bank,
      account: v.account,
      note: v.note,
      billingDay: v.billingDay,
      closeDay: v.closeDay,
      closeFrom: v.closeFrom,
      closeSupported: true,
      updatedAt: 'demo-${++_seq}',
    );
    final last = bizMonth();
    if (v.closeFrom != null && v.closeFrom!.isBefore(DateTime(last.year, last.month - 1)) &&
        list.where((x) => x.id == v.id).firstOrNull?.closeFrom != v.closeFrom) {
      throw Exception('message: 只能從上個月以後的進貨開始算，之前的帳不能動,');
    }
    list.removeWhere((x) => x.id == saved.id);
    list.add(saved);
    return saved;
  }

  // ---------------- 0166 廠商名稱設定（示範） ----------------
  late final Map<String, List<VendorRule>> _vendorRules = {
    for (final e in const {'yc': _ycName, 'xc': _xcName}.entries)
      e.key: [
        // 公版的範例店不帶兩家店以前寫死的規則（裡面是兩家店真的廠商）
        if (!AppConfig.selfSignup)
          for (final (i, r) in VendorRules.legacySeed(e.value).indexed)
            VendorRule(id: 'vr-${e.key}-$i', kind: r.kind, category: r.category, name: r.name, target: r.target, sortOrder: r.sortOrder)
      ],
    // 公版新開的店：示範幾條自己設的
    'demo-new': [
      const VendorRule(id: 'vr-new-1', kind: 'alias', name: '酒商B', target: '示範酒商B', userMade: true),
      const VendorRule(id: 'vr-new-2', kind: 'alias', name: '酒商A', target: '示範酒商A', userMade: true),
      const VendorRule(id: 'vr-new-3', kind: 'list_hide', name: '全聯', userMade: true),
      const VendorRule(id: 'vr-new-4', kind: 'list_add', name: '示範花店', userMade: true),
      const VendorRule(id: 'vr-new-5', kind: 'hint_add', category: 'yc_drink', name: '示範酒商C', userMade: true),
    ],
  };

  @override
  Future<List<VendorRule>> vendorRules(String storeId) async =>
      _barred('purchases', storeId) ? [] : List.of(_vendorRules[storeId] ?? const <VendorRule>[]);

  @override
  Future<void> saveVendorRule(String storeId, VendorRule rule) async {
    _roGuard();
    if (_isStaff) throw Exception('message: 沒有權限修改（只有老闆、店長可以）,');
    final list = _vendorRules[storeId] ??= [];
    final key = rule.kind + (rule.category ?? '') + (rule.name?.trim() ?? '');
    if (list.any((x) => x.id != rule.id && x.kind + (x.category ?? '') + (x.name ?? '') == key)) {
      throw Exception('message: 已經有同一條設定,');
    }
    final saved = VendorRule(
      id: rule.id ?? 'vr${++_seq}',
      kind: rule.kind,
      category: rule.category,
      name: rule.name?.trim(),
      target: rule.target?.trim(),
      sortOrder: rule.sortOrder,
      // 跟資料庫一樣：設定畫面新增的記成自己設的，修改沿用原本的
      userMade: rule.id == null || list.any((x) => x.id == rule.id && x.userMade),
    );
    list.removeWhere((x) => x.id == saved.id);
    list.add(saved);
  }

  @override
  Future<void> deleteVendorRule(String id) async {
    _roGuard();
    if (_isStaff) throw Exception('message: 沒有權限刪除（只有老闆、店長可以）,');
    for (final l in _vendorRules.values) {
      l.removeWhere((x) => x.id == id);
    }
  }

  @override
  Future<void> deleteVendorContact(VendorContact v) async {
    _roGuard();
    if (_isStaff) throw Exception('message: 沒有權限刪除（只有老闆、店長可以）,');
    for (final l in _vendors.values) {
      if (l.any((x) => x.id == v.id && x.updatedAt != v.updatedAt)) throw const StaleWrite(vendorStaleText);
      l.removeWhere((x) => x.id == v.id);
    }
  }

  @override
  bool get breakevenKindReady => true;
  @override
  bool get payableKindReady => true;
  @override
  bool get payableDayReady => true;
  @override
  bool get payableMonthReady => true;
  @override
  Future<List<ExpenseItem>> expenseItems(
    String storeId,
    DateTime month,
  ) async => _barred('accounts', storeId) ? [] : [...?(_expItems[_ek(storeId, month)] ?? _demoPastItems(storeId, month))];

  /// 範例店前 4 個月的示範支出（虛構，不是兩家店的）：打平自動算看得到一次性、兩個月繳一次、營業稅怎麼算（ops 0207）
  List<ExpenseItem>? _demoPastItems(String storeId, DateTime month) {
    if (!isSampleStore(storeId)) return null;
    final now = taipeiNow();
    final back = (now.year - month.year) * 12 + now.month - month.month;
    if (back < 1 || back > 4) return null;
    final odd = back.isOdd; // 兩個月繳一次的隔月出現
    return _expItems[_ek(storeId, month)] = [
      ExpenseItem(id: 'ep$back-1', name: '勞健保', category: 'payroll', amount: 18000),
      ExpenseItem(id: 'ep$back-2', name: '電信費', category: 'misc', amount: 1200),
      if (odd) ExpenseItem(id: 'ep$back-3', name: '電費（兩個月）', category: 'misc', amount: 24000, breakevenKind: 'bimonthly'),
      if (odd) ExpenseItem(id: 'ep$back-4', name: '營業稅', category: 'misc', amount: 30000, breakevenKind: 'sales_tax'),
      if (back == 2) ExpenseItem(id: 'ep$back-5', name: '週年活動演出費', category: 'misc', amount: 15000, breakevenKind: 'one_off'),
    ];
  }
  @override
  Future<void> saveExpenseItem(
    String storeId,
    DateTime month,
    ExpenseItem item, {
    bool isNew = false,
    bool withKind = true,
    bool withPayable = false,
    bool withPayableDay = false,
    bool withInvoice = false,
  }) async {
    _roGuard();
    if (_barred('accounts', storeId)) throw Exception('message: 沒有權限,');
    lockGuard(storeId, [month]);
    final list = _expItems.putIfAbsent(_ek(storeId, month), () => []);
    final old = list.where((e) => e.id == item.id).firstOrNull;
    list.removeWhere((e) => e.id == item.id);
    list.add(
      ExpenseItem(
        id: isNew ? 'e${_seq++}' : item.id,
        name: item.name,
        category: item.category,
        amount: item.amount,
        accountId: item.accountId,
        note: item.note,
        breakevenKind: withKind ? item.breakevenKind : (old?.breakevenKind ?? 'normal'),
        payableKind: withPayable ? item.payableKind : old?.payableKind,
        payableDay: withPayableDay ? (item.payableKind == null ? null : item.payableDay) : old?.payableDay,
        payableThisMonth: withPayableDay ? (item.payableKind != null && item.payableThisMonth) : old?.payableThisMonth ?? false,
        inputInvoice: withInvoice ? item.inputInvoice : old?.inputInvoice ?? false,
      ),
    );
    // 同正式版（ops 0262、0364）：改成不列入、換了付款的月份，待匯款勾過的已匯款一起清掉
    if (old?.payableKind != null &&
        ((withPayable ? item.payableKind : old?.payableKind) == null || withPayableDay && item.payableThisMonth != old!.payableThisMonth)) {
      _clearPayableMarks(storeId, 'exp:${old!.id}');
    }
  }

  /// ops 0262：待匯款那一筆勾過的已匯款清掉（[from] 有給只清那個月起的）
  void _clearPayableMarks(String storeId, String key, {DateTime? from}) {
    bool hit(String k) {
      final p = k.split('|');
      if (p.length < 3 || p[0] != storeId || p.sublist(2).join('|') != key) return false;
      final ym = p[1].split('-');
      final m = DateTime(int.parse(ym[0]), int.parse(ym[1]));
      if (from != null && m.isBefore(from)) return false;
      return true;
    }

    _payableMarks.removeWhere((k, _) => hit(k));
    _payablePaidAt.removeWhere((k, _) => hit(k));
  }

  @override
  Future<void> deleteExpenseItem(String itemId) async {
    _roGuard();
    for (final e in _expItems.entries) {
      if (e.value.any((x) => x.id == itemId)) {
        // _ek 是「店-年-月」，店 id 本身可能有 -：去掉最後兩段
        final k = e.key;
        final store = k.substring(0, k.lastIndexOf('-', k.lastIndexOf('-') - 1));
        final ym = k.substring(store.length + 1).split('-');
        lockGuard(store, [DateTime(int.parse(ym[0]), int.parse(ym[1]))]);
        _clearPayableMarks(store, 'exp:$itemId');
        _payablePayees.remove('$store|exp:$itemId');
      }
      e.value.removeWhere((x) => x.id == itemId);
    }
  }

  // 0039 刷卡手續費率（預設 0.02）＋每月固定支出（示範用，依店別）
  final _cardFeeRate = <String, double>{};
  final _recurring = <String, List<RecurringExpenseItem>>{};
  @override
  Future<SalesTaxMode?> salesTaxMode(String storeId) async => _taxModes[storeId];
  @override
  Future<void> saveSalesTaxMode(String storeId, SalesTaxMode? mode) async {
    _roGuard();
    _taxModes[storeId] = mode;
  }
  final _taxModes = <String, SalesTaxMode?>{}; // ops 0195（示範版只存在這一次）

  // ops 0288（示範版只存在這一次）：費率、課稅方式從哪個月起；進項發票
  final _rateFrom = <String, List<(DateTime, double)>>{};
  final _taxFrom = <String, List<(DateTime, SalesTaxMode?)>>{};
  final _inputInvoices = <String>{};

  static T _valueAt<T>(List<(DateTime, T)>? hist, DateTime m, T current) {
    if (hist == null || hist.isEmpty) return current;
    final at = hist.where((h) => !h.$1.isAfter(m)).toList();
    if (at.isEmpty || identical(at.last, hist.last)) return current;
    return at.last.$2;
  }

  static List<(DateTime, T)> _withFrom<T>(List<(DateTime, T)>? hist, DateTime from, T before, T value) {
    final h = [...?hist];
    if (h.isEmpty) h.add((DateTime(1900), before));
    h.removeWhere((x) => !x.$1.isBefore(from));
    h.add((from, value));
    return h;
  }

  @override
  Future<Map<DateTime, PlMonthSettings>?> plMonthSettings(String storeId, List<DateTime> months) async {
    final rate = await cardFeeRate(storeId);
    final mode = _taxModes[storeId];
    final out = <DateTime, PlMonthSettings>{};
    for (final m0 in months) {
      final m = DateTime(m0.year, m0.month, 1);
      var amt = 0.0;
      for (final p in await monthPurchases(storeId, m)) {
        if (_inputInvoices.contains(p.id)) amt += p.amount;
      }
      // 支出勾了「有進項發票」的也算（ops 0366）
      for (final e in await expenseItems(storeId, m)) {
        if (e.inputInvoice) amt += e.amount;
      }
      for (final e in await recurringExpenseItems(storeId)) {
        if (e.invoiceIn(m)) amt += e.amountFor(m);
      }
      out[m] = PlMonthSettings(
        month: m,
        cardFeeRate: _valueAt(_rateFrom[storeId], m, rate),
        taxMode: _valueAt(_taxFrom[storeId], m, mode),
        inputInvoiceAmount: amt,
        inputTax: ((amt > 0 ? amt : 0) * 5 / 105).roundToDouble(),
      );
    }
    return out;
  }

  @override
  Future<void> setCardFeeRateFrom(String storeId, double rate, DateTime? from) async {
    if (from == null) {
      _rateFrom.remove(storeId);
    } else {
      _rateFrom[storeId] = _withFrom(_rateFrom[storeId], DateTime(from.year, from.month, 1), await cardFeeRate(storeId), rate);
    }
    await saveCardFeeRate(storeId, rate);
  }

  @override
  Future<void> setSalesTaxModeFrom(String storeId, SalesTaxMode? mode, DateTime? from) async {
    if (from == null) {
      _taxFrom.remove(storeId);
    } else {
      _taxFrom[storeId] = _withFrom(_taxFrom[storeId], DateTime(from.year, from.month, 1), _taxModes[storeId], mode);
    }
    await saveSalesTaxMode(storeId, mode);
  }

  @override
  Future<bool?> purchaseInputInvoice(String purchaseId) async => _inputInvoices.contains(purchaseId);

  @override
  Future<Map<String, bool>> inputInvoiceByVendor(String storeId) async {
    final out = <String, bool>{};
    for (final p in await recentPurchases(storeId, limit: 300)) {
      final name = (p.supplierName ?? '').trim();
      if (name.isEmpty || out.containsKey(name)) continue;
      out[name] = _inputInvoices.contains(p.id);
    }
    return out;
  }

  @override
  Future<void> setPurchaseInputInvoice(String purchaseId, bool on) async {
    on ? _inputInvoices.add(purchaseId) : _inputInvoices.remove(purchaseId);
  }

  // ops 0361、0366：現金進貨的錢從哪裡來、員工代墊、零用金、月份鎖起來（規則在 demo_books.dart）
  @override
  Iterable<Purchase> booksPurchases(String storeId) => _purchases.where((p) => _purchaseIn(p, storeId));
  @override
  ({Purchase row, String storeId})? booksPurchase(String id) {
    final p = _purchases.where((x) => x.id == id).firstOrNull;
    return p == null ? null : (row: p, storeId: _cafePurchaseIds.contains(id) ? 'xc' : _bookStore);
  }

  /// 範例酒吧一打開就看得到員工代墊、零用金、進項發票長什麼樣子（第 6 批 C-24、C-25）：用原本就有的進貨，金額、成本都不變
  void _seedBooks() {
    final cash = [for (final p in booksPurchases('yc')) if (p.paidBy == 'petty_cash' && p.counted) p]
      ..sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
    if (cash.length < 2) return;
    final d = cash[1].purchaseDate;
    seedBooks('yc', cash: [
      (id: cash[0].id, cash: const CashSource(CashFrom.staff, personId: 'f1', person: '小安')),
      (id: cash[1].id, cash: const CashSource(CashFrom.petty)),
    ], petty: [
      PettyRow(id: 'pm-demo', kind: 'in', day: DateTime(d.year, d.month, d.day - 1), amount: 5000, note: '從保險箱拿', by: '示範老闆'),
    ]);
    // 酒商、食材行都有開發票，月結的都勾了
    _inputInvoices.addAll([for (final p in booksPurchases('yc')) if (p.paidBy == 'vendor' && p.counted) p.id]);
  }

  /// 除了範例咖啡館，進貨不分店（同一份清單）：鎖帳、代墊照正在看的那一家
  String get _bookStore => _fresh ? _demoNewStoreId : 'yc';
  @override
  void booksWritable() => _roGuard();
  @override
  bool booksOwner(String storeId) => _roleAt(storeId) == Role.owner;
  @override
  bool booksManager(String storeId, [String? area]) =>
      const {Role.owner, Role.manager}.contains(_roleAt(storeId)) && (area == null || _can(area, storeId));
  @override
  bool booksCan(String storeId, String area) => _can(area, storeId);
  @override
  String booksMe(String storeId) => _isManager ? '示範店長' : '示範老闆';
  @override
  Future<List<ShiftPerson>> booksPeople(String storeId) async => (await shiftMonth(storeId, bizMonth())).people;
  @override
  bool get expenseInvoiceReady => true;

  @override
  Future<void> setRecurringInvoice(String storeId, RecurringExpenseItem seen, bool on, DateTime month) async {
    _roGuard();
    if (_barred('accounts', storeId)) throw Exception('message: 沒有權限,');
    final m = DateTime(month.year, month.month);
    for (final l in _recurring.values) {
      final i = l.indexWhere((e) => e.id == seen.id);
      if (i < 0) continue;
      final e = l[i], months = e.invoiceMonths ?? PayableMonths.none;
      if (months != (seen.invoiceMonths ?? PayableMonths.none)) throw const StaleWrite(recurringInvoiceStaleText);
      l[i] = RecurringExpenseItem(
        id: e.id,
        name: e.name,
        category: e.category,
        amount: e.amount,
        amountsFrom: e.amountsFrom,
        accountId: e.accountId,
        note: e.note,
        payableKind: e.payableKind,
        payableMonths: e.payableMonths,
        payableDay: e.payableDay,
        invoiceMonths: on ? months.addFrom(m) : months.removeFrom(m),
      );
    }
  }

  DrawerOut? _drawerOn(String storeId, DateTime day) => drawerOn(storeId, day);

  @override
  Future<Map<DateTime, DrawerOut>> drawerCashDays(String storeId, DateTime from, DateTime to) async => {
        if (!_barred('revenue', storeId))
        for (var d = DateTime(from.year, from.month, from.day); !d.isAfter(to); d = DateTime(d.year, d.month, d.day + 1))
          if (_drawerOn(storeId, d) case final o?) d: o,
      };

  // ops 0206 打平、目標營業額：示範用的虛構數字（不是兩家店的），只存在這一次
  @override
  Future<BreakevenLines?> breakevenLines(String storeId) async => peekBreakevenLines(storeId);
  @override
  BreakevenLines? peekBreakevenLines(String storeId) {
    if (_barred('revenue', storeId)) return null;
    final v = _breakeven[storeId] ?? (isSampleStore(storeId) ? _demoBreakeven : (breakeven: null, target: null));
    // 跟資料庫一樣：打平只回給老闆（老闆 2026-12-06）
    return _isManager ? (breakeven: null, target: v.target) : v;
  }
  @override
  Future<void> saveBreakevenLines(String storeId, BreakevenLines lines) async {
    _roGuard();
    if (_isManager) throw Exception('message: 只有老闆可以改打平,'); // 跟資料庫一樣（ops 0206）
    _breakeven[storeId] = lines;
  }
  @override
  Future<void> saveBreakevenTarget(String storeId, double? target) async {
    _roGuard();
    final old = _breakeven[storeId] ?? (isSampleStore(storeId) ? _demoBreakeven : (breakeven: null, target: null));
    // 只改目標、打平照留；老闆的目標照當下的打平擋（ops 0206），店長不擋
    final b = old.breakeven;
    if (!_isManager && target != null && b != null && target <= b) throw Exception('message: 營業額目標要比打平營業額高,');
    _breakeven[storeId] = (breakeven: b, target: target);
  }
  final _breakeven = <String, BreakevenLines>{};
  // 打平留白＝App 自動算（ops 0207），範例店示範自動算
  static const BreakevenLines _demoBreakeven = (breakeven: null, target: 480000);
  @override
  Future<double> cardFeeRate(String storeId) async =>
      _cardFeeRate[storeId] ?? 0.02;
  // ops 0173 示範：小城外的世代營業提成＝酒吧營收 5%，從這個月起
  @override
  Future<(double, DateTime)?> rentBarRate(String storeId) async {
    final now = DateTime.now();
    // 公版的店沒有這種租金（小城外專用），示範咖啡館照一般的每月房租
    return storeId == 'xc' && !AppConfig.selfSignup ? (0.05, DateTime(now.year, now.month)) : null;
  }
  // ops 0142 示範：隱城的科目（照老闆的損益表）；自己開的新店（demo-new）一開始沒有科目（ops 0169）
  final _plAccounts = <String, List<PlAccount>>{};
  List<PlAccount> _accountsOf(String storeId) => _plAccounts.putIfAbsent(storeId, () {
        if (storeId == _demoNewStoreId) return <PlAccount>[];
        const names = [
          ('薪資支出', 'payroll', 'payroll_base'),
          ('保險費-勞健保+退休金', 'payroll', null),
          ('租金支出-房屋', 'rent', 'rent_base'),
          ('租金支出-租賃稅', 'rent', null),
          ('租金支出-租賃補充保費', 'rent', null),
          ('水電瓦斯費', 'misc', null),
          (AppConfig.selfSignup ? 'POS 月租' : '租金支出-ICHEF', AppConfig.selfSignup ? 'misc' : 'rent', null),
          ('其他費用-垃圾清運費', 'misc', null),
          ('其他費用-雜項', 'misc', 'purchase_misc'),
          ('職工福利', 'payroll', null),
          ('廣告費', 'misc', null),
          ('郵電費', 'misc', null),
          ('修繕費', 'misc', null),
          ('保險費', 'misc', null),
          ('手續費', 'misc', 'card_fee'),
          ('會計師', 'misc', null),
          ('內帳記帳費', 'misc', null),
        ];
        return [
          for (final (i, n) in names.indexed)
            PlAccount(id: 'acc$i', name: n.$1, category: n.$2, autoKind: n.$3, sortOrder: i + 1),
        ];
      });
  @override
  Future<List<PlAccount>> plAccounts(String storeId) async {
    if (_barred('accounts', storeId)) return const [];
    return [..._accountsOf(storeId)]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  }

  // ops 0169 示範：損益範本（內容同 lib/data/pl_template.dart 的 demoPlTemplates）
  @override
  Future<List<PlTemplate>> plTemplates() async => demoPlTemplates;
  @override
  Future<int> applyPlTemplate(String storeId, String kind) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (_isStaff) throw Exception('message: 只有老闆能套用損益範本,');
    if (storeId != _demoNewStoreId) throw Exception('message: PL_TEMPLATE_NEW_ONLY：損益範本只給自己開的新店,');
    final t = demoPlTemplates.where((x) => x.kind == kind).firstOrNull;
    if (t == null) throw Exception('message: PL_TEMPLATE_KIND：不認得這種店的類型,');
    final list = _accountsOf(storeId);
    if (list.isNotEmpty) {
      throw Exception('message: PL_TEMPLATE_USED：這家店已經有會計科目了，範本只能套在還沒有科目的店（請直接在損益設定裡改）,');
    }
    for (final (i, a) in t.accounts.indexed) {
      list.add(PlAccount(id: 'pla${_seq++}', name: a.name, category: a.category, autoKind: a.autoKind, sortOrder: i + 1));
    }
    return t.accounts.length;
  }

  @override
  Future<void> savePlAccount(String storeId, PlAccount account, {bool isNew = false}) async {
    _roGuard();
    if (_barred('accounts', storeId)) throw Exception('message: 沒有權限修改（只有老闆可以）,');
    final list = _accountsOf(storeId);
    final name = account.name.trim();
    if (list.any((a) => a.name == name && (isNew || a.id != account.id))) {
      throw Exception('message: duplicate key value violates unique constraint "pl_accounts_store_id_name_key",');
    }
    if (account.autoKind != null && list.any((a) => a.autoKind == account.autoKind && (isNew || a.id != account.id))) {
      throw Exception('message: duplicate key value violates unique constraint "pl_accounts_store_auto",');
    }
    final row = PlAccount(
        id: isNew ? 'pla${_seq++}' : account.id,
        name: name,
        category: account.category,
        autoKind: account.autoKind,
        sortOrder: account.sortOrder,
        active: account.active);
    list.removeWhere((a) => a.id == row.id);
    list.add(row);
  }

  final _plTitles = <String, String?>{if (!AppConfig.selfSignup) 'yc': '$_ycName(二店)'};
  @override
  Future<void> savePlTitle(String storeId, String? title) async {
    _roGuard();
    if (_barred('accounts', storeId)) throw Exception('message: 沒有權限,');
    final t = (title ?? '').trim();
    _plTitles[storeId] = t.isEmpty ? null : t;
  }

  @override
  Future<String?> plTitle(String storeId) async => _plTitles[storeId];
  @override
  Future<void> saveCardFeeRate(String storeId, double rate) async {
    _roGuard();
    if (_barred('accounts', storeId)) throw Exception('message: 沒有權限,');
    _cardFeeRate[storeId] = rate;
  }

  @override
  Future<List<RecurringExpenseItem>> recurringExpenseItems(
    String storeId,
  ) async => _barred('accounts', storeId) ? [] : [...?_recurring[storeId]];
  @override
  Future<void> saveRecurringExpenseItem(
    String storeId,
    RecurringExpenseItem item, {
    bool isNew = false,
    DateTime? fromMonth,
  }) async {
    _roGuard();
    if (_barred('accounts', storeId)) throw Exception('message: 沒有權限,');
    final list = _recurring.putIfAbsent(storeId, () => []);
    final old = list.where((e) => e.id == item.id).firstOrNull;
    list.removeWhere((e) => e.id == item.id);
    // 新增時從 fromMonth 起才算（同正式版：基本金額 0、從那個月起改成填的金額）
    final start = isNew && fromMonth != null && item.amount != 0;
    list.add(
      RecurringExpenseItem(
        id: isNew ? 'rc${_seq++}' : item.id,
        name: item.name,
        category: item.category,
        amount: start ? 0 : item.amount,
        amountsFrom: start ? {DateTime(fromMonth.year, fromMonth.month): item.amount} : old?.amountsFrom ?? const {},
        accountId: item.accountId,
        note: item.note,
        // ops 0262：新增時勾的列入待匯款從開始算的那個月起；修改時不動（改要走 setRecurringPayable）
        payableKind: isNew ? item.payableKind : old?.payableKind,
        payableMonths: isNew
            ? (item.payableKind == null
                ? null
                : fromMonth == null
                    ? PayableMonths.all
                    : PayableMonths([(DateTime(fromMonth.year, fromMonth.month), null)]))
            : old?.payableMonths,
        payableDay: isNew ? (item.payableKind == null ? null : item.payableDay) : old?.payableDay,
        invoiceMonths: isNew ? item.invoiceMonths : old?.invoiceMonths,
      ),
    );
  }

  @override
  Future<void> setRecurringAmountFrom(
    String itemId,
    DateTime month,
    double amount, {
    double? was,
  }) async {
    _roGuard();
    if (_barred('accounts', _recurringStore(itemId))) throw Exception('message: 沒有權限,');
    if (was != null && !_recurring.values.any((l) => l.any((e) => e.id == itemId))) {
      throw const StaleWrite(recurringGoneText);
    }
    for (final l in _recurring.values) {
      final i = l.indexWhere((e) => e.id == itemId);
      if (i < 0) continue;
      final e = l[i];
      if (was != null && e.amountFor(month) != was) throw const StaleWrite(recurringStaleText);
      l[i] = RecurringExpenseItem(
        id: e.id,
        name: e.name,
        category: e.category,
        amount: e.amount,
        accountId: e.accountId,
        note: e.note,
        amountsFrom: {
          ...e.amountsFrom,
          DateTime(month.year, month.month): amount,
        },
        payableKind: e.payableKind,
        payableMonths: e.payableMonths,
        payableDay: e.payableDay,
        invoiceMonths: e.invoiceMonths,
      );
    }
  }

  String _recurringStore(String itemId) =>
      _recurring.entries.where((e) => e.value.any((x) => x.id == itemId)).firstOrNull?.key ?? 'yc';

  /// 同正式版（ops 0263）：每月固定的匯款日
  @override
  Future<void> setRecurringPayableDay(String itemId, int? day) async {
    _roGuard();
    if (_barred('accounts', _recurringStore(itemId))) throw Exception('message: 沒有權限,');
    for (final l in _recurring.values) {
      final i = l.indexWhere((e) => e.id == itemId);
      if (i < 0) continue;
      final e = l[i];
      l[i] = RecurringExpenseItem(
        id: e.id,
        name: e.name,
        category: e.category,
        amount: e.amount,
        amountsFrom: e.amountsFrom,
        accountId: e.accountId,
        note: e.note,
        payableKind: e.payableKind,
        payableMonths: e.payableMonths,
        payableDay: day,
        invoiceMonths: e.invoiceMonths,
      );
    }
  }

  /// 同正式版 recurring_payable_set（ops 0262）
  @override
  Future<void> setRecurringPayable(String storeId, String itemId, String? kind, DateTime month) async {
    _roGuard();
    _payablesOwner(storeId);
    if (kind != null && !ExpenseItem.payableKindLabels.containsKey(kind)) {
      throw Exception('message: PAYABLE_KIND：列入待匯款只能選租金、薪資或雜項,');
    }
    final l = _recurring[storeId] ?? const <RecurringExpenseItem>[];
    final i = l.indexWhere((e) => e.id == itemId);
    if (i < 0) throw Exception('message: PAYABLE_GONE：這一筆每月固定支出已經不在了，請重新整理,');
    final e = l[i];
    final m = DateTime(month.year, month.month);
    final key = 'rec:${e.id}';
    final on = e.payableIn(m) != null;
    void put(String? k, PayableMonths? months) => l[i] = RecurringExpenseItem(
          id: e.id,
          name: e.name,
          category: e.category,
          amount: e.amount,
          amountsFrom: e.amountsFrom,
          accountId: e.accountId,
          note: e.note,
          payableKind: k,
          payableMonths: months,
          payableDay: e.payableDay,
          invoiceMonths: e.invoiceMonths,
        );
    if (kind != null) {
      if (on) {
        if (e.payableKind != kind) put(kind, e.payableMonths);
      } else {
        // 從這個月起列；之前列過的月份、勾過的已匯款照舊，中間停的那段照舊不列
        put(kind, (e.payableMonths ?? PayableMonths.none).addFrom(m));
      }
      return;
    }
    // 從這個月起不列：這個月以後的都拿掉（這個月本來就沒列、之後還有接著列的那段也一樣拿掉；Codex P2）
    if (e.payableKind == null || e.payableMonths == null) return;
    final rest = e.payableMonths!.removeFrom(m);
    if (rest == e.payableMonths) return;
    if (rest.isEmpty) {
      put(null, null);
      _clearPayableMarks(storeId, key);
      return;
    }
    put(e.payableKind, rest);
    _clearPayableMarks(storeId, key, from: m);
  }

  @override
  Future<void> deleteRecurringExpenseItem(String itemId) async {
    _roGuard();
    for (final e in _recurring.entries) {
      if (e.value.any((x) => x.id == itemId)) {
        _clearPayableMarks(e.key, 'rec:$itemId');
        _payablePayees.remove('${e.key}|rec:$itemId');
      }
      e.value.removeWhere((x) => x.id == itemId);
    }
  }

  @override
  Future<List<MonthlySummary>> monthlySummaries(String storeId, List<DateTime> months) async =>
      [for (final m in months) await monthlySummary(storeId, m)];

  @override
  Future<MonthlySummary> monthlySummary(String storeId, DateTime month) async {
    // 公版的正職、開關關著：月合計、成本率看不到（同資料庫 0209；App 也不顯示）
    if (_moneyLimited(storeId, 'revenue')) return MonthlySummary(month: month, revenue: 0, guests: 0, drinksRevenue: 0, foodRevenue: 0);
    if (_fresh || !isSampleStore(storeId) || _cafeDemo(storeId)) return _ownSummary(storeId, month);
    if (_revenueHidden(storeId) || storeId != 'yc') {
      return MonthlySummary(
        month: month,
        revenue: 0,
        guests: 0,
        drinksRevenue: 0,
        foodRevenue: 0,
      );
    }
    // 範例酒吧：照範例的每日營收、進貨加總（三份報告 2026-12-04：月合計原本是寫死的算式，跟清單對不上）
    return _ownSummary(storeId, month, target: 600000);
  }

  /// 自己開的新店：照自己登記的營收、進貨算（同資料庫 v_monthly_revenue、v_monthly_cost：
  /// 營收＝現金＋刷卡＋AE＋訂金；被日報表取代、已涵蓋的進貨不算；成本率四捨五入到萬分位）
  MonthlySummary _ownSummary(String storeId, DateTime month, {double? target}) {
    bool inMonth(DateTime d) => d.year == month.year && d.month == month.month;
    // 從收銀機拿現金付的貨款：那天的應有現金扣掉（ops 0361）
    final rev = [
      if (!_barred('revenue', storeId))
        for (final e in _revList(storeId)) if (inMonth(e.bizDate)) e.withDrawer(_drawerOn(storeId, e.bizDate)),
    ];
    double rs(double Function(RevenueEntry e) f) => rev.fold<double>(0, (a, e) => a + f(e));
    // 退款／折讓（ops 0288）從營收扣（同資料庫 v_monthly_revenue_lines.refund）
    final refund = rs((e) => e.refundTotal);
    final gross = rs((e) => e.received); // 成本率照資料庫用沒扣退款的；客單、達成率用扣掉的（ops 0361）
    final revenue = gross - refund;
    final guests = rev.fold<int>(0, (a, e) => a + e.guests);
    final drinks = rs((e) => e.drinks), food = rs((e) => e.food), project = rs((e) => e.project);
    final cats = {for (final c in [..._categories, ...?_storeCats[storeId]]) c.code: c};
    // 範例咖啡館有自己的進貨（試用報告 2026-12-04）；照這家店的進貨算。進貨沒開給他看的，成本那幾格是空的
    final buys = _can('purchases', storeId);
    final ps = buys ? [
      for (final p in _purchases)
        if (_purchaseIn(p, storeId) && inMonth(p.costMonth) && p.supersededBy == null && !p.excelCovered) p, // 成本照算在哪個月（0187）
    ] : <Purchase>[];
    double cs(bool Function(CostCategory c) f) => ps.fold<double>(0, (a, p) {
          final c = cats[p.categoryCode];
          return c != null && f(c) ? a + p.amount : a;
        });
    final drinkCost = cs((c) => c.costGroup == 'drink'),
        foodCost = cs((c) => c.costGroup == 'food'),
        coffeeCost = cs((c) => c.costGroup == 'coffee'),
        ramenCost = cs((c) => c.costGroup == 'ramen'),
        miscCost = cs((c) => c.inMiscRate),
        exclMisc = cs((c) => const ['drink', 'food', 'coffee', 'ramen'].contains(c.costGroup) && !c.inMiscRate);
    double? rate(double a, double b) => b == 0 ? null : (a / b * 10000).roundToDouble() / 10000;
    // 客單只算有填來客那幾天的營收（同資料庫 0208，第四份報告 Q11）
    final ticketRevenue = rs((e) => e.guests > 0 ? e.received - e.refundTotal : 0);
    final ticket = guests == 0 ? null : (ticketRevenue / guests).roundToDouble();
    return MonthlySummary(
      month: month,
      revenue: revenue,
      guests: guests,
      avgTicket: ticket,
      dailyAvgTicket: ticket,
      drinksRevenue: drinks,
      foodRevenue: food,
      projectAmount: project,
      cash: rs((e) => e.cash),
      card: rs((e) => e.creditCard + e.amex),
      deposit: rs((e) => e.deposit),
      coffeeRevenue: rs((e) => e.coffee),
      ramenRevenue: rs((e) => e.ramen),
      drinkCostRate: !buys || ps.isEmpty && rev.isEmpty ? null : rate(drinkCost, drinks + project),
      foodCostRate: !buys || ps.isEmpty && rev.isEmpty ? null : rate(foodCost, food),
      totalCostRate: !buys || ps.isEmpty && rev.isEmpty ? null : rate(drinkCost + foodCost + coffeeCost + ramenCost, gross),
      miscCostRate: !buys || ps.isEmpty && rev.isEmpty ? null : rate(miscCost, gross),
      purchaseCost: exclMisc,
      miscCost: miscCost,
      drinkCost: drinkCost,
      foodCost: foodCost,
      totalCost: drinkCost + foodCost + coffeeCost + ramenCost,
      hasCostRecords: ps.isNotEmpty,
      targetAmount: target,
      targetRate: target == null || target == 0 ? null : rate(revenue, target),
      // ops 0185：用自己分類的店，每個收款方式、營收分類的月合計（同資料庫 v_monthly_revenue_lines）
      lineAmounts: target != null && _linesOf(storeId).isNotEmpty
          ? _sampleLineAmounts(storeId, rev)
          : _linesOf(storeId).isEmpty
          ? null
          : {
              for (final e in rev)
                for (final l in (e.lines ?? const <String, double>{}).entries) l.key: 0.0,
            }.map((k, _) => MapEntry(k, rev.fold<double>(0, (a, e) => a + (e.lines?[k] ?? 0)))),
      // ops 0237：外送抽成、現金溢短收（同資料庫 v_monthly_revenue_lines）
      deliveryFee: rs((e) => e.deliveryFee ?? 0),
      cardOwn: rs((e) => e.cardOwn),
      cardFee: rs((e) => e.cardFee),
      cashDiff: rs((e) => e.cashDiff ?? 0),
      cashDays: rev.where((e) => e.cashDiff != null).length,
      refund: refund,
    );
  }

  /// 自己開的新店：每天的營收照自己登記的
  List<DailyRevenue> _ownDaily(String storeId, DateTime from, DateTime to) {
    final f = DateTime(from.year, from.month, from.day), t = DateTime(to.year, to.month, to.day);
    return [
      for (final e in _revList(storeId))
        if (!e.bizDate.isBefore(f) && !e.bizDate.isAfter(t) && _revenueSeen(storeId, e)) DailyRevenue(e.bizDate, e.received - e.refundTotal, e.guests),
    ]..sort((a, b) => a.date.compareTo(b.date));
  }

  @override
  Future<List<DailyRevenue>> recentDailyRevenue(
    String storeId,
    int days,
  ) async {
    if (_fresh || !isSampleStore(storeId) || _cafeDemo(storeId)) {
      final today = bizToday();
      return _ownDaily(storeId, today.subtract(Duration(days: days)), today);
    }
    if (_revenueHidden(storeId) || storeId != 'yc') return [];
    // 範例酒吧：照範例的每日營收（原本是寫死的 9 月數字）
    final today = bizToday();
    return _ownDaily(storeId, today.subtract(Duration(days: days)), today);
  }

  @override
  Future<List<DailyRevenue>> dailyRevenueBetween(
    String storeId,
    DateTime from,
    DateTime to, {
    bool withEvents = false, // 示範資料沒有活動收入，兩種一樣
  }) async {
    if (_fresh || !isSampleStore(storeId) || _cafeDemo(storeId)) return _ownDaily(storeId, from, to);
    if (_revenueHidden(storeId)) return [];
    // 範例酒吧：照範例的每日營收（原本每天另外算一個數字，跟清單、總覽對不上）
    return _ownDaily(storeId, from, to);
  }

  @override
  Future<List<Issue>> consistencyIssues(String storeId) async {
    if (_isStaff) throw Exception('message: 只有老闆或店長可以執行一致性檢查,');
    if (_fresh) return [];
    return [
      Issue('月結請款對帳', 'error', '示範食材行：金額不符（進貨 5,000／請款 4,000）'),
      Issue('月結進貨未對應廠商', 'warning', '示範：一筆進貨未對應廠商'),
    ];
  }

  @override
  Future<double?> pettyCashBalance(String storeId) async =>
      storeId == 'yc' && !_moneyLimited(storeId, 'purchases') && !_barred('purchases', storeId) && !_barred('revenue', storeId) ? 5000 : null;

  @override
  Future<DateTime> businessDate(String storeId) async => bizToday(); // 台北時間，跟結帳記的日子同一個（原本看手機時間，手機不在台灣就對不起來）

  @override
  Future<List<CostCategory>> costCategories() async =>
      _isNew ? List.of(_storeCats[_newStore?.storeId] ?? const <CostCategory>[]) : _categories;

  // 公版新店的進貨類別（同資料庫 0165：自助註冊的店自動有 酒水／餐食／雜項，老闆可以新增、改名、停用）
  final _storeCats = <String, List<CostCategory>>{};
  int _catSeq = 0;
  int _seedCats(String storeId) {
    final list = _storeCats.putIfAbsent(storeId, () => []);
    if (list.isNotEmpty) return 0;
    // ops 0185：照店型（沒有店型＝酒水、餐食、雜項，跟 0165 一樣）
    for (final t in costCategoryTemplate(_storeKinds[storeId])) {
      list.add(CostCategory.full('demo-c${++_catSeq}', t.name, _newStore?.storeName,
          costGroup: t.group, inMiscRate: t.misc, storeId: storeId));
    }
    return list.length;
  }

  // ---------------- 營收分類與收款方式（ops 0185，公版） ----------------
  final _revLines = <String, List<RevenueLine>>{};
  final _storeKinds = <String, String?>{};
  int _lineSeq = 0;

  List<RevenueLine> _templateLines(String? kind) {
    var n = 0;
    return [
      for (final t in revenueLineTemplate(kind))
        RevenueLine(id: 'demo-line-${++_lineSeq}', kind: t.kind, name: t.name, bucket: t.bucket, sortOrder: (++n) * 10),
    ];
  }

  /// 這家店的收款方式、營收分類（兩家店自己的示範沒有，畫面照原本）
  List<RevenueLine> _linesOf(String storeId) => AppConfig.selfSignup ? (_revLines[storeId] ??= []) : const [];

  /// 範例店內建的營收（固定欄位）換成照分類記（現金、信用卡、訂金；酒水＝酒水＋專案、餐食）
  static RevenueEntry _sampleToLines(RevenueEntry e, RevenueLineSet set) {
    String id(String name) => set.all.firstWhere((l) => l.name == name).id;
    final lines = {
      id('現金'): e.cash,
      id('信用卡'): e.creditCard + e.amex,
      id('訂金'): e.deposit,
      id('酒水'): e.drinks + e.project,
      id('餐食'): e.food,
    };
    return RevenueEntry.withLines(
        id: e.id, bizDate: e.bizDate, lines: lines, set: set, guests: e.guests, note: e.note, source: e.source);
  }

  /// 範例酒吧最近幾天：有幾天外送、有填實點現金，最近一天差額待核對（ops 0237、0197）
  static List<RevenueEntry> _sampleCashAndDelivery(List<RevenueEntry> list, RevenueLineSet set) {
    String id(String name) => set.all.firstWhere((l) => l.name == name).id;
    final sorted = [...list]..sort((a, b) => b.bizDate.compareTo(a.bizDate));
    final recent = {for (final e in sorted.take(14)) e.id};
    final latest = sorted.isEmpty ? null : sorted.first.id;
    var n = 0;
    return [
      for (final e in list)
        if (!recent.contains(e.id) || e.lines == null)
          e
        else
          () {
            final k = ++n;
            final lines = {...e.lines!};
            final cash = lines[id('現金')] ?? 0;
            final delivery = k % 3 == 0 ? (cash * 0.2 / 10).round() * 10.0 : 0.0;
            lines[id('現金')] = cash - delivery;
            lines[id('外送平台')] = delivery;
            if (e.id == latest) lines[id('餐食')] = (lines[id('餐食')] ?? 0) - 100;
            final left = cash - delivery;
            return RevenueEntry.withLines(
              id: e.id,
              bizDate: e.bizDate,
              lines: lines,
              set: set,
              guests: e.guests,
              note: e.note,
              source: e.source,
              gapPending: e.id == latest,
              cashCounted: k % 5 == 0 ? left - 200 : k % 4 == 0 ? left + 50 : k % 2 == 0 ? left : null,
            );
          }(),
    ];
  }

  /// 公版範例店「示範咖啡館」的營收：昨天往回 21 天，照咖啡廳自己的收款方式、營收分類記（每週一公休）。
  /// 總覽、營收頁、損益都從這些算（跟自己開的店一樣），數字前後對得上。
  static List<RevenueEntry> _cafeSampleRevenue(RevenueLineSet set) {
    String id(String name) => set.all.firstWhere((l) => l.name == name).id;
    final today = bizToday();
    return [
      for (var i = 1; i <= 21; i++)
        if (today.subtract(Duration(days: i)).weekday != DateTime.monday)
          () {
            final day = today.subtract(Duration(days: i));
            final weekend = day.weekday >= DateTime.saturday;
            final guests = (weekend ? 58 : 34) + (i * 7) % 11;
            final total = (guests * (weekend ? 265 : 240) / 10).round() * 10.0;
            final cash = (total * 0.3 / 10).round() * 10.0, card = (total * 0.42 / 10).round() * 10.0;
            final delivery = i % 3 == 0 ? (total * 0.06 / 10).round() * 10.0 : 0.0;
            final drinks = (total * 0.58 / 10).round() * 10.0, dessert = (total * 0.24 / 10).round() * 10.0;
            final retail = i % 4 == 0 ? (total * 0.04 / 10).round() * 10.0 : 0.0;
            return RevenueEntry.withLines(
              id: 'cafe-r$i',
              bizDate: day,
              lines: {
                id('現金'): cash,
                id('信用卡'): card,
                id('行動支付'): total - cash - card - delivery,
                id('外送平台'): delivery,
                id('飲品'): drinks,
                id('甜點'): dessert,
                // 第 2 天輕食少記 100（範例：日結差額待核對，ops 0197）
                id('輕食'): total - drinks - dessert - retail - (i == 2 ? 100 : 0),
                id('零售'): retail,
              },
              set: set,
              guests: guests,
              gapPending: i == 2,
              // 範例的實點現金（ops 0237）：有幾天少了一點、有一天多了一點
              cashCounted: i % 5 == 0 ? cash - 20 : i % 7 == 0 ? cash + 10 : i % 3 == 1 ? cash : null,
            );
          }(),
    ];
  }

  /// 範例酒吧月總表用到的分類 id（名稱 → id，建好當下記住）
  Map<String, String> _ycSampleIds = const {};

  /// 範例店（示範酒吧）每個收款方式、營收分類的月合計：照那個月每一天加總（同資料庫 v_monthly_revenue_lines）。
  /// 第四份報告 #01：原本拿月營收乘固定比例（現金 32%、酒水 84%…），自己記一筆全現金、全酒水，總覽還是拆成刷卡、餐食。
  /// 內建的範例日子是舊欄位（現金、刷卡、酒水、餐食），照欄位對到分類；自己記的照記的分類。
  Map<String, double>? _sampleLineAmounts(String storeId, List<RevenueEntry> rev) {
    final set = RevenueLineSet(_linesOf(storeId));
    if (!set.inUse || storeId != 'yc') return null;
    String id(String name) => _ycSampleIds[name]!;
    final out = {for (final n in const ['現金', '信用卡', '行動支付', '酒水', '餐食']) id(n): 0.0};
    void add(String k, double v) => out[k] = (out[k] ?? 0) + v;
    for (final e in rev) {
      final lines = e.lines;
      if (lines != null) {
        for (final l in lines.entries) {
          add(l.key, l.value);
        }
      } else {
        add(id('現金'), e.cash);
        add(id('信用卡'), e.creditCard + e.amex);
        add(id('酒水'), e.drinks);
        add(id('餐食'), e.food);
      }
    }
    return out;
  }

  /// 照分類記的一天：檢查金額、照「算在哪一格」加總（同資料庫 0185 的觸發器）
  RevenueEntry _withLines(String storeId, RevenueEntry e, RevenueLineSet set, {String? updatedAt}) {
    if (!set.inUse) throw Exception('message: REVENUE_LINES_UNSET：這家店的營收沒有用自己的分類');
    final lines = e.lines;
    if (lines == null) throw Exception('message: REVENUE_LINES_REQUIRED：這家店的營收照自己的分類填，請重新整理 App 再存');
    for (final x in lines.entries) {
      final l = set.byId(x.key);
      if (l == null) throw Exception('message: REVENUE_LINES_STORE：有一個收款方式或營收分類不是這家店的，請重新整理 App');
      if (x.value < 0 || x.value > 100000000 || (x.value * 100).roundToDouble() != x.value * 100) {
        throw Exception('message: REVENUE_LINES_AMOUNT：「${l.name}」要是 0～1 億、最多兩位小數');
      }
    }
    if (e.cashFloat case final f?) _posFloatUsed['$storeId|${_day(e.bizDate)}'] = f;
    // 重新點過現金就從現在算「點完之後」；沒有重新點的照舊（同資料庫 0387 的觸發器）
    final had = _revList(storeId).where((x) => x.id == e.id).firstOrNull;
    final again = e.cashCounted != null && (e.recount || e.cashCounted != had?.cashCounted);
    return RevenueEntry.withLines(
      id: e.id ?? 'rev${++_seq}',
      bizDate: e.bizDate,
      lines: lines,
      set: set,
      guests: e.guests,
      note: (e.note?.trim().isEmpty ?? true) ? null : e.note!.trim(),
      source: e.source,
      fileImportId: e.fileImportId,
      gapReason: e.gapReason,
      gapPending: e.gapPending,
      cashCounted: e.cashCounted,
      // 退款／折讓（ops 0288）：手記的照存；點單的只有點單自己寫
      refund: e.refund,
      posRefund: had?.posRefund ?? 0,
      posRefundCash: had?.posRefundCash ?? 0,
      posOpenCash: had?.posOpenCash ?? 0,
      cashSince: e.cashCounted == null || again ? 0 : had?.cashSince ?? 0,
      cashCountedAt: e.cashCounted == null ? null : again ? DateTime.now() : had?.cashCountedAt,
      // 手記退現金（ops 0295）：資料庫擋 0 ≤ 退現金 ≤ 退款
      refundCash: e.refundCash < 0 ? 0 : (e.refundCash > e.refund ? e.refund : e.refundCash),
      updatedAt: updatedAt ?? e.updatedAt,
    );
  }

  void _lineOwnerCheck(String storeId) {
    if (_isStaff || _isManager || _isKiosk) throw Exception('message: 只有老闆可以設定收款方式與營收分類');
    if (!AppConfig.selfSignup) throw Exception('message: REVENUE_LINES_EXCEL：這家店的營收照日報表，不能在 App 改');
  }

  @override
  Future<void> setGuestsOff(String storeId, bool off) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (_isStaff || _isManager || _isKiosk) throw Exception('message: 只有老闆可以改這個設定');
    if (!AppConfig.selfSignup) throw Exception('message: 這家店的來客數照日報表記');
  }

  bool _lineUsed(String storeId, String id) =>
      _revList(storeId).any((e) => (e.lines?[id] ?? 0) != 0) ||
      // 範例酒吧的月總表是內建的數字（不是一天一天的紀錄），用到的分類也算用過：不能刪、不能改算在哪一格
      (isSampleStore(storeId) && storeId == 'yc' && _ycSampleIds.containsValue(id) &&
          const ['現金', '信用卡', '行動支付', '酒水', '餐食'].any((n) => _ycSampleIds[n] == id));

  @override
  Future<RevenueLineSet> revenueLines(String storeId) async => RevenueLineSet(List.of(_linesOf(storeId)));

  // 外送抽成重算（ops 0297）：照現在的抽成 % 重新算這幾天，其他都不動
  @override
  Future<({int days, double before, double after})> revenueFeeRecalc(String storeId, List<DateTime> days) async {
    _roGuard();
    if (_isStaff) throw Exception('message: 只有老闆、店長可以重算外送抽成,');
    final set = RevenueLineSet(_linesOf(storeId));
    final want = {for (final d in days) DateTime(d.year, d.month, d.day)};
    final list = _revList(storeId);
    var n = 0;
    double before = 0, after = 0;
    for (var i = 0; i < list.length; i++) {
      final x = list[i];
      if (x.lines == null || !want.contains(DateTime(x.bizDate.year, x.bizDate.month, x.bizDate.day))) continue;
      before += x.deliveryFee ?? 0;
      final y = _withLines(storeId, x, set, updatedAt: DateTime.now().toUtc().toIso8601String());
      after += y.deliveryFee ?? 0;
      list[i] = y;
      n++;
    }
    return (days: n, before: before, after: after);
  }

  @override
  RevenueLineSet? peekRevenueLines(String storeId) => RevenueLineSet(List.of(_linesOf(storeId)));

  @override
  Future<String> saveRevenueLine(String storeId,
      {String? id, required String kind, required String name, required String bucket, bool active = true, double? feeRate}) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    _lineOwnerCheck(storeId);
    final rate = bucket == 'delivery' || bucket == 'card' ? feeRate : null; // 刷卡、行動支付也可以各填各的（ops 0370）
    if (rate != null && (rate < 0 || rate > 100 || ((rate * 100).round() - rate * 100).abs() > 1e-6)) {
      throw Exception('message: REVENUE_LINE_FEE：費率要 0～100%，最多兩位小數');
    }
    final list = _linesOf(storeId);
    final n = name.trim();
    if (n.isEmpty || n.length > 12) throw Exception('message: REVENUE_LINE_NAME：名稱要 1～12 個字');
    final okBucket = kind == 'pay' ? const ['cash', 'card', 'delivery'].contains(bucket) : const ['drink', 'food', 'other'].contains(bucket);
    if (!okBucket) throw Exception('message: REVENUE_LINE_BUCKET：請選算在哪一格');
    if (list.isEmpty) throw Exception('message: REVENUE_LINES_UNSET：這家店還沒有換成自己的營收分類');
    if (list.any((l) => l.name == n && l.id != id)) {
      throw Exception('message: REVENUE_LINE_TAKEN：已經有同名的收款方式或營收分類，請換一個名字');
    }
    if (id == null) {
      if (list.where((l) => l.kind == kind).length >= 20) {
        throw Exception('message: REVENUE_LINE_LIMIT：收款方式、營收分類各最多 20 個');
      }
      final top = list.where((l) => l.kind == kind).fold<int>(0, (a, l) => l.sortOrder > a ? l.sortOrder : a);
      final l = RevenueLine(id: 'demo-line-${++_lineSeq}', kind: kind, name: n, bucket: bucket, sortOrder: top + 10, active: active, feeRate: rate);
      list.add(l);
      return l.id;
    }
    final i = list.indexWhere((l) => l.id == id);
    if (i < 0) throw Exception('message: 找不到這個收款方式或營收分類');
    final old = list[i];
    if (old.kind != kind) throw Exception('message: REVENUE_LINE_KIND：收款方式、營收分類不能互換');
    // 一般收款 ↔ 外送平台：都算在一般那一格，用過也可以換（同資料庫 0237）
    const cashLike = ['cash', 'delivery'];
    if (bucket != old.bucket && _lineUsed(storeId, id) && !(cashLike.contains(bucket) && cashLike.contains(old.bucket))) {
      throw Exception('message: REVENUE_LINE_BUCKET_USED：已經有營收用到，不能改算在哪一格（成本率會跟著變）；可以停用後新增一個');
    }
    if (old.active && !active && !list.any((l) => l.kind == kind && l.active && l.id != id)) {
      throw Exception('message: REVENUE_LINE_LAST：使用中的收款方式、營收分類各至少要留一個');
    }
    list[i] = old.copyWith(name: n, bucket: bucket, active: active, feeRate: () => rate);
    return id;
  }

  // ---------------- 客人先付的訂金（同資料庫 0370；示範：人名、金額都是虛構的） ----------------
  final _deposits = <String, List<GuestDeposit>>{};
  final _depositRequest = <String, String>{}; // 那次送出的代號 → 存成哪一筆
  List<GuestDeposit> _depositList(String storeId) => _deposits.putIfAbsent(storeId, () {
        if (!isSampleStore(storeId) || storeId != 'yc') return [];
        final t = bizToday();
        DateTime d(int n) => DateTime(t.year, t.month, t.day + n);
        return [
          GuestDeposit(id: 'dep1', receivedOn: d(-6), eventOn: d(5), customer: '陳小姐 生日包場', amount: 6000, method: 'transfer', updatedAtRaw: 'a'),
          GuestDeposit(id: 'dep2', receivedOn: d(-9), eventOn: d(-1), customer: '林先生 8 位', amount: 2000, method: 'cash', updatedAtRaw: 'a'),
          GuestDeposit(
              id: 'dep3', receivedOn: d(-30), eventOn: d(-12), customer: '吳先生 尾牙', amount: 5000,
              method: 'transfer', status: 'applied', settledOn: d(-12), updatedAtRaw: 'a'),
        ];
      });

  @override
  Future<List<GuestDeposit>?> guestDeposits(String storeId) async =>
      !AppConfig.selfSignup || _isStaff || _isKiosk
          ? null
          : _barred('revenue', storeId) && _barred('reservations', storeId)
              ? const []
              : sortDeposits(_depositList(storeId));

  @override
  Future<void> saveGuestDeposit(String storeId, GuestDeposit d, {String? requestId}) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final list = _depositList(storeId);
    final x = GuestDeposit(
        id: d.id.isEmpty ? 'dep${_seq++}' : d.id,
        receivedOn: d.receivedOn,
        eventOn: d.eventOn,
        customer: d.customer.trim(),
        amount: d.amount,
        status: d.status,
        settledOn: d.settledOn,
        method: d.method,
        note: d.note,
        updatedAtRaw: '${_seq++}');
    if (d.id.isEmpty) {
      final again = requestId == null ? null : list.where((e) => e.id == _depositRequest[requestId]).firstOrNull;
      if (again != null) return checkDepositRetry(again, d);
      if (requestId != null) _depositRequest[requestId] = x.id;
      return list.add(x);
    }
    final i = list.indexWhere((e) => e.id == d.id);
    if (i < 0 || list[i].updatedAtRaw != d.updatedAtRaw) throw const StaleWrite('這筆訂金剛剛被改過或刪掉了');
    list[i] = x;
  }

  @override
  Future<void> deleteGuestDeposit(GuestDeposit d) async {
    _roGuard();
    for (final l in _deposits.values) {
      l.removeWhere((e) => e.id == d.id);
    }
  }

  @override
  Future<void> deleteRevenueLine(String id) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final storeId = _revLines.entries.firstWhere((e) => e.value.any((l) => l.id == id),
        orElse: () => throw Exception('message: 找不到這個收款方式或營收分類，或你沒有權限')).key;
    _lineOwnerCheck(storeId);
    final list = _linesOf(storeId);
    final l = list.firstWhere((x) => x.id == id);
    if (_lineUsed(storeId, id)) throw Exception('message: REVENUE_LINE_USED：已經有營收用到，不能刪除；不用的話請停用');
    if (l.active && !list.any((x) => x.kind == l.kind && x.active && x.id != id)) {
      throw Exception('message: REVENUE_LINE_LAST：使用中的收款方式、營收分類各至少要留一個');
    }
    list.removeWhere((x) => x.id == id);
  }

  @override
  Future<void> reorderRevenueLines(String storeId, List<String> ids) async {
    _roGuard();
    _lineOwnerCheck(storeId);
    final list = _linesOf(storeId);
    for (var i = 0; i < list.length; i++) {
      final p = ids.indexOf(list[i].id);
      if (p >= 0) list[i] = list[i].copyWith(sortOrder: (p + 1) * 10);
    }
  }

  @override
  Future<String> addPosCardLine(String storeId) async {
    _roGuard();
    _lineOwnerCheck(storeId);
    _posCardLineEnsure(storeId);
    return _linesOf(storeId)
        .firstWhere((l) => l.isPay && l.active && (l.name.contains('刷卡') || l.name.contains('信用')),
            orElse: () => throw Exception('message: REVENUE_LINE_LIMIT：加不進去：收款方式最多 20 個，先刪掉用不到的再加,'))
        .name;
  }

  @override
  Future<int> seedRevenueLines(String storeId, {String? kind}) async {
    _lineOwnerCheck(storeId);
    final list = _linesOf(storeId);
    if (list.isNotEmpty) return 0;
    if (_revList(storeId).isNotEmpty) {
      throw Exception('message: REVENUE_LINES_HAS_DATA：這家店已經有營收紀錄，營收欄位維持原本的樣子（不改舊帳）');
    }
    list.addAll(_templateLines(kind ?? _storeKinds[storeId]));
    return list.length;
  }

  @override
  Future<int> seedCostCategories(String storeId) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (_newStore?.storeId != storeId) {
      throw Exception('message: CATEGORY_EXCEL：這家店的進貨類別照日報表，不能在 App 改');
    }
    return _seedCats(storeId);
  }

  @override
  Future<String> saveCostCategory(String storeId,
      {String? code, required String name, required String costGroup, required bool inMiscRate, bool selectable = true}) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (_newStore?.storeId != storeId) {
      throw Exception('message: CATEGORY_EXCEL：這家店的進貨類別照日報表，不能在 App 改');
    }
    final list = _storeCats.putIfAbsent(storeId, () => []);
    final n = name.trim();
    if (n.isEmpty || n.length > 20) throw Exception('message: CATEGORY_NAME：類別名稱要 1～20 個字');
    if (!CostCategory.groupLabels.containsKey(costGroup)) {
      throw Exception('message: CATEGORY_GROUP：類別要算在酒水、餐食或雜項');
    }
    if (list.any((c) => c.name == n && c.code != code)) throw Exception('message: CATEGORY_TAKEN：這家店已經有同名的類別');
    if (code == null) {
      if (list.length >= 50) throw Exception('message: CATEGORY_LIMIT：一家店最多 50 個類別');
      final c = CostCategory.full('demo-c${++_catSeq}', n, _newStore?.storeName,
          costGroup: costGroup, inMiscRate: inMiscRate, selectable: selectable, storeId: storeId);
      list.add(c);
      return c.code;
    }
    final i = list.indexWhere((c) => c.code == code);
    if (i < 0) throw Exception('message: 找不到這個類別');
    final old = list[i];
    final used = _purchases.any((p) => p.categoryCode == code);
    if (used && (old.costGroup != costGroup || old.inMiscRate != inMiscRate)) {
      throw Exception('message: CATEGORY_USED：這個類別已經有進貨，不能改算在哪一類（成本率會跟著變），可以停用後新增一個');
    }
    list[i] = CostCategory.full(code, n, old.storeName,
        costGroup: costGroup, inMiscRate: inMiscRate, selectable: selectable, storeId: storeId);
    return code;
  }
  @override
  Future<List<Supplier>> suppliers(String storeId) async =>
      _barred('purchases', storeId) ? const [] : _cafeDemo(storeId) ? _cafeSuppliers : _suppliers;
  @override
  Future<List<Purchase>> recentPurchases(
    String storeId, {
    int limit = 30,
  }) async =>
      (_purchases.where((p) => _purchaseSeen(p, storeId)).toList()
            ..sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate)))
          .take(limit)
          .toList();

  @override
  Future<PurchaseExport> purchaseExport(String storeId, DateTime from, {DateTime? to}) async {
    final rows = [
      for (final p in _purchases)
        if (_purchaseSeen(p, storeId) && !p.purchaseDate.isBefore(from) && (to == null || !p.purchaseDate.isAfter(to))) p,
    ]..sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
    return PurchaseExport(rows,
        invoices: {for (final p in rows) if (_inputInvoices.contains(p.id)) p.id},
        cash: {for (final p in rows) if (demoCash[p.id] case final c? when p.paidBy == 'petty_cash') p.id: c});
  }

  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async {
    final rows = [
      for (final p in _purchases)
        if (_purchaseSeen(p, storeId) && p.purchaseDate.year == month.year && p.purchaseDate.month == month.month) p
    ]..sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
    final closing = [for (final v in _vendors[storeId] ?? const <VendorContact>[]) if (v.closeFrom != null) v];
    if (rows.every((p) => p.billMonth == null) && closing.isEmpty) return rows;
    final rules = VendorRules(_vendorRules[storeId] ?? const []);
    for (final p in rows) {
      p.billMonth = _demoBillMonth(p, closing, rules);
    }
    return rows;
  }

  /// 設了每月結到幾號的廠商，之後進的貨算下個月的帳（同資料庫 app.purchase_bill_next；ops 0370）
  static DateTime? _demoBillMonth(Purchase p, List<VendorContact> closing, VendorRules rules) {
    if (p.paidBy != 'vendor') return null;
    final name = vendorGroupName(p, rules).toLowerCase();
    final v = closing.where((v) => v.name.trim().toLowerCase() == name).firstOrNull;
    if (v == null || p.purchaseDate.isBefore(v.closeFrom!) || v.closeDay == null || p.purchaseDate.day <= v.closeDay!) return null;
    return DateTime(p.purchaseDate.year, p.purchaseDate.month + 1);
  }

  @override
  Future<List<Purchase>> billPurchases(String storeId, DateTime month) async {
    final m = DateTime(month.year, month.month);
    return [
      for (final p in await monthPurchases(storeId, m)) if (p.billMonth == null || p.billMonth == m) p,
      for (final p in await monthPurchases(storeId, DateTime(m.year, m.month - 1))) if (p.billMonth == m) p,
    ];
  }

  @override
  Future<Map<String, ({DateTime? hire, DateTime? leave})>> shiftPeopleDates(String storeId) async => {
        for (final s in await (_can('schedule', storeId) ? _staffAll(storeId) : staffDirectory(storeId)))
          if (s.hireDate != null || s.leaveDate != null) s.personId: (hire: s.hireDate, leave: s.leaveDate),
      };

  @override
  Future<Map<String, String>> reviewedVendorNames(String storeId, DateTime month) async => const {};

  @override
  Future<void> setPurchaseNextMonth(String purchaseId, bool on) async {
    _roGuard();
    for (final p in _purchases) {
      if (p.id == purchaseId) p.nextMonth = on;
    }
  }

  @override
  Future<double> purchasesShiftedIn(String storeId, DateTime month) async => _purchases
      .where((p) => _purchaseSeen(p, storeId) && p.counted && p.nextMonth && p.costMonth.year == month.year && p.costMonth.month == month.month)
      .fold<double>(0, (t, p) => t + p.amount);

  final _requestIds =
      <String, String>{}; // clientRequestId → 已建立的進貨 id（新增重送時接續用同一筆，0089 修復）
  final _purchaseMeta = <String, (DateTime, DateTime)>{}; // 進貨日、登記時間（算庫存用）
  final _items = <String, List<PurchaseItem>>{};
  final _itemNegate = <String, bool>{};

  @override
  Future<SlipReading> readSlip(String storeId, String image) async {
    // 自己開的新店：示範版不會真的讀照片，也不把範例的廠商、金額、品項填進去（試用報告 2026-12-02：
    // 範例的通寧水、琴酒、檸檬跑進新店的進貨報價，示範酒商A 6,300 元也記進帳裡）
    if (!isSampleStore(storeId) || _cafeDemo(storeId)) {
      await Future<void>.delayed(const Duration(milliseconds: 900));
      return SlipReading(
        items: const [],
        demoOnly: true,
        notes: sw('示範版不會真的讀照片。正式版拍照後會帶入廠商、日期、金額，品項的單價會存進進貨報價；這裡請照單據自己填。'),
      );
    }
    // 範例酒吧：假裝讀到一張酒商送貨單（第二行對不到庫存品項、第三行沒把握）
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    final first = _products.where((p) => !_inactive.contains(p.id)).firstOrNull;
    return SlipReading(
      vendor: '示範酒商A',
      vendorSlipNo: 'DEMO-0001',
      date: await businessDate(storeId),
      total: 6300,
      category: '酒水',
      notes: '示範版不會真的讀照片：這是固定的範例內容（示範酒商A 6,300 元），請改成你手上這張單據。',
      items: [
        PurchaseItem(
          name: first?.name ?? '琴酒 700ml',
          qty: 6,
          unit: first?.unit ?? '瓶',
          unitPrice: 650,
          source: 'ai',
          // 同正式版（0203）：辨識只「建議」對應的庫存品項，公版存好後由店員確認才加進庫存
          hintProductId: first?.id,
          hintStockQty: first == null ? null : 6,
        ),
        PurchaseItem(
          name: '通寧水 200ml',
          qty: 2,
          unit: '箱',
          unitPrice: 720,
          source: 'ai',
        ),
        PurchaseItem(
          name: '檸檬',
          qty: 3,
          unit: '斤',
          unitPrice: 120,
          source: 'ai',
          sure: false,
        ),
      ],
    );
  }

  @override
  Future<List<QuoteLine>> purchaseQuotePast(String storeId) async => const []; // 範例的進貨都是最近的

  @override
  Future<List<QuoteLine>> purchaseQuoteLines(String storeId) async {
    // 公版的正職、開關關著看不到進貨單價（0209）；「進貨與成本」關掉的店長也是
    if (_moneyLimited(storeId, 'purchases') || _closed('purchases', storeId)) return const [];
    var seed = 0;
    // fresh＝這兩天第一次進的，列在最上面的待確認；其他的當成很早就在表上
    QuoteLine q(
      String n,
      String? u,
      double price,
      int daysAgo,
      String v,
      String cat, {
      bool fresh = false,
    }) => QuoteLine(
      name: n,
      unit: u,
      unitPrice: price,
      qty: 1,
      date: _daysAgo(daysAgo),
      at: fresh ? DateTime.now() : DateTime(2026, 1, 1, 0, seed++),
      vendor: v,
      categoryCode: cat,
    );
    return [
      // 範例咖啡館有自己的報價（試用報告 2026-12-04：咖啡館的進貨報價是琴酒、Campari）
      if (!_fresh && _cafeDemo(storeId)) ...[
        q('配方咖啡豆 1kg', '包', 1200, 8, '示範咖啡豆商', 'demo-cafe-beans'),
        q('配方咖啡豆 1kg', '包', 1250, 1, '示範咖啡豆商', 'demo-cafe-beans'),
        q('鮮奶 1.86L', '瓶', 168, 2, '示範乳品行', 'demo-cafe-milk'),
        q('燕麥奶 1L', '瓶', 145, 6, '示範乳品行', 'demo-cafe-milk'),
        q('可頌', '個', 45, 3, '示範烘焙坊', 'demo-cafe-food'),
        q('外帶紙杯 12oz', '條', 210, 5, '示範包材行', 'demo-cafe-misc'),
        q('開心果醬 1kg', '罐', 680, 1, '示範烘焙坊', 'demo-cafe-food', fresh: true),
      ] else if (!_fresh) ...[
      q("Hendrick's Gin 700ml", '瓶', 1050, 20, '示範酒商A', 'yc_drink'),
      q("Hendrick's Gin 700ml", '瓶', 1080, 6, '示範酒商A', 'yc_drink'),
      q('Hendricks Gin 700ml 12人/箱', '瓶', 1080, 3, '示範酒商A', 'yc_drink'), // 寫法不同，併在同一項
      q('Bombay Sapphire', '瓶', 620, 9, '示範酒商B', 'yc_drink'),
      q('Campari', '瓶', 590, 12, '示範酒商A', 'yc_drink'),
      q('Campari', '瓶', 560, 2, '示範酒商B', 'yc_drink'),
      q('通寧水', '箱', 480, 5, '示範酒商B', 'yc_drink'),
      q('檸檬', '斤', 65, 6, '示範水果行', 'yc_food'),
      q('檸檬', '斤', 72, 1, '示範水果行', 'yc_food'),
      q('薯條', '包', 135, 4, '示範冷凍食品', 'yc_food'),
      q('垃圾袋', '包', 89, 4, '示範雜貨', 'yc_misc'),
      q('薩丁尼亞香桃木利口酒 700ml', '瓶', 880, 15, '示範酒商B', 'yc_drink'),
      q('薩丁尼亞香挑木利口酒 700ml', '瓶', 880, 1, '示範酒商B', 'yc_drink', fresh: true), // 很像，問是不是同一樣
      q('接骨木花糖漿 750ml', '瓶', 320, 1, '示範酒商A', 'yc_drink', fresh: true),
      ],
      // 新增進貨時照片讀到的（示範）
      for (final e in _items.entries)
        if (_purchaseMeta[e.key] case final m?)
          if (_cafeDemo(storeId) == _cafePurchaseIds.contains(e.key))
          for (final (i, it) in e.value.indexed)
            QuoteLine(
              name: it.name,
              unit: it.unit,
              unitPrice: it.unitPrice,
              qty: _itemNegate[e.key] == true ? -it.qty : it.qty,
              date: m.$1,
              at: m.$2,
              stocked: _stockLines['${e.key}#$i']?.$1 != null,
              stockName: _productsOf(storeId).where((p) => p.id == _stockLines['${e.key}#$i']?.$1).firstOrNull?.name,
              vendor: _purchases
                  .where((p) => p.id == e.key)
                  .firstOrNull
                  ?.supplierName,
              categoryCode:
                  _purchases
                      .where((p) => p.id == e.key)
                      .firstOrNull
                      ?.categoryCode ??
                  'yc_misc',
            ),
    ];
  }

  final _quoteEdits = <String, QuoteEdit>{};
  @override
  Future<List<QuoteEdit>> purchaseQuoteEdits(String storeId) async =>
      _closed('purchases', storeId) ? [] : _quoteEdits.values.toList();
  var _quoteVersion = 0;
  @override
  Future<Map<String, String>> savePurchaseQuoteEdits(String storeId, List<QuoteEdit> edits,
      {Map<String, String?> seen = const {}, List<String> gone = const []}) async {
    _roGuard();
    if (_isStaff) throw Exception('message: 只有老闆或店長可以修改進貨報價,');
    // 跟資料庫 purchase_quote_save 一樣：有一列跟看到的不一樣，整批不存
    if ([for (final e in edits) e.key, ...gone].any((k) => _quoteEdits[k]?.seen != seen[k])) {
      throw const StaleWrite('剛剛有人改過這一項，為了不蓋掉，這次沒有存');
    }
    gone.forEach(_quoteEdits.remove);
    final version = '${++_quoteVersion}';
    for (final e in edits) {
      _quoteEdits[e.key] = e.copyWith(seen: version);
    }
    return {for (final e in edits) e.key: version};
  }

  @override
  Future<List<PurchaseItem>> purchaseItems(String purchaseId) async => [
    for (final it in _items[purchaseId] ?? const <PurchaseItem>[])
      PurchaseItem(
        name: it.name,
        qty: it.qty,
        unit: it.unit,
        unitPrice: it.unitPrice,
        productId: it.productId,
        stockQty: it.stockQty,
        source: it.source,
      ),
  ];

  // 主檔＋品項一次存完，全部成功才算（0089 修復：原本分兩次存，中途斷線會變成帳改了、庫存沒改）；
  // 新增時同一個 clientRequestId 重送會接續用原來那筆的 id，不會重複新增、也不會被擋住（0089 修復）
  @override
  Future<String> savePurchaseWithItems({
    String? purchaseId,
    required NewPurchase purchase,
    List<PurchaseItem>? items,
    bool negate = false,
    String? expectedUpdatedAt,
    CashSource? cash,
  }) async {
    _roGuard();
    final p = purchase;
    final slip = p.vendorSlipNo?.trim();
    final number = (slip == null || slip.isEmpty) ? null : slip;
    lockGuard(p.storeId, [p.purchaseDate, if (purchaseId != null) _purchases.where((x) => x.id == purchaseId).firstOrNull?.purchaseDate]);
    // 這筆錢從哪裡來（同 ops 0366 save_purchase_with_source）：來源不能存，進貨也不存
    final source = cash == null ? null : await checkCash(p.storeId, purchaseId, cash, paidBy: p.paidBy, amount: p.amount);
    String id;
    if (purchaseId != null) {
      final i = _purchases.indexWhere((x) => x.id == purchaseId);
      final o = _purchases[i];
      _purchases[i] = Purchase(
        id: o.id,
        purchaseDate: p.purchaseDate,
        categoryCode: p.categoryCode,
        supplierName: p.vendorName ?? o.supplierName,
        vendorSlipNo: slip == null ? o.vendorSlipNo : number,
        memo: p.memo,
        amount: p.amount,
        paidBy: p.paidBy,
        reconciled: o.reconciled,
        source: o.source,
        createdBy: o.createdBy,
        nextMonth: o.nextMonth, // 改金額、備註不會把「算到下個月」拿掉（0187，Codex P2）
        noReceipt: o.noReceipt, // 沒單據、照片照舊（第四份報告 Q19）
        photoPath: o.photoPath,
      );
      id = purchaseId;
    } else {
      final existing = _requestIds[p.clientRequestId];
      if (existing != null) {
        if (_purchases.where((row) => row.id == existing).firstOrNull?.vendorSlipNo != number) {
          throw Exception('message: 單號已經不同，請重新打開這筆進貨再修改,');
        }
        id = existing;
      } else {
        if (p.amount == 0) throw Exception('message: 金額不能為 0,');
        id = 'n${_seq++}';
        _purchaseMeta[id] = (p.purchaseDate, DateTime.now());
        _purchases.add(
          Purchase(
            id: id,
            purchaseDate: p.purchaseDate,
            categoryCode: p.categoryCode,
            // 手動打的廠商名稱也要留（試用報告 2026-12-04：示範版存完廠商名稱不見；正式版存在 vendor_name）
            supplierName: [..._suppliers, ..._cafeSuppliers]
                    .where((s) => s.id == p.supplierId)
                    .map((s) => s.name)
                    .firstOrNull ??
                p.vendorName,
            vendorSlipNo: number,
            memo: p.memo,
            amount: p.amount,
            paidBy: p.paidBy,
            reconciled: false,
            source: 'app',
            // 建立者：正職能改、刪自己新增的（GPT63-04：示範版沒記，正職點自己剛建的進貨沒有修改、刪除）
            createdBy: currentUserId,
            // 勾「沒有單據可以拍」要記下來（第四份報告 Q19：示範版沒存，「沒單據」篩選找不到；正式版送 p_no_receipt）
            noReceipt: p.noReceipt && p.photoJpeg == null,
          ),
        );
        _requestIds[p.clientRequestId] = id;
        if (_cafeDemo(p.storeId)) _cafePurchaseIds.add(id);
      }
    }
    _stockSources[id] = (p.storeId, p.supplierId, (p.vendorName ?? '').trim());
    if (items != null) {
      // 同資料庫 0203：同一行的品名、數量、單位沒變，加進庫存的決定留著；換了的那一行回到待入庫
      final before = _items[id] ?? const <PurchaseItem>[];
      for (var i = 0; i < before.length; i++) {
        final n = i < items.length ? items[i] : null;
        final o = before[i];
        if (n == null || n.name.trim() != o.name.trim() || n.qty != o.qty || (n.unit ?? '') != (o.unit ?? '') ||
            negate != (_itemNegate[id] == true)) {
          _stockLines.remove('$id#$i');
        }
      }
      _items[id] = [
        for (final it in items)
          PurchaseItem(
            name: it.name,
            qty: it.qty,
            unit: it.unit,
            unitPrice: it.unitPrice,
            productId: it.productId,
            stockQty: it.stockQty,
            source: it.source,
          ),
      ];
      _itemNegate[id] = negate;
    }
    if (source != null) source.from == CashFrom.other ? demoCash.remove(id) : demoCash[id] = source;
    return id;
  }

  @override
  Future<void> addPurchasePhoto(String storeId, Purchase seen, Uint8List jpeg, {bool slipDraft = false}) async {
    _roGuard();
    lockGuard(storeId, [booksPurchase(seen.id)?.row.purchaseDate]);
    final i = _purchases.indexWhere((x) => x.id == seen.id);
    if (i < 0) throw const StaleWrite(purchasePhotoStaleText);
    final o = _purchases[i];
    if (o.photoPath != null ||
        (o.amount, o.purchaseDate, o.supplierName, o.memo, o.categoryCode, o.paidBy, o.noReceipt) !=
            (seen.amount, seen.purchaseDate, seen.supplierName, seen.memo, seen.categoryCode, seen.paidBy, seen.noReceipt)) {
      throw const StaleWrite(purchasePhotoStaleText);
    }
    _purchases[i] = Purchase(
        id: o.id, purchaseDate: o.purchaseDate, categoryCode: o.categoryCode, supplierName: o.supplierName, vendorSlipNo: o.vendorSlipNo,
        memo: o.memo, amount: o.amount, paidBy: o.paidBy, reconciled: o.reconciled, source: o.source, supersededBy: o.supersededBy,
        excelCovered: o.excelCovered, createdBy: o.createdBy, photoPath: 'demo-slip.jpg', periodMonth: o.periodMonth, nextMonth: o.nextMonth);
  }

  @override
  Future<void> deletePurchase(String purchaseId) async {
    _roGuard();
    if (booksPurchase(purchaseId) case final x?) lockGuard(x.storeId, [x.row.purchaseDate]);
    repaidGuard(purchaseId);
    demoCash.remove(purchaseId);
    return _purchases.removeWhere((x) => x.id == purchaseId);
  }

  // 進貨待確認（示範）
  late final List<PurchaseMatch> _matches = [
    PurchaseMatch(
      kind: 'pair',
      appId: 'm1',
      appDate: _daysAgo(3),
      amount: 290,
      paidBy: 'petty_cash',
      appName: '五金行 手套',
      appCategory: '雜項',
      createdName: '示範正職',
      importId: 'i1',
      importDate: _daysAgo(8),
      importName: '豆芽菜.蒜仁',
      importCategory: '餐食',
      reasons: const ['日期不同', '名稱對不上', '類別不同'],
    ),
    PurchaseMatch(
      kind: 'pair',
      appId: 'm2',
      appDate: _daysAgo(5),
      amount: 1260,
      paidBy: 'vendor',
      appName: '示範水果行',
      appCategory: '餐食',
      createdName: '示範店長',
      importId: 'i2',
      importDate: _daysAgo(4),
      importName: '示範水果行',
      importCategory: '餐食',
      reasons: const ['日期不同'],
    ),
    PurchaseMatch(
      kind: 'unmatched',
      appId: 'm3',
      appDate: _daysAgo(9),
      amount: 628,
      paidBy: 'petty_cash',
      appName: '衛生廚房用品',
      appCategory: '雜項',
      createdName: '示範正職',
      reasons: const ['日報表沒有這一筆'],
    ),
  ];
  @override
  Future<List<PurchaseMatch>> purchaseMatchQueue(String storeId) async =>
      _isStaff || _barred('purchases', storeId) ? const [] : List.of(_matches);
  @override
  Future<void> confirmPurchaseMatches(List<String> appIds) async {
    _roGuard();
    return _matches.removeWhere((m) => appIds.contains(m.appId));
  }
  @override
  Future<void> rejectPurchaseMatch(String appId) async {
    _roGuard();
    final i = _matches.indexWhere((m) => m.appId == appId);
    final m = _matches[i];
    _matches[i] = PurchaseMatch(
      kind: m.kind,
      appId: m.appId,
      appDate: m.appDate,
      amount: m.amount,
      paidBy: m.paidBy,
      appName: m.appName,
      appCategory: m.appCategory,
      createdName: m.createdName,
      importId: m.importId,
      importDate: m.importDate,
      importName: m.importName,
      importCategory: m.importCategory,
      reasons: m.reasons,
      waiting: true,
    );
  }

  @override
  Future<void> dismissUnmatchedPurchase(String appId) async {
    _roGuard();
    return _matches.removeWhere((m) => m.appId == appId);
  }


  @override
  Future<Purchase?> setReconciled(String purchaseId, bool reconciled) async {
    _roGuard();
    if (_isStaff) throw Exception('message: 只有老闆或店長可以核銷,');
    final i = _purchases.indexWhere((p) => p.id == purchaseId);
    final p = _purchases[i];
    _purchases[i] = Purchase(
      id: p.id,
      purchaseDate: p.purchaseDate,
      categoryCode: p.categoryCode,
      supplierName: p.supplierName,
      vendorSlipNo: p.vendorSlipNo,
      memo: p.memo,
      amount: p.amount,
      paidBy: p.paidBy,
      reconciled: reconciled,
      source: p.source,
      createdBy: p.createdBy, // 核銷不改建立者、沒單據、照片、算到下個月
      nextMonth: p.nextMonth,
      noReceipt: p.noReceipt,
      photoPath: p.photoPath,
    );
  }

  @override
  Future<List<Product>> products(String storeId) async => _barred('stock', storeId) && _barred('purchases', storeId)
      ? []
      : _productsOf(storeId).where((p) => !_inactive.contains(p.id)).toList();
  final _inactive = <String>{}; // 停用的品項（歷史盤點照常顯示名稱）

  @override
  Future<List<StockCount>> stockCounts(String storeId) async => _barred('stock', storeId) ? [] : [
        // 幾點盤的跟正式版一樣帶著：沒有的話「當天第幾次」照清單先後算，盤一次就全部往後跳（全店實測 2026-12-30 B06）
        for (final c in _counts.reversed)
          if (_cafeDemo(storeId) == _cafeCountIds.contains(c.id))
            StockCount(
                id: c.id, bizDate: c.bizDate, countedBy: c.countedBy, status: c.status, note: c.note, lineCount: c.lineCount, countedAt: _countedAt[c.id]),
        ..._seedCounts(storeId).map((x) => x.$1),
      ];

  /// 範例資料一開始就「之前盤過」的那幾項，也要看得到盤點紀錄（ChatGPT 驗收 ZG-06：
  /// 庫存寫 9 天前盤過，盤點紀錄卻是空的；正式資料庫的最後盤點量本來就是從盤點紀錄算的）。
  /// 同一天、同一個人盤的算一次，新的在前
  List<(StockCount, Map<String, double>)> _seedCounts(String storeId) {
    final mine = {for (final p in _productsOf(storeId)) p.id};
    final groups = <String, (DateTime, String, Map<String, double>)>{};
    for (final e in _demoLast.entries) {
      if (!mine.contains(e.key)) continue;
      final by = e.value.by ?? '';
      final k = 'seed-${e.value.date.toIso8601String().substring(0, 10)}-$by';
      groups.putIfAbsent(k, () => (e.value.date, by, <String, double>{})).$3[e.key] = e.value.qty;
    }
    final out = [
      for (final g in groups.entries)
        (
          StockCount(
              id: g.key, bizDate: g.value.$1, countedBy: g.value.$2, status: CountStatus.submitted, lineCount: g.value.$3.length,
              // 今天盤過的那筆放在打開示範版之前，之前的放晚上打烊前
              countedAt: g.value.$1.isBefore(bizToday(_openedAt))
                  ? DateTime(g.value.$1.year, g.value.$1.month, g.value.$1.day, 21, 30)
                  : _openedAt.subtract(const Duration(minutes: 40))),
          g.value.$3
        )
    ]..sort((a, b) => b.$1.bizDate.compareTo(a.$1.bizDate));
    return out;
  }

  @override
  Future<Map<String, StockLevel>> latestStock(String storeId) async {
    _deny('stock', storeId);
    // 最後盤點量＋之後加進庫存的進貨（同資料庫 stock_levels，0087／0203）
    final last = await stockLastCounts(storeId);
    final inflow = <String, double>{};
    void add(String pid, double q, (DateTime, DateTime) meta) {
      final c = last[pid];
      final after = c == null ||
          meta.$1.isAfter(c.date) ||
          (_sameDayStock(meta.$1, c.date) && meta.$2.isAfter(c.at ?? DateTime(2000)));
      if (after) inflow[pid] = (inflow[pid] ?? 0) + q;
    }

    for (final e in _items.entries) {
      final meta = _purchaseMeta[e.key];
      if (meta == null || !_purchases.any((p) => p.id == e.key)) continue;
      if (_cafeDemo(storeId) != _cafePurchaseIds.contains(e.key)) continue;
      final neg = _itemNegate[e.key] == true;
      for (final (i, it) in e.value.indexed) {
        if (it.toStock) {
          add(it.productId!, neg ? -it.stockQty!.abs() : it.stockQty!.abs(), meta);
        } else if (_stockLines['${e.key}#$i'] case (final String pid, final double q)) {
          add(pid, q, meta);
        }
      }
    }
    return {
      for (final id in {...last.keys, ...inflow.keys})
        id: StockLevel(
          (last[id]?.qty ?? 0) + (inflow[id] ?? 0),
          last[id]?.date,
          purchased: inflow[id] ?? 0,
          moved: inflow.containsKey(id),
        ),
    };
  }

  // ---------------- 進貨加進庫存、叫貨單（0203，示範） ----------------
  static bool _sameDayStock(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
  // 品項的編號＝「進貨 id#第幾行」；值＝(庫存品項 id 或 null＝不入庫存, 加幾個)
  final _stockLines = <String, (String?, double?)>{};

  final _stockSources = <String, (String, String?, String)>{};

  @override
  Future<StockReceiveHistory> stockReceiveHistory(String storeId, String purchaseId) async {
    final history = StockReceiveHistory();
    final source = _stockSources[purchaseId];
    if (source == null || source.$1 != storeId || (source.$2 == null && source.$3.isEmpty)) return history;
    for (final p in _purchases) {
      final from = _stockSources[p.id];
      if (p.id == purchaseId || from == null || from.$1 != storeId || from.$2 != source.$2 ||
          (source.$2 == null && from.$3 != source.$3)) {
        continue;
      }
      final decided = [
        for (final (i, item) in (_items[p.id] ?? const <PurchaseItem>[]).indexed)
          if (!item.toStock) if (_stockLines['${p.id}#$i'] case final d?) (item, d.$1, d.$2?.abs()),
      ];
      // 整張選「這張只記帳」的，不算每個品項都「不入庫存」（同 ops 0379）
      if (decided.every((d) => d.$2 == null)) continue;
      for (final (item, product, qty) in decided) {
        history.add(item.name, item.unit, product, qty: qty, rate: qty == null || item.qty == 0 ? null : qty / item.qty.abs());
      }
    }
    return history;
  }

  @override
  Future<List<StockReceiveLine>> stockReceiveLines(String purchaseId) async {
    final neg = _itemNegate[purchaseId] == true;
    return [
      for (final (i, it) in (_items[purchaseId] ?? const <PurchaseItem>[]).indexed)
        if (!isDiffLine(it.name) && !it.toStock)
          StockReceiveLine(
            itemId: '$purchaseId#$i',
            name: it.name,
            qty: neg ? -it.qty.abs() : it.qty.abs(),
            unit: it.unit,
            done: _stockLines.containsKey('$purchaseId#$i'),
            productId: _stockLines['$purchaseId#$i']?.$1,
            stockQty: _stockLines['$purchaseId#$i']?.$2,
          ),
    ];
  }

  @override
  Future<int> receiveStock(String purchaseId, List<StockReceiveDecision> lines) async {
    _roGuard();
    if (lines.isEmpty) throw Exception('message: 請至少確認一行,');
    final items = _items[purchaseId] ?? const <PurchaseItem>[];
    for (final l in lines) {
      final i = int.tryParse(l.itemId.split('#').last) ?? -1;
      if (!l.itemId.startsWith('$purchaseId#') || i < 0 || i >= items.length) {
        throw Exception('message: 找不到這一行品項，請重新整理,');
      }
      if (l.productId != null && (l.qty == null || l.qty == 0)) throw Exception('message: 加進庫存的數量不能是 0,');
    }
    for (final l in lines) {
      _stockLines[l.itemId] = (l.productId, l.productId == null ? null : l.qty);
    }
    return lines.length;
  }

  // 畫面預覽：網址加 &receive=1，待入庫就有一張單，入庫頁每一種樣子都看得到
  late final Future<void> _receiveSeed = Uri.base.queryParameters['receive'] == '1' ? demoSeedReceive() : Future.value();
  Future<void> demoSeedReceive() async {
    for (final (name, unit) in const [('Tanqueray', '瓶'), ('君度橙酒 COINTREAU 700ML', '瓶'), ('白桃果汁', '瓶'), ('通寧水 200ml', '罐')]) {
      await saveProduct('yc', Product('', name, '酒水', unit));
    }
    final ids = {for (final p in await products('yc')) p.name: p.id};
    Future<String> buy(int daysAgo, List<(String, double, String)> items) => savePurchaseWithItems(
          purchase: NewPurchase(
              storeId: 'yc', purchaseDate: _daysAgo(daysAgo), categoryCode: 'yc_drink', vendorName: '示範酒商D',
              amount: items.fold(0, (t, x) => t + x.$2 * 500), paidBy: 'vendor', clientRequestId: 'demo-receive-$daysAgo'),
          items: [for (final (name, qty, unit) in items) PurchaseItem(name: name, qty: qty, unit: unit, unitPrice: 500, source: 'ai')],
        );
    final last = await buy(9, const [("Hendrick's Gin", 2, '瓶'), ('Campari 12入/箱', 3, '瓶'), ('通寧水 200ml', 1, '箱'), ('宅配運費', 1, '式')]);
    await receiveStock(last, [
      StockReceiveDecision('$last#0', ids["Hendrick's Gin"], 2),
      StockReceiveDecision('$last#1', ids['Campari'], 3),
      StockReceiveDecision('$last#2', ids['通寧水 200ml'], 24),
      StockReceiveDecision('$last#3', null, null),
    ]);
    await buy(1, const [
      ("Hendrick's Gin", 2, '瓶'), ('Campari 12人/箱', 2, '瓶'), ('通寧水 200ml', 2, '箱'), ('君度橙酒 COINTREAU', 1, '瓶'),
      ('Tanqueray Ten', 1, '瓶'), ('勒薩多-杏桃 LUXARDO APRICOT', 1, '瓶'), ('(B)六號日本琴酒 ROKU 700ML 6人/', 1, '瓶'),
      ('白桃汁', 6, '瓶'), ('宅配運費', 1, '式'),
    ]);
  }

  @override
  Future<List<PendingStockPurchase>> pendingStockPurchases(String storeId, DateTime since) async {
    await _receiveSeed;
    final out = <PendingStockPurchase>[];
    for (final e in _items.entries) {
      final meta = _purchaseMeta[e.key];
      final p = _purchases.where((x) => x.id == e.key).firstOrNull;
      if (meta == null || p == null || meta.$1.isBefore(DateTime(since.year, since.month, since.day))) continue;
      if (_cafeDemo(storeId) != _cafePurchaseIds.contains(e.key)) continue;
      var n = 0;
      for (final (i, it) in e.value.indexed) {
        if (!isDiffLine(it.name) && !it.toStock && !_stockLines.containsKey('${e.key}#$i')) n++;
      }
      if (n > 0) {
        out.add(PendingStockPurchase(
          id: e.key,
          date: meta.$1,
          vendor: p.supplierName,
          categoryCode: p.categoryCode,
          amount: p.amount,
          items: n,
        ));
      }
    }
    out.sort((a, b) => b.date.compareTo(a.date));
    return out;
  }

  @override
  Future<Map<String, String>> stockOrderVendors(String storeId) async {
    _deny('stock', storeId);
    // 範例酒吧：之前跟哪家叫過（示範）；之後加進庫存的進貨照最近一次蓋過去
    final out = <String, String>{
      if (isSampleStore(storeId) && !_cafeDemo(storeId)) ...{'p1': '示範酒商A', 'p3': '示範酒商B', 'p5': '示範水果行'},
    };
    final seen = <String, (DateTime, DateTime)>{};
    for (final e in _items.entries) {
      final meta = _purchaseMeta[e.key];
      final vendor = _purchases.where((x) => x.id == e.key).firstOrNull?.supplierName;
      if (meta == null || vendor == null || vendor.trim().isEmpty) continue;
      if (_cafeDemo(storeId) != _cafePurchaseIds.contains(e.key)) continue;
      for (final (i, it) in e.value.indexed) {
        final pid = it.toStock ? it.productId : _stockLines['${e.key}#$i']?.$1;
        if (pid == null) continue;
        final prev = seen[pid];
        if (prev == null || meta.$1.isAfter(prev.$1) || (_sameDayStock(meta.$1, prev.$1) && meta.$2.isAfter(prev.$2))) {
          seen[pid] = meta;
          out[pid] = vendor;
        }
      }
    }
    return out;
  }

  final _countedAt = <String, DateTime>{};
  final _openedAt = DateTime.now();

  @override
  Future<Map<String, LastCount>> stockLastCounts(String storeId) async {
    _deny('stock', storeId);
    final out = Map.of(_demoLast);
    for (final c in _counts) {
      if (c.status != CountStatus.submitted && c.status != CountStatus.approved)
        continue;
      for (final e in (_lines[c.id] ?? {}).entries) {
        out[e.key] = LastCount(
          e.value,
          c.bizDate,
          at: _countedAt[c.id],
          by: _myName, // 建店時填的名字（試用報告 2026-12-04：盤點人寫「示範使用者」）
        );
      }
    }
    return out;
  }

  final _stockRequests = <String>{};
  @override
  Future<StockSubmitResult> submitStockCount(
    String storeId,
    Map<String, double> lines, {
    required String requestId,
    DateTime? seenAt,
  }) async {
    _roGuard();
    if (!_stockRequests.add(requestId))
      return StockSubmitResult(lines.length, repeat: true);
    final id = await createStockCount(storeId, null);
    _lines[id]!.addAll(lines);
    await setCountStatus(id, CountStatus.submitted);
    return StockSubmitResult(lines.length);
  }

  @override
  Future<String> saveProduct(
    String storeId,
    Product p, {
    bool setCycle = false,
  }) async {
    _roGuard();
    // 同名的停用品項：恢復那一個（與正式資料庫一致）
    final list = _productsOf(storeId); // 範例咖啡館有自己的品項
    final old = p.id.isEmpty
        ? list
              .where((x) => x.name == p.name.trim() && _inactive.contains(x.id))
              .firstOrNull
        : null;
    if (old != null) {
      _inactive.remove(old.id);
      p = Product(
        old.id,
        p.name,
        p.category,
        p.unit,
        parLevel: p.parLevel,
        countCycle: p.countCycle,
      );
    }
    final i = list.indexWhere((x) => x.id == p.id);
    final np = Product(
      p.id.isEmpty ? 'pn${_seq++}' : p.id, // 跟範例的 p1～p6 分開（新增成庫存品項時撞到 p1，0203）
      p.name,
      p.category,
      p.unit,
      parLevel: p.parLevel,
      countCycle: setCycle || i < 0 ? p.countCycle : list[i].countCycle,
    );
    if (i < 0) {
      list.add(np);
    } else {
      list[i] = np;
    }
    return np.id;
  }

  @override
  Future<void> deactivateProduct(String productId) async {
    _roGuard();
    _inactive.add(productId);
  }

  @override
  Future<String> createStockCount(String storeId, String? note) async {
    _roGuard();
    final id = 'c${_seq++}';
    if (_cafeDemo(storeId)) _cafeCountIds.add(id);
    _counts.add(
      StockCount(
        id: id,
        bizDate: await businessDate(storeId),
        countedBy: 'demo-user',
        status: CountStatus.draft,
        note: note,
        lineCount: 0,
      ),
    );
    _lines[id] = {};
    return id;
  }

  @override
  Future<List<CountLine>> countLines(String countId) async => [
    for (final e in (_lines[countId] ??
            (countId.startsWith('seed-')
                ? {for (final x in [..._seedCounts('yc'), ..._seedCounts('xc')]) if (x.$1.id == countId) ...x.$2}
                : const <String, double>{}))
        .entries)
      () {
        // 範例咖啡館的品項在另一份（Codex 審查：盤點明細找不到咖啡館的品項）
        final p = [..._products, ..._cafeProducts].firstWhere((p) => p.id == e.key);
        return CountLine(p.id, p.name, p.unit, e.value);
      }(),
  ];

  @override
  Future<void> upsertCountLine(
    String countId,
    String productId,
    double qty,
  ) async {
    _roGuard();
    final c = _counts.firstWhere((c) => c.id == countId);
    if (c.status != CountStatus.draft && c.status != CountStatus.rejected) {
      throw Exception('message: 盤點已送出或已核准，明細不能修改,');
    }
    _lines[countId]![productId] = qty;
    _replace(c, c.status);
  }

  @override
  Future<void> setCountStatus(
    String countId,
    CountStatus status, {
    String? voidReason,
  }) async {
    _roGuard();
    final c = _counts.firstWhere((c) => c.id == countId);
    if (status == CountStatus.approved && _isStaff)
      throw Exception('message: 員工不能核准盤點,');
    if (status == CountStatus.submitted) _countedAt[c.id] = DateTime.now();
    _replace(c, status);
  }

  void _replace(StockCount c, CountStatus s) {
    final i = _counts.indexOf(c);
    _counts[i] = StockCount(
      id: c.id,
      bizDate: c.bizDate,
      countedBy: c.countedBy,
      status: s,
      note: c.note,
      lineCount: _lines[c.id]?.length ?? 0,
    );
  }

  // ---------------- 訂位（示範） ----------------
  final Map<String, List<Reservation>> _demoRes = {}; // 依店家分開
  final Map<String, Map<String, dynamic>> _demoResSettings = {};
  int _demoResVersion = 0;
  @override
  Future<ReservationSettings?> reservationSettings(String storeId) async {
    final row = _resRow(storeId);
    if (row == null) return null;
    _publishBooking(storeId, row);
    return ReservationSettings.fromRow(row);
  }

  /// 訂位設定的原始一列（同資料庫 reservation_settings）；公版新店（示範）開店精靈建好之前沒有
  Map<String, dynamic>? _resRow(String storeId) =>
      storeId == _demoNewStoreId && !_demoResSettings.containsKey(storeId)
      ? null
      : {
          'store_id': storeId,
          'updated_at': '0', // 每存一次加一（B-15：帶著讀到的那一版存）
          // 兩家範例店各自一個代號（示範訂位頁靠代號分店）
          'slug': storeId == 'xc' ? 'demo-xc' : 'demo',
          'enabled': true,
          // 公版：訂位頁分頁標題跟 App 一樣叫範例店的名字（兩家店的示範照舊）
          'display_name': AppConfig.selfSignup ? (storeId == 'xc' ? _xcName : _ycName) : '示範店',
          // ops 0219：每個時段最多幾組（沒設）、公版超過 15 分鐘還沒入座標待確認（ops 0244；下面存過的設定會蓋掉）
          'max_groups_per_slot': null,
          'auto_noshow_minutes': AppConfig.selfSignup ? 15 : null,
          'web_off_on': null, // ops 0364：今天先不收網路訂位
          'web_notice_minutes': null, // ops 0365：線上訂位至少幾分鐘前
          if (storeId == _demoNewStoreId) ...{
            'first_slot': '18:00',
            'last_slot': '21:00',
            'max_party': 6,
            'days_ahead': 14,
            'same_day_cutoff': '17:00',
            'web_burst_limit': 30,
            'contact_note': null,
            'contact_note_i18n': null,
            ...?_demoResSettings[storeId],
          } else if (_cafeDemo(storeId)) ...{
          // 公版的「示範咖啡館」：白天營業，訂位時段照咖啡廳（同開店設定的咖啡廳預設）
          'first_slot': '10:00',
          'last_slot': '16:00',
          'slot_minutes': 30,
          'max_guests_per_slot': 20,
          'max_party': 6,
          'days_ahead': 7,
          'same_day_cutoff': '12:00',
          'web_burst_limit': 30,
          'contact_note': '轉角的小咖啡館，手沖和甜點都有。\n座位保留 15 分鐘，晚到請先來電。',
          'contact_note_i18n': {
            'en': 'A small café on the corner, with pour-overs and desserts.\nTables are held for 15 minutes; please call if you are running late.',
          },
          ...?_demoResSettings[storeId],
          } else ...{
          'first_slot': '19:00',
          'last_slot': '23:00',
          'slot_minutes': 30,
          'max_guests_per_slot': 20,
          'max_party': 6,
          'days_ahead': 7,
          'same_day_cutoff': '17:00',
          'web_burst_limit': 30,
          'contact_note': AppConfig.selfSignup
              ? '巷弄裡的小酒吧，調酒和小點都有。\n座位保留 15 分鐘，晚到請先來電。'
              : '城市裡有千萬個故事，隱城收藏著那些尚未說出口的片刻\n以光影為幕、調酒為引\n讓每一次相遇，都成為值得回味的電影畫面。',
          'contact_note_i18n': {
            'en': AppConfig.selfSignup
                ? 'A small bar tucked away in the lanes, with cocktails and small plates.\nTables are held for 15 minutes; please call if you are running late.'
                : 'A city holds a million stories; Hidden City keeps the moments yet to be told.\nWith light and shadow as our screen, and cocktails as our cue,\nevery encounter becomes a scene worth savoring.',
          },
          ...?_demoResSettings[storeId],
          },
        };

  // ---------------- 示範訂位頁（book/，tool/book_demo/demo.js） ----------------
  // 示範版沒有資料庫：把這家店的訂位設定、訂位頁資料寫在這個瀏覽器，訂位頁讀；客人送出的訂位訂位頁寫回來，這裡讀進訂位清單。
  // 同一個網站也開著兩家店的正式版，只留最近 4 家、不放上傳的圖片，不要占太多空間。
  static const _bookKey = 'zg_demo_booking', _bookedKey = 'zg_demo_booked';
  // 這次打開示範版的代號：寫進訂位設定，訂位頁送出的訂位帶著它，App 只讀同一次的訂位
  // （重新整理＝新的一次，之前訂的不會再跑出來；Codex 審查）
  final String _session =
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${identityHashCode(Object()).toRadixString(36)}';
  Future<void> _publishBooking(String storeId, Map<String, dynamic> row) async {
    try {
      final slug = row['slug'] as String?;
      if (slug == null) return;
      final p = _demoProfiles[storeId] ?? _defaultProfileOf(storeId);
      String? builtIn(String? f) => f != null && !f.contains('/') ? f : null; // 上傳的圖只在 App 的記憶體裡
      final settings = <String, dynamic>{
        for (final k in const [
          'enabled', 'display_name', 'address', 'phone', 'contact_note', 'contact_note_i18n', 'slot_times',
          'weekday_slot_times', 'closed_weekdays', 'max_groups_per_day', 'max_guests_per_day', 'max_party',
          'days_ahead', 'same_day_cutoff', 'large_party_size', 'max_large_groups_per_day',
          'max_groups_per_slot', 'auto_noshow_minutes', // ops 0219
          'web_off_on', // ops 0364
          'web_notice_minutes', // ops 0365
        ])
          if (row[k] != null) k: row[k],
      };
      if (settings['slot_times'] == null) {
        // 範例店只有頭尾時段：照 30 分鐘一格展開
        final f = minutesOf(hm(row['first_slot'])), l = minutesOf(hm(row['last_slot']));
        settings['slot_times'] = [
          for (var m = f; m <= l; m += 30) '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}',
        ];
      }
      final page = p == null ? <String, dynamic>{} : (_profileRow(p)..remove('sister_store_id'));
      page['logo_url'] = builtIn(page['logo_url'] as String?);
      page['hero_url'] = builtIn(page['hero_url'] as String?);
      final prefs = await SharedPreferences.getInstance();
      final all = Map<String, dynamic>.from(jsonDecode(prefs.getString(_bookKey) ?? '{}') as Map);
      all.remove(slug);
      // 特殊日期（整天不開放、改名額）：訂位頁照它算（Codex 審查）
      final special = {
        for (final d in (_demoSpecial[storeId]?.values ?? const <ReservationSpecialDay>[]))
          d.day.toIso8601String().substring(0, 10): {
            'closed': d.closed,
            'max_groups': d.maxGroups,
            'max_guests': d.maxGuests,
            'max_large': d.maxLarge,
            'closed_slots': d.closed ? const <String>[] : d.closedSlots, // ops 0365：只關幾個時段
            'note': d.note,
          },
      };
      // App 這邊的訂位（電話訂位、範例店的）也佔線上名額；現場客、匯入的不算，網路訂位訂位頁自己有（同資料庫 reservation_day_usage；Codex 審查）
      final usage = <String, List<int>>{};
      final slots = <String, Map<String, int>>{}; // 每個時段幾組（ops 0219 每個時段最多幾組）
      for (final r in _demoRes[storeId] ??= _fresh ? [] : _seedReservations(storeId)) {
        if (r.walkIn || r.importBatchId != null || r.id.startsWith('web-') || !r.active) continue;
        final d = r.date.toIso8601String().substring(0, 10);
        (usage[d] ??= []).add(r.party);
        final m = slots[d] ??= {};
        m[r.time] = (m[r.time] ?? 0) + 1;
      }
      all[slug] = {'settings': settings, 'profile': page, 'session': _session, 'special': special, 'app': usage, 'app_slots': slots};
      while (all.length > 4) {
        all.remove(all.keys.first);
      }
      await prefs.setString(_bookKey, jsonEncode(all));
    } catch (_) {} // 測試環境、瀏覽器不讓寫：訂位頁就打不開，App 照常
  }

  /// 示範訂位頁送出的訂位（同一個瀏覽器）讀進這家店的訂位清單，新的那幾筆也進「今日訂位」的動態
  final _webEvents = <String, List<AppNotification>>{};
  // 每筆網路訂位上次讀進來時客人那邊的樣子：一樣＝客人沒有新動作，不動 App 這邊（Codex 審查）
  final _webSeen = <String, String>{};
  /// 客人在訂位頁做的事進小鈴鐺，跟正式版資料庫同一套（標題、哪一天、哪一筆；
  /// 原本只有新訂位、沒寫哪一天，點了開到今天；全店實測 2026-12-30 A05）
  void _webEvent(String storeId, String title, Reservation r, String body, {DateTime? at}) {
    final list = _webEvents.putIfAbsent(storeId, () => []);
    list.add(AppNotification(
        id: 1950 + list.length,
        kind: 'reservation',
        title: title,
        body: '${r.name}・$body',
        actorName: '客人',
        refMonth: r.date,
        refId: r.id,
        createdAt: at ?? DateTime.now()));
  }

  static String _webSig(Map b) =>
      '${b['status']}|${b['party']}|${b['requested_party']}|${b['party_request_status']}|${b['moves'] ?? 0}';
  Future<void> _pullWebBookings(String storeId) async {
    final slug = _resRow(storeId)?['slug'] as String?;
    if (slug == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final list = jsonDecode(prefs.getString(_bookedKey) ?? '[]') as List;
      final res = _demoRes[storeId] ??= _fresh ? [] : _seedReservations(storeId);
      String when(Reservation x) => '${x.date.month}/${x.date.day} ${x.time}';
      for (final b in list.whereType<Map>()) {
        if (b['slug'] != slug || b['session'] != _session) continue;
        final id = 'web-${b['token']}';
        final sig = _webSig(b);
        final date = DateTime.parse(b['date'] as String);
        final party = (b['party'] as num).toInt();
        final r = Reservation(
          id: id,
          date: DateTime(date.year, date.month, date.day),
          time: b['time'] as String,
          party: party,
          name: b['name'] as String? ?? '',
          phone: b['phone'] as String? ?? '',
          email: b['email'] as String?,
          note: b['note'] as String?,
          status: b['status'] as String? ?? 'confirmed',
          source: 'web',
          ref: b['ref'] as String?,
          lang: b['lang'] as String? ?? 'zh',
          createdAt: DateTime.tryParse(b['at'] as String? ?? '')?.toLocal() ?? DateTime.now(),
          requestedParty: (b['requested_party'] as num?)?.toInt(),
          partyRequestStatus: b['party_request_status'] as String?,
        );
        final i = res.indexWhere((x) => x.id == id);
        if (i >= 0) {
          if (_webSeen[id] == sig) continue; // 客人沒有新動作
          final moved = _webSeen[id]?.split('|').last != '${b['moves'] ?? 0}'; // 客人自己改了日期、時間（ops 0365）
          _webSeen[id] = sig;
          // 客人在「我的訂位」取消、申請或撤回改人數：只改那幾欄（店家在 App 排的桌、備註、處理結果都留著）
          var cur = res[i];
          if (r.status == 'cancelled' && cur.status == 'confirmed') {
            cur = cur.copyWith(status: 'cancelled');
            _webEvent(storeId, '訂位取消', cur, '${when(cur)}・${cur.party} 位');
          }
          if (moved && cur.status == 'confirmed') {
            _webEvent(storeId, '客人改時間', r,
                '${when(cur)} → ${when(r)}・${cur.party} 位${cur.tableIds.isEmpty ? '' : '，原本排的桌要重新排'}');
            cur = cur.copyWith(date: r.date, time: r.time, tableIds: const []);
          }
          if (r.partyRequestStatus == 'pending' && r.requestedParty != null) {
            if (cur.status == 'confirmed' && (cur.partyRequestStatus != 'pending' || cur.requestedParty != r.requestedParty)) {
              _webEvent(storeId, '改人數申請', cur, '${when(cur)}・${cur.party} → ${r.requestedParty} 位，待確認');
            }
            cur = cur.copyWith(requestedParty: r.requestedParty, partyRequestStatus: 'pending');
          } else if (r.partyRequestStatus == null && cur.partyRequestStatus == 'pending') {
            cur = cur.copyWith(clearPartyRequest: true);
          }
          res[i] = cur;
          continue;
        }
        _webSeen[id] = sig;
        res.add(r);
        _webEvent(storeId, '新訂位', r, '${when(r)}・${r.party} 位', at: r.createdAt);
      }
    } catch (_) {}
  }
  @override
  Future<void> saveReservationSettings(
    String storeId,
    Map<String, dynamic> values, {
    String? expectUpdatedAt,
  }) async {
    _roGuard();
    // 同 ops 0374：店長改得到「訂位設定」那一頁的欄位；店名、地址、電話只有老闆
    if (_isStaff) throw Exception('message: 只有老闆、店長可以修改訂位設定,');
    if (_isManager && !values.keys.every(bookingSettingsNames.containsKey)) {
      throw Exception('message: 這一項只有老闆能改（訂位頁的店名、地址、電話、網址）,');
    }
    if (expectUpdatedAt != null && _resRow(storeId)?['updated_at'] != expectUpdatedAt) {
      throw const StaleWrite('訂位設定剛剛被改過，這次沒有存');
    }
    await _putResSettings(storeId, values);
  }

  Future<void> _putResSettings(String storeId, Map<String, dynamic> values) async {
    _demoResSettings.putIfAbsent(storeId, () => {}).addAll({...values, 'updated_at': '${++_demoResVersion}'});
    if (values.containsKey('closed_weekdays')) _syncHoursRow(storeId);
    await _republishBooking(storeId);
  }

  @override
  Future<int> setTodayWebOff(String storeId, bool off) async {
    _roGuard();
    await _putResSettings(storeId, {'web_off_on': off ? bizToday().toIso8601String().substring(0, 10) : null});
    return 0; // 示範版不傳通知
  }

  @override
  Future<List<Reservation>> searchReservations(String storeId, String query) async {
    if (!canSearchReservations(query) || _barred('reservations', storeId)) return const [];
    await _pullWebBookings(storeId);
    final digits = reservationSearchDigits(query);
    final name = query.trim().replaceAll(RegExp(r'\s+'), '').toLowerCase();
    bool hit(Reservation r) => digits != null
        ? phoneDigitsOf(r.phone).contains(digits)
        : r.name.replaceAll(RegExp(r'\s+'), '').toLowerCase().contains(name);
    final all = [for (final r in _demoRes[storeId] ??= _seedReservations(storeId)) if (hit(r)) r]
      ..sort((a, b) => b.date.compareTo(a.date));
    return all.take(reservationSearchMax).toList();
  }

  /// 存了訂位設定、訂位頁的樣子：馬上寫給示範訂位頁，已經打開的那一頁重新整理就看得到（Codex 審查）
  Future<void> _republishBooking(String storeId) async {
    final row = _resRow(storeId);
    if (row != null) await _publishBooking(storeId, row);
  }

  // 訂位頁的樣子（示範）：上傳的圖只留在這支手機的記憶體
  final Map<String, BookingProfile> _demoProfiles = {};
  final Map<String, Uint8List> demoBookingAssets = {};
  final _homeIcons = <String, HomeIconSettings>{};
  final _assetStores = <String, String>{};
  int _iconRevision = 0;
  int _assetSerial = 0;

  @override
  Uint8List? localBookingAsset(String? path) => demoBookingAssets[path];

  @override
  Future<HomeIconSettings> homeIconSettings(String storeId) async => _homeIcons[storeId] ?? const HomeIconSettings();

  @override
  Future<HomeIconSettings> saveHomeIcon(String storeId, {String? logoUrl, String? background, required String? version}) async {
    _roGuard();
    if (_staffAt(storeId)) throw Exception('message: 只有老闆、店長可以修改桌面圖示,');
    if (_homeIcons[storeId]?.version != version) throw const StaleWrite('桌面圖示剛被改過，請重新打開再試');
    if (logoUrl != null && (_assetStores[logoUrl] != storeId || !logoUrl.contains('/logo-'))) {
      throw Exception('message: 找不到這家店的圖示,');
    }
    return _homeIcons[storeId] = HomeIconSettings(
      logoUrl: logoUrl, background: background, version: (++_iconRevision).toString(),
    );
  }

  @override
  Future<BookingProfile?> bookingProfile(String storeId) async =>
      _demoProfiles[storeId] ?? _defaultProfileOf(storeId);
  /// 範例店一開始的訂位頁樣子；公版的「示範咖啡館」有自己的一份（抬頭、白天的營業時間），新店沒有
  static BookingProfile? _defaultProfileOf(String storeId) => storeId == _demoNewStoreId
      ? null
      : (AppConfig.selfSignup && storeId == 'xc' ? _demoCafeProfile : _demoDefaultProfile);
  static const _demoCafeProfile = BookingProfile(
    theme: 'dark',
    langs: ['zh', 'en'],
    title: {'zh': _xcName, 'en': 'Demo Café'},
    intro: {'zh': '轉角的小咖啡館', 'en': 'A small café on the corner'},
    address: {'en': 'No. 21, Demo Rd., Taipei'},
    minSpend: 150,
    minSpendText: {
      'zh': '每人一份飲品\n{amount}',
      'en': 'One drink per person.\n{amount}',
    },
    infoRows: [
      BookingInfoRow(
        label: {'zh': '營業時間', 'en': 'Hours'},
        text: {'zh': '每天 08:00～18:00', 'en': 'Daily 08:00–18:00'},
      ),
    ],
  );
  static const _demoDefaultProfile = BookingProfile(
    theme: 'dark',
    langs: ['zh', 'en'],
    title: {'zh': '示範酒吧', 'en': 'Demo Bar'},
    intro: AppConfig.selfSignup
        ? {'zh': '巷弄裡的小酒吧', 'en': 'A small bar tucked away in the lanes'}
        : {'zh': '老宅二樓的小酒吧', 'en': 'A small bar upstairs in an old house'},
    address: {'en': AppConfig.selfSignup ? 'No. 8, Demo Rd., Taipei' : '2F, No. 15, Demo Rd., Taipei'},
    minSpend: 600,
    minSpendText: {
      // 原本兩行都沒寫什麼時候，看不出是兩個都要還是擇一（第三份報告 2026-12-30 三-8）
      'zh': '平日每人一杯飲品\n週五、週六{amount}',
      'en': 'Sun–Thu: one drink per person.\nFri & Sat: {amount}',
    },
    infoRows: [
      BookingInfoRow(
        label: {'zh': '營業時間', 'en': 'Hours'},
        text: {'zh': '每天 19:00～01:00', 'en': 'Daily 19:00–01:00'},
      ),
    ],
    logoUrl: AppConfig.selfSignup ? null : 'logo-xcw.png',
    heroUrl: AppConfig.selfSignup ? null : 'hero-xcw.jpg',
    heroPos: AppConfig.selfSignup ? null : '22% 45%',
  );
  @override
  Future<void> saveBookingProfile(String storeId, BookingProfile p) async {
    _roGuard();
    if (_isStaff) throw Exception('message: 只有老闆、店長可以修改訂位頁,');
    // 同 ops 0374：中文大標、簡稱就是店名，店長不能改
    if (_isManager) {
      final cur = await bookingProfile(storeId) ?? const BookingProfile();
      String zh(Map<String, String> m) => (m['zh'] ?? '').trim();
      if (zh(p.title) != zh(cur.title) || zh(p.shortName) != zh(cur.shortName)) {
        throw Exception('message: 訂位頁上的店名只有老闆能改,');
      }
    }
    _demoProfiles[storeId] = p;
    await _republishBooking(storeId);
  }
  // 訂位網址改一次（示範，同 ops 0286）：只有老闆、只能改一次、舊網址會轉到新網址、舊代號別家不能拿
  final Map<String, String> _demoOldSlugs = {};
  @override
  Future<BookingSlugInfo> bookingSlugInfo(String storeId) async {
    if (_isManager || _staffAt(storeId)) throw Exception('message: SLUG_OWNER：只有老闆能改訂位網址,');
    final s = _resRow(storeId)?['slug'] as String?;
    final old = _demoOldSlugs[storeId];
    return BookingSlugInfo(slug: s, canChange: AppConfig.selfSignup && s != null && old == null, oldSlug: old);
  }

  @override
  Future<String> changeBookingSlug(String storeId, String slug) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (_isManager || _staffAt(storeId)) throw Exception('message: SLUG_OWNER：只有老闆能改訂位網址,');
    if (!AppConfig.selfSignup) throw Exception('message: SLUG_CLOSED：這家店的訂位網址不能自己改,');
    final v = slug.trim().toLowerCase();
    final err = slugError(v);
    if (err != null) {
      final code = reservedBookingSlugs.contains(v) ? 'ONBOARD_SLUG_RESERVED' : 'ONBOARD_SLUG_FORMAT';
      throw Exception('message: $code：$err,');
    }
    final cur = _resRow(storeId)?['slug'] as String?;
    if (cur == null) throw Exception('message: SLUG_NO_BOOKING：這家店還沒有線上訂位,');
    if (_demoOldSlugs.containsKey(storeId)) throw Exception('message: SLUG_ONCE：訂位網址只能改一次，這家店已經改過了,');
    if (v == cur) throw Exception('message: SLUG_SAME：跟現在的一樣,');
    if (_demoTakenSlugs.contains(v) || _demoOldSlugs.values.contains(v) || v == 'demo' || v == 'demo-xc') {
      throw Exception('message: ONBOARD_SLUG_TAKEN：這個訂位網址代號有人用了，請換一個,');
    }
    _demoOldSlugs[storeId] = cur;
    (_demoResSettings[storeId] ??= {})['slug'] = v;
    await _moveDemoBookingPage(cur, v);
    await _republishBooking(storeId);
    return v;
  }

  /// 示範訂位頁跟著換代號（Codex P2）：舊代號的訂位頁拿掉、記下舊 → 新（訂位頁 demo.js 的 booking_slug_resolve 讀，
  /// 打開舊網址轉到新的）；這次示範已經訂的也換成新代號（正式版的訂位跟著店走、不跟著代號，取消、改人數照樣進 App）
  static const _bookMovedKey = 'zg_demo_booking_moved';
  Future<void> _moveDemoBookingPage(String from, String to) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // 訂位頁直接寫瀏覽器（App 的快取不知道）：先重讀，不然剛送出的訂位、剛取消的會被舊的蓋掉（Codex P2）
      await prefs.reload();
      final all = Map<String, dynamic>.from(jsonDecode(prefs.getString(_bookKey) ?? '{}') as Map)..remove(from);
      await prefs.setString(_bookKey, jsonEncode(all));
      final moved = Map<String, dynamic>.from(jsonDecode(prefs.getString(_bookMovedKey) ?? '{}') as Map);
      moved[from] = to;
      await prefs.setString(_bookMovedKey, jsonEncode(moved));
      final list = jsonDecode(prefs.getString(_bookedKey) ?? '[]') as List;
      for (final b in list.whereType<Map>()) {
        if (b['slug'] == from && b['session'] == _session) b['slug'] = to;
      }
      await prefs.setString(_bookedKey, jsonEncode(list));
    } catch (_) {} // 測試環境、瀏覽器不讓寫：訂位頁就轉不過去，App 照常
  }

  final _startState = <String, Map<String, dynamic>>{};
  @override
  Future<StartTodoRemote?> startTodoState(String storeId) async {
    final days = {for (final r in _revenue[storeId] ?? const <RevenueEntry>[]) if (r.received > 0 || r.detailTotal > 0) r.bizDate}.length;
    return (state: {...?_startState[storeId]}, revenueDays: days > 7 ? 7 : days);
  }

  @override
  Future<void> setStartTodoState(String storeId, Map<String, dynamic> patch) async =>
      (_startState[storeId] ??= {}).addAll(patch);

  /// 店是什麼時候開的（新店前 7 天總覽多一張「有問題問小掌櫃」）：示範新開的店＝這次登入建的；範例店是一年前開的
  DateTime? _newStoreAt;
  @override
  Future<DateTime?> storeCreatedAt(String storeId) async {
    if (storeId == _demoNewStoreId) return _newStoreAt ??= DateTime.now();
    return DateTime.now().subtract(const Duration(days: 365));
  }

  // 開店精靈（示範）：照資料庫的規則走（只能建一次、代號格式、保留字、有人用了）
  static const _demoNewStoreId = 'demo-new';
  static const _demoTakenSlugs = {'lane-bar', 'xiaocheng'};
  int _onboardInvites = 0;
  @override
  Future<OnboardingStatus> onboardingStatus(String storeId) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final s = await reservationSettings(storeId);
    final p = await bookingProfile(storeId);
    final isNew = storeId == _demoNewStoreId;
    return OnboardingStatus(
      booking: s != null,
      slug: s?.slug,
      page:
          p != null &&
          (p.logoUrl != null ||
              p.heroUrl != null ||
              (p.intro['zh'] ?? '').isNotEmpty),
      members: !isNew || _onboardInvites > 0,
      staffing: !isNew || _staffing.isNotEmpty,
    );
  }

  @override
  Future<String> setupOnlineBooking(
    String storeId, {
    required String slug,
    required String displayName,
    String? address,
    String? phone,
    required List<String> slotTimes,
    List<int> closedWeekdays = const [],
    int? maxGroups,
    int? maxGuests,
    String? sameDayCutoff,
    int? maxParty,
    int? daysAhead,
  }) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final v = slug.trim().toLowerCase();
    if (await reservationSettings(storeId) != null) {
      throw Exception('message: ONBOARD_EXISTS：這家店已經設定過線上訂位了，請到「訂位設定」修改,');
    }
    final err = slugError(v);
    if (err != null) {
      final code = reservedBookingSlugs.contains(v)
          ? 'ONBOARD_SLUG_RESERVED'
          : 'ONBOARD_SLUG_FORMAT';
      throw Exception('message: $code：$err,');
    }
    if (_demoTakenSlugs.contains(v))
      throw Exception('message: ONBOARD_SLUG_TAKEN：這個訂位網址代號有人用了，請換一個,');
    if (displayName.trim().isEmpty)
      throw Exception('message: ONBOARD_NAME：訂位頁顯示的店名請填 1 到 40 個字,');
    final slots = normalizeSlots(slotTimes);
    if (slots.isEmpty) throw Exception('message: ONBOARD_SLOTS：至少要有一個訂位時段,');
    _demoResSettings[storeId] = {
      'slug': v,
      'display_name': displayName.trim(),
      'address': address,
      'phone': phone,
      'slot_times': slots,
      'first_slot': slots.first,
      'last_slot': slots.last,
      'closed_weekdays': ([...closedWeekdays]..sort()),
      'max_groups_per_day': maxGroups,
      'max_guests_per_day': maxGuests,
      'days_ahead': daysAhead ?? 14,
      'max_party': maxParty ?? 6,
      'same_day_cutoff': sameDayCutoff ?? suggestedSameDayCutoff(slots),
    };
    _demoProfiles.putIfAbsent(
      storeId,
      () => BookingProfile(title: {'zh': displayName.trim()}, theme: 'dark'),
    );
    return v;
  }

  // 訂位的 AI 設定助理（示範）：不連 AI，只認得幾種說法，照真的流程走（建議 → 確認套用 → 可以改回去）
  final Map<String, List<AssistRecord>> _demoAssist = {};
  Map<String, dynamic> _profileRow(BookingProfile p) => {
    'langs': [...p.langs],
    'title': {...p.title},
    'short_name': {...p.shortName},
    'intro': {...p.intro},
    'address_i18n': {...p.address},
    'directions_i18n': {...p.directions},
    'min_spend': p.minSpend,
    'min_spend_text': {...p.minSpendText},
    'info_rows': [
      for (final r in p.infoRows) {'label': r.label, 'text': r.text},
    ],
    'logo_url': p.logoUrl,
    'hero_url': p.heroUrl,
    'hero_pos': p.heroPos,
    'sister_store_id': p.sisterStoreId,
    'theme': p.theme, // 示範版一律有配色（ops 0214）；沒選＝黑金
  };
  @override
  Future<AssistReply> askBookingAssistant(
    String storeId,
    String message,
    List<AssistTurn> history,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    // GPT63B-06：剛開的店還沒有訂位頁，原本這裡 null 直接出錯（連問營業額都回程式錯誤）
    final p = await bookingProfile(storeId);
    if (p == null) return const AssistReply(reply: '這家店還沒設定線上訂位，先到「訂位」→「訂位設定」打開線上訂位。');
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    String iso(DateTime d) => d.toIso8601String().substring(0, 10);
    final changes = <Map<String, dynamic>>[];
    final parts = <String>[];
    if (RegExp(r'包場|不開放|公休|休息').hasMatch(message)) {
      final want = message.contains('日') && !message.contains('六')
          ? 7
          : message.contains('五')
          ? 5
          : 6;
      var d = today.add(const Duration(days: 1));
      while (d.weekday != want) {
        d = d.add(const Duration(days: 1));
      }
      final cur = _demoSpecial[storeId]?[iso(d)];
      final note = message.contains('包場') ? '包場' : null;
      changes.add({
        'op': 'day',
        'date': iso(d),
        'before': cur != null && cur.closed
            ? {'closed': true, 'note': cur.note}
            : null,
        'after': {'closed': true, 'note': note},
      });
      parts.add(
        '${AssistChange.dayLabel(iso(d))}改成整天不開放線上訂位${note == null ? '' : '，說明寫「$note」'}',
      );
    }
    final amount = RegExp(r'低消[^0-9]*([0-9]{2,6})').firstMatch(message);
    if (amount != null) {
      changes.add({
        'op': 'min_spend',
        'before': p.minSpend,
        'after': int.parse(amount.group(1)!),
      });
      parts.add('每人低消改成 ${amount.group(1)} 元');
    }
    if (message.contains('日文') && !p.langs.contains('ja')) {
      changes.add({
        'op': 'langs',
        'before': [...p.langs],
        'after': [
          for (final l in BookingProfile.langsAll)
            if (p.langs.contains(l) || l == 'ja') l,
        ],
      });
      changes.add({
        'op': 'text',
        'field': 'intro',
        'lang': 'ja',
        'before': p.intro['ja'],
        'after': '古い家の二階にある小さなバー',
      });
      parts.add('訂位頁加開日文，也幫你寫好日文介紹');
    }
    if (message.contains('英文') && message.contains('介紹')) {
      changes.add({
        'op': 'text',
        'field': 'intro',
        'lang': 'en',
        'before': p.intro['en'],
        'after': 'A quiet little bar upstairs in an old Taipei house',
      });
      parts.add('英文介紹改寫得更有畫面一點');
    }
    if (changes.isEmpty) {
      return const AssistReply(
        reply: '示範版只認得幾種說法，例如「這週六包場不開放」「低消改 700」「加開日文」「英文介紹改一下」。正式版可以用自己的話說。',
      );
    }
    return AssistReply(
      reply: '好，我打算：${parts.join('；')}。請看下面確認。',
      changes: [for (final c in changes) AssistChange(c)],
    );
  }

  void _demoAssistExec(
    String storeId,
    BookingProfile p,
    List<Map<String, dynamic>> changes,
  ) {
    final row = _profileRow(p);
    final days = _demoSpecial[storeId] ??= {};
    String norm(Object? v) =>
        jsonEncode(v is List ? ([...v.map((e) => '$e')]..sort()) : v);
    Object? current(Map<String, dynamic> c) => switch (c['op']) {
      'text' =>
        ((row[c['field']] as Map<String, String>)[c['lang']] ?? '').isEmpty
            ? null
            : (row[c['field']] as Map<String, String>)[c['lang']],
      'min_spend' => row['min_spend'],
      'langs' => row['langs'],
      'day' =>
        days[c['date']] == null
            ? null
            : {'closed': true, 'note': days[c['date']]!.note},
      _ => null,
    };
    // 跟正式版一樣：先全部檢查「改前」跟現在一樣，一項不對整筆不動（Codex P2）
    for (final c in changes) {
      if (norm(current(c)) != norm(c['before'])) {
        throw Exception(
          'message: BOOKING_ASSIST_STALE：設定在你按確認之前被改過了，這次沒有套用，請重新問一次,',
        );
      }
    }
    for (final c in changes) {
      switch (c['op']) {
        case 'text':
          final m = row[c['field']] as Map<String, String>;
          final a = c['after'] as String?;
          a == null || a.isEmpty
              ? m.remove(c['lang'])
              : m[c['lang'] as String] = a;
        case 'min_spend':
          row['min_spend'] = c['after'];
        case 'langs':
          row['langs'] = [for (final l in c['after'] as List) '$l'];
        case 'day':
          final a = c['after'];
          if (a == null) {
            days.remove(c['date']);
          } else {
            days[c['date'] as String] = ReservationSpecialDay(
              day: DateTime.parse(c['date'] as String),
              closed: true,
              note: (a as Map)['note'] as String?,
            );
          }
      }
    }
    _demoProfiles[storeId] = BookingProfile.fromRow(row);
  }

  @override
  Future<void> applyBookingAssist(
    String storeId,
    String request,
    List<AssistChange> changes,
  ) async {
    _roGuard();
    _demoAssistExec(storeId, (await bookingProfile(storeId))!, [
      for (final c in changes) c.raw,
    ]);
    await _republishBooking(storeId);
    (_demoAssist[storeId] ??= []).insert(
      0,
      AssistRecord(
        id: 'demo-${DateTime.now().microsecondsSinceEpoch}',
        appliedAt: DateTime.now(),
        request: request,
        changes: changes,
      ),
    );
  }

  @override
  Future<List<AssistRecord>> bookingAssistHistory(String storeId) async => [
    ...?_demoAssist[storeId],
  ];

  @override
  Future<String?> undoBookingAssist(String id) async {
    _roGuard();
    for (final e in _demoAssist.entries) {
      final i = e.value.indexWhere((r) => r.id == id);
      if (i < 0) continue;
      final r = e.value[i];
      if (r.undoneAt != null) throw Exception('message: 這筆修改已經改回去了,');
      _demoAssistExec(e.key, (await bookingProfile(e.key))!, [
        for (final c in r.changes.reversed)
          {...c.raw, 'before': c.raw['after'], 'after': c.raw['before']},
      ]);
      await _republishBooking(e.key);
      e.value[i] = AssistRecord(
        id: r.id,
        appliedAt: r.appliedAt,
        request: r.request,
        changes: r.changes,
        undoneAt: DateTime.now(),
      );
      return null;
    }
    return null;
  }
  // 排班的 AI 設定助理（示範，ops 0154）：不連 AI，只認得幾種說法，照真的流程走（建議 → 確認套用 → 可以改回去）
  final Map<String, List<AssistRecord>> _demoShiftAssist = {};
  // 掌櫃客服修正（ops 0269）：示範版照資料庫的做法，先全部比對改前，再一起改
  final Map<String, List<AssistRecord>> _demoSupportFixes = {};
  void _demoSupportFixExec(String storeId, List<Map<String, dynamic>> changes) {
    final writes = <void Function()>[];
    for (final c in changes) {
      final id = c['id'], before = c['before'], after = c['after'] as String?;
      void stale() =>
          throw Exception('message: SUPPORT_FIX_STALE：資料在你按確認之前被改過了，這次沒有修正，請重新問一次,');
      // 第 2 階段 B（ops 0271）：一天的營收整筆移到正確的那天
      if (c['op'] == 'revenue_date') {
        final from = DateTime.tryParse('$before'), to = DateTime.tryParse('$after');
        if (from == null || to == null) throw Exception('message: 日期的格式不對,');
        final today = taipeiNow();
        if (to.isAfter(DateTime(today.year, today.month, today.day))) throw Exception('message: 營收不能移到還沒到的日子,');
        if (to.difference(from).inDays.abs() > 31) throw Exception('message: 營收的日期最多只能前後移 31 天,');
        final list = _revList(storeId);
        final i = list.indexWhere((r) => r.id == id);
        if (i < 0 || !_sameDay(list[i].bizDate, from)) stale();
        final x = list[i];
        if (x.source != 'app' || x.fileImportId != null) throw Exception('message: 匯入的營收不能在這裡改日期,');
        if (list.any((r) => r.id != id && _sameDay(r.bizDate, to))) {
          throw Exception('message: 那天已經有營收了，不能把這筆移過去,');
        }
        writes.add(() => list[i] = _revOn(x, to));
        continue;
      }
      if (!AssistChange.fixCategoryNames.containsKey(after)) throw Exception('message: 大項只能是租金、人事或雜項,');
      switch ((c['op'], c['table'])) {
        case ('item_category', 'expense_items'):
          final hit = [
            for (final e in _expItems.entries)
              if (e.key.startsWith('$storeId-'))
                for (var i = 0; i < e.value.length; i++)
                  if (e.value[i].id == id) (e.value, i)
          ].firstOrNull;
          if (hit == null || hit.$1[hit.$2].category != before) stale();
          final (list, i) = hit!;
          final x = list[i];
          writes.add(() => list[i] = ExpenseItem(
              id: x.id,
              name: x.name,
              category: after!,
              amount: x.amount,
              accountId: x.accountId,
              note: x.note,
              breakevenKind: x.breakevenKind,
              payableKind: x.payableKind,
              payableDay: x.payableDay,
              payableThisMonth: x.payableThisMonth,
              inputInvoice: x.inputInvoice));
        case ('item_category', 'recurring_expense_items'):
          final list = _recurring[storeId] ?? [];
          final i = list.indexWhere((r) => r.id == id);
          if (i < 0 || list[i].category != before) stale();
          final x = list[i];
          writes.add(() => list[i] = RecurringExpenseItem(
              id: x.id,
              name: x.name,
              category: after!,
              amount: x.amount,
              amountsFrom: x.amountsFrom,
              accountId: x.accountId,
              note: x.note,
              payableKind: x.payableKind,
              payableMonths: x.payableMonths,
              payableDay: x.payableDay));
        case ('account_category', _):
          final list = _accountsOf(storeId);
          final i = list.indexWhere((a) => a.id == id);
          if (i < 0 || list[i].category != before) stale();
          final x = list[i];
          if (x.autoKind != null) throw Exception('message: 「${x.name}」是自動帶入的科目，大項不能改,');
          writes.add(() => list[i] = PlAccount(
              id: x.id, name: x.name, category: after!, autoKind: x.autoKind, sortOrder: x.sortOrder, active: x.active));
        default:
          throw Exception('message: 不能改這一項,');
      }
    }
    for (final w in writes) {
      w();
    }
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  /// 同一筆營收換一天（金額、明細都不變）
  static RevenueEntry _revOn(RevenueEntry x, DateTime d) => RevenueEntry(
      id: x.id,
      bizDate: d,
      cash: x.cash,
      creditCard: x.creditCard,
      amex: x.amex,
      deposit: x.deposit,
      guests: x.guests,
      drinks: x.drinks,
      food: x.food,
      project: x.project,
      coffee: x.coffee,
      ramen: x.ramen,
      other: x.other,
      lines: x.lines,
      note: x.note,
      source: x.source,
      fileImportId: x.fileImportId,
      gapReason: x.gapReason,
      gapPending: x.gapPending,
      cashCounted: x.cashCounted,
      cashExpected: x.cashExpected,
      posOpenCash: x.posOpenCash,
      cashSince: x.cashSince,
      cashCountedAt: x.cashCountedAt,
      deliveryFee: x.deliveryFee,
      cardOwn: x.cardOwn,
      cardFee: x.cardFee);

  @override
  Future<void> applySupportFix(String storeId, String request, List<AssistChange> changes) async {
    _roGuard();
    if (_isManager || _isStaff) throw Exception('message: 只有老闆能請小燈修正,');
    _demoSupportFixExec(storeId, [for (final c in changes) c.raw]);
    (_demoSupportFixes[storeId] ??= []).insert(
        0,
        AssistRecord(
            id: 'demo-f-${DateTime.now().microsecondsSinceEpoch}', appliedAt: DateTime.now(), request: request, changes: changes));
  }

  @override
  Future<List<AssistRecord>> supportFixHistory(String storeId) async => [...?_demoSupportFixes[storeId]];

  @override
  Future<void> undoSupportFix(String id) async {
    _roGuard();
    for (final e in _demoSupportFixes.entries) {
      final i = e.value.indexWhere((r) => r.id == id);
      if (i < 0) continue;
      final r = e.value[i];
      if (r.undoneAt != null) throw Exception('message: 這筆修正已經改回去了,');
      if (DateTime.now().difference(r.appliedAt) > const Duration(hours: 24)) {
        throw Exception('message: 修正超過 24 小時，不能在這裡改回去了；請到 App 手動改（帳務「其他支出明細」、「損益設定」或「營收」）,');
      }
      try {
        _demoSupportFixExec(e.key, [
          for (final c in r.changes.reversed) {...c.raw, 'before': c.raw['after'], 'after': c.raw['before']},
        ]);
      } catch (_) {
        throw Exception('message: SUPPORT_FIX_STALE：這筆修正之後又被改過，不能直接改回去，請到 App 手動調整,');
      }
      e.value[i] = AssistRecord(id: r.id, appliedAt: r.appliedAt, request: r.request, changes: r.changes, undoneAt: DateTime.now());
      return;
    }
    throw Exception('message: 找不到這筆修正,');
  }

  static const _demoAssistPeople = [('f0', '阿明'), ('f1', '小安'), ('f2', '阿哲'), ('p0', '小魚'), ('p1', '阿凱'), ('p2', '芳芳'), ('p3', '小白'), ('p4', '阿樂')];
  static const _wdNames = '一二三四五六日';
  @override
  Future<AssistReply> askShiftAssistant(String storeId, String message, List<AssistTurn> history) async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final changes = <Map<String, dynamic>>[];
    final parts = <String>[];
    Map<String, int>? staffRow(int w) {
      final s = _staffing[w];
      return s == null ? null : {'need': s.need, 'min_full': s.minFull};
    }

    final need = RegExp(r'要\s*([0-9]{1,2})\s*[個位]?人').firstMatch(message);
    final days = RegExp(r'週([一二三四五六日])').allMatches(message).map((m) => _wdNames.indexOf(m.group(1)!) + 1).toSet();
    if (need != null && days.isNotEmpty) {
      final n = int.parse(need.group(1)!);
      for (final w in days.toList()..sort()) {
        final b = staffRow(w);
        final full = b?['min_full'] ?? 0;
        if (b?['need'] == n) continue;
        changes.add({'op': 'staffing', 'weekday': w, 'before': b, 'after': {'need': n, 'min_full': full > n ? n : full}});
      }
      parts.add('${days.map((w) => '週${_wdNames[w - 1]}').join('、')}改成每天 $n 人');
    } else if (need != null && RegExp(r'聖誕|跨年|([0-9]{1,2})/([0-9]{1,2})').hasMatch(message)) {
      final now = DateTime.now();
      final md = RegExp(r'([0-9]{1,2})/([0-9]{1,2})').firstMatch(message);
      var d = message.contains('跨年')
          ? DateTime(now.year, 12, 31)
          : message.contains('聖誕')
              ? DateTime(now.year, 12, 25)
              : DateTime(now.year, int.parse(md!.group(1)!), int.parse(md.group(2)!));
      if (d.isBefore(DateTime(now.year, now.month, now.day))) d = DateTime(d.year + 1, d.month, d.day);
      final iso = d.toIso8601String().substring(0, 10);
      final cur = _staffDays[DateTime(d.year, d.month, d.day)];
      changes.add({'op': 'staffing_day', 'date': iso, 'before': cur == null ? null : {'need': cur}, 'after': {'need': int.parse(need.group(1)!)}});
      parts.add('${AssistChange.dayLabel(iso)}要 ${need.group(1)} 人');
    }
    final perDay = RegExp(r'同一天最多\s*([0-9]{1,2})\s*[個位]').firstMatch(message);
    if (perDay != null && int.parse(perDay.group(1)!) != _offPerDay) {
      changes.add({'op': 'setting', 'field': 'off_per_day', 'before': _offPerDay, 'after': int.parse(perDay.group(1)!)});
      parts.add('同一天最多 ${perDay.group(1)} 位正職指休');
    }
    final deadline = RegExp(r'([0-9]{1,2})\s*號前').firstMatch(message);
    if (deadline != null) {
      final v = int.parse(deadline.group(1)!);
      if (v >= 1 && v <= 28 && v != _deadline) {
        changes.add({'op': 'setting', 'field': 'request_deadline', 'before': _deadline, 'after': v});
        parts.add('每月 $v 號前填好下個月的班');
      }
    }
    final maxDays = RegExp(r'最多上\s*([0-9]{1,2})\s*天').firstMatch(message);
    if (maxDays != null) {
      for (final (id, nick) in _demoAssistPeople) {
        final full = _demoFullNames[nick];
        if (!message.contains(nick) && (full == null || !message.contains(full))) continue;
        final v = int.parse(maxDays.group(1)!);
        changes.add({'op': 'rule', 'person_id': id, 'person_name': full ?? nick, 'field': 'max_shifts', 'before': _shiftRules[id]?.maxShifts, 'after': v});
        parts.add('${full ?? nick}每月最多上 $v 天');
        break;
      }
    }
    if (changes.isEmpty) {
      return const AssistReply(
          reply: '示範版只認得幾種說法，例如「週五週六要 5 個人」「聖誕節那天要 6 個人」「同一天最多 2 位指休」「每月 25 號前填好班」「阿凱每月最多上 12 天」。正式版可以用自己的話說。');
    }
    return AssistReply(reply: '好，我打算：${parts.join('；')}。請看下面確認。', changes: [for (final c in changes) AssistChange(c)]);
  }

  void _demoShiftAssistExec(List<Map<String, dynamic>> changes) {
    Object? current(Map<String, dynamic> c) => switch (c['op']) {
          'staffing' => _staffing[c['weekday']] == null
              ? null
              : {'need': _staffing[c['weekday']]!.need, 'min_full': _staffing[c['weekday']]!.minFull},
          'staffing_day' => _staffDays[DateTime.parse(c['date'] as String)] == null
              ? null
              : {'need': _staffDays[DateTime.parse(c['date'] as String)]},
          'setting' => switch (c['field']) {
              'request_deadline' => _deadline,
              'prefer_run' => _preferRun,
              'off_per_day' => _offPerDay,
              _ => _offMonthMax,
            },
          'rule' => switch (c['field']) {
              'max_shifts' => _shiftRules[c['person_id']]?.maxShifts,
              _ => null,
            },
          _ => null,
        };
    // 跟正式版一樣：先全部檢查「改前」跟現在一樣，一項不對整筆不動
    for (final c in changes) {
      if (jsonEncode(current(c)) != jsonEncode(c['before'])) {
        throw Exception('message: SHIFT_ASSIST_STALE：設定在你按確認之前被改過了，這次沒有套用，請重新問一次,');
      }
    }
    for (final c in changes) {
      final a = c['after'];
      switch (c['op']) {
        case 'staffing':
          final w = c['weekday'] as int;
          // 照班別設人數的店只改總人數：照原本各班別的比例分（同資料庫 0191）
          final old = _staffing[w]?.marks;
          a == null
              ? _staffing.remove(w)
              : _staffing = {
                  ..._staffing,
                  w: old == null
                      ? StaffingNeed((a as Map)['need'] as int, a['min_full'] as int? ?? 0)
                      : StaffingNeed.byMarks(scaleMarkNeed(old, (a as Map)['need'] as int), a['min_full'] as int? ?? 0),
                };
        case 'staffing_day':
          final d = DateTime.parse(c['date'] as String);
          a == null ? _staffDays.remove(d) : _staffDays[d] = (a as Map)['need'] as int;
        case 'setting':
          switch (c['field']) {
            case 'request_deadline':
              _deadline = a as int;
            case 'prefer_run':
              _preferRun = a as int?;
            case 'off_per_day':
              _offPerDay = a as int?;
            default:
              _offMonthMax = a as int?;
          }
        case 'rule':
          final id = c['person_id'] as String;
          final r = _shiftRules[id] ?? ShiftRule(personId: id);
          _shiftRules[id] = ShiftRule(
              personId: id,
              planAsPart: r.planAsPart,
              markCantWork: r.markCantWork,
              monthOff: r.monthOff,
              minShifts: r.minShifts,
              maxShifts: a as int?,
              maxConsecutive: r.maxConsecutive,
              noWeekdays: r.noWeekdays,
              marks: r.marks,
              weekdayMarks: r.weekdayMarks,
              note: r.note);
      }
    }
  }

  @override
  Future<void> applyShiftAssist(String storeId, String request, List<AssistChange> changes) async {
    _roGuard();
    _demoShiftAssistExec([for (final c in changes) c.raw]);
    (_demoShiftAssist[storeId] ??= []).insert(
        0,
        AssistRecord(
            id: 'demo-s-${DateTime.now().microsecondsSinceEpoch}', appliedAt: DateTime.now(), request: request, changes: changes));
  }

  @override
  Future<List<AssistRecord>> shiftAssistHistory(String storeId) async => [...?_demoShiftAssist[storeId]];

  @override
  Future<String?> undoShiftAssist(String id) async {
    _roGuard();
    for (final e in _demoShiftAssist.entries) {
      final i = e.value.indexWhere((r) => r.id == id);
      if (i < 0) continue;
      final r = e.value[i];
      if (r.undoneAt != null) throw Exception('message: 這筆修改已經改回去了,');
      try {
        _demoShiftAssistExec([
          for (final c in r.changes.reversed) {...c.raw, 'before': c.raw['after'], 'after': c.raw['before']},
        ]);
      } catch (_) {
        throw Exception('message: SHIFT_ASSIST_STALE：這筆修改之後又被改過，不能直接改回去，請到排班條件手動調整,');
      }
      e.value[i] = AssistRecord(id: r.id, appliedAt: r.appliedAt, request: r.request, changes: r.changes, undoneAt: DateTime.now());
      return null;
    }
    return null;
  }
  // 需求單（示範）：先放兩張平台已經回覆過的，新送的狀態是「平台收到了」
  final Map<String, List<PlatformWish>> _demoWishes = {};
  List<PlatformWish> _wishesOf(String storeId) =>
      _demoWishes.putIfAbsent(storeId, () {
        final now = DateTime.now();
        return [
          PlatformWish(
            id: 'pw-2',
            title: '訂位頁可以讓客人選座位區',
            body: '客人常問能不能坐吧台，希望訂位時就能選「吧台／沙發區」。\n\n為什麼需要：現在都要打電話來問，很花時間。',
            authorName: '示範老闆',
            status: PlatformWishStatus.planned,
            reply: '收到，很多店也有一樣的需求，排進下個月的待辦。做好會再通知你。',
            createdAt: now.subtract(const Duration(days: 3)),
            repliedAt: now.subtract(const Duration(days: 1)),
            screen: '訂位',
            via: wishViaAssistant,
          ),
          PlatformWish(
            id: 'pw-1',
            // 第四份報告 Q20：原本寫「盤點可以掃條碼，已經做好了」，但 App 沒有這個功能；示範的已完成換成真的有做的
            title: '缺貨的時候可以直接叫貨',
            body: '庫存低於安全量時，希望能直接產生要傳給廠商的叫貨訊息。',
            authorName: '示範店長',
            status: PlatformWishStatus.done,
            reply: '已經做好了：庫存頁的缺貨提醒多一顆「產生叫貨單」，照最近一次進貨分廠商，複製就能貼到 LINE。',
            createdAt: now.subtract(const Duration(days: 20)),
            repliedAt: now.subtract(const Duration(days: 6)),
            screen: '進貨與庫存',
            via: wishViaAssistant,
          ),
        ];
      });
  // 店家接自己的 AI（ops 0157）：示範版不連 AI；金鑰裡有 bad 就當作無效，其餘都算測試成功
  final Map<String, StoreAiSetting> _storeAi = {};
  @override
  Future<StoreAiSetting?> storeAiSetting(String storeId) async => _storeAi[storeId];
  @override
  Future<StoreAiResult> saveStoreAi(String storeId, StoreAiProvider provider, String model, String key) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 900));
    final info = storeAiInfo(provider);
    final problem = storeAiModelProblem(model) ?? storeAiKeyProblem(key);
    if (problem != null) return StoreAiResult.fail(problem);
    if (key.contains('bad')) return StoreAiResult.fail('${info.label} 的金鑰無效或沒有權限，請到「AI → App 用我的金鑰」檢查金鑰');
    final k = key.trim();
    _storeAi[storeId] = StoreAiSetting(
      provider: provider,
      model: model.trim().replaceFirst(RegExp(r'^models/'), ''),
      keyLast4: k.substring(k.length - 4),
      verifiedAt: DateTime.now(),
    );
    return StoreAiResult.ok(last4: k.substring(k.length - 4));
  }

  @override
  Future<StoreAiResult> testStoreAi(String storeId) async {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final s = _storeAi[storeId];
    if (s == null) return const StoreAiResult.fail('這家店還沒有設定自己的 AI');
    _storeAi[storeId] = StoreAiSetting(provider: s.provider, model: s.model, keyLast4: s.keyLast4, verifiedAt: DateTime.now());
    return const StoreAiResult.ok();
  }

  @override
  Future<void> clearStoreAi(String storeId) async {
    _roGuard();
    _storeAi.remove(storeId);
  }

  // 0160：店家自己的 LINE 官方帳號（示範：token 含 bad＝LINE 說不能用；secret 全是 0＝secret 不對）
  final Map<String, StoreLineStatus> _storeLine = {};
  @override
  Future<StoreLineStatus> storeLineStatus(String storeId) async =>
      _storeLine[storeId] ??
      StoreLineStatus(connected: false, groupBound: await lineGroupBound(storeId), groupVia: await lineGroupBound(storeId) ? 'platform' : null);
  @override
  Future<StoreLineResult> saveStoreLine(String storeId, String secret, String token) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final problem = storeLineSecretProblem(secret) ?? storeLineTokenProblem(token);
    if (problem != null) return StoreLineResult.fail(problem);
    if (token.contains('bad')) {
      return const StoreLineResult.fail('LINE 的 Channel access token 無效或已經被撤銷，請到 LINE Developers 重新發一組再貼上');
    }
    final s = secret.trim(), t = token.trim();
    final secretWrong = RegExp(r'^0+$').hasMatch(s);
    const path = '/functions/v1/line-notify?k=3f9a1c0d5e7b2a4c6d8e0f1a2b3c4d5e';
    _storeLine[storeId] = StoreLineStatus(
      connected: true,
      botName: '示範小館通知',
      basicId: '@demo1234',
      secretLast4: s.substring(s.length - 4),
      tokenLast4: t.substring(t.length - 4),
      verifiedAt: secretWrong ? null : DateTime.now(),
      lastError: secretWrong ? 'Channel secret 不對，請到 LINE Developers 的 Basic settings 重新複製' : null,
      webhookPath: path,
    );
    return StoreLineResult.ok(
      verified: !secretWrong,
      webhookSet: true,
      webhookUrl: 'https://demo.supabase.co$path',
      warning: secretWrong ? 'Channel secret 不對，請到 LINE Developers 的 Basic settings 重新複製' : null,
    );
  }

  @override
  Future<StoreLineResult> testStoreLine(String storeId) async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final s = _storeLine[storeId];
    if (s == null || !s.connected) return const StoreLineResult.fail('這家店還沒有接上自己的 LINE 官方帳號');
    if (s.lastError != null) return StoreLineResult.fail(s.lastError);
    _storeLine[storeId] = StoreLineStatus(
      connected: true, botName: s.botName, basicId: s.basicId, secretLast4: s.secretLast4, tokenLast4: s.tokenLast4,
      verifiedAt: DateTime.now(), webhookPath: s.webhookPath, groupBound: s.groupBound, groupVia: s.groupVia,
    );
    return const StoreLineResult.ok();
  }

  @override
  Future<void> clearStoreLine(String storeId) async {
    _roGuard();
    _storeLine.remove(storeId);
    _lineLinksVia.remove(storeId); // 0161：解除帳號時，透過這個帳號綁的私訊一起拿掉
  }

  // ops 0209：正職看不看得到全店營收（公版的店預設關、老闆可以開；兩家店一律看得到）
  final Map<String, bool> _staffMoney = {};
  bool _staffMoneyOk(String storeId) => !AppConfig.selfSignup || (_staffMoney[storeId] ?? false);
  /// 這個人現在只看得到最近的營收、進貨（公版的正職、開關關著；同資料庫 0209）
  bool _moneyLimited(String storeId, String area) =>
      AppConfig.selfSignup && !_whole && (_fresh ? _isStaff : _staffAt(storeId)) && !_can(area, storeId);

  /// 整家店一起算（待匯款的廠商金額）：跟登入的人自己看不看得到明細無關，同資料庫的函式
  bool get _whole => Zone.current[#wholeStore] == true;
  Future<T> _asStore<T>(Future<T> Function() f) => runZoned(f, zoneValues: const {#wholeStore: true});
  DateTime get _recentDay {
    final t = bizToday();
    return DateTime(t.year, t.month, t.day - 1);
  }
  /// 正職、兼職的營收沒打開：總覽的合計看不到（兩家店的正職本來就看得到，0020）
  bool _revenueHidden(String storeId) => _isStaff && !_can('revenue', storeId);
  bool _revenueSeen(String storeId, RevenueEntry e) =>
      !_barred('revenue', storeId) && (!_moneyLimited(storeId, 'revenue') || !e.bizDate.isBefore(_recentDay));
  /// 進貨：開關關著時只看得到最近 2 天新增的、或進貨日期是昨天以後的
  bool _purchaseSeen(Purchase p, String storeId) {
    if (!_purchaseIn(p, storeId) || _barred('purchases', storeId)) return false;
    if (!_moneyLimited(storeId, 'purchases')) return true;
    final created = _purchaseMeta[p.id]?.$2;
    return !p.purchaseDate.isBefore(_recentDay) ||
        (created != null && created.isAfter(DateTime.now().subtract(const Duration(hours: 48))));
  }
  // 營業時間與公休（ops 0215，公版）：公休跟訂位設定的每週公休同一個（有訂位設定就看那邊）
  final Map<String, List<int>> _demoClosed = {};
  // 公版的兩家範例店一開始就有營業時間，跟範例訂位頁寫的一樣（掌櫃功能測試 #8：兩邊對得上）
  final Map<String, (String, String)?> _demoHours =
      AppConfig.selfSignup ? {'yc': ('19:00', '01:00'), 'xc': ('08:00', '18:00')} : {};
  final Map<String, Map<int, List<HoursPart>>> _demoHoursByDay = {}; // 每天不同（ops 0339）
  List<int> _closedOf(String storeId) {
    final row = _resRow(storeId);
    final raw = row != null ? row['closed_weekdays'] as List? : _demoClosed[storeId];
    return ([for (final x in raw ?? const []) (x as num).toInt()]..sort());
  }

  @override
  Future<StoreHours?> storeHours(String storeId) async {
    final h = _demoHours[storeId];
    return StoreHours(closed: _closedOf(storeId), open: h?.$1, close: h?.$2,
        days: h == null ? const {} : _demoHoursByDay[storeId] ?? const {}, saas: AppConfig.selfSignup);
  }

  @override
  Future<StoreHours> setStoreHours(String storeId,
      {required List<int> closed, String? open, String? close, Map<int, List<HoursPart>>? days}) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (_isStaff) throw Exception('message: 只有老闆、店長可以改營業時間與公休,');
    // ops 0253 起兩家店也能改（訂位頁手寫的營業時間那一列不動：_syncHoursRow 只在公版）
    final c = closed.toSet().toList()..sort();
    if (c.any((d) => d < 1 || d > 7)) throw Exception('message: STORE_HOURS_DAY：公休要選星期一到星期日,');
    if (c.length >= 7) throw Exception('message: STORE_HOURS_ALL_CLOSED：不能每天都公休,');
    // 每天不同（ops 0339）：公休的拿掉；每天都一樣、一段的照原本的存法；開門打烊存最早、最晚
    Map<int, List<HoursPart>>? by;
    if (days != null) {
      by = {};
      for (var d = 1; d <= 7; d++) {
        if (c.contains(d)) continue;
        final parts = [...?days[d]]..sort((a, b) => a.$1.compareTo(b.$1));
        if (parts.isEmpty) throw Exception('message: STORE_HOURS_MISSING：${weekdayName(d)}還沒填營業時間（沒有營業請設成公休）,');
        if (partsOverlap(parts)) throw Exception('message: STORE_HOURS_OVERLAP：${weekdayName(d)}的兩段時間重疊了,');
        by[d] = parts;
      }
      int end(HoursPart p) => minutesOf(p.$2) + (p.$2.compareTo(p.$1) <= 0 ? 1440 : 0);
      final all = [for (final l in by.values) ...l];
      open = ([for (final p in all) p.$1]..sort()).first;
      close = ([...all]..sort((a, b) => end(b).compareTo(end(a)))).first.$2;
      if (by.values.every((l) => l.length == 1 && l.first == all.first)) by = null;
    }
    if ((open == null) != (close == null)) throw Exception('message: STORE_HOURS_PAIR：開門、打烊時間要一起填,');
    if (open != null && open == close) throw Exception('message: STORE_HOURS_SAME：開門跟打烊不能是同一個時間,');
    final hadHours = _demoHours[storeId] != null;
    _demoClosed[storeId] = c;
    _demoHours[storeId] = open == null ? null : (open, close!);
    by == null ? _demoHoursByDay.remove(storeId) : _demoHoursByDay[storeId] = by;
    if (_resRow(storeId) != null) _demoResSettings.putIfAbsent(storeId, () => {})['closed_weekdays'] = c;
    _syncHoursRow(storeId, drop: hadHours && open == null);
    if (_resRow(storeId) != null) await _republishBooking(storeId);
    if (_posOrdersBy.containsKey(storeId)) _posPublishCall(storeId); // 示範點餐頁也照新的營業時間
    return (await storeHours(storeId))!;
  }

  /// 訂位頁「營業時間」那一列跟著營業時間與公休走（照 ops 0221；只在公版）
  void _syncHoursRow(String storeId, {bool drop = false}) {
    if (!AppConfig.selfSignup) return;
    final h = _demoHours[storeId];
    final text = h == null
        ? null
        : bookingHoursText(StoreHours(
            closed: _closedOf(storeId), open: h.$1, close: h.$2, days: _demoHoursByDay[storeId] ?? const {}));
    final p = _demoProfiles[storeId] ?? _defaultProfileOf(storeId);
    if (p == null) {
      if (text != null) _demoProfiles[storeId] = BookingProfile(infoRows: syncHoursRow(const [], text));
      return;
    }
    final rows = syncHoursRow(p.infoRows, text, drop: drop);
    if (identical(rows, p.infoRows)) return;
    _demoProfiles[storeId] = BookingProfile.fromRow({
      ...p.toRow(),
      'info_rows': [for (final r in rows) {'label': r.label, 'text': r.text}],
    });
  }

  @override
  Future<bool> staffMoneyVisible(String storeId) async => _staffMoneyOk(storeId);

  // 手機推播（0212）：示範版不會真的送通知，畫面寫清楚就好
  @override
  Future<String?> pushPublicKey() async => null;
  @override
  Future<void> pushSubscribe({required String endpoint, required String p256dh, required String auth, String? device}) async =>
      throw Exception('message: 示範版不會真的送通知,');
  @override
  Future<void> pushUnsubscribe(String endpoint) async {}
  @override
  Future<bool> pushRegistered(String endpoint) async => false;
  // 0292：示範版照登入的身分列可以選的種類（存在記憶體）
  final Map<String, bool> _pushPrefs = {};
  @override
  Future<List<PushPref>> pushPrefs() async {
    final owner = _myUid == 'demo-user';
    final mgr = owner || _myUid == 'u2';
    final kinds = [
      'published', 'changed', 'reminder', 'payslip',
      if (mgr) ...['attendance', 'digest', 'document', 'booking', 'noshow'],
      if (owner) ...['payables', 'trial'],
    ];
    return [for (final k in kinds) PushPref(k, _pushPrefs[k] ?? true)];
  }

  @override
  Future<void> pushPrefSet(String kind, bool on) async {
    _pushPrefs[kind] = on; // 自己的通知設定：只能看的時候也能改（跟資料庫一樣，不算店的資料）
  }

  // 0163：打卡設定（示範：第一家店開著打卡、其他店關著；寬限 30、補登 3）
  final Map<String, AttendanceSettings> _attSettings = {};
  @override
  Future<AttendanceSettings> attendanceSettings(String storeId) async =>
      _attSettings[storeId] ??
      AttendanceSettings(
          enabled: storeId == 'yc', graceMin: 30, canEdit: !_isStaff && !_isManager, managerPayroll: _managerPayrollOf(storeId),
          earlyBefore: storeId == 'yc' ? '16:00' : null); // 範例：早班沒排在班表上（小魚那天中午先來上早班）
  @override
  Future<void> saveAttendanceSettings(String storeId, Map<String, Object?> changes) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (_isStaff || _isManager) throw Exception('只有老闆能改打卡設定');
    var s = await attendanceSettings(storeId);
    for (final e in changes.entries) {
      final v = e.value;
      s = switch (e.key) {
        'enabled' => s.copyWith(enabled: v as bool),
        'grace_min' => s.copyWith(graceMin: v as int),
        'check_from' => s.copyWith(checkFrom: () => v == null ? null : DateTime.parse(v as String)),
        'amend_owner_after' => s.copyWith(amendOwnerAfter: () => v as int?),
        'manager_payroll' => s.copyWith(managerPayroll: v as bool),
        'early_before' => s.copyWith(earlyBefore: () => v as String?),
        _ => throw Exception('不認得的設定：${e.key}'),
      };
    }
    _attSettings[storeId] = s;
  }

  @override
  Future<List<PlatformWish>> platformWishes(String storeId) async => [
    ..._wishesOf(storeId),
  ];
  // 小燈寫的需求單（第 3 輪，示範）
  @override
  Future<String> createSupportTicket(String storeId,
      {required String kind, required String title, required String body, String? screen}) async {
    final list = _wishesOf(storeId);
    final (te, be) = validateSupportTicket(title, body);
    if (te != null || be != null) throw Exception('message: ${te ?? be},');
    if (wishesThisMonth(list, toTaipei(DateTime.now())) >= platformWishMonthlyLimit) {
      throw Exception('message: 這個月的需求單已經送滿 $platformWishMonthlyLimit 張，下個月再送,');
    }
    final id = 'pw-${++_seq}';
    list.insert(
      0,
      PlatformWish(
        id: id,
        title: title.trim(),
        body: body.trim(),
        authorName: _myName,
        status: PlatformWishStatus.received,
        createdAt: DateTime.now(),
        kind: kind,
        screen: screen,
        via: wishViaAssistant,
      ),
    );
    return id;
  }

  @override
  Future<void> notifyTicket(String storeId, String ticketId) async {}

  // 試用與帳號狀態、條款（ops 0188，示範）：只有公版那一份才有。
  // 網址 ?trial=ended 試用已經結束（只能看）、?trial=3 試用剩 3 天、?terms=1 已經有店的人也要重新同意條款。
  // 只能看的時候，新增、修改、刪除跟正式版一樣擋下（掌櫃全 10 情境重測 P0 #1：原本示範版照樣寫得進去）
  List<TermsDoc>? _termsLeft;

  /// 只能看：試用結束（?trial=ended）或申請刪除店家之後。跟正式版資料庫的守衛（ops 0188／0190／0222）同一套訊息。
  /// 照樣可以做的（正式版也放行）：需求單、小鈴鐺與交接已讀、打卡、幫員工重設密碼、付款、刪除或恢復店家、刪除帳號、同意條款、匯出
  bool get _readOnly =>
      debugReadOnly ?? (AppConfig.selfSignup && (_demoCloseUntil != null || Uri.base.queryParameters['trial'] == 'ended'));
  /// 測試用：不用網址參數、不用公版建置就能切成「只能看」
  @visibleForTesting
  static bool? debugReadOnly;
  void _roGuard() {
    if (!_readOnly) return;
    throw Exception(_demoCloseUntil != null
        ? 'message: READONLY：這家店已經申請刪除，現在只能看、匯出。要繼續用，老闆可以到「方案與付款」恢復。,'
        : 'message: READONLY：試用已經結束或還沒付款，現在只能看、不能新增或修改。到「方案與付款」付款後馬上恢復。,');
  }

  @override
  Future<SubscriptionStatus> subscriptionStatus(String storeId) async {
    if (!AppConfig.selfSignup) return SubscriptionStatus.none;
    final mine = await myMemberships();
    final m = mine.where((x) => x.storeId == storeId).firstOrNull;
    if (m == null) throw Exception('message: 你不是這家店的成員,');
    final q = Uri.base.queryParameters['trial'];
    final ended = q == 'ended';
    final days = ended ? 0 : (int.tryParse(q ?? '') ?? (storeId == 'demo-new' ? 60 : 53)).clamp(0, 60); // 試用 60 天（老闆 2026-12-10，ops 0234）
    final owners = mine.where((x) => x.role == Role.owner && !_demoClosedBranches.contains(x.storeId)).length;
    final owner = m.role == Role.owner;
    final closing = _demoCloseUntil != null;
    final trialEnds = DateTime.now().add(Duration(days: ended ? -1 : days));
    // 畫面預覽（ops 0284）：?paid=2027-01-17＝平台後台開通到那天（使用中、已付到）；?paid=lapsed＝付到 10 天前，已經過期（只能看）
    final paidQ = Uri.base.queryParameters['paid'];
    final now = DateTime.now();
    final paidDay = paidQ == 'lapsed'
        ? DateTime(now.year, now.month, now.day - 10)
        : (paidQ == null ? null : DateTime.tryParse(paidQ));
    if (paidDay != null && !closing) {
      final lapsed = !DateTime(paidDay.year, paidDay.month, paidDay.day + 1).isAfter(now);
      final since = DateTime(paidDay.year, paidDay.month, paidDay.day + 1);
      return SubscriptionStatus(
        managed: true,
        status: lapsed ? 'past_due' : 'active',
        access: !lapsed || now.difference(since).inDays < 7 ? 'full' : 'readonly',
        pastDueSince: lapsed ? since : null,
        bookingPauseAt: lapsed ? since.add(const Duration(days: 21)) : null,
        paidThrough: DateTime(paidDay.year, paidDay.month, paidDay.day),
        storeCount: owners < 1 ? 1 : owners,
        priceFirst: owner ? planFirst[1] : null,
        priceExtra: owner ? planExtraMonthly : null,
        branchClosed: _demoClosedBranches.contains(storeId),
        openStores: owners < 1 ? 1 : owners,
      );
    }
    return SubscriptionStatus(
      managed: true,
      status: closing ? 'cancelled' : 'trial',
      access: ended || closing ? 'readonly' : 'full',
      closing: closing,
      deleteAfter: _demoCloseUntil,
      trialEndsAt: trialEnds,
      daysLeft: days,
      bookingPauseAt: closing ? null : trialEnds.add(const Duration(days: 14)), // ops 0192
      storeCount: owners < 1 ? 1 : owners,
      priceFirst: owner ? planFirst[1] : null,
      priceExtra: owner ? planExtraMonthly : null,
      branchClosed: _demoClosedBranches.contains(storeId),
      openStores: owners < 1 ? 1 : owners,
    );
  }

  // 刪除店家、刪除帳號（ops 0190，示範）：只改畫面上的狀態（變成只能看、標出哪天刪），不會真的刪
  DateTime? _demoCloseUntil;

  @override
  Future<DateTime> closeOrg(String storeId, String confirmName) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final m = (await myMemberships()).where((x) => x.storeId == storeId).firstOrNull;
    if (m == null || m.role != Role.owner) throw Exception('message: CLOSE_OWNER：只有老闆能刪除店家');
    if (_demoCloseUntil != null) throw Exception('message: CLOSE_ALREADY：這家店已經申請刪除了');
    if (confirmName.trim() != m.storeName) {
      throw Exception('message: CLOSE_CONFIRM：請輸入完整的店名「${m.storeName}」，確認要刪除');
    }
    return _demoCloseUntil = DateTime.now().add(const Duration(days: 90));
  }

  // 關閉分店（ops 0240，示範）：只改狀態（標題列那條、月費），示範版不擋寫入
  final _demoClosedBranches = <String>{};

  @override
  Future<void> closeBranch(String storeId, String confirmName) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final mine = await myMemberships();
    final m = mine.where((x) => x.storeId == storeId).firstOrNull;
    if (m == null || m.role != Role.owner) throw Exception('message: BRANCH_CLOSE_OWNER：只有老闆能關閉分店');
    if (_demoCloseUntil != null) throw Exception('message: BRANCH_CLOSE_CLOSING：整個帳號已經申請刪除了');
    if (_demoClosedBranches.contains(storeId)) throw Exception('message: BRANCH_CLOSE_ALREADY：這家分店已經關閉了');
    final open = mine.where((x) => x.role == Role.owner && !_demoClosedBranches.contains(x.storeId)).length;
    if (open <= 1) {
      throw Exception('message: BRANCH_CLOSE_LAST：這是最後一家開著的店，不能只關這一家；不用了請在「方案與付款」刪除店家');
    }
    if (confirmName.trim() != m.storeName) {
      throw Exception('message: BRANCH_CLOSE_CONFIRM：請輸入完整的店名「${m.storeName}」，確認要關閉');
    }
    _demoClosedBranches.add(storeId);
  }

  @override
  Future<void> reopenBranch(String storeId) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!_demoClosedBranches.remove(storeId)) throw Exception('message: BRANCH_CLOSE_OPEN：這家分店本來就開著');
  }

  @override
  Future<void> undoCloseOrg(String storeId) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (_demoCloseUntil == null) throw Exception('message: CLOSE_NOT：這家店沒有申請刪除');
    _demoCloseUntil = null;
  }

  @override
  Future<AccountDeleteCheck> accountDeleteCheck() async {
    if (!AppConfig.selfSignup) return const AccountDeleteCheck(allowed: false);
    final owners = [for (final m in await myMemberships()) if (m.role == Role.owner) m];
    final closing = _demoCloseUntil != null;
    return AccountDeleteCheck(
      allowed: true,
      blockers: [if (!closing) for (final m in owners) (storeId: m.storeId, storeName: m.storeName, reason: 'owner')],
      closingStores: [if (closing) for (final m in owners) m.storeName],
    );
  }

  @override
  Future<void> deleteMyAccount() async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    throw const AccountDeleteError('示範版不會真的刪除帳號。正式版按下去，帳號馬上刪掉、自動登出。');
  }

  List<TermsDoc> _demoTermsFor({required bool ownerSide}) => [
        for (final (i, (title, url)) in termsLinks.indexed)
          if (ownerSide || i == 1) TermsDoc(doc: const ['terms', 'privacy', 'dpa'][i], version: 'demo', title: title, url: url),
      ];

  @override
  Future<List<TermsDoc>> termsCurrent() async => AppConfig.selfSignup ? _demoTermsFor(ownerSide: true) : const [];

  @override
  Future<List<TermsDoc>> termsPending() async {
    if (!AppConfig.selfSignup) return const [];
    if (_termsLeft == null) {
      final mine = await myMemberships();
      final ownerSide = mine.isEmpty || mine.any((x) => x.role == Role.owner);
      // 還沒有店（要開店）一定要同意；已經有店的人只在 ?terms=1 時示範「條款改版要重新同意」
      _termsLeft = mine.isEmpty || Uri.base.queryParameters.containsKey('terms') ? _demoTermsFor(ownerSide: ownerSide) : [];
    }
    return List.of(_termsLeft!);
  }

  @override
  Future<List<TermsDoc>> termsAccept(List<TermsDoc> docs) async {
    final left = await termsPending();
    for (final d in docs) {
      if (!left.any((x) => x.doc == d.doc && x.version == d.version) &&
          left.any((x) => x.doc == d.doc)) {
        throw Exception('message: TERMS_STALE：條款剛更新，請重新整理再看一次,');
      }
    }
    _termsLeft = [for (final x in left) if (!docs.any((d) => d.doc == x.doc && d.version == x.version)) x];
    return List.of(_termsLeft!);
  }

  @override
  Future<String> uploadBookingAsset(
    String storeId,
    String kind,
    Uint8List bytes,
    String contentType,
  ) async {
    _roGuard();
    final path = newBookingAssetPath(
      storeId.length == 36 ? storeId : '00000000-0000-4000-8000-000000000000',
      kind,
      contentType == 'image/png'
          ? 'png'
          : contentType == 'image/webp'
          ? 'webp'
          : 'jpg',
      salt: ++_assetSerial, // 同一毫秒連選兩張圖也不會重名
    );
    demoBookingAssets[path] = bytes;
    _assetStores[path] = storeId;
    return path;
  }

  @override
  Future<void> deleteBookingAsset(String path) async {
    _roGuard();
    if (_homeIcons.values.any((v) => v.logoUrl == path) ||
        _demoProfiles.values.any((p) => p.logoUrl == path || p.heroUrl == path)) return;
    demoBookingAssets.remove(path);
    _assetStores.remove(path);
  }
  // 訂位搬家（ops 0148）：照資料庫的規則簡單模擬
  final _demoImports = <String, List<ImportBatch>>{};
  final _demoImportReq = <String, String>{};

  ImportResult _demoImportCheck(
    String storeId,
    List<ImportRow> rows, {
    String? batchId,
  }) {
    final n = DateTime.now().subtract(Duration(minutes: bizCutoffOf(storeId)));
    final today = DateTime(n.year, n.month, n.day);
    final errors = <Map<String, dynamic>>[],
        skipped = <Map<String, dynamic>>[],
        ok = <(ImportRow, DateTime)>[];
    final seen = <String>{};
    final existing = _demoRes[storeId] ??= _seedReservations(storeId);
    String nameKey(String v) => v.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      String? msg;
      final d = DateTime.tryParse(r.date);
      if (r.date.isEmpty) {
        msg = '沒有日期';
      } else if (d == null ||
          !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(r.date)) {
        msg = '日期看不懂（請寫成 2026-12-24）';
      } else if (d.isBefore(today)) {
        msg = '日期已經過了（只能匯入今天以後的訂位）';
      } else if (d.isAfter(today.add(const Duration(days: 366)))) {
        msg = '日期超過一年以後';
      } else if (r.time.isEmpty) {
        msg = '沒有時間';
      } else if (!RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(r.time)) {
        msg = '時間看不懂（請寫成 19:30）';
      } else if ((int.tryParse(r.party) ?? 0) < 1 ||
          int.parse(r.party) > 9999) {
        msg = '人數要是 1～9999 的整數';
      } else if (r.name.trim().isEmpty) {
        msg = '沒有姓名';
      } else if (r.name.trim().length > 40) {
        msg = '姓名超過 40 個字';
      } else if (r.phone.isNotEmpty &&
          !RegExp(r'^[0-9+() -]{8,20}$').hasMatch(r.phone)) {
        msg = '電話格式不對（8～20 個數字，可以有 + ( ) - 空白）';
      } else if (r.email.isNotEmpty &&
          !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(r.email)) {
        msg = 'Email 格式不對';
      } else if (r.note.length > 200) {
        msg = '備註超過 200 個字';
      } else if (r.lang.isNotEmpty && !['zh', 'en', 'ja'].contains(r.lang)) {
        msg = '語言只能是 zh、en、ja';
      }
      if (msg != null) {
        errors.add({'row': i + 1, 'message': msg});
        continue;
      }
      final digits = phoneDigitsOf(r.phone);
      final key =
          '${r.date} ${r.time} ${digits.isNotEmpty ? 'p:$digits' : 'n:${nameKey(r.name)}'}';
      if (!seen.add(key)) {
        skipped.add({'row': i + 1, 'reason': '檔案裡前面已經有同一筆'});
        continue;
      }
      final dup = existing.any(
        (x) =>
            x.date == d &&
            x.time == r.time &&
            (x.status == 'confirmed' || x.status == 'arrived') &&
            (digits.isNotEmpty
                ? phoneDigitsOf(x.phone) == digits
                : x.phone.isEmpty && nameKey(x.name) == nameKey(r.name)),
      );
      if (dup) {
        skipped.add({'row': i + 1, 'reason': '這個時間已經有這位客人的訂位'});
        continue;
      }
      ok.add((r, d!));
    }
    if (batchId == null || errors.isNotEmpty || ok.isEmpty) {
      return ImportResult.fromJson({
        'ready': ok.length,
        'errors': errors,
        'skipped': skipped,
      }, rows);
    }
    for (final (r, d) in ok) {
      existing.add(
        Reservation(
          id: '$storeId-imp${existing.length}',
          date: d,
          time: r.time,
          party: int.parse(r.party),
          name: r.name.trim(),
          phone: r.phone,
          email: r.email.isEmpty ? null : r.email,
          note: r.note.isEmpty ? null : r.note,
          status: 'confirmed',
          source: 'app',
          createdAt: DateTime.now(),
          lang: r.lang.isEmpty ? 'zh' : r.lang,
          importBatchId: batchId,
        ),
      );
    }
    return ImportResult.fromJson({
      'batch': batchId,
      'inserted': ok.length,
      'errors': errors,
      'skipped': skipped,
    }, rows);
  }

  @override
  Future<ImportResult> previewReservationImport(
    String storeId,
    List<ImportRow> rows,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (rows.length > 2000) throw Exception('一次最多匯入 2000 筆，請分成幾個檔案');
    return _demoImportCheck(storeId, rows);
  }

  @override
  Future<ImportResult> importReservations(
    String storeId,
    List<ImportRow> rows,
    String? fileName,
    String requestId,
  ) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final prev = _demoImportReq[requestId];
    if (prev != null) {
      final b = _demoImports[storeId]!.firstWhere((x) => x.id == prev);
      return ImportResult(batchId: b.id, inserted: b.inserted, repeat: true);
    }
    final id = 'demo-batch-${DateTime.now().microsecondsSinceEpoch}';
    final res = _demoImportCheck(storeId, rows, batchId: id);
    if (res.batchId == null) return res;
    _demoImportReq[requestId] = id;
    (_demoImports[storeId] ??= []).insert(
      0,
      ImportBatch(
        id: id,
        createdAt: DateTime.now(),
        fileName: fileName,
        total: rows.length,
        inserted: res.inserted,
        skipped: res.skipped.length,
      ),
    );
    return res;
  }

  // ---------------- 營收搬家（ops 0168，示範版：照資料庫的規則在記憶體裡檢查） ----------------
  final _demoRevImports = <String, List<RevenueImportBatch>>{
    'yc': [
      RevenueImportBatch(
        id: 'demo-rev-batch-old',
        createdAt: DateTime.now().subtract(const Duration(days: 3, hours: 2)),
        fileName: '舊系統匯出_試匯.csv',
        total: 31,
        inserted: 30,
        skipped: 1,
        dateFrom: DateTime(DateTime.now().year - 1, 1, 1),
        dateTo: DateTime(DateTime.now().year - 1, 1, 31),
        undoneAt: DateTime.now().subtract(const Duration(days: 3)),
        undoneCount: 30,
        undoneKept: 0,
      ),
    ],
  };
  final _demoRevImportReq = <String, String>{};

  RevenueImportResult _demoRevCheck(String storeId, List<RevenueImportRow> rows,
      {String? batchId, bool replace = false, bool replaceImported = false}) {
    final multi = StoreFeatures.ofStore(storeId).multiLineRevenue;
    final lineSet = RevenueLineSet(_linesOf(storeId));
    final n = DateTime.now().subtract(Duration(minutes: bizCutoffOf(storeId)));
    final today = DateTime(n.year, n.month, n.day);
    final have = {for (final e in _revList(storeId)) DateTime(e.bizDate.year, e.bizDate.month, e.bizDate.day): e};
    final replaceDays = <DateTime>{}; // ops 0193：要取代的那幾天（App 手記的）
    const labels = {
      'cash': '現金', 'credit_card': '刷卡', 'amex': 'AE', 'deposit': '訂金', 'drinks_revenue': '酒水',
      'food_revenue': '餐食', 'project_amount': '專案', 'coffee_revenue': '咖啡', 'ramen_revenue': '拉麵',
    };
    final errors = <Map<String, dynamic>>[], skipped = <Map<String, dynamic>>[], warnings = <Map<String, dynamic>>[];
    final ok = <(RevenueImportRow, DateTime, Map<String, double>, int)>[];
    final seen = <DateTime>{};
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      String? msg;
      final d = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(r.date) ? DateTime.tryParse(r.date) : null;
      if (r.date.isEmpty) {
        msg = '沒有日期';
      } else if (d == null) {
        msg = '日期看不懂（請寫成 2026-10-24）';
      } else if (d.isAfter(today)) {
        msg = '日期還沒到（只能匯入今天以前的營收）';
      } else if (d.year < 2000) {
        msg = '日期太早（2000 年以後）';
      }
      final g = r.v('guests').isEmpty ? 0 : int.tryParse(r.v('guests'));
      if (msg == null && (g == null || g < 0 || g > 99999)) msg = '來客數要是 0～99999 的整數';
      final amounts = <String, double>{};
      final lineAmounts = <String, double>{};
      // ops 0185：用自己分類的店，金額在「pay:<id>」「sale:<id>」；固定欄位不收
      if (msg == null && lineSet.inUse) {
        if (labels.keys.any((k) => r.v(k).isNotEmpty && r.v(k) != '0')) {
          msg = '這家店的營收照自己的分類填，請用 App 重新下載的範本';
        }
        for (final x in r.values.entries) {
          if (msg != null || !(x.key.startsWith('pay:') || x.key.startsWith('sale:'))) continue;
          final l = lineSet.byId(x.key.substring(x.key.indexOf(':') + 1));
          if (l == null) {
            msg = '有一欄不是這家店的收款方式或營收分類，請用 App 重新下載的範本';
            break;
          }
          final v = x.value.isEmpty ? 0.0 : double.tryParse(x.value);
          if (v == null) {
            msg = '「${l.name}」看不懂（請填數字）';
          } else if (v < 0 || v > 100000000 || (v * 100).roundToDouble() != v * 100) {
            msg = '「${l.name}」要是 0～1 億、最多兩位小數';
          } else if (v != 0) {
            lineAmounts[l.id] = v;
          }
        }
        for (final k in labels.keys) {
          amounts[k] = 0;
        }
      } else if (msg == null) {
        for (final k in labels.keys) {
          final raw = r.v(k);
          final v = raw.isEmpty ? 0.0 : double.tryParse(raw);
          if (v == null) {
            msg = '${labels[k]}看不懂（請填數字）';
            break;
          }
          if (v < 0 || v > 100000000 || (v * 100).roundToDouble() != v * 100) {
            msg = '${labels[k]}要是 0～1 億、最多兩位小數';
            break;
          }
          amounts[k] = v;
        }
      }
      if (msg == null && !multi && ((amounts['coffee_revenue'] ?? 0) != 0 || (amounts['ramen_revenue'] ?? 0) != 0)) {
        msg = '這家店的營收沒有分咖啡、拉麵，請把那兩欄留空';
      }
      // 退款／折讓（同 ops 0361，只有用自己分類的店）
      if (msg == null && lineSet.inUse && r.v('refund').isNotEmpty) {
        final v = double.tryParse(r.v('refund'));
        if (v == null) {
          msg = '「退款／折讓」看不懂（請填數字）';
        } else if (v < 0 || v > 99999999 || (v * 100).roundToDouble() != v * 100) {
          msg = '「退款／折讓」要是 0～99,999,999、最多兩位小數';
        }
      }
      if (msg == null && r.v('note').length > 200) msg = '備註超過 200 個字';
      if (msg != null) {
        errors.add({'row': i + 1, 'message': msg});
        continue;
      }
      final pay = lineSet.inUse
          ? lineSet.payTotal(lineAmounts)
          : ['cash', 'credit_card', 'amex', 'deposit'].fold<double>(0, (a, k) => a + amounts[k]!);
      final lines = lineSet.inUse
          ? lineSet.saleTotal(lineAmounts)
          : ['drinks_revenue', 'food_revenue', 'project_amount', 'coffee_revenue', 'ramen_revenue']
              .fold<double>(0, (a, k) => a + amounts[k]!);
      if (pay == 0 && lines == 0 && g == 0 && (!lineSet.inUse || r.refund == 0)) {
        skipped.add({'row': i + 1, 'reason': '這天全部是 0（公休不用匯入）'});
        continue;
      }
      if (seen.contains(d)) {
        skipped.add({'row': i + 1, 'reason': '檔案裡前面已經有這一天'});
        continue;
      }
      seen.add(d!);
      final old = have[d];
      if (old != null) {
        // ops 0285：之前用檔案匯入的那天，選了「取代這幾天」就取代（日報表、點單帶入的照樣不蓋）
        final imported = old.source == 'app' && old.fileImportId != null;
        if (imported && replaceImported) {
          replaceDays.add(d);
        } else if (!replace) {
          skipped.add({'row': i + 1, 'reason': '這天已經有營收資料（不會蓋掉）', 'exists': true, if (imported) 'imported': true});
          continue;
        } else if (old.source != 'app') {
          skipped.add({'row': i + 1, 'reason': '這天的營收以日報表為準（不會蓋掉）'});
          continue;
        } else if (imported) {
          skipped.add({'row': i + 1, 'reason': '這天是之前匯入的（要換請先復原那一批）', 'imported': true});
          continue;
        } else {
          replaceDays.add(d);
        }
      }
      if (lines > 0 && lines != pay) {
        warnings.add({'row': i + 1, 'message': '營收分類合計 ${_fmtNum(lines)} 跟收款合計 ${_fmtNum(pay)} 不一樣（照樣匯入）'});
      }
      ok.add((r, d, lineSet.inUse ? lineAmounts : amounts, g!));
    }
    DateTime? from, to;
    for (final o in ok) {
      if (from == null || o.$2.isBefore(from)) from = o.$2;
      if (to == null || o.$2.isAfter(to)) to = o.$2;
    }
    if (from != null && to!.difference(from).inDays > 732) {
      errors.add({'row': 0, 'message': '檔案的日期從 ${_ymd(from)} 到 ${_ymd(to)}，一次最多 2 年，請分成幾個檔案'});
    }
    String? day(DateTime? d) => d == null ? null : _ymd(d);
    if (batchId == null || errors.isNotEmpty || ok.isEmpty) {
      return RevenueImportResult.fromJson({
        'batch': null,
        'ready': errors.isEmpty ? ok.length : 0,
        'errors': errors,
        'skipped': skipped,
        'warnings': warnings,
        'date_from': day(from),
        'date_to': day(to),
        'replace': ok.where((o) => replaceDays.contains(o.$2)).length,
      }, rows);
    }
    final list = _revList(storeId);
    final gone = <RevenueEntry>[];
    list.removeWhere((x) {
      final hit = replaceDays.contains(DateTime(x.bizDate.year, x.bizDate.month, x.bizDate.day));
      if (hit) gone.add(x);
      return hit;
    });
    if (gone.isNotEmpty) _demoRevReplaced[batchId] = gone;
    for (final o in ok) {
      final a = o.$3;
      if (lineSet.inUse) {
        list.add(RevenueEntry.withLines(
          id: 'rev${++_seq}',
          bizDate: o.$2,
          lines: a,
          set: lineSet,
          guests: o.$4,
          note: o.$1.v('note').isEmpty ? null : o.$1.v('note'),
          fileImportId: batchId,
          refund: o.$1.refund,
        ));
        continue;
      }
      list.add(RevenueEntry(
        id: 'rev${++_seq}',
        bizDate: o.$2,
        guests: o.$4,
        cash: a['cash']!,
        creditCard: a['credit_card']!,
        amex: a['amex']!,
        deposit: a['deposit']!,
        drinks: a['drinks_revenue']!,
        food: a['food_revenue']!,
        project: a['project_amount']!,
        coffee: a['coffee_revenue']!,
        ramen: a['ramen_revenue']!,
        note: o.$1.v('note').isEmpty ? null : o.$1.v('note'),
        fileImportId: batchId,
      ));
    }
    return RevenueImportResult.fromJson({
      'batch': batchId,
      'inserted': ok.length,
      if (gone.isNotEmpty) 'replaced': gone.length,
      'skipped': skipped,
      'warnings': warnings,
      'date_from': day(from),
      'date_to': day(to),
    }, rows);
  }

  static String _ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  static String _fmtNum(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';

  @override
  Future<RevenueImportResult> previewRevenueImport(String storeId, List<RevenueImportRow> rows,
      {bool replace = false, bool replaceImported = false}) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (rows.length > revenueImportMax) throw Exception('一次最多匯入 $revenueImportMax 天，請分成幾個檔案');
    return _demoRevCheck(storeId, rows, replace: replace, replaceImported: replaceImported);
  }

  final _demoRevReplaced = <String, List<RevenueEntry>>{}; // ops 0193：每一批取代掉的手記（復原時放回去）

  @override
  Future<RevenueImportResult> importRevenue(
      String storeId, List<RevenueImportRow> rows, String? fileName, String requestId,
      {bool replace = false, bool replaceImported = false, Map<String, dynamic>? expect}) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final prev = _demoRevImportReq[requestId];
    if (prev != null) {
      final b = _demoRevImports[storeId]!.firstWhere((x) => x.id == prev);
      return RevenueImportResult(batchId: b.id, inserted: b.inserted, repeat: true);
    }
    final id = 'demo-rev-batch-${DateTime.now().microsecondsSinceEpoch}';
    final res = _demoRevCheck(storeId, rows, batchId: id, replace: replace, replaceImported: replaceImported);
    if (res.batchId == null) return res;
    _demoRevImportReq[requestId] = id;
    (_demoRevImports[storeId] ??= []).insert(
      0,
      RevenueImportBatch(
        id: id,
        createdAt: DateTime.now(),
        fileName: fileName,
        total: rows.length,
        inserted: res.inserted,
        skipped: res.skipped.length,
        dateFrom: res.dateFrom!,
        dateTo: res.dateTo!,
      ),
    );
    return res;
  }

  @override
  Future<List<RevenueImportBatch>> revenueImports(String storeId) async =>
      [if (!_barred('revenue', storeId)) ...?_demoRevImports[storeId]];

  // ops 0282：匯入 POS 報表時付款方式記在哪個收款方式（示範版放在記憶體，同 revenue_pay_map／revenue_pay_map_set）
  final _demoPayMap = <String, Map<String, String>>{};

  void _payMapGuard(String storeId) {
    if (_staffAt(storeId)) throw Exception('message: 只有老闆、店長能匯入營收,');
  }

  @override
  Future<Map<String, String>> revenuePayMap(String storeId) async {
    _payMapGuard(storeId);
    return Map.of(_demoPayMap[storeId] ?? const {});
  }

  @override
  Future<Map<String, String>> saveRevenuePayMap(
      String storeId, List<({String key, String name, String? lineId})> picks) async {
    _payMapGuard(storeId);
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final pay = {for (final l in _linesOf(storeId)) if (l.kind == 'pay' && l.active) l.id};
    for (final p in picks) {
      if (p.key.isEmpty || p.key.length > 60 || p.key != p.key.toLowerCase() || RegExp(r'\s').hasMatch(p.key)) {
        throw Exception('message: 付款方式的寫法不對：${p.key},');
      }
      if (p.lineId != null && !pay.contains(p.lineId)) {
        throw Exception('message: 「${p.name}」選的不是這家店使用中的收款方式，請重新整理再選一次,');
      }
    }
    final m = _demoPayMap.putIfAbsent(storeId, () => {});
    for (final p in picks) {
      if (p.lineId == null) {
        m.remove(p.key);
      } else {
        m[p.key] = p.lineId!;
      }
    }
    return Map.of(m);
  }

  @override
  Future<(int, int, int)> undoRevenueImport(String batchId) async {
    _roGuard();
    for (final e in _demoRevImports.entries) {
      final i = e.value.indexWhere((b) => b.id == batchId);
      if (i < 0) continue;
      final b = e.value[i];
      if (b.undoneAt != null) throw Exception('這一批已經復原過了');
      // 同資料庫 0285：這一批有幾天後來被另一批「取代這幾天」換掉了，要先復原後來那一批（照順序倒回去）
      for (final r in _demoRevReplaced.entries) {
        if (r.key == batchId || !r.value.any((x) => x.fileImportId == batchId)) continue;
        final later = e.value.where((x) => x.id == r.key).firstOrNull;
        throw Exception('這一批有幾天後來被「${later?.fileName ?? '之後匯入的檔案'}」取代了，請先整批復原那一批');
      }
      final list = _revList(e.key);
      final deletedDays = <DateTime>{};
      list.removeWhere((x) {
        if (x.fileImportId != batchId) return false;
        deletedDays.add(DateTime(x.bizDate.year, x.bizDate.month, x.bizDate.day));
        return true;
      });
      final deleted = deletedDays.length;
      var restored = 0;
      for (final o in _demoRevReplaced.remove(batchId) ?? const <RevenueEntry>[]) {
        final day = DateTime(o.bizDate.year, o.bizDate.month, o.bizDate.day);
        if (!deletedDays.contains(day) || list.any((x) => x.bizDate.year == day.year && x.bizDate.month == day.month && x.bizDate.day == day.day)) continue;
        list.add(o);
        restored++;
      }
      final kept = (b.inserted - deleted).clamp(0, b.inserted);
      e.value[i] = RevenueImportBatch(
        id: b.id,
        createdAt: b.createdAt,
        fileName: b.fileName,
        total: b.total,
        inserted: b.inserted,
        skipped: b.skipped,
        dateFrom: b.dateFrom,
        dateTo: b.dateTo,
        undoneAt: DateTime.now(),
        undoneCount: deleted,
        undoneKept: kept,
      );
      return (deleted, kept, restored);
    }
    throw Exception('找不到這一批匯入，或你沒有權限');
  }

  @override
  Future<List<RevenueEntry>> allRevenueEntries(String storeId) async =>
      [for (final e in _revList(storeId)) if (_revenueSeen(storeId, e)) e]..sort((a, b) => a.bizDate.compareTo(b.bizDate));

  @override
  Future<List<ImportBatch>> reservationImports(String storeId) async => [
    if (!_barred('reservations', storeId)) ...?_demoImports[storeId],
  ];

  @override
  Future<int> undoReservationImport(String batchId) async {
    _roGuard();
    final n = DateTime.now().subtract(Duration(minutes: bizCutoffMinutes));
    final today = DateTime(n.year, n.month, n.day);
    for (final e in _demoImports.entries) {
      final i = e.value.indexWhere((b) => b.id == batchId);
      if (i < 0) continue;
      final b = e.value[i];
      if (b.undoneAt != null) throw Exception('這一批已經復原過了');
      var count = 0;
      final list = _demoRes[e.key] ?? [];
      for (var k = 0; k < list.length; k++) {
        final r = list[k];
        if (r.importBatchId == batchId &&
            r.status == 'confirmed' &&
            !r.date.isBefore(today)) {
          list[k] = r.copyWith(status: 'cancelled', hiddenAt: DateTime.now());
          count++;
        }
      }
      e.value[i] = ImportBatch(
        id: b.id,
        createdAt: b.createdAt,
        fileName: b.fileName,
        total: b.total,
        inserted: b.inserted,
        skipped: b.skipped,
        undoneAt: DateTime.now(),
        undoneCount: count,
      );
      return count;
    }
    throw Exception('找不到這一批匯入，或你沒有權限');
  }

  // ---------------- 盤點品項搬家（0167）：檢查規則同資料庫 product_import ----------------
  final _demoProductImports = <String, List<ImportBatch>>{};
  final _demoProductImportReq = <String, String>{};
  final _demoProductBatch = <String, List<String>>{}; // 批次 → 匯入的品項 id
  final _demoCosts = <String, double?>{'p1': 1380, 'p2': 920, 'p3': 760, 'p5': 8};

  String _productKey(String s) => s.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  ImportResult _demoProductCheck(String storeId, List<ProductImportRow> rows, {String? batchId}) {
    final errors = <Map<String, dynamic>>[], skipped = <Map<String, dynamic>>[];
    final ok = <ProductImportRow>[];
    final seen = <String>{};
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      final name = r.name.trim().replaceAll(RegExp(r'\s+'), ' ');
      String? msg;
      if (name.isEmpty) {
        msg = '沒有品名';
      } else if (name.length > 60) {
        msg = '品名超過 60 個字';
      } else if (r.unit.trim().isEmpty) {
        msg = '沒有單位（例：瓶、包、公斤）';
      } else if (r.unit.trim().length > 10) {
        msg = '單位超過 10 個字';
      } else if (r.category.trim().isEmpty) {
        msg = '沒有分類（例：酒水、餐食、雜項）';
      } else if (r.category.trim().length > 20) {
        msg = '分類超過 20 個字';
      } else if (r.par.isNotEmpty && double.tryParse(r.par) == null) {
        msg = '安全量要是數字';
      } else if (!const {'', '每天', '每週'}.contains(r.cycle)) {
        msg = '多久盤一次只能是「每天」「每週」或空白';
      } else if (r.cost.isNotEmpty && double.tryParse(r.cost) == null) {
        msg = '成本價要是數字';
      }
      if (msg != null) {
        errors.add({'row': i + 1, 'message': msg});
        continue;
      }
      final key = _productKey(name);
      if (!seen.add(key)) {
        skipped.add({'row': i + 1, 'reason': '檔案裡前面已經有同名的品項'});
        continue;
      }
      final same = _productsOf(storeId).where((p) => _productKey(p.name) == key).firstOrNull;
      if (same != null) {
        skipped.add({
          'row': i + 1,
          'reason': _inactive.contains(same.id)
              ? '已經有同名的品項「${same.name}」（已停用，要用請到品項管理重新啟用）'
              : same.unit != r.unit.trim()
                  ? '已經有同名的品項「${same.name}」（單位是${same.unit}）'
                  : '已經有這個品項',
        });
        continue;
      }
      ok.add(r);
    }
    if (batchId == null || errors.isNotEmpty || ok.isEmpty) {
      return productImportResult({'ready': ok.length, 'errors': errors, 'skipped': skipped}, rows);
    }
    final ids = <String>[];
    for (final r in ok) {
      final id = 'pimp${_seq++}';
      ids.add(id);
      _productsOf(storeId).add(Product(
        id,
        r.name.trim().replaceAll(RegExp(r'\s+'), ' '),
        r.category.trim(),
        r.unit.trim(),
        parLevel: r.par.isEmpty ? null : double.parse(r.par),
        countCycle: switch (r.cycle) { '每天' => 'daily', '每週' => 'weekly', _ => null },
      ));
      if (r.cost.isNotEmpty) _demoCosts[id] = double.parse(r.cost);
    }
    _demoProductBatch[batchId] = ids;
    return productImportResult({'batch': batchId, 'inserted': ok.length, 'errors': [], 'skipped': skipped}, rows);
  }

  @override
  Future<ImportResult> previewProductImport(String storeId, List<ProductImportRow> rows) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (rows.length > 2000) throw Exception('一次最多匯入 2000 筆，請分成幾個檔案');
    return _demoProductCheck(storeId, rows);
  }

  @override
  Future<ImportResult> importProducts(
      String storeId, List<ProductImportRow> rows, String? fileName, String requestId) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final prev = _demoProductImportReq[requestId];
    if (prev != null) {
      final b = _demoProductImports[storeId]!.firstWhere((x) => x.id == prev);
      return ImportResult(batchId: b.id, inserted: b.inserted, repeat: true);
    }
    final id = 'demo-pbatch-${DateTime.now().microsecondsSinceEpoch}';
    final res = _demoProductCheck(storeId, rows, batchId: id);
    if (res.batchId == null) return res;
    _demoProductImportReq[requestId] = id;
    (_demoProductImports[storeId] ??= []).insert(
        0,
        ImportBatch(
            id: id,
            createdAt: DateTime.now(),
            fileName: fileName,
            total: rows.length,
            inserted: res.inserted,
            skipped: res.skipped.length));
    return res;
  }

  @override
  Future<List<ImportBatch>> productImports(String storeId) async => [...?_demoProductImports[storeId]];

  @override
  Future<int> undoProductImport(String batchId) async {
    _roGuard();
    for (final e in _demoProductImports.entries) {
      final i = e.value.indexWhere((b) => b.id == batchId);
      if (i < 0) continue;
      final b = e.value[i];
      if (b.undoneAt != null) throw Exception('這一批已經復原過了');
      var n = 0;
      for (final id in _demoProductBatch[batchId] ?? const <String>[]) {
        if (_inactive.add(id)) n++;
      }
      e.value[i] = ImportBatch(
          id: b.id,
          createdAt: b.createdAt,
          fileName: b.fileName,
          total: b.total,
          inserted: b.inserted,
          skipped: b.skipped,
          undoneAt: DateTime.now(),
          undoneCount: n);
      return n;
    }
    throw Exception('找不到這一批');
  }

  @override
  Future<Map<String, double?>> productCosts(String storeId) async => {
        if (!_barred('purchases', storeId))
        for (final p in _productsOf(storeId))
          if (!_inactive.contains(p.id)) p.id: _demoCosts[p.id],
      };

  // ---------------- 員工名冊搬家（示範；只有公版有入口，資料只存在記憶體） ----------------
  final _demoStaffBatches = <String, List<StaffImportBatch>>{};
  final _demoStaffReq = <String, String>{};
  // 匯入的人（示範班表人員清單會接在最後）；batch＝哪一批
  final _demoStaffPeople = <({ShiftPerson p, String batch})>[];
  final _demoStaffSeeded = <String>{};

  /// 公版示範：先放一批「之前匯入過的」，匯入紀錄、班表人員看得到
  void _seedStaffImports(String storeId) {
    if (!AppConfig.selfSignup || !_demoStaffSeeded.add(storeId)) return;
    const id = 'demo-staff-batch-0';
    final at = DateTime.now().subtract(const Duration(days: 3));
    _demoStaffBatches[storeId] = [
      StaffImportBatch(id: id, createdAt: at, fileName: '舊系統員工名單.xlsx', total: 3, inserted: 2, withPay: 1, skipped: 1),
    ];
    _demoStaffPeople.addAll([
      (p: ShiftPerson(id: 'imp0', name: 'Kiki', fullName: '陳琪琪', kind: 'part', sortOrder: 20), batch: id),
      (p: ShiftPerson(id: 'imp1', name: '大頭', fullName: '李大同', sortOrder: 21), batch: id),
    ]);
    _rates['imp1'] = [PayRate(id: 'r-imp1', effectiveFrom: DateTime(at.year, at.month, 1), payType: 'monthly', amount: 31000, note: '名冊匯入')];
  }

  StaffImportResult _demoStaffCheck(String storeId, List<StaffImportRow> rows, {bool canPay = true}) {
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final errors = <StaffImportIssue>[], skipped = <StaffImportIssue>[];
    var ready = 0, readyPay = 0;
    final seen = <String, int>{};
    final existing = <String, bool>{
      // 範例店的人（自己開的新店沒有這些人）；自己加的、之前匯入的都算已經有（Codex 審查）
      if (!_fresh)
        for (final x in ['阿明', '小安', '阿哲', '小魚', '阿凱', '芳芳', '小白', '阿樂']) x: true,
      for (final x in _freshPeople) x.name: x.active,
      for (final x in _demoStaffPeople) x.p.name: x.p.active,
    };
    DateTime? date(String v) =>
        RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v) ? DateTime.tryParse(v) : null;
    final phone = RegExp(r'^\+?[0-9][0-9\- ]{5,19}$');
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      final line = r.line;
      String? msg;
      final kind = r.kind.trim().toLowerCase();
      if (r.name.isEmpty) {
        msg = '沒有暱稱';
      } else if (r.name.length > 20) {
        msg = '暱稱最多 20 個字';
      } else if (r.fullName.length > 40) {
        msg = '全名最多 40 個字';
      } else if (!['', '正職', '全職', 'full', '兼職', '工讀', 'part'].contains(kind)) {
        msg = '正職／兼職看不懂（請寫正職或兼職）';
      } else if (r.hireDate.isNotEmpty && date(r.hireDate) == null) {
        msg = '到職日看不懂（請寫成 2026-03-01）';
      } else if (r.hireDate.isNotEmpty && date(r.hireDate)!.isAfter(today.add(const Duration(days: 366)))) {
        msg = '到職日太遠了';
      } else if (r.phone.isNotEmpty && !phone.hasMatch(r.phone)) {
        msg = '電話格式不對';
      } else if (r.emergencyPhone.isNotEmpty && !phone.hasMatch(r.emergencyPhone)) {
        msg = '緊急聯絡電話格式不對';
      } else if (r.hasPay) {
        final amt = double.tryParse(r.amount.replaceAll(',', ''));
        if (!canPay) {
          msg = '你沒有權限設定薪資（請老闆匯入，或把起薪的欄位清空）';
        } else if (!['月薪', '時薪', '日薪', 'monthly', 'hourly', 'daily'].contains(r.payType.trim().toLowerCase())) {
          msg = '計薪方式看不懂（請寫月薪、時薪或日薪）';
        } else if (amt == null || amt <= 0) {
          msg = '起薪金額看不懂';
        } else if (r.effectiveFrom.isEmpty && r.hireDate.isEmpty) {
          msg = '起薪要有生效日（或填到職日，會用到職日）';
        } else if (r.effectiveFrom.isNotEmpty && date(r.effectiveFrom) == null) {
          msg = '起薪生效日看不懂（請寫成 2026-03-01）';
        } else if (r.insuredSalary.isNotEmpty && int.tryParse(r.insuredSalary) == null) {
          msg = '投保級距看不懂';
        }
      }
      if (msg != null) {
        errors.add(StaffImportIssue(line, msg));
        continue;
      }
      final prev = seen[r.name];
      if (prev != null) {
        errors.add(StaffImportIssue(line, '跟第 $prev 列的暱稱一樣（暱稱不能重複）'));
        continue;
      }
      seen[r.name] = line;
      if (existing.containsKey(r.name)) {
        skipped.add(StaffImportIssue(line,
            existing[r.name]! ? '班表上已經有這個名字，不會改原本的資料' : '班表上已經有這個名字（已停用），不會改原本的資料'));
        continue;
      }
      ready++;
      if (r.hasPay) readyPay++;
    }
    return StaffImportResult(ready: ready, readyPay: readyPay, errors: errors, skipped: skipped);
  }

  @override
  Future<StaffImportResult> previewStaffImport(String storeId, List<StaffImportRow> rows) async {
    _seedStaffImports(storeId);
    if (_isStaff && !_can('staff', storeId)) throw Exception('message: 只有老闆、店長能匯入員工,');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (rows.length > 500) throw Exception('message: 一次最多匯入 500 位，請分成幾個檔案,');
    return _demoStaffCheck(storeId, rows);
  }

  @override
  Future<StaffImportResult> importStaff(String storeId, List<StaffImportRow> rows, String? fileName, String requestId) async {
    _roGuard();
    _seedStaffImports(storeId);
    if (_isStaff && !_can('staff', storeId)) throw Exception('message: 只有老闆、店長能匯入員工,');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final prev = _demoStaffReq[requestId];
    if (prev != null) {
      final b = _demoStaffBatches[storeId]!.firstWhere((x) => x.id == prev);
      return StaffImportResult(batchId: b.id, inserted: b.inserted, withPay: b.withPay, repeat: true);
    }
    final check = _demoStaffCheck(storeId, rows);
    if (check.errors.isNotEmpty || check.ready == 0) return check;
    final id = 'demo-staff-batch-${DateTime.now().microsecondsSinceEpoch}';
    final skippedLines = {for (final s in check.skipped) s.line};
    var order = 30 + _demoStaffPeople.length, withPay = 0;
    for (final r in rows) {
      if (skippedLines.contains(r.line)) continue;
      final pid = 'imp-${DateTime.now().microsecondsSinceEpoch}-${r.line}';
      final hire = r.hireDate.isEmpty ? null : DateTime.parse(r.hireDate);
      final k = r.kind.trim().toLowerCase();
      _demoStaffPeople.add((
        p: ShiftPerson(
          id: pid,
          name: r.name,
          fullName: r.fullName.isEmpty ? null : r.fullName,
          kind: ['兼職', '工讀', 'part'].contains(k) ? 'part' : 'full',
          sortOrder: order++,
          hireDate: hire,
        ),
        batch: id,
      ));
      if (r.phone.isNotEmpty || r.emergencyContact.isNotEmpty || r.emergencyPhone.isNotEmpty) {
        _hr[pid] = {'phone': r.phone.isEmpty ? null : r.phone, 'ec': r.emergencyContact.isEmpty ? null : r.emergencyContact,
            'ep': r.emergencyPhone.isEmpty ? null : r.emergencyPhone};
      }
      if (r.hasPay) {
        withPay++;
        final pt = switch (r.payType.trim().toLowerCase()) { '時薪' || 'hourly' => 'hourly', '日薪' || 'daily' => 'daily', _ => 'monthly' };
        _rates[pid] = [
          PayRate(
            id: 'r-$pid',
            effectiveFrom: DateTime.parse(r.effectiveFrom.isEmpty ? r.hireDate : r.effectiveFrom),
            payType: pt,
            amount: double.parse(r.amount.replaceAll(',', '')),
            insuredSalary: r.insuredSalary.isEmpty ? null : double.parse(r.insuredSalary),
            note: '名冊匯入',
          ),
        ];
      }
    }
    _demoStaffReq[requestId] = id;
    (_demoStaffBatches[storeId] ??= []).insert(
      0,
      StaffImportBatch(id: id, createdAt: DateTime.now(), fileName: fileName, total: rows.length,
          inserted: check.ready, withPay: withPay, skipped: check.skipped.length),
    );
    return StaffImportResult(batchId: id, inserted: check.ready, withPay: withPay, skipped: check.skipped);
  }

  @override
  Future<List<StaffImportBatch>> staffImports(String storeId) async {
    _seedStaffImports(storeId);
    return [if (!_barred('staff', storeId)) ...?_demoStaffBatches[storeId]];
  }

  @override
  Future<StaffImportUndo> undoStaffImport(String batchId) async {
    _roGuard();
    for (final e in _demoStaffBatches.entries) {
      final i = e.value.indexWhere((b) => b.id == batchId);
      if (i < 0) continue;
      final b = e.value[i];
      if (b.undoneAt != null) throw Exception('message: 這一批已經復原過了,');
      var n = 0;
      final kept = <String>[];
      for (var k = 0; k < _demoStaffPeople.length; k++) {
        final x = _demoStaffPeople[k];
        if (x.batch != batchId) continue;
        // 示範：Kiki 已經打過卡，整批復原時留著
        if (x.p.id == 'imp0') {
          kept.add(x.p.name);
          continue;
        }
        if (!x.p.active) continue;
        final p = x.p;
        _demoStaffPeople[k] = (
          p: ShiftPerson(id: p.id, name: p.name, fullName: p.fullName, kind: p.kind, sortOrder: p.sortOrder, hireDate: p.hireDate, active: false),
          batch: x.batch,
        );
        n++;
      }
      e.value[i] = StaffImportBatch(
        id: b.id, createdAt: b.createdAt, fileName: b.fileName, total: b.total, inserted: b.inserted,
        withPay: b.withPay, skipped: b.skipped, undoneAt: DateTime.now(), undoneCount: n, undoneKept: kept.length,
      );
      return StaffImportUndo(n, kept);
    }
    throw Exception('message: 找不到這一批匯入，或你沒有權限,');
  }

  @override
  Future<List<Reservation>> allReservations(String storeId) async {
    if (_barred('reservations', storeId)) return [];
    await _pullWebBookings(storeId);
    return [...(_demoRes[storeId] ??= _seedReservations(storeId))];
  }

  @override
  Future<List<Reservation>> reservations(
    String storeId,
    DateTime from,
    DateTime to,
  ) async {
    if (_barred('reservations', storeId)) return [];
    await _pullWebBookings(storeId);
    _autoNoshow(storeId);
    return (_demoRes[storeId] ??= _seedReservations(storeId))
        .where((r) => !r.date.isBefore(from) && !r.date.isAfter(to))
        .toList();
  }

  /// 公版：超過保留時間還沒入座就標待確認（同資料庫 ops 0244 的 app.reservation_auto_noshow；示範版在讀清單時做）
  void _autoNoshow(String storeId) {
    if (!AppConfig.selfSignup) return;
    final min = (_resRow(storeId)?['auto_noshow_minutes'] as num?)?.toInt();
    final list = _demoRes[storeId];
    if (min == null || list == null) return;
    final now = taipeiNow();
    for (var i = 0; i < list.length; i++) {
      final r = list[i];
      if (r.status != 'confirmed' || r.walkIn || r.seatedAt != null || r.noshowCheck) continue;
      final at = reservationAt(r);
      if (at == null || !at.add(Duration(minutes: min)).isBefore(now)) continue;
      list[i] = Reservation(
          id: r.id, date: r.date, time: r.time, party: r.party, name: r.name, phone: r.phone, email: r.email, note: r.note,
          status: r.status, source: r.source, ref: r.ref, emailError: r.emailError, createdAt: r.createdAt,
          requestedParty: r.requestedParty, partyRequestStatus: r.partyRequestStatus,
          lang: r.lang, tableIds: r.tableIds, walkIn: r.walkIn, hiddenAt: r.hiddenAt, importBatchId: r.importBatchId,
          noshowCheck: true);
    }
  }

  /// 範例訂位的那一天＝台北的營業日，跟畫面同一個算法。
  /// 原本照這台裝置的時間算：裝置不在台灣時區時會差一天，今天就看不到範例訂位
  /// （GitHub 的機器是 UTC，台灣早上 6 點到下午 2 點跑檢查都會沒過，2026-12-26）
  DateTime get _seedDay => bizToday();

  /// 示範用的今天訂位（時間軸、座位圖看得到東西；2026-11-01）
  List<Reservation> _seedReservations(String storeId) {
    final day = _seedDay;
    final now = DateTime.now();
    Reservation mk(
      int i,
      String time,
      int party,
      String name,
      List<String> tables, {
      DateTime? seated,
      DateTime? cleared,
      bool walkIn = false,
      String? note,
      String? ref,
    }) => Reservation(
      id: '$storeId-seed$i',
      date: day,
      time: time,
      party: party,
      name: name,
      phone: '0912-000-00$i',
      // 線上訂位的客人都有留 Email；張小姐沒有（取消、改時間時看得到「要打電話」的樣子）
      email: walkIn || i == 6 ? null : 'guest$i@example.com',
      status: seated != null ? 'arrived' : 'confirmed',
      source: walkIn ? 'app' : 'web',
      createdAt: now,
      tableIds: [for (final t in tables) _tid(storeId, t)],
      seatedAt: seated,
      clearedAt: cleared,
      walkIn: walkIn,
      note: note,
      ref: ref,
    );
    // 公版「示範咖啡館」白天營業：時段照咖啡廳往前挪（10:00 起），其他一樣
    final cafe = _cafeDemo(storeId);
    String t(String night) => cafe ? const {'19:00': '10:00', '19:30': '10:30', '20:00': '12:00', '20:30': '13:30', '21:00': '14:00', '21:30': '15:00'}[night]! : night;
    DateTime at(String hhmm, int plus) => day.add(Duration(hours: int.parse(hhmm.substring(0, 2)), minutes: int.parse(hhmm.substring(3)) + plus));
    if (AppConfig.selfSignup) {
      // 公版的示範：照現在幾點擺狀態，還沒到時間的就是還沒到。原本不管幾點，前兩組都是「剛入座」，
      // 中午打開酒吧的示範會看到 19:00 的訂位寫「11:30 入座」（操作驗收 2026-12-22）
      Reservation seat(int i, String slot, int party, String name, List<String> tables,
          {required int late, required int stay, bool walkIn = false, String? note, String? ref}) {
        final inAt = at(t(slot), late), outAt = at(t(slot), late + stay);
        return mk(i, t(slot), party, name, tables,
            seated: now.isBefore(inAt) ? null : inAt,
            cleared: now.isBefore(outAt) ? null : outAt,
            walkIn: walkIn, note: note, ref: ref);
      }

      final stay = cafe ? 75 : 130;
      return [
        seat(1, '19:00', 2, '林小姐', ['A1', 'A2'], late: 5, stay: stay, ref: 'google'),
        seat(2, '19:30', 4, '陳先生', ['S1'], late: 3, stay: stay, note: '慶生，要蛋糕盤', ref: 'ig'),
        seat(3, '20:00', 2, '王先生', ['A5'], late: 2, stay: stay, ref: 'google'),
        seat(4, '20:30', 3, 'Kenji', ['S3'], late: 6, stay: stay),
        // 現場客一進來就入座：時間還沒到就還沒有這一組
        if (!now.isBefore(at(t('21:00'), 0))) seat(5, '21:00', 1, '現場', ['A8'], late: 0, stay: 60, walkIn: true),
        mk(6, t('21:30'), 2, '張小姐', const []),
      ];
    }
    return [
      mk(
        1,
        t('19:00'),
        2,
        '林小姐',
        ['A1', 'A2'],
        seated: now.subtract(const Duration(minutes: 40)),
        ref: 'google',
      ),
      mk(
        2,
        t('19:30'),
        4,
        '陳先生',
        ['S1'],
        seated: now.subtract(const Duration(minutes: 15)),
        note: '慶生，要蛋糕盤',
        ref: 'ig',
      ),
      mk(3, t('20:00'), 2, '王先生', ['A5'], ref: 'google'),
      mk(4, t('20:30'), 3, 'Kenji', ['S3']),
      // 現場客一進來就入座（同正式版；掌櫃功能測試 #14：示範的現場客原本是「已確認」）
      mk(5, t('21:00'), 1, '現場', ['A8'], walkIn: true, seated: at(t('21:00'), 0)),
      mk(6, t('21:30'), 2, '張小姐', const []),
    ];
  }

  @override
  Future<void> addReservation(
    String storeId, {
    required DateTime date,
    required String time,
    required int party,
    required String name,
    required String phone,
    String? email,
    String? note,
    List<String> tableIds = const [],
    bool walkIn = false,
    bool allowOver = false,
  }) async {
    _roGuard();
    final list = _demoRes.putIfAbsent(storeId, () => []);
    list.add(
      Reservation(
        id: '$storeId-${list.length}',
        date: date,
        time: time,
        party: party,
        name: name,
        phone: phone,
        email: email,
        note: note,
        status: walkIn ? 'arrived' : 'confirmed',
        source: 'app',
        createdAt: DateTime.now(),
        seatedAt: walkIn ? DateTime.now() : null,
        tableIds: tableIds,
        walkIn: walkIn,
      ),
    );
    await _republishBooking(storeId);
  }

  final _demoSpecial = <String, Map<String, ReservationSpecialDay>>{};
  final _demoGuests = <String, Map<String, GuestProfile>>{};
  final _demoNoShowAt = <String, DateTime>{}; // 訂位 id → 什麼時候標成未到（同資料庫 no_show_at；B-90）
  @override
  Future<List<ReservationSpecialDay>> specialDays(
    String storeId,
    DateTime from,
    DateTime to,
  ) async =>
      (_demoSpecial[storeId]?.values ?? const <ReservationSpecialDay>[])
          .where((d) => !d.day.isBefore(from) && !d.day.isAfter(to))
          .toList()
        ..sort((a, b) => a.day.compareTo(b.day));
  @override
  Future<void> saveSpecialDay(String storeId, ReservationSpecialDay d) async {
    _roGuard();
    (_demoSpecial[storeId] ??= {})[d.day.toIso8601String().substring(0, 10)] = d; // 關掉的時段（ops 0365）也在裡面
    await _republishBooking(storeId);
  }
  @override
  Future<void> deleteSpecialDay(String storeId, DateTime day, {String? expectUpdatedAt}) async {
    _roGuard();
    _demoSpecial[storeId]?.remove(day.toIso8601String().substring(0, 10));
    await _republishBooking(storeId);
  }
  @override
  Future<Map<String, GuestStats>> guestStats(
    String storeId,
    Set<String> phoneDigits,
  ) async {
    final barred = _barred('reservations', storeId);
    final all = barred ? const <Reservation>[] : _demoRes[storeId] ?? const <Reservation>[];
    final out = <String, GuestStats>{};
    for (final p in phoneDigits) {
      final prof = barred ? null : _demoGuests[storeId]?[p];
      final reset = prof?.noshowResetAt;
      final resetDay = reset == null
          ? null
          : DateTime(reset.year, reset.month, reset.day);
      out[p] = GuestStats(
        all
            .where((r) => phoneDigitsOf(r.phone) == p && r.status == 'arrived')
            .length,
        all
            .where(
              (r) =>
                  phoneDigitsOf(r.phone) == p &&
                  r.status == 'no_show' &&
                  !r.autoNoshow && // 系統自動標的不算（ops 0219）
                  (reset == null || (_demoNoShowAt[r.id]?.isAfter(reset) ?? r.date.isAfter(resetDay!))),
            )
            .length,
        prof,
      );
    }
    return out;
  }

  @override
  Future<void> saveGuestProfile(
    String storeId,
    GuestProfile g, {
    bool resetNoshow = false,
  }) async {
    _roGuard();
    final m = _demoGuests[storeId] ??= {};
    // 和正式資料庫一樣：解除時記下現在時間，之後只算那天以後的未到；沒解除就保留原本的解除時間（Codex 審查）
    m[g.phoneDigits] = GuestProfile(
      phoneDigits: g.phoneDigits,
      tags: g.tags,
      note: g.note,
      noshowResetAt: resetNoshow
          ? DateTime.now()
          : m[g.phoneDigits]?.noshowResetAt,
    );
  }

  @override
  Future<void> decidePartyRequest(
    String id,
    bool approve,
    int expectedParty,
  ) async {
    _roGuard();
    for (final e in _demoRes.entries) {
      final list = e.value;
      final i = list.indexWhere((r) => r.id == id);
      if (i < 0) continue;
      final r = list[i];
      list[i] = r.copyWith(
        party: approve ? (r.requestedParty ?? r.party) : r.party,
        partyRequestStatus: approve ? 'approved' : 'rejected',
      );
      await _writeBackWeb(id, (b) {
        if (approve && r.requestedParty != null) b['party'] = r.requestedParty;
        b['party_request_status'] = approve ? 'approved' : 'rejected';
      });
      await _republishBooking(e.key);
      return;
    }
  }

  /// 示範訂位頁送出的那一筆（id 是 web-取消碼）：把店家在 App 的處理寫回去，並記成「看過了」
  Future<void> _writeBackWeb(String id, void Function(Map<String, dynamic> b) change) async {
    if (!id.startsWith('web-')) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final list = [for (final b in jsonDecode(prefs.getString(_bookedKey) ?? '[]') as List) if (b is Map) Map<String, dynamic>.from(b)];
      final i = list.indexWhere((b) => 'web-${b['token']}' == id);
      if (i < 0) return;
      change(list[i]);
      _webSeen[id] = _webSig(list[i]);
      await prefs.setString(_bookedKey, jsonEncode(list));
    } catch (_) {}
  }

  @override
  Future<void> updateReservation(String id, Map<String, dynamic> values, {String? expectUpdatedAt, bool? restoreAllowOver}) async {
    _roGuard();
    for (final e in _demoRes.entries) {
      final list = e.value;
      final i = list.indexWhere((r) => r.id == id);
      if (i < 0) continue;
      final r = list[i];
      final status = values['status'] as String? ?? r.status;
      if (status != 'no_show') _demoNoShowAt.remove(id);
      if (status == 'no_show' && r.status != 'no_show') _demoNoShowAt[id] = DateTime.now();
      final seated = status == 'arrived';
      // 改日期、時間、人數、姓名、電話、Email 也要存（試用報告 2026-12-04：示範版改了時間、人數，畫面說已儲存卻沒變）
      final slotDate = values['slot_date'] as String?;
      list[i] = r.copyWith(
        date: slotDate == null ? null : DateTime.parse(slotDate),
        time: values['slot_time'] as String?,
        party: values['party_size'] as int?,
        name: values['guest_name'] as String?,
        phone: values.containsKey('phone') ? (values['phone'] as String? ?? '') : null,
        email: values['email'] as String?,
        clearEmail: values.containsKey('email') && values['email'] == null,
        status: status,
        note: values['note'] as String?,
        clearNote: values.containsKey('note') && values['note'] == null,
        tableIds: values.containsKey('table_ids')
            ? [for (final x in values['table_ids'] as List) x as String]
            : null,
        seatedAt: seated && r.seatedAt == null ? DateTime.now() : null,
        clearSeated: !seated,
        clearedAt: values['cleared_at'] != null && r.clearedAt == null
            ? DateTime.now()
            : null,
        clearCleared:
            !seated ||
            (values.containsKey('cleared_at') && values['cleared_at'] == null),
        hiddenAt:
            status == 'cancelled' &&
                values['hidden_at'] != null &&
                r.hiddenAt == null
            ? DateTime.now()
            : null,
        clearHidden:
            status != 'cancelled' ||
            (values.containsKey('hidden_at') && values['hidden_at'] == null),
      );
      // 店家改了日期、時間、人數、聯絡資料，客人的「我的訂位」也要跟著變（GPT CR-BK-37：原本只寫回狀態）
      final now = list[i];
      await _writeBackWeb(id, (b) {
        b['status'] = now.status;
        b['date'] = now.date.toIso8601String().substring(0, 10);
        b['time'] = now.time;
        b['party'] = now.party;
        b['name'] = now.name;
        b['phone'] = now.phone.isEmpty ? null : now.phone;
        b['email'] = now.email;
        b['note'] = now.note;
      });
      await _republishBooking(e.key);
      return;
    }
  }

  /// 店家取消（ops 0362）：示範版不會真的寄信，有 Email 的當作寄出去了
  @override
  Future<List<StaffCancelRow>> cancelReservations(String storeId, List<Reservation> list, {bool notify = false, bool sorry = false, String? note}) async {
    _roGuard();
    final out = <StaffCancelRow>[];
    for (final x in list) {
      final r = _demoRes[storeId]?.where((r) => r.id == x.id).firstOrNull;
      if (r == null || r.status == 'cancelled') {
        out.add(StaffCancelRow(x.id, r == null ? 'gone' : 'already', 'off'));
        continue;
      }
      final mail = notify && r.canMail(taipeiNow());
      final coming = r.status == 'confirmed' && !r.walkIn && (reservationAt(r)?.isAfter(taipeiNow()) ?? false);
      await updateReservation(r.id, {'status': 'cancelled'});
      if (mail) _demoMailed(storeId, r.id, 'cancel');
      out.add(StaffCancelRow(r.id, 'cancelled', mail ? 'queued' : notify && coming ? 'no_email' : 'off'));
    }
    return out;
  }

  @override
  Future<String> mailReservationChange(Reservation before, {String? note}) async {
    for (final e in _demoRes.entries) {
      final r = e.value.where((r) => r.id == before.id).firstOrNull;
      if (r == null) continue;
      if (sameDay(r.date, before.date) && r.time == before.time && r.party == before.party) return 'same';
      if (!r.canMail(taipeiNow())) return r.status == 'confirmed' && (r.email ?? '').isEmpty ? 'no_email' : 'off';
      _demoMailed(e.key, r.id, 'change');
      return 'queued';
    }
    return 'off';
  }

  void _demoMailed(String storeId, String id, String kind) {
    final list = _demoRes[storeId]!;
    final i = list.indexWhere((r) => r.id == id);
    list[i] = list[i].copyWith(guestMail: kind, guestMailSent: true);
  }

  final Map<String, List<ReservationTable>> _demoTables = {};
  /// 範例桌位的 id：兩家範例店用同一張座位圖，第二家要加店的代號，不然刪一張、停一天，另一家也跟著變（GPT CR-BK-39）
  String _tid(String storeId, String id) => storeId == 'yc' ? id : '$storeId-$id';
  @override
  Future<List<ReservationTable>> reservationTables(String storeId) async =>
      [
        ...(_demoTables[storeId] ??= [for (final t in [
          // 照隱城 iCHEF 座位表的樣子排（2026-11-01）：吧台 A1～A8 一排、A9～A12 方桌一直排、B／C／D／E 小圓桌
          for (var i = 1; i <= 8; i++)
            ReservationTable(
              id: 'A$i',
              name: 'A$i',
              seats: 1,
              combinable: true,
              sort: i,
              posX: 8 - i,
              posY: 2,
              floor: '2F',
            ),
          for (var i = 9; i <= 12; i++)
            ReservationTable(
              id: 'A$i',
              name: 'A$i',
              seats: 2,
              sort: i,
              posX: 4,
              posY: i - 6,
              shape: 'square',
              floor: '2F',
            ),
          const ReservationTable(
            id: 'F1',
            name: 'F1',
            seats: 2,
            sort: 71,
            posX: 1,
            posY: 0,
            shape: 'square',
            floor: '2F',
          ),
          for (var i = 1; i <= 4; i++)
            ReservationTable(
              id: 'B$i',
              name: 'B$i',
              seats: 1,
              combinable: true,
              sort: 20 + i,
              posX: 5 + i,
              posY: 0,
              floor: '2F',
            ),
          const ReservationTable(
            id: 'B5',
            name: 'B5',
            seats: 1,
            combinable: true,
            sort: 25,
            posX: 8,
            posY: 1,
            floor: '2F',
          ),
          const ReservationTable(
            id: 'B6',
            name: 'B6',
            seats: 1,
            combinable: true,
            sort: 26,
            posX: 9,
            posY: 1,
            floor: '2F',
          ),
          const ReservationTable(
            id: 'C1',
            name: 'C1',
            seats: 1,
            combinable: true,
            sort: 31,
            posX: 8,
            posY: 4,
            floor: '2F',
          ),
          const ReservationTable(
            id: 'C2',
            name: 'C2',
            seats: 1,
            combinable: true,
            sort: 32,
            posX: 9,
            posY: 3,
            floor: '2F',
          ),
          const ReservationTable(
            id: 'C3',
            name: 'C3',
            seats: 1,
            combinable: true,
            sort: 33,
            posX: 9,
            posY: 4,
            floor: '2F',
          ),
          const ReservationTable(
            id: 'D1',
            name: 'D1',
            seats: 1,
            combinable: true,
            sort: 41,
            posX: 8,
            posY: 5,
            floor: '2F',
          ),
          const ReservationTable(
            id: 'D2',
            name: 'D2',
            seats: 1,
            combinable: true,
            sort: 42,
            posX: 9,
            posY: 5,
            floor: '2F',
          ),
          const ReservationTable(
            id: 'D3',
            name: 'D3',
            seats: 1,
            combinable: true,
            sort: 43,
            posX: 8,
            posY: 6,
            floor: '2F',
          ),
          const ReservationTable(
            id: 'D4',
            name: 'D4',
            seats: 1,
            combinable: true,
            sort: 44,
            posX: 9,
            posY: 6,
            floor: '2F',
          ),
          const ReservationTable(
            id: 'E1',
            name: 'E1',
            seats: 1,
            combinable: true,
            sort: 51,
            posX: 6,
            posY: 5,
            floor: '2F',
          ),
          const ReservationTable(
            id: 'E2',
            name: 'E2',
            seats: 1,
            combinable: true,
            sort: 52,
            posX: 6,
            posY: 6,
            floor: '2F',
          ),
          // 一樓：沙發區 S1～S4、小圓桌 S5～S7（照 iCHEF 一樓座位表）
          const ReservationTable(
            id: 'S1',
            name: 'S1',
            seats: 10,
            combinable: true,
            sort: 61,
            posX: 3,
            posY: 3,
            floor: '1F',
          ),
          const ReservationTable(
            id: 'S2',
            name: 'S2',
            seats: 10,
            combinable: true,
            sort: 62,
            posX: 5,
            posY: 3,
            floor: '1F',
          ),
          const ReservationTable(
            id: 'S3',
            name: 'S3',
            seats: 10,
            combinable: true,
            sort: 63,
            posX: 3,
            posY: 5,
            floor: '1F',
          ),
          const ReservationTable(
            id: 'S4',
            name: 'S4',
            seats: 10,
            combinable: true,
            sort: 64,
            posX: 5,
            posY: 5,
            floor: '1F',
          ),
          for (var i = 5; i <= 7; i++)
            ReservationTable(
              id: 'S$i',
              name: 'S$i',
              seats: 1,
              combinable: true,
              sort: 60 + i,
              posX: i - 2,
              posY: 0,
              floor: '1F',
            ),
          // 只有後天加開的一張（ops 0133 示範）
          ReservationTable(
            id: 'X1',
            name: '加開1',
            seats: 6,
            sort: 90,
            floor: '1F',
            onlyDate: _demoDay(2),
          ),
        ]) t.copyWith(id: _tid(storeId, t.id))]),
      ]..sort(
        (a, b) => a.sort != b.sort
            ? a.sort.compareTo(b.sort)
            : a.name.compareTo(b.name),
      );
  @override
  Future<void> saveReservationTable(String storeId, ReservationTable t) async {
    _roGuard();
    final list = _demoTables[storeId] ??= [];
    // 跟正式版資料庫一樣擋重複桌號（reservation_tables_day_guard：每天的、加開的互相也不能同名）
    if (list.any((x) => !x.deleted && x.id != t.id && x.name == t.name &&
        (x.onlyDate == null ||
            (t.onlyDate == null ? !x.onlyDate!.isBefore(_demoDay(0)) : sameDay(x.onlyDate!, t.onlyDate!))))) {
      throw Exception('message: duplicate key value violates unique constraint "reservation_tables_store_name_live",');
    }
    final i = list.indexWhere((x) => x.id == t.id);
    final old = i >= 0 ? list[i] : null;
    final v = ReservationTable(
      id: t.id.isEmpty ? '$storeId-T${list.length + 1}' : t.id,
      name: t.name,
      seats: t.seats,
      combinable: t.combinable,
      sort: t.sort,
      active: t.active,
      posX: old?.floor == t.floor ? old?.posX : null,
      posY: old?.floor == t.floor ? old?.posY : null,
      w: old?.w ?? 1,
      h: old?.h ?? 1,
      shape: old?.shape ?? 'round',
      floor: t.floor,
      onlyDate: old?.onlyDate ?? t.onlyDate,
    );
    if (i < 0) {
      list.add(v);
    } else {
      list[i] = v;
    }
  }

  @override
  Future<void> deleteReservationTable(String tableId) async {
    _roGuard();
    for (final list in _demoTables.values) {
      final i = list.indexWhere((x) => x.id == tableId);
      if (i < 0) continue;
      final t = list[i];
      list[i] = ReservationTable(
        id: t.id,
        name: t.name,
        seats: t.seats,
        combinable: t.combinable,
        sort: t.sort,
        active: false,
        posX: t.posX,
        posY: t.posY,
        w: t.w,
        h: t.h,
        shape: t.shape,
        floor: t.floor,
        deleted: true,
        onlyDate: t.onlyDate,
      );
    }
  }

  static DateTime _demoDay(int plus) {
    final n = taipeiNow();
    return DateTime(n.year, n.month, n.day + plus);
  }

  late final List<TableDayOff> _demoDaysOff = [
    TableDayOff('A12', _demoDay(2)),
    TableDayOff('A12', _demoDay(5)),
  ];
  @override
  Future<List<TableDayOff>> tableDaysOff(
    String storeId,
    DateTime from,
    DateTime to,
  ) async {
    final ids = {
      for (final t in _demoTables[storeId] ?? const <ReservationTable>[]) t.id,
    };
    final f = DateTime(from.year, from.month, from.day),
        e = DateTime(to.year, to.month, to.day);
    return [
      for (final o in _demoDaysOff)
        if (ids.contains(o.tableId) &&
            !o.date.isBefore(f) &&
            !o.date.isAfter(e))
          o,
    ]..sort((a, b) => a.date.compareTo(b.date));
  }

  @override
  Future<void> setTableDayOff(String tableId, DateTime date, bool off) async {
    _roGuard();
    final d = DateTime(date.year, date.month, date.day);
    _demoDaysOff.removeWhere((o) => o.tableId == tableId && o.date == d);
    if (off) _demoDaysOff.add(TableDayOff(tableId, d));
  }

  @override
  Future<void> saveTableLayout(
    String storeId,
    List<ReservationTable> tables,
  ) async {
    _roGuard();
    final list = _demoTables[storeId] ??= [];
    for (final t in tables) {
      final i = list.indexWhere((x) => x.id == t.id);
      if (i >= 0)
        list[i] = list[i].copyWith(
          posX: t.posX,
          posY: t.posY,
          w: t.w,
          h: t.h,
          shape: t.shape,
          floor: t.floor,
          clearPos: !t.placed,
        );
    }
  }

  @override
  Future<void> addWalkIn(
    String storeId, {
    required DateTime date,
    required String time,
    required int party,
    required String name,
    required List<String> tableIds,
  }) async {
    _roGuard();
    final list = _demoRes.putIfAbsent(storeId, () => []);
    list.add(
      Reservation(
        id: '$storeId-${list.length}',
        date: date,
        time: time,
        party: party,
        name: name,
        phone: '',
        status: 'arrived',
        source: 'app',
        createdAt: DateTime.now(),
        tableIds: tableIds,
        seatedAt: DateTime.now(),
        walkIn: true,
      ),
    );
  }

  @override
  Future<List<AppNotification>> reservationEvents(String storeId) async {
    if (_barred('reservations', storeId)) return const [];
    await _pullWebBookings(storeId);
    return [...?_webEvents[storeId]?.reversed, if (!_fresh) ..._sampleReservationEvents(storeId)];
  }

  // 跟範例訂位的王先生同一筆：今天 20:00（咖啡館 12:00）；掌櫃功能測試第二輪 #8：原本寫死 10/19
  List<AppNotification> _sampleReservationEvents(String storeId) => [
    AppNotification(
      id: 901,
      kind: 'reservation',
      title: '新訂位',
      body: '王先生・${_seedDay.month}/${_seedDay.day} ${_cafeDemo(storeId) ? '12:00' : '20:00'}・2 位',
      refMonth: _seedDay,
      refId: '$storeId-seed3',
      actorName: '客人',
      createdAt: DateTime.now().subtract(const Duration(minutes: 12)),
    ),
  ];

  // ---------------- 功能許願（0069）示範：送出後幾秒變成「修改好了」 ----------------
  final List<ChangeRequest> _changes = [];
  final Map<String, List<ChangeMessage>> _changeMsgs = {};
  int _changeUsed = 0;
  void _changeMsg(String id, String kind, String who, String body) =>
      (_changeMsgs[id] ??= []).add(
        ChangeMessage(
          id: ++_seq,
          kind: kind,
          authorName: who,
          body: body,
          createdAt: DateTime.now(),
        ),
      );
  void _changeSet(String id, ChangeRequest Function(ChangeRequest) f) {
    final i = _changes.indexWhere((c) => c.id == id);
    if (i >= 0) _changes[i] = f(_changes[i]);
  }

  void _changeRun(String id) {
    _changeSet(
      id,
      (c) => c.copyWith(status: ChangeStatus.running, runCount: c.runCount + 1),
    );
    Future.delayed(const Duration(seconds: 4), () {
      _changeSet(
        id,
        (c) => c.copyWith(
          status: ChangeStatus.ready,
          previewUrl: 'https://example.com/preview/',
          prNumber: 1,
        ),
      );
      _changeMsg(id, 'claude', '後臺', '（示範）已照需求修改，請點「看預覽」確認。');
    });
  }

  @override
  Future<List<ChangeRequest>> changeRequests(String storeId) async =>
      _changes.where((c) => c.storeId == storeId).toList().reversed.toList();
  @override
  Future<List<ChangeMessage>> changeMessages(String requestId) async =>
      List.of(_changeMsgs[requestId] ?? const []);
  @override
  Future<ChangeQuota> changeQuota(String storeId) async =>
      ChangeQuota(_changeUsed, 10);
  @override
  Future<String> createChangeRequest(
    String storeId,
    String body, {
    List<String> photos = const [],
  }) async {
    _roGuard();
    final id = 'cr-${++_seq}';
    _changeUsed++;
    _changes.add(
      ChangeRequest(
        id: id,
        storeId: storeId,
        title: body.trim().split('\n').first,
        requestedBy: 'demo',
        requesterName: '示範老闆',
        status: ChangeStatus.queued,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
    _changeMsg(id, 'request', '示範老闆', body.trim());
    _changeRun(id);
    return id;
  }

  @override
  Future<Uint8List> changePhoto(String photoId) async => Uint8List(0);
  @override
  Future<void> followupChangeRequest(
    String requestId,
    String body, {
    List<String> photos = const [],
  }) async {
    _roGuard();
    _changeUsed++;
    _changeMsg(requestId, 'followup', '示範老闆', body.trim());
    _changeRun(requestId);
  }

  @override
  Future<void> submitChangeRequest(String requestId) async {
    _roGuard();
    _changeSet(requestId, (c) => c.copyWith(status: ChangeStatus.review));
    _changeMsg(requestId, 'system', '示範店長', '已送審，等老闆核准上線');
  }

  @override
  Future<void> approveChangeRequest(String requestId) async {
    _roGuard();
    _changeSet(requestId, (c) => c.copyWith(status: ChangeStatus.merged));
    _changeMsg(requestId, 'system', '後臺', '已上線（示範）');
  }

  @override
  Future<void> returnChangeRequest(String requestId, String reason) async {
    _roGuard();
    _changeSet(requestId, (c) => c.copyWith(status: ChangeStatus.ready));
    _changeMsg(requestId, 'system', '示範老闆', '老闆退回：$reason');
  }

  @override
  Future<void> cancelChangeRequest(String requestId) async {
    _roGuard();
    return _changeSet(requestId, (c) => c.copyWith(status: ChangeStatus.cancelled));
  }
  @override
  Future<void> kickChangeRequests() async {}

  // ---------------- 打卡、員工資料（示範：只有隱城開放；資料都是虛構的） ----------------
  final _att = <MyAttendanceRecord>[];
  final _kiosks = <KioskInfo>[];
  // 範例店原本的人：電話、緊急聯絡人、起薪（第四份報告 #02、#06：薪資頁照順序編假的底薪，員工資料、名冊匯出又是空白，
  // 三個地方對不上）。現在員工資料、薪資、名冊都讀這一份；自己新增、修改的照自己填的。電話是虛構的。
  final _hr = <String, Map<String, dynamic>>{
    for (final (i, id) in _seedPeopleIds.indexed)
      id: {'phone': '0912-000-${(101 + i).toString().padLeft(3, '0')}', 'ec': id.startsWith('f') ? '家人' : null,
        'ep': id.startsWith('f') ? '0922-000-${(101 + i).toString().padLeft(3, '0')}' : null, 'leave': null,
        'pay': _seedRate(id).payType},
  };
  final _hire = <String, DateTime?>{};
  final _rates = <String, List<PayRate>>{
    for (final id in _seedPeopleIds) id: [_seedRate(id)],
  };
  static const _seedPeopleIds = ['f0', 'f1', 'f2', 'p0', 'p1', 'p2', 'p3', 'p4'];
  /// 範例店原本的人的起薪：阿明日薪 1,800、小安月薪 37,000、阿哲月薪 38,000、兼職時薪 200（跟原本薪資頁的示範數字一樣）
  static PayRate _seedRate(String id) => switch (id) {
        'f0' => PayRate(id: 'seed-$id', effectiveFrom: DateTime(2025, 1, 1), payType: 'daily', amount: 1800),
        'f1' => PayRate(id: 'seed-$id', effectiveFrom: DateTime(2025, 1, 1), payType: 'monthly', amount: 37000, insuredSalary: 38200),
        'f2' => PayRate(id: 'seed-$id', effectiveFrom: DateTime(2025, 1, 1), payType: 'monthly', amount: 38000, insuredSalary: 38200),
        _ => PayRate(id: 'seed-$id', effectiveFrom: DateTime(2025, 1, 1), payType: 'hourly', amount: 200),
      };
  /// 範例店原本的人（時數、天數示範從打卡帶入；自己加的人沒有打卡，不編時數）
  static bool _seedPerson(String id) => _seedPeopleIds.contains(id);
  final _ident = <String, Map<String, String?>>{};
  // 班表名字綁定的帳號：f0＝示範帳號（老闆已確認）、f1＝小安的帳號（還沒確認）
  final _bound = <String, ({String user, String name})>{
    'f0': (user: 'demo-user', name: '示範'),
    'f1': (user: 'demo-f1', name: '小安'),
  };
  final _verified = <String>{'f0'};
  final _reviews = <String, List<PunchHistoryEntry>>{};
  bool get _bindingPending => _email.contains('unverified');

  @override
  Future<AttendanceMe?> attendanceMe(String storeId) async {
    final last = _att.where((r) => r.isPunch).lastOrNull;
    return AttendanceMe(
      enabled: _attSettings[storeId]?.enabled ?? storeId == 'yc',
      canManage: _can('attendance', storeId), // 沒開打卡的店，老闆、店長照樣管員工資料；正職、兼職不行（照這家店的身分）
      personId: _bindingPending ? null : _mePid,
      personName: _bindingPending ? null : _dn(_mePid, _meShort),
      lastPunchType: last?.punchType,
      lastPunchedAt: last?.at,
      onShift: last?.punchType == 'in',
      serverTime: DateTime.now(),
      bindingPending: _bindingPending,
    );
  }

  @override
  Future<PunchResult> punch(PunchLink link) async {
    if (_bindingPending) throw Exception('message: 你在班表上的名字還沒經老闆確認，這次沒有打到卡,');
    final now = DateTime.now();
    final last = _att.where((r) => r.isPunch).lastOrNull;
    final dup = last != null && now.difference(last.at).inMinutes < 2;
    final type = dup
        ? last.punchType
        : (last?.punchType == 'in' ? 'out' : 'in');
    final biz = DateTime(now.year, now.month, now.day - (beforeBizCutoff(now.hour * 60 + now.minute) ? 1 : 0));
    final r = PunchResult(
      punchId: 'pu${_seq++}',
      storeName: _ycName,
      punchType: type,
      punchedAt: now,
      businessDate: biz,
      status: dup ? 'pending' : 'ok',
      flags: dup ? const ['duplicate'] : const [],
    );
    _att.add(
      MyAttendanceRecord(
        kind: 'punch',
        id: r.punchId,
        punchType: type,
        at: now,
        businessDate: biz,
        storeName: _ycName,
        status: r.status,
        flags: r.flags,
      ),
    );
    return r;
  }

  @override
  Future<List<MyAttendanceRecord>> myAttendance(
    String storeId,
    DateTime from,
    DateTime to,
  ) async => [for (final r in _att.reversed) if ((_amendWho[r.id]?.$1 ?? _mePid) == _mePid) r];

  @override
  Future<String> requestAmendment(
    String storeId,
    String personId,
    String punchType,
    DateTime at,
    String reason, {
    bool fromSchedule = false,
  }) async {
    _roGuard();
    if (at.isAfter(DateTime.now())) throw Exception('message: 補登時間不能在未來,');
    final id = 'am${_seq++}';
    _amendWho[id] = (personId, punchType, at);
    _att.add(
      MyAttendanceRecord(
        kind: 'amendment',
        id: id,
        punchType: punchType,
        at: at,
        storeName: _ycName,
        status: 'pending',
        note: reason,
      ),
    );
    return id;
  }

  /// 補登是誰的、上班還是下班：核准了，那個人漏打的那一張就不再列（跟正式版一樣；實測 12/9）
  /// 核准的補登也照正式版算進原始紀錄、出勤（重測 12/10：替阿明補登下班後，原始紀錄還寫漏打下班、出勤 0 小時）
  final _amendWho = <String, (String, String, DateTime)>{};
  String _nameOf(String id) =>
      _dn(id, switch (id) { 'f1' => '小安', 'f2' => '阿哲', 'p0' => '小魚', 'p1' => '阿凱', 'p2' => '芳芳', _ => '阿明' });
  /// 牆上時間算哪個營業日
  static DateTime _bizOf(DateTime wall) {
    final t = wall.subtract(Duration(minutes: bizCutoffMinutes));
    return DateTime(t.year, t.month, t.day);
  }

  final _amendFixed = <String, DateTime>{}; // '人|in/out|哪一天' → 補登的時間
  static String _fixKey(String person, String type, DateTime day) => '$person|$type|${day.year}-${day.month}-${day.day}';
  DateTime? _amended(String person, String type, DateTime day) => _amendFixed[_fixKey(person, type, day)];

  /// 那個人那天的打卡是示範本來就有的哪一筆（不採用的不算）
  String? _seedPunch(String person, DateTime day) => switch ((person, day)) {
        ('f0', final d) when d == _mingMissDay && _lastReview('demo0') != 'rejected' => 'demo0',
        ('p0', final d) when d == _daysAgo(1) && _lastReview('demo2') != 'rejected' => 'demo2',
        _ => null,
      };

  /// 示範的那兩筆只打了一邊的（阿明 demo0、小魚 demo2）和核准的補登：哪個人哪一天，實際幾點上班、幾點下班
  /// （改過上班／下班的照改的、不採用的不算）。出勤、漏打、跟班表比都從這裡來
  Map<(String, DateTime), ({DateTime? inAt, DateTime? outAt})> get _actual {
    final seeds = {'demo0': ('f0', _mingIn), 'demo2': ('p0', _at(_daysAgo(1), '19:02'))};
    final out = {for (final (p, at) in seeds.values) (p, _bizOf(at)): (inAt: _amended(p, 'in', _bizOf(at)), outAt: _amended(p, 'out', _bizOf(at)))};
    for (final e in _amendFixed.entries) {
      final k = (e.key.split('|').first, _bizOf(e.value));
      out[k] = (inAt: _amended(k.$1, 'in', k.$2), outAt: _amended(k.$1, 'out', k.$2));
    }
    for (final MapEntry(:key, value: (p, at)) in seeds.entries) {
      final k = (p, _bizOf(at)), now = out[k]!;
      out[k] = switch (_lastReview(key)) {
        'rejected' => now,
        'as_out' => (inAt: now.inAt, outAt: at),
        _ => (inAt: at, outAt: now.outAt),
      };
    }
    return out;
  }

  void _setAmendment(String id, String status) {
    final who = _amendWho[id];
    if (status == 'approved' && who != null) {
      // 示範資料的打卡都是手機本地的牆上時間（_at），補登的時間點換成台北牆上時間再放進去，手機不在台北也對得上
      final t = toTaipei(who.$3);
      final wall = DateTime(t.year, t.month, t.day, t.hour, t.minute);
      _amendFixed[_fixKey(who.$1, who.$2, _bizOf(wall))] = wall;
    }
    final i = _att.indexWhere((r) => r.id == id);
    if (i < 0) return;
    final a = _att[i];
    _att[i] = MyAttendanceRecord(
      kind: a.kind,
      id: a.id,
      punchType: a.punchType,
      at: a.at,
      storeName: a.storeName,
      storeId: a.storeId,
      status: status,
      note: a.note,
    );
  }

  @override
  Future<void> cancelAmendment(String id) async {
    _roGuard();
    return _setAmendment(id, 'cancelled');
  }

  final _amendReceipts = <(String, String), (String, String, DateTime, String, bool)>{};

  @override
  Future<bool> amendFor(String storeId, String personId, String punchType, DateTime at, String reason,
      {bool fromSchedule = false, String? requestId}) async {
    final key = (storeId, requestId ?? '');
    final input = (personId, punchType, at, reason.trim(), fromSchedule);
    if (requestId != null && _amendReceipts.containsKey(key)) {
      if (_amendReceipts[key] != input) throw const StaleWrite('這次代補已經送出，請重讀紀錄。');
      return true;
    }
    final id = await requestAmendment(storeId, personId, punchType, at, reason, fromSchedule: fromSchedule);
    await decideAmendment(id, true, note: '替他補登，直接核准');
    if (requestId != null) _amendReceipts[key] = input;
    return true;
  }

  @override
  Future<void> decideAmendment(String id, bool approve, {String? note}) async {
    _roGuard();
    return _setAmendment(id, approve ? 'approved' : 'rejected');
  }

  @override
  Future<void> reviewPunch(String punchId, bool confirm, String reason) async {
    _roGuard();
    return (_reviews[punchId] ??= []).add(
        PunchHistoryEntry(
          at: DateTime.now(),
          action: 'review',
          decision: confirm ? 'confirmed' : 'rejected',
          reason: reason,
          actorName: '示範',
        ),
      );
  }

  @override
  Future<void> correctPunchType(String punchId, String type, String reason) async {
    _roGuard();
    (_reviews[punchId] ??= []).add(
      PunchHistoryEntry(
        at: DateTime.now(),
        action: 'review',
        // 改成跟原始一樣＝改回原本的（跟正式版 ops 0254 一樣記成確認）；示範的兩筆原本都是上班
        decision: type == (_pinPunches.where((r) => r.punchId == punchId).firstOrNull?.punchType ??
                    ((punchId == 'demo0' || punchId == 'demo2') ? 'in' : null))
            ? 'confirmed'
            : (type == 'in' ? 'as_in' : 'as_out'),
        reason: reason,
        actorName: '示範',
      ),
    );
  }

  String? _lastReview(String id) => _reviews[id]?.lastOrNull?.decision;

  @override
  Future<List<PunchHistoryEntry>> punchHistory(String punchId) async {
    final r = (await attendanceExport(
      'yc',
      _daysAgo(31),
      _daysAgo(0),
    )).where((e) => e.punchId == punchId).firstOrNull;
    return [
      if (r != null)
        PunchHistoryEntry(
          at: r.punchedAt,
          action: r.source == 'amendment' ? 'amendment_punch' : 'punch',
          decision: r.status,
          reason: r.flags,
          actorName: r.personName,
        ),
      ...?_reviews[punchId],
    ];
  }

  @override
  Future<List<AttendancePerson>> attendancePeople(
    String storeId,
    DateTime from,
    DateTime to,
  ) async {
    _deny('attendance', storeId);
    final m = await shiftMonth(storeId, DateTime.now());
    return [
      for (final p in m.people)
        if (p.active) AttendancePerson(personId: p.id, name: p.label),
      if (!_fresh)
      const AttendancePerson(
        personId: 'xc-demo',
        name: '阿傑',
        homeStoreName: _xcName,
        crossStore: true,
      ),
    ];
  }

  /// 阿明漏打下班那一天：昨天以前、範例班表上他最近一天有上班的日子（範例班表每 7 天休 2 天：日 % 7 < 2 是休）。
  /// 掌櫃功能測試第二輪 #8：原本一律寫昨天，昨天剛好排休就變成「排休卻漏打下班」
  DateTime get _mingMissDay {
    for (var k = 1; k <= 7; k++) {
      final d = _daysAgo(k);
      // 3 天前是他有加班申請、打卡比對有上下班的那天（重測 12/10：同一天又寫漏打下班），跳過
      if (k != 3 && d.day % 7 >= 2) return d;
    }
    return _daysAgo(1);
  }

  /// 那天他準時來（範例班表的 V：週五、六 19:00，其他 18:00）
  DateTime get _mingIn => _at(_mingMissDay, const {DateTime.friday, DateTime.saturday}.contains(_mingMissDay.weekday) ? '19:00' : '18:00');

  /// 打卡本身的問題（漏打、重複、待確認、待審補登）；待處理、等核准的筆數都從這裡來
  Future<List<AttendanceAnomaly>> attendanceAnomalies(
    String storeId,
    DateTime from,
    DateTime to,
  ) async => _barred('attendance', storeId) ? throw Exception('message: 沒有權限, code: 42501,') : [
    // 剛建的店（_fresh）沒有範例的那幾筆，只有自己打的卡（Codex P2：重複按的也要列出來）
    // 照選的期間過濾、時間固定在那天幾點（第四份報告 Q29：原本選哪個期間都一樣，時間每次打開都跟著現在往後跑；
    // 小魚那筆跟原始紀錄、出勤一樣是昨天 19:02）
    for (final a in [
      // 只有一邊的：漏打另一邊。按「其實是下班」（ops 0254）變成漏打上班、補好或「多按的」就不列（跟出勤、原始紀錄同一份 _actual）
      if (!_fresh)
        for (final MapEntry(key: (person, day), value: x) in _actual.entries)
          if ((x.inAt == null) != (x.outAt == null))
            AttendanceAnomaly(
              kind: x.outAt == null ? 'missing_out' : 'missing_in',
              businessDate: day,
              personId: person,
              personName: _nameOf(person),
              punchId: _seedPunch(person, day),
              at: x.inAt ?? x.outAt,
              punchType: x.outAt == null ? 'in' : 'out',
              detail: x.outAt == null ? '上班後 14 小時內沒有下班' : '下班前 14 小時內沒有上班',
            ),
      // 確認或不採用過就不再列（三份報告 2026-12-04：按了確認還留在待確認；正式版也是審過就不列）
      if (!_fresh && _lastReview('demo2') == null)
      AttendanceAnomaly(
        kind: 'pending',
        businessDate: _daysAgo(1),
        personId: 'p0',
        personName: _dn('p0', '小魚'),
        punchId: 'demo2',
        at: _at(_daysAgo(1), '19:02'),
        punchType: 'in',
        detail: 'QR 碼過期',
      ),
    // 密碼打卡 10 分鐘內重複按的（GPT63-02）：審過就不列
    for (final r in _pinPunches)
      if (r.flags == 'duplicate' && _lastReview(r.punchId) == null)
        AttendanceAnomaly(
          kind: 'duplicate',
          businessDate: r.businessDate,
          personId: _pinPerson[r.punchId],
          personName: r.personName,
          punchId: r.punchId,
          at: r.punchedAt,
          punchType: r.punchType,
          detail: '10 分鐘內重複按',
        ),
    if (!_fresh)
    for (final a in _att.where(
      (r) => r.kind == 'amendment' && r.status == 'pending',
    ))
      AttendanceAnomaly(
        kind: 'amendment',
        businessDate: a.businessDate ?? _bizOf(toTaipei(a.at)),
        personId: _amendWho[a.id]?.$1 ?? 'f0',
        personName: _nameOf(_amendWho[a.id]?.$1 ?? 'f0'),
        amendmentId: a.id,
        at: a.at,
        punchType: a.punchType,
        detail: a.note,
      ),
    ])
      if (_inDays(a.businessDate, from, to)) a,
  ];

  DateTime? _earlyDay; // 小魚中午先來上早班的那一天（scheduleCheck 找的）

  /// 按過「確認正常」的：店 → 「人|日子」 → 哪幾項
  final _todoDone = <String, Map<String, AttendanceConfirmed>>{};

  /// 待處理（ops 0386）：上面那些和跟班表比的合成一個人一天一筆；申請過加班的、確認過的不列
  @override
  Future<List<AttendanceTodo>> attendanceTodo(String storeId, DateTime from, DateTime to) async {
    _deny('attendance', storeId);
    final anomalies = await attendanceAnomalies(storeId, from, to), checks = await scheduleCheck(storeId, from, to);
    final sessions = await attendanceSessions(storeId, from, to);
    final months = <int, ShiftMonth>{};
    final out = <AttendanceTodo>[];
    for (final t in mergeTodos(anomalies, checks)) {
      final person = t.personId, day = t.businessDate;
      final ot = _ot.where((o) => o.personId == person && o.businessDate == day && (o.pending || o.status == 'approved'));
      final done = _todoDone[storeId]?[t.id]?.keys ?? const <String>[];
      final left = [
        for (final i in t.issues)
          if (!(ot.isNotEmpty && const {'early_in', 'late_out', 'no_schedule', 'long_shift'}.contains(i.kind)) && !done.contains(i.key)) i,
      ];
      if (left.isEmpty) continue;
      final c = checks.where((r) => r.personId == person && r.businessDate == day).firstOrNull;
      final month = months[day.year * 12 + day.month] ??= await shiftMonth(storeId, DateTime(day.year, day.month));
      final mark = c?.mark ?? month.mark(person, day.day);
      final plan = c != null ? null : ShiftSpan.parse(mark == null
          ? null
          : mark.contains(':') ? mark : markTimeOn(_markTimes[storeId] ?? const [], mark, day) ?? _optsOf(storeId).where((o) => o.mark == mark).firstOrNull?.timeRange);
      String hm(int m) => '${(m ~/ 60 % 24).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
      final punched = sessions.where((x) => x.personId == person && x.businessDate == day);
      out.add(AttendanceTodo(
        businessDate: day,
        personId: person,
        personName: t.personName,
        mark: mark,
        planStart: c != null ? c.planStart : plan == null ? null : _at(day, hm(plan.start)),
        planEnd: c != null ? c.planEnd : plan == null ? null : _at(day, hm(plan.end)),
        pieces: [
          // 小魚那天中午先上了早班，晚班晚 45 分才到；早班的設定關掉的話，兩段都算在排的那一班裡
          if (c != null && person == 'p0' && day == _earlyDay) ...[
            (inAt: _at(day, '12:30'), outAt: _at(day, '15:00'), early: left.any((i) => i.kind == 'late_in')),
            (inAt: c.planStart!.add(const Duration(minutes: 45)), outAt: c.lastOut, early: false),
          ] else if (c != null && (c.firstIn != null || c.lastOut != null))
            (inAt: c.firstIn, outAt: c.lastOut, early: false)
          else
            for (final x in punched) (inAt: x.inAt, outAt: x.outAt, early: false),
        ],
        issues: left,
        otApproved: ot.fold<double?>(null, (a, o) => o.approvedHours == null ? a : (a ?? 0) + o.approvedHours!),
        otPending: ot.any((o) => o.pending),
        mine: _mineToSkip(person),
      ));
    }
    return out;
  }

  /// 不是老闆的人不能確認自己的
  bool _mineToSkip(String person) => (_isManager || _isStaff) && person == _mePid;

  @override
  Future<List<TodoFailure>> confirmTodos(String storeId, List<AttendanceTodo> items) async {
    _roGuard();
    _deny('attendance', storeId);
    final bad = <TodoFailure>[];
    for (final t in items) {
      if (_mineToSkip(t.personId)) {
        bad.add((personId: t.personId, businessDate: t.businessDate, reason: '自己的要請老闆或另一位店長確認'));
        continue;
      }
      final keep = <String>[];
      for (final i in t.issues) {
        switch (i.kind) {
          case 'pending':
            await reviewPunch(i.punchId!, true, '算數（在待處理確認正常）');
          case 'duplicate':
            await reviewPunch(i.punchId!, false, '重複按的（在待處理確認正常）');
          case 'amendment':
            await decideAmendment(i.amendmentId!, true);
          default:
            keep.add(i.key);
        }
      }
      if (keep.isEmpty) continue;
      final old = _todoDone[storeId]?[t.id]?.keys ?? const <String>[];
      (_todoDone[storeId] ??= {})[t.id] = AttendanceConfirmed(
          businessDate: t.businessDate, personId: t.personId, personName: t.personName,
          keys: [...keep, for (final k in old) if (!keep.any((n) => n.split(':').first == k.split(':').first)) k],
          confirmedBy: _isManager ? '示範店長' : _isStaff ? '示範正職' : '示範老闆', confirmedAt: DateTime.now());
    }
    return bad;
  }

  @override
  Future<List<AttendanceConfirmed>> attendanceConfirmed(String storeId, DateTime from, DateTime to) async {
    _deny('attendance', storeId);
    return [
      for (final c in (_todoDone[storeId]?.values ?? const <AttendanceConfirmed>[]).toList().reversed)
        if (_inDays(c.businessDate, from, to)) c,
    ];
  }

  @override
  Future<void> unconfirmTodo(String storeId, AttendanceConfirmed seen) async {
    _roGuard();
    _deny('attendance', storeId);
    if (_mineToSkip(seen.personId)) throw Exception('message: 自己的要請老闆或另一位店長改,');
    final d = seen.businessDate, key = '${seen.personId}|${d.year}-${d.month}-${d.day}';
    final now = _todoDone[storeId]?[key];
    if (now != null && now.confirmedAt != seen.confirmedAt) throw const StaleWrite('這一筆剛剛有人重新確認過，這次沒有改回');
    _todoDone[storeId]?.remove(key);
  }

  /// 營業日在 [from]～[to] 之間（只看日期，同正式的 business_date between）
  static bool _inDays(DateTime? d, DateTime from, DateTime to) {
    if (d == null) return true;
    final day = DateTime(d.year, d.month, d.day);
    return !day.isBefore(DateTime(from.year, from.month, from.day)) && !day.isAfter(DateTime(to.year, to.month, to.day));
  }

  @override
  Future<List<AttendanceSession>> attendanceSessions(
    String storeId,
    DateTime from,
    DateTime to,
  ) async {
    _deny('attendance', storeId);
    if (_fresh) return const [];
    // 跟原始紀錄、匯出的 CSV 同一份：只打了一邊的沒有工時
    // （第四份報告 Q18：原本這裡自己補了 23:30、23:00 下班，算了 9 小時 28 分，原始紀錄卻寫不計入）
    return [
      for (final MapEntry(key: (person, day), value: x) in _actual.entries)
        if (_inDays(day, from, to) && (x.inAt != null || x.outAt != null))
          AttendanceSession(
            personId: person,
            personName: _nameOf(person),
            businessDate: day,
            inAt: x.inAt,
            outAt: x.outAt,
            minutes: switch ((x.inAt, x.outAt)) { (final a?, final b?) when b.isAfter(a) => b.difference(a).inMinutes, _ => null },
            pending: _seedPunch(person, day) == 'demo2' && _lastReview('demo2') == null,
          ),
    ];
  }

  // ---------- 打卡跟班表比對、加班申請（ops 0127） ----------
  /// 示範：班的時間（隱城的 V 平常 18:00-00:30、週五六 19:00-01:30）
  final _markTimes = <String, List<ShiftMarkTime>>{
    'yc': [
      const ShiftMarkTime(mark: 'V', timeRange: '18:00-00:30'),
      const ShiftMarkTime(mark: 'V', weekday: 5, timeRange: '19:00-01:30'),
      const ShiftMarkTime(mark: 'V', weekday: 6, timeRange: '19:00-01:30'),
    ],
  };
  late final List<OvertimeRequest> _ot = [
    OvertimeRequest(
      id: 'ot1',
      personId: 'f1',
      personName: _dn('f1', '小安'),
      businessDate: _daysAgo(1),
      hours: 1.5,
      reason: '客人留到快兩點，收店晚了',
      afterTheFact: true,
      requestedByName: '小安',
      requestedAt: DateTime.now().subtract(const Duration(hours: 9)),
    ),
    OvertimeRequest(
      id: 'ot2',
      personId: 'f0',
      personName: _dn('f0', '阿明'),
      businessDate: _daysAgo(3),
      hours: 2.5,
      reason: '包場活動，事先排好',
      status: 'approved',
      approvedHours: 2.5,
      requestedByName: '示範',
      requestedAt: DateTime.now().subtract(const Duration(days: 5)),
      decidedByName: '示範店長',
      decidedAt: DateTime.now().subtract(const Duration(days: 4)),
      mine: true,
    ),
    OvertimeRequest(
      id: 'ot3',
      personId: 'p0',
      personName: _dn('p0', '小魚'),
      businessDate: _daysAgo(6),
      hours: 1,
      reason: '留下來盤點',
      afterTheFact: true,
      status: 'rejected',
      requestedByName: '小魚',
      requestedAt: DateTime.now().subtract(const Duration(days: 6)),
      decidedByName: '示範店長',
      decidedAt: DateTime.now().subtract(const Duration(days: 5)),
      decisionNote: '盤點排在上班時間內',
    ),
  ];

  DateTime _at(DateTime day, String hm) {
    final h = int.parse(hm.substring(0, 2)), m = int.parse(hm.substring(3));
    return DateTime(day.year, day.month, day.day + (beforeBizCutoff(h * 60 + m) ? 1 : 0), h, m);
  }

  @override
  Future<List<ScheduleCheckRow>> scheduleCheck(
    String storeId,
    DateTime from,
    DateTime to,
  ) async {
    if (_isStaff && !_can('attendance', storeId)) throw Exception('message: 只有老闆或店長能看打卡比對,');
    if (_fresh) return const [];
    double? approved(String person, DateTime d) {
      final v = _ot
          .where(
            (o) =>
                o.personId == person &&
                o.businessDate == d &&
                o.status == 'approved',
          )
          .fold<double>(0, (a, o) => a + (o.approvedHours ?? 0));
      return v == 0 ? null : v;
    }

    bool pending(String person, DateTime d) => _ot.any(
      (o) => o.personId == person && o.businessDate == d && o.pending,
    );
    ScheduleCheckRow row(
      String id,
      String nick,
      int ago,
      String? mark,
      String? plan,
      String? inHm,
      String? outHm,
      List<String> issues, {
      int? ei,
      int? li,
      int? eo,
      int? lo,
    }) {
      final d = _daysAgo(ago);
      final p = plan?.split('-');
      return ScheduleCheckRow(
        businessDate: d,
        personId: id,
        personName: _dn(id, nick),
        mark: mark,
        planStart: p == null ? null : _at(d, p[0]),
        planEnd: p == null ? null : _at(d, p[1]),
        firstIn: inHm == null ? null : _at(d, inHm),
        lastOut: outHm == null ? null : _at(d, outHm),
        issues: issues,
        earlyInMin: ei,
        lateInMin: li,
        earlyOutMin: eo,
        lateOutMin: lo,
        otApproved: approved(id, d),
        otPending: pending(id, d),
      );
    }

    // 照範例班表實際排的班（掌櫃功能測試 #21：原本是寫死的記號和時間，班表那天沒排班，這裡卻寫班表 19:00–00:30）
    final months = <String, ShiftMonth>{};
    Future<String?> markOn(String id, int ago) async {
      final d = _daysAgo(ago);
      final m = months['${d.year}-${d.month}'] ??= await shiftMonth(storeId, DateTime(d.year, d.month));
      return m.mark(id, d.day);
    }

    String? planOf(String? mark, int ago) {
      if (mark == null) return null;
      if (RegExp(r'^\d\d:\d\d-\d\d:\d\d$').hasMatch(mark)) return mark;
      if (mark == 'V' || mark == 'O') {
        return ShiftSpan.parse(markTimeOn(_markTimes[storeId] ?? const [], mark, _daysAgo(ago)))?.range;
      }
      return _optsOf(storeId).where((o) => o.mark == mark).firstOrNull?.timeRange;
    }

    // 從 [ago] 開始往前後找最近一天：要上班的找有排班的、沒上班的找沒排班的（最近 7 天內；小魚昨天另外有一筆，從前天找起）
    Future<int?> dayFor(String id, int ago, {bool work = true}) async {
      for (final a in [ago, for (var k = 1; k <= 12; k++) ...[ago + k, ago - k]]) {
        if (a < (id == 'p0' ? 2 : 1) || a > (id == 'p0' ? 14 : 7)) continue;
        if ((planOf(await markOn(id, a), a) != null) == work) return a;
      }
      return null;
    }

    String shift(String hm, int min) {
      final t = int.parse(hm.substring(0, 2)) * 60 + int.parse(hm.substring(3)) + min;
      final m = (t % 1440 + 1440) % 1440;
      return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
    }

    // 有排班的那天：照班的時間算打卡（[inMin]、[outMin] 是比上班、下班早晚幾分鐘；null＝沒打卡）
    Future<ScheduleCheckRow?> worked(String id, String nick, int ago, List<String> issues,
        {int? inMin, int? outMin, int? ei, int? li, int? eo, int? lo, bool search = true, String? came}) async {
      final a = search ? await dayFor(id, ago) : ago;
      if (a == null) return null;
      final mark = await markOn(id, a);
      final plan = planOf(mark, a);
      if (plan == null) {
        // 這天其實沒排班（只有沒往前後找的那兩筆，加班申請綁在這天）：照實寫沒排班有打卡
        return inMin == null
            ? null
            : row(id, nick, a, mark, null, shift('18:00', inMin), shift('00:30', outMin ?? 0), ['no_schedule']);
      }
      final p = plan.split('-');
      if (came != null) {
        // 早很多就來了：照來的時間算早到
        int m(String hm) => int.parse(hm.substring(0, 2)) * 60 + int.parse(hm.substring(3));
        return row(id, nick, a, mark, plan, came, shift(p[1], outMin ?? 0), ['early_in'], ei: m(p[0]) - m(came));
      }
      return row(id, nick, a, mark, plan, inMin == null ? null : shift(p[0], inMin), outMin == null ? null : shift(p[1], outMin),
          issues, ei: ei, li: li, eo: eo, lo: lo);
    }

    // 那天實際幾點上班、下班（_actual）跟班表比。規則跟資料庫一樣：漏打另一邊的，不再說他遲到、早退好幾個小時
    Future<ScheduleCheckRow?> compared(String id, DateTime day) async {
      final ago = (_daysAgo(0).difference(day).inHours / 24).round(), mark = await markOn(id, ago), plan = planOf(mark, ago)?.split('-');
      final (:inAt, :outAt) = _actual[(id, day)] ?? (inAt: null, outAt: null);
      final none = inAt == null && outAt == null;
      if (plan == null && none) return null;
      final ps = plan == null ? null : _at(day, plan[0]), pe = plan == null ? null : _at(day, plan[1]);
      int? over(DateTime? t, DateTime? want, int sign) =>
          switch (t == null || want == null ? 0 : t.difference(want).inMinutes * sign) { final m when m > 30 => m, _ => null };
      final half = ps?.add(pe!.difference(ps) ~/ 2);
      final ei = over(inAt, ps, -1), eo = outAt == null || (inAt == null && outAt.isBefore(half ?? outAt)) ? null : over(outAt, pe, -1);
      final li = inAt == null || (outAt == null && inAt.isAfter(half ?? inAt)) ? null : over(inAt, ps, 1), lo = over(outAt, pe, 1);
      final issues = [
        if (plan == null) 'no_schedule' else if (none) 'no_punch', //
        if (ei != null) 'early_in', if (li != null) 'late_in', if (eo != null) 'early_out', if (lo != null) 'late_out',
      ];
      return issues.isEmpty
          ? null
          : ScheduleCheckRow(
              businessDate: day, personId: id, personName: _nameOf(id), mark: mark, planStart: ps, planEnd: pe, firstIn: inAt, lastOut: outAt, issues: issues,
              earlyInMin: ei, lateInMin: li, earlyOutMin: eo, lateOutMin: lo, otApproved: approved(id, day), otPending: pending(id, day));
    }

    final noSched = await dayFor('p1', 5, work: false);
    // 小魚那天中午先來上早班（沒排在班表上）、晚班遲到；「早班不排在班表上」關掉的話，就只看得出他很早就來了
    final early = (await attendanceSettings(storeId)).earlyBefore != null
        ? await worked('p0', '小魚', 2, ['late_in'], inMin: 45, outMin: 0, li: 45)
        : await worked('p0', '小魚', 2, const [], outMin: 0, came: '12:30');
    _earlyDay = early?.businessDate;
    final rows = [
      // 小安、阿明那兩天有加班申請（綁在那天），不往前後找
      await worked('f1', '小安', 1, ['late_out'], inMin: 2, outMin: 95, lo: 95, search: false),
      await worked('f0', '阿明', 3, ['late_out'], inMin: -5, outMin: 150, lo: 150, search: false),
      early,
      if (noSched != null) row('p1', '阿凱', noSched, await markOn('p1', noSched), null, '18:30', '23:40', ['no_schedule']),
      await worked('f1', '小安', 6, ['early_in', 'early_out'], inMin: -40, outMin: -35, ei: 40, eo: 35),
    ].whereType<ScheduleCheckRow>().toList();
    // 只打一邊的、補登過的、阿哲有排班整天沒打卡的那天；上面已經有的不重複
    final miss = await dayFor('f2', 4);
    for (final (id, day) in {..._actual.keys, if (miss != null) ('f2', _daysAgo(miss))}) {
      if (rows.any((r) => r.personId == id && r.businessDate == day)) continue;
      if (await compared(id, day) case final r?) rows.add(r);
    }
    return [
      for (final r in rows)
        if (!r.businessDate.isBefore(from) && !r.businessDate.isAfter(to)) r,
    ];
  }

  @override
  Future<List<OvertimeRequest>> overtimeList(
    String storeId,
    DateTime from,
    DateTime to,
  ) async => [
    for (final o in _ot)
      if ((_isStaff || _isManager) && !_can('attendance', storeId)
          ? o.personId == _mePid
          : (o.pending ||
                (!o.businessDate.isBefore(from) &&
                    !o.businessDate.isAfter(to))))
        OvertimeRequest(
          id: o.id,
          personId: o.personId,
          personName: o.personName,
          businessDate: o.businessDate,
          hours: o.hours,
          reason: o.reason,
          afterTheFact: o.afterTheFact,
          status: o.status,
          approvedHours: o.approvedHours,
          requestedByName: o.requestedByName,
          requestedAt: o.requestedAt,
          decidedByName: o.decidedByName,
          decidedAt: o.decidedAt,
          decisionNote: o.decisionNote,
          mine: _otMine(o),
          canDecide: _can('attendance', storeId) && o.pending && !(_isManager && _otMine(o)),
        ),
  ];

  /// 我送出的：示範資料的 ot1～ot3 是老闆帳號送的；otn 開頭是這次登入的人自己送的
  bool _otMine(OvertimeRequest o) => o.mine && (o.id.startsWith('otn') || (!_isManager && !_isStaff));

  void _otSet(String id, String status, {double? approved, String? note}) {
    final i = _ot.indexWhere((o) => o.id == id);
    if (i < 0) return;
    final o = _ot[i];
    if (!o.pending) throw Exception('message: 這筆加班申請已經處理過了,');
    _ot[i] = OvertimeRequest(
      id: o.id,
      personId: o.personId,
      personName: o.personName,
      businessDate: o.businessDate,
      hours: o.hours,
      reason: o.reason,
      afterTheFact: o.afterTheFact,
      status: status,
      approvedHours: approved,
      requestedByName: o.requestedByName,
      requestedAt: o.requestedAt,
      decidedByName: '示範',
      decidedAt: DateTime.now(),
      decisionNote: note,
      mine: o.mine,
    );
  }

  @override
  Future<String> requestOvertime(
    String storeId,
    String personId,
    DateTime day,
    double hours,
    String reason,
  ) async {
    _roGuard();
    if (!isHalfHour(hours) || hours <= 0 || hours > 12)
      throw Exception('message: 加班時數以 0.5 小時為單位，一天最多 12 小時,');
    if (reason.trim().length < 2) throw Exception('message: 請寫加班的原因,');
    if (_ot.any(
      (o) => o.personId == personId && o.businessDate == day && o.pending,
    )) {
      throw Exception('message: 這天已經有一筆待審核的加班申請,');
    }
    final id = 'otn${_seq++}'; // 跟示範資料的 ot1～ot3 分開（Codex P2）
    final names = {
      for (final p in (await shiftMonth(storeId, day)).people) p.id: p.label,
    };
    _ot.add(
      OvertimeRequest(
        id: id,
        personId: personId,
        personName: names[personId] ?? _dn(_mePid, _meShort),
        businessDate: day,
        hours: hours,
        reason: reason.trim(),
        afterTheFact: day.isBefore(_daysAgo(0)),
        requestedByName: '示範',
        requestedAt: DateTime.now(),
        mine: true,
      ),
    );
    return id;
  }

  @override
  Future<void> decideOvertime(
    String id,
    bool approve, {
    double? hours,
    String? note,
  }) async {
    _roGuard();
    if (_isStaff && !_can('attendance')) throw Exception('message: 只有老闆或店長能審核加班,');
    final o = _ot.firstWhere((x) => x.id == id);
    if (_isManager && o.mine) throw Exception('message: 自己的加班要請老闆或另一位店長核准,');
    if (!approve && (note ?? '').trim().length < 2)
      throw Exception('message: 退回要寫原因,');
    _otSet(
      id,
      approve ? 'approved' : 'rejected',
      approved: approve ? hours ?? o.hours : null,
      note: note,
    );
    // 核准當下就帶進那個月還沒發布的薪資（月薪制、手動改過的不蓋掉）
    final month = DateTime(o.businessDate.year, o.businessDate.month);
    final k = _payKey(_otStore, month), r = _payRows[k]?[o.personId];
    // 時薪、日薪：加班加進那天的時數，這個人重算一次（ops 0360）
    if (approve && r != null && r.payType != 'monthly' && _payStatus[k] == 'draft') {
      final sm = await shiftMonth(_otStore, month);
      final (i, p) = sm.people.indexed.firstWhere((x) => x.$2.id == o.personId);
      await _payWrite(_otStore, month, sm, i, p);
      return;
    }
    if (approve &&
        r != null &&
        r.payType == 'monthly' &&
        _payStatus[k] == 'draft') {
      final a = _demoOt(o.personId, month);
      _payRows[k]![o.personId] = _payCalc(
        PayrollRow(
          personId: r.personId,
          name: r.name,
          slipName: r.slipName,
          kind: r.kind,
          status: r.status,
          payType: r.payType,
          baseAmount: r.baseAmount,
          scheduleBased: r.scheduleBased,
          autoDays: r.autoDays,
          autoHours: r.autoHours,
          daysOverride: r.daysOverride,
          hoursOverride: r.hoursOverride,
          otHours: r.otManual ? r.otHours : a.h1,
          otHours2: r.otManual ? r.otHours2 : a.h2,
          otMode: r.otMode,
          otRate: r.otRate,
          bonus: r.bonus,
          insurance: r.insurance,
          deduction: r.deduction,
          extras: r.extras,
          note: r.note,
          autoOtHours: a.h1,
          autoOtHours2: a.h2,
          otManual: r.otManual,
          lsa: r.lsa,
          lsaAuto: r.lsaAuto,
          lsaDays: r.lsaDays,
          lsaManual: r.lsaManual,
          empDays: r.empDays,
          empDaysOverride: r.empDaysOverride,
          pensionMonth: r.pensionMonth,
          pensionOverride: r.pensionOverride,
          holidays: r.holidays,
          payDays: r.payDays,
          leave: r.leave,
          leaveHours: r.leaveHours,
        ),
      );
    }
  }

  static const _otStore = 'yc'; // 示範：加班只在隱城

  @override
  Future<void> cancelOvertime(String id) async {
    _roGuard();
    return _otSet(id, 'cancelled');
  }

  @override
  Future<AttendancePending?> attendancePending(String storeId, {DateTime? month}) async {
    if (!_can('attendance', storeId) || storeId != _otStore) return null;
    // 店長自己送的不能自己核准，不算（同 ops 0367）
    bool mine(String? person) => _isManager && person == _mePid;
    bool inMonth(DateTime d) => month == null || (d.year == month.year && d.month == month.month);
    final from = DateTime(2000), to = DateTime(2999);
    return AttendancePending(
        (await attendanceAnomalies(storeId, from, to))
            .where((a) => a.kind == 'amendment' && !mine(a.personId) && inMonth(a.businessDate!))
            .length,
        (await overtimeList(storeId, from, to)).where((o) => o.pending && !mine(o.personId) && inMonth(o.businessDate)).length);
  }

  @override
  Future<List<ShiftMarkTime>> shiftMarkTimes(String storeId) async =>
      List.of(_markTimes[storeId] ?? const <ShiftMarkTime>[]);

  @override
  Future<void> saveShiftMarkTime(String storeId, ShiftMarkTime t) async {
    _roGuard();
    if (_isStaff && !_can('schedule', storeId)) throw Exception('message: 只有老闆或店長能設班的時間,');
    _markTimes.putIfAbsent(storeId, () => [])
      ..removeWhere((x) => x.mark == t.mark && x.weekday == t.weekday)
      ..add(t);
  }

  @override
  Future<void> deleteShiftMarkTime(
    String storeId,
    String mark,
    int weekday,
  ) async {
    _roGuard();
    _markTimes[storeId]?.removeWhere((x) => x.mark == mark && x.weekday == weekday);
  }

  @override
  Future<List<AttendanceExportRow>> attendanceExport(
    String storeId,
    DateTime from,
    DateTime to,
  ) async {
    _deny('attendance', storeId);
    if (_fresh) return _pinRows;
    final d = _daysAgo(1);
    final demo2 = _lastReview('demo2');
    return [
      AttendanceExportRow(
        businessDate: _mingMissDay,
        personName: _dn('f0', '阿明'),
        punchType: _lastReview('demo0') == 'as_out' ? 'out' : 'in',
        punchedAt: _mingIn,
        storeName: _ycName,
        source: 'qr',
        status: 'ok',
        flags: '',
        review: _lastReview('demo0'),
        counted: _lastReview('demo0') != 'rejected',
        punchId: 'demo0',
      ),
      // 核准的補登：替誰補的都看得到
      for (final MapEntry(:key, value: at) in _amendFixed.entries)
        AttendanceExportRow(
          businessDate: _bizOf(at),
          personName: _nameOf(key.split('|').first),
          punchType: key.split('|')[1],
          punchedAt: at,
          storeName: _ycName,
          source: 'amendment',
          status: 'ok',
          flags: '',
          counted: true,
          punchId: 'amend-$key',
        ),
      AttendanceExportRow(
        businessDate: d,
        personName: _dn('p0', '小魚'),
        punchType: demo2 == 'as_out' ? 'out' : 'in',
        punchedAt: DateTime(d.year, d.month, d.day, 19, 2),
        storeName: _ycName,
        source: 'qr',
        status: 'pending',
        flags: 'code_expired',
        review: demo2,
        counted: reviewKeeps(demo2),
        punchId: 'demo2',
      ),
      for (final r in _att.where((r) => r.isPunch))
        AttendanceExportRow(
          businessDate: r.businessDate ?? r.at,
          personName: _dn(_mePid, _meShort),
          punchType: r.punchType,
          punchedAt: r.at,
          storeName: _ycName,
          source: 'qr',
          status: r.status,
          flags: r.flags.join(' '),
          review: _lastReview(r.id),
          counted:
              reviewKeeps(_lastReview(r.id)) ||
              (r.status == 'ok' && _lastReview(r.id) != 'rejected'),
          punchId: r.id,
        ),
      ..._pinRows,
    ]..sort((a, b) => a.punchedAt.compareTo(b.punchedAt));
  }

  @override
  Future<List<KioskInfo>> kiosks(String storeId) async => List.of(_kiosks);

  @override
  Future<({String id, String secret})> registerKiosk(
    String storeId,
    String name,
  ) async {
    final id =
        '00000000-0000-4000-8000-${(_seq++).toString().padLeft(12, '0')}';
    _kiosks.add(
      KioskInfo(id: id, name: name, active: true, createdAt: DateTime.now()),
    );
    return (id: id, secret: 'demo-secret');
  }

  @override
  Future<void> disableKiosk(String kioskId) async {
    // 只能看的店照樣解除得了（ops 0384）：不叫 _roGuard
    final i = _kiosks.indexWhere((k) => k.id == kioskId);
    final k = i < 0 ? null : _kiosks[i];
    if (k != null) {
      _kiosks[i] = KioskInfo(
        id: kioskId,
        name: k.name,
        active: false,
        createdAt: k.createdAt,
        accountUserId: k.accountUserId,
        accountName: k.accountName,
      );
    }
    if (kioskId == _demoPairId) _demoPairOut = true;
  }

  @override
  Future<List<KioskAccountCandidate>> kioskAccountCandidates(
    String storeId,
  ) async => _fresh ? [] : [
    KioskAccountCandidate(
      userId: 'demo-kiosk',
      displayName: '示範公用帳號',
      role: 'parttime',
      blocked: _kiosks.any((k) => k.active && k.accountUserId == 'demo-kiosk')
          ? '已經是打卡用帳號'
          : null,
    ),
    const KioskAccountCandidate(
      userId: 'u3',
      displayName: '示範員工',
      role: 'staff',
      blocked: '已連到員工資料「示範員工」，要先解除',
    ),
  ];

  @override
  Future<void> setKioskAccount(String storeId, String userId) async {
    _roGuard();
    if (_kiosks.any((k) => k.active && k.accountUserId == userId)) return;
    final id =
        '00000000-0000-4000-8000-${(_seq++).toString().padLeft(12, '0')}';
    _kiosks.add(
      KioskInfo(
        id: id,
        name: '示範公用帳號',
        active: true,
        createdAt: DateTime.now(),
        accountUserId: userId,
        accountName: '示範公用帳號',
      ),
    );
  }

  // 0164 公版：打卡設定進度（示範：隱城已打開、還沒有打卡用帳號；阿明還沒設密碼、O 沒設時間）
  final _attEnabled = <String>{'yc'};
  DateTime? _kioskInviteUntil;

  @override
  Future<AttendanceSetupStatus> attendanceSetupStatus(String storeId) async {
    if (_isStaff && !_can('attendance', storeId) || _isKiosk) throw Exception('message: 只有老闆或店長能看打卡設定,');
    final m = await shiftMonth(storeId, DateTime.now());
    final people = [for (final p in m.people) if (p.active) p];
    final timed = {for (final t in await shiftMarkTimes(storeId)) t.mark};
    final used = {for (final d in m.marks.values) ...d.values};
    // 照這家店的功能開關（同 ops 0164）：用班別的店看有沒有班別，用 V 的店看 V 有沒有設時間
    // （第四批驗收 2026-12-03：示範版寫死成 V，酒吧範本的店一直顯示「設定 V 的時間」）
    final codes = StoreFeatures.ofStore(storeId).shiftCodes;
    final opts = _optsOf(storeId);
    bool hasRange(String mk) =>
        RegExp(r'^\d{2}:\d{2}-\d{2}:\d{2}$').hasMatch(mk) ||
        opts.any((o) => o.isCode && o.mark == mk && o.timeRange != null) ||
        timed.contains(mk);
    final kiosk = _kiosks.where((k) => k.active && k.accountUserId != null).firstOrNull;
    final invite = _kioskInviteUntil;
    return AttendanceSetupStatus(
      canOwner: !_isManager && !_isStaff,
      enabled: _attEnabled.contains(storeId),
      kioskName: kiosk?.accountName,
      kioskInviteUntil: kiosk == null && invite != null && invite.isAfter(DateTime.now()) ? invite : null,
      people: people.length,
      unbound: [for (final p in people) if (p.userId == null || !p.userVerified) SetupPerson(p.id, p.label)],
      noPin: [for (final p in people) if (!_pins.containsKey(p.id)) SetupPerson(p.id, p.label)],
      shiftCodes: codes,
      hasTime: codes ? opts.any((o) => o.isCode && !o.hidden) : timed.contains('V'),
      untimed: [
        for (final mk in used)
          if (ShiftMonth.isOn(mk) && !hasRange(mk)) mk,
      ],
      lastPinPunch: _pinPunches.isEmpty ? null : _pinPunches.map((r) => r.punchedAt).reduce((a, b) => a.isAfter(b) ? a : b),
    );
  }

  @override
  Future<void> attendanceSetupEnable(String storeId) async {
    _roGuard();
    if (_isManager || _isStaff) throw Exception('message: 只有老闆能打開打卡,');
    _attEnabled.add(storeId);
  }

  @override
  Future<String> attendanceKioskInvite(String storeId) async {
    _roGuard();
    if (_isManager || _isStaff) throw Exception('message: 只有老闆能產生打卡用帳號的邀請碼,');
    _kioskInviteUntil = DateTime.now().add(const Duration(days: 14));
    return 'KIOSK-28DEM';
  }

  // 示範打卡密碼（虛構）：阿哲 2580、小魚 3691；阿明（示範員工自己）還沒設，班表頁會請他先設定。正式資料庫只存雜湊
  final _pins = <String, String>{'f2': '2580', 'p0': '3691'};
  final _pinRandom = math.Random();
  final _pinLast = <String, String>{}; // 每個人上一次打的是上班還是下班
  final _pinPunches = <AttendanceExportRow>[];
  final _pinPerson = <String, String>{}; // 密碼打卡那筆是誰（personId）

  /// 密碼打卡那筆現在算上班還下班（店長更正過照更正的）
  String _pinType(AttendanceExportRow r) => switch (_lastReview(r.punchId)) {
        'as_in' => 'in',
        'as_out' => 'out',
        _ => r.punchType,
      };

  /// 密碼打卡照最新的審核（確認、不採用、改上下班）：跟 QR 那幾筆一樣
  List<AttendanceExportRow> get _pinRows => [
        for (final r in _pinPunches)
          AttendanceExportRow(
            businessDate: r.businessDate,
            personName: r.personName,
            punchType: _pinType(r),
            punchedAt: r.punchedAt,
            storeName: r.storeName,
            source: r.source,
            status: r.status,
            flags: r.flags,
            review: _lastReview(r.punchId),
            counted: reviewKeeps(_lastReview(r.punchId)) || (r.status == 'ok' && _lastReview(r.punchId) != 'rejected'),
            punchId: r.punchId,
          ),
      ];
  int _pinFails = 0;
  DateTime? _pinLockedUntil;

  // 店裡平板的配對碼（ops 0290、0384）：示範版整個流程都走得過——老闆產生的碼（或畫面上的範例碼）在登入頁
  // 「這是店裡的平板」輸入，就登入成那家店的平板；「退出」輸入退出密碼（老闆設的，沒設過是 2580）。
  // 範例碼：K7PM3QXD＝店裡共用、D4KA7XNP＝只打卡
  static const demoPairCode = 'K7PM3QXD';
  static const demoPunchCode = 'D4KA7XNP';
  static const _pairedEmail = 'kiosk-paired@demo';

  /// 預覽用（網址加 &tablets=1）：店裡已經有兩台平板，退出密碼 2580。
  /// 示範版的資料只在一個分頁裡，沒辦法一邊當平板、一邊用老闆的手機看清單、改名字、解除
  void demoSeedTablets() {
    final now = DateTime.now();
    for (final (id, name, use, seen) in [
      ('seed-tablet-1', '櫃檯', TabletUse.shared, now),
      ('seed-tablet-2', '門口', TabletUse.punch, now.subtract(const Duration(hours: 20))),
    ]) {
      _demoUses[id] = use;
      _kiosks.add(KioskInfo(
          id: id, name: name, active: true, createdAt: now.subtract(const Duration(days: 9)), lastSeenAt: seen, accountUserId: id, accountName: name));
    }
    _demoExitPin = '2580';
  }

  String? _demoPairLast; // 老闆最近產生的那組，和選的用途、名字、哪家店
  TabletUse _demoAskUse = TabletUse.punch;
  String _demoAskName = '';
  Membership? _demoAskAt;
  String? _demoExitPin;
  bool _demoPaired = Uri.base.queryParameters['as'] == 'tablet'; // 這次是用配對碼登入的平板
  String _demoPairId = 'demo-tablet';
  TabletUse _demoPairUse = TabletUse.shared;
  String _demoPairName = '櫃檯';
  Membership _demoPairAt =
      Membership(storeId: 'yc', storeName: _ycName, role: Role.parttime, displayName: '櫃檯');
  final _demoUses = <String, TabletUse>{};
  bool _demoPairOut = false; // 已經退出（老闆解除）
  int _demoExitFails = 0;
  DateTime? _demoExitLock;

  @override
  Future<KioskPairCode> kioskPairCreate(String storeId, {TabletUse use = TabletUse.punch, String? name}) async {
    _roGuard();
    if (_isManager || _isStaff || _isKiosk) throw Exception('message: 只有老闆能設定店裡的平板,');
    if (_demoExitPin == null) throw Exception('message: KIOSK_EXIT_PIN_NEEDED：請先設定平板的退出密碼,');
    if (_kiosks.where((k) => k.active && k.isAccount).length >= 5) {
      throw Exception('message: 這家店已經有 5 台平板了，要換一台請先解除一台,');
    }
    const a = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
    final r = math.Random();
    _demoPairLast = List.generate(8, (_) => a[r.nextInt(a.length)]).join();
    _demoAskUse = use;
    _demoAskName = name?.trim() ?? '';
    _demoAskAt = (await myMemberships()).where((m) => m.storeId == storeId).firstOrNull;
    return KioskPairCode(
        pairingId: 'demo-pair', code: _demoPairLast!, expiresAt: DateTime.now().add(const Duration(minutes: 10)));
  }

  @override
  Future<String> kioskPairState(String pairingId) async => 'waiting';

  @override
  Future<void> kioskPairCancel(String pairingId) async {}

  @override
  Future<String?> kioskPairClaim(String code) async {
    await Future.delayed(const Duration(milliseconds: 400));
    final c = normalizePairCode(code);
    if (c == null || (c != demoPairCode && c != demoPunchCode && c != _demoPairLast)) {
      throw const KioskPairError('配對碼不對，請再看一次老闆手機上的碼（示範版可以用 K7PM3QXD）');
    }
    final mine = c == _demoPairLast;
    final at = mine ? _demoAskAt : null;
    _demoPairUse = mine ? _demoAskUse : c == demoPunchCode ? TabletUse.punch : TabletUse.shared;
    _demoPairName = mine && _demoAskName.isNotEmpty
        ? _demoAskName
        : !mine && _demoPairUse == TabletUse.shared
            ? '櫃檯'
            : '${_demoPairUse == TabletUse.shared ? '店裡平板' : '打卡平板'} ${_demoUses.length + 1}';
    _demoPairAt = Membership(
        storeId: at?.storeId ?? 'yc', storeName: at?.storeName ?? _ycName, role: Role.parttime, displayName: _demoPairName);
    if (at != null && at.storeId == _demoNewStoreId) _newStore = _demoPairAt; // 自己開的新店：資料照樣找得到
    _demoPairId = '00000000-0000-4000-8000-${(_seq++).toString().padLeft(12, '0')}';
    _demoUses[_demoPairId] = _demoPairUse;
    _kiosks.add(KioskInfo(
        id: _demoPairId,
        name: _demoPairName,
        active: true,
        createdAt: DateTime.now(),
        lastSeenAt: DateTime.now(),
        accountUserId: 'tablet-$_demoPairId',
        accountName: _demoPairName));
    _demoPairLast = null;
    _demoPairOut = false;
    _demoExitFails = 0;
    _demoExitLock = null;
    // 先標好再登入：signIn 一送出「登入了」，App 馬上就會問 kioskPairMe（Codex P2）
    _demoPaired = true;
    await signIn(_pairedEmail, '');
    return _demoPairAt.storeName;
  }

  @override
  bool get isPairedKioskAccount => _demoPaired;
  @override
  bool get isSharedTablet => _demoPaired && _demoPairUse == TabletUse.shared;

  @override
  Future<KioskPairMe> kioskPairMe() async => _demoPaired
      ? KioskPairMe(
          paired: true,
          active: !_demoPairOut,
          use: _demoPairUse,
          name: _demoPairName,
          attendance: !_demoPairOut && _attEnabled.contains(_demoPairAt.storeId))
      : KioskPairMe.none;

  @override
  Future<Map<String, TabletUse>> kioskPairedUses(String storeId) async => Map.of(_demoUses);

  @override
  Future<void> renameKiosk(String kioskId, String name, {required String seen}) async {
    _roGuard();
    if (_isManager || _isStaff || _isKiosk) throw Exception('message: 只有老闆能改店裡平板的名字,');
    final n = name.trim();
    if (n.isEmpty) throw Exception('message: 請輸入平板的名字,');
    final i = _kiosks.indexWhere((k) => k.id == kioskId);
    if (i < 0) return;
    final k = _kiosks[i];
    final now = k.accountName ?? k.name;
    if (now != seen) throw StaleWrite('這台平板剛剛在別的地方改名叫「$now」，這次沒有存');
    _kiosks[i] = KioskInfo(
        id: k.id,
        name: n,
        active: k.active,
        createdAt: k.createdAt,
        lastSeenAt: k.lastSeenAt,
        accountUserId: k.accountUserId,
        accountName: n);
  }

  @override
  Future<bool> kioskExitPinStatus(String storeId) async => _demoExitPin != null;

  @override
  Future<void> kioskExitPinSet(String storeId, String pin) async {
    _roGuard();
    if (_isManager || _isStaff || _isKiosk) throw Exception('message: 只有老闆能設定平板的退出密碼,');
    final bad = exitPinProblem(pin);
    if (bad != null) throw Exception('message: $bad,');
    _demoExitPin = pin;
  }

  @override
  Future<KioskExitResult> kioskPairExit(String pin) async {
    await Future.delayed(const Duration(milliseconds: 300));
    if (!_demoPaired || _demoPairOut) throw Exception('message: 只有配對的平板能用,');
    final now = DateTime.now();
    final lock = _demoExitLock;
    if (lock != null && lock.isAfter(now)) {
      return KioskExitResult(result: 'locked', remaining: 0, lockedUntil: lock, message: '退出密碼錯太多次，請 5 分鐘後再試');
    }
    if (pin != (_demoExitPin ?? '2580')) {
      _demoExitFails++;
      if (_demoExitFails >= 5) {
        _demoExitFails = 0;
        _demoExitLock = now.add(const Duration(minutes: 5));
        return KioskExitResult(result: 'locked', remaining: 0, lockedUntil: _demoExitLock, message: '退出密碼錯太多次，請 5 分鐘後再試');
      }
      return KioskExitResult(
          result: 'wrong', remaining: 5 - _demoExitFails, message: '退出密碼不對，再錯 ${5 - _demoExitFails} 次會先鎖住');
    }
    await disableKiosk(_demoPairId);
    return const KioskExitResult(result: 'ok');
  }

  @override
  Future<KioskMine?> kioskMine() async {
    if (!_isKiosk) return null;
    if (_demoPaired) {
      if (_demoPairOut) return null;
      final at = _demoPairAt;
      return KioskMine(
          kioskId: _demoPairId,
          storeId: at.storeId,
          storeName: at.storeName,
          kioskName: _demoPairName,
          error: _attEnabled.contains(at.storeId) ? null : '${at.storeName}打卡尚未開啟');
    }
    return _kioskXc
        ? const KioskMine(
            kioskId: 'demo-kiosk-xc',
            storeId: 'xc',
            storeName: _xcName,
            kioskName: '示範公用帳號',
            error: '$_xcName打卡尚未開啟',
          )
        : const KioskMine(
            kioskId: 'demo-kiosk-yc',
            storeId: 'yc',
            storeName: _ycName,
            kioskName: '示範公用帳號',
          );
  }

  @override
  Future<PinPunchResult?> pinCheck(String pin) => _pinPunch(pin, 'check');

  @override
  Future<PinPunchResult> pinPunch(String pin, {String? type}) async => (await _pinPunch(pin, type))!;

  /// [type]：'check'＝只核對密碼、回系統猜的；'in'／'out'＝員工自己按的；null＝系統判斷（ops 0254）
  Future<PinPunchResult?> _pinPunch(String pin, String? type) async {
    if (!_isKiosk) throw Exception('message: 只有店裡的打卡用帳號可以用密碼打卡,');
    if (_kioskXc) throw Exception('message: $_xcName打卡尚未開啟,');
    final store = _demoPaired ? _demoPairAt : null;
    if (store != null && !_attEnabled.contains(store.storeId)) throw Exception('message: ${store.storeName}打卡尚未開啟,');
    final now = DateTime.now();
    final lock = _pinLockedUntil;
    if (lock != null && lock.isAfter(now)) {
      return PinPunchResult(
        result: 'locked',
        lockedUntil: lock,
        message: '密碼連錯 5 次，請 ${lock.difference(now).inSeconds + 1} 秒後再試',
      );
    }
    // ops 0131：靠密碼認人（同店不會重複）
    final active = {
      for (final p in (await shiftMonth(store?.storeId ?? 'yc', now)).people)
        if (p.active) p.id: p.label,
    };
    final personId = _pins.entries
        .where((e) => e.value == pin && active.containsKey(e.key))
        .firstOrNull
        ?.key;
    if (personId == null) {
      _pinFails++;
      if (_pinFails >= 5) {
        _pinFails = 0;
        _pinLockedUntil = now.add(const Duration(minutes: 1));
        return PinPunchResult(
          result: 'locked',
          lockedUntil: _pinLockedUntil,
          message: '密碼連錯 5 次，請 1 分鐘後再試',
        );
      }
      return PinPunchResult(
        result: 'wrong',
        remaining: 5 - _pinFails,
        message: '找不到這組密碼，還可以試 ${5 - _pinFails} 次。忘記密碼請找店長重設',
      );
    }
    final name = active[personId]!;
    _pinFails = 0;
    final guess = _pinLast[personId] == 'in' ? 'out' : 'in';
    // 跟正式版 ops 0254 一樣：10 分鐘內再按同一種＝重複，先記下來等店長確認、不計入工時
    // （GPT63-02：示範版同一分鐘按兩次上班，兩筆都算正常）。上一筆照店長更正後的類別
    final prev = _pinPunches.where((r) => _pinPerson[r.punchId] == personId).lastOrNull;
    final prevType = prev == null ? null : _pinType(prev);
    final recent = prev != null && now.difference(prev.punchedAt) < const Duration(minutes: 10);
    if (type == 'check') {
      return PinPunchResult(
          result: 'check',
          personName: name,
          punchType: guess,
          remaining: 5,
          message: recent ? '${now.difference(prev.punchedAt).inMinutes} 分鐘前打過${punchTypeLabel(prevType!)}卡' : '');
    }
    final dup = recent && (type == null || type == prevType);
    final punchType = dup ? prevType! : type ?? guess;
    _pinLast[personId] = punchType;
    final biz = DateTime(now.year, now.month, now.day - (beforeBizCutoff(now.hour * 60 + now.minute) ? 1 : 0));
    final id = 'pin${_seq++}';
    _pinPerson[id] = personId;
    _pinPunches.add(
      AttendanceExportRow(
        businessDate: biz,
        personName: name,
        punchType: punchType,
        punchedAt: now,
        storeName: store?.storeName ?? _ycName,
        source: 'pin',
        status: dup ? 'pending' : 'ok',
        flags: dup ? 'duplicate' : '',
        counted: !dup,
        punchId: id,
      ),
    );
    return PinPunchResult(
      result: 'ok',
      personName: name,
      punchType: punchType,
      punchedAt: now,
      status: dup ? 'pending' : 'ok',
      flags: dup ? const ['duplicate'] : const [],
      remaining: 5,
      message: dup ? '10 分鐘內打過了，這筆先記下來，等店長確認' : '',
    );
  }

  @override
  Future<List<PinStatus>?> pinStatus(String storeId) async {
    if (_isKiosk) return const [];
    final m = await shiftMonth(storeId, DateTime.now());
    return [
      for (final p in m.people)
        if (p.id == _mePid || _can('attendance', storeId))
          PinStatus(
            personId: p.id,
            name: p.label,
            active: p.active,
            hasPin: _pins.containsKey(p.id),
            // 示範：_mePid 是登入的這個人；店長不能設自己的；員工本人只有還沒設的時候能自己設
            canSet: _isStaff && !_can('attendance', storeId)
                ? !_pins.containsKey(p.id)
                : !(_isManager && p.id == _mePid),
            mine: p.id == _mePid,
          ),
    ];
  }

  @override
  Future<PinSetResult> pinSet(String personId, String? pin) async {
    _roGuard();
    if (_isManager && personId == _mePid)
      throw Exception('message: 店長的打卡密碼請老闆設定,');
    if (_isStaff && personId != _mePid && !_can('attendance'))
      throw Exception('message: 沒有權限設定這個人的打卡密碼,');
    if (pin != null && !RegExp(r'^[0-9]{4}$').hasMatch(pin))
      throw Exception('message: 打卡密碼要是 4 位數字,');
    // ops 0131：同店不能跟別人一樣；本人設過之後要店長重設
    if (_isStaff && _pins.containsKey(personId) && !_can('attendance')) {
      return const PinSetResult(
        result: 'reset_needed',
        message: '已經設過打卡密碼了。忘記或想換，請找店長重設',
      );
    }
    if (pin != null && isWeakPunchPin(pin)) {
      return const PinSetResult(
        result: 'rejected',
        message: '這組太好猜了，請換一組（不能四個數字都一樣，也不能是連號）',
      );
    }
    if (pin != null &&
        _pins.entries.any((e) => e.key != personId && e.value == pin)) {
      return const PinSetResult(result: 'rejected', message: '這組密碼不能用，請換一組');
    }
    var v = pin;
    while (v == null ||
        isWeakPunchPin(v) ||
        _pins.entries.any((e) => e.key != personId && e.value == v)) {
      // 瀏覽器的時間沒有微秒（一直是 0）：原本永遠是 1000，第二個人就卡住；改用亂數
      v = (1000 + _pinRandom.nextInt(9000)).toString();
    }
    _pins[personId] = v;
    return PinSetResult(result: 'ok', pin: pin == null ? v : null);
  }

  @override
  Future<void> pinClear(String personId) async {
    _roGuard();
    if (_isStaff && !_can('attendance') || (_isManager && personId == _mePid))
      throw Exception('message: 沒有權限,');
    _pins.remove(personId);
  }

  @override
  Future<KioskCode> kioskCode(String kioskId, String secret) async {
    final now = DateTime.now();
    final w = now.millisecondsSinceEpoch ~/ 30000;
    return KioskCode(
      storeName: _ycName,
      kioskName: '示範打卡機',
      window: w,
      code: w.toRadixString(16).padLeft(16, '0'),
      serverTime: now,
      validUntil: DateTime.fromMillisecondsSinceEpoch((w + 1) * 30000),
    );
  }

  final Set<String> _punchExempt = {};
  @override
  Future<Set<String>> punchExemptIds(String storeId) async => {..._punchExempt};
  @override
  Future<void> setPunchExempt(
    String storeId,
    String personId,
    bool exempt,
  ) async {
    _roGuard();
    if (_isStaff || _isManager) throw Exception('message: 不用打卡只有老闆能設,');
    exempt ? _punchExempt.add(personId) : _punchExempt.remove(personId);
  }

  @override
  Future<List<StaffEntry>> staffDirectory(String storeId) async =>
      [for (final e in await _staffAll(storeId)) if (_can('staff', storeId) || e.personId == _mePid) e];

  /// 全部的人：算薪水、保費、離職日用的，跟登入的人看不看得到員工資料無關（同資料庫的函式）
  Future<List<StaffEntry>> _staffAll(String storeId) async {
    final m = await shiftMonth(storeId, DateTime.now());
    // 示範一位已停用（離職）的人：員工資料頁只有停用或已填離職日的人才顯示離職日
    final left = ShiftPerson(
      id: 'x0',
      name: '示範已離職',
      kind: 'part',
      sortOrder: 99,
      active: false,
    );
    return [
      for (final p in [...m.people, if (!_fresh) left])
          StaffEntry(
            personId: p.id,
            name: p.label,
            kind: p.kind,
            active: p.active,
            hireDate: _hire.containsKey(p.id) ? _hire[p.id] : p.hireDate,
            phone: _hr[p.id]?['phone'] as String?,
            emergencyContact: _hr[p.id]?['ec'] as String?,
            emergencyPhone: _hr[p.id]?['ep'] as String?,
            leaveDate: _hr.containsKey(p.id)
                ? _hr[p.id]!['leave'] as DateTime?
                : (p == left ? DateTime(2026, 10, 31) : null),
            payType: _hr[p.id]?['pay'] as String?,
            nationalId: _ident[p.id]?['id'],
            bankCode: _ident[p.id]?['bank'],
            bankAccount: _ident[p.id]?['acct'],
            rateEffectiveFrom: _rates[p.id]?.firstOrNull?.effectiveFrom,
            ratePayType: _rates[p.id]?.firstOrNull?.payType,
            rateAmount: _rates[p.id]?.firstOrNull?.amount,
            insuredSalary: _rates[p.id]?.firstOrNull?.insuredSalary,
            canSeePay: _can('payroll', storeId),
            // 班表上已經對應的帳號也算（第四份報告 Q17：阿凱已經對應店長帳號，詳情頁還寫沒連結）
            userId: _bound[p.id]?.user ?? p.userId,
            userName: _bound[p.id]?.name ?? (p.userId == null ? null : _demoMembers.where((x) => x.userId == p.userId).firstOrNull?.displayName),
            userVerified: _verified.contains(p.id) || (_bound[p.id] == null && p.userId != null && p.userVerified),
          ),
    ];
  }

  @override
  Future<int> stopDepartedAccounts(String storeId) async {
    _roGuard();
    if (_isStaff && !_can('staff', storeId)) throw Exception('message: 只有老闆或店長能處理離職員工的帳號,');
    final today = bizToday(); // 台灣的營業日：用裝置自己的日期，時區不同的時候會差一天
    final gone = {
      for (final e in await staffDirectory(storeId))
        if (e.userId != null && e.leaveDate != null && e.leaveDate!.isBefore(today)) e.userId!
    };
    var n = 0;
    for (final (i, m) in _demoMembers.indexed) {
      if (!m.active || m.role == Role.owner || m.userId == currentUserId || !gone.contains(m.userId)) continue;
      _demoMembers[i] = MemberInfo(
          userId: m.userId,
          displayName: m.displayName,
          role: m.role,
          active: false,
          email: m.email,
          perms: m.perms,
          effective: m.effective,
          label: m.label,
          kiosk: m.kiosk);
      n++;
    }
    return n;
  }

  @override
  Future<void> verifyBinding(
    String personId,
    String userId, {
    bool verify = true,
  }) async {
    _roGuard();
    if (_isStaff && !_can('staff')) throw Exception('message: 只有老闆能確認帳號綁定,');
    if (_bound[personId]?.user != userId)
      throw Exception('message: 這個名字綁定的帳號已經換了，請重新整理,');
    verify ? _verified.add(personId) : _verified.remove(personId);
  }

  @override
  Future<void> saveStaffHr(
    String storeId,
    String personId, {
    String? phone,
    String? emergencyContact,
    String? emergencyPhone,
    DateTime? leaveDate,
    String? payType,
    Set<String>? only,
  }) async {
    _roGuard();
    final old = _hr[personId];
    bool w(String k) => only == null || only.contains(k) || old == null;
    _hr[personId] = {
      'phone': w('phone') ? phone : old!['phone'],
      'ec': w('ec') ? emergencyContact : old!['ec'],
      'ep': w('ep') ? emergencyPhone : old!['ep'],
      'leave': w('leave') ? leaveDate : old!['leave'],
      'pay': payType ?? old?['pay'],
    };
  }

  @override
  Future<void> saveHireDate(String storeId, String personId, DateTime? hireDate, {({DateTime? date})? seen}) async {
    _roGuard();
    if ((_isStaff || _isManager) && !_can('staff', storeId)) throw Exception('message: 沒有權限修改到職日,');
    if (seen != null) {
      final now = (await staffDirectory(storeId)).where((e) => e.personId == personId).firstOrNull?.hireDate;
      if (now != seen.date) throw hireDateStale(now);
    }
    _hire[personId] = hireDate;
  }

  @override
  Future<List<PayRate>> payRates(String personId) async =>
      List.of(_rates[personId] ?? const []);

  @override
  Future<Map<String, List<PayRate>>> storePayRates(String storeId) async {
    if (_barred('payroll', storeId)) return const {};
    final m = await shiftMonth(storeId, DateTime.now());
    return {for (final p in m.people) p.id: List.of(_rates[p.id] ?? const <PayRate>[])};
  }

  @override
  Future<void> addPayRate(String storeId, String personId, PayRate r) async {
    _roGuard();
    final list = _rates.putIfAbsent(personId, () => []);
    if (list.any((x) => x.effectiveFrom == r.effectiveFrom)) {
      throw Exception(
        'message: duplicate key value violates unique constraint "staff_pay_rates_person_id_effective_from_key",',
      );
    }
    list.add(
      PayRate(
        id: 'r${_seq++}',
        effectiveFrom: r.effectiveFrom,
        payType: r.payType,
        amount: r.amount,
        insuredSalary: r.insuredSalary,
        pensionSelfRate: r.pensionSelfRate,
        note: r.note,
      ),
    );
    list.sort((a, b) => b.effectiveFrom.compareTo(a.effectiveFrom));
  }

  @override
  Future<void> updatePayRate(PayRate r) async {
    _roGuard();
    for (final list in _rates.values) {
      final i = list.indexWhere((x) => x.id == r.id);
      if (i < 0) continue;
      if (list.any((x) => x.id != r.id && x.effectiveFrom == r.effectiveFrom)) {
        throw Exception(
          'message: duplicate key value violates unique constraint "staff_pay_rates_person_id_effective_from_key",',
        );
      }
      list[i] = r;
      list.sort((a, b) => b.effectiveFrom.compareTo(a.effectiveFrom));
      return;
    }
    throw Exception('message: 沒有權限修改這筆薪資,');
  }

  @override
  Future<void> deletePayRate(String id) async {
    _roGuard();
    for (final l in _rates.values) {
      l.removeWhere((r) => r.id == id);
    }
  }

  @override
  Future<void> saveStaffIdentity(
    String storeId,
    String personId, {
    String? nationalId,
    String? bankCode,
    String? bankAccount,
  }) async {
    _roGuard();
    _ident[personId] = {
      'id': nationalId,
      'bank': bankCode,
      'acct': bankAccount,
    };
  }

  // ---------------- 離職清單、時薪的特休時數（同資料庫 0369） ----------------
  final _leaveDayHours = <String, double?>{};
  final _leaveTicks = <String, Map<String, StaffLeaveTick>>{};

  /// 時薪的特休：一天幾小時 × 幾天（沒填幾小時＝不算錢）
  double _leavePaidHours(String personId, String type, int days) => type == 'hourly' ? (_leaveDayHours[personId] ?? 0) * days : 0;

  @override
  Future<List<StaffLeaveTodo>?> staffLeaveTodo(String storeId) async {
    if (!_can('staff', storeId)) return null;
    final today = bizToday(), out = <StaffLeaveTodo>[];
    for (final e in await staffDirectory(storeId)) {
      final gone = e.leaveDate;
      if (gone == null || gone.isBefore(today.subtract(const Duration(days: 120)))) continue;
      final month = DateTime(gone.year, gone.month);
      // 沒設定過特休的人不知道剩幾天（null）；到職未滿半年的沒有特休
      final hired = e.hireDate, set = e.kind == 'full' && (!_addedByUser(e.personId) || _leaveAdj.containsKey(e.personId));
      final left = set
          ? _leaveEnd(e.personId, month).clamp(0, 60).toDouble()
          : hired != null && DateTime(hired.year, hired.month + 6, hired.day).isAfter(gone)
          ? 0.0
          : null;
      final t = _leaveTicks[e.personId];
      out.add(StaffLeaveTodo(
        personId: e.personId,
        name: e.name,
        leaveDate: gone,
        specialLeft: left,
        specialAmount: left == null || left <= 0 || e.rateAmount == null
            ? null
            : switch (e.ratePayType) {
                'monthly' => roundYuan(e.rateAmount! / 30 * left).toDouble(),
                'daily' => roundYuan(e.rateAmount! * left).toDouble(),
                _ => _leaveDayHours[e.personId] == null ? null : roundYuan(e.rateAmount! * _leaveDayHours[e.personId]! * left).toDouble(),
              },
        payMonth: month,
        payStatus: _payStatus[_payKey(storeId, month)] ?? 'none',
        insurance: t?['insurance'],
        leave: t?['leave'],
        pay: t?['pay'],
      ));
    }
    return out..sort((a, b) => b.leaveDate.compareTo(a.leaveDate));
  }

  @override
  Future<void> setStaffLeaveCheck(String personId, String item, bool done) async {
    _roGuard();
    final t = _leaveTicks.putIfAbsent(personId, () => {});
    done ? t[item] = StaffLeaveTick(DateTime.now(), _isManager ? '示範店長' : '示範老闆') : t.remove(item);
  }

  @override
  Future<Map<String, double?>?> leaveDayHours(String storeId) async => Map.of(_leaveDayHours);

  @override
  Future<void> setLeaveDayHours(String storeId, String personId, double? hours, {required double? was}) async {
    _roGuard();
    final now = _leaveDayHours[personId];
    if (now != was && now != hours) throw leaveHoursStale(now);
    _leaveDayHours[personId] = hours;
  }

  // ---------------- 薪資（示範：人名、金額都是虛構的） ----------------
  // 公版新店的加班費預設依勞基法（ops 0189，#18）；兩家店照舊固定時薪 200
  var _payOt = PayrollSettings(otMode: AppConfig.selfSignup ? 'lsa' : 'fixed');
  // 薪資單抬頭的公司名稱每家店一個（第四份報告 Q29：在示範酒吧設了公司名稱，示範咖啡館的薪資單也帶到）
  final _payCompany = <String, String>{};
  final _payRows =
      <String, Map<String, PayrollRow>>{}; // 'store|yyyy-mm' → 人 → 列
  final _payStatus = <String, String>{};
  // 店長先建立草稿時，自己那一列留給老闆帶入。尚未帶入也不能漏掉這個人直接發布。
  final _payPendingSelf = <String, ShiftPerson>{};
  // 示範：一位還沒有薪率的在職人員（應計薪名單會缺他，老闆設成不計薪或補薪率後才能發布）
  static const _payNoRateId = 'demo-no-rate', _payNoRateName = '新來的（示範）', _payNoRateShifts = 3;
  final _payExempt = <String>{};
  // 公版的範例店沒有這個人（試用報告 2026-12-02：薪資、損益提到他，員工資料卻找不到）；兩家店自己的示範照舊
  bool _payNoRateMissing(String storeId) =>
      !AppConfig.selfSignup && storeId == 'yc' && !_payExempt.contains(_payNoRateId);
  // 已發布的月份用發布當時的名單：之後才出現的人不算缺漏、也不列出
  bool _payNoRateShown(String k, String storeId) =>
      !AppConfig.selfSignup && storeId == 'yc' && _payStatus[k] == 'draft';
  String _payKey(String storeId, DateTime m) => '$storeId|${m.year}-${m.month}';

  /// 範例店已經有一份發布過的薪資（前兩個月那一份）：員工的薪資單、老闆店長的薪資頁看的是同一份。
  /// 原本員工那邊另外編一份上個月的，店裡卻寫上個月還沒建立，金額、工時都對不起來（全店實測 2026-12-30 C03）；
  /// 上個月照舊還沒建立，留給人自己試
  final bool paidMonth;
  Future<void>? _paidSeed;
  DateTime get _paidMonth => DateTime(bizToday().year, bizToday().month - 2);
  Future<void> _ensurePaid() => !paidMonth || _fresh ? Future.value() : _paidSeed ??= () async {
        final m = _paidMonth, k = _payKey('yc', m);
        if (_payStatus[k] != null) return;
        final sm = await shiftMonth('yc', m);
        final rows = <String, PayrollRow>{
          for (final (i, p) in sm.people.indexed)
            if (_seedPerson(p.id)) p.id: _payDraft('yc', m, i, p, null, await _payInput('yc', m, sm, p.id)),
        };
        if (_payStatus[k] != null) return;
        _payRows[k] = {for (final e in rows.entries) e.key: _payCalc(e.value, status: 'published')};
        _payStatus[k] = 'published';
      }();

  /// 這個人在 [month] 以前最近一個月的薪資列（同正式 payroll_prepare：新的月份先帶上個月的勞保、健保、眷屬健保）
  PayrollRow? _payPrev(String storeId, String personId, DateTime month) {
    for (var i = 1; i <= 36; i++) {
      final m = DateTime(month.year, month.month - i);
      if (paidMonth && storeId == 'yc' && m == _paidMonth && !_fresh) continue; // 範例那一份不算，自己建的第一個月照舊帶範例保費
      final r = _payRows[_payKey(storeId, m)]?[personId];
      if (r != null) return r;
    }
    return null;
  }

  /// 帶上個月的勞保、健保、眷屬健保（和舊的合併勞健保欄）；其餘從 0 開始；兩家店的日薪不扣（第四份報告 Q26，同正式 0127、0372）
  PayExtras _payCarryIns(PayrollRow prev, String payType) => !insuredPayType(payType)
      ? const PayExtras()
      : PayExtras(
          laborIns: prev.extras.laborIns,
          healthIns: prev.extras.healthIns,
          dependentsIns: prev.extras.dependentsIns);
  /// 店長自己那一列（原本拿第一列＝老闆阿明；掌櫃全 10 情境重測 P0 #2）
  String? _paySelf(String k) => _isManager ? _mePid : null;
  void _payNeedManager(String storeId) {
    if ((_isStaff || _isManager) && !_can('payroll', storeId)) throw Exception('message: 只有老闆、店長能看薪資, code: 42501,');
  }

  int _payRevision = 0;
  PayrollRow _payCalc(PayrollRow r, {String? status}) {
    final days = r.daysOverride ?? r.autoDays,
        hours = r.hoursOverride ?? r.autoHours;
    final lv = LeaveCut.of(r.payType, r.baseAmount,
        sick: r.leave.sick, personal: r.leave.personal, empDays: r.employedDays, override: r.leave.override);
    final g = payrollTotal(
      payType: r.payType,
      base: r.baseAmount,
      days: days,
      hours: hours,
      otHours: r.otHours,
      otHours2: r.otHours2,
      otMode: r.otMode,
      otRate: r.otRate,
      bonus: r.bonus,
      insurance: r.insurance,
      deduction: r.deduction,
      extras: r.extras,
      lsa: r.lsa,
      empDays: r.employedDays,
      pensionSelf: r.pensionSelf,
      leaveCut: lv.amount,
    );
    return PayrollRow(
      personId: r.personId,
      name: r.name,
      kind: r.kind,
      status: status ?? r.status,
      payType: r.payType,
      baseAmount: r.baseAmount,
      scheduleBased: r.scheduleBased,
      autoDays: r.autoDays,
      autoHours: r.autoHours,
      daysOverride: r.daysOverride,
      hoursOverride: r.hoursOverride,
      days: days,
      hours: hours,
      otHours: r.otHours,
      otHours2: r.otHours2,
      otMode: r.otMode,
      otRate: r.otRate,
      bonus: r.bonus,
      insurance: r.insurance,
      deduction: r.deduction,
      extras: r.extras,
      slipName: r.slipName,
      note: r.note,
      autoOtHours: r.autoOtHours,
      autoOtHours2: r.autoOtHours2,
      otManual: r.otManual,
      lsa: r.lsa,
      lsaAuto: r.lsaAuto,
      lsaDays: r.lsaDays,
      lsaManual: r.lsaManual,
      empDays: r.empDays,
      empDaysOverride: r.empDaysOverride,
      pensionMonth: r.pensionMonth,
      pensionOverride: r.pensionOverride,
      holidays: r.holidays,
      payDays: r.payDays,
      leaveHours: r.leaveHours,
      leave: lv,
      gross: g?.toDouble(),
      editable: (status ?? r.status) == 'draft',
      missingRate: r.baseAmount == null,
      updatedAt: DateTime.now(),
      updatedAtRaw: 'demo-pay-${++_payRevision}',
    );
  }

  @override
  Future<PayrollSettings> payrollSettings(String storeId) async {
    _payNeedManager(storeId);
    return PayrollSettings(
        otMode: _payOt.otMode,
        otRate: _payOt.otRate,
        companyName: _payCompany[storeId],
        holMonthly: _payOt.holMonthly,
        holHourly: _payOt.holHourly);
  }

  @override
  Future<void> setPayrollOvertime(
    String storeId,
    String mode,
    double rate,
  ) async {
    _roGuard();
    _payNeedManager(storeId);
    _payOt = PayrollSettings(
      otMode: mode,
      otRate: rate,
      companyName: _payOt.companyName,
      holMonthly: _payOt.holMonthly,
      holHourly: _payOt.holHourly,
    );
  }

  @override
  Future<void> setPayrollHoliday(String storeId, String monthly, String hourly, {PayrollSettings? seen}) async {
    _roGuard();
    if (_isStaff || _isManager) throw Exception('message: 國定假日的算法只有老闆能改,');
    if (seen != null && (seen.holMonthly, seen.holHourly) != (_payOt.holMonthly, _payOt.holHourly)) {
      throw const StaleWrite('你打開之後，國定假日的算法剛剛被改過。為了不蓋掉，這次沒有存');
    }
    _payOt = PayrollSettings(
        otMode: _payOt.otMode, otRate: _payOt.otRate, companyName: _payOt.companyName, holMonthly: monthly, holHourly: hourly);
  }

  /// 鎖起來的月份薪資也不能改（同 ops 0366）
  void _payLock(String storeId, DateTime month) {
    if (monthLocked(storeId, month)) throw Exception('message: ${month.year}-${month.month.toString().padLeft(2, '0')} 已月結鎖帳，薪資不能改,');
  }

  @override
  Future<int> preparePayroll(String storeId, DateTime month) async {
    _roGuard();
    _payNeedManager(storeId);
    _payLock(storeId, month);
    await _ensurePaid();
    final k = _payKey(storeId, month);
    if (_payStatus[k] == 'published')
      throw Exception('message: 這個月已經發布，要先由老闆重新開啟,');
    final sm = await shiftMonth(storeId, month);
    // 先讀完班表再一次更新草稿，避免等待上月班表時蓋到剛發布或手動改過的薪資。
    final inputs = {for (final p in sm.people) p.id: await _payInput(storeId, month, sm, p.id)};
    if (_payStatus[k] == 'published') {
      throw Exception('message: 這個月已經發布，要先由老闆重新開啟,');
    }
    final rows = _payRows.putIfAbsent(k, () => {});
    _payPendingSelf.remove(k);
    for (final (i, p) in sm.people.indexed) {
      final old = rows[p.id];
      if (old == null && _payExempt.contains(p.id)) continue;
      if (p.id == _paySelf(k)) {
        if (old == null) _payPendingSelf[k] = p;
        continue;
      }
      rows[p.id] = _payDraft(storeId, month, i, p, old, inputs[p.id]!);
    }
    _payStatus[k] = 'draft';
    return rows.length;
  }

  Future<void> _payWrite(String storeId, DateTime month, ShiftMonth sm, int i, ShiftPerson p) async {
    final k = _payKey(storeId, month), old = _payRows[k]?[p.id];
    if (old == null) return;
    _payRows[k]![p.id] = _payDraft(storeId, month, i, p, old, await _payInput(storeId, month, sm, p.id));
  }

  /// 一個人的計薪來源（同資料庫 app.payroll_prepare_inputs）：班表＋核准的加班；最後工作日之後的班不算
  Future<({List<PayDay> days, int work, int leave, double sick, double personal, double hours, double ot, ({double? days}) emp})> _payInput(
      String storeId, DateTime month, ShiftMonth sm, String personId) async {
    final first = DateTime(month.year, month.month), last = DateTime(month.year, month.month + 1, 0);
    final by = await _schedByDayWithLead(storeId, month, sm, personId);
    final e = (await _staffAll(storeId)).where((x) => x.personId == personId).firstOrNull;
    final hire = e?.hireDate, gone = e?.leaveDate;
    bool on(DateTime d) => gone == null || !d.isAfter(gone);
    final ot = <DateTime, double>{};
    if (storeId == _otStore) {
      for (final o in _ot) {
        final d = DateTime(o.businessDate.year, o.businessDate.month, o.businessDate.day);
        if (o.personId == personId && o.status == 'approved' && !d.isBefore(DateTime(month.year, month.month, 2 - first.weekday)) && !d.isAfter(last)) {
          ot[d] = (ot[d] ?? 0) + (o.approvedHours ?? 0);
        }
      }
    }
    final days = <PayDay>[
      for (final x in by.entries)
        if (on(x.key)) (day: x.key, hours: x.value, ot: ot[x.key] ?? 0, sched: true),
      for (final x in ot.entries)
        if (!by.containsKey(x.key) || !on(x.key)) (day: x.key, hours: 0, ot: x.value, sched: false),
    ]..sort((a, b) => a.day.compareTo(b.day));
    final mine = days.where((d) => !d.day.isBefore(first));
    final from = hire != null && hire.isAfter(first) ? hire : first;
    final to = gone != null && gone.isBefore(last) ? gone : last;
    int dayNo(DateTime d) => DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
    final n = to.isBefore(from) ? 0 : dayNo(to) - dayNo(from) + 1;
    double absent(String m) => (sm.marks[personId] ?? const <int, String>{})
        .entries
        .where((e) => e.value == m && on(DateTime(month.year, month.month, e.key)))
        .length
        .toDouble();
    return (
      days: days,
      work: mine.where((d) => d.sched).length,
      leave: sm.leaveDays(personId),
      sick: absent('病假'),
      personal: absent('事假'),
      hours: mine.fold<int>(0, (a, d) => a + (d.hours * 60).round()) / 60,
      ot: mine.fold<double>(0, (a, d) => a + d.ot),
      emp: (days: n >= last.day ? null : n.toDouble()),
    );
  }

  /// 這個人這個月有上班的國定假日怎麼算（同資料庫 app.payroll_holidays_of）
  final _payHol = <String, Map<DateTime, HolidayPay>>{};
  List<HolidayPay> _payHolidays(DateTime month, String personId, String payType, List<PayDay> days) {
    bool inMonth(DateTime d) => d.year == month.year && d.month == month.month;
    final hours = {
      for (final d in days)
        if (inMonth(d.day) && (payType != 'monthly' || d.sched)) d.day: d.hours + d.ot,
    };
    final def = payType == 'monthly' ? _payOt.holMonthly : _payOt.holHourly;
    final mine = _payHol[personId] ?? const <DateTime, HolidayPay>{};
    return [
      for (final d in lsaHolidays)
        if (hours[d] case final h?)
          HolidayPay(day: d, name: lsaHolidayName(d), hours: h, choice: mine[d]?.choice ?? def, moveTo: mine[d]?.moveTo),
      for (final c in mine.values)
        if (c.moveTo case final to? when hours.containsKey(to))
          HolidayPay(day: to, name: c.name, hours: hours[to]!, choice: 'double', from: c.day),
    ]..sort((a, b) => a.day.compareTo(b.day));
  }

  /// 一個人的薪資草稿（同資料庫 app.payroll_write_draft）
  PayrollRow _payDraft(String storeId, DateTime month, int i, ShiftPerson p, PayrollRow? old,
      ({List<PayDay> days, int work, int leave, double sick, double personal, double hours, double ot, ({double? days}) emp}) src) {
    // 自己開的新店沒填薪率就維持缺薪率，只有範例店會補示範金額。
    final rate = _rateFor(p.id, month);
    final type = rate?.payType ?? (!_fresh && i == 0 ? 'daily' : (p.kind == 'part' ? 'hourly' : 'monthly'));
    final base = rate?.amount ?? (_fresh ? null : switch (type) {
      'daily' => 1800.0,
      'monthly' => 36000.0 + i * 1000,
      _ => 200.0,
    });
    final hols = _payOt.otMode == 'lsa' ? _payHolidays(month, p.id, type, src.days) : const <HolidayPay>[];
    final la = _payOt.otMode != 'lsa' || (type == 'monthly' && hols.isEmpty)
        ? null
        : classifyPayDays(month, src.days, payType: type, doubled: doubledDays(month, hols));
    final lsaAuto = la?.hours.halfRounded();
    final sameKind = old == null || (old.payType == 'monthly') == (type == 'monthly');
    final lsaKeep = old != null && sameKind && keepScheduleExtras(old);
    // 月薪的加班用核准紀錄；時薪、日薪的加進那天的時數（ops 0360）
    final approved = type == 'monthly' && storeId == _otStore && _seedPerson(p.id) ? _demoOt(p.id, month) : null;
    final useApproved = approved != null && !(old?.otManual ?? false);
    // 示範：勞保、健保、眷屬健保跟正式的一樣先帶上個月的（第四份報告 Q26：原本每個月都給同一組數字，改過的不會帶過去）；
    // 前面都沒有月份的才給一組範例數字，畫面才看得到新格式
    final prev = old == null ? _payPrev(storeId, p.id, month) : null;
    final ex =
        old?.extras ??
        (prev != null
            ? _payCarryIns(prev, type)
            // 自己新增的人跟正式版一樣從空的開始（原本也給範例保費，還沒上班的人變成實發 −449；第三份報告 2026-12-30）
            : _fresh || !_seedPerson(p.id)
            ? const PayExtras()
            : type == 'monthly'
            ? PayExtras(
                // 全勤只放在已經發布的那一份（看得到薪資單長什麼樣子）：自己建的月份不放，
                // 不然先建哪個月，金額會差兩筆全勤，也跟預估對不起來（GPT 驗收 ZD30-01）
                attendanceBonus: paidMonth && storeId == 'yc' && month == _paidMonth ? 1000 : 0,
                laborIns: 916,
                healthIns: 568,
                dependentsIns: i == 1 ? 568 : 0,
              )
            : type == 'hourly'
            ? const PayExtras(laborIns: 277, healthIns: 172)
            : const PayExtras());
    // 自提：自己已經加了一筆自提的支出就不再自動扣（同 ops 0360）
    final self = hasSelfPensionItem(ex.items) ? null : pensionSelfMonth(month, rate, fullTime: p.kind == 'full');
    return _payCalc(
      PayrollRow(
        personId: p.id,
        name: p.label,
        slipName: (p.fullName ?? '').isEmpty ? p.name : p.fullName!,
        kind: p.kind,
        payType: type,
        baseAmount: base,
        // 兩家店改為日薪時依照正式版清掉保費，其他手填的收支仍然保留；公版的日薪照樣扣（ops 0372）
        extras: !insuredPayType(type)
            ? PayExtras(attendanceBonus: ex.attendanceBonus, incomeTax: ex.incomeTax, cashPaid: ex.cashPaid, items: ex.items)
            : ex,
        scheduleBased: true,
        autoDays: type == 'daily' ? (src.work + src.leave).toDouble() : null,
        autoHours: type == 'hourly' ? (src.hours * 2).round() / 2 + src.ot + _leavePaidHours(p.id, type, src.leave) : null,
        leaveHours: _leavePaidHours(p.id, type, src.leave),
        daysOverride: old?.daysOverride,
        hoursOverride: old?.hoursOverride,
        autoOtHours: type == 'monthly' ? approved?.h1 : (src.ot > 0 ? src.ot : null),
        autoOtHours2: approved?.h2,
        otManual: old?.otManual ?? false,
        // 日薪在固定加班費的店：核准的加班照固定時薪，列在加班時數
        otHours: type != 'monthly'
            ? (type == 'daily' && _payOt.otMode == 'fixed' ? src.ot : 0)
            : useApproved ? approved.h1 : old?.otHours ?? 0,
        otHours2: type != 'monthly' ? 0 : useApproved ? approved.h2 : old?.otHours2 ?? 0,
        otMode: _payOt.otMode,
        otRate: _payOt.otRate,
        bonus: old?.bonus ?? 0,
        insurance: !insuredPayType(type) ? 0 : old?.insurance ?? prev?.insurance ?? 0,
        deduction: old?.deduction ?? 0,
        note: old?.note,
        lsa: lsaKeep
            ? old.lsa
            : lsaAuto ?? (type == 'monthly' || !sameKind ? const LsaHours() : old?.lsa ?? const LsaHours()),
        lsaAuto: type == 'monthly' ? lsaAuto : lsaAuto ?? old?.lsaAuto,
        lsaDays: type == 'monthly' ? la?.days ?? const [] : la?.days ?? old?.lsaDays ?? const [],
        lsaManual: lsaKeep,
        empDays: type == 'monthly' || self != null ? src.emp.days : null,
        empDaysOverride: type == 'monthly' ? old?.empDaysOverride : null,
        pensionMonth: self,
        pensionOverride: !insuredPayType(type) ? null : old?.pensionOverride,
        holidays: hols,
        payDays: la == null ? const [] : src.days,
        // 請假天數沒變才留著手動改過的扣薪（同 ops 0367）；金額在 _payCalc 算
        leave: LeaveCut(
            sick: src.sick,
            personal: src.personal,
            override: old != null && old.leave.sick == src.sick && old.leave.personal == src.personal ? old.leave.override : null),
      ),
      status: 'draft',
    );
  }

  /// 班表上這個人每天的時數（ops 0283 勞基法分類用；沒設時間的班算 0，跟 [_schedPay] 一樣）
  Map<DateTime, double> _schedByDay(String storeId, ShiftMonth sm, String personId) {
    final codeHours = {
      for (final c in sm.options?.allCodes ?? const <ShiftMarkOption>[])
        if (c.span != null) c.mark: ShiftMonth.hoursOf(c.span, const {}),
    };
    final byDay = <DateTime, double>{};
    for (final e in (sm.marks[personId] ?? const <int, String>{}).entries) {
      if (!ShiftMonth.isOn(e.value)) continue;
      final date = DateTime(sm.month.year, sm.month.month, e.key);
      // 同 app.shift_mark_range：V／O 依店和星期取時段，沒設時間仍算一個上班日。
      final mark = e.value == 'V' || e.value == 'O'
          ? markTimeOn(_markTimes[storeId] ?? const [], e.value, date)
          : e.value;
      byDay[date] = ShiftMonth.hoursOf(mark, codeHours);
    }
    return byDay;
  }

  /// 同 [_schedByDay]，月初那一週從上個月的週一開始算，才知道月初是一週第幾個上班日
  Future<Map<DateTime, double>> _schedByDayWithLead(String storeId, DateTime month, ShiftMonth sm, String personId) async {
    final first = DateTime(month.year, month.month, 1);
    final byDay = _schedByDay(storeId, sm, personId);
    if (first.weekday != DateTime.monday) {
      final from = first.subtract(Duration(days: first.weekday - 1));
      final prev = await shiftMonth(storeId, DateTime(month.year, month.month - 1));
      for (final e in _schedByDay(storeId, prev, personId).entries) {
        if (!e.key.isBefore(from)) byDay[e.key] = e.value;
      }
    }
    return byDay;
  }

  ({double h1, double h2}) _demoOt(String person, DateTime month) {
    final byDay = <DateTime, double>{};
    for (final o in _ot) {
      if (o.personId == person &&
          o.status == 'approved' &&
          o.businessDate.year == month.year &&
          o.businessDate.month == month.month) {
        byDay[o.businessDate] =
            (byDay[o.businessDate] ?? 0) + (o.approvedHours ?? 0);
      }
    }
    var h1 = 0.0, h2 = 0.0;
    for (final h in byDay.values) {
      h1 += h < 2 ? h : 2;
      h2 += h > 2 ? h - 2 : 0;
    }
    return (h1: h1, h2: h2);
  }

  @override
  Future<List<PayrollRow>> payrollMonth(String storeId, DateTime month) async {
    _payNeedManager(storeId);
    await _ensurePaid();
    return _payMonthOf(storeId, month);
  }

  List<PayrollRow> _payMonthOf(String storeId, DateTime month) {
    final k = _payKey(storeId, month), self = _paySelf(k);
    return [
      for (final r in _payRows[k]?.values ?? const <PayrollRow>[])
        r.personId == self
            ? PayrollRow(
                personId: r.personId,
                name: r.name,
                payType: r.payType,
                scheduleBased: r.scheduleBased,
                hidden: true,
              )
            : r,
      if (_payPendingSelf[k] case final p?)
        if (!_payExempt.contains(p.id))
          PayrollRow(personId: p.id, name: p.label, kind: p.kind, payType: 'hourly',
              hidden: p.id == self, missingRate: true),
      if (_payNoRateShown(k, storeId))
        PayrollRow(
          personId: _payNoRateId,
          name: _payNoRateName,
          payType: 'hourly',
          scheduleBased: true,
          missingRate: _payNoRateMissing(storeId),
          exempt: !_payNoRateMissing(storeId),
        ),
    ];
  }

  @override
  Future<void> setPayrollExempt(
    String storeId,
    String personId,
    bool exempt,
  ) async {
    _roGuard();
    if (_isStaff || _isManager) throw Exception('message: 不計薪只有老闆能設,');
    exempt ? _payExempt.add(personId) : _payExempt.remove(personId);
  }

  @override
  PayrollEstimate? peekPayrollEstimate(String storeId, DateTime month) => null;

  /// 班表上這個人這個月：上班天數、特休天數、班表時數、沒設時間的班（薪資預估、範例店建立薪資共用）
  ({int days, int leave, double hours, int untimed}) _schedPay(String storeId, ShiftMonth sm, String personId) {
    final hours = _schedByDay(storeId, sm, personId).values;
    // 以分鐘合計後再換成小時，避免多個短班加起來剛好 15 分鐘時浮點誤差進錯位。
    final minutes = hours.fold<int>(0, (a, h) => a + (h * 60).round());
    return (
      days: hours.length,
      leave: sm.leaveDays(personId),
      hours: minutes / 60,
      untimed: hours.where((h) => h == 0).length,
    );
  }

  /// 示範：照班表算（月薪整月、日薪×（上班天數＋特休）、時薪×班表實際時數；沒設時間的班不算時數）
  /// 掌櫃功能測試 #2：原本時薪一律算天數×8 小時，跟班表下面的時數對不上；#4：日薪劃特休照算一天（同 ops 0220）
  @override
  Future<PayrollEstimate> payrollEstimate(
    String storeId,
    DateTime month,
  ) async {
    _payNeedManager(storeId);
    if (_fresh) return _freshPayrollEstimate(storeId, month);
    await _ensurePaid();
    final k = _payKey(storeId, month), sm = await shiftMonth(storeId, month);
    final pub = _payStatus[k] == 'published',
        self = _isManager ? _mePid : null; // 店長自己那一列（原本拿第一位＝老闆阿明）
    // 跟「照班表自動帶入薪資」同一個來源：班表＋核准的加班，最後工作日之後的班不算（ops 0360）
    final inputs = {for (final p in sm.people) p.id: await _payInput(storeId, month, sm, p.id)};
    return PayrollEstimate([
      for (final (i, p) in sm.people.indexed)
        // 不再加入排班、這個月也沒有班（例：離職日之前的月份才有班）：不列（重測 12/10，跟正式版 payroll_in_period 一樣）
        if (sm.shows(p))
        // 標了不計薪、這個月還沒有薪資列（ops 0172）：已發布不列；有排班才列一列提醒，沒有金額
        if (_payExempt.contains(p.id) && _payRows[k]?[p.id] == null)
          ...[
            if (!pub && sm.workDays(p.id) > 0)
              PayrollEstimateRow(personId: p.id, name: p.label, basis: 'exempt', schedDays: sm.workDays(p.id), published: pub, hidden: p.id == self),
          ]
        else
          () {
            // 照員工資料的起薪（第四份報告 #02），沒填才用示範數字
            final rate = _rateFor(p.id, month);
            final type = rate?.payType ??
                (i == 0
                    ? 'daily'
                    : (p.kind == 'part' ? 'hourly' : 'monthly'));
            final base = rate?.amount ??
                switch (type) {
                  'daily' => 1800.0,
                  'monthly' => 36000.0 + i * 1000,
                  _ => 200.0,
                };
            final untimed = _schedPay(storeId, sm, p.id).untimed;
            final src = inputs[p.id]!;
            final days = src.work, leave = src.leave; // 特休：日薪照算一天
            final leaveHours = _leavePaidHours(p.id, type, leave);
            // 時薪跟建立薪資時一樣取到半小時（ops 0369）
            final hours = type == 'hourly' ? (src.hours * 2).round() / 2 + src.ot + leaveHours : src.hours;
            final row = _payRows[k]?[p.id];
            final extra = type == 'monthly'
                ? (row?.bonus ?? 0) + (row?.extras.attendanceBonus ?? 0)
                : 0.0;
            final sl = _estLsa(month, p.id, type, src.days);
            final emp = type == 'daily' ? null : row?.empDaysOverride ?? src.emp.days;
            final lv = _estLeave(type, base, src.sick, src.personal, emp, row, pub);
            final lsaExtra = roundYuan(sl?.extra(payType: type, base: base, otMode: _payOt.otMode) ?? 0).toDouble();
            final est =
                switch (type) {
                  'daily' => base * (days + leave) + (_payOt.otMode == 'fixed' ? src.ot * _payOt.otRate : 0),
                  'hourly' => base * hours,
                  _ => base - payrollPartCut(type, base, emp) - lv.amount,
                } +
                extra +
                lsaExtra;
            final hide = p.id == self;
            return PayrollEstimateRow(
              personId: p.id,
              name: p.label,
              payType: type,
              rate: hide ? null : base,
              basis: type == 'monthly' ? 'monthly' : 'schedule',
              days: hide ? null : type == 'daily' ? (days + leave).toDouble() : emp,
              hours: hide || type != 'hourly' ? null : hours,
              schedDays: days,
              schedPaidDays: (days + leave).toDouble(),
              schedHours: hours,
              untimed: untimed,
              extra: hide ? null : extra + lsaExtra,
              estimate: hide ? null : est,
              actual: !hide && pub ? row?.laborCost : null, // 已發布：人事成本（同資料庫 0208）
              published: pub,
              hidden: hide,
              schedLsa: hide || type == 'monthly' ? null : sl,
              lsaExtra: hide || sl == null ? null : lsaExtra,
              leave: hide ? const LeaveCut() : lv,
              leaveHours: hide ? null : leaveHours,
            );
          }(),
      // 新來的（示範）不在班表名單：示範上當作這個月排了 3 班，沒薪率＝none、標了不計薪＝exempt（同 ops 0172）
      if (!AppConfig.selfSignup && storeId == 'yc' && !pub && _payRows[k]?[_payNoRateId] == null)
        PayrollEstimateRow(
            personId: _payNoRateId,
            name: _payNoRateName,
            basis: _payExempt.contains(_payNoRateId) ? 'exempt' : 'none',
            schedDays: _payNoRateShifts,
            schedHours: _payNoRateShifts * 8.0,
            published: pub),
    ]);
  }

  /// 預估用的請假扣薪（ops 0367）：發布了照薪資列；還沒發布照班表現在劃的，天數一樣才用手動改過的
  LeaveCut _estLeave(String type, double? base, double sick, double personal, double? emp, PayrollRow? row, bool pub) => pub && row != null
      ? row.leave
      : LeaveCut.of(type, base,
          sick: sick, personal: personal, empDays: emp,
          override: row != null && row.leave.sick == sick && row.leave.personal == personal ? row.leave.override : null);

  /// 預估用的分類：月薪只有國定假日（ops 0360）
  LsaHours? _estLsa(DateTime month, String personId, String type, List<PayDay> days) => _payOt.otMode != 'lsa'
      ? null
      : classifyPayDays(month, days, payType: type, doubled: doubledDays(month, _payHolidays(month, personId, type, days))).hours;

  /// 自己開的新店：這個月適用的薪率（生效日在月底以前最近的一筆）
  PayRate? _rateFor(String personId, DateTime month) {
    final end = DateTime(month.year, month.month + 1, 0);
    return (_rates[personId] ?? const <PayRate>[]).where((r) => !r.effectiveFrom.isAfter(end)).firstOrNull;
  }

  /// 自己開的新店的人事預估：照自己填的薪率和班表（同 ops 0129／0172：
  /// 月薪＝月薪；日薪＝日薪×上班天數；時薪＝時薪×班表時數；沒有薪率但有排班的列出來提醒，沒有金額）
  Future<PayrollEstimate> _freshPayrollEstimate(String storeId, DateTime month) async {
    final sm = await shiftMonth(storeId, month);
    final k = _payKey(storeId, month);
    final pub = _payStatus[k] == 'published';
    final today = DateTime.now();
    final ended = !DateTime(month.year, month.month + 1, 1).isAfter(DateTime(today.year, today.month, today.day)); // 月份過完了
    final rows = <PayrollEstimateRow>[];
    for (final p in sm.people) {
      final untimed = _schedPay(storeId, sm, p.id).untimed;
      final src = await _payInput(storeId, month, sm, p.id);
      final days = src.work, leave = src.leave;
      // 同資料庫 payroll_estimate（ops 0129／0172）：還沒發布照目前的薪率、發布了照薪資列；
      // 日薪、時薪在月份過完而且草稿填了天數／時數時改用草稿的；獎金、全勤、自訂收入、加班費都算進去（應發）（Codex 審查）
      final draft = (_payRows[k] ?? const <String, PayrollRow>{})[p.id];
      final rate = _rateFor(p.id, month);
      final typ = pub && draft != null ? draft.payType : (rate?.payType ?? draft?.payType ?? 'monthly');
      final amt = pub && draft != null ? draft.baseAmount : (rate?.amount ?? draft?.baseAmount);
      final leaveHours = pub && draft != null ? draft.leaveHours : _leavePaidHours(p.id, typ, leave);
      final hours = typ == 'hourly' ? (src.hours * 2).round() / 2 + src.ot + _leavePaidHours(p.id, typ, leave) : src.hours;
      // 標了不計薪：不算進預估，有排班就列出來提醒（已經有薪資列的照常算，同 ops 0172；Codex 審查）
      final exempt = _payExempt.contains(p.id) && draft == null;
      if (amt == null || exempt) {
        if ((days > 0 || draft != null) && !pub) {
          rows.add(PayrollEstimateRow(
              personId: p.id, name: p.label, basis: exempt ? 'exempt' : 'none',
              schedDays: days, schedHours: hours, untimed: untimed, published: pub));
        }
        continue;
      }
      final peDays = draft == null ? null : draft.daysOverride ?? draft.autoDays;
      final peHours = draft == null ? null : draft.hoursOverride ?? draft.autoHours;
      final basis = typ == 'monthly'
          ? 'monthly'
          : (typ == 'daily' && (pub || (ended && (peDays ?? 0) > 0))) || (typ == 'hourly' && (pub || (ended && (peHours ?? 0) > 0)))
              ? 'payroll'
              : 'schedule';
      // 月薪、時薪：沒做滿的在職天數（ops 0360；時薪只有自提會用到）
      final emp = typ == 'daily' ? null : pub ? draft?.employedDays : draft?.empDaysOverride ?? src.emp.days;
      final useDays = typ != 'daily' ? emp : basis == 'payroll' ? (peDays ?? 0) : (days + leave).toDouble();
      final useHours = basis == 'payroll' ? (peHours ?? 0) : (typ == 'hourly' ? hours : null);
      final lv = _estLeave(typ, amt, src.sick, src.personal, emp, draft, pub);
      // 應發：只算收入（勞健保、所得稅、扣項不扣）
      final income = PayExtras(
        attendanceBonus: draft?.extras.attendanceBonus ?? 0,
        items: [for (final i in draft?.extras.items ?? const <PayItem>[]) if (i.income) i],
      );
      // 依勞基法的店、時薪或日薪（ops 0283）：照薪資草稿算就用草稿填的時數，照班表算就照班表分類
      final otm = draft?.otMode ?? _payOt.otMode;
      final sl = otm != 'lsa'
          ? null
          : basis == 'payroll' || (typ == 'monthly' && draft != null && (pub || draft.lsaManual))
          ? draft?.lsa
          : _estLsa(month, p.id, typ, src.days);
      final lsaExtra = otm != 'lsa' ? null : roundYuan(sl?.extra(payType: typ, base: amt, otMode: otm) ?? 0).toDouble();
      int? gross(double? d, double? h) => payrollTotal(
            payType: typ,
            base: amt,
            days: d,
            hours: h,
            otHours: typ == 'daily' ? src.ot : draft?.otHours ?? 0,
            otHours2: draft?.otHours2 ?? 0,
            empDays: emp,
            otMode: draft?.otMode ?? _payOt.otMode,
            otRate: draft?.otRate ?? _payOt.otRate,
            bonus: draft?.bonus ?? 0,
            extras: income,
            lsa: sl ?? const LsaHours(),
            leaveCut: lv.amount,
          );
      rows.add(PayrollEstimateRow(
        personId: p.id,
        name: p.label,
        payType: typ,
        rate: amt,
        basis: basis,
        days: useDays,
        hours: useHours,
        schedDays: days,
        schedPaidDays: (days + leave).toDouble(),
        schedHours: hours,
        untimed: untimed,
        extra: ((gross(0, 0) ?? 0) - (typ == 'monthly' ? roundYuan(amt - payrollPartCut(typ, amt, emp) - lv.amount) : 0)).toDouble(),
        estimate: gross(useDays, useHours)?.toDouble(),
        actual: pub && draft != null ? draft.laborCost : null, // 已發布：人事成本（同資料庫 0208：實際入帳＋代扣）
        published: pub,
        schedLsa: basis == 'schedule' && typ != 'monthly' ? sl : null,
        lsaExtra: lsaExtra,
        leave: lv,
        leaveHours: leaveHours,
      ));
    }
    return PayrollEstimate(rows);
  }

  @override
  Future<PayrollReport> payrollReport(String storeId, DateTime month) async {
    _payNeedManager(storeId);
    await _ensurePaid();
    final k = _payKey(storeId, month),
        rows = _payRows[k]?.values.toList() ?? const <PayrollRow>[];
    if (_payStatus[k] == null) return const PayrollReport();
    final names = [
      for (final r in rows)
        if (r.gross == null && !_payExempt.contains(r.personId)) r.name, // 標了不計薪的不算缺（同資料庫 app.payroll_missing；Codex 審查）
      if (_payPendingSelf[k] case final p?)
        if (!_payExempt.contains(p.id)) p.label,
      if (_payNoRateShown(k, storeId) && _payNoRateMissing(storeId))
        _payNoRateName,
    ];
    final missing = names.length, self = _paySelf(k);
    final total = rows.fold<double>(0, (a, r) => a + (r.gross ?? 0));
    // 人事成本＝實際入帳＋代扣（同資料庫 0208）：成本率用這個
    final cost = rows.fold<double>(0, (a, r) => a + (r.laborCost ?? 0));
    final visible = rows.fold<double>(
      0,
      (a, r) => a + (r.personId == self ? 0 : r.gross ?? 0),
    );
    // 營業額用這家店那個月的營收（試用報告 2026-12-04：自己開的店只登記 $21,000，薪資頁卻寫營業額 $600,000）
    final revenue = (await monthlySummary(storeId, month)).revenue;
    final show = missing == 0 && self == null; // 店長少了自己那一列：不給總計、成本率
    return PayrollReport(
      status: _payStatus[k],
      people: rows.length,
      total: show ? total : null,
      revenue: revenue,
      costRate: show && revenue > 0 ? (cost / revenue * 10000).round() / 10000 : null,
      complete: true,
      missingRate: missing,
      visibleTotal: visible,
      missingNames: names,
      costTotal: show ? cost : null,
    );
  }

  @override
  Future<double?> savePayrollEntry(
    String storeId,
    String personId,
    DateTime month, {
    double? days,
    double? hours,
    double otHours = 0,
    double otHours2 = 0,
    double bonus = 0,
    double insurance = 0,
    double deduction = 0,
    PayExtras? extras,
    LsaHours? lsa,
    PayrollAdjust? adjust,
    String? note,
    String? reason,
    String? expectUpdatedAt,
  }) async {
    _roGuard();
    _payNeedManager(storeId);
    _payLock(storeId, month);
    final k = _payKey(storeId, month), r = _payRows[k]?[personId];
    if (r == null) throw Exception('message: 這個人這個月還沒有薪資，請先帶入,');
    if (personId == _paySelf(k)) throw Exception('message: 你自己的薪資由老闆處理,');
    if (expectUpdatedAt != null && r.updatedAtRaw != expectUpdatedAt) {
      throw const StaleWrite('薪資剛被改過，請重讀後再試。');
    }
    if (_payStatus[k] == 'published') throw Exception('message: 這個月已經發布，不能再改,');
    if (r.payType != 'monthly' && otHours + otHours2 > 0 && otHours != r.otHours)
      throw Exception('message: 只有月薪制可以填加班時數,');
    if (!insuredPayType(r.payType) && insurance != 0)
      throw Exception('message: 日薪制不扣勞健保,');
    if ([hours, otHours, otHours2].any((v) => v != null && !isHalfHour(v))) {
      throw Exception('message: 時數只能填 0.5 小時的倍數,');
    }
    // 國定假日怎麼算（同資料庫 0360 payroll_holidays_save）：先記下選擇、重新分類，下面再照畫面上填的七格存
    var hols = r.holidays;
    var auto = r.lsaAuto;
    var autoDays = r.lsaDays;
    final otherMonths = <DateTime>{}; // 調進、調出的別的月份：還是草稿就一起更新
    if (adjust != null && adjust.holidays.isNotEmpty) {
      if (r.payDays.isEmpty) throw Exception('message: 請先按「照班表自動帶入薪資」，再選國定假日怎麼算,');
      for (final h in adjust.holidays) {
        if (h.moveTo != null && lsaHolidays.contains(h.moveTo)) {
          throw Exception('message: ${h.moveTo!.month}/${h.moveTo!.day} 也是國定假日，請選別天,');
        }
        for (final d in [_payHol[personId]?[h.day]?.moveTo, h.moveTo]) {
          if (d != null && (d.year != month.year || d.month != month.month)) otherMonths.add(DateTime(d.year, d.month));
        }
      }
      for (final m in otherMonths) {
        if (_payStatus[_payKey(storeId, m)] == 'published') {
          throw Exception('message: ${m.month} 月的薪資已經發布，國定假日不能再調進那個月（請老闆重新開啟那個月）,');
        }
      }
      for (final h in adjust.holidays) {
        (_payHol[personId] ??= {})[h.day] = h;
      }
      hols = _payHolidays(month, personId, r.payType, r.payDays);
      final c = classifyPayDays(month, r.payDays, payType: r.payType, doubled: doubledDays(month, hols));
      auto = c.hours.halfRounded();
      autoDays = c.days;
    }
    // 勞基法的加班、休息日、國定假日（同資料庫 0283 payroll_save_entry）
    final lh = lsa ?? (r.lsaManual ? r.lsa : auto ?? r.lsa);
    if (lsa != null) {
      final v = lsa.toJson().values.cast<double>();
      if (v.any((x) => x < 0 || !isHalfHour(x))) throw Exception('message: 時數只能填 0.5 小時的倍數,');
      if (lsa.holDays % 1 != 0) throw Exception('message: 國定假日天數只能填整數,');
      if (!lsa.isZero && (r.otMode != 'lsa' || r.payType == 'monthly')) {
        throw Exception('message: 加班、休息日、國定假日的時數只有「依勞基法」的店、時薪或日薪的人才能填,');
      }
    }
    final ex = extras ?? r.extras;
    if (!insuredPayType(r.payType) &&
        ex.laborIns + ex.healthIns + ex.dependentsIns != 0)
      throw Exception('message: 日薪制不扣勞健保,');
    // 自己加了一筆自提：自動的馬上不扣；拿掉了就馬上自動算（同資料庫 0360）
    var penMonth = r.pensionMonth, empAuto = r.empDays;
    if (insuredPayType(r.payType) && hasSelfPensionItem(ex.items) != hasSelfPensionItem(r.extras.items)) {
      penMonth = hasSelfPensionItem(ex.items)
          ? null
          : pensionSelfMonth(month, _rateFor(personId, month), fullTime: r.kind == 'full');
      if (r.payType != 'monthly') {
        empAuto = penMonth == null
            ? null
            : (await _payInput(storeId, month, await shiftMonth(storeId, month), personId)).emp.days;
      }
    }
    // 跟自動算的一樣＝不算手動改（同資料庫 0360）
    var emp = r.empDaysOverride;
    if (adjust != null && adjust.setEmpDays) {
      final v = adjust.empDays;
      if (v != null && (v < 0 || v > 31)) throw Exception('message: 在職天數填 0～31，最小 0.5 天,');
      emp = v == null || v == r.empDays || (r.empDays == null && v >= 30) ? null : v;
    }
    var self = r.pensionOverride;
    if (adjust != null && adjust.setPension) {
      final v = adjust.pension;
      self = v == null || v == payrollPensionDue(r.payType, month: penMonth, empDays: emp ?? empAuto) ? null : v;
    }
    var cut = r.leave.override;
    if (adjust != null && adjust.setLeaveCut) {
      final v = adjust.leaveCut;
      if (v != null && v != 0 && (r.payType != 'monthly' || !r.leave.any)) {
        throw Exception('message: 請假扣薪只有月薪、這個月有劃病假或事假的人才能填,');
      }
      cut = v == null || v == LeaveCut.of(r.payType, r.baseAmount, sick: r.leave.sick, personal: r.leave.personal, empDays: emp ?? empAuto).amount ? null : v;
    }
    final n = _payCalc(
      PayrollRow(
        personId: r.personId,
        name: r.name,
        slipName: r.slipName,
        kind: r.kind,
        status: r.status,
        payType: r.payType,
        baseAmount: r.baseAmount,
        scheduleBased: r.scheduleBased,
        autoDays: r.autoDays,
        autoHours: r.autoHours,
        daysOverride: days,
        hoursOverride: hours,
        otHours: r.payType == 'daily' ? r.otHours : otHours,
        otHours2: otHours2,
        otMode: r.otMode,
        otRate: r.otRate,
        bonus: bonus,
        insurance: insurance,
        deduction: deduction,
        extras: ex,
        note: note,
        autoOtHours: r.autoOtHours,
        autoOtHours2: r.autoOtHours2,
        otManual: r.payType != 'monthly'
            ? false
            : r.autoOtHours == null
            ? r.otManual
            : r.otMode == 'lsa'
            ? (otHours != r.autoOtHours || otHours2 != (r.autoOtHours2 ?? 0))
            : otHours + otHours2 != r.autoOtHours! + (r.autoOtHours2 ?? 0),
        lsa: lh,
        lsaAuto: auto,
        lsaDays: autoDays,
        lsaManual: auto == null ? r.lsaManual : !lh.sameAs(auto),
        empDays: empAuto,
        empDaysOverride: emp,
        pensionMonth: penMonth,
        pensionOverride: self,
        holidays: hols,
        payDays: r.payDays,
        leaveHours: r.leaveHours,
        leave: LeaveCut(sick: r.leave.sick, personal: r.leave.personal, override: cut),
      ),
    );
    if (ex.cashPaid > math.max(n.gross ?? 0, 0)) {
      throw Exception('message: 領現金額不能比實發金額多（實發 ${(n.gross ?? 0).round()} 元）,');
    }
    _payRows[k]![personId] = n;
    for (final m in otherMonths) {
      final sm = await shiftMonth(storeId, m), i = sm.people.indexWhere((p) => p.id == personId);
      if (i >= 0) await _payWrite(storeId, m, sm, i, sm.people[i]);
    }
    return n.gross;
  }

  @override
  Future<void> setPayrollCompany(String storeId, String name) async {
    _roGuard();
    if (_isStaff || _isManager) throw Exception('message: 公司名稱只有老闆能改,');
    if (name.trim().isEmpty) {
      _payCompany.remove(storeId);
    } else {
      _payCompany[storeId] = name.trim();
    }
  }

  @override
  Future<void> publishPayroll(String storeId, DateTime month, {PayrollReport? seen}) async {
    _roGuard();
    _payNeedManager(storeId);
    _payLock(storeId, month);
    final k = _payKey(storeId, month), rows = _payRows[k];
    if (rows == null) throw Exception('message: 這個月還沒有薪資,');
    final names = (await payrollReport(storeId, month)).missingNames;
    if (names.isNotEmpty)
      throw Exception('message: 還有人沒有薪資或還沒帶入，不能發布：${names.join('、')},');
    _payStatus[k] = 'published';
    rows.updateAll((_, r) => _payCalc(r, status: 'published'));
  }

  @override
  Future<void> reopenPayroll(
    String storeId,
    DateTime month,
    String reason,
  ) async {
    _roGuard();
    if (_isStaff || _isManager) throw Exception('message: 只有老闆能重新開啟,');
    _payLock(storeId, month);
    final k = _payKey(storeId, month);
    _payStatus[k] = 'draft';
    _payRows[k]?.updateAll((_, r) => _payCalc(r, status: 'draft'));
  }

  // ---------------- 整月待匯款（ops 0224，示範）：照示範版自己的薪資、進貨、租金、固定支出算 ----------------
  final _payableMarks = <String, double>{}; // '店|yyyy-mm|key' → 標的時候的金額
  final _payablePaidAt = <String, DateTime>{};
  final _payablePayees = <String, ({String? payee, String? bank, String? account})>{}; // '店|key'
  final _payableSettings = <String, PayableSettings>{};

  // ---------------- 信箱與雲端（ops 0225）：示範版不連 Google／Dropbox，按「連結」直接當成連好了 ----------------
  final _cloud = <String, CloudLink>{}; // '店|服務'

  void _cloudOwner(String storeId) {
    if (_isManager || _staffAt(storeId)) throw Exception('message: 信箱與雲端只有老闆能設定,');
  }

  // ---------------- 接到我的 AI（ops 0238）：示範版不連外面的 AI，開關存在記憶體 ----------------
  final _aiConnect = <String, bool>{};
  final _aiGrants = <AiGrant>[];

  @override
  Future<bool?> aiConnectEnabled(String storeId) async => _aiConnect[storeId] ?? false;

  @override
  Future<void> setAiConnectEnabled(String storeId, bool enabled) async {
    _roGuard();
    if (_isManager || _staffAt(storeId)) throw Exception('message: 只有老闆能打開或關掉「接到我的 AI」,');
    _aiConnect[storeId] = enabled;
  }

  @override
  Future<List<AiConnectLog>> aiConnectLog(String storeId) async {
    if (!(_aiConnect[storeId] ?? false)) return const [];
    final now = DateTime.now();
    return [
      AiConnectLog(at: now.subtract(const Duration(minutes: 12)), tool: 'query', write: false, detail: 'revenue', userName: '示範老闆'),
      AiConnectLog(at: now.subtract(const Duration(minutes: 11)), tool: 'create_reservation', write: true, detail: '週六 20:00 4 位', userName: '示範老闆',
          id: 1, changes: 1, undoneAt: _aiUndone[1]),
      AiConnectLog(at: now.subtract(const Duration(minutes: 6)), tool: 'write_rows', write: true, detail: 'products 修改 1 筆', userName: '示範老闆',
          id: 2, changes: 1, undoneAt: _aiUndone[2]),
    ];
  }

  // 示範版：AI 改過的兩次（改回只記在記憶體）
  final _aiUndone = <int, DateTime>{};

  @override
  Future<List<AiCallChange>> aiCallChanges(int callId) async => switch (callId) {
        1 => [
            AiCallChange(id: 11, table: 'reservations', op: 'INSERT', undoneAt: _aiUndone[1],
                newRow: const {'guest_name': '王先生', 'party_size': 4, 'slot_time': '20:00'}),
          ],
        2 => [
            AiCallChange(id: 21, table: 'products', op: 'UPDATE', undoneAt: _aiUndone[2],
                oldRow: const {'name': '琴酒', 'par_level': 2}, newRow: const {'name': '琴酒', 'par_level': 4}),
          ],
        _ => const [],
      };

  @override
  Future<({int done, int skipped})> undoAiCall(int callId) async {
    _roGuard();
    if (_aiUndone.containsKey(callId)) throw Exception('message: 這一次已經改回過了,');
    _aiUndone[callId] = DateTime.now();
    return (done: 1, skipped: 0);
  }

  @override
  Future<List<AiGrant>> aiGrants() async => List.of(_aiGrants);

  @override
  Future<void> revokeAiGrant(String clientId) async => _aiGrants.removeWhere((g) => g.clientId == clientId);

  @override
  Future<AiAuthRequest> aiAuthRequest(String authorizationId) async => AiAuthRequest(
      id: authorizationId,
      clientName: 'Claude',
      // 網址帶 authorization_id=unofficial 可以看「不是官方網址」的紅字警告
      redirectUri: authorizationId == 'unofficial'
          ? 'https://claude-ai.example.com/callback'
          : 'https://claude.ai/api/mcp/auth_callback',
      scopes: const []);

  @override
  Future<String> aiAuthDecide(String authorizationId, bool approve) async {
    if (approve) {
      _aiGrants.removeWhere((g) => g.clientId == 'demo-claude');
      _aiGrants.add(AiGrant(clientId: 'demo-claude', name: 'Claude', grantedAt: DateTime.now()));
    }
    return '';
  }

  @override
  Future<List<CloudLink>> cloudLinks(String storeId) async {
    _cloudOwner(storeId);
    return [for (final p in const ['dropbox', 'google']) if (_cloud['$storeId|$p'] case final l?) l];
  }

  @override
  // 公版（SELF_SIGNUP）Google 只連雲端硬碟；兩家店連 Gmail＋雲端硬碟（ops 0293）
  Future<CloudProviders> cloudProviders() async =>
      const CloudProviders(google: true, dropbox: true, googleMail: !AppConfig.selfSignup);

  /// 示範版：直接連好、回空字串（畫面不用轉去別的網站）
  @override
  Future<String> cloudLinkStartUrl(String storeId, String provider, String returnTo) async {
    _cloudOwner(storeId);
    _cloud['$storeId|$provider'] = CloudLink(
      provider: provider,
      email: provider == 'google' ? 'shop.demo@gmail.com' : 'shop.demo@example.com',
      scopes: provider != 'google'
          ? const []
          : AppConfig.selfSignup
              ? const [driveScope]
              : const [gmailScope, driveScope],
      linkedAt: DateTime.now(),
    );
    return '';
  }

  @override
  Future<void> cloudUnlink(String storeId, String provider) async {
    _cloudOwner(storeId);
    _cloud.remove('$storeId|$provider');
  }

  @override
  Future<void> cloudBackupNow(String storeId, String provider) async {
    _cloudOwner(storeId);
    final l = _cloud['$storeId|$provider'];
    if (l == null || !l.canStore) throw Exception('message: 還沒連結可以放檔案的雲端,');
    final n = DateTime.now();
    final store = (await myMemberships()).where((m) => m.storeId == storeId).firstOrNull?.storeName ?? '示範店';
    final d = '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
    _cloud['$storeId|$provider'] = CloudLink(
      provider: l.provider, email: l.email, scopes: l.scopes, linkedAt: l.linkedAt,
      lastBackupAt: n, lastBackupFile: '${store}_$d.xlsx',
    );
  }

  // ---------------- 待匯款手動加的（ops 0226）----------------
  // 兩家店的示範：上個月的帳先放兩筆世代現金匯回（租金分頁，附原信件連結，ops 0248）；公版不放。
  // 放在隱城（yc）：示範的老闆帳號在小城外（xc）是正職，看不到待匯款（_staffAt）
  late final _payableManual = <String, List<PayableManual>>{
    if (!AppConfig.selfSignup) 'yc': _demoSedaiRows(),
  };
  // 手動那一筆的原信件連結（ops 0248）：'man:<id>' → 網址
  final _payableLinks = <String, String>{};

  List<PayableManual> _demoSedaiRows() {
    final b = bizMonth();
    final m = DateTime(b.year, b.month - 1);
    final rows = [
      for (final (i, d, amt) in [(1, 9, 24801.0), (2, 16, 19999.0)])
        PayableManual(
          id: 'demo-sedai-$i',
          name: '世代現金匯回 城${m.month}$i（${m.month}/$d前）',
          amount: amt,
          payDay: 10,
          fromMonth: m,
          untilMonth: m,
          payee: '世代街區',
          note: '備註城${m.month}$i',
          category: 'rent',
        ),
    ];
    for (final r in rows) {
      _payableLinks['man:${r.id}'] = 'https://mail.google.com/mail/u/0/#inbox';
    }
    return rows;
  }

  @override
  Future<Map<String, String>> payableLinks(String storeId, DateTime month) async {
    _payablesOwner(storeId);
    final m = DateTime(month.year, month.month);
    return {
      for (final x in _payableManual[storeId] ?? const <PayableManual>[])
        if (_payableLinks['man:${x.id}'] case final url?)
          if (!x.fromMonth!.isAfter(m) && (x.untilMonth == null || !x.untilMonth!.isBefore(m))) 'man:${x.id}': url,
    };
  }
  var _payableManualSeq = 0;

  @override
  Future<List<PayableManual>> payableManuals(String storeId) async {
    _payablesOwner(storeId);
    return List.of(_payableManual[storeId] ?? const <PayableManual>[]);
  }

  @override
  Future<String> savePayableManual(String storeId, DateTime month, PayableManual m, {String? requestId, bool resume = false}) async {
    _roGuard();
    _payablesOwner(storeId);
    final mon = DateTime(month.year, month.month);
    final e = payableManualErrors(name: m.name, amount: '${m.amount}', day: '${m.payDay}');
    if (e.isNotEmpty) throw Exception('message: ${e.values.first},');
    final list = _payableManual.putIfAbsent(storeId, () => []);
    if (m.id == null && requestId != null) {
      final existing = list.where((x) => x.requestId == requestId).firstOrNull;
      if (existing != null) return existing.id!;
    }
    final old = m.id == null ? null : list.where((x) => x.id == m.id).firstOrNull;
    if (m.updatedAtRaw != null && m.updatedAtRaw != old?.updatedAtRaw) {
      throw Exception('message: PAYABLE_STALE：這筆待匯款已被修改，請重新整理,');
    }
    if (m.id != null && old == null) throw Exception('message: PAYABLE_GONE：這一筆已經不在了，請重新整理,');
    final id = m.id ?? 'man-${++_payableManualSeq}';
    String? t(String? v) => (v ?? '').trim().isEmpty ? null : v!.trim();
    final stamp = DateTime.now().toUtc().toIso8601String();
    // 每個月都有的（ops 0361）：從這個月起照新的，以前的月份不動；關掉＝到這個月為止
    final series = old != null && old.recurring;
    if (series) {
      if (mon.isBefore(old.fromMonth!) || (old.untilMonth != null && mon.isAfter(old.untilMonth!))) {
        throw StaleWrite('這一筆在 ${mon.month} 月的帳裡沒有了，請重新整理');
      }
      if (!m.recurring) {
        final later = [
          for (final k in _payableMarks.keys)
            if (k.startsWith('$storeId|') && k.endsWith('|man:$id'))
              if (k.split('|')[1].split('-') case [final y, final mm])
                if (DateTime(int.parse(y), int.parse(mm)).isAfter(mon)) DateTime(int.parse(y), int.parse(mm)),
        ]..sort();
        if (later.isNotEmpty) {
          throw Exception('message: PAYABLE_LATER：${later.first.year} 年 ${later.first.month} 月的帳已經勾了「已匯款」，不能停在 ${mon.month} 月。'
              '請到最後一個有匯的月份再關掉「每個月都有」,');
        }
      }
    }
    final now = PayableManual(
      id: id, name: m.name.trim(), amount: m.amount.roundToDouble(), payDay: m.payDay, recurring: m.recurring,
      requestId: old?.requestId ?? requestId, updatedAtRaw: stamp,
      fromMonth: m.recurring ? (old?.fromMonth ?? mon) : mon, untilMonth: m.recurring ? null : mon,
      payee: t(m.payee), bank: t(m.bank), account: t(m.account), note: t(m.note), category: m.category,
    );
    final next = series ? old.changedFrom(mon, now, stop: !m.recurring) : now;
    final saved = !series
        ? now
        : PayableManual(
            id: id, requestId: next.requestId, updatedAtRaw: stamp, name: next.name, amount: next.amount, payDay: next.payDay,
            recurring: next.recurring, fromMonth: next.fromMonth,
            untilMonth: resume && m.recurring && old.untilMonth == mon ? null : next.untilMonth,
            payee: next.payee, bank: next.bank, account: next.account, note: next.note, category: next.category, steps: next.steps);
    list.removeWhere((x) => x.id == id);
    list.add(saved);
    return id;
  }

  @override
  Future<String> stopPayableManual(String storeId, String id, DateTime month) async {
    _roGuard();
    _payablesOwner(storeId);
    final mon = DateTime(month.year, month.month);
    final list = _payableManual[storeId] ?? [];
    final x = list.where((e) => e.id == id).firstOrNull;
    if (x == null) throw Exception('message: PAYABLE_GONE：這一筆已經不在了，請重新整理,');
    if (!x.recurring || !mon.isAfter(x.fromMonth!)) {
      list.removeWhere((e) => e.id == id);
      _payableMarks.removeWhere((k, _) => k.startsWith('$storeId|') && k.endsWith('|man:$id'));
      return 'deleted';
    }
    list
      ..removeWhere((e) => e.id == id)
      ..add(PayableManual(
          id: x.id, name: x.name, amount: x.amount, payDay: x.payDay, recurring: true,
          fromMonth: x.fromMonth,
          untilMonth: x.untilMonth != null && x.untilMonth!.isBefore(DateTime(mon.year, mon.month - 1))
              ? x.untilMonth
              : DateTime(mon.year, mon.month - 1),
          payee: x.payee, bank: x.bank, account: x.account, note: x.note, category: x.category, steps: x.steps));
    return 'stopped';
  }

  // 薪資「已校對完」（ops 0227）：'店|年-月|salary'；月結廠商逐家打勾（ops 0342，VendorCheckService）
  final _payableConfirms = <String>{};

  static String _vendorKey(String name) => 'ven:n:${name.toLowerCase()}';

  @override
  bool vendorGroupPaid(String store, DateTime month, String vendor) {
    final target = payeeOf(vendor, payeeMapFor(_payableMerges[store] ?? const [], month));
    return _payableMarks.containsKey('$store|${month.year}-${month.month}|${_vendorKey(target)}');
  }

  @override
  String? vendorPayee(String store, DateTime month, String vendor) =>
      payeeMapFor(_payableMerges[store] ?? const [], month)[vendor.toLowerCase()];

  @override
  void guardVendorWrite(String store, {required bool ownerOnly}) {
    _roGuard();
    if (ownerOnly) _payablesOwner(store);
    _confirmAllowed(store);
  }

  void _confirmAllowed(String storeId) {
    if (_staffAt(storeId) && !_can('accounts', storeId)) throw Exception('message: 只有老闆、店長能確認校對完,');
  }

  @override
  Future<Set<String>> payableConfirms(String storeId, DateTime month) async {
    _confirmAllowed(storeId);
    final k = '$storeId|${month.year}-${month.month}|';
    return {for (final c in _payableConfirms) if (c.startsWith(k)) c.substring(k.length)};
  }

  @override
  Future<void> setPayableConfirm(String storeId, DateTime month, String kind, bool on) async {
    _roGuard();
    _confirmAllowed(storeId);
    final k = '$storeId|${month.year}-${month.month}|$kind';
    if (kind == 'vendor') throw const StaleWrite('月結廠商改成逐家打勾，請到「帳務」勾「已核對」');
    on ? _payableConfirms.add(k) : _payableConfirms.remove(k);
  }

  // 同一個收款人合併（ops 0231）
  final _payableMerges = <String, List<PayableVendorMerge>>{};

  @override
  Future<List<PayableVendorMerge>> payableVendorMerges(String storeId) async {
    _payablesOwner(storeId);
    return List.of(_payableMerges[storeId] ?? const <PayableVendorMerge>[]);
  }

  @override
  Future<void> setPayableVendorMerge(String storeId, DateTime month, String name, String target) async {
    _roGuard();
    _payablesOwner(storeId);
    final list = _payableMerges.putIfAbsent(storeId, () => []);
    final n = name.trim(), t = target.trim();
    if (n.isEmpty || t.isEmpty) throw Exception('message: PAYABLE_MERGE：請選要合併的兩家廠商,');
    if (n.toLowerCase() == t.toLowerCase()) throw Exception('message: PAYABLE_MERGE：不能併到自己,');
    // 跟資料庫一樣只有一層、不自動改別筆的對應（ops 0231）
    if (list.any((x) => x.name.toLowerCase() == n.toLowerCase())) {
      throw Exception('message: PAYABLE_MERGE：「$n」已經併到別家了，要改請先拆開,');
    }
    final up = list.where((x) => x.name.toLowerCase() == t.toLowerCase()).firstOrNull;
    if (up != null) throw Exception('message: PAYABLE_MERGE：「$t」已經併到「${up.target}」了，請直接選「${up.target}」,');
    if (list.any((x) => x.target.toLowerCase() == n.toLowerCase())) {
      throw Exception('message: PAYABLE_MERGE：已經有別家併到「$n」，要把「$n」併到別家，請先拆開,');
    }
    // 從這個月起任一家勾過已匯款就擋（跟資料庫一樣，避免重複匯款或漏匯）
    final from = DateTime(month.year, month.month);
    for (final v in [n, t]) {
      if (_vendorPaidFrom(storeId, v, from)) {
        throw Exception('message: PAYABLE_MERGE_PAID：「$v」已經勾了已匯款，請先取消勾選再合併,');
      }
    }
    list.add(PayableVendorMerge(name: n, target: t, fromMonth: DateTime(month.year, month.month)));
  }

  bool _vendorPaidFrom(String store, String name, DateTime from) =>
      _payableMarks.keys.any((k) {
        final parts = k.split('|');
        if (parts[0] != store || parts.sublist(2).join('|') != _vendorKey(name)) return false;
        final ym = parts[1].split('-');
        return !DateTime(int.parse(ym[0]), int.parse(ym[1])).isBefore(from);
      });

  @override
  Future<void> clearPayableVendorMerge(String storeId, String name) async {
    _roGuard();
    _payablesOwner(storeId);
    final list = _payableMerges[storeId];
    final merge = list?.where((x) => x.name.toLowerCase() == name.trim().toLowerCase()).firstOrNull;
    if (merge == null) return;
    if (_vendorPaidFrom(storeId, merge.target, merge.fromMonth)) {
      throw Exception('message: PAYABLE_MERGE_PAID：已經勾了已匯款，請先確認付款紀錄再拆開,');
    }
    list!.remove(merge);
  }

  // ---------------- 勞健保・勞退公司負擔（ops 0287）：照示範員工的薪率算，跟資料庫同一套規則 ----------------
  final Map<String, bool> _employerInsAuto = {};
  static final _thousands = NumberFormat('#,##0');

  @override
  Future<EmployerInsMonth?> employerInsMonth(String storeId, DateTime month) async {
    if ((_isManager || _staffAt(storeId)) && !_can('accounts', storeId)) return null; // 只有老闆
    final m0 = DateTime(month.year, month.month);
    final m1 = DateTime(month.year, month.month + 1, 0);
    final rows = <EmployerInsRow>[];
    for (final e in await _staffAll(storeId)) {
      if (e.leaveDate != null ? e.leaveDate!.isBefore(m0) : !e.active) continue;
      if (e.hireDate != null && e.hireDate!.isAfter(m1)) continue;
      final rates = [...?_rates[e.personId]]..sort((a, b) => b.effectiveFrom.compareTo(a.effectiveFrom));
      final rate = rates.where((r) => !r.effectiveFrom.isAfter(m1)).firstOrNull;
      if (rate == null || rate.payType == 'daily' && (!AppConfig.selfSignup || rate.insuredSalary == null)) continue; // 0372
      final ins = rate.insuredSalary ?? (rate.payType == 'monthly' ? rate.amount : null);
      final c = calcEmployerInsurance(m0, ins, fullTime: e.kind == 'full');
      rows.add(EmployerInsRow(
        personId: e.personId,
        name: e.name,
        payType: rate.payType,
        insured: ins,
        missing: ins == null,
        labor: (c?.labor ?? 0).toDouble(),
        employment: (c?.employment ?? 0).toDouble(),
        injury: (c?.injury ?? 0).toDouble(),
        wageFund: (c?.wageFund ?? 0).toDouble(),
        health: (c?.health ?? 0).toDouble(),
        pension: (c?.pension ?? 0).toDouble(),
        total: (c?.total ?? 0).toDouble(),
        verified: c?.verified ?? true,
      ));
    }
    rows.sort((a, b) => a.missing == b.missing ? a.name.compareTo(b.name) : (a.missing ? 1 : -1));
    final auto = _employerInsAuto[storeId] ?? true;
    if (_can('payroll', storeId) || rows.isEmpty) return EmployerInsMonth(month: m0, rows: rows, auto: auto);
    // 有帳務、沒有薪資：只給全店合計，不列每個人的投保薪資（同資料庫 0304）
    double sum(double Function(EmployerInsRow r) f) => rows.fold(0.0, (a, r) => a + f(r));
    return EmployerInsMonth(month: m0, auto: auto, rows: [
      EmployerInsRow(
          personId: null,
          name: '',
          missing: rows.any((r) => r.missing),
          labor: sum((r) => r.labor),
          employment: sum((r) => r.employment),
          injury: sum((r) => r.injury),
          wageFund: sum((r) => r.wageFund),
          health: sum((r) => r.health),
          pension: sum((r) => r.pension),
          total: sum((r) => r.total),
          verified: rows.every((r) => r.missing || r.verified)),
    ]);
  }

  @override
  EmployerInsMonth? peekEmployerInsMonth(String storeId, DateTime month) => null;

  @override
  Future<void> setEmployerInsAuto(String storeId, bool on) async {
    _roGuard();
    if ((_isManager || _staffAt(storeId)) && !_can('accounts', storeId)) throw Exception('message: 只有老闆可以改這個設定,');
    _employerInsAuto[storeId] = on;
  }

  void _payablesOwner(String storeId) {
    if ((_isManager || _staffAt(storeId)) && !_can('accounts', storeId)) throw Exception('message: 待匯款只有老闆看得到,');
  }

  /// ops 0263：房租自動列、匯款日（正式版看 store_features.payable_extras；示範照店名：小城外不用）
  bool _payableExtras(String storeId) => AppConfig.selfSignup || storeId != 'xc';

  DateTime _payDay(DateTime payMonth, int day) {
    final last = DateTime(payMonth.year, payMonth.month + 1, 0).day;
    return DateTime(payMonth.year, payMonth.month, day.clamp(1, last));
  }

  @override
  Future<List<(DateTime, PayableItem)>> payablesExport(String storeId, DateTime from, DateTime to) async => [
        for (var m = DateTime(from.year, from.month); !m.isAfter(to); m = DateTime(m.year, m.month + 1))
          for (final i in await payablesMonth(storeId, m)) (m, i),
      ];

  @override
  Future<List<PayableItem>> payablesMonth(String storeId, DateTime month) async {
    _payablesOwner(storeId);
    final m = DateTime(month.year, month.month);
    final pay = DateTime(m.year, m.month + 1);
    final st = _payableSettings[storeId] ?? const PayableSettings();
    final mk = '$storeId|${m.year}-${m.month}';
    final out = <PayableItem>[];
    PayableItem item(String key, String kind, String name, String detail, double amount, DateTime due,
        {String? payee, String? bank, String? account, bool autoPaid = false, String? version}) {
      final saved = _payablePayees['$storeId|$key'];
      final marked = _payableMarks['$mk|$key'];
      return PayableItem(
        key: key,
        kind: kind,
        name: name,
        detail: sw(detail),
        amount: amount.roundToDouble(),
        dueDate: due,
        payee: saved?.payee ?? payee,
        bank: saved?.bank ?? bank,
        account: saved?.account ?? account,
        paid: autoPaid || marked != null,
        autoPaid: autoPaid,
        paidAt: _payablePaidAt['$mk|$key'],
        paidAmount: marked,
        checkVersion: version,
      );
    }

    // ops 0227：薪資、月結廠商要校對完才列；租金、固定支出不再自動列（手動加一筆）
    final confirmed = {for (final c in _payableConfirms) if (c.startsWith('$storeId|${m.year}-${m.month}|')) c.split('|').last};
    if (confirmed.contains('salary') && _can('payroll', storeId)) { // 薪資沒開給他看的不列（同資料庫 app.payroll_visible）
    // 薪資：實發−領現（同薪資單的實際入帳）；帳號照員工資料
    final dir = {for (final e in await _staffAll(storeId)) e.personId: e};
    for (final r in await payrollMonth(storeId, m)) {
      final net = (r.gross ?? 0) - r.extras.cashPaid;
      if (net <= 0) continue;
      final e = dir[r.personId];
      out.add(item('pay:${r.personId}', 'salary', r.slipName,
          '${m.month} 月薪資${r.status == 'published' ? '' : '・還沒發布'}${r.extras.cashPaid > 0 ? '・領現 ${r.extras.cashPaid.round()} 另外給' : ''}',
          net, _payDay(pay, st.salaryDay),
          bank: e?.bankCode, account: e?.bankAccount));
    }
    }
    // 月結廠商：帳務勾了「已核對」的才列；同一個收款人要整組都勾好（ops 0342，跟 app.vendor_checked_groups 同一套）
    final me = (await myMemberships()).where((x) => x.storeId == storeId).firstOrNull;
    if (me == null) throw const StaleWrite('請重新選擇店家');
    final contacts = _contactsOf(storeId); // 整家店一起算，跟他自己看不看得到廠商資料無關（同資料庫）
    final payee = payeeMapFor(_payableMerges[storeId] ?? const [], m);
    final checks = await _asStore(() => VendorCheckService(repo: this, membership: me.withRole(Role.owner), month: m).demoChecks());
    final names = <String, String>{};
    for (final v in checks) {
      final target = payeeOf(v.vendor, payee);
      names.putIfAbsent(_vendorKey(target), () => target);
    }
    // 原進貨移走或刪除時，保留已匯的紀錄供核對，不可直接消失。
    for (final k in _payableMarks.keys.where((k) => k.startsWith('$mk|ven:n:'))) {
      names.putIfAbsent(k.substring(mk.length + 1), () => k.substring('$mk|ven:n:'.length));
    }
    String money(int cents) => _thousands.format((cents / 100).round());
    int payable(VendorCheck v) => v.quickCents ?? v.bookCents;
    String note(VendorCheck v) {
      if (!v.done) return '';
      final bill = v.quickCents ?? v.quickDraftCents;
      final book = wholeCents(v.bookCents);
      if (bill == null || (bill == book && v.quickCents == null)) return '';
      if (v.quickCents == null) return '請款 ${money(bill)} 元，照進貨付';
      return '照請款 ${money(bill)} 元付${v.rows.isEmpty ? '，還沒登記進貨' : bill == book ? '' : '，進貨 ${money(v.bookCents)} 元'}';
    }
    for (final entry in names.entries) {
      final key = entry.key, name = entry.value;
      final paidAt = _payablePaidAt['$mk|$key'];
      final group = checks.where((v) => _vendorKey(payeeOf(v.vendor, payee)) == key).toList()
        ..sort((a, b) => a.vendor.compareTo(b.vendor));
      final total = (group.fold<int>(0, (n, v) => n + payable(v)) / 100).roundToDouble();
      final ready = group.isNotEmpty && group.every((v) => v.done);
      if ((!ready || total <= 0) && paidAt == null) continue;
      final members = group.where((v) => payee.containsKey(v.vendor.toLowerCase())).map((v) => v.vendor).join('、');
      final notes = group.every((v) => note(v).isEmpty) ? '' :
          group.length == 1 && members.isEmpty ? note(group.single) : group.map((v) {
            final label = note(v);
            return '${v.vendor} ${money(payable(v))} 元${label.isEmpty ? '' : '（$label）'}';
          }).join('、');
      final c = contacts.where((c) => c.name.trim() == name).firstOrNull;
      final day = billingPayDay(c?.billingDay ?? '');
      final review = paidAt == null ? '' : !ready ? '已匯款，請再核對・進貨後來變了，請到帳務重新核對・'
          : _payableMarks['$mk|$key'] != total ? '已匯款，請再核對・' : '';
      out.add(item(key, 'vendor', name,
          '$review${group.fold<int>(0, (n, v) => n + v.rows.length)} 筆進貨${notes.isEmpty ? '' : '・$notes'}${members.isEmpty ? '' : '・含 $members'}',
          total, _payDay(pay, day ?? st.vendorDay),
          bank: c?.bank, account: c?.account,
          version: jsonEncode([paidAt?.toIso8601String(),
            for (final v in group) [v.vendor, v.revision, v.snapshot, v.quickCents, v.done]])));
    }
    // 帳務「其他支出」勾了列入待匯款的（ops 0262，三家都一樣）：每月固定的、這個月記的；匯款日有填照填的（ops 0263）
    for (final r in _recurring[storeId] ?? const <RecurringExpenseItem>[]) {
      final k = r.payableIn(m);
      if (k == null) continue;
      final amt = r.amountFor(m);
      if (amt.round() <= 0) continue;
      final note = (r.note ?? '').trim();
      out.add(item('rec:${r.id}', k == 'misc' ? 'fixed' : k, r.name, '其他支出・每月固定${note.isEmpty ? '' : '・$note'}', amt,
          _payDay(pay, r.payableDay ?? st.dayOf(k))));
    }
    // 下個月付的（這個月的帳）＋同一個月就要付的（下個月的帳、下個月付；ops 0364）
    for (final (em, same) in [(m, false), (pay, true)]) {
      for (final x in _expItems[_ek(storeId, em)] ?? const <ExpenseItem>[]) {
        final k = x.payableKind;
        if (k == null || x.amount.round() <= 0 || x.payableThisMonth != same) continue;
        final note = (x.note ?? '').trim();
        out.add(item('exp:${x.id}', k == 'misc' ? 'fixed' : k, x.name, '其他支出・${em.month} 月${note.isEmpty ? '' : '・$note'}', x.amount,
            _payDay(pay, x.payableDay ?? st.dayOf(k))));
      }
    }
    // 損益設定的租金每月金額（ops 0263，小城外不用）：這個月沒填就沿用最近填的那個月，填 0 之後不列
    if (_payableExtras(storeId)) {
      final rate = await rentBarRate(storeId);
      if (rentBaseIsAuto(rate, m)) {
        final s = await monthlySummary(storeId, m);
        final bar = s.drinksRevenue + s.foodRevenue + s.projectAmount;
        if (bar > 0) {
          final pct = (rate!.$1 * 100).toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '');
          out.add(item('rent_base', 'rent', '房租', '酒吧營收 ${bar.round()} × $pct%', (bar * rate.$1).roundToDouble(),
              _payDay(pay, st.rentDay)));
        }
      } else {
        for (var back = 0; back < 120; back++) {
          final c = DateTime(m.year, m.month - back);
          final v = _fixed['$storeId-${c.year}-${c.month}-rent'];
          if (v == null) continue;
          if (v.round() > 0) {
            final from = back == 0 ? '' : '・沿用 ${c.year == m.year ? '' : '${c.year} 年 '}${c.month} 月的金額';
            out.add(item('rent_base', 'rent', '房租', '每月房租$from', v, _payDay(pay, st.rentDay)));
          }
          break;
        }
      }
    }
    // 勞健保・勞退（ops 0287，公版、自動算打開）：公司負擔＋薪資單上員工代扣，付款月的月底到期
    if (AppConfig.selfSignup && (_employerInsAuto[storeId] ?? true)) {
      final er = (await employerInsMonth(storeId, m))?.total ?? 0;
      var ee = 0.0;
      // 只算合計：看不到薪資的人、店長自己那一份都要算進來（同資料庫；Codex #558）
      for (final r in _payRows[_payKey(storeId, m)]?.values ?? const <PayrollRow>[]) {
        ee += r.insurance + r.extras.laborIns + r.extras.healthIns + r.extras.dependentsIns;
      }
      // 公司負擔是 0（例如時薪都沒填級距）但薪資單有代扣員工的：還是要繳（Codex P2）
      if (er + ee > 0) {
        String n(double v) => _thousands.format(v.round());
        out.add(item('ins', 'fixed', '勞健保・勞退',
            '${m.month} 月・公司負擔 ${n(er)}${ee > 0 ? '＋員工代扣 ${n(ee)}' : ''}・依投保級距試算，以繳費單為準', er + ee,
            _payDay(pay, 31)));
      }
    }
    // 手動加的（ops 0226）
    for (final x in _payableManual[storeId] ?? const <PayableManual>[]) {
      if (x.fromMonth!.isAfter(m) || (x.untilMonth != null && x.untilMonth!.isBefore(m))) continue;
      final v = x.at(m).item; // 那個月用的那一段（ops 0361）
      final note = (v.note ?? '').trim();
      out.add(item('man:${x.id}', v.category == 'rent' ? 'rent' : 'manual', v.name, '${x.recurring ? '每月' : '${m.month} 月'}${note.isEmpty ? '' : '・$note'}',
          v.amount, _payDay(pay, v.payDay),
          payee: v.payee, bank: v.bank, account: v.account));
    }
    const order = ['salary', 'vendor', 'rent', 'fixed', 'manual'];
    out.sort((a, b) {
      final k = order.indexOf(a.kind).compareTo(order.indexOf(b.kind));
      if (k != 0) return k;
      final d = a.dueDate.compareTo(b.dueDate);
      return d != 0 ? d : a.name.compareTo(b.name);
    });
    return out;
  }

  @override
  Future<void> payableMark(String storeId, DateTime month, String key, bool paid, {PayableItem? seen}) async {
    _roGuard();
    _payablesOwner(storeId);
    final m = DateTime(month.year, month.month);
    final k = '$storeId|${m.year}-${m.month}|$key';
    PayableItem? current;
    if (key.startsWith('ven:')) {
      current = (await payablesMonth(storeId, m)).where((item) => item.key == key).firstOrNull;
      // 匯過之後金額變了可以再勾一次，改記現在的金額；進貨後來變了的先到帳務重新核對（ops 0361）
      final again = paid && current != null && current.paid && current.paidAmount != current.amount;
      if (current == null || seen == null || current.checkVersion != seen.checkVersion ||
          current.amount != seen.amount || (current.paid == paid && !again)) {
        throw const StaleWrite('進貨、對帳或匯款狀態已變動，請重新核對');
      }
      if (again && current.needsRecheck) throw const StaleWrite('進貨後來變了，請先到帳務重新核對，再勾已匯款');
    }
    if (!paid) {
      _payableMarks.remove(k);
      _payablePaidAt.remove(k);
      return;
    }
    final it = current ?? (await payablesMonth(storeId, m)).where((i) => i.key == key).firstOrNull;
    if (it == null) throw Exception('message: PAYABLE_GONE：這一筆已經不在這個月的待匯款裡，請重新整理,');
    _payableMarks[k] = it.amount;
    _payablePaidAt[k] = DateTime.now();
  }

  @override
  Future<PayableSettings> payableSettings(String storeId) async {
    _payablesOwner(storeId);
    return _payableSettings[storeId] ?? const PayableSettings();
  }

  @override
  Future<void> savePayableSettings(String storeId, PayableSettings s) async {
    _roGuard();
    _payablesOwner(storeId);
    for (final d in [s.salaryDay, s.rentDay, s.fixedDay, s.vendorDay]) {
      if (d < 1 || d > 31) throw Exception('message: PAYABLE_DAY：日期請填 1～31（那個月沒有那天就算月底）,');
    }
    _payableSettings[storeId] = s;
  }

  @override
  Future<void> savePayablePayee(String storeId, String key, {String? payee, String? bank, String? account}) async {
    _roGuard();
    _payablesOwner(storeId);
    if (!(key == 'rent_base' || key.startsWith('rec:') || key.startsWith('exp:'))) {
      throw Exception('message: PAYABLE_KEY：只有租金、固定支出可以填收款帳號,');
    }
    String? t(String? v) => (v ?? '').trim().isEmpty ? null : v!.trim();
    if (t(payee) == null && t(bank) == null && t(account) == null) {
      _payablePayees.remove('$storeId|$key');
    } else {
      _payablePayees['$storeId|$key'] = (payee: t(payee), bank: t(bank), account: t(account));
    }
  }

  @override
  Future<List<PayrollSlip>> myPayslips(String storeId) async {
    // 跟正式版 payroll_my_slips 一樣只給「班表上綁到這個帳號、已經確認」的那一位（掌櫃全 10 情境重測 P0 #2：
    // 原本不管誰登入都給阿明的薪資單）。範例咖啡館裡示範帳號沒有對應到班表上的人＝沒有薪資單
    if (_bindingPending || _fresh || _isKiosk || storeId != 'yc') return const [];
    // 已經發布的月份（跟老闆、店長的薪資頁同一份），新的在前
    await _ensurePaid();
    final months = [
      for (final e in _payStatus.entries)
        if (e.value == 'published' && e.key.startsWith('$storeId|') && _payRows[e.key]?[_mePid] != null)
          DateTime(int.parse(e.key.split('|').last.split('-').first), int.parse(e.key.split('-').last))
    ]..sort((x, y) => y.compareTo(x));
    return [
      for (final m in months)
        PayrollSlip.fromPayrollRow(_payRows[_payKey(storeId, m)]![_mePid]!, m, _ycName,
            companyName: _payCompany[storeId] ?? '示範餐飲股份有限公司'),
    ];
  }

  // ---------------- 文件庫（ops 0176，示範）----------------
  Future<void> _delay() => Future<void>.delayed(const Duration(milliseconds: 250));
  final Map<String, List<StoreDoc>> _docs = {};
  final Map<String, List<DocDate>> _docDates = {};
  final Map<String, List<DocQuoteItem>> _docItems = {};
  int _docSeq = 100;

  void _seedDocs(String storeId) {
    if (_docs.containsKey(storeId)) return;
    if (!isSampleStore(storeId)) {
      // 自己開的新店：資料庫是空的（範例的租約、報價、保單只在範例店；試用報告 2026-12-02）
      _docs[storeId] = [];
      _docDates[storeId] = [];
      _docItems[storeId] = [];
      return;
    }
    final now = DateTime.now();
    DateTime inDays(int d) => DateTime(now.year, now.month, now.day + d);
    StoreDoc d(String id, String title, String kind, String vis, {String? vendor, DateTime? until, String? summary, List<String> points = const [], String mime = 'application/pdf', int ago = 10}) =>
        StoreDoc(
          id: '$storeId-$id', storeId: storeId, title: title, kind: kind, visibility: vis,
          storagePath: '$storeId/$id.pdf', fileName: '$title.pdf', mime: mime, bytes: 380000 + id.hashCode % 90000,
          status: 'ready', summary: summary, keyPoints: points, vendorName: vendor, validUntil: until, pageCount: 3,
          createdAt: now.subtract(Duration(days: ago)),
        );
    _docs[storeId] = [
      d('lease', '店面租約', 'contract', 'owner', vendor: '示範房東', until: inDays(122),
          summary: '店面租約，租期兩年，到期前三個月要書面通知是否續約。',
          points: ['每月租金依合約第 3 條', '每年 4 月調漲 3%', '押金 2 個月', '續約要提前 3 個月書面通知'], ago: 40),
      d('qa', '示範酒商A 2026 酒類報價單', 'quote', 'staff', vendor: '示範酒商A', until: inDays(31),
          summary: '示範酒商A 2026 年度酒類報價，未稅，滿 5,000 免運。', points: ['報價到年底有效', '滿 5,000 免運', '月結 30 天'], ago: 12),
      d('qb', '示範酒商B 酒類報價', 'quote', 'staff', vendor: '示範酒商B', summary: '示範酒商B 最新報價，含稅。', points: ['含稅價', '整箱另有折扣'], ago: 6),
      d('ice', '製冰機保固卡', 'warranty', 'all', vendor: '示範廚具行', until: inDays(210),
          summary: '製冰機原廠保固一年，壓縮機三年。', points: ['保固到期前可免費保養一次', '報修電話在背面'], mime: 'image/jpeg', ago: 90),
      d('ins', '營業責任險保單', 'insurance', 'owner', vendor: '示範產險', until: inDays(95),
          summary: '公共意外責任險，每年續保一次。', points: ['保額 500 萬', '每年續保'], ago: 60),
      // 小城外：世代每月的對帳單從信箱自動存進來（ops 0249，老闆 2026-12-11）；公版範例沒有
      if (!AppConfig.selfSignup && storeId == 'xc')
        for (var i = 1; i <= 12; i++)
          () {
            final p = DateTime(now.year, now.month - i);
            final got = DateTime(p.year, p.month + 1, 2, 15, 30);
            return StoreDoc(
              id: '$storeId-st$i', storeId: storeId, title: '世代 ${p.year}年${p.month}月 對帳單', kind: 'statement',
              visibility: 'owner', storagePath: '$storeId/st$i.pdf', fileName: '小城外${p.month}月份對帳單.pdf',
              mime: 'application/pdf', bytes: 150000 + i * 731, source: 'email', status: 'ready',
              createdAt: got, period: p, sourceLink: 'https://mail.google.com/mail/?authuser=0#all/demo$i',
            );
          }(),
    ];
    _docDates[storeId] = [
      DocDate(id: 1, docId: '$storeId-lease', label: '續約通知期限', dueDate: inDays(31), source: 'ai'),
      DocDate(id: 2, docId: '$storeId-lease', label: '租約到期', dueDate: inDays(122), remindDays: 60, source: 'ai'),
      DocDate(id: 3, docId: '$storeId-qa', label: '報價有效期限', dueDate: inDays(31), remindDays: 14, source: 'ai'),
      DocDate(id: 4, docId: '$storeId-ice', label: '保固到期', dueDate: inDays(210), source: 'ai'),
      DocDate(id: 5, docId: '$storeId-ins', label: '保險到期', dueDate: inDays(95), source: 'ai'),
    ];
    _docItems[storeId] = [
      DocQuoteItem(docId: '$storeId-qa', itemName: "Hendrick's Gin 700ml", unit: '瓶', unitPrice: 990),
      DocQuoteItem(docId: '$storeId-qa', itemName: 'Campari', unit: '瓶', unitPrice: 575),
      DocQuoteItem(docId: '$storeId-qa', itemName: 'Bombay Sapphire', unit: '瓶', unitPrice: 600),
      DocQuoteItem(docId: '$storeId-qa', itemName: '通寧水', unit: '箱', unitPrice: 460),
      DocQuoteItem(docId: '$storeId-qb', itemName: "Hendrick's Gin", unit: '瓶', unitPrice: 1030),
      DocQuoteItem(docId: '$storeId-qb', itemName: 'Campari', unit: '瓶', unitPrice: 555),
      DocQuoteItem(docId: '$storeId-qb', itemName: '通寧水 330ml', unit: '箱', unitPrice: 480),
    ];
  }

  /// 這家店的身分（同 myMemberships）：打卡、兼職帳號＝兼職；範例咖啡館其他人一律正職；範例酒吧照成員名單，不在名單上的＝老闆
  Role _roleAt(String storeId) => _isKiosk || _isPart
      ? Role.parttime
      : storeId == 'xc' && !_isNew
          ? Role.staff
          : _acctRole ?? Role.owner;

  /// 誰看得到這份文件：照正式版資料庫的規則（ops 0176 app.doc_roles）。
  /// 三份報告 2026-12-04：範例咖啡館的正職打得開「只有老闆」的店面租約（原本只分店長／其他，正職被當成老闆）
  bool _canSeeDoc(String storeId, StoreDoc d) {
    final role = _roleAt(storeId);
    return switch (d.visibility) {
      'owner' => role == Role.owner,
      'manager' => role == Role.owner || role == Role.manager,
      'staff' => role != Role.parttime,
      _ => true,
    };
  }

  @override
  Future<List<StoreDoc>> storeDocs(String storeId) async {
    await _delay();
    _seedDocs(storeId);
    return [for (final d in _docs[storeId]!) if (!_barred('docs', storeId) && _canSeeDoc(storeId, d)) d]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  @override
  Future<List<DocDate>> storeDocDates(String storeId) async {
    _seedDocs(storeId);
    final ids = {for (final d in await storeDocs(storeId)) d.id};
    return [for (final x in _docDates[storeId]!) if (ids.contains(x.docId)) x];
  }

  @override
  Future<List<DocQuoteItem>> storeDocQuoteItems(String storeId) async {
    _seedDocs(storeId);
    final ids = {for (final d in await storeDocs(storeId)) d.id};
    return [for (final x in _docItems[storeId]!) if (ids.contains(x.docId)) x];
  }

  StoreDoc _docCopy(StoreDoc d, {String? title, String? kind, String? visibility, String? status, String? summary,
          List<String>? keyPoints, String? vendorName, DateTime? validUntil, bool clearUntil = false}) =>
      StoreDoc(
        id: d.id, storeId: d.storeId, title: title ?? d.title, kind: kind ?? d.kind, visibility: visibility ?? d.visibility,
        storagePath: d.storagePath, fileName: d.fileName, mime: d.mime, bytes: d.bytes, source: d.source, status: status ?? d.status,
        summary: summary ?? d.summary, keyPoints: keyPoints ?? d.keyPoints, vendorName: vendorName ?? d.vendorName,
        validUntil: clearUntil ? null : (validUntil ?? d.validUntil), pageCount: d.pageCount, uploadedBy: d.uploadedBy,
        createdAt: d.createdAt, period: d.period, sourceLink: d.sourceLink,
      );

  void _replaceDoc(StoreDoc n) {
    final list = _docs[n.storeId]!;
    final i = list.indexWhere((x) => x.id == n.id);
    if (i >= 0) list[i] = n;
  }

  StoreDoc _findDoc(String docId) => _docs.values.expand((x) => x).firstWhere((x) => x.id == docId);

  @override
  Future<(String, String?)> uploadStoreDoc(String storeId,
      {required String fileName, required Uint8List bytes, String? title, required String kind, required String visibility}) async {
    _roGuard();
    await _delay();
    _seedDocs(storeId);
    final ext = docExtOf(fileName);
    if (ext == null) throw DocAskError('這種檔案不能上傳；可以傳 PDF、照片、Excel、Word、CSV、文字檔');
    final id = '$storeId-up${_docSeq++}';
    final name = (title ?? '').trim().isEmpty ? fileName.replaceFirst(RegExp(r'\.[A-Za-z0-9]+$'), '') : title!.trim();
    _docs[storeId]!.add(StoreDoc(
      id: id, storeId: storeId, title: name, kind: kind, visibility: visibility, storagePath: '$storeId/$id.$ext',
      fileName: fileName, mime: docFileTypes[ext], bytes: bytes.length, status: 'reading', createdAt: DateTime.now(),
    ));
    _demoRead(id);
    return (id, null);
  }

  void _demoRead(String docId) {
    Future<void>.delayed(const Duration(seconds: 4), () {
      final d = _findDoc(docId);
      _replaceDoc(_docCopy(d, status: 'ready', summary: '（示範）AI 讀完的摘要會出現在這裡：這份文件是什麼、跟店有什麼關係。',
          keyPoints: ['（示範）重點一：金額', '（示範）重點二：期限']));
    });
  }

  @override
  Future<String?> readStoreDoc(String docId) async {
    await _delay();
    _replaceDoc(_docCopy(_findDoc(docId), status: 'reading'));
    _demoRead(docId);
    return null;
  }

  @override
  Future<void> updateStoreDoc(String docId, Map<String, dynamic> patch) async {
    _roGuard();
    await _delay();
    final d = _findDoc(docId);
    _replaceDoc(_docCopy(d,
        title: patch['title'] as String?,
        kind: patch['kind'] as String?,
        visibility: patch['visibility'] as String?,
        summary: patch['summary'] as String?,
        keyPoints: patch['key_points'] == null ? null : [for (final x in patch['key_points'] as List) if ((x as String).trim().isNotEmpty) x.trim()],
        vendorName: patch['vendor_name'] as String?,
        validUntil: patch['valid_until'] == null || patch['valid_until'] == '' ? null : DateTime.parse(patch['valid_until'] as String),
        clearUntil: patch.containsKey('valid_until') && (patch['valid_until'] == null || patch['valid_until'] == '')));
  }

  @override
  Future<void> saveStoreDocDates(String docId, List<DocDate> dates) async {
    _roGuard();
    await _delay();
    final d = _findDoc(docId);
    _docDates[d.storeId]!
      ..removeWhere((x) => x.docId == docId)
      ..addAll([for (final x in dates) DocDate(id: _docSeq++, docId: docId, label: x.label, dueDate: x.dueDate, remindDays: x.remindDays, done: x.done, source: x.source)]);
  }

  @override
  Future<void> saveStoreDocItems(String docId, List<DocQuoteItem> items) async {
    _roGuard();
    await _delay();
    final d = _findDoc(docId);
    _docItems[d.storeId]!
      ..removeWhere((x) => x.docId == docId)
      ..addAll(items);
  }

  @override
  Future<void> deleteStoreDoc(String docId) async {
    _roGuard();
    await _delay();
    final d = _findDoc(docId);
    _docs[d.storeId]!.removeWhere((x) => x.id == docId);
    _docDates[d.storeId]!.removeWhere((x) => x.docId == docId);
    _docItems[d.storeId]!.removeWhere((x) => x.docId == docId);
  }

  @override
  Future<String> storeDocUrl(String storagePath) async => 'about:blank';

  @override
  Future<DocAnswer> askStoreDocs(String storeId, String question, List<(String, String)> history, {String? docId}) async {
    await Future<void>.delayed(const Duration(milliseconds: 900));
    _seedDocs(storeId);
    if (_docs[storeId]!.isEmpty) {
      return DocAnswer('${AppConfig.selfSignup ? '文件庫' : '資料庫'}裡還沒有文件。把合約、報價單、保固卡上傳之後，就能問「租約什麼時候到期」「哪家報價比較便宜」。', []);
    }
    final q = question.toLowerCase();
    DocSource src(String id, String title, {int? page, String? quote}) =>
        DocSource(kind: 'doc', docId: '$storeId-$id', title: title, page: page, quote: quote);
    if (q.contains('gin') || q.contains('琴酒') || q.contains('hendrick')) {
      final buys = _can('purchases', storeId); // 沒開進貨與成本：報價單看得到，上次實際買多少不說
      return DocAnswer('示範酒商A 最便宜，Hendrick\'s 一瓶 990 元；示範酒商B 是 1,030 元。${buys ? '上次實際進貨是 1,080 元，比報價貴 90 元，下次可以跟示範酒商A 叫。' : ''}',
          [src('qa', '示範酒商A 2026 酒類報價單', page: 2, quote: "Hendrick's Gin 700ml 990"), src('qb', '示範酒商B 酒類報價'),
           if (buys) DocSource(kind: 'purchases', title: '進貨紀錄')]);
    }
    if (q.contains('租') || q.contains('續約') || q.contains('房東')) {
      if (_roleAt(storeId) != Role.owner) return DocAnswer('文件裡找不到你看得到的租約，這類合約通常只有老闆看得到。', []);
      final due = DateTime.now().add(const Duration(days: 31));
      return DocAnswer('租約到期前三個月要書面通知房東，最晚是 ${due.month}/${due.day}，還有 31 天。每年 4 月租金調漲 3%。',
          [src('lease', '店面租約', page: 4, quote: '應於租期屆滿三個月前以書面通知')]);
    }
    if (q.contains('保固') || q.contains('製冰')) {
      return DocAnswer('製冰機原廠保固一年、壓縮機三年，保固到期前可以免費保養一次，報修電話在保固卡背面。', [src('ice', '製冰機保固卡')]);
    }
    if (q.contains('保險')) {
      if (_roleAt(storeId) != Role.owner) return DocAnswer('文件裡找不到你看得到的保險資料。', []);
      return DocAnswer('營業責任險保額 500 萬，三個月後到期，每年要續保一次。', [src('ins', '營業責任險保單', page: 1)]);
    }
    return DocAnswer('文件裡找不到這個問題的答案。可以換個說法，或先把相關的文件上傳到${AppConfig.selfSignup ? '文件庫' : '資料庫'}。', []);
  }

  // AI 助理（示範：固定幾種問法）。範例酒吧用固定的示範回答；自己開的新店、範例咖啡館照這家店自己的資料算，
  // 沒有資料就直接說還沒有，不編歷史數字（試用報告 2026-12-02）
  static const _demoAiHelp = '示範版的 AI 不連網路，只會回答幾種固定的問題：星期幾的營業額、哪天生意最好、成本率、明天的訂位、'
      '這週誰上班、合約或報價。正式版可以問店裡的任何資料，也能當一般的 AI 用（寫文案、翻譯）。';
  static String _n0(num v) => v.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  static String _pct(double? v) => v == null ? '—' : '${(v * 100).toStringAsFixed(1)}%';

  /// AI 助理（示範）算「今天」用的；測試換成固定的日子
  @visibleForTesting
  DateTime Function() assistantToday = bizToday;

  static const _shutOut = '你看不到';

  /// 照這家店自己的資料回答（不認得的問法回 null）
  Future<DocAnswer?> _ownAssistant(String storeId, String q) async {
    DocSource data(String t) => DocSource(kind: 'data', title: t);
    final today = assistantToday();
    String md(DateTime d) => '${d.month}/${d.day}';
    const wd = ['', '週一', '週二', '週三', '週四', '週五', '週六', '週日'];
    bool has(List<String> ws) => ws.any(q.contains);
    // 沒開給他看的那一塊不回數字（正式版的小燈用他自己的身分查，讀不到）
    DocAnswer? shut(Map<String, String> areas) {
      final no = [for (final e in areas.entries) if (!_can(e.key, storeId)) e.value];
      return no.isEmpty ? null : DocAnswer('$_shutOut${no.join('、')}，這一題沒辦法回答。要看的話，請老闆打開權限。', const []);
    }
    // 重測 12/10：問「這個月賺多少」「誰工時最高」原本回營業額、這週班表
    if (has(['賺多少', '淨利', '賺錢', '利潤', '損益', '賺了'])) {
      if (shut({'revenue': '營收', 'purchases': '進貨與成本'}) case final a?) return a;
      final m = DateTime(today.year, today.month);
      final s = _ownSummary(storeId, m);
      if (s.revenue <= 0) {
        return DocAnswer('${today.month} 月還沒有營收，算不出賺多少。登記營收、進貨之後就能問。', [data('每月總表 ${today.year}-${today.month}')]);
      }
      double? pay; // 看不到薪資：講明沒有扣，不能拿 0 去扣（會以為賺很多）
      try {
        if (_can('payroll', storeId)) pay = (await payrollEstimate(storeId, m)).autoBase;
      } catch (_) {}
      final left = s.revenue - s.purchaseCost - s.miscCost - (pay ?? 0);
      return DocAnswer(
          '${today.month} 月到今天，還沒扣租金和其他支出${pay == null ? '，也沒有扣薪水（你看不到薪資）' : ''}，大約${left >= 0 ? '賺' : '虧'} ${_n0(left.abs())} 元。\n'
          '算法：營收 ${_n0(s.revenue)} − 進貨 ${_n0(s.purchaseCost)} − 雜項 ${_n0(s.miscCost)}${pay == null ? '' : ' − 人事預估 ${_n0(pay)}'}。\n'
          '扣完租金、其他支出的淨利，${_can('accounts', storeId) ? '看總覽的「本月損益」' : '請問老闆（帳務沒有開放給你看）'}。',
          [data('每月總表 ${today.year}-${today.month}'), if (pay != null) data('薪資預估 ${today.month} 月')]);
    }
    if (has(['工時', '時數', '上最多', '做最多', '工作最久'])) {
      final m = DateTime(today.year, today.month);
      final PayrollEstimate est;
      try {
        est = await payrollEstimate(storeId, m);
      } catch (_) {
        return DocAnswer('工時要老闆或店長才看得到。', const []);
      }
      double h(PayrollEstimateRow r) => r.hours ?? r.schedHours;
      final rows = [for (final r in est.rows) if (!r.hidden && h(r) > 0) r]..sort((a, b) => h(b).compareTo(h(a)));
      if (rows.isEmpty) return DocAnswer('${today.month} 月還沒有排班或打卡，算不出工時。', [data('薪資預估 ${today.month} 月')]);
      String hr(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
      return DocAnswer(
          '${today.month} 月工時最多的是${rows.first.name}，${hr(h(rows.first))} 小時。\n'
          '${[for (final r in rows.take(3)) '・${r.name} ${hr(h(r))} 小時（${r.schedDays} 天）'].join('\n')}\n'
          '照這個月的班表時數算（還沒打卡的照排班時間）。',
          [data('薪資預估 ${today.month} 月')]);
    }
    // GPT63B-08：問「今天／昨天營業額」原本回全部日子的合計；營業日照凌晨 6 點切（assistantToday）
    final dayBack = q.contains('今天') || q.contains('今日') ? 0 : (q.contains('昨天') ? 1 : null);
    if (dayBack != null && has(['營業額', '營收', '生意', '收入', '做了多少'])) {
      if (shut({'revenue': '營收'}) case final a?) return a;
      final d = DateTime(today.year, today.month, today.day).subtract(Duration(days: dayBack));
      final e = _revList(storeId).where((e) => sameDay(e.bizDate, d) && e.received > 0).firstOrNull;
      final label = '${md(d)}（${wd[d.weekday]}）';
      if (e == null) {
        return DocAnswer('$label還沒有登記營收${dayBack == 0 ? '（今天還沒日結）' : ''}。日結登記之後再問我。', [data('營業額 ${md(d)}')]);
      }
      return DocAnswer(
          '$label營業額 ${_n0(e.received)} 元${e.guests > 0 ? '，來客 ${e.guests} 位，客單價 ${_n0(e.received / e.guests)} 元' : ''}。',
          [data('營業額 ${md(d)}')]);
    }
    if (has(['營業額', '營收', '生意', '賺', '星期', '週一', '週二', '週三', '週四', '週五', '週六', '週日', '禮拜'])) {
      if (shut({'revenue': '營收'}) case final a?) return a;
      final rev = [for (final e in _revList(storeId)) if (e.received > 0) e]..sort((a, b) => a.bizDate.compareTo(b.bizDate));
      if (rev.isEmpty) {
        return DocAnswer('這家店還沒有登記營收，所以算不出來。登記幾天之後，就能問「星期幾生意最好」「這個月平均一天多少」。', [data('營業額')]);
      }
      final total = rev.fold<double>(0, (a, e) => a + e.received);
      final best = rev.reduce((a, b) => b.received > a.received ? b : a);
      final byWd = <int, List<double>>{};
      for (final e in rev) {
        byWd.putIfAbsent(e.bizDate.weekday, () => []).add(e.received);
      }
      final avg = {for (final x in byWd.entries) x.key: x.value.reduce((a, b) => a + b) / x.value.length};
      final top = avg.entries.reduce((a, b) => b.value > a.value ? b : a);
      final ask = [for (var w = 1; w <= 7; w++) if (q.contains(wd[w]) || q.contains('星期${'一二三四五六日'[w - 1]}')) w];
      final lines = <String>[
        '${md(rev.first.bizDate)}～${md(rev.last.bizDate)} 一共 ${rev.length} 天有營收，合計 ${_n0(total)} 元，平均一天 ${_n0(total / rev.length)} 元。',
        for (final w in ask)
          avg[w] == null ? '${wd[w]}還沒有營收紀錄。' : '${wd[w]}平均 ${_n0(avg[w]!)} 元（${byWd[w]!.length} 天）。',
        '生意最好的是 ${md(best.bizDate)}（${wd[best.bizDate.weekday]}）${_n0(best.received)} 元；平均最高的是${wd[top.key]}，${_n0(top.value)} 元。',
      ];
      return DocAnswer(lines.join('\n'), [data('營業額 ${md(rev.first.bizDate)}～${md(rev.last.bizDate)}')]);
    }
    if (has(['成本率', '進貨', '成本'])) {
      if (shut({'purchases': '進貨與成本'}) case final a?) return a;
      final m = DateTime(today.year, today.month);
      final s = _ownSummary(storeId, m);
      if (!s.hasCostRecords) {
        return DocAnswer('${today.month} 月還沒有進貨紀錄，成本率算不出來。在「進貨」登記之後就能問。', [data('每月總表 ${today.year}-${today.month}')]);
      }
      final g = costGroupNames(_storeKinds[storeId]);
      return DocAnswer(
          '${today.month} 月到今天：${g.drink}成本率 ${_pct(s.drinkCostRate)}、${g.food}成本率 ${_pct(s.foodCostRate)}，'
          '總進貨成本率 ${_pct(s.totalCostRate)}。\n進貨合計 ${_n0(s.totalCost)} 元，營收 ${_n0(s.revenue)} 元。',
          [data('每月總表 ${today.year}-${today.month}')]);
    }
    if (has(['訂位', '幾組', '幾位客人'])) {
      if (shut({'reservations': '訂位'}) case final a?) return a;
      final day = DateTime(today.year, today.month, today.day + 1);
      await _pullWebBookings(storeId); // 訂位頁剛新增、取消的先讀進來（Codex 審查）
      final list = [
        for (final r in (_demoRes[storeId] ??= isSampleStore(storeId) ? _seedReservations(storeId) : []))
          if (r.date.year == day.year && r.date.month == day.month && r.date.day == day.day && r.status == 'confirmed') r,
      ]..sort((a, b) => a.time.compareTo(b.time));
      if (list.isEmpty) return DocAnswer('明天（${md(day)}）還沒有訂位。', [data('訂位 ${md(day)}')]);
      final guests = list.fold<int>(0, (a, r) => a + r.party);
      return DocAnswer('明天（${md(day)}）目前 ${list.length} 組、$guests 位：${list.map((r) => '${r.time} ${r.party} 位').join('、')}。',
          [data('訂位 ${md(day)}')]);
    }
    if (has(['班表', '上班', '誰', '排班', '人力'])) {
      final mon = DateTime(today.year, today.month, today.day - (today.weekday - 1));
      final days = [for (var i = 0; i < 7; i++) DateTime(mon.year, mon.month, mon.day + i)];
      // 這週跨月時，兩個月的班表都要讀（只讀這個月，月底、月初那幾天會不見；Codex 審查）
      final months = <int, ShiftMonth>{};
      for (final d in days) {
        months[d.year * 12 + d.month] ??= await shiftMonth(storeId, DateTime(d.year, d.month));
      }
      final src = data('班表 ${months.values.map((m) => '${m.month.month} 月').join('、')}');
      String? who(DateTime d) {
        final month = months[d.year * 12 + d.month]!;
        final names = [
          for (final p in month.people)
            if (ShiftMonth.isOn(month.mark(p.id, d.day))) p.fullName ?? p.name,
        ];
        return names.isEmpty ? null : '${md(d)}（${wd[d.weekday]}）${names.length} 人：${names.join('、')}';
      }
      final lines = [for (final d in days) who(d)].whereType<String>().toList();
      if (lines.isEmpty) return DocAnswer('這週（${md(days.first)}～${md(days.last)}）還沒有排班。可以到「班表」排，或用自動排班。', [src]);
      return DocAnswer('這週（${md(days.first)}～${md(days.last)}）：\n${lines.join('\n')}', [src]);
    }
    if (has(['合約', '租', '報價', '保固', '保險', '文件'])) {
      if (shut({'docs': '文件庫'}) case final a?) return a;
      final a = await askStoreDocs(storeId, q, const []);
      return DocAnswer(a.answer, a.sources);
    }
    return null;
  }

  @override
  Future<DocAnswer> askAssistant(String storeId, String question, List<(String, String)> history,
      {List<String> routes = const [],
      String? help,
      String? screen,
      bool tickets = false,
      List<Map<String, String>> images = const [],
      String? docId}) async {
    // 示範版不連 AI：附圖回一句說明；說要回報、想要功能就寫一張示範需求單（照他打的字），其餘照舊用認得的問法回答
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    // 公版（ops 0286）：正職、兼職只能問 App 怎麼用（不查資料、不代改、不開需求單、不能附圖）；兩家店照舊不開放
    if (_isStaff || _isKiosk || (AppConfig.selfSignup && _staffAt(storeId))) {
      if (!AppConfig.selfSignup) throw DocAskError('AI 助理只開放老闆、店長使用');
      if (images.isNotEmpty) throw DocAskError('附照片、截圖只有老闆、店長能用；請直接打字問我 App 怎麼用。');
      final w = question.replaceAll(RegExp(r'[？?。！!，,\s]+'), ' ').trim();
      final f = w.isEmpty ? null : searchFaq(w, community: AppConfig.selfSignup).firstOrNull;
      if (f != null) return DocAnswer(f.$2, const [], demoLabel: '示範版・照說明回答');
      return DocAnswer(
          '我可以教你 App 怎麼用，例如去哪裡看班表、怎麼寫交接、怎麼盤點。店裡的數字或要改設定，請看 App 裡的畫面，或問老闆、店長。',
          const [],
          demoLabel: '示範版');
    }
    if (images.isNotEmpty) {
      return DocAnswer('示範版不會讀圖。正式版會看你附的照片、截圖，照畫面上的內容回答，例如按鈕是什麼意思、哪裡出錯了。', const [],
          demoLabel: '示範版・附圖');
    }
    if (tickets && RegExp(r'需求單|回報|轉告|跟你們說|想要|希望|沒有這個功能|壞掉|存不起來|一直轉圈').hasMatch(question)) {
      final bug = RegExp(r'壞|錯|轉圈|存不|當掉|打不開|閃退').hasMatch(question);
      final t = question.trim();
      return DocAnswer('我幫你把需求單寫好了，看一下內容，沒問題就按「送出」，想改可以直接改。', const [],
          demoLabel: '示範版・正式版會照你說的整理',
          ticket: SupportTicket(
              kind: bug ? 'bug' : 'feature',
              title: t.length > 20 ? t.substring(0, 20) : t,
              body: '・$t',
              screen: screen));
    }
    // 公版：要改訂位／排班設定（老闆 2026-12-08 合進 AI 助理；店長也可以，ops 0374）。示範版照設定助理認得的幾種說法
    final owner = !_isManager;
    for (final kind in const ['booking', 'shift']) {
      if (!routes.contains(kind)) continue;
      final r = kind == 'booking'
          ? await askBookingAssistant(storeId, question, const [])
          : await askShiftAssistant(storeId, question, const []);
      if (r.changes.isNotEmpty) return DocAnswer(r.reply, const [], proposal: r, target: kind, demoLabel: '示範版');
    }
    // 公版：營收記錯日期（ops 0271，只有老闆）。示範版：問題裡有「營收」和兩個日期（M/D），把第一天的移到第二天
    if (owner && routes.contains('fix') && question.contains('營收')) {
      final ds = RegExp(r'(\d{1,2})\s*[/月]\s*(\d{1,2})').allMatches(question).toList();
      if (ds.length >= 2) {
        final now = taipeiNow();
        DateTime at(RegExpMatch m) {
          final d = DateTime(now.year, int.parse(m.group(1)!), int.parse(m.group(2)!));
          return d.isAfter(now) ? DateTime(now.year - 1, d.month, d.day) : d;
        }
        final from = at(ds[0]), to = at(ds[1]);
        final x = _revList(storeId).where((r) => _sameDay(r.bizDate, from)).firstOrNull;
        if (x != null && x.id != null) {
          String iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
          final c = AssistChange({
            'op': 'revenue_date',
            'id': x.id,
            'amount': x.cash + x.creditCard + x.amex + x.deposit,
            'guests': x.guests,
            'before': iso(from),
            'after': iso(to),
          });
          final r = AssistReply(
              reply: '我把 ${from.month}/${from.day} 的營收整筆移到 ${to.month}/${to.day}，金額不變，看一下沒問題就按「確認修正」。',
              changes: [c]);
          return DocAnswer(r.reply, const [], proposal: r, target: 'fix', demoLabel: '示範版');
        }
      }
    }
    // 公版：客服修正支出的大項（ops 0269，只有老闆）。示範版：問題裡寫了這個月哪一筆的名字和要改成的大項才列
    if (owner && routes.contains('fix')) {
      final to = RegExp(r'(房租|租金|人事|雜項)').allMatches(question).map((m) => m.group(1)).lastOrNull;
      final after = switch (to) { '房租' || '租金' => 'rent', '人事' => 'payroll', '雜項' => 'misc', _ => null };
      if (after != null) {
        // 跟正式版一樣：沒說月份看這個月，說「上個月」「上上個月」「N 月」看那個月，說「全部」才看最近三個月（Codex P2）
        final now = taipeiNow();
        final named = RegExp(r'(\d{1,2})\s*月').firstMatch(question);
        final List<int> ks;
        if (RegExp(r'全部|三個月').hasMatch(question)) {
          ks = const [0, 1, 2];
        } else if (question.contains('上上個月')) {
          ks = const [2];
        } else if (question.contains('上個月')) {
          ks = const [1];
        } else if (named != null) {
          final m = int.parse(named.group(1)!);
          ks = [for (var k = 0; k < 3; k++) if (DateTime(now.year, now.month - k).month == m) k];
        } else {
          ks = const [0];
        }
        final changes = <AssistChange>[];
        for (final k in ks) {
          final month = DateTime(now.year, now.month - k);
          for (final x in await expenseItems(storeId, month)) {
            if (x.name.isEmpty || !question.contains(x.name) || x.category == after) continue;
            changes.add(AssistChange({
              'op': 'item_category',
              'table': 'expense_items',
              'id': x.id,
              'name': x.name,
              'month': '${month.year}-${month.month.toString().padLeft(2, '0')}',
              'amount': x.amount,
              'before': x.category,
              'after': after,
            }));
          }
        }
        if (changes.isNotEmpty) {
          final r = AssistReply(
              reply: '我把${changes.map((c) => c.raw['name']).join('、')}改成${AssistChange.fixCategoryNames[after]}，看一下沒問題就按「確認修正」。',
              changes: changes);
          return DocAnswer(r.reply, const [], proposal: r, target: 'fix', demoLabel: '示範版');
        }
      }
    }
    final q = question.toLowerCase();
    // 範例酒吧也照範例資料算（三份報告 2026-12-04：12 月問「這個月」卻回 11 月的固定答案）
    final own = await _ownAssistant(storeId, q);
    // 公版：問「怎麼用 App」照說明回答（示範版只認得常見問題的問法）。沒開給他看的那一塊先講明看不到，不要回成怎麼操作（GPT 複驗第三輪）
    if (help != null && !(own?.answer.startsWith(_shutOut) ?? false)) {
      final w = question.replaceAll(RegExp(r'[？?。！!，,\s]+'), ' ').trim();
      final f = w.isEmpty ? null : searchFaq(w, community: AppConfig.selfSignup).firstOrNull;
      if (f != null) return DocAnswer(f.$2, const [], demoLabel: '示範版・照說明回答');
    }
    if (own != null) {
      return DocAnswer(own.answer, own.sources,
          demoLabel: isSampleStore(storeId) ? '示範版・照範例資料算' : '示範版・照這家店登記的資料算');
    }
    if (isSampleStore(storeId) && (q.contains('合約') || q.contains('租') || q.contains('報價') || q.contains('琴酒'))) {
      final a = await askStoreDocs(storeId, question, history);
      return DocAnswer(a.answer, a.sources);
    }
    return DocAnswer(_demoAiHelp, [], demoLabel: '示範版');
  }


  // ---------------- 點單（ops 0274、0278；示範版存在記憶體） ----------------
  final _posMenus = <String, PosMenu>{};
  final _posOrdersBy = <String, List<PosOrder>>{};
  final _posNumbers = <String, int>{};
  int _posSeq = 0;

  /// 早餐店、小吃店、飲料店而且沒設過線上訂位＝點單（同 ops 0278、0343）
  bool _posMode(String storeId) => isPosKind(_storeKinds[storeId]) && (_resRow(storeId) == null || _retiredBooking.contains(storeId));

  @override
  Future<String> storeOrderMode(String storeId) async => _posMode(storeId) ? 'pos' : 'booking';

  /// 示範版自己開的早餐店從空的菜單開始（點單分頁會帶他走 3 步：選範本、改價、收錢習慣）；
  /// 其他（測試、截圖）用範例菜單
  final Set<String> _posEmptyStart = {};
  PosMenu _posMenuOf(String storeId) => _posMenus.putIfAbsent(storeId, () {
        // 飲料店的代號開頭是 demodrink：客人點餐頁的示範菜單、示範單照這個分店（tool/order）
        final settings = PosSettings(
            enabled: true,
            publicKey: _storeKinds[storeId] == 'drink' ? 'demodrink00000000000000000000000' : 'demo0000000000000000000000000000',
            followHours: true,
            autoDone: false, cashFloat: 0, preorder: false);
        if (_posEmptyStart.contains(storeId)) return PosMenu(settings: settings);
        // 飲料店的範例＝手搖飲範本（大小杯、甜度冰塊；ops 0343），收款多一個外送平台
        if (_storeKinds[storeId] == 'drink') {
          return _posFromTemplate('tea', PosMenu(settings: settings.copyWith(payMethods: ['cash', 'mobile', 'delivery'])));
        }
        return _posSampleMenu();
      });

  /// 示範用的早餐店菜單（正式版開店是空的，老闆自己建）
  PosMenu _posSampleMenu() {
    const add = PosOptionGroup(id: 'pg-add', name: '加料', min: 0, max: 2, options: [
      PosOption(id: 'po-egg', groupId: 'pg-add', name: '加蛋', priceDelta: 10),
      PosOption(id: 'po-cheese', groupId: 'pg-add', name: '加起司', priceDelta: 10, sortOrder: 1),
    ]);
    const ice = PosOptionGroup(id: 'pg-ice', name: '冰塊', min: 1, max: 1, sortOrder: 1, options: [
      PosOption(id: 'po-ice', groupId: 'pg-ice', name: '正常冰'),
      PosOption(id: 'po-less', groupId: 'pg-ice', name: '少冰', sortOrder: 1),
      PosOption(id: 'po-noice', groupId: 'pg-ice', name: '去冰', sortOrder: 2),
      PosOption(id: 'po-hot', groupId: 'pg-ice', name: '熱的', priceDelta: 5, sortOrder: 3),
    ]);
    // 中杯、大杯差 5 元（ops 0343：由餐點的價錢產生，每樣餐點自己一組）
    const milkSize = PosOptionGroup(id: 'pg-size-milk', name: '大小', min: 1, max: 1, sortOrder: -1, kind: 'size', options: [
      PosOption(id: 'po-milk-mid', groupId: 'pg-size-milk', name: '中杯'),
      PosOption(id: 'po-milk-big', groupId: 'pg-size-milk', name: '大杯', priceDelta: 5, sortOrder: 1),
    ]);
    const soySize = PosOptionGroup(id: 'pg-size-soy', name: '大小', min: 1, max: 1, sortOrder: -1, kind: 'size', options: [
      PosOption(id: 'po-soy-mid', groupId: 'pg-size-soy', name: '中杯'),
      PosOption(id: 'po-soy-big', groupId: 'pg-size-soy', name: '大杯', priceDelta: 5, sortOrder: 1),
    ]);
    return const PosMenu(
      categories: [
        PosCategory(id: 'pc-egg', name: '蛋餅', sortOrder: 1),
        PosCategory(id: 'pc-burger', name: '漢堡吐司', sortOrder: 2),
        PosCategory(id: 'pc-drink', name: '飲料', sortOrder: 3),
      ],
      items: [
        PosItem(id: 'pi-egg', categoryId: 'pc-egg', name: '原味蛋餅', price: 30, groupIds: ['pg-add'], featured: true),
        PosItem(id: 'pi-ham', categoryId: 'pc-egg', name: '火腿蛋餅', price: 40, sortOrder: 1, groupIds: ['pg-add'], featured: true),
        PosItem(id: 'pi-corn', categoryId: 'pc-egg', name: '玉米蛋餅', price: 40, sortOrder: 2, groupIds: ['pg-add']),
        PosItem(id: 'pi-burger', categoryId: 'pc-burger', name: '豬肉堡', price: 45, groupIds: ['pg-add'], featured: true),
        PosItem(id: 'pi-toast', categoryId: 'pc-burger', name: '火腿蛋吐司', price: 35, sortOrder: 1, groupIds: ['pg-add']),
        PosItem(id: 'pi-radish', categoryId: 'pc-burger', name: '蘿蔔糕', price: 35, sortOrder: 2, soldOut: true),
        PosItem(id: 'pi-tea', categoryId: 'pc-drink', name: '紅茶', price: 20, groupIds: ['pg-ice'], featured: true),
        PosItem(id: 'pi-milktea', categoryId: 'pc-drink', name: '奶茶', price: 30, sortOrder: 1, groupIds: ['pg-size-milk', 'pg-ice'], featured: true),
        PosItem(id: 'pi-soy', categoryId: 'pc-drink', name: '豆漿', price: 20, sortOrder: 2, groupIds: ['pg-size-soy', 'pg-ice']),
      ],
      groups: [add, milkSize, soySize, ice],
      settings: PosSettings(enabled: true, publicKey: 'demo0000000000000000000000000000', followHours: true, autoDone: false, cashFloat: 0, preorder: false),
    );
  }

  @override
  Future<PosMenu> posMenu(String storeId) async {
    final m = _posMenuOf(storeId);
    _posOrdersOf(storeId);
    return m;
  }

  @override
  Future<int> posMenuTemplate(String storeId, String template, {PosMenu? replacing}) async {
    _roGuard();
    if (!posTemplateJson.containsKey(template)) throw Exception('message: POS_MENU：沒有這個範本,');
    var m = _posMenuOf(storeId);
    if (m.items.isNotEmpty) {
      if (replacing == null) throw Exception('message: POS_MENU：菜單已經有餐點了，範本只能用在空的菜單,');
      // 選錯範本整份換掉（同資料庫 0371）：點過單的不行；別台剛改過菜單也不行
      if (_posOrdersOf(storeId).isNotEmpty) throw Exception('message: POS_MENU：已經點過單了，菜單不能整份換掉。請到「菜單」一樣一樣改,');
      if (jsonEncode(posMenuSeen(replacing)) != jsonEncode(posMenuSeen(m))) throw const StaleWrite('菜單剛剛被改過，這次沒有換');
      m = PosMenu(settings: m.settings);
    }
    m = m.copyWith(settings: m.settings.copyWith(setupStep: 1));
    final next = _posFromTemplate(template, m);
    _setMenu(storeId, next);
    return next.items.length;
  }

  /// 範本的內容加進空的菜單（同資料庫 pos_menu_template）
  PosMenu _posFromTemplate(String template, PosMenu base) {
    final t = jsonDecode(posTemplateJson[template]!) as Map<String, dynamic>;
    final gids = <String, String>{};
    final groups = [...base.groups];
    for (final (gi, g) in (t['groups'] as List).cast<Map>().indexed) {
      final gid = 'pg-${++_posSeq}';
      gids['${g['key']}'] = gid;
      groups.add(PosOptionGroup(
          id: gid, name: '${g['name']}', min: g['min'] as int, max: g['max'] as int, sortOrder: gi, kind: g['kind'] as String? ?? 'normal',
          options: [
            for (final (oi, o) in (g['options'] as List).cast<List>().indexed)
              PosOption(id: 'po-${++_posSeq}', groupId: gid, name: '${o[0]}', priceDelta: o[1] as int, sortOrder: oi)
          ]));
    }
    final cats = [...base.categories];
    final sized = <(String, List<(String, int)>)>[];
    final items = [...base.items];
    for (final (ci, c) in (t['categories'] as List).cast<Map>().indexed) {
      var cat = cats.where((x) => x.name == c['name']).firstOrNull;
      if (cat == null) cats.add(cat = PosCategory(id: 'pc-${++_posSeq}', name: '${c['name']}', sortOrder: ci));
      final sizes = (c['sizes'] as List?)?.cast<String>();
      for (final (ii, i) in (c['items'] as List).cast<List>().indexed) {
        final id = 'pi-${++_posSeq}';
        items.add(PosItem(id: id, categoryId: cat.id, name: '${i[0]}', price: i[1] as int, sortOrder: ii, featured: i[2] == 1,
            groupIds: [for (final k in [...(c['groups'] as List), if (i.length > 3) ...(i[3] as List)]) gids['$k']!]));
        if (sizes != null && i.length > 4) sized.add((id, [(sizes[0], i[1] as int), (sizes[1], i[4] as int)]));
      }
    }
    var menu = PosMenu(categories: cats, items: items, groups: groups, settings: base.settings);
    for (final (id, z) in sized) {
      menu = _posSizesApply(menu, id, z);
    }
    return menu;
  }

  /// 大小杯的價錢（同資料庫 app.pos_item_sizes_apply）：第一種的價錢＝餐點的價錢，其他存差多少。
  /// 每樣餐點自己一組「大小」；改價時名稱一樣的留著同一個選項代號，老樣子、還沒收錢的單才認得
  PosMenu _posSizesApply(PosMenu m, String itemId, List<(String, int)> sizes) {
    final names = [for (final z in sizes) z.$1.trim()];
    if (names.any((n) => n.isEmpty || n.length > 10) || names.toSet().length != names.length) {
      throw Exception('message: POS_MENU：大小的名稱要 1～10 個字、不能重複,');
    }
    if (sizes.length > 4) throw Exception('message: POS_MENU：一樣餐點最多 4 種大小,');
    if (sizes.any((z) => z.$2 < 0 || z.$2 > 9999)) throw Exception('message: POS_MENU：價錢要是 0～9999 的整數,');
    var groups = [...m.groups];
    String? gid;
    if (sizes.length >= 2) {
      final own = {for (final i in m.items) if (i.id == itemId) ...i.groupIds}
          .where((g) => (m.group(g)?.isSize ?? false) && !m.items.any((i) => i.id != itemId && i.groupIds.contains(g)));
      final mine = own.isEmpty ? null : m.group(own.first);
      final id = gid = mine?.id ?? 'pg-${++_posSeq}';
      groups = [
        for (final g in groups) if (g.id != id) g,
        PosOptionGroup(id: id, name: '大小', min: 1, max: 1, sortOrder: -1, kind: 'size', options: [
          for (final (i, n) in names.indexed)
            () {
              final had = mine?.options.where((o) => o.name == n).firstOrNull;
              return PosOption(
                  id: had?.id ?? 'po-${++_posSeq}', groupId: id, name: n,
                  priceDelta: sizes[i].$2 - sizes.first.$2, sortOrder: i, soldOut: had?.soldOut ?? false);
            }()
        ]),
      ];
    }
    final sizeIds = {for (final g in groups) if (g.isSize) g.id};
    final items = [
      for (final i in m.items)
        i.id == itemId
            ? i.copyWith(
                price: sizes.isEmpty ? null : sizes.first.$2,
                groupIds: [if (gid != null) gid, for (final g in i.groupIds) if (!sizeIds.contains(g)) g])
            : i
    ];
    // 沒有餐點在用的「大小」收掉
    groups = [for (final g in groups) if (!g.isSize || items.any((i) => i.groupIds.contains(g.id))) g];
    return m.copyWith(groups: groups, items: items);
  }

  @override
  Future<void> posMenuQuickSave(String storeId, List<Map<String, dynamic>> rows) async {
    _roGuard();
    final m = _posMenuOf(storeId);
    final byId = {for (final r in rows) r['id'] as String: r};
    if (byId.keys.any((id) => !m.items.any((i) => i.id == id))) throw Exception('message: POS_MENU：有一個餐點不是這家店的，請重新整理,');
    for (final r in rows) {
      if (r.containsKey('name') && ((r['name'] as String?) ?? '').trim().isEmpty) throw Exception('message: POS_MENU：餐點名稱要 1～30 個字,');
      if (r.containsKey('price') && (r['price'] is! int || (r['price'] as int) < 0 || (r['price'] as int) > 99999)) {
        throw Exception('message: POS_MENU：價錢要是 0～99999 的整數,');
      }
      // 打開之後別台改過（ops 0364）
      if (r['was'] case final Map<String, dynamic> was) {
        final it = m.items.firstWhere((i) => i.id == r['id']);
        if (jsonEncode(posQuickWas(m, it, was.keys)) != jsonEncode(was)) {
          throw StaleWrite('「${it.name}」剛剛在別台改過了，請看過再改');
        }
      }
    }
    var next = m.copyWith(items: [
      for (final i in m.items)
        if (byId[i.id] case final r?)
          i.copyWith(
              name: r.containsKey('name') ? (r['name'] as String).trim() : null,
              price: r['price'] as int?,
              active: r['active'] as bool?,
              featured: r['featured'] as bool?)
        else
          i
    ]);
    for (final r in rows) {
      if (r['sizes'] case final List z) {
        next = _posSizesApply(next, r['id'] as String, [for (final x in z.cast<List>()) ('${x[0]}', x[1] as int)]);
      }
    }
    if (next.settings.setupStep == 1) next = next.copyWith(settings: next.settings.copyWith(setupStep: 2)); // 價錢對好了（ops 0371）
    _setMenu(storeId, next);
  }

  /// 剛打開刷卡、收款方式沒有「刷卡」就加一格，不然刷卡的錢會記進「行動支付」（同 ops 0361 app.pos_card_line_ensure）
  void _posCardLineEnsure(String storeId) {
    final set = RevenueLineSet(_linesOf(storeId));
    if (!set.inUse || cardFallbackLine(set) == null) return;
    final list = _linesOf(storeId);
    final off = list.indexWhere((l) => l.isPay && l.bucket == 'card' && (l.name.contains('刷卡') || l.name.contains('信用')));
    if (off >= 0) {
      list[off] = list[off].copyWith(active: true);
      return;
    }
    final name = list.any((l) => l.name == '刷卡') ? '信用卡' : '刷卡';
    if (list.any((l) => l.name == name)) return;
    final cards = [for (final l in list) if (l.isPay && l.active && l.bucket == 'card') l.sortOrder];
    final after = cards.isNotEmpty ? cards : [for (final l in list) if (l.isPay) l.sortOrder];
    list.add(RevenueLine(
        id: 'demo-line-${++_lineSeq}', kind: 'pay', name: name, bucket: 'card', sortOrder: (after.isEmpty ? 0 : after.reduce(math.max)) + 1));
  }

  @override
  Future<void> setPosCounter(String storeId, Map<String, dynamic> v) async {
    _roGuard();
    final m = _posMenuOf(storeId);
    final methods = v['pay_methods'] == null ? null : [for (final x in posPayMethods) if ((v['pay_methods'] as List).contains(x)) x];
    if (methods != null && !methods.contains('cash')) throw Exception('message: POS_SET：收款方式一定要有現金,');
    if (methods != null && methods.contains('card') && !m.settings.payMethods.contains('card')) _posCardLineEnsure(storeId);
    _setMenu(storeId, m.copyWith(settings: m.settings.copyWith(
      staffDiscount: v['staff_discount'] as bool?,
      payFirst: v['pay_first'] as bool?,
      swipePay: v['swipe_pay'] as bool?,
      payMethods: methods,
      defaultDine: v['default_dine'] as String?,
      autoDone: v['auto_done'] as bool?,
      cashFloat: v['cash_float'] as int?,
      setupStep: 0,
    )));
  }

  @override
  Future<PosCheckoutResult> posCheckout(String storeId,
      {required String clientKey,
      required String dine,
      required List<PosDraftLine> lines,
      String? pay,
      int? received,
      String source = 'counter',
      String? note,
      String? guestName,
      String? phoneTail,
      DateTime? pickupAt,
      String? tableId,
      int? expectedTotal,
      PosDiscount? discount,
      List<PosPart> pays = const []}) async {
    _roGuard();
    // 同資料庫 0302：同一個代號再送＝照那張單原本的樣子回，不再收款
    final had = (_posOrdersBy[storeId] ?? const <PosOrder>[]).where((o) => o.clientKey == clientKey).firstOrNull;
    if (had != null) return (id: had.id, number: had.number, total: had.total, paid: had.isPaid, again: true);
    // 先算好錢、檢查收的夠不夠，再建單（同資料庫：收款不成立整張不成立）
    final priced = _posPrice(storeId, lines);
    final sum = priced.fold<int>(0, (s, l) => s + l.lineTotal);
    final total = sum - (discount?.amountOf(sum) ?? 0);
    if (expectedTotal != null && expectedTotal != total) {
      throw Exception('message: POS_PRICE：價錢剛剛改過了，現在合計 $total 元，請確認後再送出,');
    }
    if (pays.isNotEmpty) _posCheckParts(pays, total);
    if (pay == 'cash' && received != null && received < total) throw Exception('message: POS_PAY：收到的錢比應收的 $total 元少,');
    for (final m in [if (pays.isEmpty && pay != null) pay, for (final p in pays) p.method]) {
      _posCheckPayment(storeId, m, bizToday());
    }
    // 同資料庫 pos_order_create：桌子要是這家店的、只有內用
    final table = tableId == null ? null : (_posTables[storeId] ?? const <PosTable>[]).where((t) => t.id == tableId && t.active).firstOrNull;
    if (tableId != null && table == null) throw Exception('message: POS_ITEMS：這張桌子不能用,');
    if (table != null && dine != 'in') throw Exception('message: POS_ITEMS：外帶不用選桌子,');
    final r = await posCreateOrder(storeId, clientKey: clientKey, source: source, dine: dine, lines: lines,
        note: note, guestName: guestName, phoneTail: phoneTail, pickupAt: pickupAt, tableName: table?.name, discount: discount);
    if (table != null) {
      final (store, i) = _posFind(r.id);
      _posOrdersBy[store]![i] = _posInfoOf(_posOrdersBy[store]![i], tableId: table.id, tableName: table.name, dine: dine);
    }
    if (pay != null || pays.isNotEmpty) await posPayOrder(r.id, pay ?? 'split', received: received, pays: pays);
    return (id: r.id, number: r.number, total: total, paid: pay != null || pays.isNotEmpty, again: false);
  }

  @override
  Future<PosOrder?> posOrderByClientKey(String storeId, String clientKey) async =>
      (_posOrdersBy[storeId] ?? const <PosOrder>[]).where((o) => o.clientKey == clientKey).firstOrNull;

  @override
  Future<PosOrder?> posVoidKey(String storeId, String clientKey) async {
    final made = await posOrderByClientKey(storeId, clientKey);
    if (made == null) _posVoided.add((storeId, clientKey));
    return made;
  }

  final _posVoided = <(String, String)>{}; // 同資料庫 app.pos_void_keys

  /// 這張單讀不讀得到（同資料庫 0382 pos_orders_read）：點單加起來就是營收，跟每日營收同一套——
  /// 看不到全部營收的人，只看得到還沒結束的、還沒收的、昨天和今天的（下單、收錢、退款任何一個）
  bool _posSeen(String storeId, PosOrder o) =>
      _whole || _can('revenue', storeId) || o.isOpen || (o.payStatus == 'unpaid' && o.status != 'cancelled') ||
      [o.bizDate, o.paidBizDate, o.refundBizDate].any((d) => d != null && !d.isBefore(_recentDay));

  /// 測試用：這張單改成那一天收的（示範版收錢一律記今天）
  @visibleForTesting
  void debugPosPaidOn(String orderId, DateTime day) => _posPut(orderId, (o) => _posCopy(o, paidDay: day));

  @override
  Future<List<PosOrder>> posOrdersOfDay(String storeId, DateTime date) async => [
        for (final o in _posOrdersBy[storeId] ?? const <PosOrder>[])
          if (_posSeen(storeId, o)) if (_day(o.bizDate) == _day(date) || (o.paidBizDate != null && _day(o.paidBizDate!) == _day(date))) o
      ];

  /// 這家店的單（第一次讀到先放範例）；範例裡收過錢的也寫進每日營收，總覽、營收頁才跟「今日點單」對得起來
  List<PosOrder> _posOrdersOf(String storeId) {
    final had = _posOrdersBy[storeId];
    if (had != null) return had;
    if (_posEmptyStart.contains(storeId)) return _posOrdersBy[storeId] = [];
    final list = _posOrdersBy[storeId] = [
      for (final o in _storeKinds[storeId] == 'drink' ? _posSampleDrinks(storeId) : _posSampleOrders(storeId)) _posCopy(o)
    ];
    for (final day in {for (final o in list) if (o.isPaid) o.paidBizDate ?? o.bizDate}) {
      _posSyncRevenue(storeId, day);
    }
    return list;
  }

  /// 飲料店的範例單：一張做到一半、一張公司訂的、一張外送平台、一張還沒收錢、一張拿走了
  List<PosOrder> _posSampleDrinks(String storeId) {
    final now = DateTime.now();
    final day = bizToday(); // 台北的營業日，跟結帳記的日子同一個（原本看裝置的時區，國外早上會差一天、取餐號從 1 重來）
    final m = _posMenuOf(storeId);
    PosDraftLine cup(String name, List<String> picks, [int qty = 1]) {
      final it = m.items.firstWhere((i) => i.name == name);
      return PosDraftLine(itemId: it.id, name: name, unitPrice: 0, qty: qty, optionIds: [
        for (final g in m.groupsOf(it)) for (final o in g.options) if (picks.contains(o.name)) o.id
      ]);
    }

    PosOrder order(int no, int mins, List<PosDraftLine> cups,
        {String make = 'doing', String? method, String source = 'counter', String? name, String? tail, int? pickup, int done = 0}) {
      final lines = [for (final (i, l) in _posPrice(storeId, cups).indexed) i < done ? l.withDone(true) : l];
      return PosOrder(
          id: 'po-$no', bizDate: day, paidBizDate: method == null ? null : day, number: no, source: source, guestName: name, phoneTail: tail,
          status: make == 'served' && method != null ? 'closed' : 'open', makeStatus: make,
          payStatus: method == null ? 'unpaid' : 'paid', payMethod: method,
          total: lines.fold(0, (s, l) => s + l.lineTotal), itemCount: lines.fold(0, (s, l) => s + l.qty),
          createdAt: now.subtract(Duration(minutes: mins)), pickupAt: pickup == null ? null : posPickupAfter(now, pickup), lines: lines);
    }

    _posNumbers['$storeId|${_day(day)}'] = 5;
    return [
      order(1, 21, [cup('紅茶', ['大杯', '無糖', '去冰'])], make: 'served', method: 'cash'),
      order(2, 7, [cup('珍珠奶茶', ['大杯', '半糖', '少冰'], 2), cup('綠茶', ['中杯', '無糖', '去冰']), cup('提袋', [])], method: 'mobile', done: 1),
      order(3, 5, [cup('檸檬紅茶', ['大杯', '半糖', '正常冰']), cup('奶茶', ['中杯', '全糖', '熱的'])], method: 'delivery', name: 'Uber 1A2B'),
      order(4, 3, [cup('紅茶鮮奶', ['大杯', '少糖', '少冰', '椰果'])]),
      order(5, 1, [cup('烏龍茶', ['大杯', '無糖', '去冰'], 5), cup('珍珠奶茶', ['大杯', '微糖', '微冰'], 3), cup('提袋', [], 2)],
          source: 'phone', name: '陳小姐', tail: '5678', pickup: 20),
    ];
  }

  /// 示範看板：一張在做、一張做好等取餐、一張出餐了還沒收錢
  List<PosOrder> _posSampleOrders(String storeId) {
    final now = DateTime.now();
    final day = bizToday(); // 台北的營業日，跟結帳記的日子同一個（原本看裝置的時區，國外早上會差一天、取餐號從 1 重來）
    PosOrderLine l(String id, String name, int price, int qty, [List<Map<String, dynamic>> opts = const []]) {
      final unit = price + opts.fold<int>(0, (s, o) => s + (o['price'] as int));
      return PosOrderLine(id: 'pl-${++_posSeq}', itemId: id, name: name, unitPrice: unit, qty: qty, options: opts, lineTotal: unit * qty,
          categoryId: _posMenuOf(storeId).items.where((i) => i.id == id).firstOrNull?.categoryId);
    }
    final o1 = [l('pi-ham', '火腿蛋餅', 40, 1, [{'id': 'po-egg', 'group': '加料', 'name': '加蛋', 'price': 10}]), l('pi-milktea', '奶茶', 30, 1, [{'id': 'po-mid', 'group': '大小', 'name': '中杯', 'price': 0}, {'id': 'po-less', 'group': '冰塊', 'name': '少冰', 'price': 0}])];
    final o2 = [l('pi-burger', '豬肉堡', 45, 2), l('pi-tea', '紅茶', 20, 2, [{'id': 'po-noice', 'group': '冰塊', 'name': '去冰', 'price': 0}])];
    final o3 = [l('pi-toast', '火腿蛋吐司', 35, 1)];
    int sum(List<PosOrderLine> x) => x.fold(0, (s, e) => s + e.lineTotal);
    _posNumbers['$storeId|${_day(day)}'] = 3;
    return [
      PosOrder(id: 'po-1', bizDate: day, number: 1, dine: 'out', guestName: '王先生', makeStatus: 'served', total: sum(o3),
          itemCount: 1, createdAt: now.subtract(const Duration(minutes: 18)), lines: o3),
      PosOrder(id: 'po-2', bizDate: day, number: 2, dine: 'in', makeStatus: 'done', payStatus: 'paid', payMethod: 'cash', cashReceived: 200,
          total: sum(o2), itemCount: 4, createdAt: now.subtract(const Duration(minutes: 9)), lines: o2),
      PosOrder(id: 'po-3', bizDate: day, number: 3, dine: 'out', source: 'phone', guestName: '李小姐', phoneTail: '1234', makeStatus: 'doing',
          total: sum(o1), itemCount: 2, createdAt: now.subtract(const Duration(minutes: 4)), lines: o1),
    ];
  }

  static String _day(DateTime d) => '${d.year}-${d.month}-${d.day}';

  void _setMenu(String storeId, PosMenu m) => _posMenus[storeId] = m;

  @override
  Future<String> savePosCategory(String storeId,
      {String? id, required String name, int sortOrder = 0, bool active = true, String? revenueLineId}) async {
    _roGuard();
    final m = _posMenuOf(storeId);
    final n = name.trim();
    if (m.categories.any((c) => c.name == n && c.id != id)) throw Exception('已經有「$n」這一類了');
    final cid = id ?? 'pc-${++_posSeq}';
    final c = PosCategory(id: cid, name: n, sortOrder: sortOrder, active: active, revenueLineId: revenueLineId);
    _setMenu(storeId, PosMenu(
        categories: [for (final x in m.categories) if (x.id != cid) x, c],
        items: m.items, groups: m.groups, settings: m.settings));
    return cid;
  }

  @override
  Future<void> deletePosCategory(String id) async {
    _roGuard();
    for (final e in _posMenus.entries.toList()) {
      final m = e.value;
      if (!m.categories.any((c) => c.id == id)) continue;
      _posMenus[e.key] = PosMenu(
        categories: [for (final c in m.categories) if (c.id != id) c],
        items: [
          for (final i in m.items)
            i.categoryId == id ? i.copyWith(categoryId: () => null) : i
        ],
        groups: m.groups,
        settings: m.settings,
      );
    }
  }

  @override
  Future<String> savePosItem(String storeId,
      {String? id,
      required String name,
      required int price,
      String? categoryId,
      int sortOrder = 0,
      bool active = true,
      List<String> groupIds = const [],
      bool? featured,
      List<(String, int)>? sizes,
      String? description}) async {
    _roGuard();
    final m = _posMenuOf(storeId);
    final iid = id ?? 'pi-${++_posSeq}';
    final old = m.items.where((i) => i.id == iid).firstOrNull;
    final it = PosItem(
        id: iid, categoryId: categoryId, name: name.trim(), price: price, sortOrder: sortOrder, active: active,
        soldOut: old?.soldOut ?? false, featured: featured ?? old?.featured ?? false,
        // 「大小」跟著餐點自己走，不從 groupIds 換（同資料庫 pos_item_save）
        groupIds: [
          for (final g in old?.groupIds ?? const <String>[]) if (m.group(g)?.isSize ?? false) g,
          for (final g in groupIds) if (!(m.group(g)?.isSize ?? false)) g,
        ],
        featuredSort: old?.featuredSort ?? 0, imagePath: old?.imagePath,
        description: description == null ? old?.description : (description.trim().isEmpty ? null : description.trim()));
    var next = m.copyWith(items: [for (final x in m.items) if (x.id != iid) x, it]);
    if (sizes != null) next = _posSizesApply(next, iid, sizes);
    _setMenu(storeId, next);
    return iid;
  }

  @override
  Future<void> savePosFeaturedOrder(String storeId, List<String> itemIds) async {
    _roGuard();
    final m = _posMenuOf(storeId);
    final rank = {for (final (i, id) in itemIds.indexed) id: i + 1};
    _setMenu(storeId, PosMenu(categories: m.categories, groups: m.groups, settings: m.settings, items: [
      for (final i in m.items)
        if (rank[i.id] case final r?)
          i.copyWith(featuredSort: r)
        else
          i
    ]));
  }

  @override
  Future<void> sortPosMenu(String storeId, String kind, List<String> ids, {required List<String> seen}) async {
    _roGuard();
    final m = _posMenuOf(storeId);
    final now = kind == 'category' ? {for (final c in m.categories) c.id: c.sortOrder} : {for (final i in m.items) i.id: i.sortOrder};
    if (ids.any((id) => !now.containsKey(id)) || menuOrderMoved(seen, now)) {
      throw StaleWrite('${kind == 'category' ? '分類' : '餐點'}的順序剛剛在別台排過了，看過最新的再排');
    }
    final rank = {for (final (i, id) in ids.indexed) id: i + 1};
    _setMenu(storeId, PosMenu(groups: m.groups, settings: m.settings, categories: [
      for (final c in m.categories)
        if (kind == 'category' && rank.containsKey(c.id))
          PosCategory(id: c.id, name: c.name, sortOrder: rank[c.id]!, active: c.active, revenueLineId: c.revenueLineId)
        else
          c
    ], items: [
      for (final i in m.items)
        if (kind == 'item' && rank.containsKey(i.id)) i.copyWith(sortOrder: rank[i.id]) else i
    ]));
  }

  @override
  Future<void> deletePosItem(String id) async {
    _roGuard();
    for (final e in _posMenus.entries.toList()) {
      final m = e.value;
      _posMenus[e.key] = PosMenu(categories: m.categories, items: [for (final i in m.items) if (i.id != id) i], groups: m.groups, settings: m.settings);
    }
  }

  @override
  Future<String> savePosGroup(String storeId,
      {String? id, required String name, required int min, required int max, bool active = true, required List<PosOption> options,
      List<String> removedIds = const [], PosOptionGroup? expectedGroup, String? kind}) async {
    _roGuard();
    final m = _posMenuOf(storeId);
    final gid = id ?? 'pg-${++_posSeq}';
    final old = m.group(gid);
    if (id != null && (old == null ||
        (expectedGroup != null && jsonEncode(old.editSnapshot) != jsonEncode(expectedGroup.editSnapshot)) ||
        options.any((o) => !o.id.startsWith('new-') &&
            (removedIds.contains(o.id) || !old.options.any((x) => x.id == o.id))))) {
      throw const StaleWrite('這組選項剛被改過，請重新整理後再改');
    }
    final kept = [
      ...options,
      for (final x in old?.options ?? const <PosOption>[])
        if (!removedIds.contains(x.id) && !options.any((o) => o.id == x.id)) x,
    ];
    if (kept.where((o) => o.active).length < min) {
      throw Exception('message: POS_OPTIONS：啟用的選項少於必選數量，這次沒有儲存,');
    }
    final g = PosOptionGroup(id: gid, name: name.trim(), min: min, max: max, active: active, sortOrder: old?.sortOrder ?? 0, kind: kind ?? old?.kind ?? 'normal', options: [
      for (final (i, o) in kept.indexed)
        PosOption(
            id: o.id.startsWith('new-') ? 'po-${++_posSeq}' : o.id,
            groupId: gid, name: o.name.trim(), priceDelta: o.priceDelta, sortOrder: i, active: o.active, soldOut: o.soldOut,
            itemId: o.itemId)
    ]);
    _setMenu(storeId, PosMenu(categories: m.categories, items: m.items, groups: [for (final x in m.groups) if (x.id != gid) x, g], settings: m.settings));
    return gid;
  }

  @override
  Future<void> setPosItemsGroups(String storeId, List<String> itemIds, List<String> groupIds) async {
    _roGuard();
    final m = _posMenuOf(storeId);
    _setMenu(storeId, PosMenu(categories: m.categories, groups: m.groups, settings: m.settings, items: [
      for (final i in m.items)
        if (itemIds.contains(i.id))
          // 大小杯跟著餐點自己的價錢，不跟著整類換（ops 0343）
          i.copyWith(groupIds: [
            for (final g in i.groupIds) if (m.group(g)?.isSize ?? false) g,
            for (final g in groupIds) if (!(m.group(g)?.isSize ?? false)) g,
          ])
        else
          i
    ]));
  }

  @override
  Future<void> deletePosGroup(String id) async {
    _roGuard();
    for (final e in _posMenus.entries.toList()) {
      final m = e.value;
      _posMenus[e.key] = PosMenu(
        categories: m.categories,
        items: [
          for (final i in m.items)
            i.copyWith(groupIds: [for (final g in i.groupIds) if (g != id) g])
        ],
        groups: [for (final g in m.groups) if (g.id != id) g],
        settings: m.settings,
      );
    }
  }

  @override
  Future<void> setPosSoldOut(String kind, String id, bool soldOut) async {
    _roGuard();
    for (final e in _posMenus.entries.toList()) {
      final m = e.value;
      _posMenus[e.key] = PosMenu(
        categories: m.categories,
        items: [for (final i in m.items) kind == 'item' && i.id == id ? i.copyWith(soldOut: soldOut) : i],
        groups: [
          for (final g in m.groups)
            g.withOptions([for (final o in g.options) kind == 'option' && o.id == id ? o.copyWith(soldOut: soldOut) : o])
        ],
        settings: m.settings,
      );
    }
  }

  @override
  Future<void> setPosSettings(String storeId, Map<String, dynamic> v) async {
    _roGuard();
    final m = _posMenuOf(storeId);
    final s = m.settings;
    final pause = v['pause_minutes'] as int?;
    _setMenu(storeId, PosMenu(categories: m.categories, items: m.items, groups: m.groups, settings: s.copyWith(
      acceptOnline: v['accept_online'] as bool?,
      requireConfirm: v['require_confirm'] as bool?,
      pausedUntil: pause == null ? null : () => pause == 0 ? null : DateTime.now().add(Duration(minutes: pause)),
      maxOpenOrders: v['max_open_orders'] as int?,
      maxItems: v['max_items'] as int?,
      followHours: v['follow_hours'] as bool?,
      preorder: v['preorder'] as bool?,
    )));
    if (_posOrdersBy.containsKey(storeId)) _posPublishCall(storeId);
  }

  @override
  Future<List<PosOrder>> posOrders(String storeId, DateTime bizToday) async {
    final all = _posOrdersOf(storeId);
    await _posPullQr(storeId);
    _posPublishCall(storeId); // 剛建的單（點單分頁每 10 秒讀一次）也寫給示範叫號頁
    return [for (final o in all) if (o.isOpen || _day(o.bizDate) == _day(bizToday) ||
              (o.paidBizDate != null && _day(o.paidBizDate!) == _day(bizToday))) o];
  }

  @override
  Future<List<PosOrder>> posOrdersChanged(String storeId, DateTime since) async {
    await _posPullQr(storeId);
    _posPublishCall(storeId);
    // 示範版沒有修改時間：整批給，畫面照樣合併
    return [for (final o in _posOrdersBy[storeId] ?? const <PosOrder>[]) if (_posSeen(storeId, o)) o];
  }

  /// 跟資料庫 pos_price_items 同一套：伺服器算錢、檢查下架賣完、必選
  List<PosOrderLine> _posPrice(String storeId, List<PosDraftLine> lines) {
    final m = _posMenuOf(storeId);
    if (lines.isEmpty) throw Exception('message: POS_ITEMS：還沒點東西,');
    return [
      for (final l in lines) () {
        // 菜單沒有的東西（同資料庫 0368）
        if (l.isCustom) {
          if (l.name.trim().isEmpty || l.name.trim().length > 30 || l.unitPrice < 1 || l.unitPrice > 99999) {
            throw Exception('message: POS_ITEMS：菜單沒有的東西，請填名稱（30 字內）和 1～99999 元');
          }
          return PosOrderLine(id: 'pl-${++_posSeq}', name: l.name.trim(), unitPrice: l.unitPrice, qty: l.qty, lineTotal: l.unitPrice * l.qty, note: l.note, custom: true);
        }
        final it = m.items.where((i) => i.id == l.itemId && i.active).firstOrNull;
        if (it == null) throw Exception('message: POS_ITEMS：有餐點已經下架，請重新整理菜單,');
        if (it.soldOut) throw Exception('message: POS_SOLD_OUT：「${it.name}」賣完了,');
        final groups = m.groupsOf(it);
        final opts = [for (final g in groups) for (final o in g.liveOptions) if (l.optionIds.contains(o.id)) (g, o)];
        final bad = optionProblem(groups, l.optionIds.toSet());
        if (bad != null) throw Exception('message: POS_ITEMS：「${it.name}」$bad,');
        final sold = opts.where((x) => x.$2.soldOut).firstOrNull;
        if (sold != null) throw Exception('message: POS_SOLD_OUT：「${sold.$2.name}」沒有了,');
        final unit = math.max(0, it.price + opts.fold<int>(0, (s, x) => s + x.$2.priceDelta));
        return PosOrderLine(
            id: 'pl-${++_posSeq}', itemId: it.id, name: it.name, unitPrice: unit, qty: l.qty, categoryId: it.categoryId,
            options: [
              for (final x in opts)
                {'id': x.$2.id, 'group': x.$1.name, 'name': x.$2.name, 'price': x.$2.priceDelta, if (x.$2.itemId != null) 'item': x.$2.itemId}
            ],
            lineTotal: unit * l.qty, note: l.note);
      }()
    ];
  }

  PosOrder _posCopy(PosOrder o,
          {String? status, String? make, String? pay, String? method, int? received, bool clearReceived = false,
          List<PosOrderLine>? lines, String? note, DateTime? editedAt, String? cancelReason, DateTime? paidDay,
          DateTime? cancelledAt, int? total, int? discount, PosDiscount? Function()? rule, bool keepTotal = false, String? paidBy,
          List<PosPart>? pays, int refund = 0, DateTime? refundDay, List<PosTake>? takes, DateTime? leftAt}) {
    if (cancelledAt != null) _posCancelledAt[o.id] = cancelledAt;
    return PosOrder(
        id: o.id, bizDate: o.bizDate, paidBizDate: paidDay ?? o.paidBizDate, number: o.number, source: o.source, dine: o.dine, tableName: o.tableName, tableId: o.tableId,
        pays: pays ?? o.pays,
        refundBizDate: refundDay ?? o.refundBizDate,
        refunded: o.refunded + refund,
        refundedDay: refundDay == null ? o.refundedDay : refund + (o.refundBizDate != null && _day(o.refundBizDate!) == _day(refundDay) ? o.refundedDay : 0),
        paidAt: o.paidAt ?? (pay == 'paid' ? DateTime.now() : null),
        status: status ?? o.status, makeStatus: make ?? o.makeStatus, payStatus: pay ?? o.payStatus,
        payMethod: method ?? o.payMethod,
        total: total ?? (lines == null || keepTotal ? o.total : lines.fold(0, (s, l) => s + l.lineTotal)),
        discount: discount ?? o.discount,
        discountRule: rule == null ? o.discountRule : rule(),
        itemCount: lines == null ? o.itemCount : lines.fold(0, (s, l) => s + l.qty),
        note: note ?? o.note, guestName: o.guestName, phoneTail: o.phoneTail,
        cashReceived: clearReceived ? received : (received ?? o.cashReceived), parentId: o.parentId,
        createdAt: o.createdAt, editedAt: editedAt ?? o.editedAt, cancelReason: cancelReason ?? o.cancelReason,
        lines: lines ?? o.lines,
        clientKey: o.clientKey,
        pickupAt: o.pickupAt,
        paidBy: o.paidBy ?? paidBy,
        takes: takes ?? o.takes,
        canCollect: true,
        closedAt: status == null || status == o.status ? o.closedAt : (status == 'closed' ? DateTime.now() : null),
        leftAt: leftAt ?? o.leftAt,
      );
  }

  /// 示範版：哪天取消的（日結「取消 N 張」照取消那天算，同資料庫 0302）
  final _posCancelledAt = <String, DateTime>{};

  /// 做好又付好就結案（同資料庫 pos_order_touch）
  PosOrder _posTouch(PosOrder o) =>
      o.status == 'open' && o.makeStatus == 'served' && o.payStatus == 'paid' ? _posCopy(o, status: 'closed') : o;

  (String, int) _posFind(String orderId) {
    for (final e in _posOrdersBy.entries) {
      final i = e.value.indexWhere((o) => o.id == orderId);
      if (i >= 0) return (e.key, i);
    }
    throw Exception('找不到這張單');
  }

  /// 示範版的取餐叫號螢幕（ops 0285 pos_call_board 同一套）：號碼寫在這台瀏覽器（shared_preferences → localStorage），
  /// 示範叫號頁（…/call/）讀它；按完成的時間記在這裡，10 分鐘後叫號頁自己拿掉
  final Map<String, DateTime> _posReadyAt = {};
  void _posPublishCall(String storeId) {
    if (!kIsWeb) return;
    final key = _posMenuOf(storeId).settings.publicKey;
    if (key.isEmpty) return;
    final today = bizToday(), now = DateTime.now();
    final list = [for (final o in _posOrdersBy[storeId] ?? const <PosOrder>[]) if (_day(o.bizDate) == _day(today)) o];
    final making = [
      for (final o in list)
        if (o.status == 'open' && (o.makeStatus == 'todo' || o.makeStatus == 'doing') &&
            (o.pickupAt == null || !o.pickupAt!.isAfter(now.add(const Duration(minutes: 20)))))
          o.number
    ]..sort();
    final ready = [
      for (final o in list)
        if (o.status != 'cancelled' && (o.makeStatus == 'done' || o.makeStatus == 'served') && _posReadyAt[o.id] != null)
          {'n': o.number, 't': _posReadyAt[o.id]!.millisecondsSinceEpoch}
    ];
    final body = jsonEncode({'store': _posStoreName(storeId), 'making': making, 'ready': ready});
    SharedPreferences.getInstance().then((p) => p.setString('zg_demo_call_$key', body)).catchError((_) => false);
    // 示範點餐頁下一張單會是幾號、這家店叫什麼（那一頁照這個先給客人看，兩邊一開始就對得上）；飲料店、早餐店分開記
    final next = (_posOrdersBy[storeId] ?? const <PosOrder>[]).fold<int>(0, (m, o) => math.max(m, o.number)) + 1;
    final at = DateTime.now().millisecondsSinceEpoch;
    // 設了營業時間、開著「休息時間不收單」的，那一頁也照著擋；沒設就整天都收（跟「掃碼點餐」寫的一樣，GPT 驗收 ZD30）
    final set = _posMenuOf(storeId).settings, open = _demoHours[storeId], closed = _closedOf(storeId);
    _qrShare('zg_demo_qr_next', {
      key.startsWith('demodrink') ? 'drink' : 'meal': {
        'n': next, 'at': at, 'store': _posStoreName(storeId), 'pre': set.preorder ?? false,
        if ((set.followHours ?? false) && (open != null || closed.isNotEmpty))
          'hours': {
            for (var d = 1; d <= 7; d++)
              '$d': [
                if (!closed.contains(d))
                  for (final p in open == null ? const [('00:00', '24:00')] : _demoHoursByDay[storeId]?[d] ?? [open]) [p.$1, p.$2]
              ]
          },
      }
    });
    // 示範點餐頁送進來的單：做到哪也寫回去，客人那一頁跟著變（_posPullQr）
    if (_posQrOrder.isNotEmpty) {
      final byId = {for (final o in _posOrdersBy[storeId] ?? const <PosOrder>[]) o.id: o};
      _qrShare('zg_demo_qr_state', {
        for (final e in _posQrOrder.entries)
          if (byId[e.value] case final o?)
            e.key: {'by': _session, 'at': at, 'number': o.number, 'status': o.status, 'make_status': o.makeStatus, 'pay_status': o.payStatus}
      });
    }
  }

  /// 跟示範點餐頁共用的資料（同一個瀏覽器），只改自己那幾筆，別的示範分頁寫的留著；一天沒動的拿掉
  Future<void> _qrShare(String key, Map<String, dynamic> mine) async {
    if (mine.isEmpty) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      final old = _qrRead(p, key)..removeWhere((_, x) => x is! Map || DateTime.now().millisecondsSinceEpoch - ((x['at'] as num?) ?? 0) > 86400000);
      await p.setString(key, jsonEncode({...old, ...mine}));
    } catch (_) {}
  }

  static Map<String, dynamic> _qrRead(SharedPreferences p, String key) {
    try {
      return Map<String, dynamic>.from(jsonDecode(p.getString(key) ?? '{}') as Map);
    } catch (_) {
      return {};
    }
  }

  /// 客人那一張由這個分頁接。開著好幾個示範分頁時只有一個接得到：原本每個分頁都接、各給各的號碼，
  /// 客人那一頁的取餐號、付款狀態一直跳來跳去（全店實測 2026-12-30 C02）。接走的那個分頁關掉一分鐘後，別的才接
  final _qrTaking = <String>{};
  Future<bool> _qrClaim(SharedPreferences p, String v) async {
    bool free() {
      final x = _qrRead(p, 'zg_demo_qr_state')[v];
      return x is! Map || x['by'] == null || x['by'] == _session || DateTime.now().millisecondsSinceEpoch - ((x['at'] as num?) ?? 0) > 60000;
    }
    if (!free()) return false;
    await _qrShare('zg_demo_qr_state', {v: {'by': _session, 'at': DateTime.now().millisecondsSinceEpoch}});
    // 兩個分頁剛好同一刻寫：後寫的算數，等一下再看一次是不是自己
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await p.reload();
    return free();
  }

  /// 示範版：客人點餐頁（…/order/，同一個瀏覽器）送出的單，接進這家店的點單（老闆 2026-12-22：預覽要看得到「客人掃碼點單 → 平板出現」）。
  /// 點餐頁把最近 30 分鐘送出的單寫在瀏覽器（`flutter.zg_demo_qr`）；這裡每次讀單時看一下，沒接過的建成掃碼單。
  /// 只在示範版的網頁上動作，正式版的單走資料庫。
  final Map<String, String> _posQrOrder = {}; // 客人那邊的查看代號 → 這邊的單 id
  Future<void> _posPullQr(String storeId) async {
    if (!kIsWeb) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      final raw = p.getString('zg_demo_qr');
      if (raw == null || raw.isEmpty) return;
      final now = DateTime.now();
      for (final x in (jsonDecode(raw) as List).whereType<Map>()) {
        final v = x['v'];
        if (v is! String) continue;
        // 客人在點餐頁自己取消了（還沒接單的才能）：這邊跟著收掉
        if (x['gone'] == true) {
          if (_posQrOrder[v] case final id?) {
            _posPut(id, (o) => o.status == 'pending'
                ? _posCopy(o, status: 'cancelled', cancelReason: '客人自己取消', cancelledAt: now)
                : o);
          }
          continue;
        }
        if (_posQrOrder.containsKey(v)) continue;
        // 飲料店、早餐店各接各的（點餐頁的示範菜單照網址的代號分）
        if ('${x['k'] ?? ''}'.startsWith('demodrink') != _posMenuOf(storeId).settings.publicKey.startsWith('demodrink')) continue;
        final created = DateTime.tryParse('${x['created_at']}')?.toLocal() ?? now;
        if (now.difference(created) > const Duration(minutes: 30)) continue;
        if (!_qrTaking.add(v)) continue; // 這個分頁自己同時讀兩次：只建一張
        if (!await _qrClaim(p, v)) {
          _qrTaking.remove(v);
          continue;
        }
        final m = _posMenuOf(storeId);
        final lines = [
          for (final i in (x['items'] as List? ?? const []).whereType<Map>())
            PosOrderLine(
              id: 'pl-${++_posSeq}',
              itemId: m.items.where((it) => it.name == i['name']).firstOrNull?.id,
              categoryId: m.items.where((it) => it.name == i['name']).firstOrNull?.categoryId,
              name: '${i['name']}',
              unitPrice: (i['unit'] as num).toInt(),
              qty: (i['qty'] as num).toInt(),
              options: [for (final o in (i['options'] as List? ?? const []).whereType<Map>()) Map<String, dynamic>.from(o)],
              lineTotal: (i['total'] as num).toInt(),
              note: i['note'] is String && (i['note'] as String).isNotEmpty ? i['note'] as String : null,
            )
        ];
        if (lines.isEmpty) continue;
        // 有客人掃碼點進來了：這家示範店的掃碼點餐當成開著
        if (!m.settings.acceptOnline) {
          _setMenu(storeId, PosMenu(categories: m.categories, items: m.items, groups: m.groups, settings: m.settings.copyWith(acceptOnline: true)));
        }
        final day = await businessDate(storeId);
        final key = '$storeId|${_day(day)}';
        final no = (_posNumbers[key] ?? 0) + 1;
        _posNumbers[key] = no;
        final oid = 'po-${++_posSeq}';
        final guest = x['guest'] is Map ? x['guest'] as Map : const {};
        String? text(Object? t) => t is String && t.trim().isNotEmpty ? t.trim() : null;
        final pickup = DateTime.tryParse('${x['pickup_at']}')?.toLocal();
        _posQrOrder[v] = oid;
        final table = (_posTables[storeId] ?? const <PosTable>[]).where((t) => t.name == text(x['table'])).firstOrNull;
        _posOrdersBy.putIfAbsent(storeId, () => <PosOrder>[]).add(PosOrder(
              id: oid,
              bizDate: day,
              number: no,
              source: 'qr',
              dine: x['dine'] == 'in' ? 'in' : 'out',
              tableName: text(x['table']),
              tableId: table?.id,
              canCollect: true,
              status: m.settings.requireConfirm ? 'pending' : 'open',
              total: lines.fold(0, (t, l) => t + l.lineTotal),
              itemCount: lines.fold(0, (t, l) => t + l.qty),
              note: text(x['note']),
              guestName: text(guest['name']),
              phoneTail: text(guest['tail']),
              createdAt: created,
              lines: lines,
              pickupAt: pickup != null && pickup.isAfter(now) ? pickup : null,
            ));
      }
    } catch (_) {
      // 讀不到、格式不對：當作沒有，不影響點單
    }
  }

  String _posStoreName(String storeId) =>
      storeId == _newStore?.storeId ? _newStore!.storeName : (storeId == 'xc' ? _xcName : _ycName);

  void _posPut(String orderId, PosOrder Function(PosOrder) f) {
    final (store, i) = _posFind(orderId);
    final old = _posOrdersBy[store]![i];
    final now = _posOrdersBy[store]![i] = _posTouch(f(old));
    final ready = now.makeStatus == 'done' || now.makeStatus == 'served';
    if (ready && !(old.makeStatus == 'done' || old.makeStatus == 'served')) _posReadyAt[now.id] = DateTime.now();
    if (!ready) _posReadyAt.remove(now.id);
    if (now.isUnpaid) {
      _posTakeTimes.remove(now.id);
    } else if (old.takes.isNotEmpty && now.takes.isEmpty) {
      _posTakeTimes[now.id] = old.takes;
    }
    _posPublishCall(store);
    // 同資料庫觸發器（ops 0278）：收款、退款一變，那天的每日營收自動跟著改
    if (now.payStatus != old.payStatus || now.payMethod != old.payMethod || !identical(now.pays, old.pays) || now.refunded != old.refunded ||
        !identical(now.takes, old.takes)) {
      // 分開付收一份、退一份（ops 0387）：照收的那天
      final days = {
        for (final d in [
          now.paidBizDate ?? now.bizDate,
          if (now.refunded != old.refunded) now.refundBizDate ?? bizToday(),
          for (final t in [...old.takes, ...now.takes, ...?_posTakeTimes[now.id]]) _posTakenOn(t),
        ]) DateTime(d.year, d.month, d.day)
      };
      for (final d in days) {
        _posSyncRevenue(store, d);
      }
    }
  }

  /// 這一份是哪個營業日收的
  DateTime _posTakenOn(PosTake t) => t.at == null ? bizToday() : bizToday(toTaipei(t.at!));

  /// 分開付的單收滿之後改過付款方式：原本一份一份幾點收的（同資料庫 pos_orders.take_times，ops 0387）
  final Map<String, List<PosTake>> _posTakeTimes = {};

  /// 一份一份收了多少、幾點收的。改過付款方式的，照現在的付款方式對回原本收的時間（同資料庫 app.pos_take_times_now：同一種的先對，剩下的照先後）
  List<PosTake> _posTakesNow(PosOrder o) {
    final was = _posTakeTimes[o.id];
    if (o.takes.isNotEmpty || was == null) return o.takes;
    final need = <String, int>{};
    for (final p in o.pays.isEmpty ? [(method: o.payMethod ?? 'other', amount: o.total)] : o.pays) {
      need[p.method] = (need[p.method] ?? 0) + p.amount;
    }
    final left = [for (final t in was) t.amount], out = <PosTake>[];
    for (final same in const [true, false]) {
      for (final (i, t) in was.indexed) {
        for (final m in same ? [t.method] : (need.keys.toList()..sort())) {
          final a = math.min(left[i], need[m] ?? 0);
          if (a <= 0) continue;
          out.add(PosTake(key: t.key, method: m, amount: a, at: t.at));
          left[i] -= a;
          need[m] = need[m]! - a;
        }
      }
    }
    return out;
  }

  /// 那天抽屜的現金（同資料庫 app.pos_drawer_cash，ops 0387）：[open]＝分開付先收、還沒算進那天營收的（今天收滿、錢是前一天先收的是負的）；
  /// [since]＝某個時間之後點單又收進來、退出去的
  ({double open, double since}) _posDrawerCash(String storeId, DateTime day, DateTime? since) {
    final d = _day(day);
    var open = 0, moved = 0;
    bool late(DateTime? t) => since != null && t != null && t.isAfter(since);
    for (final o in _posOrdersBy[storeId] ?? const <PosOrder>[]) {
      if (o.status == 'cancelled' && o.isUnpaid) continue;
      final paidOn = o.payStatus == 'unpaid' ? null : _day(o.paidBizDate ?? o.bizDate);
      final takes = _posTakesNow(o);
      for (final t in takes) {
        if (t.method != 'cash') continue;
        final here = _day(_posTakenOn(t)) == d;
        if (here && paidOn != d) open += t.amount;
        if (!here && paidOn == d) open -= t.amount;
        if (here && late(t.at)) moved += t.amount;
      }
      if (takes.isEmpty && paidOn == d && late(o.paidAt)) moved += posCashDue(o.payMethod ?? 'other', o.total, o.pays);
    }
    for (final r in _posRefunds) {
      if (r.store == storeId && _day(r.day) == d && late(r.at)) moved -= posPartsSum(r.pays.where((p) => p.method == 'cash').toList());
    }
    return (open: open.toDouble(), since: moved.toDouble());
  }

  /// 示範版的「收款自動寫進每日營收」，跟 ops 0278 `app.pos_revenue_sync` 同一套：
  /// 只換點單管的那幾格（收款方式、點單分類對到的營收分類），手動記的其他格子不動；匯入的那天不碰。
  /// 每天點單上次帶進營收多少（營收 id → {分類 id: 金額}），同資料庫 daily_revenue.pos_lines（ops 0280）
  final Map<String, Map<String, double>> _posRevLines = {};

  String? _posPayLine(List<RevenueLine> pays, String method) {
    RevenueLine? pick(bool Function(RevenueLine) t) => pays.where(t).firstOrNull;
    return (switch (method) {
          'mobile' => pick((l) => l.name.contains('行動')) ?? pick((l) => l.bucket == 'card'),
          'card' => pick((l) => l.name.contains('刷卡') || l.name.contains('信用')) ?? pick((l) => l.bucket == 'card'),
          'delivery' => pick((l) => l.bucket == 'delivery') ?? pick((l) => l.name.contains('外送')),
          _ => null,
        } ??
        pick((l) => l.name == '現金') ??
        pick((l) => l.bucket == 'cash'))
        ?.id;
  }

  // 0312 示範版也要先確認收款有對應。沒有自訂營收欄的舊制範例店維持原樣。
  void _posCheckPayment(String storeId, String method, DateTime day) {
    final set = RevenueLineSet(_linesOf(storeId));
    if (!set.inUse) return;
    final pays = [for (final l in set.all) if (l.isPay && l.active) l];
    final orders = _posOrdersBy[storeId] ?? const <PosOrder>[];
    if (_posPayLine(pays, method) == null ||
        (_posPayLine(pays, 'cash') == null && orders.any((o) =>
          o.payMethod == 'cash' && (o.isPaid || o.payStatus == 'refunded') &&
          _day(o.paidBizDate ?? o.bizDate) == _day(day)))) {
      throw Exception('message: POS_CASH_LINE：這次沒有收款。請老闆到營收分類啟用現金，再試一次,');
    }
  }

  void _posSyncRevenue(String storeId, DateTime day) {
    final set = RevenueLineSet(_linesOf(storeId));
    if (!set.inUse) return;
    final pays = [for (final l in set.all) if (l.isPay && l.active) l];
    final sales = [for (final l in set.all) if (!l.isPay && l.active) l];
    String? saleLine(String? lineId, String? name) => (sales.where((l) => l.id == lineId).firstOrNull ??
            sales.where((l) => l.name == name).firstOrNull ??
            sales.where((l) => l.bucket == 'food').firstOrNull ??
            sales.firstOrNull)
        ?.id;
    final sum = _posDaySummaryOf(storeId, day, netted: true);
    // 退前幾天的單、改退現金的：不從那天的格子扣，記在點單退款（同資料庫 app.pos_cross_day_refund）
    final other = [for (final x in _posMoves(storeId, day)) if (!x.netted) ...x.pays];
    final back = -posPartsSum(other).toDouble(), backCash = -posPartsSum(other.where((p) => p.method == 'cash')).toDouble();
    final calc = <String, double>{};
    for (final e in sum.byMethod.entries) {
      final id = _posPayLine(pays, e.key);
      if (id != null) calc[id] = (calc[id] ?? 0) + e.value;
    }
    for (final c in sum.byCategory) {
      final id = saleLine(c.revenueLineId, c.name);
      if (id != null) calc[id] = (calc[id] ?? 0) + c.amount;
    }
    final list = _revList(storeId);
    final had = list.where((e) => _sameDay(e.bizDate, day)).firstOrNull;
    // 匯入、用檔案取代的那天不碰（同 ops 0280）
    if (had != null && (had.source != 'app' || had.fileImportId != null)) return;
    // 只換點單自己那一份（ops 0280）：這一格＝現在的 − 上次點單帶進來的 ＋ 這次點單算的；手動加的留著
    final pos = <String, double>{for (final e in calc.entries) if (e.value > 0) e.key: e.value};
    final prev = had == null ? const <String, double>{} : (_posRevLines[had.id] ?? const <String, double>{});
    final lines = <String, double>{...?had?.lines};
    for (final k in {...prev.keys, ...pos.keys}) {
      final v = (lines[k] ?? 0) - (prev[k] ?? 0) + (pos[k] ?? 0);
      if (v > 0) {
        lines[k] = v;
      } else {
        lines.remove(k);
      }
    }
    final cash = _posDrawerCash(storeId, day, had?.cashCounted == null ? null : had?.cashCountedAt); // ops 0387
    if (had == null && lines.isEmpty && back == 0 && cash.open == 0) return;
    final id = had?.id ?? 'rev${++_seq}';
    list.removeWhere((e) => e.id == had?.id);
    // 實點現金、差額原因、來客數、備註照舊（GPT 第四輪 P0：原本實點現金會被清掉）
    list.add(RevenueEntry.withLines(
        id: id, bizDate: DateTime(day.year, day.month, day.day), lines: lines, set: set, guests: had?.guests ?? 0, note: had?.note,
        cashCounted: had?.cashCounted, gapReason: had?.gapReason, gapPending: had?.gapPending ?? false,
        // 退款／折讓（ops 0288）照舊，不然點單一收款手記的退款就被清成 0（Codex P2）
        refund: had?.refund ?? 0, posRefund: back, posRefundCash: backCash, refundCash: had?.refundCash ?? 0,
        posOpenCash: cash.open, cashSince: cash.since, cashCountedAt: had?.cashCountedAt));
    _posRevLines[id] = pos;
  }

  @override
  Future<({String id, int number})> posCreateOrder(String storeId,
      {required String clientKey,
      required String source,
      required String dine,
      required List<PosDraftLine> lines,
      String? note,
      String? guestName,
      String? phoneTail,
      String? parentId,
      DateTime? pickupAt,
      String? tableName,
      int? expectedTotal,
      PosDiscount? discount}) async {
    _roGuard();
    if (_posVoided.contains((storeId, clientKey))) throw Exception('message: POS_VOID：這張剛剛按了「不要了」，沒有成立,');
    final priced = _posPrice(storeId, lines);
    final sum = priced.fold<int>(0, (s, l) => s + l.lineTotal);
    final due = sum - (discount?.amountOf(sum) ?? 0);
    if (expectedTotal != null && expectedTotal != due) {
      throw Exception('message: POS_PRICE：價錢剛剛改過了，現在合計 $due 元，請確認後再送出,');
    }
    // 同資料庫 pos_order_create：取餐時間要在 5 分鐘前到 7 天內
    final now = DateTime.now();
    if (pickupAt != null &&
        (pickupAt.isBefore(now.subtract(const Duration(minutes: 5))) || pickupAt.isAfter(now.add(const Duration(days: 7))))) {
      throw Exception('message: POS_ITEMS：取餐時間要在現在到 7 天內,');
    }
    if (phoneTail != null && phoneTail.isNotEmpty && !RegExp(r'^\d{4}$').hasMatch(phoneTail)) {
      throw Exception('message: POS_ITEMS：電話末碼請填 4 個數字,');
    }
    final day = await businessDate(storeId);
    final key = '$storeId|${_day(day)}';
    final no = (_posNumbers[key] ?? 0) + 1;
    _posNumbers[key] = no;
    final list = _posOrdersOf(storeId);
    final oid = 'po-${++_posSeq}';
    list.add(_posDiscounted(PosOrder(
      id: oid, bizDate: day, number: no, source: source, dine: dine,
      // 內用的追加單跟著原單的桌子（同資料庫 0337）
      tableName: tableName ?? (dine == 'in' ? list.where((o) => o.id == parentId).firstOrNull?.tableName : null),
      tableId: dine == 'in' ? list.where((o) => o.id == parentId).firstOrNull?.tableId : null,
      total: priced.fold(0, (s, l) => s + l.lineTotal), itemCount: priced.fold(0, (s, l) => s + l.qty),
      note: (note ?? '').trim().isEmpty ? null : note!.trim(),
      guestName: (guestName ?? '').trim().isEmpty ? null : guestName!.trim(),
      phoneTail: (phoneTail ?? '').isEmpty ? null : phoneTail,
      parentId: parentId, createdAt: DateTime.now(), lines: priced, clientKey: clientKey, pickupAt: pickupAt,
    ), discount));
    _posPublishCall(storeId);
    return (id: oid, number: no);
  }

  @override
  Future<String?> posEditOrder(String orderId, List<PosDraftLine> lines,
      {String? note, String? expectUpdatedAt, bool setDiscount = false, PosDiscount? discount, int? expectedTotal}) async {
    _roGuard();
    final (store, i) = _posFind(orderId);
    final o = _posOrdersBy[store]![i];
    if (!o.isOpen) throw Exception('message: POS_STATE：這張單已經${o.status == 'cancelled' ? '取消了' : '結束了'},');
    if (o.payStatus != 'unpaid') throw Exception('message: POS_STATE：已經收款的單不能改；要加點請另開一張追加單,');
    _posTakesGuard(o);
    if (o.makeStatus == 'served') throw Exception('message: POS_STATE：已經出餐了；要加點請另開一張追加單,');
    // 原本點的照原本的價錢、新加的照現在的（同資料庫 app.pos_keep_prices，ops 0371）
    final draft = posKeepPrices(o, lines, _posMenuOf(store)).lines;
    final priced = _posPrice(store, draft);
    String sig(PosOrderLine l) => '${l.itemId ?? '${l.name}${l.unitPrice}'}|${l.options.map((x) => x['name']).join(',')}|${l.note ?? ''}|${l.qty}';
    final had = {for (final l in o.lines) sig(l): l};
    final kept = [
      for (final (j, l) in priced.indexed)
        PosOrderLine(id: l.id, itemId: l.itemId, name: l.name, unitPrice: draft[j].unitPrice, qty: l.qty, options: l.options,
            lineTotal: draft[j].total, note: l.note, categoryId: l.categoryId, custom: l.custom,
            done: had[sig(l)]?.done ?? false, partDone: had[sig(l)]?.partDone ?? const {})
    ];
    final next = _posDiscounted(
        _posCopy(o, lines: kept, note: note, editedAt: DateTime.now(), make: o.makeStatus == 'done' ? 'doing' : null),
        setDiscount ? discount : o.discountRule);
    if (expectedTotal != null && expectedTotal != next.total) {
      throw Exception('message: POS_PRICE：價錢剛剛改過了，現在合計 ${next.total} 元，請確認後再送出,');
    }
    _posOrdersBy[store]![i] = next;
    return null;
  }

  /// 折扣（同資料庫 app.pos_discount_apply）：總價、每一樣分攤多少
  PosOrder _posDiscounted(PosOrder o, PosDiscount? rule) {
    final amounts = [for (final l in o.lines) l.lineTotal];
    final sum = amounts.fold<int>(0, (a, b) => a + b);
    final off = rule?.amountOf(sum) ?? 0;
    final shares = splitDiscount(amounts, off);
    return _posCopy(o, total: sum - off, discount: off, rule: () => rule, lines: [for (final (i, l) in o.lines.indexed) l.withDiscount(shares[i])]);
  }

  @override
  Future<({int total, int discount, String? version})> posDiscountOrder(String orderId, PosDiscount? discount,
      {String? expectUpdatedAt}) async {
    _roGuard();
    final (store, i) = _posFind(orderId);
    final o = _posOrdersBy[store]![i];
    if (o.status == 'cancelled') throw Exception('message: POS_STATE：這張單已經取消了,');
    if (o.payStatus != 'unpaid') throw Exception('message: POS_STATE：已經收款的單不能再打折,');
    _posTakesGuard(o);
    final n = _posOrdersBy[store]![i] = _posDiscounted(o, discount);
    return (total: n.total, discount: n.discount, version: null);
  }

  @override
  Future<void> posItemDone(String lineId, bool done, {String? part}) async {
    _roGuard();
    for (final list in _posOrdersBy.values) {
      for (final (i, o) in list.indexed) {
        if (!o.lines.any((l) => l.id == lineId)) continue;
        if (o.status == 'pending') throw Exception('message: POS_STATE：這張單還沒接單,');
        if (o.status == 'cancelled') throw Exception('message: POS_STATE：這張單已經取消了,');
        list[i] = _posCopy(o, lines: [for (final l in o.lines) l.id == lineId ? l.withPart(part, done) : l], keepTotal: true);
        return;
      }
    }
    throw Exception('找不到這一項');
  }

  // 老樣子（ops 0344；示範版存在記憶體）
  final _posPresets = <String, List<PosPreset>>{};

  @override
  Future<List<PosPreset>> posPresets(String storeId) async => sortPresets(_posPresets[storeId] ?? const []);

  @override
  Future<String> savePosPreset(String storeId,
      {String? id, required String name, required List<PosDraftLine> lines, String? expectUpdatedAt}) async {
    _roGuard();
    final n = name.trim();
    final list = _posPresets.putIfAbsent(storeId, () => []);
    if (n.isEmpty || n.length > 20) throw Exception('message: POS_PRESET：名稱要 1～20 個字,');
    if (lines.isEmpty || lines.length > 20) throw Exception('message: POS_PRESET：老樣子要有 1～20 樣餐點,');
    if (list.any((x) => x.name == n && x.id != id)) throw Exception('message: POS_PRESET：已經有「$n」了，換個名字（例如加上他點的東西）,');
    final old = list.where((x) => x.id == id).firstOrNull;
    if (id != null && old == null) throw const StaleWrite('這個老樣子已經被刪掉了');
    if (old != null && expectUpdatedAt != null && old.updatedAtRaw != expectUpdatedAt) {
      throw StaleWrite('別台剛剛改過「${old.name}」，這次沒有存');
    }
    final pid = id ?? 'pp-${++_posSeq}';
    list
      ..removeWhere((x) => x.id == pid)
      ..add(PosPreset(id: pid, name: n, lines: [...lines], usedCount: old?.usedCount ?? 0, updatedAtRaw: 'v${++_posSeq}'));
    return pid;
  }

  @override
  Future<void> deletePosPreset(String id, {String? expectUpdatedAt}) async {
    _roGuard();
    for (final l in _posPresets.values) {
      final old = l.where((x) => x.id == id).firstOrNull;
      if (old != null && expectUpdatedAt != null && old.updatedAtRaw != expectUpdatedAt) {
        throw StaleWrite('別台剛剛改過「${old.name}」，這次沒有刪');
      }
      l.removeWhere((x) => x.id == id);
    }
  }

  @override
  Future<void> usePosPreset(String id) async {
    for (final l in _posPresets.values) {
      for (final (i, x) in l.indexed) {
        if (x.id == id) l[i] = PosPreset(id: x.id, name: x.name, lines: x.lines, usedCount: x.usedCount + 1, updatedAtRaw: x.updatedAtRaw);
      }
    }
  }

  @override
  Future<void> posAcceptOrder(String orderId) async {
    _roGuard();
    _posPut(orderId, (o) => o.status == 'pending' ? _posCopy(o, status: 'open') : o);
  }

  @override
  Future<void> posMakeOrder(String orderId, String make) async {
    _roGuard();
    _posPut(orderId, (o) {
      if (o.status == 'cancelled') throw Exception('message: POS_STATE：這張單已經取消了,');
      return _posCopy(o, make: make, status: o.status == 'pending' ? 'open' : (o.status == 'closed' && make != 'served' ? 'open' : null));
    });
  }

  @override
  Future<PosPayResult> posPayOrder(String orderId, String method,
      {int? received, int? expectedTotal, bool? expectUnpaid, List<PosPart> pays = const []}) async {
    _roGuard();
    final kind = pays.isEmpty ? method : 'split';
    var already = false;
    String? now;
    final (store, i) = _posFind(orderId);
    _posPut(orderId, (o) {
      if (o.status == 'cancelled') throw Exception('message: POS_STATE：這張單已經取消了,');
      if (o.payStatus == 'refunded') throw Exception('message: POS_STATE：這張單已經退款了,');
      // 同資料庫 0302：已經收好了（同一種，或從待收款按的）就什麼都不改
      if (o.payStatus == 'paid' && ((o.payMethod == kind && _samePays(o.pays, pays)) || expectUnpaid == true)) {
        already = true;
        now = o.payMethod;
        return o;
      }
      if (expectedTotal != null && expectedTotal != o.total) {
        throw Exception('message: POS_PRICE：這張單剛剛被改過，現在要收 ${o.total} 元，請重新確認,');
      }
      if (o.payStatus == 'paid' && o.refunded > 0) throw Exception('message: POS_STATE：這張單退過其中幾樣了，不能再改付款方式,');
      if (o.taken > 0 && o.due > 0) {
        throw Exception('message: POS_STATE：第 ${o.number} 號已經先收了 ${o.taken} 元，只差 ${o.due} 元。請把 App 完全關掉再打開，再收剩下的,');
      }
      if (pays.isNotEmpty) _posCheckParts(pays, o.total);
      final due = posCashDue(kind, o.total, pays), cash = kind == 'cash' || due > 0;
      if (cash && received != null && received < due) {
        throw Exception('message: POS_PAY：收到的錢比應收的 $due 元少,');
      }
      for (final m in pays.isEmpty ? [method] : [for (final p in pays) p.method]) {
        _posCheckPayment(store, m, o.paidBizDate ?? bizToday());
      }
      // 收好錢就算完成（同資料庫 0363）：預訂晚點來拿的照樣留著
      final auto = o.payStatus != 'paid' && o.pickupAt == null && (_posMenuOf(store).settings.autoDone ?? false);
      return _posCopy(o, pay: 'paid', method: kind, pays: pays, received: cash ? received : null, clearReceived: true,
          status: o.status == 'pending' ? 'open' : null, paidDay: o.paidBizDate ?? bizToday(),
          make: auto ? 'served' : null, paidBy: currentUserId, takes: o.isPaid ? const [] : null);
    });
    final o = _posOrdersBy[store]![i];
    return (
      already: already,
      method: now ?? kind,
      change: !already && received != null && posCashDue(kind, o.total, pays) > 0 ? received - posCashDue(kind, o.total, pays) : null,
    );
  }

  // ---- 同一桌一起收、分開付一個一個收、清桌（同資料庫 0375）----
  void _posTakesGuard(PosOrder o) {
    if (o.taken > 0) {
      throw Exception('message: POS_STATE：第 ${o.number} 號已經先收了 ${o.taken} 元，現在不能改、不能取消。請先到「分開付」把收過的退回去,');
    }
  }

  @override
  Future<PosCollected> posCollect(String key, String method, List<PosShare> shares, {int? received}) async {
    _roGuard();
    if (shares.isEmpty) throw Exception('message: POS_PAY：一次最多收 20 張單,');
    final now = [for (final x in shares) _posOrdersBy[_posFind(x.order.id).$1]![_posFind(x.order.id).$2]];
    PosCollected result({bool again = false, bool already = false}) {
      final mine = [for (final x in shares) for (final t in _posOrdersBy[_posFind(x.order.id).$1]![_posFind(x.order.id).$2].takes) if (t.key == key) t];
      return (
        total: mine.fold(0, (s, t) => s + t.amount),
        change: mine.fold(0, (s, t) => s + (t.received ?? t.amount) - t.amount),
        again: again,
        already: already,
      );
    }

    if (now.every((o) => o.takes.any((t) => t.key == key))) return result(again: true);
    if (now.every((o) => o.isPaid)) return result(already: true);
    final sum = posSharesSum(shares);
    for (final (i, o) in now.indexed) {
      final x = shares[i];
      if (!o.isUnpaid) {
        throw Exception('message: POS_STATE：第 ${o.number} 號剛剛${o.status == 'cancelled' ? '取消了' : '已經收好了'}，這次沒有收，請重新看一次,');
      }
      if (o.due != x.order.due) throw Exception('message: POS_PRICE：第 ${o.number} 號剛剛改過或收過了，現在還差 ${o.due} 元，請重新確認,');
      if (x.amount > o.due || (x.amount <= 0 && o.due > 0)) {
        throw Exception('message: POS_PAY：第 ${o.number} 號還差 ${o.due} 元，這次要收 1～${o.due} 元,');
      }
      for (final e in x.items.entries) {
        final l = o.lines.where((l) => l.id == e.key).firstOrNull;
        if (l == null || e.value < 1 || posTakenQty(o, l.id) + e.value > l.qty) {
          throw Exception('message: POS_PRICE：第 ${o.number} 號有一樣剛剛改過或收過了，請重新看一次,');
        }
      }
    }
    if (method == 'cash' && received != null && received < sum) throw Exception('message: POS_PAY：收到的錢比應收的 $sum 元少,');
    _posCheckPayment(_posFind(now.first.id).$1, method, bizToday());
    final last = shares.lastWhere((x) => x.amount > 0, orElse: () => shares.last).order.id;
    for (final x in shares) {
      final take = PosTake(
          key: key,
          method: method,
          amount: x.amount,
          received: method == 'cash' && received != null ? x.amount + (x.order.id == last ? received - sum : 0) : null,
          items: x.items,
          at: DateTime.now());
      _posPut(x.order.id, (o) => _posCopy(o, takes: [...o.takes, take], status: o.status == 'pending' ? 'open' : null));
      final (store, i) = _posFind(x.order.id);
      final o = _posOrdersBy[store]![i];
      if (o.due > 0) continue;
      // 收滿了：照原本的收款走
      final parts = posPartsByMethod([for (final t in o.takes) if (t.amount > 0) (method: t.method, amount: t.amount)]);
      final cash = o.takes.where((t) => t.method == 'cash');
      await posPayOrder(o.id, parts.length > 1 ? 'split' : parts.firstOrNull?.method ?? method,
          pays: parts.length > 1 ? parts : const [],
          received: cash.any((t) => t.received != null) ? cash.fold<int>(0, (s, t) => s + (t.received ?? t.amount)) : null);
    }
    return result();
  }

  @override
  Future<void> posCollectUndo(String key, List<String> orderIds) async {
    _roGuard();
    if (orderIds.isEmpty) throw Exception('message: POS_PAY：資料格式不對，請重新整理,');
    // 同一份錢付了好幾張的一起退、有一張退不了就都不退；退過款的跳過（同資料庫）
    final mine = [
      for (final o in _posOrdersBy[_posFind(orderIds.first).$1]!)
        if ((o.isUnpaid || o.isPaid) && o.takes.any((t) => t.key == key)) o
    ];
    final late = mine.where((o) => o.isPaid && DateTime.now().difference(o.paidAt ?? DateTime.now()) > const Duration(minutes: 2)).firstOrNull;
    if (late != null) throw Exception('message: POS_STATE：第 ${late.number} 號收好超過 2 分鐘，不能直接復原。收錯了請找老闆或店長退款,');
    for (final o in mine) {
      final rest = [for (final t in o.takes) if (t.key != key) t];
      if (o.isPaid) await posUndoPay(o.id);
      _posPut(o.id, (o) => _posCopy(o, takes: rest));
    }
  }

  @override
  Future<void> posTableClear(String tableId) async {
    _roGuard();
    for (final e in _posOrdersBy.entries) {
      final now = DateTime.now(), here = [for (final o in e.value) if (o.tableId == tableId && !posIsOld(o, now) && !posNotHere(o, now)) o];
      final busy = here.where((o) => o.isOpen).firstOrNull;
      if (busy != null) throw Exception('message: POS_STATE：「${busy.tableName}」的第 ${busy.number} 號還沒做好或還沒收錢，先處理完再清桌,');
      for (final o in here) {
        if (o.status == 'closed' && o.leftAt == null) _posPut(o.id, (o) => _posCopy(o, leftAt: DateTime.now()));
      }
    }
  }

  /// 示範版不真的讀照片：回一份範例，看得到對菜單的樣子（分大小、看不清楚、已經有的都有）
  @override
  Future<PosMenuReading> readMenuPhoto(String storeId, String image) async {
    _roGuard();
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    PosMenuDraft d(String cat, String name, int? price, {List<(String, int?)> sizes = const [], String? note, bool unsure = false}) =>
        PosMenuDraft(category: cat, name: name, price: price, sizes: sizes, note: note, unsure: unsure);
    return PosMenuReading([
      d('蛋餅', '原味蛋餅', 30), d('蛋餅', '起司蛋餅', 40), d('蛋餅', '鮪魚蛋餅', 45, unsure: true), d('蛋餅', '蔬菜蛋餅', 40),
      d('漢堡吐司', '香雞堡', 65), d('漢堡吐司', '總匯三明治', 60, note: '火腿、蛋、生菜'), d('漢堡吐司', '花生厚片', 30),
      d('鐵板麵', '番茄鐵板麵', 55, note: '附蛋'), d('鐵板麵', '黑胡椒鐵板麵', 55, note: '附蛋'),
      d('飲料', '古早味紅茶', 20, sizes: const [('中杯', 20), ('大杯', 25)]), d('飲料', '鮮奶茶', 35, sizes: const [('中杯', 35), ('大杯', 45)]),
      d('飲料', '柳橙汁', null, unsure: true),
    ], notes: '有加料（加蛋、加起司 +10），到「選項」設定');
  }

  @override
  Future<({int added, List<String> skipped})> importPosMenu(String storeId, List<PosMenuDraft> items) async {
    _roGuard();
    if (items.isEmpty || items.length > 200) throw Exception('message: POS_MENU：一次最多加 200 樣,');
    for (final d in items) {
      if (d.category.trim().isEmpty || d.category.trim().runes.length > 20) throw Exception('message: POS_MENU：「${d.name}」的分類要 1～20 個字,');
      if (d.problem case final x?) throw Exception('message: POS_MENU：「${d.name}」$x,');
    }
    final first = _posMenuOf(storeId).items.isEmpty;
    final skipped = <String>[];
    var added = 0;
    for (final d in items) {
      var m = _posMenuOf(storeId);
      var cat = m.categories.where((c) => c.name == d.category.trim()).firstOrNull;
      if (cat == null) {
        final id = await savePosCategory(storeId, name: d.category.trim(), sortOrder: m.categories.fold<int>(-1, (a, c) => math.max(a, c.sortOrder)) + 1);
        m = _posMenuOf(storeId);
        cat = m.categories.firstWhere((c) => c.id == id);
      }
      if (menuItemLike(m, d) != null) {
        skipped.add(d.name.trim());
        continue;
      }
      await savePosItem(storeId,
          name: d.name.trim(),
          price: d.sizes.isEmpty ? d.price! : d.sizes.first.$2!,
          categoryId: cat.id,
          description: d.note,
          sortOrder: m.items.where((i) => i.categoryId == cat!.id).fold<int>(-1, (a, i) => math.max(a, i.sortOrder)) + 1,
          sizes: d.sizes.isEmpty ? null : [for (final (n, p) in d.sizes) (n, p!)]);
      added++;
    }
    if (first && added > 0) {
      final m = _posMenuOf(storeId);
      _setMenu(storeId, m.copyWith(settings: m.settings.copyWith(setupStep: 2)));
    }
    return (added: added, skipped: skipped);
  }

  /// 預覽、截圖用：8 張桌子，每一種樣子都有（網址帶 tables=1）
  void demoSeedTables(String storeId) {
    final list = _posOrdersOf(storeId)..clear();
    _posTables[storeId] = [
      for (final (i, n) in const ['A1', 'A2', 'A3', 'A4', 'B1', 'B2', 'B3', 'B4'].indexed)
        PosTable(id: 'pt-$n', name: n, tableKey: 'demotable${'$i'.padLeft(23, '0')}', sortOrder: i)
    ];
    final now = DateTime.now(), day = bizToday(), m = _posMenuOf(storeId);
    PosDraftLine it(String name, [int qty = 1, List<String> picks = const []]) {
      final x = m.items.firstWhere((i) => i.name == name);
      return PosDraftLine(itemId: x.id, name: name, unitPrice: 0, qty: qty, optionIds: [
        for (final g in m.groupsOf(x)) for (final o in g.options) if (picks.contains(o.name)) o.id
      ]);
    }

    void order(int no, String table, int mins, List<PosDraftLine> drafts,
        {String status = 'open', String make = 'doing', String? method, String source = 'counter', int? closed, List<PosTake> Function(List<PosOrderLine>)? takes, int done = 0}) {
      final lines = [for (final (i, l) in _posPrice(storeId, drafts).indexed) i < done ? l.withDone(true) : l];
      list.add(PosOrder(
          id: 'po-t$no', bizDate: day, paidBizDate: method == null ? null : day, number: no, source: source, dine: 'in', tableId: 'pt-$table', tableName: table,
          status: closed != null ? 'closed' : status, makeStatus: make, payStatus: method == null ? 'unpaid' : 'paid', payMethod: method,
          total: lines.fold(0, (s, l) => s + l.lineTotal), itemCount: lines.fold(0, (s, l) => s + l.qty),
          createdAt: now.subtract(Duration(minutes: mins)), paidAt: method == null ? null : now.subtract(Duration(minutes: mins)),
          closedAt: closed == null ? null : now.subtract(Duration(minutes: closed)), lines: lines, takes: takes?.call(lines) ?? const [], canCollect: true));
    }

    order(1, 'B1', 41, [it('原味蛋餅', 2), it('豆漿', 2, ['中杯', '正常冰'])], make: 'served', method: 'cash', closed: 18);
    order(2, 'A3', 32, [it('火腿蛋餅', 1, ['加蛋']), it('奶茶', 1, ['大杯', '少冰'])], make: 'served');
    order(3, 'B2', 26, [it('豬肉堡', 2), it('紅茶', 2, ['去冰']), it('奶茶', 1, ['中杯', '正常冰'])], make: 'served', takes: (l) => [
          PosTake(key: 'demo-take-1', method: 'cash', amount: l[0].unitPrice, received: 100, items: {l[0].id: 1}, at: now.subtract(const Duration(minutes: 2)))
        ]);
    order(4, 'A3', 14, [it('紅茶', 1, ['少冰'])], source: 'qr', make: 'served');
    order(5, 'A1', 8, [it('玉米蛋餅'), it('火腿蛋吐司'), it('豆漿', 1, ['大杯', '熱的'])], done: 1);
    order(6, 'A2', 1, [it('豬肉堡', 1, ['加起司']), it('奶茶', 1, ['大杯', '去冰'])], source: 'qr', status: 'pending', make: 'todo');
    _posNumbers['$storeId|${_day(day)}'] = 6;
    _posSyncRevenue(storeId, day);
  }

  static bool _samePays(List<PosPart> a, List<PosPart> b) =>
      a.length == b.length && [for (final (i, p) in a.indexed) p == b[i]].every((x) => x);

  /// 分開付的每一筆（同資料庫 app.pos_pays_clean）
  void _posCheckParts(List<PosPart> pays, int total) {
    if (pays.length < 2 || pays.length > posPartsMax) throw Exception('message: POS_PAY：分開付款要分成 2～6 筆,');
    if (pays.any((p) => p.amount < 1 || !posPayMethods.contains(p.method))) throw Exception('message: POS_PAY：分開付的每一筆至少 1 元,');
    if (posPartsSum(pays) != total) {
      throw Exception('message: POS_PAY：分開付的加起來是 ${posPartsSum(pays)} 元，應收 $total 元，對不起來,');
    }
  }

  @override
  Future<void> posChangePay(String orderId, String method,
      {required String? expect, List<PosPart> pays = const [], List<PosPart> expectPays = const []}) async {
    _roGuard();
    final (store, i) = _posFind(orderId);
    final o = _posOrdersBy[store]![i];
    if (!o.isPaid) throw Exception('message: POS_STATE：這張單${o.payStatus == 'refunded' ? '已經退款了' : '還沒收款'}，沒有付款方式可以改,');
    if (o.payMethod == (pays.isEmpty ? method : 'split') && _samePays(o.pays, pays)) return;
    if (o.payMethod != expect || !_samePays(o.pays, expectPays)) throw Exception('message: POS_STATE：這張單的付款方式剛剛被別人改過了，請重新確認,');
    await posPayOrder(orderId, method, pays: pays);
  }

  @override
  Future<void> posUndoPay(String orderId) async {
    _roGuard();
    final (store, i) = _posFind(orderId);
    final o = _posOrdersBy[store]![i];
    if (o.payStatus == 'unpaid') return;
    if (!o.isPaid) throw Exception('message: POS_STATE：這張單已經退款了，不能復原,');
    if (o.refunded > 0) throw Exception('message: POS_STATE：這張單退過其中幾樣了，不能復原,');
    if (DateTime.now().difference(o.paidAt ?? DateTime.now()) > const Duration(minutes: 2)) {
      throw Exception('message: POS_STATE：收款超過 2 分鐘，不能直接復原。收錯了請找老闆或店長退款,');
    }
    // 收好錢就算完成的店：收款時順便標成完成的，一起退回去
    final auto = o.pickupAt == null && (_posMenuOf(store).settings.autoDone ?? false);
    _posPut(orderId, (o) => o.asUnpaid(make: auto ? 'todo' : o.makeStatus));
    _posSyncRevenue(store, o.paidBizDate ?? o.bizDate);
  }

  @override
  Future<List<PosMade>> posMakeMany(String storeId, List<PosMakeItem> items) async {
    _roGuard();
    final done = <PosMade>[];
    for (final x in items) {
      final o = (_posOrdersBy[storeId] ?? const <PosOrder>[]).where((o) => o.id == x.id).firstOrNull;
      if (o == null || o.status == 'pending' || o.status == 'cancelled' || o.makeStatus != x.from) continue;
      await posMakeOrder(x.id, x.make);
      done.add((id: x.id, at: null)); // 示範版只有一台，不用比版本
    }
    return done;
  }

  @override
  Future<bool> posCancelOrder(String orderId, String reason, {bool? expectPaid}) async {
    _roGuard();
    if (reason.trim().isEmpty) throw Exception('message: POS_STATE：請寫取消原因（60 字內）,');
    var already = false;
    _posPut(orderId, (o) {
      if (o.status == 'cancelled') {
        already = true;
        return o;
      }
      if (expectPaid != null && o.isPaid != expectPaid) {
        throw Exception(o.isPaid
            ? 'message: POS_STATE：這張單剛剛有人收款了，現在取消會變成退款 ${o.total - o.refunded} 元，請重新確認,'
            : 'message: POS_STATE：這張單的付款狀態剛剛變了，請重新確認,');
      }
      if (o.isPaid) return _posRefunded(o, null, reason.trim(), null).order;
      _posTakesGuard(o);
      return _posCopy(o, status: 'cancelled', pay: o.payStatus == 'paid' ? 'refunded' : null, cancelReason: reason.trim(),
          cancelledAt: DateTime.now());
    });
    return already;
  }

  @override
  Future<List<String>> posRejectOrders(String storeId, List<PosOrder> seen, String reason) async {
    _roGuard();
    if (reason.trim().isEmpty) throw Exception('message: POS_STATE：請寫不接的原因（60 字內）,');
    final out = <String>[];
    // 示範版沒有 updated_at：看得到的內容有變就算改過
    String version(PosOrder o) => [o.editedAt, o.total, o.dine, o.tableId, o.guestName, o.phoneTail, o.pickupAt, o.note].join('|');
    for (final o in [...?_posOrdersBy[storeId]]) {
      final was = seen.where((x) => x.id == o.id).firstOrNull;
      if (was == null || o.status != 'pending' || o.payStatus != 'unpaid' || version(was) != version(o)) continue;
      _posPut(o.id, (x) => _posCopy(x, status: 'cancelled', cancelReason: reason.trim(), cancelledAt: DateTime.now()));
      out.add(o.id);
    }
    return out;
  }

  // ---- 只退幾樣、改單資訊、交班點錢、誰按的、照另一家店的菜單（同資料庫 0368）----
  /// 每退一次一筆：哪一張、哪天、從哪裡退出去、退了哪幾行多少、是不是退回原本的方式
  final _posRefunds = <({String store, String order, DateTime day, DateTime at, int amount, List<PosPart> pays, bool sameWay, bool whole, String reason, String who, Map<String, ({int qty, int amount})> lines})>[];
  final _posRefundRequests = <String, PosRefundResult>{};

  /// 每種付款方式還有多少可以退（同 app.pos_pays_left）
  List<PosPart> _posLeft(PosOrder o) {
    final back = [for (final r in _posRefunds) if (r.order == o.id && r.sameWay) ...r.pays];
    return [
      for (final p in posPartsByMethod(o.pays.isEmpty ? [(method: o.payMethod ?? 'other', amount: o.total)] : o.pays))
        (method: p.method, amount: p.amount - posPartsSum(back.where((x) => x.method == p.method)))
    ]..sort((a, b) => (a.method == 'cash' ? 0 : 1).compareTo(b.method == 'cash' ? 0 : 1));
  }

  /// 退 [items]（null＝剩下的全部）：回改好的單，順便記一筆退款
  ({PosOrder order, int amount, List<PosPart> pays}) _posRefunded(PosOrder o, List<PosRefundItem>? items, String reason, String? from) {
    final day = bizToday(), lines = <String, ({int qty, int amount})>{};
    for (final x in items ?? const <PosRefundItem>[]) {
      final l = o.lines.where((l) => l.id == x.id).firstOrNull;
      if (l == null || x.qty < 1 || x.qty > l.leftQty) throw Exception('message: POS_STATE：有一樣剛剛退過了，請重新打開這張單,');
    }
    if (items != null && items.isEmpty) throw Exception('message: POS_ITEMS：請選要退哪幾樣,');
    final next = [
      for (final l in o.lines)
        () {
          final n = items == null ? l.leftQty : items.where((x) => x.id == l.id).firstOrNull?.qty ?? 0;
          if (n == 0) return l;
          final back = posRefundOf(l, n);
          lines[l.id] = (qty: n, amount: back);
          return l.withRefund(n, back);
        }()
    ];
    final whole = next.every((l) => l.leftQty <= 0);
    // 範例單沒有明細金額對不起來的時候（舊資料）：整張退照總額
    final amount = whole ? o.total - o.refunded : lines.values.fold<int>(0, (s, x) => s + x.amount);
    final left = _posLeft(o);
    var pays = <PosPart>[], same = true;
    final one = left.where((p) => p.amount >= amount && (from == null || p.method == from)).firstOrNull;
    if (amount > 0) {
      if (one != null) {
        pays = [(method: one.method, amount: amount)];
      } else if (from == 'cash') {
        pays = [(method: 'cash', amount: amount)];
        same = false;
      } else if (from != null) {
        throw Exception('message: POS_PAY：那一種付款方式只剩 ${left.where((p) => p.method == from).firstOrNull?.amount ?? 0} 元可以退，請換一種,');
      } else {
        var rest = amount;
        for (final p in left) {
          final a = math.min(p.amount, rest);
          if (a > 0) pays.add((method: p.method, amount: a));
          rest -= a;
        }
      }
    }
    final (store, _) = _posFind(o.id);
    _posRefunds.add((store: store, order: o.id, day: day, at: DateTime.now(), amount: amount, pays: pays, sameWay: same, whole: whole, reason: reason, who: booksMe(store), lines: lines));
    return (
      order: _posCopy(o, lines: next, keepTotal: true, refund: amount, refundDay: day,
          status: whole ? 'cancelled' : null, pay: whole ? 'refunded' : null, cancelReason: whole ? reason : null, cancelledAt: whole ? DateTime.now() : null),
      amount: amount,
      pays: pays,
    );
  }


  @override
  Future<PosRefundResult> posRefundOrder(String orderId,
      {List<PosRefundItem>? items, required String reason, String? from, required int seenRefunded, required String requestId}) async {
    _roGuard();
    if (reason.trim().isEmpty) throw Exception('message: POS_STATE：請寫退款原因（60 字內）,');
    if (_posRefundRequests[requestId] case final r?) return r;
    final (store, i) = _posFind(orderId);
    final o = _posOrdersBy[store]![i];
    if (!booksManager(store)) throw Exception('message: 退款請找老闆或店長,');
    if (o.payStatus == 'refunded') return (amount: 0, pays: const <PosPart>[], already: true);
    if (!o.isPaid) throw Exception('message: POS_STATE：這張單還沒收錢，直接取消就好,');
    if (o.refunded != seenRefunded) throw Exception('message: POS_STATE：這張單剛剛有人退過了，請重新打開這張單,');
    late ({PosOrder order, int amount, List<PosPart> pays}) r;
    _posPut(orderId, (o) => (r = _posRefunded(o, items, reason.trim(), from)).order);
    return _posRefundRequests[requestId] = (amount: r.amount, pays: r.pays, already: false);
  }

  PosOrder _posInfoOf(PosOrder o, {DateTime? pickupAt, String? guestName, String? phoneTail, required String dine, String? tableId, String? tableName}) => PosOrder(
      id: o.id, bizDate: o.bizDate, paidBizDate: o.paidBizDate, refundBizDate: o.refundBizDate, paidAt: o.paidAt, number: o.number, source: o.source, dine: dine, tableName: tableName,
      tableId: tableId, status: o.status, makeStatus: o.makeStatus, payStatus: o.payStatus, payMethod: o.payMethod, total: o.total, itemCount: o.itemCount, note: o.note,
      guestName: guestName, phoneTail: phoneTail, cashReceived: o.cashReceived, parentId: o.parentId, createdAt: o.createdAt, editedAt: o.editedAt, cancelReason: o.cancelReason,
      lines: o.lines, clientKey: o.clientKey, pickupAt: pickupAt, discount: o.discount, discountRule: o.discountRule, paidBy: o.paidBy, pays: o.pays, refunded: o.refunded, refundedDay: o.refundedDay,
      takes: o.takes, canCollect: true, closedAt: o.closedAt, leftAt: o.leftAt);

  @override
  Future<void> posOrderInfo(PosOrder seen, {DateTime? pickupAt, String? guestName, String? phoneTail, required String dine, String? tableId}) async {
    _roGuard();
    String? text(String? v) => (v ?? '').trim().isEmpty ? null : v!.trim();
    final (store, i) = _posFind(seen.id);
    final o = _posOrdersBy[store]![i];
    if (!o.isOpen || o.makeStatus == 'served') throw Exception('message: POS_STATE：這張單已經${o.status == 'cancelled' ? '取消' : '完成'}，不能改了,');
    if ((o.pickupAt, o.guestName, o.phoneTail, o.dine, o.tableName) != (seen.pickupAt, seen.guestName, seen.phoneTail, seen.dine, seen.tableName)) {
      throw const StaleWrite('別台剛剛改過這張單，為了不蓋掉，這次沒有存。請重新打開這張單');
    }
    if (text(phoneTail) case final t? when !RegExp(r'^\d{4}$').hasMatch(t)) throw Exception('message: POS_ITEMS：電話末碼請填 4 個數字,');
    final table = (_posTables[store] ?? const <PosTable>[]).where((t) => t.id == tableId).firstOrNull;
    if (table != null && dine != 'in') throw Exception('message: POS_ITEMS：外帶不用選桌子,');
    _posOrdersBy[store]![i] = _posInfoOf(o, pickupAt: pickupAt, guestName: text(guestName), phoneTail: text(phoneTail), dine: dine, tableId: table?.id, tableName: table?.name);
  }

  final _posCounts = <String, List<PosCashCount>>{};
  final _posCountRequests = <String, PosCashCounted>{};

  @override
  Future<PosCashCounted> posCashCountAdd(String storeId, {required String requestId, required double counted, bool take = false, String? note}) async {
    _roGuard();
    if (_posCountRequests[requestId] case final r?) return r;
    if (counted < 0 || counted > 1000000) throw Exception('message: POS_CASH：請填抽屜裡點到多少（0～1000000）,');
    final day = bizToday(), before = await posCashCounts(storeId, day);
    final fl = (_posMenuOf(storeId).settings.cashFloat ?? 0).toDouble();
    final rev = _revList(storeId).where((e) => _sameDay(e.bizDate, day)).firstOrNull;
    // 打烊點過的那天，cashExpected 是點的那時候的，要把之後進出的加回來（ops 0387）
    final expected = (rev?.cashExpected ?? 0) + (rev?.cashSince ?? 0) - (_drawerOn(storeId, day)?.amount ?? 0);
    final diff = counted - fl - expected + posTakenSum(before), taken = take ? math.max(counted - fl, 0.0) : 0.0;
    final c = PosCashCount(
        id: 'pc-${++_posSeq}', at: DateTime.now(), who: booksMe(storeId), counted: counted, cashFloat: fl, taken: taken, expected: expected,
        diff: diff, shiftDiff: diff - (before.lastOrNull?.diff ?? 0), note: (note ?? '').trim().isEmpty ? null : note!.trim(), canVoid: true);
    (_posCounts['$storeId|${_day(day)}'] ??= []).add(c);
    return _posCountRequests[requestId] = (counted: counted, taken: taken, shiftDiff: c.shiftDiff, expected: expected);
  }

  @override
  Future<List<PosCashCount>> posCashCounts(String storeId, DateTime day) async {
    final list = _posCounts['$storeId|${_day(day)}'] ?? const <PosCashCount>[];
    return [
      for (final (i, c) in list.indexed)
        i == list.length - 1
            ? c
            : PosCashCount(id: c.id, at: c.at, who: c.who, counted: c.counted, cashFloat: c.cashFloat, taken: c.taken, expected: c.expected, diff: c.diff, shiftDiff: c.shiftDiff, note: c.note)
    ];
  }

  @override
  Future<PosDrawerSetup?> posDrawerSetup(String storeId, DateTime day) async {
    final fl = _posMenuOf(storeId).settings.cashFloat;
    if (fl == null || await storeOrderMode(storeId) != 'pos') return null;
    return (cashFloat: _posFloatUsed['$storeId|${_day(day)}'] ?? fl.toDouble(), taken: posTakenSum(await posCashCounts(storeId, day)));
  }

  /// 那天點現金時用的找零金（同 daily_revenue.cash_float）
  final _posFloatUsed = <String, double>{};

  @override
  Future<void> posCashCountVoid(String id) async {
    _roGuard();
    for (final l in _posCounts.values) {
      if (l.isNotEmpty && l.last.id == id) {
        l.removeLast();
        return;
      }
      if (l.any((c) => c.id == id)) throw Exception('message: POS_STATE：後面又點過了，只能改最後一次,');
    }
  }

  @override
  Future<PosDayEvents> posDayEvents(String storeId, DateTime day) async {
    if (!booksManager(storeId)) throw Exception('message: 只有老闆、店長看得到是誰按的,');
    final all = _posOrdersBy[storeId] ?? const <PosOrder>[];
    PosOrder? of(String id) => all.where((o) => o.id == id).firstOrNull;
    return PosDayEvents(
      discounts: [
        for (final o in all)
          if (o.isPaid && o.discount > 0 && _day(o.paidBizDate ?? o.bizDate) == _day(day))
            PosDayEvent(orderId: o.id, number: o.number, at: o.createdAt, who: booksMe(storeId), amount: o.discount, total: o.total, rule: o.discountRule)
      ],
      refunds: [
        for (final r in _posRefunds)
          if (r.store == storeId && _day(r.day) == _day(day))
            if (of(r.order) case final o?)
              PosDayEvent(orderId: o.id, number: o.number, at: r.at, who: r.who, amount: r.amount, reason: r.reason, whole: r.whole, pays: r.pays, sameWay: r.sameWay, bizDate: o.bizDate,
                  items: [for (final l in o.lines) if (r.lines[l.id] case final x?) (name: l.name, qty: x.qty)])
      ],
      cancels: [
        for (final o in all)
          if (o.status == 'cancelled' && o.payStatus == 'unpaid' && _day(_posCancelledAt[o.id] ?? o.bizDate) == _day(day))
            PosDayEvent(orderId: o.id, number: o.number, at: _posCancelledAt[o.id] ?? o.createdAt, who: booksMe(storeId), amount: o.total, reason: o.cancelReason)
      ],
    );
  }

  /// 示範版只照名稱對：沒有的加進來、同名的換價錢（選項沿用那家的那幾組）
  @override
  Future<PosMenuCopy> posMenuCopy(String fromStoreId, String toStoreId, {bool apply = false, String? expect}) async {
    _roGuard();
    if (!booksManager(fromStoreId) || !booksManager(toStoreId)) throw Exception('message: 只能照自己另一家店的菜單，而且兩家店都要是老闆或店長,');
    final a = _posMenuOf(fromStoreId), b = _posMenuOf(toStoreId);
    final src = [for (final i in a.items) if (i.active) i];
    if (src.isEmpty) throw Exception('message: POS_MENU：那家店的菜單是空的,');
    PosItem? same(PosItem i) => b.items.where((x) => x.name == i.name).firstOrNull;
    final adds = [for (final i in src) if (same(i) == null) i];
    final changes = [for (final i in src) if (same(i) case final x? when x.price != i.price || !x.active) (from: x, to: i)];
    final sig = [for (final i in src) '${i.id}|${i.name}|${i.price}|${same(i)?.id}|${same(i)?.price}|${same(i)?.active}'].join(';');
    if (apply && expect != sig && (adds.isNotEmpty || changes.isNotEmpty)) {
      throw Exception('message: POS_STALE：剛剛有人改過其中一家的菜單，這次沒有改。請再按一次「照另一家店的菜單」，重新看會改什麼,');
    }
    if (apply) {
      final cats = [...b.categories];
      String? catOf(PosItem i) {
        final c = a.categories.where((c) => c.id == i.categoryId).firstOrNull;
        if (c == null) return null;
        var mine = cats.where((x) => x.name == c.name).firstOrNull;
        if (mine == null) cats.add(mine = PosCategory(id: 'pc-${++_posSeq}', name: c.name, sortOrder: cats.length));
        return mine.id;
      }

      final groups = [...b.groups, for (final g in a.groups) if (!b.groups.any((x) => x.id == g.id)) g];
      final added = [
        for (final i in adds)
          PosItem(id: 'pi-${++_posSeq}', categoryId: catOf(i), name: i.name, price: i.price, sortOrder: i.sortOrder, groupIds: i.groupIds, featured: i.featured, description: i.description)
      ];
      _setMenu(toStoreId, b.copyWith(categories: cats, groups: groups, items: [
        for (final x in b.items) changes.where((c) => c.from.id == x.id).firstOrNull == null ? x : x.copyWith(price: changes.firstWhere((c) => c.from.id == x.id).to.price, active: true),
        ...added,
      ]));
    }
    return PosMenuCopy(
      sig: sig,
      applied: apply,
      same: src.length - adds.length - changes.length,
      extra: b.items.where((x) => !src.any((i) => i.name == x.name)).length,
      adds: [for (final i in adds) (name: i.name, price: i.price)],
      changes: [for (final c in changes) (name: c.to.name, from: c.from.price, to: c.to.price)],
    );
  }

  @override
  Future<List<PosOrder>> posOrdersBetween(String storeId, DateTime from, DateTime to) async {
    DateTime d0(DateTime d) => DateTime(d.year, d.month, d.day);
    bool within(DateTime? d) => d != null && !d0(d).isBefore(d0(from)) && !d0(d).isAfter(d0(to));
    return [for (final o in _posOrdersOf(storeId)) if (_posSeen(storeId, o) && (within(o.bizDate) || within(o.paidBizDate))) o];
  }

  @override
  Future<PosDaySummary> posDaySummary(String storeId, DateTime date) async {
    _deny('revenue', storeId); // 正職沒打開營收：昨天和今天照舊（ops 0382）
    if (!_whole && !_can('revenue', storeId) && date.isBefore(_recentDay)) {
      throw Exception('message: 你看得到昨天和今天的收款，更早的請老闆看, code: 42501,');
    }
    return _posDaySummaryOf(storeId, date);
  }

  @override
  Future<PosSalesReport> posSalesReport(String storeId, DateTime from, DateTime to) async {
    if (to.isBefore(from) || to.difference(from).inDays > 92) throw Exception('message: 日期範圍不對（最多 93 天）,');
    final m = _posMenuOf(storeId);
    final r = posSalesReportFrom(_posOrdersBy[storeId] ?? const <PosOrder>[], from, to);
    // 名字照菜單現在的（跟資料庫一樣）
    return PosSalesReport(from: r.from, to: r.to, orders: r.orders, amount: r.amount, qty: r.qty, options: r.options, hours: r.hours,
        discount: r.discount, discountOrders: r.discountOrders, items: [
      for (final i in r.items)
        PosSalesItem(
            itemId: i.itemId,
            name: m.items.where((x) => x.id == i.itemId).firstOrNull?.name ?? i.name,
            qty: i.qty,
            amount: i.amount,
            comboQty: i.comboQty)
    ]);
  }

  @override
  Future<String?> setPosItemImage(String storeId, String itemId, {Uint8List? bytes, String? contentType, String? oldPath}) async {
    _roGuard();
    final m = _posMenuOf(storeId);
    // 示範版不上傳：照片放在記憶體（data URL），重新整理就沒了
    final path = bytes == null ? null : 'data:${contentType ?? 'image/jpeg'};base64,${base64Encode(bytes)}';
    _setMenu(storeId, PosMenu(categories: m.categories, groups: m.groups, settings: m.settings, items: [
      for (final i in m.items)
        i.id == itemId ? i.copyWith(imagePath: () => path) : i
    ]));
    return path;
  }

  /// 那天的錢（同資料庫 app.pos_pay_moves、pos_item_moves）：收進來正的、退出去負的。
  /// netted＝從那天收款的格子直接扣（同一天收、退回原本的付款方式）；其他的記在「點單退款」那一格
  List<({PosOrder order, bool paid, bool netted, List<PosPart> pays, Map<String, int> lines})> _posMoves(String storeId, DateTime date) {
    final orders = _posOrdersBy[storeId] ?? const <PosOrder>[], d = _day(date);
    String paidOn(PosOrder o) => _day(o.paidBizDate ?? o.bizDate);
    return [
      for (final o in orders)
        if ((o.isPaid || (o.payStatus == 'refunded' && _posRefunds.any((r) => r.order == o.id))) && paidOn(o) == d)
          (order: o, paid: true, netted: true, pays: o.pays.isEmpty ? [(method: o.payMethod ?? 'other', amount: o.total)] : o.pays, lines: {for (final l in o.lines) l.id: l.net}),
      for (final r in _posRefunds)
        if (r.store == storeId && _day(r.day) == d)
          if (orders.where((o) => o.id == r.order).firstOrNull case final o?)
            (order: o, paid: false, netted: r.sameWay && paidOn(o) == d, pays: [for (final p in r.pays) (method: p.method, amount: -p.amount)],
                lines: {for (final e in r.lines.entries) e.key: -e.value.amount}),
    ];
  }

  /// [netted]＝只算直接記進那天收款格子的（寫每日營收用）
  PosDaySummary _posDaySummaryOf(String storeId, DateTime date, {bool netted = false}) {
    final m = _posMenuOf(storeId);
    final orders = _posOrdersBy[storeId] ?? const <PosOrder>[];
    final list = [for (final o in orders) if (_day(o.bizDate) == _day(date)) o];
    final moves = [for (final x in _posMoves(storeId, date)) if (!netted || x.netted) x];
    final paid = [for (final x in moves) if (x.paid) x.order];
    final byMethod = <String, int>{}, byCat = <String?, int>{};
    for (final x in moves) {
      for (final p in x.pays) {
        byMethod[p.method] = (byMethod[p.method] ?? 0) + p.amount;
      }
      for (final l in x.order.lines) {
        if (x.lines[l.id] case final a?) {
          final cat = m.items.where((i) => i.id == l.itemId).firstOrNull?.categoryId;
          byCat[cat] = (byCat[cat] ?? 0) + a;
        }
      }
    }
    byMethod.removeWhere((_, v) => v == 0);
    byCat.removeWhere((_, v) => v == 0);
    // 範例裡本來就退款的單沒有退款紀錄：照舊寫在那天的退款
    final legacy = [for (final o in list) if (o.payStatus == 'refunded' && !_posRefunds.any((r) => r.order == o.id)) o];
    final backs = [for (final r in _posRefunds) if (r.store == storeId && _day(r.day) == _day(date)) r];
    final cash = [for (final o in paid) if (posCashDue(o.payMethod ?? 'other', o.total, o.pays) case final due when due > 0) (due: due, got: o.cashReceived ?? due)];
    final received = [for (final o in paid) if (o.isPaid) o];
    final unpaid = [for (final o in list) if (o.isUnpaid) o];
    return PosDaySummary(
      date: date,
      orders: list.where((o) => o.status != 'cancelled').length,
      cancelled: list.where((o) => o.status == 'cancelled').length,
      paid: byMethod.values.fold(0, (s, v) => s + v),
      paidCount: paid.length,
      receivedCount: received.length,
      byMethod: byMethod,
      refunded: legacy.fold<int>(0, (s, o) => s + o.total) + backs.fold<int>(0, (s, r) => s + r.amount),
      refundCount: legacy.length + backs.length,
      unpaid: unpaid.fold(0, (s, o) => s + o.due), // 分開付先收過的扣掉（同資料庫 0375；實測 2026-12-30：示範版算整張）
      unpaidCount: unpaid.length,
      partPaid: () {
        final m = <String, int>{};
        for (final o in orders) {
          if (!o.isUnpaid) continue;
          for (final t in o.takes) {
            if (_day(_posTakenOn(t)) == _day(date)) m[t.method] = (m[t.method] ?? 0) + t.amount;
          }
        }
        return m;
      }(),
      discount: received.fold(0, (s, o) => s + o.discount),
      discountCount: received.where((o) => o.discount > 0).length,
      cashReceived: cash.fold(0, (s, c) => s + c.got),
      cashChange: cash.fold<int>(0, (s, c) => s + math.max<int>(0, c.got - c.due)),
      cancelUnpaid: [
        for (final o in _posOrdersBy[storeId] ?? const <PosOrder>[])
          if (o.status == 'cancelled' && o.payStatus == 'unpaid' && _day(_posCancelledAt[o.id] ?? o.bizDate) == _day(date)) o
      ].length,
      byCategory: [
        for (final e in byCat.entries)
          () {
            final c = m.categories.where((c) => c.id == e.key).firstOrNull;
            return PosCategoryAmount(categoryId: e.key, name: c?.name ?? '未分類', revenueLineId: c?.revenueLineId, amount: e.value);
          }()
      ],
    );
  }

  final _posTables = <String, List<PosTable>>{};

  @override
  Future<List<PosTable>> posTables(String storeId) async =>
      [...(_posTables[storeId] ?? const <PosTable>[])]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  @override
  Future<void> savePosTable(String storeId, {String? id, String? name, int? sortOrder, bool? active}) async {
    _roGuard();
    final list = _posTables.putIfAbsent(storeId, () => []);
    final n = (name ?? list.where((t) => t.id == id).firstOrNull?.name ?? '').trim();
    if (n.isEmpty || n.length > 10) throw Exception('桌名請填 1～10 個字');
    if (list.any((t) => t.name == n && t.id != id)) throw Exception('已經有「$n」這張桌了');
    final old = list.where((t) => t.id == id).firstOrNull;
    list.removeWhere((t) => t.id == id);
    list.add(PosTable(
        id: id ?? 'pt-${++_posSeq}',
        name: n,
        tableKey: old?.tableKey ?? 'demotable${(++_posSeq).toString().padLeft(23, '0')}',
        sortOrder: sortOrder ?? old?.sortOrder ?? 0,
        active: active ?? old?.active ?? true));
  }
}
