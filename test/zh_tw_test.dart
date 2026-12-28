// 日期、內建按鈕的文字只帶臺灣中文（lib/zh_tw.dart，2026-12-28 打開 App 變快）：
// 跟 Flutter 內建那一份（帶八十幾種語言）的臺灣中文要一模一樣。Flutter 升級後兩邊不一樣，這裡會擋
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:yincheng_ops/zh_tw.dart';

/// App 裡每一個寫出來的日期格式（含語言）：直接從程式裡找，之後新增的也會對到
List<(String, String?)> _formats() {
  final found = <(String, String?)>{};
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
    for (final m in RegExp(r"DateFormat\('([^']+)'(?:, '(\w+)')?\)").allMatches(f.readAsStringSync())) {
      found.add((m[1]!, m[2]));
    }
  }
  return found.toList();
}

List<String> _dates() => [
      for (final (pattern, locale) in _formats())
        for (final d in [DateTime(2026, 1, 4, 0, 5), DateTime(2026, 12, 28, 23, 59), DateTime(2027, 2, 7, 12), DateTime(2026, 10, 31, 9, 30)])
          '$pattern $locale ${DateFormat(pattern, locale).format(d)}',
      for (final skeleton in [DateFormat.y, DateFormat.yMd, DateFormat.yMMMd, DateFormat.MMMEd, DateFormat.yMMMMEEEEd, DateFormat.yMMMM, DateFormat.MMMd, DateFormat.jm, DateFormat.Hm])
        skeleton('zh_TW').format(DateTime(2026, 12, 28, 23, 59)),
    ];

Future<List<String>> _texts(List<LocalizationsDelegate<dynamic>> delegates) async {
  const zh = Locale('zh', 'TW');
  Future<T> load<T>() async =>
      await delegates.whereType<LocalizationsDelegate<T>>().single.load(zh);
  final m = await load<MaterialLocalizations>();
  final w = await load<WidgetsLocalizations>();
  final c = await load<CupertinoLocalizations>();
  final d = DateTime(2026, 12, 28);
  return [
    m.okButtonLabel, m.cancelButtonLabel, m.closeButtonLabel, m.saveButtonLabel, m.backButtonTooltip, m.copyButtonLabel,
    m.pasteButtonLabel, m.selectAllButtonLabel, m.searchFieldLabel, m.dateInputLabel, m.timePickerInputHelpText,
    m.selectedRowCountTitle(3), m.remainingTextFieldCharacterCount(5), m.formatDecimal(1234567), m.formatYear(d),
    m.formatCompactDate(d), m.formatShortDate(d), m.formatMediumDate(d), m.formatFullDate(d), m.formatMonthYear(d),
    m.formatShortMonthDay(d), m.formatHour(const TimeOfDay(hour: 8, minute: 5), alwaysUse24HourFormat: true),
    m.formatTimeOfDay(const TimeOfDay(hour: 15, minute: 5)), ...m.narrowWeekdays, '${m.firstDayOfWeekIndex}',
    w.reorderItemToStart, w.copyButtonLabel, w.searchResultsFound, '${w.textDirection}',
    c.alertDialogLabel, c.datePickerMonth(12), c.datePickerMediumDate(d), c.datePickerHour(8), c.datePickerMinute(5),
    c.timerPickerSecond(9), c.pasteButtonLabel,
  ];
}

void main() {
  test('日期格式、內建按鈕的文字跟 Flutter 那一份一樣', () async {
    initTaiwanDates();
    final mine = [..._dates(), ...await _texts(taiwanLocalizations)];
    // Flutter 那一份一載入就把日期資料換成它的，所以放後面
    final flutter = await _texts(GlobalMaterialLocalizations.delegates);
    expect(mine, [..._dates(), ...flutter]);
    expect(mine.length, greaterThan(100));
    expect(mine, contains('M/d（E） zh_TW 12/28（週一）'));
  });
}
