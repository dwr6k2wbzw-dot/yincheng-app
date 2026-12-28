// 2026-11-16 打卡用帳號＋4 位數密碼打卡（ops 0112）：公用帳號權限照舊，第一頁多一個密碼打卡。
// 2026-11-17（ops 0125）：本人設過之後由店長重設。2026-11-18（ops 0131）：只輸入自己的密碼就打卡（不用點名字），同店密碼不能重複。
// AppState 會載入網頁專用的 load_timing（dart:js_interop），所以只能在瀏覽器跑：
//   flutter test --platform chrome test/pin_punch_test.dart
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/main.dart';
import 'package:yincheng_ops/screens/attendance_screen.dart';
import 'package:yincheng_ops/screens/home_shell.dart';
import 'package:yincheng_ops/screens/pin_punch_screen.dart';
import 'package:yincheng_ops/screens/staff_screen.dart';
import 'package:yincheng_ops/theme.dart';

Future<DemoRepository> _signedIn(WidgetTester tester, String email, [DemoRepository? r]) async {
  final repo = r ?? DemoRepository();
  await tester.runAsync(() => repo.signIn(email, 'x'));
  return repo;
}

/// 先開 App 再登入（跟真的登入一樣）：直接用已登入的狀態開 App，原本就會在 build 中讀店家清單而跳警告
Future<DemoRepository> _loginApp(WidgetTester tester, String email, [DemoRepository? r]) async {
  SharedPreferences.setMockInitialValues({});
  final repo = r ?? DemoRepository();
  await tester.pumpWidget(YinchengApp(state: AppState(repo)));
  await tester.pump();
  await tester.runAsync(() => repo.signIn(email, 'x'));
  await _settle(tester);
  return repo;
}

/// 收掉整個 App：先登出（登入時每 2 分鐘看一次身分的計時器才會停），再等「加到手機桌面」那幾秒過去
Future<void> _closeApp(WidgetTester tester, DemoRepository repo) async {
  await tester.runAsync(() => repo.signOut());
  await tester.pump();
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 40));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

const _zhe = '張哲瑋', _yu = '余曉雯', _kai = '王凱文'; // 示範資料：阿哲 2580、小魚 3691；示範正職＝阿哲、示範店長＝阿凱

/// 示範的正職帳號是阿哲（已經設過 2580）：先用老闆把他的密碼清掉，才看得到「沒有密碼、自己設一次」
Future<DemoRepository> _staffWithoutPin(WidgetTester tester) async {
  final repo = await _signedIn(tester, 'owner@x');
  await tester.runAsync(() => repo.pinClear('f2'));
  return _signedIn(tester, 'staff@x', repo);
}

/// 店裡用密碼打的卡，換老闆看（平板的帳號讀不到大家的打卡紀錄，跟資料庫一樣），看完換回平板
Future<List<String>> _pinTypes(WidgetTester tester, DemoRepository repo) async {
  await _signedIn(tester, 'owner@x', repo);
  final rows = await repo.attendanceExport('yc', DateTime(2000), DateTime(2100));
  await _signedIn(tester, 'kiosk@x', repo);
  return [for (final r in rows) if (r.source == 'pin') r.punchType];
}

Future<void> _type(WidgetTester tester, String pin) async {
  for (final d in pin.split('')) {
    await tester.tap(find.widgetWithText(OutlinedButton, d));
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 50));
}

/// 打卡頁晚一點才讀到（網路慢）
class _SlowKioskRepo extends DemoRepository {
  final gate = Completer<void>();
  final done = Completer<void>();
  @override
  Future<KioskMine?> kioskMine() async {
    await gate.future;
    final k = await super.kioskMine();
    if (!done.isCompleted) done.complete();
    return k;
  }
}

/// 一小時內錯太多次：伺服器鎖到整點（測畫面不會一分鐘就放開）
class _HourLockRepo extends DemoRepository {
  final until = DateTime.now().add(const Duration(minutes: 40));
  PinPunchResult get _locked =>
      PinPunchResult(result: 'locked', lockedUntil: until, message: '這台打錯太多次，暫停到 12:00；急著打卡請找店長補登');
  @override
  Future<PinPunchResult> pinPunch(String pin, {String? type}) async => _locked;
  @override
  Future<PinPunchResult?> pinCheck(String pin) async => _locked;
}

String _selectedTab(WidgetTester tester) {
  final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
  return (bar.destinations[bar.selectedIndex] as NavigationDestination).label;
}

Finder _dialog(Finder f) => find.descendant(of: find.byType(AlertDialog), matching: f);

/// 打卡密碼對話框：輸入兩次後按「儲存」
Future<void> _enterPin(WidgetTester tester, String pin, String again) async {
  await tester.enterText(_dialog(find.byType(TextField)).at(0), pin);
  await tester.enterText(_dialog(find.byType(TextField)).at(1), again);
  await tester.tap(_dialog(find.widgetWithText(FilledButton, '儲存')));
  await _settle(tester);
}

final _emptyMonth = ShiftMonth(DateTime(2026, 11), const [], const {}, const {}, const {}, const []);

Widget _wrap(DemoRepository repo, Widget child) =>
    AppScope(state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: child));

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  group('公用帳號登入', () {
    testWidgets('隱城：第一頁是打卡鍵盤，原本兼職的訂位（原本叫交接，老闆 2026-12-14 改名）、庫存、班表都在', (tester) async {
      final repo = await _loginApp(tester, 'kiosk@x');
      expect(find.byType(HomeShell), findsOneWidget);
      expect(find.byType(PinPunchScreen), findsOneWidget);
      expect(find.text('隱城・打卡'), findsOneWidget);
      final labels = tester.widgetList<NavigationDestination>(find.byType(NavigationDestination)).map((d) => d.label).toList();
      expect(labels.first, '打卡');
      expect(labels, containsAll(['訂位', '庫存']));
      expect(labels, isNot(contains('交接')));
      expect(labels, isNot(contains('營收')), reason: '權限照兼職，不會變多');
      expect(repo.isSignedIn, isTrue);
      await _closeApp(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('小城外打卡沒開：打卡頁顯示「小城外打卡尚未開啟」，其他分頁照常', (tester) async {
      final repo = await _loginApp(tester, 'kiosk-xc@x');
      expect(find.text('小城外打卡尚未開啟'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, '1'), findsNothing, reason: '沒開就不顯示鍵盤');
      final labels = tester.widgetList<NavigationDestination>(find.byType(NavigationDestination)).map((d) => d.label).toList();
      expect(labels, ['打卡', '訂位', '庫存', ...labels.skip(3)]);
      await tester.tap(find.text('訂位'));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      await _closeApp(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('打卡頁晚讀到才插在最前面：已經選的分頁不會跳成別頁', (tester) async {
      final repo = _SlowKioskRepo();
      await _loginApp(tester, 'kiosk@x', repo);
      expect(find.byType(PinPunchScreen, skipOffstage: false), findsNothing);
      await tester.tap(find.text('庫存'));
      await _settle(tester);
      expect(_selectedTab(tester), '庫存');
      // 登入是在真的非同步裡做的，讀打卡頁也在那邊：讓它真的跑完
      await tester.runAsync(() async {
        repo.gate.complete();
        await repo.done.future;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await _settle(tester);
      final labels = tester.widgetList<NavigationDestination>(find.byType(NavigationDestination)).map((d) => d.label).toList();
      expect(labels.first, '打卡');
      expect(_selectedTab(tester), '庫存', reason: '還是停在剛剛選的庫存，不會因為前面多一頁就跳到別頁');
      await _closeApp(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('一般帳號沒有打卡分頁', (tester) async {
      final repo = await _loginApp(tester, 'owner@x');
      expect(find.byType(HomeShell), findsOneWidget);
      expect(find.byType(PinPunchScreen), findsNothing);
      final labels = tester.widgetList<NavigationDestination>(find.byType(NavigationDestination)).map((d) => d.label);
      expect(labels, isNot(contains('打卡')));
      await _closeApp(tester, repo);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  group('密碼打卡：先點名字再輸入密碼', () {
    Future<DemoRepository> open(WidgetTester tester, [DemoRepository? r]) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = await _signedIn(tester, 'kiosk@x', r);
      final kiosk = await repo.kioskMine();
      await tester.pumpWidget(_wrap(repo, Scaffold(body: PinPunchScreen(kiosk: kiosk!))));
      await _settle(tester);
      return repo;
    }

    testWidgets('只有鍵盤：不用點名字，輸入自己的密碼就打卡', (tester) async {
      await open(tester);
      expect(find.text('隱城・打卡'), findsOneWidget);
      expect(find.text('輸入你的 4 位數打卡密碼'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, '1'), findsOneWidget);
      expect(find.text(_zhe), findsNothing, reason: '不再列名單');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('密碼對：先選上班／下班（猜的那顆先亮），大字顯示姓名、上班、時間，4 秒後回到鍵盤；再打一次猜下班（ops 0254）', (tester) async {
      await open(tester);
      await _type(tester, '2580');
      expect(find.text(_zhe), findsOneWidget);
      expect(find.byKey(const Key('punch-in')), findsOneWidget);
      expect(tester.widget(find.byKey(const Key('punch-in'))), isA<FilledButton>(), reason: '系統猜上班，那顆先亮');
      expect(tester.widget(find.byKey(const Key('punch-out'))), isA<OutlinedButton>());
      expect(find.text('2580'), findsNothing, reason: '畫面上不顯示密碼');
      await tester.tap(find.byKey(const Key('punch-in')));
      await _settle(tester);
      expect(find.text('上班'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\d\d:\d\d$')), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('上班'), findsOneWidget, reason: '還沒到 4 秒');
      await tester.pump(const Duration(milliseconds: 1100));
      await _settle(tester);
      expect(find.text('輸入你的 4 位數打卡密碼'), findsOneWidget);
      await _type(tester, '2580');
      expect(tester.widget(find.byKey(const Key('punch-out'))), isA<FilledButton>(), reason: '上過班了，猜下班');
      await tester.tap(find.byKey(const Key('punch-out')));
      await _settle(tester);
      expect(find.text('下班'), findsOneWidget);
      // 點一下馬上回鍵盤
      await tester.tap(find.text('下班'));
      await _settle(tester);
      expect(find.text('輸入你的 4 位數打卡密碼'), findsOneWidget);
      // 另一個人輸入他自己的密碼，打到他
      await _type(tester, '3691');
      expect(find.text(_yu), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('忘了打上班：猜的是上班，自己按下班就記下班；不是我可以回鍵盤；20 秒沒按回鍵盤（ops 0254）', (tester) async {
      final repo = await open(tester);
      await _type(tester, '2580');
      await tester.tap(find.byKey(const Key('punch-cancel')));
      await _settle(tester);
      expect(find.text('輸入你的 4 位數打卡密碼'), findsOneWidget, reason: '不是我：回鍵盤，沒有打卡');
      expect(await _pinTypes(tester, repo), isEmpty);
      await _type(tester, '2580');
      await tester.pump(PinPunchScreen.choiceTimeout);
      await _settle(tester);
      expect(find.text('輸入你的 4 位數打卡密碼'), findsOneWidget, reason: '20 秒沒按：回鍵盤');
      await _type(tester, '2580');
      await tester.tap(find.byKey(const Key('punch-out')));
      await _settle(tester);
      expect(find.text('下班'), findsOneWidget);
      expect(await _pinTypes(tester, repo), ['out'], reason: '記成員工按的下班，不是系統猜的上班');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('沒人用的密碼：算打錯；連錯 5 次鎖 1 分鐘、鍵盤不能按', (tester) async {
      final repo = await open(tester);
      await _type(tester, '7193');
      expect(find.textContaining('還可以試 4 次'), findsOneWidget);
      expect(find.textContaining('忘記密碼請找店長重設'), findsWidgets);
      for (var i = 0; i < 4; i++) {
        await _type(tester, '0000');
      }
      expect(find.textContaining('密碼連錯 5 次'), findsOneWidget);
      final one = tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '1'));
      expect(one.onPressed, isNull, reason: '鎖住時鍵盤不能按');
      // 鎖住期間連對的密碼也打不了（資料庫一樣擋）
      expect((await repo.pinPunch('2580')).locked, isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('一小時內錯太多次：鎖超過 1 分鐘，顯示伺服器的「找店長補登」，1 分鐘後鍵盤還是鎖著', (tester) async {
      await open(tester, _HourLockRepo());
      await _type(tester, '0000');
      expect(find.textContaining('急著打卡請找店長補登'), findsOneWidget);
      expect(find.textContaining('秒後再試'), findsNothing, reason: '不是 1 分鐘的鎖，不能顯示秒數倒數');
      await tester.pump(const Duration(seconds: 61));
      final one = tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '1'));
      expect(one.onPressed, isNull, reason: '過 1 分鐘還在鎖：照伺服器的截止時間');
      expect(find.textContaining('急著打卡請找店長補登'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('刪除、清除：不到 4 位不送出', (tester) async {
      await open(tester);
      await _type(tester, '12');
      await tester.tap(find.bySemanticsLabel('刪除一位'));
      await tester.pump();
      await tester.tap(find.text('清除'));
      await tester.pump();
      await _type(tester, '3691');
      expect(find.text('上班'), findsOneWidget, reason: '清掉之前按的，才打 3691');
      expect(find.text(_yu), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('輸入到一半 30 秒沒動作：清掉，免得下一個人接著打', (tester) async {
      await open(tester);
      await _type(tester, '25');
      await tester.pump(const Duration(seconds: 31));
      await _type(tester, '3691');
      expect(find.text(_yu), findsOneWidget, reason: '前面的 25 已經清掉');
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('打卡密碼設定', () {
    Future<DemoRepository> openStaff(WidgetTester tester, String email, Role role) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = await _signedIn(tester, email);
      final m = Membership(storeId: 'yc', storeName: '隱城', role: role, displayName: '示範');
      // 修改清單 #30：員工資料併進「員工」名單，點人再點「電話、薪資、身分資料」
      await tester.pumpWidget(_wrap(repo, StaffScreen(membership: m)));
      await _settle(tester);
      return repo;
    }

    Future<void> openEntry(WidgetTester tester, String name) async {
      await tester.tap(find.text(name));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('staff-sheet-hr')));
      await _settle(tester);
    }

    testWidgets('老闆：員工資料看得到設了沒、看不到密碼；太好猜的被擋、不能跟別人同一組，隨機產生只顯示一次', (tester) async {
      final repo = await openStaff(tester, 'owner@x', Role.owner);
      Finder check(String end) => find.byWidgetPredicate((w) => w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('staff-check-') &&
          (w.key! as ValueKey<String>).value.endsWith(end));
      expect(check('-打卡密碼-ok'), findsNWidgets(2)); // 阿哲、小魚
      expect(check('-打卡密碼-todo'), findsWidgets);
      expect(find.textContaining('2580'), findsNothing);
      await openEntry(tester, '陳怡安');
      expect(find.text('打卡密碼：未設定'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, '設定'));
      await _settle(tester);
      expect(find.textContaining('4 位數字，不能相同或連號（如 1111、1234）'), findsOneWidget, reason: '規則在輸入的地方就寫出來');
      await _enterPin(tester, '0000', '0000');
      expect(find.textContaining('不能相同或連號（如 1111、1234），請換一組'), findsOneWidget, reason: '老闆設也一樣擋太好猜的');
      await expectLater(repo.pinSet('f1', '0000'), completion(predicate<PinSetResult>((r) => r.result == 'rejected' && r.message.contains('太好猜'))),
          reason: '資料庫也擋太好猜的，直接講原因');
      await tester.enterText(_dialog(find.byType(TextField)).first, '12');
      await tester.tap(_dialog(find.widgetWithText(FilledButton, '儲存')));
      await _settle(tester);
      expect(find.text('打卡密碼要是 4 位數字'), findsOneWidget);
      await _enterPin(tester, '2580', '2580');
      expect(find.text('這組密碼不能用，請換一組'), findsOneWidget, reason: '跟阿哲同一組不行（打卡靠密碼認人，不說是誰的）');
      await _enterPin(tester, '7193', '7193');
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('打卡密碼：已設定'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, '重設'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, '隨機產生'));
      await _settle(tester);
      expect(find.textContaining('只顯示這一次'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\d{4}$')), findsOneWidget);
      await tester.tap(find.text('記下了'));
      await _settle(tester);
      expect(find.text('打卡密碼：已設定'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\d{4}$')), findsNothing, reason: '關掉就看不到了');
      await tester.pumpWidget(const SizedBox());
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('店長：可以設、重設、清除別人的，不能設自己的', (tester) async {
      await openStaff(tester, 'manager@x', Role.manager);
      await openEntry(tester, '$_kai（你）'); // 示範店長自己那列（名單在自己那列加「（你）」；原本錯標成老闆）
      expect(find.textContaining('請老闆'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, '重設'), findsNothing);
      await tester.pageBack();
      await _settle(tester);
      await openEntry(tester, _yu);
      expect(find.widgetWithText(OutlinedButton, '重設'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, '重設'));
      await _settle(tester);
      expect(find.text('清除密碼'), findsOneWidget, reason: '員工忘記密碼：店長重設或清除');
      await tester.pumpWidget(const SizedBox());
    }, timeout: const Timeout(Duration(seconds: 90)));

    testWidgets('員工：沒有密碼會看到「請先設定打卡密碼」，自己設一次；設好之後不能自己改，要找店長重設', (tester) async {
      SharedPreferences.setMockInitialValues({'attendance_card_open': true});
      final repo = await _staffWithoutPin(tester);
      final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.staff, displayName: '示範');
      await tester.pumpWidget(_wrap(repo, Scaffold(body: SingleChildScrollView(
          child: AttendanceCard(membership: m, data: _emptyMonth, codeTimes: const {})))));
      await _settle(tester);
      expect(find.text('請先設定打卡密碼'), findsOneWidget, reason: '示範員工阿哲的密碼剛被清掉');
      await tester.tap(find.text('打卡密碼'));
      await _settle(tester);
      expect(find.text('設定打卡密碼・$_zhe'), findsOneWidget);
      expect(find.text('清除密碼'), findsNothing, reason: '員工只能設，不能清除');
      expect(find.textContaining('4 位數字，不能相同或連號（如 1111、1234）'), findsOneWidget, reason: '規則在輸入的地方就寫出來');
      expect(find.textContaining('請找店長重設'), findsOneWidget);
      expect(_dialog(find.byType(TextField)), findsNWidgets(2), reason: '自己輸入，打兩次確認');
      for (final f in tester.widgetList<TextField>(_dialog(find.byType(TextField)))) {
        expect(f.autofillHints, [AutofillHints.oneTimeCode], reason: '瀏覽器不能當成這個網站的密碼：會自動帶入登入密碼、問要不要換成這 4 碼');
      }
      await _enterPin(tester, '1593', '1539');
      expect(find.text('兩次輸入的不一樣，請再輸入一次'), findsOneWidget);
      await _enterPin(tester, '1111', '1111');
      expect(find.textContaining('不能相同或連號（如 1111、1234），請換一組'), findsOneWidget);
      await _enterPin(tester, '4321', '4321');
      expect(find.textContaining('不能相同或連號（如 1111、1234），請換一組'), findsOneWidget, reason: '往下的連號也算');
      await _enterPin(tester, '3691', '3691');
      expect(find.text('這組密碼不能用，請換一組'), findsOneWidget, reason: '跟小魚同一組不行（打卡靠密碼認人，ops 0131）');
      await _enterPin(tester, '7046', '7046');
      expect(find.byType(AlertDialog), findsNothing, reason: '設好了，對話框關掉、不顯示密碼');
      expect(find.text('請先設定打卡密碼'), findsNothing);
      expect(find.textContaining('7046'), findsNothing);
      expect(find.text('打卡密碼'), findsNothing, reason: '設過之後沒有自己改的按鈕');
      expect(find.textContaining('忘記或想換，請找店長重設'), findsOneWidget);
      await expectLater(repo.pinSet('f2', '8157'), completion(predicate<PinSetResult>((r) => r.result == 'reset_needed')),
          reason: '資料庫也擋：本人設過之後不能自己改');
      await expectLater(repo.pinPunch('7046'), throwsA(anything), reason: '員工帳號不能用密碼打卡（只有打卡用帳號可以）');
      await expectLater(repo.pinSet('f1', '8157'), throwsA(anything), reason: '員工不能設別人的');
    }, timeout: const Timeout(Duration(seconds: 90)));

    // 程式審查 P2：手機 390×780、鍵盤占 300 時，對話框（含錯誤訊息）不能超出畫面，按鈕要按得到
    testWidgets('手機鍵盤跳出來：設定密碼對話框可以捲動，不會超出畫面', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(390, 780);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({'attendance_card_open': true});
      final repo = await _staffWithoutPin(tester);
      final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.staff, displayName: '示範');
      await tester.pumpWidget(_wrap(repo, Scaffold(body: SingleChildScrollView(
          child: AttendanceCard(membership: m, data: _emptyMonth, codeTimes: const {})))));
      await _settle(tester);
      await tester.ensureVisible(find.text('打卡密碼'));
      await tester.tap(find.text('打卡密碼'));
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: '打開時不能超出畫面');
      Future<void> enter(String pin, String again) async {
        await tester.enterText(_dialog(find.byType(TextField)).at(0), pin);
        await tester.enterText(_dialog(find.byType(TextField)).at(1), again);
        await tester.ensureVisible(_dialog(find.widgetWithText(FilledButton, '儲存')));
        await tester.pumpAndSettle();
        await tester.tap(_dialog(find.widgetWithText(FilledButton, '儲存')));
        await _settle(tester);
      }
      await enter('1593', '1539');
      expect(find.text('兩次輸入的不一樣，請再輸入一次'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '出現錯誤訊息後也不能超出畫面');
      await enter('1111', '1111');
      expect(find.textContaining('不能相同或連號（如 1111、1234），請換一組'), findsOneWidget, reason: '最長的錯誤訊息');
      expect(tester.takeException(), isNull);
      // 隨機產生那個對話框也一樣
      await tester.ensureVisible(_dialog(find.widgetWithText(OutlinedButton, '隨機產生')));
      await tester.pumpAndSettle();
      await tester.tap(_dialog(find.widgetWithText(OutlinedButton, '隨機產生')));
      await _settle(tester);
      expect(find.text('新的打卡密碼・$_zhe'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('記下了'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('記下了'));
      await _settle(tester);
      expect(find.byType(AlertDialog), findsNothing);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });
}
