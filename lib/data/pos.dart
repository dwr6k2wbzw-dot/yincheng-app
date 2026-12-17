// 早餐店、小吃店的點單（ops 0274 第一週資料庫、0278 第二週；老闆 2026-12-16）。
// 早餐店、小吃店不用訂位，下方分頁原本的「訂位」換成「點單」（`store_order_mode` 回 pos）；
// 設過線上訂位的舊店照舊顯示訂位。價錢一律伺服器算，App 只拿來顯示。
library;

import '../config.dart';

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
  const PosOption({
    required this.id,
    required this.groupId,
    required this.name,
    this.priceDelta = 0,
    this.sortOrder = 0,
    this.active = true,
    this.soldOut = false,
  });

  factory PosOption.fromRow(Map<String, dynamic> r) => PosOption(
        id: r['id'] as String,
        groupId: r['group_id'] as String,
        name: r['name'] as String,
        priceDelta: (r['price_delta'] as num?)?.toInt() ?? 0,
        sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
        active: r['active'] as bool? ?? true,
        soldOut: r['sold_out'] as bool? ?? false,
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
  const PosOptionGroup({
    required this.id,
    required this.name,
    this.min = 0,
    this.max = 1,
    this.sortOrder = 0,
    this.active = true,
    this.options = const [],
  });

  List<PosOption> get liveOptions => [
        for (final o in options)
          if (o.active) o
      ];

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
      );

  PosItem copyWith({bool? soldOut}) => PosItem(
        id: id,
        categoryId: categoryId,
        name: name,
        price: price,
        sortOrder: sortOrder,
        active: active,
        soldOut: soldOut ?? this.soldOut,
        groupIds: groupIds,
        featured: featured,
        featuredSort: featuredSort,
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
      );
}

/// 開店範本（ops 0278 `pos_menu_template`）：代號、名稱、說明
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
  List<PosOptionGroup> groupsOf(PosItem item) => [
        for (final id in item.groupIds)
          if (group(id) case final g? when g.active) g
      ];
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

  int get total => unitPrice * qty;

  /// 同一個品項、同樣的選項和備註＝同一行（再點一次就 +1）
  bool sameAs(PosDraftLine o) =>
      itemId == o.itemId && note == o.note && _sameSet(optionIds, o.optionIds);

  PosDraftLine withQty(int q) => PosDraftLine(
      itemId: itemId,
      name: name,
      unitPrice: unitPrice,
      qty: q,
      optionIds: optionIds,
      optionNames: optionNames,
      note: note);

  Map<String, dynamic> toJson() => {
        'item': itemId,
        'qty': qty,
        'options': optionIds,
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
        if (menu.items.where((i) => i.id == l.itemId && i.active).firstOrNull case final it?)
          () {
            final opts = [
              for (final g in menu.groupsOf(it))
                for (final o in g.options)
                  if (l.optionIds.contains(o.id)) o
            ];
            return PosDraftLine(
              itemId: it.id,
              name: it.name,
              unitPrice: it.price + opts.fold<int>(0, (s, o) => s + o.priceDelta),
              qty: l.qty,
              optionIds: [for (final o in opts) o.id],
              optionNames: [for (final o in opts) o.name],
              note: l.note,
            );
          }()
    ];

/// 按一下餐點：直接加一份（不跳選項框；必選一個的先選第一個還有貨的）。
/// 上一行是同一個餐點、選項一樣（還沒改過）就 +1。回新的清單和「正在看」的那一行。
({List<PosDraftLine> lines, int index}) tapAddLine(
    List<PosDraftLine> lines, PosItem it, List<PosOptionGroup> groups) {
  final picked = <PosOption>[
    for (final g in groups)
      if (g.min > 0) ...g.liveOptions.where((o) => !o.soldOut).take(g.min)
  ];
  final add = PosDraftLine(
    itemId: it.id,
    name: it.name,
    unitPrice: it.price + picked.fold<int>(0, (s, o) => s + o.priceDelta),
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
/// 這一行有好幾份：拆一份出來改（兩份蛋餅一份不要醬，不會兩份都變不要醬）。回新的清單和改到的那一行。
({List<PosDraftLine> lines, int index}) toggleLineOption(List<PosDraftLine> lines, int index, PosItem it,
    List<PosOptionGroup> groups, PosOptionGroup group, PosOption option) {
  if (index < 0 || index >= lines.length || option.soldOut) return (lines: lines, index: index);
  final l = lines[index];
  final ids = [...l.optionIds];
  final inGroup = ids.where((id) => group.options.any((o) => o.id == id)).toList();
  if (ids.contains(option.id)) {
    if (inGroup.length <= group.min) return (lines: lines, index: index);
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
    unitPrice: it.price + opts.fold<int>(0, (s, o) => s + o.priceDelta),
    qty: 1,
    optionIds: [for (final o in opts) o.id],
    optionNames: [for (final o in opts) o.name],
    note: l.note,
  );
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
  final bool done;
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
  });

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
      );

  String get optionText => [for (final o in options) o['name']].join('、');
}

/// 一張單
class PosOrder {
  final String id;
  final DateTime bizDate;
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

  /// 櫃檯送出時的訂單代號（結帳沒回應時，用它查這張單到底成立了沒）
  final String? clientKey;

  /// 電話預訂：客人幾點來拿（出單照這個排、卡片寫「09:15 取」）
  final DateTime? pickupAt;
  const PosOrder({
    required this.id,
    required this.bizDate,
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
    this.clientKey,
    this.pickupAt,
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
      clientKey: r['client_key'] as String?,
      pickupAt: ts('pickup_at'),
    );
  }

  bool get isOpen => status == 'pending' || status == 'open';
  bool get isPaid => payStatus == 'paid';
  bool get isUnpaid => payStatus == 'unpaid' && isOpen;

  /// 已經出餐、還沒收錢：最容易漏收，卡片要醒目
  bool get servedUnpaid => isUnpaid && makeStatus == 'served';

  /// 還能改單（還沒付款、還沒出餐）
  bool get editable =>
      isOpen && payStatus == 'unpaid' && makeStatus != 'served';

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
    final kind = source == 'phone' ? '電話' : '外帶';
    return who.isEmpty ? kind : '$kind・$who';
  }

  String get sourceText =>
      switch (source) { 'qr' => '掃碼', 'phone' => '電話', _ => '櫃檯' };

  /// 付款那一格：已取消的不寫「還沒收錢」（GPT 第二輪 P1-08）
  String get payText => switch (payStatus) {
        'paid' => '已收 ${posPayText(payMethod)}',
        'refunded' => '已退款',
        _ when status == 'cancelled' => '已取消・不用收',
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

  /// 幾分鐘前下的單
  int minutesSince(DateTime now) => now.difference(createdAt).inMinutes;
}

/// 出單：進行中（還沒完成，含掃碼要接的）、待收款（還沒收錢）、今天
enum PosBoardTab { active, unpaid, today }

extension PosBoardTabText on PosBoardTab {
  String get label => switch (this) {
        PosBoardTab.active => '進行中',
        PosBoardTab.unpaid => '待收款',
        PosBoardTab.today => '今天',
      };
}

/// 掃碼進來、還沒接的單
List<PosOrder> pendingOrders(List<PosOrder> all) =>
    [for (final o in all) if (o.status == 'pending') o]..sort((a, b) => a.createdAt.compareTo(b.createdAt));

/// 這一格要列哪幾張（進行中、待收款舊的在前：先來的先做；今天新的在前）
List<PosOrder> boardOrders(
    List<PosOrder> all, PosBoardTab tab, DateTime bizToday) {
  bool sameDay(DateTime d) =>
      d.year == bizToday.year &&
      d.month == bizToday.month &&
      d.day == bizToday.day;
  final list = [
    for (final o in all)
      if (switch (tab) {
        PosBoardTab.active => o.isOpen && o.makeStatus != 'served',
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
String posPickupText(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final days = DateTime(t.year, t.month, t.day).difference(DateTime(n.year, n.month, n.day)).inDays;
  // 不是今天的寫清楚（自訂時間選到已經過了的＝明天；GPT 第四輪 P1-4）
  final day = days == 1 ? '明天 ' : (days > 1 ? '${t.month}/${t.day} ' : '');
  return '$day${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} 取';
}

/// 幾分鐘後、對齊到 5 分鐘（09:12 的 10 分鐘後＝09:25，好記）
DateTime posPickupAfter(DateTime now, int minutes) {
  final t = now.add(Duration(minutes: minutes));
  final up = (5 - t.minute % 5) % 5;
  return DateTime(t.year, t.month, t.day, t.hour, t.minute + up);
}

/// 今天收了多少（已收的、沒退款的）：櫃檯右上角「今日 \$534」
int todayPaidTotal(List<PosOrder> all, DateTime bizToday) => [
      for (final o in all)
        if (o.isPaid &&
            o.bizDate.year == bizToday.year &&
            o.bizDate.month == bizToday.month &&
            o.bizDate.day == bizToday.day)
          o.total
    ].fold(0, (s, v) => s + v);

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
String posPayText(String? m) => switch (m) {
      'cash' => '現金',
      'mobile' => '行動支付',
      'card' => '刷卡',
      'delivery' => '外送平台',
      'other' => '其他',
      _ => '',
    };

/// 收現金的快捷按鈕：剛好、湊整 100、500、1000（都要夠付、不重複）
List<int> cashQuickAmounts(int total) {
  final out = <int>{total};
  final up100 = ((total + 99) ~/ 100) * 100;
  if (up100 > 0) out.add(up100);
  for (final v in [100, 200, 500, 1000]) {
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
  final Map<String, int> byMethod;
  final int refunded;
  final int refundCount;
  final int unpaid;
  final int unpaidCount;
  final int cashReceived;
  final List<PosCategoryAmount> byCategory;
  const PosDaySummary({
    required this.date,
    this.orders = 0,
    this.cancelled = 0,
    this.paid = 0,
    this.paidCount = 0,
    this.byMethod = const {},
    this.refunded = 0,
    this.refundCount = 0,
    this.unpaid = 0,
    this.unpaidCount = 0,
    this.cashReceived = 0,
    this.byCategory = const [],
  });

  factory PosDaySummary.fromJson(DateTime date, Map<String, dynamic> j) =>
      PosDaySummary(
        date: date,
        orders: (j['orders'] as num?)?.toInt() ?? 0,
        cancelled: (j['cancelled'] as num?)?.toInt() ?? 0,
        paid: (j['paid'] as num?)?.toInt() ?? 0,
        paidCount: (j['paid_count'] as num?)?.toInt() ?? 0,
        byMethod: {
          for (final e in ((j['by_method'] as Map?) ?? const {}).entries)
            e.key as String: (e.value as num).toInt()
        },
        refunded: (j['refunded'] as num?)?.toInt() ?? 0,
        refundCount: (j['refund_count'] as num?)?.toInt() ?? 0,
        unpaid: (j['unpaid'] as num?)?.toInt() ?? 0,
        unpaidCount: (j['unpaid_count'] as num?)?.toInt() ?? 0,
        cashReceived: (j['cash_received'] as num?)?.toInt() ?? 0,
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

/// 把有變動的單換進清單：同一張換新的；留下還沒結束的和今天的；照建立時間排
List<PosOrder> mergePosOrders(List<PosOrder> old, List<PosOrder> changed, DateTime bizToday) {
  final byId = {for (final o in old) o.id: o};
  for (final o in changed) {
    final had = byId[o.id];
    if (had?.updatedAt != null && o.updatedAt != null && o.updatedAt!.isBefore(had!.updatedAt!)) continue;
    byId[o.id] = o;
  }
  final day = DateTime(bizToday.year, bizToday.month, bizToday.day);
  return [
    for (final o in byId.values)
      if (o.isOpen || DateTime(o.bizDate.year, o.bizDate.month, o.bizDate.day) == day) o
  ]..sort((a, b) {
      final c = a.createdAt.compareTo(b.createdAt);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
}
