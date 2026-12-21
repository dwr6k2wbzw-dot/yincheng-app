// 由 payable_manual_note_test.dart 註冊。使用虛構的單據及示範資料庫，不呼叫付款。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/vendor_check_service.dart';
import 'package:yincheng_ops/screens/vendor_check_screen.dart';
import 'package:yincheng_ops/theme.dart';

const _vendor = '範例食材行';
final _month = DateTime(2025, 10);

class _QuickRepo extends DemoRepository {
  _QuickRepo({this.legacy = false, this.merged = false, this.vendorName = _vendor});
  final bool legacy;
  final bool merged;
  final String vendorName;
  double amount = 1200;

  @override
  String get currentUserId => 'quick-test-owner';

  @override
  bool vendorMonthConfirmed(String store, DateTime month) => legacy && month == _month;

  @override
  Future<List<PayableVendorMerge>> payableVendorMerges(String storeId) async => [
    if (merged) PayableVendorMerge(name: vendorName, target: '合併收款行', fromMonth: _month),
  ];

  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async => [
    if (month == _month)
      for (final name in [vendorName, if (legacy) '另一家'])
        Purchase(
          id: 'quick-$name', purchaseDate: DateTime(2025, 10, 3), categoryCode: 'food',
          supplierName: name, vendorSlipNo: '007', amount: amount, paidBy: 'vendor',
          reconciled: false, source: 'app',
        ),
  ];
}

Finder _key(String name) => find.byKey(Key('vendor-$name'));

Future<void> _tap(WidgetTester tester, String name) async {
  final target = _key(name);
  expect(target, findsOneWidget, reason: name);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: name);
}

Future<void> _enter(WidgetTester tester, String value) async {
  await tester.enterText(_key('quick-amount'), value);
  await tester.pumpAndSettle();
}

Future<VendorCheckService> _open(WidgetTester tester, _QuickRepo repo, {
  Role role = Role.owner, String? vendor = _vendor, bool fromPurchaseRow = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(960, 1704);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final member = Membership(storeId: 'quick-store', storeName: '範例店', role: role, displayName: '測試者');
  await tester.pumpWidget(AppScope(
    state: AppState(repo),
    child: MaterialApp(
      theme: buildTheme(StorePalette.gold),
      home: VendorCheckScreen(membership: member, month: _month, vendor: vendor, fromPurchaseRow: fromPurchaseRow),
    ),
  ));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return VendorCheckService(membership: member, month: _month, repo: repo);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void registerVendorQuickBrowserTests() {
  group('手機只確認應付總額', () {
    if (AppConfig.selfSignup) {
      testWidgets('有差額先暫存再逐張核對，切換方式保留草稿，不切換整月或自動付款', (tester) async {
        final service = await _open(tester, _QuickRepo(), vendor: null);
        expect(find.textContaining('採逐家對帳時，確認後才列入待匯款'), findsOneWidget);
        await _tap(tester, 'check-fill-$_vendor');
        expect(find.textContaining('本月 1 家改為逐家對帳'), findsOneWidget);
        await _enter(tester, '1200');
        expect(_key('quick-review'), findsNothing);
        await _enter(tester, '2400');
        expect(_key('quick-review'), findsOneWidget);
        await _tap(tester, 'quick-review');
        final saved = await service.load(_vendor);
        expect(saved.quickDraftCents, 240000);
        expect(saved.enabled, isFalse);
        expect(saved.done, isFalse);
        expect(saved.total, isNull);
        expect(saved.rows.single.cents, 120000);
        expect(_key('check-ok'), findsOneWidget);
        await _tap(tester, 'check-electronic');
        expect(_key('check-import'), findsOneWidget);
        expect(_key('check-ok'), findsNothing);
        await _tap(tester, 'check-quick');
        expect(find.text('2400'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await _tap(tester, 'check-paper');
        expect(_key('check-ok'), findsOneWidget);
        expect(_key('check-import'), findsNothing);
        expect((await service.load(_vendor)).revision, saved.revision);
        await _close(tester);
      });

      testWidgets('第一張紙本已存但尚無完成廠商，返回清單不誤報尚未啟用', (tester) async {
        final repo = _QuickRepo();
        final service = await _open(tester, repo, vendor: null);
        await tester.tap(find.text(_vendor));
        await tester.pumpAndSettle();
        expect(find.textContaining('本月 1 家改為逐家對帳'), findsOneWidget);
        await _tap(tester, 'check-paper');
        await tester.tap(_key('check-ok'));
        // 啟用確認窗後方有儲存動畫，此時不能 pumpAndSettle。
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 550));
        expect(find.text('啟用本月逐家對帳？'), findsOneWidget);
        await tester.tap(_key('check-confirm'));
        await tester.pumpAndSettle();
        final check = await service.load(_vendor);
        expect(check.enabled, isTrue);
        expect(check.done, isFalse);
        await _close(tester);
        await _open(tester, repo, vendor: null);
        expect(find.text('已確認 0 / 1 家'), findsOneWidget);
        expect(find.textContaining('改為逐家對帳'), findsNothing);
        expect(find.textContaining('採逐家對帳時，確認後才列入待匯款'), findsOneWidget);
        await _close(tester);
      });

      testWidgets('尚無進貨的差額不能跳到逐張核對', (tester) async {
        await _open(tester, _QuickRepo(), vendor: '新廠商');
        await _tap(tester, 'check-quick');
        await _enter(tester, '1400');
        expect(_key('quick-review'), findsNothing);
        expect(find.textContaining('本月沒有這家的進貨'), findsOneWidget);
        await _close(tester);
      });
    }

    testWidgets('390 寬請款按鈕緊接廠商名，點名稱仍進明細，切月後可帶回原頁', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      DateTime? returned;
      final member = Membership(storeId: 'quick-store', storeName: '範例店', role: Role.owner, displayName: '測試者');
      await tester.pumpWidget(AppScope(
        state: AppState(_QuickRepo()),
        child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: Builder(builder: (context) => Scaffold(body: TextButton(
            onPressed: () async {
              returned = await Navigator.of(context).push<DateTime>(MaterialPageRoute<DateTime>(
                builder: (_) => VendorCheckScreen(membership: member, month: _month, fromPayables: true),
              ));
            },
            child: const Text('開啟對帳'),
          ))),
        ),
      ));
      await tester.tap(find.text('開啟對帳'));
      await tester.pumpAndSettle();
      expect(find.textContaining('免逐筆核對'), findsNothing);
      expect(find.textContaining('點廠商名稱'), findsNothing);
      final name = tester.getRect(find.text(_vendor));
      final fill = _key('check-fill-$_vendor');
      expect(find.descendant(of: fill, matching: find.text('輸入廠商請款金額')), findsOneWidget);
      final button = tester.getRect(fill);
      expect(name.center.dy, inInclusiveRange(button.top, button.bottom));
      expect(button.left, greaterThanOrEqualTo(name.right));
      expect(button.right, lessThan(tester.getTopLeft(find.text(r'$1,200')).dx));
      expect(find.text('進貨合計'), findsOneWidget);
      await tester.tap(find.text(_vendor));
      await tester.pumpAndSettle();
      expect(_key('check-quick'), findsOneWidget);
      expect(_key('quick-amount'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(_key('check-open-$_vendor'), findsOneWidget);
      await tester.tap(find.byTooltip('上個月'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(returned, DateTime(2025, 9));
      await _close(tester);
    });

    testWidgets('320 寬長廠商名與大額進貨，請款按鈕仍在金額左側且可直接輸入', (tester) async {
      const longName = '範例生鮮食材進口貿易股份有限公司北區營業處';
      final repo = _QuickRepo(vendorName: longName)..amount = 987654321;
      await _open(tester, repo, vendor: null);
      final button = tester.getRect(_key('check-fill-$longName'));
      expect(button.right, lessThan(tester.getTopLeft(find.text(r'$987,654,321')).dx));
      await _tap(tester, 'check-fill-$longName');
      expect(_key('quick-amount'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(_key('check-fill-$longName'), findsOneWidget);
      expect(_key('check-paper'), findsNothing);
      expect(_key('quick-amount'), findsNothing);
      await _close(tester);
    });

    testWidgets('進貨都沒填廠商時，只提示先補廠商，不指向不存在的按鈕', (tester) async {
      await _open(tester, _QuickRepo(vendorName: ''), vendor: null);
      expect(find.text('1 筆進貨未填廠商'), findsOneWidget);
      expect(find.text('請先回進貨補上廠商'), findsOneWidget);
      expect(find.textContaining('點廠商名稱'), findsNothing);
      expect(find.textContaining('輸入廠商請款金額'), findsNothing);
      await _close(tester);
    });

    testWidgets('清單直接填入，拒絕無效金額，差額可返回修正，確認後可繼續下一家', (tester) async {
      final service = await _open(tester, _QuickRepo(legacy: true), vendor: null);
      await _tap(tester, 'check-fill-$_vendor');
      expect(find.text('不含上期欠款，折讓或預付款勿重複扣除。'), findsOneWidget);
      expect(find.text('只確認總額，不改進貨成本，需另行匯款。'), findsOneWidget);
      expect(find.text('草稿不影響對帳方式及待匯款。'), findsOneWidget);
      expect(find.textContaining('請勿填整組帳單'), findsNothing);
      for (final bad in ['0', '-30', '1,2', '1.25', '10000000000']) {
        await _enter(tester, bad);
        expect(tester.widget<FilledButton>(_key('quick-approve')).onPressed, isNull);
        expect(tester.widget<OutlinedButton>(_key('quick-draft')).onPressed, isNull);
      }
      await _enter(tester, '１，２５０');
      expect(find.textContaining('比進貨合計多'), findsOneWidget);
      await _tap(tester, 'quick-approve');
      expect(find.textContaining('其他已確認的廠商保留'), findsOneWidget);
      await tester.tap(find.text('回去修改'));
      await tester.pumpAndSettle();
      expect((await service.load(_vendor)).enabled, isFalse);
      await _enter(tester, '1190');
      expect(find.textContaining('比進貨合計少'), findsOneWidget);
      await _tap(tester, 'quick-approve');
      await _tap(tester, 'quick-confirm');
      final done = await service.load(_vendor);
      expect(done.done, isTrue);
      expect(done.quickCents, 119000);
      expect(done.marks, isEmpty);
      expect(done.rows.single.cents, 120000);
      expect((await service.load('另一家')).legacyConfirmed, isTrue);
      expect(_key('check-payables'), findsOneWidget);
      expect(find.text('回廠商清單'), findsOneWidget);
      await _tap(tester, 'check-another');
      expect(find.text('已確認 2 / 2 家'), findsOneWidget);
      expect(_key('check-fill-$_vendor'), findsNothing);
      expect(find.text('本期應付'), findsOneWidget);
      expect(find.text(r'$1,190'), findsOneWidget);
      // 清單會記住點廠商時的捲動位置，窄螢幕回來後須先捲回月份列。
      final previousMonth = find.byTooltip('上個月');
      await tester.ensureVisible(previousMonth);
      await tester.pumpAndSettle();
      expect(previousMonth.hitTestable(), findsOneWidget);
      await tester.tap(previousMonth);
      await tester.pumpAndSettle();
      expect(find.text('2025 年 9 月'), findsOneWidget);
      expect(_key('check-open-$_vendor'), findsNothing);
      await _close(tester);
    });

    testWidgets('已有紙本總表時可帶入差額，不把差額記成第一張的問題', (tester) async {
      final repo = _QuickRepo();
      final service = await _open(tester, repo);
      await service.save(await service.load(_vendor), 'paper', {'total': 150000, 'count': 1},
          requestId: 'paper-summary');
      await _close(tester);
      await _open(tester, repo);
      await tester.scrollUntilVisible(_key('check-gap-total'), 150,
          scrollable: find.byType(Scrollable).first);
      await _tap(tester, 'check-gap-total');
      expect(find.text('1500'), findsOneWidget);
      await _tap(tester, 'quick-approve');
      expect((await service.load(_vendor)).done, isFalse);
      await _tap(tester, 'quick-confirm');
      final after = await service.load(_vendor);
      expect(after.quickCents, 150000);
      expect(after.total, 150000);
      expect(after.rows.single.cents, 120000);
      expect(after.marks, isEmpty);
      await _close(tester);
    });

    testWidgets('帳務上的名稱與當月對帳清單不一致，回清單而不另開空帳', (tester) async {
      final repo = _QuickRepo();
      final service = await _open(tester, repo, vendor: '別名變動', fromPurchaseRow: true);
      expect(_key('check-open-$_vendor'), findsOneWidget);
      expect(_key('check-quick'), findsNothing);
      expect((await service.load('別名變動')).revision, 0);
      await _close(tester);
    });

    testWidgets('合併收款人沒有進貨，必須看見只填本家金額的提醒', (tester) async {
      final service = await _open(tester, _QuickRepo(merged: true), vendor: '合併收款行');
      await _tap(tester, 'check-quick');
      expect(find.textContaining('請勿填整組帳單'), findsOneWidget);
      expect(find.textContaining('要整組確認'), findsOneWidget);
      await _enter(tester, '1200');
      await _tap(tester, 'quick-approve');
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('請勿填整組帳單')),
          findsOneWidget);
      await tester.tap(find.text('回去修改'));
      await tester.pumpAndSettle();
      expect((await service.load('合併收款行')).revision, 0);
      await _close(tester);
    });

    testWidgets('店長只能暫存，草稿及清除都不切換整月，不小心按返回可留下', (tester) async {
      final service = await _open(tester, _QuickRepo(), role: Role.manager);
      await _tap(tester, 'check-quick');
      expect(_key('quick-approve'), findsNothing);
      await _enter(tester, '1200');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unsaved-stay')));
      await tester.pumpAndSettle();
      await _tap(tester, 'quick-draft');
      final draft = await service.load(_vendor);
      expect(draft.enabled, isFalse);
      expect(draft.quickDraftCents, 120000);
      expect(draft.done, isFalse);
      await _tap(tester, 'check-quick');
      expect(find.text('1200'), findsOneWidget);
      await _tap(tester, 'quick-clear');
      await _tap(tester, 'quick-confirm');
      final cleared = await service.load(_vendor);
      expect(cleared.enabled, isFalse);
      expect(cleared.quickDraftCents, isNull);
      await _close(tester);
    });

    testWidgets('沒有進貨時再次確認，重開保留同一份應付總額草稿', (tester) async {
      const other = '新廠商範例';
      final service = await _open(tester, _QuickRepo(), vendor: other);
      await _tap(tester, 'check-quick');
      await _enter(tester, '307');
      await _tap(tester, 'quick-approve');
      expect(find.textContaining('本月沒有這家的進貨'), findsWidgets);
      expect((await service.load(other)).done, isFalse);
      await _tap(tester, 'quick-confirm');
      final done = await service.load(other);
      expect(done.quickCents, 30700);
      expect(done.rows, isEmpty);
      await _tap(tester, 'check-reopen');
      await _tap(tester, 'check-confirm');
      final reopened = await service.load(other);
      expect(reopened.quickCents, isNull);
      expect(reopened.quickDraftCents, 30700);
      expect(reopened.done, isFalse);
      await _close(tester);
    });
  });
}
