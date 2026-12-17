// 營業稅預估（ops 0195，三份報告 #86，老闆 2026-12-04「先做預估就好」）：只在公版。
// 營收當含稅：未稅＝營收 ÷ (1＋稅率)，預估營業稅＝營收 − 未稅（四捨五入到元）。不扣進項，只是預估。

/// 這家店怎麼課營業稅（資料庫 store_settings.sales_tax_mode）
enum SalesTaxMode {
  general('general', '一般營業人', 0.05, '稅率 5%，每兩個月申報一次（單數月 15 日前報前兩個月）'),
  small('small', '小規模營業人', 0.01, '稅率 1%，國稅局每季查定、寄繳款書'),
  exempt('exempt', '免稅', 0, '不用繳營業稅');

  const SalesTaxMode(this.key, this.label, this.rate, this.note);
  final String key, label, note;
  final double rate;

  static SalesTaxMode? of(String? key) {
    for (final m in values) {
      if (m.key == key) return m;
    }
    return null;
  }

  /// 「一般營業人 5%」
  String get title => rate == 0 ? label : '$label ${(rate * 100).round()}%';

  /// 含稅營收裡的營業稅（元，四捨五入）
  double taxIn(double revenue) => rate == 0 || revenue <= 0 ? 0 : (revenue - revenue / (1 + rate)).roundToDouble();

  /// 未稅營收
  double netOf(double revenue) => revenue - taxIn(revenue);
}

// ---------------------------------------------------------------------------
// ops 0288（收費前 資料準確性 5、6）：每個月照那個月的設定算，一般營業人扣進項。
// 進項＝勾了「有進項發票」的進貨（含稅金額 × 5/105）；應納＝銷項 − 進項，不會小於 0。
// 溢付留抵（進項比銷項多、留到下期扣）不做：那個月的應納就是 0。

/// 某個月損益要用的設定（pl_month_settings）
class PlMonthSettings {
  const PlMonthSettings(
      {required this.month,
      required this.cardFeeRate,
      required this.taxMode,
      this.inputInvoiceAmount = 0,
      this.inputTax = 0});
  final DateTime month;
  final double cardFeeRate;
  final SalesTaxMode? taxMode;

  /// 有進項發票的進貨合計（含稅；退貨是負的）
  final double inputInvoiceAmount;

  /// 進項稅額（元）
  final double inputTax;
}

/// 這個月的營業稅：銷項（營收裡含的稅）、進項（只有一般營業人扣）、應納（不小於 0）
class SalesTaxOfMonth {
  const SalesTaxOfMonth(this.output, this.input, this.due);
  final double output, input, due;

  /// 進項比銷項多（多的部分這裡不留抵，報告有寫）
  bool get inputExceeds => input > output;

  static SalesTaxOfMonth of(SalesTaxMode? mode, double revenue, {double inputTax = 0}) {
    final out = mode?.taxIn(revenue) ?? 0;
    final inp = mode == SalesTaxMode.general && inputTax > 0 ? inputTax : 0.0;
    final due = out - inp;
    return SalesTaxOfMonth(out, inp, due < 0 ? 0 : due);
  }
}
