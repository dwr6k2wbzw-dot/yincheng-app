// 由 payable_manual_note_test.dart 的瀏覽器入口註冊，只用虛構資料。
// 帳務的月結廠商每家一個「已核對」勾、待匯款只看不再有對帳入口（老闆 2026-12-22 月結對帳簡化，ops 0342）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/data_changes.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/payroll.dart' show PayrollReport;
import 'package:yincheng_ops/data/vendor_check_service.dart';
import 'package:yincheng_ops/screens/notifications_screen.dart';
import 'package:yincheng_ops/screens/payables_screen.dart';
import 'package:yincheng_ops/screens/store_ledger_screen.dart';
import 'package:yincheng_ops/screens/vendor_bill_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _LedgerRepo extends DemoRepository {
  _LedgerRepo([this.vendors = const [('測試行', 'yc_food', 40610)]]);
  final List<(String?, String, double)> vendors;
  bool unavailable = false;

  /// 待匯款裡已經標記匯款的廠商
  final paid = <String>{};

  @override
  String get currentUserId => 'test-user';

  @override
  bool vendorGroupPaid(String store, DateTime month, String vendor) => paid.contains(vendor);

  @override
  Future<List<PayableVendorMerge>> payableVendorMerges(String storeId) async => [];

  @override
  Future<Map<String, String>> payableLinks(String storeId, DateTime month) async => {};

  @override
  Future<List<PayableItem>> payablesMonth(String storeId, DateTime month) async => [
    PayableItem(key: 'fixed', kind: 'fixed', name: '測試支出', amount: 456, dueDate: month, paid: true),
  ];

  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async {
    if (unavailable) throw StateError('讀取失敗');
    return [
      for (final (i, (name, code, amount)) in vendors.indexed)
        Purchase(id: 'sample-$i', purchaseDate: DateTime(month.year, month.month, 3), categoryCode: code,
            supplierName: name, amount: amount, paidBy: 'vendor', reconciled: true, source: 'app'),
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

class _NoticeRepo extends _LedgerRepo {
  @override
  Future<NotificationFeed> notifications(String storeId) async => NotificationFeed([
    AppNotification(id: 7, kind: 'vendor_check', title: '月結廠商請重新核對',
        body: '11 月有 1 家的進貨金額變了，已取消「已核對」：「測試行」300 → 345 元',
        refMonth: DateTime(2025, 11), createdAt: DateTime(2025, 12, 1)),
  ], null);
}

final _month = DateTime(2025, 11);
final _owner = Membership(storeId: 'test-store', storeName: '測試店', role: Role.owner, displayName: '測試者');

void _view(WidgetTester tester, Size size) {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _payables(WidgetTester tester, _LedgerRepo repo, {Membership? actual}) async {
  _view(tester, const Size(390, 1200));
  await tester.pumpWidget(AppScope(
    state: AppState(repo)..memberships = [actual ?? _owner],
    child: MaterialApp(theme: buildTheme(StorePalette.gold), home: PayablesScreen(membership: _owner, initialMonth: _month)),
  ));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<AppState> _ledger(WidgetTester tester, _LedgerRepo repo, {Membership? member, Membership? actual}) async {
  _view(tester, const Size(390, 1800));
  final m = member ?? _owner.withRole(Role.manager);
  final state = AppState(repo)..memberships = [actual ?? m];
  await tester.pumpWidget(AppScope(
    state: state,
    child: MaterialApp(
      theme: buildTheme(StorePalette.gold),
      home: Scaffold(body: StoreLedgerScreen(membership: m, splitPayroll: true)),
    ),
  ));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return state;
}

Future<void> _done(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
  await tester.pumpAndSettle();
  await tester.pumpWidget(const SizedBox());
  expect(tester.takeException(), isNull);
}

Finder _tick(String name) => find.byKey(ValueKey('ledger-tick-$name'));
bool _on(WidgetTester tester, String name) => tester.widget<Checkbox>(_tick(name)).value!;
String _count(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('ledger-tick-count'))).data!;

void registerVendorLedgerBrowserTests() {
  group('待匯款', () {
    testWidgets('讀取薪資失敗不把草稿當作已發布，也不寫入待匯款', (tester) async {
      final repo = _FailedSalary();
      await _payables(tester, repo);
      await tester.tap(find.byKey(const Key('payable-tab-salary')));
      await tester.pumpAndSettle();
      final button = find.byKey(const Key('payable-confirm-salary'));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(repo.writes, 0);
      expect(tester.widget<SwitchListTile>(button).value, isFalse);
      await _done(tester);
    });

    testWidgets('沒有對帳入口、沒有整月開關；還沒核對的說還差幾家、到帳務勾', (tester) async {
      await _payables(tester, _LedgerRepo());
      expect(find.byKey(const Key('payable-confirm-vendor')), findsNothing);
      expect(find.textContaining('對帳'), findsNothing);
      final note = tester.widget<Text>(find.descendant(of: find.byKey(const Key('payable-waiting')), matching: find.byType(Text))).data!;
      expect(note, contains('還有 1 家沒核對，到「帳務」勾「已核對」就會列進來'));
      expect(find.text(r'$456'), findsOneWidget);
      expect(find.text('清單內的款項已匯'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('payables-unpaid'))).data, isNot('✓'), reason: '還有廠商沒核對，不能說都好了');
      await _done(tester);
    });

    testWidgets('進度讀取失敗仍顯示其他已列款，不說沒有要匯、也不打完成的勾', (tester) async {
      await _payables(tester, _LedgerRepo()..unavailable = true);
      expect(find.textContaining('讀不到廠商核對進度'), findsOneWidget);
      expect(find.textContaining('沒有要匯'), findsNothing);
      expect(find.text(r'$456'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('payables-unpaid'))).data, isNot('✓'));
      await _done(tester);
    });

    testWidgets('看不到進貨的人看不到還差幾家、多少錢', (tester) async {
      await _payables(tester, _LedgerRepo(), actual: Membership(storeId: 'test-store', storeName: '測試店',
          role: Role.staff, displayName: '會計', perms: const {'accounts': true, 'purchases': false}));
      expect(find.byKey(const Key('payable-waiting')), findsNothing);
      expect(find.textContaining('還沒有列入的月結廠商貨款'), findsOneWidget);
      expect(find.textContaining('40,610'), findsNothing);
      await _done(tester);
    });
  });

  group('帳務的月結廠商', () {
    const three = [('甲商行', 'yc_drink', 1200.0), ('乙商行', 'yc_food', 800.0), ('丙商行', 'yc_food', 500.0)];

    testWidgets('勾一下就核對、再按取消；沒有另外的對帳入口；全部打勾先問一次', (tester) async {
      final repo = _LedgerRepo(three);
      await _ledger(tester, repo);
      expect(find.textContaining('月結對帳'), findsNothing);
      expect(_count(tester), '已核對 0／3 家');
      await tester.tap(_tick('甲商行'));
      await tester.pump();
      expect(_on(tester, '甲商行'), isTrue, reason: '畫面先變，不等存好');
      await tester.pumpAndSettle();
      expect(_count(tester), '已核對 1／3 家');
      await tester.tap(_tick('甲商行'));
      await tester.pumpAndSettle();
      expect(_on(tester, '甲商行'), isFalse);
      await tester.tap(_tick('乙商行'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ledger-tick-all')));
      await tester.pumpAndSettle();
      expect(find.text('全部 2 家打勾？'), findsOneWidget);
      expect(find.textContaining(r'共 $1,700'), findsOneWidget);
      await tester.tap(find.byKey(const Key('ledger-tick-all-go')));
      await tester.pumpAndSettle();
      expect(_count(tester), '已核對 3／3 家');
      expect(find.byKey(const Key('ledger-tick-all')), findsNothing);
      await _done(tester);
    });

    testWidgets('連點兩家照順序存，兩家都在', (tester) async {
      final repo = _LedgerRepo(three);
      await _ledger(tester, repo);
      await tester.tap(_tick('甲商行'));
      await tester.pump();
      await tester.tap(_tick('丙商行'));
      await tester.pumpAndSettle();
      expect([_on(tester, '甲商行'), _on(tester, '乙商行'), _on(tester, '丙商行')], [true, false, true]);
      await _done(tester);
    });

    testWidgets('點廠商打開同店同月那一家；請款金額不一樣的，按勾也是先點進去看', (tester) async {
      final repo = _LedgerRepo(three);
      final member = _owner.withRole(Role.manager);
      final b = bizMonth(), month = DateTime(b.year, b.month - 1);
      await _ledger(tester, repo, member: member);
      await tester.tap(find.text('乙商行'));
      await tester.pumpAndSettle();
      final screen = tester.widget<VendorBillScreen>(find.byType(VendorBillScreen));
      expect([screen.membership, screen.month, screen.vendor], [member, month, '乙商行']);
      await tester.enterText(find.byKey(const Key('bill-amount')), '900');
      await tester.pump(const Duration(seconds: 1));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining(r'請款 $900，比進貨多 $100'), findsOneWidget);
      await tester.tap(_tick('乙商行'));
      await tester.pumpAndSettle();
      expect(find.byType(VendorBillScreen), findsOneWidget);
      await tester.tap(find.byKey(const Key('bill-by-book')));
      await tester.pumpAndSettle();
      expect(find.byType(VendorBillScreen), findsNothing);
      expect(_on(tester, '乙商行'), isTrue);
      expect(find.textContaining(r'請款 $900，照進貨付'), findsOneWidget);
      await _done(tester);
    });

    testWidgets('同一家跨兩類只有一個勾；沒寫廠商的不能勾；只有退貨的不列', (tester) async {
      await _ledger(tester, _LedgerRepo(const [
        ('甲商行', 'yc_drink', 1200.0), ('甲商行', 'yc_food', 300.0), (null, 'yc_food', 90.0), ('退貨行', 'yc_food', -700.0),
      ]));
      expect(find.text('甲商行'), findsNWidgets(2));
      expect(_tick('甲商行'), findsOneWidget);
      expect(find.textContaining(r'整家共 $1,500'), findsOneWidget);
      expect(find.text('跟上面同一家，一起核對'), findsOneWidget);
      expect(find.text('沒寫廠商，補上才能核對、列款'), findsOneWidget);
      expect(find.byType(Checkbox), findsOneWidget);
      expect(find.text('退貨行'), findsNothing);
      expect(_count(tester), '已核對 0／1 家');
      await _done(tester);
    });

    testWidgets('已經匯款的不能直接取消勾，說要先取消已匯款', (tester) async {
      final repo = _LedgerRepo(three)..paid.add('甲商行');
      final b = bizMonth(), month = DateTime(b.year, b.month - 1);
      final service = VendorCheckService(repo: repo, membership: _owner, month: month);
      await service.tick([(await service.vendors()).firstWhere((v) => v.vendor == '甲商行')], true);
      expect((await service.vendors()).firstWhere((v) => v.vendor == '甲商行').paid, isTrue);
      await _ledger(tester, repo); // 店長：看不到匯了沒，資料庫照樣擋
      expect(_on(tester, '甲商行'), isTrue);
      await tester.tap(_tick('甲商行'));
      await tester.pumpAndSettle();
      expect(_on(tester, '甲商行'), isTrue);
      expect(find.textContaining('請老闆先到待匯款取消「已匯款」'), findsOneWidget);
      await _done(tester);
    });

    testWidgets('看得到進貨、看不到金額的人只看得到合計、不能勾；看不到進貨的整張卡不放（A-12）', (tester) async {
      Membership member(Role role, Map<String, bool> perms) =>
          Membership(storeId: 'test-store', storeName: '測試店', role: role, displayName: '會計', perms: perms);
      await _ledger(tester, _LedgerRepo(three), actual: member(Role.bartender, const {'accounts': true}));
      expect(find.byType(Checkbox), findsNothing);
      expect(find.textContaining('請用看得到進貨的老闆或店長帳號'), findsOneWidget);
      await _done(tester);
      // 資料庫不給他看進貨，讀回來是空的：原本寫「沒有月結的進貨」，其實有
      await _ledger(tester, _LedgerRepo(three), actual: member(Role.staff, const {'accounts': true, 'purchases': false}));
      expect(find.byKey(const Key('ledger-vendor')), findsNothing);
      expect(find.textContaining('沒有月結的進貨'), findsNothing);
      await _done(tester);
    });

    testWidgets('點通知：帳務切到那個月，之後照樣能切月份', (tester) async {
      await _ledger(tester, _LedgerRepo(three));
      ledgerMonthRequest.value = DateTime(2025, 9, 1);
      await tester.pumpAndSettle();
      expect(find.text('2025 年 9 月'), findsOneWidget);
      expect(ledgerMonthRequest.value, isNull);
      await tester.tap(find.byKey(const Key('ledger-next')));
      await tester.pumpAndSettle();
      expect(find.text('2025 年 10 月'), findsOneWidget);
      await _done(tester);
    });
  });

  testWidgets('小鈴鐺「月結廠商請重新核對」：點了要求帳務切到那個月', (tester) async {
    _view(tester, const Size(390, 900));
    final state = AppState(_NoticeRepo())..memberships = [_owner];
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: NotificationBell(membership: _owner))),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NotificationBell));
    await tester.pumpAndSettle();
    await tester.tap(find.text('月結廠商請重新核對'));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationsScreen), findsNothing);
    expect(state.tabRequest.value, 'push:ledger:2025-11-01');
    await _done(tester);
  });
}
