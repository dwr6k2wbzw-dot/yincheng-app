// 班表頁優化盤點（2026-12-05）第二批：入口放在看得到的地方、班別寫名稱。
// 「填下個月指休」入口、打卡卡片說明老闆 12/5 兩家店也開；班別名稱只有公版有。
// 這裡測純邏輯；公版畫面另外用 test/schedule_saas_entry_screen_test.dart（要 --dart-define=SELF_SIGNUP=true）。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/schedule_health.dart';
import 'package:yincheng_ops/data/shift_planner.dart';

void main() {
  group('nextMonthRequestHint（看這個月時，要不要有「填下個月指休」的入口）', () {
    final dec = DateTime(2026, 12);
    String? hint({bool manager = false, required DateTime today, DateTime? view, int? deadline = 20}) =>
        nextMonthRequestHint(manager: manager, today: today, viewMonth: view ?? dec, deadline: deadline);

    test('員工：截止日（含）以前才有，寫幾號前填好', () {
      expect(hint(today: DateTime(2026, 12, 5)), '12/20 前填好，排班會照著排');
      expect(hint(today: DateTime(2026, 12, 20, 23, 59)), '12/20 前填好，排班會照著排');
      expect(hint(today: DateTime(2026, 12, 21)), isNull);
    });
    test('老闆、店長：過了截止日也有（替大家填、劃特休不受截止日限制）', () {
      expect(hint(manager: true, today: DateTime(2026, 12, 5)), '替大家填，或請大家 12/20 前自己填');
      expect(hint(manager: true, today: DateTime(2026, 12, 28)), '替大家填，或請大家 12/20 前自己填');
    });
    test('店長從 12 月查看隔年 1 月，截止日隔天才改說法，保留代填', () {
      String? managerHint(int day) => nextMonthRequestHint(
          manager: true, today: DateTime(2026, 12, day, 23, 59),
          viewMonth: dec, deadline: 20, showExpired: true);
      expect(managerHint(20), '替大家填，或請大家 12/20 前自己填');
      expect(managerHint(21), '12/20 已截止，店長仍可代填');
      expect(nextMonthRequestHint(
          manager: false, today: DateTime(2026, 12, 21), viewMonth: dec, deadline: 20, showExpired: true), isNull);
    });
    test('只在看「這個月」的時候（看別的月份照原本的規則）', () {
      expect(hint(today: DateTime(2026, 12, 5), view: DateTime(2027, 1)), isNull);
      expect(hint(manager: true, today: DateTime(2026, 12, 5), view: DateTime(2026, 11)), isNull);
      expect(hint(manager: true, today: DateTime(2026, 12, 5), view: DateTime(2025, 12)), isNull);
    });
    test('截止日讀不到：先顯示（進去填的時候資料庫照樣會擋）', () {
      expect(hint(today: DateTime(2026, 12, 25), deadline: null), '正職點指休、兼職點可以上，排班會照著排');
    });
  });

  group('attendanceCardHint（打卡卡片收起來時，說裡面有什麼）', () {
    String? hint({bool canManage = false, bool payroll = true, bool mine = false}) =>
        attendanceCardHint(canManage: canManage, payroll: payroll, mine: mine);

    test('老闆：出勤管理、薪資（員工資料在「員工」那一頁）', () {
      expect(hint(canManage: true), '出勤管理、薪資在這裡');
    });
    test('店長看不到薪資的店（ops 0139）：不寫薪資', () {
      expect(hint(canManage: true, payroll: false), '出勤管理在這裡');
    });
    test('員工：自己的出勤、薪資單', () {
      expect(hint(mine: true), '我的出勤・補登、我的薪資單在這裡');
    });
    test('店長自己也排班：兩種都有', () {
      expect(hint(canManage: true, mine: true), '我的出勤・補登、出勤管理、薪資、我的薪資單在這裡');
    });
    test('帳號還沒對應到人的員工：沒有東西可說', () {
      expect(hint(), isNull);
    });
  });

  group('自動排班的訊息：班別有中文名稱（公版）就寫名稱', () {
    const days31 = 31;
    final people = [
      const PlanPerson(id: 'a', name: '甲', full: true, marks: ['L']),
      const PlanPerson(id: 'b', name: '乙', full: true, marks: ['L']),
    ];
    final need = {for (var d = 1; d <= days31; d++) d: 2};
    final markNeed = {
      for (var d = 1; d <= days31; d++) d: {'L': 1, 'D': 1}
    };
    const codeTimes = {'L': '10:30-15:00', 'D': '16:30-22:00'};
    // 12/1 兩個人都排午班：晚班少 1 人、午班多 1 人
    final entries = {
      'a': {1: 'L'},
      'b': {1: 'L'},
    };

    PlanCheck check([Map<String, String> labels = const {}]) => validateSchedule(
        year: 2026,
        month: 12,
        people: people,
        needByDay: need,
        minFullByDay: const {},
        entries: entries,
        markNeedByDay: markNeed,
        codeTimes: codeTimes,
        markLabels: labels);

    test('沒有名稱（兩家店）：照舊寫代碼', () {
      final texts = check().issues.where((i) => i.days.contains(1)).map((i) => i.text).toList();
      expect(texts, contains('12/1（二）D 少 1 人'));
      expect(texts, contains('12/1（二）多排：L 1 人'));
    });
    test('有名稱（公版）：寫名稱，跟班表格子一樣', () {
      final texts = check(const {'L': '午班', 'D': '晚班'}).issues.where((i) => i.days.contains(1)).map((i) => i.text).toList();
      expect(texts, contains('12/1（二）晚班 少 1 人'));
      expect(texts, contains('12/1（二）多排：午班 1 人'));
    });
    test('只取了一部分名稱：沒取名的班別還是寫代碼', () {
      final texts = check(const {'L': '午班'}).issues.where((i) => i.days.contains(1)).map((i) => i.text).toList();
      expect(texts, contains('12/1（二）D 少 1 人'));
      expect(texts, contains('12/1（二）多排：午班 1 人'));
    });
    test('名稱不影響分數（只換訊息裡的字）', () {
      expect(check(const {'L': '午班', 'D': '晚班'}).score, check().score);
    });
    test('排之前的提醒也寫名稱：能上晚班的人不夠', () {
      List<String> pre([Map<String, String> labels = const {}]) => precheckPlan(
              year: 2026,
              month: 12,
              people: people,
              needByDay: need,
              minFullByDay: const {},
              markNeedByDay: markNeed,
              codeTimes: codeTimes,
              markLabels: labels)
          .where((i) => i.code == 'thinMark')
          .map((i) => i.text)
          .toList();
      expect(pre().single, contains('能上 D 的人不夠，這幾天 D 一定排不滿'));
      expect(pre(const {'L': '午班', 'D': '晚班'}).single, contains('能上 晚班 的人不夠，這幾天 晚班 一定排不滿'));
    });
    test('自動排班（planShifts）回來的問題清單也寫名稱', () {
      final r = planShifts(
          year: 2026,
          month: 12,
          people: people,
          needByDay: need,
          minFullByDay: const {},
          markNeedByDay: markNeed,
          codeTimes: codeTimes,
          markLabels: const {'L': '午班', 'D': '晚班'},
          tries: 2);
      final texts = r.check!.issues.map((i) => i.text).join('\n');
      expect(texts, contains('晚班 少 1 人'));
      expect(texts, isNot(contains('D 少')));
    });
  });
}
