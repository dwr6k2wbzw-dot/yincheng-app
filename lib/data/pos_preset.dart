// 熟客的「老樣子」（ops 0344，老闆 2026-12-22）：把一張單的內容存成「王先生」，下次按一下整份加進來。
// 只存餐點、選項、份數和每一樣的備註；價錢每次照現在的菜單算，賣完、停賣的不加、講清楚。
import 'pos.dart';

class PosPreset {
  final String id;
  final String name;

  /// 存的內容：一樣一行（名稱、價錢是空的，用 [presetDraft] 照菜單補）
  final List<PosDraftLine> lines;
  final int usedCount;

  /// 打開時的版本（資料庫 `updated_at` 原字串）：改名、刪除時帶著，別台剛改過就不存（照 ops 0308 的規矩）
  final String? updatedAtRaw;
  const PosPreset({required this.id, required this.name, this.lines = const [], this.usedCount = 0, this.updatedAtRaw});

  factory PosPreset.fromRow(Map<String, dynamic> r) => PosPreset(
        id: r['id'] as String,
        name: r['name'] as String,
        usedCount: (r['used_count'] as num?)?.toInt() ?? 0,
        updatedAtRaw: r['updated_at'] as String?,
        lines: [
          for (final x in (r['lines'] as List? ?? const []))
            if (x is Map && x['item'] is String)
              PosDraftLine(
                itemId: x['item'] as String,
                name: '',
                unitPrice: 0,
                qty: ((x['qty'] as num?)?.toInt() ?? 1).clamp(1, 99),
                optionIds: [for (final o in (x['options'] as List? ?? const [])) '$o'],
                note: x['note'] as String?,
              )
        ],
      );
}

/// 常來的排前面，一樣多照名字
List<PosPreset> sortPresets(List<PosPreset> list) => [...list]..sort((a, b) {
    final c = b.usedCount.compareTo(a.usedCount);
    return c != 0 ? c : a.name.compareTo(b.name);
  });

/// 照現在的菜單變成購物車的內容；[gone]＝賣完、停賣、刪掉所以沒加的（餐點名稱，或「紅茶的去冰」這種選項）
({List<PosDraftLine> lines, List<String> gone}) presetDraft(List<PosDraftLine> saved, PosMenu menu) {
  final lines = <PosDraftLine>[];
  final gone = <String>[];
  for (final l in saved) {
    final it = menu.items.where((i) => i.id == l.itemId).firstOrNull;
    if (it == null || menu.itemUnavailable(it.id)) {
      gone.add(it?.name ?? '一樣已經刪掉的餐點');
      continue;
    }
    final opts = <PosOption>[];
    final found = <String>{};
    for (final g in menu.groupsOf(it)) {
      for (final o in g.options) {
        if (!l.optionIds.contains(o.id)) continue;
        found.add(o.id);
        if (o.active && !o.soldOut) {
          opts.add(o);
        } else {
          gone.add('${it.name}的${o.name}');
        }
      }
    }
    // 存的時候選過、現在這樣餐點已經沒有的選項（刪掉了）：名字查不到了，還是要講，不然少做一樣沒人知道
    if (l.optionIds.any((id) => !found.contains(id))) gone.add('${it.name}的一個選項');
    lines.add(PosDraftLine(
      itemId: it.id,
      name: it.name,
      unitPrice: posUnitPrice(it, opts),
      qty: l.qty,
      optionIds: [for (final o in opts) o.id],
      optionNames: [for (final o in opts) o.name],
      note: l.note,
    ));
  }
  return (lines: lines, gone: gone);
}
