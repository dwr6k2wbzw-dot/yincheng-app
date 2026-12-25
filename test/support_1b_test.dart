// 掌櫃客服第 1 輪 B（老闆 2026-12-15）：開場四個問題照分頁排、說明補「為什麼畫面會這樣」
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/assistant.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/data/models.dart';

void main() {
  test('老闆：一律四個問題，跟目前分頁有關的排第一、不重複', () {
    for (final s in [null, '總覽', '營收', '帳務', '進貨與庫存', '訂位', '班表', '不認得的']) {
      final q = supportQuestions(screen: s, owner: true);
      expect(q.length, 4, reason: '$s');
      expect(q.toSet().length, 4, reason: '$s');
    }
    expect(supportQuestions(owner: true).first, '這個月人事怎麼算的？');
    expect(supportQuestions(screen: '總覽', owner: true).first, '這個月賺多少？跟上個月比起來如何？');
    expect(supportQuestions(screen: '營收', owner: true).first, '為什麼按鈕變成「修改今天的營收」？');
    expect(supportQuestions(screen: '帳務', owner: true).first, '這個月人事怎麼算的？');
    expect(supportQuestions(screen: '訂位', owner: true).first, '這週六包場，不開放線上訂位');
    expect(supportQuestions(screen: '班表', owner: true).first, '週五週六要 5 個人');
  });

  test('店長：看不到損益、人事、支出，開場問題也不放', () {
    for (final s in [null, '總覽', '營收', '帳務', '進貨與庫存', '訂位', '班表']) {
      final q = supportQuestions(screen: s, owner: false);
      expect(q.length, 4, reason: '$s');
      expect(q.any((x) => x.contains('人事') || x.contains('賺') || x.contains('電費')), isFalse, reason: '$s');
      expect(q.any((x) => x.contains('包場')), s == '訂位', reason: '訂位那一頁：店長也能用講的改訂位設定（ops 0374）');
    }
  });

  test('早餐店、飲料店：開場問題換成點單的，沒有訂位（老闆 2026-12-22）', () {
    for (final r in [null, Role.staff, Role.parttime]) {
      for (final isNew in [false, true]) {
        final q = supportQuestions(screen: '點單', owner: r == null, isNew: isNew, role: r, pos: true);
        expect(q.length, 4, reason: '$r $isNew');
        expect(q.toSet().length, 4);
        expect(q.any((x) => x.contains('訂位')), isFalse, reason: '$q');
        expect(q.any((x) => x.contains('點單') || x.contains('打折')), isTrue, reason: '$q');
      }
    }
  });

  test('說明有「為什麼畫面會這樣」的常見問題，搜得到，也送給客服', () {
    expect(searchFaq('修改今天的營收').map((f) => f.$1), contains('為什麼營收頁的按鈕變成「修改今天的營收」？'));
    expect(searchFaq('人事').map((f) => f.$1), contains('總覽「本月損益」的人事是怎麼算的？'));
    expect(searchFaq('待匯款 租金').map((f) => f.$1), contains('為什麼待匯款看不到某個月的租金？'));
    expect(searchFaq('客服').map((f) => f.$1), contains('右上角的「小燈」（AI 客服）可以問什麼？'));
    // 只送這種店用得到的：訂位的店、點單的店各一份，兩份都要塞得下
    for (final pos in [false, true]) {
      final ai = helpForAi(pos: pos);
      expect(ai, contains(pos ? '打烊點現金' : '修改今天的營收'), reason: '點單的店營收自動記，那顆按鈕是打烊點現金');
      expect(ai.length, lessThan(9000), reason: '雲端最多收九千字（HELP_BUDGET，ops 0359）；pos=$pos');
      expect(ai.contains('怎麼打折、招待'), pos);
      expect(ai.contains('客人怎麼線上訂位'), !pos);
    }
    expect(helpForAi(), contains('【點單、收錢】（早餐店、飲料店）'), reason: '接到外面的 AI 是整份，寫清楚哪種店');
  });
}
