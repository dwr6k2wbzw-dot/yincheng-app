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
      expect(o.text, contains('付款後馬上恢復'));
      expect(subscriptionBanner(s, owner: false)!.text, contains('請找老闆'));
    });

    test('扣款失敗：寬限期內提醒更新、超過變只能看；停用另外講', () {
      const grace = SubscriptionStatus(managed: true, status: 'past_due', access: 'full');
      const ro = SubscriptionStatus(managed: true, status: 'past_due', access: 'readonly');
      const off = SubscriptionStatus(managed: true, status: 'past_due', access: 'suspended');
      expect(subscriptionBanner(grace, owner: true)!.text, contains('更新付款方式'));
      expect(subscriptionBanner(ro, owner: true)!.text, contains('扣款沒有成功'));
      expect(subscriptionBanner(off, owner: true)!.text, contains('已停用'));
    });

    test('條款', () {
      final d = TermsDoc.fromJson({'doc': 'terms', 'version': '2026-12-03', 'title': '服務條款', 'url': 'https://x.test/t'});
      expect(d.toAccept(), {'doc': 'terms', 'version': '2026-12-03'});
      expect(termsUrl('https://x.test/t'), 'https://x.test/t');
      expect(termsLinks.map((e) => e.$2), ['legal/terms.html', 'legal/privacy.html', 'legal/dpa.html']);
    });
  });
}
