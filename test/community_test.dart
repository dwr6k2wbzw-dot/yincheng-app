// 掌櫃商圈第 1 階段（ops 0305）：名片檢查跟資料庫一樣、狀態解析（畫面在 community_screen_test.dart，要用瀏覽器跑）
import 'package:yincheng_ops/zg_now.dart';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/community.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/tw_districts.dart';

DemoCommunityApi _demo(String storeId, {String scenario = '', Role role = Role.owner, DateTime Function()? now}) =>
    DemoCommunityApi.preview(
      Membership(storeId: storeId, storeName: '示範咖啡', role: role, displayName: '測試'),
      Uri(queryParameters: {'cm': scenario}),
      now: now,
    );

Future<void> _join(DemoCommunityApi api, {String name = '示範咖啡'}) =>
    api.join(api.m.storeId, name: name, area: '大同區', kind: 'cafe', rulesVersion: DemoCommunityApi.rulesVersion);

// 1 × 1 灰階 JPEG，測試不讀取檔案或相簿。
Uint8List _jpeg() => Uint8List.fromList([
      0xff,
      0xd8,
      0xff,
      0xdb,
      0,
      67,
      0,
      ...List.filled(64, 1),
      0xff,
      0xc0,
      0,
      11,
      8,
      0,
      1,
      0,
      1,
      1,
      1,
      0x11,
      0,
      for (final table in [0, 0x10]) ...[0xff, 0xc4, 0, 20, table, 1, ...List.filled(16, 0)],
      0xff,
      0xda,
      0,
      8,
      1,
      1,
      0,
      0,
      63,
      0,
      0x3f,
      0xff,
      0xd9,
    ]);

Future<CommunityPost> _publish(DemoCommunityApi api, List<Uint8List> photos, {String? clientId}) => api.createPhotoPost(api.m.storeId,
    category: 'used', title: '出讓磨豆機', body: '大同區自取', clientId: clientId ?? communityClientId(), photos: photos);

void main() {
  group('名片檢查（跟資料庫 0305 一樣）', () {
    test('正常的名片沒有問題', () {
      expect(communityCardProblems(name: '示範酒吧', area: '台北市大同區', kind: 'bar', intro: '老房子裡的調酒'), isEmpty);
    });
    test('店名、區域、類型、介紹各自擋', () {
      final p = communityCardProblems(name: '', area: '大同區民生西路1號', kind: 'club', intro: 'x' * 41);
      expect(p.keys.toSet(), {'name', 'area', 'kind', 'intro'});
    });
    test('區域放網址也擋（跟資料庫一樣）', () {
      expect(communityCardProblems(name: '店', area: 'example.com', kind: 'bar')['area'], '名片不能放網址或電話');
    });
    test('區域有全形數字也擋', () {
      expect(communityCardProblems(name: '店', area: '大同區３號', kind: 'bar').keys, ['area']);
    });
    test('電話、網址：半形、全形、只有網域都擋；一般字不擋', () {
      expect(communityHasContact('訂位請打 02-2555-1234'), isTrue);
      expect(communityHasContact('０９１２３４５６７８'), isTrue);
      expect(communityHasContact('看 www.example.com'), isTrue);
      expect(communityHasContact('官網 example.com 有菜單'), isTrue);
      expect(communityHasContact('demo.tw'), isTrue);
      expect(communityHasContact('LINE: line.me/ti/p/abc'), isTrue);
      expect(communityHasContact('手作.commune 甜點'), isFalse);
      expect(communityHasContact('營業到凌晨 2 點，週一公休'), isFalse);
    });
  });

  group('狀態解析', () {
    test('沒開放、格式不對：看不到入口', () {
      expect(CommunityStatus.fromJson({'available': false}).available, isFalse);
      expect(CommunityStatus.fromJson(null).available, isFalse);
      expect(CommunityStatus.fromJson('x').available, isFalse);
    });
    test('老闆：名片、店長名單', () {
      final s = CommunityStatus.fromJson({
        'available': true,
        'role': 'owner',
        'joined': true,
        'store_name': '示範酒吧',
        'rules_version': 'v1',
        'card': {'name': '示範酒吧', 'area': '台北市大同區', 'kind': 'bar', 'intro': '', 'status': 'active'},
        'managers': [
          {'user_id': 'u1', 'name': '店長小美', 'on': true},
          {'user_id': 'u2', 'name': '店長阿明', 'on': false},
        ],
      });
      expect(s.isOwner, isTrue);
      expect(s.card!.shortArea, '大同區');
      expect(s.card!.kindLabel, '酒吧');
      expect(s.card!.intro, isNull, reason: '空白介紹當作沒有');
      expect(s.managers.map((m) => '${m.name}:${m.on}'), ['店長小美:true', '店長阿明:false']);
      expect([s.rulesOk, s.suspendedUntil, s.pushAvailable, s.pushOn, s.canWrite], [true, null, false, false, true],
          reason: '舊的資料庫（還沒 0320）沒有這些欄位：照舊可以發');
    });
    test('第 4 階段（0320）：規範要重新同意、被暫停、商圈通知', () {
      final s = CommunityStatus.fromJson({
        'available': true,
        'role': 'owner',
        'joined': true,
        'rules_version': communityRulesVersion,
        'rules_ok': false,
        'suspended_until': '2026-12-26T06:00:00+00:00',
        'push': {'available': true, 'on': true},
      });
      expect([s.rulesOk, s.pushAvailable, s.pushOn, s.canWrite], [false, true, true, false]);
      expect(s.suspendedUntil!.toUtc(), DateTime.utc(2026, 12, 26, 6));
      final ok = CommunityStatus.fromJson({
        'available': true,
        'rules_ok': true,
        'suspended_until': null,
        'push': {'available': false}
      });
      expect([ok.canWrite, ok.pushAvailable, ok.pushOn], [true, false, false]);
    });
  });

  group('示範版的商圈（預覽用，不連資料庫）', () {
    test('老闆加入、授權店長；店長被授權前看不到，退出後名片下架', () async {
      final owner = DemoCommunityApi(Membership(storeId: 'demo-a', storeName: '示範酒吧', role: Role.owner, displayName: '老闆'));
      final mgr = DemoCommunityApi(Membership(storeId: 'demo-a', storeName: '示範酒吧', role: Role.manager, displayName: '店長'));
      final staff = DemoCommunityApi(Membership(storeId: 'demo-a', storeName: '示範酒吧', role: Role.staff, displayName: '正職'));

      var s = await owner.status('demo-a');
      expect([s.available, s.joined, s.storeName, s.managers.length], [true, false, '示範酒吧', 2]);
      expect((await mgr.status('demo-a')).available, isFalse);
      expect((await staff.status('demo-a')).available, isFalse);

      await expectLater(owner.join('demo-a', name: '示範酒吧', area: '大同區', kind: 'bar', intro: '電話 0225551234', rulesVersion: 'x'),
          throwsA(isA<Exception>()));
      await owner.join('demo-a', name: '示範酒吧', area: '台北市大同區', kind: 'bar', rulesVersion: DemoCommunityApi.rulesVersion);
      expect((await owner.status('demo-a')).joined, isTrue);

      await owner.setDelegate('demo-a', 'demo-mgr-1', true);
      s = await mgr.status('demo-a');
      expect([s.available, s.role, s.managers], [true, 'delegate', isEmpty]);
      await expectLater(mgr.leave('demo-a'), throwsA(isA<Exception>()));

      await owner.leave('demo-a');
      expect((await owner.status('demo-a')).joined, isFalse);
      await owner.setDelegate('demo-a', 'demo-mgr-1', false);
      expect((await mgr.status('demo-a')).available, isFalse);
    });
  });

  group('第 2 階段：資料、檢查', () {
    test('發文檢查跟資料庫一樣：分類、標題 1～40、內容 1～500、只有網址不行', () {
      expect(communityPostProblems(category: 'help', title: '缺人', body: '週六晚上'), isEmpty);
      expect(communityPostProblems(category: 'jobs', title: '缺人', body: '週六晚上').keys, ['category']);
      expect(communityPostProblems(category: 'help', title: '', body: '').keys.toSet(), {'title', 'body'});
      expect(communityPostProblems(category: 'help', title: '字' * 41, body: '好').keys, ['title']);
      expect(communityPostProblems(category: 'help', title: '好', body: '字' * 501).keys, ['body']);
      expect(communityPostProblems(category: 'news', title: 'www.a.com', body: ' https://b.com/x ').keys, ['body']);
      expect(communityPostProblems(category: 'news', title: '新菜單', body: '在 https://b.com/x'), isEmpty);
    });

    test('裸網域、子網域、混合多個網址不能發文，有說明與小數則可', () {
      for (final body in ['example.com', 'cafe.example.com.tw:8080/m?d=1', 'a.tw、B.NET\nhttps://a.tw', 'www.cafe.tw']) {
        expect(communityPostProblems(category: 'news', title: 'example.com', body: body).keys, ['body'], reason: body);
      }
      expect(communityPostProblems(category: 'news', title: '新菜單', body: 'example.com'), isEmpty);
      expect(communityOnlyLink('咖啡豆 2.5 公斤'), isFalse);
      expect(communityOnlyLink('2.5'), isFalse);
      expect(communityOnlyLink('example.com，歡迎參考'), isFalse);
    });

    test('對話：從資料庫的格式讀出來，離開的店是「已離開的店家」', () {
      final t = CommunityThread.fromJson({
        'id': 't1',
        'state': 'closed',
        'partner': {'cid': null, 'name': '已離開的店家', 'left': true},
        'last_message_at': '2026-12-19T04:00:00+00:00',
        'unread': 2,
        'last': {'body': '謝謝', 'mine': true},
        'post': {'id': 'p1', 'title': '缺內場'},
      });
      expect([t.canSend, t.partner.left, t.unread, t.lastMine, t.postTitle, t.stateNote], [false, true, 2, true, '缺內場', '這家店已離開商圈']);
      final p = CommunityPost.fromJson({
        'id': 'p1',
        'category': 'used',
        'title': '收製冰機',
        'body': '要 60 公斤',
        'status': 'solved',
        'created_at': '2026-12-19T04:00:00+00:00',
        'mine': false,
        'store': {'cid': 'c1', 'name': '晚安滷味', 'area': '台北市萬華區', 'kind': 'other'},
        'comments': 3,
      });
      expect([p.categoryLabel, p.solved, p.hasStatus, p.store.shortArea, p.comments], ['二手器材', true, true, '萬華區', 3]);
      expect(CommunityUnread.fromJson({'invites': 1, 'messages': 2, 'comments': 3, 'replies': 4}).total, 10);
      expect(CommunityUnread.fromJson({'invites': 1, 'messages': 2, 'comments': 3}).total, 6, reason: '舊的資料庫沒有回覆那一種');
      expect(CommunityUnread.fromJson(null).total, 0);
    });

    test('時間：剛剛、分鐘前、小時前、昨天、日期', () {
      final now = DateTime(2026, 12, 19, 15, 0);
      expect(communityAgo(now.subtract(const Duration(seconds: 20)), now: now), '剛剛');
      expect(communityAgo(now.subtract(const Duration(minutes: 20)), now: now), '20 分鐘前');
      expect(communityAgo(now.subtract(const Duration(hours: 3)), now: now), '3 小時前');
      expect(communityAgo(DateTime(2026, 12, 18, 23), now: now), '昨天');
      expect(communityAgo(DateTime(2026, 12, 9, 10), now: now), '12/09');
      expect(communityClock(DateTime(2026, 12, 19, 9, 5), now: now), '09:05');
    });

    test('示範版：動態、發文（同一個代號只算一筆）、邀請、封鎖', () async {
      final api = DemoCommunityApi(Membership(storeId: 'demo-p2', storeName: '示範酒吧', role: Role.owner, displayName: '老闆'));
      await api.join('demo-p2', name: '示範酒吧', area: '台北市大同區', kind: 'bar', rulesVersion: DemoCommunityApi.rulesVersion);
      final feed = await api.feed('demo-p2');
      expect(feed.posts.length, 6); // B 批多一篇過期的徵求；0359 多一篇本店發的
      expect(feed.posts.first.title, '週六晚上缺一位內場，有人可以支援嗎');
      final s = await api.status('demo-p2');
      expect([s.unread.invites, s.unread.messages, s.unread.comments, s.unread.replies], [1, 2, 1, 1],
          reason: '新訊息一則、對方接受邀請一則；本店貼文的新留言、回覆本店的留言各一則');

      final id = communityClientId();
      final a = await api.createPost('demo-p2', category: 'help', title: '缺人', body: '週日早上', clientId: id);
      final b = await api.createPost('demo-p2', category: 'help', title: '缺人', body: '週日早上', clientId: id);
      expect(a.id, b.id);
      expect((await api.feed('demo-p2', mine: true)).posts.length, 2, reason: '本來就有一篇，同一個代號只多一篇');

      await api.block('demo-p2', 'demo-mumian', true);
      expect((await api.feed('demo-p2')).posts.any((p) => p.store.name == '木棉小館'), isFalse);
      await expectLater(api.invite('demo-p2', 'demo-mumian', '嗨', communityClientId()), throwsA(isA<Exception>()));
      await api.block('demo-p2', 'demo-mumian', false);
      final t = await api.invite('demo-p2', 'demo-mumian', '嗨', communityClientId());
      expect(t.state, 'invited_out');
      await expectLater(api.send('demo-p2', t.id, '在嗎', communityClientId()), throwsA(isA<Exception>()));
    });
  });

  group('第 4 階段：示範版限制', () {
    for (final scenario in ['rules', 'stop']) {
      test('$scenario 可讀、可檢舉，不能發文、傳圖、留言、邀請或傳訊息', () async {
        final id = 'demo-view-$scenario';
        final api = _demo(id, scenario: scenario);
        await _join(api);
        expect((await api.status(id)).canWrite, isFalse);
        final post = (await api.feed(id)).posts.first;
        final thread = (await api.inbox(id)).firstWhere((t) => t.canSend);
        final messages = (await api.messages(id, thread.id)).messages;
        expect(messages, isNotEmpty);
        await api.report(id, kind: 'post', id: post.id, reason: 'spam');
        final blocked = throwsA(isA<Exception>().having(
          (e) => e.toString(),
          '原因',
          contains(scenario == 'stop' ? '暫停' : '規範'),
        ));
        await expectLater(api.createPost(id, category: 'news', title: '新菜單', body: '飲品', clientId: 'p'), blocked);
        await expectLater(_publish(api, [_jpeg()]), blocked);
        await expectLater(api.addComment(id, post.id, '想了解', 'c'), blocked);
        await expectLater(api.invite(id, 'demo-mumian', '想請教一下', 'i'), blocked);
        await expectLater(api.send(id, thread.id, '你好', 'm'), blocked);
        expect((await api.feed(id, mine: true)).posts, hasLength(1), reason: '只有本來就在的那一篇');
        expect((await api.post(id, post.id)).comments, post.comments);
        expect((await api.messages(id, thread.id)).messages.length, messages.length);
        expect((await api.storeCard(id, 'demo-mumian')).pair, isNull);
      });
    }

    test('只有老闆能接受正確版本，同店授權店長同步解鎖，其他店維持唯讀', () async {
      const id = 'demo-rules-a';
      final owner = _demo(id, scenario: 'rules');
      final other = _demo('demo-rules-b', scenario: 'rules');
      await _join(owner);
      await _join(other);
      await owner.setDelegate(id, 'demo-mgr-1', true);
      final manager = _demo(id, role: Role.manager);
      expect((await manager.status(id)).canWrite, isFalse);
      await expectLater(manager.acceptRules(id, DemoCommunityApi.rulesVersion), throwsA(isA<Exception>()));
      await expectLater(owner.acceptRules(id, 'old'), throwsA(isA<Exception>()));
      expect((await owner.status(id)).rulesOk, isFalse);
      await owner.acceptRules(id, DemoCommunityApi.rulesVersion);
      expect((await manager.status(id)).canWrite, isTrue);
      expect((await other.status(other.m.storeId)).rulesOk, isFalse);
      await manager.createPost(id, category: 'help', title: '徵求', body: '外帶杯', clientId: 'p');
      await manager.addComment(id, (await manager.feed(id)).posts.first.id, '已解決', 'c');
      await manager.invite(id, 'demo-mumian', '你好', 'i');
      final thread = (await manager.inbox(id)).firstWhere((t) => t.canSend);
      await manager.send(id, thread.id, '你好', 'm');
    });

    test('暫停期限不因重查、重建 API 或退圈重加而延後，七天期滿恢復', () async {
      const id = 'demo-fixed-stop';
      final start = DateTime.utc(2026, 12, 19, 5);
      var now = start;
      final owner = _demo(id, scenario: 'stop', now: () => now);
      await _join(owner);
      final until = start.add(const Duration(days: 7));
      expect((await owner.status(id)).suspendedUntil, until);
      now = now.add(const Duration(hours: 2));
      expect((await owner.status(id)).suspendedUntil, until);
      final reopened = _demo(id, scenario: 'stop', now: () => now);
      await reopened.leave(id);
      await _join(reopened);
      expect((await reopened.status(id)).suspendedUntil, until);
      now = until;
      expect((await reopened.status(id)).canWrite, isTrue);
      await reopened.createPost(id, category: 'help', title: '借用', body: '杯子', clientId: 'p');
    });

    test('退圈重加不以新名片展示原貼文、留言或照片，重送代號也不復活舊資料', () async {
      const id = 'demo-rejoin';
      final api = _demo(id);
      await _join(api);
      final p = (await api.feed(id)).posts.first;
      await expectLater(api.addComment(id, p.id, 'example.com', 'c'), throwsA(isA<Exception>()));
      await api.addComment(id, p.id, '想了解', 'c');
      expect((await api.post(id, p.id)).comments, p.comments + 1);
      final old = await _publish(api, [_jpeg()], clientId: 'p');
      await api.leave(id);
      await expectLater(api.postPhotos(id, old.id), throwsA(isA<Exception>()));
      await _join(api, name: '新名片');
      expect((await api.feed(id, mine: true)).posts, isEmpty);
      expect((await api.post(id, p.id)).comments, p.comments);
      await expectLater(api.post(id, old.id), throwsA(isA<Exception>()));
      await expectLater(api.postPhotos(id, old.id), throwsA(isA<Exception>()));
      final fresh = await _publish(api, [_jpeg()], clientId: 'p');
      expect(fresh.id, isNot(old.id));
      expect(fresh.store.name, '新名片');
    });
  });

  group('示範版私訊與封鎖（0310、0320、0327）', () {
    test('往上翻不標已讀，最新一頁 50 則，兩頁時間順序正確且分界沒有重複', () async {
      const id = 'demo-dm-history';
      final api = _demo(id);
      await _join(api);
      final t = (await api.inbox(id)).firstWhere((t) => t.canSend);
      await api.messages(id, t.id, before: 1);
      expect((await api.status(id)).unread.messages, 2);
      final recent = await api.messages(id, t.id);
      expect(recent.messages, hasLength(50));
      expect(recent.more, isTrue);
      expect((await api.status(id)).unread.messages, 1, reason: '剩剛接受邀請的那一個還沒打開');
      final older = await api.messages(id, t.id, before: recent.messages.first.id);
      expect(older.more, isFalse);
      expect(older.messages, isNotEmpty);
      final all = [...older.messages, ...recent.messages];
      for (var i = 1; i < all.length; i++) {
        expect(all[i].id, greaterThan(all[i - 1].id));
        expect(all[i].createdAt.isBefore(all[i - 1].createdAt), isFalse);
      }
      expect((await api.messages(id, t.id, before: all.first.id)).messages, isEmpty);
    });

    test('已離開的店家不顯示名片，舊對話只能讀取', () async {
      const id = 'demo-dm-left';
      final api = _demo(id);
      await _join(api);
      final t = (await api.inbox(id)).firstWhere((t) => t.partner.left);
      expect(t.partner.cid, isNull);
      expect(t.state, 'closed');
      final chat = await api.messages(id, t.id);
      expect(chat.messages, isNotEmpty);
      expect(chat.thread.canSend, isFalse);
      await expectLater(api.send(id, t.id, '還在嗎？', 'msg'), throwsA(isA<Exception>()));
      expect((await api.messages(id, t.id)).messages.length, chat.messages.length);
    });

    test('封鎖隱藏對方待回覆的邀請，解除後能接受、傳訊息，重送不重複', () async {
      const id = 'demo-dm-block-invite';
      final api = _demo(id);
      await _join(api);
      final t = (await api.inbox(id)).firstWhere((t) => t.isInvite);
      final cid = t.partner.cid!;
      await api.block(id, cid, true);
      expect((await api.status(id)).unread.invites, 0);
      expect((await api.inbox(id)).any((x) => x.id == t.id), isFalse);
      await expectLater(api.messages(id, t.id), throwsA(isA<Exception>()));
      await expectLater(api.answerInvite(id, t.id, true), throwsA(isA<Exception>()));
      await api.block(id, cid, false);
      expect((await api.status(id)).unread.invites, 1);
      expect((await api.answerInvite(id, t.id, true)).canSend, isTrue);
      expect((await api.status(id)).unread.invites, 0);
      await expectLater(api.answerInvite(id, t.id, false), throwsA(isA<Exception>()));
      final msg = await api.send(id, t.id, '好啊！', 'reply');
      expect((await api.send(id, t.id, '好啊！', 'reply')).id, msg.id);
      await expectLater(api.send(id, t.id, '改過內容', 'reply'), throwsA(isA<Exception>()));
      expect((await api.messages(id, t.id)).messages, hasLength(2));
    });

    test('封鎖已接受的對話會扣掉未讀總數、隱藏來源文章，解除後恢復', () async {
      const id = 'demo-dm-block-chat';
      final api = _demo(id);
      await _join(api);
      final t = (await api.inbox(id)).firstWhere((t) => t.canSend);
      final cid = t.partner.cid!;
      expect(t.postId, isNotNull);
      expect((await api.post(id, t.postId!)).store.cid, cid);
      await api.block(id, cid, true);
      expect((await api.status(id)).unread.messages, 1);
      final closed = (await api.inbox(id)).firstWhere((x) => x.id == t.id);
      expect(closed.state, 'closed');
      expect(closed.partner.cid, isNull);
      expect(closed.partner.name, '無法聯絡的店家');
      expect(closed.partner.intro, isNull);
      expect(closed.partner.area, isEmpty);
      expect(closed.postId, isNull);
      expect(closed.postTitle, isNull);
      await expectLater(api.send(id, t.id, '測試', 'blocked'), throwsA(isA<Exception>()));
      await api.block(id, cid, false);
      expect((await api.status(id)).unread.messages, 2);
      final reopened = (await api.inbox(id)).firstWhere((x) => x.id == t.id);
      expect(reopened.partner.cid, cid);
      expect(reopened.canSend, isTrue);
      expect(reopened.postTitle, t.postTitle);
      await api.send(id, t.id, '收到', 'ok');
      expect((await api.status(id)).unread.messages, 1);
      await api.block(id, cid, true);
      expect((await api.messages(id, t.id)).messages.last.body, '收到');
    });

    test('本店遭婉拒，自回覆起滿 30 天才能重邀，封鎖或重開 API 不重設', () async {
      const id = 'demo-dm-reinvite';
      var now = DateTime.utc(2026, 12, 19);
      final api = _demo(id, now: () => now);
      await _join(api);
      final t = (await api.inbox(id)).firstWhere((t) => t.state == 'declined');
      final cid = t.partner.cid!;
      final refused = throwsA(isA<Exception>().having((e) => e.toString(), '原因', contains('30 天')));
      await expectLater(api.invite(id, cid, '邀請', 'again'), refused);
      await api.block(id, cid, true);
      await api.block(id, cid, false);
      // 示範情境是三天前邀請、兩天前被婉拒，舊邀請先從收件匣消失。
      now = now.add(const Duration(days: 28)).subtract(const Duration(seconds: 1));
      final reopened = _demo(id, now: () => now);
      expect((await reopened.inbox(id)).any((x) => x.id == t.id), isFalse);
      await expectLater(reopened.invite(id, cid, '邀請', 'again'), refused);
      now = now.add(const Duration(seconds: 1));
      expect((await reopened.invite(id, cid, '邀請', 'again')).state, 'invited_out');
    });

    test('本店婉拒對方，仍可主動從對方自己的公開貼文送邀請', () async {
      const id = 'demo-dm-decline';
      final api = _demo(id);
      await _join(api);
      final t = (await api.inbox(id)).firstWhere((t) => t.isInvite);
      final cid = t.partner.cid!;
      expect((await api.answerInvite(id, t.id, false)).state, 'declined');
      expect((await api.status(id)).unread.invites, 0);
      final posts = (await api.feed(id)).posts;
      final other = posts.firstWhere((p) => p.store.cid != cid);
      await expectLater(api.invite(id, cid, '合作', 'i', postId: other.id), throwsA(isA<Exception>()));
      final post = posts.firstWhere((p) => p.store.cid == cid);
      final thread = await api.invite(id, cid, '合作', 'i', postId: post.id);
      expect(thread.state, 'invited_out');
      expect(thread.postTitle, post.title);
      expect((await api.invite(id, cid, '合作', 'i', postId: post.id)).id, thread.id);
      await expectLater(api.invite(id, cid, '再邀', 'i2'), throwsA(isA<Exception>()));
    });

    test('超過 7 天的邀請不列未讀、不能接受，可重新發起，重送舊代號回最新狀態', () async {
      const id = 'demo-dm-expire';
      var now = DateTime.utc(2026, 12, 19);
      final api = _demo(id, now: () => now);
      await _join(api);
      final incoming = (await api.inbox(id)).firstWhere((t) => t.isInvite);
      final outgoing = await api.invite(id, 'demo-mumian', '你好', 'i');
      // 收到的邀請在示範開始前一天送出。
      now = now.add(const Duration(days: 6));
      expect((await api.status(id)).unread.invites, 1);
      now = now.add(const Duration(seconds: 1));
      expect((await api.status(id)).unread.invites, 0);
      await expectLater(api.answerInvite(id, incoming.id, true), throwsA(isA<Exception>()));
      expect((await api.storeCard(id, incoming.partner.cid!)).pair!.state, 'expired');
      await expectLater(api.invite(id, 'demo-mumian', '再邀', 'i2'), throwsA(isA<Exception>()));
      now = now.add(const Duration(days: 1));
      expect((await api.invite(id, 'demo-mumian', '你好', 'i')).state, 'expired');
      final fresh = await api.invite(id, 'demo-mumian', '再邀', 'i2');
      expect(fresh.id, isNot(outgoing.id));
      expect(fresh.state, 'invited_out');
    });

    test('每個對話一分鐘 20 則，重送不佔額度，滿一分鐘恢復', () async {
      const id = 'demo-dm-limit';
      var now = DateTime.utc(2026, 12, 19);
      final api = _demo(id, now: () => now);
      await _join(api);
      final t = (await api.inbox(id)).firstWhere((t) => t.canSend);
      for (var i = 0; i < 20; i++) {
        await api.send(id, t.id, '確認', 'msg-$i');
      }
      await api.send(id, t.id, '確認', 'msg-0');
      await expectLater(api.send(id, t.id, '確認', 'next'), throwsA(isA<Exception>()));
      now = now.add(const Duration(minutes: 1));
      expect((await api.send(id, t.id, '確認', 'next')).createdAt, now);
    });
  });

  group('商圈貼文照片', () {
    test('舊版無照片欄位預設 0，更新貼文狀態保留張數', () {
      expect(CommunityPost.fromJson({'id': 'p'}).photoCount, 0);
      final p = CommunityPost.fromJson({'id': 'p', 'photo_count': 2});
      expect(p.copyWith(status: 'solved').photoCount, 2);
    });

    test('限制 1 至 3 張 JPEG，超過單張容量或格式不符不建立貼文', () async {
      final api = _demo('demo-photos-check');
      await _join(api);
      final image = _jpeg();
      final large = Uint8List(communityPhotoMaxBytes + 1)
        ..setAll(0, image)
        ..setAll(communityPhotoMaxBytes - 1, [0xff, 0xd9]);
      for (final invalid in <List<Uint8List>>[
        [],
        List.filled(4, image),
        [Uint8List(0)],
        [Uint8List(50)],
        [image, large]
      ]) {
        await expectLater(_publish(api, invalid), throwsA(isA<Exception>()));
      }
      expect((await api.feed(api.m.storeId, mine: true)).posts, hasLength(1), reason: '只有本來就在的那一篇');
      final created = await _publish(api, List.filled(3, image));
      expect(created.photoCount, 3);
      expect((await api.postPhotos(api.m.storeId, created.id)).length, 3);
    });

    test('照片複製、重送、刪除、店家與角色隔離，封鎖後名片不列出貼文且圖片不可讀', () async {
      const id = 'demo-photo-a';
      const otherId = 'demo-photo-b';
      final a = _demo(id);
      final b = _demo(otherId);
      await _join(a);
      await _join(b);
      final bytes = _jpeg();
      final post = await _publish(a, [bytes], clientId: 'same');
      bytes[0] = 0;
      expect((await _publish(a, [_jpeg()], clientId: 'same')).id, post.id);
      expect((await _publish(b, [_jpeg()], clientId: 'same')).id, isNot(post.id));
      expect((await a.feed(id, mine: true)).posts.first.photoCount, 1);
      final firstRead = (await a.postPhotos(id, post.id)).single;
      expect(firstRead, orderedEquals(_jpeg()));
      firstRead[1] = 0;
      expect((await a.postPhotos(id, post.id)).single, orderedEquals(_jpeg()));
      await expectLater(b.postPhotos(id, post.id), throwsA(isA<Exception>()));
      await expectLater(b.postPhotos(otherId, post.id), throwsA(isA<Exception>()));
      await expectLater(_demo(id, role: Role.staff).postPhotos(id, post.id), throwsA(isA<Exception>()));
      await a.deletePost(id, post.id);
      await expectLater(a.postPhotos(id, post.id), throwsA(isA<Exception>()));
      final otherPost = (await a.feed(id)).posts.first;
      expect(await a.postPhotos(id, otherPost.id), isEmpty);
      await a.block(id, otherPost.store.cid!, true);
      expect((await a.storeCard(id, otherPost.store.cid!)).posts, isEmpty);
      await expectLater(a.postPhotos(id, otherPost.id), throwsA(isA<Exception>()));
    });
  });

  test('送出後輸入框：沒改過清空、多打的留著、整個改掉不動', () {
    expect(communityAfterSent('週六可以嗎', '週六可以嗎'), '');
    expect(communityAfterSent('週六可以嗎 ', '週六可以嗎'), '');
    expect(communityAfterSent('週六可以嗎 還有週日', '週六可以嗎'), '還有週日');
    expect(communityAfterSent('改成週日', '週六可以嗎'), isNull);
  });

  group('12/20 介面修正', () {
    test('範本填一半：空的那一行要填好或刪掉', () {
      expect(communityPostProblems(category: 'help', title: '缺人', body: '希望協助的事：洗杯\n區域：\n最晚回覆時間：週四')['body'], '「區域」還沒填，填好或刪掉這一行');
      expect(communityPostProblems(category: 'help', title: '缺人', body: '希望協助的事：洗杯\n區域：大同區\n最晚回覆時間：週四'), isEmpty);
      expect(communityPostProblems(category: 'help', title: '缺人', body: '希望協助的事：\n區域：\n最晚回覆時間：')['body'], '請先填寫範本內容');
    });

    test('區域：拆回縣市和區，臺和空白也認得；對不上回 null', () {
      expect(splitTwArea('台北市大同區'), ('台北市', '大同區'));
      expect(splitTwArea('臺南市 中西區'), ('台南市', '中西區'));
      expect(splitTwArea('新竹縣竹北市'), ('新竹縣', '竹北市'));
      expect(splitTwArea('大同區'), isNull);
      expect(splitTwArea('台北市不存在區'), isNull);
      for (final e in twDistricts.entries) {
        for (final d in e.value) {
          expect('${e.key}$d'.length, lessThanOrEqualTo(12), reason: '名片區域最多 12 個字');
          expect(communityCardProblems(name: '店', area: '${e.key}$d', kind: 'bar'), isEmpty, reason: '${e.key}$d');
        }
      }
    });

    test('對話日期分隔：今天、昨天、月日星期、跨年加年份', () {
      final now = DateTime(2026, 12, 20, 18);
      expect(communityDayLabel(DateTime(2026, 12, 20, 9), now: now), '今天');
      expect(communityDayLabel(DateTime(2026, 12, 19, 23), now: now), '昨天');
      expect(communityDayLabel(DateTime(2026, 12, 18, 9), now: now), '12/18（五）');
      expect(communityDayLabel(DateTime(2025, 12, 31, 9), now: now), '2025/12/31（三）');
    });
  });

  group('B 批（ops 0334）：徵求欄位、名片、同區、名錄、回覆', () {
    test('徵求欄位：解析、送出格式、卡片文字', () {
      final n = CommunityNeed.fromJson({'on': '2026-12-26', 'time': ' 18:00–23:00 ', 'people': 2, 'pay': '時薪 220'})!;
      expect(n.dateLabel, '12/26（六）');
      expect(n.parts, ['12/26（六）', '18:00–23:00', '2 位', '時薪 220']);
      expect(n.toJson(), {'on': '2026-12-26', 'time': '18:00–23:00', 'people': 2, 'pay': '時薪 220'});
      expect(CommunityNeed.fromJson({'on': null, 'time': ''}), isNull, reason: '都沒填當作沒有');
      final p = CommunityPost.fromJson({
        'id': 'p',
        'category': 'help',
        'status': 'open',
        'need': {'people': 1},
        'expired': true
      });
      expect(p.need!.people, 1);
      expect(p.expired, isTrue);
      expect(p.copyWith(status: 'solved').expired, isFalse, reason: '改成已解決就不算過期');
    });

    test('徵求欄位檢查：時間格式不算電話，日期限今天到 120 天', () {
      final today = DateTime(2026, 12, 20);
      expect(communityNeedProblems(const CommunityNeed(time: '18:00–02:00'), today: today), isEmpty);
      expect(communityNeedProblems(const CommunityNeed(time: '１８：００–２３：００'), today: today), isEmpty);
      expect(communityNeedProblems(const CommunityNeed(time: '打 0912345678'), today: today)['time'], '不能放網址或電話');
      expect(communityNeedProblems(const CommunityNeed(pay: 'line.me/x'), today: today)['pay'], '不能放網址或電話');
      expect(communityNeedProblems(CommunityNeed(on: DateTime(2026, 12, 19)), today: today)['on'], isNotNull);
      expect(communityNeedProblems(CommunityNeed(on: DateTime(2027, 4, 19)), today: today)['on'], isNull);
      expect(communityNeedProblems(CommunityNeed(on: DateTime(2027, 4, 20)), today: today)['on'], isNotNull);
      expect(communityNeedProblems(const CommunityNeed(people: 21), today: today)['people'], isNotNull);
    });

    test('名片營業時間和 IG 檢查', () {
      expect(communityCardMoreProblems(hours: '18:00–02:00，週一休', ig: '@demo.bar_tw'), isEmpty);
      expect(communityCardMoreProblems(hours: '訂位 0225551234')['hours'], '不能放網址或電話');
      expect(communityCardMoreProblems(hours: '晚' * 25)['hours'], '最多 24 個字');
      expect(communityCardMoreProblems(ig: 'bad ig')['ig'], isNotNull);
      final c = CommunityStoreCard.fromJson({
        'store': {'cid': 'x', 'name': '河岸', 'area': '台北市大同區', 'kind': 'bakery'},
        'hours': '07:00–19:00',
        'ig': 'riverside',
        'blocked': false,
      });
      expect(c.store.hours, '07:00–19:00');
      expect(c.store.ig, 'riverside');
    });

    test('同區：縣市要一樣，台臺通用，舊名片只寫區也算', () {
      expect(communitySameArea('臺北市中山區', '台北市中山區'), isTrue);
      expect(communitySameArea('基隆市中山區', '台北市中山區'), isFalse);
      expect(communitySameArea('中山區', '台北市中山區'), isTrue);
      expect(communitySameArea('', '台北市中山區'), isFalse);
    });

    test('留言的回覆對象', () {
      final c = CommunityComment.fromJson({
        'id': 'c2',
        'body': '好',
        'mine': true,
        'store': {'name': '本店'},
        'reply_to': {
          'id': 'c1',
          'store': {'cid': 'n', 'name': '晚安滷味'}
        },
      });
      expect(c.replyToId, 'c1');
      expect(c.replyToStore!.name, '晚安滷味');
      expect(CommunityComment.fromJson({'id': 'c3', 'store': null}).replyToId, isNull);
    });

    test('示範版：徵求欄位、同區、搜尋、回覆、名錄、營業時間', () async {
      final api = _demo('demo-b');
      await api.join('demo-b', name: '示範酒吧', area: '台北市大同區', kind: 'bar', rulesVersion: DemoCommunityApi.rulesVersion);
      final all = await api.feed('demo-b');
      final help = all.posts.firstWhere((p) => p.title.startsWith('週六晚上缺一位內場'));
      expect(help.need!.people, 1);
      expect(all.posts.any((p) => p.expired), isTrue, reason: '示範一篇過期的徵求');
      final local = await api.feed('demo-b', local: true);
      expect(local.posts.map((p) => p.store.area).toSet(), {'台北市大同區'});
      expect((await api.feed('demo-b', q: '製冰機')).posts.single.title, '收一台二手製冰機');
      await expectLater(api.feed('demo-b', q: '字' * 31), throwsA(isA<Exception>()));

      final post = await api.post('demo-b', help.id);
      final first = post.commentList.first;
      final mine = await api.addComment('demo-b', help.id, '我們也可以', communityClientId(), replyTo: first.id);
      expect(mine.replyToStore!.name, first.store.name);
      await expectLater(api.addComment('demo-b', help.id, '回覆不存在的', communityClientId(), replyTo: 'nope'), throwsA(isA<Exception>()));

      final created = await api.createPost('demo-b',
          category: 'help', title: '週日缺外場', body: '會點餐就可以', clientId: communityClientId(), need: const CommunityNeed(people: 2));
      expect(created.need!.people, 2);
      final news = await api.createPost('demo-b',
          category: 'news', title: '新品上市', body: '冬季限定熱紅酒', clientId: communityClientId(), need: const CommunityNeed(people: 2));
      expect(news.need, isNull, reason: '分享不帶徵求欄位');

      final dir = await api.directory('demo-b');
      expect(communitySameArea(dir.first.store.area, '台北市大同區'), isTrue, reason: '同區排前面');
      expect((await api.directory('demo-b', kind: 'cafe')).every((e) => e.store.kind == 'cafe'), isTrue);
      expect((await api.directory('demo-b', area: '台北市萬華區')).single.store.name, '晚安滷味');
      await api.block('demo-b', 'demo-night', true);
      expect((await api.directory('demo-b')).any((e) => e.store.cid == 'demo-night'), isFalse, reason: '封鎖的不列');

      final card = await api.saveCardMore('demo-b', hours: '18:00–02:00', ig: '@demo.bar', expect: (null, null));
      expect(card!.ig, 'demo.bar');
      await api.saveCard('demo-b', name: '示範酒吧', area: '台北市大同區', kind: 'bar');
      expect((await api.status('demo-b')).card!.hours, '18:00–02:00', reason: '改名片不會清掉營業時間');
      await expectLater(api.saveCardMore('demo-b', hours: '訂位 0225551234', expect: ('18:00–02:00', 'demo.bar')), throwsA(isA<Exception>()));
      await expectLater(api.saveCardMore('demo-b', hours: '19:00 開', expect: (null, null)), throwsA(isA<Exception>()), reason: '別人先改過就不存');
    });
  });

  group('修好＋小改動（ops 0359，老闆 2026-12-23）', () {
    test('店型照開店時選的帶（原本一律先選酒吧）；沒有店型就空著讓老闆選', () {
      expect(['bar', 'cafe', 'restaurant', 'drink', 'other', null].map(communityKindOf),
          ['bar', 'cafe', 'restaurant', 'drink', 'breakfast', '']);
      expect([communityKinds['breakfast'], communityKinds['drink']], ['早餐小吃', '飲料店']);
      for (final k in ['breakfast', 'drink']) {
        expect(communityCardProblems(name: '店', area: '台北市大同區', kind: k), isEmpty);
      }
      expect(communityCardProblems(name: '店', area: '台北市大同區', kind: '').keys, ['kind']);
    });

    test('地址裡的縣市和區；認不出來就空著', () {
      expect(twAreaOf('台北市大同區示範路 8 號'), '台北市大同區');
      expect(twAreaOf('103 臺北市 大同區示範路 8 號 2 樓'), '台北市大同區');
      expect(twAreaOf('桃園市桃園區示範路'), '桃園市桃園區');
      expect(twAreaOf('新竹縣竹北市示範路'), '新竹縣竹北市');
      for (final a in [null, '', '示範路 8 號', '大同區示範路', 'No. 8, Demo Rd., Taipei', '台北市示範路']) {
        expect(twAreaOf(a), isNull, reason: '$a');
      }
    });

    test('還沒加入：各區有幾家店、同區幾家', () {
      final s = CommunityStatus.fromJson({
        'available': true,
        'role': 'owner',
        'joined': false,
        'areas': {'台北市大同區': 3, '大同區': 1, '台北市中山區': 2},
        'address': ' 台北市大同區示範路 8 號 ',
      });
      expect([s.storeCount, s.storesNear('台北市大同區'), s.storesNear('新北市板橋區')], [6, 4, 0], reason: '舊名片只寫區也算同區');
      expect(s.address, '台北市大同區示範路 8 號');
      expect(CommunityStatus.fromJson({'available': true}).storeCount, 0, reason: '舊的資料庫沒有這一欄');
    });

    test('徵求填了日期和時段，內容可以不寫；其他情況照舊要寫', () {
      final need = CommunityNeed(on: DateTime(2026, 12, 25), time: '18:00–23:00');
      String? body(String? category, String text, CommunityNeed? n) =>
          communityPostProblems(category: category, title: '後天缺外場', body: text, need: n)['body'];
      expect(body('help', '', need), isNull);
      expect(body('help', '', CommunityNeed(on: need.on)), contains('日期和時段都填了，這裡可以空著'));
      expect(body('help', '', const CommunityNeed(time: '晚上')), isNotNull);
      expect(body('collab', '', need), '內容要 1 到 500 個字');
      expect(body('help', '字' * 501, need), isNotNull);
      expect(communityPostProblems(category: 'help', title: 'www.example.com', body: '', need: need)['body'], '只有網址不能發，請說明一下是什麼');
    });

    test('三天內要用人：今天到三天後（跟資料庫 app.community_urgent_push 一樣）', () {
      bool urgent(DateTime? on) => CommunityNeed(on: on).urgent(today: DateTime(2026, 12, 30, 22));
      expect([for (final d in [29, 30, 31]) urgent(DateTime(2026, 12, d))], [false, true, true]);
      expect([for (final d in [1, 2, 3]) urgent(DateTime(2027, 1, d))], [true, true, false], reason: '跨年照算');
      expect(urgent(null), isFalse);
    });

    test('改貼文：原本的日期剛好過了，只改錯字也存得了；改成別的過去日期照樣擋', () {
      final today = DateTime(2026, 12, 23), old = DateTime(2026, 12, 22);
      expect(communityNeedProblems(CommunityNeed(on: old), today: today, keep: old), isEmpty);
      expect(communityNeedProblems(CommunityNeed(on: DateTime(2026, 12, 21)), today: today, keep: old)['on'], isNotNull);
    });

    test('私訊的按鈕照「聊到哪」寫；被婉拒的 30 天內不能按', () {
      final now = DateTime(2026, 12, 23, 12);
      CommunityPair pair(String state, [DateTime? again]) => CommunityPair(threadId: 't', state: state, againAt: again);
      expect(communityTalk(null, interested: true), (label: '我有興趣', open: false, wait: null));
      expect(communityTalk(null), (label: '私訊這家店', open: false, wait: null));
      expect(communityTalk(pair('accepted'), interested: true), (label: '打開對話', open: true, wait: null));
      expect(communityTalk(pair('invited_out'), interested: true), (label: '已邀請，等對方回覆', open: true, wait: null));
      expect(communityTalk(pair('invited_in')).open, isTrue);
      expect(communityTalk(pair('expired'), interested: true).label, '我有興趣', reason: '過期的可以重新邀');
      final again = DateTime(2027, 1, 20);
      expect(communityTalk(pair('declined', again), now: now).wait, again);
      expect(communityTalk(pair('declined', DateTime(2026, 12, 1)), now: now).wait, isNull);
      expect(communityTalk(pair('declined'), now: now), (label: '私訊這家店', open: false, wait: null), reason: '是本店婉拒對方：本店可以主動邀');
    });

    test('貼文、留言、對話、未讀提醒：從資料庫的格式讀出來', () {
      final p = CommunityPost.fromJson({
        'id': 'p1',
        'category': 'help',
        'edited': true,
        'rev': '2026-12-23T04:00:00.123456+00:00',
        'notify_at': '2026-12-24T00:00:00+00:00',
        'thread': {'id': 't1', 'state': 'declined', 'again_at': '2027-01-20T04:00:00+00:00'},
        'comment_list': [
          {'id': 'c1', 'new': true},
          {'id': 'c2'}
        ],
      });
      expect([p.edited, p.rev, p.pair!.state, p.pair!.againAt!.toUtc().day], [true, '2026-12-23T04:00:00.123456+00:00', 'declined', 20]);
      expect(p.notifyAt!.toUtc(), DateTime.utc(2026, 12, 24));
      expect(p.commentList.map((c) => c.isNew), [true, false]);
      expect(p.copyWith(status: 'solved').closed, isTrue);
      final old = CommunityPost.fromJson({'id': 'p2'});
      expect([old.edited, old.rev, old.pair, old.notifyAt, old.closed], [false, null, null, null, false], reason: '舊的資料庫沒有這些欄位');
      expect(CommunityThread.fromJson({'id': 't', 'accepted_new': true}).acceptedNew, isTrue);
      final u = CommunityUnseen.fromJson({
        'post': {'id': 'p1', 'title': '一起做聖誕套餐'},
        'kind': 'reply',
        'count': 2,
        'at': '2026-12-23T04:00:00+00:00',
        'store': {'cid': 'x', 'name': '河岸麵包坊'},
        'body': '下週二方便嗎？',
      });
      expect([u.postId, u.reply, u.count, u.store.name], ['p1', true, 2, '河岸麵包坊']);
    });

    test('示範版：對方接受邀請、回覆本店、本店貼文的新留言，看過就消', () async {
      const id = 'demo-354-unseen';
      final api = _demo(id);
      await _join(api);
      Future<List<int>> unread() async {
        final u = (await api.status(id)).unread;
        return [u.invites, u.messages, u.comments, u.replies];
      }

      expect(await unread(), [1, 2, 1, 1]);
      final list = await api.unseen(id);
      expect(list.map((u) => '${u.store.name}/${u.reply}/${u.count}'), ['河岸麵包坊/true/1', '轉角咖啡/false/1'], reason: '新的在上面');

      // 別家店的貼文：只有回覆本店的那一則標新的
      final other = await api.post(id, list.first.postId);
      expect([for (final c in other.commentList) if (c.isNew) c.body], ['太好了，下週二下午方便過來試吃嗎？']);
      expect(other.pair!.state, 'invited_in', reason: '那家店也邀請了本店：按鈕要寫去回覆');
      expect(await unread(), [1, 2, 1, 0]);
      expect((await api.post(id, list.first.postId)).commentList.any((c) => c.isNew), isFalse);

      // 本店的貼文：直接打開就消，不用從「我發的貼文」
      final mine = await api.post(id, list.last.postId);
      expect([mine.mine, mine.pair, mine.commentList.single.isNew], [true, null, true]);
      expect(await unread(), [1, 2, 0, 0]);
      expect(await api.unseen(id), isEmpty);

      final accepted = (await api.inbox(id)).firstWhere((t) => t.acceptedNew);
      expect([accepted.partner.name, accepted.unread], ['日出蛋餅', 1]);
      await api.messages(id, accepted.id);
      expect(await unread(), [1, 1, 0, 0]);
    });

    test('示範版：封鎖回覆的店就不提醒，解除後回來', () async {
      const id = 'demo-354-block';
      final api = _demo(id);
      await _join(api);
      await api.block(id, 'demo-riverside', true);
      expect((await api.status(id)).unread.replies, 0);
      expect((await api.unseen(id)).any((u) => u.reply), isFalse);
      await api.block(id, 'demo-riverside', false);
      expect((await api.status(id)).unread.replies, 1);
    });

    test('示範版：三天內缺人馬上通知；半夜的等到早上 8 點；一天只通知一次；四天後的不通知', () async {
      const id = 'demo-354-urgent';
      var now = DateTime(2026, 12, 23, 15);
      final api = _demo(id, now: () => now);
      await _join(api);
      var n = 0;
      Future<CommunityPost> need(int days) => api.createPost(id,
          category: 'help',
          title: '缺一位外場 ${++n}',
          body: '',
          clientId: 'n$n',
          need: CommunityNeed(on: DateTime(now.year, now.month, now.day + days), time: '18:00–23:00'));
      // 日期的檢查用今天：測試的「今天」只比真的今天早或晚幾天時才準，所以用真的今天往後算
      final real = zgNow();
      now = DateTime(real.year, real.month, real.day, 15);
      expect((await need(4)).notifyAt, isNull);
      expect((await need(2)).notifyAt, now);
      expect((await need(1)).notifyAt, isNull, reason: '24 小時內通知過了');
      now = DateTime(real.year, real.month, real.day + 1, 23, 30);
      expect((await need(2)).notifyAt, DateTime(real.year, real.month, real.day + 2, 8));
      now = DateTime(real.year, real.month, real.day + 3, 2);
      expect((await need(1)).notifyAt, DateTime(real.year, real.month, real.day + 3, 8));
    });

    test('示範版：貼文可以改、標改過；別人先改過就不存；改成三天內這時才通知', () async {
      const id = 'demo-354-edit';
      final real = zgNow();
      final now = DateTime(real.year, real.month, real.day, 15);
      final api = _demo(id, now: () => now);
      await _join(api);
      final p = await api.createPost(id, category: 'help', title: '缺外場', body: '端盤', clientId: 'p');
      expect([p.edited, p.rev, p.notifyAt], [false, isNotNull, null]);
      final need = CommunityNeed(on: DateTime(real.year, real.month, real.day + 2), time: '晚上');
      final next = await api.editPost(id, p, title: '缺兩位外場', body: '', need: need);
      expect([next.id, next.title, next.body, next.edited, next.need!.time, next.notifyAt], [p.id, '缺兩位外場', '', true, '晚上', now]);
      await expectLater(api.editPost(id, p, title: '舊畫面', body: '再存'),
          throwsA(isA<Exception>().having((e) => '$e', '原因', contains('有人改過'))));
      final other = (await api.feed(id)).posts.firstWhere((x) => !x.mine);
      await expectLater(api.editPost(id, other, title: '改別人的', body: '不行'), throwsA(isA<Exception>()));
      await expectLater(api.editPost(id, next, title: '', body: '沒有標題', need: need), throwsA(isA<Exception>()));
      final same = await api.editPost(id, next, title: next.title, body: next.body, need: need);
      expect(same.rev, next.rev, reason: '什麼都沒改');
    });

    test('示範版：沒寫日期的徵求 30 天後收起來；按還在找再放 30 天，不標改過', () async {
      const id = 'demo-354-renew';
      var now = zgNow();
      final api = _demo(id, now: () => now);
      await _join(api);
      final p = await api.createPost(id, category: 'help', title: '長期找假日外場', body: '會一點英文', clientId: 'p');
      final c = await api.createPost(id, category: 'collab', title: '找聯名', body: '茶飲配甜點', clientId: 'c');
      now = now.add(const Duration(days: 29));
      expect((await api.post(id, p.id)).expired, isFalse);
      now = now.add(const Duration(days: 2));
      final old = await api.post(id, p.id);
      expect([old.expired, old.closed, (await api.post(id, c.id)).expired], [true, true, false], reason: '合作不會過期');
      final again = await api.editPost(id, old, title: old.title, body: old.body);
      expect([again.expired, again.edited], [false, false]);
      now = now.add(const Duration(days: 31));
      expect((await api.post(id, p.id)).expired, isTrue);
    });

    test('示範版：刪掉的不算進 5 篇；連刪掉的一起最多 10 篇', () async {
      const id = 'demo-354-limit';
      final api = _demo(id);
      await _join(api);
      var n = 0;
      Future<CommunityPost> post() => api.createPost(id, category: 'news', title: '分享 ${++n}', body: '內容', clientId: 'p$n');
      for (var i = 0; i < 5; i++) {
        await api.deletePost(id, (await post()).id);
      }
      for (var i = 0; i < 5; i++) {
        await post();
      }
      await expectLater(post(), throwsA(isA<Exception>().having((e) => '$e', '原因', contains('5 篇'))));
      for (final p in (await api.feed(id, mine: true)).posts.take(5).toList()) {
        await api.deletePost(id, p.id);
      }
      await expectLater(post(), throwsA(isA<Exception>().having((e) => '$e', '原因', contains('刪太多次'))));
    });

    test('示範版：搜店名找得到那家店的貼文；名錄可以打字找', () async {
      const id = 'demo-354-search';
      final api = _demo(id);
      await _join(api);
      expect((await api.feed(id, q: '木棉')).posts.map((p) => p.store.name).toSet(), {'木棉小館'});
      expect((await api.directory(id, q: '蛋餅')).single.store.name, '日出蛋餅');
      expect((await api.directory(id, q: '座位可以借')).single.store.name, '日出蛋餅', reason: '介紹也找');
      expect(await api.directory(id, q: '木棉', kind: 'cafe'), isEmpty);
      await expectLater(api.directory(id, q: '字' * 31), throwsA(isA<Exception>()));
    });

    test('示範版：加入前看得到各區家數和地址，加入後就沒有', () async {
      const id = 'demo-354-areas';
      final api = _demo(id);
      final s = await api.status(id);
      expect([s.storeCount, s.storesNear('台北市大同區'), twAreaOf(s.address)], [7, 3, '台北市大同區']);
      await _join(api);
      final joined = await api.status(id);
      expect([joined.storeCount, joined.address], [0, null]);
    });
  });
}
