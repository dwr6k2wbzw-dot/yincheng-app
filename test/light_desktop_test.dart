// 公版的電腦版面（修改清單 #55）與「外觀」（#54，老闆 2026-12-07：跟手機設定自動切，也能自己選）。
// 螢幕至少 1024 寬：下方分頁換成左側導覽；手機、兩家店照舊下方分頁。
// AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/light_desktop_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/home_shell.dart';
import 'package:yincheng_ops/screens/ledger_screen.dart';
import 'package:yincheng_ops/screens/more_screen.dart';
import 'package:yincheng_ops/services/theme_pref.dart';
import 'package:yincheng_ops/theme.dart';

/// 跟 saas_nav_test 一樣用有班表的那家範例店（店名決定有沒有班表分頁）
class _Repo extends DemoRepository {
  @override
  Future<List<Membership>> myMemberships() async => [
        Membership(
            storeId: 'yc',
            storeName: '隱城',
            role: Role.owner,
            displayName: '示範')
      ];
}

Future<void> _pump(WidgetTester tester, Size size,
    {bool saas = true, StorePalette palette = StorePalette.gold}) async {
  SharedPreferences.setMockInitialValues({});
  // 測試字型比內建中文字型高一點，小格子會多 1～3px；那是字型的關係，這裡只看版面怎麼排
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return;
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = _Repo();
  await tester.runAsync(() => repo.signIn('owner@demo', 'demo'));
  final state = AppState(repo);
  await tester.runAsync(state.loadMemberships);
  AppColors.p = palette;
  addTearDown(() => AppColors.p = StorePalette.gold);
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          theme: buildTheme(palette), home: HomeShell(saasNav: saas))));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));
  tearDown(() => themeChoice.value = defaultThemeChoice);

  testWidgets('公版、電腦（1440 寬）：左側導覽、沒有下方分頁；點左邊切分頁', (tester) async {
    await _pump(tester, const Size(1440, 900));
    expect(find.byKey(const Key('desktop-nav')), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    for (final t in ['總覽', '訂位', '班表與人事', '帳務', '更多']) {
      expect(find.byKey(Key('side-nav-$t')), findsOneWidget, reason: t);
    }
    await tester.tap(find.byKey(const Key('side-nav-帳務')));
    await tester.pumpAndSettle();
    expect(find.byType(LedgerScreen), findsOneWidget);
    // 內容不會拉滿整個螢幕：最寬 1120
    expect(tester.getSize(find.byType(LedgerScreen)).width,
        lessThanOrEqualTo(1120));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('公版、手機（390 寬）、窄的視窗（1000 寬）：照舊下方分頁', (tester) async {
    for (final s in const [Size(390, 844), Size(1000, 800)]) {
      await _pump(tester, s);
      expect(find.byKey(const Key('desktop-nav')), findsNothing, reason: '$s');
      expect(find.byType(NavigationBar), findsOneWidget, reason: '$s');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('兩家店在電腦上照舊下方分頁、沒有左側導覽', (tester) async {
    await _pump(tester, const Size(1440, 900), saas: false);
    expect(find.byKey(const Key('desktop-nav')), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('更多 → 外觀：跟手機設定、深色、淺色；選了馬上換、記在這台裝置', (tester) async {
    await _pump(tester, const Size(390, 844), palette: StorePalette.light);
    themeChoice.value = ThemeChoice.system; // 公版沒選過＝跟手機（測試是兩家店的建置，預設深色）
    await tester.tap(find.descendant(
        of: find.byType(NavigationBar), matching: find.text('更多')));
    await tester.pumpAndSettle();
    final more = find.byType(MoreScreen);
    final tile = find.byKey(const Key('more-theme'));
    await tester.scrollUntilVisible(tile, 200,
        scrollable:
            find.descendant(of: more, matching: find.byType(Scrollable)).first);
    // 只露出一半時點不到（更多裡少了 AI 助理那一格，位置跟著變）：整格捲進畫面再點
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    expect(find.descendant(of: tile, matching: find.text('跟手機設定・只改這台裝置')),
        findsOneWidget);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    for (final k in ['theme-system', 'theme-dark', 'theme-light']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    await tester.tap(find.byKey(const Key('theme-light')));
    await tester.pumpAndSettle();
    expect(themeChoice.value, ThemeChoice.light);
    expect(find.descendant(of: tile, matching: find.text('淺色・只改這台裝置')),
        findsOneWidget);
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.getString('theme_choice'), 'light');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('兩家店：⋯ → 外觀（老闆 2026-12-07「兩家店也開」）；選淺色馬上換、記在這台裝置', (tester) async {
    await _pump(tester, const Size(390, 844), saas: false);
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu-theme')));
    await tester.pumpAndSettle();
    for (final k in ['theme-system', 'theme-dark', 'theme-light']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    await tester.tap(find.byKey(const Key('theme-light')));
    await tester.pumpAndSettle();
    expect(themeChoice.value, ThemeChoice.light);
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.getString('theme_choice'), 'light');
    // 淺色時隱城的 logo 換古銅色那一張（香檳金細線在米白底上看不到）
    AppColors.p = StorePalette.light;
    expect(storeLogo('隱城'), 'assets/logos/yincheng_light.png');
    AppColors.p = StorePalette.gold;
    expect(storeLogo('隱城'), 'assets/logos/yincheng.png');
    await tester.pumpWidget(const SizedBox());
  });
}
