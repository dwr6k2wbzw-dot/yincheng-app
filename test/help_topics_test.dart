// 說明（修改清單 #41）：每件事三步驟；搜尋
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/help_topics.dart';

void main() {
  test('每段三步；開店先用到的（訂位、營收、進貨）排前面（操作驗收 2026-12-22）', () {
    expect([for (final g in helpGuides) g.title], ['線上訂位', '記營收', '記進貨', '排班', '打卡', '薪資', '盤點', '損益']);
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

  test('標題就有那個字的排前面；押金、收錢這種說法也找得到（操作驗收 2026-12-22）', () {
    expect(searchFaq('訂位').first.$1, '客人怎麼線上訂位？');
    expect(searchGuides('訂位').first.title, '線上訂位');
    expect(searchFaq('小燈').first.$1, contains('可以問什麼'));
    expect(searchFaq('小掌櫃').first.$1, contains('可以問什麼'), reason: '2026-12-22 改名：搜舊名字也找得到');
    expect(searchFaq('掌櫃').map((f) => f.$1), contains('掌櫃是不是改名了？'));
    expect(searchFaq('押金').map((f) => f.$1), contains(contains('訂金')));
    expect(searchFaq('怎麼收錢').map((f) => f.$1), contains('早餐店、小吃店怎麼點單、收錢？'));
    // 常見問題原樣寫到、跟著做只是湊到的：常見問題放上面
    expect(helpFaqFirst('平日'), isTrue);
    expect(searchFaq('平日').first.$1, '營業時間、公休在哪裡改？');
    expect([helpFaqFirst('訂位'), helpFaqFirst(''), helpFaqFirst('外星人')], everyElement(isFalse));
    // 一題太長，搜什麼都先看到一大段字
    for (final (q, a) in helpFaq) {
      expect(a.length, lessThan(420), reason: q);
    }
  });

  test('同一件事的不同說法也找得到（ChatGPT 報告 ZG-13）', () {
    expect([for (final f in searchFaq('邀請員工')) f.$1], contains('怎麼邀請同事？'));
    expect([for (final f in searchFaq('調班')) f.$1], contains('兩個人要換班怎麼辦？'));
    expect([for (final g in searchGuides('忘記打卡')) g.title], contains('打卡'));
    expect([for (final g in searchGuides('工資')) g.title], contains('薪資'));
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

  test('說明寫的按鈕名稱跟畫面一樣（第四份報告 Q22）', () {
    final all = [
      for (final g in helpGuides) ...[g.summary, for (final (a, b) in g.steps) '$a$b'],
      for (final (q, a) in helpFaq) '$q$a',
    ].join('\n');
    // 畫面上沒有這些入口了
    for (final stale in ['「班表與人事 → 員工」', '「班表與人事 → 出勤管理」', '「班表與人事 → 薪資」', '「新增支出」', '對應', '打卡・薪資・員工資料', '只用 App', '排不排班', '連結過去']) {
      expect(all, isNot(contains(stale)), reason: stale);
    }
    // 畫面上真正的名字
    for (final now in ['打卡・薪資', '「右上角 ⋯ → 員工」', '「填 ○ 月指休／可以上的日子」', '「重新自動排 ○ 月」', '「其他支出明細」按「新增」', '「加到班表」', '自動連好']) {
      expect(all, contains(now), reason: now);
    }
  });

  test('營業時間、公休、設定頁的常見問題找得到（老闆 2026-12-10：AI 答不出營業時間在哪裡改）', () {
    expect([for (final f in searchFaq('營業時間')) f.$1], contains('營業時間、公休在哪裡改？'));
    expect([for (final f in searchFaq('幾點開')) f.$1], contains('營業時間、公休在哪裡改？'));
    expect([for (final f in searchFaq('店休')) f.$1], contains('營業時間、公休在哪裡改？'));
    expect([for (final f in searchFaq('桌號')) f.$1], contains('桌號在哪裡設？'));
    expect([for (final f in searchFaq('供應商帳號')) f.$1], contains('廠商的電話、匯款帳號在哪裡填？'));
    expect([for (final f in searchFaq('費用')) f.$1], contains('月費多少？試用還剩幾天？怎麼加分店？'));
    expect([for (final f in searchFaq('備份')) f.$1], contains('資料可以匯出或備份嗎？'));
    final all = [for (final (q, a) in helpFaq) '$q$a'].join('\n');
    // 跟設定頁上的名字一樣
    for (final now in ['設定 → 營業時間與公休」', '設定 → 訂位設定」', '設定 → 訂位頁的樣子」', '設定 → 桌位」', '設定 → 廠商資料」', '設定 → 收款方式與營收分類」', '設定 → LINE」', '⋯ → 方案與付款」', '⋯ → 匯出資料」']) {
      expect(all, contains(now), reason: now);
    }
  });
}
