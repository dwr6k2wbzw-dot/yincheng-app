// 由 payable_manual_note_test.dart 的 Chrome 測試入口註冊，只用記憶體中的示範資料。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll.dart';

void registerPayrollScheduleDemoTests() {
  group('照班表自動帶入薪資', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<(DemoRepository, String, String)> fresh(String type, double rate) async {
      final repo = DemoRepository();
      await repo.signUp('new@demo', 'password123');
      final store = await repo.signupCreateStore('月光小店', '小光');
      await repo.setPayrollOvertime(store, 'lsa', 200);
      await repo.saveShiftPerson(store, ShiftPerson(id: '', name: '小林', kind: 'part'), isNew: true);
      final start = DateTime(2026);
      final id = (await repo.shiftMonth(store, start)).people.single.id;
      await repo.addPayRate(store, id, PayRate(id: '', effectiveFrom: start, payType: type, amount: rate));
      return (repo, store, id);
    }

    test('公布後只計不同格數，重新公布歸零', () async {
      final (repo, store, id) = await fresh('hourly', 200);
      final date = DateTime(2026, 11, 4);
      await repo.publishShiftMonth(store, date);
      await repo.setShift(store, id, date, '16:00-23:30');
      await repo.setShift(store, id, date, '18:00-23:30');
      expect((await repo.shiftMonthStatus(store, date))!.changedAfter, 1);
      await repo.publishShiftMonth(store, date);
      expect((await repo.shiftMonthStatus(store, date))!.changedAfter, 0);
    });

    test('三班各多 5 分鐘，按月合計後工時和加給才取半小時', () async {
      final (repo, store, id) = await fresh('hourly', 200);
      for (var d = 5; d <= 7; d++) {
        await repo.setShift(store, id, DateTime(2026, 10, d), '09:00-17:05');
      }
      await repo.preparePayroll(store, DateTime(2026, 10));
      final row = (await repo.payrollMonth(store, DateTime(2026, 10))).single;
      expect(row.hours, 24.5);
      expect(row.lsa.ot1, 0.5);
      expect(row.gross, 4934);
    });

    test('新店沒打卡也照班表。跨月只接續週次，跨日班、班別和 V 按當月合計，七格各自取半小時', () async {
      final (repo, store, id) = await fresh('hourly', 200);
      final month = DateTime(2026, 8);
      await repo.saveShiftMarkTime(store, const ShiftMarkTime(mark: 'V', timeRange: '08:00-16:00'));
      await repo.saveShiftMarkTime(store, const ShiftMarkTime(mark: 'V', weekday: 6, timeRange: '14:00-22:15'));
      await repo.saveShiftMarkOption(store, const ShiftMarkOption(kind: 'code', mark: 'N', timeRange: '23:00-03:15'));
      for (var d = 27; d <= 31; d++) {
        await repo.setShift(store, id, DateTime(2026, 7, d), 'V');
      }
      await repo.setShift(store, id, month, 'V'); // 週六，第六天
      await repo.setShift(store, id, DateTime(2026, 8, 2), 'N'); // 第七天
      await repo.setShift(store, id, DateTime(2026, 8, 3), '12:00-22:15');
      await repo.setShift(store, id, DateTime(2026, 8, 4), 'O'); // 未設時間
      await repo.preparePayroll(store, month);
      final r = (await repo.payrollMonth(store, month)).single;
      expect(r.scheduleBased, isTrue);
      expect(r.autoHours, 23, reason: '8.25＋4.25＋10.25＝22.75，不能每班各自取半小時');
      expect(r.hours, 23);
      const expected = LsaHours(ot1: 2, ot2: 0.5, rest1: 2, rest2: 6, rest3: 0.5, hol: 4.5, holDays: 1);
      expect(r.lsaAuto!.sameAs(expected), isTrue);
      expect(r.lsa.sameAs(expected), isTrue);
      expect(r.lsaDays.map((d) => d.kind), ['rest', 'off', 'work']);
      expect(r.gross, payrollTotal(payType: 'hourly', base: 200, hours: 23, otMode: 'lsa', lsa: expected));
      final estimate = (await repo.payrollEstimate(store, month)).rows.single;
      expect(estimate.schedHours, 23, reason: '跟建立薪資一樣取到半小時（ops 0369）');
      expect(estimate.untimed, 1);

      await repo.savePayrollEntry(store, id, month, hours: 0, lsa: const LsaHours(ot1: 1), bonus: 100, note: '已核對');
      await repo.setShift(store, id, DateTime(2026, 8, 3), null);
      await repo.preparePayroll(store, month);
      final edited = (await repo.payrollMonth(store, month)).single;
      expect(edited.autoHours, 12.5);
      expect(edited.hours, 0, reason: '手填的 0 也保留');
      expect(edited.lsaManual, isTrue);
      expect(edited.lsa.ot1, 1);
      expect(edited.lsaAuto!.ot1, 0);
      expect(edited.bonus, 100);
      expect(edited.note, '已核對');
      await repo.savePayrollEntry(store, id, month, lsa: edited.lsaAuto);
      final reset = (await repo.payrollMonth(store, month)).single;
      expect(reset.scheduleBased, isTrue);
      expect(reset.hours, 12.5);
      expect(reset.lsaManual, isFalse);
    });

    test('日薪含特休及沒設時間的班，休與指休不計。已發布不因改班表變動', () async {
      final (repo, store, id) = await fresh('daily', 1600);
      final month = DateTime(2026, 12);
      await repo.setShift(store, id, month, '特休');
      await repo.setShift(store, id, DateTime(2026, 12, 2), '休');
      await repo.setShift(store, id, DateTime(2026, 12, 3), '指休');
      await repo.setShift(store, id, DateTime(2026, 12, 4), 'V');
      await repo.setShift(store, id, DateTime(2026, 12, 25), '09:00-17:00');
      await repo.preparePayroll(store, month);
      final r = (await repo.payrollMonth(store, month)).single;
      expect(r.autoDays, 3);
      expect(r.lsa.holDays, 1);
      expect(r.gross, 6400);
      expect((await repo.payrollEstimate(store, month)).rows.single.schedPaidDays, 3);
      await repo.savePayrollEntry(store, id, month, days: 2.5);
      await repo.setShift(store, id, month, null);
      await repo.preparePayroll(store, month);
      final edited = (await repo.payrollMonth(store, month)).single;
      expect(edited.autoDays, 2);
      expect(edited.days, 2.5);
      await repo.publishPayroll(store, month);
      await repo.setShift(store, id, DateTime(2026, 12, 25), null);
      await expectLater(repo.preparePayroll(store, month), throwsA(isA<Exception>()));
      final published = (await repo.payrollMonth(store, month)).single;
      expect(published.status, 'published');
      expect(published.scheduleBased, isTrue);
      expect(published.gross, 5600);
    });

    test('時薪換日薪再帶入，清掉保費但保留全勤與所得稅', () async {
      final (repo, store, id) = await fresh('hourly', 200);
      final month = DateTime(2026, 8);
      await repo.setShift(store, id, DateTime(2026, 8, 3), '09:00-17:00');
      await repo.preparePayroll(store, month);
      await repo.savePayrollEntry(store, id, month, extras: const PayExtras(
          laborIns: 100, healthIns: 200, dependentsIns: 100, attendanceBonus: 500, incomeTax: 50));
      await repo.addPayRate(store, id, PayRate(id: '', effectiveFrom: month, payType: 'daily', amount: 1600));
      await repo.preparePayroll(store, month);
      final r = (await repo.payrollMonth(store, month)).single;
      expect(r.days, 1);
      expect(r.extras.deduction, 50);
      expect(r.gross, 2050);
    });

    test('店長只能更新其他人的草稿。自己沒帶入時不能漏掉發布，老闆帶入過就原樣保留', () async {
      final repo = DemoRepository();
      final month = DateTime(2099);
      await repo.signIn('manager@demo', 'password123');
      await repo.preparePayroll('yc', month);
      final self = (await repo.payrollMonth('yc', month)).singleWhere((r) => r.hidden);
      expect(self.missingRate, isTrue);
      expect((await repo.payrollReport('yc', month)).missingNames, contains(self.name));
      await repo.signIn('owner@demo', 'password123');
      await repo.setShift('yc', self.personId, month, '10:00-14:00');
      await repo.preparePayroll('yc', month);
      Future<PayrollRow> person() async =>
          (await repo.payrollMonth('yc', month)).singleWhere((r) => r.personId == self.personId);
      final original = await person();
      expect(original.autoHours, 4);
      await repo.signIn('manager@demo', 'password123');
      await repo.setShift('yc', self.personId, month, '10:00-17:00');
      await repo.preparePayroll('yc', month);
      await repo.signIn('owner@demo', 'password123');
      final after = await person();
      expect(after.autoHours, 4);
      expect(after.updatedAtRaw, original.updatedAtRaw);
    });

    test('範例店新增員工沒班是 0。各店 V 時間分開，月薪仍採核准加班', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'password123');
      final month = DateTime(2099, 1);
      await repo.setPayrollOvertime('yc', 'fixed', 200);
      await repo.saveShiftPerson('yc', ShiftPerson(id: '', name: '小林', kind: 'part'), isNew: true);
      final id = (await repo.shiftMonth('yc', month)).people.singleWhere((p) => p.name == '小林').id;
      Future<PayrollRow> row(String person) async =>
          (await repo.payrollMonth('yc', month)).singleWhere((r) => r.personId == person);
      await repo.preparePayroll('yc', month);
      expect((await row(id)).hours, 0);
      expect((await row('f0')).days, 0);
      await repo.saveShiftMarkTime('yc', const ShiftMarkTime(mark: 'V', timeRange: '09:00-17:00'));
      await repo.saveShiftMarkTime('xc', const ShiftMarkTime(mark: 'V', timeRange: '09:00-10:00'));
      await repo.setShift('yc', id, DateTime(2099, 1, 5), 'V'); // 週一
      await repo.setShift('yc', 'f1', month, '09:00-21:00');
      final ot = await repo.requestOvertime('yc', 'f1', month, 3, '盤點');
      await repo.decideOvertime(ot, true);
      expect((await row('f1')).scheduleBased, isTrue);
      await repo.preparePayroll('yc', month);
      final hourly = await row(id), monthly = await row('f1');
      expect(hourly.hours, 8);
      expect(hourly.lsaAuto, isNull);
      expect(monthly.baseAmount, 37000);
      expect(monthly.otHours, 2);
      expect(monthly.otHours2, 1);
      expect(monthly.autoHours, isNull);
      await repo.setShift('yc', id, DateTime(2099, 1, 5), null);
      await repo.preparePayroll('yc', month);
      expect((await row(id)).autoHours, 0);
    });
  });
}
