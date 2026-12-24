import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/breakeven_auto.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';

// 金額都是虛構的
ExpenseItem _item(String name, double amount, String kind) =>
    ExpenseItem(id: name, name: name, category: 'misc', amount: amount, breakevenKind: kind);

void main() {
  test('看哪 3 個月：這個月之前的 3 個完整月份，跨年也對', () {
    expect(breakevenWindow(DateTime(2026, 1, 15)), [DateTime(2025, 10), DateTime(2025, 11), DateTime(2025, 12)]);
    expect(breakevenWindow(DateTime(2026, 7, 1)), [DateTime(2026, 4), DateTime(2026, 5), DateTime(2026, 6)]);
  });

  test('一次性不算、兩個月繳一次攤一半（含上個月那一半）、營業稅算變動攤一半', () {
    final a = breakevenAuto([
      BreakevenMonth(
        month: DateTime(2026, 9),
        revenue: 400000,
        purchaseCost: 100000,
        miscCost: 4000,
        cardFee: 6000,
        fixedRent: 80000,
        payroll: 150000,
        recurring: 10000,
        items: [
          _item('勞健保', 20000, 'normal'),
          _item('週年活動演出費', 30000, 'one_off'),
          _item('電費（兩個月）', 12000, 'bimonthly'),
          _item('營業稅', 20000, 'sales_tax'),
        ],
      ),
    ], priorItems: [
      _item('電費（兩個月）', 8000, 'bimonthly'),
      _item('營業稅', 16000, 'sales_tax'),
      _item('裝修', 99000, 'one_off'),
      _item('會計費', 5000, 'normal'),
    ])!;
    // 固定：80,000＋150,000＋10,000＋20,000＋6,000＋上個月 4,000；變動：110,000＋10,000＋上個月 8,000
    expect(a.avgFixed, 270000);
    expect(a.variableRate, closeTo(0.32, 1e-9));
    expect(a.value, 397059);
    expect(a.months, 1);
    expect(autoBreakevenNote(a), '打平自動算：只有 1 個月的資料');
  });

  test('3 個月取平均；沒營收的月份不算；缺人事、租金寫出來', () {
    final a = breakevenAuto([
      BreakevenMonth(month: DateTime(2026, 8), revenue: 0, items: [_item('電費（兩個月）', 10000, 'bimonthly')]),
      BreakevenMonth(
          month: DateTime(2026, 9), revenue: 500000, purchaseCost: 150000, fixedRent: 80000, payroll: 150000),
      BreakevenMonth(
          month: DateTime(2026, 10), revenue: 400000, purchaseCost: 128000, autoRent: 40000, payroll: 100000),
      BreakevenMonth(month: DateTime(2026, 11), revenue: 600000, purchaseCost: 180000),
    ])!;
    // 9 月：固定 230,000＋8 月電費一半 5,000；10 月：固定 100,000、變動 168,000；11 月：固定 0
    expect(a.months, 3);
    expect(a.avgFixed, closeTo(335000 / 3, 1e-6));
    expect(a.variableRate, closeTo(498000 / 1500000, 1e-9));
    expect(a.value, (335000 / 3 / (1 - 498000 / 1500000)).roundToDouble());
    expect(a.missing, ['11 月沒記到租金', '11 月沒記到人事']);
    expect(autoBreakevenNote(a), '打平自動算：11 月沒記到租金；11 月沒記到人事，數字可能偏低');
  });

  test('前幾個月沒記到租金、人事：先用這個月已經填的算（掌櫃功能測試 #5）', () {
    final a = breakevenAuto([
      BreakevenMonth(month: DateTime(2026, 9), revenue: 300000, purchaseCost: 90000),
      BreakevenMonth(month: DateTime(2026, 10), revenue: 300000, purchaseCost: 90000, fixedRent: 50000),
      BreakevenMonth(month: DateTime(2026, 11), revenue: 300000, purchaseCost: 90000),
    ], fallbackRent: 60000, fallbackPayroll: 100000)!;
    // 固定：9 月 60,000＋100,000、10 月 50,000＋100,000、11 月 60,000＋100,000
    expect(a.avgFixed, closeTo(470000 / 3, 1e-6));
    expect(a.missing, ['9、11 月沒記到租金，用這個月的租金算', '9–11 月沒記到人事，用這個月的人事算']);
    expect(autoBreakevenNote(a), '打平自動算：9、11 月沒記到租金，用這個月的租金算；9–11 月沒記到人事，用這個月的人事算');
  });

  test('滿 3 個月、什麼都不缺：沒有提醒', () {
    final a = breakevenAuto([
      for (final m in [9, 10, 11])
        BreakevenMonth(
            month: DateTime(2026, m), revenue: 300000, purchaseCost: 90000, fixedRent: 60000, payroll: 90000),
    ])!;
    expect(a.value, (150000 / 0.7).roundToDouble());
    expect(autoBreakevenNote(a), isNull);
    expect(autoBreakevenFormula(a, (v) => '\$${v.round()}'),
        '每個月固定要付 \$150000（房租、薪水…）\n每賣 100 元，進貨和手續費花掉 30 元\n所以做到 \$214286 就不賠（用近 3 個月算）');
  });

  test('連著的月份合成一段；人事預估不完整也寫出來；不滿 3 個月加在前面', () {
    final a = breakevenAuto([
      BreakevenMonth(month: DateTime(2026, 9), revenue: 100000, payroll: 50000, fixedRent: 30000),
      BreakevenMonth(month: DateTime(2026, 10), revenue: 100000, payroll: 50000, payrollPartial: true),
      BreakevenMonth(month: DateTime(2026, 11), revenue: 100000, payroll: 50000),
    ])!;
    expect(a.missing, ['10–11 月沒記到租金', '10 月人事預估不完整']);
    expect(autoBreakevenNote(a), '打平自動算：10–11 月沒記到租金；10 月人事預估不完整，數字可能偏低');
    final b = breakevenAuto([
      BreakevenMonth(month: DateTime(2026, 9), revenue: 100000, fixedRent: 1, payroll: 1),
      BreakevenMonth(month: DateTime(2026, 10), revenue: 0),
      BreakevenMonth(month: DateTime(2026, 11), revenue: 100000, payroll: 1),
    ])!;
    expect(autoBreakevenNote(b), '打平自動算：只有 2 個月的資料；11 月沒記到租金，數字可能偏低');
    expect(monthsText([DateTime(2026, 9), DateTime(2026, 11)]), '9、11 月');
    expect(monthsText([DateTime(2026, 11), DateTime(2026, 12), DateTime(2027, 1)]), '11–1 月');
  });

  test('手填的刷卡手續費：當月算變動，前一個月的就算標兩個月繳一次也不攤進來', () {
    final a = breakevenAuto([
      BreakevenMonth(month: DateTime(2026, 9), revenue: 100000, fixedRent: 30000, payroll: 20000, cardFee: 2000),
    ], priorItems: [
      _item('刷卡手續費', 4000, 'bimonthly'),
      _item('電費（兩個月）', 6000, 'bimonthly'),
    ])!;
    // 固定只有 30,000＋20,000＋電費一半 3,000；變動 2,000
    expect(a.avgFixed, 53000);
    expect(a.variableRate, closeTo(0.02, 1e-9));
  });

  test('算不出來的原因：沒營收、成本比營收高分開說', () {
    expect(breakevenAutoWhyNot([BreakevenMonth(month: DateTime(2026, 9), revenue: 0)]), '近 3 個月沒有營收，算不出來');
    expect(breakevenAutoWhyNot([BreakevenMonth(month: DateTime(2026, 9), revenue: 100, purchaseCost: 200, fixedRent: 0, payroll: 0)]),
        '近 3 個月的成本比營收還高，算不出來');
  });

  test('沒有能算的月份、變動成本率 ≥ 100%：不畫線（null）', () {
    expect(breakevenAuto([]), isNull);
    expect(breakevenAuto([BreakevenMonth(month: DateTime(2026, 9), revenue: 0, fixedRent: 50000)]), isNull);
    expect(
        breakevenAuto(
            [BreakevenMonth(month: DateTime(2026, 9), revenue: 100000, purchaseCost: 100000, fixedRent: 50000)]),
        isNull);
  });

  test('支出項目：讀資料庫認不得的值當一般；名稱有營業稅預設算營業稅', () {
    final row = {'id': 'x', 'name': '電費', 'category': 'misc', 'amount': 100};
    expect(ExpenseItem.fromRow(row).breakevenKind, 'normal');
    expect(ExpenseItem.fromRow({...row, 'breakeven_kind': 'bimonthly'}).breakevenKind, 'bimonthly');
    expect(ExpenseItem.fromRow({...row, 'breakeven_kind': 'weird'}).breakevenKind, 'normal');
    expect(ExpenseItem.defaultBreakevenKind('5-6 月營業稅'), 'sales_tax');
    expect(ExpenseItem.defaultBreakevenKind('電費'), 'normal');
  });

  test('表單上沒出現「打平怎麼算」（withKind: false）：存檔不動原本的標記；有出現才照表單寫', () async {
    final repo = DemoRepository();
    await repo.signIn('new@demo', 'x');
    await repo.signupCreateStore('阿明咖啡', '阿明');
    final month = DateTime(2026, 9);
    await repo.saveExpenseItem('demo-new', month,
        ExpenseItem(id: '', name: '開幕活動', category: 'misc', amount: 5000, breakevenKind: 'one_off'),
        isNew: true);
    final saved = (await repo.expenseItems('demo-new', month)).single;
    expect(saved.breakevenKind, 'one_off');
    ExpenseItem edit(double amount) =>
        ExpenseItem(id: saved.id, name: saved.name, category: saved.category, amount: amount);
    await repo.saveExpenseItem('demo-new', month, edit(6000), withKind: false);
    var now = (await repo.expenseItems('demo-new', month)).single;
    expect([now.amount, now.breakevenKind], [6000, 'one_off']);
    await repo.saveExpenseItem('demo-new', month, edit(7000));
    now = (await repo.expenseItems('demo-new', month)).single;
    expect([now.amount, now.breakevenKind], [7000, 'normal']);
  });
}
