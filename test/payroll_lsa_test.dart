// 必修 #7（ops 0283）：時薪、日薪的人在「依勞基法」的店，平日加班、休息日、國定假日加倍。
// 數字跟私人 repo 的 tests/173_payroll_ot_hourly_daily.sql（資料庫端）同一組，兩邊要算出一樣的金額。
// 固定時薪的店（小城外、隱城）一律不加：同樣的時數在固定時薪的店算出來跟原本一樣。
// 人名、金額都是虛構的。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/payroll.dart';

void main() {
  group('試算公式（和資料庫 app.payroll_lsa_extra 一樣）', () {
    test('時薪 200 平日一天做 10 小時 → 2,000＋136＝2,136', () {
      expect(payrollTotal(payType: 'hourly', base: 200, hours: 10, otMode: 'lsa', lsa: const LsaHours(ot1: 2)), 2136);
    });

    test('時薪 200 平日 12 小時：第 9–10 小時 ×1.34、第 11 小時起 ×1.67', () {
      // 200×12＋200×(0.34×2＋0.67×2)＝2400＋404
      expect(payrollTotal(payType: 'hourly', base: 200, hours: 12, otMode: 'lsa', lsa: const LsaHours(ot1: 2, ot2: 2)), 2804);
    });

    test('時薪 200 休息日做 10 小時 → 3,608（前 2 小時 ×1.34、第 3–8 小時 ×1.67、第 9 小時起 ×2.67）', () {
      expect(
          payrollTotal(
              payType: 'hourly', base: 200, hours: 10, otMode: 'lsa', lsa: const LsaHours(rest1: 2, rest2: 6, rest3: 2)),
          3608);
    });

    test('時薪 200 國定假日做 10 小時 → 3,736（8 小時加倍，再加 2 小時平日加班）', () {
      expect(
          payrollTotal(
              payType: 'hourly', base: 200, hours: 10, otMode: 'lsa', lsa: const LsaHours(ot1: 2, hol: 8, holDays: 1)),
          3736);
    });

    test('日薪 1,600（÷8＝200）：平日 10 小時 2,136、休息日 10 小時 3,608、國定假日 10 小時 3,736', () {
      int? daily(LsaHours l) => payrollTotal(payType: 'daily', base: 1600, days: 1, otMode: 'lsa', lsa: l);
      expect(daily(const LsaHours(ot1: 2)), 2136);
      expect(daily(const LsaHours(rest1: 2, rest2: 6, rest3: 2)), 3608);
      // 日薪的國定假日照天數加發一天；時數那一格日薪不看
      expect(daily(const LsaHours(ot1: 2, hol: 8, holDays: 1)), 3736);
    });

    test('固定時薪的店（小城外、隱城）：同樣的時數一律不加', () {
      const l = LsaHours(ot1: 5, ot2: 1, rest1: 2, rest2: 6, rest3: 2, hol: 20, holDays: 3);
      expect(payrollTotal(payType: 'hourly', base: 200, hours: 68, lsa: l), 13600);
      expect(payrollTotal(payType: 'daily', base: 1600, days: 8, lsa: l), 12800);
      expect(l.extra(payType: 'hourly', base: 200, otMode: 'fixed'), 0);
    });

    test('月薪只看國定假日天數，一天加月薪÷30（ops 0360）；加班照原本的月薪÷240', () {
      const l = LsaHours(ot1: 5, hol: 8, holDays: 1);
      expect(l.extra(payType: 'monthly', base: 36000, otMode: 'lsa'), 1200);
      expect(payrollTotal(payType: 'monthly', base: 36000, otMode: 'lsa', lsa: l), 37200);
      expect(l.extra(payType: 'monthly', base: 36000, otMode: 'fixed'), 0);
    });

    test('沒有薪率＝0（實發照樣算不出來）', () {
      expect(const LsaHours(ot1: 2).extra(payType: 'hourly', base: null, otMode: 'lsa'), 0);
      expect(payrollTotal(payType: 'hourly', base: null, hours: 10, otMode: 'lsa', lsa: const LsaHours(ot1: 2)), isNull);
    });
  });

  group('打卡分類（和資料庫 app.payroll_lsa_breakdown 一樣）', () {
    // 跟資料庫測試同一週：9/21（一）10、8、8、8、9/25（五，中秋）9、9/26（六）10、9/27（日）4、9/28（一，教師節）11 小時
    final week = {
      DateTime(2026, 9, 21): 10.0,
      DateTime(2026, 9, 22): 8.0,
      DateTime(2026, 9, 23): 8.0,
      DateTime(2026, 9, 24): 8.0,
      DateTime(2026, 9, 25): 9.0,
      DateTime(2026, 9, 26): 10.0,
      DateTime(2026, 9, 27): 4.0,
      DateTime(2026, 9, 28): 11.0,
    };

    test('一週：第 6 個上班日＝休息日、第 7 個比照國定假日、國定假日照表', () {
      final b = lsaBreakdown(DateTime(2026, 9), week);
      final h = b.hours;
      expect([h.ot1, h.ot2, h.rest1, h.rest2, h.rest3, h.hol, h.holDays], [5, 1, 2, 6, 2, 20, 3]);
      expect([for (final d in b.days) '${d.day.day}:${d.kind}'], ['21:work', '25:hol', '26:rest', '27:off', '28:hol']);
    });

    test('整週金額：時薪 200 → 19,682（加成 6,082）；日薪 1,600 → 21,282', () {
      final h = lsaBreakdown(DateTime(2026, 9), week).hours;
      expect(payrollTotal(payType: 'hourly', base: 200, hours: 68, otMode: 'lsa', lsa: h), 19682);
      expect(roundYuan(h.extra(payType: 'hourly', base: 200, otMode: 'lsa')), 6082);
      expect(payrollTotal(payType: 'daily', base: 1600, days: 8, otMode: 'lsa', lsa: h), 21282);
    });

    test('跨月的那一週：上個月的日子算第幾天，但不算進這個月', () {
      // 2026-10-01 是星期四；9/28（一）–10/3（六）連上 6 天 → 10/3 是休息日。9/28 教師節不算進 10 月
      final b = lsaBreakdown(DateTime(2026, 10), {
        for (var d = 28; d <= 30; d++) DateTime(2026, 9, d): 9.0,
        for (var d = 1; d <= 3; d++) DateTime(2026, 10, d): 9.0,
        DateTime(2026, 10, 10): 6.0, // 國慶日
      });
      final h = b.hours;
      expect([h.ot1, h.ot2, h.rest1, h.rest2, h.rest3, h.hol, h.holDays], [2, 0, 2, 6, 1, 6, 1]);
      expect([for (final d in b.days) '${d.day.month}/${d.day.day}:${d.kind}'], ['10/1:work', '10/2:work', '10/3:rest', '10/10:hol']);
    });

    test('國定假日表：2026、2027 各 16 天（只算勞工放假的當天）', () {
      expect(lsaHolidays.where((d) => d.year == 2026).length, 16);
      expect(lsaHolidays.where((d) => d.year == 2027).length, 16);
      expect(lsaHolidays.contains(DateTime(2026, 9, 28)), isTrue); // 教師節
      expect(lsaHolidays.contains(DateTime(2026, 10, 9)), isFalse); // 公務員的補假不算
    });
  });

  group('資料轉換', () {
    test('薪資列的七格、打卡帶入、手動改過', () {
      final r = PayrollRow.fromRow({
        'person_id': 'p1',
        'name': '小美',
        'pay_type': 'hourly',
        'base_amount': 200,
        'ot_mode': 'lsa',
        'lsa_ot1': 5,
        'lsa_ot2': 1,
        'lsa_rest1': 2,
        'lsa_rest2': 6,
        'lsa_rest3': 2,
        'lsa_hol': 16,
        'lsa_hol_days': 3,
        'lsa_manual': true,
        'lsa_auto': {
          'ot1': 5, 'ot2': 1, 'rest1': 2, 'rest2': 6, 'rest3': 2, 'hol': 20, 'hol_days': 3,
          'days': [
            {'d': '2026-09-26', 'h': 10, 'k': 'rest'},
            {'d': '2026-09-28', 'h': 11, 'k': 'hol'},
          ],
        },
      });
      expect(r.lsaApplies, isTrue);
      expect(r.lsa.hol, 16);
      expect(r.lsaAuto!.hol, 20);
      expect(r.lsaManual, isTrue);
      expect(r.lsa.sameAs(r.lsaAuto!), isFalse);
      expect([for (final d in r.lsaDays) '${d.day.day}:${d.kind}:${d.hours}'], ['26:rest:10.0', '28:hol:11.0']);
      expect(r.lsa.toJson().keys,
          ['lsa_ot1', 'lsa_ot2', 'lsa_rest1', 'lsa_rest2', 'lsa_rest3', 'lsa_hol', 'lsa_hol_days']);
    });

    test('舊資料庫（沒有這幾格）：全部 0、沒有帶入、不適用的人不顯示', () {
      final r = PayrollRow.fromRow({'person_id': 'p1', 'name': '小美', 'pay_type': 'hourly', 'base_amount': 200});
      expect(r.lsa.isZero, isTrue);
      expect(r.lsaAuto, isNull);
      expect(r.lsaApplies, isFalse); // 固定時薪
      expect(const PayrollRow(personId: 'p', name: 'x', payType: 'monthly', otMode: 'lsa').lsaApplies, isFalse);
      expect(const PayrollRow(personId: 'p', name: 'x', payType: 'daily', otMode: 'lsa').lsaApplies, isTrue);
    });

    test('薪資預估：照班表分類、加成寫在怎麼算', () {
      final e = PayrollEstimateRow.fromRow({
        'person_id': 'p1',
        'name': '小美',
        'pay_type': 'hourly',
        'rate': 200,
        'basis': 'schedule',
        'hours': 40,
        'sched_lsa': {'ot1': 4, 'ot2': 0, 'rest1': 0, 'rest2': 0, 'rest3': 0, 'hol': 8, 'hol_days': 1, 'days': []},
        'lsa_extra': 1872,
      });
      expect(e.schedLsa!.ot1, 4);
      expect(e.lsaExtra, 1872);
      expect(e.howLabel, '時薪 200 × 40 小時＋加班、假日加成 1,872（班表）');
    });
  });

  group('薪資單', () {
    PayrollSlip slip(String type, double base, {String mode = 'lsa', double? days, double? hours, LsaHours lsa = const LsaHours()}) {
      final g = payrollTotal(payType: type, base: base, days: days, hours: hours, otMode: mode, lsa: lsa);
      return PayrollSlip(
          month: DateTime(2026, 9),
          storeName: '示範店',
          personName: '小美',
          payType: type,
          baseAmount: base,
          days: days,
          hours: hours,
          otMode: mode,
          lsa: lsa,
          gross: g?.toDouble());
    }

    test('時薪：平日加班、休息日出勤、國定假日加倍各一行；收入合計＝實發', () {
      const l = LsaHours(ot1: 5, ot2: 1, rest1: 2, rest2: 6, rest3: 2, hol: 20, holDays: 3);
      final s = slip('hourly', 200, hours: 68, lsa: l);
      final lines = {for (final x in s.incomeLines()) x.label: x};
      expect(lines.keys, ['時薪', '平日加班', '休息日出勤', '國定假日加倍']);
      expect(lines['平日加班']!.amount, 474); // 200×(0.34×5＋0.67×1)
      expect(lines['平日加班']!.detail, '200 ×（0.34×5＋0.67×1 小時）');
      expect(lines['休息日出勤']!.amount, 1608);
      expect(lines['國定假日加倍']!.amount, 4000);
      expect(lines['國定假日加倍']!.detail, '200 × 20 小時');
      expect(s.incomeTotal - s.deductionTotal, s.gross);
      expect(s.gross, 19682);
    });

    test('日薪：日薪÷8 算加班，國定假日照天數加發', () {
      const l = LsaHours(ot1: 5, ot2: 1, rest1: 2, rest2: 6, rest3: 2, hol: 20, holDays: 3);
      final s = slip('daily', 1600, days: 8, lsa: l);
      final lines = {for (final x in s.incomeLines()) x.label: x};
      expect(lines['平日加班']!.detail, '1600÷8 ×（1.34×5＋1.67×1 小時）');
      expect(lines['平日加班']!.amount, 1674);
      expect(lines['休息日出勤']!.amount, 2008);
      expect(lines['國定假日加倍']!.detail, '1600 × 3 天');
      expect(lines['國定假日加倍']!.amount, 4800);
      expect(s.incomeTotal - s.deductionTotal, s.gross);
      expect(s.gross, 21282);
    });

    test('固定時薪的店：就算有時數也不列、不加', () {
      final s = slip('hourly', 200, mode: 'fixed', hours: 10, lsa: const LsaHours(ot1: 2));
      expect(s.lsaLines(), isEmpty);
      expect([for (final x in s.incomeLines()) x.label], ['時薪']);
      expect(s.gross, 2000);
    });

    test('沒有加班、假日：跟原本一樣只有時薪那一行', () {
      expect(slip('hourly', 200, hours: 40).lsaLines(), isEmpty);
    });
  });

  group('示範資料', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('固定時薪的店：不帶入、存檔填了會被擋', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@x', 'x');
      final m = DateTime(2026, 9, 1);
      await repo.preparePayroll('yc', m);
      final rows = await repo.payrollMonth('yc', m);
      final hourly = rows.firstWhere((r) => r.payType == 'hourly' && r.gross != null);
      expect(hourly.lsaApplies, isFalse);
      expect(hourly.lsaAuto, isNull);
      expect(hourly.lsa.isZero, isTrue);
      await expectLater(
          repo.savePayrollEntry('yc', hourly.personId, m, hours: hourly.hours, lsa: const LsaHours(ot1: 2)), throwsA(anything));
    });

    test('改成依勞基法：照班表帶入、金額跟試算一樣；手動改了重新帶入不蓋掉', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@x', 'x');
      final m = DateTime(2026, 9, 1);
      await repo.setPayrollOvertime('yc', 'lsa', 200);
      await repo.preparePayroll('yc', m);
      var rows = await repo.payrollMonth('yc', m);
      final hd = rows.where((r) => r.lsaApplies && r.gross != null).toList();
      expect(hd, isNotEmpty);
      for (final r in hd) {
        expect(r.lsaAuto, isNotNull, reason: r.name);
        expect(r.lsa.sameAs(r.lsaAuto!), isTrue, reason: r.name);
        expect(
            r.gross,
            payrollTotal(
                payType: r.payType,
                base: r.baseAmount,
                days: r.days,
                hours: r.hours,
                otMode: 'lsa',
                bonus: r.bonus,
                insurance: r.insurance,
                deduction: r.deduction,
                extras: r.extras,
                pensionSelf: r.pensionSelf,
                lsa: r.lsa),
            reason: r.name);
      }
      final p = hd.firstWhere((r) => r.payType == 'hourly');
      // 格式：0.5 小時的倍數、不能負數
      await expectLater(
          repo.savePayrollEntry('yc', p.personId, m, hours: p.hoursOverride, extras: p.extras, lsa: const LsaHours(ot1: 1.25)),
          throwsA(anything));
      const mine = LsaHours(ot1: 2, hol: 8);
      final g = await repo.savePayrollEntry('yc', p.personId, m,
          hours: p.hoursOverride, insurance: p.insurance, extras: p.extras, lsa: mine);
      final base = payrollTotal(
          payType: 'hourly', base: p.baseAmount, hours: p.hours, insurance: p.insurance, extras: p.extras)!;
      expect(g, base + roundYuan(p.baseAmount! * (0.34 * 2 + 8)));
      rows = await repo.payrollMonth('yc', m);
      expect(rows.firstWhere((r) => r.personId == p.personId).lsaManual, isTrue);
      await repo.preparePayroll('yc', m);
      rows = await repo.payrollMonth('yc', m);
      final again = rows.firstWhere((r) => r.personId == p.personId);
      expect(again.lsa.sameAs(mine), isTrue); // 手動改過的不蓋掉
      expect(again.gross, g);
      // 改回打卡帶入的：不再算手動改過
      await repo.savePayrollEntry('yc', p.personId, m,
          hours: p.hoursOverride, insurance: p.insurance, extras: p.extras, lsa: again.lsaAuto);
      rows = await repo.payrollMonth('yc', m);
      expect(rows.firstWhere((r) => r.personId == p.personId).lsaManual, isFalse);
    });

    test('月薪的人不能填', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@x', 'x');
      final m = DateTime(2026, 9, 1);
      await repo.setPayrollOvertime('yc', 'lsa', 200);
      await repo.preparePayroll('yc', m);
      final rows = await repo.payrollMonth('yc', m);
      final mo = rows.firstWhere((r) => r.payType == 'monthly' && r.gross != null);
      expect(mo.lsaApplies, isFalse);
      await expectLater(repo.savePayrollEntry('yc', mo.personId, m, lsa: const LsaHours(hol: 8)), throwsA(anything));
    });

    test('薪資預估：依勞基法的店把班表的加班、假日加成算進去', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@x', 'x');
      final m = DateTime(2026, 9, 1);
      final before = await repo.payrollEstimate('yc', m);
      await repo.setPayrollOvertime('yc', 'lsa', 200);
      final after = await repo.payrollEstimate('yc', m);
      for (final r in after.rows.where((r) => !r.hidden && (r.payType == 'hourly' || r.payType == 'daily'))) {
        final b = before.rows.firstWhere((x) => x.personId == r.personId);
        expect(r.schedLsa, isNotNull, reason: r.name);
        expect(r.estimate, (b.estimate ?? 0) + (r.lsaExtra ?? 0), reason: r.name);
      }
      for (final r in before.rows) {
        expect(r.lsaExtra, isNull, reason: r.name); // 固定時薪的店：沒有加成
      }
    });
  });
}
