// 拍菜單建菜單的畫面（ops 0376，老闆 2026-12-25「拍菜單建菜單也順便一起做」）。
// 由 pos_small_saas_screen_test.dart 帶進去跑（PR 檢查本來就有那一支）：
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/pos_small_saas_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pos_menu_photo.dart';
import 'package:yincheng_ops/screens/pos_menu_photo_screen.dart';
import 'package:yincheng_ops/screens/pos_menu_screen.dart';
import 'package:yincheng_ops/screens/pos_setup_screen.dart';
import 'package:yincheng_ops/theme.dart';

const _store = 'demo-new';

/// 一張 1×1 的圖：畫面只要打得開就好，讀的內容是示範版準備好的
const _png = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

/// [next]＝下一次讀的結果（null＝示範版的那一份）；例外就是讀不到
class _Repo extends DemoRepository {
  Object? next;
  Role role = Role.owner;
  int reads = 0;
  @override
  Future<String> storeOrderMode(String storeId) async => 'pos';
  @override
  Future<List<Membership>> myMemberships() async => [Membership(storeId: _store, storeName: '巷口早餐', role: role, displayName: '老闆')];
  @override
  Future<PosMenuReading> readMenuPhoto(String storeId, String image) async {
    reads++;
    final n = next;
    next = null;
    if (n is PosMenuReading) return n;
    if (n != null) throw n;
    return super.readMenuPhoto(storeId, image);
  }
}

Future<void> _settle(WidgetTester tester, [int times = 3]) async {
  for (var i = 0; i < times; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

/// 示範版讀一張要 1.6 秒
Future<void> _read(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 1700));
  await _settle(tester);
}

Future<_Repo> _pump(WidgetTester tester, {bool menu = false, Role role = Role.owner, required Widget Function(Membership m) page}) async {
  SharedPreferences.setMockInitialValues({});
  await initializeDateFormatting('zh_TW');
  // 測試字型比內建中文字型高一點，小格子會多 1～3px，跟這裡要看的無關
  final keep = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed') || d.exceptionAsString().contains('ListTile background color')) return;
    keep?.call(d);
  };
  addTearDown(() => FlutterError.onError = keep);
  addTearDown(() => menuPhotoPicker = null);
  tester.view.physicalSize = const Size(390, 844) * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final repo = _Repo()..role = role;
  await tester.runAsync(() async {
    await repo.signIn('new@demo', 'demo');
    await repo.signupCreateStore('巷口早餐', '老闆', kind: 'other');
    if (menu) {
      final cat = await repo.savePosCategory(_store, name: '蛋餅');
      await repo.savePosItem(_store, name: '原味蛋餅', price: 25, categoryId: cat);
    }
  });
  final state = AppState(repo);
  await tester.runAsync(state.loadMemberships);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
  final m = state.current!;
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: Scaffold(
              body: Builder(
                  builder: (c) => TextButton(onPressed: () => Navigator.push(c, MaterialPageRoute<void>(builder: (_) => page(m))), child: const Text('打開')))))));
  await tester.tap(find.text('打開'));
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

Future<void> _end(WidgetTester tester) => tester.pump(const Duration(seconds: 60));

void menuPhotoScreens() {
  testWidgets('新店：拍一張、對過、缺的價錢補上才加得進去，直接到第 3 步', (tester) async {
    final repo = await _pump(tester, page: (m) => PosSetupScreen(membership: m));
    final from = <bool>[];
    menuPhotoPicker = ({required bool fromLibrary}) async {
      from.add(fromLibrary);
      return _png;
    };
    await _key(tester, 'pos-tpl-photo');
    await _key(tester, 'menu-photo-camera', 1);
    expect(find.text('正在讀菜單，大約半分鐘'), findsOneWidget);
    await _read(tester);
    expect(from, [false], reason: '拍照是開相機');
    expect(find.text('讀到 12 樣，對一下再加'), findsOneWidget);
    VoidCallback? save() => tester.widget<FilledButton>(find.byKey(const Key('menu-photo-save'))).onPressed;
    expect(save(), isNull, reason: '有一樣沒讀到價錢');
    expect(find.text('1 樣還沒填好，1 樣看不太清楚'), findsOneWidget);
    // 「去看」直接跳到那一樣、游標放好
    expect(find.text('價錢沒填').hitTestable(), findsNothing);
    await _key(tester, 'menu-photo-todo');
    expect(find.text('價錢沒填').hitTestable(), findsOneWidget);
    await tester.enterText(find.byKey(const Key('menu-photo-price-11')), '50');
    await _settle(tester, 1);
    expect(find.text('1 樣看不太清楚'), findsOneWidget);
    expect(save(), isNotNull, reason: '看不清楚的只提醒，不擋');
    await _key(tester, 'menu-photo-todo');
    await _key(tester, 'menu-photo-right-2');
    expect(find.byKey(const Key('menu-photo-todo')), findsNothing, reason: '看過了、按「沒有錯」就不再提醒');
    // 不要的拿掉、品名改掉
    await _key(tester, 'menu-photo-on-6');
    await tester.enterText(find.byKey(const Key('menu-photo-name-0')), '招牌蛋餅');
    await _settle(tester, 1);
    expect(find.text('加進菜單（11 樣）'), findsOneWidget);
    expect((await tester.runAsync(() => repo.posMenu(_store)))!.items, isEmpty, reason: '按下去之前都還沒加');
    await _key(tester, 'menu-photo-save', 6);
    expect(find.text('收錢習慣'), findsOneWidget);
    final names = [for (final i in (await tester.runAsync(() => repo.posMenu(_store)))!.items) i.name];
    expect(names.length, 11);
    expect(names, containsAll(['招牌蛋餅', '現榨柳橙汁']));
    expect(names, isNot(contains('花生厚片')));
    await _end(tester);
  });

  testWidgets('沒選照片、讀不到、不是菜單：留在原地說為什麼，再拍就好', (tester) async {
    final repo = await _pump(tester, page: (m) => PosMenuPhotoScreen(membership: m));
    menuPhotoPicker = ({required bool fromLibrary}) async => null;
    await _key(tester, 'menu-photo-library');
    expect(repo.reads, 0);
    menuPhotoPicker = ({required bool fromLibrary}) async => _png;
    repo.next = Exception('message: 這家店今天拍菜單的次數用完了（一天 30 張），明天再試或先自己打,');
    await _key(tester, 'menu-photo-library');
    expect(find.textContaining('一天 30 張'), findsOneWidget);
    repo.next = const PosMenuReading([], notes: '這張看起來是收據，不是菜單');
    await _key(tester, 'menu-photo-library');
    expect(find.text('這張看起來是收據，不是菜單'), findsOneWidget);
    expect(find.byKey(const Key('menu-photo-camera')), findsOneWidget);
    await _key(tester, 'menu-photo-library', 1);
    await _read(tester);
    expect(find.byKey(const Key('menu-photo-count')), findsOneWidget, reason: '再拍一次就讀到了');
    await _end(tester);
  });

  testWidgets('已經有菜單的店：同名的不重複加、寫現在賣多少；又拍一張接在後面；沒存先問', (tester) async {
    final repo = await _pump(tester, menu: true, page: (m) => PosMenuScreen(membership: m));
    menuPhotoPicker = ({required bool fromLibrary}) async => _png;
    await _key(tester, 'pos-menu-photo');
    repo.next = PosMenuReading([PosMenuDraft(category: '蛋餅', name: '原味蛋餅', price: 30), PosMenuDraft(category: '蛋餅', name: '起司蛋餅', price: 40)]);
    await _key(tester, 'menu-photo-camera', 4);
    expect(find.text(r'菜單本來就有（$25），不會重複加'), findsOneWidget);
    expect(find.text('加進菜單（1 樣）'), findsOneWidget);
    // 又拍一張
    repo.next = PosMenuReading([PosMenuDraft(category: '蛋餅', name: '起司蛋餅', price: 99), PosMenuDraft(category: '湯', name: '玉米湯', price: 30)]);
    await _key(tester, 'menu-photo-more');
    await _tap(tester, find.text('從相簿選'), 5);
    expect(find.text('讀到 3 樣，對一下再加'), findsOneWidget);
    expect(find.text('加進菜單（2 樣）'), findsOneWidget);
    // 沒存就離開：先問
    await tester.pageBack();
    await _settle(tester);
    expect(find.text('還沒儲存，要離開嗎？'), findsOneWidget);
    await _tap(tester, find.text('留下來'));
    await _key(tester, 'menu-photo-save', 6);
    final m = (await tester.runAsync(() => repo.posMenu(_store)))!;
    expect({for (final i in m.items) i.name: i.price}, {'原味蛋餅': 25, '起司蛋餅': 40, '玉米湯': 30});
    expect(find.text('玉米湯'), findsOneWidget, reason: '回到菜單，新的看得到');
    await _end(tester);
  });

  testWidgets('正職看菜單：沒有「拍菜單」', (tester) async {
    await _pump(tester, menu: true, role: Role.staff, page: (m) => PosMenuScreen(membership: m));
    expect(find.byKey(const Key('pos-menu-photo')), findsNothing);
    await _end(tester);
  });
}
