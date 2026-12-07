// 班表的週檢視（公版，修改清單 #52，老闆 2026-12-07）：一週從週日開始，跨月也排滿七天。
// 純函式，方便測試。

/// 那一天所在那週的週日（班表一週從週日開始）
DateTime sundayOf(DateTime d) => DateTime(d.year, d.month, d.day - d.weekday % 7);

/// 週檢視的標題：「11/29（日）～12/5（六）」
String weekRangeText(DateTime start) {
  final end = DateTime(start.year, start.month, start.day + 6);
  return '${start.month}/${start.day}（日）～${end.month}/${end.day}（六）';
}

/// 這一週跨到的另一個月（不跨月＝null）
DateTime? spillMonthOf(DateTime weekStart, DateTime month) {
  for (var i = 0; i < 7; i++) {
    final d = DateTime(weekStart.year, weekStart.month, weekStart.day + i);
    if (d.year != month.year || d.month != month.month) return DateTime(d.year, d.month);
  }
  return null;
}

/// 這一週有沒有落在 [month] 裡
bool weekTouches(DateTime weekStart, DateTime month) {
  final end = DateTime(weekStart.year, weekStart.month, weekStart.day + 6);
  return !end.isBefore(DateTime(month.year, month.month, 1)) && !weekStart.isAfter(DateTime(month.year, month.month + 1, 0));
}
