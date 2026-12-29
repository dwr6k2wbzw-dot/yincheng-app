import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/payroll_review.dart';
import 'package:yincheng_ops/data/payroll_snapshot.dart';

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
  group('班表預估保留分鐘到月底，與整批帶入一致', () {
    const days = [
      {'d': '2026-12-01', 'h': 8.08, 'k': 'work'},
      {'d': '2026-12-02', 'h': 8.08, 'k': 'work'},
      {'d': '2026-12-03', 'h': 8.08, 'k': 'work'},
    ];
    const summary = {
      'ot1': 0.24, 'ot2': 0, 'rest1': 0, 'rest2': 0, 'rest3': 0, 'hol': 0, 'hol_days': 0,
    };
    PayrollEstimateRow parse(Map<String, dynamic> value) => PayrollEstimateRow.fromRow({
      'person_id': 'a', 'name': '甲', 'pay_type': 'hourly', 'rate': 200,
      'sched_hours': 24.25, 'sched_lsa': value, 'lsa_extra': 16.32,
    });

    test('三天各加班 5 分，重帶後加班半小時、實發多 34 元；不修改原先加給或預估卡', () {
      const raw = {...summary, 'days': days};
      final sched = parse(raw);
      const draft = PayrollRow(personId: 'a', name: '甲', payType: 'hourly', baseAmount: 200,
          scheduleBased: true, autoHours: 24.5, hours: 24.5, gross: 4900, otMode: 'lsa', lsaAuto: LsaHours());
      final change = payrollScheduleChanges([draft], PayrollEstimate([sched])).single;
      expect(change.scheduled, 24.5);
      expect(change.extrasChanged, isTrue);
      expect(change.projected, 4934);
      expect(scheduleFill(payType: 'hourly', sched: sched)!.lsa!.ot1, 0.5);
      expect(sched.lsaExtra, 16.32);
      expect(LsaHours.fromAuto(raw)!.ot1, 0.24);
    });

    test('保留伺服器的休息日、例假和假日，不能用不完整日期重新排第六天', () {
      final sched = parse({
        ...summary, 'ot1': 0, 'rest1': 6, 'rest2': 18, 'rest3': 0.24, 'hol': 0.24, 'hol_days': 3,
        'days': [
          for (final d in days) {...d, 'k': 'rest'},
          {'d': '2026-12-04', 'h': 0.08, 'k': 'hol'},
          {'d': '2026-12-05', 'h': 0.08, 'k': 'off'},
          {'d': '2026-12-06', 'h': 0.08, 'k': 'hol'},
        ],
      });
      final lsa = sched.schedLsa!.halfRounded();
      expect([lsa.ot1, lsa.rest1, lsa.rest2, lsa.rest3, lsa.hol, lsa.holDays], [0, 6, 18, 0.5, 0.5, 3]);
    });

    test('缺明細、錯誤格式、日期重複、七格合計不符都保留原值', () {
      for (final invalid in [
        null, 'bad', [], days.take(2).toList(), [days.first, days.first, days.last],
        for (final fields in [{'d': '2026-12-32'}, {'k': 'unknown'}, {'h': '8.08'}])
          [{...days.first, ...fields}, ...days.skip(1)],
      ]) {
        expect(parse({...summary, 'days': invalid}).schedLsa!.ot1, 0.24);
      }
      expect(parse({...summary, 'rest2': 1, 'days': days}).schedLsa!.ot1, 0.24);
      expect(parse({...summary, 'days': days}..remove('rest1')).schedLsa!.ot1, 0.24);
    });
  });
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
  test('列進待匯款之後班表又改：說幾個人要再核對、實發多多少（實測 2026-12-30 A01：草稿 0 元，待匯款寫沒有薪資要匯）', () {
    PayrollSnapshot shot(List<PayrollRow> rows, PayrollEstimate? est, {String status = 'draft'}) => (
          storeId: 'a', month: DateTime(2026, 12), settings: const PayrollSettings(otMode: 'lsa'),
          report: PayrollReport(status: status, people: rows.length), rows: rows, estimate: est, plan: null, insured: null, pensions: const {});
    const zero = PayrollRow(personId: 'a', name: '甲', payType: 'hourly', baseAmount: 237, scheduleBased: true, autoHours: 0, hours: 0, gross: 0, otMode: 'lsa', lsaAuto: LsaHours());
    PayrollEstimate hours(double h, {double rate = 237, String type = 'hourly'}) => PayrollEstimate([
          PayrollEstimateRow(personId: 'a', name: '甲', payType: type, rate: rate, basis: 'schedule', hours: h, schedHours: h, schedLsa: const LsaHours()),
        ]);
    expect(shot([zero], hours(8)).recheck, (people: 1, delta: 1896));
    expect(shot([zero], hours(0)).recheck, isNull, reason: '一樣就不用說');
    expect(shot([zero], hours(8), status: 'published').recheck, isNull, reason: '發布了就照發布的');
    expect(shot([zero], null).recheck, isNull, reason: '讀不到預估不亂猜');
    expect(shot([zero], hours(8, rate: 250)).recheck, (people: 1, delta: null), reason: '薪率也改了：要重新帶入才知道');
    // 班表上有班、草稿裡沒有這個人（建立草稿之後才加進來的）
    expect(shot([], hours(8)).recheck, (people: 1, delta: null));
    expect(shot([], hours(0)).recheck, isNull, reason: '這個月沒有他的班，不用提');
    final other = PayrollEstimate([
      ...hours(0).rows,
      const PayrollEstimateRow(personId: 'b', name: '乙', payType: 'hourly', rate: 200, basis: 'schedule', hours: 4, schedHours: 4, schedLsa: LsaHours()),
    ]);
    expect(shot([zero], other).recheck, (people: 1, delta: null), reason: '乙還沒帶入草稿');
  });
  test('舊草稿沒有自動帶入值，仍比對時數、日數並保留手動 0', () {
    const rows = [
      PayrollRow(personId: 'a', name: '甲', payType: 'hourly', baseAmount: 200, hours: 0, gross: 0),
      PayrollRow(personId: 'b', name: '乙', payType: 'daily', baseAmount: 1500, days: 0, daysOverride: 0, gross: 0),
    ];
    const current = PayrollEstimate([
      PayrollEstimateRow(personId: 'a', name: '甲', payType: 'hourly', rate: 200, schedHours: 8),
      PayrollEstimateRow(personId: 'b', name: '乙', payType: 'daily', rate: 1500, schedDays: 2),
    ]);
    final changes = payrollScheduleChanges(rows, current);
    expect(changes.map((e) => e.previous), [0, 0]);
    expect(changes.map((e) => e.scheduled), [8, 2]);
    expect(changes.map((e) => e.projected), [1600, 0]);
    expect(changes.last.manual, 0);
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
  test('加班費設定異動不沿用舊算法試算，固定單價影響月薪和有核准加班的日薪，隱藏列不列入', () {
    const fixed = PayrollSettings(otRate: 300);
    const salary = PayrollRow(personId: 'b', name: '乙', payType: 'monthly', otHours: 2);
    const hourly = PayrollRow(personId: 'c', name: '丙', payType: 'hourly');
    const hidden = PayrollRow(personId: 'd', name: '丁', payType: 'monthly', hidden: true);
    expect(payrollOvertimeChanged(row, fixed), isTrue);
    expect(payrollOvertimeChanged(salary, fixed), isTrue);
    expect(payrollOvertimeChanged(hourly, fixed), isFalse);
    expect(payrollOvertimeChanged(hidden, fixed), isFalse);
    expect(payrollScheduleChanges([row], estimate, settings: fixed).single.projected, isNull);
    // 日薪核准的加班照固定時薪算（ops 0360）：單價改了，發布前也要先說；沒有加班的不受影響
    const daily = PayrollRow(personId: 'e', name: '戊', payType: 'daily', baseAmount: 1600, autoDays: 1, days: 1,
        autoOtHours: 3, otHours: 3, gross: 2200);
    const noOvertime = PayrollRow(personId: 'f', name: '己', payType: 'daily', baseAmount: 1600, autoDays: 1, days: 1, gross: 1600);
    expect(payrollOvertimeChanged(daily, fixed), isTrue);
    expect(payrollOvertimeChanged(daily, const PayrollSettings()), isFalse);
    expect(payrollOvertimeChanged(noOvertime, fixed), isFalse);
    // 又多排一天：單價沒改就算得出來（3,200＋600），改過就不拿舊單價猜
    const more = PayrollEstimate([
      PayrollEstimateRow(personId: 'e', name: '戊', payType: 'daily', rate: 1600, schedDays: 2, schedPaidDays: 2),
    ]);
    expect(payrollScheduleChanges([daily], more, settings: const PayrollSettings()).single.projected, 3800);
    expect(payrollScheduleChanges([daily], more, settings: fixed).single.projected, isNull);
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
