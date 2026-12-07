@TestOn('browser')
library;

// 第四份報告 Q10（2026-12-07）：盤點後有入庫，開始盤點預填現在的量、按鈕寫「同現在」（不會把剛入庫的蓋掉）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/stock_counts_screen.dart';
import 'package:yincheng_ops/theme.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<DemoRepository> signIn(String email) async {
    final repo = DemoRepository();
    await repo.signIn(email, 'x');
    return repo;
  }

  group('Q10 開始盤點', () {
    final gin = Product('g', "Hendrick's Gin", '酒水', '瓶');
    final lemon = Product('l', '檸檬', '餐食', '顆');
    Future<void> pump(WidgetTester t, Map<String, double> current) async {
      final repo = (await t.runAsync(() => signIn('owner@demo')))!;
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
          ),
        ),
      ));
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('盤點後有入庫：預填現在的量、按鈕寫同現在；沒入庫的照舊同上次', (t) async {
      await pump(t, {'g': 8.4});
      expect(find.textContaining('入庫後 8.4'), findsOneWidget);
      expect(find.text('同現在'), findsOneWidget);
      expect(find.text('同上次'), findsOneWidget, reason: '檸檬沒有入庫');
      expect(find.text('8'), findsOneWidget, reason: '整數預填 8（不是上次的 2）');
      await t.tap(find.text('同現在'));
      await t.pump();
      expect(find.text('8.4'), findsOneWidget, reason: '按了就是 8.4，不會把入庫的蓋掉');
    });

    testWidgets('沒有入庫（兩家店、或盤點後沒進貨）：跟以前一樣', (t) async {
      await pump(t, const {});
      expect(find.text('同現在'), findsNothing);
      expect(find.text('同上次'), findsNWidgets(2));
      expect(find.textContaining('入庫後'), findsNothing);
    });
  });

}
