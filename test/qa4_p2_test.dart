// 第四份報告剩下的（公版試用）：不用瀏覽器的部分。人名都是示範資料（虛構）。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/invite_link.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/schedule_health.dart';
import 'package:yincheng_ops/data/shift_planner.dart';

ShiftPerson _p(String id, {String kind = 'full'}) =>
    ShiftPerson(id: id, name: id, kind: kind);

void main() {
  group('Q24 換班：正職的班換成空白要提醒', () {
    final month = DateTime(2027, 3);
    ShiftMonth data(Map<String, Map<int, String>> marks,
            {List<ShiftPerson>? people}) =>
        ShiftMonth(month, people ?? [_p('甲'), _p('乙', kind: 'part')], marks,
            const {}, const {}, const []);

    test('正職 V 跟兼職的空白對調：正職那天變空白，提醒（level 1）', () {
      final d = data({
        '甲': {5: 'V'},
        '乙': {}
      });
      final issues = swapIssues(
          data: d,
          setup: const ShiftPlanSetup(),
          aPerson: '甲',
          aDay: 5,
          bPerson: '乙',
          bDay: 5);
      final blank = issues.where((i) => i.code == 'blank').toList();
      expect(blank, hasLength(1));
      expect(blank.single.level, 1);
      expect(blank.single.personId, '甲');
      expect(blank.single.text, contains('3/5 換成空白'));
    });

    test('正職自己的 V 換到自己的空白那天：原本那天變空白，提醒', () {
      final d = data({
        '甲': {5: 'V'}
      });
      final issues = swapIssues(
          data: d,
          setup: const ShiftPlanSetup(),
          aPerson: '甲',
          aDay: 5,
          bPerson: '甲',
          bDay: 6);
      expect(issues.where((i) => i.code == 'blank').single.days, [5]);
    });

    test('換成「休」、兼職變空白、排班時當兼職排的正職：都不提醒', () {
      expect(
          swapIssues(
                  data: data({
                    '甲': {5: 'V'},
                    '乙': {5: '休'}
                  }, people: [
                    _p('甲'),
                    _p('乙')
                  ]),
                  setup: const ShiftPlanSetup(),
                  aPerson: '甲',
                  aDay: 5,
                  bPerson: '乙',
                  bDay: 5)
              .where((i) => i.code == 'blank'),
          isEmpty);
      expect(
          swapIssues(
                  data: data({
                    '乙': {5: 'V'}
                  }),
                  setup: const ShiftPlanSetup(),
                  aPerson: '乙',
                  aDay: 5,
                  bPerson: '乙',
                  bDay: 6)
              .where((i) => i.code == 'blank'),
          isEmpty,
          reason: '兼職本來就常常空白');
      const asPart =
          ShiftPlanSetup(rules: {'甲': ShiftRule(personId: '甲', planAsPart: true)});
      expect(
          swapIssues(
                  data: data({
                    '甲': {5: 'V'}
                  }),
                  setup: asPart,
                  aPerson: '甲',
                  aDay: 5,
                  bPerson: '甲',
                  bDay: 6)
              .where((i) => i.code == 'blank'),
          isEmpty);
    });
  });

  group('Q25 班表上已經有邀請碼的人', () {
    final now = DateTime(2027, 3, 10, 12);
    MemberInvite inv(String id, {String? person, String? mode = 'person', bool kiosk = false, int days = 14}) => MemberInvite(
        id: id,
        displayName: id,
        role: Role.parttime,
        createdAt: now,
        expiresAt: now.add(Duration(days: days)),
        kiosk: kiosk,
        shiftMode: mode,
        shiftPersonId: person);

    test('還沒過期、指定這個人的邀請碼才算', () {
      final list = [
        inv('a', person: 'p1'),
        inv('b', person: 'p2', days: -1), // 過期
        inv('c', person: 'p3', mode: 'new'), // 加入後新增到班表，不是對到這個人
        inv('d', person: 'p4', kiosk: true), // 打卡平板
      ];
      expect(pendingInviteFor(list, 'p1', now: now)?.id, 'a');
      expect(pendingInviteFor(list, 'p2', now: now), isNull);
      expect(pendingInviteFor(list, 'p3', now: now), isNull);
      expect(pendingInviteFor(list, 'p4', now: now), isNull);
      expect(pendingInviteFor(list, 'p9', now: now), isNull);
    });

    test('寫幾號到期', () {
      expect(pendingInviteNote(inv('a', person: 'p1')), '已經發過邀請碼，3/24 到期');
    });
  });
}
