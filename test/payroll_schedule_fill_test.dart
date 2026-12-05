// 班表頁優化盤點（2026-12-05）第三批（只有公版）：薪資修改畫面「帶入班表的 X 小時／天」。
// 沒開打卡的店、不用打卡的人，時數、天數原本要自己對著班表加；這裡算「可以帶入多少」。
// 人名都是虛構的。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/payroll.dart';

PayrollEstimateRow _sched({int days = 0, double hours = 0, int untimed = 0}) =>
    PayrollEstimateRow(personId: 'p1', name: '示範', schedDays: days, schedHours: hours, untimed: untimed);

void main() {
  group('帶入班表的時數／天數', () {
    test('兩家店那一份沒有這個功能', () {
      expect(scheduleFill(selfSignup: false, payType: 'hourly', sched: _sched(days: 12, hours: 64.5)), isNull);
      expect(scheduleFill(selfSignup: false, payType: 'daily', sched: _sched(days: 12, hours: 96)), isNull);
    });

    test('時薪：帶班表排的時數', () {
      final f = scheduleFill(selfSignup: true, payType: 'hourly', sched: _sched(days: 12, hours: 64.5))!;
      expect(f.value, 64.5);
      expect(f.exact, isNull, reason: '本來就是半小時的倍數，不用另外說明');
      expect(f.untimed, 0);
    });

    test('時薪：薪資時數只收 0.5 的倍數，班表不是的時候四捨五入到半小時，並留著原本的數字給畫面說明', () {
      final up = scheduleFill(selfSignup: true, payType: 'hourly', sched: _sched(days: 5, hours: 29.75))!;
      expect(up.value, 30);
      expect(up.exact, 29.75);
      final up2 = scheduleFill(selfSignup: true, payType: 'hourly', sched: _sched(days: 5, hours: 29.25))!;
      expect(up2.value, 29.5);
      expect(up2.exact, 29.25);
      final down = scheduleFill(selfSignup: true, payType: 'hourly', sched: _sched(days: 5, hours: 29.2))!;
      expect(down.value, 29);
      expect(down.exact, 29.2);
      expect(isHalfHour(up.value) && isHalfHour(up2.value) && isHalfHour(down.value), isTrue);
    });

    test('時薪：有的班沒設時間，照樣帶算得出來的，並帶著「幾班沒算進來」', () {
      final f = scheduleFill(selfSignup: true, payType: 'hourly', sched: _sched(days: 10, hours: 48, untimed: 4))!;
      expect(f.value, 48);
      expect(f.untimed, 4);
    });

    test('時薪：班表沒排、或排的班都沒設時間（算不出時數）就不提供', () {
      expect(scheduleFill(selfSignup: true, payType: 'hourly', sched: _sched()), isNull);
      expect(scheduleFill(selfSignup: true, payType: 'hourly', sched: _sched(days: 8, hours: 0, untimed: 8)), isNull);
      expect(scheduleFill(selfSignup: true, payType: 'hourly', sched: _sched(days: 1, hours: 0.2)), isNull,
          reason: '四捨五入後是 0');
    });

    test('日薪：帶班表上班的天數；沒排班不提供', () {
      final f = scheduleFill(selfSignup: true, payType: 'daily', sched: _sched(days: 12, hours: 96))!;
      expect(f.value, 12);
      expect(f.exact, isNull);
      expect(scheduleFill(selfSignup: true, payType: 'daily', sched: _sched()), isNull);
    });

    test('日薪：沒設時間的班也是上班的一天，照算', () {
      final f = scheduleFill(selfSignup: true, payType: 'daily', sched: _sched(days: 9, hours: 0, untimed: 9))!;
      expect(f.value, 9);
      expect(f.untimed, 0, reason: '天數不受「沒設時間」影響，不用提醒');
    });

    test('月薪不用帶', () {
      expect(scheduleFill(selfSignup: true, payType: 'monthly', sched: _sched(days: 22, hours: 176)), isNull);
    });

    test('有打卡帶入值的照打卡，不提供班表的（0 也算有帶入）', () {
      expect(scheduleFill(selfSignup: true, payType: 'hourly', auto: 60, sched: _sched(days: 12, hours: 64.5)), isNull);
      expect(scheduleFill(selfSignup: true, payType: 'hourly', auto: 0, sched: _sched(days: 12, hours: 64.5)), isNull);
      expect(scheduleFill(selfSignup: true, payType: 'daily', auto: 10, sched: _sched(days: 12)), isNull);
    });

    test('薪資預估讀不到（沒有這個人那一列）就不提供', () {
      expect(scheduleFill(selfSignup: true, payType: 'hourly'), isNull);
    });
  });
}
