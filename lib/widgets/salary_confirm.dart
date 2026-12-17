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

/// 月結廠商還有沒核銷的單就要校對完（BIZ-1218 #09）：先問一句，校對完這些也會列進待匯款
Future<bool> askVendorConfirm(BuildContext context, int open, int month) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('還有單據沒核銷'),
        content: Text('$month 月的月結進貨還有 $open 筆沒核銷（單據還沒對過）。\n'
            '校對完之後，這些金額也會照樣列進待匯款。要先去對單據，還是直接校對完？'),
        actions: [
          TextButton(key: const Key('vendor-confirm-back'), onPressed: () => Navigator.pop(c, false), child: const Text('先去對單據')),
          FilledButton(key: const Key('vendor-confirm-go'), onPressed: () => Navigator.pop(c, true), child: const Text('直接校對完')),
        ],
      ),
    ) ??
    false;
