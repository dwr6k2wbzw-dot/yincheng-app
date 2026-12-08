import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/payables.dart';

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
}
