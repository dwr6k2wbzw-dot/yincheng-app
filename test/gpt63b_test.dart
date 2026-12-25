// GPT63B（2026-12-13 ChatGPT 驗收）：電話檢查、同名員工、示範 AI（新店、今天營業額）、提醒建立者
//   flutter test test/gpt63b_test.dart
import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/staff_add.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('zh_TW'));
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('GPT63B-13：店家改訂位的電話，整串同一個數字、不到 8 個數字都擋；舊資料沒改不擋', () {
    expect(reservationPhoneProblem('0000000000'), contains('整串同一個數字'));
    expect(reservationPhoneProblem('1111-111-111'), contains('整串同一個數字'));
    expect(reservationPhoneProblem('++++++++'), '電話看起來不完整');
    expect(reservationPhoneProblem('0912345678'), isNull);
    expect(reservationPhoneProblem(''), isNull);
    expect(reservationPhoneProblem('0000000000', original: '0000000000'), isNull);
  });

  test('GPT63B-14：新增員工跟這家店已經有的人同名不收', () {
    final stores = {'s': StaffStoreMode.schedule};
    expect(staffAddProblem(name: ' 測試丁 ', stores: stores, taken: const ['阿樂', '測試丁']), staffNameTaken('測試丁'));
    expect(staffAddProblem(name: '測試丁B', stores: stores, taken: const ['測試丁']), isNull);
  });

  test('GPT63B-06：剛開的店問 AI 不會出錯', () async {
    final repo = DemoRepository();
    await repo.signUp('new@demo', 'password123');
    final store = await repo.signupCreateStore('晨光咖啡', '阿光');
    for (final q in ['每週三平均營業額多少？', '今天營業額多少？', '這個月賺多少？']) {
      final a = await repo.askAssistant(store, q, const [], routes: const ['booking', 'shift']);
      expect(a.answer, isNot(contains('Null check')), reason: q);
      expect(a.answer, isNotEmpty);
    }
  });

  test('GPT63B-08：問今天／昨天營業額，只回那一天', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'demo');
    final rev = (await repo.allRevenueEntries('yc'))
        .where((e) => e.received > 0)
        .toList()
      ..sort((a, b) => b.bizDate.compareTo(a.bizDate));
    final day = rev.first;
    repo.assistantToday = () => day.bizDate;
    final a = await repo.askAssistant('yc', '今天營業額多少？', const []);
    expect(a.answer, contains('${day.bizDate.month}/${day.bizDate.day}'));
    expect(a.answer, isNot(contains('一共')));
    repo.assistantToday = () => day.bizDate.add(const Duration(days: 1));
    final b = await repo.askAssistant('yc', '昨天營業額', const []);
    expect(b.answer, contains('${day.bizDate.month}/${day.bizDate.day}'));
  });

  test('GPT63B-07：自己建的提醒改過之後，還是自己建的（可以再改、刪）', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'demo');
    await repo.saveReminder('yc', WorkReminder(id: '', title: 'QA每日', repeat: 'daily', startDate: zgNow()), isNew: true);
    final r = (await repo.handoverBoard('yc')).reminders.firstWhere((x) => x.title == 'QA每日');
    expect(r.createdBy, repo.currentUserId);
    // 畫面改的時候送的是新組的一筆（沒帶建立者）
    await repo.saveReminder('yc', WorkReminder(id: r.id, title: 'QA改提醒', repeat: 'daily', startDate: r.startDate));
    final r2 = (await repo.handoverBoard('yc')).reminders.firstWhere((x) => x.id == r.id);
    expect(r2.title, 'QA改提醒');
    expect(r2.createdBy, repo.currentUserId);
  });
}
