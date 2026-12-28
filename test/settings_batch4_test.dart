// 設定整理第四批（老闆 2026-12-12「LINE 設定改成一頁照步驟走」）：設定 → LINE 一頁照順序；交接頁只留一行入口
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/line_hub_screen.dart';
import 'package:yincheng_ops/screens/settings_screen.dart';
import 'package:yincheng_ops/theme.dart';

Widget _wrap(DemoRepository repo, Widget child) =>
    AppScope(state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: child));

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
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

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('設定 → LINE：兩家店照順序 1 綁定群組、2 發到群組，最下面私訊助理', (tester) async {
    final repo = await _repo(tester);
    final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');
    await tester.pumpWidget(_wrap(repo, SettingsScreen(membership: m)));
    await _settle(tester);
    await tester.scrollUntilVisible(find.byKey(const Key('set-line')), 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(const Key('set-line')));
    await _settle(tester);
    expect(find.byType(LineHubScreen), findsOneWidget);
    expect(find.text('1. 綁定店裡的 LINE 群組'), findsOneWidget);
    expect(find.text('2. 發到 LINE 群組'), findsOneWidget);
    expect(find.byKey(const Key('line-group-money')), findsNothing, reason: '兩家店的群組照舊都問得到，沒有這個開關（ops 0383）');
    expect(find.text('我的 LINE 私訊助理'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('店長：只有私訊助理', (tester) async {
    final repo = await _repo(tester);
    final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.manager, displayName: '示範');
    await tester.pumpWidget(_wrap(repo, LineHubScreen(membership: m)));
    await _settle(tester);
    expect(find.text('1. 綁定店裡的 LINE 群組'), findsNothing);
    expect(find.text('我的 LINE 私訊助理'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
