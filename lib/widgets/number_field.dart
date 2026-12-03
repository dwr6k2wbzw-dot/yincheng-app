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

/// 數字欄這一次的修改收不收：不收回傳原因（顯示在欄位下面），收回傳 null。
/// - 負號一律不收（[negative] 是原因，例如進貨要說「退貨請打開下面的開關」）
/// - 字母、符號不收（逗號可以，貼上「1,200」用）
/// - [decimals] 是 false：不能新打小數點；原本就有小數點的舊資料照樣可以改（舊帳可能有小數，不能卡住）
/// - 小數點只能一個；[maxDigits] 限制數字的位數（不算逗號、小數點）
String? numberEditProblem(String oldText, String newText,
    {bool decimals = false, String negative = '不能填負數', int? maxDigits}) {
  final t = halfWidthNumber(newText);
  if (t.contains('-')) return negative;
  if (RegExp(r'[^0-9.,]').hasMatch(t)) return '只能填數字';
  if (t.contains('.')) {
    if (!decimals && !halfWidthNumber(oldText).contains('.')) {
      return '只能填整數，不能有小數點';
    }
    if ('.'.allMatches(t).length > 1) return '小數點只能有一個';
  }
  if (maxDigits != null && RegExp(r'[0-9]').allMatches(t).length > maxDigits) {
    return '最多 $maxDigits 位數';
  }
  return null;
}

/// 套在 TextField 上：不收的修改照舊不進欄位，但會呼叫 [onProblem] 說原因；全形字換成半形
class NumberInputGuard extends TextInputFormatter {
  NumberInputGuard(
      {required this.onProblem,
      this.decimals = false,
      this.negative = '不能填負數',
      this.maxDigits});
  final void Function(String problem) onProblem;
  final bool decimals;
  final String negative;
  final int? maxDigits;

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final why = numberEditProblem(oldValue.text, newValue.text,
        decimals: decimals, negative: negative, maxDigits: maxDigits);
    if (why != null) {
      onProblem(why);
      return oldValue;
    }
    final t = halfWidthNumber(newValue.text);
    return t == newValue.text ? newValue : newValue.copyWith(text: t);
  }
}

/// 金額、人數、名額這類只收數字的欄位（公版試用報告 2026-12-02：-500 變 500、12.5 變 125、
/// 低消打 abc300 都沒有提示）：打了不收的字時，那一下不進欄位、欄位下面直接寫為什麼。
/// 提示留 4 秒（接著打下一個字也不會馬上消失：打 12.5 時「.」不收、「5」照收，要讓人看得到為什麼變 125）。
/// 其他跟一般 TextField 一樣。
class NumberField extends StatefulWidget {
  const NumberField({
    super.key,
    required this.controller,
    required this.decoration,
    this.enabled = true,
    this.decimals = false,
    this.negative = '不能填負數',
    this.maxDigits,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController? controller;
  final InputDecoration decoration;
  final bool enabled;

  /// 可以有小數點（例如盤點的「剩幾成」）；金額、人數不行
  final bool decimals;

  /// 打了負號時說的話
  final String negative;
  final int? maxDigits;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<NumberField> {
  String? _problem;
  Timer? _clear;
  late NumberInputGuard _guard = _makeGuard();

  NumberInputGuard _makeGuard() => NumberInputGuard(
        decimals: widget.decimals,
        negative: widget.negative,
        maxDigits: widget.maxDigits,
        onProblem: (why) {
          if (!mounted) return;
          if (why != _problem) setState(() => _problem = why);
          _clear?.cancel();
          _clear = Timer(const Duration(seconds: 4), () {
            if (mounted) setState(() => _problem = null);
          });
        },
      );

  @override
  void dispose() {
    _clear?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(NumberField old) {
    super.didUpdateWidget(old);
    if (old.decimals != widget.decimals ||
        old.negative != widget.negative ||
        old.maxDigits != widget.maxDigits) {
      _guard = _makeGuard();
    }
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: widget.controller,
        enabled: widget.enabled,
        keyboardType: TextInputType.numberWithOptions(decimal: widget.decimals),
        textInputAction: widget.textInputAction,
        inputFormatters: [_guard],
        // 這一次打錯的原因優先；沒有就照畫面本來給的（例如存檔檢查的錯）
        decoration: widget.decoration.copyWith(
          errorText: _problem ?? widget.decoration.errorText,
          errorMaxLines: 2,
        ),
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
      );
}
