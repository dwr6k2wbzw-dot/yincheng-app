// 掌燈的價錢（老闆 2026-12-28）：第一家店 一個月 990、三個月 2,640、一年 9,900；每多一家分店每月 690，付幾個月乘幾、不打折；都含稅。
// 同一組數字寫在好幾個地方（App、說明、條款、官網、平台後台），這裡一個一個對，漏改一個就不過
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/data/subscription.dart';

void main() {
  List<(String, int, int)> rows(int stores) => [
        for (final c in planChoices(SubscriptionStatus(managed: true, storeCount: stores))) (c.label, c.total, c.save)
      ];

  test('一家店、兩家店、五家店', () {
    expect(rows(1), [('一個月', 990, 0), ('三個月', 2640, 330), ('一年', 9900, 1980)]);
    expect(rows(2), [('一個月', 1680, 0), ('三個月', 4710, 330), ('一年', 18180, 1980)]);
    expect(rows(5), [('一個月', 3750, 0), ('三個月', 10920, 330), ('一年', 43020, 1980)]);
    expect(rows(0), rows(1), reason: '店數還沒讀到，當成一家');
  });

  test('一個月的價錢照資料庫回的', () {
    const s = SubscriptionStatus(managed: true, storeCount: 2, priceFirst: 1000, priceExtra: 700);
    expect([for (final c in planChoices(s)) c.total], [1700, 2640 + 2100, 9900 + 8400]);
    expect(planChoices(s)[1].save, 3000 - 2640);
  });

  group('每個地方寫的都一樣', () {
    String n(int v) => v.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
    final first = [for (final p in planFirst.values) n(p)];
    String file(String p) => File(p).readAsStringSync();

    test('登入頁、App 說明', () {
      final faq = helpForAi(community: false);
      for (final p in [...first, n(planExtraMonthly)]) {
        expect(signupOfferText, contains('\$$p'));
        expect(faq, contains(p));
      }
    });

    test('服務條款：三種價錢、分店付三個月和一年各多少', () {
      final t = file('tool/legal/terms.html');
      for (final p in [...first, n(planExtraMonthly), n(planExtraMonthly * 3), n(planExtraMonthly * 12)]) {
        expect(t, contains('$p 元'));
      }
    });

    test('官網：價目那一間、省多少、給搜尋引擎的價錢', () {
      final h = file('tool/seo/zhanggui.html');
      for (final MapEntry(key: m, value: p) in planFirst.entries) {
        expect(h, contains('<dd>${n(p)}</dd>'));
        expect(h, contains('"price":"$p"'));
        if (m > 1) expect(h, contains('<i>省 ${n(planFirst[1]! * m - p)}</i>'));
      }
      expect(h, contains('分店每月 $planExtraMonthly'));
    });

    test('平台後台', () {
      final a = file('tool/seo/zg-admin.html');
      expect(a, contains('var PLAN = { 1: ${planFirst[1]}, 3: ${planFirst[3]}, 12: ${planFirst[12]} }, BRANCH = $planExtraMonthly;'));
    });
  });
}
