// 公版的版面跟兩家店一樣（老闆 2026-12-09）：下方分頁總覽、營收、帳務、進貨與庫存、班表，
// 訂位從總覽的今日訂位卡進，原本的「更多」分頁收回右上角「⋯」；兼職照舊交接、訂位、班表、庫存。
// AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/saas_nav_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/community.dart';
import 'package:yincheng_ops/data/data_changes.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/member_perms.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/open_api.dart';
import 'package:yincheng_ops/screens/community_screen.dart';
import 'package:yincheng_ops/screens/handover_screen.dart';
import 'package:yincheng_ops/screens/home_shell.dart';
import 'package:yincheng_ops/screens/more_screen.dart' show OpenApiMenuIcon;
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/screens/settings_screen.dart';
import 'package:yincheng_ops/screens/store_doc_ask_screen.dart';
import 'package:yincheng_ops/screens/store_ledger_screen.dart';
import 'package:yincheng_ops/theme.dart';

/// 只有一家店、身分照 [role]（示範帳號沒有兼職可以登入）
class _Repo extends DemoRepository {
  _Repo(this.role, {this.perms = const {}, this.label});
  final Role role;
  final Perms perms;
  final String? label;
  @override
  Future<List<Membership>> myMemberships() async => [
        Membership(
            storeId: 'yc', storeName: '隱城', role: role, displayName: '示範', perms: perms, label: label)
      ];
}

// 使用記憶體替身模擬已開通的正式店，不連線到任何 Supabase 專案。
class _ApiRepo extends _Repo {
  _ApiRepo(super.role);
  @override
  bool isSampleStore(String storeId) => false;
}

class _ApiState extends AppState {
  _ApiState(super.repo);
  @override
  OpenApiClient openApiFor(Membership member) => OpenApiClient.demo(member.storeId);
}

Future<AppState> _pump(WidgetTester tester, Role role,
    {bool saas = true, bool withApi = false, Perms perms = const {}, String? label}) async {
  await tester.pumpWidget(const SizedBox()); // 同一支測試換人看：前一個人停在哪一頁不要帶過來
  SharedPreferences.setMockInitialValues({});
  // 測試字型比內建中文字型高一點，時間軸、班表的小格子會多 1～3px；那是字型的關係，這裡不管（只看分頁怎麼排）
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return;
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = withApi ? _ApiRepo(role) : _Repo(role, perms: perms, label: label);
  await tester.runAsync(() => repo.signIn('owner@demo', 'demo'));
  final state = withApi ? _ApiState(repo) : AppState(repo);
  await tester.runAsync(state.loadMemberships);
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: HomeShell(saasNav: saas))));
  await tester.pumpAndSettle();
  return state;
}

List<String> _tabs(WidgetTester tester) => [
      for (final d in tester.widgetList<NavigationDestination>(
          find.byType(NavigationDestination)))
        d.label
    ];

Future<void> _tapTab(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(
      of: find.byType(NavigationBar), matching: find.text(label)));
  await tester.pumpAndSettle();
}


Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(AppBar), matching: find.byTooltip('更多')));
  await tester.pumpAndSettle();
}

int _selected(WidgetTester tester) =>
    tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('老闆：總覽、訂位、營收、帳務、進貨與庫存、班表（ZG-09：訂位放進下方分頁）；右上角掌櫃客服、交接、通知、⋯', (tester) async {
    await _pump(tester, Role.owner);
    expect(_tabs(tester), ['總覽', '訂位', '營收', '帳務', '進貨與庫存', '班表']);
    final bar = find.byType(AppBar);
    // 掌櫃客服（第 1 輪 B，老闆 2026-12-15）：公版的 AI 助理改名
    // BIZ-1218 #25：公版手機上小掌櫃、交接圖示下面也有字（原本只有滑過才有提示，手機上分不清）
    expect(find.descendant(of: bar, matching: find.text('小燈')), findsOneWidget);
    expect(find.descendant(of: bar, matching: find.text('交接')), findsOneWidget);
    expect(find.descendant(of: bar, matching: find.byTooltip('更多')), findsOneWidget);
    // 帳務是兩家店那一頁（薪資、月結廠商、待匯款、其他支出）
    await _tapTab(tester, '帳務');
    expect(find.byType(StoreLedgerScreen), findsOneWidget);
    // 在帳務分頁打開客服：帶「帳務」過去（客服先照這一頁回答）
    await tester.tap(find.descendant(of: bar, matching: find.text('小燈')));
    await tester.pumpAndSettle();
    expect(tester.widget<StoreDocAskScreen>(find.byType(StoreDocAskScreen)).screen, '帳務');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('訂位從總覽的今日訂位卡進', (tester) async {
    await _pump(tester, Role.owner);
    final card = find.byType(ReservationSummaryCard);
    await tester.scrollUntilVisible(card, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byType(ReservationsScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('別的畫面要「營收」「進貨」「班表」會切到對的分頁', (tester) async {
    final state = await _pump(tester, Role.owner);
    // 總覽、訂位、營收、帳務、進貨與庫存、班表（ZG-09 多了訂位）
    state.tabRequest.value = '進貨';
    await tester.pumpAndSettle();
    expect(_selected(tester), 4);
    expect(find.byType(PurchasesScreen), findsOneWidget);
    state.tabRequest.value = '班表';
    await tester.pumpAndSettle();
    expect(_selected(tester), 5);
    expect(find.byType(ScheduleScreen), findsOneWidget);
    state.tabRequest.value = '營收';
    await tester.pumpAndSettle();
    expect(_selected(tester), 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('老闆改了身分的預設（ops 0377）：照預設的兼職、店長，分頁先後跟原本一樣，不會因為一個開關整排換位置', (tester) async {
    await _pump(tester, Role.parttime, perms: const {'docs': false});
    expect(_tabs(tester), ['交接', '訂位', '班表', '庫存'], reason: '掌燈的兼職');
    await _pump(tester, Role.parttime, perms: const {'stock': false});
    expect(_tabs(tester), ['交接', '訂位', '班表']);
    await _pump(tester, Role.parttime, saas: false, perms: const {'docs': false});
    expect(_tabs(tester), ['訂位', '庫存', '班表'], reason: '兩家店的兼職一打開是訂位，交接從右上角進');
    await _pump(tester, Role.parttime, saas: false, perms: const {'revenue': true});
    expect(_tabs(tester), ['總覽', '訂位', '營收', '庫存', '班表']);
    // 多開進貨：跟正職、店長同一種排法
    await _pump(tester, Role.parttime, perms: const {'purchases': true});
    expect(_tabs(tester), ['交接', '訂位', '進貨與庫存', '班表']);
    // 自訂身分照舊
    await _pump(tester, Role.parttime, saas: false, perms: const {'docs': false}, label: '外場');
    expect(_tabs(tester), ['交接', '訂位', '庫存', '班表']);
  });

  testWidgets('店長只關了薪資：帳務分頁還在，月結廠商照樣要他核對，薪資那張只寫由老闆處理', (tester) async {
    for (final saas in [true, false]) {
      await _pump(tester, Role.manager, saas: saas, perms: const {'payroll': false});
      expect(_tabs(tester), ['總覽', '訂位', '營收', '帳務', '進貨與庫存', '班表']);
      await _tapTab(tester, '帳務');
      expect(find.byKey(const Key('ledger-vendor')), findsOneWidget);
      expect(find.text('這家店的薪資由老闆處理'), findsOneWidget);
      expect(find.byKey(const Key('ledger-open-payroll')), findsNothing);
      // 進貨也關掉：沒有東西可以看，就不放
      await _pump(tester, Role.manager, saas: saas, perms: const {'payroll': false, 'purchases': false});
      expect(_tabs(tester), isNot(contains('帳務')));
    }
  });

  testWidgets('點「月結廠商請重新核對」的通知（ops 0342）：切到帳務那個月，已經在帳務也會換月份', (tester) async {
    final state = await _pump(tester, Role.owner);
    Finder month(int m) => find.descendant(of: find.byType(StoreLedgerScreen), matching: find.text('2026 年 $m 月'));
    state.tabRequest.value = 'push:ledger:2026-03-01';
    await tester.pumpAndSettle();
    expect(_selected(tester), _tabs(tester).indexOf('帳務'));
    expect(month(3), findsWidgets);
    state.tabRequest.value = 'push:ledger:2026-05-01';
    await tester.pumpAndSettle();
    expect(month(5), findsWidgets);
    expect(month(3), findsNothing);
  });

  testWidgets('點商圈的通知（ops 0359）：同區缺人、週報、一般通知，各自打開對的地方', (tester) async {
    final state = await _pump(tester, Role.owner);
    for (final (link, push) in [('push:community:help', 'help'), ('push:community:local', 'local'), ('push:community', '')]) {
      state.tabRequest.value = link;
      await tester.pumpAndSettle();
      expect(tester.widget<CommunityScreen>(find.byType(CommunityScreen)).push, push, reason: link);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(CommunityScreen), findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('⋯ 選單：設定、員工、方案、說明、帳號都在；設定集中一頁', (tester) async {
    await _pump(tester, Role.owner);
    await _openMenu(tester);
    for (final k in ['settings', 'members', 'plan', 'cloud', 'export', 'aiHub', 'docs', 'todo', 'help', 'account', 'logout']) {
      expect(find.byKey(Key('more-$k')), findsOneWidget, reason: k);
    }
    // 老闆 2026-12-15：許願單、客戶許願（平台）拿掉；AI 叫「AI 營運長」；員工頁全 App 叫「員工」；
    // 外觀、手機通知、加到桌面、改密碼、邀請碼、刪除帳號收進「我的帳號」
    for (final k in ['wish', 'padmin', 'theme', 'pwd', 'code', 'delacct', 'push', 'install']) {
      expect(find.byKey(Key('more-$k')), findsNothing, reason: k);
    }
    expect(find.text('AI 營運長'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('more-members')), matching: find.text('員工')), findsOneWidget);
    await tester.tap(find.byKey(const Key('more-account')));
    await tester.pumpAndSettle();
    for (final k in ['theme', 'pwd', 'code', 'delacct']) {
      expect(find.byKey(Key('account-$k')), findsOneWidget, reason: k);
    }
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _openMenu(tester);
    // AI 助理只留標題列那一個；待匯款在帳務分頁；店家資料在設定裡（老闆 2026-12-12）
    expect(find.byKey(const Key('more-store')), findsNothing);
    expect(find.byKey(const Key('more-ai')), findsNothing);
    expect(find.byKey(const Key('more-payables')), findsNothing);
    await tester.tap(find.byKey(const Key('more-settings')));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    for (final t in ['訂位設定', '訂位頁的樣子', '桌位', '員工', '排班條件', '班別與上班時間', '薪資設定', '打卡', '廠商資料', '損益設定']) {
      await tester.scrollUntilVisible(find.text(t), 200, scrollable: find.byType(Scrollable).last);
      expect(find.text(t), findsWidgets, reason: t);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('掌櫃商圈（ops 0305）：看得到才列在 ⋯ 裡，跟文件庫同一組', (tester) async {
    final state = await _pump(tester, Role.owner);
    await _openMenu(tester);
    expect(find.byKey(const Key('more-community')), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    state.community = const CommunityStatus(available: true, role: 'owner');
    // ignore: invalid_use_of_protected_member
    state.notifyListeners();
    await tester.pumpAndSettle();
    await _openMenu(tester);
    expect(find.byKey(const Key('more-community')), findsOneWidget);
    expect(find.text('掌燈商圈'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('兼職：交接、訂位、班表、庫存；⋯ 裡沒有老闆、店長的項目', (tester) async {
    await _pump(tester, Role.parttime);
    expect(_tabs(tester), ['交接', '訂位', '班表', '庫存']);
    // 「交接」分頁直接是交接・提醒頁，不放今日訂位（老闆 2026-12-08）
    expect(find.byType(HandoverScreen), findsOneWidget);
    expect(find.byType(ReservationSummaryCard), findsNothing);
    expect(find.text('寫交接'), findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('小燈')), findsNothing);
    await _openMenu(tester);
    for (final k in ['settings', 'members', 'aiSettings', 'plan']) {
      expect(find.byKey(Key('more-$k')), findsNothing, reason: k);
    }
    expect(find.byKey(const Key('more-docs')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('正職：沒有帳務分頁、⋯ 沒有設定', (tester) async {
    await _pump(tester, Role.staff);
    final tabs = _tabs(tester);
    expect(tabs.first, '總覽');
    expect(tabs, containsAllInOrder(['進貨與庫存', '班表']));
    expect(tabs, isNot(contains('帳務')));
    await _openMenu(tester);
    expect(find.byKey(const Key('more-settings')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('從設定改完回來：通知留在分頁裡的班表、訂位、營收、進貨重讀（Codex P2）', (tester) async {
    await _pump(tester, Role.owner);
    await _openMenu(tester);
    await tester.tap(find.byKey(const Key('more-settings')));
    await tester.pumpAndSettle();
    final before = settingsChanged.value;
    final overview = overviewDataChanged.value;
    await tester.tap(find.byKey(const Key('set-store')));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(settingsChanged.value, before + 1);
    expect(overviewDataChanged.value, overview + 1);
    await tester.pumpWidget(const SizedBox());
  });

  for (final saas in [true, false]) {
    final menu = saas ? '公版' : '兩家店';
    final entry = find.byKey(Key(saas ? 'more-open-api' : 'menu-open-api'));
    testWidgets('$menu：老闆從 ⋯ 進入開放平台', (tester) async {
      await _pump(tester, Role.owner, saas: saas, withApi: true);
      await _openMenu(tester);
      expect(entry, findsOneWidget);
      final icon = find.descendant(of: entry, matching: find.byType(OpenApiMenuIcon));
      expect(tester.getSize(icon), const Size.square(24));
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('open-api-add')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
    testWidgets('$menu：店長沒有開放平台入口', (tester) async {
      await _pump(tester, Role.manager, saas: saas, withApi: true);
      await _openMenu(tester);
      expect(entry, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('兩家店：總覽、訂位、營收、帳務、進貨與庫存、班表（老闆 2026-12-14：訂位跟公版一樣放下方分頁）；右上角「⋯」', (tester) async {
    await _pump(tester, Role.owner, saas: false);
    expect(_tabs(tester), ['總覽', '訂位', '營收', '帳務', '進貨與庫存', '班表']);
    await _tapTab(tester, '訂位');
    expect(find.byType(ReservationsScreen), findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.byTooltip('更多')), findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('交接')),
        findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('兩家店的公用帳號（兼職）：訂位、庫存、班表；原本的「交接」頁改成整頁訂位，交接從右上角進（老闆 2026-12-14）', (tester) async {
    await _pump(tester, Role.parttime, saas: false);
    expect(_tabs(tester), ['訂位', '庫存', '班表']);
    expect(find.byType(ReservationsScreen), findsOneWidget);
    expect(find.byType(ReservationSummaryCard), findsNothing);
    // 交接・提醒照舊在標題列右上角
    expect(find.descendant(of: find.byType(AppBar), matching: find.byType(HandoverButton)), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
