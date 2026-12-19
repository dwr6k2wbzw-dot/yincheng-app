// 掌櫃商圈第 1 階段（ops 0305）：名片檢查跟資料庫一樣、狀態解析（畫面在 community_screen_test.dart，要用瀏覽器跑）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/community.dart';
import 'package:yincheng_ops/data/models.dart';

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
        'rules_version': '2026-12-v1',
        'rules_ok': false,
        'suspended_until': '2026-12-26T06:00:00+00:00',
        'push': {'available': true, 'on': true},
      });
      expect([s.rulesOk, s.pushAvailable, s.pushOn, s.canWrite], [false, true, true, false]);
      expect(s.suspendedUntil!.toUtc(), DateTime.utc(2026, 12, 26, 6));
      final ok = CommunityStatus.fromJson({'available': true, 'rules_ok': true, 'suspended_until': null, 'push': {'available': false}});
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
      expect(CommunityUnread.fromJson({'invites': 1, 'messages': 2, 'comments': 3}).inbox, 3);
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
      expect(feed.posts.length, 4);
      expect(feed.posts.first.title, '週六晚上缺一位內場，有人可以支援嗎');
      final s = await api.status('demo-p2');
      expect([s.unread.invites, s.unread.messages], [1, 1]);

      final id = communityClientId();
      final a = await api.createPost('demo-p2', category: 'help', title: '缺人', body: '週日早上', clientId: id);
      final b = await api.createPost('demo-p2', category: 'help', title: '缺人', body: '週日早上', clientId: id);
      expect(a.id, b.id);
      expect((await api.feed('demo-p2', mine: true)).posts.length, 1);

      await api.block('demo-p2', 'demo-mumian', true);
      expect((await api.feed('demo-p2')).posts.any((p) => p.store.name == '木棉小館'), isFalse);
      await expectLater(api.invite('demo-p2', 'demo-mumian', '嗨', communityClientId()), throwsA(isA<Exception>()));
      await api.block('demo-p2', 'demo-mumian', false);
      final t = await api.invite('demo-p2', 'demo-mumian', '嗨', communityClientId());
      expect(t.state, 'invited_out');
      await expectLater(api.send('demo-p2', t.id, '在嗎', communityClientId()), throwsA(isA<Exception>()));
    });
  });

  test('送出後輸入框：沒改過清空、多打的留著、整個改掉不動', () {
    expect(communityAfterSent('週六可以嗎', '週六可以嗎'), '');
    expect(communityAfterSent('週六可以嗎 ', '週六可以嗎'), '');
    expect(communityAfterSent('週六可以嗎 還有週日', '週六可以嗎'), '還有週日');
    expect(communityAfterSent('改成週日', '週六可以嗎'), isNull);
  });
}
