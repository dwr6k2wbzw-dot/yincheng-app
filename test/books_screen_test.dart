// 第 6 批「做帳」兩家店、公版都有的畫面（ops 0366，測試報告 2026-12-23）：一個月做完鎖起來、解鎖（C-15），
// 年度報表和匯出（C-25），補拍單據（C-27）。數字都是示範資料。
//   flutter test --platform chrome test/books_screen_test.dart
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:excel/excel.dart' show Excel;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/books_period.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/month_books.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/screens/books_report_screen.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/store_ledger_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/common.dart';
import 'package:yincheng_ops/widgets/month_lock_bar.dart';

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

class _Repo extends DemoRepository {
  final photos = <String>[];
  @override
  Future<void> addPurchasePhoto(String storeId, String purchaseId, Uint8List jpeg, {bool slipDraft = false}) async {
    photos.add(purchaseId);
    await super.addPurchasePhoto(storeId, purchaseId, jpeg, slipDraft: slipDraft);
  }
}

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

Membership _member(Role role) =>
    Membership(storeId: 'yc', storeName: '隱城', role: role, displayName: role == Role.owner ? '示範老闆' : '示範店長');

Future<_Repo> _open(WidgetTester tester, Widget Function(Membership m) screen, {Role role = Role.owner}) async {
  SharedPreferences.setMockInitialValues({});
  await initializeDateFormatting('zh_TW');
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比內建中文字型高一點
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = const Size(500, 6000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = _Repo();
  await tester.runAsync(() => repo.signIn(role == Role.owner ? 'owner@demo' : 'manager@demo', 'demo'));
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
  final last = DateTime(bizMonth().year, bizMonth().month - 1);

  testWidgets('帳務：上個月做完鎖起來，那個月就改不動；老闆解得開', (tester) async {
    final repo = await _open(tester, (m) => Scaffold(body: StoreLedgerScreen(membership: m)));
    expect(find.byKey(const Key('ledger-lock-card')), findsOneWidget);
    await _tap(tester, 'ledger-lock');
    expect(find.text('把 ${last.month} 月鎖起來？'), findsOneWidget);
    expect(find.textContaining('日報表再改 ${last.month} 月'), findsOneWidget, reason: '兩家店要知道日報表不會再同步');
    await _tap(tester, 'ledger-lock-go');
    expect(find.text('${last.month} 月的帳已經鎖起來'), findsOneWidget);
    expect(find.byKey(const Key('ledger-lock-card')), findsNothing);

    Object? error;
    await tester.runAsync(() async {
      try {
        await repo.saveExpenseItem('yc', last, ExpenseItem(id: '', name: '電費', category: 'misc', amount: 100), isNew: true);
      } catch (e) {
        error = e;
      }
    });
    expect(friendlyError(error!), '${last.month} 月的帳已經鎖起來，不能改。要改請老闆到「帳務」解鎖。');

    await _tap(tester, 'ledger-unlock');
    await _tap(tester, 'ledger-unlock-go');
    expect(find.text('${last.month} 月的帳已經鎖起來'), findsNothing);
    expect(find.byKey(const Key('ledger-lock-card')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('店長看得到鎖了，沒有解鎖；進貨、營收頁上面那一條也有', (tester) async {
    late _Repo repo;
    repo = await _open(
        tester,
        (m) => Scaffold(
                body: Column(children: [
              MonthLockBar(storeId: m.storeId, month: last),
              Expanded(child: StoreLedgerScreen(membership: m)),
            ])),
        role: Role.manager);
    expect(repo, isNotNull);
    await _tap(tester, 'ledger-lock');
    await _tap(tester, 'ledger-lock-go');
    expect(find.textContaining('${last.month} 月的帳已經鎖起來'), findsNWidgets(2), reason: '帳務一條、別頁共用的那一條也跟著出現');
    expect(find.textContaining('要改請老闆解鎖'), findsWidgets);
    expect(find.byKey(const Key('ledger-unlock')), findsNothing);
    await _close(tester);
  });

  testWidgets('年度報表：每個月加起來對得上，換一段跟著變；Excel 一個月一欄', (tester) async {
    _catchFiles();
    final repo = await _open(tester, (m) => BooksReportScreen(membership: m));
    final now = bizMonth(), year = now.month == 1 ? now.year - 1 : now.year;
    final List<MonthBooks>? loaded = await tester.runAsync(() async =>
        loadMonthBooks(repo, 'yc', BooksSpan.year.monthsOf(year, now, since: await repo.firstBooksMonth('yc'))));
    final books = loaded!;
    expect(books, isNotEmpty);
    double profit(MonthBooks b) => b.statement(b.summary!, storeId: 'yc', storeName: '隱城').profit;
    expect(tester.widget<Text>(find.byKey(const Key('report-profit'))).data, ntd(books.fold<double>(0, (t, b) => t + profit(b))));
    for (final b in books) {
      expect(find.byKey(Key('report-month-${b.month.month}')), findsOneWidget);
    }
    expect(find.byKey(const Key('report-tax')), findsNothing, reason: '營業稅那一頁只有公版');

    await _tap(tester, 'report-export');
    expect(files.single.$1, '隱城_損益表_$year年.xlsx');
    final sheet = Excel.decodeBytes(files.single.$2)['損益表'];
    expect(sheet.maxColumns, books.length + 3, reason: '摘要、每個月、合計、占營收');

    // 最後一個月所在的那一季
    final q = 'q${(books.last.month.month - 1) ~/ 3 + 1}';
    await _tap(tester, 'report-span-$q');
    final part = [for (final b in books) if ((b.month.month - 1) ~/ 3 == (books.last.month.month - 1) ~/ 3) b];
    expect(tester.widget<Text>(find.byKey(const Key('report-profit'))).data, ntd(part.fold<double>(0, (t, b) => t + profit(b))));

    // 還沒開始用的那一年：沒有帳，也沒有東西可以匯出
    for (var i = 0; i < 3; i++) {
      await _tap(tester, 'report-prev');
    }
    expect(find.textContaining('年還沒有帳'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('report-export'))).onPressed, isNull);
    await _close(tester);
  });

  testWidgets('沒拍單據的進貨：點開有「補拍單據」，拍了就掛上去', (tester) async {
    late BuildContext page;
    final repo = await _open(tester, (m) => Scaffold(body: Builder(builder: (c) {
          page = c;
          return const Text('首頁');
        })));
    late Purchase row;
    await tester.runAsync(() async {
      final cat = (await repo.costCategories()).firstWhere((c) => c.selectable && c.belongsTo('yc', '隱城')).code;
      final id = await repo.savePurchaseWithItems(
          purchase: NewPurchase(
              storeId: 'yc', purchaseDate: bizToday(), categoryCode: cat, vendorName: '測試菜行', amount: 500, paidBy: 'petty_cash', clientRequestId: 'photo', noReceipt: true));
      row = (await repo.monthPurchases('yc', bizMonth())).firstWhere((p) => p.id == id);
    });
    // 1×1 的 JPEG
    purchasePhotoPicker = () async =>
        'data:image/jpeg;base64,/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=';
    addTearDown(() => purchasePhotoPicker = null);
    final done = purchaseTapped(page, _member(Role.owner), row, '測試');
    await _settle(tester);
    await _tap(tester, 'purchase-add-photo');
    expect(await tester.runAsync(() => done), 'edited');
    expect(repo.photos, [row.id]);
    await _close(tester);
  });
}
