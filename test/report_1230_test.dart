// 全店實測 2026-12-30 三份報告：不用畫面就能驗的規則（兩家店、掌燈都跑）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/attendance_models.dart' show PayRate;
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/revenue_stats.dart';
import 'package:yincheng_ops/data/stock_count_text.dart' show stockCountSubtitle;
import 'package:yincheng_ops/data/stock_math.dart';

void main() {
  test('補登前幾天：只列還沒記的日子；公休、開始用以前的不算（第三份報告 操作 5）', () {
    final today = DateTime(2026, 12, 29); // 週二
    List<String> days(Iterable<int> done, {DateTime? first, List<int> closed = const []}) =>
        [for (final d in revenueMissingDays([for (final x in done) DateTime(2026, 12, x)], today, first: first, closed: closed)) '${d.month}/${d.day}'];
    expect(days([20, 21, 22, 24, 26, 28], first: DateTime(2026, 12, 20)), ['12/27', '12/25', '12/23']);
    expect(days([20, 21, 22, 24, 26, 28], first: DateTime(2026, 12, 20), closed: [7]), ['12/25', '12/23'], reason: '12/27 週日公休');
    expect(days([for (var i = 1; i <= 28; i++) i], first: DateTime(2026, 12)), isEmpty);
    expect(days([], first: null), isEmpty, reason: '一筆都還沒記過的新店，不列一整排');
    expect(days([28], first: DateTime(2026, 11, 1)).last, '11/28', reason: '最多往前 31 天');
  });

  test('平常沒在記來客數的店，沒填就不問；平常有記的才問（第三份報告 操作 5）', () {
    List<({double revenue, int guests})> d(List<int> guests) => [for (final g in guests) (revenue: 1000, guests: g)];
    expect(usuallyCountsGuests(d([10, 12, 0, 9])), isTrue);
    expect(usuallyCountsGuests(d([0, 0, 0, 9])), isFalse);
    expect(usuallyCountsGuests(d([5, 6])), isFalse, reason: '才記兩天，看不出習慣');
    expect(usuallyCountsGuests([...d([for (var i = 0; i < 14; i++) 0]), ...d([for (var i = 0; i < 40; i++) 9])]), isFalse, reason: '最近兩週都沒記了');
    expect(usuallyCountsGuests([(revenue: 0, guests: 0), (revenue: 0, guests: 0), ...d([1, 1, 1])]), isTrue, reason: '沒做生意的日子不看');
  });

  test('刪掉進貨前說庫存會怎麼變：扣回哪些、退貨是加回；沒入過庫的不說（B03）', () {
    StockReceiveLine l(String name, double qty, {String? unit, bool done = true, String? to = 'p', double? stock}) =>
        StockReceiveLine(itemId: name, name: name, qty: qty, unit: unit, done: done, productId: to, stockQty: stock);
    expect(purchaseStockBackText([l('海鹽琴酒', 3, unit: '瓶', stock: 3), l('通寧水', 1, unit: '箱', stock: 24), l('冰塊', 2, to: null), l('檸檬', 5, done: false)]),
        '庫存會扣回：海鹽琴酒 3 瓶、通寧水 24\n之後盤點過的，照盤點的數字，不會變。');
    expect(purchaseStockBackText([l('白桃梅酒', -2, unit: '瓶', stock: -2)]), '庫存會加回：白桃梅酒 2 瓶\n之後盤點過的，照盤點的數字，不會變。');
    expect(purchaseStockBackText([l('冰塊', 2, to: null)]), isNull);
    expect(purchaseStockBackText([]), isNull);
  });

  test('剛新增、還沒上班的時薪人員：示範版不再替他扣勞健保，實發是 0 不是負的（第三份報告 數字 3）', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo.tw', 'demo');
    final month = DateTime(bizToday().year, bizToday().month);
    final id = (await repo.staffCreate(fullName: '周大雄', kind: 'part', stores: ['yc'])).people['yc']!;
    await repo.addPayRate('yc', id, PayRate(id: '', effectiveFrom: bizToday(), payType: 'hourly', amount: 207, pensionSelfRate: 0));
    await repo.preparePayroll('yc', month);
    final r = (await repo.payrollMonth('yc', month)).firstWhere((r) => r.personId == id);
    expect((r.hours ?? 0, r.gross, r.extras.laborIns, r.extras.healthIns), (0, 0, 0, 0));
  });

  test('發布薪資前：實發是負的人會列出來', () {
    final month = DateTime(2026, 11);
    PayrollRow row(String name, double? gross) => PayrollRow(personId: name, name: name, payType: 'hourly', baseAmount: 200, autoHours: 10, gross: gross);
    final w = payrollPublishWarnings(month, DateTime(2026, 12, 9), [row('小安', 2000), row('周大雄', -449), row('小魚', null)], null);
    expect(w.single, allOf(contains('周大雄 −\$449'), isNot(contains('小安')), contains('待匯款')));
  });

  test('示範版的盤點紀錄：同一天又盤一次，之前那幾筆「第幾次」不會跟著變；有幾點盤的（全店實測 2026-12-30 B06）', () async {
    final repo = DemoRepository();
    await repo.signIn('staff@demo.tw', 'demo');
    final ids = [for (final p in await repo.products('yc')) p.id];
    Future<Map<String, String>> labels() async {
      final all = await repo.stockCounts('yc');
      return {for (final c in all) if (c.bizDate == all.first.bizDate) c.id: stockCountSubtitle(c, all)};
    }
    await repo.submitStockCount('yc', {for (final id in ids.take(3)) id: 2}, requestId: 'a', seenAt: null);
    final first = await labels();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await repo.submitStockCount('yc', {for (final id in ids.take(2)) id: 1}, requestId: 'b', seenAt: null);
    final second = await labels();
    for (final e in first.entries) {
      if (e.value.contains('當天第')) expect(second[e.key], e.value, reason: '原本那筆的次序不變');
      expect(second[e.key], contains('盤・'), reason: '寫幾點盤的');
    }
    expect(second.values.first, contains('當天第 ${second.length} 次'), reason: '最新的是最後一次');
  });

  test('示範版的指休、特別日子要幾人：只改那個月；員工過了截止日不能改（全店實測 2026-12-30 C01）', () async {
    final repo = DemoRepository();
    await repo.signIn('staff@demo.tw', 'demo');
    final now = DateTime(bizToday().year, bizToday().month);
    DateTime m(int n) => DateTime(now.year, now.month + n);
    Future<Map<int, String>> of(int n) async => (await repo.shiftPlanSetup('yc', m(n))).requests['f2'] ?? const {};
    for (final d in [1, 2, 3]) {
      await repo.setShiftRequest('yc', 'f2', DateTime(m(2).year, m(2).month, d), 'off');
    }
    expect(await of(2), {1: 'off', 2: 'off', 3: 'off'});
    for (final n in [0, 1, 3, 14]) {
      expect(await of(n), isEmpty, reason: '第 $n 個月後的月份不能跟著變');
    }
    await repo.setShiftRequest('yc', 'f2', DateTime(m(3).year, m(3).month, 2), 'on');
    await repo.setShiftRequest('yc', 'f2', DateTime(m(3).year, m(3).month, 2), null);
    expect((await of(2))[2], 'off', reason: '改別的月份的同一天，這個月不動');
    // 這個月早就截止了：員工改不了，老闆、店長可以替他改
    await expectLater(repo.setShiftRequest('yc', 'f2', DateTime(now.year, now.month, 5), 'off'), throwsA(predicate((e) => '$e'.contains('截止'))));
    expect(await of(0), isEmpty);
    await repo.signIn('manager@demo.tw', 'demo');
    await repo.setShiftRequest('yc', 'f2', DateTime(now.year, now.month, 5), 'off');
    expect(await of(0), {5: 'off'});
    await repo.setShiftStaffingDay('yc', DateTime(m(1).year, m(1).month, 10), 6);
    expect((await repo.shiftPlanSetup('yc', m(1))).specialDays, {10: 6});
    expect((await repo.shiftPlanSetup('yc', m(2))).specialDays, isEmpty);
  });

  test('示範版的薪資單：員工看到的就是店裡已經發布的那一份；上個月發布了才多一張（全店實測 2026-12-30 C03）', () async {
    final repo = DemoRepository(paidMonth: true);
    final now = DateTime(bizToday().year, bizToday().month), last = DateTime(now.year, now.month - 1);
    for (final (who, pid) in [('staff', 'f2'), ('part', 'p0')]) {
      await repo.signIn('$who@demo.tw', 'demo');
      final slips = await repo.myPayslips('yc');
      expect(slips, hasLength(1));
      await repo.signIn('owner@demo.tw', 'demo');
      final m = slips.single.month;
      expect((await repo.payrollReport('yc', m)).status, 'published');
      final row = (await repo.payrollMonth('yc', m)).firstWhere((r) => r.personId == pid);
      expect((slips.single.gross, slips.single.hours, slips.single.days), (row.gross, row.hours, row.days));
      expect((await repo.payrollReport('yc', last)).status, isNull, reason: '上個月還沒建立，員工那邊也沒有');
    }
    await repo.preparePayroll('yc', last);
    if (!AppConfig.selfSignup) await repo.setPayrollExempt('yc', 'demo-no-rate', true); // 兩家店的示範多一位還沒填薪資的
    await repo.publishPayroll('yc', last);
    final row = (await repo.payrollMonth('yc', last)).firstWhere((r) => r.personId == 'p0');
    await repo.signIn('part@demo.tw', 'demo');
    final slips = await repo.myPayslips('yc');
    expect([for (final s in slips) s.month], [last, DateTime(now.year, now.month - 2)]);
    expect(slips.first.gross, row.gross);
  });

  test('示範版：先建上個月、或直接建這個月，這個月的薪資都一樣（原本差兩筆全勤獎金 2,000；GPT 驗收 ZD30-01）', () async {
    final now = DateTime(bizToday().year, bizToday().month);
    Future<List<(String, double?)>> pay({required bool lastFirst}) async {
      final repo = DemoRepository(paidMonth: true);
      await repo.signIn('owner@demo.tw', 'demo');
      if (lastFirst) await repo.preparePayroll('yc', DateTime(now.year, now.month - 1));
      await repo.preparePayroll('yc', now);
      return [for (final r in await repo.payrollMonth('yc', now)) (r.name, r.gross)];
    }

    expect(await pay(lastFirst: false), await pay(lastFirst: true));
    // 建之前的預估、建好的應發也是同一筆（月薪的人；時薪、日薪另外看班表）
    final repo = DemoRepository(paidMonth: true);
    await repo.signIn('owner@demo.tw', 'demo');
    Future<Map<String, double?>> est() async =>
        {for (final r in (await repo.payrollEstimate('yc', now)).rows) if (r.payType == 'monthly') r.name: r.estimate};
    final before = await est();
    expect(before, isNotEmpty);
    await repo.preparePayroll('yc', now);
    expect(await est(), before);
  });

  test('示範版的兼職帳號：這個月、下個月、再下個月的班表都連得到自己（第三份報告 三-7）', () async {
    final repo = DemoRepository();
    await repo.signIn('part@demo.tw', 'demo');
    for (var n = 0; n < 3; n++) {
      final m = DateTime(bizToday().year, bizToday().month + n);
      final me = (await repo.shiftMonth('yc', m)).people.where((p) => p.userId != null && p.userId == repo.currentUserId);
      expect([for (final p in me) p.id], ['p0'], reason: '${m.month} 月');
    }
  });
}
