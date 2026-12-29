import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 全形數字、全形小數點、全形逗號換成半形。
/// 中文輸入法常打出全形（１２．５）；原本的過濾會把全形的字默默吃掉，打 12．5 變成 125
/// （公版試用報告 2026-12-02）。一個字換一個字，游標位置不用動。
String halfWidthNumber(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0xFF10 && r <= 0xFF19) {
      b.writeCharCode(r - 0xFF10 + 0x30); // ０～９
    } else if (r == 0xFF0E) {
      b.write('.'); // ．
    } else if (r == 0xFF0C) {
      b.write(','); // ，
    } else if (r == 0xFF0D || r == 0x2212) {
      b.write('-'); // －、−（負號一律當減號，後面再擋）
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString();
}

/// 整數欄打了小數點時的提示
const numberIntegerOnly = '只能填整數';

/// 金額欄最多幾位數（9,999 萬）。小店一筆營收、進貨、支出不會到 1 億；
/// 多打一個 0、掃到 13 碼條碼時擋下來（三份報告 2026-12-04：進貨 9 億、15 位數照收，損益率變成負好幾億 %）
const moneyMaxDigits = 8;

/// 金額超過 [moneyMaxDigits] 時說的話
const moneyTooLong = '金額最多 8 位數（9,999 萬），請確認有沒有多打';

/// 小數點被擋下之後，接著打的數字也不收時的提示
const numberFractionDropped = '只能填整數，小數點後面的數字沒有打進去';

/// 數字欄這一次的修改收不收：不收回傳原因（顯示在欄位下面），收回傳 null。
/// - 負號一律不收（[negative] 是原因，例如進貨要說「退貨請打開下面的開關」）
/// - 字母、符號不收（逗號可以，貼上「1,200」用）
/// - [decimals] 是 false：不能新打小數點；原本就有小數點的舊資料照樣可以改（舊帳可能有小數，不能卡住）
/// - 小數點只能一個；[maxDigits] 限制數字的位數（不算逗號、小數點）
/// - [grouping] 是 false：不收逗號（存檔時不會把逗號拿掉的欄位，例如低消、每天名額）
/// - [tooLong]：超過 [maxDigits] 時說的話（沒給就說「最多 N 位數」）
String? numberEditProblem(String oldText, String newText,
    {bool decimals = false, String negative = '不能打負號', int? maxDigits, bool grouping = true, String? tooLong}) {
  final t = halfWidthNumber(newText);
  if (t.contains('-')) return negative;
  if (RegExp(r'[^0-9.,]').hasMatch(t)) return '只能填數字';
  if (!grouping && t.contains(',')) return '只能填數字，不用逗號';
  if (t.contains('.')) {
    if (!decimals && !halfWidthNumber(oldText).contains('.')) {
      return numberIntegerOnly;
    }
    if ('.'.allMatches(t).length > 1) return '小數點只能有一個';
  }
  if (maxDigits != null && RegExp(r'[0-9]').allMatches(t).length > maxDigits) {
    return tooLong ?? '最多 $maxDigits 位數';
  }
  return null;
}

/// 套在 TextField 上：不收的修改照舊不進欄位，但會呼叫 [onProblem] 說原因；全形字換成半形。
///
/// 整數欄打了小數點：小數點不收，**接著在同一個位置打的數字也不收**（4 秒內、中間沒有刪字或移游標）。
/// 不然打 600.5 會變成 6005、打 12.00 會變成 1200，金額默默變十倍、百倍（第四批驗收 2026-12-03）。
class NumberInputGuard extends TextInputFormatter {
  NumberInputGuard(
      {required this.onProblem,
      this.decimals = false,
      this.negative = '不能打負號',
      this.maxDigits,
      this.grouping = true,
      this.tooLong,
      DateTime Function()? now})
      : _now = now ?? DateTime.now;
  final void Function(String problem) onProblem;
  final bool decimals;
  final String negative;
  final int? maxDigits;
  final bool grouping;
  final String? tooLong;
  final DateTime Function() _now;

  /// 小數點（或負號）被擋下的位置；接著在這裡打的數字也不收，到 [_cutUntil] 為止
  int? _cutAt;
  DateTime? _cutUntil;

  /// 接著打的數字不收時說的話（小數點：[numberFractionDropped]；負號：「不能打負號，後面的數字沒有打進去」）
  String _cutWhy = numberFractionDropped;

  static const _cutFor = Duration(seconds: 4);

  /// 這次的修改是不是「在 [at] 這個位置只插進了數字」（游標本來就停在那裡、沒有選取）
  static bool _digitsInsertedAt(TextEditingValue oldValue, TextEditingValue newValue, int at, {bool anyNumber = false}) {
    final o = oldValue.text, n = halfWidthNumber(newValue.text);
    if (!oldValue.selection.isCollapsed || oldValue.selection.baseOffset != at) return false;
    if (n.length <= o.length || at > o.length) return false;
    if (!n.startsWith(o.substring(0, at)) || !n.endsWith(o.substring(at))) return false;
    return RegExp(anyNumber ? r'^[0-9.,]+$' : r'^[0-9]+$').hasMatch(n.substring(at, n.length - (o.length - at)));
  }

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final cut = _cutAt;
    if (cut != null) {
      final until = _cutUntil;
      // 負號後面：數字、小數點、逗號都不收（-3.5 不能變成 .5）
      final anyNumber = _cutWhy != numberFractionDropped;
      if (until != null && _now().isBefore(until) && _digitsInsertedAt(oldValue, newValue, cut, anyNumber: anyNumber)) {
        _cutUntil = _now().add(_cutFor); // 還在打小數點（負號）後面：繼續擋
        onProblem(_cutWhy);
        return oldValue;
      }
      _cutAt = null; // 刪了字、移了游標、打了別的，或過了 4 秒：照常
    }
    final why = numberEditProblem(oldValue.text, newValue.text,
        decimals: decimals, negative: negative, maxDigits: maxDigits, grouping: grouping, tooLong: tooLong);
    if (why != null) {
      // 負號也一樣：打 -500 不能變成 500（GPT63-01、07：營收、盤點打負數，負號被擋、後面的 500 照收，
      // 日結、庫存默默變成正數）
      final minus = why == negative && halfWidthNumber(newValue.text).contains('-');
      final sel = oldValue.selection;
      if ((why == numberIntegerOnly || minus) && sel.isValid) {
        _cutUntil = _now().add(_cutFor);
        _cutWhy = minus ? '$negative，後面的數字沒有打進去' : numberFractionDropped;
        if (!sel.isCollapsed) {
          // 選取了原本的數字再打負號（GPT63B-01～04：全選 123 打 -500，負號被擋、選取還在，
          // 接著的 5 蓋掉原值、存成 500）：選取的字照打字的意思拿掉，後面的數字也不收，欄位留空白
          final start = sel.start, end = sel.end;
          _cutAt = start;
          onProblem(why);
          return TextEditingValue(
              text: oldValue.text.replaceRange(start, end, ''), selection: TextSelection.collapsed(offset: start));
        }
        _cutAt = sel.baseOffset;
      }
      onProblem(why);
      return oldValue;
    }
    final t = halfWidthNumber(newValue.text);
    return t == newValue.text ? newValue : newValue.copyWith(text: t);
  }
}

/// 金額、人數、名額這類只收數字的欄位（公版試用報告 2026-12-02：-500 變 500、12.5 變 125、
/// 低消打 abc300 都沒有提示）：打了不收的字時，那一下不進欄位、欄位下面直接寫為什麼。
/// 提示留 4 秒（接著打下一個字也不會馬上消失）。整數欄打 12.5 會變 12（小數點後面的數字也不收），
/// 不會變成 125。其他跟一般 TextField 一樣。
/// 金額欄只能打整數，資料卻可能有角分（AI、檔案匯入記的）：打開表單沒動金額，就照原本的存，
/// 不要改個備註就把金額四捨五入了（GPT CR-AC-30，2026-12-22）
double amountOf(String text, double? was) {
  final v = double.tryParse(text.replaceAll(',', '').trim()) ?? 0;
  return was != null && v == was.roundToDouble() ? was : v;
}

class NumberField extends StatefulWidget {
  const NumberField({
    super.key,
    required this.controller,
    required this.decoration,
    this.enabled = true,
    this.decimals = false,
    this.negative = '不能打負號',
    this.maxDigits,
    this.grouping = true,
    this.tooLong,
    this.autofocus = false,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.style,
    this.selectAllOnFocus = true,
    this.keepInvalid = false,
  });

  /// 金額欄：不收小數、負號，最多 [moneyMaxDigits] 位數（[grouping] 照存檔會不會拿掉逗號決定）
  const NumberField.money({
    super.key,
    required this.controller,
    required this.decoration,
    this.enabled = true,
    this.negative = '金額不能打負號',
    this.grouping = true,
    this.autofocus = false,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.style,
  })  : decimals = false,
        keepInvalid = false,
        maxDigits = moneyMaxDigits,
        tooLong = moneyTooLong,
        selectAllOnFocus = false;

  final TextEditingController? controller;
  final InputDecoration decoration;
  final bool enabled;

  /// 可以有小數點（例如盤點的「剩幾成」）；金額、人數不行
  final bool decimals;

  /// 打了負號時說的話
  final String negative;
  final int? maxDigits;

  /// 可以打逗號（1,200）：存檔時會把逗號拿掉的欄位才開（營收、進貨金額）
  final bool grouping;

  /// 超過 [maxDigits] 時說的話
  final String? tooLong;
  final bool autofocus;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// 字的樣式（盤點的大字）；沒給照 TextField 預設
  final TextStyle? style;

  /// 點進去就把原本的數字全選，直接打新的（開店改價錢；GPT 第二輪：$45 打 49 變成 $4495）。
  /// 數量、天數這種平常都是整個換掉的，一律先全選（第三份報告 2026-12-30：數量先放了 1，打 12 存成 112 顆）；
  /// 再點一次就能把游標放到要改的那個字。金額欄（[NumberField.money]）照舊接著改
  final bool selectAllOnFocus;

  /// 由表單驗證完整原文並擋下存檔。薪資欄逐鍵輸入 -500 或 1:30 時不能吞掉符號。
  final bool keepInvalid;

  @override
  State<NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<NumberField> {
  String? _problem;
  Timer? _clear, _selectAll;
  late NumberInputGuard _guard = _makeGuard();

  NumberInputGuard _makeGuard() => NumberInputGuard(
        decimals: widget.decimals,
        negative: widget.negative,
        maxDigits: widget.maxDigits,
        grouping: widget.grouping,
        tooLong: widget.tooLong,
        onProblem: (why) {
          if (!mounted) return;
          if (why != _problem) setState(() => _problem = why);
          _clear?.cancel();
          _clear = Timer(const Duration(seconds: 4), () {
            if (mounted) setState(() => _problem = null);
          });
        },
      );

  FocusNode? _focus;
  FocusNode? get _focusNode {
    if (!widget.selectAllOnFocus) return null;
    return _focus ??= FocusNode()..addListener(_onFocus);
  }

  void _onFocus() {
    final c = widget.controller;
    if (c == null || !(_focus?.hasFocus ?? false)) return;
    // 等點下去的游標位置放好再全選（不然會被蓋掉）
    _selectAll?.cancel();
    _selectAll = Timer(const Duration(milliseconds: 30), () {
      if (mounted && (_focus?.hasFocus ?? false)) {
        c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
      }
    });
  }

  @override
  void dispose() {
    _clear?.cancel();
    _selectAll?.cancel();
    _focus?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(NumberField old) {
    super.didUpdateWidget(old);
    if (old.decimals != widget.decimals ||
        old.negative != widget.negative ||
        old.maxDigits != widget.maxDigits ||
        old.grouping != widget.grouping ||
        old.tooLong != widget.tooLong) {
      _guard = _makeGuard();
    }
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: widget.controller,
        focusNode: _focusNode,
        enabled: widget.enabled,
        autofocus: widget.autofocus,
        keyboardType: TextInputType.numberWithOptions(decimal: widget.decimals),
        textInputAction: widget.textInputAction,
        inputFormatters: [widget.keepInvalid ? _keepNumberInput : _guard],
        style: widget.style,
        // 這一次打錯的原因優先；沒有就照畫面本來給的（例如存檔檢查的錯）
        decoration: widget.decoration.copyWith(
          errorText: _problem ?? widget.decoration.errorText,
          errorMaxLines: 2,
        ),
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
      );
}

final _keepNumberInput = TextInputFormatter.withFunction((_, value) =>
    value.composing.isCollapsed ? value.copyWith(text: halfWidthNumber(value.text)) : value);

/// 舊版整段不合就不收的過濾器；薪資表單已改用 keepInvalid 配合驗證。
/// 原本只是把不合的字拿掉，貼上 -500 變 500、1:30 變 130 小時
final payrollNumberFormatter =
    TextInputFormatter.withFunction((o, n) => RegExp(r'^\d*\.?\d*$').hasMatch(n.text) ? n : o);
