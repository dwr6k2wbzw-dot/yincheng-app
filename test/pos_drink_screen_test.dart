// 早餐店、飲料店最佳化的畫面（老闆 2026-12-22，ops 0343～0346）：大小杯一鍵、甜度冰塊沒選不能結帳、跟上一杯一樣、
// 這台只看哪幾類、菜單分大小、打烊點現金、正職一打開就是點單。
// 要用瀏覽器、公版的建置參數跑：
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/pos_drink_screen_test.dart
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/data/store_features.dart';
import 'package:yincheng_ops/data/subscription.dart';
import 'package:yincheng_ops/screens/home_shell.dart';
import 'package:yincheng_ops/screens/plan_screen.dart';
import 'package:yincheng_ops/screens/pos_menu_screen.dart';
import 'package:yincheng_ops/screens/pos_screen.dart';
import 'package:yincheng_ops/screens/push_settings_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/auto_refresh.dart';

const _store = 'demo-new';

/// 一家剛開好、套了手搖飲範本的飲料店；登入的人照 [role]
class _Repo extends DemoRepository {
  _Repo(this.role);
  final Role role;

  /// 網路慢：讀單的回應先拿到、等這個做完才交給畫面
  Completer<void>? slow;
  Future<List<PosOrder>> _late(Future<List<PosOrder>> f) async {
    final v = await f;
    await slow?.future;
    return v;
  }

  @override
  Future<List<PosOrder>> posOrders(String storeId, DateTime bizToday) => _late(super.posOrders(storeId, bizToday));
  @override
  Future<List<PosOrder>> posOrdersChanged(String storeId, DateTime since) => _late(super.posOrdersChanged(storeId, since));
  /// 同一個帳號的第二家店：pos／booking（店型一樣是飲料店，設了線上訂位就是 booking）；'?'＝問不到
  String? second;
  @override
  Future<String> storeOrderMode(String storeId) async {
    if (storeId == _store) return 'pos';
    return second == '?' ? throw Exception('連不上') : second!;
  }

  @override
  Future<SubscriptionStatus> subscriptionStatus(String storeId) async => SubscriptionStatus(
        managed: true, status: 'trial', access: 'full', storeCount: second == null ? 1 : 2, daysLeft: 30,
        trialEndsAt: DateTime(2031, 7), bookingPauseAt: DateTime(2031, 7, 15), priceFirst: 990, priceExtra: 690,
      );

  @override
  Future<List<Membership>> myMemberships() async => [
        Membership(storeId: _store, storeName: '轉角茶飲', role: role, displayName: '阿茶'),
        if (second != null) Membership(storeId: 'second', storeName: '二樓茶館', role: role, displayName: '阿茶'),
      ];
}

Future<void> _settle(WidgetTester tester, [int times = 3]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

typedef _App = ({_Repo repo, AppState state, Membership m, PosMenu menu});

Future<_App> _pump(WidgetTester tester,
    {Role role = Role.owner, String? second, Size size = const Size(390, 844), Widget Function(Membership m)? home,
    Future<void> Function(DemoRepository repo, PosMenu menu)? before}) async {
  SharedPreferences.setMockInitialValues({});
  await initializeDateFormatting('zh_TW');
  // 測試字型比內建中文字型高一點，小格子會多 1～3px，跟這裡要看的無關
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return;
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final repo = _Repo(role)..second = second;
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
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: home == null ? const HomeShell(saasNav: true) : home(m))));
  await _settle(tester);
  return (repo: repo, state: state, m: m, menu: menu);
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

/// 餐點格上那個大小的價錢（大杯 60）
Finder _size(PosMenu m, String item, String size) {
  final it = _item(m, item);
  final o = m.sizesOf(it).firstWhere((z) => z.option.name == size).option;
  return find.byKey(Key('pos-item-${it.id}-${o.id}'));
}

/// 正在點的那一行（第 [line] 行）的某個選項
Finder _opt(PosMenu m, int line, String name) {
  final o = [for (final g in m.groups) ...g.options].firstWhere((o) => o.name == name);
  return find.byKey(Key('pos-opt-$line-${o.id}'));
}

/// 定時的那一次重讀（測試裡的時鐘不會走 10 秒，直接叫）
Future<void> _refresh(WidgetTester tester) => (tester.state(find.byType(PosScreen)) as AutoRefresh).autoRefresh();

Future<void> _tap(WidgetTester tester, Finder f, [int times = 1]) async {
  expect(f, findsOneWidget);
  await tester.tap(f);
  await _settle(tester, times);
}

void main() {
  if (!AppConfig.selfSignup) {
    test('要用 --dart-define=SELF_SIGNUP=true 跑', () {}, skip: '沒加公版的建置參數');
    return;
  }

  testWidgets('手機：按大杯的價錢就加進來；甜度、冰塊沒選不能結帳，選好提醒就收掉；第二杯跟上一杯一樣，再一杯併成 ×2', (tester) async {
    final app = await _pump(tester, home: (m) => Scaffold(body: PosScreen(membership: m)));
    final menu = app.menu;
    await _tap(tester, _size(menu, '紅茶', '大杯'));
    expect(find.byKey(const Key('pos-missing-0')), findsOneWidget);
    await _tap(tester, find.byKey(const Key('pos-checkout')));
    expect(find.textContaining('「甜度」要選'), findsOneWidget, reason: '說是哪一樣沒選');
    var day = await tester.runAsync(() => app.repo.businessDate(_store));
    expect(await tester.runAsync(() => app.repo.posOrders(_store, day!)), isEmpty, reason: '沒送出去');
    await _tap(tester, _opt(menu, 0, '半糖'));
    expect(find.textContaining('「甜度」要選'), findsNothing, reason: '選好了，那句提醒跟著收掉');
    await _tap(tester, _opt(menu, 0, '少冰'));
    expect(find.byKey(const Key('pos-missing-0')), findsNothing);
    // 第二杯：同上一杯
    await _tap(tester, _size(menu, '珍珠奶茶', '中杯'));
    // 看得出要按一下才套用，不是已經選好了（第三份報告 2026-12-30：原本寫「同上 半糖・少冰」）
    expect(find.text('套用 半糖・少冰'), findsOneWidget, reason: '手機窄，寫短一點才看得到全部');
    expect(find.descendant(of: find.byKey(const Key('pos-line-1')), matching: find.textContaining('還沒選')), findsOneWidget);
    await _tap(tester, find.byKey(const Key('pos-same-1')));
    expect(find.descendant(of: find.byKey(const Key('pos-line-1')), matching: find.textContaining('還沒選')), findsNothing);
    // 第三杯跟第一杯一樣：併成 ×2
    await _tap(tester, _size(menu, '紅茶', '大杯'));
    await _tap(tester, find.byKey(const Key('pos-same-2')));
    await _tap(tester, find.byKey(const Key('pos-checkout')), 5);
    final o = (await tester.runAsync(() => app.repo.posOrders(_store, day!)))!.single;
    expect([for (final l in o.lines) '${l.name} ${l.qty} ${[for (final x in l.options) x['name']].join('・')}'],
        ['紅茶 2 大杯・半糖・少冰', '珍珠奶茶 1 中杯・半糖・少冰']);
    expect(o.total, 35 * 2 + 50);
    expect(o.isPaid, isTrue);
    await tester.pump(const Duration(seconds: 60));
  });

  testWidgets('拿掉最後一樣：折扣、老樣子帶進來的稱呼不會留給下一位客人；按復原一起回來', (tester) async {
    final app = await _pump(tester, home: (m) => Scaffold(body: PosScreen(membership: m)),
        before: (repo, menu) => repo.savePosPreset(_store, name: '王先生', lines: [_cup(menu, '紅茶')]));
    String total() => tester.widget<Text>(find.byKey(const Key('pos-total'))).data!;
    await _tap(tester, find.text('老樣子'));
    await _tap(tester, find.byKey(const Key('pos-preset-王先生')));
    await _tap(tester, find.byKey(const Key('pos-extra')), 3);
    await _tap(tester, find.byKey(const Key('pos-disc-pct-10')));
    await _tap(tester, find.text('好了'), 3);
    expect(find.text('9 折・王先生'), findsOneWidget);
    expect(total(), '\$27');
    await _tap(tester, find.byKey(const Key('pos-cart-summary')));
    await _tap(tester, find.byKey(const Key('pos-minus-0')));
    expect(find.text('9 折・王先生'), findsNothing);
    // 復原：餐點、折扣、稱呼一起回來（手滑按到不一定馬上發現：8 秒後還在）
    await tester.pump(const Duration(seconds: 8));
    await _tap(tester, find.byKey(const Key('pos-undo')));
    expect(find.text('9 折・王先生'), findsOneWidget);
    expect(total(), '\$27');
    // 真的不要了，下一位點一杯：照原價、沒有上一位的名字
    await _tap(tester, find.byKey(const Key('pos-minus-0')));
    await _tap(tester, find.text('常用'));
    await _tap(tester, _size(app.menu, '紅茶', '中杯'));
    expect(total(), '\$30');
    expect(find.textContaining('王先生'), findsNothing);
    await tester.pump(const Duration(seconds: 60));
  });

  testWidgets('甜度、冰塊還沒選：主按鈕直接寫還有幾份沒選，按了跳到那一杯，選好才變回收款（實測 2026-12-30）', (tester) async {
    final app = await _pump(tester, home: (m) => Scaffold(body: PosScreen(membership: m)));
    String main() => tester.widget<Text>(find.descendant(of: find.byKey(const Key('pos-checkout')), matching: find.byType(Text))).data!;
    await _tap(tester, _size(app.menu, '紅茶', '中杯'));
    expect(main(), '還有 1 份沒選甜度、冰塊');
    await _tap(tester, find.byKey(const Key('pos-checkout')));
    expect(find.byKey(const Key('pos-missing-0')), findsOneWidget, reason: '停在那一杯，沒有送出');
    for (final g in app.menu.groupsOf(_item(app.menu, '紅茶')).where((g) => g.mustAsk && !g.isSize)) {
      await _tap(tester, find.byKey(Key('pos-opt-0-${g.liveOptions.first.id}')));
    }
    expect(main(), '現金收訖 \$30');
    await tester.pump(const Duration(seconds: 60));
  });

  testWidgets('折扣打錯一位數：30 元的單折 88，打的時候就擋、說最多折多少；拿掉餐點變成折太多的，主按鈕也先叫人改（A03）', (tester) async {
    final app = await _pump(tester, home: (m) => Scaffold(body: PosScreen(membership: m)));
    String main() => tester.widget<Text>(find.descendant(of: find.byKey(const Key('pos-checkout')), matching: find.byType(Text))).data!;
    Future<void> cup(int at, String name) async {
      await _tap(tester, _size(app.menu, name, '中杯'));
      for (final g in app.menu.groupsOf(_item(app.menu, name)).where((g) => g.mustAsk && !g.isSize)) {
        await _tap(tester, find.byKey(Key('pos-opt-$at-${g.liveOptions.first.id}')));
      }
    }

    await cup(0, '紅茶'); // 30
    await _tap(tester, find.byKey(const Key('pos-extra')), 3);
    await _tap(tester, find.byKey(const Key('pos-disc-custom')));
    await tester.enterText(find.byKey(const Key('pos-disc-input')), '88');
    await _tap(tester, find.byKey(const Key('pos-disc-ok')));
    expect(find.text('這張單 \$30，最多折 \$29；不收錢請按「招待」'), findsOneWidget);
    expect(find.byKey(const Key('pos-disc-input')), findsOneWidget, reason: '還在打折扣的視窗，沒有套用');
    await tester.enterText(find.byKey(const Key('pos-disc-input')), '8');
    await _tap(tester, find.byKey(const Key('pos-disc-ok')));
    await _tap(tester, find.text('好了'), 3);
    expect(main(), '現金收訖 \$22');
    // 先折 40（兩杯的時候沒問題），再拿掉一杯：不會變成「送出・不用收錢」
    await cup(1, '珍珠奶茶'); // 30 + 50
    await _tap(tester, find.byKey(const Key('pos-extra')), 3);
    await _tap(tester, find.byKey(const Key('pos-disc-custom')));
    await tester.enterText(find.byKey(const Key('pos-disc-input')), '40');
    await _tap(tester, find.byKey(const Key('pos-disc-ok')));
    await _tap(tester, find.text('好了'), 3);
    expect(main(), '現金收訖 \$40');
    await _tap(tester, find.byKey(const Key('pos-cart-summary')));
    await _tap(tester, find.byKey(const Key('pos-minus-1')));
    expect(main(), '折扣比這張單多，先改折扣');
    await _tap(tester, find.byKey(const Key('pos-checkout')));
    await tester.enterText(find.byKey(const Key('pos-disc-input')), '10');
    await _tap(tester, find.byKey(const Key('pos-disc-ok')));
    expect(main(), '現金收訖 \$20');
    await tester.pump(const Duration(seconds: 60));
  });

  testWidgets('打勾的同時剛好在重讀：慢回來的舊資料不會把勾蓋掉', (tester) async {
    final app = await _pump(tester, size: const Size(1180, 820), home: (m) => PosScreen(membership: m, full: true),
        before: (repo, menu) => repo.posCreateOrder(_store,
            clientKey: 'a', source: 'counter', dine: 'out', lines: [_cup(menu, '紅茶'), _cup(menu, '奶茶')]));
    final day = await tester.runAsync(() => app.repo.businessDate(_store));
    final lines = (await tester.runAsync(() => app.repo.posOrders(_store, day!)))!.single.lines;
    Finder done(int i) => find.descendant(of: find.byKey(Key('pos-tick-1-${lines[i].id}')), matching: find.byIcon(Icons.check_circle));
    app.repo.slow = Completer();
    final reading = _refresh(tester); // 這一次讀到的是還沒打勾的
    await _settle(tester);
    await _tap(tester, find.byKey(Key('pos-tick-1-${lines[0].id}')), 2);
    expect(done(0), findsOneWidget);
    app.repo.slow!.complete();
    app.repo.slow = null;
    await tester.runAsync(() => reading);
    await _settle(tester, 1);
    expect(done(0), findsOneWidget, reason: '剛打的勾還在');
    // 下一次重讀拿到的是新的：別台改回來也看得到
    await tester.runAsync(() => app.repo.posItemDone(lines[0].id, false));
    await tester.runAsync(() => _refresh(tester));
    await _settle(tester, 1);
    expect(done(0), findsNothing);
    await tester.pump(const Duration(seconds: 60));
  });

  testWidgets('整晚開著的平板：重讀單子時菜單也重讀，昨天賣完的今天恢復了看得到', (tester) async {
    final app = await _pump(tester, home: (m) => Scaffold(body: PosScreen(membership: m)),
        before: (repo, menu) => repo.setPosSoldOut('item', _item(menu, '紅茶').id, true));
    expect(find.text('賣完'), findsOneWidget);
    await tester.runAsync(() => app.repo.setPosSoldOut('item', _item(app.menu, '紅茶').id, false)); // 資料庫自己恢復
    await tester.runAsync(() => _refresh(tester));
    await _settle(tester, 1);
    expect(find.text('賣完'), findsNothing);
    expect(_size(app.menu, '紅茶', '大杯'), findsOneWidget);
    await tester.pump(const Duration(seconds: 60));
  });

  testWidgets('打開明細：選項先收起來、整張單看得到；「收起來」一直在上面', (tester) async {
    final app = await _pump(tester, home: (m) => Scaffold(body: PosScreen(membership: m)));
    for (final n in ['紅茶', '綠茶', '烏龍茶', '奶茶']) {
      await _tap(tester, _size(app.menu, n, '大杯'));
    }
    await _tap(tester, find.byKey(const Key('pos-cart-summary')));
    for (var i = 0; i < 4; i++) {
      expect(find.byKey(Key('pos-group-$i-${app.menu.plainGroups.first.id}')), findsNothing, reason: '選項收起來（第 $i 樣）');
    }
    expect(find.byKey(const Key('pos-line-0')), findsOneWidget);
    expect(find.byKey(const Key('pos-line-2')), findsOneWidget, reason: '三樣以上一起看得到');
    final head = tester.getRect(find.byKey(const Key('pos-cart-collapse')));
    await tester.drag(find.byKey(const Key('pos-line-1')), const Offset(0, -120));
    await _settle(tester, 1);
    expect(tester.getRect(find.byKey(const Key('pos-cart-collapse'))), head, reason: '往下捲也還在');
    await _tap(tester, find.byKey(const Key('pos-cart-collapse')));
    expect(find.byKey(const Key('pos-line-0')), findsNothing);
    await tester.pump(const Duration(seconds: 60));
  });

  testWidgets('平板：這台只看奶茶——只剩那兩張、別台的寫幾樣、上面的張數跟著算、沒有收錢的', (tester) async {
    final app = await _pump(tester, size: const Size(1180, 820), home: (m) => PosScreen(membership: m, full: true),
        before: (repo, menu) async {
      await repo.posCreateOrder(_store, clientKey: 'a', source: 'counter', dine: 'out', lines: [_cup(menu, '紅茶'), _cup(menu, '奶茶')]);
      await repo.posCreateOrder(_store, clientKey: 'b', source: 'counter', dine: 'out', lines: [_cup(menu, '綠茶')]);
      await repo.posCreateOrder(_store, clientKey: 'c', source: 'counter', dine: 'out', lines: [_cup(menu, '珍珠奶茶')]);
    });
    final menu = app.menu;
    expect(find.textContaining('製作中 3 張'), findsOneWidget);
    expect(find.byKey(const Key('pos-unpaid-jump')), findsOneWidget);
    await _tap(tester, find.byKey(const Key('pos-full-menu')), 3);
    await _tap(tester, find.byKey(const Key('pos-station')), 3);
    final cat = menu.categories.firstWhere((c) => c.name == '奶茶');
    await _tap(tester, find.byKey(Key('pos-station-${cat.id}')));
    await _tap(tester, find.byKey(const Key('pos-station-ok')), 3);
    expect(find.byKey(const Key('pos-order-1')), findsOneWidget);
    expect(find.byKey(const Key('pos-order-2')), findsNothing, reason: '綠茶那張跟這台沒關係');
    expect(find.byKey(const Key('pos-order-3')), findsOneWidget);
    expect(find.textContaining('另外 1 樣別台做'), findsOneWidget);
    expect(find.textContaining('製作中 2 張'), findsOneWidget, reason: '上面那一列只數自己的');
    expect(find.byKey(const Key('pos-unpaid-jump')), findsNothing, reason: '做飲料那台不收錢');
    // 這站好了：從這台收走，整張單還在做（紅茶那台還沒好）
    await _tap(tester, find.text('這站好了').first, 5);
    expect(find.byKey(const Key('pos-order-1')), findsNothing);
    final day = await tester.runAsync(() => app.repo.businessDate(_store));
    final o = (await tester.runAsync(() => app.repo.posOrders(_store, day!)))!.firstWhere((o) => o.number == 1);
    expect([for (final l in o.lines) '${l.name} ${l.done}'], ['紅茶 false', '奶茶 true']);
    expect(o.status, 'open', reason: '整張單還沒好，別台照樣看得到');
    await tester.pump(const Duration(seconds: 60));
  });

  testWidgets('合計：兩樣餐點同名，按其中一張的「都好了」只勾那一樣（Codex P2）', (tester) async {
    final app = await _pump(tester, size: const Size(1180, 820), home: (m) => PosScreen(membership: m, full: true),
        before: (repo, menu) async {
      final other = menu.categories.firstWhere((c) => c.name == '其他').id;
      await repo.savePosItem(_store, name: '珍珠奶茶', price: 80, categoryId: other);
      final now = await repo.posMenu(_store);
      final special = now.items.firstWhere((i) => i.name == '珍珠奶茶' && i.categoryId == other);
      await repo.posCreateOrder(_store, clientKey: 'a', source: 'counter', dine: 'out', lines: [
        _cup(menu, '珍珠奶茶'),
        PosDraftLine(itemId: special.id, name: special.name, unitPrice: 0, qty: 2),
      ]);
    });
    expect(find.text('合計 3 份'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('pos-tab-totals')), 2);
    final done = find.byKey(const Key('pos-total-done-珍珠奶茶'));
    expect(done, findsNWidgets(2));
    await _tap(tester, done.first, 4);
    final day = await tester.runAsync(() => app.repo.businessDate(_store));
    final o = (await tester.runAsync(() => app.repo.posOrders(_store, day!)))!.single;
    expect([for (final l in o.lines) '${l.qty} ${l.done}'], ['1 true', '2 false']);
    expect(done, findsOneWidget, reason: '另一樣還留在合計上');
    await tester.pump(const Duration(seconds: 60));
  });

  testWidgets('菜單：餐點、分類、選項三頁；一樣餐點分中杯大杯；飲料店的「做成套餐」放最下面', (tester) async {
    final app = await _pump(tester, home: (m) => PosMenuScreen(membership: m), size: const Size(420, 3000));
    expect(find.text('餐點 18'), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const Key('pos-combo-new'))).dy,
        greaterThan(tester.getTopLeft(find.byKey(Key('pos-item-row-${_item(app.menu, '提袋').id}'))).dy));
    final bag = _item(app.menu, '提袋');
    await _tap(tester, find.byKey(Key('pos-item-row-${bag.id}')), 4);
    await _tap(tester, find.byKey(const Key('pos-item-sizes')));
    await tester.enterText(find.byKey(const Key('pos-size-name-0')), '小');
    await tester.enterText(find.byKey(const Key('pos-size-price-0')), '1');
    await tester.enterText(find.byKey(const Key('pos-size-name-1')), '大');
    await tester.enterText(find.byKey(const Key('pos-size-price-1')), '3');
    await _tap(tester, find.byKey(const Key('pos-item-save')), 5);
    final menu = (await tester.runAsync(() => app.repo.posMenu(_store)))!;
    expect([for (final z in menu.sizesOf(_item(menu, '提袋'))) '${z.option.name} ${z.price}'], ['小 1', '大 3']);
    await _tap(tester, find.text('選項 4'));
    expect(find.byKey(Key('pos-group-row-${menu.plainGroups.first.id}')), findsOneWidget);
    expect(find.text('大小'), findsNothing, reason: '大小杯跟著餐點，不在選項裡管');
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('打烊點現金：點單收的錢已經算好，填抽屜裡點到多少就知道差多少', (tester) async {
    final app = await _pump(tester,
        before: (repo, menu) => repo.posCheckout(_store,
            clientKey: 'k', dine: 'out', pay: 'cash', received: 100, lines: [_cup(menu, '珍珠奶茶')]));
    await _tap(tester, find.text('點單').last, 5);
    await _tap(tester, find.byKey(const Key('pos-day')), 5);
    expect(find.text('打烊點現金'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('pos-day-count')));
    await _tap(tester, find.byKey(const Key('pos-day-count')), 5);
    // 先只放點現金那一段：收款方式、營收分類都收起來
    expect(find.byKey(const Key('cash-counted')), findsOneWidget);
    expect(find.text('收款方式'), findsNothing);
    expect(find.text('應該要有'), findsOneWidget);
    await _tap(tester, find.text('存好'));
    expect(find.textContaining('填一下抽屜裡點到多少現金'), findsOneWidget, reason: '沒填不會存');
    await tester.enterText(find.byKey(const Key('cash-counted')), '45');
    await tester.pump();
    expect(find.text('短收'), findsOneWidget);
    await _tap(tester, find.text('存好'), 6);
    expect(find.textContaining('短收 \$5'), findsOneWidget);
    expect(find.text('點過現金了・少 \$5'), findsOneWidget);
    final day = await tester.runAsync(() => app.repo.businessDate(_store));
    final e = (await tester.runAsync(() => app.repo.revenueEntryFor(_store, day!)))!;
    expect([e.received, e.cashCounted, e.cashDiff], [50, 45, -5], reason: '點單記的營收不動，只多了點到的現金');
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('手機通知：帳號底下每一家都是點單才不列訂位；有一家在收訂位、或問不到就照列（Codex P2）', (tester) async {
    StoreFeatures.remember('second', '二樓茶館', const StoreFeatures(storeKind: 'drink')); // 店型一樣能用點單
    for (final (second, listed) in [(null, false), ('pos', false), ('booking', true), ('?', true)]) {
      await _pump(tester, second: second, size: const Size(390, 1800), home: (_) => const PushSettingsScreen());
      await _settle(tester);
      expect(find.text('每日營運摘要'), findsOneWidget, reason: '$second');
      expect(find.text('訂位待確認'), listed ? findsOneWidget : findsNothing, reason: '$second');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('方案與付款：兩家店一家點單、一家收訂位，到期和刪除兩種都寫；都是點單就不提訂位', (tester) async {
    for (final (second, booking) in [('booking', true), ('pos', false)]) {
      await _pump(tester, second: second, size: const Size(390, 4200), home: (m) => PlanScreen(membership: m));
      await _settle(tester);
      expect(find.textContaining('點單、掃碼點餐也先停'), findsOneWidget, reason: second);
      expect(find.textContaining('客人的線上訂位頁暫停'), booking ? findsOneWidget : findsNothing, reason: second);
      expect(find.textContaining(booking ? '只能看、線上訂位、點單、掃碼點餐停止' : '只能看、點單、掃碼點餐停止'), findsOneWidget, reason: second);
      expect(find.textContaining('試用結束 14 天後'), booking ? findsOneWidget : findsNothing, reason: second);
      await _tap(tester, find.widgetWithText(OutlinedButton, '刪除店家…'));
      expect(find.text(booking ? '馬上變成只能看，線上訂位、點單和客人掃碼點餐都停止（已經訂好的不會自動取消）' : '馬上變成只能看，點單和客人掃碼點餐都停止'), findsOneWidget,
          reason: second);
      await _tap(tester, find.text('不刪了'));
      // 只關這一家（點單）：不提訂位
      expect(find.textContaining('這家只能看、匯出，點單、掃碼點餐停止'), findsOneWidget, reason: second);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('方案與付款：三種付法各多少、省多少；兩家店分店照月數算、不打折（老闆 2026-12-28）', (tester) async {
    for (final (second, prices, note) in [
      (null, [r'$990', r'$2,640', r'$9,900'], r'每多一家分店，每月多 $690。'),
      ('booking', [r'$1,680', r'$4,710', r'$18,180'], r'第一家店 $990／$2,640／$9,900，分店每家每月 $690。'),
    ]) {
      await _pump(tester, second: second, size: const Size(360, 4200), home: (m) => PlanScreen(membership: m));
      await _settle(tester);
      for (final t in ['一個月', '三個月', '一年', ...prices, r'省 $330', r'省 $1,980', note]) {
        expect(find.text(t), findsOneWidget, reason: '$second $t');
      }
      expect(find.textContaining('已付的不退，可以用到付到的那天'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('正職、兼職一打開就是點單，不是總覽', (tester) async {
    for (final role in [Role.staff, Role.parttime]) {
      await _pump(tester, role: role);
      expect(find.byType(PosScreen), findsOneWidget, reason: '$role');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 60));
    }
  });
}
