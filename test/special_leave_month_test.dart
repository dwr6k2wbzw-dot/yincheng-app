import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';

// ops 0175（老闆 2026-11-29）：在 12 月畫面改特休，11 月不能跟著變
void main() {
  test('改 12 月的特休只動 12 月和之後，11 月不變', () async {
    final repo = DemoRepository();
    final nov = DateTime(2026, 11), dec = DateTime(2026, 12);
    Future<Map<String, double?>> bal(DateTime m) async =>
        {for (final e in (await repo.specialLeaveStatus('yc', m))!.entries) e.key: e.value.balance};
    final before = await bal(nov);
    final id = before.keys.first;
    final decBefore = (await bal(dec))[id]!;
    await repo.setSpecialLeave(id, decBefore + 1, month: dec);
    expect((await bal(nov))[id], before[id]);
    expect((await bal(dec))[id], decBefore + 1);
  });

  test('沒有重新讀取就連續送出同一個數字，只算一次', () async {
    final repo = DemoRepository();
    final dec = DateTime(2026, 12);
    final m = (await repo.specialLeaveStatus('yc', dec))!;
    final id = m.keys.first, b = m[id]!.balance!;
    await repo.setSpecialLeave(id, b + 1, month: dec);
    await repo.setSpecialLeave(id, b + 1, month: dec);
    expect((await repo.specialLeaveStatus('yc', dec))![id]!.balance, b + 1);
  });
}
