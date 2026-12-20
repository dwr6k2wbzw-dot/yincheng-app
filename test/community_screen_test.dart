// 掌櫃商圈畫面（假的雲端）：第 1 階段（ops 0306）加入、本店名片、授權店長、退出；
// 第 2 階段（ops 0310）動態、發文、私訊邀請、對話、檢舉、未讀；
// B 批（ops 0334）徵求欄位、我有興趣、回覆留言、同區和搜尋、店家名錄、名片營業時間和 IG
// App 會載入網頁專用的程式，要用瀏覽器跑（pr-check 的 chrome 那一行）
@TestOn('browser')
library;

import 'dart:async';
import 'dart:typed_data';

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
  bool failFeed = false, failInbox = false;
  Completer<void>? olderGate;
  Completer<CommunityFeedPage>? pendingFeed;

  @override
  Future<CommunityFeedPage> feed(String storeId,
      {String? category, DateTime? before, bool mine = false, bool local = false, String? q}) async {
    calls.add('feed ${category ?? 'all'}${mine ? ' mine' : ''}${local ? ' local' : ''}${q != null && q.isNotEmpty ? ' q=$q' : ''}');
    if (failFeed) throw StateError('不應顯示的連線細節');
    final delayed = pendingFeed;
    if (delayed != null) {
      pendingFeed = null;
      return delayed.future;
    }
    return CommunityFeedPage([
      for (final p in posts)
        if ((category == null || p.category == category) &&
            (!mine || p.mine) &&
            (!local || p.store.area == '台北市大同區') &&
            (q == null || q.isEmpty || p.title.contains(q) || p.body.contains(q)))
          p
    ], false);
  }

  @override
  Future<CommunityPost> post(String storeId, String postId) async => posts.firstWhere((p) => p.id == postId);

  @override
  Future<CommunityStoreCard> storeCard(String storeId, String cid) async {
    calls.add('card $cid');
    return CommunityStoreCard(store: cid == _partner.cid ? _partner : CommunityStoreRef(cid: cid, name: cid), blocked: false);
  }

  @override
  Future<CommunityPost> createPost(String storeId,
      {required String category, required String title, required String body, required String clientId, CommunityNeed? need}) async {
    calls.add('create $category/$title/$body/$clientId${need == null ? '' : ' need=${need.toJson()}'}');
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
        need: need,
        store: const CommunityStoreRef(cid: 'me', name: '示範酒吧', area: '台北市大同區', kind: 'bar'));
    posts = [p, ...posts];
    return p;
  }

  @override
  Future<List<Uint8List>> postPhotos(String storeId, String postId) async => const [];

  List<CommunityDirectoryEntry> directoryList = [];
  @override
  Future<List<CommunityDirectoryEntry>> directory(String storeId, {String? kind, String? area}) async {
    calls.add('directory ${kind ?? 'all'} ${area ?? 'all'}');
    return [
      for (final e in directoryList)
        if ((kind == null || e.store.kind == kind) && (area == null || e.store.area.startsWith(area))) e
    ];
  }

  @override
  Future<CommunityCard?> saveCardMore(String storeId, {String? hours, String? ig, required (String?, String?) expect}) async {
    calls.add('more ${hours ?? '-'}/${ig ?? '-'}');
    return null;
  }

  @override
  Future<void> deletePost(String storeId, String postId) async {
    calls.add('delete $postId');
    posts = posts.where((p) => p.id != postId).toList();
  }

  @override
  Future<CommunityPost> solvePost(String storeId, String postId, bool solved) async {
    calls.add('solve $postId $solved');
    posts = [for (final p in posts) p.id == postId ? p.copyWith(status: solved ? 'solved' : 'open') : p];
    return posts.firstWhere((p) => p.id == postId);
  }

  @override
  Future<CommunityComment> addComment(String storeId, String postId, String body, String clientId, {String? replyTo}) async {
    calls.add('comment $postId $body${replyTo == null ? '' : ' reply=$replyTo'}');
    final target = posts.expand((p) => p.commentList).where((c) => c.id == replyTo).firstOrNull;
    final c = CommunityComment(
        id: 'c-new',
        body: body,
        createdAt: DateTime.now(),
        mine: true,
        store: const CommunityStoreRef(cid: 'me', name: '示範酒吧'),
        replyToId: target?.id,
        replyToStore: target?.store);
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
  Future<List<CommunityThread>> inbox(String storeId) async {
    if (failInbox) throw StateError('不應顯示的連線細節');
    return threads;
  }

  @override
  Future<CommunityConversation> messages(String storeId, String threadId, {int? before}) async {
    msgReads++;
    if (before != null) {
      calls.add('older $threadId $before');
      await olderGate?.future;
    }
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

/// 預設手機寬度；[wide] 是電腦寬度（動態和訊息並排）
Future<void> _open(WidgetTester t, _FakeApi api, {bool wide = false}) async {
  t.view.physicalSize = Size(wide ? 1240 : 800, 2000);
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

      await t.tap(find.byKey(const Key('community-city')));
      await t.pumpAndSettle();
      await t.tap(find.text('台北市').last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-district-台北市')));
      await t.pumpAndSettle();
      await t.tap(find.text('大同區').last);
      await t.pumpAndSettle();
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

      expect(find.text('店長小美'), findsNothing);
      await t.tap(find.byKey(const Key('community-access-settings')));
      await t.pumpAndSettle();
      expect(find.text('店內權限設定'), findsOneWidget);
      await t.tap(find.byKey(const Key('community-mgr-u1')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'delegate u1 true');
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('店長小美'), findsNothing);
      // 切到動態再切回本店，開關要照存好的值，不能跳回關（預覽時發現的問題）
      await t.tap(find.byKey(const Key('community-tab-feed')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-tab-me')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-access-settings')));
      await t.pumpAndSettle();
      expect(t.widget<SwitchListTile>(find.byKey(const Key('community-mgr-u1'))).value, isTrue);
      await t.pageBack();
      await t.pumpAndSettle();

      await t.tap(find.byKey(const Key('community-edit')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-kind-cafe')));
      await t.tap(find.byKey(const Key('community-save')));
      await t.pumpAndSettle();
      expect(api.calls, containsAllInOrder(['save 示範酒吧/台北市大同區/cafe', 'feed all']), reason: '改名片後同步更新動態');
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

    for (final stop in [false, true]) {
      testWidgets('唯讀期間不可留言、邀請或送訊息（暫停 $stop）', (t) async {
        final api = _FakeApi(CommunityStatus(
            available: true,
            role: 'owner',
            joined: true,
            card: joined.card,
            rulesOk: stop,
            suspendedUntil: stop ? DateTime.now().add(const Duration(days: 7)) : null))
          ..posts = [other('p1', 'help', '週末支援')]
          ..threads = [CommunityThread(id: 'read', partner: _partner, state: 'accepted', lastMessageAt: DateTime.now())];
        await _open(t, api);
        await t.tap(find.byKey(const Key('community-post-p1')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('community-comment-field')), findsNothing);
        expect(find.byKey(const Key('community-post-message')), findsNothing);
        expect(find.byKey(const Key('community-post-report')), findsOneWidget);
        await t.pageBack();
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('community-tab-inbox')));
        await t.pumpAndSettle();
        await t.tap(find.text('木棉小館').first);
        await t.pumpAndSettle();
        expect(find.byKey(const Key('community-thread-menu')), findsOneWidget);
        expect(find.byKey(const Key('community-send-field')), findsNothing);
      });
    }

    testWidgets('動態：分類篩選、貼文卡片、未讀數字', (t) async {
      final api = _FakeApi(joined)..posts = [other('p1', 'help', '週六缺一位內場'), other('p2', 'used', '收二手製冰機', status: 'solved')];
      await _open(t, api);
      expect(find.text('週六缺一位內場'), findsOneWidget);
      expect(find.text('徵求中'), findsNothing, reason: '分類旁不再重複標「徵求中」');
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

    testWidgets('從名片封鎖後原貼文與動態立即消失，解除後原分類直接恢復', (t) async {
      const id = 'block-screen-restore';
      final m = Membership(storeId: id, storeName: '測試館', role: Role.owner, displayName: '老闆');
      final api = DemoCommunityApi.preview(m, Uri());
      await api.join(id, name: '測試館', area: '台北市大同區', kind: 'bar', rulesVersion: DemoCommunityApi.rulesVersion);
      final target = (await api.feed(id, category: 'collab')).posts.single;
      final other = (await api.feed(id, category: 'help')).posts.first; // B 批示範多一篇過期的徵求
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(AppScope(
          state: AppState(DemoRepository()),
          child: MaterialApp(theme: buildTheme(StorePalette.gold), home: CommunityScreen(membership: m, api: api))));
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      Finder key(String k) => find.byKey(Key('community-$k'));
      Future<void> back() async {
        Navigator.of(t.element(find.byType(Scaffold).last)).pop();
        await t.pumpAndSettle();
      }

      await tap(key('cat-collab'));
      expect(find.text(other.title), findsNothing);
      await tap(key('post-${target.id}'));
      await tap(find.text(target.store.name).first);
      await tap(key('store-block'));
      await tap(find.widgetWithText(FilledButton, '封鎖'));
      expect(find.text(target.title), findsNothing);
      expect(key('store-message'), findsNothing);
      await back();
      expect(find.text(target.title), findsNothing);
      expect(key('comment-field'), findsNothing);
      await back();
      expect(find.text(target.title), findsNothing);
      await tap(key('tab-me'));
      await tap(key('blocked'));
      await tap(key('unblock-${target.store.cid!}'));
      expect(find.text('沒有封鎖任何店家'), findsOneWidget);
      await back();
      await tap(key('tab-feed'));
      expect(find.text(target.title), findsOneWidget);
      expect(find.text(other.title), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('從我發的貼文刪除後，動態不再保留舊貼文或照片', (t) async {
      final api = _FakeApi(joined)
        ..posts = [
          CommunityPost(
              id: 'mine',
              category: 'used',
              title: '釋出冷藏櫃',
              body: '自取',
              status: 'open',
              createdAt: DateTime.now(),
              mine: true,
              store: const CommunityStoreRef(name: '示範酒吧', cid: 'me'),
              photoCount: 1),
        ];
      await _open(t, api);
      expect(find.text('釋出冷藏櫃'), findsOneWidget);
      await t.tap(find.byKey(const Key('community-tab-me')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-my-posts')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-post-mine')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-post-delete')));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, '刪除'));
      await t.pumpAndSettle();
      expect(api.calls, contains('delete mine'));
      expect(find.text('本店還沒發過貼文'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-tab-feed')));
      await t.pumpAndSettle();
      expect(find.text('釋出冷藏櫃', skipOffstage: false), findsNothing);
      expect(find.text('商圈還沒有貼文'), findsOneWidget);
    });
    testWidgets('從背景回來時店長授權已撤銷，關閉貼文內容、留言和原列表', (t) async {
      final api = _FakeApi(CommunityStatus(available: true, joined: true, role: 'delegate', card: joined.card))
        ..posts = [other('p1', 'help', '原貼文')];
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-post-p1')));
      await t.pumpAndSettle();
      expect(find.text('原貼文 的內容'), findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      api.s = CommunityStatus.hidden;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('原貼文 的內容', skipOffstage: false), findsNothing);
      expect(find.byKey(const Key('community-comment-field')), findsNothing);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('商圈還沒對這家店開放'), findsOneWidget);
      expect(find.text('原貼文'), findsNothing);
    });
    testWidgets('動態重新整理失敗清除舊文，可再試一次且不外露連線細節', (t) async {
      final api = _FakeApi(joined)..posts = [other('p1', 'help', '原貼文')];
      await _open(t, api);
      api.failFeed = true;
      await t.widget<RefreshIndicator>(find.byType(RefreshIndicator).first).onRefresh();
      await t.pumpAndSettle();
      expect(find.text('原貼文'), findsNothing);
      expect(find.textContaining('不應顯示'), findsNothing);
      expect(find.text('再試一次'), findsOneWidget);
      api.failFeed = false;
      api.posts = [other('p2', 'used', '新貼文')];
      await t.tap(find.text('再試一次'));
      await t.pumpAndSettle();
      expect(find.text('新貼文'), findsOneWidget);
    });
    testWidgets('動態切換分類後略過較慢的前次回覆', (t) async {
      final api = _FakeApi(joined)..posts = [other('p1', 'help', '原貼文'), other('p2', 'used', '新貼文')];
      await _open(t, api);
      final pending = Completer<CommunityFeedPage>();
      api.pendingFeed = pending;
      await t.tap(find.byKey(const Key('community-cat-help')));
      await t.pump();
      await t.tap(find.byKey(const Key('community-cat-used')));
      await t.pumpAndSettle();
      pending.complete(CommunityFeedPage([api.posts.first], false));
      await t.pumpAndSettle();
      expect(find.text('原貼文'), findsNothing);
      expect(find.text('新貼文'), findsOneWidget);
    });
    testWidgets('訊息自動更新失敗移除對話摘要並提供重試', (t) async {
      final api = _FakeApi(joined)
        ..threads = [CommunityThread(id: 't1', state: 'accepted', partner: _partner, lastMessageAt: DateTime.now(), lastBody: '早上見')];
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-tab-inbox')));
      await t.pumpAndSettle();
      expect(find.text('早上見'), findsOneWidget);
      api.failInbox = true;
      await t.pump(const Duration(seconds: 31));
      await t.pumpAndSettle();
      expect(find.text('早上見'), findsNothing);
      expect(find.text('再試一次'), findsOneWidget);
      expect(find.textContaining('不應顯示'), findsNothing);
      api.failInbox = false;
      await t.tap(find.text('再試一次'));
      await t.pumpAndSettle();
      expect(find.text('早上見'), findsOneWidget);
    });
    testWidgets('失權時隱藏對話及店名，延遲回傳的舊訊息也不能顯示', (t) async {
      final now = DateTime.now();
      final gate = Completer<void>();
      final api = _FakeApi(joined)
        ..threads = [CommunityThread(id: 't1', state: 'accepted', partner: _partner, lastMessageAt: now)]
        ..msgPage = 1
        ..olderGate = gate
        ..msgs = {
          't1': [
            CommunityMessage(id: 1, body: '舊的', createdAt: now, mine: false),
            CommunityMessage(id: 2, body: '新的', createdAt: now, mine: true)
          ]
        };
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-tab-inbox')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-thread-t1')));
      await t.pumpAndSettle();
      expect(find.text('新的'), findsOneWidget);
      await t.tap(find.text('看更早的訊息'));
      await t.pump();
      api.s = CommunityStatus.hidden;
      await t.pump(const Duration(seconds: 21));
      await t.pumpAndSettle();
      gate.complete();
      await t.pumpAndSettle();
      expect(find.text('木棉小館'), findsNothing);
      expect(find.text('新的'), findsNothing);
      expect(find.text('舊的'), findsNothing);
      expect(find.byKey(const Key('community-send-field')), findsNothing);
      expect(find.text('再試一次'), findsOneWidget);
    });

    testWidgets('B 批：同區和搜尋會帶到雲端，找不到時可以清除', (t) async {
      const near = CommunityStoreRef(cid: 'bakery', name: '河岸麵包坊', area: '台北市大同區', kind: 'bakery');
      final api = _FakeApi(joined)
        ..posts = [
          other('p1', 'help', '週六內場支援'),
          CommunityPost(
              id: 'p2',
              category: 'collab',
              title: '一起辦早午餐市集',
              body: '想找附近的咖啡店',
              status: 'open',
              createdAt: DateTime.now(),
              mine: false,
              store: near),
        ];
      await _open(t, api);
      expect(find.byKey(const Key('community-weekly')), findsNothing, reason: '本週精選換成同區');
      await t.tap(find.byKey(const Key('community-local')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'feed all local');
      expect(find.text('週六內場支援'), findsNothing);
      expect(find.text('一起辦早午餐市集'), findsOneWidget);
      await t.tap(find.byKey(const Key('community-local')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('community-search')), '內場');
      await t.pump(const Duration(milliseconds: 500));
      await t.pumpAndSettle();
      expect(api.calls.last, 'feed all q=內場');
      expect(find.text('週六內場支援'), findsOneWidget);
      expect(find.text('一起辦早午餐市集'), findsNothing);
      await t.enterText(find.byKey(const Key('community-search')), '找不到的字');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(find.text('找不到「找不到的字」'), findsOneWidget);
      await t.tap(find.text('清除搜尋'));
      await t.pumpAndSettle();
      expect(api.calls.last, 'feed all');
      expect(find.text('週六內場支援'), findsOneWidget);
    });

    testWidgets('B 批：徵求可以填日期以外的時段、人數、薪資；換到別的分類就不帶', (t) async {
      final api = _FakeApi(joined);
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-compose')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('community-need-time')), findsOneWidget, reason: '預設徵求，有欄位');
      await t.enterText(find.byKey(const Key('community-compose-title')), '週六缺一位內場');
      await t.enterText(find.byKey(const Key('community-compose-body')), '會切菜備料就可以');
      await t.enterText(find.byKey(const Key('community-need-time')), '打 0912345678');
      await t.tap(find.byKey(const Key('community-compose-send')));
      await t.pumpAndSettle();
      expect(find.text('不能放網址或電話'), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('create')), isEmpty);
      await t.enterText(find.byKey(const Key('community-need-time')), '18:00–23:00');
      await t.enterText(find.byKey(const Key('community-need-pay')), '時薪 220');
      await t.tap(find.byKey(const Key('community-need-people')));
      await t.pumpAndSettle();
      await t.tap(find.text('2 位').last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-compose-send')));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('create')).single, endsWith('need={time: 18:00–23:00, people: 2, pay: 時薪 220}'));
      expect(find.text('18:00–23:00'), findsOneWidget, reason: '動態卡片上看得到時段');
      expect(find.text('2 位'), findsOneWidget);

      await t.tap(find.byKey(const Key('community-compose')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-compose-cat-news')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('community-need-time')), findsNothing, reason: '分享沒有時段欄位');
    });

    testWidgets('B 批：別家店的徵求按「我有興趣」，邀請先帶好一句話；過期的只能私訊', (t) async {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final api = _FakeApi(joined)
        ..posts = [
          other('p1', 'help', '週六內場支援'),
          CommunityPost(
              id: 'p2',
              category: 'help',
              title: '上週的徵求',
              body: '已經過了',
              status: 'open',
              createdAt: DateTime.now().subtract(const Duration(days: 3)),
              mine: false,
              store: _partner,
              need: CommunityNeed(on: DateTime(yesterday.year, yesterday.month, yesterday.day), people: 1),
              expired: true),
        ];
      await _open(t, api);
      expect(find.text('已過期'), findsOneWidget);
      await t.tap(find.byKey(const Key('community-post-p1')));
      await t.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, '我有興趣'), findsOneWidget);
      await t.tap(find.byKey(const Key('community-post-message')));
      await t.pumpAndSettle();
      final field = t.widget<TextField>(find.byKey(const Key('community-invite-text')));
      expect(field.controller!.text, '看到你們的「週六內場支援」，我們有興趣，方便聊聊嗎？');
      await t.tap(find.byKey(const Key('community-invite-send')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'invite mumian 看到你們的「週六內場支援」，我們有興趣，方便聊聊嗎？ p1');
      await t.pageBack();
      await t.pumpAndSettle();
      await t.pageBack();
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-post-p2')));
      await t.pumpAndSettle();
      expect(find.text('我有興趣'), findsNothing);
      expect(find.text('私訊這家店'), findsOneWidget);
    });

    testWidgets('B 批：回覆某一則留言，送出帶回覆對象，留言上寫回覆誰', (t) async {
      final c1 = CommunityComment(
          id: 'c1', body: '我們有兼職可以支援', createdAt: DateTime.now(), mine: false, store: const CommunityStoreRef(cid: 'night', name: '晚安滷味'));
      final api = _FakeApi(joined)
        ..posts = [
          other('p1', 'help', '週六內場支援').copyWith(commentList: [c1], comments: 1)
        ];
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-post-p1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-comment-reply-c1')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('community-reply-chip')), findsOneWidget);
      expect(find.text('回覆晚安滷味'), findsOneWidget);
      await t.enterText(find.byKey(const Key('community-comment-field')), '太好了，私訊你');
      await t.tap(find.byKey(const Key('community-comment-send')));
      await t.pumpAndSettle();
      expect(api.calls, contains('comment p1 太好了，私訊你 reply=c1'));
      expect(find.byKey(const Key('community-reply-chip')), findsNothing, reason: '送出後就不在回覆狀態');
      expect(find.byKey(const Key('community-comment-replyto-c-new')), findsOneWidget);
      expect(find.text('回覆晚安滷味'), findsOneWidget);
    });

    testWidgets('B 批：店家名錄照類型篩，點進去看名片的營業時間和 IG', (t) async {
      final api = _FakeApi(joined)
        ..directoryList = [
          const CommunityDirectoryEntry(
              CommunityStoreRef(cid: 'mumian', name: '木棉小館', area: '台北市中山區', kind: 'restaurant', hours: '11:30–21:00'), 3),
          const CommunityDirectoryEntry(CommunityStoreRef(cid: 'corner', name: '轉角咖啡', area: '台北市大同區', kind: 'cafe'), 0),
        ];
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-directory')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'directory all all');
      expect(find.text('木棉小館'), findsOneWidget);
      expect(find.text('近 30 天 3 篇'), findsOneWidget);
      await t.tap(find.byKey(const Key('community-dir-kind-cafe')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'directory cafe all');
      expect(find.text('木棉小館'), findsNothing);
      expect(find.text('轉角咖啡'), findsOneWidget);
    });

    testWidgets('B 批：名片頁顯示營業時間和 IG；本店名片可以改', (t) async {
      final api = _FakeApi(joined);
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-tab-me')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-edit')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('community-hours')), '18:00–02:00，週一休');
      await t.enterText(find.byKey(const Key('community-ig')), 'bad ig!');
      await t.tap(find.byKey(const Key('community-save')));
      await t.pumpAndSettle();
      expect(find.text('只能有英文、數字、底線和點，最多 30 個字'), findsOneWidget);
      await t.enterText(find.byKey(const Key('community-ig')), '@demo.bar');
      await t.tap(find.byKey(const Key('community-save')));
      await t.pumpAndSettle();
      expect(api.calls, contains('more 18:00–02:00，週一休/demo.bar'));
    });

    testWidgets('發文：換分類套用範本不覆蓋草稿，清空後才套用新範本', (t) async {
      final api = _FakeApi(joined);
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-compose')));
      await t.pumpAndSettle();
      final template = find.byKey(const Key('community-template'));
      final body = find.byKey(const Key('community-compose-body'));
      String draft() => t.widget<TextField>(body).controller!.text;
      await t.tap(template);
      await t.pumpAndSettle();
      expect(draft(), contains('希望協助的事'));
      await t.enterText(body, '週末需要兩位夥伴');
      await t.tap(find.byKey(const Key('community-compose-cat-used')));
      await t.pumpAndSettle();
      await t.tap(template);
      await t.pumpAndSettle();
      expect(draft(), '週末需要兩位夥伴');
      await t.enterText(body, '');
      await t.tap(template);
      await t.pumpAndSettle();
      expect(draft(), contains('型號與尺寸'));
      expect(draft(), isNot(contains('希望協助的事')));
      expect(api.posts, isEmpty);
    });

    testWidgets('發文：只套用範本未填內容，不送出空白範本', (t) async {
      final api = _FakeApi(joined);
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-compose')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('community-compose-title')), '徵求週末內場支援');
      await t.tap(find.byKey(const Key('community-template')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-compose-send')));
      await t.pumpAndSettle();
      expect(find.text('請先填寫範本內容'), findsOneWidget);
      expect(find.byKey(const Key('community-compose-body')), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('create')), isEmpty);
    });

    testWidgets('發文：套用聯名範本，填妥後送出，動態顯示修改過的內容', (t) async {
      final api = _FakeApi(joined);
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-compose')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-compose-cat-collab')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('community-compose-title')), '週日咖啡與麵包市集');
      final body = find.byKey(const Key('community-compose-body'));
      final send = find.byKey(const Key('community-compose-send'));
      await t.tap(send);
      await t.pumpAndSettle();
      expect(find.text('內容要 1 到 500 個字'), findsOneWidget);
      await t.tap(find.byKey(const Key('community-template')));
      await t.pumpAndSettle();
      final draft = t.widget<TextField>(body).controller!.text;
      expect(draft, contains('活動時間：'));
      expect(draft, contains('我們可以提供：'));
      expect(draft, contains('想找的合作夥伴：'));
      final filled = draft.replaceFirst('活動時間：', '活動時間：週日上午').replaceFirst('我們可以提供：', '我們可以提供：場地').replaceFirst('想找的合作夥伴：', '想找的合作夥伴：烘焙店');
      await t.enterText(body, filled);
      await t.pumpAndSettle();
      expect(find.text('內容要 1 到 500 個字'), findsNothing);
      await t.tap(send);
      await t.pumpAndSettle();
      expect(api.posts.single.category, 'collab');
      expect(api.posts.single.body, filled);
      expect(find.text('週日咖啡與麵包市集'), findsOneWidget);
      expect(find.text(filled), findsOneWidget);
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
      await t.pumpAndSettle();
      expect(find.text('只有網址不能發，請說明一下是什麼'), findsNothing);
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

    testWidgets('貼文內頁：點留言的店家頭像或店名開名片，⋯ 直接檢舉', (t) async {
      final post = other('p1', 'help', '週六缺一位內場').copyWith(commentList: [
        CommunityComment(id: 'c9', body: '我們可以幫忙', createdAt: DateTime.now(), mine: false, store: _partner),
      ]);
      final api = _FakeApi(joined)..posts = [post];
      await _open(t, api);
      await t.tap(find.byKey(const Key('community-post-p1')));
      await t.pumpAndSettle();
      expect(find.text('徵求中'), findsNothing);
      await t.tap(find.byKey(const Key('community-comment-store-c9')));
      await t.pumpAndSettle();
      expect(api.calls, contains('card mumian'));
      await t.pageBack();
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('community-comment-more-c9')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('community-report-send')), findsOneWidget, reason: '別家店的留言 ⋯ 直接開檢舉');
    });

    testWidgets('電腦寬度：動態和訊息並排，只有兩個分頁', (t) async {
      final api = _FakeApi(joined)..posts = [other('p1', 'help', '週六缺一位內場')];
      await _open(t, api, wide: true);
      expect(find.text('週六缺一位內場'), findsOneWidget);
      expect(find.byKey(const Key('community-tab-inbox')), findsNothing);
      expect(find.text('動態・訊息'), findsOneWidget);
      expect(find.byKey(const Key('community-tab-me')), findsOneWidget);
      expect(find.byType(VerticalDivider), findsOneWidget, reason: '左右兩欄');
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
