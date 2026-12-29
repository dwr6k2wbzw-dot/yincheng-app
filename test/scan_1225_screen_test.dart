// 程式碼檢查（2026-12-25）的畫面：每月 1 號半夜看的月份（第 4 件）、App 開著過了換日（第 5 件）、沒複製到（第 8 件）；
// 訂位停在別天沒有人碰自己回到今天（2026-12-26）。
// 人名、金額都是示範資料（虛構）。
//   flutter test --platform chrome test/scan_1225_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/biz_cutoff.dart';
import 'package:yincheng_ops/data/data_changes.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/dashboard_screen.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/screens/revenue_screen.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/screens/store_ledger_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/copy_button.dart';
import 'package:yincheng_ops/widgets/follow_biz_day.dart';
import 'package:yincheng_ops/widgets/format.dart';

Future<void> _settle(WidgetTester tester, [int times = 6]) async {
  for (var i = 0; i < times; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 400));
  }
}

/// 打開一頁；[cutoff]＝幾點換日（分鐘），比現在晚就是「還沒換日」
Future<DemoRepository> _open(
    WidgetTester tester, Widget Function(Membership m) page,
    {int? cutoff}) async {
  SharedPreferences.setMockInitialValues({});
  await initializeDateFormatting('zh_TW');
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比內建中文字型高一點
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = const Size(500, 7000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = DemoRepository();
  await tester.runAsync(() => repo.signIn('owner@demo', 'demo'));
  final state = AppState(repo);
  await tester.runAsync(state.loadMemberships);
  addTearDown(() => setBizCutoff(null));
  if (cutoff != null) bizCutoffMinutes = cutoff; // 讀店家清單時會換回那家店的，所以放在後面
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: Scaffold(body: page(state.memberships.first)))));
  await _settle(tester);
  return repo;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await _settle(tester);
}

Finder _month(DateTime d) =>
    find.text(DateFormat('yyyy 年 M 月', 'zh_TW').format(d));
Finder _day(DateTime d) => find.textContaining('${d.month}月${d.day}日 ');
DateTime _next(DateTime month, [int n = 1]) =>
    DateTime(month.year, month.month + n);

final _screens = <String, Widget Function(Membership m)>{
  '總覽': (m) => DashboardScreen(membership: m),
  '進貨': (m) => PurchasesScreen(membership: m),
  '營收': (m) => RevenueScreen(membership: m),
  '班表': (m) => ScheduleScreen(membership: m),
};

void main() {
  group('每月 1 號半夜（第 4 件）', () {
    // 換日設成 24 點＝不管幾點跑測試都「還沒換日」，營業日是昨天。只有昨天在上個月的那幾天（每月 1 號）真的分得出來，
    // 「日期預演」（tool/date_check）會把時鐘撥到那幾天來跑
    for (final e in _screens.entries) {
      testWidgets('還沒換日：${e.key}看的是前一天的那個月', (tester) async {
        await _open(tester, e.value, cutoff: 24 * 60);
        final yesterday = bizToday(), today = DateTime(yesterday.year, yesterday.month, yesterday.day + 1);
        expect(_month(yesterday), findsWidgets);
        if (today.month != yesterday.month) expect(_month(today), findsNothing);
        await _close(tester);
      });
    }

    testWidgets('進貨記到別的月份：清單跳到那個月，存好就看得到；沒存的不動', (tester) async {
      await _open(tester, _screens['進貨']!);
      final now = bizMonth(), before = _next(now, -1);
      await _tap(tester, find.byTooltip('上個月'));
      expect(_month(before), findsOneWidget);
      // 打開表單又退出來：留在原本的月份
      Future<void> form({required bool saved}) async {
        await _tap(tester, find.text('新增進貨').last);
        final page =
            tester.widget<PurchaseFormScreen>(find.byType(PurchaseFormScreen));
        if (saved) page.onAdded!(bizToday());
        Navigator.of(tester.element(find.byType(PurchaseFormScreen)))
            .pop(saved ? true : null);
        await _settle(tester);
      }

      await form(saved: false);
      expect(_month(before), findsOneWidget);
      await form(saved: true);
      expect(_month(now), findsOneWidget, reason: '記在這個月，清單要跳過來');
      await _close(tester);
    });

    testWidgets('進貨表單：真的存好了才說記在哪一天', (tester) async {
      final added = <DateTime>[];
      final repo = await _open(tester, (m) => const Text('首頁'));
      final state = AppScope.of(tester.element(find.text('首頁')));
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(MaterialPageRoute<void>(
              builder: (_) => PurchaseFormScreen(
                  membership: state.memberships.first, onAdded: added.add)))
          .ignore();
      await _settle(tester);
      await _tap(
          tester,
          find.descendant(
              of: find.byType(SegmentedButton<String>).first,
              matching: find.text('現金')));
      await _tap(tester, find.byKey(const Key('purchase-manual')));
      await _tap(tester, find.byKey(const Key('purchase-save')));
      expect(added, isEmpty, reason: '類別、金額還沒填，沒有存');
      await _tap(tester, find.byType(DropdownButtonFormField<String>).first);
      await _tap(tester, find.byType(DropdownMenuItem<String>).last);
      await tester.enterText(find.widgetWithText(TextField, '金額（元）'), '357');
      await _settle(tester, 2);
      await _tap(tester, find.byKey(const Key('purchase-save')));
      expect(added, [bizToday()]);
      expect(find.text('首頁'), findsOneWidget, reason: '存好回到前一頁');
      final rows = await tester.runAsync(() =>
          repo.monthPurchases(state.memberships.first.storeId, bizToday()));
      expect(rows!.where((p) => p.amount == 357).length, 1);
      await _close(tester);
    });
  });

  group('App 開著過了換日（第 5 件）', () {
    late DateTime clock;
    setUp(() {
      clock = bizToday();
      followBizDayClock = () => clock;
    });
    tearDown(() => followBizDayClock = bizToday);
    Future<void> pass(WidgetTester tester, DateTime to) async {
      clock = to;
      await tester.pump(const Duration(seconds: 31));
      await _settle(tester);
    }

    testWidgets('訂位：停在今天的自己換到新的今天；自己切到別天看的不動', (tester) async {
      await _open(tester, (m) => ReservationsScreen(membership: m));
      final today = bizToday(),
          d1 = DateTime(today.year, today.month, today.day + 1);
      expect(_day(today), findsWidgets);
      await pass(tester, d1);
      expect(_day(d1), findsWidgets, reason: '換日了，換到新的今天');
      expect(_day(today), findsNothing);
      // 自己看前一天的名單：再過一天也不動
      await _tap(tester, find.byTooltip('前一天'));
      expect(_day(today), findsWidgets);
      await pass(tester, DateTime(today.year, today.month, today.day + 2));
      expect(_day(today), findsWidgets);
      await _close(tester);
    });

    testWidgets('上面開著別的頁面（正在填東西）先不換，關掉再換', (tester) async {
      await _open(tester, (m) => ReservationsScreen(membership: m));
      final today = bizToday(),
          d1 = DateTime(today.year, today.month, today.day + 1);
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      showDialog<void>(
          context: nav.context,
          builder: (_) => const AlertDialog(content: Text('填到一半'))).ignore();
      await _settle(tester, 2);
      await pass(tester, d1);
      expect(find.text('填到一半'), findsOneWidget);
      expect(_day(today), findsWidgets, reason: '還沒關掉，不在底下換掉');
      nav.pop();
      await _settle(tester, 2);
      await pass(tester, d1);
      expect(_day(d1), findsWidgets);
      await _close(tester);
    });

    testWidgets('手機切走再切回來：馬上換，不用等', (tester) async {
      await _open(tester, (m) => ReservationsScreen(membership: m));
      final today = bizToday(),
          d1 = DateTime(today.year, today.month, today.day + 1);
      clock = d1;
      for (final s in [
        AppLifecycleState.inactive, AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden, AppLifecycleState.inactive,
        AppLifecycleState.resumed, //
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await _settle(tester);
      expect(_day(d1), findsWidgets);
      await _close(tester);
    });

    for (final e in _screens.entries) {
      testWidgets('${e.key}：到了新的月份自己換；自己切到別的月份看的不動', (tester) async {
        await _open(tester, e.value);
        final now = bizMonth(), next = _next(now);
        expect(_month(now), findsWidgets);
        await pass(tester, next);
        expect(_month(next), findsWidgets, reason: '換到新的月份');
        expect(_month(now), findsNothing);
        // 自己往回看：下次換日不會被拉走
        await _tap(tester, find.byTooltip('上個月').first);
        expect(_month(now), findsWidgets);
        await pass(tester, DateTime(next.year, next.month, 2));
        expect(_month(now), findsWidgets);
        expect(_month(next), findsNothing);
        await _close(tester);
      });
    }

    testWidgets('帳務看的是上個月的帳：到了新的月份換到新的上個月', (tester) async {
      await _open(tester, (m) => StoreLedgerScreen(membership: m));
      final now = bizMonth(), last = _next(now, -1);
      if (_month(last).evaluate().isEmpty) {
        await _tap(tester, find.byKey(const Key('ledger-prev'))); // 上個月什麼都沒有會先看這個月
      }
      expect(_month(last), findsOneWidget);
      await pass(tester, _next(now));
      expect(_month(now), findsOneWidget);
      await _close(tester);
    });
  });

  // 老闆 2026-12-26：小城外的平板停在前一天，新訂位記錯天、當天的客人也沒按到入座 → 選「沒人碰就自己回到今天」
  group('訂位停在別天、10 分鐘沒有人碰：自己回到今天', () {
    late DateTime clock;
    setUp(() {
      clock = DateTime.now();
      reservationsIdleClock = () => clock;
    });
    tearDown(() {
      reservationsIdleClock = DateTime.now;
      shownTab.value = null;
    });
    final notice = find.textContaining('10 分鐘沒有人碰');
    DateTime other(int d) {
      final t = bizToday();
      return DateTime(t.year, t.month, t.day + d);
    }

    Future<void> pass(WidgetTester tester, int minutes) async {
      clock = clock.add(Duration(minutes: minutes));
      await tester.pump(const Duration(seconds: 31));
      await _settle(tester, 2);
    }

    /// 鎖定手機（或切到別的 App）[minutes] 分鐘再回來
    Future<void> away(WidgetTester tester, int minutes) async {
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      clock = clock.add(Duration(minutes: minutes));
      for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await _settle(tester);
    }

    testWidgets('滿 10 分鐘才回今天，並說原本停在哪一天', (tester) async {
      await _open(tester, (m) => ReservationsScreen(membership: m));
      await _tap(tester, find.byTooltip('前一天'));
      await pass(tester, 9);
      expect(_day(other(-1)), findsWidgets, reason: '還沒滿 10 分鐘');
      await pass(tester, 1);
      expect(_day(other(0)), findsWidgets);
      expect(_day(other(-1)), findsNothing);
      expect(notice, findsOneWidget);
      expect(find.textContaining('原本停在 ${dateText(other(-1))}'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('停在之後的日子也一樣', (tester) async {
      await _open(tester, (m) => ReservationsScreen(membership: m, initialDay: other(5)));
      expect(_day(other(5)), findsWidgets);
      await pass(tester, 10);
      expect(_day(other(0)), findsWidgets);
      await _close(tester);
    });

    testWidgets('有人在碰就不動，從最後一次碰開始算', (tester) async {
      await _open(tester, (m) => ReservationsScreen(membership: m));
      await _tap(tester, find.byTooltip('前一天'));
      await pass(tester, 9);
      await tester.tapAt(const Offset(250, 6000)); // 畫面空白的地方
      await pass(tester, 9);
      expect(_day(other(-1)), findsWidgets, reason: '9 分鐘前才碰過');
      await pass(tester, 1);
      expect(_day(other(0)), findsWidgets);
      await _close(tester);
    });

    testWidgets('電腦：滑鼠動一下、捲一下也算有人在用', (tester) async {
      await _open(tester, (m) => ReservationsScreen(membership: m));
      await _tap(tester, find.byTooltip('前一天'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(250, 6000));
      await pass(tester, 9);
      await mouse.moveTo(const Offset(250, 6050));
      await pass(tester, 9);
      expect(_day(other(-1)), findsWidgets, reason: '9 分鐘前滑鼠才動過');
      tester.binding.handlePointerEvent(const PointerScrollEvent(position: Offset(250, 6050), scrollDelta: Offset(0, 40)));
      await pass(tester, 9);
      expect(_day(other(-1)), findsWidgets, reason: '9 分鐘前才捲過');
      await pass(tester, 1);
      expect(_day(other(0)), findsWidgets);
      await _close(tester);
    });

    testWidgets('鍵盤、讀螢幕軟體按的（沒有手指或滑鼠的事件）也算有人在用（GPT 複驗 SP30）', (tester) async {
      await _open(tester, (m) => ReservationsScreen(membership: m));
      await pass(tester, 11); // 停在今天，放著 11 分鐘
      Focus.of(tester.element(find.descendant(of: find.byTooltip('前一天'), matching: find.byType(Icon)))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settle(tester, 2);
      expect(_day(other(-1)), findsWidgets);
      await pass(tester, 0);
      await pass(tester, 9);
      expect(_day(other(-1)), findsWidgets, reason: '9 分鐘前才按的，不能馬上帶回今天');
      await pass(tester, 1);
      expect(_day(other(0)), findsWidgets);
      await _close(tester);
    });

    testWidgets('上面開著對話框（正在填東西）不動，關掉重新算', (tester) async {
      await _open(tester, (m) => ReservationsScreen(membership: m));
      await _tap(tester, find.byTooltip('前一天'));
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      showDialog<void>(context: nav.context, builder: (_) => const AlertDialog(content: Text('填到一半'))).ignore();
      await _settle(tester, 2);
      await pass(tester, 30);
      expect(find.text('填到一半'), findsOneWidget);
      expect(_day(other(-1)), findsWidgets, reason: '還在填，不在底下換掉');
      nav.pop();
      await _settle(tester, 2);
      await pass(tester, 9);
      expect(_day(other(-1)), findsWidgets, reason: '剛關掉');
      await pass(tester, 1);
      expect(_day(other(0)), findsWidgets);
      await _close(tester);
    });

    testWidgets('手機鎖著超過 10 分鐘，一打開就是今天；一下就回來的不動', (tester) async {
      await _open(tester, (m) => ReservationsScreen(membership: m));
      await _tap(tester, find.byTooltip('前一天'));
      await away(tester, 9);
      expect(_day(other(-1)), findsWidgets);
      await pass(tester, 9);
      expect(_day(other(-1)), findsWidgets, reason: '9 分鐘前才回來看');
      await away(tester, 10);
      expect(_day(other(0)), findsWidgets);
      expect(notice, findsOneWidget);
      await _close(tester);
    });

    testWidgets('切到別的分頁很久：在別頁不跳提示，切回訂位才回今天', (tester) async {
      shownTab.value = '訂位';
      await _open(tester, (m) => ReservationsScreen(membership: m, embedded: true, labeled: true));
      await _tap(tester, find.byTooltip('前一天'));
      Future<void> tab(String t) async {
        shownTab.value = t;
        await _settle(tester);
      }

      await tab('班表');
      await pass(tester, 9);
      await tab('訂位');
      expect(_day(other(-1)), findsWidgets, reason: '一下就回來的不動');
      await pass(tester, 9);
      expect(_day(other(-1)), findsWidgets, reason: '9 分鐘前才切回來');
      await tab('班表');
      await pass(tester, 30);
      expect(notice, findsNothing, reason: '在看班表，不用跟他說訂位的事');
      await tab('訂位');
      expect(_day(other(0)), findsWidgets);
      expect(notice, findsOneWidget);
      await _close(tester);
    });

    testWidgets('本來就停在今天的，放一整晚換日也不跳提示', (tester) async {
      await _open(tester, (m) => ReservationsScreen(membership: m), cutoff: 24 * 60);
      final last = bizToday();
      expect(_day(last), findsWidgets);
      await pass(tester, 60);
      expect(notice, findsNothing);
      bizCutoffMinutes = 0; // 換日了
      expect(bizToday().isAfter(last), isTrue);
      await away(tester, 600);
      expect(_day(bizToday()), findsWidgets);
      expect(notice, findsNothing);
      await _close(tester);
    });
  });

  group('沒複製到（第 8 件）', () {
    /// 手機、瀏覽器不讓網頁複製
    void refuse(WidgetTester tester, bool on) =>
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async => on && call.method == 'Clipboard.setData'
                ? throw PlatformException(code: 'copy_fail')
                : null);

    testWidgets('訂位頁網址：沒複製到就說，把網址攤開來自己複製', (tester) async {
      await _open(tester, (m) => ReservationsScreen(membership: m));
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      Future<void> copy() async {
        await _tap(tester, find.byKey(const Key('res-link')));
        await _tap(tester, find.widgetWithText(FilledButton, '複製網址'));
      }

      refuse(tester, true);
      await copy();
      expect(find.text('已複製訂位頁網址'), findsNothing);
      final box = find.byKey(const Key('copy-by-hand'));
      expect(box, findsOneWidget);
      expect(
          tester
              .widget<SelectableText>(find.descendant(
                  of: box, matching: find.byType(SelectableText)))
              .data,
          contains('http'));
      await _tap(tester, find.text('關閉'));
      refuse(tester, false);
      await copy();
      expect(box, findsNothing);
      expect(find.text('已複製訂位頁網址'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('對話框裡的複製按鈕：沒複製到不會變成「已複製」', (tester) async {
      await _open(tester,
          (m) => const Center(child: CopyButton(text: 'ABC-123', label: '複製')));
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      refuse(tester, true);
      await _tap(tester, find.text('複製'));
      expect(find.text('已複製'), findsNothing);
      expect(find.text('ABC-123'), findsOneWidget);
      await _tap(tester, find.text('關閉'));
      refuse(tester, false);
      await tester.tap(find.text('複製'));
      await _settle(tester, 1);
      expect(find.text('已複製'), findsOneWidget);
      await _close(tester);
    });
  });
}
