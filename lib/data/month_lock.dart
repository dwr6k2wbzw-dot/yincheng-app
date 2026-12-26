/// 這個月做完了，鎖起來（第 6 批 C-15，ops 0366）：鎖了之後營收、進貨、支出、薪資都不能改，只有老闆能解鎖。
/// 這裡只有資料和文字；按鈕在帳務頁（store_ledger_screen），別頁的那一行在 widgets/month_lock_bar.dart。
library;

import 'package:flutter/foundation.dart' show ValueNotifier;

import '../widgets/format.dart' show noBreak;
import 'store_hours.dart' show dayRunsText;

class MonthLock {
  const MonthLock(this.month, {this.by = '', this.at, this.atRaw});
  final DateTime month;

  /// 資料庫給的原字串：解鎖時帶回去，中間被人解鎖、改完又重新鎖起來的就不解（Codex P1）
  final String? atRaw;

  /// 誰鎖的（已經不在店裡的人是空的）
  final String by;
  final DateTime? at;

  /// 「小王 12/5 鎖的」
  String get who => [if (by.isNotEmpty) by, if (at != null) '${at!.month}/${at!.day}', '鎖的'].join(' ');
}

/// 鎖、解鎖之後加一：營收、進貨、薪資頁上面的那一行跟著重讀
final monthLocksChanged = ValueNotifier<int>(0);

/// 開店的日子裡，哪幾天沒有記營收。[recorded]＝有紀錄的那幾天；[weeklyOff]＝每週公休；[closed]＝另外設的公休、包場；
/// [since]＝最早有營收的那天（還沒開店、還沒開始用的日子不算）。整個月都沒有就回空的（新開的店、不用記營收的店）
List<DateTime> daysWithoutRevenue(DateTime month,
    {required Iterable<DateTime> recorded, Iterable<int> weeklyOff = const [], Iterable<DateTime> closed = const [], DateTime? since}) {
  int key(DateTime d) => d.year * 10000 + d.month * 100 + d.day;
  final has = {for (final d in recorded) key(d)};
  final off = {for (final d in closed) key(d)};
  final first = DateTime(month.year, month.month), n = DateTime(month.year, month.month + 1, 0).day;
  final days = [for (var i = 0; i < n; i++) DateTime(first.year, first.month, first.day + i)];
  if (!days.any((d) => has.contains(key(d)))) return const [];
  return [
    for (final d in days)
      if (!has.contains(key(d)) && !off.contains(key(d)) && !weeklyOff.contains(d.weekday) && (since == null || key(d) >= key(since))) d,
  ];
}

/// 鎖之前先看一眼：還沒做完的事（空的＝都好了）。[payrollStatus]：null 還沒建立、draft 還沒發布、published；
/// [payrollVisible]、[vendorsVisible]＝false：沒有開放給他看，寫要先問老闆——原本跳過不寫，就變成「該做的都做完了」，
/// 鎖了老闆那邊薪資也發不出去（GPT 複驗 RP26B）。[payrollRead]、[vendorsRead]＝false：這次沒讀到
List<String> monthLockTodo(
  DateTime month, {
  bool payrollVisible = true,
  bool payrollRead = true,
  String? payrollStatus,
  bool vendorsVisible = true,
  bool vendorsRead = true,
  int vendorsOpen = 0,
  List<DateTime> noRevenue = const [],
  int gapDays = 0,
}) {
  final m = month.month;
  return [
    if (!payrollVisible)
      '薪資沒有開放給你看。先問老闆 $m 月薪資發布了沒，鎖了就不能再改、也不能發布。'
    else if (!payrollRead)
      '薪資的狀態讀不到，先重新整理再看一次。'
    else if (payrollStatus != 'published')
      payrollStatus == null ? '$m 月薪資還沒建立，鎖了就不能再建立。' : '$m 月薪資還沒發布給員工，鎖了就不能再改、也不能發布。',
    if (!vendorsVisible)
      '月結廠商沒有開放給你看。先問老闆核對好了沒，鎖了就不能再打勾。'
    else if (!vendorsRead)
      '月結廠商的核對進度讀不到，先重新整理再看一次。'
    else if (vendorsOpen > 0)
      '還有 $vendorsOpen 家月結廠商沒核對，鎖了就不能再打勾。',
    if (noRevenue.isNotEmpty) noRevenue.length > 10 ? '有 ${noRevenue.length} 天沒有記營收。' : '${dayRunsText(noRevenue).split('、').map(noBreak).join('、')}沒有記營收。',
    if (gapDays > 0) '有 $gapDays 天的差額還待核對。',
  ];
}

/// 別頁（營收、進貨、薪資）那個月最上面的一行
String monthLockedText(DateTime month) => '${month.month} 月的帳已經鎖起來，不能改。要改請老闆到「帳務」解鎖。';
