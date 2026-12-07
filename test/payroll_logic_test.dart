// 掌櫃功能邏輯測試（2026-12-08）的薪資修正：日薪劃特休照算一天（#4）、打卡比班表少很多要提醒（#11）。人名都是虛構的
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/payroll.dart';

PayrollRow _row(String type, {double? autoDays, double? autoHours, double? daysOverride}) => PayrollRow(
    personId: 'p1', name: '示範', payType: type, autoDays: autoDays, autoHours: autoHours, daysOverride: daysOverride);

void main() {
  test('日薪：帶入班表的天數含特休（薪資預估照班表算的天數）', () {
    final f = scheduleFill(
        payType: 'daily',
        sched: const PayrollEstimateRow(personId: 'p1', name: '示範', basis: 'schedule', days: 22, schedDays: 21))!;
    expect(f.value, 22);
    // 已經照薪資草稿算（月份過完、草稿有天數）：照班表上班天數
    final p = scheduleFill(
        payType: 'daily',
        sched: const PayrollEstimateRow(personId: 'p1', name: '示範', basis: 'payroll', days: 10, schedDays: 21))!;
    expect(p.value, 21);
  });

  test('打卡比班表少很多：寫出來請老闆確認', () {
    const sched = PayrollEstimateRow(personId: 'p1', name: '示範', schedDays: 21, schedHours: 168);
    expect(attendanceShortNote(_row('daily', autoDays: 10), sched), '班表 21 天、打卡 10 天，請確認有沒有漏打卡');
    expect(attendanceShortNote(_row('daily', autoDays: 20), sched), isNull, reason: '只少 1 天');
    expect(attendanceShortNote(_row('daily', autoDays: 10, daysOverride: 21), sched), isNull, reason: '老闆手動改過');
    expect(attendanceShortNote(_row('daily'), sched), isNull, reason: '沒有打卡帶入（沒開打卡）');
    expect(attendanceShortNote(_row('hourly', autoHours: 120.5), sched), '班表 168 小時、打卡 120.5 小時，請確認有沒有漏打卡');
    expect(attendanceShortNote(_row('hourly', autoHours: 160), sched), isNull);
    expect(attendanceShortNote(_row('monthly'), sched), isNull);
    expect(attendanceShortNote(_row('daily', autoDays: 10), null), isNull);
  });
}
