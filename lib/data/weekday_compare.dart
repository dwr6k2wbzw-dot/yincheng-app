/// 總覽「較上月同星期」（掌櫃功能測試 #7，老闆 2026-12-08「改成比同樣的星期幾」，兩家店也是）：
/// 原本照日期比（本月 1～N 日 ÷ 上月 1～N 日），兩邊的週五、週六數量不同時會誤導
/// （只登記了一天就從 ▲21.7% 跳到 ▲2.7%）。改成：上個月每個星期幾的平均營收，照本月 1～N 日的星期組合加起來，
/// 跟本月 1～N 日實際的比。上個月沒營業的日子照 0 算（平均就是那個星期幾平常的樣子）。
///
/// [curDaily]、[prevDaily]：每天的營收（[0]＝1 日）；[lastDay]：本月算到第幾天。上個月是 0 元 → null（不顯示）
double? sameWeekdayDelta({
  required DateTime month,
  required List<double> curDaily,
  required int lastDay,
  required List<double> prevDaily,
}) {
  if (lastDay <= 0) return null;
  final prevMonth = DateTime(month.year, month.month - 1);
  final sum = List<double>.filled(8, 0), count = List<int>.filled(8, 0);
  for (var i = 0; i < prevDaily.length; i++) {
    final wd = DateTime(prevMonth.year, prevMonth.month, i + 1).weekday;
    sum[wd] += prevDaily[i];
    count[wd]++;
  }
  var expected = 0.0, now = 0.0;
  for (var d = 1; d <= lastDay && d <= curDaily.length; d++) {
    final wd = DateTime(month.year, month.month, d).weekday;
    if (count[wd] > 0) expected += sum[wd] / count[wd];
    now += curDaily[d - 1];
  }
  return expected > 0 ? now / expected - 1 : null;
}
