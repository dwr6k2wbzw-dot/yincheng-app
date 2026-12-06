// 總覽「今日訂位」卡片標題加上營業日的日期（老闆 2026-12-06）。
// 卡片會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/reservation_card_date_test.dart
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/theme.dart';

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  for (final (w, compact) in [(1440.0, false), (390.0, false), (390.0, true)]) {
    testWidgets('今日訂位標題：營業日的 M/d（星期），${w.toInt()} 寬${compact ? '・小格' : ''}不換行', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(w, 844);
      addTearDown(tester.view.reset);
      final repo = DemoRepository();
      await tester.runAsync(() => repo.signIn('owner@x', 'x'));
      final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');
      final card = ReservationSummaryCard(membership: m, compact: compact);
      await tester.pumpWidget(AppScope(
          state: AppState(repo),
          child: MaterialApp(
              theme: buildTheme(StorePalette.gold),
              home: Scaffold(
                  body: Padding(
                      padding: const EdgeInsets.all(16),
                      child: compact ? SizedBox(width: (w - 32 - 12) / 2, height: 150, child: card) : card)))));
      await tester.pumpAndSettle();
      final d = bizToday();
      const wd = ['日', '一', '二', '三', '四', '五', '六'];
      final title = find.text('今日訂位 · ${d.month}/${d.day}（${wd[d.weekday % 7]}）');
      expect(title, findsOneWidget);
      // 一行：高度跟單行的 14 號字差不多
      expect(tester.getSize(title).height, lessThan(30));
      // 「下一組」照樣在右邊、沒被擠掉，也沒跟標題疊在一起
      if (!compact && find.text('下一組').evaluate().isNotEmpty) {
        final next = tester.getRect(find.text('下一組'));
        expect(next.left, greaterThanOrEqualTo(tester.getRect(title).right));
        expect(next.right, lessThanOrEqualTo(w - 16));
      }
      expect(tester.takeException(), isNull);
    });
  }

  // 程式審查 PR #329：06:00 換日時，新的一天還沒讀到，標題不能先換成新日期、組數還是前一天
  testWidgets('換營業日：讀到之前日期和組數都還是前一天；讀到才一起換；讀取失敗不顯示前一天的組數', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final repo = _GatedRepo();
    await tester.runAsync(() => repo.signIn('owner@x', 'x'));
    final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');
    var day = DateTime(2026, 12, 5);
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold),
            home: Scaffold(body: ReservationSummaryCard(membership: m, today: () => day)))));
    await tester.pumpAndSettle();
    expect(find.text('今日訂位 · 12/5（六）'), findsOneWidget);
    expect(find.text('2 組 · 5 位'), findsOneWidget);
    // 390 寬：「下一組 20:00」在右邊看得到，不跟標題疊在一起
    expect(find.text('20:00'), findsOneWidget);
    expect(tester.getRect(find.text('下一組')).left, greaterThanOrEqualTo(tester.getRect(find.text('今日訂位 · 12/5（六）')).right));
    expect(tester.getRect(find.text('20:00')).right, lessThanOrEqualTo(390));

    Future<void> reopen() async {
      await tester.tap(find.byType(ReservationSummaryCard));
      await tester.pumpAndSettle();
      repo.gate = Completer<List<Reservation>>();
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
    }

    day = DateTime(2026, 12, 6);
    await reopen();
    expect(find.text('今日訂位 · 12/5（六）'), findsOneWidget, reason: '新的一天還沒讀到：日期不先換');
    expect(find.text('2 組 · 5 位'), findsOneWidget, reason: '組數也還是 12/5 的，跟日期同一天');
    repo.gate!.complete(const []);
    repo.gate = null;
    await tester.pumpAndSettle();
    expect(find.text('今日訂位 · 12/6（日）'), findsOneWidget);
    expect(find.text('今天還沒有訂位'), findsOneWidget);

    day = DateTime(2026, 12, 7);
    await reopen();
    repo.gate!.completeError(Exception('離線'));
    repo.gate = null;
    await tester.pumpAndSettle();
    expect(find.text('今日訂位 · 12/7（一）'), findsOneWidget);
    expect(find.text('讀取失敗，點進去重新整理'), findsOneWidget);
    expect(find.textContaining('組 ·'), findsNothing, reason: '讀取失敗不留前一天的組數');
    await tester.pumpWidget(const SizedBox());
  });
}

/// 示範資料，但卡片要讀的那天可以先卡住（模擬網路慢、失敗）；12/5 固定兩組
class _GatedRepo extends DemoRepository {
  Completer<List<Reservation>>? gate;
  @override
  Future<List<Reservation>> reservations(String storeId, DateTime from, DateTime to) async {
    final g = gate;
    if (g != null) return g.future;
    final all = await super.reservations(storeId, bizToday(), bizToday());
    if (from == DateTime(2026, 12, 5)) {
      return [all[0].copyWith(party: 2, status: 'confirmed', time: '20:00'), all[1].copyWith(party: 3, status: 'confirmed', time: '20:30')];
    }
    return const [];
  }
}
