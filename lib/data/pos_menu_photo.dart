// 拍菜單建菜單（ops 0376，老闆 2026-12-25）：雲端讀出分類、品名、價格、大小杯，店家對過、改過才加進菜單。
// 檢查的規則跟資料庫 pos_menu_import 同一套，改要兩邊一起改。
library;

import 'pos.dart';

/// 從照片讀出來的一樣餐點：畫面上可以改，[on]＝要加進菜單
class PosMenuDraft {
  PosMenuDraft({required this.category, required this.name, this.price, this.sizes = const [], this.note, this.unsure = false, this.on = true});
  String category;
  String name;

  /// 價格；沒讀到是 null（要店家填）。有分大小的看 [sizes]，這裡是最便宜那個
  int? price;
  List<(String, int?)> sizes;
  String? note;

  /// 看不清楚：標起來請店家看一下，改過就不標了
  bool unsure;
  bool on;

  /// 還缺什麼（null＝可以加）
  String? get problem {
    final n = name.trim();
    if (n.isEmpty) return '品名沒填';
    if (n.runes.length > 30) return '品名太長（30 個字內）';
    if (sizes.isEmpty) return price == null ? '價錢沒填' : (price! > 99999 ? '價錢太大' : null);
    return sizes.any((z) => z.$2 == null) ? '價錢沒填' : (sizes.any((z) => z.$2! > 9999) ? '價錢太大' : null);
  }

  Map<String, dynamic> toJson() => {
        'cat': category.trim(),
        'name': name.trim(),
        'price': sizes.isEmpty ? price : sizes.first.$2,
        if (sizes.isNotEmpty) 'sizes': [for (final (n, p) in sizes) [n, p]],
        if ((note ?? '').trim().isNotEmpty) 'desc': note!.trim(),
      };
}

/// 一張照片讀出來的
class PosMenuReading {
  final List<PosMenuDraft> items;

  /// 雲端要提醒店家的（哪裡看不清楚、加料要自己設）
  final String? notes;
  const PosMenuReading(this.items, {this.notes});

  factory PosMenuReading.fromJson(Map j) => PosMenuReading([
        for (final c in (j['categories'] as List? ?? const []).whereType<Map>())
          for (final i in (c['items'] as List? ?? const []).whereType<Map>())
            PosMenuDraft(
              category: '${c['name'] ?? '其他'}',
              name: '${i['name'] ?? ''}',
              price: (i['price'] as num?)?.toInt(),
              sizes: [
                for (final z in (i['sizes'] as List? ?? const []).whereType<List>())
                  if (z.length == 2) ('${z[0]}', (z[1] as num?)?.toInt())
              ],
              note: i['note'] as String?,
              unsure: i['unsure'] == true,
            ),
      ], notes: j['notes'] as String?);
}

/// 又拍了一張：同一類已經有同名的不重複加，其他接在後面（同一類的排在一起）。回新加了幾樣
int mergeMenuDrafts(List<PosMenuDraft> list, List<PosMenuDraft> more) {
  var n = 0;
  for (final m in more) {
    if (list.any((x) => x.category.trim() == m.category.trim() && x.name.trim() == m.name.trim())) continue;
    final at = list.lastIndexWhere((x) => x.category.trim() == m.category.trim());
    at < 0 ? list.add(m) : list.insert(at + 1, m);
    n++;
  }
  return n;
}

/// 菜單裡這一類已經有的同名餐點（資料庫會跳過、不蓋掉原本的）；沒有回 null
PosItem? menuItemLike(PosMenu menu, PosMenuDraft d) {
  final cat = menu.categories.where((c) => c.name == d.category.trim()).firstOrNull;
  return cat == null ? null : menu.items.where((i) => i.active && i.categoryId == cat.id && i.name.trim() == d.name.trim()).firstOrNull;
}
