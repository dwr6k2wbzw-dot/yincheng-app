// 掌櫃客服第 1 輪 B（老闆 2026-12-15）：開場四個問題照分頁排、說明補「為什麼畫面會這樣」
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/assistant.dart';
import 'package:yincheng_ops/data/help_topics.dart';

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
      expect(q.any((x) => x.contains('包場')), isFalse, reason: '店長不能改訂位設定');
    }
  });

  test('說明有「為什麼畫面會這樣」的常見問題，搜得到，也送給客服', () {
    expect(searchFaq('修改今天的營收').map((f) => f.$1), contains('為什麼營收頁的按鈕變成「修改今天的營收」？'));
    expect(searchFaq('人事').map((f) => f.$1), contains('總覽「本月損益」的人事是怎麼算的？'));
    expect(searchFaq('待匯款 房租').map((f) => f.$1), contains('為什麼待匯款看不到某個月的房租？'));
    expect(searchFaq('客服').map((f) => f.$1), contains('右上角的「小掌櫃」（AI 客服）可以問什麼？'));
    final ai = helpForAi();
    expect(ai, contains('修改今天的營收'));
    expect(ai.length, lessThan(8000), reason: '雲端最多收八千字（HELP_BUDGET）');
  });
}
