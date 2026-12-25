// 第四份報告（收費前 QA，2026-12-07）第一包：P0 與示範版的破綻
// - #01 範例酒吧的收款方式、營收分類照每天加總（原本月營收乘固定比例）
// - #02 薪資照員工資料的起薪；自己加的人不編時數
// - #06 範例店原本的人在員工資料、名冊匯出有電話與起薪
// - #07 示範版直接打開、帶 ?as=、?trial= 不停在登入頁
// - #08 範例店原本的人改排班身份、加入排班存得進去
// - #13 新增每月固定支出從那個月起算，之前的月份不變
// 公版那一份：加 --dart-define=SELF_SIGNUP=true 再跑一次（收款方式、營收分類只有公版有）。
import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<DemoRepository> signIn(String email) async {
    final repo = DemoRepository();
    await repo.signIn(email, 'x');
    return repo;
  }

  test('#07 示範版：直接打開、帶身分或試用狀態就進去；其他網址照舊要 ?auto=1', () {
    bool go(String url, {bool web = true}) => DemoRepository.demoAutoSignIn(Uri.parse(url), web: web);
    expect(go('https://x.github.io/yincheng-app/demo/'), isTrue);
    expect(go('https://x.github.io/yincheng-app/demo/?as=owner@demo'), isTrue);
    expect(go('https://x.github.io/yincheng-app/demo/?trial=ended'), isTrue);
    expect(go('https://x.github.io/yincheng-app/preview/ui-a/?as=staff@demo'), isTrue);
    expect(go('https://x.github.io/yincheng-app/preview/ui-a/?auto=1'), isTrue);
    expect(go('https://x.github.io/yincheng-app/preview/ui-a/'), isFalse, reason: '預覽版沒帶參數照舊先看登入頁');
    expect(go('file:///tmp/demo/', web: false), isFalse, reason: '測試環境不自動登入');
  });

  test('#01 範例酒吧：全現金、全酒水的日子，總覽的收款方式和分類照實際加總', () async {
    if (!AppConfig.selfSignup) return; // 收款方式、營收分類只有公版
    final repo = await signIn('owner@demo');
    final set = await repo.revenueLines('yc');
    String id(String name) => set.all.firstWhere((l) => l.name == name).id;
    // 四個月前（範例資料只有前三個月）：自己記兩天
    final now = zgNow();
    final m = DateTime(now.year, now.month - 4);
    for (final (d, amt, g) in [(1, 1000.0, 0), (2, 1200.0, 3)]) {
      await repo.saveRevenueEntry(
          'yc',
          RevenueEntry.withLines(
              bizDate: DateTime(m.year, m.month, d),
              lines: {id('現金'): amt, id('信用卡'): 0, id('行動支付'): 0, id('酒水'): amt, id('餐食'): 0},
              set: set,
              guests: g));
    }
    final s = await repo.monthlySummary('yc', m);
    expect(s.revenue, 2200);
    expect(s.lineAmounts![id('現金')], 2200);
    expect(s.lineAmounts![id('信用卡')], 0);
    expect(s.lineAmounts![id('行動支付')], 0);
    expect(s.lineAmounts![id('酒水')], 2200);
    expect(s.lineAmounts![id('餐食')], 0);

    // 範例的月份：每個分類的合計＝每天的欄位加總（不是乘比例）
    final last = DateTime(now.year, now.month - 1);
    final days = await repo.revenueEntriesBetween('yc', last, DateTime(last.year, last.month + 1, 0));
    final ls = (await repo.monthlySummary('yc', last)).lineAmounts!;
    expect(ls[id('酒水')], days.fold<double>(0, (a, e) => a + e.drinks));
    expect(ls[id('餐食')], days.fold<double>(0, (a, e) => a + e.food));
    expect(ls[id('現金')], days.fold<double>(0, (a, e) => a + e.cash));
    expect(ls[id('信用卡')], days.fold<double>(0, (a, e) => a + e.creditCard + e.amex));
    expect(ls[id('行動支付')], 0, reason: '範例日子沒有行動支付');
  });

  test('#02 #06 範例店：薪資、員工資料、名冊用同一份起薪；改了起薪薪資跟著改', () async {
    final repo = await signIn('owner@demo');
    final now = zgNow();
    final month = DateTime(now.year, now.month - 1);
    final dir = {for (final e in await repo.staffDirectory('yc')) e.personId: e};
    // 原本的人有電話與起薪（名冊匯出讀這一份）
    expect(dir['f2']!.phone, isNotEmpty);
    expect(dir['f2']!.ratePayType, 'monthly');
    expect(dir['f2']!.rateAmount, 38000);
    expect(dir['p0']!.rateAmount, 200);

    // 阿哲（f2）改成月薪 36,000，那個月重新帶入 → 本薪 36,000
    await repo.addPayRate('yc', 'f2',
        PayRate(id: '', effectiveFrom: DateTime(month.year, month.month, 1), payType: 'monthly', amount: 36000, insuredSalary: 36300));
    await repo.preparePayroll('yc', month);
    final rows = {for (final r in await repo.payrollMonth('yc', month)) r.personId: r};
    expect(rows['f2']!.baseAmount, 36000);
    expect(rows['f1']!.baseAmount, 37000);

    // 自己加的人只帶班表時數，不用範例假工時
    await repo.saveShiftPerson('yc', ShiftPerson(id: '', name: '測試純班表', kind: 'part', sortOrder: 0), isNew: true);
    final person = (await repo.shiftMonth('yc', month)).people.firstWhere((p) => p.name == '測試純班表');
    final next = DateTime(now.year, now.month - 2);
    await repo.addPayRate('yc', person.id,
        PayRate(id: '', effectiveFrom: DateTime(next.year, next.month, 1), payType: 'hourly', amount: 190));
    await repo.preparePayroll('yc', next);
    final added = (await repo.payrollMonth('yc', next)).where((r) => r.personId == person.id).firstOrNull;
    expect(added, isNotNull);
    expect(added!.scheduleBased, isTrue);
    expect(added.autoHours, 0, reason: '沒有排班，不能憑空帶 100.5 小時');
    expect(added.baseAmount, 190);
    await repo.setShift('yc', person.id, DateTime(next.year, next.month, 5), '11:00-17:00');
    await repo.preparePayroll('yc', next);
    final scheduled = (await repo.payrollMonth('yc', next)).singleWhere((r) => r.personId == person.id);
    expect(scheduled.autoHours, 6, reason: '有排班即使沒打卡，仍要帶入這個人的班表時數');
    expect(scheduled.hours, 6);
  });

  test('#08 範例店原本的人：改排班身份、關掉加入排班，重進還在', () async {
    final repo = await signIn('owner@demo');
    final now = zgNow();
    final p = (await repo.shiftMonth('yc', now)).people.firstWhere((x) => x.id == 'f2');
    await repo.saveShiftPerson(
        'yc',
        ShiftPerson(id: p.id, name: p.name, fullName: p.fullName, kind: 'part', sortOrder: p.sortOrder, active: false,
            userId: p.userId, userVerified: p.userVerified, linkId: p.linkId));
    final again = (await repo.shiftMonth('yc', now)).people.firstWhere((x) => x.id == 'f2');
    expect(again.kind, 'part');
    expect(again.active, isFalse);
    expect(again.name, p.name, reason: '名字照舊');
  });

  test('#13 新增每月固定支出從那個月起算，之前的月份是 0、不列在損益裡', () async {
    final repo = await signIn('owner@demo');
    final dec = DateTime(2026, 12), nov = DateTime(2026, 11), jan = DateTime(2027, 1);
    await repo.saveRecurringExpenseItem(
        'yc', RecurringExpenseItem(id: '', name: '電費', category: 'misc', amount: 3500),
        isNew: true, fromMonth: dec);
    final it = (await repo.recurringExpenseItems('yc')).firstWhere((e) => e.name == '電費');
    expect(it.amountFor(nov), 0);
    expect(it.notStartedBy(nov), isTrue);
    expect(it.amountFor(dec), 3500);
    expect(it.notStartedBy(dec), isFalse);
    expect(it.amountFor(jan), 3500);
    // 沒給起始月份（舊的寫法）照舊每個月都算
    await repo.saveRecurringExpenseItem(
        'yc', RecurringExpenseItem(id: '', name: '記帳費', category: 'misc', amount: 2000),
        isNew: true);
    final old = (await repo.recurringExpenseItems('yc')).firstWhere((e) => e.name == '記帳費');
    expect(old.amountFor(nov), 2000);
    expect(old.notStartedBy(nov), isFalse);
  });
}
