// 條款（tool/legal）跟 App 寫的是同一套（2026-12-30 改版，老闆 2026-12-29 說「動手」）：
// 版本對得上、舊的全文留著、「第幾條第幾款」沒有指錯、數字跟 App 一樣、付款信和官網不再講「不綁約」。
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/data/subscription.dart';

String _doc(String name) => File('tool/legal/$name').readAsStringSync();

/// 每一條有幾款（那一條最外層的 <ol> 有幾個 <li>）
Map<int, int> _clauses(String html) {
  final out = <int, int>{};
  final parts = html.split('<h2');
  for (final p in parts.skip(1)) {
    final no = int.parse(RegExp(r'<small>(\d+)</small>').firstMatch(p)![1]!);
    var depth = 0, n = 0, inOl = false;
    for (final m in RegExp(r'<(/?)(ol|ul|li)[ >]').allMatches(p)) {
      if (m[2] == 'li') {
        if (m[1]!.isEmpty && depth == 1 && inOl) n++;
      } else if (m[1]!.isEmpty) {
        if (++depth == 1) inOl = m[2] == 'ol';
      } else {
        depth--;
      }
    }
    out[no] = n;
  }
  return out;
}

void main() {
  const docs = ['terms', 'privacy', 'dpa'];
  const files = {'服務條款': 'terms', '隱私權政策': 'privacy', '資料處理約定': 'dpa', '商圈使用規範': 'community'};

  test('三份都是同一版，跟 App 的 legalVersion 一樣', () {
    for (final d in docs) {
      final h = _doc('$d.html');
      expect(h, contains('<p class="meta">版本 $legalVersion</p>'), reason: d);
      expect(RegExp(r'<footer>.*?版本 ([^<]+)<br>').firstMatch(h)![1], legalVersion, reason: d);
    }
  });

  test('以前的版本全文留著：新版連得到、寫明是舊的、舊的互相連', () {
    for (final d in files.values) {
      final old = RegExp(r'以前的版本：<a href="([^"]+)"').firstMatch(_doc('$d.html'))![1]!;
      final h = _doc(old);
      expect(h, contains('這是以前的版本'), reason: old);
      expect(h, contains('<a href="$d.html">看現在的版本</a>'), reason: old);
      final links = RegExp(r'href="([a-z_0-9-]+\.html)"').allMatches(h).map((m) => m[1]!).toList();
      expect(links.where((x) => !x.contains('_')), ['$d.html'], reason: '$old：除了「看現在的版本」，都連舊的那一套');
      for (final l in links) {
        expect(File('tool/legal/$l').existsSync(), isTrue, reason: '$old → $l');
      }
    }
  });

  test('「第幾條第幾款」都找得到', () {
    final count = {for (final d in files.values) d: _clauses(_doc('$d.html'))};
    expect(count['terms']![6], 8, reason: '算款數的方法對不對：第 6 條現在有 8 款');
    for (final d in files.values) {
      final text = _doc('$d.html').replaceAll(RegExp(r'<[^>]+>'), '');
      for (final m in RegExp(r'(服務條款|隱私權政策|資料處理約定|商圈使用規範)?第 ([\d、]+) 條(?:第 ([\d、]+) 款)?').allMatches(text)) {
        // 個人資料保護法第 4 條這類法律的條號不管
        if (m[1] == null && RegExp(r'(法|細則)$').hasMatch(text.substring(0, m.start))) continue;
        final target = count[files[m[1]] ?? d]!;
        for (final a in m[2]!.split('、').map(int.parse)) {
          expect(target, contains(a), reason: '$d：${m[0]}');
          for (final k in m[3]?.split('、').map(int.parse) ?? const <int>[]) {
            expect(k, lessThanOrEqualTo(target[a]!), reason: '$d：${m[0]}');
          }
        }
      }
    }
  });

  test('數字跟 App 一樣；該講清楚的都在', () {
    final t = _doc('terms.html');
    expect(t, contains('每個月共用 $aiMonthLimitDefault 次'));
    expect(t, contains('試用 60 天'));
    expect(signupOfferText, contains('60 天'));
    for (final s in ['已付的費用不退', '懲罰性違約金', '取高的', '不會給我們自己的店或別家店看', '照原本的條款用到付到的那一天']) {
      expect(t, contains(s), reason: s);
    }
    // 跟程式做的一樣：刪除前 14 天、3 天寄信（ops 0293）、備份留 35 天（ops backup-saas.yml）
    for (final s in ['保留 90 天', '刪除前 14 天、3 天', '35 天']) {
      expect(t, contains(s), reason: s);
    }
  });

  test('付款信最後一句：看過哪一版、提前不用不退', () {
    final mail = planMailBody(const SubscriptionStatus(managed: true));
    expect(mail, contains('$legalVersion 版的服務條款'));
    expect(mail, contains('已付的費用不退'));
  });

  test('已付的不退，就不能再說「不綁約」', () {
    for (final s in [
      File('tool/seo/zhanggui.html').readAsStringSync(),
      File('lib/screens/plan_screen.dart').readAsStringSync(),
      signupOfferText,
      helpForAi(),
    ]) {
      expect(s, isNot(contains('綁約')));
    }
  });

  group('條款改版：不同意也能先用（條款第 14 條）', () {
    const now = [
      TermsDoc(doc: 'terms', version: legalVersion, title: '服務條款', url: 'x'),
      TermsDoc(doc: 'privacy', version: legalVersion, title: '隱私權政策', url: 'x'),
    ];
    final at = DateTime(2027, 1, 5, 20);

    test('第一次用的不能先略過', () {
      expect(termsCanWait(now), isTrue);
      expect(termsCanWait(const []), isFalse);
      expect(termsCanWait([...now, const TermsDoc(doc: 'dpa', version: legalVersion, title: '資料處理約定', url: 'x', first: true)]), isFalse);
    });

    test('同一版 7 天內不再問；過了 7 天、換了版本、多一份，再問一次', () {
      final note = termsWaitNote(now, at);
      expect(termsWaiting(note, now, at.add(const Duration(days: 6, hours: 23))), isTrue);
      expect(termsWaiting(note, now, at.add(const Duration(days: 7))), isFalse);
      expect(termsWaiting(note, now, at.subtract(const Duration(days: 1))), isFalse, reason: '手機的日期往回調過');
      expect(termsWaiting(note, [now.first], at), isFalse);
      expect(termsWaiting(note, const [TermsDoc(doc: 'terms', version: '2027-06-01', title: '服務條款', url: 'x')], at), isFalse);
      for (final bad in [null, '', '|', 'terms@x', 'terms@x|abc']) {
        expect(termsWaiting(bad, now, at), isFalse, reason: '$bad');
      }
    });

    test('這次改了什麼：老闆、員工各看各的；不是這一版的不列', () {
      expect(legalNewsFor(now), legalNews.owner);
      expect(legalNewsFor([now.last]), legalNews.staff);
      expect(legalNewsFor(const [TermsDoc(doc: 'terms', version: '2027-06-01', title: '服務條款', url: 'x')]), isEmpty);
    });
  });
}
