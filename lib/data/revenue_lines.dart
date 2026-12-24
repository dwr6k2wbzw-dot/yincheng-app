/// 每家店自己的收款方式、營收分類（ops 0185，公版試用報告第二批）。
///
/// 公版的店建店時照店型帶入（酒吧：現金、信用卡、行動支付、訂金／酒水、餐食；咖啡廳：…／飲品、甜點、輕食、零售），
/// 老闆可以改名、新增、停用、排順序。每一個都要說算在哪一格：
///   收款方式：cash 一般收款／card 算刷卡手續費（刷卡手續費＝刷卡類合計 × 費率）／delivery 外送平台（抽成＝金額 × 抽成 %，ops 0237）
///   營收分類：drink 飲料那一組成本率／food 餐點那一組成本率／other 不算成本率
/// 資料庫照「算在哪一格」把每天的金額加總寫回原本的固定欄位（cash、credit_card、drinks_revenue、food_revenue、
/// other_revenue），所以成本率、損益、薪資預估的算法都不用改。
///
/// 隱城、小城外（照日報表）沒有這些，畫面照原本的固定欄位。
library;

/// 一個收款方式（pay）或營收分類（sale）
class RevenueLine {
  final String id;
  final String kind; // pay／sale
  final String name;

  /// pay：cash 一般收款／card 算刷卡手續費；sale：drink 飲料組／food 餐點組／other 不算成本率
  final String bucket;
  final int sortOrder;
  final bool active;

  /// 外送平台的抽成 %（ops 0237；null＝還沒填）；刷卡、行動支付自己的手續費率（ops 0370；null＝用全店共用的那個）
  final double? feeRate;
  const RevenueLine({
    required this.id,
    required this.kind,
    required this.name,
    required this.bucket,
    this.sortOrder = 0,
    this.active = true,
    this.feeRate,
  });

  bool get isPay => kind == 'pay';
  bool get isDelivery => kind == 'pay' && bucket == 'delivery';

  factory RevenueLine.fromRow(Map<String, dynamic> r) => RevenueLine(
    id: r['id'] as String,
    kind: r['kind'] as String,
    name: r['name'] as String,
    bucket: r['bucket'] as String,
    sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
    active: r['active'] as bool? ?? true,
    feeRate: (r['fee_rate'] as num?)?.toDouble(),
  );

  Map<String, dynamic> toRow() => {
    'id': id,
    'kind': kind,
    'name': name,
    'bucket': bucket,
    'sort_order': sortOrder,
    'active': active,
    'fee_rate': feeRate,
  };

  RevenueLine copyWith({String? name, String? bucket, bool? active, int? sortOrder, double? Function()? feeRate}) => RevenueLine(
    id: id,
    kind: kind,
    name: name ?? this.name,
    bucket: bucket ?? this.bucket,
    sortOrder: sortOrder ?? this.sortOrder,
    active: active ?? this.active,
    feeRate: feeRate != null ? feeRate() : this.feeRate,
  );
}

/// 照「算在哪一格」加總（跟資料庫 0185 的觸發器同一套）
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

  /// 日結和分類分開讀，讀到新日結不代表手上的欄位夠用。
  /// 停用但仍有歷史金額的分類也能顯示。零值舊欄可略過。
  bool coversAmounts(Map<String, double>? values) =>
      values == null || values.entries.every((x) => x.value == 0 || byId(x.key) != null);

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

  /// 收銀機的現金：叫「現金」的一般收款，沒有就排最前面的一般收款（跟資料庫 0237 同一套）
  RevenueLine? get drawerLine {
    final cash = [for (final l in pay) if (l.bucket == 'cash') l];
    if (cash.isEmpty) return null;
    for (final l in cash) {
      if (l.name == '現金') return l;
    }
    return cash.firstWhere((l) => l.active, orElse: () => cash.first);
  }

  /// 應有現金：收銀機那一個收款方式的金額（外送、刷卡都不算）
  double cashExpected(Map<String, double> a) {
    final d = drawerLine;
    return d == null ? 0 : (a[d.id] ?? 0);
  }

  /// 這天外送平台的抽成：每個外送平台 金額 × 抽成 %（四捨五入到小數兩位，跟資料庫同一套）
  double deliveryFee(Map<String, double> a) {
    double fee = 0;
    for (final e in a.entries) {
      final l = byId(e.key);
      if (l == null || !l.isDelivery) continue;
      fee += (e.value * (l.feeRate ?? 0)).round() / 100;
    }
    return fee;
  }

  /// 有填自己手續費率的刷卡、行動支付：這天收了多少、手續費多少（跟資料庫 0370 同一套：一種一種算到小數兩位）
  ({double amount, double fee}) cardOwn(Map<String, double> a) {
    double amount = 0, fee = 0;
    for (final e in a.entries) {
      final l = byId(e.key);
      if (l == null || !l.isPay || l.bucket != 'card' || l.feeRate == null) continue;
      amount += e.value;
      fee += (e.value * l.feeRate!).round() / 100;
    }
    return (amount: amount, fee: fee);
  }

  /// 有沒有哪一種刷卡、行動支付填了自己的費率
  bool get hasOwnCardRate => pay.any((l) => l.bucket == 'card' && l.feeRate != null);

  /// 有沒有外送平台（使用中的）
  bool get hasDelivery => pay.any((l) => l.isDelivery && l.active);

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

/// 店型（ops 0185 store_features.store_kind）的中文
String storeKindLabel(String? kind) => switch (kind) {
  'bar' => '酒吧',
  'cafe' => '咖啡廳',
  'restaurant' => '餐廳',
  'other' => '早餐店、小吃店', // 代號照舊叫 other（老闆 2026-12-16：其他改成早餐店、小吃店，ops 0272）
  'drink' => '飲料店', // ops 0343（老闆 2026-12-22）
  _ => '',
};

/// 店型的順序（建店、營收分類選店型都照這個排）
const storeKinds = ['bar', 'cafe', 'restaurant', 'other', 'drink'];

/// 不用訂位、一開店就用點單的店型（跟資料庫 app.new_store_setup 一樣）
bool isPosKind(String? kind) => kind == 'other' || kind == 'drink';

/// 成本率的兩組（飲料那一組、餐點那一組）照店型叫（試用報告 2026-12-02：咖啡廳看到「酒水」很怪）。
/// 沒有店型（隱城、小城外、0185 之前的店）＝酒水／餐食，跟原本一樣
({String drink, String food}) costGroupNames(String? storeKind) => switch (storeKind) {
  'cafe' => (drink: '飲品', food: '餐點'),
  'restaurant' || 'other' || 'drink' => (drink: '飲料', food: '餐點'),
  _ => (drink: '酒水', food: '餐食'),
};

/// 進貨類別「算在哪一類」的名稱（drink／food／other）
Map<String, String> costGroupLabelsFor(String? storeKind) {
  final n = costGroupNames(storeKind);
  return {'drink': n.drink, 'food': n.food, 'other': '雜項'};
}

/// 收款方式算在哪一格（給人看的）
String payBucketLabel(String bucket) => switch (bucket) {
  'card' => '算刷卡手續費',
  'delivery' => '外送平台（算抽成）',
  _ => '一般收款',
};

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
    'cafe' => of([...card, ('外送平台', 'delivery')], [('飲品', 'drink'), ('甜點', 'food'), ('輕食', 'food'), ('零售', 'other')]),
    'restaurant' => of([...card, ('外送平台', 'delivery')], [('餐點', 'food'), ('飲料', 'drink')]),
    'other' => of([('現金', 'cash'), ('行動支付', 'card'), ('外送平台', 'delivery')], [('飲料', 'drink'), ('餐點', 'food')]),
    'drink' => of([('現金', 'cash'), ('行動支付', 'card'), ('外送平台', 'delivery')], [('飲料', 'drink'), ('其他', 'other')]),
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
    (name: '飲料原料', group: 'drink', misc: false),
    (name: '食材', group: 'food', misc: false),
    (name: '包材', group: 'other', misc: true),
    (name: '雜項', group: 'other', misc: true),
  ],
  'drink' => const [
    (name: '茶葉', group: 'drink', misc: false),
    (name: '乳品', group: 'drink', misc: false),
    (name: '水果', group: 'drink', misc: false),
    (name: '糖和配料', group: 'drink', misc: false),
    (name: '杯子包材', group: 'other', misc: true),
    (name: '雜項', group: 'other', misc: true),
  ],
  _ => const [
    (name: '酒水', group: 'drink', misc: false),
    (name: '餐食', group: 'food', misc: false),
    (name: '雜項', group: 'other', misc: true),
  ],
};
