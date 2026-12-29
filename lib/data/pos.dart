// 早餐店、小吃店、飲料店的點單（ops 0274 第一週資料庫、0278 第二週；老闆 2026-12-16；飲料店、大小杯、折扣 ops 0343、0344，老闆 2026-12-22）。
// 這幾種店不用訂位，下方分頁原本的「訂位」換成「點單」（`store_order_mode` 回 pos）；
// 設過線上訂位的舊店照舊顯示訂位。價錢一律伺服器算，App 只拿來顯示。
library;

import 'dart:math' as math;

import '../config.dart';
import '../services/clock.dart';
import '../widgets/format.dart' show ntd;
import 'biz_cutoff.dart';
import 'models.dart' show bizToday;
import 'pos_bill.dart';
import 'pos_discount.dart';
import 'pos_money.dart';

export 'pos_bill.dart';
export 'pos_discount.dart';
export 'pos_money.dart';

/// 菜單分類
class PosCategory {
  final String id;
  final String name;
  final int sortOrder;
  final bool active;

  /// 這一類的營收算進哪一個營收分類（帶入每日營收用；null＝還沒設）
  final String? revenueLineId;
  const PosCategory(
      {required this.id,
      required this.name,
      this.sortOrder = 0,
      this.active = true,
      this.revenueLineId});

  factory PosCategory.fromRow(Map<String, dynamic> r) => PosCategory(
        id: r['id'] as String,
        name: r['name'] as String,
        sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
        active: r['active'] as bool? ?? true,
        revenueLineId: r['revenue_line_id'] as String?,
      );
}

/// 選項（加蛋、去冰…）
class PosOption {
  final String id;
  final String groupId;
  final String name;
  final int priceDelta;
  final int sortOrder;
  final bool active;
  final bool soldOut;

  /// 套餐：這個選項就是菜單上的這樣餐點（ops 0285；賣完跟著選不到、銷售分析算進去）
  final String? itemId;
  const PosOption({
    required this.id,
    required this.groupId,
    required this.name,
    this.priceDelta = 0,
    this.sortOrder = 0,
    this.active = true,
    this.soldOut = false,
    this.itemId,
  });

  factory PosOption.fromRow(Map<String, dynamic> r) => PosOption(
        id: r['id'] as String,
        groupId: r['group_id'] as String,
        name: r['name'] as String,
        priceDelta: (r['price_delta'] as num?)?.toInt() ?? 0,
        sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
        active: r['active'] as bool? ?? true,
        soldOut: r['sold_out'] as bool? ?? false,
        itemId: r['item_id'] as String?,
      );

  PosOption copyWith(
          {String? name, int? priceDelta, bool? soldOut, bool? active}) =>
      PosOption(
        id: id,
        groupId: groupId,
        name: name ?? this.name,
        priceDelta: priceDelta ?? this.priceDelta,
        sortOrder: sortOrder,
        active: active ?? this.active,
        soldOut: soldOut ?? this.soldOut,
        itemId: itemId,
      );
}

/// 選項群組（加料、冰塊…）：至少選幾個、最多選幾個
class PosOptionGroup {
  final String id;
  final String name;
  final int min;
  final int max;
  final int sortOrder;
  final bool active;
  final List<PosOption> options;

  /// 用途（ops 0343）：normal 一般；size＝大小杯（由餐點的價錢產生，點單畫面一格放兩個價錢）；
  /// ask＝每次都要問（甜度、冰塊：不先幫忙選，沒選不能結帳）
  final String kind;
  const PosOptionGroup({
    required this.id,
    required this.name,
    this.min = 0,
    this.max = 1,
    this.sortOrder = 0,
    this.active = true,
    this.options = const [],
    this.kind = 'normal',
  });

  bool get isSize => kind == 'size';

  /// 不先幫忙選、一定要按過才能結帳
  bool get mustAsk => kind != 'normal' && min > 0;

  PosOptionGroup withOptions(List<PosOption> list) => PosOptionGroup(
      id: id, name: name, min: min, max: max, sortOrder: sortOrder, active: active, options: list, kind: kind);

  List<PosOption> get liveOptions => [
        for (final o in options)
          if (o.active) o
      ];

  /// 開啟編輯時的內容。用選項 id 當鍵，比對不受查詢回傳順序影響。
  Map<String, dynamic> get editSnapshot => {
        'name': name,
        'min_select': min,
        'max_select': max,
        'active': active,
        'kind': kind, // 「每次都要問」也要比：別份表單剛改過，不會被這份蓋回去（ops 0343）
        'options': {
          for (final o in options)
            o.id: {
              'name': o.name,
              'price_delta': o.priceDelta,
              'sort_order': o.sortOrder,
              'active': o.active,
              'sold_out': o.soldOut,
              'item_id': o.itemId,
            }
        },
      };

  /// 「一定選一個」「可以加好幾個」；進階的寫幾個
  String get ruleText {
    if (min == 1 && max == 1) return '一定選一個';
    if (min > 0 && min == max) return '一定選 $min 個';
    if (min > 0) return '至少 $min 個、最多 $max 個';
    return max == 1 ? '可以不選、最多 1 個' : '可以加好幾個';
  }
}

/// 品項
class PosItem {
  final String id;
  final String? categoryId;
  final String name;
  final int price;
  final int sortOrder;
  final bool active;
  final bool soldOut;
  final List<String> groupIds;

  /// 常用：櫃檯第一頁「常用」放這些（ops 0278 簡化）
  final bool featured;

  /// 「常用」的順序（菜單頁拖曳排；0＝照分類、品項順序）
  final int featuredSort;

  /// 照片（ops 0285：pos-images 裡的路徑 {店}/item-xxxx.jpg；只放掃碼點餐頁）
  final String? imagePath;

  /// 說明（客人點餐頁看得到：糖量、熱量、咖啡因、過敏原；ops 0343 起 App 可以改）
  final String? description;
  const PosItem({
    required this.id,
    this.categoryId,
    required this.name,
    required this.price,
    this.sortOrder = 0,
    this.active = true,
    this.soldOut = false,
    this.groupIds = const [],
    this.featured = false,
    this.featuredSort = 0,
    this.imagePath,
    this.description,
  });

  factory PosItem.fromRow(Map<String, dynamic> r, List<String> groups) =>
      PosItem(
        id: r['id'] as String,
        categoryId: r['category_id'] as String?,
        name: r['name'] as String,
        price: (r['price'] as num).toInt(),
        sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
        active: r['active'] as bool? ?? true,
        soldOut: r['sold_out'] as bool? ?? false,
        groupIds: groups,
        featured: r['featured'] as bool? ?? false,
        featuredSort: (r['featured_sort'] as num?)?.toInt() ?? 0,
        imagePath: r['image_path'] as String?,
        description: r['description'] as String?,
      );

  PosItem copyWith({
    String? name,
    int? price,
    int? sortOrder,
    bool? active,
    bool? soldOut,
    List<String>? groupIds,
    bool? featured,
    int? featuredSort,
    String? Function()? categoryId,
    String? Function()? imagePath,
    String? Function()? description,
  }) =>
      PosItem(
        id: id,
        categoryId: categoryId == null ? this.categoryId : categoryId(),
        name: name ?? this.name,
        price: price ?? this.price,
        sortOrder: sortOrder ?? this.sortOrder,
        active: active ?? this.active,
        soldOut: soldOut ?? this.soldOut,
        groupIds: groupIds ?? this.groupIds,
        featured: featured ?? this.featured,
        featuredSort: featuredSort ?? this.featuredSort,
        imagePath: imagePath == null ? this.imagePath : imagePath(),
        description: description == null ? this.description : description(),
      );
}

/// 點單設定（老闆、店長改）
class PosSettings {
  final bool enabled;
  final String publicKey;
  final bool acceptOnline;
  final bool requireConfirm;
  final DateTime? pausedUntil;
  final int maxOpenOrders;
  final int maxItems;
  final int burstLimit;

  /// 先收後做（櫃檯主按鈕是收錢）；false＝先做後收（主按鈕是送出、稍後收）
  final bool payFirst;

  /// 一滑結帳（怕誤按的店打開；預設一鍵）
  final bool swipePay;

  /// 櫃檯顯示哪些收款方式（一定有現金）
  final List<String> payMethods;

  /// 櫃檯預設外帶或內用
  final String defaultDine;

  /// 正職、兼職也能打折（ops 0344）；關掉＝只有老闆、店長
  final bool staffDiscount;

  /// 掃碼點餐照營業時間收單（ops 0345）；null＝資料庫還沒有這個開關，畫面不放
  final bool? followHours;

  /// 收好錢就算完成（ops 0363，不看單的店）；null＝資料庫還沒有這個開關，畫面不放
  final bool? autoDone;

  /// 收銀機平常放多少找零金（ops 0368）；null＝資料庫還沒 0368
  final int? cashFloat;

  /// 資料庫有 0368 了：分開付、只退幾樣、交班點錢、其他金額…這些才放出來
  bool get hasMoneyTools => cashFloat != null;

  /// 掃碼點餐可以先訂明天的、休息時間也能先訂（ops 0371）；null＝資料庫還沒 0371
  final bool? preorder;

  /// 開店 3 步走到哪（ops 0371）：0 走完了、1 套了範本還沒對價錢、2 還沒選收錢習慣
  final int setupStep;

  /// 資料庫有 0371 了：不接、換範本、套餐裡各做各的…這些才放出來
  bool get hasSmallTools => preorder != null;
  const PosSettings({
    this.enabled = false,
    this.publicKey = '',
    this.acceptOnline = false,
    this.requireConfirm = true,
    this.pausedUntil,
    this.maxOpenOrders = 40,
    this.maxItems = 30,
    this.burstLimit = 30,
    this.payFirst = true,
    this.swipePay = false,
    this.payMethods = const ['cash', 'mobile'],
    this.defaultDine = 'out',
    this.staffDiscount = true,
    this.followHours,
    this.autoDone,
    this.cashFloat,
    this.preorder,
    this.setupStep = 0,
  });

  factory PosSettings.fromRow(Map<String, dynamic>? r) {
    if (r == null) return const PosSettings();
    return PosSettings(
      enabled: r['enabled'] as bool? ?? false,
      publicKey: r['public_key'] as String? ?? '',
      acceptOnline: r['accept_online'] as bool? ?? false,
      requireConfirm: r['require_confirm'] as bool? ?? true,
      pausedUntil: r['paused_until'] == null
          ? null
          : DateTime.parse(r['paused_until'] as String).toLocal(),
      maxOpenOrders: (r['max_open_orders'] as num?)?.toInt() ?? 40,
      maxItems: (r['max_items'] as num?)?.toInt() ?? 30,
      burstLimit: (r['burst_limit'] as num?)?.toInt() ?? 30,
      payFirst: r['pay_first'] as bool? ?? true,
      swipePay: r['swipe_pay'] as bool? ?? false,
      payMethods: [
        for (final m in (r['pay_methods'] as List? ?? const ['cash', 'mobile']))
          if (posPayMethods.contains(m)) m as String
      ],
      defaultDine: r['default_dine'] == 'in' ? 'in' : 'out',
      staffDiscount: r['staff_discount'] as bool? ?? true,
      followHours: r['follow_hours'] as bool?,
      autoDone: r['auto_done'] as bool?,
      cashFloat: (r['cash_float'] as num?)?.toInt(),
      preorder: r['preorder'] as bool?,
      setupStep: (r['setup_step'] as num?)?.toInt() ?? 0,
    );
  }

  bool pausedAt(DateTime now) =>
      pausedUntil != null && pausedUntil!.isAfter(now);

  PosSettings copyWith({
    bool? acceptOnline,
    bool? requireConfirm,
    DateTime? Function()? pausedUntil,
    int? maxOpenOrders,
    int? maxItems,
    bool? payFirst,
    bool? swipePay,
    List<String>? payMethods,
    String? defaultDine,
    bool? staffDiscount,
    bool? followHours,
    bool? autoDone,
    int? cashFloat,
    bool? preorder,
    int? setupStep,
  }) =>
      PosSettings(
        enabled: enabled,
        publicKey: publicKey,
        acceptOnline: acceptOnline ?? this.acceptOnline,
        requireConfirm: requireConfirm ?? this.requireConfirm,
        pausedUntil: pausedUntil == null ? this.pausedUntil : pausedUntil(),
        maxOpenOrders: maxOpenOrders ?? this.maxOpenOrders,
        maxItems: maxItems ?? this.maxItems,
        burstLimit: burstLimit,
        payFirst: payFirst ?? this.payFirst,
        swipePay: swipePay ?? this.swipePay,
        payMethods: payMethods ?? this.payMethods,
        defaultDine: defaultDine ?? this.defaultDine,
        staffDiscount: staffDiscount ?? this.staffDiscount,
        followHours: followHours ?? this.followHours,
        autoDone: autoDone ?? this.autoDone,
        cashFloat: cashFloat ?? this.cashFloat,
        preorder: preorder ?? this.preorder,
        setupStep: setupStep ?? this.setupStep,
      );
}

/// 開店範本（ops 0278 `pos_menu_template`）：代號、名稱、說明。飲料店先列飲料的（ops 0343）
List<(String, String, String)> posTemplatesFor(String? storeKind) =>
    storeKind == 'drink' ? [...posDrinkTemplates, ...posTemplateChoices.take(1)] : posTemplateChoices;

const posDrinkTemplates = [
  ('tea', '手搖飲', '茶、奶茶、鮮奶茶、果茶，中杯大杯、甜度冰塊、加料'),
  ('juice', '果汁、冰沙', '果汁、牛奶、冰沙，中杯大杯、甜度冰塊'),
];

const posTemplateChoices = [
  ('western', '西式早餐', '蛋餅、漢堡吐司、點心、飲料'),
  ('chinese', '中式早餐', '燒餅油條、飯糰、蛋餅、豆漿'),
  ('noodle', '麵店、小吃店', '麵、飯、湯、小菜'),
  ('bento', '便當、飯類', '便當、加點、飲料'),
];

/// 整份菜單
class PosMenu {
  final List<PosCategory> categories;
  final List<PosItem> items;
  final List<PosOptionGroup> groups;
  final PosSettings settings;
  const PosMenu(
      {this.categories = const [],
      this.items = const [],
      this.groups = const [],
      this.settings = const PosSettings()});

  PosMenu copyWith({List<PosCategory>? categories, List<PosItem>? items, List<PosOptionGroup>? groups, PosSettings? settings}) =>
      PosMenu(
          categories: categories ?? this.categories,
          items: items ?? this.items,
          groups: groups ?? this.groups,
          settings: settings ?? this.settings);

  List<PosCategory> get liveCategories => [
        for (final c in categories)
          if (c.active) c
      ]..sort(_bySort);
  static int _bySort(PosCategory a, PosCategory b) => a.sortOrder != b.sortOrder
      ? a.sortOrder.compareTo(b.sortOrder)
      : a.name.compareTo(b.name);

  /// 櫃檯點單看到的品項：還在賣的（賣完的也列、按不下去），照分類
  List<PosItem> itemsIn(String? categoryId) {
    final live = {
      for (final c in categories)
        if (c.active) c.id
    };
    return [
      for (final i in items)
        if (i.active &&
            (categoryId == null
                ? (i.categoryId == null || live.contains(i.categoryId))
                : i.categoryId == categoryId && live.contains(categoryId)))
          i
    ]..sort((a, b) => a.sortOrder != b.sortOrder
        ? a.sortOrder.compareTo(b.sortOrder)
        : a.name.compareTo(b.name));
  }

  /// 沒有分類（或分類已經刪掉）的品項，櫃檯放「其他」；分類停用的不放（停用＝整類不賣；Codex P2）
  List<PosItem> get uncategorized {
    final known = {for (final c in categories) c.id};
    return [
      for (final i in items)
        if (i.active && (i.categoryId == null || !known.contains(i.categoryId)))
          i
    ];
  }

  /// 「常用」：標了常用、還在賣的（照分類、品項的順序，位置固定）
  List<PosItem> get featuredItems {
    final catOrder = {for (final (i, c) in liveCategories.indexed) c.id: i};
    return [
      for (final i in items)
        if (i.active && i.featured && (i.categoryId == null || catOrder.containsKey(i.categoryId) ||
            !categories.any((c) => c.id == i.categoryId)))
          i
    ]..sort((a, b) {
        // 拖曳排過的照排的順序放前面，沒排過的接在後面照分類、品項順序
        final fa = a.featuredSort > 0 ? a.featuredSort : 99999, fb = b.featuredSort > 0 ? b.featuredSort : 99999;
        if (fa != fb) return fa.compareTo(fb);
        final ca = catOrder[a.categoryId] ?? 999, cb = catOrder[b.categoryId] ?? 999;
        if (ca != cb) return ca.compareTo(cb);
        return a.sortOrder != b.sortOrder ? a.sortOrder.compareTo(b.sortOrder) : a.name.compareTo(b.name);
      });
  }

  PosOptionGroup? group(String id) =>
      groups.where((g) => g.id == id).firstOrNull;

  /// 這樣餐點現在不能點：賣完、停用、整類下架（套餐裡連到它的選項跟著選不到；跟 ops app.pos_item_unavailable 一樣）
  bool itemUnavailable(String? id) {
    if (id == null) return false;
    final i = items.where((x) => x.id == id).firstOrNull;
    if (i == null) return false;
    if (i.soldOut || !i.active) return true;
    final c = i.categoryId == null ? null : categories.where((x) => x.id == i.categoryId).firstOrNull;
    return c != null && !c.active;
  }

  /// 櫃檯點這樣餐點用的選項群組：連到餐點的選項，那樣餐點不能點就當作沒了
  List<PosOptionGroup> groupsOf(PosItem item) => [
        for (final id in item.groupIds)
          if (group(id) case final g? when g.active)
            g.options.any((o) => !o.soldOut && itemUnavailable(o.itemId))
                ? g.withOptions([
                    for (final o in g.options)
                      !o.soldOut && itemUnavailable(o.itemId) ? o.copyWith(soldOut: true) : o
                  ])
                : g
      ];

  /// 這樣餐點的大小杯和各自的價錢：只有一種價錢回空的
  List<({PosOption option, int price})> sizesOf(PosItem item) {
    for (final id in item.groupIds) {
      final g = group(id);
      if (g != null && g.active && g.isSize) {
        final live = g.liveOptions;
        return live.length < 2 ? const [] : [for (final o in live) (option: o, price: item.price + o.priceDelta)];
      }
    }
    return const [];
  }

  /// 給店家管的選項群組（大小杯跟著餐點的價錢走，不在這裡管）
  List<PosOptionGroup> get plainGroups => [for (final g in groups) if (!g.isSize) g];

  bool get isEmpty => items.where((i) => i.active).isEmpty;
}

/// 點單的一行（還沒送出：櫃檯正在點的）
class PosDraftLine {
  final String itemId;
  final String name;
  final int unitPrice; // 含選項加價（只顯示，送出後伺服器重算）
  final int qty;
  final List<String> optionIds;
  final List<String> optionNames;
  final String? note;
  const PosDraftLine({
    required this.itemId,
    required this.name,
    required this.unitPrice,
    this.qty = 1,
    this.optionIds = const [],
    this.optionNames = const [],
    this.note,
  });

  /// 其他金額（ops 0368）：菜單沒有的東西，直接打名稱和多少錢；沒有品項代號
  const PosDraftLine.custom({required this.name, required this.unitPrice, this.qty = 1, this.note})
      : itemId = '',
        optionIds = const [],
        optionNames = const [];
  bool get isCustom => itemId.isEmpty;

  int get total => unitPrice * qty;

  /// 同一個品項、同樣的選項和備註＝同一行（再點一次就 +1）；其他金額看名稱和價錢
  bool sameAs(PosDraftLine o) =>
      itemId == o.itemId && note == o.note && _sameSet(optionIds, o.optionIds) && (!isCustom || (name == o.name && unitPrice == o.unitPrice));

  PosDraftLine withQty(int q, {int? unit}) => PosDraftLine(
      itemId: itemId,
      name: name,
      unitPrice: unit ?? unitPrice,
      qty: q,
      optionIds: optionIds,
      optionNames: optionNames,
      note: note);

  Map<String, dynamic> toJson() => {
        if (isCustom) ...{'custom': true, 'name': name, 'price': unitPrice} else 'item': itemId,
        'qty': qty,
        if (!isCustom) 'options': optionIds,
        if (note != null && note!.trim().isNotEmpty) 'note': note!.trim(),
      };

  String get optionText => optionNames.join('、');

  /// 存在這台裝置（點到一半切頁、接電話，購物車不會不見）
  Map<String, dynamic> toSaved() => {
        'item': itemId,
        'name': name,
        'unit': unitPrice,
        'qty': qty,
        'options': optionIds,
        'names': optionNames,
        if (note != null) 'note': note,
      };
  static PosDraftLine? fromSaved(Object? j) {
    if (j is! Map) return null;
    try {
      return PosDraftLine(
        itemId: j['item'] as String,
        name: j['name'] as String,
        unitPrice: (j['unit'] as num).toInt(),
        qty: (j['qty'] as num).toInt().clamp(1, 99),
        optionIds: [for (final x in (j['options'] as List? ?? const [])) x as String],
        optionNames: [for (final x in (j['names'] as List? ?? const [])) x as String],
        note: j['note'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 手機裡存著的購物車拿回來時照現在的菜單重算：品項停賣、刪掉的拿掉，選項不見的拿掉，價錢照現在的。
/// 不重算的話畫面寫舊價錢，送出後伺服器照新價錢算，「現金收訖」會把沒收到的錢記成收了（Codex P2）。
List<PosDraftLine> repriceDraft(List<PosDraftLine> lines, PosMenu menu) => [
      for (final l in lines)
        if (l.isCustom)
          l
        else if (menu.items.where((i) => i.id == l.itemId && i.active).firstOrNull case final it?)
          () {
            final opts = [
              for (final g in menu.groupsOf(it))
                for (final o in g.options)
                  if (l.optionIds.contains(o.id)) o
            ];
            return PosDraftLine(
              itemId: it.id,
              name: it.name,
              unitPrice: posUnitPrice(it, opts),
              qty: l.qty,
              optionIds: [for (final o in opts) o.id],
              optionNames: [for (final o in opts) o.name],
              note: l.note,
            );
          }()
    ];

/// 這一行照菜單現在一份多少（含選項）；餐點、選項不在菜單上了＝null
int? posMenuPrice(PosMenu menu, PosDraftLine l) {
  final it = menu.items.where((i) => i.id == l.itemId).firstOrNull;
  if (it == null) return null;
  final all = {for (final g in menu.groups) for (final o in g.options) o.id: o};
  final opts = [for (final id in l.optionIds) if (all[id] case final o?) o];
  return opts.length == l.optionIds.length ? posUnitPrice(it, opts) : null;
}

/// 改單：原本點的那幾份照原本的價錢，新加的照現在的（測試報告 E-05：漲價之後改舊單，整張變成新價錢、畫面還寫舊的）。
/// 跟資料庫 app.pos_keep_prices（ops 0371）同一套算法，改一邊要改另一邊。
/// 同一樣有兩種價錢就分成兩行；[index]＝正在看的那一行，回它現在在第幾行（拆開的看新加的那一行）
({List<PosDraftLine> lines, int index}) posKeepPrices(PosOrder order, List<PosDraftLine> lines, PosMenu menu, {int index = -1}) {
  String key(String? item, Iterable<String> opts) => '$item|${([...opts]..sort()).join(',')}';
  final had = [
    for (final l in order.lines)
      if (l.itemId != null) (key: key(l.itemId, [for (final o in l.options) '${o['id']}']), unit: l.unitPrice)
  ];
  final left = [for (final l in order.lines) if (l.itemId != null) l.qty];
  final out = <PosDraftLine>[], split = <int>{}; // split＝這次拆出來的那幾行，才跟別行併
  var at = -1;
  for (final (i, l) in lines.indexed) {
    final now = l.isCustom ? l.unitPrice : posMenuPrice(menu, l) ?? l.unitPrice, k = key(l.itemId, l.optionIds);
    var rest = l.qty, same = 0;
    final pieces = <PosDraftLine>[];
    for (final (j, h) in had.indexed) {
      if (l.isCustom || rest == 0) break;
      final n = math.min(rest, left[j]);
      if (n == 0 || h.key != k) continue;
      left[j] -= n;
      rest -= n;
      if (h.unit == now) {
        same += n;
      } else {
        pieces.add(l.withQty(n, unit: h.unit));
      }
    }
    if (rest + same > 0) pieces.add(l.withQty(rest + same, unit: now));
    for (final p in pieces) {
      final had = out.indexWhere((x) => x.unitPrice == p.unitPrice && x.sameAs(p) && x.qty + p.qty <= 99);
      if (had >= 0 && (pieces.length > 1 || split.contains(had))) {
        out[had] = out[had].withQty(out[had].qty + p.qty);
        if (i == index) at = had;
      } else {
        out.add(p);
        if (pieces.length > 1) split.add(out.length - 1);
        if (i == index) at = out.length - 1;
      }
    }
  }
  return (lines: out, index: at);
}

/// 一份多少錢：餐點的價錢加選項；減錢的選項（自備杯）最多減到 0，跟資料庫 app.pos_price_items 一樣
int posUnitPrice(PosItem it, Iterable<PosOption> opts) => math.max(0, it.price + opts.fold<int>(0, (s, o) => s + o.priceDelta));

/// 選項加減多少錢：「 +10」「 −5」（自備杯）；沒有加減是空字串
String optionPriceText(int delta) => delta == 0 ? '' : (delta > 0 ? ' +$delta' : ' −${-delta}');

/// 餐點格上寫的大小：中杯→中、大杯→大，其他最多兩個字
String posSizeShort(String name) {
  final n = name.trim();
  if (n.length > 1 && '杯份碗號'.contains(n[n.length - 1])) return n.substring(0, n.length - 1);
  return n.length > 2 ? n.substring(0, 2) : n;
}

/// 按一下餐點：直接加一份（不跳選項框；必選一個的先選第一個還有貨的）。
/// 大小杯、甜度、冰塊這種每次都要問的不先選（[sizeId]＝直接按了大杯那個價錢）。
/// 上一行是同一個餐點、選項一樣（還沒改過）就 +1。回新的清單和「正在看」的那一行。
({List<PosDraftLine> lines, int index}) tapAddLine(
    List<PosDraftLine> lines, PosItem it, List<PosOptionGroup> groups, {String? sizeId}) {
  final picked = <PosOption>[
    for (final g in groups)
      if (g.mustAsk)
        ...g.liveOptions.where((o) => o.id == sizeId && !o.soldOut)
      else if (g.min > 0)
        ...g.liveOptions.where((o) => !o.soldOut).take(g.min)
  ];
  final add = PosDraftLine(
    itemId: it.id,
    name: it.name,
    unitPrice: posUnitPrice(it, picked),
    optionIds: [for (final o in picked) o.id],
    optionNames: [for (final o in picked) o.name],
  );
  if (lines.isNotEmpty && lines.last.sameAs(add) && lines.last.qty < 99) {
    final i = lines.length - 1;
    return (lines: [...lines.take(i), lines[i].withQty(lines[i].qty + 1)], index: i);
  }
  return (lines: [...lines, add], index: lines.length);
}

/// 購物車那一行下面的快速選項按一下：單選換掉同一組的、複選加上（到上限就不加；一定要選滿的換掉先選的）、再按一次拿掉（必選的不能拿到不夠）。
/// 這一行有好幾份：拆一份出來改（兩份蛋餅一份不要醬，不會兩份都變不要醬）；
/// 還沒選的那一組（兩杯珍奶都還沒說甜度）第一次選是整行一起。回新的清單和改到的那一行。
({List<PosDraftLine> lines, int index}) toggleLineOption(List<PosDraftLine> lines, int index, PosItem it,
    List<PosOptionGroup> groups, PosOptionGroup group, PosOption option) {
  if (index < 0 || index >= lines.length || option.soldOut) return (lines: lines, index: index);
  final l = lines[index];
  final ids = [...l.optionIds];
  final inGroup = ids.where((id) => group.options.any((o) => o.id == id)).toList();
  if (ids.contains(option.id)) {
    // 只能選一個的組不能取消成沒選；要選好幾個的可以先取消再選別的（結帳前會檢查選夠了沒），
    // 不然「4 選 3」有一種組合怎麼點都點不到（GPT CR-POS-30）
    if (inGroup.length <= group.min && group.max == 1) return (lines: lines, index: index);
    ids.remove(option.id);
  } else if (group.max == 1) {
    ids.removeWhere(inGroup.contains);
    ids.add(option.id);
  } else {
    if (inGroup.length >= group.max) {
      // 一定要選滿的組（例如一定選 2 個）：換掉先選的那一個，不然改不了組合（Codex P2）
      if (group.min == 0) return (lines: lines, index: index);
      ids.remove(inGroup.first);
    }
    ids.add(option.id);
  }
  // 照群組、選項的順序排，選項名稱、價錢照菜單
  final opts = [
    for (final g in groups)
      for (final o in g.options)
        if (ids.contains(o.id)) o
  ];
  final changed = PosDraftLine(
    itemId: l.itemId,
    name: l.name,
    unitPrice: posUnitPrice(it, opts),
    qty: 1,
    optionIds: [for (final o in opts) o.id],
    optionNames: [for (final o in opts) o.name],
    note: l.note,
  );
  if (l.qty > 1 && group.mustAsk && inGroup.length < group.min) {
    return (lines: [for (final (j, x) in lines.indexed) j == index ? changed.withQty(l.qty) : x], index: index);
  }
  if (l.qty == 1) {
    return (lines: [for (final (j, x) in lines.indexed) j == index ? changed : x], index: index);
  }
  return (
    lines: [
      for (final (j, x) in lines.indexed) ...[
        j == index ? x.withQty(x.qty - 1) : x,
        if (j == index) changed,
      ]
    ],
    index: index + 1
  );
}

/// 這一行每次都要問、還沒選的那幾組（甜度、冰塊、大小）；都選好了＝空的
List<PosOptionGroup> unasked(PosDraftLine l, List<PosOptionGroup> groups) => [
      for (final g in groups)
        if (g.mustAsk && g.liveOptions.where((o) => l.optionIds.contains(o.id)).length < g.min) g
    ];

/// 「跟上一杯一樣」：這一行還沒選的甜度、冰塊，前面最近一杯（同一組選項）選了什麼。
/// 湊不齊（前面沒有、或那個選項沒貨了）回 null
({List<PosOption> options, String text})? sameAsLastCup(List<PosDraftLine> lines, int index, PosMenu menu) {
  if (index < 0 || index >= lines.length) return null;
  List<PosOptionGroup> groupsOf(PosDraftLine l) {
    final it = menu.items.where((i) => i.id == l.itemId).firstOrNull;
    return it == null ? const [] : menu.groupsOf(it);
  }

  final need = [for (final g in unasked(lines[index], groupsOf(lines[index]))) if (!g.isSize) g];
  if (need.isEmpty) return null;
  for (var i = lines.length - 1; i >= 0; i--) {
    if (i == index) continue;
    final got = [
      for (final g in need) g.liveOptions.where((o) => !o.soldOut && lines[i].optionIds.contains(o.id)).firstOrNull
    ];
    if (got.any((o) => o == null)) continue;
    final opts = got.cast<PosOption>();
    return (options: opts, text: opts.map((o) => o.name).join('・'));
  }
  return null;
}

/// 甜度、冰塊選好之後跟前面某一行一模一樣：併成一行（珍珠奶茶 大杯・半糖・少冰 ×2），看單才不會同一種列兩次。
/// 之後要其中一杯不一樣，按別的選項會自己拆一杯出來（[toggleLineOption]）
({List<PosDraftLine> lines, int index}) mergeSameLine(List<PosDraftLine> lines, int index) {
  if (index < 0 || index >= lines.length) return (lines: lines, index: index);
  final l = lines[index];
  final j = lines.indexWhere((x) => !identical(x, l) && x.sameAs(l) && x.qty + l.qty <= 99);
  if (j < 0) return (lines: lines, index: index);
  final keep = j < index ? j : index, drop = j < index ? index : j;
  return (
    lines: [
      for (final (k, x) in lines.indexed)
        if (k == keep) x.withQty(lines[j].qty + l.qty) else if (k != drop) x
    ],
    index: keep
  );
}

/// 改份數（直接打數字：公司訂 20 杯不用按 20 下）
List<PosDraftLine> setLineQty(List<PosDraftLine> lines, int index, int qty) => [
      for (final (j, x) in lines.indexed) j == index ? x.withQty(qty.clamp(1, 99)) : x
    ];

/// 這一樣的備註（切小塊、給誰的）；好幾份的整行一起
List<PosDraftLine> setLineNote(List<PosDraftLine> lines, int index, String note) => [
      for (final (j, x) in lines.indexed)
        j == index
            ? PosDraftLine(
                itemId: x.itemId,
                name: x.name,
                unitPrice: x.unitPrice,
                qty: x.qty,
                optionIds: x.optionIds,
                optionNames: x.optionNames,
                note: note.trim().isEmpty ? null : note.trim())
            : x
    ];

bool _sameSet(List<String> a, List<String> b) =>
    a.length == b.length && a.toSet().containsAll(b);

/// 草稿加一行：同樣的就加數量
List<PosDraftLine> addDraftLine(List<PosDraftLine> lines, PosDraftLine add) {
  final i = lines.indexWhere((l) => l.sameAs(add));
  if (i < 0) return [...lines, add];
  return [
    for (var j = 0; j < lines.length; j++)
      j == i
          ? lines[j].withQty((lines[j].qty + add.qty).clamp(1, 99))
          : lines[j]
  ];
}

/// 草稿合計
int draftTotal(List<PosDraftLine> lines) =>
    lines.fold(0, (s, l) => s + l.total);
int draftCount(List<PosDraftLine> lines) => lines.fold(0, (s, l) => s + l.qty);

/// 購物車裡第一個選項還沒選夠的那一行（第幾行、要說的話）；都可以回 null。
/// 餐點已經不在菜單上的不檢查（送出時資料庫會說）
({int index, String text})? draftOptionProblem(List<PosDraftLine> lines, PosMenu menu) {
  for (final (i, l) in lines.indexed) {
    final it = menu.items.where((x) => x.id == l.itemId).firstOrNull;
    if (it == null) continue;
    final bad = optionProblem(menu.groupsOf(it), l.optionIds.toSet());
    if (bad != null) return (index: i, text: '${l.name}：$bad');
  }
  return null;
}

/// 收款按鈕直接寫還差什麼：「還有 1 份沒選甜度、冰塊」；都選夠了回 null
/// （實測 2026-12-30：按鈕亮著、按了才在最上面說「甜度要選」，忙起來看不到）
String? draftMissingText(List<PosDraftLine> lines, PosMenu menu) {
  var cups = 0;
  final missing = <String>{};
  for (final l in lines) {
    final it = menu.items.where((x) => x.id == l.itemId).firstOrNull;
    if (it == null) continue;
    final short = [
      for (final g in menu.groupsOf(it))
        if (g.liveOptions.where((o) => l.optionIds.contains(o.id)).length < g.min) g.id,
    ];
    if (short.isEmpty) continue;
    cups += l.qty;
    missing.addAll(short);
  }
  if (cups == 0) return null;
  // 照菜單上的先後說（甜度、冰塊）；兩樣餐點各有一組叫「甜度」的只說一次
  final names = {for (final g in menu.groups) if (missing.contains(g.id)) g.name};
  return '還有 $cups 份沒選${names.join('、')}';
}

/// 選了哪些選項合不合群組的規定；回錯的那一句（null＝可以）
String? optionProblem(List<PosOptionGroup> groups, Set<String> picked) {
  for (final g in groups) {
    final n = g.liveOptions.where((o) => picked.contains(o.id)).length;
    if (n < g.min) return '「${g.name}」要選${g.min == 1 ? '' : ' ${g.min} 個'}';
    if (n > g.max) return '「${g.name}」最多選 ${g.max} 個';
  }
  return null;
}

/// 已送出的訂單裡的一行
class PosOrderLine {
  final String id;
  final String? itemId;
  final String name;
  final int unitPrice;
  final int qty;
  final List<Map<String, dynamic>> options;
  final int lineTotal;
  final String? note;

  /// 做好了（看單上點一下；ops 0274 pos_order_item_done）
  final bool done;

  /// 下單當時的分類（這台只看煎台、飲料用）
  final String? categoryId;

  /// 分攤到的折扣（ops 0344）
  final int discount;

  /// 退了幾份、退了多少（ops 0368）
  final int refundQty, refundAmount;

  /// 其他金額（ops 0368）：直接打名稱和多少錢的，不是菜單上的（菜單刪掉的品項另有代號，不算）
  final bool custom;

  /// 套餐裡先做好的是哪幾份（ops 0371）：main 主餐、其他是選項的代號；全部做好就看 [done]，這裡是空的
  final Set<String> partDone;

  /// 可以各做各的（資料庫有 0371）
  final bool splits;
  const PosOrderLine({
    required this.id,
    this.itemId,
    required this.name,
    required this.unitPrice,
    required this.qty,
    this.options = const [],
    required this.lineTotal,
    this.note,
    this.done = false,
    this.categoryId,
    this.discount = 0,
    this.refundQty = 0,
    this.refundAmount = 0,
    this.custom = false,
    this.partDone = const {},
    this.splits = true,
  });

  /// 這一行分成哪幾份要做（同 ops app.pos_line_parts）：主餐，和連到菜單上別樣餐點的選項（套餐的飲料）
  List<String> get parts =>
      ['main', if (splits) for (final o in options) if (o['item'] != null && o['id'] is String) o['id'] as String];

  bool partIsDone(String? part) => done || (part != null && partDone.contains(part));

  /// 做好其中一份（[part] null＝整行一起）；全部都好了就是整行好了。同 ops pos_order_item_done
  PosOrderLine withPart(String? part, bool v) {
    if (part == null) return _with(done: v, partDone: const {});
    final all = parts, now = {...(done ? all : partDone)};
    v ? now.add(part) : now.remove(part);
    final whole = all.every(now.contains);
    return _with(done: whole, partDone: whole ? const {} : now);
  }

  /// 這一行實際收多少（扣掉折扣，退款前）
  int get net => lineTotal - discount;

  /// 還算數的份數：扣掉退掉的
  int get leftQty => qty - refundQty;

  PosOrderLine withRefund(int qty, int amount) => _with(refundQty: refundQty + qty, refundAmount: refundAmount + amount);

  PosOrderLine withDone(bool v) => withPart(null, v);

  /// 打勾沒存成：回到 [was]（按之前）的樣子。套餐可能已經好了其中一份，不能跟著整行一起清掉
  PosOrderLine withTicksOf(PosOrderLine was) => _with(done: was.done, partDone: was.partDone);

  PosOrderLine withDiscount(int v) => _with(discount: v);

  PosOrderLine _with({bool? done, Set<String>? partDone, int? discount, int? refundQty, int? refundAmount}) => PosOrderLine(
      id: id,
      itemId: itemId,
      name: name,
      unitPrice: unitPrice,
      qty: qty,
      options: options,
      lineTotal: lineTotal,
      note: note,
      done: done ?? this.done,
      categoryId: categoryId,
      discount: discount ?? this.discount,
      refundQty: refundQty ?? this.refundQty,
      refundAmount: refundAmount ?? this.refundAmount,
      custom: custom,
      partDone: partDone ?? this.partDone,
      splits: splits);

  factory PosOrderLine.fromRow(Map<String, dynamic> r) => PosOrderLine(
        id: r['id'] as String,
        itemId: r['item_id'] as String?,
        name: r['name'] as String,
        unitPrice: (r['unit_price'] as num).toInt(),
        qty: (r['qty'] as num).toInt(),
        options: [
          for (final o in (r['options'] as List? ?? const []))
            Map<String, dynamic>.from(o as Map)
        ],
        lineTotal: (r['line_total'] as num).toInt(),
        note: r['note'] as String?,
        done: r['done'] as bool? ?? false,
        categoryId: r['category_id'] as String?,
        discount: (r['discount'] as num?)?.toInt() ?? 0,
        refundQty: (r['refund_qty'] as num?)?.toInt() ?? 0,
        refundAmount: (r['refund_amount'] as num?)?.toInt() ?? 0,
        custom: r['item_id'] == null && r['item_ref'] == null,
        partDone: {for (final x in (r['part_done'] as List? ?? const [])) '$x'},
        splits: r.containsKey('part_done'),
      );

  String get optionText => [for (final o in options) o['name']].join('、');
}

/// 一張單
class PosOrder {
  final String id;
  final DateTime bizDate;

  /// 收款那天（營業日；ops 0278 paid_biz_date）：今日收款照這個算
  final DateTime? paidBizDate;

  /// 退款那天（營業日）：今天退昨天的單，錢從今天扣（跟每日營收、日結同一套）
  final DateTime? refundBizDate;
  final DateTime? paidAt;
  final int number;
  final String source; // qr／counter／phone
  final String dine; // in／out
  final String? tableName;
  final String status; // pending／open／closed／cancelled
  final String makeStatus; // todo／doing／done／served
  final String payStatus; // unpaid／paid／refunded
  final String? payMethod;
  final int total;
  final int itemCount;
  final String? note;
  final String? guestName;
  final String? phoneTail;
  final int? cashReceived;
  final String? parentId;
  final DateTime createdAt;
  final DateTime? editedAt;
  final String? cancelReason;
  final List<PosOrderLine> lines;

  /// 資料庫最後一次改到這張單的時間（只抓有變動的單用；伺服器時間）
  final DateTime? updatedAt;
  /// 資料庫給的原字串（改單時帶回去比版本，網頁 DateTime 只到毫秒；GPT CR-POS-06）
  final String? updatedAtRaw;

  /// 櫃檯送出時的訂單代號（結帳沒回應時，用它查這張單到底成立了沒）
  final String? clientKey;

  /// 電話預訂：客人幾點來拿（出單照這個排、卡片寫「09:15 取」）
  final DateTime? pickupAt;

  /// 折掉多少元、怎麼折（ops 0344）；[total] 是折完要收的
  final int discount;
  final PosDiscount? discountRule;

  /// 誰收的款（帳號；ops 0363）：收錯付款方式，收的人 10 分鐘內自己可以改
  final String? paidBy;

  /// 分開付款的每一筆（ops 0368）；一種付款方式的是空的，看 [payMethod]
  final List<PosPart> pays;

  /// 退掉多少（只退其中幾樣的也算）；[refundedDay]＝最後一次退款那天一共退了多少（ops 0368）
  final int refunded, refundedDay;
  final String? tableId;

  /// 一份一份收（ops 0375）：收滿 [total] 才是已收；[canCollect]＝資料庫有這個功能
  final List<PosTake> takes;
  final bool canCollect;

  /// 做好又收好的時間、內用的客人走了（清桌）的時間：桌況用
  final DateTime? closedAt, leftAt;
  const PosOrder({
    required this.id,
    required this.bizDate,
    this.paidBizDate,
    this.refundBizDate,
    this.paidAt,
    required this.number,
    this.source = 'counter',
    this.dine = 'out',
    this.tableName,
    this.status = 'open',
    this.makeStatus = 'todo',
    this.payStatus = 'unpaid',
    this.payMethod,
    required this.total,
    this.itemCount = 1,
    this.note,
    this.guestName,
    this.phoneTail,
    this.cashReceived,
    this.parentId,
    required this.createdAt,
    this.editedAt,
    this.cancelReason,
    this.lines = const [],
    this.updatedAt,
    this.updatedAtRaw,
    this.clientKey,
    this.pickupAt,
    this.discount = 0,
    this.discountRule,
    this.paidBy,
    this.pays = const [],
    this.refunded = 0,
    this.refundedDay = 0,
    this.tableId,
    this.takes = const [],
    this.canCollect = false,
    this.closedAt,
    this.leftAt,
  });

  factory PosOrder.fromRow(Map<String, dynamic> r) {
    final sorted = (r['pos_order_items'] as List? ?? const [])
        .map((x) => Map<String, dynamic>.from(x as Map))
        .toList()
      ..sort((a, b) => ((a['sort_order'] as num?) ?? 0)
          .compareTo((b['sort_order'] as num?) ?? 0));
    DateTime? ts(String k) =>
        r[k] == null ? null : DateTime.parse(r[k] as String).toLocal();
    return PosOrder(
      id: r['id'] as String,
      bizDate: DateTime.parse(r['biz_date'] as String),
      paidBizDate: r['paid_biz_date'] == null ? null : DateTime.parse(r['paid_biz_date'] as String),
      refundBizDate: r['refund_biz_date'] == null ? null : DateTime.parse(r['refund_biz_date'] as String),
      paidAt: ts('paid_at'),
      number: (r['number'] as num).toInt(),
      source: r['source'] as String? ?? 'counter',
      dine: r['dine'] as String? ?? 'out',
      tableName: r['table_name'] as String?,
      status: r['status'] as String,
      makeStatus: r['make_status'] as String? ?? 'todo',
      payStatus: r['pay_status'] as String? ?? 'unpaid',
      payMethod: r['pay_method'] as String?,
      total: (r['total'] as num).toInt(),
      itemCount: (r['item_count'] as num?)?.toInt() ?? 1,
      note: r['note'] as String?,
      guestName: r['guest_name'] as String?,
      phoneTail: r['phone_tail'] as String?,
      cashReceived: (r['cash_received'] as num?)?.toInt(),
      parentId: r['parent_id'] as String?,
      createdAt: ts('created_at') ?? DateTime.now(),
      editedAt: ts('edited_at'),
      cancelReason: r['cancel_reason'] as String?,
      lines: [for (final x in sorted) PosOrderLine.fromRow(x)],
      updatedAt: r['updated_at'] == null ? null : DateTime.parse(r['updated_at'] as String).toUtc(),
      updatedAtRaw: r['updated_at'] as String?,
      clientKey: r['client_key'] as String?,
      pickupAt: ts('pickup_at'),
      discount: (r['discount'] as num?)?.toInt() ?? 0,
      discountRule: PosDiscount.fromJson(r['discount_rule']),
      paidBy: r['paid_by'] as String?,
      pays: posPartsFrom(r['pays']),
      refunded: (r['refunded'] as num?)?.toInt() ?? 0,
      refundedDay: (r['refunded_day'] as num?)?.toInt() ?? 0,
      tableId: r['table_id'] as String?,
      takes: PosTake.listFrom(r['takes']),
      canCollect: r.containsKey('takes'),
      closedAt: ts('closed_at'),
      leftAt: ts('left_at'),
    );
  }

  /// 今天點、別天才來拿的（ops 0371）
  bool get pre => pickupAt != null && calendarDaysBetween(bizDate, bizToday(toTaipei(pickupAt!))) != 0;

  /// 取餐號：別天才來拿的前面寫「預」，才不會跟那天的號碼搞混（叫號螢幕、客人的點餐頁同一種寫法）
  String get noText => '${pre ? '預' : ''}$number';

  /// 退過其中幾樣、其他的還算數
  bool get partRefunded => isPaid && refunded > 0;

  /// 扣掉退款之後，這張單實際收了多少
  int get kept => payStatus == 'refunded' ? 0 : total - refunded;

  bool get isOpen => status == 'pending' || status == 'open';
  bool get isPaid => payStatus == 'paid';
  bool get isUnpaid => payStatus == 'unpaid' && isOpen;

  /// 已經先收了多少（分開付收到一半）；還差多少
  int get taken => isUnpaid ? takes.fold(0, (s, t) => s + t.amount) : 0;
  int get due => isUnpaid ? total - taken : 0;

  /// 重新開啟時找回原單。已取消、已退款都不能引導再收。
  String get recoveredText {
    if (payStatus == 'refunded') return '第 $number 號已退款，不用再收';
    if (status == 'cancelled') return '第 $number 號已取消，不用再收';
    if (isUnpaid) return '第 $number 號已送出，還沒收錢，在「待收款」';
    if (isPaid) return '第 $number 號已收款，不用再收';
    return '第 $number 號已送出，請核對訂單狀態';
  }

  /// 已經出餐、還沒收錢：最容易漏收，卡片要醒目
  bool get servedUnpaid => isUnpaid && makeStatus == 'served';

  /// 還能改單（還沒付款、還沒出餐；分開付收到一半的要先退回去，ops 0375）
  bool get editable =>
      isOpen && payStatus == 'unpaid' && makeStatus != 'served' && takes.isEmpty;

  /// 誰的單：「內用 A3」「外帶・王先生」「電話・李小姐 1234」
  String get whoText {
    final who = [
      if (guestName != null) guestName!,
      if (phoneTail != null) '末碼 $phoneTail'
    ].join(' ');
    if (dine == 'in')
      return tableName == null
          ? '內用${who.isEmpty ? '' : '・$who'}'
          : '內用 $tableName${who.isEmpty ? '' : '・$who'}';
    // 外送平台的單：上面寫外送，跟現場外帶分得出來（單號打在稱呼那一格；老闆 2026-12-22）
    final kind = payMethod == 'delivery' ? '外送' : (source == 'phone' ? '電話' : '外帶');
    return who.isEmpty ? kind : '$kind・$who';
  }

  String get sourceText =>
      switch (source) { 'qr' => '掃碼', 'phone' => '電話', _ => '櫃檯' };

  /// 付款那一格：已取消的不寫「還沒收錢」（GPT 第二輪 P1-08）
  String get payText => switch (payStatus) {
        'paid' => '已收 ${pays.isEmpty ? posPayText(payMethod) : [for (final p in posPartsByMethod(pays)) '${posPayText(p.method)} ${p.amount}'].join('＋')}',
        'refunded' => '已退款',
        _ when status == 'cancelled' => '已取消・不用收',
        _ when taken > 0 => '收了 ${ntd(taken)}，還差 ${ntd(due)}',
        _ when servedUnpaid => '已完成、還沒收錢',
        _ => '還沒收錢',
      };

  /// 出單排序：預訂單照幾點來拿，其他照下單時間
  DateTime get boardTime => pickupAt ?? createdAt;

  /// 卡片上狀態那一格
  String get stateText {
    if (status == 'cancelled') return payStatus == 'refunded' ? '已退款' : '已取消';
    if (status == 'closed') return '完成';
    if (status == 'pending') return '等你接單';
    return makeStatus == 'served' ? '已完成' : '製作中';
  }

  /// 改了折扣之後的這張單（收款視窗先換上新的應收，不用等清單重讀）
  PosOrder withDiscount(PosDiscount? rule, int off, int newTotal, String? version) => PosOrder(
      id: id, bizDate: bizDate, paidBizDate: paidBizDate, refundBizDate: refundBizDate, paidAt: paidAt, number: number, source: source, dine: dine, tableName: tableName,
      status: status, makeStatus: makeStatus, payStatus: payStatus, payMethod: payMethod, total: newTotal, itemCount: itemCount, note: note,
      guestName: guestName, phoneTail: phoneTail, cashReceived: cashReceived, parentId: parentId, createdAt: createdAt, editedAt: editedAt,
      cancelReason: cancelReason, lines: lines, updatedAt: updatedAt, updatedAtRaw: version ?? updatedAtRaw, clientKey: clientKey,
      pickupAt: pickupAt, discount: off, discountRule: rule, paidBy: paidBy, pays: pays, refunded: refunded, refundedDay: refundedDay, tableId: tableId,
      takes: takes, canCollect: canCollect, closedAt: closedAt, leftAt: leftAt);

  /// 剛收的錢按錯了：回到還沒收錢（ops 0364 的復原，示範版用）
  PosOrder asUnpaid({required String make}) => PosOrder(
      id: id, bizDate: bizDate, number: number, source: source, dine: dine, tableName: tableName,
      status: status == 'closed' ? 'open' : status, makeStatus: make, total: total, itemCount: itemCount, note: note,
      guestName: guestName, phoneTail: phoneTail, parentId: parentId, createdAt: createdAt, editedAt: editedAt,
      cancelReason: cancelReason, lines: lines, updatedAt: updatedAt, updatedAtRaw: updatedAtRaw, clientKey: clientKey,
      pickupAt: pickupAt, discount: discount, discountRule: discountRule, tableId: tableId, canCollect: canCollect);

  /// 有一樣做好、又點回來（看單上打勾）：先換畫面，不等資料庫
  PosOrder withLines(List<PosOrderLine> next) => PosOrder(
      id: id, bizDate: bizDate, paidBizDate: paidBizDate, refundBizDate: refundBizDate, paidAt: paidAt, number: number, source: source, dine: dine, tableName: tableName,
      status: status, makeStatus: makeStatus, payStatus: payStatus, payMethod: payMethod, total: total, itemCount: itemCount, note: note,
      guestName: guestName, phoneTail: phoneTail, cashReceived: cashReceived, parentId: parentId, createdAt: createdAt, editedAt: editedAt,
      cancelReason: cancelReason, lines: next, updatedAt: updatedAt, updatedAtRaw: updatedAtRaw, clientKey: clientKey,
      pickupAt: pickupAt, discount: discount, discountRule: discountRule, paidBy: paidBy, pays: pays, refunded: refunded, refundedDay: refundedDay, tableId: tableId,
      takes: takes, canCollect: canCollect, closedAt: closedAt, leftAt: leftAt);

  /// 換上收過的每一份；[paid]＝收滿了（收款視窗先換畫面用，ops 0375）
  PosOrder withTakes(List<PosTake> next, {bool? paid}) => PosOrder(
      id: id, bizDate: bizDate, paidBizDate: paidBizDate, refundBizDate: refundBizDate, paidAt: paidAt, number: number, source: source, dine: dine, tableName: tableName,
      status: status == 'pending' ? 'open' : status, makeStatus: makeStatus, payStatus: paid == null ? payStatus : (paid ? 'paid' : 'unpaid'), payMethod: payMethod,
      total: total, itemCount: itemCount, note: note,
      guestName: guestName, phoneTail: phoneTail, cashReceived: cashReceived, parentId: parentId, createdAt: createdAt, editedAt: editedAt,
      cancelReason: cancelReason, lines: lines, updatedAt: updatedAt, updatedAtRaw: updatedAtRaw, clientKey: clientKey,
      pickupAt: pickupAt, discount: discount, discountRule: discountRule, paidBy: paidBy, pays: pays, refunded: refunded, refundedDay: refundedDay, tableId: tableId,
      takes: next, canCollect: canCollect, closedAt: closedAt, leftAt: leftAt);

  /// 「9 折 −\$10」；沒打折是空字串
  String get discountText => discount <= 0 ? '' : '${discountRule?.label ?? '折扣'} −\$$discount';

  /// 幾分鐘前下的單
  int minutesSince(DateTime now) => now.difference(createdAt).inMinutes;
}

/// 這台裝置上次是不是開著全螢幕的點單（店裡的平板取代出單機，老闆 2026-12-22）：記在手機的鍵名。
/// 有記著的，下次打開 App 直接切到點單分頁、回全螢幕；按「離開全螢幕」才清掉
String posFullKey(String storeId) => 'pos_full_$storeId';

/// 全螢幕的看單一排最多放幾張（一張至少 200 寬，最多 5 張；測試報告 E-30：原本 280，平板橫放最多 3 張，「字小一點」按不下去）
int posRailMost(double width) => (width / 200).floor().clamp(1, 5).toInt();

/// 全螢幕的看單一排幾張：這台調過（[pref]）照調的，沒調過照螢幕寬度（一張大約 340：平板橫放 3 張、直放 2 張）；不超過放得下的張數
int posRailCols(double width, int? pref) => (pref ?? (width / 340).floor()).clamp(1, posRailMost(width)).toInt();

/// 大字單子的字級倍數：單子 360 寬＝1 倍，越寬越大（0.6～2 倍；最小那級品名還有 17 點）
double posTicketScale(double ticketWidth) => (ticketWidth / 360).clamp(0.6, 2.0).toDouble();

/// 排菜單順序：打開時看到的先後 [seen]，跟現在存的（代號 → 第幾個）[now] 對不上，就是別台剛排過（同 ops 0364 pos_menu_sort）。
/// 順序一樣大的（還沒排過）、剛被刪掉的不看
bool menuOrderMoved(List<String> seen, Map<String, int> now) {
  int? prev;
  for (final id in seen) {
    final n = now[id];
    if (n == null) continue;
    if (prev != null && prev > n) return true;
    prev = n;
  }
  return false;
}

/// 一次改價錢：這樣餐點打開時是什麼樣子（只放改到的那幾格）。存檔時一起送，別台先改過的資料庫會擋（ops 0364，Codex P1）。
/// 價錢和大小杯一起比：別台剛把它分成中杯、大杯，也算改過
Map<String, dynamic> posQuickWas(PosMenu menu, PosItem it, Iterable<String> fields) => {
      if (fields.contains('name')) 'name': it.name,
      if (fields.contains('active')) 'active': it.active,
      if (fields.contains('featured')) 'featured': it.featured,
      if (fields.contains('price') || fields.contains('sizes')) ...{
        'price': it.price,
        'sizes': {for (final z in menu.sizesOf(it)) z.option.name: z.price},
      },
    };

/// 整份換範本之前，畫面上看到的菜單：帶給資料庫比，別台剛改過就不換（同 ops app.pos_menu_seen，兩邊一起改；Codex P1）
Map<String, Object> posMenuSeen(PosMenu m) => {
      'items': {
        for (final i in m.items)
          i.id: [
            i.name, i.price, i.active, i.featured, i.description ?? '', //
            i.categoryId ?? '', i.imagePath ?? '', i.sortOrder, i.featuredSort, [...i.groupIds]..sort(),
          ],
      },
      'groups': {for (final g in m.groups) g.id: [g.name, g.min, g.max, g.kind, g.active, g.sortOrder]},
      'options': {for (final g in m.groups) for (final o in g.options) o.id: [o.name, o.priceDelta, o.active, o.itemId ?? '', o.sortOrder]},
      'categories': {for (final c in m.categories) c.id: [c.name, c.active, c.revenueLineId ?? '', c.sortOrder]},
    };

/// 存的時候才知道別台先改過：那幾格照最新的、不存，其他改的留在 [edits]。
/// [seen] 打開時的菜單、[now] 最新的；回被改過的餐點（刪掉的用原本那一份）
List<PosItem> dropStaleEdits(Map<String, Map<String, dynamic>> edits, PosMenu seen, PosMenu now) {
  bool same(Object? a, Object? b) =>
      a is Map && b is Map ? a.length == b.length && a.keys.every((k) => a[k] == b[k]) : a == b;
  final out = <PosItem>[];
  for (final id in edits.keys.toList()) {
    final a = seen.items.where((i) => i.id == id).firstOrNull, b = now.items.where((i) => i.id == id).firstOrNull;
    if (a == null) continue;
    if (b == null) {
      edits.remove(id);
      out.add(a);
      continue;
    }
    final e = edits[id]!, was = posQuickWas(seen, a, e.keys), cur = posQuickWas(now, b, e.keys);
    final moved = [for (final k in was.keys) if (!same(was[k], cur[k])) k];
    if (moved.isEmpty) continue;
    for (final k in moved) {
      e.remove(k);
      if (k == 'price' || k == 'sizes') {
        e
          ..remove('price')
          ..remove('sizes');
      }
    }
    if (e.keys.every((k) => k == 'id')) edits.remove(id);
    out.add(b);
  }
  return out;
}

/// 看單上一張大字單子大概多高（[s] 字級倍數、[w] 單子寬），短的單上下疊的時候用。
/// 字數用「幾個全形字」估；估少了單子裡面會自己捲，不會蓋到別張。
/// [rows] 這台要做的幾樣（名稱、口味備註）；[more] 有沒有「另外幾樣別台做」；[money] 有沒有金額那一行
double posTicketHeight(PosOrder o, double s, double w, {required List<(String, String)> rows, bool more = false, bool money = true}) {
  int tall(String t, double font, double width) {
    if (t.isEmpty) return 0;
    final units = t.runes.fold<double>(0, (a, r) => a + (r < 0x2E80 ? 0.56 : 1));
    return (units * font / (width < font ? font : width)).ceil().clamp(1, 20);
  }

  double most(double a, double b) => a > b ? a : b;
  final inner = w - 32 * s - 4;
  final head = inner - 36 * s * '${o.number}'.length - (o.pre ? 30 * s : 0) - 12 * s - 48;
  final small = most(14, 15 * s);
  final who = 25 * s * tall(o.whoText, 20 * s, head).clamp(1, 2);
  final meta = small * 1.4 *
      tall('${o.sourceText}・12 分鐘前${o.parentId == null ? '' : '・追加自第 12 號'}${o.editedAt == null ? '' : '・改過'}', small, head);
  var h = 30 * s + 4 + most(most(60 * s, 48), who + 2 * s + meta);
  if (o.pickupAt != null) h += 6 * s + 22 * s * 1.4 * tall('預訂・12/25（五）18:30 來拿', 22 * s, inner);
  h += 40 * s; // 兩條線
  for (final (name, extra) in rows) {
    h += 10 * s + 28 * s * 1.3 * tall(name, 28 * s, inner - 46 * s) + 22 * s * 1.35 * tall(extra, 22 * s, inner - 46 * s);
  }
  if (more) h += 10 * s + 16 * s * 1.4;
  if ((o.note ?? '').isNotEmpty) h += 10 * s + 22 * s * 1.35 * tall('備註：${o.note}', 22 * s, inner);
  if (money) h += 28 * s * 1.2 + 12 * s;
  return h + (52 * s).clamp(52.0, 76.0) + 8;
}

/// 看單橫著排：短的單上下疊在同一欄（測試報告 E-30：37 張在做，平板只看得到 3 張，下半部是空的）。
/// 照先後放：這一欄還放得下就往下疊，放不下換下一欄，所以先來的永遠在左邊、上面
List<List<T>> posStack<T>(List<T> list, double height, double Function(T) heightOf, {double gap = 12}) {
  final out = <List<T>>[];
  var used = 0.0;
  for (final x in list) {
    final h = heightOf(x);
    if (out.isNotEmpty && used + gap + h <= height) {
      out.last.add(x);
      used += gap + h;
    } else {
      out.add([x]);
      used = h;
    }
  }
  return out;
}

/// 看單一排 [cols] 欄放不下全部的單時：字縮一點（最多縮到 0.82 倍）就能多疊一層的話就縮，回（字級倍數, 每一欄的單）。
/// 只差一點點放不下，下半部就整片空著（上面多一條「昨天還沒完成」就會這樣）；縮了也沒有全部看得到、或多看一半以上，就不縮
(double, List<List<T>>) posFit<T>(List<T> list,
    {required int cols,
    required double height,
    required double scale,
    required double Function(T, double s) heightOf,
    double gap = 12}) {
  List<List<T>> at(double s) => posStack(list, height, (x) => heightOf(x, s), gap: gap);
  int seen(List<List<T>> rail) => rail.take(cols).fold(0, (a, c) => a + c.length);
  final rail = at(scale);
  if (rail.length <= cols) return (scale, rail);
  for (final f in const [0.94, 0.88, 0.82]) {
    final s = scale * f;
    if (s < 0.6) break;
    final r = at(s);
    if (r.length <= cols || seen(r) >= seen(rail) * 1.5) return (s, r);
  }
  return (scale, rail);
}

/// 出單：進行中（還沒完成，含掃碼要接的）、桌況（有設桌子的店才有；ops 0375）、
/// 合計（在做的合起來看，同一樣一共幾份；老闆 2026-12-22）、待收款（還沒收錢）、今天
enum PosBoardTab { active, tables, totals, unpaid, today }

extension PosBoardTabText on PosBoardTab {
  String get label => switch (this) {
        PosBoardTab.active => '進行中',
        PosBoardTab.tables => '桌況',
        PosBoardTab.totals => '合計',
        PosBoardTab.unpaid => '待收款',
        PosBoardTab.today => '今天',
      };
}

/// 銷售分析「每個小時」的順序：從換日時間 [cutoff]（0 點起的分鐘）排起，中間沒單的小時也列出來（才看得出空檔）
List<int> posHourOrder(List<int> hours, int cutoff) {
  if (hours.isEmpty) return const [];
  final from = cutoff ~/ 60;
  final ranks = [for (final h in hours) (h - from + 24) % 24]..sort();
  return [for (var r = ranks.first; r <= ranks.last; r++) (r + from) % 24];
}

/// 今天這個營業日從幾點開始（真正的時間點，不管手機在哪個時區）
DateTime posDayStart(DateTime now) {
  final t = now.toUtc().add(taipeiOffset).subtract(Duration(minutes: bizCutoffMinutes));
  return DateTime.utc(t.year, t.month, t.day, 0, bizCutoffMinutes).subtract(taipeiOffset);
}

/// 「這一輪」從什麼時候算起：今天營業日開始那一刻；剛換日的 2 小時內下的單還在做，不當成昨天留下來的
/// （24 小時的店）。跟資料庫 app.pos_live_from 同一套（ops 0363）
DateTime posLiveFrom(DateTime now) {
  final start = posDayStart(now), soft = now.subtract(const Duration(hours: 2));
  return start.isBefore(soft) ? start : soft;
}

/// 前一個營業日留下來的單（預訂照幾點來拿算：昨天先訂、今天來拿的是今天的）
bool posIsOld(PosOrder o, DateTime now) => o.boardTime.isBefore(posLiveFrom(now));

/// 昨天（或更早）還沒完成的：收成一條，不混在今天的單裡（測試報告 E-06、E-33）。舊的在前
List<PosOrder> oldOpenOrders(List<PosOrder> all, DateTime now) =>
    [for (final o in all) if (o.isOpen && o.makeStatus != 'served' && posIsOld(o, now)) o]
      ..sort((a, b) => a.boardTime.compareTo(b.boardTime));

/// 那一條的字：都是昨天的寫「昨天」，有更早的寫「之前」
String oldOpenText(List<PosOrder> old, DateTime now) {
  final yesterday = posDayStart(now).subtract(const Duration(days: 1));
  return '${old.every((o) => !o.boardTime.isBefore(yesterday)) ? '昨天' : '之前'}還沒完成 ${old.length} 張';
}

/// 一次改好幾張的進度（ops 0363）：[from]＝畫面上看到的進度；[at]＝要比對的版本（復原時帶，之後又有人動過的就不改回去）
typedef PosMakeItem = ({String id, String from, String make, String? at});

/// 真的改到的那一張、改完的版本
typedef PosMade = ({String id, String? at});

/// 「全部完成」會動到哪幾張：接了單、還沒完成的；等接單的、晚一點才來拿的預訂不動
List<PosOrder> posDoneAllTargets(List<PosOrder> list, DateTime now) => [
      for (final o in list)
        if (o.status == 'open' && o.makeStatus != 'served' && (o.pickupAt == null || !o.pickupAt!.isAfter(now))) o
    ];

/// 離來拿還有 1 小時以上（跟客人的狀態頁同一條線）：按「完成」先問一句，客人才不會提早看到「請來取餐」（ZD25-03）
bool posDoneTooEarly(PosOrder o, DateTime now) => o.pickupAt != null && o.pickupAt!.difference(now) > const Duration(hours: 1);

/// 今天還在做（含等接單）的有幾張：到店家設的上限，掃碼點餐就先停。跟資料庫 app.pos_open_count 同一套（ops 0363）
int posOpenCount(List<PosOrder> all, DateTime now) {
  final from = posLiveFrom(now), to = posDayStart(now).add(const Duration(days: 1));
  return all
      .where((o) =>
          o.isOpen &&
          (o.makeStatus == 'todo' || o.makeStatus == 'doing') &&
          !o.boardTime.isBefore(from) &&
          o.boardTime.isBefore(to))
      .length;
}

/// 單子滿了、掃碼自己先停收時要說的話；沒滿、沒開掃碼、正在暫停是 null（測試報告 E-06：原本店裡沒有任何提示）
String? posBusyText(List<PosOrder> all, PosSettings s, DateTime now) {
  if (!s.enabled || !s.acceptOnline || s.pausedAt(now)) return null;
  final n = posOpenCount(all, now);
  return n < s.maxOpenOrders ? null : '單子太多，掃碼先停了（$n／${s.maxOpenOrders}）';
}

/// 掃碼進來、還沒接的單。給了 [now]：昨天留下來的不算（在「昨天還沒完成」那一條裡）
List<PosOrder> pendingOrders(List<PosOrder> all, {DateTime? now}) => [
      for (final o in all)
        if (o.status == 'pending' && (now == null || !posIsOld(o, now))) o
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));

/// 這一格要列哪幾張（進行中、待收款舊的在前：先來的先做；今天新的在前）。
/// 給了 [now]：進行中、合計只列今天的，昨天留下來的看 [oldOpenOrders]；待收款照樣全部列（錢還沒收）
List<PosOrder> boardOrders(List<PosOrder> all, PosBoardTab tab, DateTime bizToday, {DateTime? now}) {
  bool sameDay(DateTime d) =>
      d.year == bizToday.year &&
      d.month == bizToday.month &&
      d.day == bizToday.day;
  final list = [
    for (final o in all)
      if (switch (tab) {
        PosBoardTab.active || PosBoardTab.totals =>
          o.isOpen && o.makeStatus != 'served' && (now == null || !posIsOld(o, now)),
        PosBoardTab.tables => false, // 桌況不是一張一張列，看 [posTableBoard]
        PosBoardTab.unpaid => o.isUnpaid,
        PosBoardTab.today => sameDay(o.bizDate),
      })
        o
  ];
  if (tab == PosBoardTab.today) {
    list.sort((a, b) => b.number.compareTo(a.number));
  } else {
    // 預訂單照幾點來拿排（GPT 第二輪 P1-04），其他照下單時間；
    // 追加單排在原單正下方（GPT 第三輪 P1）
    final byId = {for (final o in all) o.id: o};
    PosOrder head(PosOrder o) => byId[o.parentId] ?? o;
    list.sort((a, b) {
      final ha = head(a), hb = head(b);
      final t = ha.boardTime.compareTo(hb.boardTime);
      if (t != 0) return t;
      final n = ha.number.compareTo(hb.number);
      if (n != 0) return n;
      final sa = identical(ha, a) ? 0 : 1, sb = identical(hb, b) ? 0 : 1;
      if (sa != sb) return sa.compareTo(sb);
      return a.number.compareTo(b.number);
    });
  }
  return list;
}

/// 待收款「⋯」裡收款那一項：照店家有開的收款方式寫（GPT 第三輪 P2：沒開刷卡還寫刷卡）
String posPayMenuText(List<String> methods) => '收款（${[
      '找零',
      for (final m in methods)
        if (m != 'cash') posPayText(m),
    ].join('、')}）';

/// 電話預訂「幾點來拿」快捷：幾分鐘後
const posPickupMinutes = [10, 15, 20, 30];

/// 「09:15 取」
/// [at] 是真實時間點，一律用台北時間寫（GPT CR-POS-26：手機時區不是台北時，原本寫的、送出的都差好幾小時）
String posPickupText(DateTime at, {DateTime? now}) {
  final t = toTaipei(at), n = toTaipei(now ?? DateTime.now());
  return '${_dayWord(n, t)}${_clock(t)} 取';
}

/// 「12:30 來」：桌況上，預訂內用、快到了的那一桌
String posComeText(DateTime at, {DateTime? now}) {
  final t = toTaipei(at), n = toTaipei(now ?? DateTime.now());
  return '${_dayWord(n, t)}${_clock(t)} 來';
}

/// 不是今天的寫清楚（自訂時間選到已經過了的＝明天；GPT 第四輪 P1-4。昨天的也要寫，不然像等一下就要來拿；測試報告 E-33）
String _dayWord(DateTime n, DateTime t) => switch (calendarDaysBetween(n, t)) {
      0 => '',
      1 => '明天 ',
      -1 => '昨天 ',
      _ => '${t.month}/${t.day} ',
    };
String _clock(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// 「14:35」「昨天 14:35」
String posWhenText(DateTime at, {DateTime? now}) => '${_dayWord(toTaipei(now ?? DateTime.now()), toTaipei(at))}${_clock(toTaipei(at))}';

/// 什麼時候點的：今天的寫「3 分鐘前」，昨天留下來的寫「昨天 14:35 點的」（原本寫「1920 分鐘前」）
String posAgoText(PosOrder o, DateTime now) {
  final mins = o.minutesSince(now);
  if (!posIsOld(o, now) && mins < 180) return mins < 1 ? '剛剛' : '$mins 分鐘前'; // 昨天先訂、今天來拿的也寫幾點點的，不寫「1950 分鐘前」
  final t = toTaipei(o.createdAt);
  return '${_dayWord(toTaipei(now), t)}${_clock(t)} 點的';
}

/// 幾分鐘後、對齊到 5 分鐘（09:12 的 10 分鐘後＝09:25，好記）
DateTime posPickupAfter(DateTime now, int minutes) {
  final t = now.add(Duration(minutes: minutes));
  final up = (5 - t.minute % 5) % 5;
  return t.add(Duration(minutes: up, seconds: -t.second, milliseconds: -t.millisecond, microseconds: -t.microsecond));
}

/// 自己選的幾點幾分（台北時間）：今天的；已經過了超過 5 分鐘＝明天（例如晚上接明天早上的單）。
/// [was]＝已經選了別天的：留在那一天，只換幾點
DateTime posPickupClock(DateTime now, int hour, int minute, {DateTime? was}) {
  final days = was == null ? 0 : calendarDaysBetween(toTaipei(now), toTaipei(was));
  if (days > 0) return posPickupOn(now, days, hour, minute);
  final at = posPickupOn(now, 0, hour, minute);
  return posPickupPast(now, at) ? posPickupOn(now, 1, hour, minute) : at;
}

/// [days] 天後的幾點幾分（0＝今天；台北時間）
DateTime posPickupOn(DateTime now, int days, int hour, int minute) {
  final n = toTaipei(now);
  return DateTime.utc(n.year, n.month, n.day + days, hour, minute).subtract(taipeiOffset);
}

/// 已經過了（資料庫讓 5 分鐘）
bool posPickupPast(DateTime now, DateTime at) => at.isBefore(now.subtract(const Duration(minutes: 5)));

/// 預訂可以選哪幾天（資料庫收 7 天內的）：今天、明天、12/27（日）…
const posPickupDays = 7;
String posPickupDayText(DateTime now, int days) {
  final n = toTaipei(now), d = DateTime.utc(n.year, n.month, n.day + days);
  return switch (days) { 0 => '今天', 1 => '明天', _ => '${d.month}/${d.day}（${'一二三四五六日'[d.weekday - 1]}）' };
}

/// 一鍵結帳的結果（ops 0302）：[again]＝這個訂單代號之前就送出過了，照那張單原本的樣子回（不會再收款）
typedef PosCheckoutResult = ({String id, int number, int total, bool paid, bool again});

/// 收款的結果（ops 0302）：[already]＝另一台已經收好了、這次沒改；[method]＝那張單現在的付款方式；[change]＝要找多少
typedef PosPayResult = ({bool already, String? method, int? change});

/// 只有按過送出的購物車需要保留付款意圖。舊資料沒有意圖時以待收款復原。
({String method, int? given})? pendingPosPayment(Map saved) {
  if (saved['sent'] != true) return null;
  final method = saved['pay'];
  final given = saved['received'];
  // 分開付的（ops 0368）：每一筆存在 pays（[posPartsFrom]）；讀不出來就當成稍後收，不猜
  if (method == 'split' && posPartsFrom(saved['pays']).length >= 2) return (method: 'split', given: given is int ? given : null);
  if (method is! String || !posPayMethods.contains(method)) return (method: 'later', given: null);
  return (method: method, given: method == 'cash' && given is int ? given : null);
}

/// 送出未確認的單不能因為讀取結果是空的就換代號、重算或刪除品項。
/// 只有未按送出的草稿會依現在的菜單換價。回傳的代號為空時，呼叫端才產生新代號。
({String? key, List<PosDraftLine> lines, ({String method, int? given})? pending, bool changed})
    restorePosCart(Map saved, PosMenu? menu) {
  final key = saved['key'] as String?;
  final pending = key == null ? null : pendingPosPayment(saved);
  final original = [
    for (final x in (saved['lines'] as List? ?? const []))
      if (PosDraftLine.fromSaved(x) case final l?) l
  ];
  final lines = menu == null || pending != null ? original : repriceDraft(original, menu);
  final changed = lines.length != original.length || draftTotal(lines) != draftTotal(original);
  return (key: changed ? null : key, lines: lines, pending: pending, changed: changed);
}

/// 連線逾時及查無原單都不能更換代號。重試時若店家先關掉點單，伺服器還沒拿到
/// 建單鎖就會退回 POS_OFF，這時無法保證第一次送出失敗。
bool posCheckoutRejected(Object error, {bool retry = false}) {
  final text = error.toString();
  if (retry && (text.contains('POS_OFF：') || text.contains('POS_ITEMS：訂單代號重複'))) return false;
  // 第一次送就被資料庫擋下（只能看、沒有權限、時間太久取消…，5 碼的錯誤代號）：整筆沒有成立，不用鎖住購物車（GPT CR-POS-25）
  if (!retry && RegExp(r'code: (?!PGRST)[0-9A-Z]{5}[,)]').hasMatch(text)) return true;
  return RegExp(r'POS_(ITEMS|SOLD_OUT|GUEST|PRICE|PAY|CASH_LINE|STATE|OFF|VOID)：').hasMatch(text);
}

/// 今天淨收多少：櫃檯右上角「今日 \$534」。照收款那天算（昨天下單、今天收的算今天；跟每日營收同一套，GPT CR-POS-17），
/// 今天退的扣掉——退的是昨天的單也從今天扣，跟點進去的「淨收」同一個數字（測試報告 2026-12-23 E-11：外面寫 85、裡面寫 −180）。
/// 讀不到收款日的舊資料照下單那天；讀不到退款日的當成同一天退（不算）
int todayPaidTotal(List<PosOrder> all, DateTime bizToday) {
  bool today(DateTime? d) => d != null && d.year == bizToday.year && d.month == bizToday.month && d.day == bizToday.day;
  var sum = 0;
  for (final o in all) {
    // 退過幾樣的（ops 0368）：只扣今天退的那幾樣；舊資料庫沒有這一欄，整張退的照總額扣
    final back = today(o.refundBizDate) ? (o.refundedDay > 0 ? o.refundedDay : o.payStatus == 'refunded' ? o.total : 0) : 0;
    if (o.isPaid) {
      if (today(o.paidBizDate ?? o.bizDate)) sum += o.total;
      sum -= back;
    } else if (o.payStatus == 'refunded' && o.refundBizDate != null) {
      if (today(o.paidBizDate ?? o.bizDate)) sum += o.total;
      sum -= back;
    }
  }
  return sum;
}

/// 日結大字下面那行「38 張已收・退款的已經扣掉」：退款、還沒收的下面各有一行，這裡不再混在一起
/// （測試報告 E-08：退了 2 張、2 張還沒收，原本寫「40 張已收・共 40 張單」）
String posDayCountText(PosDaySummary s) =>
    '${s.receivedCount ?? s.paidCount} 張已收${s.refundCount > 0 ? '・退款的已經扣掉' : ''}';

/// 日結的現金：收進來、找出去、退出去（退款）、淨收（GPT CR-POS-22：原本把退款算成找零）
({int received, int change, int refund, int net}) posDayCash(PosDaySummary s) {
  final net = s.byMethod['cash'] ?? 0;
  final change = s.cashChange ?? (s.cashReceived - net);
  final refund = s.cashChange == null ? 0 : s.cashReceived - change - net;
  return (received: s.cashReceived, change: change, refund: refund < 0 ? 0 : refund, net: net);
}

/// 日結「取消 N 張」：沒收錢就取消的（照取消那天；舊資料庫照舊用取消數 − 退款數）
int posDayCancelled(PosDaySummary s) {
  final n = s.cancelUnpaid ?? (s.cancelled - s.refundCount);
  return n < 0 ? 0 : n;
}

/// 這張單的追加單（取消原單時提醒；GPT 第二輪 P1-05）
List<PosOrder> addOnsOf(List<PosOrder> all, String orderId) =>
    [for (final o in all) if (o.parentId == orderId && o.status != 'cancelled') o]
      ..sort((a, b) => a.number.compareTo(b.number));

/// 用取餐號、稱呼、末碼找單
List<PosOrder> searchOrders(List<PosOrder> list, String q) {
  final t = q.trim();
  if (t.isEmpty) return list;
  return [
    for (final o in list)
      if (o.number.toString() == t ||
          (o.guestName ?? '').contains(t) ||
          (o.phoneTail ?? '') == t ||
          (o.tableName ?? '') == t)
        o
  ];
}

const posPayMethods = ['cash', 'mobile', 'card', 'delivery', 'other'];

/// 收款後多久內，收的人自己可以改付款方式（老闆、店長隨時可以；跟資料庫 0363 一樣）
const posPayFixWindow = Duration(minutes: 10);

/// 這張單收錯了、可以改成哪幾種（店裡有開的收款方式，不含現在這一種）；空的＝不能改。
/// [manager] 老闆、店長；[me] 目前登入的人
List<String> posPayFixChoices(PosOrder o, PosSettings s, {required bool manager, String? me, required DateTime now}) {
  if (!o.isPaid || o.status == 'cancelled' || o.refunded > 0) return const []; // 退過其中幾樣的不能改（ops 0368）
  final mine = me != null && o.paidBy == me && o.paidAt != null && now.difference(o.paidAt!) < posPayFixWindow;
  if (!manager && !mine) return const [];
  // 分開付（ops 0368）：分錯了可以重分，一種付的也可以改成分開付
  return [for (final m in s.payMethods) if (m != o.payMethod) m, if (s.hasMoneyTools && o.total > 1) 'split'];
}

String posPayText(String? m) => switch (m) {
      'cash' => '現金',
      'mobile' => '行動支付',
      'card' => '刷卡',
      'delivery' => '外送平台',
      'other' => '其他',
      'split' => '分開付',
      _ => '',
    };

/// 收現金的快捷按鈕：剛好、湊整 100、500、1000（都要夠付、不重複）
List<int> cashQuickAmounts(int total) {
  final out = <int>{total};
  final up100 = ((total + 99) ~/ 100) * 100;
  if (up100 > 0) out.add(up100);
  // 200 元鈔很少人用，不固定列（剛好湊到 200 的照上面進位會有）；位子留給行動支付（操作驗收 2026-12-22）
  for (final v in [100, 500, 1000]) {
    if (v >= total) out.add(v);
  }
  return out.where((v) => v >= total && v > 0).toList()..sort();
}

/// 櫃檯收現金的面額鈕：比應收多的 100、500、1000（湊整百也算），最多 3 個
/// 一定有 1000（客人拿千元鈔很常見；GPT 第二輪 P2-04）：最多 4 個
List<int> cashNotes(int total) {
  final out = [for (final v in cashQuickAmounts(total)) if (v > total) v].take(3).toList();
  if (total < 1000 && !out.contains(1000)) out.add(1000);
  return out;
}

/// 找多少；收的不夠回 null
int? changeFor(int total, int received) =>
    received < total ? null : received - total;

/// 當天的收款彙總（ops 0278 `pos_day_summary`）
class PosDaySummary {
  final DateTime date;
  final int orders;
  final int cancelled;
  final int paid;
  final int paidCount;

  /// 這天收的、扣掉同一天退掉的張數（ops 0361；舊資料庫沒有＝null，照舊用 [paidCount]）
  final int? receivedCount;
  final Map<String, int> byMethod;
  final int refunded;
  final int refundCount;
  final int unpaid;
  final int unpaidCount;
  final int cashReceived;

  /// 真的找出去的錢（ops 0302；舊資料庫沒有＝null，畫面照舊用「收進來 − 現金淨收」）
  final int? cashChange;

  /// 沒收錢就取消的張數，照取消那天算（ops 0302；舊資料庫沒有＝null）
  final int? cancelUnpaid;
  final List<PosCategoryAmount> byCategory;

  /// 打折、招待（已收、沒退款的單；ops 0344）
  final int discount;
  final int discountCount;

  /// 分開付先收了多少、哪一種（ops 0387）：單還沒收滿，不在 [paid] 裡，但現金已經在抽屜裡了
  final Map<String, int> partPaid;
  const PosDaySummary({
    required this.date,
    this.orders = 0,
    this.cancelled = 0,
    this.paid = 0,
    this.paidCount = 0,
    this.receivedCount,
    this.byMethod = const {},
    this.refunded = 0,
    this.refundCount = 0,
    this.unpaid = 0,
    this.unpaidCount = 0,
    this.cashReceived = 0,
    this.cashChange,
    this.cancelUnpaid,
    this.byCategory = const [],
    this.discount = 0,
    this.discountCount = 0,
    this.partPaid = const {},
  });

  factory PosDaySummary.fromJson(DateTime date, Map<String, dynamic> j) =>
      PosDaySummary(
        date: date,
        orders: (j['orders'] as num?)?.toInt() ?? 0,
        cancelled: (j['cancelled'] as num?)?.toInt() ?? 0,
        paid: (j['paid'] as num?)?.toInt() ?? 0,
        paidCount: (j['paid_count'] as num?)?.toInt() ?? 0,
        receivedCount: (j['received_count'] as num?)?.toInt(),
        byMethod: {
          for (final e in ((j['by_method'] as Map?) ?? const {}).entries)
            e.key as String: (e.value as num).toInt()
        },
        refunded: (j['refunded'] as num?)?.toInt() ?? 0,
        refundCount: (j['refund_count'] as num?)?.toInt() ?? 0,
        unpaid: (j['unpaid'] as num?)?.toInt() ?? 0,
        unpaidCount: (j['unpaid_count'] as num?)?.toInt() ?? 0,
        cashReceived: (j['cash_received'] as num?)?.toInt() ?? 0,
        cashChange: (j['cash_change'] as num?)?.toInt(),
        cancelUnpaid: (j['cancel_unpaid'] as num?)?.toInt(),
        discount: (j['discount'] as num?)?.toInt() ?? 0,
        discountCount: (j['discount_count'] as num?)?.toInt() ?? 0,
        partPaid: {
          for (final e in ((j['part_paid'] as Map?) ?? const {}).entries) e.key as String: (e.value as num).toInt()
        },
        byCategory: [
          for (final x in (j['by_category'] as List? ?? const []))
            PosCategoryAmount(
              categoryId: (x as Map)['category'] as String?,
              name: x['name'] as String? ?? '未分類',
              revenueLineId: x['revenue_line'] as String?,
              amount: (x['amount'] as num).toInt(),
            )
        ],
      );
}

/// 銷售分析（ops 0285 pos_sales_report）：只算收到錢的單（照收款那天；退款的不算）
class PosSalesItem {
  final String? itemId;
  final String name;

  /// 單點的份數、金額
  final int qty;
  final int amount;

  /// 在套餐裡被選到的份數（例如套餐換奶茶算奶茶一份；金額算在套餐上）
  final int comboQty;
  const PosSalesItem({this.itemId, required this.name, this.qty = 0, this.amount = 0, this.comboQty = 0});
  int get totalQty => qty + comboQty;
}

class PosSalesOption {
  final String group;
  final String name;
  final int qty;
  const PosSalesOption({required this.group, required this.name, required this.qty});
}

class PosSalesHour {
  final int hour;
  final int orders;
  final int amount;
  const PosSalesHour({required this.hour, required this.orders, required this.amount});
}

class PosSalesReport {
  final DateTime from;
  final DateTime to;
  final int orders;
  final int amount;
  final int qty;
  final List<PosSalesItem> items;
  final List<PosSalesOption> options;
  final List<PosSalesHour> hours;

  /// 一共折掉多少、幾張（ops 0344；[amount] 已經是折扣後的）
  final int discount;
  final int discountOrders;
  const PosSalesReport({
    required this.from,
    required this.to,
    this.orders = 0,
    this.amount = 0,
    this.qty = 0,
    this.items = const [],
    this.options = const [],
    this.hours = const [],
    this.discount = 0,
    this.discountOrders = 0,
  });

  factory PosSalesReport.fromJson(DateTime from, DateTime to, Map<String, dynamic> j) => PosSalesReport(
        from: from,
        to: to,
        orders: (j['orders'] as num?)?.toInt() ?? 0,
        amount: (j['amount'] as num?)?.toInt() ?? 0,
        qty: (j['qty'] as num?)?.toInt() ?? 0,
        discount: (j['discount'] as num?)?.toInt() ?? 0,
        discountOrders: (j['discount_orders'] as num?)?.toInt() ?? 0,
        items: [
          for (final x in (j['items'] as List? ?? const []))
            PosSalesItem(
              itemId: (x as Map)['item'] as String?,
              name: x['name'] as String? ?? '',
              qty: (x['qty'] as num?)?.toInt() ?? 0,
              amount: (x['amount'] as num?)?.toInt() ?? 0,
              comboQty: (x['combo_qty'] as num?)?.toInt() ?? 0,
            )
        ],
        options: [
          for (final x in (j['options'] as List? ?? const []))
            PosSalesOption(
                group: (x as Map)['group'] as String? ?? '', name: x['name'] as String? ?? '', qty: (x['qty'] as num?)?.toInt() ?? 0)
        ],
        hours: [
          for (final x in (j['hours'] as List? ?? const []))
            PosSalesHour(
                hour: ((x as Map)['hour'] as num).toInt(),
                orders: (x['orders'] as num?)?.toInt() ?? 0,
                amount: (x['amount'] as num?)?.toInt() ?? 0)
        ]..sort((a, b) => a.hour.compareTo(b.hour)),
      );

  bool get isEmpty => orders == 0;

  /// 單數最多的那個小時（一樣多取金額多的）
  PosSalesHour? get busiest => hours.isEmpty
      ? null
      : hours.reduce((a, b) => b.orders > a.orders || (b.orders == a.orders && b.amount > a.amount) ? b : a);

  /// 平均一張多少（四捨五入）
  int get average => orders == 0 ? 0 : (amount / orders).round();
}

enum PosSalesRange { today, week, month }

/// 銷售分析的範圍（ops 0285）：第一天、最後一天。[anchor]＝看哪一段（不給就是現在這一段；第 6 批可以往前看，測試報告 E-27）：
/// 一天＝那天、7 天＝到那天為止、一個月＝那天的那個月；都不會超過今天的營業日
(DateTime, DateTime) posSalesRange(PosSalesRange r, DateTime today, {DateTime? anchor}) {
  DateTime day(DateTime x) => DateTime(x.year, x.month, x.day);
  final t = day(today), a = anchor == null || day(anchor).isAfter(t) ? t : day(anchor);
  final monthEnd = DateTime(a.year, a.month + 1, 0);
  return switch (r) {
    PosSalesRange.today => (a, a),
    PosSalesRange.week => (DateTime(a.year, a.month, a.day - 6), a),
    PosSalesRange.month => (DateTime(a.year, a.month), monthEnd.isAfter(t) ? t : monthEnd),
  };
}

/// 往前一段（[by] −1）、往後一段（1）要看的那天
DateTime posSalesStep(PosSalesRange r, DateTime anchor, int by) => switch (r) {
      PosSalesRange.today => DateTime(anchor.year, anchor.month, anchor.day + by),
      PosSalesRange.week => DateTime(anchor.year, anchor.month, anchor.day + 7 * by),
      PosSalesRange.month => DateTime(anchor.year, anchor.month + by),
    };

/// 銷售分析：從訂單算（示範版用；跟 ops pos_sales_report 同一套規則：收到錢、沒退款、收款那天在範圍裡）
/// [most]＝排行最多列幾樣（匯出時全部列）
PosSalesReport posSalesReportFrom(List<PosOrder> all, DateTime from, DateTime to, {DateTime Function(PosOrder o)? paidDay, int most = 60}) {
  DateTime d(DateTime x) => DateTime(x.year, x.month, x.day);
  final f = d(from), t = d(to);
  final orders = [
    for (final o in all)
      if (o.payStatus == 'paid' && o.status != 'cancelled')
        if ((paidDay?.call(o) ?? o.bizDate) case final day when !d(day).isBefore(f) && !d(day).isAfter(t)) o
  ];
  final alone = <String, (String?, String, int, int)>{};
  final combo = <String, (String, int)>{};
  final opts = <String, (String, String, int)>{};
  final hours = <int, (int, int)>{};
  var qty = 0;
  for (final o in orders) {
    final h = toTaipei(o.createdAt).hour;
    final ho = hours[h] ?? (0, 0);
    hours[h] = (ho.$1 + 1, ho.$2 + o.kept);
    for (final l in o.lines) {
      if (l.leftQty <= 0) continue; // 退掉的不算（ops 0368）
      qty += l.leftQty;
      final k = l.itemId ?? 'n:${l.name}';
      final a = alone[k] ?? (l.itemId, l.name, 0, 0);
      alone[k] = (a.$1, a.$2, a.$3 + l.leftQty, a.$4 + l.net - l.refundAmount);
      for (final x in l.options) {
        final item = x['item'] as String?;
        if (item != null) {
          final c = combo[item] ?? ((x['name'] as String?) ?? '', 0);
          combo[item] = (c.$1, c.$2 + l.leftQty);
        } else {
          final key = '${x['group']}|${x['name']}';
          final c = opts[key] ?? ((x['group'] as String?) ?? '', (x['name'] as String?) ?? '', 0);
          opts[key] = (c.$1, c.$2, c.$3 + l.leftQty);
        }
      }
    }
  }
  final items = <PosSalesItem>[
    for (final e in alone.entries)
      PosSalesItem(itemId: e.value.$1, name: e.value.$2, qty: e.value.$3, amount: e.value.$4, comboQty: combo[e.key]?.$2 ?? 0),
    for (final e in combo.entries)
      if (!alone.containsKey(e.key)) PosSalesItem(itemId: e.key, name: e.value.$1, comboQty: e.value.$2),
  ]..sort((a, b) => b.totalQty != a.totalQty ? b.totalQty.compareTo(a.totalQty) : b.amount.compareTo(a.amount));
  return PosSalesReport(
    from: f,
    to: t,
    orders: orders.length,
    amount: orders.fold(0, (s, o) => s + o.kept),
    qty: qty,
    discount: orders.fold(0, (s, o) => s + o.discount),
    discountOrders: orders.where((o) => o.discount > 0).length,
    items: items.take(most).toList(),
    options: ([for (final v in opts.values) PosSalesOption(group: v.$1, name: v.$2, qty: v.$3)]
          ..sort((a, b) => b.qty.compareTo(a.qty)))
        .take(40)
        .toList(),
    hours: [for (final e in hours.entries) PosSalesHour(hour: e.key, orders: e.value.$1, amount: e.value.$2)]
      ..sort((a, b) => a.hour.compareTo(b.hour)),
  );
}

class PosCategoryAmount {
  final String? categoryId;
  final String name;
  final String? revenueLineId;
  final int amount;
  const PosCategoryAmount(
      {this.categoryId,
      required this.name,
      this.revenueLineId,
      required this.amount});
}

/// 改單：把已送出的一行換回草稿（品項被刪掉的回 null，改單時要重點）
PosDraftLine? draftFromLine(PosOrderLine l) {
  if (l.custom) return PosDraftLine.custom(name: l.name, unitPrice: l.unitPrice, qty: l.qty, note: l.note);
  if (l.itemId == null) return null;
  return PosDraftLine(
    itemId: l.itemId!,
    name: l.name,
    unitPrice: l.unitPrice,
    qty: l.qty,
    optionIds: [for (final o in l.options) if (o['id'] is String) o['id'] as String],
    optionNames: [for (final o in l.options) '${o['name']}'],
    note: l.note,
  );
}



/// 桌子（客人掃桌上的 QR 點餐，ops 0274）
class PosTable {
  final String id;
  final String name;
  final String tableKey;
  final int sortOrder;
  final bool active;
  const PosTable({required this.id, required this.name, required this.tableKey, this.sortOrder = 0, this.active = true});
  factory PosTable.fromRow(Map<String, dynamic> r) => PosTable(
        id: r['id'] as String,
        name: r['name'] as String,
        tableKey: r['table_key'] as String,
        sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
        active: r['active'] as bool? ?? true,
      );
}

/// 一次加一排桌子：開頭＋從幾號到幾號（A、1～6 → A1～A6）；已經有的跳過，一次最多 30 張
List<String> posTableBatch(String prefix, int from, int to, Iterable<String> taken) {
  if (to < from || to - from >= 30) return const [];
  final have = {for (final t in taken) t.trim()};
  return [
    for (var i = from; i <= to; i++)
      if (!have.contains('${prefix.trim()}$i')) '${prefix.trim()}$i'
  ];
}

/// 客人點餐頁的網址：帶桌子＝那張桌的 QR（內用）；不帶＝外帶網址（客人自己選內用、外帶）
String posOrderUrl(String publicKey, {String? tableKey}) {
  final base = AppConfig.demo ? '${Uri.base.resolve('order/')}' : AppConfig.orderBase;
  return '$base?k=${Uri.encodeQueryComponent(publicKey)}${tableKey == null ? '' : '&t=${Uri.encodeQueryComponent(tableKey)}'}';
}

/// 餐點照片的網址（ops 0285 pos-images 公開檔案區；示範版是 data URL）
String? posImageUrl(String? path) {
  if (path == null || path.isEmpty) return null;
  if (path.startsWith('data:image/')) return path;
  if (!RegExp(r'^[0-9a-f-]{36}/item-[a-z0-9]{6,40}\.(png|jpe?g|webp)$').hasMatch(path)) return null;
  return '${AppConfig.supabaseUrl}/storage/v1/object/public/pos-images/$path';
}

/// 做成套餐（ops 0285）：選的飲料照單點價錢差多少加價（最便宜的 +0）
Map<String, int> posComboDeltas(List<PosItem> drinks) {
  if (drinks.isEmpty) return const {};
  final low = drinks.map((d) => d.price).reduce((a, b) => a < b ? a : b);
  return {for (final d in drinks) d.id: d.price - low};
}

/// 套餐的選項群組名字：「套餐飲料」（小點是「套餐小點」），已經有同名的就加數字
String posComboGroupName(List<PosOptionGroup> groups, [String title = '套餐飲料']) {
  final names = {for (final g in groups) g.name};
  if (!names.contains(title)) return title;
  for (var i = 2;; i++) {
    if (!names.contains('$title $i')) return '$title $i';
  }
}

/// 已經有一組一模一樣的套餐飲料（連到同樣的餐點、加價一樣、一定選一個、每次都會問）就沿用，不重複建。
/// 不會問的那種（先幫忙選好第一杯）不能沿用，不然新套餐又會忘了問（Codex P2）
PosOptionGroup? posComboSameGroup(List<PosOptionGroup> groups, Map<String, int> deltas) => groups
    .where((g) =>
        g.active &&
        g.mustAsk &&
        g.min == 1 &&
        g.max == 1 &&
        g.options.length == deltas.length &&
        g.options.every((o) => o.active && o.itemId != null && deltas[o.itemId] == o.priceDelta))
    .firstOrNull;

/// 取餐叫號螢幕的網址（ops 0285）：店裡另一台平板或電視打開，不用登入
String posCallUrl(String publicKey) {
  final base = AppConfig.demo ? '${Uri.base.resolve('call/')}' : AppConfig.callBase;
  return '$base?k=${Uri.encodeQueryComponent(publicKey)}';
}

/// 只抓有變動的單（老闆 2026-12-16：每 10 秒全部重抓流量太大）：從上次看到最新的那張再往前 10 秒開始問，
/// 慢一點寫好的單也不會漏；null＝還沒有任何一張有時間，要整批重抓
DateTime? posDeltaSince(List<PosOrder> list) {
  DateTime? max;
  for (final o in list) {
    final u = o.updatedAt;
    if (u != null && (max == null || u.isAfter(max))) max = u;
  }
  return max?.subtract(const Duration(seconds: 10));
}

/// 把有變動的單換進清單：同一張換新的；留下還沒結束的、今天的、今天收款或退款的；照建立時間排
List<PosOrder> mergePosOrders(List<PosOrder> old, List<PosOrder> changed, DateTime bizToday) {
  final byId = {for (final o in old) o.id: o};
  for (final o in changed) {
    final had = byId[o.id];
    if (had?.updatedAt != null && o.updatedAt != null && o.updatedAt!.isBefore(had!.updatedAt!)) continue;
    byId[o.id] = o;
  }
  bool today(DateTime? d) => d != null && d.year == bizToday.year && d.month == bizToday.month && d.day == bizToday.day;
  return [
    for (final o in byId.values)
      if (o.isOpen || today(o.bizDate) || today(o.paidBizDate) || today(o.refundBizDate)) o
  ]..sort((a, b) {
      final c = a.createdAt.compareTo(b.createdAt);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
}
