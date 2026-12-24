/// 匯出、報稅用的進貨：每一筆多帶「有沒有進項發票」「現金從哪裡來」（第 6 批 C-14）。
library;

import 'cash_source.dart';
import 'models.dart';

class PurchaseExport {
  const PurchaseExport(this.rows, {this.invoices = const {}, this.cash = const {}});

  /// 新的在前
  final List<Purchase> rows;

  /// 勾了「有進項發票」的
  final Set<String> invoices;

  /// 現金付的，錢從哪裡來（沒選過＝沒有）
  final Map<String, CashSource> cash;
}

/// 進貨的進項稅額（含稅金額 × 5/105，四捨五入到元；退貨是負的）
double invoiceTax(double amount) => (amount * 5 / 105).roundToDouble();

/// 每月合計的一列：類別、每個月多少
class CategoryMonths {
  const CategoryMonths(this.code, this.amounts);
  final String code;
  final Map<DateTime, double> amounts;
  double get total => amounts.values.fold(0.0, (a, b) => a + b);
}

/// 類別 × 月份：照「成本算在哪個月」加，跟損益表同一個數字。月份舊的在前；沒有進貨的類別不列
({List<DateTime> months, List<CategoryMonths> rows}) purchaseMonths(List<Purchase> rows, List<String> codeOrder) {
  final by = <String, Map<DateTime, double>>{};
  final months = <DateTime>{};
  for (final p in rows.where((p) => p.counted)) {
    final m = DateTime(p.costMonth.year, p.costMonth.month);
    months.add(m);
    final a = by.putIfAbsent(p.categoryCode, () => {});
    a[m] = (a[m] ?? 0) + p.amount;
  }
  int at(String c) => codeOrder.contains(c) ? codeOrder.indexOf(c) : codeOrder.length;
  final codes = by.keys.toList()..sort((a, b) => at(a) != at(b) ? at(a).compareTo(at(b)) : a.compareTo(b));
  return (months: months.toList()..sort(), rows: [for (final c in codes) CategoryMonths(c, by[c]!)]);
}
