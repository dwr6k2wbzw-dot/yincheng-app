import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/subscription.dart';

void main() {
  group('試用與帳號狀態（ops 0188）', () {
    test('兩家店（沒有訂閱紀錄）什麼都不顯示', () {
      expect(subscriptionBanner(SubscriptionStatus.none, owner: true), isNull);
      expect(SubscriptionStatus.fromJson({'managed': false, 'access': 'full'}).readOnly, isFalse);
    });

    test('讀資料庫回的格式', () {
      final s = SubscriptionStatus.fromJson({
        'managed': true, 'status': 'trial', 'access': 'full', 'trial_ends_at': '2027-01-02T03:04:05Z',
        'days_left': 30, 'store_count': 2, 'price_first': 990, 'price_extra': 690, 'monthly_total': 1680,
      });
      expect(s.trial, isTrue);
      expect(s.readOnly, isFalse);
      expect(s.daysLeft, 30);
      expect(s.trialEndsAt, isNotNull);
      expect(subscriptionFormula(s), r'$990 ＋ $690 × 1 ＝ $1,680');
    });

    test('員工拿不到價格就不顯示算式', () {
      const s = SubscriptionStatus(managed: true, status: 'trial', daysLeft: 20, storeCount: 1);
      expect(subscriptionFormula(s), isNull);
    });

    test('一家店只寫 990', () {
      const s = SubscriptionStatus(
          managed: true, status: 'active', priceFirst: 990, priceExtra: 690, monthlyTotal: 990, storeCount: 1);
      expect(subscriptionFormula(s), r'$990');
    });

    test('試用最後 7 天才提醒老闆，員工不提醒', () {
      const far = SubscriptionStatus(managed: true, status: 'trial', daysLeft: 20);
      const near = SubscriptionStatus(managed: true, status: 'trial', daysLeft: 3);
      const last = SubscriptionStatus(managed: true, status: 'trial', daysLeft: 0);
      expect(subscriptionBanner(far, owner: true), isNull);
      expect(subscriptionBanner(near, owner: true)!.text, '試用還剩 3 天。');
      expect(subscriptionBanner(near, owner: false), isNull);
      expect(subscriptionBanner(last, owner: true)!.text, '今天是試用最後一天。');
    });

    test('試用結束只能看：老闆、員工都提醒，員工請找老闆', () {
      const s = SubscriptionStatus(managed: true, status: 'trial', access: 'readonly', daysLeft: 0);
      expect(s.readOnly, isTrue);
      final o = subscriptionBanner(s, owner: true)!;
      expect(o.warn, isTrue);
      expect(o.text, contains('試用已經結束'));
      expect(subscriptionBannerAction(s), resumeAction); // 線上付款還沒開放：右邊那顆寫「聯絡開通」（ZG-01）
      expect(o.text.length, lessThanOrEqualTo(34), reason: '每一頁都有這一條，手機上兩行以內');
      expect(subscriptionBanner(s, owner: false)!.text, contains('請找老闆'));
    });

    test('扣款失敗：寬限期內提醒更新、超過變只能看；停用另外講', () {
      const grace = SubscriptionStatus(managed: true, status: 'past_due', access: 'full');
      const ro = SubscriptionStatus(managed: true, status: 'past_due', access: 'readonly');
      const off = SubscriptionStatus(managed: true, status: 'past_due', access: 'suspended');
      expect(subscriptionBanner(grace, owner: true)!.text, contains(selfPayOpen ? '更新付款方式' : '聯絡我們處理'));
      expect(subscriptionBanner(ro, owner: true)!.text, contains('扣款沒有成功'));
      expect(subscriptionBanner(off, owner: true)!.text, contains('已停用'));
    });

    test('客人訂位頁暫停（ops 0192）：還沒到寫哪天、到了寫已經暫停、付了錢沒有', () {
      final now = DateTime(2026, 12, 20, 12);
      final pause = DateTime(2026, 12, 28, 10);
      final running = SubscriptionStatus(managed: true, status: 'trial', access: 'full', daysLeft: 3, bookingPauseAt: pause);
      final ended = SubscriptionStatus(managed: true, status: 'trial', access: 'readonly', daysLeft: 0, bookingPauseAt: pause);
      expect(bookingPauseText(running, now: now), '試用結束 14 天後（12 月 28 日）客人的線上訂位頁會暫停，${selfPayOpen ? '付款' : '開通'}後恢復。');
      expect(bookingPauseText(ended, now: now), '客人的線上訂位頁 12 月 28 日起暫停。');
      expect(bookingPauseText(ended, now: DateTime(2026, 12, 28, 10)), contains('已經暫停'));
      expect(bookingPauseText(const SubscriptionStatus(managed: true, status: 'active')), isNull);
      expect(bookingPauseText(SubscriptionStatus(managed: true, status: 'cancelled', closing: true, bookingPauseAt: pause)), isNull,
          reason: '申請刪除的店另外講（訂位頁已經停了）');
      expect(subscriptionBanner(ended, owner: true, now: now)!.text, '試用已經結束，現在只能看。線上訂位頁 12 月 28 日起暫停。');
      expect(subscriptionBanner(ended, owner: true, now: pause)!.text, '試用已經結束，現在只能看。線上訂位頁已經暫停。');
      expect(subscriptionBanner(ended, owner: false)!.text, allOf(contains('線上訂位頁'), contains('請找老闆')));
    });

    test('線上綁卡還沒開放：方案頁不寫綁卡、自動扣款，講清楚什麼時候付、怎麼付（操作驗收 2026-12-22）', () {
      final now = DateTime(2026, 12, 22);
      final trial = SubscriptionStatus(managed: true, status: 'trial', daysLeft: 40, trialEndsAt: DateTime(2027, 1, 31));
      const ended = SubscriptionStatus(managed: true, status: 'trial', access: 'readonly', daysLeft: 0);
      final paid = SubscriptionStatus(managed: true, status: 'active', paidThrough: DateTime(2027, 1, 17));
      expect(payWhenText(trial, now: now), '試用到 2027 年 1 月 31 日，這之前不用付');
      expect(payWhenText(ended), contains('現在付'));
      expect(payWhenText(paid), contains('已付到 2027/01/17'));
      for (final s in [trial, ended, paid]) {
        expect(payByContactText(s), isNot(anyOf(contains('綁'), contains('自動扣款'))));
        expect(payByContactText(s), contains('回信告訴你怎麼付'));
      }
      expect(payByContactText(trial), contains('試用期間不用付款'));
    });

    test('內建 AI 每月用量（ops 0194）：兩家店沒有、剩幾次不會變負的', () {
      expect(AiMonthUsage.fromJson({'managed': false}), isNull);
      final u = AiMonthUsage.fromJson({'managed': true, 'limit': 600, 'used': 37, 'resets_on': '2027-01-01'})!;
      expect((u.limit, u.used, u.left, u.resetsOn), (600, 37, 563, DateTime(2027, 1, 1)));
      expect(AiMonthUsage.fromJson({'managed': true, 'limit': 600, 'used': 650, 'resets_on': '2027-01-01'})!.left, 0);
    });

    test('條款', () {
      final d = TermsDoc.fromJson({'doc': 'terms', 'version': '2026-12-03', 'title': '服務條款', 'url': 'https://x.test/t'});
      expect(d.toAccept(), {'doc': 'terms', 'version': '2026-12-03'});
      expect(termsUrl('https://x.test/t'), 'https://x.test/t');
      expect(termsLinks.map((e) => e.$2), ['legal/terms.html', 'legal/privacy.html', 'legal/dpa.html']);
    });
  });

  group('申請刪除店家（ops 0190）', () {
    test('讀資料庫回的格式：刪除中、哪天刪', () {
      final s = SubscriptionStatus.fromJson({
        'managed': true, 'status': 'cancelled', 'access': 'readonly', 'closing': true,
        'delete_after': '2027-03-04T02:00:00Z', 'store_count': 2,
      });
      expect(s.closing, isTrue);
      expect(s.readOnly, isTrue);
      expect(s.deleteAfter, isNotNull);
    });

    test('還沒更新的資料庫（沒有這兩欄）＝沒有申請刪除', () {
      final s = SubscriptionStatus.fromJson({'managed': true, 'status': 'trial', 'access': 'full'});
      expect(s.closing, isFalse);
      expect(s.deleteAfter, isNull);
    });

    test('提示條：老闆看到可以恢復、員工只知道只能看，兩個都寫哪天刪', () {
      final s = SubscriptionStatus(
          managed: true, status: 'cancelled', access: 'readonly', closing: true, deleteAfter: DateTime(2099, 3, 4));
      final o = subscriptionBanner(s, owner: true)!;
      final e = subscriptionBanner(s, owner: false)!;
      expect(o.warn, isTrue);
      expect(o.text, contains('2099 年 3 月 4 日'));
      expect(o.text, contains('恢復'));
      expect(e.text, contains('只能看'));
      expect(e.text, isNot(contains('恢復')));
    });

    test('刪除日期：今年不寫年份', () {
      expect(closeDayText(DateTime(2026, 3, 4), now: DateTime(2026, 1, 1)), '3 月 4 日');
      expect(closeDayText(DateTime(2027, 3, 4), now: DateTime(2026, 12, 4)), '2027 年 3 月 4 日');
    });
  });
}
