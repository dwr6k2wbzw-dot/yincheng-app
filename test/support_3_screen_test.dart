// 掌櫃客服第 3 輪（老闆 2026-12-15）：公版客服拿掉唸出來、麥克風，可以附照片、截圖，客服寫的需求單按「送出」才寄；
// 兩家店的 AI 助理照舊。資料的部分在 test/support_3_test.dart。
// App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/support_3_screen_test.dart
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/store_docs.dart';
import 'package:yincheng_ops/data/support_ticket.dart';
import 'package:yincheng_ops/screens/platform_wishes_screen.dart';
import 'package:yincheng_ops/screens/store_doc_ask_screen.dart';
import 'package:yincheng_ops/theme.dart';

/// 1×1 的 PNG（縮圖畫得出來就好）
const _png = 'data:image/png;base64,'
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

class _Ask {
  _Ask(this.question, this.history, this.tickets, this.images);
  final String question;
  final List<(String, String)> history;
  final bool tickets;
  final List<Map<String, String>> images;
}

class _Repo extends DemoRepository {
  final asks = <_Ask>[];
  final tickets = <String>[];
  final notified = <String>[];
  Object? ticketError;
  Completer<void>? hold; // 有給就等它，才算存好

  @override
  Future<DocAnswer> askAssistant(String storeId, String question, List<(String, String)> history,
      {List<String> routes = const [],
      String? help,
      String? screen,
      bool tickets = false,
      List<Map<String, String>> images = const [],
      String? docId}) async {
    asks.add(_Ask(question, history, tickets, images));
    if (question.contains('集點')) {
      return DocAnswer('App 現在沒有集點，我幫你寫了一張需求單，看過按「送出」。', const [],
          ticket: const SupportTicket(kind: 'feature', title: '想要會員集點', body: '客人消費一次蓋一點', screen: '營收'));
    }
    return DocAnswer('好的', const []);
  }

  @override
  Future<String> createSupportTicket(String storeId,
      {required String kind, required String title, required String body, String? screen}) async {
    if (ticketError != null) throw ticketError!;
    if (hold != null) await hold!.future;
    tickets.add('$kind|$title|$body|$screen');
    return super.createSupportTicket(storeId, kind: kind, title: title, body: body, screen: screen);
  }

  @override
  Future<void> notifyTicket(String storeId, String ticketId) async => notified.add(ticketId);
}

Future<_Repo> _open(WidgetTester tester, {bool saas = true, double width = 390}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = Size(width * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = _Repo();
  await tester.runAsync(() => repo.signIn('owner@demo', 'x'));
  final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: StoreDocAskScreen(
              membership: m, assistant: true, saas: saas, screen: '營收', pickImage: () async => _png))));
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _say(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).last, text);
  await tester.tap(find.byTooltip('送出'));
  await tester.pump();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('掌櫃客服：沒有唸出來、麥克風，有「附照片、截圖」', (tester) async {
    final repo = await _open(tester);
    expect(find.textContaining('唸出來'), findsNothing);
    expect(find.byTooltip('唸出來：關'), findsNothing);
    expect(find.byTooltip('用說的'), findsNothing);
    expect(find.byTooltip('附照片、截圖'), findsOneWidget);
    expect(find.text('打字問，或附照片、截圖'), findsOneWidget);
    expect(find.textContaining('麥克風'), findsNothing);
    await _say(tester, '今天營業額');
    expect(find.byTooltip('唸出來'), findsNothing, reason: '每則回答也沒有唸出來');
    expect(repo.asks.single.tickets, isTrue);
    expect(repo.asks.single.images, isEmpty);
  });

  testWidgets('兩家店：唸出來照舊，沒有附圖，不帶 tickets', (tester) async {
    final repo = await _open(tester, saas: false);
    expect(find.byTooltip('唸出來：關'), findsOneWidget);
    expect(find.byTooltip('附照片、截圖'), findsNothing);
    expect(find.text('打字問（也可以用鍵盤上的麥克風）'), findsOneWidget);
    await _say(tester, '今天營業額');
    expect(find.byTooltip('唸出來'), findsOneWidget);
    expect(repo.asks.single.tickets, isFalse);
    expect(repo.asks.single.images, isEmpty);
  });

  testWidgets('兩家店（寬螢幕）：右上角照舊寫「唸出來」', (tester) async {
    await _open(tester, saas: false, width: 800);
    expect(find.text('唸出來'), findsOneWidget);
  });

  testWidgets('附圖：最多 3 張、可以拿掉、只附圖也能送；送出後清掉，下一題不再送圖', (tester) async {
    final repo = await _open(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const Key('support-add-image')));
      await tester.pumpAndSettle();
    }
    expect(find.text('有附圖片的問題，每問一次算一次 AI 次數'), findsOneWidget);
    expect(find.byKey(const Key('support-image-remove-2')), findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(const Key('support-add-image'))).onPressed, isNull,
        reason: '三張了不能再加');
    await tester.tap(find.byKey(const Key('support-image-remove-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('support-image-remove-2')), findsNothing);

    await tester.tap(find.byTooltip('送出'));
    await tester.pump();
    await tester.pumpAndSettle();
    final a = repo.asks.single;
    expect(a.images.length, 2);
    expect(a.images.first['media_type'], 'image/png');
    expect(a.images.first['data'], isNot(startsWith('data:')));
    expect(a.question, imageOnlyQuestion);
    expect(find.text('有附圖片的問題，每問一次算一次 AI 次數'), findsNothing, reason: '送出後清掉');
    expect(find.byType(Image), findsNWidgets(2), reason: '自己那一則顯示縮圖');

    await _say(tester, '那這個呢');
    final b = repo.asks.last;
    expect(b.images, isEmpty);
    expect(b.history.single.$1, '（附了 2 張圖片）');
  });

  testWidgets('需求單：可以改種類、標題，按送出才寄、通知平台，之後看得到送過的', (tester) async {
    final repo = await _open(tester);
    await _say(tester, '可以集點嗎');
    expect(find.text('需求單'), findsOneWidget);
    expect(tester.widget<ChoiceChip>(find.byKey(const Key('ticket-kind-feature'))).selected, isTrue);
    expect(repo.tickets, isEmpty, reason: '還沒按送出');

    await tester.tap(find.byKey(const Key('ticket-kind-bug')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('ticket-title')), '集點卡');
    await tester.ensureVisible(find.byKey(const Key('ticket-send')));
    await tester.tap(find.byKey(const Key('ticket-send')));
    await tester.pumpAndSettle();
    expect(repo.tickets, ['bug|集點卡|客人消費一次蓋一點|營收']);
    expect(repo.notified.length, 1);
    expect(find.text('已送出，我們回覆後你會收到通知'), findsOneWidget);

    // 下一題的對話紀錄帶著需求單、送了沒
    await _say(tester, '謝謝');
    expect(repo.asks.last.history.last.$2, contains('（寫了需求單：集點卡，已送出）'));

    await tester.ensureVisible(find.byKey(const Key('ticket-list')));
    await tester.tap(find.byKey(const Key('ticket-list')));
    await tester.pumpAndSettle();
    expect(find.byType(PlatformWishesScreen), findsOneWidget);
    expect(find.text('需求單・問題'), findsOneWidget);
    expect(find.text('營收'), findsOneWidget);
  });

  testWidgets('需求單：標題空白寫在欄位下面；資料庫擋下來用提示條說，卡片還能再送', (tester) async {
    final repo = await _open(tester);
    await _say(tester, '可以集點嗎');
    await tester.enterText(find.byKey(const Key('ticket-title')), ' ');
    await tester.ensureVisible(find.byKey(const Key('ticket-send')));
    await tester.tap(find.byKey(const Key('ticket-send')));
    await tester.pumpAndSettle();
    expect(find.text('請寫一個標題'), findsOneWidget);
    expect(repo.tickets, isEmpty);

    await tester.enterText(find.byKey(const Key('ticket-title')), '集點');
    repo.ticketError = Exception('message: 這個月的需求單已經送滿 20 張，下個月再送,');
    await tester.tap(find.byKey(const Key('ticket-send')));
    await tester.pumpAndSettle();
    expect(find.text('這個月的需求單已經送滿 20 張，下個月再送'), findsOneWidget);
    expect(find.byKey(const Key('ticket-send')), findsOneWidget);
    expect(repo.notified, isEmpty);
  });

  testWidgets('需求單：問了新的問題，還沒決定的需求單照樣可以送；按「不用送」就收起來', (tester) async {
    final repo = await _open(tester);
    await _say(tester, '可以集點嗎');
    await _say(tester, '還有別的嗎');
    expect(repo.asks.last.history.last.$2, contains('（寫了需求單：想要會員集點，還沒送）'));
    await tester.ensureVisible(find.byKey(const Key('ticket-skip')));
    await tester.tap(find.byKey(const Key('ticket-skip')));
    await tester.pumpAndSettle();
    expect(find.text('沒有送出'), findsOneWidget);
    expect(repo.tickets, isEmpty);
  });

  testWidgets('需求單：按送出後馬上離開這頁，存好照樣通知平台', (tester) async {
    final repo = await _open(tester);
    await _say(tester, '可以集點嗎');
    repo.hold = Completer<void>();
    await tester.ensureVisible(find.byKey(const Key('ticket-send')));
    await tester.tap(find.byKey(const Key('ticket-send')));
    await tester.pump();
    await tester.pumpWidget(AppScope(state: AppState(repo), child: const MaterialApp(home: SizedBox())));
    repo.hold!.complete();
    await tester.pumpAndSettle();
    expect(repo.tickets.length, 1);
    expect(repo.notified.length, 1);
    expect(tester.takeException(), isNull);
  });
}
