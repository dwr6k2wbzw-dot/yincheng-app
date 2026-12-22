import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/purchase_slip.dart';
import '../data/vendor_check.dart';
import '../data/vendor_check_service.dart';
import '../widgets/common.dart';
import '../widgets/read_only.dart';
import 'purchases_screen.dart' show PurchaseFormScreen;

/// 廠商核對頁「帳單上有、這裡沒有」的那一筆 → 補登：打開原本的進貨表單，日期、單號、金額先填好。
/// 開表單前重讀一次，帳單換過、進貨剛剛變了就不開，免得補到已經有的那一張。
Future<bool> openCheckPurchase(
  BuildContext context,
  Membership membership,
  DateTime month,
  VendorCheck expected, {
  required VendorCheckLine line,
}) async {
  if (!canCheckVendors(membership) || storeReadOnly(context)) return false;
  final repo = AppScope.of(context).repo;
  final route = ModalRoute.of(context);
  final account = repo.currentUserId;
  try {
    final check = await VendorCheckService(membership: membership, month: month, repo: repo).load(expected.vendor);
    final lineId = 'file:${expected.statement?.fingerprint}:${line.row}';
    if (check.done || check.locked || check.snapshot != expected.snapshot || check.revision != expected.revision ||
        line.date.year != month.year || line.date.month != month.month ||
        !currentPurchaseSource(check, lineId, line.date, line.number, line.cents)) {
      throw const VendorCheckException('進貨或帳單剛剛變了，請重新開啟這一頁再補登。');
    }
    if (line.cents == 0) throw const VendorCheckException('進貨表單不能存 0 元，請先跟廠商確認。');
    if (!context.mounted || route?.isCurrent == false || storeReadOnly(context) ||
        account != repo.currentUserId || !identical(repo, AppScope.of(context).repo)) return false;
    return await Navigator.of(context).push<bool>(MaterialPageRoute(
          builder: (_) => PurchaseFormScreen(
            membership: membership, initialVendor: check.vendor, initialSlipNo: line.number,
            initialDate: line.date, initialAmount: line.cents / 100, initialLineId: lineId,
          ),
        )) ??
        false;
  } catch (e) {
    if (context.mounted && route?.isCurrent != false) {
      showMessage(context, e is VendorCheckException ? e.message : '讀取進貨失敗，請稍後再試。', error: true);
    }
    return false;
  }
}
