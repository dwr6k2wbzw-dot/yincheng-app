import 'dart:js_interop';

import '../data/install_hint.dart';

export '../data/install_hint.dart';

// 加到手機桌面（老闆 2026-12-08）：JS 在 tool/patch_index.py（yc-install）
@JS('ycInstallInfo')
external JSString? _info();
@JS('ycInstallPrompt')
external JSPromise<JSString> _prompt();
@JS('ycOpenInBrowser')
external void _openInBrowser();

/// 這台手機能怎麼加到桌面（本機測試、讀不到時當電腦）
InstallWay installWay() {
  try {
    return installWayOf(_info()?.toDart);
  } catch (_) {
    return InstallWay.desktop;
  }
}

/// 跳出手機的安裝框（要在按下去的當下叫）：裝了回 true
Future<bool> installPrompt() async {
  try {
    return (await _prompt().toDart).toDart == 'accepted';
  } catch (_) {
    return false;
  }
}

/// LINE 裡：改用手機的瀏覽器打開同一個網址
void openInPhoneBrowser() {
  try {
    _openInBrowser();
  } catch (_) {}
}
