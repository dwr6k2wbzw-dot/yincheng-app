// 說明（修改清單 #41）：每件事三步驟；搜尋
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/help_topics.dart';

void main() {
  test('每段三步；開店先用到的（訂位、營收、進貨）排前面（操作驗收 2026-12-22）', () {
    const same = ['記進貨', '排班', '打卡', '薪資', '盤點', '損益'];
    expect([for (final g in helpGuidesFor(pos: false)) g.title], ['線上訂位', '記營收', ...same]);
    expect([for (final g in helpGuidesFor(pos: true)) g.title], ['點單、收錢', '打烊、點現金', ...same],
        reason: '早餐店、飲料店沒有訂位，換成點單；營收自動記，只剩點現金');
    expect(helpFaqFor(pos: true).first.$1, '早餐店、飲料店怎麼點單、收錢？', reason: '點單的問題排前面');
    for (final g in helpGuides) {
      expect(g.steps.length, 3, reason: g.title);
    }
  });

  test('搜尋：標題、內容、別的說法都找得到；空白＝全部', () {
    expect(searchGuides('', community: true).length, helpGuides.length);
    expect(searchFaq('', community: true).length, helpFaq.length);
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
    expect(searchFaq('怎麼收錢').map((f) => f.$1), contains('早餐店、飲料店怎麼點單、收錢？'));
    // 常見問題原樣寫到、跟著做只是湊到的：常見問題放上面
    expect(helpFaqFirst('平日'), isTrue);
    expect(searchFaq('平日').first.$1, '營業時間、公休在哪裡改？');
    expect([helpFaqFirst('訂位'), helpFaqFirst(''), helpFaqFirst('外星人')], everyElement(isFalse));
    // 一題太長，搜什麼都先看到一大段字
    for (final (q, a) in helpFaq) {
      expect(a.length, lessThan(420), reason: q);
    }
  });

  test('早餐店、飲料店看點單的說明，不列訂位的；訂位的店反過來（老闆 2026-12-22）', () {
    List<String> faq(String q, bool pos) => [for (final f in searchFaq(q, pos: pos)) f.$1];
    expect(faq('打折', true), contains('怎麼打折、招待、員工餐？'));
    expect(faq('半糖', true), contains('中杯、大杯、甜度、冰塊怎麼設？'));
    expect(faq('常客', true), contains('熟客每次都點一樣的，怎麼存成老樣子？'));
    expect(faq('賣完', true).first, '珍珠、蛋餅賣完了怎麼標？');
    expect(searchGuides('手搖飲', pos: true).first.title, '點單、收錢');
    expect(faq('打折', false), isNot(contains('怎麼打折、招待、員工餐？')));
    expect(faq('訂位', true), isNot(contains('客人怎麼線上訂位？')));
    expect(searchGuides('訂位', pos: true).map((g) => g.title), isNot(contains('線上訂位')));
    // 兩邊都沒漏：每一題至少有一種店看得到
    for (final (q, _) in helpFaq) {
      expect(helpShows(q, pos: true, community: true) || helpShows(q, pos: false, community: true), isTrue, reason: q);
    }
    // 名單裡的標題真的有那一題（改了題目忘了改名單，另一種店就會看到）
    for (final t in ['點單、收錢', '怎麼打折、招待、員工餐？', '飲料的杯貼怎麼印？', '電話、LINE 預訂怎麼記？']) {
      expect(helpShows(t, pos: false), isFalse, reason: t);
    }
    final titles = {for (final g in helpGuides) g.title, for (final f in helpFaq) f.$1};
    expect(titles.where((t) => !helpShows(t, pos: false, community: true)).length, 32, reason: '點單的說明有幾篇，名單就要幾個');
    expect(titles.where((t) => !helpShows(t, pos: true, community: true)).length, 14);
  });

  test('店家會打的字都搜得到（測試報告 F-10：有 20 個字什麼都找不到）', () {
    for (final pos in [false, true]) {
      List<String> hit(String q) => [for (final g in searchGuides(q, pos: pos)) g.title, for (final f in searchFaq(q, pos: pos)) f.$1];
      for (final (q, want) in [
        ('離職', '員工離職了怎麼辦？'), ('報稅', '報稅、給會計師的資料在哪裡？'), ('會計師', '報稅、給會計師的資料在哪裡？'), ('發票', '可以開發票嗎？'),
        ('打平', '「打平」是什麼意思？'), ('鎖帳', '可以鎖帳嗎？怕舊的數字被改到'), ('電腦', '可以用電腦嗎？換手機要搬資料嗎？'),
        ('換手機', '可以用電腦嗎？換手機要搬資料嗎？'),
        ('預支', '先預支薪水給員工，發薪怎麼扣？'), ('借支', '先預支薪水給員工，發薪怎麼扣？'), ('結到幾號', '廠商每個月只結到 25 號，怎麼設？'),
        ('LINE Pay', '信用卡、LINE Pay 的手續費不一樣，怎麼設？'), ('叫冰塊', '提醒可以每週好幾天嗎？'), ('特休', '領時薪的人休特休，怎麼算錢？'),
        if (!pos) ...[('過敏', '客人對什麼過敏，怎麼記？'), ('定金', '客人先付的訂金（押金）怎麼記？')],
        if (pos) ...[
          ('拆帳', '一張單可以分開付嗎？'), ('交班', '早班、晚班怎麼各自點錢？'), ('換桌', '客人改時間來拿、換桌，怎麼改？'),
          ('掛單', '客人還在想，可以先幫下一位點嗎？'), ('外送費', '菜單上沒有的東西，怎麼點？'), ('第二家店', '開第二家店，菜單要重打一次嗎？'),
          ('桌況', '哪一桌還沒收錢，在哪裡看？'), ('併單', '哪一桌還沒收錢，在哪裡看？'), ('拍菜單', '菜單可以用拍的嗎？'),
        ], ('權限', '不想讓某個人看到營收，權限怎麼設？'), ('解約', '不想用了，怎麼解約？'),
        ('頂讓', '怎麼加一位老闆？店頂讓給別人怎麼辦？'), ('合夥', '怎麼加一位老闆？店頂讓給別人怎麼辦？'), ('店型', '店的類型選錯了，可以改嗎？'),
      ]) {
        expect(hit(q), contains(want), reason: 'pos=$pos $q');
      }
    }
    List<String> pos(String q) => [for (final f in searchFaq(q, pos: true)) f.$1];
    expect(pos('漲價'), contains('漲價了，怎麼一次改價錢？'));
    expect(pos('退款'), contains('點單怎麼退款？'));
    expect(pos('叫號'), contains('取餐叫號的螢幕怎麼開？'));
    expect(pos('套餐'), contains('套餐怎麼設？'));
    expect([for (final f in searchFaq('叫號', pos: false)) f.$1], isNot(contains('取餐叫號的螢幕怎麼開？')), reason: '沒有點單的店不用看到');
  });

  test('商圈的說明只給看得到商圈的人（老闆 2026-12-23）', () {
    expect(searchFaq('商圈'), isEmpty, reason: '看不到商圈入口的人，搜到也用不了');
    expect(searchGuides('商圈'), isEmpty);
    expect(helpForAi(pos: false), isNot(contains('商圈')));
    for (final pos in [true, false]) {
      expect(searchGuides('借人手', pos: pos, community: true).first.title, '掌燈商圈');
      expect([for (final f in searchFaq('商圈', pos: pos, community: true)) f.$1],
          containsAll(['商圈裡，別家店看得到我們店的什麼？', '商圈的貼文發錯了，怎麼改？', '商圈有人回我，手機會通知嗎？']));
      final ai = helpForAi(pos: pos, community: true);
      expect(ai, contains('【掌燈商圈】'));
      expect(ai.length, lessThan(9000), reason: '雲端最多收九千字（HELP_BUDGET，ops 0359 一起改）；pos=$pos');
    }
    final titles = {for (final g in helpGuides) g.title, for (final f in helpFaq) f.$1};
    expect(titles.where((t) => !helpShows(t)).length, 4, reason: '商圈的說明有幾篇，名單就要幾個');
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
