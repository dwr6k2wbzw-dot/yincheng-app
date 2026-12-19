import 'package:uuid/uuid.dart';

import 'vendor_check.dart';

/// 同店同廠商同帳期的同一外部列，共用後端重送鍵。即使兩台同時確認，
/// 也只登記一次。不同明細列即使金額和單號都相同，仍是不同請求。
String checkPurchaseRequestId(String store, String vendor, DateTime date, String lineId) {
  final source = [store, vendor, '${date.year}-${date.month}', lineId].map(Uri.encodeComponent).join('/');
  return const Uuid().v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8', 'zhanggui:check/$source');
}

/// 補登前重新讀取資料，來源換版、已核對或已移除時，舊草稿不可再用。
bool currentPurchaseSource(VendorCheck check, String lineId, DateTime date, String? number, int cents) {
  if (check.done || check.locked) return false;
  bool same(DateTime d, String n, int c) =>
      d.year == date.year && d.month == date.month && d.day == date.day &&
      c == cents && normalizeVendorNumber(n) == normalizeVendorNumber(number);
  final no = normalizeVendorNumber(number);
  if (no.isNotEmpty && check.rows.any((p) => p.normalized == no)) return false;
  return evaluateVendorCheck(check).issues.any((issue) {
    if (issue.waiting || issue.book != null) return false;
    final paper = issue.extra;
    if (paper != null) {
      return lineId == 'paper:${paper.id}' && same(paper.date, paper.number, paper.cents);
    }
    final line = issue.line;
    return line != null && !issue.manual && issue.type != 'conflict' && issue.type != 'crossPeriod' &&
        lineId == 'file:${check.statement?.fingerprint}:${line.row}' &&
        same(line.date, line.number, line.cents);
  });
}

VendorCheckRow? duplicateCheckPurchase(VendorCheck check, DateTime date, String number, int cents) {
  final no = normalizeVendorNumber(number);
  VendorCheckRow? similar;
  for (final p in check.rows) {
    if (no.isNotEmpty && p.normalized == no) return p;
    if (date.year == p.day.year && date.month == p.day.month && date.day == p.day.day && cents == p.cents) {
      similar ??= p;
    }
  }
  return similar;
}
