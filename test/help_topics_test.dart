// 說明（修改清單 #41）：排班、打卡、薪資、盤點、損益各三步驟；搜尋
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/help_topics.dart';

void main() {
  test('五段各三步', () {
    expect([for (final g in helpGuides) g.title], ['排班', '打卡', '薪資', '盤點', '損益']);
    for (final g in helpGuides) {
      expect(g.steps.length, 3, reason: g.title);
    }
  });

  test('搜尋：標題、內容、別的說法都找得到；空白＝全部', () {
    expect(searchGuides('').length, helpGuides.length);
    expect(searchFaq('').length, helpFaq.length);
    expect([for (final g in searchGuides('薪水')) g.title], ['薪資']);
    expect([for (final g in searchGuides('平板')) g.title], ['打卡']);
    expect([for (final g in searchGuides('安全量')) g.title], ['盤點']);
    expect(searchFaq('忘記密碼').single.$1, '同事忘記密碼怎麼辦？');
  });

  test('多個字要全部出現；大小寫不分；找不到就是空的', () {
    expect([for (final g in searchGuides('班表 公布')) g.title], ['排班']);
    expect(searchFaq('line').isNotEmpty, isTrue);
    expect(searchGuides('外星人'), isEmpty);
    expect(searchFaq('外星人'), isEmpty);
  });

  test('說明裡不再叫人去「開店設定」（改成新手待辦）', () {
    for (final (q, a) in helpFaq) {
      expect('$q$a', isNot(contains('開店設定')));
    }
  });
}
