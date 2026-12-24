import 'biz_cutoff.dart';
import 'models.dart';

/// 我的下一班（第 5 批 D-14）：員工打開班表，不用滑到自己那一列、再點名字
class NextShift {
  const NextShift({required this.day, required this.mark, this.range, this.unpublished = false});
  final DateTime day;
  final String mark;

  /// 「16:00-03:00」；沒設時間的班＝null
  final String? range;

  /// 那個月的班表還沒公布（可能還會改）
  final bool unpublished;
}

/// 這份班表裡 [personId] 從 [from]（營業日）起的第一個班。
/// [nowMinute]＝現在是營業日的第幾分鐘（半夜算 24 點以後）：今天的班已經下班了就看下一個。
/// [rangeOf]：這個記號那一天的時段；沒設時間回 null
NextShift? nextShiftIn(ShiftMonth d, String personId,
    {required DateTime from, required int nowMinute, required String? Function(String mark, DateTime day) rangeOf}) {
  for (var day = 1; day <= d.days; day++) {
    final date = DateTime(d.month.year, d.month.month, day);
    if (date.isBefore(DateTime(from.year, from.month, from.day))) continue;
    final m = d.mark(personId, day);
    if (!ShiftMonth.isOn(m)) continue;
    final range = rangeOf(m!, date);
    final today = date.year == from.year && date.month == from.month && date.day == from.day;
    if (today && (shiftEndMinute(range) ?? 1 << 20) <= nowMinute) continue;
    return NextShift(day: date, mark: m, range: range);
  }
  return null;
}

/// 「16:00-03:00」是那個營業日的第幾分鐘上班、下班（過半夜算 24 點以後）；看不懂回 null。
/// 換日時間以前就開始的（01:00-04:00）是當天晚上過了半夜，不是那天一大早（跟資料庫 app.shift_range_bounds 同一套）
(int, int)? shiftBizMinutes(String? range) {
  final p = RegExp(r'^(\d{1,2}):(\d{2})-(\d{1,2}):(\d{2})$').firstMatch(range ?? '');
  if (p == null) return null;
  final a = int.parse(p[1]!) * 60 + int.parse(p[2]!), b = int.parse(p[3]!) * 60 + int.parse(p[4]!);
  final shift = beforeBizCutoff(a) ? 1440 : 0;
  return (a + shift, (b <= a ? b + 1440 : b) + shift);
}

/// 幾點下班（同上）
int? shiftEndMinute(String? range) => shiftBizMinutes(range)?.$2;

/// 整個班都在過了半夜之後（01:00-04:00）：只寫「今天 01:00」會以為是今天一大早
bool shiftAfterMidnight(String? range) => (shiftBizMinutes(range)?.$1 ?? 0) >= 1440;

/// 「今天」「明天」，再後面寫日期
String nextShiftDay(DateTime day, DateTime today) {
  const wd = ['一', '二', '三', '四', '五', '六', '日'];
  final d = '${day.month}/${day.day}（${wd[day.weekday - 1]}）';
  final diff = DateTime.utc(day.year, day.month, day.day).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  return diff == 0 ? '今天' : diff == 1 ? '明天 $d' : d;
}
