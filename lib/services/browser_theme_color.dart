import 'dart:js_interop';

import '../theme.dart';

// 外觀（修改清單 #54）：瀏覽器上方（手機網址列）、捲過頭露出來的底色跟著 App 換。
// JS 在 tool/patch_index.py（兩家店）、tool/saas_boot.py（公版）。放在自己這個檔：只有 main.dart 用（網頁專用），
// theme_pref.dart 才能在一般（非瀏覽器）的測試裡用。
@JS('ycThemeColor')
external void _themeColor(JSString hex);

void applyBrowserThemeColor(StorePalette p) {
  try {
    final v = p.bg.toARGB32() & 0xFFFFFF;
    _themeColor('#${v.toRadixString(16).padLeft(6, '0').toUpperCase()}'.toJS);
  } catch (_) {} // 兩家店、測試環境沒有這支 JS
}
