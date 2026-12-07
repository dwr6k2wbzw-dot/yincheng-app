// 淺色模式（修改清單 #54，老闆 2026-12-07：跟手機設定自動切，也能自己選；只在公版）與訂位頁配色（ops 0214）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/booking_profile.dart';
import 'package:yincheng_ops/services/theme_pref.dart';
import 'package:yincheng_ops/theme.dart';

/// WCAG 的對比（兩個顏色的相對亮度）
double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (x > y ? x + 0.05 : y + 0.05) / (x > y ? y + 0.05 : x + 0.05);
}

void main() {
  test('兩家店一律黑金：不管選什麼、手機是深是淺', () {
    for (final c in ThemeChoice.values) {
      for (final b in Brightness.values) {
        expect(
            identical(paletteFor(saas: false, choice: c, platform: b),
                StorePalette.gold),
            isTrue,
            reason: '$c $b');
      }
    }
  });

  test('公版：跟手機設定就照手機；選深色、淺色就固定', () {
    StorePalette p(ThemeChoice c, Brightness b) =>
        paletteFor(saas: true, choice: c, platform: b);
    expect(
        identical(p(ThemeChoice.system, Brightness.light), StorePalette.light),
        isTrue);
    expect(identical(p(ThemeChoice.system, Brightness.dark), StorePalette.gold),
        isTrue);
    expect(identical(p(ThemeChoice.dark, Brightness.light), StorePalette.gold),
        isTrue);
    expect(identical(p(ThemeChoice.light, Brightness.dark), StorePalette.light),
        isTrue);
  });

  test('淺色的字在底色、卡片、輸入框上都過 WCAG AA（4.5:1）；主色按鈕上的字也過', () {
    const p = StorePalette.light;
    expect(p.brightness, Brightness.light);
    expect(StorePalette.gold.brightness, Brightness.dark);
    for (final bg in {
      'bg': p.bg,
      'card': p.card,
      'cardHigh': p.cardHigh,
      'nav': p.nav
    }.entries) {
      for (final fg in {
        'text': p.text,
        'muted': p.muted,
        'primary': p.primary,
        'good': p.good,
        'warn': p.warn,
        'bad': p.bad
      }.entries) {
        expect(_contrast(fg.value, bg.value), greaterThanOrEqualTo(4.5),
            reason: '${fg.key} 在 ${bg.key} 上');
      }
    }
    expect(_contrast(p.onPrimary, p.primary), greaterThanOrEqualTo(4.5));
    // 交接的「新」：深色時是黑字、淺色時是米白字，都放在警示色上
    expect(_contrast(p.bg, p.warn), greaterThanOrEqualTo(4.5));
    expect(_contrast(StorePalette.gold.bg, StorePalette.gold.warn),
        greaterThanOrEqualTo(4.5));
    // 左側導覽選到的那一列：淡金底上的古銅字
    final sel = Color.alphaBlend(p.primary.withValues(alpha: 0.14), p.nav);
    expect(_contrast(p.primary, sel), greaterThanOrEqualTo(4.5));
  });

  test('淺色的主題設定：亮色系、底色與輸入框照米白', () {
    final t = buildTheme(StorePalette.light);
    expect(t.brightness, Brightness.light);
    expect(t.colorScheme.brightness, Brightness.light);
    expect(t.scaffoldBackgroundColor, StorePalette.light.bg);
    expect(buildTheme(StorePalette.gold).brightness, Brightness.dark);
  });

  test('外觀的選擇記在這台裝置：沒存過＝跟手機，存了下次照用，看不懂的值回到跟手機', () async {
    SharedPreferences.setMockInitialValues({});
    await loadThemeChoice();
    expect(themeChoice.value, ThemeChoice.system);
    await setThemeChoice(ThemeChoice.light);
    expect(themeChoice.value, ThemeChoice.light);
    themeChoice.value = ThemeChoice.system;
    await loadThemeChoice();
    expect(themeChoice.value, ThemeChoice.light);
    SharedPreferences.setMockInitialValues({'theme_choice': 'neon'});
    await loadThemeChoice();
    expect(themeChoice.value, ThemeChoice.system);
    expect([for (final c in ThemeChoice.values) themeChoiceLabel(c)],
        ['跟手機設定', '深色', '淺色']);
  });

  test('訂位頁配色：資料庫有這一欄才帶；空的、看不懂的當黑金；沒這一欄存檔不送', () {
    expect(BookingProfile.themes, ['dark', 'light', 'forest', 'wine']);
    expect(BookingProfile.fromRow({'theme': 'wine'}).theme, 'wine');
    expect(BookingProfile.fromRow({'theme': null}).theme, 'dark');
    expect(BookingProfile.fromRow({'theme': 'neon'}).theme, 'dark');
    expect(BookingProfile.fromRow({}).theme, isNull);
    expect(
        BookingProfile.fromRow({'theme': 'light'}).toRow()['theme'], 'light');
    expect(BookingProfile.fromRow({}).toRow().containsKey('theme'), isFalse);
    expect(BookingProfile.themeNames.keys, BookingProfile.themes);
  });
}
