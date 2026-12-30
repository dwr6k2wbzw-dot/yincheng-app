// 營收頁「星期平均」、清單的客單（純 Dart，可測試）。營收一律用扣掉退款的（測試報告 2026-12-23 C-16、C-17）。
import '../widgets/format.dart';
import 'models.dart';

/// 客單：這幾天的營收（扣退款）÷ 來客，只算有填來客的日子（同資料庫 0208／0361）；[multi]＝小城外用酒吧收入。沒有來客回 null
double? ticketOf(Iterable<RevenueEntry> days, {bool multi = false}) {
  var base = 0.0, guests = 0;
  for (final e in days) {
    if (e.guests <= 0) continue;
    guests += e.guests;
    base += multi ? e.drinks + e.food + e.project : e.netReceived;
  }
  return guests == 0 ? null : base / guests;
}

/// 星期平均的一列。[guests]＝平均來客，只除以有填的天數（原本沒填的當 0 人算，週二 24、14、沒填、19 會變成 14 位）；
/// [missing]＝幾天沒填來客
({double avg, double? guests, int missing, double? ticket}) weekdayStat(List<RevenueEntry> days, {bool multi = false}) {
  final filled = [for (final e in days) if (e.guests > 0) e.guests];
  return (
    avg: days.fold<double>(0, (a, e) => a + e.netReceived) / days.length,
    guests: filled.isEmpty ? null : filled.fold<int>(0, (a, b) => a + b) / filled.length,
    missing: days.length - filled.length,
    ticket: ticketOf(days, multi: multi),
  );
}

/// 「補登前幾天」：最近 31 天哪幾天還沒記營收（新到舊）。每週公休的不算，開始用以前的也不算
/// （第三份報告 2026-12-30：原本一按就打開昨天，昨天記過了變成「修改營收」）
List<DateTime> revenueMissingDays(Iterable<DateTime> recorded, DateTime today, {DateTime? first, List<int> closed = const []}) {
  final done = {for (final d in recorded) DateTime(d.year, d.month, d.day)};
  final from = first == null ? null : DateTime(first.year, first.month, first.day);
  return [
    for (var i = 1; i <= 31; i++)
      if (DateTime(today.year, today.month, today.day - i) case final d)
        if (from != null && !d.isBefore(from) && !done.contains(d) && !closed.contains(d.weekday)) d,
  ];
}

/// 這家店平常有沒有在記來客數：最近 14 筆營收有一半以上填了。沒在記的店，沒填就不用問
bool usuallyCountsGuests(List<({double revenue, int guests})> recent) {
  final days = [for (final d in recent) if (d.revenue > 0) d.guests > 0].take(14).toList();
  return days.length >= 3 && days.where((x) => x).length * 2 >= days.length;
}

/// 打烊點現金：應有現金怎麼來的「應有現金 \$4,105＝現金 \$5,605 − 現金進貨 \$1,500（2 筆）」（ops 0361，測試報告 C-08）。
/// 還員工代墊、放進零用金的分開寫（ops 0366）。沒有退現金、也沒有拿走過就不用寫（回 null）。
/// 分開付先收的、點完之後又進出的也寫出來，加減得回去（ops 0387）
String? cashDueText(RevenueEntry d, {String drawer = '現金'}) {
  final due = d.cashDue;
  final refund = d.posRefundCash + d.refundCash, open = d.posOpenCash, since = d.cashSince;
  if (due == null || (refund == 0 && d.drawerCount == 0 && open == 0 && since == 0)) return null;
  return [
    '應有現金 ${ntd(due)}＝$drawer ${ntd(d.cashExpected! + refund - open + since)}',
    if (open > 0) ' ＋ 分開付先收的 ${ntd(open)}',
    if (open < 0) ' − 前一天先收的 ${ntd(-open)}',
    if (refund > 0) ' − 退給客人 ${ntd(refund)}',
    if (since > 0) ' − 點完之後才收的 ${ntd(since)}',
    if (since < 0) ' ＋ 點完之後退掉的 ${ntd(-since)}',
    for (final p in d.drawerParts.isEmpty ? [(what: 'buy', amount: d.drawerOut, count: d.drawerCount)] : d.drawerParts)
      if (p.amount != 0)
        switch (p.what) {
          'repay' => p.amount > 0 ? ' − 還員工代墊 ${ntd(p.amount)}' : ' ＋ 員工還回來 ${ntd(-p.amount)}',
          'petty' => p.amount > 0 ? ' − 放進零用金 ${ntd(p.amount)}' : ' ＋ 零用金放回 ${ntd(-p.amount)}',
          _ => p.amount > 0 ? ' − 現金進貨 ${ntd(p.amount)}（${p.count} 筆）' : ' ＋ 退貨收回 ${ntd(-p.amount)}（${p.count} 筆）',
        },
  ].join();
}

/// 點到的跟應該有的差多少：「對得上」「多 \$45」「少 \$45」
String cashDiffText(double d) => d.abs() < 1 ? '對得上' : d > 0 ? '多 ${ntd(d)}' : '少 ${ntd(-d)}';

/// 點過現金之後，點單又收錢、退款（ops 0387，實測 2026-12-30 B02）：「點完之後又退了 \$45，抽屜現在應該少 \$45」。沒有回 null
String? cashSinceText(RevenueEntry d) {
  final x = d.cashSince;
  if (d.cashCounted == null || x.abs() < 1) return null;
  return x > 0
      ? '點完之後又收了 ${ntd(x)} 現金，要準的話再點一次。'
      : '點完之後又退了 ${ntd(-x)} 現金，要準的話再點一次。';
}
