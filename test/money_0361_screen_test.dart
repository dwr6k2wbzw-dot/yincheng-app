// 第 2 批「錢的數字」的畫面（ops 0361，測試報告 2026-12-23）：從收銀機拿的錢、應有現金怎麼算、未稅不把營業稅扣兩次、
// 點單收刷卡但收款方式沒有「刷卡」的提醒。數字都是測試用的假資料。
// 要用瀏覽器、公版的建置參數跑：
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/money_0361_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/data/sales_tax.dart';
import 'package:yincheng_ops/screens/dashboard_screen.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/revenue_lines_screen.dart';
import 'package:yincheng_ops/screens/revenue_screen.dart';
import 'package:yincheng_ops/services/clock.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/common.dart' show SelectChip;

const _store = 'demo-new';
final _owner = Membership(storeId: _store, storeName: '測試店', role: Role.owner, displayName: '示範');

class _Repo extends DemoRepository {
  /// 存進貨時帶的「這筆錢從哪裡來」（null＝沒帶）
  final sent = <CashFrom?>[];

  /// 資料庫還沒更新到 ops 0361
  bool oldDatabase = false;

  /// 資料庫只到 0361：只有收銀機，沒有零用金、員工先墊
  bool drawerOnly = false;
  @override
  bool get cashSourcesReady => !drawerOnly;

  @override
  Future<CashSource?> purchaseCashSource(String? purchaseId) async => oldDatabase ? null : await super.purchaseCashSource(purchaseId);

  @override
  Future<String> savePurchaseWithItems(
      {String? purchaseId, required NewPurchase purchase, List<PurchaseItem>? items, bool negate = false, String? expectedUpdatedAt, CashSource? cash}) {
    sent.add(cash?.from);
    return super.savePurchaseWithItems(
        purchaseId: purchaseId, purchase: purchase, items: items, negate: negate, expectedUpdatedAt: expectedUpdatedAt, cash: cash);
  }

  /// 點單早就有收刷卡、收款方式卻沒有「刷卡」的店（這一版之前開好的）
  bool oldCardStore = false;

  @override
  Future<PosMenu> posMenu(String storeId) async {
    final m = await super.posMenu(storeId);
    return oldCardStore
        ? m.copyWith(settings: const PosSettings(enabled: true, payMethods: ['cash', 'mobile', 'card']))
        : m;
  }
}

Future<void> _settle(WidgetTester tester, [int times = 6]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 400));
  }
}

/// 剛開好的店，打開 [screen]（畫面很高，不用捲）
Future<_Repo> _open(WidgetTester tester, String kind, Widget screen, {Future<void> Function(_Repo repo)? before}) async {
  SharedPreferences.setMockInitialValues({});
  await initializeDateFormatting('zh_TW');
  // 測試字型比內建中文字型高一點，小格子會多 1～3px，跟這裡要看的無關
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return;
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = const Size(500, 5000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = _Repo();
  await tester.runAsync(() async {
    await repo.signIn('new@demo', 'demo');
    await repo.signupCreateStore('測試店', '示範', kind: kind);
    await before?.call(repo);
  });
  await tester.pumpWidget(AppScope(
      state: AppState(repo)
        ..current = _owner
        ..rolesConfirmed = true,
      child: MaterialApp(theme: buildTheme(StorePalette.gold), home: screen)));
  await _settle(tester);
  return repo;
}

/// 關掉畫面、把提示訊息這類計時器跑完
Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

String _id(RevenueLineSet s, String name) => s.all.firstWhere((l) => l.name == name).id;

void main() {
  group('公版', () {
    testWidgets('資料庫只到 0361：照舊只問是不是從收銀機拿的，預設打勾；月結的沒有這一格', (tester) async {
      await _open(tester, 'bar', PurchaseFormScreen(membership: _owner), before: (repo) async => repo.drawerOnly = true);
      final box = find.byKey(const Key('from-drawer'));
      Finder pay(String t) => find.descendant(of: find.byType(SegmentedButton<String>).first, matching: find.text(t));
      expect(box, findsNothing);
      await tester.tap(pay('現金'));
      await _settle(tester, 2);
      expect(tester.widget<CheckboxListTile>(box).value, isTrue);
      expect(find.text('從收銀機拿的錢'), findsOneWidget);
      await tester.tap(box);
      await _settle(tester, 2);
      expect(tester.widget<CheckboxListTile>(box).value, isFalse);
      await tester.tap(pay('月結廠商'));
      await _settle(tester, 2);
      expect(box, findsNothing);
      await _close(tester);
    });

    testWidgets('修改進貨：來源跟進貨一次存；改成月結就拿掉（Codex P1）', (tester) async {
      final day = DateTime(2026, 4, 3);
      final repo = await _open(tester, 'bar', const Scaffold(body: Text('首頁')));
      late String id;
      late Purchase row;
      Future<void> read() async => row = (await repo.monthPurchases(_store, day)).firstWhere((p) => p.id == id);
      await tester.runAsync(() async {
        final cat = (await repo.costCategories()).firstWhere((c) => c.storeId == _store && c.selectable).code;
        id = await repo.savePurchaseWithItems(
            purchase: NewPurchase(
                storeId: _store, purchaseDate: day, categoryCode: cat, vendorName: '測試菜行', amount: 1500, paidBy: 'petty_cash',
                clientRequestId: 'edit', noReceipt: true));
        await read();
      });
      Future<void> edit(Future<void> Function() change) async {
        tester
            .state<NavigatorState>(find.byType(Navigator).first)
            .push(MaterialPageRoute<void>(builder: (_) => PurchaseFormScreen(membership: _owner, editing: row)))
            .ignore();
        await _settle(tester);
        await change();
        await _settle(tester, 2);
        await tester.tap(find.byKey(const Key('purchase-save')));
        await _settle(tester);
        expect(find.text('首頁'), findsOneWidget, reason: '存好回到前一頁');
        await tester.runAsync(read);
      }

      final box = find.byKey(const Key('cash-source')), drawer = find.byKey(const Key('cash-drawer'));
      Future<CashFrom> from() async => (await tester.runAsync(() => repo.purchaseCashSource(id)))!.from;
      bool on(String key) => tester.widget<SelectChip>(find.byKey(Key('cash-$key'))).selected;
      repo.sent.clear();
      await edit(() async {
        expect((on('other'), on('drawer')), (true, false), reason: '原本沒選，照原本的');
        await tester.tap(drawer);
      });
      expect(repo.sent, [CashFrom.drawer]);
      expect(await from(), CashFrom.drawer);
      await edit(() async {
        expect(on('drawer'), isTrue);
        await tester.tap(find.descendant(of: find.byType(SegmentedButton<String>).first, matching: find.text('月結廠商')));
      });
      expect(repo.sent, [CashFrom.drawer, CashFrom.other]);
      expect(row.paidBy, 'vendor');
      expect(await from(), CashFrom.other);
      // 資料庫還沒更新：沒有這一格，現金進貨照原本的存（Codex P1）
      repo.oldDatabase = true;
      await edit(() async {
        await tester.tap(find.descendant(of: find.byType(SegmentedButton<String>).first, matching: find.text('現金')));
        await _settle(tester, 2);
        expect(box, findsNothing);
      });
      expect(repo.sent, [CashFrom.drawer, CashFrom.other, null]);
      expect(row.paidBy, 'petty_cash');
      await _close(tester);
    });

    testWidgets('打烊點現金：應有現金扣掉從收銀機付的貨款，寫出怎麼算的', (tester) async {
      final day = DateTime(2026, 4, 3);
      late RevenueEntry saved;
      final set = <RevenueLineSet>[];
      await _open(tester, 'bar', const SizedBox(), before: (repo) async {
        final s = await repo.revenueLines(_store);
        set.add(s);
        await repo.saveRevenueEntry(
            _store, RevenueEntry.withLines(bizDate: day, set: s, lines: {_id(s, '現金'): 5600, _id(s, '酒水'): 5600}));
        saved = (await repo.revenueEntryFor(_store, day))!;
        final cat = (await repo.costCategories()).firstWhere((c) => c.selectable).code;
        await repo.savePurchaseWithItems(
            purchase: NewPurchase(
                storeId: _store, purchaseDate: day, categoryCode: cat, vendorName: '測試菜行', amount: 1500, paidBy: 'petty_cash',
                clientRequestId: 'r1', noReceipt: true),
            cash: const CashSource(CashFrom.drawer));
      }).then((repo) async {
        await tester.pumpWidget(AppScope(
            state: AppState(repo)
        ..current = _owner
        ..rolesConfirmed = true,
            child: MaterialApp(
                theme: buildTheme(StorePalette.gold),
                home: RevenueFormScreen(membership: _owner, entry: saved, closing: true))));
        await _settle(tester);
      });
      expect(find.text(r'應有現金 $4,100＝現金 $5,600 − 現金進貨 $1,500（1 筆）'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('cash-counted')), '4100');
      await _settle(tester, 2);
      expect(find.text('現金對得上'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('本月損益切「未稅」：帳務記的營業稅不再扣一次，寫出來', (tester) async {
      final month = taipeiMonth();
      await _open(tester, 'bar', Scaffold(body: DashboardScreen(membership: _owner)), before: (repo) async {
        final s = await repo.revenueLines(_store);
        await repo.saveRevenueEntry(
            _store, RevenueEntry.withLines(bizDate: month, set: s, lines: {_id(s, '現金'): 105000, _id(s, '酒水'): 105000}));
        await repo.saveSalesTaxMode(_store, SalesTaxMode.general);
        await repo.saveExpenseItem(
            _store, month, ExpenseItem(id: '', name: '營業稅', category: 'misc', amount: 3000, breakevenKind: 'sales_tax'),
            isNew: true);
      });
      expect(find.byKey(const Key('pl-tax-paid')), findsNothing, reason: '含稅：稅當支出扣一次');
      await tester.tap(find.text('未稅'));
      await _settle(tester, 2);
      expect(find.text(r'已繳營業稅 $3,000（未稅不算）'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('點單收刷卡、收款方式沒有「刷卡」：提醒錢記在哪，按一下加一格', (tester) async {
      final repo = await _open(tester, 'drink', RevenueLinesScreen(membership: _owner),
          before: (repo) async => repo.oldCardStore = true);
      final hint = find.byKey(const Key('card-line-missing'));
      expect(hint, findsOneWidget);
      expect(find.descendant(of: hint, matching: find.textContaining('記在「行動支付」')), findsOneWidget);
      await tester.tap(find.byKey(const Key('card-line-add')));
      await _settle(tester);
      expect(hint, findsNothing);
      late List<String> pay;
      await tester.runAsync(() async {
        pay = [for (final l in (await repo.revenueLines(_store)).pay) if (l.active) l.name];
      });
      expect(pay.indexOf('刷卡'), pay.indexOf('行動支付') + 1);
      await _close(tester);
    });
  }, skip: AppConfig.selfSignup ? false : '要加 --dart-define=SELF_SIGNUP=true');
}
