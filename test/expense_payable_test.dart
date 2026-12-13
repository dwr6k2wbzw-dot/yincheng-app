// 其他支出「列入待匯款」（ops 0262，老闆 2026-12-13：新增其他支出明細時選列入租金或雜項；三家都做）。
// 每月固定的勾一次每個月自動列、改金額跟著變、從某月起不列／接著列；這個月記的只列那個月，刪掉跟著不見。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payables.dart';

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
      'payable_kind': 'misc', 'payable_from': '2031-03-01', 'payable_until': '2031-05-01',
    });
    expect(r.payableIn(DateTime(2031, 2)), isNull);
    expect(r.payableIn(DateTime(2031, 3)), 'misc');
    expect(r.payableIn(DateTime(2031, 5)), 'misc');
    expect(r.payableIn(DateTime(2031, 6)), isNull);
    expect(RecurringExpenseItem.fromRow({'id': 'r2', 'name': 'x', 'category': 'rent', 'amount': 1}).payableIn(DateTime(2031, 3)),
        isNull, reason: '舊資料庫沒有這欄＝不列入');
    expect(ExpenseItem.fromRow({'id': 'e', 'name': 'x', 'category': 'misc', 'amount': 1, 'payable_kind': 'rent'}).payableKind, 'rent');
    expect(ExpenseItem.fromRow({'id': 'e', 'name': 'x', 'category': 'misc', 'amount': 1, 'payable_kind': 'fixed'}).payableKind, isNull);
    expect(payableKindLabels['fixed'], '雜項（其他支出）');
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

    await repo.setRecurringPayable(store, id, null, mar);
    expect(await _fromExpenses(repo, store, mar), isEmpty, reason: '開始那個月按不列＝整筆不列');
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

  testWidgets('列入待匯款的選單：不列入／列入租金／列入雜項', (tester) async {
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
    expect(find.text('列入雜項'), findsWidgets);
  });
}
