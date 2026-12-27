// 第 6 批「做帳」公版的畫面（ops 0366，測試報告 2026-12-23）：現金進貨的錢從哪裡來、員工代墊、零用金（C-24），
// 支出的進項發票（C-23），營業稅兩個月一期（C-25），匯出多的幾種和全部打包（C-14、C-33）。數字都是示範資料。
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/books_saas_screen_test.dart
@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart' show Excel;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/books_period.dart';
import 'package:yincheng_ops/data/cash_source.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/sales_tax.dart';
import 'package:yincheng_ops/data/tax_period_load.dart';
import 'package:yincheng_ops/screens/dashboard_screen.dart';
import 'package:yincheng_ops/screens/export_center_screen.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/store_ledger_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/common.dart';

import 'expense_salary_browser.dart';

/// 匯出的檔案（頁面上的 ycSaveFile 換成記下來）
final files = <(String, Uint8List)>[];
void _catchFiles() {
  files.clear();
  JSPromise<JSString> save(JSUint8Array bytes, JSString name, JSString mime) {
    files.add((name.toDart, bytes.toDart));
    return Future<JSString>.value('downloaded'.toJS).toJS;
  }

  globalContext['ycSaveFile'] = save.toJS;
}

const _store = 'yc', _name = '示範酒吧';
Membership _member(Role role) => Membership(storeId: _store, storeName: _name, role: role, displayName: '示範');

Future<void> _settle(WidgetTester tester, [int times = 6]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await _settle(tester);
}

String? _text(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(Key(key))).data;

/// 第一次放錢：其實記下來了，但回應途中斷線
class _LostReply extends DemoRepository {
  final requests = <String>[];
  @override
  Future<void> addPettyCash(String storeId, String requestId, DateTime day, double amount, {bool fromDrawer = false, String? note}) async {
    requests.add(requestId);
    await super.addPettyCash(storeId, requestId, day, amount, fromDrawer: fromDrawer, note: note);
    if (requests.length == 1) throw Exception('ClientException: Failed to fetch');
  }
}

/// 範例酒吧（一打開就有員工代墊、零用金）
Future<DemoRepository> _open(WidgetTester tester, Widget Function(Membership m) screen,
    {Role role = Role.owner, Future<void> Function(DemoRepository repo)? before, DemoRepository? use}) async {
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
  final repo = use ?? DemoRepository();
  await tester.runAsync(() async {
    await repo.signIn(role == Role.owner ? 'owner@demo' : 'manager@demo', 'demo');
    await before?.call(repo);
  });
  final state = AppState(repo);
  await tester.runAsync(state.loadMemberships);
  await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(StorePalette.gold), home: screen(_member(role)))));
  await _settle(tester);
  return repo;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

void main() {
  if (AppConfig.selfSignup) registerExpenseSalaryBrowserTests();
  group('公版', () {
    testWidgets('現金進貨選「員工先墊」：沒選是誰不給存；存了記得是誰', (tester) async {
      final repo = await _open(tester, (_) => const Scaffold(body: Text('首頁')));
      late Purchase row;
      await tester.runAsync(() async {
        final cat = (await repo.costCategories()).firstWhere((c) => c.selectable && c.belongsTo(_store, _name)).code;
        final id = await repo.savePurchaseWithItems(
            purchase: NewPurchase(
                storeId: _store, purchaseDate: bizToday(), categoryCode: cat, vendorName: '測試菜行', amount: 480, paidBy: 'petty_cash', clientRequestId: 'c1', noReceipt: true));
        row = (await repo.monthPurchases(_store, bizMonth())).firstWhere((p) => p.id == id);
      });
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(MaterialPageRoute<void>(builder: (_) => PurchaseFormScreen(membership: _member(Role.owner), editing: row)))
          .ignore();
      await _settle(tester);
      for (final f in CashFrom.values) {
        expect(find.byKey(Key('cash-${f.key}')), findsOneWidget);
      }
      await _tap(tester, 'cash-staff');
      await _tap(tester, 'purchase-save');
      expect(find.text('首頁'), findsNothing, reason: '沒選是誰：留在表單');
      expect(_text(tester, 'cash-hint'), contains('哪一位'));
      await _tap(tester, 'cash-person-f1');
      await _tap(tester, 'purchase-save');
      expect(find.text('首頁'), findsOneWidget);
      final saved = await tester.runAsync(() => repo.purchaseCashSource(row.id));
      expect((saved!.from, saved.person), (CashFrom.staff, '小安'));
      await _close(tester);
    });

    testWidgets('帳務：員工代墊還了（從收銀機拿），那天的應有現金跟著扣；按錯改得回來', (tester) async {
      final repo = await _open(tester, (m) => Scaffold(body: StoreLedgerScreen(membership: m)));
      final List<StaffAdvance>? advances = await tester.runAsync(() async => (await repo.staffAdvances(_store))!);
      final open = advancesOpen(advances!).single;
      expect(find.text('還沒還：小安 ${ntd(open.total)}'), findsOneWidget);
      await _tap(tester, 'ledger-advances');
      await _tap(tester, 'advance-repay-f1');
      await _tap(tester, 'repay-go');
      expect(find.byKey(const Key('advances-empty')), findsOneWidget);
      expect(find.textContaining('從收銀機拿'), findsOneWidget);
      expect(repo.drawerOn(_store, bizToday())!.parts.singleWhere((p) => p.what == 'repay').amount, open.total);
      await _tap(tester, 'advance-${open.rows.single.purchaseId}');
      await _tap(tester, 'advance-reopen-go');
      expect(find.byKey(const Key('advance-repay-f1')), findsOneWidget);
      expect(repo.drawerOn(_store, bizToday()), isNull);
      await _close(tester);
    });

    testWidgets('零用金：放錢進去、數一數，差多少記下來', (tester) async {
      final repo = await _open(tester, (m) => Scaffold(body: StoreLedgerScreen(membership: m)));
      Future<double> balance() async => (await tester.runAsync(() => repo.pettyCash(_store)))!.balance;
      final start = await balance();
      await _tap(tester, 'ledger-petty');
      expect(_text(tester, 'petty-balance'), ntd(start));
      await _tap(tester, 'petty-add');
      await tester.enterText(find.byKey(const Key('petty-amount')), '1000');
      await _tap(tester, 'petty-save');
      expect(_text(tester, 'petty-balance'), ntd(start + 1000));
      await _tap(tester, 'petty-count');
      await tester.enterText(find.byKey(const Key('petty-counted')), '${(start + 950).round()}');
      await _settle(tester, 2);
      expect(_text(tester, 'petty-diff'), contains(r'$50'));
      await _tap(tester, 'petty-count-save');
      expect(await balance(), start + 950);
      expect(_text(tester, 'petty-balance'), ntd(start + 950));
      await _close(tester);
    });

    testWidgets('零用金：存到一半斷線，再按一次不會記兩次；改了內容才算新的一筆（Codex P2）', (tester) async {
      final repo = _LostReply();
      await _open(tester, (m) => Scaffold(body: StoreLedgerScreen(membership: m)), use: repo);
      Future<double> balance() async => (await tester.runAsync(() => repo.pettyCash(_store)))!.balance;
      final start = await balance();
      await _tap(tester, 'ledger-petty');
      await _tap(tester, 'petty-add');
      expect(find.byKey(const Key('petty-again')), findsNothing);
      await tester.enterText(find.byKey(const Key('petty-amount')), '1000');
      await _tap(tester, 'petty-save');
      await _tap(tester, 'petty-add');
      expect(find.byKey(const Key('petty-again')), findsOneWidget);
      await _tap(tester, 'petty-save'); // 內容帶回來了，直接再按一次
      expect(repo.requests, [repo.requests.first, repo.requests.first]);
      expect(await balance(), start + 1000);
      await _tap(tester, 'petty-add');
      expect(find.byKey(const Key('petty-again')), findsNothing);
      await tester.enterText(find.byKey(const Key('petty-amount')), '200');
      await _tap(tester, 'petty-save');
      expect(repo.requests.toSet().length, 2);
      expect(await balance(), start + 1200);
      await _close(tester);
    });

    testWidgets('支出：一般營業人才有「有進項發票」，勾了記在那一筆', (tester) async {
      final month = bizMonth();
      Future<DemoRepository> form(SalesTaxMode? mode) async {
        final repo = await _open(tester, (m) => Scaffold(body: SingleChildScrollView(child: DashboardScreen(membership: m, expensesMonth: month))),
            before: (repo) => repo.saveSalesTaxMode(_store, mode));
        await tester.tap(find.text('新增').first);
        await _settle(tester);
        return repo;
      }

      await form(null);
      expect(find.byKey(const Key('expense-invoice')), findsNothing);
      await _close(tester);
      final repo = await form(SalesTaxMode.general);
      await tester.enterText(find.widgetWithText(TextField, '項目（例：勞保、電費、營業稅）'), '修冷氣');
      await tester.enterText(find.widgetWithText(TextField, '金額'), '3150');
      await _settle(tester, 2);
      await _tap(tester, 'expense-invoice');
      await tester.tap(find.widgetWithText(FilledButton, '儲存'));
      await _settle(tester);
      final saved = (await tester.runAsync(() => repo.expenseItems(_store, month)))!.singleWhere((e) => e.name == '修冷氣');
      expect((saved.amount, saved.inputInvoice), (3150.0, true));
      await _close(tester);
    });

    testWidgets('營業稅一期：帳務 → 年度報表多一頁；大約要繳多少、沒勾發票的列得出來、匯得出去', (tester) async {
      _catchFiles();
      final repo = await _open(tester, (m) => Scaffold(body: StoreLedgerScreen(membership: m)),
          before: (repo) => repo.saveSalesTaxMode(_store, SalesTaxMode.general));
      expect(find.text('全年、半年、一季的損益，還有營業稅'), findsOneWidget);
      await _tap(tester, 'ledger-report');
      await _tap(tester, 'report-tax');
      final p = TaxPeriod.current(bizToday());
      final d = (await tester.runAsync(() => loadTaxPeriod(repo, _store, _name, p)))!;
      expect(_text(tester, 'report-tax-due'), ntd(d.totals.carry > 0 ? d.totals.carry : d.totals.due));
      expect(find.text('進項稅額（${d.inputs.length} 筆有發票）'), findsOneWidget);
      expect(find.text('${d.unticked.length} 筆進貨沒勾「有進項發票」'), findsOneWidget);
      await _tap(tester, 'report-export');
      expect(files.single.$1, taxXlsxNameFor(p));
      final x = Excel.decodeBytes(files.single.$2);
      expect(x.tables.keys, containsAll(['這一期', '進項明細', '每日營收', '沒勾進項發票的進貨']));
      expect(x['進項明細'].maxRows, d.inputs.length + 2, reason: '欄名、每一筆、合計');
      await _close(tester);
    });

    testWidgets('匯出資料：進貨有每月合計、帳務有四頁、全部打包每一種都在；營業稅只有一般營業人有', (tester) async {
      _catchFiles();
      await _open(tester, (m) => ExportCenterScreen(membership: m));
      expect(find.text('營業稅'), findsNothing);
      await tester.tap(find.text('進貨明細'));
      await _settle(tester);
      expect(Excel.decodeBytes(files.removeLast().$2).tables.keys, ['進貨', '每月合計']);
      await tester.tap(find.text('支出、待匯款、廠商資料'));
      await _settle(tester, 12);
      expect(Excel.decodeBytes(files.removeLast().$2).tables.keys, ['支出', '待匯款', '廠商資料', '零用金']);
      await _tap(tester, 'export-all');
      await _settle(tester, 20);
      final zip = ZipDecoder().decodeBytes(files.single.$2);
      final names = [for (final f in zip) f.name];
      for (final head in ['每日營收', '進貨明細', '帳務', '${_name}_損益表', '班表']) {
        expect(names.where((n) => n.contains(head)), hasLength(1), reason: '$head：$names');
      }
      final readme = utf8.decode(zip.firstWhere((f) => f.name == '說明.txt').content as List<int>);
      expect(readme, isNot(contains('讀取失敗')));
      expect(readme, contains('以前年度的損益表、營業稅資料：帳務 → 年度報表'));
      await _close(tester);
    });

    testWidgets('店長的匯出：只有廠商資料，沒有支出、待匯款、損益表', (tester) async {
      _catchFiles();
      await _open(tester, (m) => ExportCenterScreen(membership: m), role: Role.manager);
      expect(find.text('損益表'), findsNothing);
      expect(find.text('支出、待匯款、廠商資料'), findsNothing);
      await tester.tap(find.text('廠商資料'));
      await _settle(tester);
      expect(Excel.decodeBytes(files.single.$2).tables.keys, isNot(contains('支出')));
      expect(Excel.decodeBytes(files.single.$2).tables.keys, contains('廠商資料'));
      await _close(tester);
    });
  }, skip: AppConfig.selfSignup ? false : '要加 --dart-define=SELF_SIGNUP=true');
}

String taxXlsxNameFor(TaxPeriod p) => '${_name}_營業稅_${p.fileLabel}.xlsx';
