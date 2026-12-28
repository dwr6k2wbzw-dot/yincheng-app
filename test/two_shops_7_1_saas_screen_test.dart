// 第 7 批之 1 只在公版的畫面（ops 0370，測試報告 2026-12-23）：各自的手續費率（A-19）、每月結到幾號（C-20）、
// 客人先付的訂金（C-26）；會計（有帳務、沒進貨）看到什麼（A-12、A-14）；姊妹店從哪裡進去都有（B-21）。
// 人名、金額都是示範資料（虛構）。
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/two_shops_7_1_saas_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/member_perms.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart' show GuestDeposit;
import 'package:yincheng_ops/screens/booking_page_screen.dart';
import 'package:yincheng_ops/screens/export_center_screen.dart';
import 'package:yincheng_ops/screens/guest_deposits_screen.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/revenue_lines_screen.dart';
import 'package:yincheng_ops/screens/revenue_screen.dart';
import 'package:yincheng_ops/screens/store_ledger_screen.dart';
import 'package:yincheng_ops/screens/vendor_contacts_screen.dart';
import 'package:yincheng_ops/theme.dart';

const _name = '示範酒吧';
Membership _member(Role role, {Map<String, bool> perms = const {}, String storeId = 'yc', String name = _name}) =>
    Membership(storeId: storeId, storeName: name, role: role, displayName: '示範', perms: perms);

/// 示範版的老闆只有一家店：這裡換成要測的身分、多一家店
class _Repo extends DemoRepository {
  _Repo([this.members]);
  final List<Membership>? members;
  @override
  Future<List<Membership>> myMemberships() async => members ?? await super.myMemberships();
}

/// 放點單、不放訂位的店
class _PosRepo extends _Repo {
  _PosRepo([super.members]);
  @override
  Future<String> storeOrderMode(String storeId) async => 'pos';
}

Future<void> _settle(WidgetTester tester, [int times = 6]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<_Repo> _open(WidgetTester tester, Widget home, {_Repo? use, Future<void> Function(_Repo r)? before}) async {
  SharedPreferences.setMockInitialValues({});
  await initializeDateFormatting('zh_TW');
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比內建中文字型高一點
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = const Size(500, 7000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = use ?? _Repo();
  await tester.runAsync(() async {
    await repo.signIn('owner@demo', 'demo');
    await before?.call(repo);
  });
  final state = AppState(repo);
  await tester.runAsync(state.loadMemberships);
  await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(StorePalette.gold), home: home)));
  await _settle(tester);
  return repo;
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await _settle(tester);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

void main() {
  if (!AppConfig.selfSignup) return;
  final today = bizToday();

  group('客人先付的訂金', () {
    testWidgets('記一筆：沒填金額不給存；客人來過了改成「用掉了」', (tester) async {
      final repo = await _open(tester, GuestDepositsScreen(membership: _member(Role.owner)));
      await _tap(tester, find.byKey(const Key('deposit-add')));
      await tester.enterText(find.byKey(const Key('deposit-name')), '尾牙 林先生');
      await _tap(tester, find.byKey(const Key('deposit-save')));
      expect(find.byKey(const Key('deposit-save')), findsOneWidget, reason: '沒填金額，還在這一頁');
      // 填到一半按 ✕：先問，留下來的還在（Codex P1）
      await _tap(tester, find.byKey(const Key('sheet-close')));
      expect(find.text('還沒儲存，要離開嗎？'), findsOneWidget);
      await _tap(tester, find.text('留下來'));
      expect(find.text('尾牙 林先生'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('deposit-amount')), '6000');
      await _tap(tester, find.byKey(const Key('deposit-save')));
      Future<GuestDeposit> mine() async =>
          (await tester.runAsync(() => repo.guestDeposits('yc')))!.firstWhere((d) => d.customer == '尾牙 林先生');
      final d = await mine();
      expect((d.amount, d.status, d.receivedOn), (6000.0, 'held', today));
      expect(find.textContaining('尾牙 林先生'), findsWidgets);
      expect(find.byKey(Key('deposit-use-${d.id}')), findsNothing, reason: '沒寫哪天來，不會催');
      await _tap(tester, find.byKey(Key('deposit-${d.id}')));
      await _tap(tester, find.byKey(const Key('sheet-close')));
      expect(find.byKey(const Key('deposit-save')), findsNothing, reason: '沒改過就直接關');
      await _tap(tester, find.byKey(Key('deposit-${d.id}')));
      await _tap(tester, find.byKey(const Key('deposit-status-applied')));
      await _tap(tester, find.byKey(const Key('deposit-save')));
      final used = await mine();
      expect((used.status, used.settledOn), ('applied', today));
      await _close(tester);
    });

    testWidgets('那天登記營收：表單提醒今天有誰的訂金', (tester) async {
      final repo = await _open(tester, Scaffold(body: RevenueScreen(membership: _member(Role.owner))), before: (r) async {
        for (final d in (await r.guestDeposits('yc'))!) {
          await r.deleteGuestDeposit(d);
        }
        await r.saveGuestDeposit('yc', GuestDeposit(receivedOn: today, eventOn: today, customer: '王小姐', amount: 3000, method: 'cash'));
      });
      expect(find.byKey(const Key('revenue-deposits')), findsOneWidget);
      await _tap(tester, find.byType(FloatingActionButton));
      expect(find.byKey(const Key('deposit-due')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('deposit-due')), matching: find.textContaining('王小姐')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('deposit-due')), matching: find.textContaining('3,000')), findsOneWidget);
      // 看清單：今天來的那一筆直接按「用掉了」
      await _tap(tester, find.byKey(const Key('deposit-due-open')));
      final id = (await tester.runAsync(() => repo.guestDeposits('yc')))!.single.id;
      await _tap(tester, find.byKey(Key('deposit-use-$id')));
      expect((await tester.runAsync(() => repo.guestDeposits('yc')))!.single.status, 'applied');
      expect(find.byKey(Key('deposit-use-$id')), findsNothing);
      await _close(tester);
    });
  });

  testWidgets('行動支付填自己的手續費率：存得住，共用的那一格說明沒填的才用它', (tester) async {
    final repo = await _open(tester, RevenueLinesScreen(membership: _member(Role.owner)));
    await _tap(tester, find.text('行動支付').first);
    await tester.enterText(find.byKey(const Key('line-fee')), '2.31');
    await _tap(tester, find.byKey(const Key('line-save')));
    final l = (await tester.runAsync(() => repo.revenueLines('yc')))!.pay.firstWhere((x) => x.name == '行動支付');
    expect(l.feeRate, 2.31);
    expect(find.textContaining('沒填自己費率'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('廠商寫每月 25 號結帳：多一個開關，打開就記結到 25 號；改到一半按返回先問', (tester) async {
    const v = VendorContact(kind: 'monthly', name: '結帳日測試酒商', closeSupported: true);
    final repo = await _open(tester, VendorContactsScreen(membership: _member(Role.owner)), before: (r) => r.saveVendorContact('yc', v));
    await _tap(tester, find.textContaining(v.name));
    expect(find.text('修改廠商'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '結帳日（選填）'), '每月 25 號');
    await _settle(tester);
    expect(find.text('26 號以後的貨，算下個月的帳'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('vendor-next-bill')));
    expect(find.byKey(const Key('vendor-next-bill-from')), findsOneWidget);
    await tester.pageBack();
    await _settle(tester);
    expect(find.text('還沒儲存，要離開嗎？'), findsOneWidget);
    await _tap(tester, find.text('留下來'));
    await _tap(tester, find.widgetWithText(FilledButton, '儲存'));
    final now = (await tester.runAsync(() => repo.vendorContacts('yc')))!.firstWhere((x) => x.name == v.name);
    expect((now.closeDay, now.closeFrom), (25, bizMonth()));

    // 打開之後別支手機改過：不蓋掉、講清楚，關掉重新打開（Codex P1）
    await _tap(tester, find.textContaining(v.name));
    await tester.enterText(find.widgetWithText(TextField, '備註'), '週五送');
    await tester.runAsync(() => repo.saveVendorContact('yc', VendorContact(
        id: now.id, updatedAt: now.updatedAt, kind: now.kind, name: now.name, billingDay: '每月 20 號', closeDay: 20, closeFrom: now.closeFrom, closeSupported: true)));
    await _tap(tester, find.widgetWithText(FilledButton, '儲存'));
    expect(find.byKey(const Key('stale-write')), findsOneWidget);
    await _tap(tester, find.byKey(const Key('stale-write-reload')));
    expect(find.text('修改廠商'), findsNothing);
    final kept = (await tester.runAsync(() => repo.vendorContacts('yc')))!.firstWhere((x) => x.name == v.name);
    expect((kept.closeDay, kept.note), (20, ''));
    await _close(tester);
  });

  testWidgets('會計（有帳務、沒開進貨）：不放月結廠商和年度報表；匯出只列看得到的', (tester) async {
    final m = _member(Role.staff, perms: const {'accounts': true, 'revenue': true, 'purchases': false});
    await _open(tester, Scaffold(body: StoreLedgerScreen(membership: m.inArea('accounts')!)), use: _Repo([m]));
    expect(find.textContaining('待匯款'), findsWidgets);
    expect(find.text('月結廠商'), findsNothing);
    expect(find.byKey(const Key('ledger-report')), findsNothing, reason: '看不到進貨，淨利會少扣進貨');
    await _close(tester);

    await _open(tester, ExportCenterScreen(membership: m), use: _Repo([m]));
    expect(find.textContaining('每日營收'), findsWidgets);
    expect(find.textContaining('進貨明細'), findsNothing);
    expect(find.textContaining('員工名冊'), findsNothing);
    await _close(tester);
  });

  testWidgets('點單的店：看得到全部營收的人才能匯出點單（ops 0382 資料庫也擋，不然匯出來只有兩天的單）', (tester) async {
    for (final (perms, shown) in [(const <String, bool>{}, true), (const {'revenue': false, 'accounts': false}, false)]) {
      final m = _member(Role.manager, perms: perms);
      await _open(tester, ExportCenterScreen(membership: m), use: _PosRepo([m]));
      await tester.runAsync(AppScope.of(tester.element(find.byType(ExportCenterScreen))).loadOrderMode);
      await _settle(tester);
      expect(find.text('點單'), shown ? findsOneWidget : findsNothing, reason: '$perms');
      expect(find.text('全部訂位'), findsNothing);
      expect(find.text('班表'), findsOneWidget, reason: '別的匯出照舊');
      await _close(tester);
    }
  });

  testWidgets('兼職被打開帳務、營收、進貨：匯出一樣看得到這兩樣（Codex P2）', (tester) async {
    final m = _member(Role.parttime, perms: const {'accounts': true, 'revenue': true, 'purchases': true});
    await _open(tester, ExportCenterScreen(membership: m), use: _Repo([m]));
    expect(find.textContaining('每日營收'), findsWidgets);
    expect(find.textContaining('進貨明細'), findsWidgets);
    expect(find.textContaining('員工名冊'), findsNothing);
    await _close(tester);
  });

  testWidgets('廠商結到 25 號：核對頁補進貨，日期先放那一期的最後一天，不會跑到下一期（Codex P2）', (tester) async {
    final m = DateTime(today.year, today.month - 2), from = DateTime(m.year, m.month - 1, 26), to = DateTime(m.year, m.month, 25);
    await _open(
        tester,
        PurchaseFormScreen(
            membership: _member(Role.owner), forVendor: ('結帳日測試酒商', m), vendorBillFrom: from, vendorBillTo: to));
    expect(find.text('${to.year}/${to.month}/25'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('有兩家店：訂位頁的樣子從哪裡進去都看得到姊妹店', (tester) async {
    final two = [_member(Role.owner), _member(Role.owner, storeId: 'xc', name: '示範二店')];
    final repo = _Repo(two);
    final s = (await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'demo');
      return repo.reservationSettings('yc');
    }))!;
    await _open(tester, BookingPageScreen(membership: two.first, settings: s), use: repo); // 沒有給可以選的店
    expect(find.text('姊妹店'), findsOneWidget);
    await _close(tester);
  });
}
