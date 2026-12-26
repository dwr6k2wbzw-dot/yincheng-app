import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/payroll_snapshot.dart';
import '../data/repository.dart';
import 'common.dart';
import 'payroll_review_dialog.dart';

/// 不論從帳務或待匯頁開啟，都要先確認草稿對應的主班表。這裡只讀，不重帶。
Future<bool> confirmSalaryListing(BuildContext context, Membership membership, DateTime month,
    {required bool Function() isCurrent}) async {
  final app = AppScope.of(context);
  final repo = app.repo;
  final store = membership.storeId;
  // 帳務權限可以單獨開放。不能用帳務頁的身分決定能否列出整店的薪資總額。
  Membership? actual() => app.memberships.where((m) => m.storeId == store).firstOrNull;
  final original = actual();
  final access = original ?? membership;
  bool current() {
    if (!context.mounted || !isCurrent()) return false;
    final member = actual() ?? (original == null ? membership : null);
    return member != null && member.sees('payroll') && member.role == access.role;
  }

  if (!current()) return false;
  try {
    final report = await repo.payrollReport(store, month);
    if (!context.mounted || !current()) return false;
    final warning = salaryConfirmWarning(report.status, month.month);
    if (warning == null) return true;

    PayrollSnapshot? draft;
    var keep = false;
    if (report.status != null) {
      draft = await readPayrollSnapshot(repo, store, month, report: report);
      if (!context.mounted || !current()) return false;
      if (draft.estimate == null) {
        showMessage(context, '暫時無法核對主班表與薪資，請稍後重試。', error: true);
        return false;
      }
      final decision = await reviewPayrollChanges(context, draft,
          action: PayrollReviewAction.listSalary, storeName: membership.storeName, owner: access.role == Role.owner);
      if (!context.mounted || !current() || decision == null) return false;
      keep = decision == PayrollDecision.keep;
    }
    final text = keep ? '已選擇保留目前草稿，未帶入最新變動。\n\n$warning' : warning;
    if (!await askSalaryConfirm(context, text) || !context.mounted || !current()) return false;

    // 連第一次沒有差異的草稿也要重讀，避免停在確認窗時有人改班或改薪資。
    String? error;
    if (draft == null) {
      if ((await repo.payrollReport(store, month)).status != null) error = '薪資草稿已變動，請重新確認。';
    } else {
      final fresh = await readPayrollSnapshot(repo, store, month);
      error = fresh.reviewError(draft, afterConfirm: true);
    }
    if (!context.mounted || !current()) return false;
    if (error == null) return true;
    showMessage(context, error, error: true);
  } catch (_) {
    if (context.mounted && current()) showMessage(context, '薪資狀態讀取失敗，請重試', error: true);
  }
  return false;
}

/// 打開「薪資已校對完」前先問一句（文字由 salaryConfirmWarning 決定）；按確定回 true
Future<bool> askSalaryConfirm(BuildContext context, String text) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('薪資還沒定案'),
        scrollable: true,
        content: Text(text),
        actions: [
          TextButton(
              key: const Key('salary-confirm-back'),
              onPressed: () => Navigator.pop(c, false),
              child: const Text('先不要')),
          FilledButton(
              key: const Key('salary-confirm-go'), onPressed: () => Navigator.pop(c, true), child: const Text('確定校對完')),
        ],
      ),
    ) ??
    false;
