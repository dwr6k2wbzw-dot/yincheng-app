// 病假、事假（第 6 批 D-15、F-12、A-07，ops 0367）：班表記得下來、不算應休；月薪的人自動扣，可以改
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/payroll_review.dart';
import 'package:yincheng_ops/data/shift_marks.dart';
import 'package:yincheng_ops/data/shift_planner.dart';
import 'package:yincheng_ops/services/payroll_export.dart';

void main() {
  test('記號：不算上班、不算應休、不算特休，選單看得到', () {
    for (final m in ['病假', '事假']) {
      expect((ShiftMonth.isOn(m), ShiftMonth.isOff(m), ShiftMonth.isLeave(m), ShiftMonth.isAway(m), ShiftMonth.isAbsence(m)),
          (false, false, false, true, true), reason: m);
      expect(isWorkMark(m), isFalse);
    }
    expect(ShiftMonth.isAbsence('特休'), isFalse);
    expect(storeMarks('yc', null), containsAllInOrder(['休', '指休', '特休', '病假', '事假']));
    expect(leaveDaysIn(const {1: '病假', 2: '事假', 3: '特休', 4: '休', 5: 'V'}), 3);
  });

  group('月薪扣多少（同資料庫 app.payroll_leave_cut）', () {
    LeaveCut cut(double sick, double personal, {double? emp, double? override, String type = 'monthly'}) =>
        LeaveCut.of(type, 36000, sick: sick, personal: personal, empDays: emp, override: override);
    test('事假扣一天、病假扣半天', () {
      expect(cut(1, 0).amount, 600);
      expect(cut(0, 1).amount, 1200);
      expect(cut(1, 2).amount, 3000);
      expect(cut(0, 0).amount, 0);
    });
    test('四捨五入到元；最多扣到底薪為止', () {
      expect(LeaveCut.of('monthly', 32000, sick: 1, personal: 0).amount, 533);
      expect(cut(0, 5, emp: 3).amount, 3600, reason: '只做 3 天、請 5 天假：扣完為止，不會變負的');
    });
    test('手動改過用改的（改成 0 也算）；時薪、日薪不另外扣', () {
      expect(cut(1, 0, override: 0).amount, 0);
      expect(cut(1, 0, override: 200).amount, 200);
      expect((cut(1, 1, type: 'hourly').amount, cut(1, 1, type: 'daily').amount), (0, 0));
      expect(cut(1, 1, type: 'hourly', override: 500).amount, 0);
    });
    test('實發扣掉；天數寫得出來', () {
      expect(payrollTotal(payType: 'monthly', base: 36000, leaveCut: 600, bonus: 1000), 36400);
      expect(cut(1, 2).days, '病假 1 天、事假 2 天');
      expect(cut(0, 0.5).days, '事假 0.5 天');
    });
  });

  test('薪資單：支出那一欄多一行，自動算的寫得出算式；收入減支出等於實發', () {
    PayrollSlip slip(LeaveCut c) => PayrollSlip(
        month: DateTime(2027, 1), storeName: '店', personName: '小美', payType: 'monthly', baseAmount: 36000, leave: c,
        gross: 36000 - c.amount);
    final auto = slip(LeaveCut.of('monthly', 36000, sick: 1, personal: 2));
    expect(auto.deductionLines().first, (label: '請假扣薪', detail: '36000÷30 × 2.5 天（事假 2 天、病假 1 天算一半）', amount: 3000.0));
    expect(auto.incomeTotal - auto.deductionTotal, auto.gross);
    final hand = slip(LeaveCut.of('monthly', 36000, sick: 1, personal: 2, override: 2000));
    expect(hand.deductionLines().first, (label: '請假扣薪', detail: '病假 1 天、事假 2 天', amount: 2000.0));
    expect(slip(LeaveCut.of('monthly', 36000, sick: 1, personal: 0, override: 0)).deductionLines(), isEmpty);
  });

  test('資料庫的列：薪資、薪資單、預估都讀得到；舊的資料庫沒有這幾欄', () {
    final row = {'person_id': 'p', 'name': '小美', 'pay_type': 'monthly', 'base_amount': 36000, 'gross': 33000,
      'sick_days': 1, 'personal_days': 2, 'leave_cut': 3000, 'leave_cut_override': null};
    final r = PayrollRow.fromRow(row);
    expect((r.leave.sick, r.leave.personal, r.leave.amount, r.leave.override), (1.0, 2.0, 3000.0, null));
    final e = PayrollEstimateRow.fromRow({...row, 'rate': 36000, 'basis': 'monthly'});
    expect(e.howLabel, '月薪 36,000，請假扣 3,000');
    expect(PayrollRow.fromRow({'person_id': 'p', 'pay_type': 'monthly'}).leave.any, isFalse);
  });

  group('示範版：從班表到薪資', () {
    final month = DateTime(bizMonth().year, bizMonth().month + 2);
    const who = 'f1';
    Future<PayrollRow> mine(DemoRepository r) async => (await r.payrollMonth('yc', month)).firstWhere((x) => x.personId == who);

    test('劃病假 1 天、事假 2 天 → 自動扣；改金額留著；班表再改就回到自動算', () async {
      final repo = DemoRepository();
      final base = (await repo.payrollEstimate('yc', month)).rows.firstWhere((x) => x.personId == who);
      expect(base.payType, 'monthly');
      await repo.preparePayroll('yc', month);
      final before = await mine(repo);
      for (final (d, m) in [(3, '病假'), (4, '事假'), (5, '事假')]) {
        await repo.setShift('yc', who, DateTime(month.year, month.month, d), m);
      }
      final auto = LeaveCut.auto(before.baseAmount!, sick: 1, personal: 2);
      final est = (await repo.payrollEstimate('yc', month)).rows.firstWhere((x) => x.personId == who);
      expect((est.leave.days, est.leave.amount), ('病假 1 天、事假 2 天', auto));
      expect(base.estimate! - est.estimate!, auto, reason: '人事預估跟著少');

      // 草稿還沒更新：列出來差在哪、更新後會變多少
      final change = payrollScheduleChanges(await repo.payrollMonth('yc', month), await repo.payrollEstimate('yc', month))
          .firstWhere((c) => c.row.personId == who);
      expect(change.text, contains('請假 沒有 → 病假 1 天、事假 2 天'));
      expect(change.projected, before.gross! - auto);

      await repo.preparePayroll('yc', month);
      var r = await mine(repo);
      expect(r.gross, before.gross! - auto);
      Future<void> save(double? v) async => await repo.savePayrollEntry('yc', who, month,
          bonus: r.bonus, extras: r.extras, adjust: PayrollAdjust(setLeaveCut: true, leaveCut: v), expectUpdatedAt: r.updatedAtRaw);
      await save(500);
      r = await mine(repo);
      expect((r.leave.override, r.gross), (500, before.gross! - 500));
      await repo.preparePayroll('yc', month);
      r = await mine(repo);
      expect(r.leave.override, 500, reason: '天數沒變，重新帶入留著手動改的');
      await save(auto);
      r = await mine(repo);
      expect(r.leave.override, isNull, reason: '填的跟自動算的一樣＝不算手動改');

      await save(500);
      await repo.setShift('yc', who, DateTime(month.year, month.month, 5), 'V');
      await repo.preparePayroll('yc', month);
      r = await mine(repo);
      expect((r.leave.days, r.leave.override), ('病假 1 天、事假 1 天', null), reason: '請假天數變了，回到自動算');

      // 匯出的薪資表多一欄
      final x = PayrollExport(storeName: '示範酒吧', month: month, rows: await repo.payrollMonth('yc', month));
      expect(x.columns().deduction.first, '請假扣薪');
    });

    test('沒請假的、時薪的不能填請假扣薪', () async {
      final repo = DemoRepository();
      await repo.preparePayroll('yc', month);
      final r = await mine(repo);
      await expectLater(
          repo.savePayrollEntry('yc', who, month,
              bonus: r.bonus, extras: r.extras, adjust: const PayrollAdjust(setLeaveCut: true, leaveCut: 300), expectUpdatedAt: r.updatedAtRaw),
          throwsA(predicate((e) => '$e'.contains('請假扣薪只有月薪'))));
    });
  });

  test('等你核准：店長不能核准自己送的，不算；看得到那個月的', () async {
    final repo = DemoRepository();
    final p = (await repo.attendancePending('yc'))!;
    final ot = (await repo.overtimeList('yc', DateTime(2000), DateTime(2999))).where((o) => o.pending).length;
    expect(p.overtime, ot);
    expect(p.text, contains('加班 $ot 筆'));
    expect((await repo.attendancePending('yc', month: DateTime(2001)))!.total, 0);
  });

  test('發布薪資前：還有申請沒核准就提醒（不擋）', () {
    List<String> w({int a = 0, int o = 0}) =>
        payrollPublishWarnings(DateTime(2026, 11), DateTime(2026, 12, 9), const [], null, amendments: a, overtime: o);
    expect(w(), isEmpty);
    expect(w(a: 2, o: 1), ['11 月還有補登 2 筆、加班 1 筆等你核准。發布以後才核准的加班，不會算進這個月']);
    expect(w(a: 2), ['11 月還有補登 2 筆等你核准']);
  });
}
