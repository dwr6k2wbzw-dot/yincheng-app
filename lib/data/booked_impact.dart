// 改公休、營業時間、訂位時段之後，哪些已經訂好的客人會落空（2026-12-23 測試報告 B-14）。
import 'reservation_models.dart';
import 'store_hours.dart';

/// 一份「哪天、哪個時段有開」的規則：改之前一份、改之後一份，兩份比
class OpenPlan {
  const OpenPlan({required this.closed, this.slots = const [], this.weekdaySlots = const {}, this.hours});
  OpenPlan.of(ReservationSettings s, {this.hours})
      : closed = {...s.closedWeekdays},
        slots = s.slots,
        weekdaySlots = s.weekdaySlotTimes;

  /// 每週公休（1＝週一 … 7＝週日）
  final Set<int> closed;

  /// 訂位時段；某個星期另外設的放 [weekdaySlots]
  final List<String> slots;
  final Map<int, List<String>> weekdaySlots;

  /// 營業時間：只拿來看「店家自己記、不在時段清單裡」的訂位（例：電話訂 20:15）；沒設＝不看
  final StoreHours? hours;

  bool hasSlot(int weekday, String time) => (weekdaySlots[weekday] ?? slots).contains(time);

  bool inHours(int weekday, String time) {
    final parts = hours?.partsOn(weekday) ?? const <HoursPart>[];
    if (parts.isEmpty) return true;
    return parts.any((p) {
      final o = minutesOf(p.$1);
      var c = minutesOf(p.$2), m = minutesOf(time);
      if (c <= o) c += 1440;
      if (m < o) m += 1440;
      return m >= o && m < c;
    });
  }
}

/// 還沒到、已確認的訂位裡，本來的時間有開、改完之後沒開的（照到店先後排）。
/// 本來就在公休日、包場日、那天關掉的時段的（店家自己另外收的）不算；那天另外設過「開放」的照特殊日期。
List<Reservation> bookedImpact(
  Iterable<Reservation> booked, {
  required OpenPlan before,
  required OpenPlan after,
  List<ReservationSpecialDay> special = const [],
  required DateTime taipeiWallNow,
}) {
  bool hit(Reservation r) {
    final wd = r.date.weekday;
    final sp = special.where((d) => sameDay(d.day, r.date)).firstOrNull;
    if (sp != null ? sp.closed || sp.slotOff(r.time) : before.closed.contains(wd)) return false;
    if (sp == null && after.closed.contains(wd)) return true;
    return before.hasSlot(wd, r.time)
        ? !after.hasSlot(wd, r.time)
        : before.inHours(wd, r.time) && !after.inHours(wd, r.time);
  }

  return comingBookings(booked, taipeiWallNow).where(hit).toList();
}

/// 還沒到的、已確認的訂位（現場客不算），照到店先後排
List<Reservation> comingBookings(Iterable<Reservation> all, DateTime taipeiWallNow) => [
      for (final r in all)
        if (r.status == 'confirmed' && !r.walkIn && (reservationAt(r)?.isAfter(taipeiWallNow) ?? false)) r,
    ]..sort((a, b) => reservationAt(a)!.compareTo(reservationAt(b)!));
