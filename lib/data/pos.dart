// 早餐店、小吃店的點單（ops 0274 第一週資料庫、0275 第二週；老闆 2026-12-16）。
// 早餐店、小吃店不用訂位，下方分頁原本的「訂位」換成「點單」（`store_order_mode` 回 pos）；
// 設過線上訂位的舊店照舊顯示訂位。價錢一律伺服器算，App 只拿來顯示。
library;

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

  /// 「必選 1 個」「最多 2 個」「可不選」
  String get ruleText {
    if (min > 0 && min == max) return '必選 $min 個';
    if (min > 0) return '至少 $min 個、最多 $max 個';
    return max == 1 ? '可不選、最多 1 個' : '可不選、最多 $max 個';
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
  const PosItem({
    required this.id,
    this.categoryId,
    required this.name,
    required this.price,
    this.sortOrder = 0,
    this.active = true,
    this.soldOut = false,
    this.groupIds = const [],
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
  const PosSettings({
    this.enabled = false,
    this.publicKey = '',
    this.acceptOnline = false,
    this.requireConfirm = true,
    this.pausedUntil,
    this.maxOpenOrders = 40,
    this.maxItems = 30,
    this.burstLimit = 30,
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
    );
  }

  bool pausedAt(DateTime now) =>
      pausedUntil != null && pausedUntil!.isAfter(now);
}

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

  /// 卡片上狀態那一格
  String get stateText {
    if (status == 'cancelled') return payStatus == 'refunded' ? '已退款' : '已取消';
    if (status == 'closed') return '完成';
    if (status == 'pending') return '等你接單';
    return switch (makeStatus) {
      'doing' => '製作中',
      'done' => '做好了，等取餐',
      'served' => '已出餐',
      _ => '還沒開始做'
    };
  }

  /// 幾分鐘前下的單
  int minutesSince(DateTime now) => now.difference(createdAt).inMinutes;
}

/// 看板的四格
enum PosBoardTab { fresh, making, ready, unpaid, today }

extension PosBoardTabText on PosBoardTab {
  String get label => switch (this) {
        PosBoardTab.fresh => '新單',
        PosBoardTab.making => '製作中',
        PosBoardTab.ready => '待取餐',
        PosBoardTab.unpaid => '待收款',
        PosBoardTab.today => '今天全部',
      };
}

/// 這一格要列哪幾張（新到舊或舊到新：看板舊的在前，先來的先做）
List<PosOrder> boardOrders(
    List<PosOrder> all, PosBoardTab tab, DateTime bizToday) {
  bool sameDay(DateTime d) =>
      d.year == bizToday.year &&
      d.month == bizToday.month &&
      d.day == bizToday.day;
  final list = [
    for (final o in all)
      if (switch (tab) {
        PosBoardTab.fresh => o.status == 'pending',
        PosBoardTab.making => o.status == 'open' &&
            (o.makeStatus == 'todo' || o.makeStatus == 'doing'),
        PosBoardTab.ready => o.status == 'open' && o.makeStatus == 'done',
        PosBoardTab.unpaid => o.isUnpaid,
        PosBoardTab.today => sameDay(o.bizDate),
      })
        o
  ];
  if (tab == PosBoardTab.today) {
    list.sort((a, b) => b.number.compareTo(a.number));
  } else {
    list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }
  return list;
}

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

/// 找多少；收的不夠回 null
int? changeFor(int total, int received) =>
    received < total ? null : received - total;

/// 當天的收款彙總（ops 0275 `pos_day_summary`）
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

/// 帶入每日營收：收款方式、營收分類各放多少（{營收分類或收款方式的 id: 金額}）＋沒對上的提醒
/// 收款：現金→「現金」那一格（沒有就第一個一般收款）、行動支付→名字有「行動」的（沒有就第一個刷卡類）、
/// 刷卡→名字有「刷卡」「信用」的（沒有就第一個刷卡類）、外送平台→外送那一格、其他→現金那一格。
/// 分類：點單分類設了算進哪個營收分類就照設的；沒設的找同名的，再沒有就放第一個餐點類（沒有就第一個）。
({Map<String, double> lines, List<String> notes}) posRevenueLines(PosDaySummary s, List<RevenueLineRef> pay, List<RevenueLineRef> sale) {
  final out = <String, double>{};
  final notes = <String>[];
  RevenueLineRef? find(Iterable<RevenueLineRef> xs, bool Function(RevenueLineRef) f) => xs.where(f).firstOrNull;
  final cashLine = find(pay, (l) => l.name == '現金') ?? find(pay, (l) => l.bucket == 'cash');
  for (final e in s.byMethod.entries) {
    final l = switch (e.key) {
      'cash' || 'other' => cashLine,
      'mobile' => find(pay, (l) => l.name.contains('行動')) ?? find(pay, (l) => l.bucket == 'card'),
      'card' => find(pay, (l) => l.name.contains('刷卡') || l.name.contains('信用')) ?? find(pay, (l) => l.bucket == 'card'),
      'delivery' => find(pay, (l) => l.bucket == 'delivery'),
      _ => cashLine,
    } ?? cashLine;
    if (l == null) {
      notes.add('${posPayText(e.key)} ${e.value} 元沒有對應的收款方式');
      continue;
    }
    out[l.id] = (out[l.id] ?? 0) + e.value;
  }
  for (final c in s.byCategory) {
    final l = (c.revenueLineId == null ? null : find(sale, (l) => l.id == c.revenueLineId)) ??
        find(sale, (l) => l.name == c.name) ??
        find(sale, (l) => l.bucket == 'food') ??
        (sale.isEmpty ? null : sale.first);
    if (l == null) {
      notes.add('「${c.name}」${c.amount} 元沒有對應的營收分類');
      continue;
    }
    if (c.revenueLineId == null && l.name != c.name) notes.add('「${c.name}」還沒設定算進哪個營收分類，先算進「${l.name}」');
    out[l.id] = (out[l.id] ?? 0) + c.amount;
  }
  return (lines: out, notes: notes);
}

/// 點單會寫到的營收格子：每一種收款方式、菜單上每一個分類（含沒分類的）可能對到的格子。
/// 再帶入一次時，這些格子先歸零再填（退款後某種收款整天變 0，舊數字才不會留著；Codex P1），其他格照舊。
Set<String> posManagedLineIds(List<PosCategory> categories, List<RevenueLineRef> pay, List<RevenueLineRef> sale) {
  final all = PosDaySummary(
    date: DateTime(2000),
    byMethod: {for (final m in posPayMethods) m: 1},
    byCategory: [
      for (final c in categories) PosCategoryAmount(categoryId: c.id, name: c.name, revenueLineId: c.revenueLineId, amount: 1),
      const PosCategoryAmount(name: '\u0000', amount: 1), // 沒分類、分類找不到同名的，會落在哪一格
    ],
  );
  return posRevenueLines(all, pay, sale).lines.keys.toSet();
}

/// 帶入營收用的收款方式／營收分類（只要 id、名字、算在哪一格）
class RevenueLineRef {
  final String id;
  final String name;
  final String bucket;
  const RevenueLineRef(this.id, this.name, this.bucket);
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
