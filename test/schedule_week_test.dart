// 班表的週檢視（修改清單 #52，只在公版）：一週從週日開始、跨月也排滿七天。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/schedule_week.dart';

void main() {
  test('sundayOf：那一天所在那週的週日', () {
    expect(sundayOf(DateTime(2026, 12, 7)), DateTime(2026, 12, 6)); // 週一 → 週日
    expect(sundayOf(DateTime(2026, 12, 6)), DateTime(2026, 12, 6)); // 週日就是自己
    expect(
        sundayOf(DateTime(2026, 12, 5)), DateTime(2026, 11, 29)); // 週六 → 跨回上個月
    expect(sundayOf(DateTime(2027, 1, 1)), DateTime(2026, 12, 27)); // 跨年
    expect(
        sundayOf(DateTime(2026, 12, 7, 3, 30)), DateTime(2026, 12, 6)); // 時間不影響
  });

  test('weekRangeText：週日～週六', () {
    expect(weekRangeText(DateTime(2026, 11, 29)), '11/29（日）～12/5（六）');
    expect(weekRangeText(DateTime(2026, 12, 27)), '12/27（日）～1/2（六）');
  });

  test('spillMonthOf：這週跨到的另一個月', () {
    expect(spillMonthOf(DateTime(2026, 12, 6), DateTime(2026, 12)), isNull);
    expect(spillMonthOf(DateTime(2026, 11, 29), DateTime(2026, 12)),
        DateTime(2026, 11));
    expect(spillMonthOf(DateTime(2026, 11, 29), DateTime(2026, 11)),
        DateTime(2026, 12));
    expect(spillMonthOf(DateTime(2026, 12, 27), DateTime(2026, 12)),
        DateTime(2027, 1));
  });

  test('weekTouches：這週有沒有落在那個月', () {
    expect(weekTouches(DateTime(2026, 11, 29), DateTime(2026, 11)), isTrue);
    expect(weekTouches(DateTime(2026, 11, 29), DateTime(2026, 12)), isTrue);
    expect(weekTouches(DateTime(2026, 12, 6), DateTime(2026, 11)), isFalse);
    expect(weekTouches(DateTime(2026, 11, 22), DateTime(2026, 12)), isFalse);
    // 2 月 28 天、週日開始：2/1～2/7 只在 2 月
    expect(weekTouches(DateTime(2026, 2, 1), DateTime(2026, 1)), isFalse);
    expect(spillMonthOf(DateTime(2026, 2, 1), DateTime(2026, 2)), isNull);
  });
}
