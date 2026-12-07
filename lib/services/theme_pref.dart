// 外觀（修改清單 #54，老闆 2026-12-07：跟手機設定自動切，也能自己選；同一天「兩家店也開」）：記在這支手機上
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../theme.dart';

const _key = 'theme_choice';

/// 沒選過用哪一種：公版跟手機；兩家店照舊深色（黑金），自己選了才換
const defaultThemeChoice = AppConfig.selfSignup ? ThemeChoice.system : ThemeChoice.dark;

/// 目前的選擇；main.dart 聽它換配色
final themeChoice = ValueNotifier<ThemeChoice>(defaultThemeChoice);

ThemeChoice _parse(String? v) =>
    ThemeChoice.values.where((c) => c.name == v).firstOrNull ??
    defaultThemeChoice;

Future<void> loadThemeChoice() async {
  try {
    final p = await SharedPreferences.getInstance();
    themeChoice.value = _parse(p.getString(_key));
  } catch (_) {} // 讀不到就用預設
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
