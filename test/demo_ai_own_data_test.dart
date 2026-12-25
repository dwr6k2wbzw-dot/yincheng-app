// 示範版的 AI 助理：自己開的新店照這家店登記的資料回答（公版試用報告 2026-12-02）。
// Codex 審查兩點：問明天的訂位前，先讀示範訂位頁剛送出的；這週跨月時，兩個月的班表都要算。
import 'package:yincheng_ops/zg_now.dart';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(DemoRepository, String)> freshStore() async {
    final repo = DemoRepository();
    await repo.signUp('new@demo', 'password123');
    final store = await repo.signupCreateStore('晨光咖啡', '阿光');
    repo.assistantToday = () => DateTime(2026, 12, 3); // 週四：這週是 11/30～12/6，跨月
    return (repo, store);
  }

  test('問明天的訂位：示範訂位頁剛送出的也算進去', () async {
    final (repo, store) = await freshStore();
    await repo.setupOnlineBooking(store,
        slug: 'morning-cafe',
        displayName: '晨光咖啡',
        slotTimes: const ['10:00', '12:00']);
    await repo.reservationSettings(store); // App 讀訂位設定時，把設定（含這一次的代號）寫給訂位頁
    await pumpEventQueue();
    expect((await repo.askAssistant(store, '明天有幾組訂位', const [])).answer,
        contains('還沒有訂位'));

    // 像示範訂位頁一樣送出一筆明天的訂位（帶著這一次打開示範版的代號）
    final prefs = await SharedPreferences.getInstance();
    final conf = jsonDecode(prefs.getString('zg_demo_booking')!) as Map;
    await prefs.setString(
      'zg_demo_booked',
      jsonEncode([
        {
          'token': 't1',
          'slug': 'morning-cafe',
          'session': (conf['morning-cafe'] as Map)['session'],
          'date': '2026-12-04',
          'time': '12:00',
          'party': 3,
          'name': '林 小姐',
          'phone': '0912345678',
          'email': 'guest@example.com',
          'lang': 'zh',
          'at': zgNow().toUtc().toIso8601String(),
          'status': 'confirmed',
          'party_request_status': null,
          'requested_party': null,
        },
      ]),
    );
    final a = await repo.askAssistant(store, '明天有幾組訂位', const []);
    expect(a.answer, contains('12/4'));
    expect(a.answer, contains('1 組、3 位'));
  });

  test('問這週誰上班：這週跨月時，上個月月底那幾天也算', () async {
    final (repo, store) = await freshStore();
    await repo.saveShiftPerson(
        store, ShiftPerson(id: '', name: '小美', fullName: '林小美', kind: 'part'),
        isNew: true);
    final p = (await repo.shiftMonth(store, DateTime(2026, 12)))
        .people
        .singleWhere((x) => x.name == '小美');
    await repo.setShift(store, p.id, DateTime(2026, 11, 30), 'V');
    await repo.setShift(store, p.id, DateTime(2026, 12, 4), 'V');
    final a = await repo.askAssistant(store, '這週誰上班', const []);
    expect(a.answer, contains('11/30～12/6'));
    expect(a.answer, contains('11/30（週一）1 人：林小美'));
    expect(a.answer, contains('12/4（週五）1 人：林小美'));
    expect(a.sources.single.title, '班表 11 月、12 月');
  });
}
