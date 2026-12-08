import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/install_hint.dart';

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
}
