// 最低工資提醒（公版，試用報告統整 #17，老闆 2026-12-04）。
// 最低工資法（2025 年起取代基本工資）：月薪是按月計酬、做滿法定正常工時的最低報酬；時薪是按時計酬的最低報酬。
// 勞動部每年公告新的數字後在下面加一列。來源：
//   2026：https://www.mol.gov.tw/1607/1632/1640/84947/
//   2027：https://www.mol.gov.tw/1607/1632/1633/99195/
// 日薪不比：每天做幾小時不一定，看不出來有沒有低於。兼職的月薪也不比（沒有做滿正常工時，可以照比例）。

import 'package:intl/intl.dart';

typedef MinWage = ({DateTime from, int monthly, int hourly});

/// 已經排好、之後才生效的薪資（調薪）
typedef LaterRate = ({DateTime from, String type, double amount});

final List<MinWage> minWageTable = [
  (from: DateTime(2024), monthly: 27470, hourly: 183),
  (from: DateTime(2025), monthly: 28590, hourly: 190),
  (from: DateTime(2026), monthly: 29500, hourly: 196),
  (from: DateTime(2027), monthly: 30900, hourly: 205),
];

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// 那一天的最低工資（表上最早那一列之前回 null）
MinWage? minWageOn(DateTime day) {
  MinWage? w;
  for (final x in minWageTable) {
    if (!x.from.isAfter(_day(day))) w = x;
  }
  return w;
}

/// 那一天之後下一次調整（還沒公告就是 null）
MinWage? nextMinWageAfter(DateTime day) {
  for (final x in minWageTable) {
    if (x.from.isAfter(_day(day))) return x;
  }
  return null;
}

/// 這種計薪方式要比的最低工資；不比的（日薪、兼職的月薪）回 null
int? minWageFor(String payType, MinWage w, {bool fullTime = true}) =>
    switch (payType) {
      'hourly' => w.hourly,
      'monthly' when fullTime => w.monthly,
      _ => null,
    };

String _money(int n) => NumberFormat('#,##0').format(n);
String _what(String payType) => payType == 'hourly' ? '時薪' : '月薪';

/// 金額低於那一天的最低工資 → 「低於 2026 年的最低工資（時薪 196 元）」；沒有低於、不比的回 null
String? belowMinWage(String payType, double amount, DateTime on,
    {bool fullTime = true}) {
  final w = minWageOn(on);
  if (w == null) return null;
  final min = minWageFor(payType, w, fullTime: fullTime);
  if (min == null || amount >= min) return null;
  return '低於 ${w.from.year} 年的最低工資（${_what(payType)} ${_money(min)} 元）';
}

/// 現在沒有低於，但下一次調整後會低於 → 「2027 年 1 月 1 日起最低工資調到時薪 205 元，到時要調薪」。
/// [later]＝已經排好的調薪：照調整那天實際用的那一筆比（GPT CR-HR-32：1/1 起 205 元已經設好了，還一直提醒要調薪）
String? belowNextMinWage(String payType, double amount, DateTime on,
    {bool fullTime = true, List<LaterRate> later = const []}) {
  if (belowMinWage(payType, amount, on, fullTime: fullTime) != null) {
    return null;
  }
  final w = nextMinWageAfter(on);
  if (w == null) return null;
  final due = [
    for (final r in later)
      if (r.from.isAfter(_day(on)) && !r.from.isAfter(w.from)) r
  ]..sort((a, b) => a.from.compareTo(b.from));
  if (due.isNotEmpty) {
    payType = due.last.type;
    amount = due.last.amount;
  }
  final min = minWageFor(payType, w, fullTime: fullTime);
  if (min == null || amount >= min) return null;
  return '${w.from.year} 年 ${w.from.month} 月 ${w.from.day} 日起最低工資調到${_what(payType)} ${_money(min)} 元，到時要調薪';
}

/// 一筆薪資（從 [from] 起生效）要提醒的一句話：生效那天就低於；是這個人最新的一筆（[latest]）時，
/// 再看現在、下一次調整後會不會低於。[later]＝這個人在這一筆之後的薪資。都沒有回 null。
String? minWageNote(String payType, double amount, DateTime from,
    {required DateTime today, bool fullTime = true, bool latest = true, List<LaterRate> later = const []}) {
  final atFrom = belowMinWage(payType, amount, from, fullTime: fullTime);
  // 已經換成後面那一筆了：只看這一筆生效那天
  if (atFrom != null || !latest || later.any((r) => !r.from.isAfter(today))) return atFrom;
  final ref = today.isAfter(from) ? today : from;
  if (ref != from) {
    final now = belowMinWage(payType, amount, ref, fullTime: fullTime);
    if (now != null) return '現在$now';
  }
  return belowNextMinWage(payType, amount, ref, fullTime: fullTime, later: later);
}
