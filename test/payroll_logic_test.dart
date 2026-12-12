// 掌櫃功能邏輯測試（2026-12-08）的薪資修正：日薪劃特休照算一天（#4）。人名都是虛構的
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/payroll.dart';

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
}
