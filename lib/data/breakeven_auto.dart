import 'models.dart';

/// 打平自動算（ops 0207，老闆 2026-12-06「先手填，同時加標記再做自動算」）：
/// 近 3 個完整月份 平均固定成本 ÷（1 − 變動成本率）。只有老闆會算（用到的支出、固定成本都只有老闆讀得到）。
///
/// 一個月的數字。金額照總覽本月損益同一套（租金基底、人事基底、刷卡手續費都由總覽算好帶進來）。
class BreakevenMonth {
  final DateTime month;
  final double revenue;
  /// 變動成本：進貨（不含雜項）＋日報表雜項＋刷卡手續費＋自動租金（酒吧營收 × 比例）
  final double purchaseCost, miscCost, cardFee, autoRent;
  /// 固定成本：手填租金基底（沒填＝null）、人事基底（沒填也沒有薪資預估＝null）、每月固定支出合計
  final double? fixedRent, payroll;
  final double recurring;
  /// 這個月的支出明細（照「打平怎麼算」分）
  final List<ExpenseItem> items;
  const BreakevenMonth({
    required this.month,
    required this.revenue,
    this.purchaseCost = 0,
    this.miscCost = 0,
    this.cardFee = 0,
    this.autoRent = 0,
    this.fixedRent,
    this.payroll,
    this.recurring = 0,
    this.items = const [],
  });
}

class BreakevenAuto {
  /// 打平營業額（元，四捨五入）
  final double value;
  /// 用了幾個月（1～3）
  final int months;
  final double avgFixed;
  final double variableRate;
  /// 算的時候少了什麼（例「10 月沒有人事」），當 0 算
  final List<String> missing;
  const BreakevenAuto({
    required this.value,
    required this.months,
    required this.avgFixed,
    required this.variableRate,
    this.missing = const [],
  });
}

/// 要看哪 3 個月：[now]（台北時間）這個月之前的 3 個完整月份，舊的在前
List<DateTime> breakevenWindow(DateTime now) => [for (var i = 3; i >= 1; i--) DateTime(now.year, now.month - i)];

/// [window]：照時間排的月份（通常 3 個；沒營收的月份不算）；[priorItems]：第一個月之前那個月的支出明細
/// （兩個月繳一次、營業稅的另一半攤到下個月）。沒有能算的月份、或變動成本率 ≥ 100% → null（不畫線）。
BreakevenAuto? breakevenAuto(List<BreakevenMonth> window, {List<ExpenseItem> priorItems = const []}) {
  var fixedSum = 0.0, varSum = 0.0, revSum = 0.0;
  var n = 0;
  final missing = <String>[];
  for (var i = 0; i < window.length; i++) {
    final m = window[i];
    if (m.revenue <= 0) continue;
    final prev = i == 0 ? priorItems : window[i - 1].items;
    var fixed = (m.fixedRent ?? 0) + (m.payroll ?? 0) + m.recurring;
    var variable = m.purchaseCost + m.miscCost + m.cardFee + m.autoRent;
    for (final e in m.items) {
      switch (e.breakevenKind) {
        case 'one_off':
          break;
        case 'bimonthly':
          fixed += e.amount / 2;
        case 'sales_tax':
          variable += e.amount / 2;
        default:
          fixed += e.amount;
      }
    }
    for (final e in prev) {
      if (e.breakevenKind == 'bimonthly') fixed += e.amount / 2;
      if (e.breakevenKind == 'sales_tax') variable += e.amount / 2;
    }
    final gaps = [if (m.fixedRent == null && m.autoRent == 0) '租金', if (m.payroll == null) '人事'];
    if (gaps.isNotEmpty) missing.add('${m.month.month} 月沒有${gaps.join('、')}');
    fixedSum += fixed;
    varSum += variable;
    revSum += m.revenue;
    n++;
  }
  if (n == 0) return null;
  final rate = varSum / revSum;
  if (rate >= 1) return null;
  final avgFixed = fixedSum / n;
  return BreakevenAuto(
    value: (avgFixed / (1 - rate)).roundToDouble(),
    months: n,
    avgFixed: avgFixed,
    variableRate: rate,
    missing: missing,
  );
}

/// 自動算的打平要提醒的地方（不滿 3 個月、缺租金或人事）；沒有＝null
String? autoBreakevenNote(BreakevenAuto a) {
  final parts = [
    if (a.months < 3) '只有 ${a.months} 個月的資料',
    ...a.missing,
  ];
  return parts.isEmpty ? null : '打平自動算：${parts.join('；')}';
}

/// 設定視窗裡的算法說明（例「近 3 個月：平均固定成本 $320,000 ÷（1 − 變動成本率 35.0%）」）
String autoBreakevenFormula(BreakevenAuto a, String Function(double) ntd) =>
    '近 ${a.months} 個月：平均固定成本 ${ntd(a.avgFixed)} ÷（1 − 變動成本率 ${(a.variableRate * 100).toStringAsFixed(1)}%）';
