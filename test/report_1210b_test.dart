import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/subscription.dart';

// 正式版第二輪實測（12/10）老闆勾的修正
void main() {
  test('時間軸點空白處：今天點到現在或過去＝現場客，之後的時段＝新增訂位', () {
    const now = 12 * 60 + 40;
    expect(tapIsWalkIn(today: true, minute: 12 * 60 + 15, nowMinute: now), isTrue); // 實測那一下：12 點多那一格
    expect(tapIsWalkIn(today: true, minute: 9 * 60, nowMinute: now), isTrue);
    expect(tapIsWalkIn(today: true, minute: now + 15, nowMinute: now), isTrue);
    expect(tapIsWalkIn(today: true, minute: now + 16, nowMinute: now), isFalse);
    expect(tapIsWalkIn(today: true, minute: 19 * 60, nowMinute: now), isFalse);
    expect(tapIsWalkIn(today: false, minute: 9 * 60, nowMinute: now), isFalse);
  });

  test('分店關閉：只能看、標題列那條、按鈕、提示條認得', () {
    final s = SubscriptionStatus.fromJson({
      'managed': true,
      'status': 'trial',
      'access': 'full',
      'store_count': 2,
      'branch_closed': true,
      'open_stores': 1,
    });
    expect(s.branchClosed, isTrue);
    expect(s.openStores, 1);
    expect(s.readOnly, isTrue);
    expect(subscriptionBanner(s, owner: true)!.text, contains('重新打開'));
    expect(subscriptionBanner(s, owner: false)!.text, '這家分店已經關閉，現在只能看。');
    expect(subscriptionBannerAction(s), '重新打開');
    expect(isReadOnlyMessage('這家分店已經關閉，現在只能看、匯出。'), isTrue);

    final open = SubscriptionStatus.fromJson({'managed': true, 'status': 'trial', 'access': 'full'});
    expect(open.branchClosed, isFalse);
    expect(open.readOnly, isFalse);
  });

  test('註冊頁寫試用 60 天、不用綁卡、三種價錢', () {
    expect(signupOfferText, contains('60 天'));
    expect(signupOfferText, contains('不用綁信用卡'));
    for (final price in [r'一個月 $990', r'三個月 $2,640', r'一年 $9,900', r'分店每家每月 $690']) {
      expect(signupOfferText, contains(price));
    }
  });
}
