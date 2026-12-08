import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/install_hint.dart';
import 'package:yincheng_ops/widgets/install_app.dart';

/// 加到手機桌面（老闆 2026-12-08，兩家店和公版都有）
void main() {
  test('JS 回的字對到哪一種；讀不到當電腦', () {
    expect(installWayOf('installed'), InstallWay.installed);
    expect(installWayOf('prompt'), InstallWay.prompt);
    expect(installWayOf('ios'), InstallWay.ios);
    expect(installWayOf('ios-other'), InstallWay.iosOther);
    expect(installWayOf('line'), InstallWay.line);
    expect(installWayOf('inapp'), InstallWay.inApp);
    expect(installWayOf('android'), InstallWay.android);
    expect(installWayOf(null), InstallWay.desktop);
    expect(installWayOf('???'), InstallWay.desktop);
  });

  test('選單、自動跳：已經在桌面、電腦不出現；示範版、寬螢幕、看過了不自動跳', () {
    expect(installEntryShown(InstallWay.installed), isFalse);
    expect(installEntryShown(InstallWay.desktop), isFalse);
    for (final w in [InstallWay.prompt, InstallWay.ios, InstallWay.line, InstallWay.inApp, InstallWay.android]) {
      expect(installEntryShown(w), isTrue, reason: '$w');
    }
    expect(installHintAuto(way: InstallWay.ios, seen: false, demo: false, wide: false), isTrue);
    expect(installHintAuto(way: InstallWay.ios, seen: true, demo: false, wide: false), isFalse);
    expect(installHintAuto(way: InstallWay.ios, seen: false, demo: true, wide: false), isFalse);
    expect(installHintAuto(way: InstallWay.ios, seen: false, demo: false, wide: true), isFalse);
    expect(installHintAuto(way: InstallWay.installed, seen: false, demo: false, wide: false), isFalse);
  });

  test('步驟：iPhone、安卓選單、App 裡的瀏覽器有步驟；一鍵、LINE 用按鈕', () {
    expect(installSteps(InstallWay.ios).join(), contains('加入主畫面'));
    expect(installSteps(InstallWay.iosOther).join(), contains('加入主畫面'));
    expect(installSteps(InstallWay.android).join(), contains('安裝應用程式'));
    expect(installSteps(InstallWay.inApp).join(), contains('複製網址'));
    expect(installSteps(InstallWay.prompt), isEmpty);
    expect(installSteps(InstallWay.line), isEmpty);
  });

  test('複製的網址拿掉 LINE 的參數和 #，其他參數留著', () {
    expect(installPageUrl(Uri.parse('https://a.com/app/?invite=X&openExternalBrowser=1#/home')),
        'https://a.com/app/?invite=X');
    expect(installPageUrl(Uri.parse('https://a.com/app/?openExternalBrowser=1')), 'https://a.com/app/');
  });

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
