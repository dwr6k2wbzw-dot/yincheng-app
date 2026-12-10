// 掌櫃正式版第三輪實測（2026-12-10 晚上，老闆勾的）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/reservation_models.dart';

Reservation _r(String time, {String status = 'confirmed', bool check = false, DateTime? seated, DateTime? date}) => Reservation(
      id: time,
      date: date ?? DateTime(2026, 12, 10),
      time: time,
      party: 2,
      name: '客人',
      phone: '',
      status: status,
      source: 'web',
      createdAt: DateTime(2026, 12, 1),
      seatedAt: seated,
      noshowCheck: check,
    );

void main() {
  test('#3 過了時間沒入座：寫「待確認」，不是未到；入座、改狀態就不用再確認', () {
    final r = Reservation.fromRow({
      'id': 'a', 'slot_date': '2026-12-10', 'slot_time': '19:00:00', 'party_size': 2, 'guest_name': '客人', 'phone': '',
      'status': 'confirmed', 'source': 'web', 'created_at': '2026-12-01T00:00:00Z', 'noshow_check': true,
    });
    expect(r.needsCheck, isTrue);
    expect(reservationStatusText(r), '待確認');
    expect(reservationStatusText(_r('19:00')), '已確認', reason: '沒標待確認照舊');
    expect(r.copyWith(status: 'arrived', seatedAt: DateTime(2026, 12, 10, 19)).needsCheck, isFalse);
    expect(r.copyWith(status: 'no_show').noshowCheck, isFalse);
    expect(r.copyWith(note: '靠窗').noshowCheck, isTrue, reason: '改備註不算處理');
    expect(Reservation.fromRow({
      'id': 'b', 'slot_date': '2026-12-10', 'slot_time': '19:00:00', 'party_size': 2, 'guest_name': '客人', 'phone': '',
      'status': 'confirmed', 'source': 'web', 'created_at': '2026-12-01T00:00:00Z',
    }).noshowCheck, isFalse, reason: '資料庫還沒 0244');
  });

  test('第二輪 10：今天的訂位離時間超過一小時就按入座要先問', () {
    // 台北 12/10 21:39
    final now = DateTime.utc(2026, 12, 10, 21, 39);
    expect(minutesBeforeSlot(_r('23:30'), now), 111);
    expect(minutesBeforeSlot(_r('23:30'), now)! > seatEarlyAskMinutes, isTrue);
    expect(minutesBeforeSlot(_r('22:00'), now)! > seatEarlyAskMinutes, isFalse, reason: '早到 21 分鐘不問');
    expect(minutesBeforeSlot(_r('01:00'), now), 201, reason: '過半夜的時段算今晚之後');
    expect(minutesBeforeSlot(_r('19:00'), now)! < 0, isTrue, reason: '已經過了');
    expect(minutesBeforeSlot(_r('23:30', date: DateTime(2026, 12, 12)), now), isNull, reason: '別天的另外問');
  });

  test('第二輪 8：薪資還是草稿、還沒建立，打開「已校對完」要先問；發布了不問', () {
    expect(salaryConfirmWarning('published', 11), isNull);
    expect(salaryConfirmWarning('draft', 11), contains('還是草稿'));
    expect(salaryConfirmWarning(null, 11), contains('還沒建立'));
  });
}
