import 'package:flutter/material.dart';

/// 打開「薪資已校對完」前先問一句（文字由 salaryConfirmWarning 決定）；按確定回 true
Future<bool> askSalaryConfirm(BuildContext context, String text) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('薪資還沒定案'),
        content: Text(text),
        actions: [
          TextButton(key: const Key('salary-confirm-back'), onPressed: () => Navigator.pop(c, false), child: const Text('先不要')),
          FilledButton(key: const Key('salary-confirm-go'), onPressed: () => Navigator.pop(c, true), child: const Text('確定校對完')),
        ],
      ),
    ) ??
    false;
