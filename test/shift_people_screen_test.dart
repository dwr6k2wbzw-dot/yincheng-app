// 排班人員（老闆 2026-12-06）：班表頁的按鈕叫「排班人員」；老闆 2026-12-12 晚上排不排班改回在這裡切（排班／不排班），改了馬上存
@TestOn('browser')
library;

import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/shift_people_screen.dart';
import 'package:yincheng_ops/screens/staff_screen.dart';
import 'package:yincheng_ops/theme.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('排班人員：每個人排班／不排班在這裡切，改了馬上存（老闆 2026-12-12 晚上）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = DemoRepository();
    final store = (await tester.runAsync(() async {
      await repo.signUp('new@demo', 'password123');
      final store = await repo.signupCreateStore('晨光咖啡', '阿光');
      await repo.saveShiftPerson(store, ShiftPerson(id: '', name: '小王', fullName: '王小明', kind: 'part', sortOrder: 10, supportOnly: true),
          isNew: true);
      return store;
    }))!;
    final m = Membership(storeId: store, storeName: '晨光咖啡', role: Role.owner, displayName: '阿光');
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: ShiftPeopleScreen(membership: m))));
    await _settle(tester);
    Future<ShiftPerson> me() async =>
        (await tester.runAsync(() => repo.shiftMonth(store, zgNow())))!.people.singleWhere((p) => p.name == '小王');
    final p = await me();
    expect(tester.widget<Text>(find.byKey(Key('shift-kind-${p.id}'))).data, '兼職');
    final seg = find.byKey(Key('shift-mode-${p.id}'));
    expect(tester.widget<SegmentedButton<String>>(seg).selected, {'off'});
    expect(find.descendant(of: seg, matching: find.text('只來支援')), findsNothing);
    await tester.tap(find.descendant(of: seg, matching: find.text('排班')));
    await _settle(tester);
    expect(((await me()).active, (await me()).supportOnly), (true, false));
    await tester.tap(find.descendant(of: seg, matching: find.text('只手動排班')));
    await _settle(tester);
    expect(((await me()).active, (await me()).supportOnly), (true, true), reason: '只手動排班＝能打卡、自動排班不排');
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('shift-people-staff')));
    await _settle(tester);
    expect(find.byType(StaffScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
