// 重測 12/10：替員工補登下班要算進出勤；離職日之後的月份不列；補登帶班表時間
//   flutter test test/retest_1210_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  test('離職日在這個月以前：這個月當成不再加入排班', () {
    final people = [
      ShiftPerson(id: 'a', name: '小白'),
      ShiftPerson(id: 'b', name: '阿明')
    ];
    final leave = {'a': DateTime(2026, 12, 31)};
    final dec = withLeaveDates(people, leave, DateTime(2026, 12));
    final jan = withLeaveDates(people, leave, DateTime(2027, 1));
    expect(dec.every((p) => p.active), isTrue);
    expect(jan.firstWhere((p) => p.id == 'a').active, isFalse);
    expect(jan.firstWhere((p) => p.id == 'b').active, isTrue);
  });

  test('示範：設了離職日，下個月班表、薪資預估都不列他', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'demo');
    final ms = await repo.myMemberships();
    final sid = ms.first.storeId;
    final now = DateTime.now();
    final last = DateTime(now.year, now.month + 1, 0); // 這個月最後一天
    final next = DateTime(now.year, now.month + 1);
    await repo.saveStaffHr(sid, 'p3', leaveDate: last);
    final sm = await repo.shiftMonth(sid, next);
    final p = sm.people.firstWhere((x) => x.id == 'p3');
    expect(p.active, isFalse);
    expect(sm.shows(p), isFalse);
    final est = await repo.payrollEstimate(sid, next);
    expect(est.rows.any((r) => r.personId == 'p3'), isFalse);
    // 這個月照樣在
    final cur = await repo.shiftMonth(sid, DateTime(now.year, now.month));
    expect(cur.people.firstWhere((x) => x.id == 'p3').active, isTrue);
  });

  test('示範：替阿明補登下班核准後，原始紀錄不再漏打、出勤有工時', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'demo');
    final ms = await repo.myMemberships();
    final sid = ms.first.storeId;
    final from = DateTime.now().subtract(const Duration(days: 10)),
        to = DateTime.now();
    final an = (await repo.attendanceAnomalies(sid, from, to))
        .firstWhere((a) => a.kind == 'missing_out');
    final d = an.businessDate!;
    final out = taipeiInstant(d, 0, 30);
    final id = await repo.requestAmendment(sid, 'f0', 'out', out, '忘了打卡');
    await repo.decideAmendment(id, true);
    final after = await repo.attendanceAnomalies(sid, from, to);
    expect(after.any((a) => a.kind == 'missing_out' && a.personId == 'f0'), isFalse);
    final rows = await repo.attendanceExport(sid, from, to);
    expect(missingOutPunchIds(rows, DateTime.now()), isNot(contains('demo0')));
    final s = (await repo.attendanceSessions(sid, from, to))
        .firstWhere((x) => x.personId == 'f0');
    expect(s.outAt, isNotNull);
    expect(s.countedMinutes, 24 * 60 + 30 - s.inAt!.hour * 60); // 週五、六那一班 19:00 開始
  });

  test('示範：阿明漏打下班那天不是打卡比對有上下班的那天', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'demo');
    final sid = (await repo.myMemberships()).first.storeId;
    final from = DateTime.now().subtract(const Duration(days: 10)),
        to = DateTime.now();
    final miss = (await repo.attendanceAnomalies(sid, from, to))
        .firstWhere((a) => a.kind == 'missing_out')
        .businessDate;
    final chk = await repo.scheduleCheck(sid, from, to);
    expect(
        chk.where((r) =>
            r.personId == 'f0' && r.businessDate == miss && r.lastOut != null),
        isEmpty);
  });

  test('示範：交接圖示一開始就有數字（店長的交接、今天的提醒），讀過交接就少一個', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'demo');
    final me = repo.currentUserId;
    final b = await repo.handoverBoard('yc');
    expect(b.unreadCount(me), 1);
    expect(b.pendingCount(bizToday()), 1);
    await repo.markHandoverRead('yc', [b.notes.first.id]);
    expect((await repo.handoverBoard('yc')).unreadCount(me), 0);
    // 另一家範例店沒有
    expect((await repo.handoverBoard('xc')).notes, isEmpty);
  });

  test('示範 AI：賺多少寫算式、誰工時最多照時數排', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'demo');
    repo.assistantToday = () => DateTime(bizMonth().year, bizMonth().month, 0); // 上個月最後一天：1 號還沒有營收，那天就會失敗
    final a = await repo.askAssistant('yc', '這個月賺多少？', const []);
    expect(a.answer, allOf(contains('算法：營收'), contains('本月損益')));
    final b = await repo.askAssistant('yc', '誰工時最高', const []);
    expect(b.answer, allOf(contains('工時最多的是'), contains('小時')));
  });
}
