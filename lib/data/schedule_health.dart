// 班表頁健檢第一批（老闆 2026-11-16 核准）：純 Dart，給班表頁用、也給測試用。
//   * parseDayNumber：數字欄打錯不能當成空白存檔（C1）
//   * isMonthScheduled：「這個月排好了沒」改成看上班人次有沒有到需要的八成（A2；一格特休不算排好）
//   * editIssues：已公布的班表點格子改班，用跟自動排班同一套檢查器（B1）

import 'models.dart';
import 'shift_planner.dart';
import 'store_hours.dart' show StoreHours;

/// 數字欄：空白＝null；「8」「8.5」「８」「8天」都可以；其他字＝錯（ok=false），不能當成空白存檔。
/// [negative]：可以填負數（未休／補休的月底結餘，多休了幾天；Codex P2）
({bool ok, double? value}) parseDayNumber(String raw, {bool integer = false, bool negative = false}) {
  var s = raw.trim().replaceAll(RegExp(r'\s'), '');
  if (negative) s = s.replaceAll(RegExp('[－−–—]'), '-');
  const fw = '０１２３４５６７８９';
  for (var i = 0; i < 10; i++) {
    s = s.replaceAll(fw[i], '$i');
  }
  s = s.replaceAll('．', '.');
  if (s.isEmpty) return (ok: true, value: null);
  // 先判斷空白再拿掉單位：只打「天」不是空白，是打錯（Codex P2）
  s = s.replaceAll(RegExp(r'[天人號日]$'), '');
  final v = double.tryParse(s);
  if (v == null || (v < 0 && !negative) || !v.isFinite) return (ok: false, value: null);
  if (integer && v != v.roundToDouble()) return (ok: false, value: null);
  return (ok: true, value: v);
}

/// 那天要幾個人：特別日子 → 依星期 → 沒設就 3（跟自動排班一樣）
int dayNeed(DateTime month, int day, ShiftPlanSetup? s) =>
    s?.specialDays[day] ??
    s?.staffing[DateTime(month.year, month.month, day).weekday]?.need ??
    3;

/// 整個月要幾人次
int requiredShifts(DateTime month, ShiftPlanSetup? s) {
  final days = DateTime(month.year, month.month + 1, 0).day;
  var n = 0;
  for (var d = 1; d <= days; d++) {
    n += dayNeed(month, d, s);
  }
  return n;
}

/// 已經排的上班人次（顯示中的人；休、指休、特休不算）
int workedShifts(ShiftMonth m) {
  var n = 0;
  for (final p in m.people.where((p) => p.active)) {
    n += (m.marks[p.id] ?? const <int, String>{})
        .values
        .where(ShiftMonth.isOn)
        .length;
  }
  return n;
}

/// 這個月排好了沒（老闆 2026-11-16：上班人次到當月需要的八成才算；先點一天特休不算）
bool isMonthScheduled(ShiftMonth m, ShiftPlanSetup? s) {
  final need = requiredShifts(m.month, s);
  final worked = workedShifts(m);
  if (need <= 0) return worked > 0;
  return worked * 10 >= need * 8;
}

/// 班表頁正在看「這個月」時，要不要多一個「填下個月指休／可以上」的入口。
/// 原本要先按「下個月」才看得到入口，員工在這個月的畫面上找不到（班表頁盤點 2026-12-05；老闆 12/5 兩家店也開）。
/// 要顯示就回入口下面那一行說明，不顯示回 null。
///   * 老闆、店長：一直有（替大家填、劃特休不受截止日限制）
///   * 其他人：填寫截止日（含）以前才有；截止日讀不到就先顯示（進去填的時候資料庫照樣會擋）
/// [today]：今天（跟資料庫一樣看日曆上的日期）；[viewMonth]：班表頁正在看的月份。
String? nextMonthRequestHint({
  required bool manager,
  required DateTime today,
  required DateTime viewMonth,
  int? deadline,
  bool showExpired = false,
}) {
  if (viewMonth.year != today.year || viewMonth.month != today.month) return null;
  if (deadline == null) return '正職點指休、兼職點可以上，排班會照著排';
  if (manager && showExpired && today.day > deadline) return '${today.month}/$deadline 已截止，店長仍可代填';
  if (manager) return '替大家填，或請大家 ${today.month}/$deadline 前自己填';
  if (today.day > deadline) return null;
  return '${today.month}/$deadline 前填好，排班會照著排';
}

/// 已公布的班表點格子改成 [mark]：用自動排班的檢查器看這一格會不會出問題。
/// 回傳跟這一格有關的問題：level 0＝一定不行（指休排上班、另一家店有班），level 1＝違反排班條件。
/// 跨月連班沒有算（班表頁沒有讀上下個月）。
List<PlanIssue> editIssues({
  required ShiftMonth data,
  required ShiftPlanSetup setup,
  required String personId,
  required int day,
  required String? mark,
}) {
  if (!ShiftMonth.isOn(mark)) return const [];
  final days = data.days;
  final people = <PlanPerson>[
    for (final p in data.people.where((p) => p.active || p.id == personId))
      () {
        final r = setup.rules[p.id];
        final full = p.isFull && !(r?.planAsPart ?? false);
        return PlanPerson(
          id: p.id,
          name: p.label,
          full: full,
          offTarget: data.stats[p.id]?.shouldOff ??
              r?.monthOff ??
              (days * 9 / 31).roundToDouble(),
          minShifts: r?.minShifts,
          maxShifts: r?.maxShifts,
          maxConsecutive: r?.maxConsecutive ?? 6,
          noWeekdays: r?.noWeekdays ?? const {},
          marks: const ['V'],
          busy: setup.otherStoreDays[p.id] ?? const {},
        );
      }(),
  ];
  final entries = {
    for (final p in people)
      p.id: Map<int, String>.from(data.marks[p.id] ?? const <int, String>{}),
  };
  final hadMax = _hasMax(people, data, entries, personId);
  entries.putIfAbsent(personId, () => {})[day] = mark!;
  final check = validateSchedule(
    year: data.month.year,
    month: data.month.month,
    people: people,
    needByDay: {
      for (var d = 1; d <= days; d++) d: dayNeed(data.month, d, setup)
    },
    minFullByDay: const {},
    entries: entries,
    requests: setup.requests,
    pairRules: setup.pairRules,
  );
  return [
    for (final i in check.issues)
      if (i.level <= 1 &&
          ((i.days.contains(day) &&
                  (i.personId == personId || i.code == 'pair')) ||
              (i.code == 'max' && i.personId == personId && !hadMax)))
        i,
  ];
}

/// 換班（ops 0200）：兩格對調之後，這兩格會不會出問題（跟 [editIssues] 同一套檢查；
/// 看 A 格時先把 B 格換好、看 B 格時先把 A 格換好）。同一句問題只列一次。
List<PlanIssue> swapIssues({
  required ShiftMonth data,
  required ShiftPlanSetup setup,
  required String aPerson,
  required int aDay,
  required String bPerson,
  required int bDay,
}) {
  final a = data.mark(aPerson, aDay), b = data.mark(bPerson, bDay);
  ShiftMonth withCell(String person, int day, String? mark) {
    final marks = {for (final e in data.marks.entries) e.key: Map<int, String>.from(e.value)};
    final m = marks.putIfAbsent(person, () => {});
    if (mark == null) {
      m.remove(day);
    } else {
      m[day] = mark;
    }
    return ShiftMonth(data.month, data.people, marks, data.notes, data.stats, data.photos, data.draft, data.options);
  }

  final both = withCell(aPerson, aDay, b);
  final edits = [
    ...editIssues(data: withCell(bPerson, bDay, a), setup: setup, personId: aPerson, day: aDay, mark: b),
    ...editIssues(data: both, setup: setup, personId: bPerson, day: bDay, mark: a),
  ];
  // 少了一個班的那天（換成休或空白）：editIssues 不看下班的格子，另外看自訂規則（例：甲上班時乙也要上；Codex P2）
  final swapped = ShiftMonth(data.month, data.people, {
    for (final e in both.marks.entries) e.key: Map<int, String>.from(e.value),
  }, data.notes, data.stats, data.photos, data.draft, data.options);
  if (a == null) {
    swapped.marks[bPerson]?.remove(bDay);
  } else {
    swapped.marks.putIfAbsent(bPerson, () => {})[bDay] = a;
  }
  // editIssues 已經看過多了班的那天（含那天所有自訂規則）；這裡只看只少了班、沒多班的那天（Codex P2 第二輪：
  // 不要用日期去重，不然別條規則那天的舊問題會把新的蓋掉）
  final gainDays = {if (ShiftMonth.isOn(b)) aDay, if (ShiftMonth.isOn(a)) bDay};
  final loseDays = {if (!ShiftMonth.isOn(b)) aDay, if (!ShiftMonth.isOn(a)) bDay}.difference(gainDays);
  // 正職的班換成空白：空白不算休（月底休假天數對不上），提醒改成「休」（第四份報告 Q24）
  PlanIssue? blank(String person, int day, String? before, String? after) {
    if (!ShiftMonth.isOn(before) || after != null) return null;
    final p = data.people.where((x) => x.id == person).firstOrNull;
    if (p == null || !p.isFull || (setup.rules[person]?.planAsPart ?? false)) return null;
    return PlanIssue('blank', 1, '${p.label} ${data.month.month}/$day 換成空白，空白不算休；要休請改成「休」',
        personId: person, days: [day]);
  }

  final seen = <String>{};
  return [
    for (final i in [
      ...edits,
      ..._newPairIssues(data, swapped, setup, loseDays),
      ...[blank(aPerson, aDay, a, b), blank(bPerson, bDay, b, a)].whereType<PlanIssue>(),
    ])
      if (seen.add('${i.level}|${i.text}')) i,
  ];
}

/// 換班之後才違反的自訂規則（一起上班／不能同一天）：只看換到的那兩天、換之前沒違反的
List<PlanIssue> _newPairIssues(ShiftMonth before, ShiftMonth after, ShiftPlanSetup setup, Set<int> days) {
  final names = {for (final p in before.people) p.id: p.label};
  bool bad(ShiftMonth d, PairRule r, int day) {
    final a = ShiftMonth.isOn(d.mark(r.a, day)), b = ShiftMonth.isOn(d.mark(r.b, day));
    return r.isApart ? a && b : a && !b;
  }

  return [
    for (final r in setup.pairRules)
      if (names[r.a] != null && names[r.b] != null)
        for (final day in days.toList()..sort())
          if (bad(after, r, day) && !bad(before, r, day))
            PlanIssue(
                'pair',
                1,
                r.isApart
                    ? '${names[r.a]} 跟 ${names[r.b]} ${before.month.month}/$day 同一天上班（設定不能同一天）'
                    : '${names[r.a]} ${before.month.month}/$day 上班但 ${names[r.b]} 沒上（設定要一起上）',
                personId: r.a,
                days: [day]),
  ];
}

/// 改之前是不是已經超過最多天數（已經超過的就不再提醒）
bool _hasMax(List<PlanPerson> people, ShiftMonth data,
        Map<String, Map<int, String>> entries, String personId) =>
    validateSchedule(
      year: data.month.year,
      month: data.month.month,
      people: people,
      needByDay: const {},
      minFullByDay: const {},
      entries: entries,
    ).issues.any((i) => i.code == 'max' && i.personId == personId);

/// 點草稿的格子時，這個人這天在「填指休」填了什麼（off／on／special）：一句話；沒填回 null。
/// [full]：排班時算正職（正職說指休／想上班，兼職說不能上／可以上）；特休只有店長能劃（ops 0138）。
String? requestHint(String? kind, {required bool full}) => switch (kind) {
      'off' => full ? '這天指休' : '這天不能上',
      'on' => full ? '這天想上班' : '這天可以上',
      'special' => '這天劃了特休',
      _ => null,
    };

/// 照片辨識草稿套用前：資料庫會擋的格子（那天填了指休或劃了特休、另一家店那天有班；0113、0138）。
/// 整月套用只要有一格被擋就整批不寫，所以先在 App 列出全部，讓店長知道要改哪裡。
/// 照片上的新人員還沒有指休、也沒連到另一家店，不會被擋。
List<String> draftConflicts({
  required DateTime month,
  required Map<String, Map<int, String>> entries, // 人名 → 日 → 記號
  required List<ShiftPerson> people,
  required ShiftPlanSetup setup,
}) {
  final out = <String>[];
  final names = entries.keys.toList()..sort();
  for (final name in names) {
    final p = people.where((x) => x.name == name.trim()).firstOrNull;
    if (p == null) continue;
    final days = entries[name]!.keys.toList()..sort();
    for (final d in days) {
      if (!ShiftMonth.isOn(entries[name]![d])) continue;
      final req = setup.requests[p.id]?[d];
      if (req == 'off') out.add('${p.name} ${month.month}/$d 填了指休');
      // 店長劃的特休那天，資料庫一樣不讓排上班（ops 0138）
      if (req == 'special') out.add('${p.name} ${month.month}/$d 劃了特休');
      if (setup.otherStoreDays[p.id]?.contains(d) ?? false) out.add('${p.name} ${month.month}/$d 另一家店已經有班');
    }
  }
  return out;
}

/// 自動排班草稿下面那一欄的標題：問題（要改的）跟提醒分開數；公布前「還有 N 個問題沒處理」數的就是這裡的問題
/// （掌櫃全 10 情境重測 P2 #6-3：原本合在一起寫 43，公布時又說還有 40 個問題）
String issuesTitle(int problems, int reminders) => problems == 0
    ? '提醒（$reminders）'
    : (reminders == 0 ? '問題清單（$problems）' : '問題清單（$problems）・提醒（$reminders）');


/// 換班時正職、兼職互換的提醒（實測 1210 #11，老闆 2026-12-11 選「先提醒再讓他決定」，不擋）。
/// 同一個人換自己兩天、或兩個人身分一樣：回 null
String? swapKindNote(ShiftPerson a, ShiftPerson b) {
  if (a.id == b.id || a.isFull == b.isFull) return null;
  final full = a.isFull ? a : b, part = a.isFull ? b : a;
  return '${full.label}是正職、${part.label}是兼職：對調後正職會排到兼職的時段、兼職會排到正職的班別，'
      '薪資照各自的計薪方式算。確定要這樣換嗎？';
}

/// 營業時間內沒人上班的時段（BIZ-1218 #10：咖啡廳週三只排 12–20、16–20，08:00 開店沒人，人數卻顯示夠）。
/// [open]、[close] 是營業時間「HH:mm」（打烊比開門早＝過半夜）；[shifts] 是那天每個上班的人的時段「08:00-16:00」。
/// 回「08:00–12:00」這種字串（不到 30 分鐘的空檔不算）；營業時間沒設、看不懂回空的
List<String> uncoveredTimes(String? open, String? close, Iterable<String> shifts) {
  int? min(String? s) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(s ?? '');
    return m == null ? null : int.parse(m[1]!) * 60 + int.parse(m[2]!);
  }
  final o = min(open), c0 = min(close);
  if (o == null || c0 == null || o == c0) return const [];
  final c = c0 < o ? c0 + 1440 : c0;
  // 每個人的時段攤到營業那段時間上（過半夜的、隔天凌晨的都對得上）
  final cover = <(int, int)>[];
  for (final s in shifts) {
    // 兩頭班：中間空班那段不算有人（ops 0367）
    for (final (a, b) in ShiftSpan.parse(s)?.parts ?? const <(int, int)>[]) {
      for (final k in const [-1440, 0, 1440]) {
        final lo = a + k < o ? o : a + k, hi = b + k > c ? c : b + k;
        if (hi > lo) cover.add((lo, hi));
      }
    }
  }
  cover.sort((x, y) => x.$1.compareTo(y.$1));
  String t(int m) => '${((m ~/ 60) % 24).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  final gaps = <String>[];
  var at = o;
  for (final r in cover) {
    if (r.$1 > at && r.$1 - at >= 30) gaps.add('${t(at)}–${t(r.$1)}');
    if (r.$2 > at) at = r.$2;
  }
  if (c > at && c - at >= 30) gaps.add('${t(at)}–${t(c)}');
  return gaps;
}

/// 這一天營業時間裡沒人上班的時段：[times] 是那天每個上班的人幾點到幾點（班表頁、自動排班同一套）。
/// 沒設營業時間、公休、還沒排、有人的班沒設時間（算不出來）都回空的
List<String> nobodyTimes(StoreHours? hours, DateTime date, List<String?> times) =>
    hours == null || !hours.hasHours || times.isEmpty || times.any((t) => t == null || t.isEmpty)
        ? const []
        : [for (final (o, c) in hours.partsOn(date.weekday)) ...uncoveredTimes(o, c, times.whereType<String>())];

/// 兩個輸入入口與班表同一套跨夜規則。保留分鐘，不把 23:59 誤顯示成 24 小時。
final _manualRange = RegExp(r'^([01]\d|2[0-3]):[0-5]\d-([01]\d|2[0-3]):[0-5]\d$');
({String value, String preview, bool fullDay})? manualShiftRange(String raw) {
  final v = normShiftTime(raw);
  final rest = v.contains('|') ? ShiftSpan.parse(v) : null; // 班別有中間休息的（ops 0367）
  if (rest != null) return (value: v, preview: '${rest.text(nextDay: true)}，共 ${shiftDuration(rest.minutes)}', fullDay: false);
  if (!_manualRange.hasMatch(v)) return null;
  final a = v.substring(0, 5), b = v.substring(6);
  final minutes = (ShiftMonth.hoursOf(v, const {}) * 60).round();
  return (value: v, preview: '$a → ${a.compareTo(b) >= 0 ? '隔日 ' : ''}$b，共 ${shiftDuration(minutes)}', fullDay: a == b);
}

/// 全形冒號、～、空白都收
String normShiftTime(String raw) =>
    raw.trim().replaceAll('：', ':').replaceAll(RegExp(r'\s'), '').replaceAll(RegExp('[~～－—–]'), '-');

/// 「7 小時」「8.5 小時」「7 小時 15 分鐘」
String shiftDuration(int minutes) => minutes % 30 == 0
    ? '${minutes % 60 == 0 ? minutes ~/ 60 : minutes / 60} 小時'
    : '${minutes >= 60 ? '${minutes ~/ 60} 小時 ' : ''}${minutes % 60} 分鐘';

/// 打了兩段（11:00-14:00、17:00-21:00）：格子只放得下一段，要用班別（ops 0367）
bool twoPartRange(String raw) {
  final p = [for (final x in raw.split(RegExp(r'[、,，;；/＋+]')).map(normShiftTime)) if (x.isNotEmpty) x];
  return p.length > 1 && p.every(_manualRange.hasMatch);
}

/// 排班設定、自動排班及手動週表共用。停用班別不再分配人力。
Map<String, int> scheduleMarkNeed(StaffingNeed? s, List<String> codes) {
  final saved = s?.marks;
  if (saved != null) {
    final m = {for (final c in codes) c: saved[c] ?? 0};
    if (m.values.any((x) => x > 0) || saved.values.every((x) => x == 0)) return m;
  }
  return defaultMarkNeed(codes, s?.need ?? 3);
}

/// 當日人數夠也要看各班與最低正職數。跨夜時段用排班引擎的班別配對。
/// gaps：人數夠、但有一段時間少人（只有照班別設人數的店算得出來，[partialShiftGaps]）
({int need, List<String> notes, List<String> gaps}) scheduleDayCoverage(
    ShiftMonth data, int day, ShiftPlanSetup setup, {required bool byCode}) {
  final spec = setup.staffing[DateTime(data.month.year, data.month.month, day).weekday];
  final codes = byCode ? data.options?.codes ?? const <ShiftMarkOption>[] : const <ShiftMarkOption>[];
  final base = scheduleMarkNeed(spec, [for (final c in codes) c.mark]);
  final byMark = setup.specialDays.containsKey(day) ? scaleMarkNeed(base, setup.specialDays[day]!) : base;
  final need = byMark.isEmpty ? dayNeed(data.month, day, setup) : byMark.values.fold<int>(0, (a, b) => a + b);
  final people = data.people.where((p) => ShiftMonth.isOn(data.mark(p.id, day))).toList();
  final full = people.where((p) => p.isFull && !(setup.rules[p.id]?.planAsPart ?? false)).length;
  final minFull = (spec?.minFull ?? 0).clamp(0, need);
  final notes = <String>[];
  var gaps = const <String>[];
  if (byMark.isNotEmpty) {
    final times = {for (final c in data.options!.allCodes) c.mark: c.span};
    gaps = partialShiftGaps(byMark, [for (final p in people) data.mark(p.id, day)!], times);
    final count = <String, int>{};
    for (final p in people) {
      final slot = markSlotOf(data.mark(p.id, day)!, times);
      if (slot != null) count[slot] = (count[slot] ?? 0) + 1;
    }
    for (final c in codes) {
      final missing = (byMark[c.mark] ?? 0) - (count[c.mark] ?? 0);
      if (missing > 0) notes.add('${c.label ?? c.mark}少 $missing 人');
    }
  } else if (people.length < need) {
    notes.add('少 ${need - people.length} 人');
  }
  if (full < minFull) notes.add('缺正職 ${minFull - full} 人');
  return (need: need, notes: notes, gaps: gaps);
}
