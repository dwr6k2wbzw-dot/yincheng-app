import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'attendance_models.dart';

/// 讀「待處理」（ops 0386）。[rpc]：叫資料庫的函式（店和期間已經帶好）。
/// 資料庫還沒有這支（App 先換好了、或資料庫退回）：舊的「異常」「跟班表比對」合起來看，補登照樣核准得了
Future<List<AttendanceTodo>> loadAttendanceTodo(Future<dynamic> Function(String fn) rpc) async {
  Future<List<Map<String, dynamic>>> rows(String fn) async => ((await rpc(fn)) as List? ?? const []).cast<Map<String, dynamic>>();
  try {
    return [for (final r in await rows('attendance_todo')) AttendanceTodo.fromRow(r)];
  } on PostgrestException catch (e) {
    if (e.code != 'PGRST202' && e.code != '42883') rethrow;
    return mergeTodos(
      [for (final r in await rows('attendance_anomalies')) AttendanceAnomaly.fromRow(r)],
      [for (final r in await rows('attendance_schedule_check')) ScheduleCheckRow.fromRow(r)],
    );
  }
}

/// 問題照這個順序寫（跟資料庫同一套）：要動手的在前面，早到遲到這類照時間先後
const _order = [
  'amendment', 'pending', 'duplicate', 'missing_in', 'missing_out', 'no_punch', 'no_schedule', //
  'late_in', 'early_in', 'early_out', 'late_out', 'short_shift', 'long_shift',
];

/// 兩份舊清單合成一個人一天一筆（示範版也用這個）。申請過加班的不列早到、晚走、沒排班
List<AttendanceTodo> mergeTodos(List<AttendanceAnomaly> anomalies, List<ScheduleCheckRow> checks) {
  DateTime day(DateTime d) => DateTime(d.year, d.month, d.day);
  final row = {for (final c in checks) (c.personId, day(c.businessDate)): c};
  final names = <(String, DateTime), String>{}, found = <(String, DateTime), List<TodoIssue>>{};
  void add(String person, String name, DateTime d, TodoIssue i) {
    names[(person, day(d))] = name;
    (found[(person, day(d))] ??= []).add(i);
  }

  for (final a in anomalies) {
    if (a.personId == null || a.businessDate == null) continue;
    add(a.personId!, a.personName, a.businessDate!, TodoIssue(
        key: '${a.kind}:${a.punchId ?? a.amendmentId}', kind: a.kind, punchId: a.punchId, amendmentId: a.amendmentId,
        at: a.at, punchType: a.punchType, detail: a.detail));
  }
  for (final c in checks) {
    final ot = c.otPending || (c.otApproved ?? 0) > 0;
    for (final k in c.issues) {
      if (ot && const {'early_in', 'late_out', 'no_schedule'}.contains(k)) continue;
      final m = c.minutesOf(k);
      add(c.personId, c.personName, c.businessDate, TodoIssue(key: m == null ? k : '$k:$m', kind: k, minutes: m));
    }
  }
  return [
    for (final MapEntry(:key, value: list) in found.entries)
      AttendanceTodo(
        businessDate: key.$2,
        personId: key.$1,
        personName: names[key]!,
        planKnown: row[key] != null,
        mark: row[key]?.mark,
        planStart: row[key]?.planStart,
        planEnd: row[key]?.planEnd,
        pieces: [
          if (row[key] case final c? when c.firstIn != null || c.lastOut != null) (inAt: c.firstIn, outAt: c.lastOut, early: false),
        ],
        issues: list..sort((a, b) => _order.indexOf(a.kind).compareTo(_order.indexOf(b.kind))),
        otApproved: row[key]?.otApproved,
        otPending: row[key]?.otPending ?? false,
      ),
  ]..sort((a, b) => b.businessDate.compareTo(a.businessDate));
}
