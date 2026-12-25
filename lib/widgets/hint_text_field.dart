import 'package:flutter/material.dart';

import '../theme.dart';

/// 打完離開那一格才提醒「好像打錯了」的欄位：只提醒，不擋存檔（D-18）。打字的時候不跳，才不會每打一個字就說錯
class HintTextField extends StatefulWidget {
  const HintTextField({super.key, required this.controller, required this.label, required this.hint, this.keyboardType});
  final TextEditingController controller;
  final String label;

  /// 看起來怪怪的時候回一句話；沒問題回 null
  final String? Function(String) hint;
  final TextInputType? keyboardType;
  @override
  State<HintTextField> createState() => _HintTextFieldState();
}

class _HintTextFieldState extends State<HintTextField> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: widget.controller,
        focusNode: _focus,
        keyboardType: widget.keyboardType,
        decoration: InputDecoration(
          labelText: widget.label,
          helperText: _focus.hasFocus ? null : widget.hint(widget.controller.text),
          helperStyle: TextStyle(color: AppColors.warn),
          helperMaxLines: 2,
        ),
      );
}
