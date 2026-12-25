// 看單給做的人看的（老闆 2026-12-22，早餐店、飲料店最佳化）：
//   還要做幾份：所有在做的單合起來，同一樣一共幾份（煎台一次煎 6 份蛋餅，不用自己加）。
//   這台只看：煎台、飲料各放一台時，每台只看自己做的那幾類；自己那幾樣都做好了，這張單就從這台收走。
//   套餐拆開看（ops 0371，測試報告 E-32）：套餐裡的飲料是飲料那台做的，不能只寫在主餐下面。
//   杯貼：一杯一張，貼在杯子上（甜度冰塊、第幾杯、取餐號）。
import 'pos.dart';

/// 要做的一份：一行餐點，或套餐裡拆出來的一份（主餐、飲料）
class PosPiece {
  /// 哪一行、這一行的哪一份（null＝整行；main 主餐、其他是選項的代號）
  final PosOrderLine line;
  final String? part;
  final String? itemId;
  final String name;
  final String? categoryId;

  /// 這一份自己的選項：甜度冰塊跟著飲料，加蛋跟著主餐
  final List<String> options;
  const PosPiece({required this.line, this.part, this.itemId, required this.name, this.categoryId, this.options = const []});

  /// 套餐裡的那一份：叫什麼套餐（主餐自己就是套餐的名字，不用再寫）
  String? get combo => part == null || part == 'main' ? null : line.name;
  bool get done => line.partIsDone(part);
  int get qty => line.leftQty;

  /// 「正常冰、切小塊」
  String get text => [...options, if ((line.note ?? '').isNotEmpty) line.note!].join('、');

  /// 打勾時記這一份用的鍵
  String get key => '${line.id}|${part ?? ''}';
}

/// 一行拆成哪幾份要做：一般的餐點就是一份；套餐＝主餐＋每一個連到菜單上別樣餐點的選項
List<PosPiece> posPieces(PosOrderLine l, PosMenu menu) {
  final linked = {for (final p in l.parts) if (p != 'main') p};
  String nameOf(Map<String, dynamic> o) => '${o['name'] ?? ''}';
  if (linked.isEmpty) {
    return [PosPiece(line: l, itemId: l.itemId, name: l.name, categoryId: l.categoryId, options: [for (final o in l.options) nameOf(o)])];
  }
  PosItem? item(Object? id) => menu.items.where((i) => i.id == id).firstOrNull;
  String? groupOf(Object? option) => menu.groups.where((g) => g.options.any((o) => o.id == option)).firstOrNull?.id;
  final plain = [for (final o in l.options) if (!linked.contains(o['id'])) (name: nameOf(o), group: groupOf(o['id']))];
  final drinks = {for (final o in l.options) if (linked.contains(o['id'])) o: item(o['item'])};
  bool isCombo(PosItem i) => i.groupIds.any((g) => menu.group(g)?.options.any((o) => o.itemId != null) ?? false);
  // 主餐那一類的餐點也在用的選項（要求：不要辣）留給主餐，其他（冰塊）是飲料的
  final mains = {
    for (final i in menu.items)
      if (i.categoryId == l.categoryId && i.id != l.itemId && !isCombo(i) && !drinks.values.any((d) => d?.id == i.id)) ...i.groupIds
  };
  bool ofDrink(String? g) => g != null && drinks.values.any((d) => d?.groupIds.contains(g) ?? false);
  // 點完之後菜單才改的（選項、群組或那樣飲料拿掉了）：分不出是誰的，主餐和飲料兩邊都寫，不能漏掉客人要的（Codex P2）
  bool forPart(PosItem? it, String? g) => it == null || g == null ? !mains.contains(g) : it.groupIds.contains(g);
  return [
    PosPiece(line: l, part: 'main', itemId: l.itemId, name: l.name, categoryId: l.categoryId,
        options: [for (final o in plain) if (!ofDrink(o.group) || mains.contains(o.group)) o.name]),
    for (final MapEntry(key: o, value: it) in drinks.entries)
      PosPiece(line: l, part: '${o['id']}', itemId: '${o['item']}', name: nameOf(o), categoryId: it?.categoryId,
          options: [for (final x in plain) if (forPart(it, x.group)) x.name]),
  ];
}

/// 這台只看哪幾類（分類 id）：空的＝全部。沒有分類的餐點、分類已經刪掉的一律都看得到，不會沒人做
class PosStation {
  const PosStation([this.categories = const {}]);
  final Set<String> categories;
  bool get isAll => categories.isEmpty;

  bool sees(PosPiece p) => isAll || p.categoryId == null || categories.contains(p.categoryId);

  /// 這張單在這台要做哪幾份。全部都看的那台不拆套餐（一行一樣，跟客人點的一樣）
  List<PosPiece> piecesOf(PosOrder o, PosMenu menu) => [
        for (final l in o.lines)
          if (isAll)
            PosPiece(line: l, itemId: l.itemId, name: l.name, categoryId: l.categoryId, options: [for (final x in l.options) '${x['name'] ?? ''}'])
          else
            for (final p in posPieces(l, menu)) if (sees(p)) p
      ];

  /// 這張單在這台還有沒有事要做（等接單的一定要看得到）
  bool hasWork(PosOrder o, PosMenu menu) => isAll || o.status == 'pending' || piecesOf(o, menu).any((p) => !p.done && p.qty > 0);

  List<PosOrder> filter(List<PosOrder> list, PosMenu menu) => isAll ? list : [for (final o in list) if (hasWork(o, menu)) o];
}

/// 「還要做幾份」的一樣：總共幾份，下面分口味
class PosTodo {
  final String name;
  final int qty;

  /// 口味（加蛋、去冰…；沒有特別的是空字串）→ 幾份、哪幾號
  final List<({String text, int qty, List<int> orders})> details;

  /// 算進來的是哪幾份（[PosPiece.key]；按「都好了」只勾這幾份，不同餐點可以同名，不能用名字找）
  final Set<String> keys;
  const PosTodo({required this.name, required this.qty, required this.details, this.keys = const {}});

  /// 全部都沒有特別要求：不用另外列口味
  bool get plain => details.length == 1 && details.first.text.isEmpty;
}

/// 還要做幾份：在做的單、還沒打勾的品項合起來，套餐裡的飲料算進那一樣飲料。照菜單的順序排（位置固定，看久了知道在哪）。
/// [ahead] 分鐘之後才要拿的預訂先不算，回在 later（幾份）
({List<PosTodo> items, int later}) posTodoTotals(List<PosOrder> orders, PosMenu menu,
    {PosStation station = const PosStation(), required DateTime now, int ahead = 30}) {
  final limit = now.add(Duration(minutes: ahead));
  final groups = <String, Map<String, ({int qty, List<int> orders})>>{};
  final names = <String, String>{};
  final ids = <String, Set<String>>{};
  var later = 0;
  for (final o in orders) {
    if (o.status != 'open' || o.makeStatus == 'served') continue;
    final wait = o.pickupAt != null && o.pickupAt!.isAfter(limit);
    for (final p in [for (final l in o.lines) for (final p in posPieces(l, menu)) if (station.sees(p)) p]) {
      if (p.done || p.qty <= 0) continue; // 退掉的不用做（ops 0368）
      if (wait) {
        later += p.qty;
        continue;
      }
      final key = p.itemId ?? 'n:${p.name}';
      names[key] = menu.items.where((i) => i.id == p.itemId).firstOrNull?.name ?? p.name;
      ids.putIfAbsent(key, () => {}).add(p.key);
      final m = groups.putIfAbsent(key, () => {});
      final had = m[p.text];
      m[p.text] = (qty: (had?.qty ?? 0) + p.qty, orders: [...?had?.orders, if (!(had?.orders.contains(o.number) ?? false)) o.number]);
    }
  }
  final cats = {for (final (i, c) in menu.liveCategories.indexed) c.id: i};
  int rank(String key) {
    final it = menu.items.where((i) => i.id == key).firstOrNull;
    if (it == null) return 1 << 30;
    return (cats[it.categoryId] ?? 999) * 10000 + it.sortOrder;
  }

  final keys = groups.keys.toList()
    ..sort((a, b) {
      final c = rank(a).compareTo(rank(b));
      return c != 0 ? c : names[a]!.compareTo(names[b]!);
    });
  return (
    items: [
      for (final k in keys)
        PosTodo(
          name: names[k]!,
          qty: groups[k]!.values.fold(0, (s, v) => s + v.qty),
          details: [for (final e in groups[k]!.entries) (text: e.key, qty: e.value.qty, orders: e.value.orders..sort())]
            ..sort((a, b) => b.qty != a.qty ? b.qty.compareTo(a.qty) : a.text.compareTo(b.text)),
          keys: ids[k]!,
        )
    ],
    later: later
  );
}

/// 一張杯貼
class PosCupLabel {
  final int number;

  /// 第幾杯／共幾杯
  final int index;
  final int count;
  final String name;

  /// 大小（印在品名旁邊）、其他選項
  final String size;
  final List<String> options;
  final String? note;
  final int price;
  const PosCupLabel({
    required this.number,
    required this.index,
    required this.count,
    required this.name,
    this.size = '',
    this.options = const [],
    this.note,
    this.price = 0,
  });
}

/// 一張單要印幾張杯貼：有選項的餐點一份一張（提袋這種沒有選項的不印）
List<PosCupLabel> posCupLabels(PosOrder o) {
  final cups = [
    for (final l in o.lines)
      if (l.options.isNotEmpty)
        for (var i = 0; i < l.leftQty; i++) l
  ];
  String nameOf(Map<String, dynamic> x) => '${x['name'] ?? ''}';
  bool isSize(Map<String, dynamic> x) => x['group'] == '大小';
  return [
    for (final (i, l) in cups.indexed)
      PosCupLabel(
        number: o.number,
        index: i + 1,
        count: cups.length,
        name: l.name,
        size: [for (final x in l.options) if (isSize(x)) nameOf(x)].join(),
        options: [for (final x in l.options) if (!isSize(x)) nameOf(x)],
        note: l.note,
        price: l.unitPrice,
      )
  ];
}
