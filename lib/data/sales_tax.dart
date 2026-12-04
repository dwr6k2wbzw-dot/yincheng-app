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
