// 第五份報告（12/7 八種使用者實測）老闆勾的幾項：遲到的訂位、試用結束的按鈕與時間線、訂位網址只收英文數字。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/subscription.dart';
import 'package:yincheng_ops/widgets/slug_input.dart';

Reservation _r(String time,
        {String status = 'confirmed',
        bool walkIn = false,
        DateTime? seatedAt,
        DateTime? date}) =>
    Reservation(
      id: 'r1',
      date: date ?? DateTime(2026, 12, 7),
      time: time,
      party: 2,
      name: '王先生',
      phone: '0900000000',
      status: status,
      source: 'web',
      createdAt: DateTime(2026, 12, 1),
      walkIn: walkIn,
      seatedAt: seatedAt,
    );

/// 台北牆上時鐘（跟 taipeiNow() 一樣用 UTC 裝台北的年月日時分）
DateTime _at(int d, int h, int m) => DateTime.utc(2026, 12, d, h, m);

void main() {
  group('U15 遲到的訂位', () {
    test('過了訂位時間 15 分鐘起才算，晚幾分鐘照實算', () {
      expect(reservationLateMinutes(_r('20:00'), _at(7, 20, 14)), isNull);
      expect(reservationLateMinutes(_r('20:00'), _at(7, 20, 15)), 15);
      expect(reservationLateMinutes(_r('20:00'), _at(7, 22, 1)), 121);
    });

    test('已入座、未到、取消、現場客都不算；晚超過 6 小時（前幾天沒標的）也不算', () {
      final now = _at(7, 21, 0);
      expect(
          reservationLateMinutes(_r('20:00', status: 'arrived'), now), isNull);
      expect(
          reservationLateMinutes(_r('20:00', status: 'no_show'), now), isNull);
      expect(reservationLateMinutes(_r('20:00', status: 'cancelled'), now),
          isNull);
      expect(reservationLateMinutes(_r('20:00', walkIn: true), now), isNull);
      expect(
          reservationLateMinutes(
              _r('20:00', seatedAt: DateTime(2026, 12, 7, 20, 5)), now),
          isNull);
      expect(
          reservationLateMinutes(_r('20:00', date: DateTime(2026, 12, 6)), now),
          isNull);
    });

    test('早上 6 點前的時段算營業日的隔天凌晨：12/7 的 00:30 在 12/7 晚上不算遲到', () {
      expect(reservationLateMinutes(_r('00:30'), _at(7, 22, 0)), isNull);
      expect(reservationLateMinutes(_r('00:30'), _at(8, 0, 50)), 20);
    });

    test('字：不到一小時寫分鐘，超過寫幾小時幾分', () {
      expect(reservationLateLabel(25), '晚 25 分鐘');
      expect(reservationLateLabel(60), '晚 1 小時');
      expect(reservationLateLabel(125), '晚 2 小時 5 分');
      expect(reservationLateLabel(85, short: true), '晚 85 分');
    });
  });

  group('U22、U23 試用結束、方案頁', () {
    SubscriptionStatus s(String status, String access,
            {bool closing = false}) =>
        SubscriptionStatus.fromJson({
          'managed': true,
          'status': status,
          'access': access,
          'trial_ends_at': '2026-12-31T12:00:00Z',
          'booking_pause_at': '2027-01-14T12:00:00Z',
          if (closing) 'closing': true,
        });

    test('標題列按鈕：只能看的時候寫「付款繼續使用」，試用中寫「看方案」', () {
      // ZG-01：線上付款還沒開放時寫「聯絡開通」，跟方案頁那一顆一樣
      expect(subscriptionBannerAction(s('trial', 'readonly')), resumeAction);
      expect(subscriptionBannerAction(s('past_due', 'full')), selfPayOpen ? '更新付款方式' : '聯絡我們');
      expect(subscriptionBannerAction(s('trial', 'suspended')), resumeAction);
      expect(subscriptionBannerAction(s('trial', 'full')), '看方案');
    });

    test('試用到期以後照日子排一條：試用、只能看、訂位頁暫停、付款恢復', () {
      final steps =
          trialTimeline(s('trial', 'full'), now: DateTime(2026, 12, 7));
      expect(steps.length, 4);
      expect(steps[1].$2, contains('只能看'));
      expect(steps[2].$1, contains('1 月 14 日'));
      expect(steps[2].$2, contains('訂位頁暫停'));
      expect(steps[3].$1, selfPayOpen ? '付款以後' : '聯絡我們開通以後');
    });

    test('不是試用中就沒有時間線（方案頁照舊寫「到期沒付款」）', () {
      expect(trialTimeline(s('active', 'full')), isEmpty);
      expect(trialTimeline(s('cancelled', 'readonly')), isEmpty);
    });
  });

  group('U18 訂位網址結尾', () {
    test('打中文、空白、符號整次不收，並說原因；英文數字減號照收', () {
      var rejected = 0;
      final g = SlugInputGuard(() => rejected++);
      const old = TextEditingValue(
          text: 'lane', selection: TextSelection.collapsed(offset: 4));
      TextEditingValue type(String t) => g.formatEditUpdate(
          old,
          TextEditingValue(
              text: t, selection: TextSelection.collapsed(offset: t.length)));
      expect(type('lane-bar2').text, 'lane-bar2');
      expect(rejected, 0);
      expect(type('lane小館').text, 'lane');
      expect(type('lane bar').text, 'lane');
      expect(type('lane_bar').text, 'lane');
      expect(rejected, 3);
    });
  });
}
