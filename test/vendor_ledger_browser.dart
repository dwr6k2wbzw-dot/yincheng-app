// 由 payable_manual_note_test.dart 的瀏覽器入口註冊，只用虛構資料。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/payroll.dart' show PayrollReport;
import 'package:yincheng_ops/screens/payables_screen.dart';
import 'package:yincheng_ops/screens/store_ledger_screen.dart';
import 'package:yincheng_ops/screens/vendor_check_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _LedgerRepo extends DemoRepository {
  bool unavailable = false;
  int reads = 0;

  @override
  String get currentUserId => 'test-user';

  @override
  Future<Set<String>> payableConfirms(String storeId, DateTime month) async => {'vendor_checks'};

  @override
  Future<List<PayableVendorMerge>> payableVendorMerges(String storeId) async => [];

  @override
  Future<Map<String, String>> payableLinks(String storeId, DateTime month) async => {};

  @override
  Future<List<PayableItem>> payablesMonth(String storeId, DateTime month) async {
    reads++;
    return [
      PayableItem(key: 'fixed', kind: 'fixed', name: '測試支出', amount: 456,
          dueDate: month, paid: true),
    ];
  }

  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async {
    if (unavailable) throw StateError('讀取失敗');
    return [
      Purchase(id: 'sample', purchaseDate: month, categoryCode: 'food',
          supplierName: '測試行', amount: 40610, paidBy: 'vendor',
          reconciled: true, source: 'app'),
    ];
  }
}

class _FailedSalary extends _LedgerRepo {
  int writes = 0;
  @override
  Future<PayrollReport> payrollReport(String storeId, DateTime month) async => throw StateError('離線');
  @override
  Future<void> setPayableConfirm(String storeId, DateTime month, String kind, bool on) async {
    writes++;
  }
}

final _month = DateTime(2025, 11);
final _owner = Membership(storeId: 'test-store', storeName: '測試店', role: Role.owner, displayName: '測試者');

Future<void> _show(WidgetTester tester, _LedgerRepo repo, {Membership? actual}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppScope(
    state: AppState(repo)..memberships = [actual ?? _owner],
    child: MaterialApp(
      theme: buildTheme(StorePalette.gold),
      home: PayablesScreen(membership: _owner, initialMonth: _month),
    ),
  ));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void registerVendorLedgerBrowserTests() {
  const link = Key('payable-vendor-checks');

  testWidgets('讀取薪資失敗不把草稿當作已發布，也不寫入待匯款', (tester) async {
    final repo = _FailedSalary();
    await _show(tester, repo);
    final tab = find.byKey(const Key('payable-tab-salary'));
    await tester.ensureVisible(tab);
    await tester.tap(tab);
    await tester.pumpAndSettle();
    final button = find.byKey(const Key('payable-confirm-salary'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(repo.writes, 0);
    expect(tester.widget<SwitchListTile>(button).value, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  testWidgets('待匯款僅剩已付時，仍提醒另一家未列款，按同店同月入口再返回重讀', (tester) async {
    final repo = _LedgerRepo();
    await _show(tester, repo);
    expect(find.text('都匯好了'), findsNothing);
    expect(find.text('清單內的款項已匯'), findsOneWidget);
    expect(find.textContaining(r'1 家待確認・進貨 $40,610（未列入）'), findsOneWidget);
    expect(find.text(r'$456'), findsOneWidget);
    expect(find.byKey(const Key('payable-confirm-vendor')), findsNothing);
    await tester.tap(find.byKey(link));
    await tester.pumpAndSettle();
    final screen = tester.widget<VendorCheckScreen>(find.byType(VendorCheckScreen));
    expect(screen.membership.storeId, 'test-store');
    expect(screen.month, _month);
    expect(screen.fromPayables, isTrue);
    final before = repo.reads;
    await tester.tap(find.byTooltip('上個月'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(repo.reads, greaterThan(before));
    expect(find.byType(VendorCheckScreen), findsNothing);
    expect(find.textContaining('10 月的帳，11 月付'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('由對帳前往待匯款，切月再點對帳會帶月份返回，不會再開一層', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(AppScope(
      state: AppState(_LedgerRepo())..memberships = [_owner],
      child: MaterialApp(theme: buildTheme(StorePalette.gold), home: const Scaffold()),
    ));
    final nav = Navigator.of(tester.element(find.byType(Scaffold)));
    final selected = nav.push<DateTime>(MaterialPageRoute<DateTime>(
      builder: (_) => PayablesScreen(membership: _owner, initialMonth: _month, fromCheck: true),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('上個月'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(link));
    await tester.pumpAndSettle();
    expect(nav.canPop(), isFalse);
    expect(find.byType(VendorCheckScreen), findsNothing);
    expect(await selected, DateTime(2025, 10));
    expect(tester.takeException(), isNull);
  });

  testWidgets('帳務的廠商列直接開同月同店同一家，不必再選一次', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(650, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final member = _owner.withRole(Role.manager);
    final b = bizMonth();
    await tester.pumpWidget(AppScope(
      state: AppState(_LedgerRepo())..memberships = [member],
      child: MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: Scaffold(body: StoreLedgerScreen(membership: member, splitPayroll: true)),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('ledger-vendor-checks')), findsOneWidget);
    expect(find.textContaining('1 家待確認'), findsOneWidget);
    await tester.tap(find.text('測試行'));
    await tester.pumpAndSettle();
    final screen = tester.widget<VendorCheckScreen>(find.byType(VendorCheckScreen));
    expect(screen.membership, member);
    expect(screen.month, DateTime(b.year, b.month - 1));
    expect(screen.vendor, '測試行');
    expect(tester.takeException(), isNull);
  });

  testWidgets('進度讀取失敗仍顯示其他已列款，不能顯示完成勾號', (tester) async {
    await _show(tester, _LedgerRepo()..unavailable = true);
    expect(find.textContaining('讀不到廠商進度'), findsOneWidget);
    expect(find.text(r'$456'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('payables-unpaid'))).data, isNot('✓'));
  });

  testWidgets('只有帳務權限的正職不能藉帳務身分進入月結對帳', (tester) async {
    await _show(tester, _LedgerRepo(), actual: _owner.withRole(Role.staff));
    expect(find.byKey(link), findsNothing);
    expect(find.textContaining('請有進貨權限的老闆或店長'), findsOneWidget);
    expect(find.textContaining('40,610'), findsNothing);
  });
}
