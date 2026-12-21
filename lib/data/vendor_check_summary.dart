import 'models.dart';
import 'payables.dart';
import '../widgets/format.dart';

/// 帳務權限可能是老闆，進貨權限卻仍是正職。只能用登入者的原身分開啟對帳。
Membership? vendorCheckMember(Membership accounts, List<Membership> memberships) {
  final member = memberships.where((m) => m.storeId == accounts.storeId).firstOrNull ??
      (memberships.isEmpty && accounts.perms.isEmpty ? accounts : null);
  return member != null && member.isManager && member.sees('purchases') ? member : null;
}

/// 月結對帳入口與清單共用廠商家數。退貨仍要核對；不據此推算匯款筆數、金額或付款狀態。
class VendorCheckProgress {
  const VendorCheckProgress._(this.confirmed, this.assigned, this.unassigned);
  final int confirmed;
  final int assigned;
  final int unassigned;

  static bool previouslyConfirmed(Map<String, dynamic> row) =>
      row['legacy_confirmed'] == true ||
      (row['legacy_month'] == true && row['vendor'] != null && (row['count'] as int) > 0);

  static VendorCheckProgress? fromRows(List<Map<String, dynamic>> rows) {
    var confirmed = 0, unassigned = 0;
    final names = <String>{};
    for (final row in rows) {
      final name = row['vendor'];
      final count = row['count'];
      if (count is! int || count < 0 || row['cents'] is! int) return null;
      if (name == null || name == '未填廠商') {
        unassigned += count;
        continue;
      }
      if (name is! String || name.trim().isEmpty || !names.add(name) ||
          !const {'new', 'active', 'waiting', 'done', 'stale'}.contains(row['status'])) {
        return null;
      }
      if (row['status'] == 'done' || previouslyConfirmed(row)) confirmed++;
    }
    return VendorCheckProgress._(confirmed, names.length, unassigned);
  }

  String get label => [
    if (assigned > 0) '已確認 $confirmed / $assigned 家',
    if (unassigned > 0) '$unassigned 筆未填廠商',
    if (assigned == 0 && unassigned == 0) '尚無月結進貨',
  ].join('・');
}

/// 用全部廠商的核對進度補充付款清單。進貨金額只供查帳，不能加進待匯款合計。
class VendorCheckSummary {
  const VendorCheckSummary._(this.notice, this.hasWork, this.quickAmounts);
  final String notice;
  final bool hasWork;
  final Map<String, int> quickAmounts;

  /// 僅以待匯款資料判定付款狀態；不能從核銷筆數推論，也不把群組總額當單家請款。
  String billLabel(String vendor, List<PayableItem>? items, Map<String, String> payee) {
    final cents = quickAmounts[vendor];
    if (cents == null) return '';
    final amount = '本月已確認請款 ${ntdExact(cents / 100)}';
    if (items == null) return amount;
    final target = payeeOf(vendor, payee).toLowerCase();
    final bill = items.where((i) => i.kind == 'vendor' && i.name.toLowerCase() == target).firstOrNull;
    if (bill == null) return '$amount・未列入待匯款';
    final group = payee.values.any((v) => v.toLowerCase() == target);
    if (bill.paid && (bill.changed || bill.detail.startsWith('已匯款，請再核對'))) {
      return '$amount・已匯後異動，請複查';
    }
    if (!group && bill.amount != cents / 100) return '$amount・待匯款金額有異，請複查';
    if (bill.autoPaid) return '$amount・請查看付款紀錄';
    final state = bill.paid ? '已匯款' : '尚未匯款';
    return '$amount・${group ? '合併款' : ''}$state';
  }

  static const unread = VendorCheckSummary._('讀不到廠商進度，請重新整理後再確認。', true, {});
  static const restricted = VendorCheckSummary._('請有進貨權限的老闆或店長查看對帳進度。', true, {});

  factory VendorCheckSummary.fromRows(
    List<Map<String, dynamic>>? rows,
    Set<String>? confirms, {
    List<PayableItem>? items,
    Map<String, String> payee = const {},
  }) {
    if (rows == null || confirms == null) return unread;
    final whole = confirms.contains('vendor') && !usesVendorChecks(confirms, 'vendor');
    final listed = {
      for (final i in items ?? const <PayableItem>[])
        if (i.kind == 'vendor') i.name.toLowerCase(): i.amount,
    };
    final paid = {
      for (final i in items ?? const <PayableItem>[])
        if (i.kind == 'vendor' && i.paid) i.name.toLowerCase(),
    };
    final review = {
      for (final i in items ?? const <PayableItem>[])
        if (i.kind == 'vendor' && i.paid && (i.changed || i.detail.startsWith('已匯款，請再核對')))
          i.name.toLowerCase(),
    };
    var count = 0, cents = 0, unnamed = 0, unnamedCents = 0, drafts = 0, noRows = 0;
    final quick = <String, int>{};
    final onHold = <String>{};
    final ready = <String>[];
    final expected = <String, int>{};
    var stale = 0;
    for (final row in rows) {
      final vendor = row['vendor'];
      final status = row['status'];
      final book = row['cents'];
      final n = row['count'];
      if (book is! int || n is! int || n < 0 ||
          !const {'new', 'active', 'waiting', 'done', 'stale'}.contains(status)) return unread;
      if (vendor == null || vendor == '未填廠商') {
        unnamed += n;
        unnamedCents += book;
        continue;
      }
      if (vendor is! String || vendor.isEmpty) return unread;
      final group = payeeOf(vendor, payee).toLowerCase();
      if (status == 'done') {
        final amount = row['quick_cents'];
        if (amount != null) {
          if (amount is! int || amount <= 0 || amount % 100 != 0) return unread;
          quick[vendor] = amount;
        }
        expected[group] = (expected[group] ?? 0) + (quick[vendor] ?? book);
        ready.add(group);
        continue;
      }
      // 舊開關帶入的進貨仍在原清單。暫存的總額不是新的待付款，避免顯示兩次。
      if ((whole && n > 0) || row['legacy_confirmed'] == true) {
        if (row['quick_draft_cents'] != null) drafts++;
        expected[group] = (expected[group] ?? 0) + book;
        ready.add(group);
        continue;
      }
      if (paid.contains(group)) {
        review.add(group);
        continue;
      }
      // 原本僅退貨且沒有帳單的廠商不必另匯，合併匯款仍須完成整組核對。
      if (status == 'new' && book <= 0 && row['quick_draft_cents'] == null &&
          !payee.containsKey(vendor.toLowerCase()) && !payee.values.any((p) => p.toLowerCase() == group)) {
        continue;
      }
      count++;
      cents += book;
      if (n == 0) noRows++;
      if (status == 'stale') stale++;
      onHold.add(group);
    }
    final held = ready.where((group) => onHold.contains(group) && !listed.containsKey(group)).length;
    // 對帳與待匯款是兩個獨立讀取；若恰好跨過另台裝置的寫入，不可顯示完成。
    final outOfSync = items != null && usesVendorChecks(confirms, 'vendor') &&
        expected.entries.any((entry) {
          if (onHold.contains(entry.key) || paid.contains(entry.key)) return false;
          final amount = (entry.value / 100).round();
          return amount > 0 && listed[entry.key] != amount;
        });
    final notes = [
      if (count > 0) '${countText(count)} 家待確認・進貨 ${ntdExact(cents / 100)}（未列入）',
      if (stale > 0) '${countText(stale)} 家資料有變動，請重新確認',
      if (noRows > 0) '其中 ${countText(noRows)} 家尚無進貨，請確認成本',
      if (held > 0) '另有 ${countText(held)} 家等整組確認後才會合併列款',
      if (unnamed > 0) '${countText(unnamed)} 筆未填廠商・進貨 ${ntdExact(unnamedCents / 100)}，請回進貨補上',
      if (drafts > 0) '${countText(drafts)} 家另有總額草稿，仍按原進貨列款',
      if (outOfSync) '對帳和待匯款金額不同步，請重新整理後再確認',
      if (review.isNotEmpty) '${countText(review.length)} 筆已匯款後有變動，請複查，勿重複付款',
    ];
    return VendorCheckSummary._(notes.join('\n'), notes.isNotEmpty, quick);
  }
}
