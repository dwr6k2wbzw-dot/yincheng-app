// 老闆在別台調了開關（身分沒變）：這台重新確認身分後，目前這家店的開關要跟著換（Codex 2026-12-16）
// App 會載入網頁專用的程式，要用瀏覽器跑：flutter test --platform chrome test/member_perms_refresh_test.dart
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';

class _Repo extends DemoRepository {
  Map<String, bool> perms = const {};
  String? label;
  String name = '晨光咖啡';
  @override
  bool get isSignedIn => true;
  @override
  Future<List<Membership>> myMemberships() async => [
        Membership(storeId: 's1', storeName: name, role: Role.parttime, displayName: '小林', perms: perms, label: label),
      ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('身分沒變、開關變了：current 換成新的開關', () async {
    final repo = _Repo();
    final state = AppState(repo);
    expect(await state.refreshRoles(), isTrue);
    expect(state.current!.perms, isEmpty);
    repo.perms = {'revenue': true};
    repo.label = '會計';
    expect(await state.refreshRoles(), isTrue);
    expect(state.current!.perms, {'revenue': true});
    expect(state.current!.label, '會計');
    // 再收回去
    repo.perms = const {};
    expect(await state.refreshRoles(), isTrue);
    expect(state.current!.perms, isEmpty);
  });

  test('別台改店名，重新確認後用新名字安裝桌面圖示', () async {
    final repo = _Repo();
    final state = AppState(repo);
    await state.refreshRoles();
    repo.name = '晨光二店';
    await state.refreshRoles();
    expect(state.current!.storeName, '晨光二店');
    expect(state.current!.storeId, 's1');
  });

  test('什麼都沒變：current 不換（避免整個畫面重建）', () async {
    final repo = _Repo()..perms = {'revenue': true};
    final state = AppState(repo);
    await state.refreshRoles();
    final before = state.current;
    await state.refreshRoles();
    expect(identical(state.current, before), isTrue);
  });
}
