// 第四份報告剩下的（公版試用）：不用瀏覽器的部分。人名都是示範資料（虛構）。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/invite_link.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/staff_import.dart';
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

    test('寫幾號到期；過了寫過期了', () {
      // 照現在的時間算：寫死日期的話，過了那天就會寫「過期了」（日期預演 2027/4/1 沒過，2026-12-29）
      String note(int days) {
        final now = DateTime.now(), at = now.add(Duration(days: days));
        final i = MemberInvite(id: 'a', displayName: 'a', role: Role.parttime, createdAt: now, expiresAt: at);
        return pendingInviteNote(i).replaceFirst('${at.month}/${at.day}', '那一天');
      }

      expect(note(3), '已經發過邀請碼，那一天 到期');
      expect(note(-3), '已經發過邀請碼，那一天 過期了');
    });
  });

  group('Q26 示範版建立新月份薪資：勞保、健保帶上個月的（同正式 payroll_prepare）', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('自己開的新店：上個月改過的勞保、健保、眷屬健保帶到下個月；全勤從 0 開始；日薪不帶', () async {
      final repo = DemoRepository();
      await repo.signUp('new@demo', 'password123');
      final store = await repo.signupCreateStore('晨光咖啡', '阿光');
      await repo.importStaff(store, const [
        StaffImportRow(line: 2, name: '阿德', kind: '正職', hireDate: '2026-01-01', payType: '月薪', amount: '32000'),
        StaffImportRow(line: 3, name: '小日', kind: '兼職', hireDate: '2026-01-01', payType: '日薪', amount: '1500'),
      ], null, 'req-q26');
      final now = DateTime.now();
      final m1 = DateTime(now.year, now.month - 2), m2 = DateTime(now.year, now.month - 1);
      final people = (await repo.shiftMonth(store, m1)).people;
      final de = people.singleWhere((x) => x.name == '阿德'), day = people.singleWhere((x) => x.name == '小日');
      await repo.preparePayroll(store, m1);
      await repo.savePayrollEntry(store, de.id, m1,
          extras: const PayExtras(attendanceBonus: 500, laborIns: 802, healthIns: 495, dependentsIns: 495));
      await repo.preparePayroll(store, m2);
      final rows = {for (final r in await repo.payrollMonth(store, m2)) r.personId: r};
      expect(rows[de.id]!.extras.laborIns, 802);
      expect(rows[de.id]!.extras.healthIns, 495);
      expect(rows[de.id]!.extras.dependentsIns, 495);
      expect(rows[de.id]!.extras.attendanceBonus, 0, reason: '全勤每個月重新填（正式也是從 0 開始）');
      expect(rows[day.id]!.extras.laborIns, 0);
      expect(rows[day.id]!.extras.healthIns, 0);
    });

    test('範例店：上個月改過的帶到下個月，不是每個月都給同一組範例數字', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final now = DateTime.now();
      final m1 = DateTime(now.year, now.month - 2), m2 = DateTime(now.year, now.month - 1);
      await repo.preparePayroll('yc', m1);
      final first = (await repo.payrollMonth('yc', m1)).firstWhere((r) => r.payType == 'monthly');
      await repo.savePayrollEntry('yc', first.personId, m1, extras: const PayExtras(laborIns: 1001, healthIns: 602));
      await repo.preparePayroll('yc', m2);
      final next = (await repo.payrollMonth('yc', m2)).firstWhere((r) => r.personId == first.personId);
      expect(next.extras.laborIns, 1001);
      expect(next.extras.healthIns, 602);
    });
  });
}
