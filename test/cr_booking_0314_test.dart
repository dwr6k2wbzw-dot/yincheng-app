import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/biz_cutoff.dart';
import 'package:yincheng_ops/data/biz_time.dart';
import 'package:yincheng_ops/data/models.dart' show bizToday;
import 'package:yincheng_ops/data/pos_report_import.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/store_hours.dart';

void main() {
  List<String> days(List<List<String>> cells) =>
      readPosReport(cells, saleKey: 'sale', now: DateTime(2027, 1, 2), cutoffMinutes: 360)
          .table.rows.map((r) => r.date).toList();

  test('AC-23 時區轉換後剛好午夜，只有一筆也要套用換日時間', () {
    for (final ts in ['2026-11-30T16:00:00Z', '2026-12-01T00:00:00+08:00']) {
      final rows = [['交易時間','營業額'],[ts,'100']];
      expect(posReportHasTimes(rows), isTrue);
      expect(days(rows), ['2026-11-30']);
    }
    expect(days([['交易時間','營業額'],['2026-11-30T23:30:00Z','100']]), ['2026-12-01']);
    expect(days([['日期','時間','營業額'],['2026-12-01','00:00','100']]), ['2026-11-30']);
  });

  test('AC-23 純日期、Excel 補午夜與營業日不多退一天', () {
    expect(days([['日期','營業額'],['2026-12-01 00:00:00','100']]), ['2026-12-01']);
    expect(days([['營業日','營業額'],['2026-12-01 01:00:00','100']]), ['2026-12-01']);
    expect(days([['日期','營業額'],['2026-12-01','120'],['2026-11-30T16:00:00Z','100']]),
        ['2026-11-30','2026-12-01']);
  });

  test('BK-10 套用實際刪除的時段，保留尚未儲存的修改', () {
    final slots = ['19:00', '22:00', '20:15'];
    final wd = {1: ['22:00'], 3: ['19:00','22:00']};
    removeSavedSlots(slots, wd, {'22:00'});
    expect(slots, ['19:00','20:15']);
    expect(wd, {3:['19:00']});
  });

  test('BK-11 無法還原的舊公休要詢問，前況欄優先', () {
    ReservationSpecialDay day(String note, [bool? before]) =>
        ReservationSpecialDay.fromRow({'day':'2026-12-21','note':note,'closed':true,'closed_before_holiday':before});
    expect(closedAfterHoliday(day('公休・包場')), isNull);
    expect(closedAfterHoliday(day('公休｜包場')), isTrue);
    expect(closedAfterHoliday(day('公休・包場',true)), isTrue);
    expect(closedAfterHoliday(day('公休・節日',false)), isFalse);
    expect(reopenedNote('公休・包場'), '包場');
  });

  test('BK-12 / NEW-08 凌晨桌位與快選現場客照目前的營業日', () {
    final previous = bizCutoffMinutes;
    addTearDown(() => setBizCutoff(previous));
    setBizCutoff(360);
    final now = DateTime(2027,1,1,0,10);
    expect(bizToday(now), DateTime(2026,12,31));
    expect(walkInSlot(now), (DateTime(2026,12,31),'00:10'));
    setBizCutoff(180);
    expect(walkInSlot(DateTime(2027,1,1,3)), (DateTime(2027,1,1),'03:00'));
  });

  test('BK-20 同一訂位兩度申請相同人數，舊通知不套用新結果', () {
    final latest = Reservation(id:'test', date:DateTime(2026,12,21), time:'19:00',party:4,
        name:'測試',phone:'',status:'confirmed',source:'web',createdAt:DateTime(2026,12,11),
        requestedParty:4,partyRequestCount:2,partyRequestStatus:'approved');
    expect(reservationNoticeBody('改人數申請','2 → 4 位，已婉拒',latest,requestSeq:1), '2 → 4 位，已婉拒');
    expect(reservationNoticeBody('改人數申請','2 → 4 位，已核准',latest,requestSeq:2), '2 → 4 位，已核准');
    expect(reservationNoticeBody('改人數申請','2 → 4 位，待確認',latest), '2 → 4 位');
    expect(reservationNoticeBody('改人數申請','2 → 4 位，待確認',latest,requestSeq:1), '2 → 4 位，之後又改了申請');
    expect(reservationNoticeBody('改人數申請','2 → 4 位，待確認',latest,requestSeq:2), '2 → 4 位，已核准');
  });
}
