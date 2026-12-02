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
  });
}
