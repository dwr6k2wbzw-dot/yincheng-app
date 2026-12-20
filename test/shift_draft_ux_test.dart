import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/shift_planner.dart';

void main() {
  group('接著編輯排班草稿', () {
    test('重開時保留主班表新增、清除與修改，過去一律同步，未動的草稿繼續保留', () {
      final live = <String, Map<int, String>>{
        'p': {1: 'V', 3: 'V', 4: 'V', 5: 'V'},
      };
      final snapshot = snapshotPlanDraft({
        'p': {1: '休', 3: 'A', 4: 'A', 5: 'A', 6: 'A', 7: '休'},
      }, live);
      live['p']!
        ..remove(1)
        ..remove(3)
        ..[2] = 'B'
        ..[4] = 'B'
        ..[6] = 'A';
      final saved = ShiftPlanDraft.fromRow({
        'plan': {
          for (final e in snapshot.entries)
            e.key: {for (final v in e.value.entries) '${v.key}': v.value},
        },
        'locked': {'p': [1, 2]},
      });
      final restored = restorePlanDraft(
          ids: ['p'], days: 31, past: 1, saved: saved, live: live);
      expect(restored.entries, {
        'p': {2: 'B', 4: 'B', 5: 'A', 6: 'A', 7: '休'}
      });
      expect(restored.conflicts.map((x) => x.day), [2, 3, 4]);
      expect(restored.conflicts[1].draft, 'A');
      expect(restored.conflicts[1].live, isNull);
      expect(snapshot['@base:p']![3], 'V');
    });

    test('主班表原本空白、草稿存完才新增，重開時仍能辨識', () {
      final stored = snapshotPlanDraft({'p': {}}, {});
      final restored = restorePlanDraft(
        ids: ['p'], days: 31, past: 0,
        saved: ShiftPlanDraft(stored, const {}, null, null),
        live: {'p': {15: 'V'}},
      );
      expect(restored.entries['p']![15], 'V');
      expect(restored.conflicts.single.day, 15);
    });

    test('舊草稿沒有對照資訊，先保護現有班，其他空白可沿用草稿', () {
      final restored = restorePlanDraft(
        ids: ['p', 'new'], days: 31, past: 1,
        saved: const ShiftPlanDraft({'p': {1: 'A', 2: 'A', 3: 'A'}}, {}, null, null),
        live: {'p': {1: 'B', 2: 'B'}, 'new': {8: 'V'}},
      );
      expect(restored.entries, {'p': {1: 'B', 2: 'B', 3: 'A'}, 'new': {8: 'V'}});
      expect(restored.conflicts.map((x) => x.day), [2, 8]);
    });
  });

  group('只補缺班', () {
    const a = PlanPerson(id: 'a', name: '甲', full: true, marks: ['A']);
    const b = PlanPerson(id: 'b', name: '乙', full: false, marks: ['B']);
    const c = PlanPerson(id: 'c', name: '丙', full: false, marks: ['C']);

    test('支援人員不復原已清掉的班，最後工作日後不加班也不清掉舊格', () {
      final fixed = {
        'b': fixedDraftGaps(
          draft: {1: 'B', 2: 'C'}, live: {3: 'B'}, locked: const {},
          days: 31, past: 1, supportOnly: true, leaveAfter: null,
        ),
        'c': fixedDraftGaps(
          draft: {5: '休'}, live: {1: 'C'}, locked: {2},
          days: 31, past: 1, supportOnly: false, leaveAfter: 3,
        ),
      };
      final result = planShifts(
        year: 2027, month: 1, people: [b, c],
        needByDay: {1: 2, 2: 2, 3: 2, 4: 2, 5: 2}, minFullByDay: {},
        fixed: fixed, gapsOnly: true, tries: 2,
      );
      expect(result.entries['b'], {2: 'C'});
      expect(result.entries['c'], {1: 'C', 3: 'C', 5: '休'});
    });

    test('不為了湊正職天數增加額外人力，保留鎖定空白、指休、特休及原有時段', () {
      const fixed = {
        'a': {1: '指休', 2: '特休', 3: 'A', 4: '休'},
        'b': {1: '18:00-01:00', 2: ''},
        'c': {4: 'C'},
      };
      final result = planShifts(
        year: 2027, month: 1, people: [a, b, c],
        needByDay: {1: 1, 2: 1, 3: 1, 4: 1, 5: 1}, minFullByDay: {5: 1},
        fixed: fixed, gapsOnly: true, tries: 3,
      );
      expect(result.entries['a'], {...fixed['a']!, 5: 'A'});
      expect(result.entries['b'], {1: '18:00-01:00'});
      expect(result.entries['c'], {2: 'C', 4: 'C'});
      expect(result.check!.shortDays, isEmpty);
      expect(result.check!.restDays['a'], 2);
    });

    test('不能因缺正職就把已足額的班次超排，或塞不符合需求的班別', () {
      final result = planShifts(
        year: 2027, month: 1, people: [a, b, c],
        needByDay: {1: 1, 2: 2}, minFullByDay: {1: 1, 2: 1},
        fixed: {'b': {1: 'B', 2: 'B'}},
        markNeedByDay: {2: {'B': 1, 'C': 1}}, codeTimes: {'A': null, 'B': null, 'C': null},
        gapsOnly: true, tries: 2,
      );
      expect(result.entries['a'], isEmpty);
      expect(result.entries['b'], {1: 'B', 2: 'B'});
      expect(result.entries['c'], {2: 'C'});
      expect(result.check!.shortDays, {1, 2});
    });

    test('無可用人力時，原來的班仍在，指休與跨店衝突不會被排進去', () {
      final result = planShifts(
        year: 2027, month: 1, people: [
          a, b, const PlanPerson(id: 'c', name: '丙', full: false, marks: ['C'], busy: {2}),
        ],
        needByDay: {1: 1, 2: 1}, minFullByDay: {},
        requests: {'a': {2: 'off'}, 'b': {2: 'special'}},
        fixed: {'a': {1: 'A'}}, gapsOnly: true, tries: 2,
      );
      expect(result.entries['a'], {1: 'A'});
      expect(result.entries['b'], isEmpty);
      expect(result.entries['c'], isEmpty);
      expect(result.check!.shortDays, {2});
    });
  });
}
