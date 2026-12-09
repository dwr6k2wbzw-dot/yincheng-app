// 員工離職（兩份實測 12/9）：最後工作日之後排好的班要列出來、清掉；過了最後工作日不再加入排班。
// 示範資料會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/staff_leave_test.dart
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/staff_leave.dart';

void main() {
  test('最後工作日之後排好的班都列出來（跨月），之前的不列', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    await repo.signIn('owner@demo', 'demo');
    final store = (await repo.myMemberships()).first.storeId;
    final today = bizToday();
    final month = await repo.shiftMonth(store, today);
    final p = month.people.firstWhere((x) => x.active && (month.marks[x.id]?.isNotEmpty ?? false));
    final last = DateTime(today.year, today.month, 10);
    final r = await laterShifts(repo, store, p.id, last, today);
    expect(r.person?.id, p.id);
    expect(r.shifts.every((s) => s.date.isAfter(last)), isTrue);
    final want = (month.marks[p.id] ?? const <int, String>{}).entries.where((e) => e.key > 10 && e.value.isNotEmpty).length;
    expect(r.shifts.where((s) => s.date.month == today.month).length, want);
  });

  test('不再加入排班：其他欄位照舊', () {
    final p = ShiftPerson(id: 'x', name: '小明', fullName: '王小明', kind: 'part', sortOrder: 3, roleCode: 'B', userId: 'u');
    final q = inactiveCopy(p);
    expect(q.active, isFalse);
    expect([q.id, q.name, q.fullName, q.kind, q.sortOrder, q.roleCode, q.userId], ['x', '小明', '王小明', 'part', 3, 'B', 'u']);
  });
}
