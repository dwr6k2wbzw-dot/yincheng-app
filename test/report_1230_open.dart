// 全店實測 2026-12-30 的畫面測試共用：打開整個 App 或某一頁（手機大小、示範資料）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/home_shell.dart';
import 'package:yincheng_ops/theme.dart';

const shopName = AppConfig.selfSignup ? '示範酒吧' : '隱城';
Membership demoMember([Role role = Role.owner]) => Membership(storeId: 'yc', storeName: shopName, role: role, displayName: '示範');

Future<void> settle(WidgetTester tester, [int times = 6]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 400));
  }
}

/// 打開一頁（手機大小）；[home] 不給就是整個 App
Future<(AppState, DemoRepository)> openApp(WidgetTester tester, {Widget Function(Membership m)? home, Role role = Role.owner, Future<void> Function(DemoRepository repo)? before}) async {
  await tester.pumpWidget(const SizedBox());
  SharedPreferences.setMockInitialValues({});
  await initializeDateFormatting('zh_TW');
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比較寬
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = DemoRepository(paidMonth: true); // 跟打開示範版一樣
  await tester.runAsync(() async {
    await repo.signIn('${switch (role) { Role.owner => 'owner', Role.manager => 'manager', _ => 'staff' }}@demo.tw', 'demo');
    if (before != null) await before(repo);
  });
  final state = AppState(repo);
  await tester.runAsync(state.loadMemberships);
  state.current = state.memberships.firstWhere((m) => m.storeId == 'yc');
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: home == null ? const HomeShell(saasNav: AppConfig.selfSignup) : Scaffold(body: home(demoMember(role))))));
  await settle(tester);
  return (state, repo);
}
