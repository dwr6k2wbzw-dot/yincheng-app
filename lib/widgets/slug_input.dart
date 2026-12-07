import 'package:flutter/services.dart';

/// 訂位網址結尾只收英文字母、數字、減號；打了別的（中文、空白、符號）整次不收、叫 [onRejected] 說原因（第五份報告 U18）
class SlugInputGuard extends TextInputFormatter {
  SlugInputGuard(this.onRejected);
  final VoidCallback onRejected;
  static final _bad = RegExp(r'[^a-zA-Z0-9-]');

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (!_bad.hasMatch(newValue.text)) return newValue;
    onRejected();
    return oldValue;
  }
}
