// 外觀（修改清單 #54，老闆 2026-12-07：跟手機設定自動切，也能自己選；同一天「兩家店也開」）：記在這支手機上
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../theme.dart';

// 公版、示範版跟兩家店 App 在同一個網域，瀏覽器的記錄是共用的：公版另外取名字，
// 不然在示範版選了淺色，同一個瀏覽器裡的兩家店也跟著變（程式審查 2026-12-08）。
// 載入畫面讀同一個名字：兩家店 tool/patch_index.py、公版 tool/saas_boot.py
const _key = AppConfig.selfSignup ? 'saas_theme_choice' : 'theme_choice';

/// 沒選過用哪一種：公版、兩家店都是深色，自己選了才換
/// 沒選過一律深色（公版原本跟手機設定；老闆 2026-12-08「公版預設的外觀顏色都改為深色」）
const defaultThemeChoice = ThemeChoice.dark;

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
