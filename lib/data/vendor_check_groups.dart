import 'vendor_check.dart';

/// 只把待處理的單據並排顯示，不改動比對結果、待回覆或完成條件。
/// 單號缺漏、日期及方向相同，且兩邊各只有一張未對應時才收成一組。
/// 多筆時保留原列，打開帳單後再自行選擇要看的原進貨。
class VendorReviewGroups {
  final List<VendorCheckMatch> pending;
  final Map<int, VendorCheckRow> pairs;
  final Map<DateTime, List<VendorCheckRow>> _days;

  VendorReviewGroups._(this.pending, this.pairs, this._days);

  static bool _possible(VendorCheckLine line, VendorCheckRow book) =>
      line.cents != book.cents && line.cents.sign == book.cents.sign &&
      (line.normalized.isEmpty || book.normalized.isEmpty);

  factory VendorReviewGroups(VendorCheckResult result) {
    final books = <DateTime, List<VendorCheckRow>>{};
    final lines = <DateTime, List<VendorCheckLine>>{};
    for (final item in result.pending) {
      final book = item.book;
      final line = item.line;
      if (item.type == 'bookOnly' && book != null) {
        (books[book.day] ??= []).add(book);
      }
      if (item.type == 'lineOnly' && line != null) {
        (lines[line.date] ??= []).add(line);
      }
    }
    final pairs = <int, VendorCheckRow>{};
    final grouped = <String>{};
    for (final entry in lines.entries) {
      final day = books[entry.key];
      if (entry.value.length != 1 || day == null || day.length != 1) continue;
      final line = entry.value.single;
      if (!_possible(line, day.single)) continue;
      pairs[line.row] = day.single;
      grouped.add(day.single.id);
    }
    return VendorReviewGroups._(
      List.unmodifiable(result.pending.where((m) => !grouped.contains(m.book?.id))),
      Map.unmodifiable(pairs),
      books,
    );
  }

  List<VendorCheckRow> candidates(VendorCheckMatch item) {
    final line = item.line;
    if (item.type != 'lineOnly' || line == null || item.waiting) return const [];
    return [
      for (final book in _days[line.date] ?? const <VendorCheckRow>[])
        if (_possible(line, book)) book,
    ];
  }
}

/// 舊版紙本差額以「紙本 $1,200・備註」儲存。只解讀系統產生的第一段，
/// 不讀取自由備註或回寫金額。
int? paperAmountCents(VendorCheckMark? mark) {
  if (mark == null || mark.status == 'ok' || !mark.note.startsWith('紙本 ')) return null;
  return parseVendorCents(mark.note.split('・').first.substring(3));
}
