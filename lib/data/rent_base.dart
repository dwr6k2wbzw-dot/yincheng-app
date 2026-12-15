/// 租金基底照酒吧營收自動算（ops 0173，老闆 2026-11-29：小城外世代營業提成＝酒吧營收 5%，11 月起）
/// [rate]＝(比例, 起算月)，null＝沒設（照手填）。

/// 這個月是不是自動算：設了比例、而且這個月在起算月以後（含起算月）
bool rentBaseIsAuto((double, DateTime)? rate, DateTime month) =>
    rate != null && !DateTime(month.year, month.month).isBefore(DateTime(rate.$2.year, rate.$2.month));

/// 這個月的租金基底：自動的＝酒吧營收 × 比例（四捨五入到元）；其他照手填 [manual]
double? rentBaseOf({
  required (double, DateTime)? rate,
  required DateTime month,
  required double barRevenue,
  required double? manual,
}) =>
    rentBaseIsAuto(rate, month) ? (barRevenue * rate!.$1).roundToDouble() : manual;
