// 設定整理第一批（老闆 2026-12-12）：設定頁多「員工」「薪資設定」；薪資設定不用打開某個月的薪資也改得到
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/payroll_settings_screen.dart';
import 'package:yincheng_ops/screens/settings_screen.dart';
import 'package:yincheng_ops/screens/staff_screen.dart';
import 'package:yincheng_ops/theme.dart';

Widget _wrap(DemoRepository repo, Widget child) =>
    AppScope(state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: child));

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<DemoRepository> _repo(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = DemoRepository();
  await tester.runAsync(() => repo.signIn('owner@x', 'x'));
  return repo;
}

final _owner = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('設定頁：員工、薪資設定都在「班表與人事」；點員工打開員工名單', (tester) async {
    final repo = await _repo(tester);
    await tester.pumpWidget(_wrap(repo, SettingsScreen(membership: _owner)));
    await _settle(tester);
    expect(find.byKey(const Key('set-staff')), findsOneWidget);
    expect(find.byKey(const Key('set-payroll')), findsOneWidget);
    await tester.tap(find.byKey(const Key('set-staff')));
    await _settle(tester);
    expect(find.byType(StaffScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('店長：有員工、沒有薪資設定（只有老闆能改）', (tester) async {
    final repo = await _repo(tester);
    final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.manager, displayName: '示範');
    await tester.pumpWidget(_wrap(repo, SettingsScreen(membership: m)));
    await _settle(tester);
    expect(find.byKey(const Key('set-staff')), findsOneWidget);
    expect(find.byKey(const Key('set-payroll')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('薪資設定：改薪資單抬頭，存好畫面上換成新的', (tester) async {
    final repo = await _repo(tester);
    await tester.pumpWidget(_wrap(repo, PayrollSettingsScreen(membership: _owner)));
    await _settle(tester);
    expect(find.byKey(const Key('payset-ot')), findsOneWidget);
    await tester.tap(find.byKey(const Key('payset-company')));
    await _settle(tester);
    await tester.enterText(find.byType(TextField), '測試股份有限公司');
    await tester.tap(find.widgetWithText(FilledButton, '儲存'));
    await _settle(tester);
    expect(find.text('測試股份有限公司'), findsOneWidget);
    final s = (await tester.runAsync(() => repo.payrollSettings('yc')))!;
    expect(s.companyName, '測試股份有限公司');
    await tester.pumpWidget(const SizedBox());
  });
}
