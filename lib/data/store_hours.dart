// 營業時間與公休（ops 0215，修改清單 #37，老闆 2026-12-07；只在公版）：設一次，訂位和班表共用。
// 公休跟訂位設定的「每週公休」是同一個（資料庫兩邊同步）；自動排班遇到公休那天不排人。
import 'booking_profile.dart';
import 'repository.dart';
import 'reservation_models.dart';
import 'shift_planner.dart';

const _weekdayNames = ['一', '二', '三', '四', '五', '六', '日'];

/// 1＝週一 … 7＝週日
String weekdayName(int d) => '週${_weekdayNames[(d - 1).clamp(0, 6)]}';

class StoreHours {
  /// 每週公休（1＝週一 … 7＝週日，排好序）
  final List<int> closed;

  /// 營業時間 HH:mm；打烊比開門早＝過半夜。沒設是 null
  final String? open;
  final String? close;

  /// 公版的店才能在這裡改（兩家店照舊在訂位設定、班表各自設）
  final bool saas;
  const StoreHours(
      {this.closed = const [], this.open, this.close, this.saas = false});

  factory StoreHours.fromJson(Map<String, dynamic> j) => StoreHours(
        closed: [
          for (final x in (j['closed'] as List? ?? const [])) (x as num).toInt()
        ]..sort(),
        open: j['open'] as String?,
        close: j['close'] as String?,
        saas: j['saas'] == true,
      );

  bool get hasHours => open != null && close != null;
  bool get overnight => hasHours && close!.compareTo(open!) < 0;

  /// 「每週一、週二公休」／「沒有固定公休」
  String get closedText => closed.isEmpty
      ? '沒有固定公休'
      : '每${[for (final d in closed) weekdayName(d)].join('、')}公休';

  /// 「18:00–02:00（隔天）」；沒設是 null。時間中間放不斷行的記號
  String? get hoursText =>
      hasHours ? '$open⁠–⁠$close${overnight ? '（隔天）' : ''}' : null;

  /// 一行摘要：「18:00–02:00（隔天）・每週一公休」
  String get summary =>
      [if (hoursText != null) hoursText!, closedText].join('・');
}

/// 訂位頁「營業時間」那一列的內容（ops 0221，掌櫃功能測試 #8）：跟資料庫 app.booking_hours_text 同一套寫法。
/// 「每天 19:00～01:00」／「18:00～02:00（每週一、週二公休）」，中英日；沒設營業時間回 null
Map<String, String>? bookingHoursText(StoreHours h) {
  if (!h.hasHours) return null;
  final o = h.open!, c = h.close!;
  final t = '$o～$c';
  final days = (h.closed.toSet().where((d) => d >= 1 && d <= 7).toList()..sort());
  if (days.isEmpty) return {'zh': '每天 $t', 'en': 'Daily $o–$c', 'ja': '毎日 $t'};
  const en = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const ja = ['月', '火', '水', '木', '金', '土', '日'];
  return {
    'zh': '$t（每${[for (final d in days) weekdayName(d)].join('、')}公休）',
    'en': '$o–$c (closed ${[for (final d in days) en[d - 1]].join(', ')})',
    'ja': '$t（${[for (final d in days) ja[d - 1]].join('・')}曜定休）',
  };
}

/// 照營業時間改訂位頁資訊卡（跟資料庫 app.booking_hours_sync 同一套）：標題是「營業時間」的那一列換內容（位置、標題不動），
/// 沒有就加在最上面（已經 8 列不加）；[text] 是 null 時，[drop]（營業時間剛清掉）才拿掉那一列。沒有要改回傳原本那份
List<BookingInfoRow> syncHoursRow(List<BookingInfoRow> rows, Map<String, String>? text, {bool drop = false}) {
  bool isHours(BookingInfoRow r) => r.label['zh'] == '營業時間';
  if (text == null) {
    return drop && rows.any(isHours) ? [for (final r in rows) if (!isHours(r)) r] : rows;
  }
  if (rows.any(isHours)) return [for (final r in rows) isHours(r) ? BookingInfoRow(label: r.label, text: text) : r];
  if (rows.length >= 8) return rows;
  return [BookingInfoRow(label: const {'zh': '營業時間', 'en': 'Hours', 'ja': '営業時間'}, text: text), ...rows];
}

/// 自動排班用：公休的星期幾當作不用排人（只給這次排班算，不存回排班人力；取消公休就照原本的人數）。
/// 特別日子照特別日子的設定。
ShiftPlanSetup setupWithClosed(ShiftPlanSetup s, Iterable<int> closed) {
  final c = closed.toSet();
  if (c.isEmpty) return s;
  return ShiftPlanSetup(
    partWeekdayMarks: s.partWeekdayMarks,
    offPerDay: s.offPerDay,
    offMonthMax: s.offMonthMax,
    preferRun: s.preferRun,
    otherStoreDays: s.otherStoreDays,
    pairRules: s.pairRules,
    staffing: {
      for (var w = 1; w <= 7; w++)
        if (c.contains(w))
          w: const StaffingNeed(0, 0, {})
        else if (s.staffing[w] != null)
          w: s.staffing[w]!,
    },
    specialDays: s.specialDays,
    deadline: s.deadline,
    rules: s.rules,
    requests: s.requests,
  );
}

/// 排班要用的設定＋公休（公版）：自動排班、班表缺人的提醒都照這份算。公休讀不到就照原本的設定（不擋班表）。
/// 排班條件頁（改每天要幾人）不要用這個，不然會把公休那天的 0 人存回去。
Future<ShiftPlanSetup> shiftPlanSetupWithHours(Repository repo, String storeId, DateTime month) async {
  final s = await repo.shiftPlanSetup(storeId, month);
  // ops 0253 起兩家店也有營業時間與公休（老闆 2026-12-12）
  var out = s;
  try {
    final h = await repo.storeHours(storeId);
    if (h != null) out = setupWithClosed(out, h.closed);
  } catch (_) {}
  // 某一天公休（訂位的特殊日期標了公休）：那天也不排人（老闆 2026-12-12「設公休那天兩邊一起」）；
  // 排班條件的特別日子有設要幾人的，照特別日子（公休那天另外開）
  try {
    final first = DateTime(month.year, month.month);
    final last = DateTime(month.year, month.month + 1, 0);
    final days = await repo.specialDays(storeId, first, last);
    out = setupWithClosedDays(out, [
      for (final d in days)
        if (isClosedDay(d) && d.day.year == month.year && d.day.month == month.month) d.day.day
    ]);
  } catch (_) {}
  return out;
}

/// 某一天公休：那幾天當作要 0 人（特別日子已經設了要幾人的不動）
ShiftPlanSetup setupWithClosedDays(ShiftPlanSetup s, Iterable<int> days) {
  final add = {for (final d in days) if (!s.specialDays.containsKey(d)) d: 0};
  if (add.isEmpty) return s;
  return ShiftPlanSetup(
    partWeekdayMarks: s.partWeekdayMarks,
    offPerDay: s.offPerDay,
    offMonthMax: s.offMonthMax,
    preferRun: s.preferRun,
    otherStoreDays: s.otherStoreDays,
    pairRules: s.pairRules,
    staffing: s.staffing,
    specialDays: {...s.specialDays, ...add},
    deadline: s.deadline,
    rules: s.rules,
    requests: s.requests,
  );
}

/// 訂位時段落在營業時間外的（掌櫃功能測試第二輪 #2：開門改成 20:00，客人還訂得到 19:00、19:30）。
/// 打烊比開門早＝過半夜；跟開門同時算在裡面、跟打烊同時算外面（打烊才來訂不合理）。沒設營業時間回空的。
List<String> slotsOutsideHours(ReservationSettings s, String? open, String? close) {
  if (open == null || close == null) return const [];
  final om = minutesOf(open);
  var cm = minutesOf(close);
  if (cm <= om) cm += 1440;
  bool inside(String t) {
    var m = minutesOf(t);
    if (m < om) m += 1440;
    return m >= om && m < cm;
  }
  final all = {...s.slots, for (final l in s.weekdaySlotTimes.values) ...l};
  return [for (final t in all) if (!inside(t)) t]..sort((a, b) {
      int key(String t) {
        final m = minutesOf(t);
        return m < 6 * 60 ? m + 1440 : m; // 凌晨的排在後面
      }
      return key(a).compareTo(key(b));
    });
}

/// 拿掉 [drop] 那些時段後要存回訂位設定的欄位；拿掉後平常的時段一個都不剩＝null（不要存，請店家自己去改）。
/// 某個星期另設的時段全拿掉了，那天就照平常的時段。
Map<String, dynamic>? slotsWithout(ReservationSettings s, List<String> drop) {
  final d = drop.toSet();
  final keep = [for (final t in s.slots) if (!d.contains(t)) t];
  if (keep.isEmpty) return null;
  return {
    'slot_times': keep,
    'weekday_slot_times': {
      for (final e in s.weekdaySlotTimes.entries)
        if (e.value.any((t) => !d.contains(t))) '${e.key}': [for (final t in e.value) if (!d.contains(t)) t],
    },
  };
}


/// 某一天「公休」（不是包場）：訂位的特殊日期不開放、說明寫「公休」（營業時間與公休那一頁加的都是這樣）。
/// 包場、只是停掉線上訂位的日子照樣有營業，自動排班照排（Codex P2）
bool isClosedDay(ReservationSpecialDay d) => d.closed && (d.note?.contains('公休') ?? false);

/// 設成公休時的說明：原本有寫別的（例如「節日限定菜單」）就留著、前面加「公休・」（Codex P2）。
/// 那天原本就不開放（例如包場）的用「公休｜」，取消公休時照樣不開放（GPT CR-BK-11）。
/// 加了會超過 100 字（資料庫上限）就回 null：不截掉原文，請老闆先把那天的說明改短
String? closedNote(String? cur, {bool wasClosed = false}) {
  final c = cur?.trim() ?? '';
  if (c.contains('公休')) return c;
  if (wasClosed) {
    final v = '公休｜${c.isEmpty ? '不開放線上訂位' : c}';
    return v.length > 100 ? null : v;
  }
  if (c.isEmpty) return '公休';
  final v = '公休・$c';
  return v.length > 100 ? null : v;
}

/// 取消公休後那天還是不開放嗎：設公休之前那天就不開放（[closedNote] 用「公休｜」記著）
bool reopenedClosed(String? cur) => (cur?.trim() ?? '').startsWith('公休｜');

/// 沒有前況欄、也沒有「原本關閉」記號的舊公休無法判斷，交給店家選。
bool? closedAfterHoliday(ReservationSpecialDay d) =>
    d.closedBeforeHoliday ?? (reopenedClosed(d.note) ? true : null);

/// 取消公休後要留的說明：拿掉 [closedNote] 加的「公休」，原本自己寫的放回去；沒有就是 null
String? reopenedNote(String? cur) {
  final c = cur?.trim() ?? '';
  if (c.isEmpty || c == '公休') return null;
  if (c.startsWith('公休・') || c.startsWith('公休｜')) {
    final rest = c.substring(3).trim();
    return rest.isEmpty ? null : rest;
  }
  return c;
}

/// 只套用這次真的刪掉的時段，保留前頁新增但還沒存的時段。
void removeSavedSlots(List<String> slots, Map<int, List<String>> weekdays, Set<String> removed) {
  slots.removeWhere(removed.contains);
  weekdays.removeWhere((_, day) {
    if (day.isEmpty) return false;
    day.removeWhere(removed.contains);
    return day.isEmpty;
  });
}

/// 營業時間那一頁拿掉了哪些訂位時段（打開前、回來後資料庫存的比；一般時段和各星期的時段一起看）
Set<String> slotsRemovedBetween(ReservationSettings before, ReservationSettings after) {
  final had = {...before.slots, for (final l in before.weekdaySlotTimes.values) ...l};
  final has = {...after.slots, for (final l in after.weekdaySlotTimes.values) ...l};
  return had.difference(has);
}
