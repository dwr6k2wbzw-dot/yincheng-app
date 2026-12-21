// 盤點送出回到庫存頁要馬上更新（兩份實測 12/9：正職「盤這 3 項」送出後，回來還是舊的數量、進度）
//   flutter test --platform chrome test/stock_count_refresh_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/home_shell.dart';
import 'package:yincheng_ops/screens/stock_counts_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _Repo extends DemoRepository {
  @override
  Future<List<Membership>> myMemberships() async => [
        Membership(
            storeId: 'yc', storeName: '隱城', role: Role.staff, displayName: '示範')
      ];
}

Future<void> _confirmRows(WidgetTester tester) async {
  while (find.text('同上次').evaluate().isNotEmpty) {
    await tester.tap(find.text('同上次').first);
    await tester.pump();
  }
  while (find.text('確認').evaluate().isNotEmpty) {
    await tester.tap(find.text('確認').first);
    await tester.pump();
  }
  // 公版沒有基準量的品項不會預設 0，需要實際填寫。
  while (find.text('填實際數量').evaluate().isNotEmpty) {
    await tester.tap(find.text('填實際數量').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '0');
    await tester.tap(find.text('確定'));
    await tester.pumpAndSettle();
  }
}

Future<void> _countDue(WidgetTester tester) async {
  final btn = find.textContaining(RegExp(r'^盤這 \d+ 項$'));
  expect(btn, findsOneWidget);
  await tester.tap(btn);
  await tester.pumpAndSettle();
  await _confirmRows(tester);
  await tester.tap(find.textContaining('完成盤點'));
  await tester.pumpAndSettle();
  for (final t in ['完成', '沒錯，送出']) {
    if (find.text(t).evaluate().isNotEmpty) await tester.tap(find.text(t));
  }
  await tester.pumpAndSettle();
  await tester
      .runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('盤這 N 項送出後，回到庫存頁重點品項變成都盤了', (tester) async {
    final orig = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains('RenderFlex overflowed')) return;
      orig?.call(d);
    };
    addTearDown(() => FlutterError.onError = orig);
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    await tester.runAsync(() => repo.signIn('staff@demo', 'x'));
    final ms = await tester.runAsync(() => repo.myMemberships());
    final m = ms!.first;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold),
            home: Scaffold(body: StockCountsScreen(membership: m)))));
    await tester.pumpAndSettle();
    final btn = find.textContaining(RegExp(r'^盤這 \d+ 項$'));
    expect(btn, findsOneWidget);
    await tester.tap(btn);
    await tester.pumpAndSettle();
    await _confirmRows(tester);
    await tester.tap(find.textContaining('完成盤點'));
    await tester.pumpAndSettle();
    // 可能會問一句（差很多）
    final ok = find.text('完成');
    if (ok.evaluate().isNotEmpty) {
      await tester.tap(ok);
    } else if (find.text('沒錯，送出').evaluate().isNotEmpty) {
      await tester.tap(find.text('沒錯，送出'));
    }
    await tester.pumpAndSettle();
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(find.textContaining('盤點・'), findsNothing); // 回到庫存頁
    expect(find.text('重點品項都盤了'), findsOneWidget);
  });

  testWidgets('主畫面（公版正職）：進貨與庫存 → 庫存 → 盤這 N 項，回來馬上更新', (tester) async {
    final orig = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains('overflowed')) return;
      orig?.call(d);
    };
    addTearDown(() => FlutterError.onError = orig);
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 2400);
    addTearDown(tester.view.reset);
    final repo = _Repo();
    await tester.runAsync(() => repo.signIn('owner@demo', 'demo'));
    final state = AppState(repo);
    await tester.runAsync(state.loadMemberships);
    await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold),
            home: const HomeShell(saasNav: true))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('進貨與庫存').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('庫存').last);
    await tester.pumpAndSettle();
    await _countDue(tester);
    expect(find.text('重點品項都盤了'), findsOneWidget);
  });
}
