// 帳務的月結廠商卡（老闆 2026-12-09）：整家扣完是負的（只有退貨、二店轉出）不列、也不算進合計；
// 同一家有進貨也有退貨的照樣列、退貨照扣。名稱和金額中間有點點線。兩家店和公版同一頁。
//   flutter test --platform chrome test/store_ledger_negative_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/store_ledger_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/dot_leader.dart';
import 'package:yincheng_ops/widgets/format.dart';

class _Repo extends DemoRepository {
  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async {
    var i = 0;
    Purchase p(String vendor, double amount) => Purchase(
        id: 'p${i++}',
        purchaseDate: DateTime(month.year, month.month, 3),
        categoryCode: 'yc_food',
        supplierName: vendor,
        amount: amount,
        paidBy: 'vendor',
        reconciled: true,
        source: 'app');
    return [
      p('甲食材', 5000),
      p('甲食材', -1200), // 退貨：照扣
      p('乙拉麵', -3000), // 整家是負的：不列
      p('乙拉麵', -1000),
    ];
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('整家是負的不列、不算進合計；有進貨也有退貨的照扣；點點線', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _Repo();
    await tester.runAsync(() => repo.signIn('owner@demo', 'demo'));
    final state = AppState(repo);
    await tester.runAsync(state.loadMemberships);
    final m = Membership(
        storeId: 'yc', storeName: '隱城', role: Role.manager, displayName: '示範');
    await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold),
            home: Scaffold(body: StoreLedgerScreen(membership: m)))));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(find.text('甲食材'), findsOneWidget);
    expect(find.text(ntd(3800)), findsWidgets);
    expect(find.text('乙拉麵'), findsNothing);
    expect(find.textContaining('1 家'), findsOneWidget);
    expect(find.byType(DotLeader), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
