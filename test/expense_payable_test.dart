// 其他支出「列入待匯款」（ops 0262，老闆 2026-12-13：新增其他支出明細時選列入租金或雜項；三家都做）。
// 每月固定的勾一次每個月自動列、改金額跟著變、從某月起不列／接著列；這個月記的只列那個月，刪掉跟著不見。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/repository.dart' show StaleWrite;

Future<(DemoRepository, String)> _owner() async {
  SharedPreferences.setMockInitialValues({});
  final repo = DemoRepository();
  await repo.signIn('owner@demo', 'x');
  final m = (await repo.myMemberships()).firstWhere((x) => x.storeId == 'yc');
  return (repo, m.storeId);
}

Future<List<PayableItem>> _fromExpenses(DemoRepository repo, String store, DateTime m) async => [
      for (final i in await repo.payablesMonth(store, m))
        if (i.key.startsWith('rec:') || i.key.startsWith('exp:')) i,
    ];

void main() {
  test('讀資料：列入待匯款、從哪個月起、到哪個月', () {
    final r = RecurringExpenseItem.fromRow({
      'id': 'r1', 'name': '清潔費', 'category': 'misc', 'amount': 2000,
      'payable_kind': 'misc', 'payable_months': '{[2031-03-01,2031-06-01),[2031-08-01,)}',
    });
    expect(r.payableIn(DateTime(2031, 2)), isNull);
    expect(r.payableIn(DateTime(2031, 3)), 'misc');
    expect(r.payableIn(DateTime(2031, 5)), 'misc');
    expect(r.payableIn(DateTime(2031, 6)), isNull);
    expect(r.payableIn(DateTime(2031, 7)), isNull, reason: '中間停的那段');
    expect(r.payableIn(DateTime(2040, 1)), 'misc');
    expect(r.payableResumesAfter(DateTime(2031, 6)), DateTime(2031, 8), reason: '停的那段：8 月起還有列');
    expect(r.payableResumesAfter(DateTime(2031, 3)), isNull, reason: '這個月有列');
    expect(r.payableResumesAfter(DateTime(2031, 9)), isNull);
    expect(RecurringExpenseItem.fromRow({'id': 'r3', 'name': 'x', 'category': 'rent', 'amount': 1, 'payable_kind': 'rent',
      'payable_months': '{(,)}'}).payableIn(DateTime(2001, 1)), 'rent', reason: '公版既有的租金＝全部月份');
    expect(RecurringExpenseItem.fromRow({'id': 'r2', 'name': 'x', 'category': 'rent', 'amount': 1}).payableIn(DateTime(2031, 3)),
        isNull, reason: '舊資料庫沒有這欄＝不列入');
    expect(ExpenseItem.fromRow({'id': 'e', 'name': 'x', 'category': 'misc', 'amount': 1, 'payable_kind': 'rent'}).payableKind, 'rent');
    expect(ExpenseItem.fromRow({'id': 'e', 'name': 'x', 'category': 'misc', 'amount': 1, 'payable_kind': 'fixed'}).payableKind, isNull);
    expect(payableKindLabels['fixed'], '雜項（其他支出）');
  });

  test('列入的月份：補上、拿掉、資料庫的寫法', () {
    final mar = DateTime(2031, 3), may = DateTime(2031, 5), aug = DateTime(2031, 8);
    final a = PayableMonths.none.addFrom(mar);
    expect(a.toPg(), '{[2031-03-01,)}');
    final b = a.removeFrom(may);
    expect(b.toPg(), '{[2031-03-01,2031-05-01)}');
    final c = b.addFrom(aug);
    expect(c.toPg(), '{[2031-03-01,2031-05-01),[2031-08-01,)}');
    expect(c.addFrom(may).toPg(), '{[2031-03-01,)}', reason: '接著停的那個月補上：兩段接起來');
    expect(c.addFrom(DateTime(2031, 7)).toPg(), '{[2031-03-01,2031-05-01),[2031-07-01,)}');
    expect(c.addFrom(DateTime(2031, 1)).toPg(), '{[2031-01-01,)}');
    expect(c.removeFrom(DateTime(2031, 4)).toPg(), '{[2031-03-01,2031-04-01)}');
    expect(c.removeFrom(mar).isEmpty, isTrue);
    expect(PayableMonths.all.removeFrom(may).toPg(), '{(,2031-05-01)}');
    expect(PayableMonths.parse(c.toPg()), c);
    expect(PayableMonths.parse(null), isNull);
    expect(PayableMonths.parse('{}')!.isEmpty, isTrue);
  });

  test('改每月固定的金額：打開之後別台改過、刪掉了就不蓋（驗收 2026-12-22，Codex P1）', () async {
    final (repo, store) = await _owner();
    final may = DateTime(2031, 5);
    await repo.saveRecurringExpenseItem(store, RecurringExpenseItem(id: '', name: '記帳費', category: 'misc', amount: 2000),
        isNew: true, fromMonth: DateTime(2031, 3));
    Future<RecurringExpenseItem?> now() async =>
        (await repo.recurringExpenseItems(store)).where((e) => e.name == '記帳費').firstOrNull;
    final id = (await now())!.id;

    // 兩台都看到 2,000：第一台改成 2,500，第二台還拿 2,000 來改就擋下，留第一台的
    await repo.setRecurringAmountFrom(id, may, 2500, was: 2000);
    await expectLater(repo.setRecurringAmountFrom(id, may, 3000, was: 2000), throwsA(isA<StaleWrite>()));
    expect((await now())!.amountFor(may), 2500);

    // 重新打開、看到 2,500 再改就可以；之前的月份不變
    await repo.setRecurringAmountFrom(id, may, 3000, was: 2500);
    final after = (await now())!;
    expect((after.amountFor(may), after.amountFor(DateTime(2031, 4))), (3000.0, 2000.0));

    await repo.deleteRecurringExpenseItem(id);
    await expectLater(repo.setRecurringAmountFrom(id, may, 1, was: 3000), throwsA(isA<StaleWrite>()));
  });

  test('每月固定：勾雜項從 3 月起每個月列、金額跟著變；從 5 月起不列、接著列、換租金', () async {
    final (repo, store) = await _owner();
    final mar = DateTime(2031, 3);
    await repo.saveRecurringExpenseItem(
        store, RecurringExpenseItem(id: '', name: '清潔費', category: 'misc', amount: 2000, note: '每週兩次', payableKind: 'misc'),
        isNew: true, fromMonth: mar);
    final id = (await repo.recurringExpenseItems(store)).firstWhere((e) => e.name == '清潔費').id;

    expect(await _fromExpenses(repo, store, DateTime(2031, 2)), isEmpty);
    final m3 = (await _fromExpenses(repo, store, mar)).single;
    expect((m3.key, m3.kind, m3.amount, m3.dueDate, m3.detail),
        ('rec:$id', 'fixed', 2000.0, DateTime(2031, 4, 10), '其他支出・每月固定・每週兩次'));
    expect(payableTabOf(m3.kind), 'other');

    await repo.setRecurringAmountFrom(id, DateTime(2031, 5), 2500);
    expect((await _fromExpenses(repo, store, DateTime(2031, 5))).single.amount, 2500);
    expect((await _fromExpenses(repo, store, mar)).single.amount, 2000);

    await repo.payableMark(store, mar, 'rec:$id', true);
    await repo.payableMark(store, DateTime(2031, 5), 'rec:$id', true);
    await repo.setRecurringPayable(store, id, null, DateTime(2031, 5));
    expect(await _fromExpenses(repo, store, DateTime(2031, 5)), isEmpty);
    expect((await _fromExpenses(repo, store, DateTime(2031, 4))), hasLength(1));
    expect((await _fromExpenses(repo, store, mar)).single.paid, isTrue, reason: '之前勾的照舊');

    await repo.setRecurringPayable(store, id, 'misc', DateTime(2031, 5));
    expect((await _fromExpenses(repo, store, DateTime(2031, 5))).single.paid, isFalse, reason: '停的那段勾過的不會冒回來');

    await repo.setRecurringPayable(store, id, 'rent', DateTime(2031, 5));
    final r5 = (await _fromExpenses(repo, store, DateTime(2031, 5))).single;
    expect((r5.kind, r5.dueDate), ('rent', DateTime(2031, 6, 5)));

    // 中間停一段再勾：之前列過的月份、勾過的已匯款照舊（Codex P2）
    await repo.setRecurringPayable(store, id, null, DateTime(2031, 6));
    await repo.setRecurringPayable(store, id, 'misc', DateTime(2031, 8));
    expect((await _fromExpenses(repo, store, DateTime(2031, 8))), hasLength(1));
    expect(await _fromExpenses(repo, store, DateTime(2031, 7)), isEmpty, reason: '中間停的那段照舊不列');
    expect((await _fromExpenses(repo, store, mar)).single.paid, isTrue, reason: '之前勾的已匯款照舊');
    expect((await _fromExpenses(repo, store, DateTime(2031, 5))), hasLength(1));

    // 停的那段（7 月）按從這個月起不列：之後接著列的 8 月那段也拿掉
    await repo.setRecurringPayable(store, id, null, DateTime(2031, 7));
    expect(await _fromExpenses(repo, store, DateTime(2031, 8)), isEmpty);
    expect((await _fromExpenses(repo, store, DateTime(2031, 5))), hasLength(1));
    await repo.setRecurringPayable(store, id, 'misc', DateTime(2031, 8));

    await repo.setRecurringPayable(store, id, null, DateTime(2031, 1));
    expect(await _fromExpenses(repo, store, mar), isEmpty, reason: '最早那個月之前按不列＝整筆不列');
    expect(await _fromExpenses(repo, store, DateTime(2031, 8)), isEmpty);
    expect(await _fromExpenses(repo, store, DateTime(2031, 6)), isEmpty);
  });

  test('沒勾的每月固定不列（三家都一樣，公版的租金也要勾）', () async {
    final (repo, store) = await _owner();
    await repo.saveRecurringExpenseItem(store, RecurringExpenseItem(id: '', name: '店面房租', category: 'rent', amount: 30000),
        isNew: true, fromMonth: DateTime(2031, 3));
    expect(await _fromExpenses(repo, store, DateTime(2031, 3)), isEmpty);
  });

  test('這個月記的：只列那個月；改金額跟著變；改不列入、刪掉跟著不見', () async {
    final (repo, store) = await _owner();
    final mar = DateTime(2031, 3);
    await repo.saveExpenseItem(store, mar, ExpenseItem(id: '', name: '冷氣維修', category: 'misc', amount: 8000, payableKind: 'misc'),
        isNew: true, withPayable: true);
    var it = (await repo.expenseItems(store, mar)).firstWhere((e) => e.name == '冷氣維修');
    final e3 = (await _fromExpenses(repo, store, mar)).single;
    expect((e3.key, e3.kind, e3.amount, e3.detail), ('exp:${it.id}', 'fixed', 8000.0, '其他支出・3 月'));
    expect(await _fromExpenses(repo, store, DateTime(2031, 4)), isEmpty);

    // 只改金額（表單沒動列入待匯款）：照舊列、金額跟著變
    await repo.saveExpenseItem(store, mar, ExpenseItem(id: it.id, name: '冷氣維修', category: 'misc', amount: 9000), withPayable: false);
    expect((await _fromExpenses(repo, store, mar)).single.amount, 9000);

    await repo.payableMark(store, mar, 'exp:${it.id}', true);
    await repo.saveExpenseItem(store, mar, ExpenseItem(id: it.id, name: '冷氣維修', category: 'misc', amount: 9000), withPayable: true);
    expect(await _fromExpenses(repo, store, mar), isEmpty);
    await repo.saveExpenseItem(store, mar, ExpenseItem(id: it.id, name: '冷氣維修', category: 'misc', amount: 9000, payableKind: 'rent'),
        withPayable: true);
    final r = (await _fromExpenses(repo, store, mar)).single;
    expect((r.kind, r.paid, r.dueDate), ('rent', false, DateTime(2031, 4, 5)));

    it = (await repo.expenseItems(store, mar)).firstWhere((e) => e.name == '冷氣維修');
    await repo.deleteExpenseItem(it.id);
    expect(await _fromExpenses(repo, store, mar), isEmpty);
  });

  // 老闆 2026-12-27：「其他支出明細的待匯款加入列入薪資」（ops 0381）。付款日四種都設不一樣，才看得出照的是哪一個
  group('列入薪資（ops 0381）', () {
    const days = PayableSettings(salaryDay: 7, rentDay: 3, fixedDay: 12, vendorDay: 20);
    final mar = DateTime(2031, 3);

    test('選單照順序多一個；舊資料、亂寫的照舊當不列入', () {
      expect(ExpenseItem.payableKindLabels, {'rent': '列入租金', 'salary': '列入薪資', 'misc': '列入雜項'});
      expect(ExpenseItem.payableKindLabels.values, ['列入租金', '列入薪資', '列入雜項']);
      expect(ExpenseItem.fromRow({'id': 'e', 'name': 'x', 'category': 'payroll', 'amount': 1, 'payable_kind': 'salary'}).payableKind, 'salary');
      final r = RecurringExpenseItem.fromRow({
        'id': 'r', 'name': 'x', 'category': 'payroll', 'amount': 1, 'payable_kind': 'salary', 'payable_months': '{[2031-03-01,)}',
      });
      expect((r.payableIn(mar), r.payableIn(DateTime(2031, 2))), ('salary', null));
      expect(ExpenseItem.payableKindOf('vendor'), isNull);
    });

    test('沒有自己選日期的，預設照薪資那天', () {
      expect([for (final k in ExpenseItem.payableKindLabels.keys) days.dayOf(k)], [3, 7, 12]);
    });

    test('這個月記的：在薪資分頁，照薪資那天付；改金額跟著變，勾已匯款照樣記', () async {
      final (repo, store) = await _owner();
      await repo.savePayableSettings(store, days);
      await repo.saveExpenseItem(store, mar, ExpenseItem(id: '', name: '活動支援', category: 'payroll', amount: 6000, payableKind: 'salary'),
          isNew: true, withPayable: true);
      final it = (await repo.expenseItems(store, mar)).firstWhere((e) => e.name == '活動支援');
      final a = (await _fromExpenses(repo, store, mar)).single;
      expect((a.key, a.kind, a.amount, a.dueDate, a.detail), ('exp:${it.id}', 'salary', 6000.0, DateTime(2031, 4, 7), '其他支出・3 月'));
      expect((payableTabOf(a.kind), a.isStaffPay, a.kindLabel, a.payeeEditable), ('salary', false, '薪資（其他支出）', true));
      await repo.saveExpenseItem(store, mar, ExpenseItem(id: it.id, name: '活動支援', category: 'payroll', amount: 6500), withPayable: false);
      await repo.payableMark(store, mar, a.key, true);
      final b = (await _fromExpenses(repo, store, mar)).single;
      expect((b.amount, b.paid, b.kind), (6500.0, true, 'salary'));
      await repo.saveExpenseItem(store, mar, ExpenseItem(id: it.id, name: '活動支援', category: 'payroll', amount: 6500, payableKind: 'salary', payableDay: 25),
          withPayable: true, withPayableDay: true);
      expect((await _fromExpenses(repo, store, mar)).single.dueDate, DateTime(2031, 4, 25), reason: '自己選了哪一天就照選的');
    });

    test('每月固定的：從這個月起每個月列，也能換成雜項、停掉', () async {
      final (repo, store) = await _owner();
      await repo.savePayableSettings(store, days);
      await repo.saveRecurringExpenseItem(
          store, RecurringExpenseItem(id: '', name: '外場顧問', category: 'payroll', amount: 12000, payableKind: 'salary'),
          isNew: true, fromMonth: mar);
      final id = (await repo.recurringExpenseItems(store)).firstWhere((e) => e.name == '外場顧問').id;
      final a = (await _fromExpenses(repo, store, DateTime(2031, 5))).single;
      expect((a.key, a.kind, a.dueDate, a.detail), ('rec:$id', 'salary', DateTime(2031, 6, 7), '其他支出・每月固定'));
      await repo.setRecurringPayable(store, id, 'misc', DateTime(2031, 5));
      final b = (await _fromExpenses(repo, store, DateTime(2031, 5))).single;
      expect((b.kind, b.dueDate), ('fixed', DateTime(2031, 6, 12)));
      await repo.setRecurringPayable(store, id, 'salary', DateTime(2031, 5));
      await repo.setRecurringPayable(store, id, null, DateTime(2031, 6));
      expect((await _fromExpenses(repo, store, DateTime(2031, 5))).single.kind, 'salary');
      expect(await _fromExpenses(repo, store, DateTime(2031, 6)), isEmpty);
      await expectLater(repo.setRecurringPayable(store, id, 'vendor', mar), throwsA(predicate((e) => '$e'.contains('只能選租金、薪資或雜項'))));
    });

    test('跟員工薪資各走各的：還沒校對完也列；看不到薪資的人只少了員工薪資', () async {
      final (repo, store) = await _owner();
      final b = bizMonth();
      final last = DateTime(b.year, b.month - 1);
      await repo.saveExpenseItem(store, last, ExpenseItem(id: '', name: '活動支援', category: 'payroll', amount: 6000, payableKind: 'salary'),
          isNew: true, withPayable: true);
      await repo.preparePayroll(store, last);
      Future<List<PayableItem>> salaries() async => payablesInTab(await repo.payablesMonth(store, last), 'salary');
      await repo.setPayableConfirm(store, last, 'salary', false);
      expect([for (final i in await salaries()) i.name], ['活動支援']);
      await repo.setPayableConfirm(store, last, 'salary', true);
      final all = await salaries();
      expect(all.length, greaterThan(1), reason: '上個月的薪資單也在');
      expect(all.last.name, '活動支援', reason: '員工薪資在前，其他支出列進來的在後');
      expect([for (final i in all.take(all.length - 1)) i.isStaffPay], everyElement(isTrue));
      final staff = [for (final i in all) if (i.isStaffPay) i.amount];
      expect(staff, [...staff]..sort((x, y) => y.compareTo(x)), reason: '員工薪資照舊金額從高到低');

      await repo.setMemberPerms(store, 'u2', {'accounts': true, 'payroll': false});
      await repo.signOut();
      await repo.signIn('manager@demo', 'x');
      expect([for (final i in await salaries()) i.name], ['活動支援'], reason: '帳務開、薪資關：員工薪資照舊看不到');
    });

    test('帳號那一行：員工寫銀行代碼，其他支出照自己填的收款帳號', () {
      PayableItem item(String key) => PayableItem(key: key, kind: 'salary', name: 'x', amount: 1, dueDate: mar, bank: '808', account: '123');
      expect(item('pay:1').accountText, '銀行代碼 808・123');
      expect(item('exp:1').accountText, '808・123');
      expect((item('rec:1').isStaffPay, item('pay:1').isStaffPay, item('pay:1').kindLabel), (false, true, '員工薪資'));
    });
  });

  testWidgets('列入待匯款的選單：不列入／列入租金／列入薪資／列入雜項', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DropdownButton<String?>(
          value: null,
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('不列入')),
            for (final e in ExpenseItem.payableKindLabels.entries) DropdownMenuItem<String?>(value: e.key, child: Text(e.value)),
          ],
          onChanged: (_) {},
        ),
      ),
    ));
    await tester.tap(find.text('不列入'));
    await tester.pumpAndSettle();
    expect(find.text('列入租金'), findsWidgets);
    expect(find.text('列入薪資'), findsWidgets);
    expect(find.text('列入雜項'), findsWidgets);
  });
}
