// 自動排班（老闆 2026-10-27，0073；2026-11-12 第二版，0098）
// 純 Dart（不用 Flutter），方便在 CI 用 `dart run tool/shift_plan_check.dart` 檢查。
//
// 第二版做法（老闆 2026-11-12 核定，ChatGPT 審過一輪）：
//   0. validateSchedule()：同一套檢查給「自動排、手動改格子、套用前」共用，回傳問題清單與字典序分數
//   1. 先排正職：每天先保證「正職至少幾人」，最難排的日子先排；再把每位正職補到該上的天數（補在最缺人的日子）
//   2. 再排兼職：最缺人、最少人能上的日子先排
//   3. 修補：缺正職→跟別天換班；缺人→換班；兼職沒到最少天數→跟天數多的人換
//   4. 一次算很多份（預設 40），用檢查器的分數挑最好的；排不滿就照實列出，不假裝排好
//   記號：有設「依星期的班別」就照星期，沒有就用第一個記號。
//   正職沒上班的日子：員工填指休的 → 指休，其他 → 休；兼職沒上班留空白。
//   員工填「指休」的日子、另一家店有班的日子一定不排；兼職有填「可以上」就只排那些天。
//   連續上班會接上個月月底、下個月月初已排的班一起算。

import 'dart:math';

import 'shift_span.dart';

int? _int(Object? v) => v == null ? null : int.tryParse('$v'.split('.').first);

/// 每個人的排班條件（shift_rules）
class ShiftRule {
  final String personId;
  final double? monthOff; // 正職每月休幾天（該月有填「應休」就用應休）
  final int? minShifts; // 每月最少上幾天
  final int? maxShifts; // 每月最多上幾天
  final int? maxConsecutive; // 最多連上幾天（沒填＝6）
  final Set<int> noWeekdays; // 固定不排（1＝週一…7＝週日）
  final List<String> marks; // 上班時排的記號／班別與上班時間（第一個優先）
  final String? note;
  final bool planAsPart; // 0074：班表上是正職，但排班時跟兼職一樣（不照應休、沒上班留空白）
  final Map<int, String> weekdayMarks; // 0098：依星期的班別與上班時間（1＝週一…7＝週日），沒設的星期用 marks 第一個
  final bool markCantWork; // 0186：正職也在班表標出填了「不能上」的日子（兼職一律標）
  const ShiftRule({
    required this.personId,
    this.planAsPart = false,
    this.markCantWork = false,
    this.monthOff,
    this.minShifts,
    this.maxShifts,
    this.maxConsecutive,
    this.noWeekdays = const {},
    this.marks = const [],
    this.weekdayMarks = const {},
    this.note,
  });

  factory ShiftRule.fromRow(Map<String, dynamic> r) => ShiftRule(
        personId: r['person_id'] as String,
        monthOff: r['month_off'] == null ? null : double.tryParse('${r['month_off']}'),
        minShifts: _int(r['min_shifts']),
        maxShifts: _int(r['max_shifts']),
        maxConsecutive: _int(r['max_consecutive']),
        noWeekdays: {for (final x in (r['no_weekdays'] as List?) ?? const []) if (_int(x) != null) _int(x)!},
        marks: [for (final x in (r['marks'] as List?) ?? const []) '$x'],
        note: r['note'] as String?,
        planAsPart: r['plan_as_part'] == true,
        markCantWork: r['mark_cant_work'] == true,
        weekdayMarks: {
          for (final e in ((r['weekday_marks'] as Map?) ?? const {}).entries)
            if (_int(e.key) != null && '${e.value}'.trim().isNotEmpty) _int(e.key)!: '${e.value}'.trim()
        },
      );

  Map<String, dynamic> toRow(String storeId) => {
        'person_id': personId,
        'store_id': storeId,
        'month_off': monthOff,
        'min_shifts': minShifts,
        'max_shifts': maxShifts,
        'max_consecutive': maxConsecutive,
        'no_weekdays': (noWeekdays.toList()..sort()),
        'marks': marks,
        'note': (note == null || note!.trim().isEmpty) ? null : note!.trim(),
        'plan_as_part': planAsPart,
        'mark_cant_work': markCantWork,
        'weekday_marks': {for (final e in weekdayMarks.entries) '${e.key}': e.value},
      };

  bool get isEmpty =>
      monthOff == null &&
      minShifts == null &&
      maxShifts == null &&
      maxConsecutive == null &&
      noWeekdays.isEmpty &&
      marks.isEmpty &&
      weekdayMarks.isEmpty &&
      !planAsPart &&
      !markCantWork &&
      (note == null || note!.isEmpty);
}

/// 自訂規則（老闆店長設）：apart＝兩個人不能同一天上班；with＝a 上班的日子 b 也要上班
class PairRule {
  final String id;
  final String a;
  final String b;
  final String kind; // apart／with
  const PairRule({this.id = '', required this.a, required this.b, required this.kind});
  bool get isApart => kind == 'apart';
  factory PairRule.fromRow(Map<String, dynamic> r) =>
      PairRule(id: r['id'] as String, a: r['person_a'] as String, b: r['person_b'] as String, kind: r['kind'] as String);
}

/// 每天需要幾人（依星期）
/// 排班條件「最多連上幾天」沒填時，自動排班照這個算
const defaultMaxConsecutive = 6;

class StaffingNeed {
  final int need;
  final int minFull; // 其中至少幾個正職
  /// 照班別設人數（公版試用報告 #19，ops 0191）：班別代碼 → 要幾人；null＝只設每天總人數。有設時 need＝加總
  final Map<String, int>? marks;
  const StaffingNeed(this.need, [this.minFull = 0, this.marks]);
  StaffingNeed.byMarks(Map<String, int> m, [this.minFull = 0])
      : marks = Map.unmodifiable(m),
        need = m.values.fold(0, (a, b) => a + b);
}

/// 資料庫 shift_staffing 一列 → 人力（mark_need 有值＝照班別設人數，ops 0191）
StaffingNeed staffingNeedFromRow(Map<String, dynamic> r) {
  final need = (r['need'] as num).toInt(), full = (r['min_full'] as num?)?.toInt() ?? 0;
  final m = r['mark_need'];
  if (m is! Map || m.isEmpty) return StaffingNeed(need, full);
  return StaffingNeed.byMarks({for (final e in m.entries) if (_int(e.value) != null) '${e.key}': _int(e.value)!}, full);
}

/// "HH:MM-HH:MM" → (開始, 結束) 的分鐘；結束比開始早＝過午夜（+24 小時）。看不懂回 null
(int, int)? _rangeMin(String? s) {
  final x = ShiftSpan.parse(s); // 兩頭班照整段算（ops 0367）
  return x == null ? null : (x.start, x.end);
}

/// 兩段時間重疊幾分鐘（過午夜的也算得到）
int _overlapMin((int, int) x, (int, int) y) {
  var best = 0;
  for (final k in const [-1440, 0, 1440]) {
    final lo = x.$1 > y.$1 + k ? x.$1 : y.$1 + k;
    final hi = x.$2 < y.$2 + k ? x.$2 : y.$2 + k;
    if (hi - lo > best) best = hi - lo;
  }
  return best;
}

/// 一個上班記號算哪一個班別（照班別設人數用；codeTimes：班別代碼 → 時段，照班別順序）：
/// 本身就是班別代碼 → 那個班別；時段（兼職）→ 跟它最像的班別（重疊的時間÷兩段合起來的時間，至少 0.3；
/// 一樣像的照班別順序）；其他（V、看不懂的）→ null，不算任何班別
String? markSlotOf(String mark, Map<String, String?> codeTimes) {
  if (codeTimes.containsKey(mark)) return mark;
  final r = _rangeMin(mark);
  if (r == null) return null;
  String? best;
  var bestJ = 0.0;
  for (final e in codeTimes.entries) {
    final c = _rangeMin(e.value);
    if (c == null) continue;
    final o = _overlapMin(r, c);
    if (o <= 0) continue;
    final j = o / ((r.$2 - r.$1) + (c.$2 - c.$1) - o);
    if (j >= 0.3 && (best == null || j > bestJ + 1e-9)) {
      best = e.key;
      bestJ = j;
    }
  }
  return best;
}

/// 人數夠、但有一段時間少人：早班 8–16 點要 1 人，只排到 12 點，人數還是 1/1（實測 2026-12-30 A02）。
/// [need] 每個班別要幾人；[marks] 那天上班的每一格；[codeTimes] 班別代碼 → 時段。回「12:00–16:00 少 1 人」。
/// 人數本來就少的不在這裡說（另外寫「早班少 1 人」）；有人看不出幾點上班就不猜；不到半小時的不提。
List<String> partialShiftGaps(Map<String, int> need, List<String> marks, Map<String, String?> codeTimes) {
  final count = <String, int>{};
  final on = <ShiftSpan>[];
  for (final m in marks) {
    final slot = markSlotOf(m, codeTimes);
    final span = ShiftSpan.parse(codeTimes.containsKey(m) ? codeTimes[m] : m);
    if (slot != null) count[slot] = (count[slot] ?? 0) + 1;
    if (span != null) {
      on.add(span);
    } else if (slot == null) {
      return const [];
    }
  }
  // 照人數以為有的：每個班別「要幾人」跟「排到幾人」取少的
  final want = [
    for (final e in need.entries)
      if (min(e.value, count[e.key] ?? 0) case final n when n > 0)
        if (ShiftSpan.parse(codeTimes[e.key]) case final c?)
          for (final (a, b) in c.parts) (a, b, n),
  ];
  int cover((int, int) p, int k) =>
      want.fold(0, (t, w) => t + max(0, min(p.$2 + k, w.$2) - max(p.$1 + k, w.$1)));
  final have = <(int, int)>[];
  for (final s in on) {
    // 過半夜的班：凌晨那一段對到前一天晚上的班
    var k = 0, best = -1;
    for (final x in const [0, 1440, -1440]) {
      final o = s.parts.fold(0, (t, p) => t + cover(p, x));
      if (o > best) (k, best) = (x, o);
    }
    for (final (a, b) in s.parts) {
      have.add((a + k, b + k));
    }
  }
  final cuts = {for (final (a, b, _) in want) ...[a, b], for (final (a, b) in have) ...[a, b]}.toList()..sort();
  final out = <String>[];
  var from = 0, lack = 0;
  void close(int at) {
    if (lack > 0 && at - from >= 30) out.add('${ShiftSpan.hm(from)}–${ShiftSpan.hm(at)} 少 $lack 人');
  }

  for (final (i, t) in cuts.indexed) {
    final g = i == cuts.length - 1
        ? 0
        : want.where((w) => w.$1 <= t && t < w.$2).fold(0, (n, w) => n + w.$3) - have.where((h) => h.$1 <= t && t < h.$2).length;
    if (max(g, 0) == lack) continue;
    close(t);
    (from, lack) = (t, max(g, 0));
  }
  return out;
}

/// 沒設排班條件、也沒有上個月的班可以參考的人，上班排哪些（公版；第一個優先）：店裡使用中的班別都能排。
/// 兼職排時段；沒有時段對得到的班別直接排班別代碼。
/// 測試報告 2026-12-23 D-06：原本正職只排前兩個班別、兼職只排第一個時段，午班整個月 0 人、兼職一個都沒排到
/// [codes]、[ranges] 使用中的；[codeTimes] 跟排班用的同一份（含停用的班別）
List<String> openPlanMarks(
    {required bool full, required List<String> codes, required List<String> ranges, required Map<String, String?> codeTimes}) {
  if (full) return codes;
  final covered = {for (final r in ranges) markSlotOf(r, codeTimes)};
  return [...ranges, for (final c in codes) if (!covered.contains(c)) c];
}

/// 整個月都沒有人能上的班別：有設人數，但每個人的排班條件（沒設就照上個月）都沒有它，怎麼排都是 0 人
List<String> marksNobodyCan(List<PlanPerson> people, Map<int, Map<String, int>> markNeed, Map<String, String?> codeTimes) {
  final can = <String?>{
    for (final p in people)
      for (final m in [...(p.marks.isEmpty ? const ['V'] : p.marks), ...p.weekdayMarks.values]) markSlotOf(m, codeTimes),
  };
  final need = {for (final d in markNeed.values) for (final e in d.entries) if (e.value > 0) e.key};
  return [for (final c in codeTimes.keys) if (need.contains(c) && !can.contains(c)) c];
}

/// 總人數照各班別的比例分（特別日子只設了總人數時用；資料庫 0191 改總人數時也是這樣分）：
/// 先照比例取整數，剩下的給小數部分大的（一樣大照班別順序）；原本都是 0 就平均分
Map<String, int> scaleMarkNeed(Map<String, int> base, int total) {
  if (base.isEmpty) return const {};
  final keys = base.keys.toList();
  if (total <= 0) return {for (final k in keys) k: 0};
  final sum = base.values.fold(0, (a, b) => a + b);
  if (sum == total) return Map.of(base);
  final w = {for (final k in keys) k: sum == 0 ? 1 : base[k]!};
  final ws = w.values.fold(0, (a, b) => a + b);
  final out = <String, int>{};
  final frac = <String, double>{};
  var used = 0;
  for (final k in keys) {
    final x = total * w[k]! / ws;
    out[k] = x.floor();
    frac[k] = x - x.floor();
    used += out[k]!;
  }
  final order = [...keys]..sort((a, b) {
      final c = frac[b]!.compareTo(frac[a]!);
      return c != 0 ? c : keys.indexOf(a).compareTo(keys.indexOf(b));
    });
  for (var i = 0; used < total; i++, used++) {
    final k = order[i % order.length];
    out[k] = out[k]! + 1;
  }
  return out;
}

/// 還沒照班別設人數的店（公版）：每天的總人數先分給前兩個班別（第一個多一個），其他班別 0
Map<String, int> defaultMarkNeed(List<String> codes, int total) {
  if (codes.isEmpty) return const {};
  if (codes.length == 1) return {codes.first: total};
  final a = (total + 1) ~/ 2;
  return {for (var i = 0; i < codes.length; i++) codes[i]: i == 0 ? a : (i == 1 ? total - a : 0)};
}

/// 照班別設人數的日子（至少一個班別要人）→ 要人的班別（照原本順序）；其他日子不在裡面
Map<int, Map<String, int>> _markDays(int days, Map<int, Map<String, int>> m) => {
      for (final e in m.entries)
        if (e.key >= 1 && e.key <= days && e.value.values.any((x) => x > 0))
          e.key: {for (final c in e.value.entries) if (c.value > 0) c.key: c.value}
    };

/// 每天要幾人：照班別設的日子＝各班別加總
Map<int, int> _effNeed(int days, Map<int, int> needByDay, Map<int, Map<String, int>> mk) => {
      for (var d = 1; d <= days; d++) d: mk[d]?.values.fold<int>(0, (a, b) => a + b) ?? (needByDay[d] ?? 0)
    };

/// 排記號用的班別分配：補滿最多缺，而且缺的分散在各班別（缺人的平方加總最小：午班、晚班各少一人比晚班少兩人好），
/// 一樣時照每個人的偏好順序（第一個最好）。人、班別都很少，用最小成本流（Bellman-Ford 找最短路）。
Map<int, String> _balancedAssign(List<List<String>> prefs, Map<String, int> need) {
  final codes = [for (final e in need.entries) if (e.value > 0) e.key];
  final w = prefs.length, cn = codes.length;
  final n = w + cn + 2, src = 0, snk = n - 1;
  final to = <int>[], cap = <int>[], cost = <int>[], nxt = <int>[];
  final head = List<int>.filled(n, -1);
  void edge(int u, int v, int c) {
    to.add(v);
    cap.add(1);
    cost.add(c);
    nxt.add(head[u]);
    head[u] = to.length - 1;
    to.add(u);
    cap.add(0);
    cost.add(-c);
    nxt.add(head[v]);
    head[v] = to.length - 1;
  }

  for (var i = 0; i < w; i++) {
    edge(src, 1 + i, 0);
    for (var r = 0; r < prefs[i].length; r++) {
      final ci = codes.indexOf(prefs[i][r]);
      if (ci >= 0) edge(1 + i, 1 + w + ci, r);
    }
  }
  // 第 k 個人補到的缺值多少：(要 − k + 1)² − (要 − k)²，乘 100 讓它一定比偏好重要
  for (var ci = 0; ci < cn; ci++) {
    final nd = need[codes[ci]]!;
    for (var k = 1; k <= nd; k++) {
      edge(1 + w + ci, snk, -100 * (2 * (nd - k) + 1));
    }
  }
  const inf = 1 << 30;
  while (true) {
    final dist = List<int>.filled(n, inf), prevE = List<int>.filled(n, -1);
    dist[src] = 0;
    for (var it = 0; it < n; it++) {
      var changed = false;
      for (var u = 0; u < n; u++) {
        if (dist[u] == inf) continue;
        for (var e = head[u]; e != -1; e = nxt[e]) {
          if (cap[e] > 0 && dist[u] + cost[e] < dist[to[e]]) {
            dist[to[e]] = dist[u] + cost[e];
            prevE[to[e]] = e;
            changed = true;
          }
        }
      }
      if (!changed) break;
    }
    if (dist[snk] >= 0) break;
    for (var v = snk; v != src; v = to[prevE[v] ^ 1]) {
      cap[prevE[v]] -= 1;
      cap[prevE[v] ^ 1] += 1;
    }
  }
  final out = <int, String>{};
  for (var i = 0; i < w; i++) {
    for (var e = head[1 + i]; e != -1; e = nxt[e]) {
      final v = to[e];
      if (e.isEven && v > w && v <= w + cn && cap[e] == 0) out[i] = codes[v - w - 1];
    }
  }
  return out;
}

/// 一天的班別分配（照班別設人數）：每個上班的人能排的班別（照偏好順序）→ 最多補滿幾個缺
class _Match {
  final Map<int, String> assign; // 第幾個人 → 分到的班別
  final Set<String> reach; // 再多一個能上這些班別的人，就能多補一個缺
  final int flow; // 補到幾個缺
  final int deficit; // 還缺幾個
  const _Match(this.assign, this.reach, this.flow, this.deficit);
}

_Match _matchDay(List<List<String>> slots, Map<String, int> need) {
  final cap = {for (final e in need.entries) if (e.value > 0) e.key: e.value};
  final mem = {for (final c in cap.keys) c: <int>[]};
  final assign = <int, String>{};
  bool aug(int w, Set<String> seen) {
    for (final c in slots[w]) {
      final m = mem[c];
      if (m == null || !seen.add(c)) continue;
      if (m.length < cap[c]!) {
        m.add(w);
        assign[w] = c;
        return true;
      }
      for (final u in List.of(m)) {
        if (aug(u, seen)) {
          m.remove(u);
          m.add(w);
          assign[w] = c;
          return true;
        }
      }
    }
    return false;
  }

  for (var w = 0; w < slots.length; w++) {
    aug(w, <String>{});
  }
  final reach = {for (final c in cap.keys) if (mem[c]!.length < cap[c]!) c};
  for (var changed = true; changed;) {
    changed = false;
    for (final e in assign.entries) {
      if (!reach.contains(e.value) && slots[e.key].any((x) => x != e.value && reach.contains(x))) {
        reach.add(e.value);
        changed = true;
      }
    }
  }
  return _Match(assign, reach, assign.length, cap.values.fold(0, (a, b) => a + b) - assign.length);
}

/// 排班條件頁的每日人力：剛讀到的已存設定為主，[edited] 那幾天（還沒存的修改）保留 [local] 的值。
/// 從 AI 助理回來時用：AI 改過、但本地沒動的那幾天要換成新的，不然按儲存會把 AI 的修改蓋回去（Codex P2）。
Map<int, StaffingNeed> mergeStaffing(
    Map<int, StaffingNeed> saved, Map<int, StaffingNeed> local, Set<int> edited) {
  return {
    for (var w = 1; w <= 7; w++)
      w: (edited.contains(w) ? local[w] : null) ?? saved[w] ?? const StaffingNeed(3, 1)
  };
}

/// 一個月的排班設定：條件、人力、員工填的想休／可上
class ShiftPlanSetup {
  final Map<int, StaffingNeed> staffing; // 星期（1～7）→ 人力
  final Map<int, int> specialDays; // 日 → 這天要幾人（特別日子）
  final int deadline; // 每月幾號前填好下個月
  final Map<String, ShiftRule> rules; // 人 → 條件（員工只讀得到自己的）
  final Map<String, Map<int, String>> requests; // 人 → 日 → off／on／special（店長劃的特休，ops 0138）
  final List<PairRule> pairRules; // 自訂規則（只有老闆店長讀得到）
  final int? preferRun; // 0098：盡量不要連上超過幾天（null＝不設；硬上限仍是每人的最多連上）
  final Map<String, Set<int>> otherStoreDays; // 0098：人 → 這個月在另一家店有班的日子（只有老闆店長拿得到）
  final int? offPerDay; // 0150：同一天最多幾位正職指休（null＝不限）
  final int? offMonthMax; // 0150：一位正職每月最多指休幾天（null＝不限）
  /// 0174：兼職的預設上班時段，星期（1～7）→ 時段；null＝資料庫還沒有這個設定（設定畫面不顯示）
  final Map<int, String>? partWeekdayMarks;
  const ShiftPlanSetup({
    this.partWeekdayMarks,
    this.offPerDay = 1,
    this.offMonthMax = 5,
    this.preferRun,
    this.otherStoreDays = const {},
    this.pairRules = const [],
    this.staffing = const {},
    this.specialDays = const {},
    this.deadline = 20,
    this.rules = const {},
    this.requests = const {},
  });

  /// 這個月的填寫截止日（上個月的 deadline 號）
  static DateTime deadlineFor(DateTime month, int deadline) => DateTime(month.year, month.month - 1, deadline);
}

/// 存在資料庫的排班草稿（0098；只有老闆店長看得到，公布後自動清掉）
class ShiftPlanDraft {
  final Map<String, Map<int, String>> plan; // 人 → 日 → 記號
  final Map<String, Set<int>> locked; // 人 → 手動改過的日子（再排一次不動）
  final String? updatedName;
  final DateTime? updatedAt;
  /// 資料庫的修改時間原字串：存草稿、公布時帶著比，別人存了新的草稿不會被蓋掉、刪掉（GPT CR-HR-11）
  final String? updatedAtRaw;
  const ShiftPlanDraft(this.plan, this.locked, this.updatedName, this.updatedAt, {this.updatedAtRaw});

  factory ShiftPlanDraft.fromRow(Map<String, dynamic> r) => ShiftPlanDraft(
        {
          for (final e in ((r['plan'] as Map?) ?? const {}).entries)
            '${e.key}': {
              for (final d in ((e.value as Map?) ?? const {}).entries)
                if (_int(d.key) != null && '${d.value}'.isNotEmpty) _int(d.key)!: '${d.value}'
            }
        },
        {
          for (final e in ((r['locked'] as Map?) ?? const {}).entries)
            '${e.key}': {for (final d in (e.value as List?) ?? const []) if (_int(d) != null) _int(d)!}
        },
        r['updated_name'] as String?,
        DateTime.tryParse('${r['updated_at'] ?? ''}')?.toLocal(),
        updatedAtRaw: r['updated_at'] as String?,
      );
}

/// 草稿 JSON 另外記下開啟時的主班表，讓下次接著排時能分辨是誰改了哪一格。
/// @base: 不可能是員工 UUID。舊版只取人員名單裡的鍵。公布一律只傳人員的格子。
Map<String, Map<int, String>> snapshotPlanDraft(
  Map<String, Map<int, String>> entries,
  Map<String, Map<int, String>> live,
) => {
  for (final id in entries.keys) ...{
    id: {...entries[id]!},
    '@base:$id': {...?live[id]},
  },
};

typedef PlanConflict = ({String id, int day, String? draft, String? live});

/// 過去格以主班表為準，未來格只保護儲存後有異動的部分。舊草稿沒有基準，
/// 主班表已有值的格子也先保護，店長可以逐格選回原先的草稿。
({Map<String, Map<int, String>> entries, List<PlanConflict> conflicts}) restorePlanDraft({
  required Iterable<String> ids,
  required int days,
  required int past,
  required ShiftPlanDraft saved,
  required Map<String, Map<int, String>> live,
}) {
  final rows = <String, Map<int, String>>{};
  final conflicts = <PlanConflict>[];
  for (final id in ids) {
    final row = rows[id] = <int, String>{};
    final base = saved.plan['@base:$id'];
    for (var d = 1; d <= days; d++) {
      final draft = saved.plan[id]?[d];
      final now = live[id]?[d];
      final changed = base == null ? now != null : now != base[d];
      final conflict = changed && now != draft;
      if (d > past && conflict) {
        conflicts.add((id: id, day: d, draft: draft, live: now));
      }
      final value = d <= past || conflict ? now : draft;
      if (value != null && value.isNotEmpty) row[d] = value;
    }
  }
  return (entries: rows, conflicts: conflicts);
}

/// 只補缺班時只讓可排的空格進入候選。支援人員及最後工作日後的格子
/// 不得新增班，也不能偷偷還原或清掉已有的草稿。
Map<int, String> fixedDraftGaps({
  required Map<int, String> draft,
  required Map<int, String> live,
  required Set<int> locked,
  required int days,
  required int past,
  required bool supportOnly,
  required int? leaveAfter,
  int hireFrom = 1,
}) {
  final row = {...draft};
  for (var d = 1; d <= days; d++) {
    if (d <= past) {
      row[d] = live[d] ?? '';
    } else if (supportOnly || locked.contains(d) || d < hireFrom || (leaveAfter != null && d > leaveAfter)) {
      row[d] ??= '';
    }
  }
  return row;
}

/// 排班用的人
class PlanPerson {
  final String id;
  final String name;
  final bool full;
  final double offTarget; // 正職這個月要休幾天
  final int? minShifts;
  final int? maxShifts;
  final int maxConsecutive;
  final Set<int> noWeekdays;
  final List<String> marks; // 上班記號（至少一個）
  final Map<int, String> weekdayMarks; // 依星期的班別（1～7）
  final int? preferRun; // 盡量不要連上超過幾天
  final int prevRun; // 上個月月底已經連上幾天
  final int nextRun; // 下個月月初已排好連上幾天
  final Set<int> busy; // 這幾天在另一家店有班（一定不排）
  const PlanPerson({
    required this.id,
    required this.name,
    required this.full,
    this.offTarget = 0,
    this.minShifts,
    this.maxShifts,
    this.maxConsecutive = 6,
    this.noWeekdays = const {},
    required this.marks,
    this.weekdayMarks = const {},
    this.preferRun,
    this.prevRun = 0,
    this.nextRun = 0,
    this.busy = const {},
  });
}

/// 排班設定那一列 → 兼職預設時段（0174）。有那一列卻沒有這一欄＝資料庫還沒更新（null）；
/// 沒有那一列時這裡當作沒設（空的），連資料庫時由 repository 另外確認有沒有這一欄
Map<int, String>? partWeekdayMarksFromRow(Map<String, dynamic>? r) {
  if (r == null) return const {};
  if (!r.containsKey('part_weekday_marks')) return null;
  return {
    for (final e in ((r['part_weekday_marks'] as Map?) ?? const {}).entries)
      if (int.tryParse('${e.key}') case final w? when w >= 1 && w <= 7) w: '${e.value}',
  };
}

/// 兼職預設時段的一行摘要：日一二三四 18:00~01:30・五六 18:00~02:30（同一個時段的星期放一起，從週日排起）
String partWeekdaySummary(Map<int, String> m) {
  if (m.isEmpty) return '沒設';
  final groups = <String, String>{};
  for (final w in const [7, 1, 2, 3, 4, 5, 6]) {
    final v = m[w];
    if (v != null) groups[v] = '${groups[v] ?? ''}${const ['一', '二', '三', '四', '五', '六', '日'][w - 1]}';
  }
  return groups.entries.map((e) => '${e.value} ${e.key.replaceFirst('-', '~')}').join('・');
}

/// 自動排班時這個人依星期用的班別（0174），一天一天看：
/// * 兼職個人指定了那天的班別與上班時間（不是 V）→ 照個人的。
/// * 個人指定那天 V → 換成那天的兼職預設時段（沒設就照舊 V）。
/// * 那天沒指定、平常班別也沒指定或是 V → 用那天的兼職預設時段。
/// 正職（含「排班時當兼職」的正職）不套用。停用的班別不用；預設時段只用 valid 裡還在清單上的（停用、刪掉、改名的不用）。
Map<int, String> planWeekdayMarks({
  required bool part,
  required List<String> ruleMarks,
  required Map<int, String> ruleWeekdayMarks,
  Map<int, String> partDefault = const {},
  Set<String> hidden = const {},
  Set<String> valid = const {},
}) {
  final def = part
      ? {for (final e in partDefault.entries) if (!hidden.contains(e.value) && valid.contains(e.value)) e.key: e.value}
      : const <int, String>{};
  final baseV = ruleMarks.isEmpty || ruleMarks.first == 'V';
  return {
    for (var w = 1; w <= 7; w++)
      if (ruleWeekdayMarks[w] case final own? when !hidden.contains(own))
        w: own == 'V' ? (def[w] ?? own) : own
      else if (baseV && def[w] != null)
        w: def[w]!,
  };
}

/// 過去班表最常排的上班記號（最多 3 個，多的排前面），沒設排班條件時當平常班別。
/// 停用的班別不算；stale（店家兼職預設時段裡、已經不在時段清單上的）也不算，
/// 不然套用過預設時段之後再把它刪掉，還會從歷史班表帶回來（程式審查 P2）。
/// 只排除這些：手動填在格子裡的「其他時段」本來就不在清單上，照舊算（程式審查第三輪 P2）。
List<String> usualWorkMarks(Iterable<Map<int, String>> months, {Set<String> hidden = const {}, Set<String> stale = const {}}) {
  final c = <String, int>{};
  for (final row in months) {
    for (final m in row.values) {
      if (_isWork(m) && !hidden.contains(m) && !stale.contains(m)) c[m] = (c[m] ?? 0) + 1;
    }
  }
  final ms = c.keys.toList()..sort((a, b) => c[b]!.compareTo(c[a]!));
  return ms.take(3).toList();
}

/// 店家兼職預設時段裡已經失效（不在現行時段清單上）的時段；V 不算失效
Set<String> stalePartDefaults(Map<int, String> partDefault, Iterable<String> ranges) {
  final ok = ranges.toSet();
  return {for (final m in partDefault.values) if (m != 'V' && !ok.contains(m)) m};
}

/// 檢查出來的一個問題。level：0＝一定不行（擋套用）、1＝違反排班條件、2＝缺人、3＝提醒
class PlanIssue {
  final String code;
  final int level;
  final String text;
  final String? personId;
  final List<int> days;
  const PlanIssue(this.code, this.level, this.text, {this.personId, this.days = const []});
}

/// 檢查結果（自動排、手動改、套用前共用）
class PlanCheck {
  final List<PlanIssue> issues;
  final Map<int, int> staffed; // 日 → 上班人數
  final Map<int, int> fulls; // 日 → 正職人數
  final Map<String, int> workDays; // 人 → 上班天數
  final Map<String, int> restDays; // 人 → 休＋指休天數
  final Map<String, int> targets; // 正職 → 該上幾天
  final List<int> score; // 字典序，越小越好
  /// 照班別設人數的日子：日 → 班別 → 排到幾人（0191）
  final Map<int, Map<String, int>> markStaffed;
  /// 人數夠、但有一段時間少人的日子（[partialShiftGaps]）
  final Map<int, List<String>> partial;
  const PlanCheck(this.issues, this.staffed, this.fulls, this.workDays, this.restDays, this.targets, this.score,
      {this.markStaffed = const {}, this.partial = const {}});

  int count(int level) => issues.where((i) => i.level == level).length;

  /// 沒有「一定不行」的問題（可以套用；缺人、提醒要另外確認）
  bool get canApply => issues.every((i) => i.level != 0);

  /// 完全沒問題（提醒不算）
  bool get clean => issues.every((i) => i.level >= 3);

  /// 有問題的格子（'人|日'）→ 最嚴重的等級
  Map<String, int> get badCells {
    final m = <String, int>{};
    for (final i in issues) {
      if (i.personId == null || i.level > 1) continue;
      for (final d in i.days) {
        final k = '${i.personId}|$d';
        if (!m.containsKey(k) || m[k]! > i.level) m[k] = i.level;
      }
    }
    return m;
  }

  /// 缺人或缺正職的日子
  Set<int> get shortDays => {for (final i in issues) if (i.level == 2) ...i.days};
}

class PlanResult {
  final Map<String, Map<int, String>> entries; // 人 → 日 → 記號（只含列出的人）
  final Map<int, int> staffed; // 日 → 排到幾人
  final Map<int, int> need; // 日 → 需要幾人
  final Map<String, int> workDays; // 人 → 上班天數
  final List<String> warnings;
  final PlanCheck? check;
  final int tries; // 一共算了幾份
  const PlanResult(this.entries, this.staffed, this.need, this.workDays, this.warnings, {this.check, this.tries = 1});
}

bool _isWork(String? m) => m != null && m.isNotEmpty && !awayMarks.contains(m);

/// 是不是上班的記號（休、指休、特休、病假、事假、空白以外都算）
bool isWorkMark(String? m) => _isWork(m);

const _wdName = '一二三四五六日';

int _fullTarget(PlanPerson p, int days, Map<int, String> row) => max(0, days - p.offTarget.round() - leaveDaysIn(row));

/// 特休、病假、事假一共幾天：不算在應休裡，那幾天也不會再排班
int leaveDaysIn(Map<int, String> row) => row.values.where((m) => m == '特休' || absenceMarks.contains(m)).length;

/// 把連續的日子寫成 3～5、8、10～11
String _dayList(int month, List<int> ds) {
  final s = [...ds]..sort();
  final parts = <String>[];
  for (var i = 0; i < s.length;) {
    var j = i;
    while (j + 1 < s.length && s[j + 1] == s[j] + 1) {
      j++;
    }
    parts.add(i == j ? '${s[i]}' : '${s[i]}～${s[j]}');
    i = j + 1;
  }
  return '$month/${parts.join('、')}';
}

/// 檢查一份班表。entries：人 → 日 → 記號（要檢查的整個月；沒列的人不檢查）。
/// [nobody]：那天這些記號排下去，營業時間裡哪幾段沒人（跟班表頁同一套；沒給、算不出來就不說）。
PlanCheck validateSchedule({
  required int year,
  required int month,
  required List<PlanPerson> people,
  required Map<int, int> needByDay,
  required Map<int, int> minFullByDay,
  required Map<String, Map<int, String>> entries,
  Map<String, Map<int, String>> requests = const {},
  List<PairRule> pairRules = const [],
  Map<int, Map<String, int>> markNeedByDay = const {},
  Map<String, String?> codeTimes = const {},
  Map<String, String> markLabels = const {},
  List<String> Function(int day, List<String> marks)? nobody,
}) {
  final days = DateTime(year, month + 1, 0).day;
  int wd(int d) => DateTime(year, month, d).weekday;
  String dl(int d) => '$month/$d（${_wdName[wd(d) - 1]}）';
  // 訊息裡的班別：有中文名稱（公版，ops 0196）寫名稱，跟班表格子一樣；沒有就寫代碼
  String ml(String c) => markLabels[c] ?? c;
  final markNeed = _markDays(days, markNeedByDay);
  needByDay = _effNeed(days, needByDay, markNeed);
  final slotMemo = <String, String?>{};
  String? slotOf(String m) => slotMemo.containsKey(m) ? slotMemo[m] : (slotMemo[m] = markSlotOf(m, codeTimes));
  final issues = <PlanIssue>[];
  final work = <String, Set<int>>{
    for (final p in people)
      p.id: {
        for (final e in (entries[p.id] ?? const <int, String>{}).entries)
          if (e.key >= 1 && e.key <= days && _isWork(e.value)) e.key
      }
  };
  final staffed = <int, int>{}, fulls = <int, int>{};
  for (var d = 1; d <= days; d++) {
    staffed[d] = people.where((p) => work[p.id]!.contains(d)).length;
    fulls[d] = people.where((p) => p.full && work[p.id]!.contains(d)).length;
  }
  var hard = 0, rule = 0, fullShort = 0, short = 0, dev = 0, over = 0, soft = 0;
  final targets = <String, int>{};
  final restDays = <String, int>{};

  for (final p in people) {
    final row = entries[p.id] ?? const <int, String>{};
    final w = work[p.id]!;
    final req = requests[p.id] ?? const <int, String>{};
    restDays[p.id] = row.entries.where((e) => e.key >= 1 && e.key <= days && (e.value == '休' || e.value == '指休')).length;

    final offBad = [for (final d in w) if (req[d] == 'off' || req[d] == 'special') d]..sort();
    if (offBad.isNotEmpty) {
      hard += offBad.length;
      issues.add(PlanIssue('off', 0, '${p.name} ${_dayList(month, offBad)} 填了指休或特休卻排上班', personId: p.id, days: offBad));
    }
    final busyBad = [for (final d in w) if (p.busy.contains(d)) d]..sort();
    if (busyBad.isNotEmpty) {
      hard += busyBad.length;
      issues.add(PlanIssue('busy', 0, '${p.name} ${_dayList(month, busyBad)} 另一家店已經有班', personId: p.id, days: busyBad));
    }
    final wdBad = [for (final d in w) if (p.noWeekdays.contains(wd(d))) d]..sort();
    if (wdBad.isNotEmpty) {
      rule += wdBad.length;
      issues.add(PlanIssue('weekday', 1, '${p.name} ${_dayList(month, wdBad)} 是固定不排的星期', personId: p.id, days: wdBad));
    }
    if (!p.full && req.values.any((v) => v == 'on')) {
      final notOn = [for (final d in w) if (req[d] != 'on') d]..sort();
      if (notOn.isNotEmpty) {
        rule += notOn.length;
        issues.add(PlanIssue('notOn', 1, '${p.name} ${_dayList(month, notOn)} 沒填可以上', personId: p.id, days: notOn));
      }
    }
    // 連續上班（接上個月月底、下個月月初）
    for (var d = 1; d <= days; d++) {
      if (!w.contains(d) || w.contains(d - 1)) continue;
      var e = d;
      while (w.contains(e + 1)) {
        e++;
      }
      final len = e - d + 1 + (d == 1 ? p.prevRun : 0) + (e == days ? p.nextRun : 0);
      final ds = [for (var x = d; x <= e; x++) x];
      if (len > p.maxConsecutive) {
        rule += len - p.maxConsecutive;
        final cross = (d == 1 && p.prevRun > 0) ? '（含上個月月底 ${p.prevRun} 天）' : ((e == days && p.nextRun > 0) ? '（含下個月月初 ${p.nextRun} 天）' : '');
        issues.add(PlanIssue('run', 1, '${p.name} ${_dayList(month, ds)} 連上 $len 天$cross，最多 ${p.maxConsecutive} 天',
            personId: p.id, days: ds));
      } else if (p.preferRun != null && len > p.preferRun!) {
        soft += (len - p.preferRun!) * 3;
        issues.add(PlanIssue('pref', 3, '${p.name} ${_dayList(month, ds)} 連上 $len 天（盡量不超過 ${p.preferRun} 天）', personId: p.id));
      }
    }
    if (p.full) {
      final t = _fullTarget(p, days, row);
      targets[p.id] = t;
      if (p.maxShifts != null && w.length > p.maxShifts!) {
        rule += w.length - p.maxShifts!;
        issues.add(PlanIssue('max', 1, '${p.name} 排了 ${w.length} 天，超過最多 ${p.maxShifts} 天', personId: p.id));
      }
      if (w.length < t) {
        dev += t - w.length;
        issues.add(PlanIssue('target', 3, '${p.name} 排 ${w.length} 天，比該上的 $t 天少 ${t - w.length} 天（會多休）', personId: p.id));
      } else if (w.length > t) {
        dev += w.length - t;
        issues.add(PlanIssue('target', 3, '${p.name} 排 ${w.length} 天，比該上的 $t 天多 ${w.length - t} 天（休不到應休）', personId: p.id));
      }
    } else {
      if (p.maxShifts != null && w.length > p.maxShifts!) {
        rule += w.length - p.maxShifts!;
        issues.add(PlanIssue('max', 1, '${p.name} 排了 ${w.length} 天，超過最多 ${p.maxShifts} 天', personId: p.id));
      }
      if (p.minShifts != null && w.length < p.minShifts!) {
        dev += p.minShifts! - w.length;
        issues.add(PlanIssue('min', 3, '${p.name} 只排到 ${w.length} 天（最少要 ${p.minShifts} 天）', personId: p.id));
      }
    }
    // 班別跟「依星期的班別」不一樣（只算分數，不列出來）
    for (final d in w) {
      final want = p.weekdayMarks[wd(d)];
      if (want != null && row[d] != want) soft += 1;
    }
  }

  final names = {for (final p in people) p.id: p.name};
  for (final r in pairRules) {
    final a = names[r.a], b = names[r.b];
    if (a == null || b == null) continue;
    final bad = [
      for (var d = 1; d <= days; d++)
        if (r.isApart ? work[r.a]!.contains(d) && work[r.b]!.contains(d) : work[r.a]!.contains(d) && !work[r.b]!.contains(d)) d
    ];
    if (bad.isEmpty) continue;
    rule += bad.length;
    issues.add(PlanIssue('pair', 1,
        r.isApart ? '$a 跟 $b ${_dayList(month, bad)} 同一天上班（設定不能同一天）' : '$a ${_dayList(month, bad)} 上班但 $b 沒上（設定要一起上）',
        personId: r.a, days: bad));
  }

  // 缺人、缺正職用平方算分數：同樣少幾個人，分散在幾天比集中在同一天好（例：兩位正職不要同一天休）
  final markStaffed = <int, Map<String, int>>{};
  final partial = <int, List<String>>{};
  for (var d = 1; d <= days; d++) {
    final need = needByDay[d] ?? 0;
    final mf = min(minFullByDay[d] ?? 0, need);
    final s = staffed[d]!;
    final off = [for (final p in people) if (requests[p.id]?[d] == 'off') p.name];
    final offNote = off.isEmpty ? '' : '（指休：${off.join('、')}）';
    final mn = markNeed[d];
    if (mn == null) {
      if (s < need) {
        short += (need - s) * (need - s);
        issues.add(PlanIssue('short', 2, '${dl(d)}少 ${need - s} 人$offNote', days: [d]));
      } else if (s > need) {
        over += s - need;
        // 不用排人（公休、或那天設 0 人）卻有人上班：列成要處理的問題，不能說「沒有問題」
        // （GPT63-03：已經排好班才加公休，保留已排好的格子，兩個人照樣上班，結論卻寫沒有問題）
        issues.add(need == 0
            ? PlanIssue('closedWork', 1, '${dl(d)}公休（不用排人）卻排了 $s 人上班：要營業就把那天改回營業，不然請清掉那幾格', days: [d])
            : PlanIssue('over', 3, '${dl(d)}多排 ${s - need} 人（要 $need 人）', days: [d]));
      }
    } else {
      // 照班別設人數：每個班別各自算（兼職的時段算進最像的班別）
      final cov = {for (final c in mn.keys) c: 0};
      var other = 0;
      for (final p in people) {
        if (!work[p.id]!.contains(d)) continue;
        final c = slotOf(entries[p.id]![d]!);
        if (c != null && cov.containsKey(c)) {
          cov[c] = cov[c]! + 1;
        } else {
          other++;
        }
      }
      markStaffed[d] = cov;
      final gaps = partialShiftGaps(mn, [for (final p in people) if (work[p.id]!.contains(d)) entries[p.id]![d]!], codeTimes);
      if (gaps.isNotEmpty) partial[d] = gaps;
      final lack = [for (final c in mn.keys) if (cov[c]! < mn[c]!) c];
      if (lack.isNotEmpty) {
        for (final c in lack) {
          short += (mn[c]! - cov[c]!) * (mn[c]! - cov[c]!);
        }
        issues.add(PlanIssue('short', 2, '${dl(d)}${lack.map((c) => '${ml(c)} 少 ${mn[c]! - cov[c]!} 人').join('、')}$offNote', days: [d]));
      }
      final extra = [for (final c in mn.keys) if (cov[c]! > mn[c]!) c];
      final ov = extra.fold<int>(0, (a, c) => a + cov[c]! - mn[c]!) + other;
      if (ov > 0) {
        over += ov;
        issues.add(PlanIssue('over', 3,
            '${dl(d)}多排：${[for (final c in extra) '${ml(c)} ${cov[c]! - mn[c]!} 人', if (other > 0) '不在要排的班別 $other 人'].join('、')}', days: [d]));
      }
    }
    if (fulls[d]! < mf) {
      fullShort += (mf - fulls[d]!) * (mf - fulls[d]!);
      issues.add(PlanIssue('noFull', 2, '${dl(d)}正職只有 ${fulls[d]} 人（至少要 $mf 人）', days: [d]));
    }
  }

  // 人數夠、營業時間裡卻有一段沒人（原本公布後班表頁才說；GPT 驗收 ZD30-02）。同一段少人的不再說一次
  if (nobody != null) {
    for (var d = 1; d <= days; d++) {
      final need = needByDay[d] ?? 0;
      if (need == 0 || staffed[d]! < need) continue; // 那天不用排人；人數本來就少，另外說
      final none = nobody(d, [for (final p in people) if (work[p.id]!.contains(d)) entries[p.id]![d]!]);
      if (none.isEmpty) continue;
      partial[d] = [
        '${none.join('、')} 沒人上班',
        for (final g in partial[d] ?? const <String>[])
          if (!none.any((n) => g.startsWith('$n '))) g
      ];
    }
  }

  // 每天都一樣的合成一條
  final sameGap = <String, List<int>>{};
  partial.forEach((d, g) => sameGap.putIfAbsent(g.join('、'), () => []).add(d));
  sameGap.forEach((g, ds) => issues.add(PlanIssue('partial', 3, '${_dayList(month, ds)} 人數夠，但 $g', days: ds)));

  // 兼職之間差太多（只算分數）
  final parts = [for (final p in people) if (!p.full && p.minShifts == null && p.maxShifts == null) work[p.id]!.length];
  if (parts.length > 1) soft += parts.reduce(max) - parts.reduce(min);

  issues.sort((a, b) => a.level.compareTo(b.level));
  return PlanCheck(issues, staffed, fulls, {for (final p in people) p.id: work[p.id]!.length}, restDays, targets,
      [hard, rule, fullShort, short, dev, over, soft],
      markStaffed: markStaffed, partial: partial);
}

bool _better(List<int> a, List<int> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return a[i] < b[i];
  }
  return false;
}

/// 排之前先檢查設定：互相衝突、人不夠的地方先講。level 0＝要先改好才能排，3＝提醒。
/// 店長在填指休頁劃的特休（ops 0138）：排之前先固定成「特休」，不算在應休裡（_fullTarget 會扣掉）。
/// 不看排班時是不是當兼職（正職勾了「排班時當兼職」也一樣，Codex P2）；排之前的檢查和排班用同一份（Codex P2）。
Map<String, Map<int, String>> withSpecialLeave(Map<String, Map<int, String>> fixed, Map<String, Map<int, String>> requests) {
  if (!requests.values.any((r) => r.containsValue('special'))) return fixed;
  final out = {for (final e in fixed.entries) e.key: {...e.value}};
  requests.forEach((pid, r) {
    r.forEach((d, k) {
      if (k != 'special') return;
      final row = out.putIfAbsent(pid, () => {});
      // 原本是休、指休的格子改成特休（Codex P2）；原本排上班的留著，檢查會列成「填了特休卻排上班」
      if (row[d] == null || row[d] == '休' || row[d] == '指休') row[d] = '特休';
    });
  });
  return out;
}

List<PlanIssue> precheckPlan({
  required int year,
  required int month,
  required List<PlanPerson> people,
  required Map<int, int> needByDay,
  required Map<int, int> minFullByDay,
  Map<String, Map<int, String>> fixed = const {},
  Map<String, Map<int, String>> requests = const {},
  List<PairRule> pairRules = const [],
  Map<int, Map<String, int>> markNeedByDay = const {},
  Map<String, String?> codeTimes = const {},
  Map<String, String> markLabels = const {},
}) {
  fixed = withSpecialLeave(fixed, requests);
  final days = DateTime(year, month + 1, 0).day;
  int wd(int d) => DateTime(year, month, d).weekday;
  final markNeed = _markDays(days, markNeedByDay);
  needByDay = _effNeed(days, needByDay, markNeed);
  final out = <PlanIssue>[];
  final ids = {for (final p in people) p.id};
  bool free(PlanPerson p, int d) {
    final f = fixed[p.id]?[d];
    if (f != null) return _isWork(f);
    if ((needByDay[d] ?? 0) <= 0) return false;
    if (p.noWeekdays.contains(wd(d)) || p.busy.contains(d)) return false;
    final r = requests[p.id]?[d];
    if (r == 'off' || r == 'special') return false;
    if (!p.full && (requests[p.id] ?? const {}).values.any((v) => v == 'on') && r != 'on') return false;
    return true;
  }

  var supply = 0;
  for (final p in people) {
    final avail = [for (var d = 1; d <= days; d++) if (free(p, d)) d].length;
    if (p.minShifts != null && p.maxShifts != null && p.minShifts! > p.maxShifts!) {
      out.add(PlanIssue('conf', 0, '${p.name} 的最少 ${p.minShifts} 天比最多 ${p.maxShifts} 天還多，請先改排班條件', personId: p.id));
    }
    if (p.full) {
      final t = _fullTarget(p, days, fixed[p.id] ?? const {});
      if (p.maxShifts != null && t > p.maxShifts!) {
        out.add(PlanIssue('conf', 0,
            '${p.name}：休 ${p.offTarget.round()} 天＝要上 $t 天，但排班條件寫最多上 ${p.maxShifts} 天。請改應休或最多天數', personId: p.id));
      } else if (p.minShifts != null && t < p.minShifts!) {
        out.add(PlanIssue('conf', 0,
            '${p.name}：休 ${p.offTarget.round()} 天＝要上 $t 天，但排班條件寫最少上 ${p.minShifts} 天。請改應休或最少天數', personId: p.id));
      }
      if (avail < t) {
        out.add(PlanIssue('avail', 3, '${p.name} 這個月最多只有 $avail 天能排，排不到該上的 $t 天', personId: p.id));
      }
      supply += min(avail, min(t, p.maxShifts ?? t));
    } else {
      if (p.minShifts != null && avail < p.minShifts!) {
        out.add(PlanIssue('avail', 3, '${p.name} 這個月只有 $avail 天能排，排不到最少 ${p.minShifts} 天', personId: p.id));
      }
      supply += min(avail, p.maxShifts ?? avail);
    }
  }
  for (final r in pairRules) {
    if (!ids.contains(r.a) || !ids.contains(r.b)) {
      out.add(const PlanIssue('pairGone', 3, '有一條自訂規則的人已經不在名單上，這條不會生效'));
    }
  }
  var total = 0;
  final thin = <int>[], noFull = <int>[];
  for (var d = 1; d <= days; d++) {
    final need = needByDay[d] ?? 0;
    total += need;
    if (need <= 0) continue;
    if (people.where((p) => free(p, d)).length < need) thin.add(d);
    final mf = min(minFullByDay[d] ?? 0, need);
    if (people.where((p) => p.full && free(p, d)).length < mf) noFull.add(d);
  }
  if (thin.isNotEmpty) out.add(PlanIssue('thin', 3, '${_dayList(month, thin)} 能上班的人不夠，這幾天一定排不滿', days: thin));
  if (noFull.isNotEmpty) out.add(PlanIssue('thinFull', 3, '${_dayList(month, noFull)} 沒有正職能上班', days: noFull));
  // 照班別設人數：能上那個班別的人不夠（例：兼職都只能上午班，晚班只剩正職）
  if (markNeed.isNotEmpty) {
    List<String?> can(PlanPerson p, int d) {
      final f = fixed[p.id]?[d];
      final pin = p.weekdayMarks[wd(d)];
      final ms = (f != null && f.isNotEmpty) ? [f] : (pin != null ? [pin] : (p.marks.isEmpty ? const ['V'] : p.marks));
      return [for (final m in ms) markSlotOf(m, codeTimes)];
    }

    final thinBy = <String, List<int>>{};
    for (final e in markNeed.entries) {
      for (final c in e.value.entries) {
        final n = people.where((p) => free(p, e.key) && can(p, e.key).contains(c.key)).length;
        if (n < c.value) (thinBy[c.key] ??= []).add(e.key);
      }
    }
    for (final e in thinBy.entries) {
      final c = markLabels[e.key] ?? e.key;
      out.add(PlanIssue('thinMark', 3, '${_dayList(month, e.value)} 能上 $c 的人不夠，這幾天 $c 一定排不滿', days: e.value));
    }
  }
  if (supply < total) {
    out.add(PlanIssue('supply', 3, '整個月要 $total 人次，照現在的條件最多只排得到 $supply 人次（兼職沒設最多天數的不算上限）'));
  }
  out.sort((a, b) => a.level.compareTo(b.level));
  return out;
}

/// 自動排班。fixed：保留不動的格子（人 → 日 → 記號；記號是空字串＝這格要留空白、不能排）。tries：算幾份挑最好的。
PlanResult planShifts({
  required int year,
  required int month,
  required List<PlanPerson> people,
  required Map<int, int> needByDay,
  required Map<int, int> minFullByDay,
  Map<String, Map<int, String>> fixed = const {},
  Map<String, Map<int, String>> requests = const {},
  List<PairRule> pairRules = const [],
  Map<int, Map<String, int>> markNeedByDay = const {},
  Map<String, String?> codeTimes = const {},
  Map<String, String> markLabels = const {},
  int seed = 0,
  int tries = 40,
  // 只補缺班時 fixed 是整份現有草稿，連休假和手動清掉的空格都保留。
  bool gapsOnly = false,
}) {
  final original = fixed;
  fixed = withSpecialLeave(fixed, requests);
  final mDays = DateTime(year, month + 1, 0).day;
  final markNeed = _markDays(mDays, markNeedByDay);
  needByDay = _effNeed(mDays, needByDay, markNeed);
  Map<String, Map<int, String>>? best;
  PlanCheck? bestCheck;
  final n = max(1, tries);
  var done = 0;
  for (var i = 0; i < n; i++) {
    done = i + 1;
    final e = _planOnce(
        year: year,
        month: month,
        people: people,
        needByDay: needByDay,
        minFullByDay: minFullByDay,
        fixed: fixed,
        requests: requests,
        pairRules: pairRules,
        markNeed: markNeed,
        codeTimes: codeTimes,
        gapsOnly: gapsOnly,
        seed: seed * 7919 + i);
    if (gapsOnly) {
      // 只接納新排的工作，避免把空白改成休、休改特休，或移動原有格子。
      for (final row in e.entries) {
        row.value.removeWhere((d, m) => !_isWork(m));
        for (final cell in (original[row.key] ?? const <int, String>{}).entries) {
          if (cell.value.isNotEmpty) row.value[cell.key] = cell.value;
        }
      }
    }
    final c = validateSchedule(
        year: year,
        month: month,
        people: people,
        needByDay: needByDay,
        minFullByDay: minFullByDay,
        entries: e,
        requests: requests,
        pairRules: pairRules,
        markNeedByDay: markNeed,
        codeTimes: codeTimes,
        markLabels: markLabels);
    if (bestCheck == null || _better(c.score, bestCheck.score)) {
      best = e;
      bestCheck = c;
    }
    // 完全沒問題就不用再算；只剩「好不好看」的差別時，多算幾份就夠了（手機上才不會等太久）
    if (c.score.every((x) => x == 0)) break;
    if (i >= 11 && bestCheck.score.take(6).every((x) => x == 0)) break;
  }
  final days = DateTime(year, month + 1, 0).day;
  return PlanResult(best!, bestCheck!.staffed, {for (var d = 1; d <= days; d++) d: needByDay[d] ?? 0}, bestCheck.workDays,
      [for (final i in bestCheck.issues) if (i.code != 'pref') i.text],
      check: bestCheck, tries: done);
}

Map<String, Map<int, String>> _planOnce({
  required int year,
  required int month,
  required List<PlanPerson> people,
  required Map<int, int> needByDay,
  required Map<int, int> minFullByDay,
  required Map<String, Map<int, String>> fixed,
  required Map<String, Map<int, String>> requests,
  required List<PairRule> pairRules,
  required Map<int, Map<String, int>> markNeed,
  required Map<String, String?> codeTimes,
  required int seed,
  required bool gapsOnly,
}) {
  final rnd = Random(seed);
  final days = DateTime(year, month + 1, 0).day;
  final wds = [0, for (var d = 1; d <= days; d++) DateTime(year, month, d).weekday];
  int wd(int d) => wds[d];
  final byId = {for (final p in people) p.id: p};
  final work = {for (final p in people) p.id: <int>{}};
  final out = {for (final p in people) p.id: <int, String>{}};
  for (final p in people) {
    for (final e in (fixed[p.id] ?? const <int, String>{}).entries) {
      if (e.key < 1 || e.key > days) continue;
      out[p.id]![e.key] = e.value;
      if (_isWork(e.value)) work[p.id]!.add(e.key);
    }
  }
  final hasOn = {for (final p in people) p.id: (requests[p.id] ?? const {}).values.any((v) => v == 'on')};
  int needOf(int d) => needByDay[d] ?? 0;
  int mfOf(int d) => min(minFullByDay[d] ?? 0, needOf(d));
  // 每天的人數、正職人數（跟 work 同步，改 work 一律用 addW／remW）
  final cnt = List<int>.filled(days + 2, 0), fcnt = List<int>.filled(days + 2, 0);
  for (final p in people) {
    for (final d in work[p.id]!) {
      cnt[d]++;
      if (p.full) fcnt[d]++;
    }
  }
  // 照班別設人數的日子：每天的班別分配（上班的人變了才重算）
  final covCache = List<_Match?>.filled(days + 2, null);
  void addW(String id, int d) {
    if (work[id]!.add(d)) {
      cnt[d]++;
      if (byId[id]!.full) fcnt[d]++;
      covCache[d] = null;
    }
  }

  void remW(String id, int d) {
    if (work[id]!.remove(d)) {
      cnt[d]--;
      if (byId[id]!.full) fcnt[d]--;
      covCache[d] = null;
    }
  }

  int staffedOn(int d) => cnt[d];
  int fullsOn(int d) => fcnt[d];
  int room(int d) => needOf(d) - staffedOn(d);

  final slotMemo = <String, String?>{};
  String? slotOf(String m) => slotMemo.containsKey(m) ? slotMemo[m] : (slotMemo[m] = markSlotOf(m, codeTimes));
  bool isMark(int d) => markNeed.containsKey(d);
  final slotTab = <String, List<List<String>?>>{for (final p in people) p.id: List<List<String>?>.filled(days + 2, null)};

  /// 這個人這天能排的班別（保留的格子、依星期的班別只有那一個；其他照他的班別順序）
  List<String> slotsOf(PlanPerson p, int d) => slotTab[p.id]![d] ??= () {
        final f = out[p.id]![d];
        final pin = p.weekdayMarks[wd(d)];
        final ms = (f != null && f.isNotEmpty) ? [f] : (pin != null ? [pin] : (p.marks.isEmpty ? const ['V'] : p.marks));
        final r = <String>[];
        for (final m in ms) {
          final c = slotOf(m);
          if (c != null && !r.contains(c)) r.add(c);
        }
        return r;
      }();
  _Match cov(int d) =>
      covCache[d] ??= _matchDay([for (final p in people) if (work[p.id]!.contains(d)) slotsOf(p, d)], markNeed[d]!);

  /// 排 p 那天能多補一個缺（照班別設人數的日子才看班別；其他日子＝那天還有空位）
  bool hasGain(PlanPerson p, int d) => isMark(d) ? slotsOf(p, d).any(cov(d).reach.contains) : room(d) > 0;

  /// 那天還要人（照班別的日子：還有缺、總人數也還沒滿）
  bool needsMore(int d) => room(d) > 0 && (!isMark(d) || cov(d).deficit > 0);
  int open(int d) => isMark(d) ? min(room(d), cov(d).deficit) : room(d);

  /// 那天補到幾個（拿掉一個人之後少了＝那個人是需要的）
  int cover(int d) => isMark(d) ? cov(d).flow : min(staffedOn(d), needOf(d));

  /// p 在 d 上班的話，這一段連上幾天（接上個月、下個月）
  int runWith(PlanPerson p, int d) {
    final w = work[p.id]!;
    var a = d, b = d;
    while (w.contains(a - 1)) {
      a--;
    }
    while (w.contains(b + 1)) {
      b++;
    }
    return b - a + 1 + (a == 1 ? p.prevRun : 0) + (b == days ? p.nextRun : 0);
  }

  // 每個人最多排幾天（正職＝該上的天數；保留的特休在排之前就固定了，所以先算好）
  final capOf = <String, int?>{
    for (final p in people)
      p.id: !p.full
          ? p.maxShifts
          : (p.maxShifts == null ? _fullTarget(p, days, out[p.id]!) : min(_fullTarget(p, days, out[p.id]!), p.maxShifts!))
  };
  int? cap(PlanPerson p) => capOf[p.id];

  bool capOk(PlanPerson p) {
    final c = cap(p);
    return c == null || work[p.id]!.length < c;
  }

  /// 不看天數上限、不看「要跟誰一起上」：這個人這天能不能排
  bool baseOk(PlanPerson p, int d) {
    if (out[p.id]!.containsKey(d) || work[p.id]!.contains(d)) return false;
    if (needOf(d) <= 0) return false; // 這天不用排人
    if (p.noWeekdays.contains(wd(d)) || p.busy.contains(d)) return false;
    final r = requests[p.id]?[d];
    if (r == 'off' || r == 'special') return false;
    if (!p.full && hasOn[p.id]! && r != 'on') return false;
    for (final x in pairRules) {
      if (!x.isApart) continue;
      final other = x.a == p.id ? x.b : (x.b == p.id ? x.a : null);
      if (other != null && (work[other]?.contains(d) ?? false)) return false;
    }
    return runWith(p, d) <= p.maxConsecutive;
  }

  /// 把 p 排在 d 要一起排的人（「a 上班時 b 也要上」）；排不了回 null
  List<PlanPerson>? groupFor(PlanPerson p, int d, {bool ignoreCap = false}) {
    if (!baseOk(p, d) || (!ignoreCap && !capOk(p))) return null;
    final g = <PlanPerson>[p];
    for (var i = 0; i < g.length; i++) {
      for (final x in pairRules) {
        if (x.isApart || x.a != g[i].id) continue;
        if (work[x.b]?.contains(d) ?? false) continue;
        if (g.any((m) => m.id == x.b)) continue;
        final pb = byId[x.b];
        if (pb == null) continue; // 那個人不在名單上，這條不生效
        if (!baseOk(pb, d) || !capOk(pb)) return null;
        g.add(pb);
      }
    }
    for (final x in pairRules) {
      if (x.isApart && g.any((m) => m.id == x.a) && g.any((m) => m.id == x.b)) return null;
    }
    return g;
  }

  // 只補缺班不為了湊足個人天數多排人。一起上的兩人也都要補得到空缺。
  bool fitsGap(List<PlanPerson> group, int d) {
    if (!gapsOnly) return true;
    if (group.length > room(d)) return false;
    if (!isMark(d)) return true;
    final before = cov(d).flow;
    final trial = _matchDay([
      for (final p in people)
        if (work[p.id]!.contains(d) || group.contains(p)) slotsOf(p, d),
    ], markNeed[d]!);
    return trial.flow == before + group.length;
  }

  void put(List<PlanPerson> g, int d) {
    for (final m in g) {
      addW(m.id, d);
    }
  }

  /// 能不能把 p 從 e 那天拿掉（保留的格子不動；有人規定要跟 p 一起上、那天也有上 → 不能拿）
  bool removable(PlanPerson p, int e) =>
      !out[p.id]!.containsKey(e) && !pairRules.any((x) => !x.isApart && x.b == p.id && (work[x.a]?.contains(e) ?? false));

  double runPenalty(PlanPerson p, int d) {
    if (p.preferRun == null) return 0;
    final r = runWith(p, d);
    return r > p.preferRun! ? 0.6 * (r - p.preferRun!) : 0;
  }

  final fullsList = [for (final p in people) if (p.full) p];

  // ---- 1a. 先保證每天的正職下限：最少正職能上的日子先排 ----
  final dead = <int>{};
  while (true) {
    int? pick;
    List<(PlanPerson, List<PlanPerson>)> pickC = const [];
    double pickKey = 0;
    for (var d = 1; d <= days; d++) {
      if (dead.contains(d) || fullsOn(d) >= mfOf(d)) continue;
      final c = <(PlanPerson, List<PlanPerson>)>[];
      for (final p in fullsList) {
        final g = groupFor(p, d);
        if (g != null && g.length <= max(1, room(d)) && fitsGap(g, d)) c.add((p, g));
      }
      if (c.isEmpty) {
        dead.add(d);
        continue;
      }
      // 正職少的日子先補（每天先有 1 位再補第 2 位，兩位正職才不會同一天休），一樣時最少人能上的先
      final key = fullsOn(d) * 100.0 + c.length + rnd.nextDouble() * 0.9;
      if (pick == null || key < pickKey) {
        pick = d;
        pickC = c;
        pickKey = key;
      }
    }
    if (pick == null) break;
    final d = pick;
    (PlanPerson, List<PlanPerson>)? bestC;
    double bestS = -1e9;
    for (final c in pickC) {
      final p = c.$1;
      final left = (cap(p) ?? days) - work[p.id]!.length;
      final s = left / max(1, cap(p) ?? days) - runPenalty(p, d) + rnd.nextDouble() * 0.25 + (isMark(d) && hasGain(p, d) ? 0.3 : 0);
      if (s > bestS) {
        bestS = s;
        bestC = c;
      }
    }
    put(bestC!.$2, d);
  }

  // ---- 1b. 每位正職補到該上的天數：補在最缺人的日子 ----
  for (var guard = 0; !gapsOnly && guard < days * fullsList.length + 5; guard++) {
    PlanPerson? who;
    double worst = 0;
    for (final p in fullsList) {
      final c = cap(p)!;
      final lack = c - work[p.id]!.length;
      if (lack <= 0) continue;
      final k = lack / max(1, c) + rnd.nextDouble() * 0.05;
      if (who == null || k > worst) {
        who = p;
        worst = k;
      }
    }
    if (who == null) break;
    final p = who;
    int? bd;
    List<PlanPerson>? bg;
    double bs = -1e9;
    for (var d = 1; d <= days; d++) {
      final g = groupFor(p, d);
      if (g == null) continue;
      // 還缺人的日子優先；都不缺了才排到人已經夠的日子（正職要上滿該上的天數）。
      // 照班別的日子：他補得到缺才算還有空位
      final r = !isMark(d) ? room(d) : (room(d) > 0 && hasGain(p, d) ? open(d) : min(room(d), 0));
      final s = (r - g.length + 1) * 2.0 - runPenalty(p, d) + rnd.nextDouble() * 0.9;
      if (s > bs) {
        bs = s;
        bd = d;
        bg = g;
      }
    }
    if (bd == null) {
      // 這個人排不進去了：把上限當成已到，換下一位
      fullsList.remove(p);
      continue;
    }
    put(bg!, bd);
  }

  // ---- 2. 兼職：最缺人、最少人能上的日子先排 ----
  final partGoal = <String, double>{};
  {
    var open = 0;
    for (var d = 1; d <= days; d++) {
      open += max(0, room(d));
    }
    final free = <PlanPerson>[];
    for (final p in people) {
      if (p.full) continue;
      if (p.minShifts != null || p.maxShifts != null) {
        final mn = p.minShifts ?? 0;
        final mx = p.maxShifts ?? max(mn, 4);
        partGoal[p.id] = (mn + mx) / 2;
        open -= partGoal[p.id]!.round() - work[p.id]!.length;
      } else {
        free.add(p);
      }
    }
    for (final p in free) {
      partGoal[p.id] = max(1.0, open / free.length + work[p.id]!.length);
    }
  }
  double want(PlanPerson p, int d) {
    final w = work[p.id]!.length;
    var s = 0.0;
    if (p.full) {
      s = 2.0 + ((cap(p) ?? days) - w);
    } else {
      final goal = partGoal[p.id] ?? 4;
      s = (goal - w) / max(1.0, goal);
      if (p.minShifts != null && w < p.minShifts!) s += 0.6;
    }
    if (requests[p.id]?[d] == 'on') s += 0.5;
    return s - runPenalty(p, d) + rnd.nextDouble() * 0.3;
  }

  bool fillOne(int d) {
    (PlanPerson, List<PlanPerson>)? b;
    double bs = -1e9;
    for (final p in people) {
      final g = groupFor(p, d);
      if (g == null || g.length > room(d) || !fitsGap(g, d)) continue;
      if (isMark(d) && (g.length > open(d) || !hasGain(p, d))) continue;
      final s = want(p, d);
      if (s > bs) {
        bs = s;
        b = (p, g);
      }
    }
    if (b == null) return false;
    put(b.$2, d);
    return true;
  }

  final stuck = <int>{};
  while (true) {
    int? pick;
    double pickKey = 0;
    for (var d = 1; d <= days; d++) {
      if (stuck.contains(d) || !needsMore(d)) continue;
      var c = 0;
      for (final p in people) {
        final g = groupFor(p, d);
        if (g != null && g.length <= open(d) && (!isMark(d) || hasGain(p, d))) c++;
      }
      if (c == 0) {
        stuck.add(d);
        continue;
      }
      final key = (c - open(d)) + rnd.nextDouble() * 0.9;
      if (pick == null || key < pickKey) {
        pick = d;
        pickKey = key;
      }
    }
    if (pick == null) break;
    if (!fillOne(pick)) stuck.add(pick);
  }

  // ---- 3a. 缺正職的日子：把正職從正職比較多的日子換過來，原本那天找人頂 ----
  for (var round = 0; !gapsOnly && round < 2; round++) {
    for (var d = 1; d <= days; d++) {
      var guard = 0;
      while (fullsOn(d) < mfOf(d) && guard++ < 6) {
        var done = false;
        final order = [for (final p in people) if (p.full) p]..shuffle(rnd);
        for (final p in order) {
          if (done) break;
          if (work[p.id]!.contains(d) || out[p.id]!.containsKey(d)) continue;
          final es = [for (final e in work[p.id]!) if (removable(p, e) && fullsOn(e) > mfOf(e)) e]..shuffle(rnd);
          for (final e in es) {
            remW(p.id, e);
            final g = groupFor(p, d, ignoreCap: true);
            if (g == null || g.length != 1) {
              addW(p.id, e);
              continue;
            }
            addW(p.id, d);
            // d 那天人太多 → 挪一位兼職去頂 e；e 還缺就再找人補（照班別的日子：只挪那天多出來的人）
            if (room(d) < 0) {
              final qs = [for (final q in people) if (!q.full && work[q.id]!.contains(d) && removable(q, d)) q]..shuffle(rnd);
              PlanPerson? moved, spare;
              for (final q in qs) {
                final cd = cover(d);
                remW(q.id, d);
                if (cover(d) < cd) {
                  addW(q.id, d);
                  continue;
                }
                spare ??= q;
                final gq = groupFor(q, e, ignoreCap: true);
                if (gq != null && gq.length == 1 && (!isMark(e) || hasGain(q, e))) {
                  addW(q.id, e);
                  moved = q;
                  break;
                }
                addW(q.id, d);
              }
              if (moved == null && spare != null) remW(spare.id, d);
            }
            while (needsMore(e) && fillOne(e)) {}
            done = true;
            break;
          }
        }
        if (!done) break;
      }
    }
  }

  // ---- 3b. 還缺人的日子：能上的人天數滿了 → 把他別天的班交給別人，換到這天 ----
  for (var round = 0; !gapsOnly && round < 3; round++) {
    for (var d = 1; d <= days; d++) {
      var guard = 0;
      while (needsMore(d) && guard++ < 12) {
        if (fillOne(d)) continue;
        var done = false;
        final order = [...people]..shuffle(rnd);
        for (final p in order) {
          if (done) break;
          if (work[p.id]!.contains(d) || out[p.id]!.containsKey(d)) continue;
          if (isMark(d) && !hasGain(p, d)) continue; // 照班別的日子：要補得到那天缺的班別
          final es = [for (final e in work[p.id]!) if (removable(p, e)) e]..shuffle(rnd);
          for (final e in es) {
            if (p.full && fullsOn(e) <= mfOf(e)) continue; // 不把那天唯一的正職挪走
            final ce = cover(e);
            remW(p.id, e);
            final g = groupFor(p, d, ignoreCap: true);
            if (g == null || g.length != 1) {
              addW(p.id, e);
              continue;
            }
            // e 那天少補一個缺了 → 要有人頂（不能是 p 自己）
            if (cover(e) < ce) {
              List<PlanPerson>? sub;
              for (final x in people) {
                if (x.id == p.id) continue;
                final gx = groupFor(x, e);
                if (gx != null && gx.length == 1 && hasGain(x, e)) {
                  sub = gx;
                  break;
                }
              }
              if (sub == null) {
                addW(p.id, e);
                continue;
              }
              put(sub, e);
            }
            addW(p.id, d);
            done = true;
            break;
          }
        }
        if (!done) break;
      }
    }
  }

  // ---- 3c. 兼職沒到最少天數：跟同一天、天數比較多的兼職換 ----
  for (final p in people) {
    if (gapsOnly || p.full || p.minShifts == null) continue;
    var guard = 0;
    while (work[p.id]!.length < p.minShifts! && guard++ < days) {
      var done = false;
      final ds = [for (var d = 1; d <= days; d++) d]..shuffle(rnd);
      for (final d in ds) {
        if (done) break;
        if (work[p.id]!.contains(d)) continue;
        final qs = [
          for (final q in people)
            if (!q.full && q.id != p.id && work[q.id]!.contains(d) && removable(q, d) && work[q.id]!.length > (q.minShifts ?? 0) + 1) q
        ]..sort((a, b) => work[b.id]!.length.compareTo(work[a.id]!.length));
        for (final q in qs) {
          final cd = cover(d);
          remW(q.id, d);
          final g = groupFor(p, d);
          if (g != null && g.length == 1) {
            addW(p.id, d);
            if (cover(d) >= cd) {
              done = true;
              break;
            }
            remW(p.id, d);
          }
          addW(q.id, d);
        }
      }
      if (!done) break;
    }
  }

  // ---- 3d. 照班別設人數的日子：人數夠了但班別不對（例：上班的人都只能上午班）→ 跟沒上班、補得到缺的人換 ----
  if (!gapsOnly && markNeed.isNotEmpty) {
    /// w 少了一天：正職沒上滿、兼職沒到最少天數，就排到別天還缺、他補得到的日子
    void refill(PlanPerson w, int skip) {
      final c = cap(w);
      final under = w.full ? (c != null && work[w.id]!.length < c) : (w.minShifts != null && work[w.id]!.length < w.minShifts!);
      if (!under) return;
      final ds = [for (var e = 1; e <= days; e++) if (e != skip) e]..shuffle(rnd);
      for (final e in ds) {
        if (!needsMore(e) || !hasGain(w, e)) continue;
        final g = groupFor(w, e);
        if (g != null && g.length == 1) {
          addW(w.id, e);
          return;
        }
      }
    }

    bool swapIn(int d) {
      final cands = [for (final q in people) if (!work[q.id]!.contains(d) && !out[q.id]!.containsKey(d) && hasGain(q, d)) q]..shuffle(rnd);
      if (cands.isEmpty) return false;
      final ws = [for (final w in people) if (work[w.id]!.contains(d) && removable(w, d)) w]..shuffle(rnd);
      for (final w in ws) {
        final cd = cover(d);
        remW(w.id, d);
        if (cover(d) < cd) {
          addW(w.id, d); // w 是補缺需要的人
          continue;
        }
        for (final q in cands) {
          if (w.full && !q.full && fullsOn(d) < mfOf(d)) continue; // 不把那天需要的正職換成兼職
          final g = groupFor(q, d, ignoreCap: true);
          if (g == null || g.length != 1) continue;
          if (capOk(q)) {
            addW(q.id, d);
            if (cover(d) > cd) {
              refill(w, d);
              return true;
            }
            remW(q.id, d);
            continue;
          }
          // q 的天數滿了：兩個人換一天（q 別天的班給 w）
          for (final e in [...work[q.id]!]..shuffle(rnd)) {
            if (e == d || !removable(q, e)) continue;
            if (q.full && !w.full && fullsOn(e) <= mfOf(e)) continue;
            final ce = cover(e);
            remW(q.id, e);
            final gw = groupFor(w, e, ignoreCap: true);
            if (gw != null && gw.length == 1) {
              addW(w.id, e);
              if (cover(e) >= ce) {
                addW(q.id, d);
                if (cover(d) > cd) return true;
                remW(q.id, d);
              }
              remW(w.id, e);
            }
            addW(q.id, e);
          }
        }
        addW(w.id, d);
      }
      return false;
    }

    for (var round = 0; round < 2; round++) {
      for (final d in markNeed.keys) {
        var guard = 0;
        while (cov(d).deficit > 0 && guard++ < 6) {
          if (needsMore(d) && fillOne(d)) continue;
          if (!swapIn(d)) break;
        }
      }
    }
  }

  // ---- 記號 ----
  /// 照班別設人數的日子：照分到的班別給記號；昨天排的班別優先（天天換班不好記），
  /// 保留的格子、依星期的班別照原本
  void markDay(int d) {
    final ws = [for (final p in people) if (work[p.id]!.contains(d)) p];
    int rank(PlanPerson p) => (out[p.id]![d]?.isNotEmpty ?? false) ? 0 : (p.weekdayMarks[wd(d)] != null ? 1 : 2);
    final idx = [for (var i = 0; i < ws.length; i++) i]..sort((a, b) {
        final c = rank(ws[a]).compareTo(rank(ws[b]));
        return c != 0 ? c : a.compareTo(b);
      });
    final order = [for (final i in idx) ws[i]];
    String? yest(PlanPerson p) => d > 1 ? out[p.id]![d - 1] : null;
    final prefs = <List<String>>[];
    for (final p in order) {
      final base = slotsOf(p, d);
      final y = yest(p);
      final ys = (rank(p) == 2 && y != null && p.marks.contains(y)) ? slotOf(y) : null;
      prefs.add(ys != null && base.contains(ys) ? [ys, ...base.where((c) => c != ys)] : base);
    }
    final m = _balancedAssign(prefs, markNeed[d]!);
    for (var i = 0; i < order.length; i++) {
      final p = order[i];
      if (rank(p) < 2) continue;
      final c = m[i];
      final ms = p.marks.isEmpty ? const ['V'] : p.marks;
      final y = yest(p);
      out[p.id]![d] = c == null
          ? ((y != null && ms.contains(y)) ? y : ms.first)
          : ((y != null && ms.contains(y) && slotOf(y) == c) ? y : ms.firstWhere((x) => slotOf(x) == c, orElse: () => ms.first));
    }
  }

  for (var d = 1; d <= days; d++) {
    if (isMark(d)) markDay(d);
    for (final p in people) {
      if (out[p.id]!.containsKey(d)) continue;
      if (work[p.id]!.contains(d)) {
        out[p.id]![d] = p.weekdayMarks[wd(d)] ?? (p.marks.isEmpty ? 'V' : p.marks.first);
      } else if (p.full) {
        out[p.id]![d] = requests[p.id]?[d] == 'off' ? '指休' : '休';
      }
    }
  }
  // 保留成空白的格子（fixed 裡的空字串）只是用來擋住不排，不寫進結果
  for (final row in out.values) {
    row.removeWhere((_, m) => m.isEmpty);
  }
  return out;
}

/// 從過去的班表整理出一個人的習慣，給「照過去的班表帶入」用（店長確認後才存成排班條件）。
class RuleSuggestion {
  final Set<int> noWeekdays; // 過去從來沒上過的星期
  final int? minShifts;
  final int? maxShifts;
  final Map<int, String> weekdayMarks; // 每個星期最常排的班別與上班時間
  final int worked; // 這段期間一共上了幾天
  const RuleSuggestion(this.noWeekdays, this.minShifts, this.maxShifts, this.weekdayMarks, this.worked);
}

/// months：每個月一份（月初日期, 日 → 記號）。full＝正職（只建議班別，不建議星期與天數）。
RuleSuggestion suggestRule(List<(DateTime, Map<int, String>)> months, {required bool full}) {
  final byWd = <int, Map<String, int>>{};
  final counts = <int>[];
  var worked = 0;
  final marks = <String>{};
  for (final (m, row) in months) {
    var c = 0;
    for (final e in row.entries) {
      if (!_isWork(e.value)) continue;
      c++;
      marks.add(e.value);
      final w = DateTime(m.year, m.month, e.key).weekday;
      (byWd[w] ??= {})[e.value] = (byWd[w]![e.value] ?? 0) + 1;
    }
    counts.add(c);
    worked += c;
  }
  final wm = <int, String>{};
  if (marks.length > 1) {
    for (final e in byWd.entries) {
      final top = e.value.entries.reduce((a, b) => b.value > a.value ? b : a);
      wm[e.key] = top.key;
    }
  }
  if (full || worked < 3) return RuleSuggestion(const {}, null, null, wm, worked);
  return RuleSuggestion({for (var w = 1; w <= 7; w++) if (!byWd.containsKey(w)) w}, counts.reduce(min), counts.reduce(max), wm, worked);
}
