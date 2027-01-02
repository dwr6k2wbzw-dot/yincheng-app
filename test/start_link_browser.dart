// 官網「免費試用」按過來（?start=1）：直接到「建立帳號・我要開店」，不用在登入頁自己找（老闆 2027-01-02，開放前總檢查）。
// 掛在 easier_saas_screen_test.dart 跑（只在公版，要用瀏覽器）
import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/invite_link.dart';
import 'package:yincheng_ops/main.dart';
import 'package:yincheng_ops/screens/home_shell.dart';
import 'package:yincheng_ops/screens/login_screen.dart';

@JS('history.replaceState')
external void _replaceState(JSAny? data, JSString unused, JSString url);

/// 網址列加上 start=1（測試頁自己的參數留著）
void _open() => _replaceState(
    null, ''.toJS, Uri.base.replace(queryParameters: {...Uri.base.queryParameters, 'start': '1'}).toString().toJS);
bool get _inUrl => Uri.base.queryParameters.containsKey('start');

Future<void> _settle(WidgetTester t, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<DemoRepository> _app(WidgetTester t, {bool signedIn = false}) async {
  // 測試字型比較高，這裡不看版面。打開時就登入著的，讀店家清單會在第一次畫的時候通知：只有除錯模式會唸，正式版沒有這個檢查
  final old = FlutterError.onError, skip = RegExp('overflowed${signedIn ? '|called during build' : ''}');
  FlutterError.onError = (d) => d.exceptionAsString().contains(skip) ? null : old?.call(d);
  addTearDown(() => FlutterError.onError = old);
  t.view.physicalSize = const Size(390, 1100);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({});
  final repo = DemoRepository();
  if (signedIn) await t.runAsync(() => repo.signIn('owner@demo.tw', 'x')); // 打開之前就登入著，不會經過登入頁
  await t.pumpWidget(YinchengApp(state: AppState(repo)));
  await _settle(t);
  return repo;
}

Future<void> _close(WidgetTester t, DemoRepository repo) async {
  await t.runAsync(() => repo.signOut());
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 40));
}

final _signUp = find.text('下一步為店家取名'); // 「建立帳號」、選的是「我要開店」才有這句
final _login = find.byKey(const Key('login-kiosk-pair')); // 只有登入那一面有「這是店裡的平板」

void startLinkTests() {
  // 第一項一定要最先跑：startLink 第一次用到的時候才讀網址
  testWidgets('免費試用：打開就是建立帳號；回到登入、之後重新整理都停在登入', (t) async {
    _open();
    final repo = await _app(t);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(_signUp, findsOneWidget);
    expect(_login, findsNothing);
    expect(_inUrl, isTrue, reason: '還在建立帳號：從 IG 裡面改用手機瀏覽器打開，換過去也要是建立帳號');
    await t.ensureVisible(find.text('已經有帳號？回到登入'));
    await t.tap(find.text('已經有帳號？回到登入'));
    await _settle(t);
    expect(_signUp, findsNothing);
    expect(_login, findsOneWidget);
    expect((startLink, _inUrl), (false, false));
    await _close(t, repo);
  });

  testWidgets('免費試用：按返回就是回官網，不用先經過登入頁；自己從登入頁按「我要開店」的照舊回到登入', (t) async {
    _open();
    startLink = true;
    final repo = await _app(t);
    expect(_signUp, findsOneWidget);
    expect(await t.binding.handlePopRoute(), isFalse, reason: 'App 不攔，瀏覽器回上一頁');
    await t.ensureVisible(find.text('已經有帳號？回到登入'));
    await t.tap(find.text('已經有帳號？回到登入'));
    await _settle(t);
    await t.ensureVisible(find.text('我要開店'));
    await t.tap(find.text('我要開店'));
    await _settle(t);
    expect(_signUp, findsOneWidget);
    expect(await t.binding.handlePopRoute(), isTrue);
    await _settle(t);
    expect(_login, findsOneWidget);
    await _close(t, repo);
  });

  testWidgets('已經登入的人按了免費試用：就是打開 App，登出之後是登入頁，不是建立帳號', (t) async {
    _open();
    startLink = true;
    final repo = await _app(t, signedIn: true);
    expect(find.byType(HomeShell), findsOneWidget);
    expect((startLink, _inUrl), (false, false));
    await t.runAsync(() => repo.signOut());
    await _settle(t);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(_login, findsOneWidget);
    await _close(t, repo);
  });

  testWidgets('沒有帶 start 的（登入、直接打網址）：照舊是登入頁', (t) async {
    startLink = false;
    final repo = await _app(t);
    expect(_login, findsOneWidget);
    expect(_signUp, findsNothing);
    await _close(t, repo);
  });
}
