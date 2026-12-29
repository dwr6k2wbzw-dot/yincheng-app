// 出勤管理「待處理」（ops 0386，老闆 2026-12-29）：資料怎麼讀、寫什麼字、確認前要先說什麼、示範版照正式版的規則
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:yincheng_ops/data/attendance_todo.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';

TodoIssue _i(String kind, [int? m]) => TodoIssue(key: m == null ? kind : '$kind:$m', kind: kind, minutes: m);
AttendanceTodo _t(List<TodoIssue> issues) =>
    AttendanceTodo(businessDate: DateTime(2026, 12, 5), personId: 'p1', personName: '小安', issues: issues);

void main() {
  test('讀一筆：班表、每一段打卡（早班有標）、每一個問題', () {
    final t = AttendanceTodo.fromRow({
      'business_date': '2026-12-05',
      'person_id': 'p1',
      'person_name': '小安',
      'mark': 'BH',
      'plan_start': '2026-12-05T09:00:00+00:00',
      'plan_end': '2026-12-05T17:30:00+00:00',
      'pieces': [
        {'in': '2026-12-05T04:54:00+00:00', 'out': '2026-12-05T09:01:00+00:00', 'early': true},
        {'in': '2026-12-05T09:02:00+00:00', 'out': null, 'early': false},
      ],
      'issues': [
        {'key': 'missing_out:u1', 'kind': 'missing_out', 'punch_id': 'u1', 'at': '2026-12-05T09:02:00+00:00', 'punch_type': 'in', 'detail': '上班後 14 小時內沒有下班'},
        {'key': 'late_out:43', 'kind': 'late_out', 'min': 43},
      ],
      'ot_approved': null,
      'ot_pending': false,
      'mine': false,
    });
    expect(t.planRange, '17:00-01:30', reason: '台北時間');
    expect([for (final p in t.pieces) p.early], [true, false]);
    expect(t.pieces.last.outAt, isNull);
    expect([for (final i in t.issues) i.text], ['漏打下班', '晚走 43 分']);
    expect(t.issues.first.punchId, 'u1');
    expect(t.id, 'p1|2026-12-5');
    expect(t.content, 'missing_out:u1,late_out:43');
    expect([t.inGroup('missing'), t.inGroup('late_out'), t.inGroup('late_in')], [true, true, false]);
  });

  test('已確認的那幾項寫什麼', () {
    expect([for (final k in ['late_in:45', 'early_out:90', 'no_punch', 'no_schedule:9ad2f00e-423d-43ad-8fb6-34add1cc839a', 'missing_out:9ad2f00e-423d-43ad-8fb6-34add1cc839a', 'long_shift:9ad2f00e-423d-43ad-8fb6-34add1cc839a:760']) todoKeyText(k)],
        ['遲到 45 分', '早退 1 小時 30 分', '有排班沒打卡', '沒排班有打卡', '漏打下班', '超過 12 小時']);
  });

  test('每一種問題都篩得到，而且只在一類裡', () {
    const kinds = ['amendment', 'pending', 'duplicate', 'missing_in', 'missing_out', 'no_punch', 'no_schedule', 'late_in', 'early_in', 'early_out', 'late_out', 'short_shift', 'long_shift'];
    for (final k in kinds) {
      expect(todoGroups.where((g) => g.$3.contains(k)).length, 1, reason: k);
    }
  });

  test('確認之前：只有早到遲到這類差異不用先問；會動到別的東西的先說清楚', () {
    expect(todoConfirmNotes([_t([_i('late_in', 45)]), _t([_i('early_in', 60), _i('no_schedule')])]), isEmpty);
    final notes = todoConfirmNotes([
      _t([_i('amendment'), _i('missing_out')]),
      _t([_i('duplicate')]),
      _t([_i('pending')]),
      _t([_i('no_punch')]),
      _t([_i('no_punch')]),
    ]).join('\n');
    expect(notes, contains('補登 1 筆會核准'));
    expect(notes, contains('重複按的 1 筆不算'));
    expect(notes, contains('待確認的打卡 1 筆會算數'));
    expect(notes, contains('沒打卡的 2 天當成有來上班，薪水照班表算'));
    expect(notes, contains('漏打的 1 筆只是收起來，那一段還是沒有工時'));
  });

  test('早班的設定：讀、改、關', () {
    final s = AttendanceSettings.fromJson({'enabled': true, 'grace_min': 30, 'early_before': '16:00', 'can_edit': true});
    expect(s.earlyBefore, '16:00');
    expect(AttendanceSettings.fromJson({'enabled': true}).earlyBefore, isNull);
    expect(s.copyWith(earlyBefore: () => null).changesFrom(s), {'early_before': null});
    expect(s.copyWith(earlyBefore: () => '15:30').changesFrom(s), {'early_before': '15:30'});
    expect(s.copyWith(graceMin: 40).changesFrom(s), {'grace_min': 40}, reason: '沒改的不送');
  });

  group('示範版', () {
    late DemoRepository repo;
    final to = bizToday(), from = DateTime(to.year, to.month, to.day - 62);
    setUp(() async {
      repo = DemoRepository();
      await repo.signIn('owner@x', 'x');
    });

    test('一個人一天只有一筆；申請過加班的不列', () async {
      final list = await repo.attendanceTodo('yc', from, to);
      expect(list, isNotEmpty);
      expect({for (final t in list) t.id}.length, list.length);
      final ot = [for (final o in await repo.overtimeList('yc', from, to)) if (o.status == 'pending' || o.status == 'approved') o];
      expect(ot, isNotEmpty);
      for (final o in ot) {
        final same = list.where((t) => t.personId == o.personId && t.businessDate == o.businessDate);
        expect(same.expand((t) => t.issues).map((i) => i.kind).toSet().intersection({'late_out', 'early_in', 'no_schedule', 'long_shift'}), isEmpty,
            reason: '${o.personName} ${o.businessDate}');
      }
    });

    test('一次確認好幾筆：不再列，已確認裡看得到，可以改回', () async {
      final before = await repo.attendanceTodo('yc', from, to);
      final bad = await repo.confirmTodos('yc', before);
      expect(bad, isEmpty);
      expect(await repo.attendanceTodo('yc', from, to), isEmpty);
      final done = await repo.attendanceConfirmed('yc', from, to);
      expect(done, isNotEmpty);
      final d = done.firstWhere((c) => c.keys.any((k) => k.startsWith('late_in')));
      await repo.unconfirmTodo('yc', d);
      final after = await repo.attendanceTodo('yc', from, to);
      expect([for (final t in after) t.personId], [d.personId]);
      expect((await repo.attendanceConfirmed('yc', from, to)).length, done.length - 1);
      // 又確認了一次：拿舊的那一次來改回，不會把新的撤掉
      await repo.confirmTodos('yc', after);
      await expectLater(repo.unconfirmTodo('yc', d), throwsA(isA<StaleWrite>()));
      expect((await repo.attendanceConfirmed('yc', from, to)).length, done.length);
    });

    test('待確認的打卡確認之後算數，補登確認之後核准', () async {
      await repo.requestAmendment('yc', 'f0', 'in', DateTime.now().subtract(const Duration(hours: 30)), '忘了');
      final list = await repo.attendanceTodo('yc', from, to);
      expect(list.expand((t) => t.issues).map((i) => i.kind).toSet(), containsAll(['pending', 'amendment']));
      await repo.confirmTodos('yc', list);
      final p = await repo.attendancePending('yc');
      expect(p!.amendments, 0);
      expect((await repo.attendanceExport('yc', from, to)).where((r) => r.review == 'confirmed'), isNotEmpty);
    });

    test('「早班不排在班表上」關掉：中午先來的那天變成早到；打開又分開算', () async {
      Future<AttendanceTodo> day() async => (await repo.attendanceTodo('yc', from, to)).firstWhere((t) => t.personId == 'p0' && t.pieces.length == 2); // 昨天那筆只有一段
      final on = await day();
      expect(([for (final i in on.issues) i.kind], [for (final p in on.pieces) p.early]).toString(), '([late_in], [true, false])');
      await repo.saveAttendanceSettings('yc', {'early_before': null});
      final off = await day();
      expect(([for (final i in off.issues) i.kind], [for (final p in off.pieces) p.early]).toString(), '([early_in], [false, false])');
      await repo.saveAttendanceSettings('yc', {'early_before': '16:00'});
      expect((await day()).issues.single.kind, 'late_in');
    });

    test('昨天那筆同時待確認、漏打下班：合成一張；算數之後漏打還在', () async {
      Future<AttendanceTodo?> day() async =>
          (await repo.attendanceTodo('yc', from, to)).where((t) => t.issues.any((i) => i.punchId == 'demo2')).firstOrNull;
      expect([for (final i in (await day())!.issues) i.kind].take(2), ['pending', 'missing_out']);
      await repo.reviewPunch('demo2', true, '算數');
      expect((await day())!.issues.first.kind, 'missing_out');
      await repo.reviewPunch('demo2', false, '多按的');
      expect(await day(), isNull);
    });

    test('送補登的是誰就寫誰；半夜的算前一個營業日', () async {
      final d = DateTime(from.year, from.month, from.day + 20);
      await repo.requestAmendment('yc', 'f2', 'out', taipeiInstant(d, 0, 30), '忘了');
      final t = (await repo.attendanceTodo('yc', from, to)).firstWhere((t) => t.has('amendment'));
      expect((t.personId, t.businessDate), ('f2', d));
    });

    test('整天沒打卡的補了上班：變成漏打下班；上下班都補好就不再列；補的時間差太多照樣列', () async {
      Future<AttendanceTodo?> day() async =>
          (await repo.attendanceTodo('yc', from, to)).where((t) => t.personId == 'f2').firstOrNull;
      final t = (await day())!;
      expect(t.issues.single.kind, 'no_punch');
      Future<void> fill(String type, DateTime at) async =>
          repo.decideAmendment(
              await repo.requestAmendment('yc', 'f2', type, taipeiInstant(t.businessDate, at.hour, at.minute), '忘了'), true);
      await fill('in', t.planStart!);
      expect([for (final i in (await day())!.issues) i.kind], ['missing_out']);
      await fill('out', t.planEnd!.subtract(const Duration(minutes: 50)));
      expect([for (final i in (await day())!.issues) i.key], ['early_out:50']);
      await fill('out', t.planEnd!);
      expect(await day(), isNull);
    });

    test('唯一一筆按「多按的，不算」：出勤不再叫人補下班；那天有排班，變成有排班沒打卡', () async {
      final t = (await repo.attendanceTodo('yc', from, to)).firstWhere((t) => t.issues.any((i) => i.punchId == 'demo0'));
      await repo.reviewPunch('demo0', false, '多按的');
      expect((await repo.attendanceSessions('yc', from, to)).where((s) => s.personId == t.personId && s.businessDate == t.businessDate), isEmpty);
      expect([for (final x in await repo.attendanceTodo('yc', from, to)) if (x.id == t.id) ...x.issues.map((i) => i.kind)], ['no_punch']);
    });

    test('同一個人補了兩天：兩天都在（只補上班的那天列漏打下班，跟班表差多少照樣比）', () async {
      final list = await repo.attendanceTodo('yc', from, to);
      final busy = {for (final t in list) if (t.personId == 'f2') t.businessDate.day};
      final sm = await repo.shiftMonth('yc', DateTime(to.year, to.month));
      final days = <DateTime>[
        for (var k = 2; k < 28; k++)
          if (DateTime(to.year, to.month, to.day - k) case final d
              when d.month == to.month && sm.mark('f2', d.day) == 'V' && !busy.contains(d.day))
            d
      ];
      if (days.length < 2) return; // 月初：這個月還沒有兩天可以補
      final [a, b, ...] = days;
      Future<void> fill(DateTime d, String type, int h, int m) async =>
          repo.decideAmendment(await repo.requestAmendment('yc', 'f2', type, taipeiInstant(d, h, m), '忘了'), true);
      await fill(a, 'in', 18, 0);
      await fill(a, 'out', 1, 30);
      await fill(b, 'in', 21, 0);
      final s = (await repo.attendanceSessions('yc', from, to)).where((s) => s.personId == 'f2').map((s) => s.businessDate);
      expect(s, containsAll([a, b]));
      expect((await repo.attendanceExport('yc', from, to)).where((r) => r.personName == '張哲瑋').length, 3);
      final after = (await repo.attendanceTodo('yc', from, to)).where((t) => t.personId == 'f2');
      expect(after.firstWhere((t) => t.businessDate == b).issues.map((i) => i.kind), containsAll(['missing_out', 'late_in']));
    });

    test('我的出勤只有自己的：老闆替別人補的不會跑到正職那裡', () async {
      await repo.amendFor('yc', 'f0', 'out', taipeiInstant(DateTime(to.year, to.month, to.day - 1), 0, 30), '忘了');
      await repo.signOut();
      await repo.signIn('staff@demo.tw', 'x');
      expect(await repo.myAttendance('yc', from, to), isEmpty);
    });

    test('原始紀錄跟著：替誰補的都看得到；改成下班的寫下班', () async {
      final t = (await repo.attendanceTodo('yc', from, to)).firstWhere((t) => t.personId == 'f2');
      for (final (type, at) in [('in', t.planStart!), ('out', t.planEnd!)]) {
        await repo.decideAmendment(
            await repo.requestAmendment('yc', 'f2', type, taipeiInstant(t.businessDate, at.hour, at.minute), '忘了'), true);
      }
      final d = DateTime(to.year, to.month, to.day - 1);
      await repo.correctPunchType('demo2', 'out', '其實是下班');
      await repo.decideAmendment(await repo.requestAmendment('yc', 'p0', 'in', taipeiInstant(d, 12, 0), '忘了'), true);
      final raw = await repo.attendanceExport('yc', from, to);
      List<String> of(String name) =>
          [for (final r in raw) if (r.personName == name) '${r.punchType} ${r.punchedAt.hour}:${r.punchedAt.minute} ${r.businessDate.day}'];
      expect(of(t.personName), ['in ${t.planStart!.hour}:0 ${t.businessDate.day}', 'out ${t.planEnd!.hour}:30 ${t.businessDate.day}']);
      expect(of('余曉雯').where((x) => x.endsWith(' ${d.day}')), ['in 12:0 ${d.day}', 'out 19:2 ${d.day}']);
      expect(missingInPunchIds(raw), isNot(contains('demo2')));
    });

    test('店長不能確認自己的，別筆照過', () async {
      await repo.signIn('manager@x', 'x');
      final list = await repo.attendanceTodo('yc', from, to);
      final mine = list.where((t) => t.mine).toList();
      if (mine.isEmpty) return; // 示範的店長那幾天沒有自己的（日子會變）
      final bad = await repo.confirmTodos('yc', list);
      expect([for (final b in bad) b.personId].toSet(), {mine.first.personId});
      expect(bad.first.reason, contains('自己的'));
    });
  });

  test('改回帶的是讀到的那一次確認：時間照資料庫給的原字串（網頁的時間只到毫秒，換過就對不上）', () {
    const raw = '2026-12-29T06:23:23.123456+00:00';
    final c = AttendanceConfirmed.fromRow({
      'business_date': '2026-12-05', 'person_id': 'p1', 'person_name': '小安', 'keys': ['late_in:45'], 'confirmed_name': '店長甲', 'confirmed_at': raw,
    });
    expect(c.version, raw);
  });

  group('資料庫還沒有 0386（App 先換好了，或資料庫退回）：舊的兩份清單合起來看', () {
    const missing = PostgrestException(message: 'Could not find the function public.attendance_todo', code: 'PGRST202');
    Map<String, dynamic> check(String day, List<String> issues, {bool ot = false}) => {
          'business_date': day, 'person_id': 'p1', 'person_name': '小安', 'mark': 'NB',
          'plan_start': '2026-12-05T09:00:00Z', 'plan_end': '2026-12-05T16:30:00Z', 'first_in': '2026-12-05T08:10:00Z', 'last_out': '2026-12-05T17:15:00Z',
          'issues': issues, 'early_in_min': 50, 'late_in_min': null, 'early_out_min': null, 'late_out_min': 45, 'ot_pending': ot,
        };
    Map<String, dynamic> odd(String kind, String day, {String? punch, String? amend}) => {
          'kind': kind, 'business_date': day, 'person_id': 'p1', 'person_name': '小安', 'punch_id': punch, 'amendment_id': amend,
          'at': '2026-12-05T09:02:00Z', 'punch_type': 'in', 'detail': '忘了',
        };

    test('同一個人同一天合成一筆；補登照樣看得到、核准得了', () async {
      final asked = <String>[];
      final list = await loadAttendanceTodo((fn) async {
        asked.add(fn);
        return switch (fn) {
          'attendance_todo' => throw missing,
          'attendance_anomalies' => [odd('missing_out', '2026-12-05', punch: 'u1'), odd('amendment', '2026-12-05', amend: 'a1')],
          _ => [check('2026-12-05', ['early_in', 'late_out'])],
        };
      });
      expect(asked, ['attendance_todo', 'attendance_anomalies', 'attendance_schedule_check']);
      final t = list.single;
      expect([for (final i in t.issues) i.text], ['待審補登', '漏打下班', '早到 50 分', '晚走 45 分']);
      expect(t.issues.first.amendmentId, 'a1');
      expect((t.planKnown, t.mark, t.pieces.length), (true, 'NB', 1));
    });

    test('申請過加班的不列早到、晚走；只有打卡問題的那天不知道班表，不亂寫「沒排班」', () async {
      final list = await loadAttendanceTodo((fn) async => switch (fn) {
            'attendance_todo' => throw missing,
            'attendance_anomalies' => [odd('duplicate', '2026-12-06', punch: 'u2')],
            _ => [check('2026-12-05', ['early_in', 'late_out'], ot: true)],
          });
      final t = list.single;
      expect(t.businessDate, DateTime(2026, 12, 6));
      expect(t.planKnown, isFalse);
    });

    test('別的錯（沒有權限、斷線）照樣報出來，不會假裝沒事', () async {
      for (final e in [const PostgrestException(message: '只有老闆或店長能看待處理', code: '42501'), Exception('斷線')]) {
        await expectLater(loadAttendanceTodo((fn) async => throw e), throwsA(e));
      }
    });
  });
}
