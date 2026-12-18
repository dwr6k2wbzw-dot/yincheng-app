// 程式碼檢查第 4 批：訂位日期與名額（ops 0305）App 這一邊
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/store_hours.dart';

Reservation _r({int? requested, String? reqStatus, String status = 'confirmed'}) => Reservation(
      id: 'r1',
      date: DateTime(2026, 12, 20),
      time: '19:00',
      party: 2,
      name: '王先生',
      phone: '0912345678',
      status: status,
      source: 'web',
      createdAt: DateTime(2026, 12, 18),
      requestedParty: requested,
      partyRequestStatus: reqStatus,
    );

void main() {
  group('改人數通知寫的是那一次申請（GPT CR-BK-20）', () {
    const first = '王先生・12/20 19:00・2 → 4 位，待確認';
    const second = '王先生・12/20 19:00・2 → 3 位，待確認';
    test('第一次婉拒、第二次核准：第一則不會變成已核准', () {
      final r = _r(requested: 3, reqStatus: 'approved');
      expect(reservationNoticeBody('改人數申請', first, r), '王先生・12/20 19:00・2 → 4 位，之後又改了申請');
      expect(reservationNoticeBody('改人數申請', second, r), '王先生・12/20 19:00・2 → 3 位，已核准');
    });
    test('同一次的照現在的結果', () {
      expect(reservationNoticeBody('改人數申請', first, _r(requested: 4, reqStatus: 'rejected')),
          '王先生・12/20 19:00・2 → 4 位，已婉拒');
    });
    test('訂位取消了照舊寫已取消', () {
      expect(reservationNoticeBody('改人數申請', first, _r(requested: 3, reqStatus: null, status: 'cancelled')),
          '王先生・12/20 19:00・2 → 4 位，已取消');
    });
  });

  group('包場的日子加公休再取消，照樣不開放（GPT CR-BK-11）', () {
    test('原本不開放（包場）：用「公休｜」記著', () {
      expect(closedNote('包場', wasClosed: true), '公休｜包場');
      expect(reopenedClosed('公休｜包場'), isTrue);
      expect(reopenedNote('公休｜包場'), '包場');
    });
    test('原本開放、只有說明：取消公休後開放', () {
      expect(closedNote('節日限定菜單'), '公休・節日限定菜單');
      expect(reopenedClosed('公休・節日限定菜單'), isFalse);
      expect(reopenedNote('公休・節日限定菜單'), '節日限定菜單');
    });
    test('原本不開放、沒寫說明', () {
      expect(closedNote(null, wasClosed: true), '公休｜不開放線上訂位');
      expect(reopenedClosed('公休｜不開放線上訂位'), isTrue);
    });
    test('還是算公休', () {
      expect(isClosedDay(ReservationSpecialDay(day: DateTime(2026, 12, 25), closed: true, note: '公休｜包場')), isTrue);
    });
  });

  group('營業時間那一頁拿掉的時段（GPT CR-BK-10、Codex P2）', () {
    ReservationSettings st(List<String> slots, [Map<int, List<String>> wd = const {}]) => ReservationSettings(
        storeId: 's', slug: 's', enabled: true, displayName: '店', firstSlot: '19:00', lastSlot: '23:00',
        slotMinutes: 30, maxGuestsPerSlot: 20, maxParty: 6, daysAhead: 7, sameDayCutoff: '22:00',
        slotTimes: slots, weekdaySlotTimes: wd);
    test('只回那一頁拿掉的（一般和各星期的時段一起看）', () {
      expect(slotsRemovedBetween(st(['19:00', '22:00'], {5: ['19:00', '23:00']}), st(['19:00'], {5: ['19:00']})),
          {'22:00', '23:00'});
    });
    test('那一頁沒動時段：什麼都不拿', () {
      expect(slotsRemovedBetween(st(['19:00', '22:00']), st(['19:00', '22:00'])), isEmpty);
    });
  });
}
