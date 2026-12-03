import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/shift_planner.dart';

// 0186：正職在班表標出「不能上」的日子（老闆 2026-12-03）
void main() {
  test('讀寫 mark_cant_work', () {
    final r = ShiftRule.fromRow({'person_id': 'p', 'mark_cant_work': true});
    expect(r.markCantWork, isTrue);
    expect(r.toRow('s')['mark_cant_work'], isTrue);
    expect(ShiftRule.fromRow({'person_id': 'p'}).markCantWork, isFalse);
  });

  test('只打開標不能上也不算空白（不會被刪掉）', () {
    expect(const ShiftRule(personId: 'p').isEmpty, isTrue);
    expect(const ShiftRule(personId: 'p', markCantWork: true).isEmpty, isFalse);
  });
}
