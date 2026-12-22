// 最低工資提醒（公版 #17）：哪一年用哪一個數字、日薪與兼職月薪不比、最新一筆才看「現在」「下次調整」
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/min_wage.dart';

void main() {
  test('每一年的最低工資（勞動部公告）', () {
    expect(minWageOn(DateTime(2025, 12, 31))!.hourly, 190);
    expect(minWageOn(DateTime(2026, 1, 1))!.hourly, 196);
    expect(minWageOn(DateTime(2026, 12, 31))!.monthly, 29500);
    expect(minWageOn(DateTime(2027, 1, 1))!.hourly, 205);
    expect(minWageOn(DateTime(2027, 6, 1))!.monthly, 30900);
    expect(minWageOn(DateTime(2023, 6, 1)), isNull);
    expect(nextMinWageAfter(DateTime(2026, 12, 4))!.from, DateTime(2027));
  });

  test('低於那一天的最低工資才提醒；日薪、兼職的月薪不比', () {
    expect(belowMinWage('hourly', 190, DateTime(2026, 3, 1)), '低於 2026 年的最低工資（時薪 196 元）');
    expect(belowMinWage('hourly', 196, DateTime(2026, 3, 1)), isNull);
    expect(belowMinWage('monthly', 29000, DateTime(2026, 3, 1)), '低於 2026 年的最低工資（月薪 29,500 元）');
    expect(belowMinWage('monthly', 29000, DateTime(2026, 3, 1), fullTime: false), isNull);
    expect(belowMinWage('daily', 900, DateTime(2026, 3, 1)), isNull);
    expect(belowMinWage('hourly', 200, DateTime(2027, 1, 1)), '低於 2027 年的最低工資（時薪 205 元）');
  });

  test('現在沒有低於、下一次調整後會低於：提醒到時要調薪', () {
    expect(belowNextMinWage('hourly', 200, DateTime(2026, 12, 4)), '2027 年 1 月 1 日起最低工資調到時薪 205 元，到時要調薪');
    expect(belowNextMinWage('hourly', 205, DateTime(2026, 12, 4)), isNull);
    expect(belowNextMinWage('hourly', 190, DateTime(2026, 12, 4)), isNull, reason: '現在就低於，由 belowMinWage 提醒');
    expect(belowNextMinWage('hourly', 200, DateTime(2027, 3, 1)), isNull, reason: '還沒公告下一次');
  });

  test('一筆薪資的提醒：生效那天、現在、下一次調整', () {
    final today = DateTime(2026, 12, 4);
    // 生效那天就低於
    expect(minWageNote('hourly', 190, DateTime(2026, 2, 1), today: today), '低於 2026 年的最低工資（時薪 196 元）');
    // 去年生效時沒低於，今年調整後低於
    expect(minWageNote('hourly', 192, DateTime(2025, 5, 1), today: today), '現在低於 2026 年的最低工資（時薪 196 元）');
    // 現在沒低於，1 月 1 日起會低於
    expect(minWageNote('hourly', 200, DateTime(2026, 3, 1), today: today), '2027 年 1 月 1 日起最低工資調到時薪 205 元，到時要調薪');
    // 之後還有更新的一筆：只看生效那天
    expect(minWageNote('hourly', 192, DateTime(2025, 5, 1), today: today, latest: false), isNull);
    // 生效日在明年：照明年的數字比
    expect(minWageNote('hourly', 200, DateTime(2027, 1, 1), today: today), '低於 2027 年的最低工資（時薪 205 元）');
    expect(minWageNote('hourly', 210, DateTime(2027, 1, 1), today: today), isNull);
    // 正職月薪 30,000：今年沒低於，明年會低於
    expect(minWageNote('monthly', 30000, DateTime(2026, 1, 1), today: today), '2027 年 1 月 1 日起最低工資調到月薪 30,900 元，到時要調薪');
    expect(minWageNote('monthly', 30000, DateTime(2026, 1, 1), today: today, fullTime: false), isNull);
  });

  test('調薪已經排好了就不再提醒；排的還是不夠、或太晚才生效照樣提醒（GPT CR-HR-32）', () {
    const next = '2027 年 1 月 1 日起最低工資調到時薪 205 元，到時要調薪';
    List<LaterRate> on(DateTime d, double a) => [(from: d, type: 'hourly', amount: a)];
    String? note(List<LaterRate> later) =>
        minWageNote('hourly', 200, DateTime(2026, 3, 1), today: DateTime(2026, 12, 4), later: later);
    expect(note(const []), next);
    expect(note(on(DateTime(2027, 1, 1), 205)), isNull);
    expect(note(on(DateTime(2027, 1, 1), 203)), next);
    expect(note(on(DateTime(2027, 2, 1), 205)), next);
    // 這一筆已經被後面的換掉：只看它自己生效那天
    expect(note(on(DateTime(2026, 11, 1), 210)), isNull);
  });
}
