/// 日期、內建按鈕的文字，只帶臺灣中文這一種（老闆 2026-12-28「載入速度還有辦法加快嗎」）。
///
/// Flutter 內建的那一份一次帶八十幾種語言，每次打開 App 都要先讀完，App 只用得到臺灣中文。
/// 這裡的內容照 Flutter 那一份的 zh_TW 一個字不差（`test/zh_tw_test.dart` 會兩邊對），
/// 沒寫語言的日期格式（`DateFormat('M/d')`）用 en_US，跟原本一樣。
library;

import 'package:flutter/cupertino.dart' show CupertinoLocalizations;
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart' show MaterialLocalizations;
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show CupertinoLocalizationZhHantTw, MaterialLocalizationZhHantTw, WidgetsLocalizationZhHantTw;
import 'package:intl/date_symbol_data_custom.dart';
import 'package:intl/date_symbols.dart';
import 'package:intl/intl.dart';

const _zh = 'zh_TW';

/// 打開 App 時叫一次；沒叫就用 `DateFormat(…, 'zh_TW')` 會出錯
void initTaiwanDates() {
  initializeDateFormattingCustom(locale: 'en_US', symbols: en_USSymbols, patterns: en_USPatterns);
  initializeDateFormattingCustom(locale: _zh, symbols: _symbols, patterns: _patterns);
}

/// 給 MaterialApp 的 localizationsDelegates（取代 GlobalMaterialLocalizations 那三個）
const List<LocalizationsDelegate<dynamic>> taiwanLocalizations = [_Material(), _Widgets(), _Cupertino()];

class _Material extends LocalizationsDelegate<MaterialLocalizations> {
  const _Material();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'zh';

  @override
  Future<MaterialLocalizations> load(Locale locale) {
    initTaiwanDates();
    return SynchronousFuture(MaterialLocalizationZhHantTw(
      fullYearFormat: DateFormat.y(_zh),
      compactDateFormat: DateFormat.yMd(_zh),
      shortDateFormat: DateFormat.yMMMd(_zh),
      mediumDateFormat: DateFormat.MMMEd(_zh),
      longDateFormat: DateFormat.yMMMMEEEEd(_zh),
      yearMonthFormat: DateFormat.yMMMM(_zh),
      shortMonthDayFormat: DateFormat.MMMd(_zh),
      decimalFormat: NumberFormat.decimalPattern(_zh),
      twoDigitZeroPaddedFormat: NumberFormat('00', _zh),
    ));
  }

  @override
  bool shouldReload(_Material old) => false;
}

class _Widgets extends LocalizationsDelegate<WidgetsLocalizations> {
  const _Widgets();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'zh';

  @override
  Future<WidgetsLocalizations> load(Locale locale) => SynchronousFuture(const WidgetsLocalizationZhHantTw());

  @override
  bool shouldReload(_Widgets old) => false;
}

class _Cupertino extends LocalizationsDelegate<CupertinoLocalizations> {
  const _Cupertino();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'zh';

  @override
  Future<CupertinoLocalizations> load(Locale locale) {
    initTaiwanDates();
    return SynchronousFuture(CupertinoLocalizationZhHantTw(
      fullYearFormat: DateFormat.y(_zh),
      dayFormat: DateFormat.d(_zh),
      weekdayFormat: DateFormat.E(_zh),
      mediumDateFormat: DateFormat.MMMEd(_zh),
      singleDigitHourFormat: DateFormat('HH', _zh),
      singleDigitMinuteFormat: DateFormat.m(_zh),
      doubleDigitMinuteFormat: DateFormat('mm', _zh),
      singleDigitSecondFormat: DateFormat.s(_zh),
      decimalFormat: NumberFormat.decimalPattern(_zh),
    ));
  }

  @override
  bool shouldReload(_Cupertino old) => false;
}

const _numbers = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '10', '11', '12'];
const _months = ['1月', '2月', '3月', '4月', '5月', '6月', '7月', '8月', '9月', '10月', '11月', '12月'];
const _weekdays = ['星期日', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六'];
const _shortWeekdays = ['週日', '週一', '週二', '週三', '週四', '週五', '週六'];
const _narrowWeekdays = ['日', '一', '二', '三', '四', '五', '六'];
const _quarters = ['第1季', '第2季', '第3季', '第4季'];

final _symbols = DateSymbols(
  NAME: _zh,
  ERAS: const ['西元前', '西元'],
  ERANAMES: const ['西元前', '西元'],
  NARROWMONTHS: _numbers,
  STANDALONENARROWMONTHS: _numbers,
  MONTHS: _months,
  STANDALONEMONTHS: _months,
  SHORTMONTHS: _months,
  STANDALONESHORTMONTHS: _months,
  WEEKDAYS: _weekdays,
  STANDALONEWEEKDAYS: _weekdays,
  SHORTWEEKDAYS: _shortWeekdays,
  STANDALONESHORTWEEKDAYS: _shortWeekdays,
  NARROWWEEKDAYS: _narrowWeekdays,
  STANDALONENARROWWEEKDAYS: _narrowWeekdays,
  SHORTQUARTERS: _quarters,
  QUARTERS: _quarters,
  AMPMS: const ['上午', '下午'],
  DATEFORMATS: const ['y年M月d日 EEEE', 'y年M月d日', 'y年M月d日', 'y/M/d'],
  TIMEFORMATS: const ['Bh:mm:ss [zzzz]', 'Bh:mm:ss [z]', 'Bh:mm:ss', 'Bh:mm'],
  FIRSTDAYOFWEEK: 6,
  WEEKENDRANGE: const [5, 6],
  FIRSTWEEKCUTOFFDAY: 5,
  DATETIMEFORMATS: const ['{1} {0}', '{1} {0}', '{1} {0}', '{1} {0}'],
);

const _patterns = {
  'd': 'd日',
  'E': 'ccc',
  'EEEE': 'cccc',
  'LLL': 'LLL',
  'LLLL': 'LLLL',
  'M': 'M月',
  'Md': 'M/d',
  'MEd': 'M/d（EEE）',
  'MMM': 'LLL',
  'MMMd': 'M月d日',
  'MMMEd': 'M月d日 EEE',
  'MMMM': 'LLLL',
  'MMMMd': 'M月d日',
  'MMMMEEEEd': 'M月d日 EEEE',
  'QQQ': 'QQQ',
  'QQQQ': 'QQQQ',
  'y': 'y年',
  'yM': 'y/M',
  'yMd': 'y/M/d',
  'yMEd': 'y/M/d（EEE）',
  'yMMM': 'y年M月',
  'yMMMd': 'y年M月d日',
  'yMMMEd': 'y年M月d日 EEE',
  'yMMMM': 'y年M月',
  'yMMMMd': 'y年M月d日',
  'yMMMMEEEEd': 'y年M月d日 EEEE',
  'yQQQ': 'y年QQQ',
  'yQQQQ': 'y年QQQQ',
  'H': 'H時',
  'Hm': 'HH:mm',
  'Hms': 'HH:mm:ss',
  'j': 'ah時',
  'jm': 'ah:mm',
  'jms': 'ah:mm:ss',
  'jmv': 'ah:mm [v]',
  'jmz': 'ah:mm [z]',
  'jz': 'ah時 z',
  'm': 'm',
  'ms': 'mm:ss',
  's': 's',
  'v': 'v',
  'z': 'z',
  'zzzz': 'zzzz',
  'ZZZZ': 'ZZZZ',
};
