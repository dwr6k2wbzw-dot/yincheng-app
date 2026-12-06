// 總覽「今日訂位」卡片標題加上營業日的日期（老闆 2026-12-06）。
// 卡片會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/reservation_card_date_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/services/clock.dart';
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
      expect(tester.takeException(), isNull);
    });
  }
}
