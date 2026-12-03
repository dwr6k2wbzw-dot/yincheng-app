// 示範版自己開的新店：名冊匯入的人在班表人員裡改名字、對應帳號，不會多出一個同樣的人
// （名冊匯入的人跟自己加的放在兩份清單，原本只改其中一份；Codex 審查）
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/staff_import.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(DemoRepository, String)> freshStoreWithImported() async {
    final repo = DemoRepository();
    await repo.signUp('new@demo', 'password123');
    final store = await repo.signupCreateStore('晨光咖啡', '阿光');
    final r = await repo.importStaff(store, const [StaffImportRow(line: 2, name: '小美', fullName: '林小美', kind: '兼職')], null, 'req-1');
    expect(r.inserted, 1);
    return (repo, store);
  }

  test('自己新增的正職，特休從 0 天開始（範例店的人才有 7 天）', () async {
    final repo = DemoRepository();
    await repo.signUp('new@demo', 'password123');
    final store = await repo.signupCreateStore('晨光咖啡', '阿光');
    await repo.saveShiftPerson(store, ShiftPerson(id: '', name: '小王', kind: 'full'), isNew: true);
    final month = DateTime(DateTime.now().year, DateTime.now().month);
    final p = (await repo.shiftMonth(store, month)).people.singleWhere((x) => x.name == '小王');
    final leave = await repo.specialLeaveStatus(store, month);
    expect(leave![p.id]!.balance, 0);
  });

  test('酒吧範本開的店：打卡設定照班別看時間，不要求設 V（同正式 attendance_setup_status）', () async {
    final repo = DemoRepository();
    await repo.signUp('new@demo', 'password123');
    final store = await repo.signupCreateStore('巷口小酒館', '阿光', kind: 'bar');
    final s = await repo.attendanceSetupStatus(store);
    expect(s.shiftCodes, isTrue);
    expect(s.hasTime, isTrue);
    expect(s.untimed, isEmpty);
  });

  test('名冊匯入的人在班表人員改全名：還是一個人，改的是原本那筆', () async {
    final (repo, store) = await freshStoreWithImported();
    final month = DateTime(DateTime.now().year, DateTime.now().month);
    final p = (await repo.shiftMonth(store, month)).people.singleWhere((x) => x.name == '小美');
    await repo.saveShiftPerson(store, ShiftPerson(id: p.id, name: '小美', fullName: '林美美', kind: p.kind, sortOrder: p.sortOrder));
    final people = (await repo.shiftMonth(store, month)).people.where((x) => x.id == p.id).toList();
    expect(people.length, 1);
    expect(people.single.fullName, '林美美');
  });

  test('自己新增的人不能跟名冊匯入的人同名', () async {
    final (repo, store) = await freshStoreWithImported();
    await expectLater(
      repo.saveShiftPerson(store, ShiftPerson(id: '', name: '小美', kind: 'part'), isNew: true),
      throwsA(isA<Exception>()),
    );
  });

  test('名冊匯入的人也能對應帳號', () async {
    final (repo, store) = await freshStoreWithImported();
    final month = DateTime(DateTime.now().year, DateTime.now().month);
    final p = (await repo.shiftMonth(store, month)).people.singleWhere((x) => x.name == '小美');
    await repo.assignShiftAccount(p.id, 'demo-user');
    final again = (await repo.shiftMonth(store, month)).people.where((x) => x.id == p.id).toList();
    expect(again.length, 1);
    expect(again.single.userId, 'demo-user');
    final me = (await repo.shiftAccountCandidates(store)).singleWhere((c) => c.userId == 'demo-user');
    expect(me.personId, p.id);
  });

  test('自己新增的人，再匯入同名的名冊：略過，不會變兩個人', () async {
    final (repo, store) = await freshStoreWithImported();
    await repo.saveShiftPerson(store, ShiftPerson(id: '', name: '小華', kind: 'part'), isNew: true);
    final r = await repo.importStaff(store, const [StaffImportRow(line: 2, name: '小華', kind: '兼職')], null, 'req-2');
    expect(r.inserted, 0);
    final month = DateTime(DateTime.now().year, DateTime.now().month);
    expect((await repo.shiftMonth(store, month)).people.where((x) => x.name == '小華').length, 1);
  });

  test('範例店的人名不會擋自己新店的匯入', () async {
    final (repo, store) = await freshStoreWithImported();
    final r = await repo.importStaff(store, const [StaffImportRow(line: 2, name: '阿明', kind: '正職')], null, 'req-3');
    expect(r.inserted, 1);
  });

  test('沒有薪率的人標了不計薪：不再算缺，可以發布', () async {
    final (repo, store) = await freshStoreWithImported();
    final month = DateTime(DateTime.now().year, DateTime.now().month);
    await repo.preparePayroll(store, month);
    expect((await repo.payrollReport(store, month)).missingNames, ['林小美']);
    final p = (await repo.shiftMonth(store, month)).people.singleWhere((x) => x.name == '小美');
    await repo.setPayrollExempt(store, p.id, true);
    await repo.preparePayroll(store, month);
    expect((await repo.payrollReport(store, month)).missingNames, isEmpty);
  });

  test('有薪率的人標了不計薪：不算進薪資預估（沒排班就不列）', () async {
    final (repo, store) = await freshStoreWithImported();
    final month = DateTime(DateTime.now().year, DateTime.now().month);
    await repo.importStaff(
        store, const [StaffImportRow(line: 2, name: '阿德', kind: '正職', hireDate: '2026-01-01', payType: '月薪', amount: '30000')], null, 'req-4');
    final p = (await repo.shiftMonth(store, month)).people.singleWhere((x) => x.name == '阿德');
    var row = (await repo.payrollEstimate(store, month)).rows.where((r) => r.personId == p.id).single;
    expect(row.estimate, 30000);
    await repo.setPayrollExempt(store, p.id, true);
    expect((await repo.payrollEstimate(store, month)).rows.where((r) => r.personId == p.id), isEmpty);
  });

  test('薪資預估照草稿：過完的月份用填的時數、獎金算進去（同正式 payroll_estimate）', () async {
    final (repo, store) = await freshStoreWithImported();
    await repo.importStaff(store, const [
      StaffImportRow(line: 2, name: '阿德', kind: '正職', hireDate: '2026-01-01', payType: '月薪', amount: '30000'),
      StaffImportRow(line: 3, name: '小芸', kind: '兼職', hireDate: '2026-01-01', payType: '時薪', amount: '200'),
    ], null, 'req-5');
    final now = DateTime.now();
    final last = DateTime(now.year, now.month - 1); // 過完的月份
    final people = (await repo.shiftMonth(store, last)).people;
    final de = people.singleWhere((x) => x.name == '阿德'), yun = people.singleWhere((x) => x.name == '小芸');
    await repo.preparePayroll(store, last);
    await repo.savePayrollEntry(store, de.id, last, bonus: 1000);
    await repo.savePayrollEntry(store, yun.id, last, hours: 10);
    final rows = {for (final r in (await repo.payrollEstimate(store, last)).rows) r.personId: r};
    expect(rows[de.id]!.estimate, 31000);
    expect(rows[de.id]!.extra, 1000);
    expect(rows[yun.id]!.basis, 'payroll');
    expect(rows[yun.id]!.estimate, 2000);
  });
}

