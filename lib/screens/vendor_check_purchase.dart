import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/models.dart';
import '../data/purchase_slip.dart';
import '../data/vendor_check.dart';
import '../data/vendor_check_service.dart';
import '../widgets/common.dart';
import '../widgets/read_only.dart';
import 'purchases_screen.dart' show PurchaseFormScreen;

/// 對帳僅提供核對過的來源，新增、修正都要經過原先的進貨表單。
/// 進貨編輯需有完整的原始欄位與版本，不能拿對帳用的摘要列拼出一筆進貨。
Future<bool> openCheckPurchase(
  BuildContext context,
  Membership membership,
  DateTime month,
  String vendor, {
  String? id,
  DateTime? date,
  String? number,
  int? cents,
  String? initialLineId,
  VendorCheck? expected,
}) async {
  if (!canCheckVendors(membership) || storeReadOnly(context)) return false;
  final repo = AppScope.of(context).repo;
  final route = ModalRoute.of(context);
  final account = repo.currentUserId;
  try {
    final service = VendorCheckService(membership: membership, month: month, repo: repo);
    final check = await service.load(vendor);
    if (check.done || check.locked || (expected != null &&
        (check.snapshot != expected.snapshot || check.revision != expected.revision))) {
      throw const VendorCheckException('這份對帳已變動，請重讀最新進度。');
    }
    final PurchaseFormScreen form;
    if (id == null) {
      if (date == null || cents == null || initialLineId == null ||
          date.year != month.year || date.month != month.month ||
          !currentPurchaseSource(check, initialLineId, date, number, cents)) {
        throw const VendorCheckException('帳單已變更，請重讀後再確認補登來源。');
      }
      if (cents == 0) {
        throw const VendorCheckException('原進貨表單不接受零元，請先向廠商核對。');
      }
      form = PurchaseFormScreen(
        membership: membership,
        initialVendor: check.vendor,
        initialSlipNo: number,
        initialDate: date,
        initialAmount: cents / 100,
        initialLineId: initialLineId,
      );
    } else {
      final row = check.rows.where((r) => r.id == id).firstOrNull;
      if (row == null || row.source != 'app') {
        throw const VendorCheckException('找不到可修改的進貨，日報表的單據請回日報表更正。');
      }
      final list = await repo.monthPurchases(membership.storeId, month);
      final purchase = list.where((p) => p.id == id).firstOrNull;
      if (purchase == null || purchase.source != 'app' || !purchase.counted ||
          purchase.paidBy != 'vendor' || purchase.bookMonth.year != month.year ||
          purchase.bookMonth.month != month.month || (purchase.amount * 100).round() != row.cents ||
          !DateUtils.isSameDay(purchase.purchaseDate, row.day) || purchase.vendorSlipNo != row.slip ||
          (!AppConfig.demo && purchase.updatedAtRaw == null)) {
        throw const VendorCheckException('無法確認原單的最新內容，請回進貨頁查看。');
      }
      if (purchase.reconciled) {
        throw const VendorCheckException('原進貨已核銷，請先回進貨頁確認是否要取消核銷。');
      }
      final fresh = await service.load(vendor);
      if (fresh.revision != check.revision || fresh.snapshot != check.snapshot || fresh.done || fresh.locked) {
        throw const VendorCheckException('這筆進貨已經變動，請重讀對帳頁。');
      }
      form = PurchaseFormScreen(membership: membership, editing: purchase);
    }
    if (!context.mounted || route?.isCurrent == false || storeReadOnly(context) ||
        account != repo.currentUserId || !identical(repo, AppScope.of(context).repo)) return false;
    return await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => form)) ?? false;
  } catch (e) {
    if (context.mounted && route?.isCurrent != false) {
      showMessage(context, e is VendorCheckException ? e.message : '讀取進貨失敗，請稍後再試。', error: true);
    }
    return false;
  }
}
