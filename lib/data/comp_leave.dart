// 未休／補休自動累計（老闆 2026-12-02）：
//   正職每個月應休沒休完的天數加進未休／補休，休超過應休就從裡面扣（可以是負數＝多休了幾天）。
//   已休＝休＋指休，特休不算（特休另外從累計特休扣，ops 0138）。
//   沒填應休的月份不加不扣。那個月月底有手動填數字（shift_month_stats.comp_unused）就以手動為準，之後的月份從它接著算。
//   起算：12 月起，小城外接 10 月紙本班表的數字（老闆選），隱城 11 月底記 0。

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestClient;

/// 一個人一個月：手動填的月底數字、應休、已休（休＋指休）
typedef CompLeaveMonth = ({double? manual, double? shouldOff, int taken});

/// 這個月月底：手動填的優先；有應休＝上個月底＋（應休 − 已休）；沒填應休＝沿用上個月底。
/// 完全沒有資料（上個月底也沒有）回 null。
double? compLeaveEnd(double? carry, {double? manual, double? shouldOff, required int taken}) =>
    manual ?? (shouldOff != null ? (carry ?? 0) + shouldOff - taken : carry);

/// 照月份排好的每個月一路算到最後一個月的月底。
double? compLeaveBalance(Iterable<CompLeaveMonth> months) {
  double? bal;
  for (final m in months) {
    bal = compLeaveEnd(bal, manual: m.manual, shouldOff: m.shouldOff, taken: m.taken);
  }
  return bal;
}

/// 上個月底剩幾天（人 → 天數）。月份一定要由舊到新讀：手動填的那個月才會蓋掉之前的、之後的才接著它算
/// （測試報告 2026-12-23 F-05：順序倒過來，拿到最舊那次手動填的，月初的未休／補休就不對）。
Future<Map<String, double>> loadCompLeaveCarry(PostgrestClient db, String storeId, DateTime month) async {
  String day(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
  final start = day(DateTime(month.year, month.month));
  const page = 1000; // API 一次最多回 1,000 筆，兩張表都分頁讀（Codex P2）
  final byPerson = <String, List<Map<String, dynamic>>>{};
  for (var i = 0;; i += page) {
    final stats = await db
        .from('shift_month_stats')
        .select('person_id, period_month, should_off, comp_unused')
        .eq('store_id', storeId)
        .lt('period_month', start)
        .order('period_month', ascending: true)
        .order('person_id', ascending: true)
        .range(i, i + page - 1);
    for (final s in stats) {
      byPerson.putIfAbsent(s['person_id'] as String, () => []).add(s);
    }
    if (stats.length < page) break;
  }
  // 只有「最後一次手動填之後、有填應休」的月份要數已休（手動填的那個月以前都被蓋掉了）
  final need = <String, Set<String>>{};
  for (final e in byPerson.entries) {
    final last = e.value.lastIndexWhere((s) => s['comp_unused'] != null);
    for (final s in e.value.skip(last + 1)) {
      if (s['should_off'] != null) need.putIfAbsent(e.key, () => {}).add(s['period_month'] as String);
    }
  }
  final taken = <String, int>{}; // '人|月份1號' → 休＋指休
  if (need.isNotEmpty) {
    final from = need.values.expand((x) => x).reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
    for (var i = 0;; i += page) {
      final rows = await db
          .from('shift_entries')
          .select('person_id, work_date')
          .eq('store_id', storeId)
          .inFilter('person_id', need.keys.toList())
          .inFilter('mark', ['休', '指休'])
          .gte('work_date', from)
          .lt('work_date', start)
          .order('work_date', ascending: true)
          .order('person_id', ascending: true)
          .range(i, i + page - 1);
      for (final r in rows) {
        final k = '${r['person_id']}|${(r['work_date'] as String).substring(0, 7)}-01';
        taken[k] = (taken[k] ?? 0) + 1;
      }
      if (rows.length < page) break;
    }
  }
  double? n(dynamic v) => v == null ? null : (v is num ? v.toDouble() : double.parse('$v'));
  return {
    for (final e in byPerson.entries)
      if (compLeaveBalance([
        for (final s in e.value)
          (
            manual: n(s['comp_unused']),
            shouldOff: n(s['should_off']),
            taken: taken['${e.key}|${s['period_month']}'] ?? 0,
          ),
      ])
          case final b?)
        e.key: b,
  };
}
