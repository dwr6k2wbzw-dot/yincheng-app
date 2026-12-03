import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/attendance_models.dart' show ShiftMarkTime;
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/next_shift.dart';

ShiftMonth month(int y, int m, Map<String, Map<int, String>> marks,
        {List<ShiftPerson>? people, ShiftOptions? options}) =>
    ShiftMonth(
      DateTime(y, m),
      people ??
          [
            ShiftPerson(
                id: 'a',
                name: '阿明',
                kind: 'full',
                userId: 'u1',
                userVerified: true),
            ShiftPerson(
                id: 'b',
                name: '小魚',
                kind: 'part',
                userId: 'u2',
                userVerified: true),
          ],
      marks,
      const {},
      const {},
      const [],
      null,
      options,
    );

void main() {
  final opts = ShiftOptions([
    ShiftMarkOption(kind: 'code', mark: 'B', timeRange: '18:00-01:00'),
  ]);

  test('今天以後第一個有排的班；休假、別人的班不算', () {
    final m = month(
        2026,
        12,
        {
          'a': {2: 'B', 3: '休', 4: '指休', 5: 'B'},
          'b': {3: '18:00-23:00'},
        },
        options: opts);
    final n =
        findNextShift(months: [m], userId: 'u1', today: DateTime(2026, 12, 3))!;
    expect(n.date, DateTime(2026, 12, 5));
    expect(n.mark, 'B');
    expect(n.timeRange, '18:00-01:00');
  });

  test('今天有班就是今天', () {
    final m = month(2026, 12, {
      'b': {3: '18:00-23:00'}
    });
    final n =
        findNextShift(months: [m], userId: 'u2', today: DateTime(2026, 12, 3))!;
    expect(n.date, DateTime(2026, 12, 3));
    expect(n.timeRange, '18:00-23:00');
  });

  test('這個月沒有了就看下個月', () {
    final dec = month(2026, 12, {
      'a': {1: 'V'}
    });
    final jan = month(2027, 1, {
      'a': {2: 'V'}
    });
    final n = findNextShift(
      months: [dec, jan],
      userId: 'u1',
      today: DateTime(2026, 12, 30),
      markTimes: const [ShiftMarkTime(mark: 'V', timeRange: '17:30-01:30')],
    )!;
    expect(n.date, DateTime(2027, 1, 2));
    expect(n.timeRange, '17:30-01:30'); // V 照「班的時間」
  });

  test('兩個月都沒排到：有對應到人、但沒有下一班', () {
    final n = findNextShift(
        months: [month(2026, 12, {})],
        userId: 'u1',
        today: DateTime(2026, 12, 3))!;
    expect(n.none, isTrue);
    expect(n.person.id, 'a');
  });

  test('帳號沒對應到班表上的人、或對應還沒生效：不顯示', () {
    expect(
        findNextShift(
            months: [month(2026, 12, {})],
            userId: 'zz',
            today: DateTime(2026, 12, 3)),
        isNull);
    expect(
        findNextShift(
            months: [month(2026, 12, {})],
            userId: null,
            today: DateTime(2026, 12, 3)),
        isNull);
    final pending = month(2026, 12, {
      'a': {5: 'V'}
    }, people: [
      ShiftPerson(id: 'a', name: '阿明', kind: 'full', userId: 'u1')
    ]);
    expect(
        findNextShift(
            months: [pending], userId: 'u1', today: DateTime(2026, 12, 3)),
        isNull);
  });

  test('已隱藏但還有排班的人照樣看得到下一班；沒有班了就不顯示（同班表的 shows）', () {
    final hidden = [ShiftPerson(id: 'a', name: '阿明', kind: 'full', userId: 'u1', userVerified: true, active: false)];
    final withShift = month(2026, 12, {'a': {9: 'V'}}, people: hidden);
    expect(findNextShift(months: [withShift], userId: 'u1', today: DateTime(2026, 12, 3))!.date, DateTime(2026, 12, 9));
    final noShift = month(2026, 12, {}, people: hidden);
    expect(findNextShift(months: [noShift], userId: 'u1', today: DateTime(2026, 12, 3)), isNull);
  });

  test('日子的寫法', () {
    final today = DateTime(2026, 12, 3); // 週四
    expect(nextShiftDayText(DateTime(2026, 12, 3), today), '今天（四）');
    expect(nextShiftDayText(DateTime(2026, 12, 4), today), '明天（五）');
    expect(nextShiftDayText(DateTime(2026, 12, 7), today), '12 月 7 日（一）');
  });
}
