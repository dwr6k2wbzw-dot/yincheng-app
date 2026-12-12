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
import 'package:yincheng_ops/theme.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('改排班身份、排班方式（只來支援、不排班）：馬上存，其他資料不變', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = DemoRepository();
    // 示範版自己開的新店（範例店原本的人在示範版改不了）
    final store = (await tester.runAsync(() async {
      await repo.signUp('new@demo', 'password123');
      final store = await repo.signupCreateStore('晨光咖啡', '阿光');
      await repo.saveShiftPerson(store, ShiftPerson(id: '', name: '小王', fullName: '王小明', kind: 'part', sortOrder: 10),
          isNew: true);
      return store;
    }))!;
    final m = Membership(storeId: store, storeName: '晨光咖啡', role: Role.owner, displayName: '阿光');
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: ShiftPeopleScreen(membership: m))));
    await _settle(tester);
    expect(find.textContaining('排班人員'), findsWidgets);
    Future<ShiftPerson> person() async => (await tester.runAsync(() => repo.shiftMonth(store, DateTime.now())))!
        .people
        .singleWhere((p) => p.name == '小王');
    final before = await person();
    await tester.tap(find.descendant(of: find.byKey(Key('shift-kind-${before.id}')), matching: find.text('正職')));
    await _settle(tester);
    // 排班／只來支援／不排班（ops 0252）
    final mode = find.byKey(Key('shift-mode-${before.id}'));
    await tester.tap(find.descendant(of: mode, matching: find.text('只來支援')));
    await _settle(tester);
    var after = await person();
    expect((after.kind, after.active, after.supportOnly), ('full', true, true));
    await tester.tap(find.descendant(of: mode, matching: find.text('不排班')));
    await _settle(tester);
    after = await person();
    expect((after.active, after.supportOnly), (false, false));
    expect((after.name, after.fullName, after.sortOrder), (before.name, before.fullName, before.sortOrder));
    await tester.pumpWidget(const SizedBox());
  });
}
