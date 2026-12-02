/// 每家店自己的收款方式、營收分類（ops 0183，公版試用報告第二批）。
///
/// 公版的店建店時照店型帶入（酒吧：現金、信用卡、行動支付、訂金／酒水、餐食；咖啡廳：…／飲品、甜點、輕食、零售），
/// 老闆可以改名、新增、停用、排順序。每一個都要說算在哪一格：
///   收款方式：cash 一般收款／card 算刷卡手續費（刷卡手續費＝刷卡類合計 × 費率）
///   營收分類：drink 飲料那一組成本率／food 餐點那一組成本率／other 不算成本率
/// 資料庫照「算在哪一格」把每天的金額加總寫回原本的固定欄位（cash、credit_card、drinks_revenue、food_revenue、
/// other_revenue），所以成本率、損益、薪資預估的算法都不用改。
///
/// 隱城、小城外（照日報表）沒有這些，畫面照原本的固定欄位。
library;

import 'dart:ui' show Color;

/// 一個收款方式（pay）或營收分類（sale）
class RevenueLine {
  final String id;
  final String kind; // pay／sale
  final String name;

  /// pay：cash 一般收款／card 算刷卡手續費；sale：drink 飲料組／food 餐點組／other 不算成本率
  final String bucket;
  final int sortOrder;
  final bool active;
  const RevenueLine({
    required this.id,
    required this.kind,
    required this.name,
    required this.bucket,
    this.sortOrder = 0,
    this.active = true,
  });

  bool get isPay => kind == 'pay';

  factory RevenueLine.fromRow(Map<String, dynamic> r) => RevenueLine(
    id: r['id'] as String,
    kind: r['kind'] as String,
    name: r['name'] as String,
    bucket: r['bucket'] as String,
    sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
    active: r['active'] as bool? ?? true,
  );

  Map<String, dynamic> toRow() => {
    'id': id,
    'kind': kind,
    'name': name,
    'bucket': bucket,
    'sort_order': sortOrder,
    'active': active,
  };

  RevenueLine copyWith({String? name, String? bucket, bool? active, int? sortOrder}) => RevenueLine(
    id: id,
    kind: kind,
    name: name ?? this.name,
    bucket: bucket ?? this.bucket,
    sortOrder: sortOrder ?? this.sortOrder,
    active: active ?? this.active,
  );
}

/// 照「算在哪一格」加總（跟資料庫 0183 的觸發器同一套）
class RevenueBuckets {
  final double cash, card, drink, food, other;
  const RevenueBuckets({this.cash = 0, this.card = 0, this.drink = 0, this.food = 0, this.other = 0});
  double get received => cash + card;
  double get sales => drink + food + other;
}

/// 一家店全部的收款方式、營收分類
class RevenueLineSet {
  final List<RevenueLine> all;
  const RevenueLineSet(this.all);
  static const empty = RevenueLineSet([]);

  /// 這家店用自己的分類（有任何一個收款方式或營收分類）
  bool get inUse => all.isNotEmpty;

  List<RevenueLine> _of(String kind) =>
      [for (final l in all) if (l.kind == kind) l]..sort((a, b) {
        final c = a.sortOrder.compareTo(b.sortOrder);
        return c != 0 ? c : a.name.compareTo(b.name);
      });

  /// 收款方式（照排序，含停用的）
  List<RevenueLine> get pay => _of('pay');

  /// 營收分類（照排序，含停用的）
  List<RevenueLine> get sale => _of('sale');

  RevenueLine? byId(String id) {
    for (final l in all) {
      if (l.id == id) return l;
    }
    return null;
  }

  /// 畫面上要列出來的：使用中的，加上這一天（這個月）已經有金額的停用項目
  List<RevenueLine> shown(String kind, [Map<String, double> amounts = const {}]) => [
    for (final l in _of(kind))
      if (l.active || (amounts[l.id] ?? 0) != 0) l,
  ];

  double _sum(String kind, Map<String, double> a) => [
    for (final e in a.entries)
      if (byId(e.key)?.kind == kind) e.value,
  ].fold<double>(0, (x, y) => x + y);

  /// 收款合計
  double payTotal(Map<String, double> a) => _sum('pay', a);

  /// 營收分類合計（明細合計）
  double saleTotal(Map<String, double> a) => _sum('sale', a);

  RevenueBuckets buckets(Map<String, double> a) {
    double cash = 0, card = 0, drink = 0, food = 0, other = 0;
    for (final e in a.entries) {
      final l = byId(e.key);
      if (l == null || e.value == 0) continue;
      if (l.isPay) {
        if (l.bucket == 'card') {
          card += e.value;
        } else {
          cash += e.value;
        }
      } else if (l.bucket == 'drink') {
        drink += e.value;
      } else if (l.bucket == 'food') {
        food += e.value;
      } else {
        other += e.value;
      }
    }
    return RevenueBuckets(cash: cash, card: card, drink: drink, food: food, other: other);
  }
}

/// 金額表（資料庫的 jsonb {"<id>": 金額}）讀成 Map；不是物件回 null
Map<String, double>? linesFromJson(dynamic raw) {
  if (raw is! Map) return null;
  return {
    for (final e in raw.entries)
      if (e.value is num) '${e.key}': (e.value as num).toDouble(),
  };
}

/// 送給資料庫：0 的不送（資料庫也會拿掉）
Map<String, double> linesToJson(Map<String, double> a) => {
  for (final e in a.entries)
    if (e.value != 0) e.key: e.value,
};

/// 店型（ops 0183 store_features.store_kind）的中文
String storeKindLabel(String? kind) => switch (kind) {
  'bar' => '酒吧',
  'cafe' => '咖啡廳',
  'restaurant' => '餐廳',
  'other' => '其他',
  _ => '',
};

/// 成本率的兩組（飲料那一組、餐點那一組）照店型叫（試用報告 2026-12-02：咖啡廳看到「酒水」很怪）。
/// 沒有店型（隱城、小城外、0183 之前的店）＝酒水／餐食，跟原本一樣
({String drink, String food}) costGroupNames(String? storeKind) => switch (storeKind) {
  'cafe' => (drink: '飲品', food: '餐點'),
  'restaurant' || 'other' => (drink: '飲料', food: '餐點'),
  _ => (drink: '酒水', food: '餐食'),
};

/// 進貨類別「算在哪一類」的名稱（drink／food／other）
Map<String, String> costGroupLabelsFor(String? storeKind) {
  final n = costGroupNames(storeKind);
  return {'drink': n.drink, 'food': n.food, 'other': '雜項'};
}

/// 收款方式算在哪一格（給人看的）
String payBucketLabel(String bucket) => bucket == 'card' ? '算刷卡手續費' : '一般收款';

/// 營收分類算在哪一格（給人看的）
String saleBucketLabel(String bucket, String? storeKind) {
  final n = costGroupNames(storeKind);
  return switch (bucket) {
    'drink' => '成本率算在${n.drink}',
    'food' => '成本率算在${n.food}',
    _ => '不算成本率',
  };
}

/// 店型範本：收款方式、營收分類（跟資料庫 app.revenue_line_template 同一份，示範版用；改要兩邊一起改）。
/// 沒有店型＝酒吧
List<({String kind, String name, String bucket})> revenueLineTemplate(String? storeKind) {
  List<({String kind, String name, String bucket})> of(List<(String, String)> pay, List<(String, String)> sale) => [
    for (final p in pay) (kind: 'pay', name: p.$1, bucket: p.$2),
    for (final s in sale) (kind: 'sale', name: s.$1, bucket: s.$2),
  ];
  const card = [('現金', 'cash'), ('信用卡', 'card'), ('行動支付', 'card')];
  return switch (storeKind) {
    'cafe' => of([...card, ('外送平台', 'cash')], [('飲品', 'drink'), ('甜點', 'food'), ('輕食', 'food'), ('零售', 'other')]),
    'restaurant' => of([...card, ('外送平台', 'cash')], [('餐點', 'food'), ('飲料', 'drink')]),
    'other' => of(card, [('飲料', 'drink'), ('餐點', 'food')]),
    _ => of([...card, ('訂金', 'cash')], [('酒水', 'drink'), ('餐食', 'food')]),
  };
}

/// 店型範本：進貨類別（跟資料庫 app.cost_category_kind_rows 同一份，示範版用；改要兩邊一起改）。
/// misc＝算雜項成本率。沒有店型＝酒吧（酒水、餐食、雜項，跟 0165 一樣）
List<({String name, String group, bool misc})> costCategoryTemplate(String? storeKind) => switch (storeKind) {
  'cafe' => const [
    (name: '咖啡豆', group: 'drink', misc: false),
    (name: '乳品', group: 'drink', misc: false),
    (name: '飲品原料', group: 'drink', misc: false),
    (name: '甜點輕食', group: 'food', misc: false),
    (name: '包材耗材', group: 'other', misc: true),
  ],
  'restaurant' => const [
    (name: '肉品海鮮', group: 'food', misc: false),
    (name: '蔬果', group: 'food', misc: false),
    (name: '乾貨調味', group: 'food', misc: false),
    (name: '飲料酒水', group: 'drink', misc: false),
    (name: '包材雜項', group: 'other', misc: true),
  ],
  'other' => const [
    (name: '飲料', group: 'drink', misc: false),
    (name: '食材', group: 'food', misc: false),
    (name: '雜項', group: 'other', misc: true),
  ],
  _ => const [
    (name: '酒水', group: 'drink', misc: false),
    (name: '餐食', group: 'food', misc: false),
    (name: '雜項', group: 'other', misc: true),
  ],
};

/// 營收分類在占比條上的顏色（照排序輪流；跟黑金底協調的低飽和色）
const revenueLineColors = [
  Color(0xFFC9A961), // 金（跟主色同一系）
  Color(0xFFC57B6A), // 赤陶
  Color(0xFF8DAE92), // 鼠尾草綠
  Color(0xFF8FA3C4), // 霧藍
  Color(0xFFB58DB0), // 灰紫
  Color(0xFFD4B483), // 奶茶
  Color(0xFF7FA9A3), // 青灰
  Color(0xFF9C8F7A), // 卡其
];

Color revenueLineColor(int index) => revenueLineColors[index % revenueLineColors.length];
