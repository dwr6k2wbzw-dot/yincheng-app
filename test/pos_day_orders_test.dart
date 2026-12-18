// 程式碼檢查第 2 批（GPT CR-POS-16）：日結「看這天的每一張單」，結案的單隔天也能退款；
// 另一台已經退過就照實說，不會寫「退款了」。
// AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/pos_day_orders_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/screens/pos_day_sheet.dart';
import 'package:yincheng_ops/theme.dart';

const _store = 'pos-day-st';

Future<(DemoRepository, String)> _pump(WidgetTester tester, Role role) async {
  SharedPreferences.setMockInitialValues({});
  await initializeDateFormatting('zh_TW');
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = DemoRepository();
  await tester.runAsync(() => repo.signIn('owner@demo', 'demo'));
  final state = AppState(repo);
  late String id;
  late DateTime day;
  await tester.runAsync(() async {
    await repo.posMenu(_store);
    final r = await repo.posCheckout(_store,
        clientKey: 'k-refund', dine: 'out', pay: 'cash', lines: const [PosDraftLine(itemId: 'pi-egg', name: '原味蛋餅', unitPrice: 0)]);
    id = r.id;
    day = await repo.businessDate(_store);
  });
  final m = Membership(storeId: _store, storeName: '示範早餐', role: role, displayName: '示範');
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(StorePalette.gold), home: PosDayOrdersScreen(membership: m, day: day))));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pumpAndSettle();
  return (repo, id);
}

void main() {
  testWidgets('店長：已收款的單有「退款」，退了之後寫已退款', (tester) async {
    final (repo, id) = await _pump(tester, Role.manager);
    expect(find.byKey(Key('pos-day-order-$id')), findsOneWidget);
    await tester.tap(find.byKey(Key('pos-day-refund-$id')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pos-cancel-reason')), '客人隔天回來退');
    await tester.tap(find.byKey(const Key('pos-cancel-go')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.textContaining('退款了'), findsOneWidget);
    expect(find.text('已退款'), findsOneWidget);
    expect(find.byKey(Key('pos-day-refund-$id')), findsNothing);
    final o = await tester.runAsync(() => repo.posOrderByClientKey(_store, 'k-refund'));
    expect(o!.payStatus, 'refunded');
  });

  testWidgets('另一台剛退過：照實說，不會寫「退款了」', (tester) async {
    final (repo, id) = await _pump(tester, Role.owner);
    await tester.runAsync(() => repo.posCancelOrder(id, '別台先退了', expectPaid: true));
    await tester.tap(find.byKey(Key('pos-day-refund-$id')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pos-cancel-reason')), '再退一次');
    await tester.tap(find.byKey(const Key('pos-cancel-go')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.textContaining('已經有人退款了'), findsOneWidget);
  });

  testWidgets('正職：看得到單、沒有退款按鈕', (tester) async {
    final (_, id) = await _pump(tester, Role.staff);
    expect(find.byKey(Key('pos-day-order-$id')), findsOneWidget);
    expect(find.byKey(Key('pos-day-refund-$id')), findsNothing);
    expect(find.textContaining('要退款請找老闆或店長'), findsOneWidget);
  });
}
