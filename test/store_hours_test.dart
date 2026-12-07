// 營業時間與公休（ops 0215，修改清單 #37，公版）：摘要文字、公休那天自動排班不排人、兩家店不能在這裡改
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/repository.dart' show friendlyError;
import 'package:yincheng_ops/data/shift_planner.dart';
import 'package:yincheng_ops/data/store_hours.dart';

void main() {
  group('StoreHours', () {
    test('讀資料庫回的 jsonb、排好序', () {
      final h = StoreHours.fromJson({
        'closed': [2, 1],
        'open': '18:00',
        'close': '02:00',
        'saas': true
      });
      expect(h.closed, [1, 2]);
      expect(h.saas, isTrue);
      expect(h.overnight, isTrue);
    });

    test('一行摘要：營業時間（過半夜寫隔天）・公休', () {
      String plain(StoreHours h) => h.summary.replaceAll('⁠', '');
      expect(
          plain(
              const StoreHours(closed: [1, 2], open: '18:00', close: '02:00')),
          '18:00–02:00（隔天）・每週一、週二公休');
      expect(plain(const StoreHours(closed: [], open: '11:00', close: '21:00')),
          '11:00–21:00・沒有固定公休');
      expect(plain(const StoreHours(closed: [7])), '每週日公休');
      expect(const StoreHours().hoursText, isNull);
    });
  });

  group('公休那天自動排班不排人', () {
    final base = ShiftPlanSetup(
      staffing: {
        1: StaffingNeed(2, 1),
        2: StaffingNeed.byMarks({'B': 1, 'BL': 1}, 1),
        3: StaffingNeed(3, 1),
      },
      specialDays: {15: 4},
      deadline: 18,
      offPerDay: 2,
    );

    test('公休的星期幾變成 0 人（含照班別設的），其他天、特別日子、其他設定照舊', () {
      final s = setupWithClosed(base, [2, 7]);
      expect(s.staffing[1]!.need, 2);
      expect(s.staffing[2]!.need, 0);
      expect(s.staffing[2]!.minFull, 0);
      expect(s.staffing[2]!.marks, isEmpty);
      expect(s.staffing[7]!.need, 0);
      expect(s.staffing[3]!.need, 3);
      expect(s.specialDays, {15: 4});
      expect(s.deadline, 18);
      expect(s.offPerDay, 2);
    });

    test('沒有公休就原封不動', () {
      expect(identical(setupWithClosed(base, const []), base), isTrue);
    });

    test('照公休排出來：那天沒人上班、也不算缺人', () {
      final people = [
        for (var i = 0; i < 3; i++)
          PlanPerson(
              id: 'p$i', name: '人$i', full: true, marks: const ['V'], offTarget: 8),
      ];
      final setup = setupWithClosed(
          const ShiftPlanSetup(staffing: {
            1: StaffingNeed(2, 1),
            2: StaffingNeed(2, 1),
            3: StaffingNeed(2, 1),
            4: StaffingNeed(2, 1),
            5: StaffingNeed(2, 1),
            6: StaffingNeed(2, 1),
            7: StaffingNeed(2, 1),
          }),
          [1]);
      // 2027 年 3 月：1 號是週一
      final need = {
        for (var d = 1; d <= 31; d++)
          d: setup.staffing[DateTime(2027, 3, d).weekday]!.need
      };
      final minFull = {
        for (var d = 1; d <= 31; d++)
          d: setup.staffing[DateTime(2027, 3, d).weekday]!.minFull
      };
      final res = planShifts(
          year: 2027,
          month: 3,
          people: people,
          needByDay: need,
          minFullByDay: minFull,
          seed: 1);
      for (final d in [1, 8, 15, 22, 29]) {
        expect(people.where((p) => isWorkMark(res.entries[p.id]?[d])), isEmpty,
            reason: '$d 號是週一公休');
      }
      for (final d in [1, 8, 15, 22, 29]) {
        expect(res.check!.shortDays.contains(d), isFalse, reason: '$d 號公休不算缺人');
      }
    });
  });

  test('兩家店不能在這裡改（照舊在訂位設定、班表各自設）', () async {
    final repo = DemoRepository();
    expect(
        () => repo.setStoreHours('yc',
            closed: [1], open: '18:00', close: '02:00'),
        throwsException);
  });

  test('資料庫擋下來的訊息：拿掉代碼只留中文（程式審查 2026-12-08）', () {
    expect(friendlyError(Exception('message: STORE_HOURS_SAME：開門跟打烊不能是同一個時間,')),
        '開門跟打烊不能是同一個時間');
  });
}
