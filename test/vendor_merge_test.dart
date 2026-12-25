// 廠商資料合併（重測 12/10）：同一家的不同寫法在廠商資料的「也叫做」管、進貨裡有但還沒建資料的廠商點一下就建
//   flutter test --platform chrome test/vendor_merge_test.dart
@TestOn('browser')
library;

import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/vendor_rules.dart';
import 'package:yincheng_ops/screens/payables_screen.dart';
import 'package:yincheng_ops/screens/vendor_contacts_screen.dart';
import 'package:yincheng_ops/theme.dart';

import 'vendor_tick_helper.dart';

Future<(DemoRepository, Membership)> _owner(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final repo = DemoRepository();
  await tester.runAsync(() => repo.signIn('owner@demo', 'demo'));
  final ms = await tester.runAsync(() => repo.myMemberships());
  return (repo, ms!.firstWhere((m) => m.storeId == 'yc'));
}

Future<void> _pump(WidgetTester tester, DemoRepository repo, Widget w) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 2400);
  addTearDown(tester.view.reset);
  final nav = GlobalKey<NavigatorState>();
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(navigatorKey: nav, theme: buildTheme(StorePalette.gold), home: const Scaffold())));
  // 表單存好會關掉自己：放在第二頁，關掉時才有上一頁可以回
  nav.currentState!.push(MaterialPageRoute(builder: (_) => w));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('修改廠商：加「也叫做」存成合併寫法', (tester) async {
    final (repo, m) = await _owner(tester);
    final v = (await tester.runAsync(() => repo.vendorContacts('yc')))!.first;
    await _pump(tester, repo, VendorContactFormScreen(membership: m, vendor: v, kind: 'monthly'));
    await tester.enterText(find.byKey(const Key('alias-add-field')), '酒商甲');
    await tester.tap(find.byKey(const Key('alias-add')));
    await tester.pump();
    expect(find.byKey(const Key('alias-酒商甲')), findsOneWidget);
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    final rules = (await tester.runAsync(() => repo.vendorRules('yc')))!;
    expect(rules.where((r) => r.kind == 'alias' && r.name == '酒商甲' && r.target == v.name), hasLength(1));

  });

  testWidgets('改名字時，原本的寫法跟著換成新名字', (tester) async {
    final (repo, m) = await _owner(tester);
    final v = (await tester.runAsync(() => repo.vendorContacts('yc')))!.first;
    await tester.runAsync(() => repo.saveVendorRule('yc', VendorRule(kind: 'alias', name: '酒商甲', target: v.name)));
    await _pump(tester, repo, VendorContactFormScreen(membership: m, vendor: v, kind: 'monthly'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('alias-酒商甲')), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '廠商名稱（必填）'), '新酒商');
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    final after = (await tester.runAsync(() => repo.vendorRules('yc')))!;
    expect(after.where((r) => r.kind == 'alias' && r.name == '酒商甲').single.target, '新酒商');
  });

  testWidgets('新增時先填好名字（從待匯款、還沒建資料的清單點進來）', (tester) async {
    final (repo, m) = await _owner(tester);
    await _pump(tester, repo, VendorContactFormScreen(membership: m, kind: 'monthly', initialName: '示範水果行'));
    expect(find.widgetWithText(TextField, '示範水果行'), findsOneWidget);
  });

  testWidgets('廠商資料：最近進貨有、還沒建資料的廠商列在上面，進階設定在最下面', (tester) async {
    final (repo, m) = await _owner(tester);
    await _pump(tester, repo, VendorContactsScreen(membership: m));
    // 範例店最近 3 個月的月結進貨裡、還沒有廠商資料的那幾家
    final now = zgNow();
    final ps = <Purchase>[];
    for (var i = 0; i < 3; i++) {
      ps.addAll((await tester.runAsync(() => repo.monthPurchases('yc', DateTime(now.year, now.month - i))))!);
    }
    final known = {for (final v in (await tester.runAsync(() => repo.vendorContacts('yc')))!) v.name};
    final names = {
      for (final p in ps)
        if (p.paidBy == 'vendor' && (p.supplierName ?? '').isNotEmpty && !known.contains(p.supplierName)) p.supplierName!
    };
    expect(names, isNotEmpty, reason: '範例資料要有還沒建資料的月結廠商，這一段才看得到');
    expect(find.byKey(const Key('vendor-missing')), findsOneWidget);
    expect(find.byKey(Key('vendor-create-${names.first}')), findsOneWidget);
    expect(find.byKey(const Key('vendor-create-示範酒商')), findsNothing); // 已經有資料
    expect(find.byKey(const Key('vendor-rules-advanced')), findsOneWidget);
  });

  testWidgets('待匯款：沒有帳號的廠商點一下就打開那一家的廠商資料（名字先填好）', (tester) async {
    final (repo, m) = await _owner(tester);
    final b = bizMonth();
    final last = DateTime(b.year, b.month - 1);
    late List<PayableItem> ven;
    await tester.runAsync(() async {
      await tickVendors(repo, m, last);
      ven = (await repo.payablesMonth(m.storeId, last)).where((i) => i.kind == 'vendor').toList();
    });
    final none = ven.where((i) => (i.account ?? '').trim().isEmpty && (i.payee ?? '').trim().isEmpty).toList();
    expect(none, isNotEmpty, reason: '範例資料要有一家沒有帳號的月結廠商');
    tester.view.physicalSize = const Size(1200, 4000);
    await _pump(tester, repo, PayablesScreen(membership: m, initialMonth: last));
    final btn = find.byKey(Key('no-account-${none.first.key}'));
    expect(btn, findsOneWidget);
    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await tester.pumpAndSettle();
    expect(find.byType(VendorContactFormScreen), findsOneWidget);
    expect(find.widgetWithText(TextField, none.first.name), findsOneWidget);
  });
}
