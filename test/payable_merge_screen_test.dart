// 待匯款：同一個收款人合併成一筆（ops 0231，老闆 2026-12-09）——畫面上合併、點進去分開看、拆開
// 畫面會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/payable_merge_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/format.dart';
import 'package:yincheng_ops/screens/payables_screen.dart';

import 'vendor_tick_helper.dart';

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('跟別家合併匯款 → 一筆、按鈕變「分開看各家明細」→ 點進去各家分開 → 拆開', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = DemoRepository();
    late Membership m;
    late DateTime last;
    late List<PayableItem> ven;
    await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'x');
      m = (await repo.myMemberships()).first;
      final b = bizMonth();
      last = DateTime(b.year, b.month - 1);
      await tickVendors(repo, m, last);
      ven = (await repo.payablesMonth(m.storeId, last)).where((i) => i.kind == 'vendor').toList();
    });
    expect(ven.length, greaterThan(1));
    final a = ven[0], b = ven[1];

    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold), home: PayablesScreen(membership: m, initialMonth: last))));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('payable-${a.key}')), findsOneWidget);

    await tester.tap(find.byKey(Key('vendor-merge-${a.key}')));
    await tester.pumpAndSettle();
    expect(find.text('「${a.name}」跟哪一家匯給同一個人？'), findsOneWidget);
    await tester.tap(find.byKey(Key('merge-target-${b.key}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('merge-confirm')));
    await tester.pumpAndSettle();

    expect(find.byKey(Key('payable-${a.key}')), findsNothing, reason: '併過去的那家不再單獨一行');
    expect(find.text(ntd(a.amount + b.amount)), findsWidgets);
    expect(find.textContaining('含 ${a.name}'), findsOneWidget);
    expect(find.text('分開看各家明細'), findsOneWidget);

    await tester.tap(find.byKey(Key('vendor-detail-${b.key}')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('payee-part-${b.name}')), findsOneWidget);
    expect(find.byKey(Key('payee-part-${a.name}')), findsOneWidget);
    expect(find.textContaining('匯給同一個人'), findsOneWidget);

    await tester.tap(find.byKey(Key('unmerge-${a.name}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('unmerge-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('payable-${a.key}')), findsOneWidget, reason: '拆開後又分成兩行');
    expect(find.text('分開看各家明細'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
