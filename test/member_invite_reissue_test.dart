// 自訂成員的邀請碼重發：稱呼和開關要照原本那張帶過去，不會變成一般兼職（Codex 2026-12-16）
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('邀請清單讀得到自訂成員的開關', () {
    final i = MemberInvite.fromRow({
      'id': 'i1',
      'display_name': '林會計',
      'role': 'parttime',
      'created_at': '2026-12-16T00:00:00Z',
      'expires_at': '2026-12-23T00:00:00Z',
      'label': '會計',
      'perms': {'revenue': true, 'reservations': false, 'x': 'bad'},
    });
    expect(i.label, '會計');
    expect(i.perms, {'revenue': true, 'reservations': false});
  });

  test('一般邀請沒有開關', () {
    final i = MemberInvite.fromRow({
      'id': 'i2',
      'display_name': '小王',
      'role': 'staff',
      'created_at': '2026-12-16T00:00:00Z',
      'expires_at': '2026-12-23T00:00:00Z',
    });
    expect(i.label, isNull);
    expect(i.perms, isEmpty);
  });

  test('示範版：自訂成員的邀請記得開關', () async {
    final repo = DemoRepository();
    await repo.signUp('new@demo', 'password123');
    final store = await repo.signupCreateStore('晨光咖啡', '阿光');
    await repo.createCustomInvite([store], '林會計', '會計', {'revenue': true, 'reservations': false});
    final i = (await repo.openInvites(store)).first;
    expect(i.label, '會計');
    expect(i.perms, {'revenue': true, 'reservations': false});
  });

  test('示範版：重發是同一張換一組碼，稱呼、開關、班表怎麼辦都照原本，舊的不見', () async {
    final repo = DemoRepository();
    await repo.signUp('new@demo', 'password123');
    final store = await repo.signupCreateStore('晨光咖啡', '阿光');
    await repo.createCustomInvite([store], '林會計', '會計', {'revenue': true, 'reservations': false}, mode: 'new');
    final old = (await repo.openInvites(store)).first;
    await repo.reissueInvite(old.id);
    final now = (await repo.openInvites(store)).where((i) => i.displayName == '林會計').single;
    expect(now.id, isNot(old.id));
    expect((now.label, now.shiftMode, now.role), ('會計', 'new', Role.parttime));
    expect(now.perms, {'revenue': true, 'reservations': false});
    expect(() => repo.reissueInvite(old.id), throwsA(anything), reason: '舊的已經作廢了');
  });
}
