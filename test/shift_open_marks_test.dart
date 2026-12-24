// 新店自動排班：沒設排班條件的人，店裡使用中的班別都能排（測試報告 2026-12-23 D-06）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/shift_planner.dart';

const _times = {'早': '07:00-14:00', '午': '11:00-18:00', '晚': '17:00-23:00'};

void main() {
  List<String> open(bool full, {List<String> codes = const ['早', '午', '晚'], List<String> ranges = const [], Map<String, String?> times = _times}) =>
      openPlanMarks(full: full, codes: codes, ranges: ranges, codeTimes: times);

  test('正職：使用中的班別全部能排（原本只有前兩個，第三個班整個月 0 人）', () {
    expect(open(true), ['早', '午', '晚']);
    expect(open(true, codes: const ['早', '晚']), ['早', '晚'], reason: '停用的不排');
    expect(open(true, codes: const []), isEmpty, reason: '全部停用：回空的，畫面會請老闆先設班別');
  });

  test('兼職：排時段；沒有時段對得到的班別直接排班別', () {
    expect(open(false, ranges: const ['17:00-23:00']), ['17:00-23:00', '早', '午']);
    expect(open(false), ['早', '午', '晚'], reason: '店裡沒設時段：排班別');
    expect(open(false, ranges: const ['07:00-14:00', '11:00-18:00', '17:00-23:00']), ['07:00-14:00', '11:00-18:00', '17:00-23:00'],
        reason: '每個班別都有時段對得到：只列時段');
    expect(open(false, codes: const [], ranges: const ['03:00-05:00']), ['03:00-05:00']);
  });

  group('整個月沒有人能上的班別', () {
    final need = {for (var d = 1; d <= 31; d++) d: {'早': 1, '午': 1, '晚': d == 5 ? 1 : 0}};
    PlanPerson p(String id, List<String> marks, {bool full = true, Map<int, String> week = const {}}) =>
        PlanPerson(id: id, name: id, full: full, marks: marks, weekdayMarks: week);

    test('有設人數、卻沒有人能上：列出來；沒設人數的不提醒', () {
      expect(marksNobodyCan([p('a', const ['早'])], need, _times), ['午', '晚']);
      expect(marksNobodyCan([p('a', const ['早', '午'])], {1: {'早': 1, '午': 1, '晚': 0}}, _times), isEmpty);
    });
    test('兼職的時段、只有星期幾能上的班，也算能上', () {
      expect(marksNobodyCan([p('a', const ['早', '午']), p('b', const ['17:00-23:00'], full: false)], need, _times), isEmpty);
      expect(marksNobodyCan([p('a', const ['早', '午'], week: const {5: '晚'})], need, _times), isEmpty);
    });
    test('每個人都沒設條件（公版的預設）：不會有沒人能上的班', () {
      expect(marksNobodyCan([p('a', open(true)), p('b', open(false), full: false)], need, _times), isEmpty);
    });
  });

  test('實際排一次：三個班別、沒有人設過條件，每天每個班都有人（原本午班整個月 0 人、兼職一個都沒排到）', () {
    const days = 31;
    final markNeed = {for (var d = 1; d <= days; d++) d: {'早': 1, '午': 1, '晚': 1}};
    PlanResult plan(List<String> full, List<String> part) => planShifts(
        year: 2026,
        month: 12,
        people: [
          for (final id in ['甲', '乙', '丙', '丁'])
            PlanPerson(id: id, name: id, full: true, offTarget: 8, marks: full),
          PlanPerson(id: '兼', name: '兼', full: false, marks: part),
        ],
        needByDay: {for (var d = 1; d <= days; d++) d: 3},
        minFullByDay: const {},
        markNeedByDay: markNeed,
        codeTimes: _times);
    int filled(PlanResult r, String mark) => {
          for (var d = 1; d <= days; d++)
            if (r.entries.values.any((m) => m[d] != null && markSlotOf(m[d]!, _times) == mark)) d
        }.length;

    final now = plan(open(true), open(false, ranges: const ['17:00-23:00']));
    for (final m in _times.keys) {
      expect(filled(now, m), days, reason: '$m 班每天都要有人');
    }
    expect(now.entries['兼'] ?? const {}, isNotEmpty, reason: '兼職也排得到');

    // 反證：照原本的預設（正職前兩個班別）真的會整個月沒有人
    final old = plan(const ['早', '午'], const ['17:00-23:00']);
    expect(filled(old, '晚'), lessThan(days));
  });
}
