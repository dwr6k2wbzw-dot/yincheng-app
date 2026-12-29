import 'models.dart';
import 'purchase_items_math.dart';

/// 和入帳共用同一套捨入、去空行及差額算法。沒有明細時只記總額。
({double entered, double items, double diff})? purchaseDifference(
    List<PurchaseItem> items, String amount) {
  final entered = double.tryParse(amount.replaceAll(',', '').trim());
  if (entered == null || !entered.isFinite || entered <= 0 || items.isEmpty) {
    return null;
  }
  final rows = itemsForSave(items, entered);
  if (rows.isEmpty || !isDiffLine(rows.last.name)) return null;
  final diff = rows.last.amount;
  if (diff == 0) return null;
  return (entered: entered, items: round2(entered - diff), diff: diff);
}

/// 金額跟品項合計差很多：多半是少打一位、多打一個零（1,257 打成 125；實測 2026-12-30 A04）。
/// 運費、稅、折讓差不到三成，差不到 100 元的也不攔
bool purchaseFarOff(({double entered, double items, double diff})? d) =>
    d != null && d.diff.abs() >= 100 && d.diff.abs() >= d.items.abs() * 0.3;

/// 品名、單位或數量有變時，不能沿用舊照片推測的入庫品項及數量。
bool sameReceiveLine(PurchaseItem? original, String name, String unit, double qty) =>
    original != null &&
    original.name.trim() == name.trim() &&
    (original.unit ?? '').trim() == unit.trim() &&
    original.qty == qty;
