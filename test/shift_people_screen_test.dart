// 排班人員（老闆 2026-12-06）：班表頁的按鈕叫「排班人員」，點進去是每個人的排班身份（正職／兼職）、加入排班，改了馬上存
@TestOn('browser')
library;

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

  testWidgets('排班人員只看：寫正職兼職、排不排班；要改點了到員工（老闆 2026-12-12）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 3000);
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
    final p = (await tester.runAsync(() => repo.shiftMonth(store, DateTime.now())))!.people.singleWhere((p) => p.name == '小王');
    expect(find.byType(SegmentedButton<String>), findsNothing, reason: '這頁不能改');
    expect(tester.widget<Text>(find.byKey(Key('shift-mode-${p.id}'))).data, '兼職・只來支援');
    await tester.tap(find.byKey(Key('shift-person-${p.id}')));
    await _settle(tester);
    expect(find.byType(StaffScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
