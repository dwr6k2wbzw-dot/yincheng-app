// 必修 #1／#3／#4（2026-12-17）：匯款手動開通（ops 0284）、確認信「再寄一次」、邀請碼跟著帳號走
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/signup_mail.dart';
import 'package:yincheng_ops/data/subscription.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('#1 匯款手動開通：已付到哪天（ops 0284）', () {
    test('讀資料庫回的 paid_through（只取日期，不受時區影響）', () {
      final s = SubscriptionStatus.fromJson({
        'managed': true, 'status': 'active', 'access': 'full',
        'paid_until': '2027-01-17T16:00:00+00:00', 'paid_through': '2027-01-17',
      });
      expect(s.paidThrough, DateTime(2027, 1, 17));
      expect(paidThroughText(s.paidThrough!), '已付到 2027/01/17');
      expect(SubscriptionStatus.fromJson({'managed': true, 'status': 'trial', 'access': 'full'}).paidThrough, isNull);
    });

    test('方案頁：使用中寫「已付到」，過期寫「付款期限已過」', () {
      final active = SubscriptionStatus(managed: true, status: 'active', access: 'full', paidThrough: DateTime(2027, 1, 17));
      expect(paidStatusText(active)!.title, '使用中');
      expect(paidStatusText(active)!.body, startsWith('已付到 2027/01/17'));
      final grace = SubscriptionStatus(managed: true, status: 'past_due', access: 'full', paidThrough: DateTime(2027, 1, 17));
      expect(paidStatusText(grace)!.title, '付款期限已過');
      expect(paidStatusText(grace)!.body, contains('原本付到 2027/01/17'));
      final ro = SubscriptionStatus(managed: true, status: 'past_due', access: 'readonly', paidThrough: DateTime(2027, 1, 17));
      expect(paidStatusText(ro)!.body, contains('只能看'));
      // 沒有付到哪天（試用、刷卡的店）照原本的寫法
      expect(paidStatusText(const SubscriptionStatus(managed: true, status: 'active', access: 'full')), isNull);
      // 兩家店（沒有訂閱紀錄）什麼都不寫
      expect(paidStatusText(SubscriptionStatus.none), isNull);
    });

    test('還剩幾天：付到那天＝0，過了是負的', () {
      final s = SubscriptionStatus(managed: true, status: 'active', access: 'full', paidThrough: DateTime(2027, 1, 17));
      expect(paidDaysLeft(s, now: DateTime(2027, 1, 10, 23, 59)), 7);
      expect(paidDaysLeft(s, now: DateTime(2027, 1, 17, 8)), 0);
      expect(paidDaysLeft(s, now: DateTime(2027, 1, 18)), -1);
    });

    test('上面那一條：到期前 7 天提醒老闆，員工不提醒；過期後大家都看得到', () {
      final s = SubscriptionStatus(managed: true, status: 'active', access: 'full', paidThrough: DateTime(2027, 1, 17));
      expect(subscriptionBanner(s, owner: true, now: DateTime(2027, 1, 1)), isNull);
      expect(subscriptionBanner(s, owner: true, now: DateTime(2027, 1, 12))!.text, contains('還剩 5 天'));
      expect(subscriptionBanner(s, owner: true, now: DateTime(2027, 1, 17))!.text, contains('最後一天'));
      expect(subscriptionBanner(s, owner: false, now: DateTime(2027, 1, 12)), isNull);
      final lapsed = SubscriptionStatus(managed: true, status: 'past_due', access: 'full', paidThrough: DateTime(2027, 1, 17));
      expect(subscriptionBanner(lapsed, owner: true)!.text, contains('原本付到 2027/01/17'));
      expect(subscriptionBanner(lapsed, owner: true)!.warn, isTrue);
      expect(subscriptionBanner(lapsed, owner: false)!.text, contains('提醒老闆'));
      final ro = SubscriptionStatus(managed: true, status: 'past_due', access: 'readonly', paidThrough: DateTime(2027, 1, 17));
      expect(subscriptionBanner(ro, owner: true)!.text, startsWith('付款期限已過，現在只能看'));
    });
  });

  group('#3 確認信再寄一次', () {
    test('按鈕倒數', () {
      expect(resendCooldownSeconds, 60);
      expect(resendButtonLabel(42), '再寄一次（42 秒）');
      expect(resendButtonLabel(0), '再寄一次');
      expect(resendMailHint, '找不到信？看看垃圾郵件或促銷分頁');
    });

    test('Email 還沒確認的登入錯誤認得出來', () {
      expect(isEmailNotConfirmed(Exception('AuthApiException(message: Email not confirmed, statusCode: 400, code: email_not_confirmed)')), isTrue);
      expect(isEmailNotConfirmed(Exception('AuthApiException(message: Invalid login credentials, statusCode: 400)')), isFalse);
    });

    test('寄不出去時說人話（太快、次數太多、驗證、已確認）', () {
      expect(resendMailErrorText('For security purposes, you can only request this after 42 seconds.'), '剛剛才寄過，請等 42 秒再按一次。');
      expect(resendMailErrorText('Email rate limit exceeded'), contains('寄信次數太多'));
      expect(resendMailErrorText('anything', statusCode: '429'), contains('寄信次數太多'));
      expect(resendMailErrorText('captcha protection: request disallowed'), contains('機器人驗證'));
      expect(resendMailErrorText('Email already confirmed'), contains('直接登入'));
      expect(resendMailErrorText('boom'), '寄不出去，請確認 Email 再試一次。');
    });
  });

  group('#4 邀請碼跟著帳號走', () {
    test('建立帳號時存的資料：開店／加入＋邀請碼（整理成 XXXXX-XXXXX）', () {
      expect(signupMetaFor(), {'signup': 'own'});
      expect(signupMetaFor(inviteCode: 'abcde fghij'), {'signup': 'join', 'invite_code': 'ABCDE-FGHIJ'});
      // 碼不對（不是 10 碼）就當作沒有，不存
      expect(signupMetaFor(inviteCode: '123'), {'signup': 'own'});
    });

    test('讀回帳號上的資料；被改成亂七八糟的值不會壞', () {
      expect(signupIntentFrom(null), (inviteCode: null, own: null));
      expect(signupIntentFrom({'signup': 'join', 'invite_code': 'abcde-fghij'}), (inviteCode: 'ABCDE-FGHIJ', own: false));
      expect(signupIntentFrom({'signup': 'own'}), (inviteCode: null, own: true));
      expect(signupIntentFrom({'invite_code': 12345, 'signup': 7}), (inviteCode: null, own: null));
      expect(signupIntentFrom({'invite_code': '<script>'}), (inviteCode: null, own: null));
    });

    test('示範版：用邀請碼建立的帳號記得那組碼，用過就清掉', () async {
      final repo = DemoRepository();
      await repo.signUp('join@demo', 'password123', inviteCode: 'abcde-fghij');
      expect(repo.signupIntent.inviteCode, 'ABCDE-FGHIJ');
      expect(repo.signupIntent.own, isFalse);
      await repo.clearSignupInviteCode();
      expect(repo.signupIntent.inviteCode, isNull);
    });

    test('示範版：自己開店的帳號直接到取店名', () async {
      final repo = DemoRepository();
      await repo.signUp('own@demo', 'password123');
      expect(repo.signupIntent.own, isTrue);
      expect(repo.signupIntent.inviteCode, isNull);
    });
  });
}
