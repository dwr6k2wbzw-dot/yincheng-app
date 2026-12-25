@TestOn('browser')
library;

// 第四份報告 Q10（2026-12-07）：盤點後有入庫，開始盤點預填現在的量、按鈕寫「照入庫後數量」（不會把剛入庫的蓋掉）
import 'package:yincheng_ops/zg_now.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/stock_math.dart';
import 'package:yincheng_ops/screens/stock_counts_screen.dart';
import 'package:yincheng_ops/theme.dart';

import 'stock_receive_screen_test.dart' as receive;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  // PR 的瀏覽器測試從這裡開始，一併驗證收貨、待入庫、退貨與續盤。
  group('進貨與庫存', receive.main);

  Future<DemoRepository> signIn(String email) async {
    final repo = DemoRepository();
    await repo.signIn(email, 'x');
    return repo;
  }

  test('盤點保留兩位小數，超過兩位不自動取整', () {
    expect(parseCountQty('0.25'), 0.25);
    expect(parseCountQty('0.005'), isNull);
    expect(parseCountQty('-0.1'), isNull);
    expect(parseCountQty('3.4'), 3.4);
    expect(fmtQty(0.25), '0.25');
  });

  group('Q10 開始盤點', () {
    final gin = Product('g', "Hendrick's Gin", '酒水', '瓶');
    final lemon = Product('l', '檸檬', '餐食', '顆');
    Future<void> pump(WidgetTester t, Map<String, double> current, {bool resume = false, String category = '全部'}) async {
      final repo = (await t.runAsync(() => signIn('owner@demo')))!;
      if (resume) {
        SharedPreferences.setMockInitialValues({
          'stock_draft_yc_${repo.currentUserId ?? ''}': jsonEncode({
            't': zgNow().millisecondsSinceEpoch,
            'lines': {'l': 0.25},
          }),
        });
      }
      await t.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: StockCountScreen(
            membership: Membership(
                storeId: 'yc',
                storeName: '示範酒吧',
                role: Role.owner,
                displayName: '示範'),
            products: [gin, lemon],
            last: {
              'g': LastCount(2.4, DateTime(2026, 12, 5)),
              'l': LastCount(34, DateTime(2026, 12, 5)),
            },
            current: current,
            initialCategory: category,
          ),
        ),
      ));
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('盤點後有入庫：預填現在的量、按鈕寫實際數量；沒入庫的照舊同上次', (t) async {
      await pump(t, {'g': 8.4});
      expect(find.textContaining(AppConfig.selfSignup ? '估計 8.4 瓶' : '入庫後 8.4'), findsOneWidget);
      expect(find.text('照 8.4 瓶'), findsOneWidget);
      expect(find.text('同上次'), findsOneWidget, reason: '檸檬沒有入庫');
      expect(find.text('8'), findsOneWidget, reason: '整數預填 8（不是上次的 2）');
      await t.tap(find.text('照 8.4 瓶'));
      await t.pump();
      expect(find.text('8.4'), findsOneWidget, reason: '按了就是 8.4，不會把入庫的蓋掉');
    });

    testWidgets('清掉重盤、復原、再次清除都保留入庫後的量與草稿精度', (t) async {
      t.view.physicalSize = const Size(390, 1100);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await pump(t, {'g': 7.4}, resume: true);
      expect(find.text('0.25'), findsWidgets);
      await t.tap(find.text('清掉重盤'));
      await t.pumpAndSettle();
      expect(find.text('7'), findsOneWidget);
      await t.tap(find.text('復原'));
      await t.pumpAndSettle();
      expect(find.text('0.25'), findsWidgets);
      await t.tap(find.text('清掉重盤'));
      await t.pumpAndSettle();
      await t.tap(find.text('照 7.4 瓶'));
      await t.pumpAndSettle();
      expect(find.text('7.4'), findsOneWidget);
    });

    testWidgets('從餐食開始可切回全部，輸入 0.25 不會變 0.3', (t) async {
      await pump(t, const {}, category: '餐食');
      expect(find.text(gin.name), findsNothing);
      final empty = find.widgetWithText(FilledButton, '完成盤點（已盤 0 項）');
      expect(t.widget<FilledButton>(empty).onPressed, isNull);
      await t.tap(find.byKey(const Key('count-type-l')));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, '0.25');
      await t.tap(find.text('確定'));
      await t.pumpAndSettle();
      expect(find.text('0.25'), findsWidgets);
      expect(find.text('完成盤點（已盤 1 項）'), findsOneWidget);
      await t.tap(find.text('全部 1/2'));
      await t.pumpAndSettle();
      expect(find.text(gin.name), findsOneWidget);
    });

    testWidgets('搜尋隱藏已盤的品項時，確認前列出實際更新數和隱藏數，取消保留數量', (t) async {
      t.view.physicalSize = const Size(390, 1100);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await pump(t, const {}, resume: true);
      await t.enterText(find.byType(TextField).first, 'Gin');
      await t.pumpAndSettle();
      expect(find.text(lemon.name), findsNothing);
      expect(find.text('另有 1 項已盤，完成時會一起送出。'), findsOneWidget);
      await t.tap(find.text('完成盤點（已盤 1 項）'));
      await t.pumpAndSettle();
      expect(find.text('這次會更新 1 項。其餘 1 項維持原數量。'), findsOneWidget);
      expect(find.text('其中 1 項已盤，但目前清單沒顯示。'), findsOneWidget);
      // 草稿的檸檬從上次 34 變成 0.25，須同時保留原本的大幅異動提醒。
      expect(find.text('這幾項跟上次差很多'), findsOneWidget);
      await t.tap(find.text('回去看看'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, '');
      await t.pumpAndSettle();
      expect(find.text('0.25'), findsWidgets);
      expect(find.textContaining('完成時會一起送出'), findsNothing);
    });

    testWidgets('沒有入庫（兩家店、或盤點後沒進貨）：跟以前一樣', (t) async {
      await pump(t, const {});
      expect(find.text('照 8.4 瓶'), findsNothing);
      expect(find.text('同上次'), findsNWidgets(2));
      expect(find.textContaining('入庫後'), findsNothing);
    });
  });

}
