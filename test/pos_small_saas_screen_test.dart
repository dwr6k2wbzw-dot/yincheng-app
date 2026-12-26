// 第 7 批之 2「公版點單剩下的 10 件」的畫面（ops 0371；測試報告 2026-12-23）：選錯範本整份換掉、沒走完的 3 步接著做（E-01）、
// 刪選項先問（E-02）、面板改到一半先問（E-28）、斷網先記著（E-15、E-16）、不接和都不接（E-19）、哪一天來拿（E-21）、
// 改單照原本的價錢（E-05）、套餐飲料每次都問、飲料那台看得到套餐裡的飲料（E-18、E-32）。
// 最後帶進 pos_menu_photo_browser.dart：拍菜單建菜單（ops 0376）。
// 要用瀏覽器、公版的建置參數跑：
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/pos_small_saas_screen_test.dart
@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/data/pos_wait.dart';
import 'package:yincheng_ops/screens/pos_menu_screen.dart';
import 'package:yincheng_ops/screens/pos_qr_screen.dart';
import 'package:yincheng_ops/screens/pos_screen.dart';
import 'package:yincheng_ops/screens/pos_setup_screen.dart';
import 'package:yincheng_ops/services/clock.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/format.dart';

import 'pos_menu_photo_browser.dart';

const _store = 'demo-new';

/// 剛開好的店；[down]＝店裡斷網；[lost]＝單送到了，可是沒有回應（之後也讀不到單）
class _Repo extends DemoRepository {
  bool down = false, lost = false;
  final sentKeys = <String>[];
  T _net<T>(T Function() f) => down ? throw Exception('ClientException: Failed to fetch') : f();

  @override
  Future<String> storeOrderMode(String storeId) async => 'pos';
  @override
  Future<List<PosOrder>> posOrders(String storeId, DateTime bizToday) async => _net(() => super.posOrders(storeId, bizToday));
  @override
  Future<void> posItemDone(String lineId, bool done, {String? part}) async => _net(() => super.posItemDone(lineId, done, part: part));
  @override
  Future<List<PosOrder>> posOrdersChanged(String storeId, DateTime since) async =>
      lost ? throw Exception('ClientException: Failed to fetch') : _net(() => super.posOrdersChanged(storeId, since));
  @override
  Future<PosOrder?> posOrderByClientKey(String storeId, String clientKey) async => _net(() => super.posOrderByClientKey(storeId, clientKey));
  @override
  Future<PosCheckoutResult> posCheckout(String storeId,
          {required String clientKey, required String dine, required List<PosDraftLine> lines, String? pay, int? received, String source = 'counter',
          String? note, String? guestName, String? phoneTail, DateTime? pickupAt, String? tableId, int? expectedTotal, PosDiscount? discount,
          List<PosPart> pays = const []}) async {
    sentKeys.add(clientKey);
    final r = await _net(() => super.posCheckout(storeId, clientKey: clientKey, dine: dine, lines: lines, pay: pay, received: received, source: source, note: note,
        guestName: guestName, phoneTail: phoneTail, pickupAt: pickupAt, tableId: tableId, expectedTotal: expectedTotal, discount: discount, pays: pays));
    if (lost) {
      down = true; // 送到了，回應沒回來；接著查也查不到
      throw Exception('ClientException: Failed to fetch');
    }
    return r;
  }

  @override
  Future<List<Membership>> myMemberships() async => [Membership(storeId: _store, storeName: '轉角茶飲', role: Role.owner, displayName: '阿茶')];
}

Future<void> _settle(WidgetTester tester, [int times = 3]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

/// 裝置的儲存空間滿了：[full] 打開之後，先記著的單那一格寫不進去
class _FullStore extends InMemorySharedPreferencesStore {
  _FullStore() : super.empty();
  bool full = false;
  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      full && key.contains('pos_wait_') ? false : await super.setValue(valueType, key, value);
}

typedef _App = ({_Repo repo, PosMenu menu});

/// [template] null＝還沒選範本；[ready]＝開店 3 步都走完了
Future<_App> _pump(WidgetTester tester,
    {String? template = 'tea', String kind = 'drink', bool ready = true, Size size = const Size(390, 844), Map<String, Object> prefs = const {},
    Widget Function(Membership m)? home, Future<void> Function(_Repo repo, PosMenu menu)? before}) async {
  SharedPreferences.setMockInitialValues(prefs);
  await initializeDateFormatting('zh_TW');
  // 測試字型比內建中文字型高一點，小格子會多 1～3px，跟這裡要看的無關
  final keep = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed') || d.exceptionAsString().contains('ListTile background color')) return;
    keep?.call(d);
  };
  addTearDown(() => FlutterError.onError = keep);
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final repo = _Repo();
  late PosMenu menu;
  await tester.runAsync(() async {
    await repo.signIn('new@demo', 'demo');
    await repo.signupCreateStore('轉角茶飲', '阿茶', kind: kind);
    if (template != null) {
      await repo.posMenuTemplate(_store, template);
      if (ready) await repo.setPosCounter(_store, {'pay_first': true});
    }
    menu = await repo.posMenu(_store);
    await before?.call(repo, menu);
    menu = await repo.posMenu(_store);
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

/// 點一杯中杯、半糖少冰（購物車是空的時候）
Future<void> _addCup(WidgetTester tester, PosMenu m, String name) async {
  final it = _item(m, name);
  await _key(tester, 'pos-item-${it.id}-${m.sizesOf(it).first.option.id}');
  for (final n in ['半糖', '少冰']) {
    final o = [for (final g in m.groups) ...g.options].firstWhere((o) => o.name == n);
    await _key(tester, 'pos-opt-0-${o.id}');
  }
}

String _total(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('pos-total'))).data!;

Future<List<PosOrder>> _orders(WidgetTester tester, _App app) async =>
    (await tester.runAsync(() async => app.repo.posOrders(_store, await app.repo.businessDate(_store))))!;

Future<void> _board(WidgetTester tester) =>
    _tap(tester, find.descendant(of: find.byKey(const Key('pos-view')), matching: find.textContaining('看單')), 3);

/// 客人掃碼送來 [n] 張（示範點餐頁寫在同一個瀏覽器裡的那一份）
Map<String, Object> _qr(int n) => {
      'zg_demo_qr': jsonEncode([
        for (var i = 0; i < n; i++)
          {
            'v': 'guest-$i', 'k': 'demodrink', 'dine': 'out', 'table': null, 'note': null, 'guest': {'name': '客人$i'}, 'pickup_at': null,
            'items': [{'name': '紅茶', 'qty': 1, 'unit': 30, 'total': 30, 'note': null, 'options': <Object>[]}],
            'created_at': DateTime.now().toUtc().toIso8601String(),
          }
      ])
    };

/// 訊息、復原的倒數跑完，不留計時器
Future<void> _end(WidgetTester tester) => tester.pump(const Duration(seconds: 60));

void main() {
  if (!AppConfig.selfSignup) {
    test('要用 --dart-define=SELF_SIGNUP=true 跑', () {}, skip: '沒加公版的建置參數');
    return;
  }

  testWidgets('選錯範本：返回鍵回上一步、整份換掉；走到一半離開，再打開接著做', (tester) async {
    final app = await _pump(tester,
        template: null,
        size: const Size(420, 2600),
        home: (m) => Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () => Navigator.push(c, MaterialPageRoute<void>(builder: (_) => PosSetupScreen(membership: m))), child: const Text('開始設定')))));
    Future<List<String>> names() async => [for (final i in (await tester.runAsync(() => app.repo.posMenu(_store)))!.items) i.name];
    await _tap(tester, find.text('開始設定'), 4);
    await _key(tester, 'pos-tpl-juice', 5);
    expect(find.text('價錢對一下'), findsOneWidget);
    expect(await names(), isNot(contains('珍珠奶茶')));
    await tester.pageBack();
    await _settle(tester);
    expect(find.text('你的店主要賣什麼？'), findsOneWidget, reason: '返回鍵是回上一步，不是離開');
    await _key(tester, 'pos-tpl-tea');
    expect(find.text('換成「手搖飲」？'), findsOneWidget);
    await _key(tester, 'pos-tpl-stay');
    expect(await names(), isNot(contains('珍珠奶茶')), reason: '按了不換就沒動');
    await _key(tester, 'pos-tpl-tea');
    await _key(tester, 'pos-tpl-replace', 5);
    expect(find.text('價錢對一下'), findsOneWidget);
    expect(await names(), contains('珍珠奶茶'));
    // 離開：回到選範本、再返回一次
    await tester.pageBack();
    await _settle(tester);
    await tester.pageBack();
    await _settle(tester);
    expect(find.text('開始設定'), findsOneWidget);
    await _tap(tester, find.text('開始設定'), 4);
    expect(find.text('價錢對一下'), findsOneWidget, reason: '直接到還沒做完的那一步');
    await _end(tester);
  });

  testWidgets('3 步沒走完：點單頁上面寫還差哪一步，點了接著做', (tester) async {
    await _pump(tester, ready: false);
    expect(find.text('菜單還是範本的價錢，點這裡改成你店裡的'), findsOneWidget);
    await _key(tester, 'pos-setup-continue', 5);
    expect(find.text('價錢對一下'), findsOneWidget);
    await _end(tester);
  });

  testWidgets('刪掉一組選項：先說幾樣餐點在用；改到一半點外面先問', (tester) async {
    final app = await _pump(tester, size: const Size(420, 4200), home: (m) => PosMenuScreen(membership: m));
    final g = app.menu.groups.firstWhere((g) => g.name == '甜度');
    final used = [for (final i in app.menu.items) if (i.groupIds.contains(g.id)) i].length;
    Future<bool> has() async => (await tester.runAsync(() => app.repo.posMenu(_store)))!.groups.any((x) => x.id == g.id);
    await _tap(tester, find.descendant(of: find.byKey(const Key('pos-menu-sec')), matching: find.textContaining('選項')), 3);
    await _key(tester, 'pos-group-row-${g.id}', 3);
    await tester.enterText(find.byKey(const Key('pos-group-name')), '甜一點');
    await _settle(tester, 1);
    await tester.tapAt(const Offset(20, 20)); // 面板外面
    await _settle(tester);
    expect(find.text('還沒儲存，要離開嗎？'), findsOneWidget);
    await _tap(tester, find.text('留下來'));
    expect(tester.widget<TextField>(find.byKey(const Key('pos-group-name'))).controller!.text, '甜一點', reason: '打的字還在');
    await _key(tester, 'pos-group-delete', 3);
    expect(find.textContaining('$used 樣餐點在用'), findsOneWidget);
    await _tap(tester, find.text('取消'));
    expect(await has(), isTrue);
    await _key(tester, 'pos-group-row-${g.id}', 3);
    await _key(tester, 'pos-group-delete', 3);
    await _key(tester, 'pos-group-delete-go', 4);
    expect(await has(), isFalse);
    await _end(tester);
  });

  testWidgets('做成套餐：飲料、小點都存成每次都要問', (tester) async {
    final app = await _pump(tester, template: 'western', kind: 'other', size: const Size(420, 4200), home: (m) => PosMenuScreen(membership: m));
    final main = app.menu.items.firstWhere((i) => i.name.contains('蛋餅')), side = app.menu.items.firstWhere((i) => i.name.contains('薯') || i.name.contains('雞塊'));
    await _key(tester, 'pos-combo-new', 3);
    await _key(tester, 'pos-combo-main', 3);
    await _tap(tester, find.textContaining('${main.name}　').last, 3);
    await tester.enterText(find.byKey(const Key('pos-combo-price')), '80');
    await _key(tester, 'pos-combo-side');
    await _key(tester, 'pos-combo-save');
    expect(find.textContaining('小點至少選一樣'), findsOneWidget);
    await _key(tester, 'pos-combo-side-${side.id}');
    await _key(tester, 'pos-combo-save', 6);
    final menu = (await tester.runAsync(() => app.repo.posMenu(_store)))!;
    final combo = _item(menu, '${main.name}套餐');
    final asks = [for (final g in menu.groupsOf(combo)) if (g.options.any((o) => o.itemId != null)) g];
    expect(asks, hasLength(2));
    expect(asks.every((g) => g.mustAsk), isTrue, reason: '忘了問客人要哪一杯，就會做錯');
    await _end(tester);
  });

  testWidgets('斷網：送不出去先記著、點下一張；網路好了自己送出，不會重複', (tester) async {
    final app = await _pump(tester);
    app.repo.down = true;
    await _addCup(tester, app.menu, '珍珠奶茶');
    await _key(tester, 'pos-checkout', 6);
    await _key(tester, 'pos-wait-keep', 3);
    expect(find.textContaining('離線 1 號先記著，已收'), findsOneWidget);
    expect(_total(tester), r'$0', reason: '換下一位');
    // 已經知道沒網路：第二張按結帳就直接記著，不用再等
    await _addCup(tester, app.menu, '紅茶');
    await _key(tester, 'pos-checkout', 4);
    expect(find.textContaining('離線 2 號先記著'), findsOneWidget);
    await _board(tester);
    expect(find.textContaining('2 張等網路：離線 1、2 號'), findsOneWidget);
    await _key(tester, 'pos-wait-strip', 3);
    expect(find.text('等網路的單 2 張'), findsOneWidget);
    expect(find.textContaining('珍珠奶茶'), findsWidgets);
    await tester.tapAt(const Offset(20, 20));
    await _settle(tester);
    app.repo.down = false;
    // 自動更新看的是真的時間（滿 9 秒才讀），不是測試的假時鐘
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 10)));
    await tester.pump(const Duration(seconds: 11));
    await _settle(tester, 8);
    expect(find.byKey(const Key('pos-wait-strip')), findsNothing);
    final list = await _orders(tester, app);
    expect([for (final o in list) '${o.lines.single.name} ${o.isPaid}'], unorderedEquals(['珍珠奶茶 true', '紅茶 true']));
    await _end(tester);
  });

  testWidgets('裝置存不下「送過了」：沒送過的那張先不送，空出來再自己送（Codex P2）', (tester) async {
    final app = await _pump(tester);
    final store = _FullStore();
    SharedPreferencesStorePlatform.instance = store;
    app.repo.down = true;
    await _addCup(tester, app.menu, '珍珠奶茶');
    await _key(tester, 'pos-checkout', 6);
    await _key(tester, 'pos-wait-keep', 3);
    await _addCup(tester, app.menu, '紅茶');
    await _key(tester, 'pos-checkout', 4); // 已經知道沒網路：一次都沒送過
    store.full = true;
    app.repo.down = false;
    await _board(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 10)));
    await tester.pump(const Duration(seconds: 11));
    await _settle(tester, 4);
    expect([for (final o in await _orders(tester, app)) o.lines.single.name], ['珍珠奶茶']);
    expect(app.repo.sentKeys, hasLength(2)); // 斷線那次、網路好了那次：裝置拿不掉這張，也不會一直重送
    expect(find.textContaining('離線 2 號先不送'), findsWidgets);
    await _key(tester, 'pos-wait-strip');
    expect(find.textContaining('不要清除瀏覽器的資料'), findsOneWidget); // 清掉的話，先記著的單會不見
    Navigator.of(tester.element(find.textContaining('不要清除瀏覽器的資料'))).pop();
    await _settle(tester);
    store.full = false;
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 10)));
    await tester.pump(const Duration(seconds: 11));
    await _settle(tester, 8);
    expect([for (final o in await _orders(tester, app)) o.lines.single.name], unorderedEquals(['珍珠奶茶', '紅茶']));
    expect(find.byKey(const Key('pos-wait-strip')), findsNothing);
    await _end(tester);
  });

  testWidgets('裝置滿了沒記下來的那張：還在畫面上，之後不會自己送出去', (tester) async {
    final app = await _pump(tester);
    final store = _FullStore()..full = true;
    SharedPreferencesStorePlatform.instance = store;
    app.repo.down = true;
    await _addCup(tester, app.menu, '珍珠奶茶');
    await _key(tester, 'pos-checkout', 6);
    await _key(tester, 'pos-wait-keep', 3);
    expect(find.textContaining('這張還在畫面上'), findsWidgets);
    store.full = false;
    app.repo.down = false;
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 10)));
    await tester.pump(const Duration(seconds: 11));
    await _settle(tester, 4);
    expect(await _orders(tester, app), isEmpty);
    expect(app.repo.sentKeys, hasLength(1));
    await _end(tester);
  });

  testWidgets('先記著的內用單，桌號後來改了：不會默默掛到別桌，要重新選（Codex P2）', (tester) async {
    late String a1;
    final app = await _pump(tester, before: (repo, _) async {
      await repo.savePosTable(_store, name: 'A1', sortOrder: 0);
      await repo.savePosTable(_store, name: 'B1', sortOrder: 1);
      a1 = (await repo.posTables(_store)).firstWhere((t) => t.name == 'A1').id;
    });
    app.repo.down = true;
    await _addCup(tester, app.menu, '紅茶');
    await _key(tester, 'pos-dine');
    await _key(tester, 'pos-table-A1');
    await _key(tester, 'pos-checkout', 6);
    await _key(tester, 'pos-wait-keep', 3);
    await tester.runAsync(() => app.repo.savePosTable(_store, id: a1, name: 'A2')); // 別台把 A1 改成 A2
    app.repo.down = false;
    await _board(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 10)));
    await tester.pump(const Duration(seconds: 11));
    await _settle(tester, 8);
    expect(await _orders(tester, app), isEmpty);
    await _key(tester, 'pos-wait-strip', 3);
    expect(find.textContaining('點的時候是「A1」，現在改叫「A2」'), findsOneWidget);
    await _key(tester, 'pos-wait-back-1', 4);
    await _key(tester, 'pos-table-A2');
    await _key(tester, 'pos-checkout', 4);
    expect((await _orders(tester, app)).single.tableName, 'A2');
    await _end(tester);
  });

  testWidgets('先記著的客人說不要了：沒送過的直接拿掉；送過的先標起來，網路好了確認過才拿掉，晚到的也不會成立（Codex P1）', (tester) async {
    final app = await _pump(tester);
    app.repo.down = true;
    await _addCup(tester, app.menu, '珍珠奶茶');
    await _key(tester, 'pos-checkout', 6); // 送過、沒有回應
    await _key(tester, 'pos-wait-keep', 3);
    await _addCup(tester, app.menu, '紅茶');
    await _key(tester, 'pos-checkout', 4); // 已經知道沒網路：沒送
    expect(app.repo.sentKeys, hasLength(1));
    await _board(tester);
    Future<void> drop(int no) async {
      await _key(tester, 'pos-wait-strip', 3);
      await _key(tester, 'pos-wait-drop-$no', 3);
      await _key(tester, 'pos-wait-drop-go', 4);
    }

    await drop(2);
    expect(find.text('離線 2 號不要了'), findsOneWidget);
    await drop(1);
    expect(find.textContaining('離線 1 號不會再送了'), findsOneWidget);
    expect(find.text('1 張不要了的，網路好了會確認一次'), findsOneWidget);
    app.repo.down = false;
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 10)));
    await tester.pump(const Duration(seconds: 11));
    await _settle(tester, 8);
    expect(find.byKey(const Key('pos-wait-strip')), findsNothing);
    expect(app.repo.sentKeys, hasLength(1), reason: '沒有再送');
    final late = await tester.runAsync(() async {
      try {
        await app.repo.posCheckout(_store, clientKey: app.repo.sentKeys.first, dine: 'out', lines: [_cup(app.menu, '紅茶')], pay: 'cash');
        return 'ok';
      } catch (e) {
        return '$e';
      }
    });
    expect(late, contains('POS_VOID'));
    expect(await _orders(tester, app), isEmpty);
    await _end(tester);
  });

  testWidgets('先記著的其實送到了：按不要了會說清楚、直接接到退款，不會只刪掉這台的紀錄（Codex P1）', (tester) async {
    final app = await _pump(tester);
    app.repo.lost = true;
    await _addCup(tester, app.menu, '珍珠奶茶');
    await _key(tester, 'pos-checkout', 6);
    await _key(tester, 'pos-wait-keep', 3);
    app.repo.down = false; // 網路好了（這台還沒讀到新的單）
    await _board(tester);
    await _key(tester, 'pos-wait-strip', 3);
    await _key(tester, 'pos-wait-drop-1', 3);
    await _key(tester, 'pos-wait-drop-go', 6);
    expect(find.text('離線 1 號已經送到了'), findsOneWidget);
    expect(find.textContaining('取餐號是 1，'), findsOneWidget);
    app.repo.lost = false;
    expect((await _orders(tester, app)).single.isPaid, isTrue, reason: '錢還算著，要退款才會扣掉');
    await _key(tester, 'pos-wait-reached-go', 3);
    expect(find.text('退款・第 1 號'), findsOneWidget, reason: '直接接到退款');
    await tester.enterText(find.byKey(const Key('pos-cancel-reason')), '客人不要了');
    await _settle(tester, 1);
    await _key(tester, 'pos-cancel-go', 5);
    expect((await _orders(tester, app)).single.payStatus, 'refunded');
    await _end(tester);
  });

  testWidgets('昨天斷網留下的單放回點單改：換一個訂單代號，不改內容也送得出去（Codex P2）', (tester) async {
    final app = await _pump(tester, before: (repo, menu) async {
      final cart = {
        'key': 'old-key', 'lines': [_cup(menu, '紅茶').toSaved()], 'dine': 'out', 'source': 'counter', 'guest': '', 'tail': '', 'note': '',
        'pickup': null, 'discount': null, 'sent': true, 'pay': 'cash', 'received': 100,
      };
      final box = const PosWaitBox()
          .add(cart, now: DateTime.now().subtract(const Duration(days: 1)), bizDay: bizToday().subtract(const Duration(days: 1)));
      await (await SharedPreferences.getInstance()).setString('pos_wait_$_store', posWaitJson(box));
    });
    await _board(tester);
    await _key(tester, 'pos-wait-strip', 3);
    await _key(tester, 'pos-wait-back-1', 5);
    expect(app.repo.sentKeys, isEmpty);
    await _key(tester, 'pos-checkout', 6);
    expect((await _orders(tester, app)).single.lines.single.name, '紅茶');
    expect(app.repo.sentKeys.single, isNot('old-key'));
    await _board(tester);
    expect(find.byKey(const Key('pos-wait-strip')), findsNothing);
    await _end(tester);
  });

  testWidgets('掃碼一次來了三張：都不接，選了原因就收掉；一張的也能不接', (tester) async {
    final app = await _pump(tester, prefs: _qr(3));
    await _board(tester);
    await _key(tester, 'pos-reject-1', 3);
    expect(find.text('第 1 號不接'), findsOneWidget);
    await _key(tester, 'pos-reject-賣完了', 4);
    var list = await _orders(tester, app);
    expect([for (final o in list) if (o.status == 'cancelled') (o.number, o.cancelReason)], [(1, '賣完了')]);
    await _tap(tester, find.byKey(const Key('pos-board-menu')), 3);
    await _key(tester, 'pos-reject-all-item', 3);
    expect(find.text('等接單的 2 張都不接'), findsOneWidget);
    await _key(tester, 'pos-reject-亂點的', 4);
    list = await _orders(tester, app);
    expect(list.every((o) => o.status == 'cancelled'), isTrue);
    await _end(tester);
  });

  testWidgets('選不接的原因時，別台把那張單改了時間：不退掉，請他看最新的（Codex P1）', (tester) async {
    final app = await _pump(tester, prefs: _qr(1));
    await _board(tester);
    await _key(tester, 'pos-reject-1', 3);
    final o = (await _orders(tester, app)).single;
    await tester.runAsync(() => app.repo.posOrderInfo(o, dine: 'out', guestName: '客人0', pickupAt: DateTime.now().add(const Duration(minutes: 50))));
    await _key(tester, 'pos-reject-賣完了', 4);
    expect(find.textContaining('剛剛有人處理或改過'), findsOneWidget);
    expect((await _orders(tester, app)).single.status, 'pending');
    await _key(tester, 'pos-reject-1', 3);
    await _key(tester, 'pos-reject-賣完了', 4);
    expect((await _orders(tester, app)).single.status, 'cancelled');
    await _end(tester);
  });

  testWidgets('電話訂餐：選好幾點，再選哪一天；號碼前面寫「預」', (tester) async {
    final app = await _pump(tester);
    await _addCup(tester, app.menu, '紅茶');
    await _key(tester, 'pos-extra', 3);
    await _key(tester, 'pos-pickup-20', 3);
    expect(find.text('今天'), findsWidgets);
    await _key(tester, 'pos-pickup-day-2', 3);
    await _key(tester, 'pos-book-go', 5);
    final o = (await _orders(tester, app)).single;
    final days = calendarDaysBetween(toTaipei(DateTime.now()), toTaipei(o.pickupAt!));
    // 快半夜的時候「20 分鐘後」已經是明天
    expect(days, 2);
    expect((o.pre, o.noText.startsWith('預')), (true, true));
    await _end(tester);
  });

  testWidgets('ZD25-03 明天才來拿的按完成先問；先不要就沒動，今天的不問', (tester) async {
    final app = await _pump(tester, before: (repo, menu) async {
      await repo.posCreateOrder(_store, clientKey: 'a', source: 'counter', dine: 'out', lines: [_cup(menu, '紅茶')], pickupAt: DateTime.now().add(const Duration(hours: 24)));
      await repo.posCreateOrder(_store, clientKey: 'b', source: 'counter', dine: 'out', lines: [_cup(menu, '紅茶')]);
    });
    final all = await _orders(tester, app);
    final later = all.firstWhere((o) => o.pickupAt != null), now = all.firstWhere((o) => o.pickupAt == null);
    Future<String> make(PosOrder o) async => (await _orders(tester, app)).firstWhere((x) => x.id == o.id).makeStatus;
    await _board(tester);
    await _key(tester, 'pos-done-${later.number}', 3);
    expect(find.text('第 ${later.number} 號還沒到時間'), findsOneWidget);
    expect(find.textContaining('才來拿。確定已經做好了嗎？'), findsOneWidget);
    await _key(tester, 'pos-early-keep', 3);
    expect(await make(later), isNot('served'));
    await _key(tester, 'pos-done-${later.number}', 3);
    await _key(tester, 'pos-early-done', 4);
    expect(await make(later), 'served');
    await _key(tester, 'pos-done-${now.number}', 4);
    expect(find.byKey(const Key('pos-early-keep')), findsNothing);
    expect(await make(now), 'served');
    await _end(tester);
  });

  testWidgets('掃碼點餐設定：打開「可以先訂」', (tester) async {
    final app = await _pump(tester, size: const Size(420, 2600), home: (m) => PosQrScreen(membership: m),
        before: (repo, menu) => repo.setPosSettings(_store, {'accept_online': true}));
    expect(app.menu.settings.preorder, isFalse);
    await _key(tester, 'pos-preorder', 4);
    expect((await tester.runAsync(() => app.repo.posMenu(_store)))!.settings.preorder, isTrue);
    await _end(tester);
  });

  testWidgets('漲價之後改以前的單：原本點的照原本的價錢，新加的照新的', (tester) async {
    final app = await _pump(tester, size: const Size(1180, 820), before: (repo, menu) async {
      await repo.posCreateOrder(_store, clientKey: 'k', source: 'counter', dine: 'out', lines: [_cup(menu, '紅茶')]);
      final tea = _item(menu, '紅茶');
      await repo.savePosItem(_store, id: tea.id, name: tea.name, price: tea.price + 10, categoryId: tea.categoryId, groupIds: tea.groupIds, sortOrder: tea.sortOrder);
    });
    final was = (await _orders(tester, app)).single;
    await _board(tester);
    await _key(tester, 'pos-more-1', 3);
    await _tap(tester, find.text('改單'), 4);
    expect(_total(tester), ntd(was.total), reason: '打開來還是原本的價錢');
    await _key(tester, 'pos-plus-0', 3);
    expect(_total(tester), ntd(was.total * 2 + 10), reason: '多的那一杯照新的');
    await _key(tester, 'pos-checkout', 6);
    final now = (await _orders(tester, app)).single;
    expect(now.total, was.total * 2 + 10);
    expect([for (final l in now.lines) l.unitPrice], unorderedEquals([was.lines.single.unitPrice, was.lines.single.unitPrice + 10]));
    await _end(tester);
  });

  testWidgets('飲料那台：看得到套餐裡的紅茶，打勾只勾那一杯', (tester) async {
    late String line;
    final app = await _pump(tester,
        template: 'western', kind: 'other', size: const Size(1180, 820), home: (m) => PosScreen(membership: m, full: true), before: (repo, menu) async {
      final tea = menu.items.firstWhere((i) => i.name.contains('紅茶')), main = menu.items.firstWhere((i) => i.name.contains('蛋餅'));
      final g = await repo.savePosGroup(_store, name: '套餐飲料', min: 1, max: 1, kind: 'ask', options: [PosOption(id: '', groupId: '', name: tea.name, itemId: tea.id)]);
      final id = await repo.savePosItem(_store, name: '蛋餅套餐', price: 60, categoryId: main.categoryId, groupIds: [g]);
      final now = await repo.posMenu(_store);
      final drink = now.groups.firstWhere((x) => x.id == g).options.single;
      await repo.posCreateOrder(_store, clientKey: 'k', source: 'counter', dine: 'out', lines: [
        PosDraftLine(itemId: id, name: '蛋餅套餐', unitPrice: 60, optionIds: [drink.id])
      ]);
      line = (await repo.posOrders(_store, await repo.businessDate(_store))).firstWhere((o) => o.lines.any((l) => l.name == '蛋餅套餐')).lines.single.id;
    });
    final menu = app.menu, tea = menu.items.firstWhere((i) => i.name.contains('紅茶'));
    final part = menu.groups.firstWhere((x) => x.name == '套餐飲料').options.single.id;
    await _tap(tester, find.byKey(const Key('pos-full-menu')), 3);
    await _tap(tester, find.byKey(const Key('pos-station')), 3);
    await _key(tester, 'pos-station-${tea.categoryId}');
    await _key(tester, 'pos-station-ok', 3);
    final tick = find.byKey(Key('pos-tick-1-$line-$part'));
    expect(tick, findsOneWidget, reason: '原本飲料那台看不到套餐裡的飲料，會漏做');
    expect(find.byKey(Key('pos-tick-1-$line-main')), findsNothing, reason: '主餐是煎台的');
    await _tap(tester, tick, 4);
    final l = (await _orders(tester, app)).single.lines.single;
    expect((l.partIsDone(part), l.partIsDone('main'), l.done), (true, false, false));
    // 全部都看的那台整行打勾，剛好斷網沒存成：紅茶本來就好了，不能跟著變回沒做（Codex P2）
    await _key(tester, 'pos-station-chip', 3);
    await _key(tester, 'pos-station-all');
    await _key(tester, 'pos-station-ok', 3);
    final half = find.byKey(Key('pos-half-1-$line'));
    expect(half, findsOneWidget);
    app.repo.down = true;
    await _tap(tester, find.byKey(Key('pos-tick-1-$line')), 4);
    expect(half, findsOneWidget, reason: '飲料好了還在，主餐還沒好');
    app.repo.down = false;
    await _tap(tester, find.byKey(Key('pos-tick-1-$line')), 4);
    expect(half, findsNothing);
    expect((await _orders(tester, app)).single.lines.single.done, isTrue);
    await _end(tester);
  });

  group('拍菜單建菜單（ops 0376）', menuPhotoScreens);
}
