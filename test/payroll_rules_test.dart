// 薪資規則（ops 0360，老闆 2026-12-23）：國定假日上班（加倍／不加發／調到別天）、月薪月中到離職、
// 時薪日薪核准的加班、離職之後的班不算、勞退自提。
// 數字跟私人 repo 的 tests/360_payroll_rules.sql（資料庫端）同一組，兩邊要算出一樣的金額。人名、金額都是虛構的。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/insurance.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/payroll_review.dart';
import 'package:yincheng_ops/data/repository.dart' show StaleWrite;
import 'package:yincheng_ops/services/payroll_export.dart';

final _dec = DateTime(2026, 12);
final _xmas = DateTime(2026, 12, 25);

PayDay _d(int day, double hours, {double ot = 0, bool sched = true, int month = 12}) =>
    (day: DateTime(2026, month, day), hours: hours, ot: ot, sched: sched);

LsaHours _classify(String type, List<PayDay> src, {Set<DateTime>? doubled}) =>
    classifyPayDays(_dec, src, payType: type, doubled: doubled ?? lsaHolidays).hours.halfRounded();

void main() {
  group('月薪沒做滿整個月：月薪 ÷ 30 × 在職天數', () {
    int? pay({double? emp, double ot = 0, LsaHours lsa = const LsaHours(), double self = 0}) => payrollTotal(
        payType: 'monthly', base: 36000, otMode: 'lsa', otHours: ot, lsa: lsa, empDays: emp, pensionSelf: self);

    test('在職 16 天 19,200；加班費照整份月薪算', () {
      expect(pay(emp: 16), 19200);
      expect(pay(emp: 16, ot: 2), 19602);
      expect(pay(emp: 10), 12000);
    });
    test('做滿整個月、31 天的月份在職 30 天：給整個月', () {
      expect(pay(), 36000);
      expect(pay(emp: 30), 36000);
      expect(pay(emp: 31), 36000);
    });
    test('時薪、日薪不看在職天數', () {
      expect(payrollTotal(payType: 'hourly', base: 200, hours: 8, empDays: 10), 1600);
      expect(payrollTotal(payType: 'daily', base: 1600, days: 1, empDays: 10), 1600);
    });
    test('除不盡的照元四捨五入：32,000 在職 10 天 10,667', () {
      expect(payrollTotal(payType: 'monthly', base: 32000, empDays: 10), 10667);
    });
  });

  group('國定假日上班', () {
    test('月薪加發一天（月薪 ÷ 30），不管那天做幾小時', () {
      final h = _classify('monthly', [_d(24, 10), _d(25, 5.5)]);
      expect([h.holDays, h.hol, h.ot1], [1, 0, 0]); // 月薪的加班另外算，不在這裡
      expect(payrollTotal(payType: 'monthly', base: 36000, otMode: 'lsa', lsa: h), 37200);
    });
    test('不加發、調到別天：照選的那天', () {
      final src = [_d(25, 10), _d(28, 9)];
      expect(_classify('monthly', src, doubled: {}).holDays, 0);
      expect(_classify('monthly', src, doubled: {DateTime(2026, 12, 28)}).holDays, 1);
      expect(_classify('monthly', src, doubled: {DateTime(2026, 12, 29)}).holDays, 0); // 那天休
    });
    test('月薪沒排班、只有核准加班的那天不算上班日', () {
      expect(_classify('monthly', [_d(25, 0, ot: 3, sched: false)]).holDays, 0);
    });
    test('時薪 10 小時 3,736、日薪 3,200；不加倍就是一般的一天', () {
      final h = _classify('hourly', [_d(25, 10)]);
      expect([h.hol, h.holDays, h.ot1], [8, 1, 2]);
      expect(payrollTotal(payType: 'hourly', base: 200, hours: 10, otMode: 'lsa', lsa: h), 3736);
      expect(payrollTotal(payType: 'daily', base: 1600, days: 1, otMode: 'lsa', lsa: _classify('daily', [_d(25, 8)])), 3200);
      final none = _classify('hourly', [_d(25, 10)], doubled: {});
      expect([none.hol, none.ot1], [0, 2]);
    });

    HolidayPay hol(String c, {DateTime? to, DateTime? from}) =>
        HolidayPay(day: _xmas, name: '行憲紀念日', choice: c, moveTo: to, from: from);
    test('哪幾天加倍：加倍發＝那天，調到別天＝換那天，不加發＝沒有', () {
      expect(doubledDays(_dec, [hol('double')]), {_xmas});
      expect(doubledDays(_dec, [hol('none')]), isEmpty);
      expect(doubledDays(_dec, [hol('move', to: DateTime(2026, 12, 28))]), {DateTime(2026, 12, 28)});
    });
    test('這個月自己調過來的那一列不重複算；別的月份調來的照原本的', () {
      final here = HolidayPay(day: DateTime(2026, 12, 28), name: '行憲紀念日', choice: 'double', from: _xmas);
      expect(doubledDays(_dec, [hol('none'), here]), isEmpty); // 剛改成不加發，12/28 就不加倍
      final nov = HolidayPay(day: DateTime(2026, 12, 3), name: '臺灣光復節', choice: 'double', from: DateTime(2026, 10, 25));
      expect(doubledDays(_dec, [nov]), {DateTime(2026, 12, 3)});
    });
    test('存檔只送日期、選擇；調到別天才有日期', () {
      expect(hol('none').toJson(), {'d': '2026-12-25', 'c': 'none'});
      expect(hol('move', to: DateTime(2027, 1, 4)).toJson(), {'d': '2026-12-25', 'c': 'move', 'to': '2027-01-04'});
      expect(hol('move', to: DateTime(2027, 1, 4)).choose('double').moveTo, isNull);
    });
    test('國定假日表每一天都有名稱', () {
      final names = {for (final d in lsaHolidays) lsaHolidayName(d)};
      expect(names, containsAll(['開國紀念日', '春節', '和平紀念日', '兒童節', '民族掃墓節', '勞動節', '端午節', '中秋節', '教師節', '國慶日', '臺灣光復節', '行憲紀念日']));
      expect(names.length, 12);
      expect([for (final d in lsaHolidays) if (d.year == 2026 && lsaHolidayName(d) == '春節') d.month], [2, 2, 2, 2, 2]);
    });
  });

  group('時薪、日薪核准的加班', () {
    test('時薪：加進那天的時數，超過 8 小時才加成', () {
      final h = _classify('hourly', [_d(1, 8, ot: 2)]);
      expect(h.ot1, 2);
      expect(payrollTotal(payType: 'hourly', base: 200, hours: 10, otMode: 'lsa', lsa: h), 2136);
      expect(_classify('hourly', [_d(1, 5, ot: 1)]).isZero, isTrue);
    });
    test('日薪：一天含 8 小時，核准的加班整筆照加班算', () {
      expect(payrollTotal(payType: 'daily', base: 1600, days: 1, otMode: 'lsa', lsa: _classify('daily', [_d(1, 8, ot: 3)])), 2470);
      // 沒排班、只有核准加班 2 小時
      expect(payrollTotal(payType: 'daily', base: 1600, days: 0, otMode: 'lsa',
          lsa: _classify('daily', [_d(1, 0, ot: 2, sched: false)])), 536);
    });
    test('固定加班費的店：日薪照固定時薪，時薪照自己的時薪', () {
      expect(payrollTotal(payType: 'daily', base: 1600, days: 1, otHours: 3, otRate: 200), 2200);
      expect(payrollTotal(payType: 'hourly', base: 200, hours: 10), 2000);
    });
    test('連上五天、第六天只有核准的加班：那天是休息日', () {
      final h = _classify('hourly', [for (var d = 7; d <= 11; d++) _d(d, 8), _d(12, 0, ot: 3, sched: false)]);
      expect([h.rest1, h.rest2], [2, 1]);
      expect(payrollTotal(payType: 'hourly', base: 200, hours: 43, otMode: 'lsa', lsa: h), 8870);
    });
  });

  group('勞退自提', () {
    PayRate rate(String type, double amount, {double? insured, double self = 6}) => PayRate(
        id: 'r', effectiveFrom: DateTime(2026, 1), payType: type, amount: amount, insuredSalary: insured, pensionSelfRate: self);
    test('提繳級距 × 自提率：36,000 → 36,300 × 6%＝2,178；時薪照投保級距 11,100 → 666', () {
      expect(pensionSelfMonth(_dec, rate('monthly', 36000), fullTime: true), 2178);
      expect(pensionSelfMonth(_dec, rate('hourly', 200, insured: 11100)), 666);
    });
    test('沒有自提、日薪、時薪沒填投保級距：不扣', () {
      expect(pensionSelfMonth(_dec, rate('monthly', 36000, self: 0)), isNull);
      expect(pensionSelfMonth(_dec, rate('daily', 1600, insured: 36300)), isNull);
      expect(pensionSelfMonth(_dec, rate('hourly', 200)), isNull);
      expect(pensionSelfMonth(_dec, null), isNull);
    });
    test('在職 16 天照天數：1,162；手動填的優先，0 也算', () {
      expect(payrollPensionDue('monthly', month: 2178, empDays: 16), 1162);
      expect(payrollPensionDue('monthly', month: 2178), 2178);
      expect(payrollPensionDue('monthly', month: 2178, override: 0), 0);
      expect(payrollPensionDue('daily', month: 2178), 0);
      expect(
          payrollTotal(payType: 'monthly', base: 36000, otMode: 'lsa', empDays: 16, lsa: const LsaHours(holDays: 1), pensionSelf: 1162),
          19238);
    });
  });

  // 資料庫回來的一列（payroll_month），欄位名稱跟 0360 一樣
  Map<String, dynamic> dbRow([Map<String, dynamic> more = const {}]) => {
        'person_id': 'p1', 'name': '小美', 'kind': 'full', 'pay_type': 'monthly', 'base_amount': 36000, 'ot_mode': 'lsa',
        'schedule_based': true, 'editable': true, 'status': 'draft', 'gross': 19238,
        'emp_days': 16, 'emp_days_override': null, 'pension_month': 2178, 'pension_self_override': null,
        'lsa_hol_days': 1,
        'lsa_auto': {
          'ot1': 0, 'ot2': 0, 'rest1': 0, 'rest2': 0, 'rest3': 0, 'hol': 0, 'hol_days': 1,
          'days': [{'d': '2026-12-25', 'h': 5.5, 'k': 'hol'}],
          'hols': [{'d': '2026-12-25', 'n': '行憲紀念日', 'h': 5.5, 'c': 'double'}],
          'src': [{'d': '2026-12-24', 'h': 5.5, 'o': 0, 's': true}, {'d': '2026-12-25', 'h': 5.5, 'o': 0, 's': true}],
        },
        ...more,
      };

  group('薪資列、薪資單、匯出', () {
    test('讀回在職天數、自提、國定假日和每天時數', () {
      final r = PayrollRow.fromRow(dbRow());
      expect([r.employedDays, r.pensionSelf, r.holidays.single.name, r.payDays.length], [16, 1162, '行憲紀念日', 2]);
      final again = classifyPayDays(_dec, r.payDays, payType: 'monthly', doubled: doubledDays(_dec, r.holidays));
      expect(again.hours.holDays, 1);
      expect(PayrollRow.fromRow(dbRow({'emp_days_override': 15})).employedDays, 15);
    });
    test('舊資料庫沒有這幾格：跟原本一樣', () {
      final r = PayrollRow.fromRow({'person_id': 'p1', 'name': '小美', 'pay_type': 'monthly', 'base_amount': 36000, 'gross': 36000});
      expect([r.employedDays, r.pensionSelf, r.holidays, r.payDays], [null, 0, isEmpty, isEmpty]);
    });
    test('薪資單每一行：底薪寫在職天數、國定假日寫日期、代扣勞退自提；加起來＝實發', () {
      final s = PayrollSlip.fromPayrollRow(PayrollRow.fromRow(dbRow()), _dec, '示範店');
      final inc = {for (final l in s.incomeLines()) l.label: l}, ded = {for (final l in s.deductionLines()) l.label: l};
      expect(inc.keys, ['底薪', '國定假日加倍']);
      expect(inc['底薪']!.detail, '36000÷30 × 在職 16 天');
      expect(inc['底薪']!.amount, 19200);
      expect(inc['國定假日加倍']!.detail, '36000÷30 × 1 天（12/25 行憲紀念日）');
      expect(inc['國定假日加倍']!.amount, 1200);
      expect(ded['代扣勞退自提']!.amount, 1162);
      expect(s.incomeTotal - s.deductionTotal, 19238);
      expect(s.lines().any((l) => l.label == '進位調整'), isFalse);
    });
    test('時薪：一週第 7 天的例假也在這一行，要寫出來', () {
      PayrollSlip slip(LsaHours l) => PayrollSlip(month: _dec, storeName: 's', personName: 'p', payType: 'hourly', baseAmount: 200,
          hours: 90, otMode: 'lsa', lsa: l, holidays: [HolidayPay(day: _xmas, name: '行憲紀念日', choice: 'double')]);
      expect(slip(const LsaHours(hol: 8, holDays: 1)).lsaLines().single.detail, '200 × 8 小時（12/25 行憲紀念日）');
      expect(slip(const LsaHours(hol: 15, holDays: 2)).lsaLines().single.detail, '200 × 15 小時（12/25 行憲紀念日、一週第 7 天的例假）');
    });
    test('人事成本把代扣的自提算回來', () {
      expect(PayrollRow.fromRow(dbRow()).laborCost, 19238 + 1162);
    });
    test('匯出：在職天數寫在天數欄、自提一欄', () {
      final r = PayrollRow.fromRow(dbRow());
      expect(PayrollExport.qtyOf(r), '在職 16 天');
      final x = PayrollExport(storeName: '示範店', month: _dec, rows: [r]);
      expect(x.columns().deduction, ['代扣勞退自提']);
      expect(x.amountsOf(r).deduction['代扣勞退自提'], 1162);
    });
    test('存檔只送改過的：清空＝改回自動算的（null 要送出去）', () {
      expect(const PayrollAdjust().isEmpty, isTrue);
      expect(const PayrollAdjust(setEmpDays: true, setPension: true, pension: 500).toJson(), {'emp_days': null, 'pension_self': 500});
      expect(PayrollAdjust(holidays: [HolidayPay(day: _xmas, name: '', choice: 'none')]).toJson(),
          {'holidays': [{'d': '2026-12-25', 'c': 'none'}]});
    });
    test('預估寫出在職天數、國定假日', () {
      const e = PayrollEstimateRow(personId: 'p', name: '小美', payType: 'monthly', rate: 30000, basis: 'monthly', days: 16, lsaExtra: 1000);
      expect(e.howLabel, '月薪 30,000，在職 16 天＋國定假日 1,000');
      expect(const PayrollEstimateRow(personId: 'p', name: '小美', payType: 'monthly', rate: 30000, basis: 'monthly').howLabel, '月薪 30,000');
    });
    test('國定假日的設定寫成一句', () {
      String label(String m, String h) => PayrollSettings(otMode: 'lsa', holMonthly: m, holHourly: h).holidayLabel;
      expect(label('double', 'double'), '加倍發');
      expect(label('none', 'none'), '不加發');
      expect(label('none', 'double'), '月薪不加、時薪日薪加倍');
      expect(PayrollSettings.fromRow({'ot_mode': 'lsa', 'hol_monthly': 'none'}).holMonthly, 'none');
    });
  });

  group('發布、重新帶入前比對', () {
    const old = PayrollRow(personId: 'p1', name: '小美', payType: 'monthly', baseAmount: 36000, otMode: 'lsa', scheduleBased: true, gross: 36000);
    PayrollEstimate est({double? days = 16, double extra = 1200}) => PayrollEstimate([
          PayrollEstimateRow(personId: 'p1', name: '小美', payType: 'monthly', rate: 36000, basis: 'monthly', days: days, lsaExtra: extra),
        ]);
    test('月薪列出在職天數、國定假日、自提哪裡變了和預計實發', () {
      final c = payrollScheduleChanges([old], est(), pensions: {'p1': 2178}).single;
      expect(c.text, '在職 整個月 → 16 天，國定假日加發 \$0 → \$1,200，勞退自提 \$0 → \$1,162');
      expect(c.projected, 19238);
    });
    test('都一樣就不列；手動改過的在職天數、自提不比', () {
      final r = PayrollRow.fromRow(dbRow());
      expect(payrollScheduleChanges([r], est(), pensions: {'p1': 2178}), isEmpty);
      final mine = PayrollRow.fromRow(dbRow({'emp_days_override': 12, 'pension_self_override': 500}));
      expect(payrollScheduleChanges([mine], est(days: 10), pensions: {'p1': 0}), isEmpty);
    });
    test('自己加了一筆自提的支出：不自動扣，也不列', () {
      const r = PayrollRow(personId: 'p1', name: '小美', payType: 'monthly', baseAmount: 36000, otMode: 'lsa', gross: 33822,
          extras: PayExtras(items: [PayItem(income: false, label: '勞退自提 6%', amount: 2178)]));
      expect(payrollScheduleChanges([r], est(days: null, extra: 0), pensions: {'p1': 2178}), isEmpty);
    });
    test('時薪只有自提變了也要列；讀不到薪率就不比', () {
      const r = PayrollRow(personId: 'p1', name: '小美', payType: 'hourly', baseAmount: 200, scheduleBased: true, autoHours: 40, hours: 40, gross: 8000);
      const e = PayrollEstimate([PayrollEstimateRow(personId: 'p1', name: '小美', payType: 'hourly', rate: 200, schedHours: 40)]);
      final c = payrollScheduleChanges([r], e, pensions: {'p1': 666}).single;
      expect([c.text, c.projected, c.previous == c.scheduled], ['勞退自提 \$0 → \$666', 7334, true]);
      expect(payrollScheduleChanges([r], e), isEmpty);
      expect(payrollScheduleChanges([r], e, pensions: const {}), isEmpty);
    });
    test('時薪月中到職：自提照在職天數，666 的 16 天是 355；已經照天數扣的不列', () {
      const e = PayrollEstimate([PayrollEstimateRow(personId: 'p1', name: '小美', payType: 'hourly', rate: 200, schedHours: 40, days: 16)]);
      const r = PayrollRow(personId: 'p1', name: '小美', payType: 'hourly', baseAmount: 200, scheduleBased: true, autoHours: 40, hours: 40, gross: 8000);
      final c = payrollScheduleChanges([r], e, pensions: {'p1': 666}).single;
      expect([c.text, c.projected], ['勞退自提 \$0 → \$355', 7645]);
      const done = PayrollRow(personId: 'p1', name: '小美', payType: 'hourly', baseAmount: 200, scheduleBased: true, autoHours: 40,
          hours: 40, gross: 7645, pensionMonth: 666, empDays: 16);
      expect(done.pensionSelf, 355);
      expect(payrollScheduleChanges([done], e, pensions: {'p1': 666}), isEmpty);
    });
  });

  group('示範版跟資料庫同一套規則', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    final sep = DateTime(2026, 9);
    Future<(DemoRepository, PayrollRow)> open({String mode = 'lsa', String type = 'monthly'}) async {
      final repo = DemoRepository();
      await repo.signIn('owner@x', 'x');
      await repo.setPayrollOvertime('yc', mode, 200);
      await repo.preparePayroll('yc', sep);
      return (repo, (await repo.payrollMonth('yc', sep)).firstWhere((r) => r.payType == type && r.gross != null));
    }

    Future<PayrollRow> read(DemoRepository repo, String id) async =>
        (await repo.payrollMonth('yc', sep)).firstWhere((r) => r.personId == id);
    int total(PayrollRow r) => payrollTotal(
        payType: r.payType, base: r.baseAmount, days: r.days, hours: r.hours, otMode: r.otMode, otRate: r.otRate,
        otHours: r.otHours, otHours2: r.otHours2, bonus: r.bonus, insurance: r.insurance, deduction: r.deduction,
        extras: r.extras, lsa: r.lsa, empDays: r.employedDays, pensionSelf: r.pensionSelf)!;

    test('月中到職：重新帶入後照在職天數；手動改天數、改回', () async {
      final (repo, p) = await open();
      await repo.saveHireDate('yc', p.personId, DateTime(2026, 9, 16));
      await repo.preparePayroll('yc', sep);
      var r = await read(repo, p.personId);
      expect(r.empDays, 15);
      expect(r.gross, total(r));
      await repo.savePayrollEntry('yc', p.personId, sep, otHours: r.otHours, otHours2: r.otHours2, bonus: r.bonus,
          extras: r.extras, adjust: const PayrollAdjust(setEmpDays: true, empDays: 10));
      r = await read(repo, p.personId);
      expect([r.empDays, r.employedDays], [15, 10]);
      expect(r.gross, total(r));
      await repo.savePayrollEntry('yc', p.personId, sep, otHours: r.otHours, otHours2: r.otHours2, bonus: r.bonus,
          extras: r.extras, adjust: const PayrollAdjust(setEmpDays: true));
      expect((await read(repo, p.personId)).employedDays, 15);
    });

    test('最後工作日之後的班不算，班表上的字不動', () async {
      final (repo, p) = await open(type: 'hourly');
      final before = await repo.shiftMonth('yc', sep);
      final days = [for (final e in before.marks[p.personId]!.entries) if (ShiftMonth.isOn(e.value)) e.key]..sort();
      expect(days.length, greaterThan(3));
      final last = days[1];
      await repo.saveStaffHr('yc', p.personId, leaveDate: DateTime(2026, 9, last), only: const {'leave'});
      await repo.preparePayroll('yc', sep);
      final r = await read(repo, p.personId);
      expect(r.hours, lessThan(p.hours!));
      expect(r.gross, total(r));
      final after = await repo.shiftMonth('yc', sep);
      expect(after.marks[p.personId], before.marks[p.personId]);
    });

    test('國定假日：店家設定、單獨改、調到別天；重新帶入記得', () async {
      final (repo, p) = await open();
      // 9/28 教師節排班、9/29 也排班
      for (final d in [28, 29]) {
        await repo.setShift('yc', p.personId, DateTime(2026, 9, d), 'A');
      }
      await repo.setShift('yc', p.personId, DateTime(2026, 9, 25), '休');
      await repo.preparePayroll('yc', sep);
      var r = await read(repo, p.personId);
      expect([for (final h in r.holidays) (h.day.day, h.choice)], [(28, 'double')]);
      expect(r.lsa.holDays, 1);
      final full = r.gross!;
      final day = (r.baseAmount! / 30);
      await repo.setPayrollHoliday('yc', 'none', 'double');
      expect((await repo.payrollSettings('yc')).holMonthly, 'none');
      // 帶「打開視窗時看到的」：別台先改過就不蓋掉
      await expectLater(repo.setPayrollHoliday('yc', 'double', 'none', seen: const PayrollSettings()), throwsA(isA<StaleWrite>()));
      expect((await repo.payrollSettings('yc')).holHourly, 'double');
      await repo.setPayrollHoliday('yc', 'none', 'double', seen: await repo.payrollSettings('yc'));
      await repo.preparePayroll('yc', sep);
      r = await read(repo, p.personId);
      expect(r.lsa.holDays, 0);
      expect((full - r.gross!).round(), roundYuan(day));
      Future<void> choose(HolidayPay h) => repo.savePayrollEntry('yc', p.personId, sep, otHours: r.otHours, otHours2: r.otHours2,
          bonus: r.bonus, extras: r.extras, adjust: PayrollAdjust(holidays: [h]));
      await choose(r.holidays.single.choose('move', DateTime(2026, 9, 29)));
      await repo.preparePayroll('yc', sep);
      r = await read(repo, p.personId);
      expect(r.gross, full);
      expect([for (final h in r.holidays) (h.day.day, h.choice, h.from?.day)], [(28, 'move', null), (29, 'double', 28)]);
      await choose(r.holidays.first.choose('none'));
      r = await read(repo, p.personId);
      expect(r.lsa.holDays, 0);
      expect(r.holidays.single.day.day, 28);
    });

    test('國定假日調到下個月：下個月的草稿跟著改，改回來就清掉；已經發布就不能調', () async {
      final (repo, p) = await open();
      final oct = DateTime(2026, 10);
      await repo.setShift('yc', p.personId, DateTime(2026, 9, 28), 'A');
      await repo.setShift('yc', p.personId, DateTime(2026, 9, 25), '休');
      for (final d in [10, 25]) {
        await repo.setShift('yc', p.personId, DateTime(2026, 10, d), '休');
      }
      await repo.setShift('yc', p.personId, DateTime(2026, 10, 14), 'A');
      await repo.preparePayroll('yc', sep);
      await repo.preparePayroll('yc', oct);
      Future<PayrollRow> next() async => (await repo.payrollMonth('yc', oct)).firstWhere((r) => r.personId == p.personId);
      final before = (await next()).gross!;
      expect((await next()).lsa.holDays, 0);
      Future<void> choose(HolidayPay h) async {
        final r = await read(repo, p.personId);
        await repo.savePayrollEntry('yc', p.personId, sep, otHours: r.otHours, otHours2: r.otHours2, bonus: r.bonus,
            extras: r.extras, adjust: PayrollAdjust(holidays: [h]));
      }

      final h = (await read(repo, p.personId)).holidays.single;
      await choose(h.choose('move', DateTime(2026, 10, 14)));
      expect((await read(repo, p.personId)).lsa.holDays, 0);
      expect((await next()).lsa.holDays, 1);
      expect((await next()).gross, before + roundYuan(p.baseAmount! / 30));
      await choose(h.choose('double'));
      expect((await read(repo, p.personId)).lsa.holDays, 1);
      expect((await next()).gross, before);
      // 示範名單有一位沒有薪率的人：設成不計薪才能發布
      for (final r in await repo.payrollMonth('yc', oct)) {
        if (r.missingRate) await repo.setPayrollExempt('yc', r.personId, true);
      }
      await repo.publishPayroll('yc', oct);
      await expectLater(choose(h.choose('move', DateTime(2026, 10, 14))), throwsA(anything));
      expect((await read(repo, p.personId)).lsa.holDays, 1);
    });

    test('勞退自提：薪率填了 6% 就代扣，手動改 0 不扣、改回自動', () async {
      final (repo, p) = await open();
      final rate = (await repo.payRates(p.personId)).firstOrNull;
      if (rate == null) {
        await repo.addPayRate('yc', p.personId, PayRate(
            id: 'x', effectiveFrom: DateTime(2026, 1), payType: 'monthly', amount: p.baseAmount!, pensionSelfRate: 6));
      } else {
        await repo.updatePayRate(PayRate(id: rate.id, effectiveFrom: rate.effectiveFrom, payType: 'monthly', amount: rate.amount,
            insuredSalary: rate.insuredSalary, pensionSelfRate: 6));
      }
      await repo.preparePayroll('yc', sep);
      var r = await read(repo, p.personId);
      expect(r.pensionMonth, greaterThan(0));
      expect(r.pensionSelf, r.pensionMonth!.roundToDouble());
      expect(r.gross, total(r));
      final auto = r.gross!;
      Future<void> save(PayrollAdjust a) => repo.savePayrollEntry('yc', p.personId, sep, otHours: r.otHours,
          otHours2: r.otHours2, bonus: r.bonus, extras: r.extras, adjust: a);
      await save(const PayrollAdjust(setPension: true, pension: 0));
      expect((await read(repo, p.personId)).gross, auto + r.pensionSelf);
      await save(const PayrollAdjust(setPension: true));
      expect((await read(repo, p.personId)).gross, auto);
      // 自己加一筆：存檔當下自動的就不扣；拿掉就改回自動
      final due = r.pensionSelf;
      Future<double?> items(List<PayItem> list) => repo.savePayrollEntry('yc', p.personId, sep, otHours: r.otHours,
          otHours2: r.otHours2, bonus: r.bonus,
          extras: PayExtras(attendanceBonus: r.extras.attendanceBonus, laborIns: r.extras.laborIns, healthIns: r.extras.healthIns,
              dependentsIns: r.extras.dependentsIns, incomeTax: r.extras.incomeTax, cashPaid: r.extras.cashPaid, items: list));
      expect(await items([...r.extras.items, const PayItem(income: false, label: '勞退自提', amount: 1000)]), auto + due - 1000);
      expect((await read(repo, p.personId)).pensionMonth, isNull);
      expect(await items(r.extras.items), auto);
    });
  });
}
