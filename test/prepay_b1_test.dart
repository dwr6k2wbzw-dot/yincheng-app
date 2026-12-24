// 收費前第 1 批（上手與條款，ops 0286）：小掌櫃給正職、兼職問操作題、新店前 7 天的開場問題、
// 訂位網址自動取好、改一次。畫面在 test/prepay_b1_screen_test.dart（瀏覽器）。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/assistant.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/onboarding.dart';

Membership _m(Role r) => Membership(storeId: 's1', storeName: '測試店', role: r, displayName: '測試');

void main() {
  test('誰能用小掌櫃：公版的正職、兼職也能用（只問操作題）；兩家店照舊只有老闆、店長', () {
    for (final r in Role.values) {
      final saas = canUseAssistant(_m(r), saas: true);
      final shops = canUseAssistant(_m(r), saas: false);
      expect(shops, r == Role.owner || r == Role.manager, reason: '兩家店 $r');
      expect(saas, const [Role.owner, Role.manager, Role.staff, Role.parttime].contains(r), reason: '公版 $r');
      expect(supportHelpOnly(_m(r), saas: true), r == Role.staff || r == Role.parttime, reason: '$r');
      expect(supportHelpOnly(_m(r), saas: false), isFalse, reason: '兩家店沒有只問操作題這回事');
    }
  });

  test('新店：開店 7 天內才算；讀不到建立時間就不算', () {
    final now = DateTime(2026, 12, 17, 12);
    expect(isNewStore(null, now: now), isFalse);
    expect(isNewStore(now.subtract(const Duration(days: 1)), now: now), isTrue);
    expect(isNewStore(now.subtract(const Duration(days: 6, hours: 23)), now: now), isTrue);
    expect(isNewStore(now.subtract(const Duration(days: 7)), now: now), isFalse);
    expect(isNewStore(now.subtract(const Duration(days: 365)), now: now), isFalse);
    expect(supportCardHiddenKey('abc'), 'support_card_hidden:abc');
    expect(supportCardDayKey('abc'), 'support_card_day:abc');
    // 只出現一天（第 5 批 F-14）
    expect(supportCardDue(hidden: false, firstDay: null, today: '2026-12-24'), isTrue);
    expect(supportCardDue(hidden: false, firstDay: '2026-12-24', today: '2026-12-24'), isTrue, reason: '同一天再打開還在');
    expect(supportCardDue(hidden: false, firstDay: '2026-12-23', today: '2026-12-24'), isFalse);
    expect(supportCardDue(hidden: true, firstDay: null, today: '2026-12-24'), isFalse);
  });

  test('開場問題：新店換成「怎麼開始」；正職、兼職一律是操作題', () {
    final owner = supportQuestions(owner: true, isNew: true);
    expect(owner, hasLength(4));
    expect(owner.join(), allOf(contains('排班'), contains('營收'), contains('邀請')));
    final mgr = supportQuestions(owner: false, isNew: true);
    expect(mgr, hasLength(4));
    expect(mgr.join(), contains('排班'));
    // 不是新店：照舊（跟 support_1b_test 一樣）
    expect(supportQuestions(owner: true).first, '這個月人事怎麼算的？');
    for (final r in [Role.staff, Role.parttime]) {
      for (final isNew in [false, true]) {
        final q = supportQuestions(owner: false, isNew: isNew, role: r, screen: '班表');
        expect(q, hasLength(4));
        expect(q.toSet(), hasLength(4));
        // 不放查數字、改設定的問題
        expect(q.any((x) => RegExp(r'賺|成本率|人事|包場|要 5 個人|改成').hasMatch(x)), isFalse, reason: '$r $q');
      }
    }
    expect(supportQuestions(owner: false, role: Role.parttime).any((x) => x.contains('日結')), isFalse,
        reason: '兼職看不到營收');
  });

  test('訂位網址自動取好：英文店名轉的，不然 shop- 加 6 個好唸的字', () {
    expect(autoSlug('Lane Bar'), 'lane-bar');
    expect(autoSlug('Café 18'), 'caf-18');
    for (final name in ['隱藏的店', '', 'A', '　']) {
      final s = autoSlug(name, random: Random(1));
      expect(s, matches(RegExp(r'^shop-[a-hjkmnp-z2-9]{6}$')), reason: name);
      expect(slugError(s), isNull, reason: s);
    }
    expect(autoSlug('隱藏的店', random: Random(1)), autoSlug('隱藏的店', random: Random(1)));
    final many = {for (var i = 0; i < 50; i++) autoSlug('早餐店')};
    expect(many.length, greaterThan(45), reason: '亂碼不會一直重複');
  });

  test('改訂位網址：資料庫的錯誤換成好懂的話；讀進來的資訊', () {
    expect(bookingSlugChangeError('message: SLUG_ONCE：訂位網址只能改一次'), contains('只能改一次'));
    expect(bookingSlugChangeError('ONBOARD_SLUG_TAKEN'), contains('有人用了'));
    expect(bookingSlugChangeError('ONBOARD_SLUG_RESERVED'), contains('保留'));
    expect(bookingSlugChangeError('ONBOARD_SLUG_FORMAT'), contains('小寫英文'));
    expect(bookingSlugChangeError('SLUG_SAME'), contains('一樣'));
    expect(bookingSlugChangeError('SLUG_OWNER'), contains('老闆'));
    expect(bookingSlugChangeError('READONLY：唯讀'), contains('只能看'));
    expect(bookingSlugChangeError('something else'), '改不了，請稍後再試');
    final i = BookingSlugInfo.fromJson({'slug': 'new-one', 'can_change': false, 'old_slug': 'old-one'});
    expect((i.slug, i.canChange, i.oldSlug), ('new-one', false, 'old-one'));
    expect(BookingSlugInfo.fromJson({'slug': 'a1', 'can_change': true}).canChange, isTrue);
    expect(BookingSlugInfo.fromJson(const {}).canChange, isFalse);
  });

  test('說明：小掌櫃寫了正職、兼職能問什麼；店家資料寫了訂位網址能改一次', () {
    final ai = searchFaq('小燈').map((f) => f.$2).join();
    expect(ai, contains('正職、兼職也能問小燈'));
    final store = searchFaq('訂位網址').map((f) => f.$2).join();
    expect(store, contains('只能改一次'));
    for (final pos in [false, true]) {
      expect(helpForAi(pos: pos).length, lessThan(9000), reason: '雲端最多收九千字（HELP_BUDGET，ops 0359）；pos=$pos');
    }
  });
}
