// 營收頁「星期平均」、清單的客單（純 Dart，可測試）。營收一律用扣掉退款的（測試報告 2026-12-23 C-16、C-17）。
import '../widgets/format.dart';
import 'models.dart';

/// 客單：這幾天的營收（扣退款）÷ 來客，只算有填來客的日子（同資料庫 0208／0361）；[multi]＝小城外用酒吧收入。沒有來客回 null
double? ticketOf(Iterable<RevenueEntry> days, {bool multi = false}) {
  var base = 0.0, guests = 0;
  for (final e in days) {
    if (e.guests <= 0) continue;
    guests += e.guests;
    base += multi ? e.drinks + e.food + e.project : e.received - e.refundTotal;
  }
  return guests == 0 ? null : base / guests;
}

/// 星期平均的一列。[guests]＝平均來客，只除以有填的天數（原本沒填的當 0 人算，週二 24、14、沒填、19 會變成 14 位）；
/// [missing]＝幾天沒填來客
({double avg, double? guests, int missing, double? ticket}) weekdayStat(List<RevenueEntry> days, {bool multi = false}) {
  final filled = [for (final e in days) if (e.guests > 0) e.guests];
  return (
    avg: days.fold<double>(0, (a, e) => a + e.received - e.refundTotal) / days.length,
    guests: filled.isEmpty ? null : filled.fold<int>(0, (a, b) => a + b) / filled.length,
    missing: days.length - filled.length,
    ticket: ticketOf(days, multi: multi),
  );
}

/// 打烊點現金：應有現金怎麼來的「應有現金 \$4,105＝現金 \$5,605 − 現金進貨 \$1,500（2 筆）」（ops 0361，測試報告 C-08）。
/// 沒有退現金、也沒有拿去付貨款就不用寫（回 null）
String? cashDueText(RevenueEntry d, {String drawer = '現金'}) {
  final due = d.cashDue;
  final refund = d.posRefundCash + d.refundCash;
  if (due == null || (refund == 0 && d.drawerCount == 0)) return null;
  return [
    '應有現金 ${ntd(due)}＝$drawer ${ntd(d.cashExpected! + refund)}',
    if (refund > 0) ' − 退給客人 ${ntd(refund)}',
    if (d.drawerOut > 0) ' − 現金進貨 ${ntd(d.drawerOut)}（${d.drawerCount} 筆）',
    if (d.drawerOut < 0) ' ＋ 退貨收回 ${ntd(-d.drawerOut)}（${d.drawerCount} 筆）',
  ].join();
}
