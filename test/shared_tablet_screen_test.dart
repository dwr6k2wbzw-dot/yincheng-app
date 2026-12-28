// 店裡的平板（公用帳號）不用 Email（老闆 2026-12-28，ops 0384）：老闆選用途、出 8 碼 → 平板輸入 → 畫面跟兩家店的公用帳號一樣；
// 就用這台、退出要密碼、老闆解除、店沒開打卡、斷網重開、以前用 Email 開的公用帳號。
// 只在公版，要用瀏覽器跑：
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/shared_tablet_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/install_hint.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/subscription.dart';
import 'package:yincheng_ops/main.dart';
import 'package:yincheng_ops/screens/handover_screen.dart';
import 'package:yincheng_ops/screens/home_shell.dart';
import 'package:yincheng_ops/screens/kiosk_pair_screen.dart';
import 'package:yincheng_ops/screens/kiosk_setup_sheet.dart';
import 'package:yincheng_ops/screens/login_screen.dart';
import 'package:yincheng_ops/screens/no_store_screen.dart';
import 'package:yincheng_ops/screens/notifications_screen.dart';
import 'package:yincheng_ops/screens/pin_punch_screen.dart';
import 'package:yincheng_ops/screens/pos_screen.dart';
import 'package:yincheng_ops/screens/store_tablets_screen.dart';
import 'package:yincheng_ops/theme.dart';

/// 示範版＋可以換掉的幾件事：平板配好了沒、店裡有沒有開打卡、連不連得上
class _Repo extends DemoRepository {
  String pairState = 'waiting';
  bool? attendance; // null＝照示範資料
  bool offline = false;
  String? mode; // 'pos'＝用點單的店；null＝照示範資料
  final created = <(TabletUse, String?)>[];

  @override
  Future<String> kioskPairState(String pairingId) async => pairState;
  @override
  Future<KioskPairCode> kioskPairCreate(String storeId,
      {TabletUse use = TabletUse.punch, String? name}) {
    created.add((use, name));
    return super.kioskPairCreate(storeId, use: use, name: name);
  }

  @override
  Future<KioskPairMe> kioskPairMe() async {
    if (offline) throw Exception('連不上');
    final me = await super.kioskPairMe();
    return KioskPairMe(
        paired: me.paired,
        active: me.active,
        use: me.use,
        name: me.name,
        attendance: attendance ?? me.attendance);
  }

  @override
  Future<String> storeOrderMode(String storeId) async => mode ?? await super.storeOrderMode(storeId);

  /// 解除之後成員資格馬上停：正式資料庫的店家清單就是空的
  @override
  Future<List<Membership>> myMemberships() async =>
      (await super.kioskPairMe()).unbound
          ? const []
          : await super.myMemberships();

  /// 老闆在自己的手機改了平板的名字
  Future<void> renamedElsewhere(String name) async {
    final k = (await kiosks('yc')).firstWhere((k) => k.active);
    await super.renameKiosk(k.id, name, seen: k.accountName ?? k.name);
  }

  @override
  Future<KioskMine?> kioskMine() async {
    if (offline) throw Exception('連不上');
    return super.kioskMine();
  }
}

Future<void> _settle(WidgetTester tester, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// 測試字型比內建中文字型高一點，時間軸、班表的小格子會多幾 px：這裡只看分頁、選單怎麼排
void _ignoreOverflow() {
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (!d.exceptionAsString().contains('overflowed')) old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
}

void _size(WidgetTester tester, Size s) {
  tester.view.physicalSize = s;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// 整個 App：先開起來（登入頁）再照 [signIn] 登入
Future<_Repo> _app(WidgetTester tester,
    {_Repo? repo,
    Future<void> Function(_Repo)? signIn,
    Size size = const Size(1180, 820)}) async {
  _ignoreOverflow();
  _size(tester, size);
  SharedPreferences.setMockInitialValues({});
  final r = repo ?? _Repo();
  await tester.pumpWidget(YinchengApp(state: AppState(r)));
  await tester.pump();
  if (signIn != null) await tester.runAsync(() => signIn(r));
  await _settle(tester);
  return r;
}

Future<void> _close(WidgetTester tester, DemoRepository repo) async {
  await tester.runAsync(() => repo.signOut());
  await tester.pump();
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 40));
}

List<String> _tabs(WidgetTester tester) => [
      for (final d in tester.widgetList<NavigationDestination>(
          find.byType(NavigationDestination)))
        d.label
    ];

String _tab(WidgetTester tester) {
  final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
  return (bar.destinations[bar.selectedIndex] as NavigationDestination).label;
}

/// 右上角 ⋯ 打開，回裡面有哪幾項
Future<List<String>> _menu(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('more-menu')));
  await _settle(tester);
  return [
    for (final t in tester.widgetList<ListTile>(find.descendant(
        of: find.byType(PopupMenuItem<String>),
        matching: find.byType(ListTile))))
      (t.title! as Text).data!
  ];
}

/// 正在打的那一格，App 跟瀏覽器說它是什麼欄位。沒說的話，瀏覽器會把遮起來的格子當成這個網站的密碼：
/// 點進去就自動帶入存過的密碼，還會問要不要記住（GPT 驗收 2026-12-28；記住的是退出密碼，誰都退得出去）
List<Object?> _browserHints(WidgetTester tester) =>
    (tester.testTextInput.setClientArgs!['autofill'] as Map)['hints'] as List;

/// 同一個地方連按兩下（隔 0.09 秒）：第二下會按到剛跳出來的視窗外面
Future<void> _twice(WidgetTester tester, Key key) async {
  final at = tester.getCenter(find.byKey(key));
  await tester.tapAt(at);
  await tester.pump(const Duration(milliseconds: 90));
  await tester.tapAt(at);
  await _settle(tester);
}

Future<_Repo> _tablet(WidgetTester tester, {_Repo? repo}) => _app(tester,
    repo: repo, signIn: (r) => r.kioskPairClaim(DemoRepository.demoPairCode));

/// 只放一頁，用老闆的身分
Future<_Repo> _page(WidgetTester tester, Widget page,
    {_Repo? repo,
    Size size = const Size(390, 844),
    SubscriptionStatus? sub}) async {
  _size(tester, size);
  SharedPreferences.setMockInitialValues({});
  final r = repo ?? _Repo();
  await tester.runAsync(() => r.signIn('owner@demo', 'x'));
  final state = AppState(r);
  if (sub != null) state.sub = sub;
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(StorePalette.gold), home: page)));
  await _settle(tester);
  return r;
}

final _owner = Membership(
    storeId: 'yc', storeName: '示範酒吧', role: Role.owner, displayName: '示範老闆');

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));
  test('要用公版跑', () => expect(AppConfig.selfSignup, isTrue));

  group('平板這一邊', () {
    testWidgets('登入頁按「這是店裡的平板」輸入 8 碼：不用 Email，分頁跟兩家店的公用帳號一樣', (tester) async {
      final repo = await _app(tester);
      expect(find.byType(LoginScreen), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('login-kiosk-pair')));
      await tester.tap(find.text('這是店裡的平板'));
      await _settle(tester);
      await tester.enterText(
          find.byKey(const Key('kiosk-pair-input')), 'k7pm 3qxd');
      await tester.tap(find.text('開始使用'));
      await _settle(tester);
      expect(_tabs(tester), ['打卡', '訂位', '庫存', '班表']);
      expect(_tab(tester), '打卡');
      expect(find.byType(PinPunchScreen), findsOneWidget);
      // 右上角：交接、通知、⋯；不放小燈（兩家店的公用帳號沒有）
      final bar = find.byType(AppBar).first;
      expect(
          find.descendant(of: bar, matching: find.text('交接')), findsOneWidget);
      expect(find.descendant(of: bar, matching: find.text('小燈')), findsNothing);
      expect(find.descendant(of: bar, matching: find.textContaining('前台工作台')),
          findsOneWidget);
      expect(await _menu(tester), ['文件庫', '說明', '外觀', '退出']);
      await tester.tapAt(const Offset(5, 5));
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('按「退出」要老闆的退出密碼；打錯留在原地，打對回登入頁', (tester) async {
      final repo = await _tablet(tester);
      await _menu(tester);
      await tester.tap(find.byKey(const Key('more-exit')));
      await _settle(tester);
      await tester.enterText(find.byKey(const Key('kiosk-exit-pin')), '1111');
      await tester.tap(find.byKey(const Key('kiosk-exit-submit')));
      await _settle(tester);
      expect(find.textContaining('再錯 4 次'), findsOneWidget);
      expect(repo.isSignedIn, isTrue);
      await tester.enterText(find.byKey(const Key('kiosk-exit-pin')), '2580');
      await tester.tap(find.byKey(const Key('kiosk-exit-submit')));
      await _settle(tester);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(HomeShell), findsNothing);
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('老闆在手機解除：平板上開著別的頁面，也會收掉、回登入頁', (tester) async {
      final repo = await _tablet(tester);
      await tester.tap(find.descendant(
          of: find.byType(AppBar).first, matching: find.text('交接')));
      await _settle(tester);
      expect(find.byType(HandoverScreen), findsOneWidget);
      await tester.runAsync(
          () async => repo.disableKiosk((await repo.kioskMine())!.kioskId));
      await tester.pump(const Duration(seconds: 61));
      await _settle(tester);
      expect(find.byType(HandoverScreen), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('解除的時候平板在背景：切回來馬上收掉開著的頁面、回登入頁（店家清單會先空掉）',
        (tester) async {
      final repo = await _tablet(tester);
      await tester.tap(find.descendant(
          of: find.byType(AppBar).first, matching: find.text('交接')));
      await _settle(tester);
      for (final s in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.runAsync(
          () async => repo.disableKiosk((await repo.kioskMine())!.kioskId));
      for (final s in const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await _settle(tester);
      expect(find.byType(HandoverScreen), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('店家清單先空掉、還沒問到解除：停在「連線中」，不會請他開新的店；一分鐘內照樣收掉、登出', (tester) async {
      final repo = await _tablet(tester);
      await tester.tap(find.descendant(
          of: find.byType(AppBar).first, matching: find.text('交接')));
      await _settle(tester);
      await tester.runAsync(
          () async => repo.disableKiosk((await repo.kioskMine())!.kioskId));
      final state = AppScope.of(tester.element(find.byType(HomeShell, skipOffstage: false)));
      await tester.runAsync(state.refreshRoles);
      await _settle(tester);
      expect(find.byType(NoStoreView, skipOffstage: false), findsNothing);
      expect(find.byKey(const Key('kiosk-pair-waiting'), skipOffstage: false), findsOneWidget);
      await tester.pump(const Duration(seconds: 61));
      await _settle(tester);
      expect(find.byType(HandoverScreen), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('斷網開著的平板，連上才知道被解除了：開著的頁面一樣收掉', (tester) async {
      final repo = await _tablet(tester, repo: _Repo()..offline = true);
      await tester.tap(find.descendant(
          of: find.byType(AppBar).first, matching: find.text('交接')));
      await _settle(tester);
      expect(find.byType(HandoverScreen), findsOneWidget);
      await tester.runAsync(() async {
        repo.offline = false;
        await repo.disableKiosk((await repo.kioskMine())!.kioskId);
      });
      await tester.pump(const Duration(seconds: 6));
      await _settle(tester);
      expect(find.byType(HandoverScreen), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('店裡沒開打卡（早餐店）：不放「打卡」，一打開就是訂位；之後打開打卡，那一頁補上、正在用的人不會被切走',
        (tester) async {
      final repo = await _tablet(tester, repo: _Repo()..attendance = false);
      expect(_tabs(tester), ['訂位', '庫存', '班表']);
      expect(find.byType(PinPunchScreen, skipOffstage: false), findsNothing);
      repo.attendance = true;
      await tester.pump(const Duration(seconds: 61));
      await _settle(tester);
      expect(_tabs(tester), ['打卡', '訂位', '庫存', '班表']);
      expect(_tab(tester), '訂位');
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('早餐店、飲料店：訂位那一格是點單，打開就能點', (tester) async {
      final repo = await _tablet(tester, repo: _Repo()
        ..attendance = false
        ..mode = 'pos');
      expect(_tabs(tester), ['點單', '庫存', '班表']);
      expect(_tab(tester), '點單');
      expect(find.byType(PosScreen), findsOneWidget);
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('斷網重開：照樣打得開（先不放打卡），連上之後補上打卡，不切走', (tester) async {
      final repo = await _tablet(tester, repo: _Repo()..offline = true);
      expect(find.byKey(const Key('kiosk-pair-waiting')), findsNothing);
      expect(_tabs(tester), ['訂位', '庫存', '班表']);
      expect(await _menu(tester), ['文件庫', '說明', '外觀', '退出'],
          reason: '還沒連上也不能出現「我的帳號」「登出」');
      await tester.tapAt(const Offset(5, 5));
      await _settle(tester);
      repo.offline = false;
      await tester.pump(const Duration(seconds: 6));
      await _settle(tester);
      expect(_tabs(tester), ['打卡', '訂位', '庫存', '班表']);
      expect(_tab(tester), '訂位');
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('只打卡的平板照舊只有鍵盤，沒有分頁、沒有選單', (tester) async {
      final repo = await _app(tester,
          signIn: (r) => r.kioskPairClaim(DemoRepository.demoPunchCode));
      expect(find.byType(PairedKioskView), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byKey(const Key('more-menu')), findsNothing);
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('連按兩下「退出」：輸入密碼的視窗不會一閃就關掉', (tester) async {
      final repo = await _app(tester,
          signIn: (r) => r.kioskPairClaim(DemoRepository.demoPunchCode));
      await _twice(tester, const Key('kiosk-exit'));
      expect(find.byKey(const Key('kiosk-exit-pin')), findsOneWidget);
      await _close(tester, repo);
    });

    testWidgets('小鈴鐺最下面只寫平板收得到的：沒有薪資單、待匯款', (tester) async {
      final repo = await _tablet(tester);
      await tester.tap(find.byType(NotificationBell));
      await _settle(tester);
      await tester.scrollUntilVisible(find.textContaining('會通知'), 300,
          scrollable: find
              .descendant(
                  of: find.byType(NotificationsScreen),
                  matching: find.byType(Scrollable))
              .first);
      expect(find.text('訂位、交接、提醒、班表會通知'), findsOneWidget);
      expect(find.textContaining('薪資單'), findsNothing);
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('退出密碼不是網站的密碼：瀏覽器不會自己帶入，也不會問要不要記住', (tester) async {
      final repo = await _app(tester,
          signIn: (r) => r.kioskPairClaim(DemoRepository.demoPunchCode));
      await tester.tap(find.byKey(const Key('kiosk-exit')));
      await _settle(tester);
      expect(_browserHints(tester), [AutofillHints.oneTimeCode]);
      await _close(tester, repo);
    });

    testWidgets('以前用 Email 開的公用帳號：一樣的分頁，照舊自己登出', (tester) async {
      final repo = await _app(tester, signIn: (r) => r.signIn('kiosk@x', 'x'));
      expect(_tabs(tester), ['打卡', '訂位', '庫存', '班表']);
      expect(await _menu(tester), ['文件庫', '說明', '外觀', '登出']);
      await tester.tapAt(const Offset(5, 5));
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('兼職自己的手機照舊：交接、訂位、班表、庫存，有小燈和我的帳號', (tester) async {
      final repo = await _app(tester,
          signIn: (r) => r.signIn('part@demo.tw', 'x'),
          size: const Size(390, 844));
      expect(_tabs(tester), ['交接', '訂位', '班表', '庫存']);
      expect(find.text('小燈'), findsOneWidget);
      expect(await _menu(tester), containsAll(['我的帳號', '登出']));
      await tester.tapAt(const Offset(5, 5));
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('iPad 的瀏覽器：先教加到主畫面（從主畫面打開是另外登入）；其他平板不用', (tester) async {
      Widget page(InstallWay w) => AppScope(
          state: AppState(_Repo()),
          child: MaterialApp(
              theme: buildTheme(StorePalette.gold),
              home: KioskPairScreen(key: ValueKey(w), way: w)));
      await tester.pumpWidget(page(InstallWay.ios));
      expect(find.byKey(const Key('kiosk-pair-home-first')), findsOneWidget);
      expect(find.byKey(const Key('kiosk-pair-submit')), findsOneWidget,
          reason: '想直接在這裡配對也可以');
      await tester.pumpWidget(page(InstallWay.installed));
      expect(find.byKey(const Key('kiosk-pair-home-first')), findsNothing);
      await tester.pumpWidget(page(InstallWay.android));
      expect(find.byKey(const Key('kiosk-pair-home-first')), findsNothing);
    });
  });

  group('老闆這一邊', () {
    Future<void> setPin(WidgetTester tester) async {
      await tester.enterText(find.byKey(const Key('kiosk-exit-pin-a')), '4826');
      await tester.enterText(find.byKey(const Key('kiosk-exit-pin-b')), '4826');
      await tester.tap(find.byKey(const Key('kiosk-exit-pin-save')));
      await _settle(tester);
    }

    testWidgets('加一台：要自己選用途；第一次先設退出密碼；出現 8 碼；過期重新產生還是同一種；配好回清單',
        (tester) async {
      final repo = await _page(tester, StoreTabletsScreen(membership: _owner));
      await tester.tap(find.byKey(const Key('tablet-add')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tablet-code')));
      await _settle(tester);
      expect(find.text('先選這台要做什麼用'), findsOneWidget);
      expect(repo.created, isEmpty);
      await tester.tap(find.byKey(const Key('tablet-use-shared')));
      await tester.enterText(find.byKey(const Key('tablet-new-name')), '櫃檯');
      await _settle(tester);
      expect(find.text('先選這台要做什麼用'), findsNothing);
      await tester.tap(find.byKey(const Key('tablet-code')));
      await _settle(tester);
      await setPin(tester);
      expect(repo.created, [(TabletUse.shared, '櫃檯')]);
      expect(
          tester
              .widget<SelectableText>(find.byKey(const Key('kiosk-pair-code')))
              .data,
          matches(RegExp(r'^[A-Z0-9]{8}$')),
          reason: '8 碼，不帶「-」');
      expect(find.byKey(const Key('kiosk-pair-qr')), findsOneWidget);
      repo.pairState = 'expired';
      await tester.pump(const Duration(seconds: 3));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('kiosk-pair-again')));
      await _settle(tester);
      expect(repo.created.last, (TabletUse.shared, '櫃檯'));
      repo.pairState = 'done';
      await tester.pump(const Duration(seconds: 3));
      await _settle(tester);
      expect(find.byType(KioskPairDialog), findsNothing);
      expect(find.byType(AddTabletScreen), findsNothing);
      expect(find.byType(StoreTabletsScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 6)); // 提示條收掉
    });

    testWidgets('就用這台：登出老闆、直接變成店裡的平板，返回也回不到老闆', (tester) async {
      final repo =
          await _app(tester, signIn: (r) => r.signIn('owner@demo', 'x'));
      expect(await _menu(tester), contains('設定'));
      await tester.tap(find.byKey(const Key('more-settings')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('set-tablets')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tablet-add')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tablet-here')));
      await _settle(tester);
      expect(find.text('先選這台要做什麼用'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tablet-use-shared')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tablet-here')));
      await _settle(tester);
      expect(find.textContaining('登出你的帳號'), findsOneWidget);
      expect(find.textContaining('存過你的密碼'), findsOneWidget,
          reason: '老闆剛在這台登入過：瀏覽器記住密碼的話，店裡的人也進得了他的帳號');
      await tester.tap(find.byKey(const Key('tablet-here-go')));
      await _settle(tester);
      await setPin(tester);
      await _settle(tester, 30);
      expect(repo.isSharedTablet, isTrue);
      expect(_tabs(tester), ['打卡', '訂位', '庫存', '班表']);
      expect(
          find.byType(StoreTabletsScreen, skipOffstage: false), findsNothing);
      expect(Navigator.of(tester.element(find.byType(HomeShell))).canPop(),
          isFalse);
      await _close(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('連按兩下「就用這台」「產生 8 碼」：跳出來的視窗不會一閃就關掉', (tester) async {
      await _page(tester, AddTabletScreen(membership: _owner));
      await tester.tap(find.byKey(const Key('tablet-use-shared')));
      await _settle(tester);
      await _twice(tester, const Key('tablet-here'));
      expect(find.text('就用這台當店裡的平板？'), findsOneWidget);
      await tester.tap(find.text('先不要'));
      await _settle(tester);
      await _twice(tester, const Key('tablet-code'));
      expect(find.text('先設一組退出密碼'), findsOneWidget);
      expect(find.textContaining('跟員工打卡的密碼不一樣'), findsOneWidget);
    });

    testWidgets('連按兩下，第二下剛好按到確認那一顆：不算，要看過再按一次', (tester) async {
      // 手機上「就用這台」跟視窗裡的「登出，就用這台」會疊在同一個位置
      Future<void> through(Key press, Key go) async {
        await tester.tap(find.byKey(press));
        await tester.pump(const Duration(milliseconds: 90));
        await tester.tap(find.byKey(go));
        await _settle(tester);
        expect(find.byKey(go), findsOneWidget, reason: '$go 還在，沒有跳過確認');
      }

      final repo = await _page(tester, StoreTabletsScreen(membership: _owner),
          repo: _Repo()..demoSeedTablets());
      await tester.tap(find.text('櫃檯'));
      await _settle(tester);
      await through(const Key('tablet-remove'), const Key('tablet-remove-go'));
      expect((await repo.kiosks('yc')).where((k) => k.active), hasLength(2));
      await tester.tap(find.byKey(const Key('tablet-remove-go')));
      await _settle(tester);
      expect(find.text('櫃檯'), findsNothing, reason: '看過再按就解除');
      await tester.tap(find.byKey(const Key('tablet-add')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tablet-use-shared')));
      await _settle(tester);
      await through(const Key('tablet-here'), const Key('tablet-here-go'));
      expect(repo.created, isEmpty);
      await tester.pump(const Duration(seconds: 6)); // 提示條收掉
    });

    testWidgets('設退出密碼的兩格：瀏覽器也不當成網站的密碼', (tester) async {
      await _page(tester, AddTabletScreen(membership: _owner));
      await tester.tap(find.byKey(const Key('tablet-use-shared')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tablet-code')));
      await _settle(tester);
      for (final k in const [Key('kiosk-exit-pin-a'), Key('kiosk-exit-pin-b')]) {
        await tester.tap(find.byKey(k));
        await _settle(tester, 2);
        expect(_browserHints(tester), [AutofillHints.oneTimeCode]);
      }
    });

    testWidgets('連按兩下「改名字」「解除」：一樣不會一閃就關掉', (tester) async {
      await _page(tester, StoreTabletsScreen(membership: _owner),
          repo: _Repo()..demoSeedTablets());
      for (final (press, shown) in const [
        (Key('tablet-rename'), Key('tablet-name')),
        (Key('tablet-remove'), Key('tablet-remove-go')),
      ]) {
        await tester.tap(find.text('櫃檯'));
        await _settle(tester);
        await _twice(tester, press);
        expect(find.byKey(shown), findsOneWidget);
        await tester.tap(find.byType(TextButton).last);
        await _settle(tester);
      }
    });

    testWidgets('就用這台：iPad 用瀏覽器打開的，先說要加到主畫面；從主畫面打開的不用', (tester) async {
      for (final (way, warn) in [(InstallWay.ios, true), (InstallWay.installed, false)]) {
        await _page(tester, AddTabletScreen(key: ValueKey(way), membership: _owner, way: way));
        await tester.tap(find.byKey(const Key('tablet-use-shared')));
        await _settle(tester);
        await tester.tap(find.byKey(const Key('tablet-here')));
        await _settle(tester);
        expect(find.textContaining('這台還沒加到主畫面'), warn ? findsOneWidget : findsNothing);
        await tester.tap(find.text('先不要'));
        await _settle(tester);
      }
    });

    testWidgets('清單：寫用途和最後連線；改名字、解除', (tester) async {
      final repo = _Repo();
      await tester
          .runAsync(() => repo.kioskPairClaim(DemoRepository.demoPairCode));
      await tester
          .runAsync(() => repo.kioskPairClaim(DemoRepository.demoPunchCode));
      await _page(tester, StoreTabletsScreen(membership: _owner), repo: repo);
      expect(find.text('店裡共用・使用中'), findsOneWidget);
      expect(find.text('只打卡・使用中'), findsOneWidget);
      await tester.tap(find.text('櫃檯'));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tablet-rename')));
      await _settle(tester);
      await tester.enterText(find.byKey(const Key('tablet-name')), '吧台');
      await tester.pump();
      await tester.tap(find.byKey(const Key('tablet-name-save')));
      await _settle(tester);
      expect(find.text('吧台'), findsOneWidget);
      await tester.tap(find.text('吧台'));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tablet-remove')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tablet-remove-go')));
      await _settle(tester);
      expect(find.text('吧台'), findsNothing);
      expect(find.text('只打卡・使用中'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('試用結束、只能看的店：不能加、不能改名字，解除照樣可以（平板掉了要停得掉）', (tester) async {
      final repo = _Repo()..demoSeedTablets();
      DemoRepository.debugReadOnly = true;
      addTearDown(() => DemoRepository.debugReadOnly = null);
      await _page(tester, StoreTabletsScreen(membership: _owner),
          repo: repo,
          sub: const SubscriptionStatus(managed: true, access: 'readonly'));
      expect(find.text('店裡共用・使用中'), findsOneWidget);
      expect(find.textContaining('只打卡・最後連線'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tablet-add')),
          warnIfMissed: false);
      await _settle(tester);
      expect(find.byType(AddTabletScreen), findsNothing);
      await tester.tap(find.text('櫃檯'));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tablet-rename')));
      await _settle(tester);
      expect(find.byKey(const Key('tablet-name')), findsNothing);
      await tester.tap(find.text('櫃檯'));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tablet-remove')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tablet-remove-go')));
      await _settle(tester);
      expect(find.text('櫃檯'), findsNothing);
      expect(find.text('門口'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('兩支手機同時改名字：晚存的不蓋掉，按「看最新的」換成現在的', (tester) async {
      final repo = _Repo();
      await tester
          .runAsync(() => repo.kioskPairClaim(DemoRepository.demoPairCode));
      await _page(tester, StoreTabletsScreen(membership: _owner), repo: repo);
      await tester.tap(find.text('櫃檯'));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tablet-rename')));
      await _settle(tester);
      await tester.enterText(find.byKey(const Key('tablet-name')), '門口');
      await tester.pump();
      await tester.runAsync(() => repo.renamedElsewhere('吧台'));
      await tester.tap(find.byKey(const Key('tablet-name-save')));
      await _settle(tester);
      expect(find.byKey(const Key('stale-write')), findsOneWidget);
      expect(find.textContaining('改名叫「吧台」'), findsOneWidget);
      await tester.tap(find.byKey(const Key('stale-write-reload')));
      await _settle(tester);
      expect(find.text('吧台'), findsOneWidget);
      expect(find.text('門口'), findsNothing);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('店長看得到有哪幾台，不能加、不能解除', (tester) async {
      final repo = _Repo();
      await tester
          .runAsync(() => repo.kioskPairClaim(DemoRepository.demoPairCode));
      await _page(
          tester,
          StoreTabletsScreen(
              membership: Membership(
                  storeId: 'yc',
                  storeName: '示範酒吧',
                  role: Role.manager,
                  displayName: '店長')),
          repo: repo);
      expect(find.text('櫃檯'), findsOneWidget);
      expect(find.byKey(const Key('tablet-add')), findsNothing);
      expect(find.byKey(const Key('tablet-exit-pin')), findsNothing);
      await tester.tap(find.text('櫃檯'));
      await _settle(tester);
      expect(find.byKey(const Key('tablet-remove')), findsNothing);
    });
  });
}
