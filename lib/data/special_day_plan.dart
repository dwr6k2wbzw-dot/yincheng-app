// 訂位的特殊日期（第 6 批 B-26，ops 0365）：整天不開放／只關幾個時段／照常開只改名額，一次設好幾天時每一天要存成什麼。
import 'biz_cutoff.dart';
import 'reservation_models.dart';
import 'store_hours.dart' show dayRunsText;

enum SpecialDayKind { closed, slots, open }

/// 視窗裡填好的內容
class SpecialDayDraft {
  const SpecialDayDraft(this.kind, {this.off = const {}, this.note, this.maxGroups, this.maxGuests, this.maxLarge});
  final SpecialDayKind kind;

  /// 要關掉的時段（[SpecialDayKind.slots] 才看）
  final Set<String> off;
  final String? note;
  final int? maxGroups, maxGuests, maxLarge;
}

/// [save]＝每一天要存的；[skipped]＝本來就不開放、沒有動的
typedef SpecialDayPlan = ({List<ReservationSpecialDay> save, List<DateTime> skipped});

/// 一次選好幾天、又不是整天不開放：裡面每週公休、已經設成不開放的那幾天不動
/// （存下去的話，公休那天反而會變成開放訂位）。只選一天、或整段本來都不開放＝就是要開，照存。
/// 那天的時段全部都關＝整天不開放，客人看到的才是「公休」。
SpecialDayPlan planSpecialDays(List<DateTime> days, SpecialDayDraft v,
    {required List<String> Function(DateTime) slotsOf, Set<int> weeklyOff = const {}, List<ReservationSpecialDay> now = const [], ReservationSpecialDay? editing}) {
  bool offNow(DateTime d) => switch (now.where((x) => sameDay(x.day, d)).firstOrNull) {
        final x? => x.closed,
        _ => weeklyOff.contains(d.weekday),
      };
  final skipped = v.kind == SpecialDayKind.closed || days.length == 1 ? <DateTime>[] : days.where(offNow).toList();
  if (skipped.length == days.length) skipped.clear();
  final save = [
    for (final d in days)
      if (!skipped.contains(d)) _one(d, v, slotsOf(d), editing, now.where((x) => sameDay(x.day, d)).firstOrNull),
  ];
  return (save: save, skipped: skipped);
}

ReservationSpecialDay _one(DateTime d, SpecialDayDraft v, List<String> slots, ReservationSpecialDay? editing, ReservationSpecialDay? was) {
  // 不知道那天有哪些時段（還沒有訂位設定）：原本關掉的照舊留著，不能默默打開
  final off = v.kind == SpecialDayKind.slots
      ? [for (final t in slots) if (v.off.contains(t)) t]
      : slots.isEmpty
          ? editing?.closedSlots ?? const <String>[]
          : const <String>[];
  final closed = v.kind == SpecialDayKind.closed || (off.isNotEmpty && off.length == slots.length);
  return ReservationSpecialDay(
    day: d,
    closed: closed,
    updatedAtRaw: editing?.updatedAtRaw,
    closedBeforeHoliday: closed && (v.note ?? '').contains('公休') ? editing?.closedBeforeHoliday : null,
    note: v.note,
    maxGroups: closed ? null : v.maxGroups,
    maxGuests: closed ? null : v.maxGuests,
    maxLarge: closed ? null : v.maxLarge,
    // 整天不開放的時候，原本關掉的時段留著：之後「不公休了」才會回到原本的樣子，不會連中午也打開（Codex P2）
    closedSlots: closed ? (editing ?? was)?.closedSlots ?? const [] : off,
  );
}

/// 存下去之後會落空的訂位：那天整天不開放的全部算；只關時段的，算這次才關掉的那幾個時段
/// （本來就關著、店家自己另外收的不算）
bool Function(Reservation) specialDayHits(List<ReservationSpecialDay> save, List<ReservationSpecialDay> now) => (r) {
      final d = save.where((x) => sameDay(x.day, r.date)).firstOrNull;
      if (d == null) return false;
      if (d.closed) return true;
      return d.slotOff(r.time) && !(now.where((x) => sameDay(x.day, r.date)).firstOrNull?.slotOff(r.time) ?? false);
    };

/// 店家正在做的事，寫在「有 N 組客人已經訂了」那個視窗：「12/25（五）不開放訂位」「12/25（五）12:00～14:00 不收網路訂位」
String specialDayWhat(List<ReservationSpecialDay> save, List<String> Function(DateTime) slotsOf) {
  final days = dayRunsText([for (final d in save) d.day]);
  if (save.every((d) => d.closed)) return '$days不開放訂位';
  final off = {for (final d in save) ...d.closed ? slotsOf(d.day) : d.closedSlots};
  final all = sortSlots({for (final d in save) ...slotsOf(d.day)});
  return '$days${slotRunsText(off, all)} 不收網路訂位';
}

/// 清單上那一行：「不開放線上訂位・包場」「12:00～14:00 不收網路訂位・最多 8 組」
String specialDayLine(ReservationSpecialDay d, List<String> slots) => [
      if (d.closed) '不開放線上訂位' else if (closedSlotsText(d, slots) case final t?) t,
      if (!d.closed && d.maxGroups != null) '最多 ${d.maxGroups} 組',
      if (!d.closed && d.maxGuests != null) '最多 ${d.maxGuests} 位',
      if (!d.closed && d.maxLarge != null) '大桌 ${d.maxLarge} 組',
      if ((d.note ?? '').isNotEmpty) d.note!,
    ].join('・');

/// 「中午全關」「晚上全關」：下午 5 點前算中午，過半夜的算晚上；只有一邊有時段就不用分
({List<String> noon, List<String> evening}) splitNoon(List<String> slots) {
  final noon = [for (final t in slots) if (!beforeBizCutoff(minutesOf(t)) && minutesOf(t) < 17 * 60) t];
  return (noon: noon, evening: [for (final t in slots) if (!noon.contains(t)) t]);
}
