// 掌櫃客服第 3 輪（老闆 2026-12-15）：附照片、截圖、客服寫需求單——資料的部分（不用瀏覽器）。
// 畫面的部分在 test/support_3_screen_test.dart（要 --platform chrome）。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/data/platform_wish.dart';
import 'package:yincheng_ops/data/store_docs.dart';
import 'package:yincheng_ops/data/support_ticket.dart';

void main() {
  test('問客服的內容：兩家店跟以前一模一樣，只有客服才帶 tickets、images', () {
    final h = [('上一題', '上一個回答')];
    final plain = assistantRequestBody(storeId: 's', question: '營業額', history: h);
    expect(plain, {
      'store_id': 's',
      'question': '營業額',
      'history': [
        {'q': '上一題', 'a': '上一個回答'}
      ],
    });
    expect(plain.keys, ['store_id', 'question', 'history'], reason: '欄位順序也不變');
    final img = assistantImage('data:image/jpeg;base64,QUJD');
    expect(img, {'media_type': 'image/jpeg', 'data': 'QUJD'});
    final support = assistantRequestBody(
        storeId: 's',
        question: '這是什麼',
        history: const [],
        routes: const ['booking', 'shift'],
        help: '說明',
        screen: '營收',
        tickets: true,
        images: [img]);
    expect(support['tickets'], true);
    expect(support['images'], [
      {'media_type': 'image/jpeg', 'data': 'QUJD'}
    ]);
    expect(support['screen'], '營收');
    // 沒有附圖：不帶 images
    expect(assistantRequestBody(storeId: 's', question: 'q', history: const [], tickets: true).containsKey('images'), isFalse);
  });

  test('附圖：格式照 data URL 的開頭，帶給下一題只寫附了幾張', () {
    expect(assistantImage('data:image/png;base64,AA')['media_type'], 'image/png');
    expect(questionWithImageNote('這裡怎麼按', 2), '（附了 2 張圖片）這裡怎麼按');
    expect(questionWithImageNote('這裡怎麼按', 0), '這裡怎麼按');
  });

  test('雲端回需求單：讀成 DocAnswer.ticket；一般回答沒有', () {
    final a = assistantAnswerFromJson({
      'ok': true,
      'kind': 'ticket',
      'answer': '這個 App 現在做不到，我幫你寫了需求單。',
      'ticket': {'kind': 'bug', 'title': '  營收存不起來 ', 'body': '按儲存沒反應', 'screen': '營收'},
      'sources': [],
    })!;
    expect(a.answer, contains('需求單'));
    expect(a.ticket!.kind, 'bug');
    expect(a.ticket!.title, '營收存不起來');
    expect(a.ticket!.screen, '營收');
    final f = assistantAnswerFromJson({
      'ok': true,
      'kind': 'ticket',
      'answer': 'x',
      'ticket': {'kind': '奇怪', 'title': '長' * 80, 'body': 'b', 'screen': null},
    })!;
    expect(f.ticket!.kind, 'feature');
    expect(f.ticket!.title.length, supportTicketTitleMax, reason: '太長先截到 60 字，店家還能改');
    expect(f.ticket!.screen, isNull);
    final plain = assistantAnswerFromJson({'ok': true, 'answer': '好', 'sources': []})!;
    expect(plain.ticket, isNull);
    expect(assistantAnswerFromJson({'ok': false, 'error': '錯'}), isNull);
    final prop = assistantAnswerFromJson({
      'ok': true,
      'kind': 'booking',
      'answer': '改低消',
      'changes': [],
    })!;
    expect(prop.target, 'booking');
    expect(prop.ticket, isNull);
  });

  test('需求單送出前檢查、帶給下一題的寫法', () {
    expect(validateSupportTicket('', 'b'), ('請寫一個標題', null));
    expect(validateSupportTicket('t', '  '), (null, '請寫內容'));
    expect(validateSupportTicket('長' * 61, 'b').$1, '標題最多 60 個字');
    expect(validateSupportTicket('t', '長' * 1001).$2, '內容最多 1000 個字');
    expect(validateSupportTicket('t', 'b'), (null, null));
    expect(supportTicketHistoryNote('想要集點', true), '（寫了需求單：想要集點，已送出）');
    expect(supportTicketHistoryNote('想要集點', null), '（寫了需求單：想要集點，還沒送）');
    expect(supportTicketHistoryNote('想要集點', false), '（寫了需求單：想要集點，沒有送）');
  });

  test('許願單多了種類、分頁、從哪裡寫的；資料庫還沒更新時照舊', () {
    final old = PlatformWish.fromRow({'id': 'a', 'title': 't', 'body': 'b', 'status': 'new', 'created_at': '2026-12-15T01:00:00Z'});
    expect(old.kind, 'feature');
    expect(old.screen, isNull);
    expect(old.via, 'app');
    expect(old.isTicket, isFalse);
    expect(wishTicketTag(old), isNull);
    final t = PlatformWish.fromRow({
      'id': 'b',
      'title': 't',
      'body': 'b',
      'status': 'new',
      'created_at': '2026-12-15T01:00:00Z',
      'kind': 'bug',
      'screen': '營收',
      'via': 'assistant',
    });
    expect(t.isTicket, isTrue);
    expect(wishTicketTag(t), '需求單・問題');
    expect(t.screen, '營收');
    final f = PlatformWish.fromRow({
      'id': 'c',
      'title': 't',
      'body': 'b',
      'status': 'new',
      'created_at': '2026-12-15T01:00:00Z',
      'kind': null,
      'screen': '',
      'via': 'assistant',
    });
    expect(wishTicketTag(f), '需求單・功能');
    expect(f.screen, isNull);
    final admin = PlatformAdminWish.fromRow({
      'id': 'd',
      'title': 't',
      'body': 'b',
      'status': 'new',
      'created_at': '2026-12-15T01:00:00Z',
      'store_id': 's',
      'store_name': '示範酒吧',
      'kind': 'bug',
      'screen': '班表',
      'via': 'assistant',
    });
    expect(wishTicketTag(admin.wish), '需求單・問題');
    expect(admin.wish.screen, '班表');
  });

  test('示範版：送出的需求單出現在許願單清單、標成客服寫的；附圖回說明、說要回報才寫示範需求單', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'x');
    final id = await repo.createSupportTicket('yc', kind: 'bug', title: '班表存不起來', body: '按儲存沒反應', screen: '班表');
    await repo.notifyTicket('yc', id);
    final w = (await repo.platformWishes('yc')).first;
    expect(w.id, id);
    expect(w.isTicket, isTrue);
    expect(w.kind, 'bug');
    expect(w.screen, '班表');
    expect(() => repo.createSupportTicket('yc', kind: 'feature', title: '', body: 'b'), throwsA(isA<Exception>()));
    final a = await repo.askAssistant('yc', '這是什麼', const [], tickets: true, images: [assistantImage('data:image/jpeg;base64,QUJD')]);
    expect(a.ticket, isNull);
    expect(a.answer, contains('示範版不會讀圖'));
    final t = await repo.askAssistant('yc', '盤點按儲存一直轉圈圈，幫我回報', const [], tickets: true, screen: '進貨與庫存');
    expect(t.ticket?.kind, 'bug');
    expect(t.ticket?.screen, '進貨與庫存');
    final f = await repo.askAssistant('yc', '想要會員集點的功能', const [], tickets: true);
    expect(f.ticket?.kind, 'feature');
    final off = await repo.askAssistant('yc', '想要會員集點的功能', const []);
    expect(off.ticket, isNull, reason: '兩家店（沒帶 tickets）不寫需求單');
  });

  test('說明：客服可以附圖、寫需求單；沒有唸出來、麥克風', () {
    for (final pos in [false, true]) {
      final ai = helpForAi(pos: pos);
      expect(ai, contains('附照片、截圖'));
      expect(ai, contains('需求單'));
      expect(ai, contains('送出'));
      expect(ai.contains('唸出來') || ai.contains('麥克風'), isFalse);
      expect(ai.length, lessThan(9000), reason: '雲端最多收九千字（HELP_BUDGET，ops 0359）；pos=$pos');
    }
    expect(searchFaq('需求單').map((f) => f.$1), contains('想要的功能沒有、App 壞掉了，怎麼跟你們說？'));
  });
}
