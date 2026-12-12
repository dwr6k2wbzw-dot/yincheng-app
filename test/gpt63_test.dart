// ChatGPT 驗收 GPT63（2026-12-12）：公休日有人上班要列成問題、漏打上班的認法。人名都是虛構。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/shift_planner.dart';

void main() {
  group('GPT63-03：公休（不用排人）那天有人上班，結論不能說沒有問題', () {
    final people = [
      const PlanPerson(id: 'a', name: '甲', full: true, marks: ['V']),
      const PlanPerson(id: 'b', name: '乙', full: true, marks: ['V']),
    ];
    test('一般排班：那天 0 人卻排了 2 人 → 要處理的問題', () {
      final c = validateSchedule(
          year: 2026,
          month: 12,
          people: people,
          needByDay: {for (var d = 1; d <= 31; d++) d: d == 14 ? 0 : 1},
          minFullByDay: const {},
          entries: {
            'a': {14: 'V'},
            'b': {14: 'V'},
          });
      final i = c.issues.where((i) => i.days.contains(14) && i.code == 'closedWork').single;
      expect(i.level, 1);
      expect(i.text, contains('公休（不用排人）卻排了 2 人上班'));
      expect(c.clean, isFalse);
    });
    test('平常多排一個人照舊只是提醒', () {
      final c = validateSchedule(
          year: 2026,
          month: 12,
          people: people,
          needByDay: {for (var d = 1; d <= 31; d++) d: 1},
          minFullByDay: const {},
          entries: {
            'a': {15: 'V'},
            'b': {15: 'V'},
          });
      expect(c.issues.where((i) => i.days.contains(15)).map((i) => (i.code, i.level)), contains(('over', 3)));
    });
    // 照班別設人數的店：公休那天各班別加總是 0（排班畫面的 _need 也是 0），走同一條
    test('照班別設人數：公休那天（各班別 0 人）有人上班 → 要處理的問題', () {
      final c = validateSchedule(
          year: 2026,
          month: 12,
          people: [
            const PlanPerson(id: 'a', name: '甲', full: true, marks: ['L']),
          ],
          needByDay: {for (var d = 1; d <= 31; d++) d: d == 14 ? 0 : 1},
          minFullByDay: const {},
          entries: {
            'a': {14: 'L'},
          },
          markNeedByDay: {
            for (var d = 1; d <= 31; d++) d: d == 14 ? {'L': 0} : {'L': 1}
          },
          codeTimes: const {'L': '10:30-15:00'});
      expect(c.issues.where((i) => i.days.contains(14)).map((i) => (i.code, i.level)), contains(('closedWork', 1)));
    });
  });

  group('GPT63-05：漏打上班（下班卡前 14 小時內沒有上班卡）', () {
    AttendanceExportRow row(String id, String type, DateTime at, {String? review, String flags = ''}) => AttendanceExportRow(
        businessDate: DateTime(at.year, at.month, at.day),
        personName: '阿明',
        punchType: type,
        punchedAt: at,
        storeName: '示範酒吧',
        source: 'qr',
        status: 'ok',
        flags: flags,
        review: review,
        counted: true,
        punchId: id);
    test('只有一張下班卡 → 漏打上班；有上班卡配得起來就不算', () {
      expect(missingInPunchIds([row('o', 'out', DateTime(2026, 12, 11, 18))]), {'o'});
      expect(
          missingInPunchIds([
            row('i', 'in', DateTime(2026, 12, 11, 10)),
            row('o', 'out', DateTime(2026, 12, 11, 18)),
          ]),
          isEmpty);
    });
    test('上班卡超過 14 小時、或前一張也是下班 → 漏打上班；不採用的上班卡不算', () {
      expect(
          missingInPunchIds([
            row('i', 'in', DateTime(2026, 12, 10, 2)),
            row('o', 'out', DateTime(2026, 12, 11, 18)),
          ]),
          {'o'});
      expect(
          missingInPunchIds([
            row('i', 'in', DateTime(2026, 12, 11, 10)),
            row('o1', 'out', DateTime(2026, 12, 11, 18)),
            row('o2', 'out', DateTime(2026, 12, 11, 19)),
          ]),
          {'o2'});
      expect(
          missingInPunchIds([
            row('i', 'in', DateTime(2026, 12, 11, 10), review: 'rejected'),
            row('o', 'out', DateTime(2026, 12, 11, 18)),
          ]),
          {'o'});
    });
  });
}
