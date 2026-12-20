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
}
