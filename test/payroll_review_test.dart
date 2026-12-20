import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/payroll_review.dart';

void main() {
  const premium = LsaHours(ot1: 3, hol: 8);
  const deductions = PayExtras(laborIns: 277, healthIns: 172);
  const row = PayrollRow(personId: 'a', name: '甲', payType: 'hourly', baseAmount: 200,
      scheduleBased: true, autoHours: 51, hours: 51, gross: 11555, otMode: 'lsa',
      lsa: premium, lsaAuto: premium, extras: deductions);
  const estimate = PayrollEstimate([
    PayrollEstimateRow(personId: 'a', name: '甲', payType: 'hourly', rate: 200,
        basis: 'payroll', hours: 51, schedHours: 57.5, schedLsa: premium),
  ]);
  test('月底已過仍比主班表，非零時數變動、加給與扣項只算一次', () {
    final c = payrollScheduleChanges([row], estimate).single;
    expect(c.previous, 51);
    expect(c.scheduled, 57.5);
    expect(c.projected, 12855);
    expect(c.projected! - row.gross!, 1300);
    final parts = payrollBreakdown(PayrollSlip.fromPayrollRow(row, DateTime(2026, 12), '測試'));
    expect(parts.base, 10200);
    expect(parts.additional, 1804);
    expect(parts.deductions, 449);
  });
  test('手動 0 不覆蓋，移除最後一班也能抓到，不洩漏隱藏薪資', () {
    const manual = PayrollRow(personId: 'a', name: '甲', payType: 'hourly', baseAmount: 200,
        scheduleBased: true, autoHours: 51, hours: 0, hoursOverride: 0, bonus: 300, gross: 300);
    const hidden = PayrollRow(personId: 'a', name: '甲', hidden: true, payType: 'hourly', autoHours: 51);
    final c = payrollScheduleChanges([manual], estimate).single;
    expect(c.manual, 0);
    expect(c.projected, 300);
    expect(payrollScheduleChanges([hidden], estimate), isEmpty);
    expect(payrollScheduleChanges([row], const PayrollEstimate([
      PayrollEstimateRow(personId: 'a', name: '甲', payType: 'hourly', rate: 200, schedLsa: LsaHours()),
    ])).single.scheduled, 0);
  });
  test('時數相同但假日加給改了；日薪含有薪特休', () {
    const daily = PayrollRow(personId: 'b', name: '乙', payType: 'daily', baseAmount: 1800, autoDays: 10);
    final changes = payrollScheduleChanges([row, daily], const PayrollEstimate([
      PayrollEstimateRow(personId: 'a', name: '甲', payType: 'hourly', rate: 200,
          schedHours: 51, schedLsa: LsaHours(ot1: 3)),
      PayrollEstimateRow(personId: 'b', name: '乙', payType: 'daily', rate: 1800,
          schedDays: 10, schedPaidDays: 11),
    ]));
    expect(changes.first.extrasChanged, isTrue);
    expect(changes.first.projected, 9955);
    expect(changes.last.projected, 19800);
  });
  test('加班費設定異動不沿用舊算法試算，固定單價只影響月薪，隱藏列不列入', () {
    const fixed = PayrollSettings(otRate: 300);
    const salary = PayrollRow(personId: 'b', name: '乙', payType: 'monthly', otHours: 2);
    const hourly = PayrollRow(personId: 'c', name: '丙', payType: 'hourly');
    const hidden = PayrollRow(personId: 'd', name: '丁', payType: 'monthly', hidden: true);
    expect(payrollOvertimeChanged(row, fixed), isTrue);
    expect(payrollOvertimeChanged(salary, fixed), isTrue);
    expect(payrollOvertimeChanged(hourly, fixed), isFalse);
    expect(payrollOvertimeChanged(hidden, fixed), isFalse);
    expect(payrollScheduleChanges([row], estimate, settings: fixed).single.projected, isNull);
  });
  test('同樣日薪但已調薪，提示新金額', () {
    const daily = PayrollRow(personId: 'b', name: '乙', payType: 'daily', baseAmount: 1800);
    const updated = PayrollEstimate([
      PayrollEstimateRow(personId: 'b', name: '乙', payType: 'daily', rate: 1900),
    ]);
    final change = payrollTypeChanges(DateTime(2026, 12), [daily], updated).single;
    expect(change.nextRate, 1900);
    expect(change.removed, isEmpty);
  });
  test('改為日薪只列保費，改為月薪只列原加給，方式與金額相同不告警', () {
    final month = DateTime(2026, 12);
    PayTypeChange change(String type) => payrollTypeChanges(month, [row], PayrollEstimate([
      PayrollEstimateRow(personId: 'a', name: '甲', payType: type, rate: 2000),
    ])).single;
    expect(change('daily').removed.map((e) => e.amount), [277, 172]);
    expect(change('monthly').removed.map((e) => e.amount), [204, 1600]);
    expect(payrollTypeChanges(month, [row], estimate), isEmpty);
  });
}
