// 營業時間與公休（ops 0215，修改清單 #37，公版）：摘要文字、公休那天自動排班不排人、兩家店也能改（ops 0253）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/booking_profile.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/repository.dart' show friendlyError;
import 'package:yincheng_ops/data/reservation_models.dart' show ReservationSettings;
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

  test('兩家店也能改（ops 0253，老闆 2026-12-12）', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@x', 'x');
    final h = await repo.setStoreHours('yc', closed: [1], open: '18:00', close: '02:00');
    expect(h.closed, [1]);
  });

  test('資料庫擋下來的訊息：拿掉代碼只留中文（程式審查 2026-12-08）', () {
    expect(friendlyError(Exception('message: STORE_HOURS_SAME：開門跟打烊不能是同一個時間,')),
        '開門跟打烊不能是同一個時間');
  });

  // 訂位頁的營業時間跟著設定走（ops 0221，掌櫃功能測試 #8）：跟資料庫 app.booking_hours_text／booking_hours_sync 同一套
  group('訂位頁的營業時間', () {
    test('沒有公休寫每天，有公休寫哪幾天；中英日', () {
      expect(bookingHoursText(const StoreHours(open: '09:00', close: '01:00')),
          {'zh': '每天 09:00～01:00', 'en': 'Daily 09:00–01:00', 'ja': '毎日 09:00～01:00'});
      expect(bookingHoursText(const StoreHours(closed: [1, 2], open: '18:00', close: '02:00')), {
        'zh': '18:00～02:00（每週一、週二公休）',
        'en': '18:00–02:00 (closed Mon, Tue)',
        'ja': '18:00～02:00（月・火曜定休）',
      });
      expect(bookingHoursText(const StoreHours(closed: [3])), isNull);
    });

    test('有那一列換內容、沒有加在最上面、清掉才拿掉、滿 8 列不加', () {
      const note = BookingInfoRow(label: {'zh': '注意事項'}, text: {'zh': '請勿攜帶外食'});
      const old = BookingInfoRow(label: {'zh': '營業時間', 'en': 'Open hours'}, text: {'zh': '舊的'});
      const t = {'zh': '每天 10:00～22:00'};
      final a = syncHoursRow(const [note, old], t);
      expect([for (final r in a) r.label['zh']], ['注意事項', '營業時間']);
      expect(a[1].text, t);
      expect(a[1].label['en'], 'Open hours');

      final b = syncHoursRow(const [note], t);
      expect([for (final r in b) r.label['zh']], ['營業時間', '注意事項']);
      expect(b.first.label['en'], 'Hours');

      expect(syncHoursRow(const [note, old], null), hasLength(2));
      expect([for (final r in syncHoursRow(const [note, old], null, drop: true)) r.label['zh']], ['注意事項']);

      final full = [for (var i = 0; i < 8; i++) BookingInfoRow(label: {'zh': '列$i'})];
      expect(identical(syncHoursRow(full, t), full), isTrue);
    });
  });

  group('每天營業時間不同、分兩段（ops 0339，2026-12-22）', () {
    const h = StoreHours(closed: [1], open: '11:30', close: '02:00', days: {
      2: [('11:30', '14:30'), ('17:30', '21:00')],
      3: [('11:30', '14:30'), ('17:30', '21:00')],
      4: [('11:30', '14:30'), ('17:30', '21:00')],
      5: [('17:30', '02:00')],
      6: [('17:30', '02:00')],
    }); // 週日沒寫：照代表的時間

    test('訂位頁那一列：時間一樣的放一行、公休放最後（跟資料庫 app.booking_hours_text 同一套）', () {
      expect(bookingHoursText(h), {
        'zh': '週二至週四 11:30～14:30、17:30～21:00\n週五、週六 17:30～02:00\n週日 11:30～02:00\n每週一公休',
        'en': 'Tue–Thu 11:30–14:30, 17:30–21:00\nFri, Sat 17:30–02:00\nSun 11:30–02:00\nClosed Mon',
        'ja': '火〜木 11:30～14:30、17:30～21:00\n金・土 17:30～02:00\n日 11:30～02:00\n月曜定休',
      });
      expect(weekdaysLabel([1, 2, 4, 6, 7, 5]), '週一、週二、週四至週日');
    });

    test('一天的時段、摘要、讀資料庫的樣子', () {
      expect(h.partsOn(1), isEmpty);
      expect(h.partsOn(7), [('11:30', '02:00')]);
      expect(h.summary.replaceAll('⁠', ''), '週二至週四 11:30–14:30、17:30–21:00；週五、週六 17:30–02:00（隔天）；週日 11:30–02:00（隔天）・每週一公休');
      final j = StoreHours.fromJson({'closed': [1], 'open': '11:30', 'close': '02:00', 'days': {'2': [['11:30', '14:30'], ['17:30', '21:00']]}});
      expect(j.partsOn(2), [('11:30', '14:30'), ('17:30', '21:00')]);
      expect(StoreHours.fromJson({'closed': [], 'open': '11:00', 'close': '20:00'}).varies, isFalse);
    });

    test('兩段重疊擋下來；第二段過半夜可以', () {
      expect(partsOverlap([('11:00', '15:00'), ('14:00', '20:00')]), isTrue);
      expect(partsOverlap([('11:00', '15:00'), ('17:00', '01:00')]), isFalse);
      expect(partsOverlap([('11:00', '15:00'), ('17:00', '12:00')]), isTrue);
      expect(partsOverlap([('11:00', '15:00')]), isFalse);
    });

    test('訂位時段在營業時間外：照每一天看，拿掉只動那幾天', () {
      const s = ReservationSettings(storeId: 's', slug: 's', enabled: true, displayName: '店', firstSlot: '12:00',
          lastSlot: '23:00', slotMinutes: 30, maxGuestsPerSlot: 20, maxParty: 6, daysAhead: 7, sameDayCutoff: '22:00',
          slotTimes: ['12:00', '18:00', '20:30', '00:30'], weekdaySlotTimes: {6: ['18:00', '01:30']});
      expect(slotsOutsideByDay(s, h), {2: ['00:30'], 3: ['00:30'], 4: ['00:30'], 5: ['12:00']});
      expect(weekdaySlotsWithout(s, {5: ['12:00']}), {6: ['18:00', '01:30'], 5: ['00:30', '18:00', '20:30']});
      expect(weekdaySlotsWithout(s, {6: ['18:00', '01:30']}), isNull, reason: '一個都不剩：請店家重設');
      expect(partsWithoutSlots(s, h), isEmpty);
      const lunch = StoreHours(closed: [1, 2, 3, 4, 5], open: '07:00', close: '21:00', days: {
        6: [('07:00', '10:00'), ('17:00', '21:00')], 7: [('07:00', '10:00'), ('17:00', '21:00')],
      });
      expect(partsWithoutSlots(s, lunch), [('07:00', '10:00')], reason: '早上有營業，沒有時段可以訂');
    });
  });
}
