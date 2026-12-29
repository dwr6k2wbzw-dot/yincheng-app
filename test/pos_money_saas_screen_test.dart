// 第 6 批之 4「點單」的畫面（ops 0368；老闆 2026-12-24 選「點單（公版）」）：分開付、先放著、菜單沒有的東西、只退一樣改拿現金、
// 改時間稱呼、交班點錢和打烊點現金（找零金自動扣）、銷售分析往前看、照另一家店的菜單；資料庫還沒更新時這些都不放出來。
// 最後帶進 pos_table_bill_browser.dart：桌況、同一桌一起收、分開付一個一個收（ops 0375）。
// 要用瀏覽器、公版的建置參數跑：
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/pos_money_saas_screen_test.dart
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
import 'package:yincheng_ops/screens/pos_menu_screen.dart';
import 'package:yincheng_ops/screens/pos_sales_screen.dart';
import 'package:yincheng_ops/screens/pos_screen.dart';
import 'package:yincheng_ops/theme.dart';

import 'pos_table_bill_browser.dart';

const _store = 'demo-new';

/// 一家剛開好、套了手搖飲範本的飲料店；登入的人照 [role]。[old]＝資料庫還沒 0368；[second]＝同一個老闆還有第二家
class _Repo extends DemoRepository {
  _Repo(this.role, {this.old = false, this.second = false});
  final Role role;
  final bool old, second;

  /// 資料庫還沒 0375（不能一個一個收）
  bool noTakes = false;
  List<PosOrder> _was(List<PosOrder> list) => !noTakes
      ? list
      : [
          for (final o in list)
            PosOrder(
                id: o.id, bizDate: o.bizDate, paidBizDate: o.paidBizDate, paidAt: o.paidAt, number: o.number, status: o.status, makeStatus: o.makeStatus,
                payStatus: o.payStatus, payMethod: o.payMethod, total: o.total, createdAt: o.createdAt, lines: o.lines, updatedAt: o.updatedAt, pays: o.pays)
        ];
  @override
  Future<List<PosOrder>> posOrders(String storeId, DateTime bizToday) async => _was(await super.posOrders(storeId, bizToday));
  @override
  Future<List<PosOrder>> posOrdersChanged(String storeId, DateTime since) async => _was(await super.posOrdersChanged(storeId, since));

  @override
  Future<PosMenu> posMenu(String storeId) async {
    final m = await super.posMenu(storeId);
    if (!old) return m;
    final s = m.settings;
    return m.copyWith(settings: PosSettings(enabled: s.enabled, publicKey: s.publicKey, payFirst: s.payFirst, payMethods: s.payMethods));
  }

  @override
  Future<String> storeOrderMode(String storeId) async => 'pos';

  @override
  bool booksManager(String storeId, [String? area]) => role == Role.owner || role == Role.manager;

  /// 資料庫只跟看得到營收的人說差多少，兼職只回自己點了多少
  @override
  Future<PosCashCounted> posCashCountAdd(String storeId, {required String requestId, required double counted, bool take = false, String? note}) async {
    final r = await super.posCashCountAdd(storeId, requestId: requestId, counted: counted, take: take, note: note);
    return role == Role.parttime ? (counted: r.counted, taken: r.taken, shiftDiff: null, expected: null) : r;
  }

  @override
  Future<List<Membership>> myMemberships() async => [
        Membership(storeId: _store, storeName: '轉角茶飲', role: role, displayName: '阿茶'),
        if (second) Membership(storeId: 'second', storeName: '二樓茶館', role: role, displayName: '阿茶'),
      ];
}

Future<void> _settle(WidgetTester tester, [int times = 3]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

typedef _App = ({_Repo repo, PosMenu menu});

Future<_App> _pump(WidgetTester tester,
    {Role role = Role.owner, bool old = false, bool second = false, Size size = const Size(390, 844), Widget Function(Membership m)? home,
    Future<void> Function(_Repo repo, PosMenu menu)? before}) async {
  SharedPreferences.setMockInitialValues({});
  await initializeDateFormatting('zh_TW');
  // 測試字型比內建中文字型高一點，小格子會多 1～3px，跟這裡要看的無關
  final keep = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return;
    keep?.call(d);
  };
  addTearDown(() => FlutterError.onError = keep);
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final repo = _Repo(role, old: old, second: second);
  late PosMenu menu;
  await tester.runAsync(() async {
    await repo.signIn('new@demo', 'demo');
    await repo.signupCreateStore('轉角茶飲', '阿茶', kind: 'drink');
    await repo.posMenuTemplate(_store, 'tea');
    menu = await repo.posMenu(_store);
    await before?.call(repo, menu);
  });
  final state = AppState(repo);
  await tester.runAsync(state.loadMemberships);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
  final m = state.current!;
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(StorePalette.gold), home: home == null ? Scaffold(body: PosScreen(membership: m)) : home(m))));
  await _settle(tester);
  return (repo: repo, menu: menu);
}

PosItem _item(PosMenu m, String name) => m.items.firstWhere((i) => i.name == name);

/// 一杯都選好的（中杯、全糖、正常冰）
PosDraftLine _cup(PosMenu m, String name) {
  final it = _item(m, name);
  return PosDraftLine(itemId: it.id, name: it.name, unitPrice: 0, optionIds: [
    for (final g in m.groupsOf(it))
      if (g.isSize || g.mustAsk) g.options.first.id
  ]);
}

Future<void> _tap(WidgetTester tester, Finder f, [int times = 2]) async {
  expect(f, findsOneWidget);
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester, times);
}

Future<void> _key(WidgetTester tester, String key, [int times = 2]) => _tap(tester, find.byKey(Key(key)), times);

/// 左右滑的那一排（收款方式、分類）：還沒滑到的還沒畫出來，先滑過去再按
Future<void> _inRow(WidgetTester tester, String row, String key, [int times = 3]) async {
  final f = find.byKey(Key(key));
  for (var i = 0; i < 12 && f.evaluate().isEmpty; i++) {
    await tester.drag(find.byKey(Key(row)), const Offset(-120, 0));
    await tester.pump(const Duration(milliseconds: 300));
  }
  await _tap(tester, f, times);
}

/// 點一杯中杯、半糖少冰；[at]＝購物車的第幾行（空的是 0）
Future<void> _addCup(WidgetTester tester, PosMenu m, String name, {int at = 0}) async {
  final it = _item(m, name);
  await _key(tester, 'pos-item-${it.id}-${m.sizesOf(it).first.option.id}');
  for (final n in ['半糖', '少冰']) {
    final o = [for (final g in m.groups) ...g.options].firstWhere((o) => o.name == n);
    await _key(tester, 'pos-opt-$at-${o.id}');
  }
}

String _total(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('pos-total'))).data!;

Future<List<PosOrder>> _orders(WidgetTester tester, _App app) async =>
    (await tester.runAsync(() async => app.repo.posOrders(_store, await app.repo.businessDate(_store))))!;

/// 切到「看單」，打開第 1 號的「⋯」
Future<void> _more(WidgetTester tester) async {
  await _tap(tester, find.descendant(of: find.byKey(const Key('pos-view')), matching: find.textContaining('看單')), 3);
  await _key(tester, 'pos-more-1', 3);
}

/// 訊息、復原的倒數跑完，不留計時器
Future<void> _end(WidgetTester tester) => tester.pump(const Duration(seconds: 60));

void main() {
  if (!AppConfig.selfSignup) {
    test('要用 --dart-define=SELF_SIGNUP=true 跑', () {}, skip: '沒加公版的建置參數');
    return;
  }

  testWidgets('櫃檯選分開付：先送出、接著一個一個收，每個人勾自己的（ops 0375）', (tester) async {
    final app = await _pump(tester);
    await _addCup(tester, app.menu, '珍珠奶茶');
    await _addCup(tester, app.menu, '紅茶', at: 1);
    await _inRow(tester, 'pos-pay-row', 'pos-pick-split');
    expect(find.text(r'送出，一個一個收 $80'), findsOneWidget);
    await _key(tester, 'pos-checkout', 6);
    final o = (await _orders(tester, app)).single;
    expect(o.isUnpaid, isTrue, reason: '單子先送出去做，錢還沒收');
    await _key(tester, 'pos-collect-${o.lines.firstWhere((l) => l.name == '紅茶').id}');
    await _key(tester, 'pos-pay-mobile');
    await _key(tester, 'pos-collect-go', 4);
    await _key(tester, 'pos-collect-all');
    await _key(tester, 'pos-collect-go', 5);
    final done = (await _orders(tester, app)).single;
    expect((done.isPaid, done.total), (true, 80));
    expect([for (final p in done.pays) '${p.method} ${p.amount}'], unorderedEquals(['mobile 30', 'cash 50']));
    expect(_total(tester), r'$0');
    await _end(tester);
  });

  testWidgets('資料庫還沒 0375：分開付照舊先分好再送；加起來不對不能收，找零只看現金那一筆', (tester) async {
    final app = await _pump(tester, before: (repo, menu) async {
      repo.noTakes = true;
      await repo.posCheckout(_store, clientKey: 'k', dine: 'out', pay: 'cash', lines: [_cup(menu, '紅茶')]);
    });
    await _addCup(tester, app.menu, '珍珠奶茶');
    expect(_total(tester), r'$50');
    await _inRow(tester, 'pos-pay-row', 'pos-pick-split');
    VoidCallback? go() => tester.widget<FilledButton>(find.byKey(const Key('pos-split-go'))).onPressed;
    expect(go(), isNull, reason: '還沒打金額');
    await tester.enterText(find.byKey(const Key('pos-split-amount-0')), '60');
    await _settle(tester, 1);
    expect(find.text(r'多了 $10'), findsOneWidget);
    expect(go(), isNull);
    await tester.enterText(find.byKey(const Key('pos-split-amount-0')), '20');
    await _settle(tester, 1);
    expect(find.text('加起來剛好'), findsOneWidget, reason: '第二筆自己補上剩下的 30');
    await _key(tester, 'pos-split-even-2');
    await _key(tester, 'pos-split-given-100');
    expect(find.text(r'找 $75'), findsOneWidget);
    await _key(tester, 'pos-split-go', 5);
    final o = (await _orders(tester, app)).firstWhere((o) => o.number == 2);
    expect((o.isPaid, o.total), (true, 50));
    expect([for (final p in o.pays) '${p.method} ${p.amount}'], ['cash 25', 'mobile 25']);
    expect(_total(tester), r'$0', reason: '收好了，換下一位');
    await _end(tester);
  });

  testWidgets('先放著：先幫下一位點完，再拿回來接著點', (tester) async {
    final app = await _pump(tester);
    await _addCup(tester, app.menu, '珍珠奶茶');
    await _inRow(tester, 'pos-pay-row', 'pos-park');
    expect(_total(tester), r'$0');
    await _addCup(tester, app.menu, '紅茶');
    await _key(tester, 'pos-checkout', 5);
    expect([for (final o in await _orders(tester, app)) for (final l in o.lines) l.name], ['紅茶'], reason: '放著的沒有送出去');
    await _key(tester, 'pos-parked', 3);
    expect(_total(tester), r'$50');
    expect(find.byKey(const Key('pos-parked')), findsNothing);
    await _key(tester, 'pos-checkout', 5);
    expect([for (final o in await _orders(tester, app)) for (final l in o.lines) l.name], unorderedEquals(['紅茶', '珍珠奶茶']));
    await _end(tester);
  });

  testWidgets('菜單沒有的東西：打名稱和多少錢就能收；沒填會說', (tester) async {
    final app = await _pump(tester);
    await _inRow(tester, 'pos-cats', 'pos-custom');
    await _key(tester, 'pos-custom-ok');
    expect(find.text('請填名稱'), findsOneWidget);
    expect(find.text('請填多少錢'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('pos-custom-name')), '外送費');
    await tester.enterText(find.byKey(const Key('pos-custom-price')), '30');
    await _key(tester, 'pos-custom-ok', 3);
    expect(_total(tester), r'$30');
    await _key(tester, 'pos-checkout', 5);
    final o = (await _orders(tester, app)).single;
    expect((o.lines.single.name, o.lines.single.itemId, o.total), ('外送費', null, 30));
    await _end(tester);
  });

  testWidgets('只退一樣：行動支付收的改拿現金退；那張單寫原本多少、退了多少', (tester) async {
    final app = await _pump(tester,
        before: (repo, menu) =>
            repo.posCheckout(_store, clientKey: 'k', dine: 'out', pay: 'mobile', lines: [_cup(menu, '紅茶'), _cup(menu, '珍珠奶茶')]));
    final line = (await _orders(tester, app)).single.lines.firstWhere((l) => l.name == '紅茶');
    await _more(tester);
    await _tap(tester, find.text('退款（老闆、店長）'), 3);
    await _key(tester, 'pos-refund-some');
    await _key(tester, 'pos-cancel-go');
    expect(find.text('請先選要退哪幾樣'), findsOneWidget);
    await _key(tester, 'pos-refund-line-${line.id}');
    expect(find.text(r'退款 $30'), findsOneWidget);
    await _key(tester, 'pos-refund-from-cash');
    await _tap(tester, find.text('做錯了'));
    await _key(tester, 'pos-cancel-go', 5);
    expect(find.textContaining('請拿現金給客人'), findsOneWidget);
    expect(find.text(r'原本 $80，退了 $30'), findsOneWidget);
    final o = (await _orders(tester, app)).single;
    expect((o.isPaid, o.refunded, o.kept), (true, 30, 50));
    await _end(tester);
  });

  testWidgets('客人改時間來拿、改稱呼：不用重打，號碼不變', (tester) async {
    final app = await _pump(tester,
        before: (repo, menu) => repo.posCreateOrder(_store, clientKey: 'k', source: 'counter', dine: 'out', lines: [_cup(menu, '紅茶')]));
    await _more(tester);
    await _tap(tester, find.text('改時間、稱呼'), 3);
    await tester.enterText(find.byKey(const Key('pos-info-guest')), '王先生');
    await tester.enterText(find.byKey(const Key('pos-info-tail')), '12');
    await _settle(tester, 1);
    expect(find.text('請填 4 個數字'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('pos-info-tail')), '1234');
    await _key(tester, 'pos-info-pickup-20');
    await _key(tester, 'pos-info-save', 4);
    final o = (await _orders(tester, app)).single;
    expect((o.number, o.guestName, o.phoneTail, o.pickupAt == null), (1, '王先生', '1234', false));
    expect(find.textContaining('王先生'), findsWidgets);
    await _end(tester);
  });

  testWidgets('交班點錢、打烊點現金：填抽屜裡全部的錢，找零金自動扣，差多少馬上看到', (tester) async {
    final app = await _pump(tester, before: (repo, menu) async {
      await repo.setPosCounter(_store, {'cash_float': 3000});
      await repo.posCheckout(_store, clientKey: 'k', dine: 'out', pay: 'cash', received: 100, lines: [_cup(menu, '珍珠奶茶')]);
    });
    await _key(tester, 'pos-day', 4);
    await _key(tester, 'pos-shift-count', 3);
    expect(find.textContaining(r'找零金 $3,000 也算在裡面'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('pos-count-amount')), '3040');
    await _key(tester, 'pos-count-save', 5);
    expect(find.text(r'少 $10'), findsOneWidget, reason: '這一班差多少列在那一頁');
    // 打烊：應該要有的把找零金算進去，兩個數字才能直接比
    await _key(tester, 'pos-day-count', 5);
    expect(find.text('應該要有'), findsOneWidget);
    expect(find.text(r'$3,050'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('cash-counted')), '3050');
    await _settle(tester, 1);
    expect(find.text('現金對得上'), findsOneWidget);
    await _tap(tester, find.text('存好'), 6);
    final e = (await tester.runAsync(() async => app.repo.revenueEntryFor(_store, await app.repo.businessDate(_store))))!;
    expect((e.cashCounted, e.cashDiff), (50, 0), reason: '記進營收的是扣掉找零金之後的');
    await _end(tester);
  });

  testWidgets('點完現金之後又收錢，再打開：格子空著等重新點，不會一進來就寫短收；寫出上次點多少（GPT 驗收 ZD30）', (tester) async {
    final app = await _pump(tester, before: (repo, menu) async {
      await repo.setPosCounter(_store, {'cash_float': 3000});
      await repo.posCheckout(_store, clientKey: 'k', dine: 'out', pay: 'cash', lines: [_cup(menu, '珍珠奶茶')]);
    });
    String counted() => tester.widget<TextField>(find.descendant(of: find.byKey(const Key('cash-counted')), matching: find.byType(TextField))).controller!.text;
    await _key(tester, 'pos-day', 4);
    await _key(tester, 'pos-day-count', 5);
    await tester.enterText(find.byKey(const Key('cash-counted')), '3050');
    await _tap(tester, find.text('存好'), 6);
    await tester.runAsync(() async {
      final menu = await app.repo.posMenu(_store);
      await app.repo.posCheckout(_store, clientKey: 'k2', dine: 'out', pay: 'cash', lines: [_cup(menu, '珍珠奶茶')]);
    });
    if (find.byKey(const Key('pos-day-count')).evaluate().isEmpty) await _key(tester, 'pos-day', 4);
    await _key(tester, 'pos-day-count', 5);
    expect(counted(), isEmpty, reason: '上次的數字不帶進來，不然先看到短收 50');
    expect(find.textContaining('短收 \$'), findsNothing);
    expect(find.text('應該要有'), findsOneWidget);
    expect(find.text(r'$3,100'), findsOneWidget);
    final note = tester.widget<Text>(find.byKey(const Key('cash-recount'))).data!;
    expect(note, allOf(contains(r'點過 $3,050，對得上'), contains(r'又收了 $50 現金'), contains('重新點一次')));
    // 只寫備註、沒重新點：先不存，上次點的不會不見
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '備註（選填）'), '找零少給');
    await _tap(tester, find.text('存好'), 3);
    await _tap(tester, find.text('存好'), 6); // 再按一次也一樣
    expect(find.text('填一下抽屜裡點到多少現金'), findsOneWidget);
    final kept = (await tester.runAsync(() async => app.repo.revenueEntryFor(_store, await app.repo.businessDate(_store))))!;
    expect((kept.cashCounted, kept.cashSince), (50, 50));
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '備註（選填）'), '');
    await _settle(tester, 1);
    // 改成補別的收入：上次點的留著，存了不會不見
    await _key(tester, 'rev-closing-more', 2);
    expect(counted().replaceAll(',', ''), '3050');
    await tester.pageBack();
    await _settle(tester, 3);
    expect(find.byKey(const Key('unsaved-leave')), findsNothing, reason: '什麼都沒改');
    await _end(tester);
  });

  testWidgets('兼職也能交班點錢，不會看到差多少', (tester) async {
    await _pump(tester, role: Role.parttime, before: (repo, menu) async {
      await repo.setPosCounter(_store, {'cash_float': 3000});
      await repo.posCheckout(_store, clientKey: 'k', dine: 'out', pay: 'cash', lines: [_cup(menu, '珍珠奶茶')]);
    });
    expect(find.byKey(const Key('pos-day')), findsNothing);
    await _key(tester, 'pos-shift-count', 3);
    await tester.enterText(find.byKey(const Key('pos-count-amount')), '3040');
    await _key(tester, 'pos-count-save', 3);
    expect(find.textContaining(r'點到 $3,040'), findsOneWidget);
    expect(find.textContaining('少 '), findsNothing);
    await _end(tester);
  });

  testWidgets('銷售分析：往前一天、回到今天、切一個月', (tester) async {
    await _pump(tester,
        home: (m) => PosSalesScreen(membership: m),
        before: (repo, menu) => repo.posCheckout(_store, clientKey: 'k', dine: 'out', pay: 'cash', lines: [_cup(menu, '珍珠奶茶')]));
    VoidCallback? next() => tester.widget<IconButton>(find.byKey(const Key('pos-sales-next'))).onPressed;
    expect(find.byKey(const Key('pos-sales-item-0')), findsOneWidget);
    expect(next(), isNull, reason: '今天就是最後一天');
    await _key(tester, 'pos-sales-prev', 3);
    expect(find.byKey(const Key('pos-sales-empty')), findsOneWidget);
    await _key(tester, 'pos-sales-next', 3);
    expect(find.textContaining('今天'), findsOneWidget);
    expect(find.byKey(const Key('pos-sales-item-0')), findsOneWidget);
    await _tap(tester, find.text('一個月'), 3);
    expect(find.byKey(const Key('pos-sales-item-0')), findsOneWidget);
    await _end(tester);
  });

  testWidgets('照另一家店的菜單：先看會加什麼，按了才改', (tester) async {
    final app = await _pump(tester,
        second: true,
        size: const Size(420, 3000),
        home: (m) => PosMenuScreen(membership: m),
        before: (repo, menu) => repo.savePosItem('second', name: '抹茶拿鐵', price: 70));
    await _key(tester, 'pos-menu-copy', 4);
    expect(find.text('照「二樓茶館」的菜單'), findsOneWidget);
    expect(find.text('抹茶拿鐵　\$70'), findsOneWidget);
    var menu = (await tester.runAsync(() => app.repo.posMenu(_store)))!;
    expect(menu.items.where((i) => i.name == '抹茶拿鐵'), isEmpty, reason: '還沒按就沒動');
    // 視窗開著的時候，那家又漲價了：不改，說清楚
    final sold = (await tester.runAsync(() => app.repo.posMenu('second')))!;
    await tester.runAsync(() => app.repo.savePosItem('second', id: _item(sold, '抹茶拿鐵').id, name: '抹茶拿鐵', price: 75));
    await _key(tester, 'pos-copy-go', 5);
    expect(find.textContaining('剛剛有人改過其中一家的菜單'), findsOneWidget);
    menu = (await tester.runAsync(() => app.repo.posMenu(_store)))!;
    expect(menu.items.where((i) => i.name == '抹茶拿鐵'), isEmpty);
    await tester.pump(const Duration(seconds: 10));
    // 重新看過再按：照新的改
    await _key(tester, 'pos-menu-copy', 4);
    expect(find.text('抹茶拿鐵　\$75'), findsOneWidget);
    await _key(tester, 'pos-copy-go', 5);
    menu = (await tester.runAsync(() => app.repo.posMenu(_store)))!;
    expect(_item(menu, '抹茶拿鐵').price, 75);
    expect(menu.items.where((i) => i.name == '紅茶'), hasLength(1), reason: '這家自己的還在');
    await _end(tester);
  });

  testWidgets('資料庫還沒更新：新的按鈕都不放，退款照原本整張退', (tester) async {
    await _pump(tester, old: true,
        before: (repo, menu) =>
            repo.posCheckout(_store, clientKey: 'k', dine: 'out', pay: 'cash', lines: [_cup(menu, '紅茶'), _cup(menu, '珍珠奶茶')]));
    await tester.drag(find.byKey(const Key('pos-cats')), const Offset(-2000, 0));
    await _settle(tester, 1);
    expect(find.byKey(const Key('pos-custom')), findsNothing);
    await _more(tester);
    expect(find.text('改時間、稱呼'), findsNothing);
    await _tap(tester, find.text('退款（老闆、店長）'), 3);
    expect(find.byKey(const Key('pos-refund-some')), findsNothing);
    expect(find.byKey(const Key('pos-cancel-go')), findsOneWidget);
    await _end(tester);
  });

  group('桌子、一起收（ops 0375）', tableBillScreens);
}
