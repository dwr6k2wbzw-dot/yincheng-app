// 全螢幕的點單（店裡的平板取代出單機，老闆 2026-12-22）：看單是大字單子、「點單／看單」兩顆鈕在同一個位置、
// 完成可以復原、點完單自己回看單、字級記在這台、手機寬度一張一張往下排、一般畫面的「全螢幕」進出。
// AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/pos_full_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/pos_screen.dart';
import 'package:yincheng_ops/theme.dart';

const _store = 'pos-full-st';

/// 示範資料的等待、換頁動畫都走完
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _pump(WidgetTester tester,
    {Size size = const Size(1180, 820), Map<String, Object> prefs = const {}, bool full = true}) async {
  SharedPreferences.setMockInitialValues(prefs);
  await initializeDateFormatting('zh_TW');
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final repo = DemoRepository();
  await tester.runAsync(() => repo.signIn('owner@demo', 'demo'));
  final state = AppState(repo);
  final m = Membership(storeId: _store, storeName: '示範早餐', role: Role.owner, displayName: '示範');
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: full ? PosScreen(membership: m, full: true) : Scaffold(body: PosScreen(membership: m)))));
  await _settle(tester);
}

double _size(WidgetTester tester, Finder f) => tester.widget<Text>(f).style!.fontSize!;

void main() {
  testWidgets('平板：一進來就是看單，一張單一欄、整欄高，字夠大', (tester) async {
    await _pump(tester);
    expect(find.byKey(const Key('pos-full-bar')), findsOneWidget);
    expect(find.byKey(const Key('pos-rail')), findsOneWidget);
    // 範例：2 號（已收）、3 號（還沒收）在做；1 號已經完成，不在進行中
    expect(find.byKey(const Key('pos-order-2')), findsOneWidget);
    expect(find.byKey(const Key('pos-order-3')), findsOneWidget);
    expect(find.byKey(const Key('pos-order-1')), findsNothing);
    expect(_size(tester, find.byKey(const Key('pos-ticket-no-2'))), greaterThanOrEqualTo(56), reason: '取餐號最大');
    expect(_size(tester, find.text('豬肉堡')), greaterThanOrEqualTo(24), reason: '品名比一般卡片大');
    final a = tester.getRect(find.byKey(const Key('pos-order-2')));
    final b = tester.getRect(find.byKey(const Key('pos-order-3')));
    expect(a.top, b.top, reason: '排成一排');
    expect(b.left, greaterThan(a.right));
    expect(a.height, greaterThan(500), reason: '整欄高');
    // 還沒收錢的多一顆收現；收過的只有完成
    expect(find.byKey(const Key('pos-cash-3')), findsOneWidget);
    expect(find.byKey(const Key('pos-cash-2')), findsNothing);
    expect(find.byKey(const Key('pos-done-2')), findsOneWidget);
    expect(find.textContaining('製作中 2 張'), findsOneWidget, reason: '上面那一列寫還有幾張在做');
    expect(tester.takeException(), isNull);
  });

  testWidgets('完成：單子收起來，上面那一列可以復原', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('pos-done-2')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-order-2')), findsNothing);
    expect(find.textContaining('第 2 號完成了'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pos-flash-undo')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-order-2')), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('點單／看單：兩顆鈕兩個畫面都在同一個位置', (tester) async {
    await _pump(tester);
    final before = tester.getRect(find.byKey(const Key('pos-mode')));
    await tester.tap(find.byKey(const Key('pos-mode-counter')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsNothing);
    expect(find.byKey(const Key('pos-item-pi-egg')), findsOneWidget);
    expect(tester.getRect(find.byKey(const Key('pos-mode'))), before);
    await tester.tap(find.byKey(const Key('pos-mode-board')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsOneWidget);
  });

  testWidgets('點完單：先看得到收多少，放著幾秒自己回看單，剛點的那張在上面', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('pos-mode-counter')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('pos-item-pi-egg')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('pos-checkout')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsNothing, reason: '先留在點單');
    expect(find.textContaining('第 4 號已收'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsOneWidget, reason: '放著 6 秒自己回看單');
    expect(find.byKey(const Key('pos-order-4')), findsOneWidget);
  });

  testWidgets('這台關掉「點完單自己回看單」：送出後留在點單', (tester) async {
    await _pump(tester, prefs: {'pos_back_$_store': false});
    await tester.tap(find.byKey(const Key('pos-mode-counter')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('pos-item-pi-egg')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('pos-checkout')));
    await _settle(tester);
    await tester.pump(const Duration(seconds: 50));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsNothing);
    expect(find.byKey(const Key('pos-item-pi-egg')), findsOneWidget);
  });

  testWidgets('點到一半：放再久也不會自己切走', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('pos-mode-counter')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('pos-item-pi-egg')));
    await tester.pump(const Duration(seconds: 90));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsNothing);
    expect(find.byKey(const Key('pos-checkout')), findsOneWidget);
  });

  testWidgets('字大一點：一排少一張、字變大，這台記著', (tester) async {
    await _pump(tester);
    final before = _size(tester, find.byKey(const Key('pos-ticket-no-2')));
    await tester.tap(find.byKey(const Key('pos-full-menu')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('pos-font-up')));
    await _settle(tester);
    expect(_size(tester, find.byKey(const Key('pos-ticket-no-2'))), greaterThan(before * 1.3));
    final p = await tester.runAsync(SharedPreferences.getInstance);
    expect(p!.getInt('pos_cols_$_store'), 2);
  });

  testWidgets('手機寬度：單子一張一張往下排，不會擠爆', (tester) async {
    await _pump(tester, size: const Size(390, 844));
    final a = tester.getRect(find.byKey(const Key('pos-order-2')));
    final b = tester.getRect(find.byKey(const Key('pos-order-3')));
    expect(b.top, greaterThanOrEqualTo(a.bottom));
    expect(a.width, greaterThan(350));
    expect(find.byKey(const Key('pos-tab-unpaid')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('一般畫面：按「全螢幕」蓋上來、這台記著；按離開回來、記號清掉', (tester) async {
    await _pump(tester, full: false);
    expect(find.byKey(const Key('pos-full-bar')), findsNothing);
    expect(find.text('點單'), findsWidgets, reason: '切換鈕叫點單、看單');
    await tester.tap(find.byKey(const Key('pos-full-open')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-full-bar')), findsOneWidget);
    final p = await tester.runAsync(SharedPreferences.getInstance);
    expect(p!.getBool('pos_full_$_store'), isTrue);
    await tester.tap(find.byKey(const Key('pos-full-exit')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-full-bar')), findsNothing);
    expect(find.byKey(const Key('pos-view')), findsOneWidget);
    expect(p.getBool('pos_full_$_store'), isNull);
  });
}
