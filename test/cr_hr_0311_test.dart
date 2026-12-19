import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/biz_cutoff.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll_schedule_save.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/services/attendance_csv.dart';
import 'package:yincheng_ops/services/clock.dart';
import 'package:yincheng_ops/widgets/number_field.dart';

void main() {
  test('HR-14 班表的上班真實日期決定下班日，跨午夜及換日都算對', () {
    final previous = bizCutoffMinutes;
    addTearDown(() => setBizCutoff(previous));
    setBizCutoff(360);
    final date = DateTime(2031, 12, 31);
    DateTime end(String range, int hour, [int minute = 0]) =>
        toTaipei(amendInstant(date, 'out', hour, minute, scheduleTimes(range, {})));
    expect(end('05:30-10:30', 10, 30), DateTime.utc(2032, 1, 1, 10, 30));
    expect(end('22:00-07:00', 7), DateTime.utc(2032, 1, 1, 7));
    expect(end('18:00-22:00', 12), DateTime.utc(2031, 12, 31, 12));
    expect(end('18:00-23:50', 0, 5), DateTime.utc(2032, 1, 1, 0, 5));
    setBizCutoff(180);
    expect(end('05:30-10:30', 10, 30), DateTime.utc(2031, 12, 31, 10, 30));
  });

  testWidgets('HR-15 逐鍵打負號、冒號或貼上不刪符號，修正才通過', (tester) async {
    final c = TextEditingController();
    addTearDown(c.dispose);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: NumberField(
      controller: c, decoration: const InputDecoration(), decimals: true, keepInvalid: true,
    ))));
    final field = find.byType(TextField);
    for (final invalid in ['-500', '1:30', '1.2.3']) {
      await tester.enterText(field, '');
      for (final ch in invalid.split('')) {
        await tester.enterText(field, c.text + ch);
      }
      expect(c.text, invalid);
      expect(payrollNumberError(c.text, decimals: 2), isNotNull);
      await tester.enterText(field, '');
      await tester.enterText(field, invalid);
      expect(payrollNumberError(c.text, decimals: 2), isNotNull);
    }
    await tester.enterText(field, '1.5');
    expect(payrollNumberError(c.text, decimals: 1), isNull);
  });

  test('HR-30 代補只限本店在職名單，跨店與停用人員不提供', () {
    final roster = ShiftMonth(DateTime(2031, 3), [
      ShiftPerson(id: 'a', name: '甲'), ShiftPerson(id: 'b', name: '乙', active: false),
    ], {}, {}, {}, []);
    expect(roster.hasActivePerson('a'), isTrue);
    expect(roster.hasActivePerson('b'), isFalse);
    expect(roster.hasActivePerson('other'), isFalse);
  });

  test('HR-03、NEW-01 舊版整批帶入不能沖掉獎金，重讀照留手填的假日加給', () async {
    final repo = DemoRepository(), month = DateTime(2030, 10);
    await repo.setPayrollOvertime('s', 'lsa', 200);
    await repo.preparePayroll('s', month);
    Future<PayrollRow> read() async => (await repo.payrollMonth('s', month)).firstWhere((r) => r.payType == 'hourly');
    final before = await read();
    const fill = ScheduleFill(8, lsa: LsaHours());
    expect(before.updatedAtRaw, isNotNull);
    await repo.savePayrollEntry('s', before.personId, month,
        bonus: 3000, lsa: const LsaHours(hol: 2), expectUpdatedAt: before.updatedAtRaw);
    await expectLater(savePayrollScheduleRow(repo, 's', month, before, fill), throwsA(isA<StaleWrite>()));
    final changed = await read();
    expect(keepScheduleExtras(changed), isTrue);
    await savePayrollScheduleRow(repo, 's', month, changed, fill);
    final saved = await read();
    expect(saved.bonus, 3000);
    expect(saved.lsa.hol, 2);
    expect(saved.hours, 8);
    const unknown = PayrollRow(personId: 'a', name: '甲', payType: 'hourly');
    await expectLater(savePayrollScheduleRow(repo, 's', month, unknown, fill), throwsA(isA<StaleWrite>()));
  });

  test('NEW-01 沒有手填才能自動帶入，既有非零加給即使沒有打卡基準也保留', () {
    PayrollRow row({LsaHours lsa = const LsaHours(), bool manual = false}) =>
        PayrollRow(personId: 'p', name: '甲', payType: 'hourly', otMode: 'lsa', hours: 8,
            editable: true, lsa: lsa, lsaManual: manual);
    const est = PayrollEstimate([
      PayrollEstimateRow(personId: 'p', name: '甲', schedHours: 8, schedLsa: LsaHours(hol: 8)),
    ]);
    expect(batchScheduleFills([row()], est).single.fill.lsa!.hol, 8);
    expect(batchScheduleFills([row(lsa: const LsaHours(hol: 2))], est), isEmpty);
    expect(batchScheduleFills([row(manual: true)], est), isEmpty);
  });

  test('HR-12 照片預覽含正式班、備註、統計，版本缺漏或草稿不符即拒收', () {
    final month = DateTime(2031, 6);
    final data = <String, dynamic>{
      'month_version': '', 'notes_version': 'n1',
      'people': [{'name': '甲', 'id': 'p'}],
      'entries': [['p', 1, 'V']], 'notes': {'1': '包場'}, 'photos': [],
      'stats': {'p': {'should_off': 6}},
      'draft': {'id': 'd', 'created_at': '2031-06-01', 'processed_at': '2031-06-01T03:00:00.123456Z',
        'status': 'ready', 'draft': {'stats': {'甲': {'should_off': 8}}}},
    };
    final view = ShiftPhotoPreview.fromRow(month, 'd', data);
    expect(view.current.mark('p', 1), 'V');
    expect(view.current.notes[1], '包場');
    expect(view.current.stats['p']!.shouldOff, 6);
    expect(view.draft.stats['甲']!.shouldOff, 8);
    expect(view.draft.processedAtRaw, '2031-06-01T03:00:00.123456Z');
    for (final key in ['month_version', 'notes_version']) {
      expect(() => ShiftPhotoPreview.fromRow(month, 'd', {...data, key: null}), throwsA(isA<StaleWrite>()));
    }
    expect(() => ShiftPhotoPreview.fromRow(month, 'other', data), throwsA(isA<StaleWrite>()));
  });

  test('NEW-11 前後一天只配對，不輸出，真正孤立的卡仍提示', () {
    final start = DateTime(2031, 12, 31), end = DateTime(2032, 1, 1);
    AttendanceExportRow punch(DateTime day, String type, DateTime at) => AttendanceExportRow(
      businessDate: day, personName: '甲', punchType: type, punchedAt: at, storeName: 'A',
      source: 'pin', status: 'ok', flags: '', counted: true, punchId: 'id-$type',
    );
    final rows = [punch(start, 'in', DateTime.utc(2031, 12, 31, 14)), punch(end, 'out', DateTime.utc(2031, 12, 31, 23))];
    for (final date in [start, end]) {
      final csv = buildAttendanceCsv(rows, now: DateTime.utc(2032, 1, 3), from: date, to: date);
      expect(csv, isNot(contains('漏打')));
      expect(csv, contains(date == start ? 'id-in' : 'id-out'));
      expect(csv, isNot(contains(date == start ? 'id-out' : 'id-in')));
    }
    expect(buildAttendanceCsv([rows.last], from: end, to: end), contains('漏打上班'));
  });
}
