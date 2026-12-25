// 小掌櫃第 2 輪 B（老闆 2026-12-15）：掌櫃用講的改（訂位、排班、修正）24 小時內才能在「最近的修改」改回去，兩家店的訂位、排班不限。
// 資料的部分在 test/support_2b_test.dart。App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/support_2b_screen_test.dart
@TestOn('browser')
library;

import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/booking_assist.dart';
import 'package:yincheng_ops/screens/assistant_chat_screen.dart';
import 'package:yincheng_ops/theme.dart';

void main() {
  test('改回去限 24 小時：超過就不能在這裡改，兩家店不限', () {
    final now = DateTime(2026, 12, 15, 12);
    AssistRecord rec(int hoursAgo, {bool undone = false}) => AssistRecord(
        id: 'x',
        appliedAt: now.subtract(Duration(hours: hoursAgo)),
        changes: const [],
        undoneAt: undone ? now : null);
    Future<List<AssistRecord>> none() async => const [];
    Future<void> noop(String _) async {}
    final saas = AssistHistorySource(load: none, undo: noop, undoHours: 24);
    final shops = AssistHistorySource(load: none, undo: noop);
    expect(saas.canUndo(rec(23), now), isTrue);
    expect(saas.canUndo(rec(25), now), isFalse);
    expect(saas.canUndo(rec(1, undone: true), now), isFalse);
    expect(shops.canUndo(rec(200), now), isTrue);
  });

  testWidgets('最近的修改：超過 24 小時不顯示「改回去」，寫要到 App 手動改', (t) async {
    final now = zgNow();
    final old = AssistRecord(
        id: 'old',
        appliedAt: now.subtract(const Duration(hours: 30)),
        changes: const [AssistChange({'op': 'revenue_date', 'id': 'd1', 'amount': 32000, 'guests': 45, 'before': '2026-12-12', 'after': '2026-12-13'})]);
    final fresh = AssistRecord(
        id: 'new',
        appliedAt: now.subtract(const Duration(hours: 2)),
        changes: const [AssistChange({'op': 'item_category', 'table': 'expense_items', 'id': 'e1', 'name': '勞保', 'month': '2026-12', 'amount': 1, 'before': 'misc', 'after': 'payroll'})]);
    await t.pumpWidget(MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: Scaffold(
            body: AssistHistorySheet(sources: [
          AssistHistorySource(label: '修正', load: () async => [old, fresh], undo: (_) async => null, undoHours: 24),
        ]))));
    await t.pumpAndSettle();
    expect(find.text('改回去'), findsOneWidget);
    expect(find.text('超過 24 小時，要到 App 手動改'), findsOneWidget);
    expect(find.textContaining('營收的日期・32,000 元'), findsOneWidget);
  });

  testWidgets('窄手機（320 寬）：超過時間的說明會換行，不會擠出畫面', (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final old = AssistRecord(
        id: 'old',
        appliedAt: zgNow().subtract(const Duration(hours: 30)),
        changes: const [AssistChange({'op': 'revenue_date', 'id': 'd1', 'amount': 32000, 'guests': 45, 'before': '2026-12-12', 'after': '2026-12-13'})]);
    await t.pumpWidget(MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: Scaffold(
            body: AssistHistorySheet(sources: [
          AssistHistorySource(label: '訂位和排班的修改', load: () async => [old], undo: (_) async => null, undoHours: 24),
        ]))));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byKey(const Key('undo-expired')), findsOneWidget);
  });
}
