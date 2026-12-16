// 老闆改了帳務、薪資的開關（身分沒變，refreshRoles 換了分頁拿到的身分）：帳務頁照新的身分重讀（Codex 2026-12-16）
//   flutter test --platform chrome test/member_perms_ledger_reload_test.dart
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

class _Repo extends DemoRepository {
  int reads = 0;
  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async {
    reads++;
    return const [];
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('薪資開關改了：帳務頁重讀；什麼都沒變不重讀', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _Repo();
    await tester.runAsync(() => repo.signIn('owner@demo', 'demo'));
    final state = AppState(repo);
    await tester.runAsync(state.loadMemberships);
    final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.manager, displayName: '示範');
    final payroll = ValueNotifier<Membership?>(null);
    await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold),
            home: Scaffold(
                body: ValueListenableBuilder<Membership?>(
                    valueListenable: payroll,
                    builder: (_, p, __) => StoreLedgerScreen(
                        key: const ValueKey('led-yc'), membership: m, payroll: p, splitPayroll: true))))));
    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
    }

    await settle();
    final first = repo.reads;
    expect(first, greaterThan(0));

    payroll.value = m; // 老闆打開薪資
    await tester.pump();
    await settle();
    expect(repo.reads, greaterThan(first), reason: '開關改了要重讀');

    final second = repo.reads;
    payroll.value = Membership(storeId: 'yc', storeName: '隱城', role: Role.manager, displayName: '示範');
    await tester.pump();
    await settle();
    expect(repo.reads, second, reason: '身分一樣不重讀');
    await tester.pumpWidget(const SizedBox());
  });
}
