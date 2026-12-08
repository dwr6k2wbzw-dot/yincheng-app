import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/models.dart' show bizMonth;

PayableItem _it(String key, String kind, double amount,
        {bool paid = false,
        bool autoPaid = false,
        double? paidAmount,
        DateTime? due}) =>
    PayableItem(
        key: key,
        kind: kind,
        name: key,
        amount: amount,
        dueDate: due ?? DateTime(2031, 4, 5),
        paid: paid,
        autoPaid: autoPaid,
        paidAmount: paidAmount);

void main() {
  test('資料庫回的一列讀得進來', () {
    final i = PayableItem.fromRow({
      'item_key': 'pay:abc',
      'kind': 'salary',
      'name': '測試薪資人',
      'detail': '3 月薪資',
      'amount': 30100,
      'due_date': '2031-04-05',
      'payee': null,
      'bank': '812',
      'account': '123456789012',
      'paid': false,
      'auto_paid': false,
      'paid_at': null,
      'paid_amount': null,
    });
    expect(i.amount, 30100);
    expect(i.dueDate, DateTime(2031, 4, 5));
    expect(i.accountText, '銀行代碼 812・123456789012');
    expect(i.payeeEditable, isFalse);
  });

  test('合計、還沒匯、筆數', () {
    final items = [
      _it('a', 'salary', 30100),
      _it('b', 'vendor', 700, paid: true, autoPaid: true),
      _it('c', 'rent', 50000, paid: true, paidAmount: 50000),
      _it('d', 'fixed', 1800),
    ];
    final t = PayablesTotal.of(items);
    expect(t.total, 82600);
    expect(t.unpaid, 31900);
    expect(t.unpaidCount, 2);
  });

  test('照種類分段、順序固定、沒有的種類不列', () {
    final g = payablesByKind(
        [_it('d', 'fixed', 1), _it('a', 'salary', 1), _it('a2', 'salary', 2)]);
    expect(g.keys.toList(), ['salary', 'fixed']);
    expect(g['salary']!.length, 2);
  });

  test('勾了之後金額變了要提醒；自動算付過的不提醒', () {
    expect(_it('a', 'salary', 30100, paid: true, paidAmount: 30000).changed,
        isTrue);
    expect(_it('a', 'salary', 30100, paid: true, paidAmount: 30100).changed,
        isFalse);
    expect(
        _it('b', 'vendor', 700, paid: true, autoPaid: true).changed, isFalse);
  });

  test('到期、快到期', () {
    final today = DateTime(2031, 4, 3);
    expect(_it('a', 'salary', 1, due: DateTime(2031, 4, 5)).dueSoon(today),
        isTrue);
    expect(_it('a', 'salary', 1, due: DateTime(2031, 4, 7)).dueSoon(today),
        isFalse);
    expect(_it('a', 'salary', 1, due: DateTime(2031, 4, 2)).overdue(today),
        isTrue);
    expect(
        _it('a', 'salary', 1, due: DateTime(2031, 4, 2), paid: true)
            .overdue(today),
        isFalse);
  });

  test('付款日只收 1～31', () {
    expect(payableDayError('5'), isNull);
    expect(payableDayError('31'), isNull);
    expect(payableDayError('0'), isNotNull);
    expect(payableDayError('32'), isNotNull);
    expect(payableDayError(''), isNotNull);
  });

  group('分頁、手動加一筆（ops 0226）', () {
    test('分頁：廠商、薪資、租金、其他（固定支出＋手動加的，手動的排後面）', () {
      expect(payableTabs.map((t) => payableTabLabels[t]), ['廠商', '薪資', '租金', '其他']);
      final items = [
        _it('man:1', 'manual', 500),
        _it('a', 'salary', 30100),
        _it('f', 'fixed', 1800),
        _it('v', 'vendor', 700),
        _it('r', 'rent', 50000),
      ];
      expect(payablesInTab(items, 'vendor').map((i) => i.key), ['v']);
      expect(payablesInTab(items, 'salary').map((i) => i.key), ['a']);
      expect(payablesInTab(items, 'rent').map((i) => i.key), ['r']);
      expect(payablesInTab(items, 'other').map((i) => i.key), ['f', 'man:1']);
      expect(items.first.manualId, '1');
      expect(items[1].manualId, isNull);
    });

    test('手動加一筆的檢查', () {
      expect(payableManualErrors(name: '勞健保費', amount: '12,345', day: '10'), isEmpty);
      expect(payableManualErrors(name: '  ', amount: '0', day: '32').keys.toSet(), {'name', 'amount', 'day'});
    });

    test('示範版：加每月都有的 → 下個月也有 → 從某個月起不用了', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final store = (await repo.myMemberships()).first.storeId;
      final mar = DateTime(2031, 3);
      final id = await repo.savePayableManual(store, mar,
          const PayableManual(name: '勞健保費', amount: 12345.6, payDay: 31, recurring: true, account: '0001'));
      final m3 = (await repo.payablesMonth(store, mar)).where((i) => i.kind == 'manual').single;
      expect(m3.amount, 12346);
      expect(m3.dueDate, DateTime(2031, 4, 30));
      expect(m3.detail, '每月');
      expect((await repo.payablesMonth(store, DateTime(2031, 5))).where((i) => i.kind == 'manual'), hasLength(1));
      expect(await repo.stopPayableManual(store, id, DateTime(2031, 5)), 'stopped');
      expect((await repo.payablesMonth(store, DateTime(2031, 4))).where((i) => i.kind == 'manual'), hasLength(1));
      expect((await repo.payablesMonth(store, DateTime(2031, 5))).where((i) => i.kind == 'manual'), isEmpty);
      final once = await repo.savePayableManual(store, mar, const PayableManual(name: '押金', amount: 30000, payDay: 15));
      expect((await repo.payablesMonth(store, DateTime(2031, 4))).where((i) => i.name == '押金'), isEmpty);
      expect(await repo.stopPayableManual(store, once, mar), 'deleted');
    });

    test('示範版：只能看的時候加不了', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final store = (await repo.myMemberships()).first.storeId;
      DemoRepository.debugReadOnly = true;
      addTearDown(() => DemoRepository.debugReadOnly = null);
      expect(() => repo.savePayableManual(store, DateTime(2031, 3), const PayableManual(name: 'x', amount: 1, payDay: 5)),
          throwsA(anything));
    });
  });

  group('帳務：校對完才帶進待匯款（ops 0227）', () {
    test('示範版：薪資、月結廠商要打開校對完才列；租金、固定支出不自動列', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final store = (await repo.myMemberships()).first.storeId;
      final m = bizMonth();
      final last = DateTime(m.year, m.month - 1);
      final before = await repo.payablesMonth(store, last);
      expect(before.where((i) => i.kind == 'salary' || i.kind == 'vendor'), isEmpty, reason: '還沒校對完');
      expect(before.where((i) => i.kind == 'fixed' || i.key == 'rent_base'), isEmpty, reason: '租金、固定支出改手動');
      await repo.setPayableConfirm(store, last, 'salary', true);
      expect(await repo.payableConfirms(store, last), {'salary'});
      await repo.setPayableConfirm(store, last, 'salary', false);
      expect(await repo.payableConfirms(store, last), isEmpty);
    });

    test('示範版：手動加的租金放租金分頁', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final store = (await repo.myMemberships()).first.storeId;
      final mar = DateTime(2031, 3);
      await repo.savePayableManual(store, mar,
          const PayableManual(name: '店面租金', amount: 50000, payDay: 5, recurring: true, category: 'rent'));
      final it = (await repo.payablesMonth(store, mar)).singleWhere((i) => i.name == '店面租金');
      expect(it.kind, 'rent');
      expect(payableTabOf(it.kind), 'rent');
      expect(it.manualId, isNotNull, reason: '照樣是手動加的（可以改、可以停）');
    });
  });
}
