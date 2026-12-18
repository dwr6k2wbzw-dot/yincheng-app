// 程式碼檢查第 1 批：薪資與打卡（CR-HR，2026-12-18）
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/biz_cutoff.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/widgets/number_field.dart' show payrollNumberFormatter;

void main() {
  setUp(() => bizCutoffMinutes = 360);

  test('CR-HR-14：跨夜班從班表帶入下班 07:00，算隔天早上', () {
    const sched = (inH: 22, inM: 0, outH: 7, outM: 0);
    final at = amendInstant(DateTime(2026, 12, 10), 'out', 7, 0, sched);
    expect(at.toUtc(), DateTime.utc(2026, 12, 10, 23)); // 台北 12/11 07:00
    // 換日時間前的（凌晨 3 點下班）本來就算隔天
    expect(amendInstant(DateTime(2026, 12, 10), 'out', 3, 0, sched).toUtc(), DateTime.utc(2026, 12, 10, 19));
    // 白天班 09–17 下班不動
    expect(amendInstant(DateTime(2026, 12, 10), 'out', 17, 0, (inH: 9, inM: 0, outH: 17, outM: 0)).toUtc(),
        DateTime.utc(2026, 12, 10, 9));
    // 白天班 18–22，手填實際下班 12:00：不挪到隔天（Codex P2）
    expect(amendInstant(DateTime(2026, 12, 10), 'out', 12, 0, (inH: 18, inM: 0, outH: 22, outM: 0)).toUtc(),
        DateTime.utc(2026, 12, 10, 4));
    // 跨夜班 22–07，手填 12:00（離班表下班超過 4 小時）：照當天
    expect(amendInstant(DateTime(2026, 12, 10), 'out', 12, 0, sched).toUtc(), DateTime.utc(2026, 12, 10, 4));
    // 上班不動
    expect(amendInstant(DateTime(2026, 12, 10), 'in', 22, 0, sched).toUtc(), DateTime.utc(2026, 12, 10, 14));
  });

  test('CR-HR-15：薪資數字欄貼上 -500、1:30 整個不收', () {
    TextEditingValue v(String t) => TextEditingValue(text: t);
    expect(payrollNumberFormatter.formatEditUpdate(v('12'), v('-500')).text, '12');
    expect(payrollNumberFormatter.formatEditUpdate(v(''), v('1:30')).text, '');
    expect(payrollNumberFormatter.formatEditUpdate(v('1'), v('1.5')).text, '1.5');
    expect(payrollNumberFormatter.formatEditUpdate(v('1.5'), v('1.5.')).text, '1.5');
  });

  test('CR-HR-04：資料庫回 none＝這個月還沒建立', () {
    expect(PayrollReport.fromRow({'status': 'none'}).status, isNull);
    expect(PayrollReport.fromRow({'status': 'draft'}).status, 'draft');
  });

  test('CR-HR-02：日薪照班表帶入一律用「上班＋特休」天數', () {
    const est = PayrollEstimateRow(personId: 'p', name: '甲', payType: 'daily', basis: 'payroll', days: 2, schedDays: 2, schedPaidDays: 3);
    expect(scheduleFill(payType: 'daily', sched: est)!.value, 3);
  });

  test('CR-HR-01：照班表帶入連加給一起帶，一次帶入也會列出加給不一樣的人', () {
    const lsa = LsaHours(hol: 8, holDays: 1);
    const est = PayrollEstimate([
      PayrollEstimateRow(personId: 'p', name: '甲', payType: 'hourly', schedHours: 8, schedLsa: lsa),
    ]);
    final f = scheduleFill(payType: 'hourly', sched: est.rows.first)!;
    expect(f.lsa!.hol, 8);
    const row = PayrollRow(personId: 'p', name: '甲', payType: 'hourly', hours: 8, otMode: 'lsa', editable: true);
    expect(batchScheduleFills([row], est).length, 1); // 時數一樣，但加給還沒帶
    const manual = PayrollRow(personId: 'p', name: '甲', payType: 'hourly', hours: 8, otMode: 'lsa', editable: true, lsaManual: true);
    expect(batchScheduleFills([manual], est), isEmpty); // 手動改過加給的不蓋
  });

  test('CR-HR-01（Codex P2）：班表分出 0.25 小時的加給，帶入時取到半小時', () {
    const est = PayrollEstimateRow(personId: 'p', name: '甲', payType: 'hourly', schedHours: 8.25,
        schedLsa: LsaHours(ot1: 0.25, hol: 8.25, holDays: 1));
    final f = scheduleFill(payType: 'hourly', sched: est)!;
    expect(f.lsa!.ot1, 0.5);
    expect(f.lsa!.hol, 8.5);
  });

  test('CR-HR-33：只有下班卡，我的出勤寫漏打上班', () {
    final rows = [
      MyAttendanceRecord(kind: 'punch', id: 'o1', punchType: 'out', at: DateTime.utc(2026, 12, 1, 10), storeName: '店', storeId: 's', status: 'ok'),
      MyAttendanceRecord(kind: 'punch', id: 'i2', punchType: 'in', at: DateTime.utc(2026, 12, 2, 1), storeName: '店', storeId: 's', status: 'ok'),
      MyAttendanceRecord(kind: 'punch', id: 'o2', punchType: 'out', at: DateTime.utc(2026, 12, 2, 9), storeName: '店', storeId: 's', status: 'ok'),
    ];
    expect(myMissingInIds(rows), {'o1'});
  });
}
