import 'dart:async';

import 'package:flutter/material.dart';

import 'copy_text.dart';

/// 對話框裡的「複製」按鈕：按了之後按鈕自己改寫「已複製」2 秒。
/// 對話框裡用提示條，提示條會跑到對話框半透明的遮罩底下、看不清楚（第四批驗收 2026-12-03）。
class CopyButton extends StatefulWidget {
  const CopyButton({
    super.key,
    required this.text,
    required this.label,
    this.copied = '已複製',
    this.icon = Icons.copy,
    this.filled = false,
  });

  /// 要複製的內容
  final String text;
  final String label;

  /// 複製好之後按鈕上寫的字
  final String copied;
  final IconData icon;

  /// 實心按鈕（對話框的主要動作）；不然是文字按鈕
  final bool filled;

  @override
  State<CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<CopyButton> {
  bool _done = false;
  Timer? _reset;

  Future<void> _copy() async {
    final ok = await copyText(widget.text);
    if (!mounted) return;
    if (!ok) return showCopyByHand(context, widget.text);
    setState(() => _done = true);
    _reset?.cancel();
    _reset = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _done = false);
    });
  }

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final icon = Icon(_done ? Icons.check : widget.icon, size: 18);
    // 讀螢幕會念出「已複製」
    final label = Semantics(
        liveRegion: true, child: Text(_done ? widget.copied : widget.label));
    return widget.filled
        ? FilledButton.icon(onPressed: _copy, icon: icon, label: label)
        : TextButton.icon(onPressed: _copy, icon: icon, label: label);
  }
}
