// 桌況、同一桌一起收、分開付一個一個收的畫面（ops 0375，老闆 2026-12-25「動手」）。
// 由 pos_money_saas_screen_test.dart 帶進去跑（PR 檢查本來就有那一支）：
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/pos_money_saas_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/screens/pos_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/common.dart' show SelectChip;

const _store = 'shop-tables';

/// 8 張桌子、每一種樣子都有的早餐店。[old]＝資料庫還沒 0375；[lost]＝下一次收錢有收到、可是回應沒回來
class _Repo extends DemoRepository {
  _Repo({this.old = false, this.role = Role.owner});
  final bool old;
  final Role role;
  bool lost = false;
  final keys = <String>[];

  @override
  Future<String> storeOrderMode(String storeId) async => 'pos';

  @override
  Future<List<Membership>> myMemberships() async => [Membership(storeId: _store, storeName: '巷口早餐', role: role, displayName: '老闆')];

  @override
  Future<PosCollected> posCollect(String key, String method, List<PosShare> shares, {int? received}) async {
    keys.add(key);
    final r = await super.posCollect(key, method, shares, received: received);
    if (lost) {
      lost = false;
      throw Exception('ClientException: Failed to fetch');
    }
    return r;
  }

  PosOrder _was(PosOrder o) => PosOrder(
      id: o.id, bizDate: o.bizDate, paidBizDate: o.paidBizDate, paidAt: o.paidAt, number: o.number, source: o.source, dine: o.dine, tableName: o.tableName,
      status: o.status, makeStatus: o.makeStatus, payStatus: o.payStatus, payMethod: o.payMethod, total: o.total, itemCount: o.itemCount,
      createdAt: o.createdAt, lines: o.lines, updatedAt: o.updatedAt, tableId: o.tableId, pays: o.pays);

  @override
  Future<List<PosOrder>> posOrders(String storeId, DateTime bizToday) async {
    final list = await super.posOrders(storeId, bizToday);
    return old ? [for (final o in list) _was(o)] : list;
  }

  @override
  Future<List<PosOrder>> posOrdersChanged(String storeId, DateTime since) async {
    final list = await super.posOrdersChanged(storeId, since);
    return old ? [for (final o in list) _was(o)] : list;
  }
}

Future<void> _settle(WidgetTester tester, [int times = 3]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<_Repo> _pump(WidgetTester tester, {bool old = false, Role role = Role.owner, Size size = const Size(390, 1400)}) async {
  SharedPreferences.setMockInitialValues({});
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
  final repo = _Repo(old: old, role: role);
  await tester.runAsync(() async {
    await repo.signIn('demo', 'demo');
    repo.demoSeedTables(_store);
  });
  final state = AppState(repo);
  await tester.runAsync(state.loadMemberships);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
  await tester.pumpWidget(AppScope(
      state: state, child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: PosScreen(membership: state.current!)))));
  await _settle(tester);
  return repo;
}

Future<void> _tap(WidgetTester tester, Finder f, [int times = 3]) async {
  expect(f, findsOneWidget);
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester, times);
}

Future<void> _key(WidgetTester tester, String key, [int times = 3]) => _tap(tester, find.byKey(Key(key)), times);

/// 看單那幾格是左右滑的：還沒滑到的先滑過去
Future<void> _tab(WidgetTester tester, String key) async {
  final view = find.descendant(of: find.byKey(const Key('pos-view')), matching: find.textContaining('看單'));
  if (find.byKey(const Key('pos-tab-active')).evaluate().isEmpty && find.byKey(Key(key)).evaluate().isEmpty) await _tap(tester, view);
  await _key(tester, key);
}

Future<PosOrder> _order(WidgetTester tester, _Repo repo, int no) async =>
    (await tester.runAsync(() async => repo.posOrders(_store, await repo.businessDate(_store))))!.firstWhere((o) => o.number == no);

String _textOf(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(Key(key))).data!;

Future<void> _end(WidgetTester tester) => tester.pump(const Duration(seconds: 60));

void tableBillScreens() {
  testWidgets('桌況：每桌現在怎樣；點空桌幫那桌點餐，送好了回桌況', (tester) async {
    final repo = await _pump(tester);
    await _tab(tester, 'pos-tab-tables');
    Finder inTile(String t, String text) => find.descendant(of: find.byKey(Key('pos-table-tile-$t')), matching: find.text(text));
    expect(inTile('A1', '在做'), findsOneWidget);
    expect(inTile('A2', '等接單'), findsOneWidget);
    expect(inTile('A3', '好了還沒收'), findsOneWidget);
    final a3 = (await _order(tester, repo, 2)).total + (await _order(tester, repo, 4)).total;
    expect(inTile('A3', '\$$a3'), findsOneWidget, reason: '兩張單加起來');
    expect(inTile('A4', '空桌'), findsOneWidget);
    expect(inTile('B1', '用餐中'), findsOneWidget);
    expect(find.textContaining('空 3 桌・還沒收'), findsOneWidget);
    // 桌子排在後面、選桌子那一排還沒滑到的：進來時自己捲到看得見
    await _key(tester, 'pos-table-tile-B4');
    expect(tester.widget<SelectChip>(find.byKey(const Key('pos-table-B4'))).selected, isTrue);
    expect(find.byKey(const Key('pos-table-B4')).hitTestable(), findsOneWidget);
    await _tab(tester, 'pos-tab-tables');
    await _key(tester, 'pos-table-tile-A4');
    expect(tester.widget<SelectChip>(find.byKey(const Key('pos-table-A4'))).selected, isTrue, reason: '桌號先選好了');
    final m = (await tester.runAsync(() => repo.posMenu(_store)))!;
    await _key(tester, 'pos-item-${m.items.firstWhere((i) => i.name == '原味蛋餅').id}');
    expect(find.textContaining('送出・稍後收'), findsWidgets, reason: '坐著的客人通常吃完才收');
    await _key(tester, 'pos-checkout', 5);
    expect(find.byKey(const Key('pos-tables')), findsOneWidget, reason: '回桌況看下一桌');
    expect(inTile('A4', '在做'), findsOneWidget);
    final o = await _order(tester, repo, 7);
    expect((o.dine, o.tableName, o.isUnpaid), ('in', 'A4', true));
    await _end(tester);
  });

  testWidgets('桌況：A3 點了兩次一次收完，按清桌就空出來', (tester) async {
    final repo = await _pump(tester);
    await _tab(tester, 'pos-tab-tables');
    await _key(tester, 'pos-table-tile-A3');
    expect(find.textContaining('A3・好了還沒收・坐 32 分'), findsOneWidget);
    await _key(tester, 'pos-table-pay');
    expect(find.textContaining('第 2 號'), findsWidgets);
    expect(find.textContaining('第 4 號'), findsWidgets, reason: '收款視窗列出是哪兩張');
    await _key(tester, 'pos-pay-go', 5);
    expect([(await _order(tester, repo, 2)).isPaid, (await _order(tester, repo, 4)).isPaid], [true, true]);
    expect(find.descendant(of: find.byKey(const Key('pos-table-tile-A3')), matching: find.text('用餐中')), findsOneWidget);
    await _key(tester, 'pos-table-tile-A3');
    await _key(tester, 'pos-table-clear', 5);
    expect(find.descendant(of: find.byKey(const Key('pos-table-tile-A3')), matching: find.text('空桌')), findsOneWidget);
    await _end(tester);
  });

  testWidgets('待收款：同一桌合成一張，收現一下收兩張，按錯可以復原', (tester) async {
    final repo = await _pump(tester);
    await _tab(tester, 'pos-tab-unpaid');
    expect(find.byKey(const Key('pos-bill-A3')), findsOneWidget);
    expect(_textOf(tester, 'pos-bill-due-A3'), '\$${(await _order(tester, repo, 2)).total + (await _order(tester, repo, 4)).total}');
    await _key(tester, 'pos-bill-cash-A3', 5);
    expect(find.byKey(const Key('pos-bill-A3')), findsNothing);
    expect(find.textContaining('A3 收好了'), findsOneWidget);
    expect((await _order(tester, repo, 4)).isPaid, isTrue);
    await _tap(tester, find.text('復原'), 5);
    expect(find.byKey(const Key('pos-bill-A3')), findsOneWidget);
    expect([(await _order(tester, repo, 2)).isPaid, (await _order(tester, repo, 4)).isPaid], [false, false]);
    await _end(tester);
  });

  testWidgets('分開付：第一位勾兩張單的餐點付現找零，退回一次，第二位付剩下的', (tester) async {
    final repo = await _pump(tester);
    await _tab(tester, 'pos-tab-unpaid');
    await _key(tester, 'pos-bill-split-A3');
    final two = await _order(tester, repo, 2), four = await _order(tester, repo, 4), all = two.total + four.total;
    expect(_textOf(tester, 'pos-collect-due'), '應收 \$$all');
    VoidCallback? go() => tester.widget<FilledButton>(find.byKey(const Key('pos-collect-go'))).onPressed;
    expect(go(), isNull, reason: '還沒勾');
    final egg = two.lines[0].net, tea = four.lines[0].net;
    await _key(tester, 'pos-collect-${two.lines[0].id}'); // 第一張單的火腿蛋餅
    await _key(tester, 'pos-collect-${four.lines[0].id}'); // 第二張單的紅茶
    expect(_textOf(tester, 'pos-collect-sum'), '這位 \$${egg + tea}');
    await _key(tester, 'pos-cash-100');
    await _key(tester, 'pos-collect-go', 5);
    expect(_textOf(tester, 'pos-collect-last'), '收了 \$${egg + tea}，找 \$${100 - egg - tea}');
    expect(_textOf(tester, 'pos-collect-due'), '還差 \$${two.lines[1].net}');
    expect([(await _order(tester, repo, 2)).taken, (await _order(tester, repo, 4)).isPaid], [egg, true], reason: '第 4 號收滿了，第 2 號還差奶茶');
    // 按錯了：退回這一份，兩張都回到還沒收
    await _key(tester, 'pos-collect-back-${repo.keys.single}');
    await _key(tester, 'pos-collect-back-ok', 5);
    expect(_textOf(tester, 'pos-collect-due'), '應收 \$$all');
    expect([(await _order(tester, repo, 2)).taken, (await _order(tester, repo, 4)).isPaid], [0, false]);
    // 平分兩個人：除不盡的差 1 元
    await _tap(tester, find.text('平分'));
    expect(_textOf(tester, 'pos-collect-each'), all.isEven ? '一人 \$${all ~/ 2}' : '一人 \$${all ~/ 2}～\$${all ~/ 2 + 1}');
    await _key(tester, 'pos-collect-go', 5);
    expect(_textOf(tester, 'pos-collect-people'), '1 人');
    await _key(tester, 'pos-collect-go', 5);
    expect(find.byKey(const Key('pos-collect-due')), findsNothing, reason: '收滿了就關掉');
    expect(find.textContaining('A3 收好了'), findsOneWidget);
    final done = [await _order(tester, repo, 2), await _order(tester, repo, 4)];
    expect([for (final o in done) o.isPaid], [true, true]);
    await _end(tester);
  });

  testWidgets('只收其中一張、再按分開付：另一張不會自己跑進來', (tester) async {
    final repo = await _pump(tester);
    await _tab(tester, 'pos-tab-unpaid');
    final two = await _order(tester, repo, 2);
    await _key(tester, 'pos-bill-more-A3');
    await _tap(tester, find.textContaining('只收第 2 號'));
    expect(_textOf(tester, 'pos-pay-total'), '應收 \$${two.total}');
    await _key(tester, 'pos-pay-split');
    expect(_textOf(tester, 'pos-collect-due'), '應收 \$${two.total}');
    await _key(tester, 'pos-collect-all');
    await _key(tester, 'pos-collect-go', 5);
    expect([(await _order(tester, repo, 2)).isPaid, (await _order(tester, repo, 4)).isPaid], [true, false]);
    await _end(tester);
  });

  testWidgets('分開付：網路斷在收到之後，再按一次不會收兩次', (tester) async {
    final repo = await _pump(tester);
    await _tab(tester, 'pos-tab-unpaid');
    await _key(tester, 'pos-bill-split-A3');
    final two = await _order(tester, repo, 2);
    await _key(tester, 'pos-collect-${two.lines[1].id}'); // 奶茶
    repo.lost = true;
    await _key(tester, 'pos-collect-go', 5);
    expect(_textOf(tester, 'pos-collect-error'), contains('不會收兩次'));
    await _key(tester, 'pos-collect-go', 5);
    expect(repo.keys.toSet().length, 1, reason: '送的是同一份');
    final o = await _order(tester, repo, 2);
    expect((o.takes.length, o.taken), (1, o.lines[1].net));
    await _end(tester);
  });

  testWidgets('資料庫還沒 0375：桌況看得到，收錢照舊一張一張', (tester) async {
    await _pump(tester, old: true);
    await _tab(tester, 'pos-tab-unpaid');
    expect(find.byKey(const Key('pos-bill-A3')), findsNothing);
    expect(find.byKey(const Key('pos-more-2')), findsOneWidget);
    expect(find.byKey(const Key('pos-more-4')), findsOneWidget);
    await _key(tester, 'pos-tab-tables');
    await _key(tester, 'pos-table-tile-A3');
    expect(find.byKey(const Key('pos-table-pay')), findsNothing);
    expect(find.byKey(const Key('pos-table-more')), findsOneWidget);
    await _end(tester);
  });
}
