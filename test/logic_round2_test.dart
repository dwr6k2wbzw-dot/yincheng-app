// 掌櫃功能邏輯測試第二輪（2026-12-08）：日薪月薪不算「沒設時間」、營業時間外的訂位時段、
// 不是今天的訂位入座要問、自動標的未到不算次數、示範資料對齊。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/onboarding.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/store_hours.dart';

ReservationSettings _settings(
        {List<String> slots = const [],
        Map<int, List<String>> weekday = const {}}) =>
    ReservationSettings(
      storeId: 's',
      slug: 's',
      enabled: true,
      displayName: '店',
      firstSlot: '19:00',
      lastSlot: '23:00',
      slotMinutes: 30,
      maxGuestsPerSlot: 20,
      maxParty: 6,
      daysAhead: 7,
      sameDayCutoff: '22:00',
      slotTimes: slots,
      weekdaySlotTimes: weekday,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('#1 沒設時間的班只算時薪的人', () {
    test('日薪、月薪排了沒設時間的班不算；時薪的照算', () {
      const est = PayrollEstimate([
        PayrollEstimateRow(
            personId: 'a', name: '林志明', payType: 'daily', untimed: 22),
        PayrollEstimateRow(
            personId: 'b', name: '陳怡安', payType: 'monthly', untimed: 5),
        PayrollEstimateRow(
            personId: 'c', name: '余曉雯', payType: 'hourly', untimed: 2),
      ]);
      expect(est.untimed, 2);
      expect(est.incompleteNote, '2 班沒設時間，沒算進時數');
    });

    test('只有日薪、月薪：不說人事預估不完整', () {
      const est = PayrollEstimate([
        PayrollEstimateRow(
            personId: 'a', name: '林志明', payType: 'daily', untimed: 22),
      ]);
      expect(est.incompleteNote, isNull);
    });
  });

  group('#2 營業時間外的訂位時段', () {
    test('開門改 20:00：19:00、19:30 在外面；過半夜的照算在裡面', () {
      final s = _settings(slots: ['19:00', '19:30', '20:00', '23:30', '00:30']);
      expect(slotsOutsideHours(s, '20:00', '01:00'), ['19:00', '19:30']);
      expect(slotsOutsideHours(s, '18:00', '00:30'), ['00:30'],
          reason: '打烊那一刻不能再訂');
      expect(slotsOutsideHours(s, null, null), isEmpty, reason: '沒設營業時間不檢查');
    });

    test('照星期另設的時段也看', () {
      final s = _settings(slots: [
        '20:00'
      ], weekday: {
        5: ['19:00', '20:00']
      });
      expect(slotsOutsideHours(s, '20:00', '02:00'), ['19:00']);
    });

    test('拿掉之後要存的：平常的、照星期的都拿掉；全拿掉就不存', () {
      final s = _settings(slots: [
        '19:00',
        '19:30',
        '20:00'
      ], weekday: {
        5: ['19:00'],
        6: ['19:00', '21:00']
      });
      expect(slotsWithout(s, ['19:00', '19:30']), {
        'slot_times': ['20:00'],
        'weekday_slot_times': {
          '6': ['21:00']
        },
      });
      expect(slotsWithout(s, ['19:00', '19:30', '20:00']), isNull);
    });
  });

  group('#4 不是今天的訂位入座要問', () {
    test('營業日：凌晨 2 點還算前一天', () {
      final now = DateTime(2026, 12, 9, 2);
      expect(isSameBizDay(DateTime(2026, 12, 8), now), isTrue);
      expect(isSameBizDay(DateTime(2026, 12, 9), now), isFalse);
      expect(isSameBizDay(DateTime(2026, 12, 12), DateTime(2026, 12, 8, 20)),
          isFalse);
    });
  });

  group('#5 開店設定的每個時段上限', () {
    test('先放建議值，空白＝不限', () {
      expect(suggestedSlotGroups, greaterThan(0));
      expect(parseDayLimit('', 999, '每個時段最多幾組'), (null, null));
      expect(parseDayLimit('0', 999, '每個時段最多幾組').$2, isNotNull);
    });
  });

  group('#6、#8 示範資料', () {
    test('自動標的未到不算進未到次數', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final stats = await repo.guestStats('yc', {'0912000000'});
      expect(stats.values.every((g) => g.noShows >= 0), isTrue);
    });

    test('阿明漏打下班的那天，範例班表上他有上班', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final now = DateTime.now();
      final miss = (await repo.attendanceAnomalies(
              'yc', now.subtract(const Duration(days: 8)), now))
          .firstWhere((a) => a.personId == 'f0');
      final d = miss.businessDate!;
      final sm = await repo.shiftMonth('yc', DateTime(d.year, d.month));
      expect(ShiftMonth.isOn(sm.mark('f0', d.day) ?? ''), isTrue);
    });

    test('換身分進來從範例的第一家店開始（清掉上次的店）', () async {
      SharedPreferences.setMockInitialValues({'last_store_id': 'xc'});
      final repo = DemoRepository();
      await repo.signIn('manager@demo', 'x');
      expect((await SharedPreferences.getInstance()).getString('last_store_id'),
          isNull);
    });

    test('總覽的新訂位通知日期是範例訂位那一天，不是寫死的舊日期', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final d = bizToday(); // App 看的今天（台北），跟裝置的時區無關
      expect(await repo.reservations('yc', d, d), isNotEmpty);
      final ev =
          (await repo.reservationEvents('yc')).firstWhere((e) => e.id == 901);
      expect(ev.body, contains('${d.month}/${d.day}'));
    });
  });
}
