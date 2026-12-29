// 條款（tool/legal，2026-12-30 改版）：三份同一個版本、舊的全文留著連得到、「第幾條第幾款」沒有指錯、數字跟 App 一樣。
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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

  test('三份都是同一版：上面、最下面寫的都一樣', () {
    final version = RegExp(r'<p class="meta">版本 ([^<]+)</p>').firstMatch(_doc('terms.html'))![1]!;
    for (final d in docs) {
      final h = _doc('$d.html');
      expect(h, contains('<p class="meta">版本 $version</p>'), reason: d);
      expect(RegExp(r'<footer>.*?版本 ([^<]+)<br>').firstMatch(h)![1], version, reason: d);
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
    for (final s in ['已付的費用不退', '懲罰性違約金', '取高的', '不會給我們自己的店或別家店看', '生效後，老闆要在 App 按同意才能繼續使用']) {
      expect(t, contains(s), reason: s);
    }
    // App 沒有「公告」這個功能，條款只能答應寄 Email、公布在條款頁
    for (final d in docs) {
      expect(_doc('$d.html'), isNot(contains('公告')), reason: d);
    }
    // 跟程式做的一樣：刪除前 14 天、3 天寄信（ops 0293）、備份留 35 天（ops backup-saas.yml）
    for (final s in ['保留 90 天', '刪除前 14 天、3 天', '35 天']) {
      expect(t, contains(s), reason: s);
    }
  });
}
