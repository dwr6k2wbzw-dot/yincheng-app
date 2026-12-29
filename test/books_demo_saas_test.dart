// 補拍單據、年度報表、營業稅一期跟總覽、進貨是同一個數字（第 6 批 C-25）；示範版的員工代墊、零用金。公版才跑：--dart-define=SELF_SIGNUP=true
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/books_period.dart';
import 'package:yincheng_ops/data/cash_source.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/employer_ins.dart' show EmployerInsMonth;
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/month_books.dart';
import 'package:yincheng_ops/data/month_lock.dart';
import 'package:yincheng_ops/data/payroll.dart' show PayrollEstimate;
import 'package:yincheng_ops/data/repository.dart' show StaleWrite;
import 'package:yincheng_ops/data/sales_tax.dart';
import 'package:yincheng_ops/data/tax_period_load.dart';

/// 讀不到每個月的課稅方式（斷線）
class _NoSettings extends DemoRepository {
  @override
  Future<Map<DateTime, PlMonthSettings>?> plMonthSettings(String storeId, List<DateTime> months) async => null;
}

class _NoInsurance extends DemoRepository {
  @override
  Future<EmployerInsMonth?> employerInsMonth(String storeId, DateTime month) async => null;
}

/// 薪資預估讀到一半：[error] 斷線要往上丟，資料庫說沒有權限的當作沒有
class _PayrollFails extends DemoRepository {
  _PayrollFails(this.error);
  final Object error;
  @override
  Future<PayrollEstimate> payrollEstimate(String storeId, DateTime month) => Future.error(error);
}

void main() {
  if (!AppConfig.selfSignup) return;
  final now = bizMonth();
  final months = [for (var i = 2; i >= 0; i--) DateTime(now.year, now.month - i)];

  test('好幾個月一起讀，每個月跟單獨讀那個月一樣', () async {
    final repo = DemoRepository();
    final all = await loadMonthBooks(repo, 'yc', months);
    for (final (i, m) in months.indexed) {
      final one = (await loadMonthBooks(repo, 'yc', [m])).single;
      final a = all[i].statement(all[i].summary!, storeId: 'yc', storeName: '示範酒吧');
      final b = one.statement(one.summary!, storeId: 'yc', storeName: '示範酒吧');
      expect((a.revenueTotal, a.profit, a.miscTotal), (b.revenueTotal, b.profit, b.miscTotal), reason: '${m.month} 月');
      expect(a.revenueTotal, (await repo.monthlySummaries('yc', [m])).single.revenue);
    }
    final p = PeriodStatement(months, [for (final b in all) b.statement(b.summary!, storeId: 'yc', storeName: '示範酒吧')]);
    expect(p.profit.total, closeTo(p.statements.fold<double>(0, (t, s) => t + s.profit), 0.001));
  });

  test('逐月顯示的數字加起來就是合計，不會差 1 元；手續費算到元（實測 2026-12-30 B07）', () async {
    final repo = DemoRepository();
    final first = (await repo.firstBooksMonth('yc'))!;
    final all = [for (var m = first; !m.isAfter(now); m = DateTime(m.year, m.month + 1)) m];
    final books = await loadMonthBooks(repo, 'yc', all);
    for (final b in books) {
      expect(b.cardFee(b.summary!) % 1, 0, reason: '${b.month.month} 月手續費 ${b.cardFee(b.summary!)}');
    }
    final p = PeriodStatement(all, [for (final b in books) b.statement(b.summary!, storeId: 'yc', storeName: '示範酒吧')]);
    for (final r in [p.revenueTotal, p.purchaseTotal, p.miscTotal, p.rentTotal, p.payrollTotal, p.profit]) {
      expect(r.amounts.fold<int>(0, (t, v) => t + v.round()), r.total.round(), reason: r.label);
    }
  });

  test('從哪個月開始有帳：最早的營收、進貨、支出、房租；自己開的新店什麼都沒有', () async {
    final repo = DemoRepository();
    final first = (await repo.firstBooksMonth('yc'))!;
    final revenue = (await repo.firstRevenueDate('yc'))!;
    expect(first.isAfter(DateTime(revenue.year, revenue.month)), isFalse);
    await repo.saveFixedCost('yc', DateTime(first.year, first.month - 2), 'rent', 60000);
    expect(await repo.firstBooksMonth('yc'), DateTime(first.year, first.month - 2), reason: '開店前先付的房租也是帳');
    await repo.preparePayroll('yc', DateTime(first.year, first.month - 3));
    expect(await repo.firstBooksMonth('yc'), DateTime(first.year, first.month - 3), reason: '開店前就發的薪水也是帳（Codex P2）');
    final early = DateTime(first.year, first.month - 5);
    await repo.saveRecurringExpenseItem('yc', RecurringExpenseItem(id: '', name: '場地租金', category: 'rent', amount: 30000), isNew: true, fromMonth: early);
    expect(await repo.firstBooksMonth('yc'), early, reason: '每月固定支出寫了從哪個月起，也從那個月開始列');
  });

  test('每月固定支出從哪個月起：看有寫的裡面最早、有金額的；每個月都算的看不出來', () {
    RecurringExpenseItem x(double amount, Map<DateTime, double> from) =>
        RecurringExpenseItem(id: 'x', name: '房租', category: 'rent', amount: amount, amountsFrom: from);
    expect(RecurringExpenseItem.firstMonthOf([]), isNull);
    expect(RecurringExpenseItem.firstMonthOf([x(5000, {})]), isNull);
    expect(RecurringExpenseItem.firstMonthOf([x(0, {DateTime(2026, 3): 0, DateTime(2026, 5): 900}), x(0, {DateTime(2026, 7): 800})]), DateTime(2026, 5));
  });

  test('補拍單據：拍照時別台改了那一筆、或已經有照片了，這張就不掛（Codex P1）', () async {
    final repo = DemoRepository();
    final cat = (await repo.costCategories()).firstWhere((c) => c.selectable && c.belongsTo('yc', '示範酒吧')).code;
    NewPurchase p(double amount) => NewPurchase(
        storeId: 'yc', purchaseDate: bizToday(), categoryCode: cat, vendorName: '測試菜行', amount: amount, paidBy: 'vendor', clientRequestId: 'stale-photo', noReceipt: true);
    final id = await repo.savePurchaseWithItems(purchase: p(500));
    Future<Purchase> read() async => (await repo.monthPurchases('yc', bizMonth())).firstWhere((x) => x.id == id);
    final seen = await read(), photo = Uint8List(1);
    await repo.savePurchaseWithItems(purchaseId: id, purchase: p(800));
    await expectLater(repo.addPurchasePhoto('yc', seen, photo), throwsA(isA<StaleWrite>()));
    expect((await read()).photoPath, isNull);
    final now = await read();
    await repo.addPurchasePhoto('yc', now, photo);
    expect((await read()).photoPath, isNotNull);
    await expectLater(repo.addPurchasePhoto('yc', now, photo), throwsA(isA<StaleWrite>()), reason: '兩支手機同時拍，後到的不蓋掉');
  });

  test('年度報表：讀不到一塊就整個不出來，不拿現在的費率、課稅方式代替（Codex P2）', () async {
    await expectLater(loadMonthBooks(_NoSettings(), 'yc', months), throwsA(predicate((e) => '$e'.contains('讀不到每個月的刷卡費率'))));
    await expectLater(loadMonthBooks(_NoInsurance(), 'yc', months), throwsA(predicate((e) => '$e'.contains('讀不到勞健保公司負擔'))));
    await expectLater(loadMonthBooks(_PayrollFails(Exception('Connection closed')), 'yc', months), throwsA(predicate((e) => '$e'.contains('Connection closed'))));
    // 資料庫算到一半逾時也有錯誤代碼，一樣不能當成沒有薪資
    await expectLater(loadMonthBooks(_PayrollFails(Exception('PostgrestException(message: canceling statement due to statement timeout, code: 57014, details: , hint: null)')), 'yc', months),
        throwsA(predicate((e) => '$e'.contains('57014'))));
    expect((await loadMonthBooks(_PayrollFails(Exception('PostgrestException(message: 沒有權限, code: 42501, details: , hint: null)')), 'yc', months)).length, 3);
  });

  test('讀到第幾個月有回報', () async {
    final seen = <int>[];
    await loadMonthBooks(DemoRepository(), 'yc', months, onProgress: seen.add);
    expect(seen, [1, 2, 3]);
  });

  test('營業稅一期：銷項照營收、進項照勾的發票，支出勾了也算', () async {
    final repo = DemoRepository();
    expect(await filesSalesTax(repo, 'yc'), isFalse);
    await repo.saveSalesTaxMode('yc', SalesTaxMode.general);
    expect(await filesSalesTax(repo, 'yc'), isTrue);
    // 用上個月那一期：示範資料一定有（原本用這一期，1/1 剛開始還沒有進貨，那天就會失敗）
    final last = DateTime(bizToday().year, bizToday().month - 1);
    final p = TaxPeriod(last.year, last.month.isOdd ? last.month : last.month - 1);
    final before = await loadTaxPeriod(repo, 'yc', '示範酒吧', p);
    final sums = await repo.monthlySummaries('yc', [p.from, p.second]);
    expect(before.totals.sales, closeTo(sums.fold<double>(0, (t, s) => t + s.revenue), 0.01));
    expect(before.inputs, isNotEmpty);
    expect(before.inputs.length + before.unticked.length, (await repo.purchaseExport('yc', p.from, to: p.to)).rows.where((x) => x.counted).length);
    await repo.saveExpenseItem('yc', p.from, ExpenseItem(id: '', name: '修冷氣', category: 'misc', amount: 3150, inputInvoice: true), isNew: true, withInvoice: true);
    final after = await loadTaxPeriod(repo, 'yc', '示範酒吧', p);
    expect(after.inputs.length, before.inputs.length + 1);
    expect(after.totals.inputGross, before.totals.inputGross + 3150);
    // 沒勾的進貨打勾之後就搬過去
    await repo.setPurchaseInputInvoice((await repo.purchaseExport('yc', p.from, to: p.to)).rows.firstWhere((x) => x.counted && x.paidBy == 'petty_cash').id, true);
    final ticked = await loadTaxPeriod(repo, 'yc', '示範酒吧', p);
    expect((ticked.inputs.length, ticked.unticked.length), (after.inputs.length + 1, after.unticked.length - 1));
  });

  test('營業稅一期：讀不到每個月的課稅方式就不算，不會當成兩個月都要報（Codex P2）', () async {
    final repo = _NoSettings();
    await repo.saveSalesTaxMode('yc', SalesTaxMode.general);
    await expectLater(loadTaxPeriod(repo, 'yc', '示範酒吧', TaxPeriod.current(bizToday())), throwsA(predicate((e) => '$e'.contains('讀不到這兩個月的課稅方式'))));
  });

  test('鎖帳前要看的事：沒有開放給他看的寫先問老闆、讀不到的寫重新整理，不會變成都做完了（GPT 複驗 RP26B）', () {
    final m = DateTime(2026, 11);
    expect(monthLockTodo(m, payrollStatus: 'published'), isEmpty);
    expect(monthLockTodo(m), ['11 月薪資還沒建立，鎖了就不能再建立。']);
    expect(monthLockTodo(m, payrollVisible: false, vendorsVisible: false), [
      '薪資沒有開放給你看。先問老闆 11 月薪資發布了沒，鎖了就不能再改、也不能發布。',
      '月結廠商沒有開放給你看。先問老闆核對好了沒，鎖了就不能再打勾。',
    ]);
    expect(monthLockTodo(m, payrollRead: false, vendorsRead: false), ['薪資的狀態讀不到，先重新整理再看一次。', '月結廠商的核對進度讀不到，先重新整理再看一次。']);
    expect(monthLockTodo(m, payrollStatus: 'published', vendorsOpen: 2), ['還有 2 家月結廠商沒核對，鎖了就不能再打勾。']);
  });

  test('解鎖月份帶畫面上看到的那一次：別台解鎖、改完又重新鎖起來的，舊畫面解不開（Codex P1）', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'demo');
    final m = DateTime(now.year, now.month - 1);
    Future<MonthLock?> lock() async => (await repo.monthLocks('yc'))![m];
    await repo.setMonthLock('yc', m, true);
    final old = await lock();
    await repo.setMonthLock('yc', m, false, seen: old);
    await repo.setMonthLock('yc', m, true);
    await expectLater(repo.setMonthLock('yc', m, false, seen: old), throwsA(isA<StaleWrite>()));
    expect(await lock(), isNotNull);
    await repo.setMonthLock('yc', m, false, seen: await lock());
    expect(await lock(), isNull);
    await repo.setMonthLock('yc', m, false, seen: old); // 已經解鎖了：再按沒事
  });

  test('範例酒吧一打開就看得到員工代墊、零用金；自己開的新店是空的', () async {
    final repo = DemoRepository();
    final open = advancesOpen((await repo.staffAdvances('yc'))!);
    expect(open.single.person, '小安');
    final petty = (await repo.pettyCash('yc'))!;
    expect(petty.used, isTrue);
    expect(petty.balance, 5000 + petty.rows.where((r) => r.kind == 'buy').fold<double>(0, (t, r) => t + r.amount));
    expect(petty.balance, greaterThan(0));
  });

  test('零用金：數過之後才去改之前買的，數過的錢不動；之後買的照扣（Codex P2）', () async {
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'demo');
    final cat = (await repo.costCategories()).firstWhere((c) => c.selectable && c.belongsTo('yc', '示範酒吧')).code;
    NewPurchase p(String key, double amount) => NewPurchase(
        storeId: 'yc', purchaseDate: bizToday(), categoryCode: cat, vendorName: '測試菜行', amount: amount, paidBy: 'petty_cash', clientRequestId: key, noReceipt: true);
    Future<double> left() async => (await repo.pettyCash('yc'))!.balance;
    const petty = CashSource(CashFrom.petty);
    final before = await repo.savePurchaseWithItems(purchase: p('petty-a', 100), cash: petty);
    await repo.countPettyCash('yc', 'count-1', 900, await left());
    expect(await left(), 900);
    await repo.savePurchaseWithItems(purchaseId: before, purchase: p('petty-a', 200), cash: petty);
    expect(await left(), 900, reason: '已經數過了，不跟著舊單跑');
    final after = await repo.savePurchaseWithItems(purchase: p('petty-b', 50), cash: petty);
    expect(await left(), 850);
    await repo.savePurchaseWithItems(purchaseId: after, purchase: p('petty-b', 80), cash: petty);
    expect(await left(), 820);
    // 補記數的前一天放的：數的時候已經在裡面了，應該剩的不變，視窗先講清楚
    final counted = (await repo.pettyCash('yc'))!, yesterday = DateTime(bizToday().year, bizToday().month, bizToday().day - 1);
    expect(counted.lateNote(bizToday()), isNull);
    expect(counted.lateNote(yesterday), contains('${bizToday().month}/${bizToday().day} 數過了'));
    await repo.addPettyCash('yc', 'in-late', yesterday, 700);
    expect(await left(), 820);
    await repo.countPettyCash('yc', 'count-2', 820, 820);
    final count = (await repo.pettyCash('yc'))!.rows.firstWhere((r) => r.kind == 'count' && r.counted == 820);
    await repo.deletePettyRow('yc', count.id);
    expect(await left(), 820, reason: '第二次數的刪掉：回到照第一次數的算');
  });

  test('員工代墊：看的時候跟按的時候不一樣（換了人、別人剛記過），就不記，也不動別人記的', () async {
    final repo = DemoRepository();
    Future<StaffAdvance> now() async => (await repo.staffAdvances('yc'))!.single;
    final seen = await now(), id = seen.purchaseId;
    repo.demoCash[id] = const CashSource(CashFrom.staff, personId: 'f2', person: '阿哲');
    await expectLater(repo.repayAdvances('yc', [seen], CashFrom.drawer), throwsA(isA<StaleWrite>()), reason: '金額一樣，可是墊的人換了');
    expect((await now()).open, isTrue);
    await repo.repayAdvances('yc', [await now()], CashFrom.drawer);
    final first = await now();
    expect((first.person, first.open), ('阿哲', false));
    // 有人改回還沒還、又重新記一次：拿舊畫面按「改回還沒還」不會動到新的那次
    await repo.reopenAdvance(first);
    await repo.repayAdvances('yc', [await now()], CashFrom.other);
    await expectLater(repo.reopenAdvance(first), throwsA(isA<StaleWrite>()));
    expect((await now()).repaidFrom, CashFrom.other);
  });

  test('每月固定的進項發票：別台剛改過就不存，不會把停掉的月份又打開（Codex P1）', () async {
    final repo = DemoRepository();
    await repo.saveRecurringExpenseItem('yc', RecurringExpenseItem(id: '', name: '測試網路費', category: 'misc', amount: 1050), isNew: true);
    Future<RecurringExpenseItem> now() async => (await repo.recurringExpenseItems('yc')).firstWhere((e) => e.name == '測試網路費');
    final opened = await now(), oct = DateTime(2026, 10), dec = DateTime(2026, 12);
    await repo.setRecurringInvoice('yc', opened, true, oct);
    await repo.setRecurringInvoice('yc', await now(), false, dec); // 另一支手機：12 月起沒有
    await expectLater(repo.setRecurringInvoice('yc', opened, true, oct), throwsA(isA<StaleWrite>()));
    final last = await now();
    expect((last.invoiceIn(oct), last.invoiceIn(DateTime(2026, 11)), last.invoiceIn(dec)), (true, true, false));
  });
}
