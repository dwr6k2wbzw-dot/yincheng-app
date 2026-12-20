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
Future<bool> askVendorConfirm(BuildContext context, int open, int month,
    {Future<void> Function()? onReview}) async {
  final choice = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('還有單據沒核銷'),
        content: Text('$month 月的月結進貨還有 $open 筆沒核銷（單據還沒對過）。\n'
            '整月列款會把這些進貨一起算進去，不會採用暫存的帳單金額。'),
        actions: [
          TextButton(key: const Key('vendor-confirm-back'), onPressed: () => Navigator.pop(c, false), child: Text(onReview == null ? '先不要' : '先去對單據')),
          FilledButton(key: const Key('vendor-confirm-go'), onPressed: () => Navigator.pop(c, true), child: const Text('照進貨合計列款')),
        ],
      ),
    );
  if (choice == false && onReview != null && context.mounted) await onReview();
  return choice == true;
}
