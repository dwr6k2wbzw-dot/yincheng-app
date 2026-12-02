// 未休／補休自動累計（老闆 2026-12-02）：
//   正職每個月應休沒休完的天數加進未休／補休，休超過應休就從裡面扣（可以是負數＝多休了幾天）。
//   已休＝休＋指休，特休不算（特休另外從累計特休扣，ops 0138）。
//   沒填應休的月份不加不扣。那個月月底有手動填數字（shift_month_stats.comp_unused）就以手動為準，之後的月份從它接著算。
//   起算：12 月起，小城外接 10 月紙本班表的數字（老闆選），隱城 11 月底記 0。

/// 一個人一個月：手動填的月底數字、應休、已休（休＋指休）
typedef CompLeaveMonth = ({double? manual, double? shouldOff, int taken});

/// 這個月月底：手動填的優先；有應休＝上個月底＋（應休 − 已休）；沒填應休＝沿用上個月底。
/// 完全沒有資料（上個月底也沒有）回 null。
double? compLeaveEnd(double? carry, {double? manual, double? shouldOff, required int taken}) =>
    manual ?? (shouldOff != null ? (carry ?? 0) + shouldOff - taken : carry);

/// 照月份排好的每個月一路算到最後一個月的月底。
double? compLeaveBalance(Iterable<CompLeaveMonth> months) {
  double? bal;
  for (final m in months) {
    bal = compLeaveEnd(bal, manual: m.manual, shouldOff: m.shouldOff, taken: m.taken);
  }
  return bal;
}
