// 兩份實測第二批（2026-12-09）：該問的先問一句
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/reservation_models.dart';

Reservation _r(String id, String time, {String status = 'confirmed', bool walkIn = false}) => Reservation(
    id: id, date: DateTime(2026, 12, 10), time: time, party: 2, name: '測試', phone: '',
    status: status, source: 'app', createdAt: DateTime(2026, 12, 9), walkIn: walkIn);

void main() {
  group('每個時段最多幾組', () {
    final list = [_r('a', '19:00'), _r('b', '19:00'), _r('c', '19:00', status: 'cancelled'), _r('d', '19:00', walkIn: true), _r('e', '20:00')];
    test('第 3 組超過 2 組要問', () => expect(slotOverText(2, list, '19:00'), contains('加上這組是 3 組')));
    test('取消、現場客不算；別的時段不算', () {
      expect(slotOverText(3, list, '19:00'), isNull);
      expect(slotOverText(2, list, '20:00'), isNull);
    });
    test('沒設上限不問', () => expect(slotOverText(null, list, '19:00'), isNull));
  });

  group('發布薪資前提醒', () {
    final rows = [
      const PayrollRow(personId: 'p1', name: '小兼', payType: 'hourly', slipName: '小兼', hours: 0),
      const PayrollRow(personId: 'f1', name: '阿正', payType: 'monthly', slipName: '阿正'),
    ];
    const est = PayrollEstimate([
      PayrollEstimateRow(personId: 'p1', name: '小兼', payType: 'hourly', schedHours: 108),
      PayrollEstimateRow(personId: 'f1', name: '阿正', payType: 'monthly', schedDays: 22),
    ]);
    test('月份還沒過完、時薪 0 小時但班表有班', () {
      final w = payrollPublishWarnings(DateTime(2026, 12), DateTime(2026, 12, 9), rows, est);
      expect(w.length, 2);
      expect(w[0], contains('12 月還沒過完'));
      expect(w[1], '有 1 人排了班，計薪時數或天數仍是 0。請確認後再發布。');
      expect(w.join(), isNot(contains('小兼')));
      expect(w.join(), isNot(contains('班表有 108 小時')));
    });
    test('過完的月份、時數有填：不提醒', () {
      final ok = [const PayrollRow(personId: 'p1', name: '小兼', payType: 'hourly', slipName: '小兼', hours: 100)];
      expect(payrollPublishWarnings(DateTime(2026, 11), DateTime(2026, 12, 9), ok, est), isEmpty);
    });
  });
}
