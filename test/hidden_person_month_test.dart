import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';

// 2026-12-01：班表人員按了隱藏，已經排好班的月份不能跟著不見
void main() {
  final shown = ShiftPerson(
      id: 'a', name: '阿明', kind: 'full', sortOrder: 1, active: true);
  final hiddenWithShifts = ShiftPerson(
      id: 'b', name: '茶茶', kind: 'part', sortOrder: 2, active: false);
  final hiddenNoShifts = ShiftPerson(
      id: 'c', name: '小魚', kind: 'part', sortOrder: 3, active: false);
  final month = ShiftMonth(
    DateTime(2026, 11),
    [shown, hiddenWithShifts, hiddenNoShifts],
    {
      'b': {3: '18:00-02:00', 10: '18:00-02:00'},
      'c': {},
    },
    const {},
    const {},
    const [],
  );

  test('顯示中的人照樣列出', () => expect(month.shows(shown), isTrue));
  test('已隱藏但這個月有排班的人照樣列出', () => expect(month.shows(hiddenWithShifts), isTrue));
  test('已隱藏、這個月沒排班的人不列', () => expect(month.shows(hiddenNoShifts), isFalse));

  test('下個月沒排班就不再列', () {
    final next = ShiftMonth(DateTime(2026, 12), [shown, hiddenWithShifts],
        const {}, const {}, const {}, const []);
    expect(next.shows(hiddenWithShifts), isFalse);
    expect(next.shows(shown), isTrue);
  });
}
