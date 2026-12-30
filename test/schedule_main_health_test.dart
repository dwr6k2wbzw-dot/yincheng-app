import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/schedule_health.dart';
import 'package:yincheng_ops/data/shift_planner.dart';

void main() {
  test('手動時段預覽辨認跨午夜與同時起訖，保留分鐘', () {
    expect(manualShiftRange('18：00 ～ 18：00')?.fullDay, true);
    expect(manualShiftRange('18:00-18:00')?.preview, '18:00 → 隔日 18:00，共 24 小時');
    expect(manualShiftRange('19:00-01:30')?.fullDay, false);
    expect(manualShiftRange('19:00-01:30')?.preview, '19:00 → 隔日 01:30，共 6.5 小時');
    expect(manualShiftRange('18:00-17:59')?.preview, '18:00 → 隔日 17:59，共 23 小時 59 分鐘');
    expect(manualShiftRange('09:00-09:05')?.preview, '09:00 → 09:05，共 5 分鐘');
    expect(manualShiftRange('24:00-00:30'), isNull);
    expect(manualShiftRange('18:60-18:00'), isNull);
  });

  test('人數已足仍能抓到早班及正職不足，兼職時段與特殊日期採用自排規則', () {
    final month = DateTime(2026, 12);
    final people = [
      ShiftPerson(id: 'a', name: '甲', kind: 'part'),
      ShiftPerson(id: 'b', name: '乙', kind: 'part'),
      ShiftPerson(id: 'c', name: '丙'),
    ];
    final data = ShiftMonth(month, people, {
      'a': {1: '08:00-12:00'},
      'b': {1: 'L'},
      'c': {1: 'L'},
    }, {}, {}, [], null, const ShiftOptions([
      ShiftMarkOption(kind: 'code', mark: 'M', label: '早班', timeRange: '08:00-12:00'),
      ShiftMarkOption(kind: 'code', mark: 'L', label: '晚班', timeRange: '18:00-23:00'),
    ]));
    final s = {month.weekday: const StaffingNeed(3, 1, {'M': 2, 'L': 1})};
    final setup = ShiftPlanSetup(staffing: s, rules: const {'c': ShiftRule(personId: 'c', planAsPart: true)});
    expect(scheduleDayCoverage(data, 1, setup, byCode: true).notes, ['早班少 1 人', '缺正職 1 人']);
    expect(scheduleDayCoverage(data, 1, setup, byCode: false).notes, ['缺正職 1 人']);
    expect(scheduleDayCoverage(data, 1, ShiftPlanSetup(staffing: s, specialDays: const {1: 0}), byCode: true).notes, isEmpty);
    data.marks['b']![1] = 'M';
    expect(scheduleDayCoverage(data, 1, ShiftPlanSetup(staffing: s), byCode: true).notes, isEmpty);
  });

  group('人數夠、但有一段時間少人（實測 2026-12-30 A02：早班 8–16 點，只排到 12 點也寫 1/1）', () {
    const times = {'M': '08:00-16:00', 'L': '14:00-22:00', 'N': '18:00-02:00'};
    List<String> gaps(Map<String, int> need, List<String> marks, [Map<String, String?> t = times]) => partialShiftGaps(need, marks, t);

    test('只排半天：說從幾點開始少人；排滿、換班有接上就不說', () {
      expect(gaps({'M': 1}, ['08:00-12:00']), ['12:00–16:00 少 1 人']);
      expect(gaps({'M': 1}, ['08:00-16:00']), isEmpty);
      expect(gaps({'M': 1}, ['M']), isEmpty);
      expect(gaps({'M': 1, 'L': 1}, ['M', 'L']), isEmpty);
      expect(gaps({'M': 1}, ['08:00-12:00', '12:00-16:00']), isEmpty, reason: '兩個人接著上，有接到');
      expect(gaps({'M': 2}, ['M', '08:00-13:00']), ['13:00–16:00 少 1 人']);
      expect(gaps({'M': 1}, ['09:00-15:00']), ['08:00–09:00 少 1 人', '15:00–16:00 少 1 人']);
    });
    test('少幾個人照時段分開寫；別的班有多的人剛好補上就不說', () {
      expect(gaps({'M': 2}, ['08:00-12:00', '08:00-14:00']), ['12:00–14:00 少 1 人', '14:00–16:00 少 2 人']);
      expect(gaps({'M': 1, 'L': 1}, ['08:00-14:00', 'L', 'L']), isEmpty, reason: '晚班多一個人，14 點以後補得上');
    });
    test('過半夜的班也算；差不到半小時不提', () {
      expect(gaps({'N': 1}, ['18:00-23:00']), ['23:00–02:00 少 1 人']);
      expect(gaps({'N': 2}, ['N', '00:00-02:00']), isEmpty, reason: '重疊太少，不算晚班那一個，晚班自己就少 1 人（另外說）');
      expect(gaps({'M': 1}, ['08:00-15:45']), isEmpty);
    });
    test('兩頭班中間的空檔不算；人數本來就少的不重複說；看不出幾點上班的不猜', () {
      expect(gaps({'S': 1}, ['S'], {'S': '11:00-21:00|180@14:00'}), isEmpty);
      expect(gaps({'M': 2}, ['M']), isEmpty, reason: '「早班少 1 人」已經說了');
      expect(gaps({'M': 1}, []), isEmpty);
      expect(gaps({'M': 1}, ['08:00-12:00', 'V']), isEmpty, reason: 'V 不知道幾點，可能就是下午');
      expect(gaps({'X': 1}, ['X'], {'X': null}), isEmpty);
    });

    test('班表頁和自動排班的檢查都說得出來；自動排班一樣的時段合成一條提醒，不算缺人', () {
      final month = DateTime(2027, 1);
      final data = ShiftMonth(month, [ShiftPerson(id: 'a', name: '甲', kind: 'part')], {
        'a': {4: '08:00-12:00', 5: '08:00-12:00', 6: 'M'},
      }, {}, {}, [], null, const ShiftOptions([ShiftMarkOption(kind: 'code', mark: 'M', label: '早班', timeRange: '08:00-16:00')]));
      final setup = ShiftPlanSetup(staffing: {for (var w = 1; w <= 7; w++) w: const StaffingNeed(1, 0, {'M': 1})});
      final c = scheduleDayCoverage(data, 4, setup, byCode: true);
      expect(c.notes, isEmpty);
      expect(c.gaps, ['12:00–16:00 少 1 人']);
      expect(scheduleDayCoverage(data, 6, setup, byCode: true).gaps, isEmpty);
      expect(scheduleDayCoverage(data, 4, setup, byCode: false).gaps, isEmpty, reason: '沒照班別設人數的店，不知道幾點要幾個人');
      final check = validateSchedule(
          year: 2027, month: 1, people: const [PlanPerson(id: 'a', name: '甲', full: false, marks: ['08:00-12:00'])], entries: data.marks,
          needByDay: {for (var d = 4; d <= 6; d++) d: 1}, minFullByDay: const {},
          markNeedByDay: {for (var d = 4; d <= 6; d++) d: const {'M': 1}}, codeTimes: const {'M': '08:00-16:00'});
      final part = check.issues.where((i) => i.code == 'partial').toList();
      expect(part.map((i) => (i.level, i.text)), [(3, '1/4～5 人數夠，但 12:00–16:00 少 1 人')]);
      expect(check.partial, {4: ['12:00–16:00 少 1 人'], 5: ['12:00–16:00 少 1 人']});
      expect(check.clean, isTrue);
    });

    test('整天只算人數的店：人數夠、但營業時間有一段沒人，草稿也說得出來（GPT 驗收 ZD30-02：公布後主班表才說 00:30 之後沒人）', () {
      PlanCheck of(Map<int, String> marks, {Map<int, Map<String, int>> need = const {}, Map<String, String?> times = const {}}) => validateSchedule(
          year: 2027, month: 1, people: const [PlanPerson(id: 'a', name: '甲', full: false, marks: ['18:00-00:30'])], entries: {'a': marks},
          needByDay: {for (var d = 4; d <= 6; d++) d: 1}, minFullByDay: const {}, markNeedByDay: need, codeTimes: times,
          nobody: (d, m) => uncoveredTimes('18:00', '01:00', [for (final x in m) times[x] ?? x]));
      final c = of({4: '18:00-00:30', 5: '18:00-01:00'});
      expect(c.partial, {4: ['00:30–01:00 沒人上班']}, reason: '6 號本來就少人，另外說「少 1 人」，不重複');
      expect(c.issues.where((i) => i.code == 'partial').map((i) => (i.level, i.text)), [(3, '1/4 人數夠，但 00:30–01:00 沒人上班')]);
      // 照班別設人數的店：同一段不說兩次
      final n = of({4: '18:00-23:00'}, need: {4: const {'N': 1}}, times: const {'N': '18:00-01:00'});
      expect(n.partial, {4: ['23:00–01:00 沒人上班']});
      // 不用排人的日子（公休、某一天公休）有人上班：不說哪一段沒人，跟班表頁一樣
      expect(of({7: '18:00-23:00'}).partial, isEmpty);
    });
  });
}
