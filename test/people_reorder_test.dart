// 修改清單 #40：班表人員長按拖曳排序（公版）。示範版範例店原本的人不能改，只記順序，拖過照順序排、正職在前
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';

void main() {
  test('示範版：改了順序照順序排，正職永遠在兼職前面', () async {
    final repo = DemoRepository();
    final month = DateTime(2026, 12);
    final before = (await repo.shiftMonth('yc', month)).people;
    final fulls = [for (final p in before) if (p.isFull) p];
    expect(fulls.length, greaterThan(1));
    // 把最後一位正職拖到最前面
    final last = fulls.last;
    await repo.saveShiftPerson(
        'yc',
        ShiftPerson(id: last.id, name: last.name, fullName: last.fullName, kind: last.kind, sortOrder: -10,
            active: last.active, userId: last.userId));
    final after = (await repo.shiftMonth('yc', month)).people;
    expect(after.first.id, last.id);
    final firstPart = after.indexWhere((p) => !p.isFull);
    expect(after.skip(firstPart).every((p) => !p.isFull), isTrue);
    // 兼職改成很前面也還是排在正職後面
    final part = after[firstPart];
    await repo.saveShiftPerson(
        'yc', ShiftPerson(id: part.id, name: part.name, kind: 'part', sortOrder: -100, active: true));
    final again = (await repo.shiftMonth('yc', month)).people;
    expect(again.first.isFull, isTrue);
  });
}
