// 掌櫃功能邏輯測試的修正（ops 0219，2026-12-08）：每個時段最多幾組、公版自動標未到、總覽「下一組」只算還沒到時間的
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/reservation_models.dart';

Map<String, dynamic> _row([Map<String, dynamic> extra = const {}]) => {
      'store_id': 's',
      'slug': 'x',
      'first_slot': '19:00:00',
      'last_slot': '23:00:00',
      'same_day_cutoff': '17:00:00',
      ...extra,
    };

Reservation _r(String time, {String status = 'confirmed', bool auto = false, DateTime? seated}) => Reservation(
      id: time,
      date: DateTime(2026, 12, 7),
      time: time,
      party: 2,
      name: '客人',
      phone: '',
      status: status,
      source: 'web',
      createdAt: DateTime(2026, 12, 1),
      seatedAt: seated,
      autoNoshow: auto,
    );

void main() {
  test('訂位設定：資料庫有這兩欄才顯示、存檔才送', () {
    final old = ReservationSettings.fromRow(_row());
    expect(old.slotLimitSupported, isFalse);
    expect(old.autoNoshowSupported, isFalse);
    final s = ReservationSettings.fromRow(_row({'max_groups_per_slot': 3, 'auto_noshow_minutes': 15}));
    expect([s.slotLimitSupported, s.maxGroupsPerSlot, s.autoNoshowSupported, s.autoNoshowMinutes], [true, 3, true, 15]);
    final empty = ReservationSettings.fromRow(_row({'max_groups_per_slot': null, 'auto_noshow_minutes': null}));
    expect([empty.slotLimitSupported, empty.maxGroupsPerSlot], [true, null]);
  });

  test('自動標的未到寫「未到（自動）」；店家改了狀態就不是自動的', () {
    expect(reservationStatusText(_r('19:00', status: 'no_show', auto: true)), '未到（自動）');
    expect(reservationStatusText(_r('19:00', status: 'no_show')), '未到');
    expect(reservationStatusText(_r('19:00')), '已確認');
    final back = _r('19:00', status: 'no_show', auto: true).copyWith(status: 'arrived');
    expect(back.autoNoshow, isFalse);
    expect(_r('19:00', status: 'no_show', auto: true).copyWith(note: 'x').autoNoshow, isTrue);
  });

  test('下一組：還沒入座、時間還沒到的，過半夜的排在後面', () {
    final list = [_r('20:00'), _r('21:30'), _r('01:00'), _r('19:00', status: 'arrived'), _r('23:00', status: 'cancelled')];
    // 12/7 晚上 20:35（台北）：20:00 已經過了，不是下一組
    final n = DateTime.utc(2026, 12, 7, 20, 35);
    expect([for (final r in upcomingReservations(list, n)) r.time], ['21:30', '01:00']);
    // 過了半夜 00:35：21:30 也過了，下一組是 01:00
    expect([for (final r in upcomingReservations(list, DateTime.utc(2026, 12, 8, 0, 35))) r.time], ['01:00']);
    expect(upcomingReservations(list, DateTime.utc(2026, 12, 8, 2, 0)), isEmpty);
  });
}
