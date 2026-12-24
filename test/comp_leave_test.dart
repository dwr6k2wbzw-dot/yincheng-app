// 未休／補休自動累計（老闆 2026-12-02）
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestClient;
import 'package:yincheng_ops/data/comp_leave.dart';

/// 假的資料庫：照網址要求的順序（由小到大或由大到小）排好才回，順序寫反就會測出來
Future<Map<String, double>> _carry(DateTime month, List<Map<String, Object?>> stats, List<Map<String, Object?>> entries) async {
  final client = MockClient((req) async {
    final q = req.url.queryParametersAll;
    expect(q['store_id'], ['eq.store-a']);
    final table = req.url.path == '/shift_month_stats' ? stats : entries;
    if (table == entries) expect(req.url.path, '/shift_entries');
    bool ok(Map<String, Object?> r) => ['period_month', 'work_date'].every((k) => (q[k] ?? const []).every((f) {
          final v = '${r[k]}';
          return f.startsWith('lt.') ? v.compareTo(f.substring(3)) < 0 : v.compareTo(f.substring(4)) >= 0;
        }));
    final by = [for (final o in q['order']!.single.split(',')) o.split('.')];
    final rows = [for (final r in table) if (ok(r)) r]
      ..sort((a, b) {
        for (final o in by) {
          final c = '${a[o[0]]}'.compareTo('${b[o[0]]}');
          if (c != 0) return o[1] == 'asc' ? c : -c;
        }
        return 0;
      });
    final from = int.parse(q['offset']?.single ?? '0'), size = int.parse(q['limit']!.single);
    return http.Response.bytes(utf8.encode(jsonEncode(rows.skip(from).take(size).toList())), 200,
        request: req, headers: {'content-type': 'application/json'});
  });
  final db = PostgrestClient('https://demo.invalid', httpClient: client);
  try {
    return await loadCompLeaveCarry(db, 'store-a', month);
  } finally {
    await db.dispose();
    client.close();
  }
}

void main() {
  test('沒休完的加進去、多休的扣掉，一路累計', () {
    expect(
        compLeaveBalance([
          (manual: null, shouldOff: 9, taken: 8), // +1
          (manual: null, shouldOff: 10, taken: 10), // 0
          (manual: null, shouldOff: 9, taken: 7), // +2
        ]),
        3);
  });

  test('補休不夠扣時是負數', () {
    expect(compLeaveBalance([(manual: null, shouldOff: 9, taken: 11)]), -2);
    expect(compLeaveEnd(1, shouldOff: 9, taken: 12), -2);
  });

  test('沒填應休的月份不加不扣', () {
    expect(compLeaveBalance([(manual: null, shouldOff: 9, taken: 7), (manual: null, shouldOff: null, taken: 20)]), 2);
    expect(compLeaveEnd(null, shouldOff: null, taken: 3), isNull);
  });

  test('手動填的月底數字優先，之後從它接著算', () {
    expect(
        compLeaveBalance([
          (manual: null, shouldOff: 11, taken: 12), // -1
          (manual: 0, shouldOff: 10, taken: 11), // 手動改成 0
          (manual: null, shouldOff: 9, taken: 8), // +1
        ]),
        1);
    expect(compLeaveEnd(5, manual: 2, shouldOff: 9, taken: 0), 2);
  });

  test('小城外：接 10 月紙本的數字，11 月沒填應休不算，12 月應休 9 休 9', () {
    expect(
        compLeaveBalance([
          (manual: 3, shouldOff: null, taken: 10),
          (manual: null, shouldOff: null, taken: 8),
          (manual: null, shouldOff: 9, taken: 9),
        ]),
        3);
  });

  test('完全沒有資料是 null（畫面顯示「—」）', () {
    expect(compLeaveBalance(const []), isNull);
  });

  // 測試報告 2026-12-23 F-05：讀的時候月份倒過來，拿到最舊那次手動填的數字
  test('好幾個月都填過：照最後一次手動填的接著算，不是最早那次', () async {
    Map<String, Object?> m(String who, int month, {num? off, num? manual}) => {
          'person_id': who,
          'period_month': '2026-${'$month'.padLeft(2, '0')}-01',
          'should_off': off,
          'comp_unused': manual,
        };
    List<Map<String, Object?>> off(String who, int month, int days) => [
          for (var d = 1; d <= days; d++)
            {'person_id': who, 'work_date': '2026-${'$month'.padLeft(2, '0')}-${'$d'.padLeft(2, '0')}'},
        ];
    final got = await _carry(DateTime(2027, 1), [
      m('a', 10, manual: 3), m('a', 12, off: 9, manual: 0), // 12 月手動改成 0
      m('b', 10, off: 11), m('b', 11, off: 10, manual: 0), m('b', 12, off: 9), // 11 月底 0，12 月少休 1 天
      m('c', 10, off: 11), m('c', 11, off: 10, manual: 0), m('c', 12, off: 9, manual: 0),
      m('d', 12, off: 9),
    ], [
      ...off('a', 12, 9),
      ...off('b', 10, 11), ...off('b', 11, 11), ...off('b', 12, 8),
      ...off('c', 10, 12), ...off('c', 11, 10), ...off('c', 12, 10),
      ...off('d', 12, 9),
    ]);
    expect(got, {'a': 0, 'b': 1, 'c': 0, 'd': 0});
  });

  test('只看這個月以前的：看 11 月，12 月填的不算', () async {
    final got = await _carry(DateTime(2026, 11), [
      {'person_id': 'a', 'period_month': '2026-10-01', 'should_off': null, 'comp_unused': 2.5},
      {'person_id': 'a', 'period_month': '2026-12-01', 'should_off': 9, 'comp_unused': 0},
    ], const []);
    expect(got, {'a': 2.5});
  });
}
