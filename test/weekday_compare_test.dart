// 總覽「較上月同星期」（掌櫃功能測試 #7）：照星期幾比，不再照日期比
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/weekday_compare.dart';

void main() {
  // 上個月（2026-11）：週五、週六每天 20,000，其他每天 5,000
  List<double> nov() => [
        for (var d = 1; d <= 30; d++)
          DateTime(2026, 11, d).weekday >= 5 && DateTime(2026, 11, d).weekday <= 6 ? 20000.0 : 5000.0
      ];

  test('生意跟上個月一樣：不管這個月前幾天有幾個週末，都是 0%', () {
    // 2026-12-01 是週二；1～6 日裡有週五、週六各一天
    final dec = [for (var d = 1; d <= 31; d++) DateTime(2026, 12, d).weekday >= 5 && DateTime(2026, 12, d).weekday <= 6 ? 20000.0 : 5000.0];
    for (final n in [1, 3, 4, 6, 7, 20]) {
      expect(sameWeekdayDelta(month: DateTime(2026, 12), curDaily: dec, lastDay: n, prevDaily: nov()), closeTo(0, 1e-9),
          reason: '1～$n 日');
    }
  });

  test('前三天沒營收、週五 22,000：跟上個月同樣星期組合的平均比', () {
    final dec = List<double>.filled(31, 0);
    dec[3] = 22000; // 12/4 週五
    expect(sameWeekdayDelta(month: DateTime(2026, 12), curDaily: dec, lastDay: 4, prevDaily: nov()),
        closeTo((22000 - (20000 + 5000 * 3)) / (20000 + 5000 * 3.0), 1e-9));
  });

  test('上個月沒有營收、本月還沒資料：不顯示', () {
    expect(sameWeekdayDelta(month: DateTime(2026, 12), curDaily: List.filled(31, 100), lastDay: 3, prevDaily: List.filled(30, 0)), isNull);
    expect(sameWeekdayDelta(month: DateTime(2026, 12), curDaily: List.filled(31, 100), lastDay: 0, prevDaily: nov()), isNull);
  });
}
