// 待匯款：房租自動列、其他支出可以填匯款日（ops 0263，老闆 2026-12-13，掌櫃、隱城做，小城外不用改）。
// 總覽填的房租每個月自動列進房租分頁（沒填沿用最近填的、填 0 之後不列），損益也一樣沿用；其他支出填了匯款日照填的、沒填照待匯款設定（匯款日三家都有）。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/store_features.dart';

Future<DemoRepository> _owner() async {
  SharedPreferences.setMockInitialValues({});
  final repo = DemoRepository();
  await repo.signIn('owner@demo', 'x');
  return repo;
}

Future<PayableItem?> _rent(DemoRepository repo, String store, DateTime m) async =>
    (await repo.payablesMonth(store, m)).where((i) => i.key == 'rent_base').firstOrNull;

Future<Map<String, DateTime>> _due(DemoRepository repo, String store, DateTime m) async => {
      for (final i in await repo.payablesMonth(store, m))
        if (i.key.startsWith('rec:') || i.key.startsWith('exp:')) i.name: i.dueDate,
    };

void main() {
  test('讀資料：匯款日 1–31 才算', () {
    ExpenseItem e(Object? d) =>
        ExpenseItem.fromRow({'id': 'e', 'name': 'x', 'category': 'misc', 'amount': 1, 'payable_kind': 'misc', 'payable_day': d});
    expect(e(15).payableDay, 15);
    expect(e(31).payableDay, 31);
    expect(e(0).payableDay, isNull);
    expect(e(32).payableDay, isNull);
    expect(e(null).payableDay, isNull);
    expect(ExpenseItem.fromRow({'id': 'e', 'name': 'x', 'category': 'misc', 'amount': 1}).payableDay, isNull,
        reason: '舊資料庫沒有這欄＝照待匯款設定');
    expect(RecurringExpenseItem.fromRow({'id': 'r', 'name': 'x', 'category': 'misc', 'amount': 1, 'payable_day': 25}).payableDay, 25);
  });

  test('開關：小城外不用，隱城、公版、新的店都有；資料庫還沒這欄當開著', () {
    expect(StoreFeatures.legacy('小城外').payableExtras, isFalse);
    expect(StoreFeatures.legacy('隱城').payableExtras, isTrue);
    expect(const StoreFeatures().payableExtras, isTrue);
    expect(StoreFeatures.fromRow({'schedule': true})!.payableExtras, isTrue);
    expect(StoreFeatures.fromRow({'payable_extras': false})!.payableExtras, isFalse);
  });

  test('房租：總覽填了就每個月列，沒填沿用最近填的，填 0 之後不列', () async {
    final repo = await _owner();
    expect(await _rent(repo, 'yc', DateTime(2031, 3)), isNull, reason: '還沒填');
    await repo.saveFixedCost('yc', DateTime(2031, 3), 'rent', 50000);
    final m3 = (await _rent(repo, 'yc', DateTime(2031, 3)))!;
    expect((m3.kind, m3.name, m3.detail, m3.amount, m3.dueDate), ('rent', '房租', '每月房租', 50000.0, DateTime(2031, 4, 5)));
    expect(payableTabOf(m3.kind), 'rent');
    final m4 = (await _rent(repo, 'yc', DateTime(2031, 4)))!;
    expect((m4.detail, m4.amount, m4.dueDate), ('每月房租・沿用 3 月的金額', 50000.0, DateTime(2031, 5, 5)));
    expect((await _rent(repo, 'yc', DateTime(2032, 2)))!.detail, '每月房租・沿用 2031 年 3 月的金額');
    expect(await _rent(repo, 'yc', DateTime(2031, 2)), isNull, reason: '填之前的月份沒有');

    await repo.saveFixedCost('yc', DateTime(2031, 6), 'rent', 52000);
    expect((await _rent(repo, 'yc', DateTime(2031, 7)))!.amount, 52000);
    expect((await _rent(repo, 'yc', DateTime(2031, 5)))!.amount, 50000, reason: '之前的月份照舊');

    await repo.saveFixedCost('yc', DateTime(2031, 9), 'rent', 0);
    expect(await _rent(repo, 'yc', DateTime(2031, 9)), isNull, reason: '填 0 這個月起不列');
    expect(await _rent(repo, 'yc', DateTime(2031, 12)), isNull);
    expect((await _rent(repo, 'yc', DateTime(2031, 8)))!.amount, 52000);
  });

  test('損益的房租：最近填的那個月一直沿用到改為止（跟待匯款一樣）', () async {
    final repo = await _owner();
    expect(await repo.latestRent('yc', DateTime(2031, 3)), isNull);
    await repo.saveFixedCost('yc', DateTime(2031, 3), 'rent', 50000);
    expect(await repo.latestRent('yc', DateTime(2031, 3)), (50000.0, DateTime(2031, 3)));
    expect(await repo.latestRent('yc', DateTime(2032, 2)), (50000.0, DateTime(2031, 3)), reason: '跨年也沿用');
    expect(await repo.latestRent('yc', DateTime(2031, 2)), isNull, reason: '填之前的月份沒有');
    await repo.saveFixedCost('yc', DateTime(2031, 6), 'rent', 52000);
    expect(await repo.latestRent('yc', DateTime(2031, 8)), (52000.0, DateTime(2031, 6)));
    expect(await repo.latestRent('yc', DateTime(2031, 5)), (50000.0, DateTime(2031, 3)));
    await repo.saveFixedCost('yc', DateTime(2031, 9), 'rent', 0);
    expect(await repo.latestRent('yc', DateTime(2031, 11)), (0.0, DateTime(2031, 9)), reason: '填 0 之後沿用 0');
  });

  test('匯款日：每月固定照填的那天、31＝月底；這個月記的＝下個月那天；沒填照設定；改了跟著變', () async {
    final repo = await _owner();
    final jan = DateTime(2031, 1);
    await repo.saveRecurringExpenseItem('yc',
        RecurringExpenseItem(id: '', name: '清潔費', category: 'misc', amount: 2000, payableKind: 'misc', payableDay: 25),
        isNew: true, fromMonth: jan);
    await repo.saveRecurringExpenseItem('yc',
        RecurringExpenseItem(id: '', name: '停車位', category: 'rent', amount: 3000, payableKind: 'rent', payableDay: 31),
        isNew: true, fromMonth: jan);
    await repo.saveRecurringExpenseItem(
        'yc', RecurringExpenseItem(id: '', name: '網路', category: 'misc', amount: 1500, payableKind: 'misc'),
        isNew: true, fromMonth: jan);
    await repo.saveExpenseItem('yc', jan,
        ExpenseItem(id: '', name: '冷氣維修', category: 'misc', amount: 9000, payableKind: 'rent', payableDay: 15),
        isNew: true, withPayable: true, withPayableDay: true);

    expect(await _due(repo, 'yc', jan), {
      '清潔費': DateTime(2031, 2, 25),
      '停車位': DateTime(2031, 2, 28),
      '網路': DateTime(2031, 2, 10),
      '冷氣維修': DateTime(2031, 2, 15),
    });
    expect((await _due(repo, 'yc', DateTime(2031, 2)))['停車位'], DateTime(2031, 3, 31));

    final clean = (await repo.recurringExpenseItems('yc')).firstWhere((e) => e.name == '清潔費');
    await repo.setRecurringPayableDay(clean.id, 5);
    expect((await _due(repo, 'yc', jan))['清潔費'], DateTime(2031, 2, 5));
    await repo.setRecurringAmountFrom(clean.id, DateTime(2031, 3), 2500);
    expect((await repo.recurringExpenseItems('yc')).firstWhere((e) => e.name == '清潔費').payableDay, 5, reason: '改金額不會把匯款日弄掉');

    final ac = (await repo.expenseItems('yc', jan)).firstWhere((e) => e.name == '冷氣維修');
    await repo.saveExpenseItem('yc', jan, ExpenseItem(id: ac.id, name: '冷氣維修', category: 'misc', amount: 9500, payableKind: 'rent'));
    expect((await _due(repo, 'yc', jan))['冷氣維修'], DateTime(2031, 2, 15), reason: '只改金額：匯款日照舊');
    await repo.saveExpenseItem('yc', jan, ExpenseItem(id: ac.id, name: '冷氣維修', category: 'misc', amount: 9500, payableKind: 'rent'),
        withPayableDay: true);
    expect((await _due(repo, 'yc', jan))['冷氣維修'], DateTime(2031, 2, 5), reason: '清掉＝照待匯款設定的房租日');
  });
}
