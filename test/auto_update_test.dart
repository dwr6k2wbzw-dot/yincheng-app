// 自動更新（老闆 2026-12-08「不要手動按更新」）：什麼時候自己換新版、什麼時候不換。
import 'dart:io';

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
  int prepares = 0;
  Duration prepareTakes = Duration.zero;
}

Future<_Fake> _pump(WidgetTester tester,
    {Widget? home,
    bool enabled = true,
    bool launch = false,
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
      checkOnLaunch: launch,
      prepare: () async {
        f.prepares++;
        if (f.prepareTakes > Duration.zero) {
          await Future<void>.delayed(f.prepareTakes);
        }
        return true;
      },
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

  group('自動換新版（只在打開時換，老闆 2026-12-10）', () {
    Future<void> away(WidgetTester tester, _Fake f, Duration d) async {
      await _lifecycle(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused
      ]);
      f.t = f.t.add(d); // 在背景（計時器沒在走）
      await _lifecycle(tester, [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed
      ]);
    }

    Future<void> twoSeconds(WidgetTester tester, _Fake f) async {
      f.t = f.t.add(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
    }

    testWidgets('用到一半、放著不動：不問、不換', (tester) async {
      final f = await _pump(tester);
      await _wait(tester, f, const Duration(minutes: 30));
      expect(f.checks, 0);
      expect(f.reloads, isEmpty);
    });

    testWidgets('從背景切回來：馬上問；2 秒內沒人碰就換，帶著現在的分頁', (tester) async {
      shownTab.value = '訂位';
      final f = await _pump(tester);
      await away(tester, f, const Duration(minutes: 10));
      expect(f.fresh, [true]);
      expect(f.reloads, isEmpty, reason: '先等 2 秒，還沒送完的存檔先送完');
      await twoSeconds(tester, f);
      expect(f.reloads, ['訂位']);
      expect(f.prepares, 1, reason: '重新載入前先把新版存好（2026-12-16）');
    });

    testWidgets('只切出去一下（不到 2 分鐘）：不換', (tester) async {
      final f = await _pump(tester);
      await away(tester, f, const Duration(seconds: 30));
      await twoSeconds(tester, f);
      expect(f.reloads, isEmpty);
      await _wait(tester, f, const Duration(minutes: 10));
      expect(f.reloads, isEmpty, reason: '用到一半不換');
    });

    testWidgets('切回來馬上點了畫面：這次不換，下次打開再換', (tester) async {
      final f = await _pump(tester);
      await away(tester, f, const Duration(minutes: 10));
      f.t = f.t.add(const Duration(seconds: 1));
      await tester.tap(find.text('主畫面'));
      await twoSeconds(tester, f);
      expect(f.reloads, isEmpty);
      await _wait(tester, f, const Duration(minutes: 10));
      expect(f.reloads, isEmpty);
      await away(tester, f, const Duration(minutes: 5));
      await twoSeconds(tester, f);
      expect(f.reloads, hasLength(1));
    });

    testWidgets('沒有新版：不換', (tester) async {
      final f = await _pump(tester)
        ..hasNew = false;
      await away(tester, f, const Duration(minutes: 10));
      await twoSeconds(tester, f);
      expect(f.checks, 1);
      expect(f.reloads, isEmpty);
    });

    testWidgets('開著對話框（或另外開的頁面）：不換', (tester) async {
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
      f.t = f.t.add(const Duration(minutes: 3));
      await away(tester, f, const Duration(minutes: 10));
      await twoSeconds(tester, f);
      expect(f.reloads, isEmpty);
    });

    testWidgets('游標在輸入框裡：不換', (tester) async {
      final f = await _pump(tester,
          home: const Scaffold(body: TextField(autofocus: true)));
      await tester.pump();
      await away(tester, f, const Duration(minutes: 10));
      await twoSeconds(tester, f);
      expect(f.reloads, isEmpty);
    });

    testWidgets('登入、建店填到一半：不換', (tester) async {
      bool form() => true;
      autoUpdateBlockers.add(form);
      final f = await _pump(tester);
      await away(tester, f, const Duration(minutes: 10));
      await twoSeconds(tester, f);
      expect(f.reloads, isEmpty);
    });

    testWidgets('這個新版剛自動換過（載回來還是舊的）：這次不再試，下次打開再問', (tester) async {
      final f = await _pump(tester)
        ..reloadOk = false;
      await away(tester, f, const Duration(minutes: 10));
      await twoSeconds(tester, f);
      expect(f.reloads, hasLength(1));
      await _wait(tester, f, const Duration(minutes: 10));
      expect(f.reloads, hasLength(1));
      await away(tester, f, const Duration(minutes: 10));
      await twoSeconds(tester, f);
      expect(f.reloads, hasLength(2));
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

  group('打開就換新版（老闆 2026-12-16「小鈴鐺一直說有新版本」）', () {
    Future<void> secs(WidgetTester tester, _Fake f, int n) async {
      for (var i = 0; i < n; i++) {
        f.t = f.t.add(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
    }

    testWidgets('打開時有新版：3 秒後問、先存好新版，再換（帶著分頁）', (tester) async {
      shownTab.value = '總覽';
      final f = await _pump(tester, launch: true);
      await secs(tester, f, 2);
      expect(f.checks, 0, reason: '先讓主畫面出來');
      await secs(tester, f, 1);
      expect(f.fresh, [true]);
      expect(f.prepares, 1);
      expect(f.reloads, ['總覽']);
    });

    testWidgets('打開後馬上點了畫面：20 秒內照樣換', (tester) async {
      final f = await _pump(tester, launch: true)
        ..prepareTakes = const Duration(seconds: 10);
      await secs(tester, f, 1);
      await tester.tap(find.text('主畫面'));
      await secs(tester, f, 14);
      expect(f.reloads, hasLength(1));
    });

    testWidgets('下載超過 20 秒、中間用過畫面：這次不換，下次切回來再換', (tester) async {
      final f = await _pump(tester, launch: true)
        ..prepareTakes = const Duration(seconds: 30);
      await secs(tester, f, 5);
      await tester.tap(find.text('主畫面'));
      await secs(tester, f, 30);
      expect(f.reloads, isEmpty);
      await _lifecycle(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
      f.t = f.t.add(const Duration(minutes: 10));
      f.prepareTakes = Duration.zero;
      await _lifecycle(tester, [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await secs(tester, f, 2);
      expect(f.reloads, hasLength(1));
    });

    testWidgets('下載超過 20 秒：過了剛打開的時間就不換，等下次打開', (tester) async {
      final f = await _pump(tester, launch: true)
        ..prepareTakes = const Duration(seconds: 30);
      await _wait(tester, f, const Duration(minutes: 3));
      expect(f.prepares, 1);
      expect(f.reloads, isEmpty);
    });

    testWidgets('打開時沒有新版：不換，之後也不一直問', (tester) async {
      final f = await _pump(tester, launch: true)
        ..hasNew = false;
      await _wait(tester, f, const Duration(minutes: 10));
      expect(f.checks, 1);
      expect(f.prepares, 0);
      expect(f.reloads, isEmpty);
    });

    testWidgets('打開時游標在輸入框（例如登入頁）：不換', (tester) async {
      final f = await _pump(tester, launch: true, home: const Scaffold(body: TextField(autofocus: true)));
      await secs(tester, f, 5);
      expect(f.reloads, isEmpty);
    });
  });

  // 老闆 2026-12-16 選「更新時不跳提示」：換完新版不再跳「已更新到最新版」（回到更新前那一頁照舊）
  test('換完新版不跳「已更新到最新版」', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(main.contains('announceUpdated:'), isFalse);
    expect(main.contains("'已更新到最新版'"), isFalse);
    expect(main.contains('takeUpdated()'), isTrue);
  });
}
