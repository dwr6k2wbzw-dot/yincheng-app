// 掌櫃商圈畫面（假的雲端）：第 1 階段（ops 0306）加入、本店名片、授權店長、退出；
// 第 2 階段（ops 0310）動態、發文、私訊邀請、對話、檢舉、未讀
// App 會載入網頁專用的程式，要用瀏覽器跑（pr-check 的 chrome 那一行）
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/community.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/community_screen.dart';
import 'package:yincheng_ops/theme.dart';

/// 假的商圈雲端：記住呼叫，狀態照呼叫改
class _FakeApi extends CommunityApi {
  _FakeApi(this.s);
  CommunityStatus s;
  final calls = <String>[];

  CommunityStatus _joined(String name, String area, String kind, String? intro) => CommunityStatus(
      available: true,
      role: s.role,
      joined: true,
      card: CommunityCard(name: name, area: area, kind: kind, intro: intro),
      storeName: s.storeName,
      rulesVersion: s.rulesVersion,
      managers: s.managers);

  @override
  Future<CommunityStatus> status(String storeId) async => s;

  @override
  Future<void> join(String storeId,
      {required String name, required String area, required String kind, String? intro, required String rulesVersion}) async {
    calls.add('join $name/$area/$kind/${intro ?? '-'}/$rulesVersion');
    s = _joined(name, area, kind, intro);
  }

  @override
  Future<void> saveCard(String storeId, {required String name, required String area, required String kind, String? intro}) async {
    calls.add('save $name/$area/$kind');
    s = _joined(name, area, kind, intro);
  }

  @override
  Future<void> acceptRules(String storeId, String rulesVersion) async {
    calls.add('accept $rulesVersion');
    s = CommunityStatus(
        available: true,
        role: s.role,
        joined: true,
        card: s.card,
        storeName: s.storeName,
        rulesVersion: s.rulesVersion,
        managers: s.managers,
        pushAvailable: s.pushAvailable,
        pushOn: s.pushOn);
  }

  @override
  Future<void> setPush(bool on) async {
    calls.add('push $on');
    s = CommunityStatus(
        available: true,
        role: s.role,
        joined: s.joined,
        card: s.card,
        storeName: s.storeName,
        rulesVersion: s.rulesVersion,
        rulesOk: s.rulesOk,
        managers: s.managers,
        pushAvailable: s.pushAvailable,
        pushOn: on);
  }

  @override
  Future<void> leave(String storeId) async {
    calls.add('leave');
    s = CommunityStatus(available: true, role: 'owner', storeName: s.storeName, rulesVersion: s.rulesVersion);
  }

  // ---- 第 2 階段 ----
  List<CommunityPost> posts = [];
  List<CommunityThread> threads = [];
  Map<String, List<CommunityMessage>> msgs = {};
  int? msgPage; // 有設就分頁：每頁幾則
  int msgReads = 0;
  int failCreate = 0;

  @override
  Future<CommunityFeedPage> feed(String storeId, {String? category, DateTime? before, bool mine = false}) async {
    calls.add('feed ${category ?? 'all'}${mine ? ' mine' : ''}');
    return CommunityFeedPage([
      for (final p in posts)
        if ((category == null || p.category == category) && (!mine || p.mine)) p
    ], false);
  }

  @override
  Future<CommunityPost> post(String storeId, String postId) async => posts.firstWhere((p) => p.id == postId);

  @override
  Future<CommunityPost> createPost(String storeId,
      {required String category, required String title, required String body, required String clientId}) async {
    calls.add('create $category/$title/$body/$clientId');
    if (failCreate > 0) {
      failCreate--;
      throw Exception('message: 網路斷了');
    }
    final p = CommunityPost(
        id: 'p${posts.length + 1}',
        category: category,
        title: title,
        body: body,
        status: 'open',
        createdAt: DateTime.now(),
        mine: true,
        store: const CommunityStoreRef(cid: 'me', name: '示範酒吧', area: '台北市大同區', kind: 'bar'));
    posts = [p, ...posts];
    return p;
  }

  @override
  Future<CommunityPost> solvePost(String storeId, String postId, bool solved) async {
    calls.add('solve $postId $solved');
    posts = [for (final p in posts) p.id == postId ? p.copyWith(status: solved ? 'solved' : 'open') : p];
    return posts.firstWhere((p) => p.id == postId);
  }

  @override
  Future<CommunityComment> addComment(String storeId, String postId, String body, String clientId) async {
    calls.add('comment $postId $body');
    final c = CommunityComment(
        id: 'c1', body: body, createdAt: DateTime.now(), mine: true, store: const CommunityStoreRef(cid: 'me', name: '示範酒吧'));
    posts = [
      for (final p in posts) p.id == postId ? p.copyWith(comments: p.comments + 1, commentList: [...p.commentList, c]) : p
    ];
    return c;
  }

  @override
  Future<CommunityThread> invite(String storeId, String cid, String body, String clientId, {String? postId}) async {
    calls.add('invite $cid $body ${postId ?? '-'}');
    final t = CommunityThread(
        id: 't-new', state: 'invited_out', partner: _partner, lastMessageAt: DateTime.now(), lastBody: body, lastMine: true);
    threads = [t, ...threads];
    msgs['t-new'] = [CommunityMessage(id: 1, body: body, createdAt: DateTime.now(), mine: true)];
    return t;
  }

  @override
  Future<CommunityThread> answerInvite(String storeId, String threadId, bool accept) async {
    calls.add('answer $threadId $accept');
    threads = [
      for (final t in threads)
        t.id == threadId
            ? CommunityThread(id: t.id, state: accept ? 'accepted' : 'declined', partner: t.partner, lastMessageAt: t.lastMessageAt)
            : t,
    ];
    return threads.firstWhere((t) => t.id == threadId);
  }

  @override
  Future<List<CommunityThread>> inbox(String storeId) async => threads;

  @override
  Future<CommunityConversation> messages(String storeId, String threadId, {int? before}) async {
    msgReads++;
    if (before != null) calls.add('older $threadId $before');
    final all = [
      for (final m in msgs[threadId] ?? const <CommunityMessage>[])
        if (before == null || m.id < before) m
    ];
    final n = msgPage;
    final page = (n == null || all.length <= n) ? all : all.sublist(all.length - n);
    return CommunityConversation(threads.firstWhere((t) => t.id == threadId), page, page.length < all.length);
  }

  @override
  Future<CommunityMessage> send(String storeId, String threadId, String body, String clientId) async {
    calls.add('send $threadId $body');
    final m = CommunityMessage(id: 99, body: body, createdAt: DateTime.now(), mine: true);
    msgs[threadId] = [...?msgs[threadId], m];
    return m;
  }

  @override
  Future<void> report(String storeId, {required String kind, required String id, required String reason, String? note}) async {
    calls.add('report $kind $id $reason');
  }

  @override
  Future<void> block(String storeId, String cid, bool on) async => calls.add('block $cid $on');

  @override
  Future<List<CommunityBlocked>> blocks(String storeId) async => const [];

  @override
  Future<void> setDelegate(String storeId, String userId, bool on) async {
    calls.add('delegate $userId $on');
    s = CommunityStatus(
        available: true,
        role: s.role,
        joined: s.joined,
        card: s.card,
        storeName: s.storeName,
        rulesVersion: s.rulesVersion,
        managers: [for (final m in s.managers) m.userId == userId ? m.copyWith(on: on) : m]);
  }
}

const _partner = CommunityStoreRef(cid: 'mumian', name: '木棉小館', area: '台北市中山區', kind: 'restaurant');

final _m = Membership(storeId: 'a', storeName: '示範酒吧', role: Role.owner, displayName: '老闆');

Future<void> _open(WidgetTester t, _FakeApi api) async {
  t.view.physicalSize = const Size(1200, 2000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AppScope(
    state: AppState(DemoRepository()),
    child: MaterialApp(theme: buildTheme(StorePalette.gold), home: CommunityScreen(membership: _m, api: api)),
  ));
  await t.pumpAndSettle();
}

void main() {
  group('畫面', () {
    testWidgets('沒開放：只說還沒開放，沒有表單', (t) async {
      await _open(t, _FakeApi(CommunityStatus.hidden));
      expect(find.text('商圈還沒對這家店開放'), findsOneWidget);
      expect(find.byKey(const Key('community-join')), findsNothing);
    });

    testWidgets('被授權的店長：老闆還沒加入就只看到說明', (t) async {
      await _open(t, _FakeApi(const CommunityStatus(available: true, role: 'delegate', storeName: '示範酒吧', rulesVersion: 'v1')));
      expect(find.text('老闆還沒加入商圈'), findsOneWidget);
      expect(find.byKey(const Key('community-join')), findsNothing);
    });

    testWidgets('老闆加入：要同意規則、擋電話，加入後看到本店名片', (t) async {
      final api = _FakeApi(const CommunityStatus(
          available: true,
          role: 'owner',
          storeName: '示範酒吧',
          rulesVersion: 'v1',
          managers: [CommunityManager(userId: 'u1', name: '店長小美', on: false)]));
      await _open(t, api);
      expect(find.widgetWithText(TextField, '示範酒吧'), findsOneWidget, reason: '店名先帶入');

      await t.enterText(find.byKey(const Key('community-area')), '台北市大同區');
      await t.enterText(find.byKey(const Key('community-intro')), '訂位打 0225551234');
      await t.tap(find.byKey(const Key('community-join')));
      await t.pumpAndSettle();
      expect(find.text('要先同意商圈使用規範'), findsOneWidget);
      expect(find.text('名片不能放網址或電話'), findsOneWidget);
      expect(api.calls, isEmpty);

      await t.enterText(find.byKey(const Key('community-intro')), '老房子裡的調酒');
      await t.tap(find.byKey(const Key('community-agree')));
      await t.tap(find.byKey(const Key('community-join')));
      await t.pumpAndSettle();
      expect(api.calls.first, 'join 示範酒吧/台北市大同區/bar/老房子裡的調酒/v1');
      expect(find.byKey(const Key('community-tab-me')), findsOneWidget);
      expect(find.byKey(const Key('community-compose')), findsOneWidget, reason: '加入後先到動態');
      await t.tap(find.byKey(const Key('community-tab-me')));
      await t.pumpAndSettle();
      expect(find.text('大同區　酒吧'), findsOneWidget);
      expect(find.text('哪些店長也能用商圈'), findsOneWidget);
    });

    testWidgets('本店：授權店長、改名片、退出要確認', (t) async {
      final api = _FakeApi(const CommunityStatus(
        available: true,
        role: 'owner',
        joined: true,
        storeName: '示範酒吧',
        rulesVersion: 'v1',
        card: CommunityCard(name: '示範酒吧', area: '台北市大同區', kind: 'bar'),
        managers: [CommunityManager(userId: 'u1', name: '店長小美', on: false)],
      ));
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-tab-me')));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const Key('community-mgr-u1')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'delegate u1 true');
      // 切到動態再切回本店，開關要照存好的值，不能跳回關（預覽時發現的問題）
      await t.tap(find.byKey(const Key('community-tab-feed')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-tab-me')));
      await t.pumpAndSettle();
      expect(t.widget<SwitchListTile>(find.byKey(const Key('community-mgr-u1'))).value, isTrue);

      await t.tap(find.byKey(const Key('community-edit')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-kind-cafe')));
      await t.tap(find.byKey(const Key('community-save')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'save 示範酒吧/台北市大同區/cafe');
      expect(find.text('大同區　咖啡'), findsOneWidget);

      await t.tap(find.byKey(const Key('community-leave')));
      await t.pumpAndSettle();
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(api.calls.last, isNot('leave'));
      await t.tap(find.byKey(const Key('community-leave')));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, '退出'));
      await t.pumpAndSettle();
      expect(api.calls.last, 'leave');
      expect(find.byKey(const Key('community-join')), findsOneWidget, reason: '退出後回到加入畫面');
    });

    testWidgets('第 4 階段：規範改版要老闆同意新版；商圈通知開關', (t) async {
      final api = _FakeApi(const CommunityStatus(
        available: true,
        role: 'owner',
        joined: true,
        storeName: '示範酒吧',
        rulesVersion: '2026-12-v1',
        rulesOk: false,
        pushAvailable: true,
        card: CommunityCard(name: '示範酒吧', area: '台北市大同區', kind: 'bar'),
      ));
      await _open(t, api);
      expect(find.byKey(const Key('community-rules-new')), findsOneWidget);
      expect(find.text('發文'), findsNothing, reason: '還沒同意新版：右下角和空白動態都不顯示發文');
      await t.tap(find.byKey(const Key('community-rules-open')));
      await t.pumpAndSettle();
      expect(find.text('商圈使用規範（新版）'), findsOneWidget);
      expect(find.byKey(const Key('community-rules-full')), findsOneWidget, reason: '連到完整條文');
      await t.tap(find.text('稍後'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('accept')), isEmpty);
      await t.tap(find.byKey(const Key('community-rules-open')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-rules-agree')));
      await t.pumpAndSettle();
      expect(api.calls, contains('accept 2026-12-v1'));
      expect(find.byKey(const Key('community-rules-new')), findsNothing, reason: '同意後提示條收掉');
      expect(find.text('發文'), findsWidgets, reason: '同意後又可以發文');

      await t.tap(find.byKey(const Key('community-tab-me')));
      await t.pumpAndSettle();
      expect(t.widget<SwitchListTile>(find.byKey(const Key('community-push'))).value, isFalse, reason: '預設關');
      await t.tap(find.byKey(const Key('community-push')));
      await t.pumpAndSettle();
      expect(api.calls, contains('push true'));
    });

    testWidgets('第 4 階段：被平台暫停發言有提示，不能發文', (t) async {
      await _open(
          t,
          _FakeApi(CommunityStatus(
            available: true,
            role: 'owner',
            joined: true,
            storeName: '示範酒吧',
            rulesVersion: 'v1',
            suspendedUntil: DateTime(2026, 12, 26, 14, 5),
            card: const CommunityCard(name: '示範酒吧', area: '台北市大同區', kind: 'bar'),
          )));
      expect(find.textContaining('平台暫停本店在商圈發言到 12/26 14:05'), findsOneWidget);
      expect(find.byKey(const Key('community-push')), findsNothing, reason: '店不能收通知就不顯示開關');
      expect(find.text('發文'), findsNothing);
    });

    testWidgets('第 4 階段：店長看到要等老闆同意新版，沒有同意按鈕', (t) async {
      await _open(
          t,
          _FakeApi(const CommunityStatus(
            available: true,
            role: 'delegate',
            joined: true,
            storeName: '示範酒吧',
            rulesVersion: 'v1',
            rulesOk: false,
            card: CommunityCard(name: '示範酒吧', area: '台北市大同區', kind: 'bar'),
          )));
      expect(find.textContaining('老闆同意新版之後'), findsOneWidget);
      expect(find.byKey(const Key('community-rules-open')), findsNothing);
    });

    testWidgets('店長（被授權）：看得到本店名片，沒有授權名單、沒有退出', (t) async {
      await _open(
          t,
          _FakeApi(const CommunityStatus(
            available: true,
            role: 'delegate',
            joined: true,
            storeName: '示範酒吧',
            rulesVersion: 'v1',
            card: CommunityCard(name: '示範酒吧', area: '台北市大同區', kind: 'bar'),
          )));
      await t.tap(find.byKey(const Key('community-tab-me')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('community-edit')), findsOneWidget);
      expect(find.text('哪些店長也能用商圈'), findsNothing);
      expect(find.byKey(const Key('community-leave')), findsNothing);
    });
  });

  group('第 2 階段', () {
    const joined = CommunityStatus(
      available: true,
      role: 'owner',
      joined: true,
      storeName: '示範酒吧',
      rulesVersion: 'v1',
      card: CommunityCard(name: '示範酒吧', area: '台北市大同區', kind: 'bar', cid: 'me'),
      unread: CommunityUnread(invites: 1, messages: 2, comments: 4),
    );
    CommunityPost other(String id, String cat, String title, {String status = 'open'}) => CommunityPost(
        id: id,
        category: cat,
        title: title,
        body: '$title 的內容',
        status: status,
        createdAt: DateTime.now().subtract(const Duration(minutes: 20)),
        mine: false,
        store: _partner,
        comments: 2);

    testWidgets('動態：分類篩選、貼文卡片、未讀數字', (t) async {
      final api = _FakeApi(joined)..posts = [other('p1', 'help', '週六缺一位內場'), other('p2', 'used', '收二手製冰機', status: 'solved')];
      await _open(t, api);
      expect(find.text('週六缺一位內場'), findsOneWidget);
      expect(find.text('徵求中'), findsOneWidget);
      expect(find.text('已解決'), findsOneWidget);
      expect(find.text('2 則留言'), findsNWidgets(2));
      expect(find.text('3'), findsOneWidget, reason: '訊息分頁：1 個邀請＋2 則新訊息');
      expect(find.text('4'), findsOneWidget, reason: '本店分頁：4 則新留言');
      await t.tap(find.byKey(const Key('community-cat-used')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'feed used');
      expect(find.text('週六缺一位內場'), findsNothing);
      expect(find.text('收二手製冰機'), findsOneWidget);
    });

    testWidgets('發文：欄位檢查；失敗重按用同一個送出代號', (t) async {
      final api = _FakeApi(joined)..failCreate = 1;
      await _open(t, api);
      expect(find.text('商圈還沒有貼文'), findsOneWidget);
      await t.tap(find.byKey(const Key('community-compose')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-compose-send')));
      await t.pumpAndSettle();
      expect(find.text('標題要 1 到 40 個字'), findsOneWidget);
      expect(find.text('內容要 1 到 500 個字'), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('create')), isEmpty);

      await t.tap(find.byKey(const Key('community-compose-cat-collab')));
      await t.enterText(find.byKey(const Key('community-compose-title')), 'https://a.example.com');
      await t.enterText(find.byKey(const Key('community-compose-body')), 'www.example.com');
      await t.tap(find.byKey(const Key('community-compose-send')));
      await t.pumpAndSettle();
      expect(find.text('只有網址不能發，請說明一下是什麼'), findsOneWidget);

      await t.enterText(find.byKey(const Key('community-compose-title')), '一起辦聖誕市集');
      await t.enterText(find.byKey(const Key('community-compose-body')), '一月平日晚上，每家出一攤');
      await t.tap(find.byKey(const Key('community-compose-send')));
      await t.pumpAndSettle();
      expect(find.text('網路斷了'), findsOneWidget);
      await t.tap(find.byKey(const Key('community-compose-send')));
      await t.pumpAndSettle();
      final creates = api.calls.where((c) => c.startsWith('create')).toList();
      expect(creates.length, 2);
      expect(creates[0], creates[1], reason: '同一張表單重送，代號不變，資料庫只收一篇');
      expect(find.text('一起辦聖誕市集'), findsOneWidget);
    });

    testWidgets('貼文內頁：留言、私訊這家店（從貼文邀請）、檢舉要選原因', (t) async {
      final api = _FakeApi(joined)..posts = [other('p1', 'help', '週六缺一位內場')];
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-post-p1')));
      await t.pumpAndSettle();
      expect(find.text('週六缺一位內場 的內容'), findsOneWidget);

      await t.enterText(find.byKey(const Key('community-comment-field')), '我們可以支援');
      await t.tap(find.byKey(const Key('community-comment-send')));
      await t.pumpAndSettle();
      expect(api.calls, contains('comment p1 我們可以支援'));
      expect(find.text('我們可以支援'), findsOneWidget);

      await t.tap(find.byKey(const Key('community-post-report')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-report-send')));
      await t.pumpAndSettle();
      expect(find.text('請選一個原因'), findsOneWidget);
      await t.tap(find.byKey(const Key('community-report-spam')));
      await t.tap(find.byKey(const Key('community-report-send')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'report post p1 spam');

      await t.tap(find.byKey(const Key('community-post-message')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('community-invite-text')), '想了解工作內容');
      await t.tap(find.byKey(const Key('community-invite-send')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'invite mumian 想了解工作內容 p1');
      expect(find.text('等對方接受邀請'), findsOneWidget, reason: '送出後到對話，對方接受前不能再傳');
      expect(find.byKey(const Key('community-send')), findsNothing);
    });

    testWidgets('訊息：接受邀請後可以傳訊息；離開的店只能看', (t) async {
      final api = _FakeApi(joined)
        ..threads = [
          CommunityThread(id: 't1', state: 'invited_in', partner: _partner, lastMessageAt: DateTime.now(), lastBody: '方便聊聊嗎？'),
          CommunityThread(
              id: 't2', state: 'closed', partner: CommunityStoreRef.gone, lastMessageAt: DateTime.now().subtract(const Duration(days: 2))),
        ]
        ..msgs = {
          't1': [CommunityMessage(id: 1, body: '方便聊聊嗎？', createdAt: DateTime.now(), mine: false)],
        };
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-tab-inbox')));
      await t.pumpAndSettle();
      expect(find.text('方便聊聊嗎？'), findsOneWidget);
      expect(find.text('這家店已離開商圈'), findsOneWidget);

      await t.tap(find.byKey(const Key('community-accept-t1')));
      await t.pumpAndSettle();
      expect(api.calls, contains('answer t1 true'));
      await t.enterText(find.byKey(const Key('community-send-field')), '週六 5 點半可以嗎');
      await t.tap(find.byKey(const Key('community-send')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'send t1 週六 5 點半可以嗎');
      expect(find.text('週六 5 點半可以嗎'), findsOneWidget);
    });

    testWidgets('對話：往上載過的舊訊息，自動更新後還在', (t) async {
      final now = DateTime.now();
      final api = _FakeApi(joined)
        ..threads = [CommunityThread(id: 't1', state: 'accepted', partner: _partner, lastMessageAt: now, lastBody: '第三則')]
        ..msgPage = 2
        ..msgs = {
          't1': [
            CommunityMessage(id: 1, body: '第一則', createdAt: now, mine: false),
            CommunityMessage(id: 2, body: '第二則', createdAt: now, mine: true),
            CommunityMessage(id: 3, body: '第三則', createdAt: now, mine: false),
          ],
        };
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-tab-inbox')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-thread-t1')));
      await t.pumpAndSettle();
      expect(find.text('第一則'), findsNothing);
      await t.tap(find.text('看更早的訊息'));
      await t.pumpAndSettle();
      expect(api.calls.last, 'older t1 2');
      expect(find.text('第一則'), findsOneWidget);
      expect(find.text('看更早的訊息'), findsNothing);
      final reads = api.msgReads;
      await t.pump(const Duration(seconds: 21));
      await t.pumpAndSettle();
      expect(api.msgReads, greaterThan(reads), reason: '有自動更新');
      expect(find.text('第一則'), findsOneWidget, reason: '舊訊息沒被洗掉');
      expect(find.text('第三則', skipOffstage: false), findsWidgets);
    });
  });
}
