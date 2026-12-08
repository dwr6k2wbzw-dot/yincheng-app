// 加到手機桌面的畫面（老闆 2026-12-08）。App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/install_app_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/widgets/install_app.dart';

void main() {
  Future<void> sheet(WidgetTester tester, InstallWay w) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: InstallSheet(way: w)))));

  testWidgets('安卓能一鍵：一顆安裝按鈕，沒有步驟', (tester) async {
    await sheet(tester, InstallWay.prompt);
    expect(find.byKey(const Key('install-now')), findsOneWidget);
    expect(find.textContaining('加入主畫面'), findsNothing);
  });

  testWidgets('iPhone：照步驟加，提醒第一次要再登入', (tester) async {
    await sheet(tester, InstallWay.ios);
    expect(find.byKey(const Key('install-now')), findsNothing);
    expect(find.textContaining('加入主畫面'), findsOneWidget);
    expect(find.textContaining('再登入一次'), findsOneWidget);
  });

  testWidgets('LINE 裡：改用手機瀏覽器打開，沒反應就複製網址', (tester) async {
    await sheet(tester, InstallWay.line);
    expect(find.byKey(const Key('install-open-browser')), findsOneWidget);
    expect(find.byKey(const Key('install-copy')), findsOneWidget);
  });

  testWidgets('登入頁的提醒只在 LINE、IG、FB 裡出現', (tester) async {
    Future<void> notice(InstallWay w) =>
        tester.pumpWidget(MaterialApp(home: Scaffold(body: InAppBrowserNotice(way: w))));
    await notice(InstallWay.line);
    expect(find.byKey(const Key('inapp-notice')), findsOneWidget);
    expect(find.byKey(const Key('inapp-open-browser')), findsOneWidget);
    await notice(InstallWay.inApp);
    expect(find.byKey(const Key('inapp-notice')), findsOneWidget);
    expect(find.byKey(const Key('inapp-open-browser')), findsNothing);
    await notice(InstallWay.ios);
    expect(find.byKey(const Key('inapp-notice')), findsNothing);
  });
}
