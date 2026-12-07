// 外觀（修改清單 #54，老闆 2026-12-07：跟手機設定自動切，也能自己選；只在公版）：記在這支手機上
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme.dart';

const _key = 'theme_choice';

/// 目前的選擇；main.dart 聽它換配色
final themeChoice = ValueNotifier<ThemeChoice>(ThemeChoice.system);

ThemeChoice _parse(String? v) =>
    ThemeChoice.values.where((c) => c.name == v).firstOrNull ??
    ThemeChoice.system;

Future<void> loadThemeChoice() async {
  try {
    final p = await SharedPreferences.getInstance();
    themeChoice.value = _parse(p.getString(_key));
  } catch (_) {} // 讀不到就跟手機
}

Future<void> setThemeChoice(ThemeChoice c) async {
  themeChoice.value = c;
  try {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, c.name);
  } catch (_) {} // 存不進去這次照樣換，下次打開回到跟手機
}

String themeChoiceLabel(ThemeChoice c) => switch (c) {
      ThemeChoice.system => '跟手機設定',
      ThemeChoice.dark => '深色',
      ThemeChoice.light => '淺色',
    };

@JS('ycThemeColor')
external void _themeColor(JSString hex);

/// 瀏覽器上方（手機網址列）、捲過頭露出來的底色跟著 App 換（JS 在 tool/saas_boot.py，只有公版有）
void applyBrowserThemeColor(StorePalette p) {
  try {
    final v = p.bg.toARGB32() & 0xFFFFFF;
    _themeColor('#${v.toRadixString(16).padLeft(6, '0').toUpperCase()}'.toJS);
  } catch (_) {} // 兩家店、測試環境沒有這支 JS
}
