// 看單給做的人看的（老闆 2026-12-22，早餐店、飲料店最佳化）：
//   還要做幾份：所有在做的單合起來，同一樣一共幾份（煎台一次煎 6 份蛋餅，不用自己加）。
//   這台只看：煎台、飲料各放一台時，每台只看自己做的那幾類；自己那幾樣都做好了，這張單就從這台收走。
//   杯貼：一杯一張，貼在杯子上（甜度冰塊、第幾杯、取餐號）。
import 'pos.dart';

/// 這台只看哪幾類（分類 id）：空的＝全部。沒有分類的餐點、分類已經刪掉的一律都看得到，不會沒人做
class PosStation {
  const PosStation([this.categories = const {}]);
  final Set<String> categories;
  bool get isAll => categories.isEmpty;

  bool sees(PosOrderLine l) => isAll || l.categoryId == null || categories.contains(l.categoryId);

  List<PosOrderLine> linesOf(PosOrder o) => isAll ? o.lines : [for (final l in o.lines) if (sees(l)) l];

  /// 這張單在這台還有沒有事要做（等接單的一定要看得到）
  bool hasWork(PosOrder o) => isAll || o.status == 'pending' || linesOf(o).any((l) => !l.done && l.leftQty > 0);

  List<PosOrder> filter(List<PosOrder> list) => isAll ? list : [for (final o in list) if (hasWork(o)) o];
}

/// 「還要做幾份」的一樣：總共幾份，下面分口味
class PosTodo {
  final String name;
  final int qty;

  /// 口味（加蛋、去冰…；沒有特別的是空字串）→ 幾份、哪幾號
  final List<({String text, int qty, List<int> orders})> details;

  /// 算進來的是哪幾行（按「都好了」只勾這幾行；不同餐點可以同名，不能用名字找）
  final Set<String> lineIds;
  const PosTodo({required this.name, required this.qty, required this.details, this.lineIds = const {}});

  /// 全部都沒有特別要求：不用另外列口味
  bool get plain => details.length == 1 && details.first.text.isEmpty;
}

/// 還要做幾份：在做的單、還沒打勾的品項合起來。照菜單的順序排（位置固定，看久了知道在哪）。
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
    for (final l in station.linesOf(o)) {
      if (l.done || l.leftQty <= 0) continue; // 退掉的不用做（ops 0368）
      if (wait) {
        later += l.leftQty;
        continue;
      }
      final key = l.itemId ?? 'n:${l.name}';
      names[key] = l.name;
      ids.putIfAbsent(key, () => {}).add(l.id);
      final text = [if (l.options.isNotEmpty) l.optionText, if ((l.note ?? '').isNotEmpty) l.note!].join('、');
      final m = groups.putIfAbsent(key, () => {});
      final had = m[text];
      m[text] = (qty: (had?.qty ?? 0) + l.leftQty, orders: [...?had?.orders, if (!(had?.orders.contains(o.number) ?? false)) o.number]);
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
          lineIds: ids[k]!,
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
