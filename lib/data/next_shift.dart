// 班表頁最上面的「我的下一班」（公版試用報告 2026-12-02：員工打開班表要自己找哪一格是自己）
// 純函式：給這個月、下個月的班表，找出登入的人今天以後第一個有排的班。
import 'attendance_models.dart' show ShiftMarkTime, markTimeOn;
import 'models.dart';

class NextShift {
  const NextShift({required this.person, this.date, this.mark, this.timeRange});

  /// 班表上對應到登入帳號的人
  final ShiftPerson person;

  /// 下一班的營業日；null＝這兩個月都沒排到班
  final DateTime? date;
  final String? mark;

  /// 幾點到幾點（班別的時段、兼職時段、V 設的時間）；查不到是 null
  final String? timeRange;

  bool get none => date == null;
}

/// [months]：今天那個月在前、下個月在後（下個月可以沒有）。
/// [today]：營業日（凌晨 6 點前算前一天，用 bizToday()）。
/// 帳號沒有對應到班表上的人（或對應還沒生效）回傳 null，畫面就不顯示。
NextShift? findNextShift({
  required List<ShiftMonth> months,
  required String? userId,
  required DateTime today,
  List<ShiftMarkTime> markTimes = const [],
}) {
  if (userId == null || months.isEmpty) return null;
  // 已隱藏但還有排班的人照樣算（同班表的 ShiftMonth.shows：隱藏只是之後不再列，已經排好的班照樣看得到；Codex P2）
  ShiftPerson? me;
  for (final m in months) {
    me ??= m.people
        .where((p) => p.userId == userId && p.userVerified && months.any((x) => x.shows(p)))
        .firstOrNull;
  }
  if (me == null) return null;
  final day0 = DateTime(today.year, today.month, today.day);
  for (final m in months) {
    for (var d = 1; d <= m.days; d++) {
      final date = DateTime(m.month.year, m.month.month, d);
      if (date.isBefore(day0)) continue;
      final mark = m.mark(me.id, d);
      if (!ShiftMonth.isOn(mark)) continue;
      return NextShift(
          person: me,
          date: date,
          mark: mark,
          timeRange: shiftTimeOf(m, mark!, date, markTimes));
    }
  }
  return NextShift(person: me);
}

/// 一格的時間：時段本身、班別代碼查這家店的班別清單、V／O 查「班的時間」；都查不到是 null
String? shiftTimeOf(
    ShiftMonth m, String mark, DateTime date, List<ShiftMarkTime> markTimes) {
  if (ShiftMonth.isRange(mark)) return mark;
  final code = m.options?.allCodes.where((c) => c.mark == mark).firstOrNull;
  if (code?.timeRange != null) return code!.timeRange;
  return markTimeOn(markTimes, mark, date);
}

/// 「今天」「明天」「12 月 5 日（五）」
String nextShiftDayText(DateTime date, DateTime today) {
  final d0 = DateTime(today.year, today.month, today.day);
  final diff = DateTime(date.year, date.month, date.day).difference(d0).inDays;
  const wd = ['一', '二', '三', '四', '五', '六', '日'];
  final w = '（${wd[date.weekday - 1]}）';
  if (diff == 0) return '今天$w';
  if (diff == 1) return '明天$w';
  return '${date.month} 月 ${date.day} 日$w';
}
