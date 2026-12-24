// 第 5 批「更好懂」（測試報告 2026-12-23）：算法、文字。畫面在 easier_screen_test、easier_saas_screen_test
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/biz_cutoff.dart';
import 'package:yincheng_ops/data/booking_import.dart';
import 'package:yincheng_ops/data/breakeven_auto.dart';
import 'package:yincheng_ops/data/cutoff_split.dart';
import 'package:yincheng_ops/data/member_perms.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/next_shift.dart';
import 'package:yincheng_ops/data/person_names.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/signup_mail.dart';
import 'package:yincheng_ops/data/subscription.dart';

void main() {
  group('換日時間（A-16）', () {
    test('打烊、下班比換日晚：會切到，說幾點之後算隔天', () {
      expect(cutoffSplits(2 * 60, ['18:00-03:00']), '你們最晚到凌晨 3:00 才收工。換日設在 2:00，2:00 之後收的錢、打的卡會算到隔天。');
      expect(cutoffSplits(2 * 60, ['11:00-21:00', '17:00-02:30']), contains('凌晨 2:30'), reason: '看最晚的那一班');
    });
    test('換日比打烊晚、比開門早：不用問', () {
      expect(cutoffSplits(6 * 60, ['18:00-03:00']), isNull);
      expect(cutoffSplits(5 * 60, ['06:00-13:00']), isNull);
      expect(cutoffSplits(3 * 60, ['18:00-03:00']), isNull, reason: '剛好打烊那一刻');
      expect(cutoffSplits(6 * 60, []), isNull);
    });
    test('開門比換日早：說幾點以前算前一天', () {
      expect(cutoffSplits(6 * 60, ['05:00-13:00']), '你們最早 5:00 就開始。換日設在 6:00，6:00 以前收的錢、打的卡會算到前一天。');
    });
    test('24 小時、看不懂的時段：不問', () {
      expect(cutoffSplits(6 * 60, ['00:00-00:00', '公休', '']), isNull);
    });
  });

  group('我的下一班（D-14）', () {
    ShiftMonth month(Map<int, String> marks) =>
        ShiftMonth(DateTime(2026, 12, 1), [ShiftPerson(id: 'p1', name: '小月')], {'p1': marks}, const {}, const {}, const []);
    String? range(String mark, DateTime day) => const {'早': '10:00-18:00', '晚': '18:00-03:00'}[mark];
    test('今天的班還沒下班：就是今天；下班了看下一個', () {
      final m = month({24: '晚', 26: '早'});
      final a = nextShiftIn(m, 'p1', from: DateTime(2026, 12, 24), nowMinute: 25 * 60, rangeOf: range)!;
      expect((a.day.day, a.mark, a.range), (24, '晚', '18:00-03:00'), reason: '半夜一點還在上班');
      final b = nextShiftIn(m, 'p1', from: DateTime(2026, 12, 24), nowMinute: 27 * 60, rangeOf: range)!;
      expect((b.day.day, b.mark), (26, '早'));
    });
    test('過了半夜才開始的班（01:00-04:00）是當天晚上的，晚上看不會說已經下班了（Codex P2）', () {
      String? late(String mark, DateTime day) => const {'夜': '01:00-04:00', '早': '05:00-13:00'}[mark];
      final m = month({24: '夜', 26: '夜'});
      int next(int now) => nextShiftIn(m, 'p1', from: DateTime(2026, 12, 24), nowMinute: now, rangeOf: late)!.day.day;
      expect([next(9 * 60), next(20 * 60), next(24 * 60 + 30), next(27 * 60)], [24, 24, 24, 24], reason: '還沒開始、正在上班');
      expect(next(28 * 60), 26, reason: '凌晨四點下班了');
      expect((shiftAfterMidnight('01:00-04:00'), shiftAfterMidnight('18:00-03:00')), (true, false));
      // 早餐店凌晨 3 點換日：05:00 開始的是那天早上
      setBizCutoff(180);
      addTearDown(() => setBizCutoff(null));
      final b = month({24: '早', 25: '早'});
      expect(nextShiftIn(b, 'p1', from: DateTime(2026, 12, 24), nowMinute: 13 * 60, rangeOf: late)!.day.day, 25);
      expect(shiftAfterMidnight('05:00-13:00'), isFalse);
    });
    test('之後都沒有班、不在班表上：沒有', () {
      final m = month({3: '早'});
      expect(nextShiftIn(m, 'p1', from: DateTime(2026, 12, 24), nowMinute: 0, rangeOf: range), isNull);
      expect(nextShiftIn(m, '別人', from: DateTime(2026, 12, 1), nowMinute: 0, rangeOf: range), isNull);
    });
    test('下班時間、日期的寫法', () {
      expect(shiftEndMinute('16:00-03:00'), 27 * 60);
      expect(shiftEndMinute('10:00-18:30'), 18 * 60 + 30);
      expect(shiftEndMinute(null), isNull);
      final today = DateTime(2026, 12, 24);
      expect(nextShiftDay(today, today), '今天');
      expect(nextShiftDay(DateTime(2026, 12, 25), today), '明天 12/25（五）');
      expect(nextShiftDay(DateTime(2027, 1, 2), today), '1/2（六）');
    });
  });

  test('這個月打卡幾小時：上下班配成一對；待確認、別家店、別的月份不算（D-14）', () {
    MyAttendanceRecord r(int id, String type, DateTime at, {String store = '示範店', String status = 'ok'}) =>
        MyAttendanceRecord(kind: 'punch', id: '$id', storeName: store, punchType: type, at: at, status: status);
    final rows = [
      r(1, 'in', DateTime(2026, 12, 1, 18)), r(2, 'out', DateTime(2026, 12, 2, 2, 30)), // 8.5 小時，跨夜算 12/1
      r(3, 'in', DateTime(2026, 12, 3, 10)), r(4, 'out', DateTime(2026, 12, 3, 14)), // 4 小時
      r(5, 'in', DateTime(2026, 12, 4, 10)), // 忘了打下班
      r(6, 'in', DateTime(2026, 12, 5, 10), store: '別家店'), r(7, 'out', DateTime(2026, 12, 5, 12), store: '別家店'),
      r(8, 'in', DateTime(2026, 11, 30, 10)), r(9, 'out', DateTime(2026, 11, 30, 12)),
    ];
    final t = myMonthTotal(rows,
        storeId: 's1', storeName: '示範店', month: DateTime(2026, 12, 1), bizDay: (at) => at.subtract(const Duration(hours: 6)));
    expect((t.days, t.minutes), (2, 12 * 60 + 30));
  });

  group('同名同姓（D-12）', () {
    test('同一家店兩個林怡君：後面加班表上的稱呼；其他人只有全名', () {
      rememberNameTwins([
        (id: 'a', name: '怡君A', fullName: '林怡君'),
        (id: 'b', name: '怡君B', fullName: '林怡君'),
        (id: 'c', name: '小陳', fullName: '陳大文'),
        (id: 'd', name: '阿月', fullName: null),
      ]);
      expect([for (final x in ['a', 'b', 'c', 'd']) isNameTwin(x)], [true, true, false, false]);
      expect(personLabel('怡君A', '林怡君', twin: true), '林怡君（怡君A）');
      expect(personLabel('小陳', '陳大文'), '陳大文');
      expect(personLabel('林怡君', '林怡君', twin: true), '林怡君', reason: '稱呼跟全名一樣就不重複寫');
      expect(personLabel('阿月', null, twin: true), '阿月');
    });
    test('其中一個離職、改名：不再加', () {
      rememberNameTwins([(id: 'a', name: '怡君A', fullName: '林怡君'), (id: 'b', name: '怡君B', fullName: '林怡慧')]);
      expect(isNameTwin('a'), isFalse);
      expect(isNameTwin('b'), isFalse);
    });
  });

  group('註冊時同意的條款（A-02）', () {
    test('記在帳號上、第一次登入照這個認；格式不對的不認', () {
      expect(signupMetaFor(terms: ['terms@2026-12-10', 'privacy@2026-12-10']), {'signup': 'own', 'terms': 'terms@2026-12-10,privacy@2026-12-10'});
      expect(signupMetaFor(inviteCode: 'ABCD-1234').containsKey('terms'), isFalse);
      expect(signupTermsFrom({'terms': 'terms@2026-12-10,privacy@2026-12-10'}), {'terms@2026-12-10', 'privacy@2026-12-10'});
      expect(signupTermsFrom({'terms': 'terms@x y,hack@1,dpa@v1'}), {'dpa@v1'});
      expect(signupTermsFrom(null), isEmpty);
      expect(signupTermsFrom(const {}), isEmpty);
    });
    test('資料庫說是不是第一次看', () {
      final d = TermsDoc.fromJson(const {'doc': 'terms', 'version': 'v1', 'title': '服務條款', 'url': 'x', 'first': true});
      expect((d.first, d.tag), (true, 'terms@v1'));
      expect(TermsDoc.fromJson(const {'doc': 'terms', 'version': 'v1', 'title': '服務條款', 'url': 'x'}).first, isFalse, reason: '舊資料庫沒有這一欄');
    });
  });

  group('打平（C-18）', () {
    final nov = DateTime(2026, 11, 1);
    final m = BreakevenMonth(month: nov, revenue: 300000, purchaseCost: 90000, fixedRent: 40000, payroll: 80000, recurring: 5000);
    test('房租、薪水都沒填：先不畫，說缺哪一個', () {
      final noRent = BreakevenMonth(month: nov, revenue: 300000, purchaseCost: 90000, payroll: 80000);
      final nothing = BreakevenMonth(month: nov, revenue: 300000, purchaseCost: 90000);
      expect(breakevenAuto([m]), isNotNull);
      expect(breakevenAuto([noRent]), isNull);
      expect(breakevenAutoWhyNot([noRent]), '還沒填房租，算不出來（真的沒有就填 0）');
      expect(breakevenAutoWhyNot([nothing]), '還沒填房租和薪水，算不出來（真的沒有就填 0）');
      expect(breakevenMissingBasics([noRent], fallbackRent: 0), isNull, reason: '填 0 也算有填');
      final inItems = BreakevenMonth(month: nov, revenue: 300000, purchaseCost: 90000, recurring: 125000, rentInItems: true, payrollInItems: true);
      expect(breakevenAuto([inItems]), isNotNull, reason: '房租、薪水記在每月固定支出的：照樣算');
      expect((isRentLike('rent', '店面'), isRentLike('misc', '11 月房租'), isRentLike('misc', '電費')), (true, true, false));
      expect((isPayrollLike('payroll', '外場'), isPayrollLike('misc', '正職薪水'), isPayrollLike('payroll', '勞健保'), isPayrollLike('payroll', '獎金')), (true, true, false, false),
          reason: '只記了勞健保、獎金：薪水本身還是沒填');
      expect(breakevenMissingBasics([BreakevenMonth(month: nov, revenue: 300000, autoRent: 45000, payroll: 80000)]), isNull, reason: '照營收抽的房租也算');
    });
    test('用白話說怎麼算的', () {
      final a = breakevenAuto([m])!;
      final t = autoBreakevenFormula(a, (v) => 'NT\$${v.round()}');
      expect(t, allOf(startsWith('每個月固定要付 NT\$'), contains('每賣 100 元，進貨和手續費花掉 30 元'), contains('就不賠（用近 1 個月算）')));
    });
  });

  group('正職「只看昨天和今天」「完全不給看」（A-06）', () {
    test('全店開關關著：正職的營收、進貨和調酒師的進貨有分兩種', () {
      expect(permHasRecent(Role.staff, 'revenue', staffMoney: false), isTrue);
      expect(permHasRecent(Role.staff, 'purchases', staffMoney: false), isTrue);
      expect(permHasRecent(Role.bartender, 'purchases', staffMoney: false), isTrue);
      expect(permHasRecent(Role.bartender, 'revenue', staffMoney: false), isFalse);
      expect(permHasRecent(Role.parttime, 'revenue', staffMoney: false), isFalse);
      expect(permHasRecent(Role.staff, 'revenue', staffMoney: true), isFalse);
      expect(permHasRecent(Role.staff, 'payroll', staffMoney: false), isFalse);
    });
    test('沒調過＝只看昨天和今天；選完全不給看要留得住', () {
      expect(permIsRecent(Role.staff, const {}, 'revenue', staffMoney: false), isTrue);
      expect(permIsRecent(Role.staff, const {'revenue': false}, 'revenue', staffMoney: false), isFalse);
      expect(permsNormalize(Role.staff, const {'revenue': false}, staffMoney: false), {'revenue': false});
      expect(permsNormalize(Role.staff, const {'revenue': true}, staffMoney: true), isEmpty);
      expect(permsNormalize(Role.parttime, const {'revenue': false}, staffMoney: false), isEmpty);
    });
  });

  group('訂位匯入：日期、時間、電話的寫法（B-20）', () {
    final today = DateTime(2026, 12, 24);
    test('日期', () {
      for (final (s, want) in const [
        ('2026/12/27 (日)', '2026-12-27'), ('2026-12-27（週日）', '2026-12-27'), ('12/27 (Sun)', '2026-12-27'), ('12月27日', '2026-12-27'),
        ('12/27', '2026-12-27'), ('1/3', '2027-01-03'), ('12/20', '2026-12-20'), ('115/12/27', '2026-12-27'), ('民國115年12月27日', '2026-12-27'),
        ('2/30', '2/30'), ('下週六', '下週六'),
      ]) {
        expect(normBookingDate(s, today), want, reason: s);
      }
    });
    test('時間', () {
      for (final (s, want) in const [
        ('7點半', '07:30'), ('19點30分', '19:30'), ('晚上7點', '19:00'), ('19:30-21:30', '19:30'), ('19:30～21:30', '19:30'),
        ('凌晨1:00', '01:00'), ('凌晨12:30', '00:30'), ('中午12:00', '12:00'), ('中午1:00', '13:00'), ('傍晚6:00', '18:00'), ('晚上12:00', '00:00'),
      ]) {
        expect(normTime(s), want, reason: s);
      }
    });
    test('分機、兩支電話放到備註，不會不見', () {
      expect(splitPhone('02-2345-6789#12'), ('02-2345-6789', '分機 12'));
      expect(splitPhone('02-2345-6789 分機 305'), ('02-2345-6789', '分機 305'));
      expect(splitPhone('0912345678/0922333444'), ('0912345678', '另一支電話 0922333444'));
      expect(splitPhone('０９１２３４５６７８'), ('0912345678', ''));
      expect(splitPhone(''), ('', ''));
    });
  });

  test('半夜的時段排在晚上後面（B-01）', () {
    expect(sortSlots(['00:30', '18:00', '21:00', '19:30']), ['18:00', '19:30', '21:00', '00:30']);
  });
}
