// 自動更新（老闆 2026-12-08「不要手動按更新」）：什麼時候自己換新版、什麼時候不換。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/auto_update.dart';
import 'package:yincheng_ops/data/data_changes.dart';
import 'package:yincheng_ops/widgets/auto_updater.dart';

class _Fake {
  DateTime t = DateTime(2026, 12, 8, 15);
  bool hasNew = true;
  bool reloadOk = true;
  int checks = 0;
  final fresh = <bool>[];
  final reloads = <String?>[];
  final nav = GlobalKey<NavigatorState>();
}

Future<_Fake> _pump(WidgetTester tester,
    {Widget? home,
    bool enabled = true,
    void Function(OverlayState)? announce}) async {
  final f = _Fake();
  await tester.pumpWidget(MaterialApp(
    navigatorKey: f.nav,
    builder: (context, child) => AutoUpdater(
      navigatorKey: f.nav,
      enabled: enabled,
      now: () => f.t,
      check: ({bool fresh = false}) async {
        f.checks++;
        f.fresh.add(fresh);
        return f.hasNew;
      },
      reload: (tab) {
        f.reloads.add(tab);
        return f.reloadOk;
      },
      announceUpdated: announce,
      child: child!,
    ),
    home: home ?? const Scaffold(body: Center(child: Text('主畫面'))),
  ));
  return f;
}

/// 時間往前走（假時鐘跟計時器一起走，30 秒一步）
Future<void> _wait(WidgetTester tester, _Fake f, Duration d) async {
  var left = d;
  while (left > Duration.zero) {
    final step =
        left < const Duration(seconds: 30) ? left : const Duration(seconds: 30);
    f.t = f.t.add(step);
    await tester.pump(step);
    left -= step;
  }
}

Future<void> _lifecycle(
    WidgetTester tester, List<AppLifecycleState> states) async {
  for (final s in states) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
  await tester.pump();
}

void main() {
  tearDown(() {
    shownTab.value = null;
    autoUpdateBlockers.clear();
  });

  group('什麼時候可以換', () {
    test('只有主畫面、沒在打字、沒填到一半、2 分鐘沒碰才換', () {
      const idle = Duration(minutes: 2);
      expect(
          autoUpdateSafe(
              atRoot: true, typing: false, blocked: false, idle: idle),
          isTrue);
      expect(
          autoUpdateSafe(
              atRoot: false, typing: false, blocked: false, idle: idle),
          isFalse);
      expect(
          autoUpdateSafe(
              atRoot: true, typing: true, blocked: false, idle: idle),
          isFalse);
      expect(
          autoUpdateSafe(
              atRoot: true, typing: false, blocked: true, idle: idle),
          isFalse);
      expect(
          autoUpdateSafe(
              atRoot: true,
              typing: false,
              blocked: false,
              idle: const Duration(seconds: 119)),
          isFalse);
    });

    test('填到一半的檢查出錯：當作有填東西，不換', () {
      autoUpdateBlockers.add(() => throw StateError('壞掉'));
      expect(autoUpdateBlocked(), isTrue);
      autoUpdateBlockers.clear();
      autoUpdateBlockers.add(() => false);
      expect(autoUpdateBlocked(), isFalse);
    });

    test('讀回重新載入前的分頁', () {
      final u = parseUpdated('{"tab":"訂位","ok":true}')!;
      expect(u.tab, '訂位');
      expect(u.ok, isTrue);
      expect(parseUpdated('{"tab":"","ok":false}')!.ok, isFalse);
      expect(parseUpdated('{"ok":true}')!.tab, '');
      expect(parseUpdated(null), isNull);
      expect(parseUpdated(''), isNull);
      expect(parseUpdated('不是 JSON'), isNull);
      expect(parseUpdated('[1]'), isNull);
    });
  });

  group('自動換新版', () {
    testWidgets('有新版、2 分鐘沒碰：自己換，帶著現在的分頁', (tester) async {
      shownTab.value = '訂位';
      final f = await _pump(tester);
      await _wait(tester, f, const Duration(seconds: 90));
      expect(f.reloads, isEmpty, reason: '還不到 2 分鐘');
      await _wait(tester, f, const Duration(seconds: 30));
      expect(f.reloads, ['訂位']);
      await _wait(tester, f, const Duration(minutes: 5));
      expect(f.reloads, hasLength(1), reason: '已經在重新載入，不再換');
    });

    testWidgets('沒有新版：不換，2 分鐘問一次', (tester) async {
      final f = await _pump(tester)
        ..hasNew = false;
      await _wait(tester, f, const Duration(minutes: 6));
      expect(f.reloads, isEmpty);
      expect(f.checks, 3);
    });

    testWidgets('剛碰過：從最後一次碰算 2 分鐘', (tester) async {
      final f = await _pump(tester);
      await _wait(tester, f, const Duration(seconds: 90));
      await tester.tap(find.text('主畫面'));
      await _wait(tester, f, const Duration(seconds: 90));
      expect(f.reloads, isEmpty);
      await _wait(tester, f, const Duration(seconds: 60));
      expect(f.reloads, hasLength(1));
    });

    testWidgets('開著對話框（或另外開的頁面）：不換；關掉之後才換', (tester) async {
      final f = await _pump(tester,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const AlertDialog(content: Text('對話框'))),
                child: const Text('打開'),
              ),
            ),
          ));
      await tester.tap(find.text('打開'));
      await tester.pumpAndSettle();
      await _wait(tester, f, const Duration(minutes: 5));
      expect(f.reloads, isEmpty);
      f.nav.currentState!.pop();
      await tester.pumpAndSettle();
      await _wait(tester, f, const Duration(seconds: 30));
      expect(f.reloads, hasLength(1));
    });

    testWidgets('游標在輸入框裡：不換', (tester) async {
      final f = await _pump(tester,
          home: const Scaffold(body: TextField(autofocus: true)));
      await tester.pump();
      await _wait(tester, f, const Duration(minutes: 5));
      expect(f.reloads, isEmpty);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await _wait(tester, f, const Duration(seconds: 30));
      expect(f.reloads, hasLength(1));
    });

    testWidgets('登入、建店填到一半：不換', (tester) async {
      var filled = true;
      bool form() => filled;
      autoUpdateBlockers.add(form);
      final f = await _pump(tester);
      await _wait(tester, f, const Duration(minutes: 5));
      expect(f.reloads, isEmpty);
      filled = false;
      await _wait(tester, f, const Duration(seconds: 30));
      expect(f.reloads, hasLength(1));
    });

    testWidgets('這個新版剛自動換過（載回來還是舊的）：不一直試，2 分鐘後再問', (tester) async {
      final f = await _pump(tester)
        ..reloadOk = false;
      await _wait(tester, f, const Duration(minutes: 2));
      expect(f.reloads, hasLength(1));
      await _wait(tester, f, const Duration(seconds: 90));
      expect(f.reloads, hasLength(1));
      await _wait(tester, f, const Duration(seconds: 30));
      expect(f.reloads, hasLength(2));
    });

    testWidgets('從背景切回來：馬上問；2 秒內沒人碰就換', (tester) async {
      final f = await _pump(tester);
      await _lifecycle(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused
      ]);
      f.t = f.t.add(const Duration(minutes: 10)); // 在背景 10 分鐘（計時器沒在走）
      await _lifecycle(tester, [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed
      ]);
      expect(f.fresh, contains(true));
      expect(f.reloads, isEmpty, reason: '先等 2 秒，還沒送完的存檔先送完');
      f.t = f.t.add(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      expect(f.reloads, hasLength(1));
    });

    testWidgets('從背景切回來、馬上點了畫面：不換，等 2 分鐘沒碰', (tester) async {
      final f = await _pump(tester);
      await _lifecycle(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused
      ]);
      f.t = f.t.add(const Duration(minutes: 10));
      await _lifecycle(tester, [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed
      ]);
      f.t = f.t.add(const Duration(seconds: 1));
      await tester.tap(find.text('主畫面'));
      f.t = f.t.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(f.reloads, isEmpty);
      await _wait(tester, f, const Duration(minutes: 2, seconds: 30));
      expect(f.reloads, hasLength(1));
    });

    testWidgets('示範版（關掉）：不問、不換', (tester) async {
      final f = await _pump(tester, enabled: false);
      await _wait(tester, f, const Duration(minutes: 5));
      expect(f.checks, 0);
      expect(f.reloads, isEmpty);
    });

    testWidgets('剛更新完：主畫面出來後提示一次', (tester) async {
      final shown = <OverlayState>[];
      await _pump(tester, announce: shown.add);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(shown, isEmpty);
      await tester.pump(const Duration(milliseconds: 300));
      expect(shown, hasLength(1));
    });
  });
}
