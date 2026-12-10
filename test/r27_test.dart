// 實測 1210（測試分店1210）27 項報告：不用畫面的部分
// #2 預估跟草稿差在哪、#7 訂位通知照現在的狀態寫、#12 特殊日期那一句、#22 新增訂位先問一句
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/reservation_models.dart';

Reservation _r({String status = 'confirmed', String? party}) => Reservation(
      id: 'r1',
      date: DateTime(2026, 12, 12),
      time: '19:00',
      party: 2,
      name: '辛 先生',
      phone: '0912345678',
      status: status,
      source: 'web',
      partyRequestStatus: party,
      requestedParty: party == null ? null : 3,
      createdAt: DateTime(2026, 12, 10),
    );

void main() {
  test('#7 改人數申請：核准、婉拒、取消、客人撤回照現在的狀態寫', () {
    const body = '辛 先生・12/12 19:00・2 → 3 位，待確認';
    expect(reservationNoticeBody('改人數申請', body, _r(party: 'approved')), '辛 先生・12/12 19:00・2 → 3 位，已核准');
    expect(reservationNoticeBody('改人數申請', body, _r(party: 'rejected')), '辛 先生・12/12 19:00・2 → 3 位，已婉拒');
    expect(reservationNoticeBody('改人數申請', body, _r(status: 'cancelled', party: 'pending')), '辛 先生・12/12 19:00・2 → 3 位，已取消');
    expect(reservationNoticeBody('改人數申請', body, _r()), '辛 先生・12/12 19:00・2 → 3 位，客人已撤回');
    expect(reservationNoticeBody('改人數申請', body, _r(party: 'pending')), body, reason: '還沒處理照舊');
    expect(reservationNoticeBody('改人數申請', body, null), body, reason: '讀不到訂位照原本的字');
    expect(reservationNoticeBody('新訂位', '辛 先生・12/12 19:00・2 位', _r(status: 'cancelled')), '辛 先生・12/12 19:00・2 位（已取消）');
    expect(reservationNoticeBody('新訂位', '辛 先生・12/12 19:00・2 位', _r()), '辛 先生・12/12 19:00・2 位');
  });

  test('#12 特殊日期寫出名額', () {
    expect(specialDayText(ReservationSpecialDay(day: DateTime(2026, 12, 15), maxGroups: 1)), '這天是特殊日期（最多 1 組）');
    expect(specialDayText(ReservationSpecialDay(day: DateTime(2026, 12, 15), maxGuests: 10, note: '包場')), '這天是特殊日期（最多 10 位）：包場');
  });

  test('#22 新增訂位：時間過了、人數特別多先問；凌晨的時段算隔天', () {
    final now = DateTime(2026, 12, 10, 23, 0);
    expect(reservationEntryWarnings(DateTime(2026, 12, 9), '13:00', 2, now), ['12/9 13:00 已經過了，這筆是補登過去的訂位']);
    expect(reservationEntryWarnings(DateTime(2026, 12, 10), '01:00', 2, now), isEmpty, reason: '12/10 營業日的 01:00＝12/11 凌晨，還沒到');
    expect(reservationEntryWarnings(DateTime(2026, 12, 11), '19:00', 999, now), ['一組 999 位，比平常多很多，確認沒有打錯']);
    expect(reservationEntryWarnings(DateTime(2026, 12, 11), '19:00', 50, now), isEmpty);
  });

  test('#2 預估（照班表）跟草稿（照打卡）差在哪一個人', () {
    const est = PayrollEstimate([
      PayrollEstimateRow(personId: 'a', name: '阿正', payType: 'monthly', basis: 'monthly', estimate: 38000),
      PayrollEstimateRow(personId: 'b', name: '小兼', payType: 'hourly', rate: 200, basis: 'schedule', hours: 114, schedHours: 114, estimate: 22800),
    ]);
    const rows = [
      PayrollRow(personId: 'a', name: '阿正', payType: 'monthly', gross: 38000),
      PayrollRow(personId: 'b', name: '小兼', payType: 'hourly', hours: 0, gross: 0),
    ];
    expect(estimateDraftDiffs(rows, est), ['小兼：預估照班表 114 小時，草稿是 0 小時']);
    expect(estimateDraftDiffs(const [PayrollRow(personId: 'b', name: '小兼', payType: 'hourly', hours: 114, gross: 22800)], est), isEmpty);
  });
}
