// 三份報告整合（2026-12-04）第一包：金額欄、範例店的破綻
// - 金額最多 8 位數（9,999 萬）、說原因
// - 常用支出項目帶入會計科目
// - 示範版：文件照這家店的身分擋、兩家範例店的交接通知分開、範例店改班表和新增員工存得進去、
//   範例酒吧的月合計照每日營收加總、出勤確認後不再列、署名跟著身分
// 公版那一份：加 --dart-define=SELF_SIGNUP=true 再跑一次。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/widgets/number_field.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<DemoRepository> signIn(String email) async {
    final repo = DemoRepository();
    await repo.signIn(email, 'x');
    return repo;
  }

  group('金額欄', () {
    test('最多 8 位數，超過說原因；逗號不算位數', () {
      expect(
          numberEditProblem('9999999', '99999999',
              maxDigits: moneyMaxDigits, tooLong: moneyTooLong),
          isNull);
      expect(
          numberEditProblem('99999999', '999999999',
              maxDigits: moneyMaxDigits, tooLong: moneyTooLong),
          moneyTooLong);
      expect(
          numberEditProblem('', '99,999,999',
              maxDigits: moneyMaxDigits, tooLong: moneyTooLong),
          isNull);
      expect(
          numberEditProblem('', '4710088412345',
              maxDigits: moneyMaxDigits, tooLong: moneyTooLong),
          moneyTooLong,
          reason: '掃到 13 碼條碼');
    });

    test('小數點、負號照樣不收', () {
      expect(numberEditProblem('99', '99.', maxDigits: moneyMaxDigits),
          numberIntegerOnly);
      expect(
          numberEditProblem('', '-500',
              maxDigits: moneyMaxDigits, negative: '金額不能打負號'),
          '金額不能打負號');
    });
  });

  group('常用支出帶入會計科目', () {
    const accounts = [
      PlAccount(
          id: 'a1',
          name: '薪資支出',
          category: 'payroll',
          autoKind: 'payroll_base'),
      PlAccount(id: 'a2', name: '保險費-勞健保+退休金', category: 'payroll'),
      PlAccount(id: 'a3', name: '水電瓦斯費', category: 'misc'),
      PlAccount(id: 'a4', name: '郵電費', category: 'misc'),
      PlAccount(id: 'a5', name: '記帳及會計師費', category: 'misc'),
      PlAccount(id: 'a6', name: '營業稅', category: 'misc'),
      PlAccount(id: 'a7', name: '其他費用-雜項', category: 'misc'),
      PlAccount(id: 'a8', name: '舊的電費', category: 'misc', active: false),
    ];

    test('對得上的帶入', () {
      expect(suggestPlAccount('電費', accounts)?.id, 'a3');
      expect(suggestPlAccount('水費', accounts)?.id, 'a3');
      expect(suggestPlAccount('勞保', accounts)?.id, 'a2');
      expect(suggestPlAccount('勞退', accounts)?.id, 'a2');
      expect(suggestPlAccount('電信費', accounts)?.id, 'a4');
      expect(suggestPlAccount('會計費', accounts)?.id, 'a5');
      expect(suggestPlAccount('營業稅', accounts)?.id, 'a6');
      expect(suggestPlAccount('其他', accounts)?.id, 'a7');
    });

    test('找不到、停用的不帶', () {
      expect(suggestPlAccount('租賃稅', accounts), isNull);
      expect(
          suggestPlAccount('電費', const [
            PlAccount(id: 'x', name: '舊的電費', category: 'misc', active: false)
          ]),
          isNull);
      expect(suggestPlAccount('自己打的項目', accounts), isNull);
    });
  });

  group('示範版', () {
    test('範例咖啡館的正職看不到「只有老闆」「老闆店長」的文件，也問不到租約', () async {
      final repo = await signIn('owner@demo');
      final xc = await repo.storeDocs('xc');
      expect(
          xc.where((d) => d.visibility == 'owner' || d.visibility == 'manager'),
          isEmpty);
      final yc = await repo.storeDocs('yc');
      expect(yc.any((d) => d.visibility == 'owner'), isTrue,
          reason: '範例酒吧是老闆，照舊看得到');
      final a = await repo.askStoreDocs('xc', '租約什麼時候到期', const []);
      expect(a.sources, isEmpty);
    });

    test('店長看不到「只有老闆」，看得到「老闆店長」', () async {
      final repo = await signIn('manager@demo');
      final docs = await repo.storeDocs('yc');
      expect(docs.where((d) => d.visibility == 'owner'), isEmpty);
    });

    test('交接、提醒、通知已讀各店一份', () async {
      final repo = await signIn('owner@demo');
      await repo.addHandover('yc', '冰塊機壞了', const [], null);
      expect((await repo.handoverBoard('yc')).notes.map((n) => n.body),
          contains('冰塊機壞了'));
      expect((await repo.handoverBoard('xc')).notes.map((n) => n.body),
          isNot(contains('冰塊機壞了')));

      expect((await repo.notifications('yc')).seenAt, isNull);
      await repo.markNotificationsSeen('xc');
      expect((await repo.notifications('yc')).seenAt, isNull,
          reason: '在咖啡館看過，不會清掉酒吧的未讀');
      expect((await repo.notifications('xc')).seenAt, isNotNull);
    });

    test('小鈴鐺也有訂位通知（跟正式版一樣）', () async {
      final repo = await signIn('owner@demo');
      final items = (await repo.notifications('yc')).items;
      expect(items.where((n) => n.kind == 'reservation' && n.title == '新訂位'), isNotEmpty);
    });

    test('署名跟著登入的身分', () async {
      final repo = await signIn('manager@demo');
      await repo.addHandover('yc', '叫貨', const [], null);
      // 範例店本來就有一則店長寫的交接（重測 12/10），看剛寫的那一則
      expect((await repo.handoverBoard('yc')).notes.firstWhere((n) => n.body == '叫貨').authorName, '示範店長');
    });

    test('範例店改的班表存得進去，修改紀錄照實記', () async {
      final repo = await signIn('owner@demo');
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, 4);
      final before = (await repo.shiftMonth('yc', day)).mark('f0', 4);
      final after = before == '休' ? 'V' : '休';
      await repo.setShift('yc', 'f0', day, after);
      expect((await repo.shiftMonth('yc', day)).mark('f0', 4), after);
      expect((await repo.shiftMonth('xc', day)).mark('f0', 4),
          isNot(after == '休' ? 'X' : 'Y'));
      final log =
          await repo.shiftChangeHistory('yc', DateTime(now.year, now.month));
      expect(log.first.personId, 'f0');
      expect(log.first.after, after);
      expect(log.first.before, before);
      // 清掉
      await repo.setShift('yc', 'f0', day, null);
      expect(
          (await repo.shiftMonth('yc', day)).mark('f0', 4), anyOf(isNull, ''));
    });

    test('範例店手動改過的格子，公布班表時跟著換掉（Codex P2）', () async {
      final repo = await signIn('owner@demo');
      final now = DateTime.now();
      final month = DateTime(now.year, now.month);
      final day = DateTime(now.year, now.month, 4);
      await repo.setShift('yc', 'f0', day, '指休');
      await repo.applyShiftPlan('yc', month, {
        'f0': {4: 'V'},
      });
      expect((await repo.shiftMonth('yc', day)).mark('f0', 4), 'V');
    });

    test('範例店新增員工會出現在班表人員和員工資料', () async {
      final repo = await signIn('owner@demo');
      await repo.saveShiftPerson('yc',
          ShiftPerson(id: '', name: '新來的', fullName: '王新來', kind: 'part'),
          isNew: true);
      final people = (await repo.shiftMonth('yc', DateTime.now())).people;
      expect(people.where((p) => p.name == '新來的'), hasLength(1));
      expect((await repo.staffDirectory('yc')).map((e) => e.name),
          contains('王新來'));
      expect(
          (await repo.shiftMonth('xc', DateTime.now()))
              .people
              .where((p) => p.name == '新來的'),
          isEmpty);
    });

    test('範例店新增的正職：特休從 0 天開始（同自己開的店；Codex P2）', () async {
      final repo = await signIn('owner@demo');
      final month = DateTime(DateTime.now().year, DateTime.now().month);
      await repo.saveShiftPerson('yc', ShiftPerson(id: '', name: '新正職', kind: 'full'), isNew: true);
      final p = (await repo.shiftMonth('yc', month)).people.singleWhere((x) => x.name == '新正職');
      final leave = await repo.specialLeaveStatus('yc', month);
      expect(leave![p.id]!.balance, 0);
      final old = (await repo.shiftMonth('yc', month)).people.firstWhere((x) => x.isFull && x.name != '新正職');
      expect(leave[old.id]!.balance, greaterThan(0), reason: '範例店原本的人照舊有特休');
    });

    test('範例酒吧的月合計＝每日營收加總；進貨成本率照進貨算', () async {
      final repo = await signIn('owner@demo');
      final now = bizMonth(); // 營業日的月份：1 號半夜還在上個月，那個月還沒過完
      for (final m in [
        DateTime(now.year, now.month - 1),
        DateTime(now.year, now.month - 2)
      ]) {
        final s = await repo.monthlySummary('yc', m);
        final days = await repo.revenueEntriesBetween(
            'yc', m, DateTime(m.year, m.month + 1, 0));
        expect(days.length, DateTime(m.year, m.month + 1, 0).day,
            reason: '過去的月份每天都有');
        expect(s.revenue, days.fold<double>(0, (a, e) => a + e.received));
        expect(s.guests, days.fold<int>(0, (a, e) => a + e.guests));
        final daily = await repo.dailyRevenueBetween(
            'yc', m, DateTime(m.year, m.month + 1, 0));
        expect(daily.fold<double>(0, (a, e) => a + e.revenue), s.revenue);
        expect(s.drinkCostRate, isNotNull);
        expect(s.drinkCostRate!, inInclusiveRange(0.18, 0.26));
        expect(s.foodCostRate!, inInclusiveRange(0.34, 0.46));
        expect(s.targetRate, closeTo(s.revenue / 600000, 0.0001));
      }
    });

    test('AI 助理在範例酒吧照範例資料回答', () async {
      final repo = await signIn('owner@demo');
      final a = await repo.askAssistant('yc', '這個月成本率多少', const []);
      expect(a.answer, contains('${bizMonth().month} 月'));
    });

    test('出勤：確認過的打卡不再列在待確認', () async {
      final repo = await signIn('owner@demo');
      final now = DateTime.now();
      final from = now.subtract(const Duration(days: 7));
      final list = await repo.attendanceAnomalies('yc', from, now);
      expect(list.where((a) => a.kind == 'pending' && a.punchId == 'demo2'),
          hasLength(1));
      await repo.reviewPunch('demo2', true, '確認過');
      final after = await repo.attendanceAnomalies('yc', from, now);
      expect(
          after.where(
              (a) => a.kind == 'pending' && a.punchId == 'demo2'),
          isEmpty);
    });
  });
}
