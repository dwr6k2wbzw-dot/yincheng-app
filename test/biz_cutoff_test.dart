// 營業日幾點換日，每家店自己設（ops 0273，老闆 2026-12-16；GPT 驗收早餐店範本 P1-01）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/biz_cutoff.dart';
import 'package:yincheng_ops/data/biz_time.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/reservation_models.dart';

Reservation _r(String time) => Reservation(
    id: 'r', date: DateTime(2026, 12, 16), time: time, party: 2, name: '測試', phone: '',
    status: 'confirmed', source: 'app', createdAt: DateTime(2026, 12, 15));

void main() {
  tearDown(() => setBizCutoff(null));

  test('沒設定＝凌晨 6 點（兩家店、原本的算法）', () {
    expect(bizCutoffMinutes, 360);
    expect(bizToday(DateTime(2026, 12, 16, 5, 59)), DateTime(2026, 12, 15));
    expect(bizToday(DateTime(2026, 12, 16, 6, 0)), DateTime(2026, 12, 16));
    expect(bizCutoffText(), '凌晨 6 點');
  });

  test('早餐店凌晨 3 點換日：05:30 開店就是當天', () {
    setBizCutoff(180);
    expect(bizToday(DateTime(2026, 12, 16, 5, 30)), DateTime(2026, 12, 16));
    expect(bizToday(DateTime(2026, 12, 16, 2, 59)), DateTime(2026, 12, 15));
    expect(bizMinute(5 * 60 + 30), 330, reason: '05:30 不再算隔天凌晨');
    expect(bizMinute(2 * 60), 1560);
    expect(reservationAt(_r('05:30')), DateTime.utc(2026, 12, 16, 5, 30));
    expect(reservationAt(_r('02:00')), DateTime.utc(2026, 12, 17, 2, 0));
    expect(taipeiInstant(DateTime(2026, 12, 16), 5, 30), DateTime.utc(2026, 12, 15, 21, 30));
    expect(slotFromTimeline(DateTime(2026, 12, 16), 1440 + 200), (DateTime(2026, 12, 17), '03:20'));
    expect(bizCutoffText(), '凌晨 3 點');
  });

  test('酒吧照舊：05:30 算隔天凌晨', () {
    expect(reservationAt(_r('05:30')), DateTime.utc(2026, 12, 17, 5, 30));
    expect(taipeiInstant(DateTime(2026, 12, 16), 5, 30), DateTime.utc(2026, 12, 16, 21, 30));
  });

  test('讀資料庫的時間、每家店記自己的', () {
    expect(parseBizCutoff('03:00:00'), 180);
    expect(parseBizCutoff('05:30'), 330);
    expect(parseBizCutoff('07:00:00'), isNull, reason: '超過 6 點不收');
    expect(parseBizCutoff(null), isNull);
    rememberBizCutoff('早餐店', '03:00:00');
    rememberBizCutoff('酒吧', '06:00:00');
    expect(bizCutoffOf('早餐店'), 180);
    expect(bizCutoffOf('酒吧'), 360);
    expect(bizCutoffOf('沒記到的店'), 360);
    expect(bizCutoffText(0), '半夜 12 點');
    expect(bizCutoffText(330), '凌晨 5 點半');
    expect(bizCutoffText(30), '半夜 12 點半');
  });
}
