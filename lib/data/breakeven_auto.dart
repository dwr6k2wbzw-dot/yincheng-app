import '../config.dart';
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
  /// 固定成本：手填租金基底（沒填＝null）、人事基底（沒填也沒有薪資資料＝null）、每月固定支出合計
  final double? fixedRent, payroll;
  /// 人事用的是不完整的薪資預估（有人沒薪資資料算 0、班沒設時間…）：打平可能偏低
  final bool payrollPartial;
  final double recurring;
  /// 房租、薪水不是填在租金基底、人事，而是記在每月固定支出或支出明細裡：也算有填（[isRentLike]、[isPayrollLike]）
  final bool rentInItems, payrollInItems;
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
    this.payrollPartial = false,
    this.recurring = 0,
    this.rentInItems = false,
    this.payrollInItems = false,
    this.items = const [],
  });
}

/// 這筆支出是不是房租、薪水：看分類或名稱（只用來判斷「是不是完全沒填」）。
/// 只記了勞健保、勞退、獎金不算有填薪水：少了薪水本身，打平會低很多
bool isRentLike(String category, String name) => category == 'rent' || name.contains('租');
bool isPayrollLike(String category, String name) =>
    (category == 'payroll' || RegExp('薪|工資|人事').hasMatch(name)) && !RegExp('保|勞退|獎金').hasMatch(name);

class BreakevenAuto {
  /// 打平營業額（元，四捨五入）
  final double value;
  /// 用了幾個月（1～3）
  final int months;
  final double avgFixed;
  final double variableRate;
  /// 算的時候少了什麼（例「9–11 月沒記到租金」），當 0 算
  final List<String> missing;
  const BreakevenAuto({
    required this.value,
    required this.months,
    required this.avgFixed,
    required this.variableRate,
    this.missing = const [],
  });
}

/// 自己記的手續費叫這幾個名字：這個月有記，自動的那筆就不算，不會扣兩次。
/// 公版畫面叫「收款手續費」，照銀行帳單自己記的人就會打這個名字（測試報告 C-02）；兩家店照舊只認「刷卡手續費」。
/// 小燈也有一份（ops assistant/data.ts 的 summarizePl），要改一起改
const manualCardFeeNames = AppConfig.selfSignup ? {'刷卡手續費', '收款手續費', '信用卡手續費'} : {'刷卡手續費'};

/// 自己記的手續費明細：算那個月的變動成本（[BreakevenMonth.cardFee]），不當一般支出、也不攤到下個月
bool isManualCardFee(ExpenseItem e) => manualCardFeeNames.contains(e.name.trim());

/// 要看哪 3 個月：[now]（台北時間）這個月之前的 3 個完整月份，舊的在前
List<DateTime> breakevenWindow(DateTime now) => [for (var i = 3; i >= 1; i--) DateTime(now.year, now.month - i)];

/// [window]：照時間排的月份（通常 3 個；沒營收的月份不算）；[priorItems]：第一個月之前那個月的支出明細
/// （兩個月繳一次、營業稅的另一半攤到下個月）。沒有能算的月份、或變動成本率 ≥ 100% → null（不畫線）。
/// [fallbackRent]、[fallbackPayroll]：這個月已經填的租金、人事（掌櫃功能測試 #5，公版）：前幾個月沒記到的，
/// 先當作跟這個月一樣（寫在提醒裡），不要當 0 算、打平偏低。
BreakevenAuto? breakevenAuto(List<BreakevenMonth> window,
    {List<ExpenseItem> priorItems = const [], double? fallbackRent, double? fallbackPayroll}) {
  var fixedSum = 0.0, varSum = 0.0, revSum = 0.0;
  var n = 0;
  final gaps = <String, List<DateTime>>{
    '沒記到租金': [],
    '沒記到人事': [],
    '人事預估不完整': [],
    '沒記到租金，用這個月的租金算': [],
    '沒記到人事，用這個月的人事算': [],
  };
  for (var i = 0; i < window.length; i++) {
    final m = window[i];
    if (m.revenue <= 0) continue;
    // 前一個月的刷卡手續費也照同一條規則：不攤進來（審查 P2）
    final prev = (i == 0 ? priorItems : window[i - 1].items).where((e) => !isManualCardFee(e));
    final noRent = m.fixedRent == null && m.autoRent == 0;
    final rent = m.fixedRent ?? (noRent ? fallbackRent : null) ?? 0;
    final payroll = m.payroll ?? fallbackPayroll ?? 0;
    var fixed = rent + payroll + m.recurring;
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
    if (noRent) gaps[fallbackRent != null ? '沒記到租金，用這個月的租金算' : '沒記到租金']!.add(m.month);
    if (m.payroll == null) gaps[fallbackPayroll != null ? '沒記到人事，用這個月的人事算' : '沒記到人事']!.add(m.month);
    if (m.payroll != null && m.payrollPartial) gaps['人事預估不完整']!.add(m.month);
    fixedSum += fixed;
    varSum += variable;
    revSum += m.revenue;
    n++;
  }
  if (n == 0) return null;
  // 一個月都沒有房租、或沒有薪水：少了最大的兩筆，算出來會低到沒有意義（新店寫「打平 0」），先不畫（第 5 批 C-18）
  if (breakevenMissingBasics(window, fallbackRent: fallbackRent, fallbackPayroll: fallbackPayroll) != null) return null;
  final rate = varSum / revSum;
  if (rate >= 1) return null;
  final avgFixed = fixedSum / n;
  return BreakevenAuto(
    value: (avgFixed / (1 - rate)).roundToDouble(),
    months: n,
    avgFixed: avgFixed,
    variableRate: rate,
    missing: [
      for (final e in gaps.entries)
        if (e.value.isNotEmpty) '${monthsText(e.value)}${e.key}',
    ],
  );
}

/// 「9–11 月」「9、11 月」：連著的月份合成一段（美工 2026-12-06：同一句重複三次手機會斷行）
String monthsText(List<DateTime> months) {
  final parts = <String>[];
  var i = 0;
  while (i < months.length) {
    var j = i;
    while (j + 1 < months.length && DateTime(months[j].year, months[j].month + 1) == months[j + 1]) {
      j++;
    }
    parts.add(j == i ? '${months[i].month}' : '${months[i].month}–${months[j].month}');
    i = j + 1;
  }
  return '${parts.join('、')} 月';
}

/// 算不出來的原因（設定視窗裡寫出來；審查 P3：不要都說成資料不夠）
class BreakevenAutoUnavailable implements Exception {
  final String reason;
  const BreakevenAutoUnavailable(this.reason);
  @override
  String toString() => reason;
}

/// 有營收的月份裡，房租或薪水一個月都沒有（這個月也沒填）：回「房租」「薪水」「房租和薪水」；都有就 null。填 0 也算有填
String? breakevenMissingBasics(List<BreakevenMonth> window, {double? fallbackRent, double? fallbackPayroll}) {
  final open = window.where((m) => m.revenue > 0).toList();
  if (open.isEmpty) return null;
  final noRent = fallbackRent == null && open.every((m) => m.fixedRent == null && m.autoRent == 0 && !m.rentInItems);
  final noPay = fallbackPayroll == null && open.every((m) => m.payroll == null && !m.payrollInItems);
  return noRent && noPay ? '房租和薪水' : noRent ? '房租' : noPay ? '薪水' : null;
}

/// [breakevenAuto] 回 null 時是哪一種：近幾個月沒營收、還沒填房租或薪水，還是成本比營收高
String breakevenAutoWhyNot(List<BreakevenMonth> window, {double? fallbackRent, double? fallbackPayroll}) {
  if (window.every((m) => m.revenue <= 0)) return '近 3 個月沒有營收，算不出來';
  final miss = breakevenMissingBasics(window, fallbackRent: fallbackRent, fallbackPayroll: fallbackPayroll);
  return miss != null ? '還沒填$miss，算不出來（真的沒有就填 0）' : '近 3 個月的成本比營收還高，算不出來';
}

/// 自動算的打平要提醒的地方（不滿 3 個月、缺租金或人事），不帶開頭；沒有＝null
String? autoBreakevenGaps(BreakevenAuto a) {
  final parts = [
    if (a.months < 3) '只有 ${a.months} 個月的資料',
    ...a.missing,
  ];
  if (parts.isEmpty) return null;
  // 用這個月補的不算「可能偏低」（掌櫃功能測試 #5）
  final low = a.missing.any((m) => !m.contains('用這個月'));
  return parts.join('；') + (low ? '，數字可能偏低' : '');
}

/// 圖下面那一行（例「打平自動算：9–11 月沒記到租金，數字可能偏低」）；沒有＝null
String? autoBreakevenNote(BreakevenAuto a) => switch (autoBreakevenGaps(a)) { final g? => '打平自動算：$g', null => null };

/// 設定視窗裡的算法說明，用白話講（第 5 批 C-18，原本寫「平均固定成本」「變動成本率」）
String autoBreakevenFormula(BreakevenAuto a, String Function(double) ntd) {
  var cost = (a.variableRate * 100).toStringAsFixed(1);
  if (cost.endsWith('.0')) cost = cost.substring(0, cost.length - 2);
  return '每個月固定要付 ${ntd(a.avgFixed)}（房租、薪水…）\n'
      '每賣 100 元，進貨和手續費花掉 $cost 元\n'
      '所以做到 ${ntd(a.value)} 就不賠（用近 ${a.months} 個月算）';
}
