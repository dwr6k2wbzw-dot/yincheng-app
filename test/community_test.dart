// 掌櫃商圈第 1 階段（ops 0305）：名片檢查跟資料庫一樣、狀態解析（畫面在 community_screen_test.dart，要用瀏覽器跑）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/community.dart';

void main() {
  group('名片檢查（跟資料庫 0305 一樣）', () {
    test('正常的名片沒有問題', () {
      expect(
          communityCardProblems(
              name: '示範酒吧', area: '台北市大同區', kind: 'bar', intro: '老房子裡的調酒'),
          isEmpty);
    });
    test('店名、區域、類型、介紹各自擋', () {
      final p = communityCardProblems(
          name: '', area: '大同區民生西路1號', kind: 'club', intro: 'x' * 41);
      expect(p.keys.toSet(), {'name', 'area', 'kind', 'intro'});
    });
    test('區域有全形數字也擋', () {
      expect(communityCardProblems(name: '店', area: '大同區３號', kind: 'bar').keys,
          ['area']);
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
        'card': {
          'name': '示範酒吧',
          'area': '台北市大同區',
          'kind': 'bar',
          'intro': '',
          'status': 'active'
        },
        'managers': [
          {'user_id': 'u1', 'name': '店長小美', 'on': true},
          {'user_id': 'u2', 'name': '店長阿明', 'on': false},
        ],
      });
      expect(s.isOwner, isTrue);
      expect(s.card!.shortArea, '大同區');
      expect(s.card!.kindLabel, '酒吧');
      expect(s.card!.intro, isNull, reason: '空白介紹當作沒有');
      expect(s.managers.map((m) => '${m.name}:${m.on}'),
          ['店長小美:true', '店長阿明:false']);
    });
  });
}
