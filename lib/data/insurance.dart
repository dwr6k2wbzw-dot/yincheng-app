/// 勞健保自付額試算（修改清單 #59，老闆 2026-12-06：公版自動試算、可以改）。
///
/// 只算員工自己負擔的部分（薪資單上「代扣」的那幾格）：
/// - 勞保＝勞保投保薪資 ×（普通事故費率 × 20%）＋勞保投保薪資 ×（就業保險 1% × 20%），兩段各自四捨五入
///   （勞保局「保險費分擔金額表」就是這樣算：例 29,500 → 679＋59＝738）
/// - 健保（本人）＝健保投保金額 × 5.17% × 30%，四捨五入；眷屬每人一樣多，最多算 3 人
///
/// 表格照生效日放，**每年最低工資、費率公告後要加一段**（跟 min_wage.dart 一起改）：
/// - 2026（115 年）：勞保 11.5%＋就保 1%；健保 5.17%；勞保、健保第 1 級 29,500
///   （勞動部 2025-11-28、健保署分級表；高醫 115.1.1 起負擔金額表逐級核對過）
/// - 2027（116 年）：勞保 12%＋就保 1%（勞保局 2026-10 公告「116 年起費率 13%（含就保 1%）」）；
///   勞保第 1 級 30,900、刪掉 30,300、職訓受訓者多 29,500（勞動部 2026-11-17 勞動保 2 字第 1150092891 號令，
///   勞保局分級表逐級核對過，2026-12-16）；健保 5.17%（衛福部長說不調）；
///   **健保第 1 級 30,900、刪 30,300、最高 313,000 跟衛福部 2026-12-01 預告的草案一樣，正式公告還沒出來（未驗證）**，
///   出來後核對一次、把下面 2027 那段的 verified 拿掉
/// - 正職（[calcInsurance] 的 fullTime）不用第 1 級以下的等級：員工資料還填去年的 29,500 時照今年第 1 級算
library;

import '../config.dart';
import 'attendance_models.dart';

/// 這個月適用的投保級距：生效日在月底以前、最近的那一筆薪率的投保級距
/// （跟帶入薪資挑薪率的規則一樣；之後才調整的級距不會拿來算舊月份，Codex P2）。沒有那筆、那筆沒填 → null。
double? insuredOn(List<PayRate> rates, DateTime month) => payRateOn(rates, month)?.insuredSalary;

/// 這個月適用的那一筆薪率
PayRate? payRateOn(List<PayRate> rates, DateTime month) {
  final end = DateTime(month.year, month.month + 1, 0);
  PayRate? pick;
  for (final r in rates) {
    if (r.effectiveFrom.isAfter(end)) continue;
    if (pick == null || r.effectiveFrom.isAfter(pick.effectiveFrom)) pick = r;
  }
  return pick;
}

/// 這種薪別扣不扣勞健保、勞退自提：兩家店的日薪一律不扣；公版的日薪也可以扣（ops 0372，測試報告 F-20：
/// 日薪制的正職照樣要投保，原本整塊不能填）
bool insuredPayType(String? payType) => payType != 'daily' || AppConfig.selfSignup;

/// 勞退自提，做滿整個月的金額：月提繳工資級距 × 自提率（同資料庫 app.payroll_pension_month，ops 0360）。
/// 沒有自提、時薪日薪沒填投保級距、兩家店的日薪＝null
double? pensionSelfMonth(DateTime month, PayRate? rate, {bool fullTime = false}) {
  if (rate == null || rate.pensionSelfRate <= 0 || !insuredPayType(rate.payType)) return null;
  final c = calcEmployerInsurance(month, rate.insuredSalary ?? (rate.payType == 'monthly' ? rate.amount : null),
      fullTime: fullTime);
  return c == null ? null : c.pensionGrade * rate.pensionSelfRate / 100;
}

class InsuranceTable {
  final DateTime from;

  /// 勞保普通事故費率、就業保險費率
  final double laborRate, employmentRate;
  final double healthRate;

  /// 勞保投保薪資（含部分工時、低於最低工資的等級），由小到大；最高一級就是上限
  final List<int> laborGrades;

  /// 健保投保金額，由小到大；第 1 級＝最低工資（低於最低工資一律用第 1 級）
  final List<int> healthGrades;

  /// 勞保投保薪資分級表的第 1 級（＝這一年的最低工資）。正職不適用比它低的等級
  /// （那些只給部分工時、職訓受訓者、庇護性就業者）
  final int laborFirst;

  /// 這一年的表是不是每一級都跟官方表核對過
  final bool verified;
  const InsuranceTable({
    required this.from,
    required this.laborRate,
    required this.employmentRate,
    required this.healthRate,
    required this.laborGrades,
    required this.healthGrades,
    required this.laborFirst,
    this.verified = true,
  });
}

// 部分工時、職訓受訓者等薪資低於最低工資的勞保等級（勞保投保薪資分級表備註）
const _laborLow2026 = [
  11100,
  12540,
  13500,
  15840,
  16500,
  17280,
  17880,
  19047,
  20008,
  21009,
  22000,
  23100,
  24000,
  25250,
  26400,
  27600,
  28590
];
const _laborMain2026 = [
  29500,
  30300,
  31800,
  33300,
  34800,
  36300,
  38200,
  40100,
  42000,
  43900,
  45800
];
const _laborMain2027 = [
  30900,
  31800,
  33300,
  34800,
  36300,
  38200,
  40100,
  42000,
  43900,
  45800
];

// 健保投保金額分級表 30,300（2027 起刪）、31,800 以上照 114 年起的表（最高 313,000）
const _healthUpper = [
  31800, 33300, 34800, 36300, 38200, 40100, 42000, 43900, 45800, //
  48200, 50600, 53000, 55400, 57800, 60800, 63800, 66800, 69800, 72800,
  76500, 80200, 83900, 87600, 92100, 96600, 101100, 105600, 110100, 115500,
  120900, 126300, 131700, 137100, 142500, 147900, 150000, 156400, 162800,
  169200,
  175600, 182000, 189500, 197000, 204500, 212000, 219500, 228200, 236900,
  245600,
  254300, 263000, 273000, 283000, 293000, 303000, 313000,
];

final insuranceTables = <InsuranceTable>[
  InsuranceTable(
    from: DateTime(2026, 1, 1),
    laborRate: 0.115,
    employmentRate: 0.01,
    healthRate: 0.0517,
    laborGrades: const [..._laborLow2026, ..._laborMain2026],
    healthGrades: const [29500, 30300, ..._healthUpper],
    laborFirst: 29500,
  ),
  InsuranceTable(
    from: DateTime(2027, 1, 1),
    laborRate: 0.12,
    employmentRate: 0.01,
    healthRate: 0.0517,
    laborGrades: const [..._laborLow2026, 29500, ..._laborMain2027],
    healthGrades: const [30900, ..._healthUpper],
    laborFirst: 30900,
    verified: false,
  ),
];

/// 這個月份適用的表；2026 年以前沒有（不試算）
InsuranceTable? insuranceTableOn(DateTime month) {
  final d = DateTime(month.year, month.month, 1);
  InsuranceTable? hit;
  for (final t in insuranceTables) {
    if (!t.from.isAfter(d)) hit = t;
  }
  return hit;
}

/// 投保薪資落在哪一級：第一個不小於它的等級；超過最高一級就用最高一級
int gradeFor(List<int> grades, double insured) {
  for (final g in grades) {
    if (g >= insured) return g;
  }
  return grades.last;
}

int _round(double v) => (v + 1e-9).round();

class InsuranceCalc {
  final int laborGrade, healthGrade;
  final int labor;

  /// 健保本人一份；眷屬每人也是這個數
  final int healthPerPerson;
  final bool verified;

  /// 正職填的投保級距比這一年的第 1 級低（例如還是去年的最低工資），照第 1 級算了
  /// （跟勞保局每年 1 月主動逕調一樣）
  final bool raisedToFirst;
  const InsuranceCalc({
    required this.laborGrade,
    required this.healthGrade,
    required this.labor,
    required this.healthPerPerson,
    required this.verified,
    this.raisedToFirst = false,
  });

  /// 眷屬 n 人的健保（最多算 3 人）
  int dependents(int n) => healthPerPerson * n.clamp(0, 3);

  /// 從已經填的眷屬健保推回幾個人（例如新月份帶上個月的金額；費率、級距變了也大概對得上）
  int dependentsFrom(double amount) {
    if (healthPerPerson <= 0 || amount <= 0) return 0;
    return (amount / healthPerPerson).round().clamp(0, 3);
  }
}

/// 試算；這個月份沒有表、投保薪資沒填或不是正數就回 null。
/// [employment]：要不要扣就業保險（65 歲以上、外籍移工不扣）
/// [fullTime]：正職。勞保不用第 1 級以下的等級（那些只給部分工時、職訓受訓者）：
/// 例如去年填的 29,500 在 2027 年照 30,900 算，不會落到 2027 年留給職訓受訓者的 29,500
InsuranceCalc? calcInsurance(DateTime month, double? insured,
    {bool employment = true, bool fullTime = false}) {
  final t = insuranceTableOn(month);
  if (t == null || insured == null || insured <= 0) return null;
  final raised = fullTime && insured < t.laborFirst;
  final lg = gradeFor(t.laborGrades, raised ? t.laborFirst.toDouble() : insured);
  final hg = gradeFor(t.healthGrades, insured);
  final labor = _round(lg * t.laborRate * 0.2) +
      (employment ? _round(lg * t.employmentRate * 0.2) : 0);
  return InsuranceCalc(
    laborGrade: lg,
    healthGrade: hg,
    labor: labor,
    healthPerPerson: _round(hg * t.healthRate * 0.3),
    verified: t.verified,
    raisedToFirst: raised,
  );
}

// ---------------------------------------------------------------------------
// 公司（雇主）負擔（掌櫃收費前該做：資料準確性 4，ops 0287）
// 資料庫 app.ins_rate_years 是同一份（待匯款用），改一邊要改另一邊；test/employer_ins_test.dart 跟 ops tests/187 對同一組數字。
//   勞保普通事故、就業保險：雇主 70%（勞保局 115.1.1 分擔金額表：29,500 → 2,375＋207）
//   職業災害保險：住宿業、餐飲業 行業別 0.12%＋上下班 0.07%＝0.19%，全部雇主（勞動部職災費率表，費率編號 39，114.1.1 施行）
//   積欠工資墊償基金 0.025%（雇主）
//   健保：費率 × 60% ×（1＋平均眷口數 0.56）（健保署，29,500 → 1,428）
//   勞退 6%：照勞退月提繳工資分級表（勞工退休金條例第 14 條；這裡用投保級距去找，實際應照每月工資）
// 2027 的勞保 12% 跟上面的表一樣；健保第 1 級、眷口數、勞退級距照草案推，未驗證。
// ---------------------------------------------------------------------------

/// 餐飲業的職災費率（行業別 0.12%＋上下班 0.07%）
const injuryRateFood = 0.0019;
const wageFundRate = 0.00025;
const healthEmployerShare = 0.6;
const healthAvgDependents = 0.56;
const pensionRate = 0.06;

const _injuryUpper = [48200, 50600, 53000, 55400, 57800, 60800, 63800, 66800, 69800, 72800];
const _pensionLow = [1500, 3000, 4500, 6000, 7500, 8700, 9900];
final _pensionUpper = [for (final g in _healthUpper) if (g <= 150000) g];

/// 職災投保薪資：從第 1 級（這一年的最低工資）起，往上到 72,800。
/// 部分工時也沒有更低的等級（勞工職業災害保險投保薪資分級表，115.1.1：29,500 元以下都是 29,500；測試報告 D-22）
List<int> injuryGradesOf(InsuranceTable t) => [...t.laborGrades.where((g) => g >= t.laborFirst), ..._injuryUpper];

/// 勞退月提繳工資：1,500 起，跟勞保低的等級、健保的等級接起來，最高 150,000
List<int> pensionGradesOf(InsuranceTable t) => [
      ..._pensionLow,
      ..._laborLow2026,
      ...{29500, t.laborFirst, ...t.healthGrades.where((g) => g > 29500 && g <= 150000), ..._pensionUpper}.toList()
        ..sort(),
    ];

class EmployerInsCalc {
  final int laborGrade, healthGrade, pensionGrade;
  final int labor, employment, injury, wageFund, health, pension;
  final bool verified;
  const EmployerInsCalc({
    required this.laborGrade,
    required this.healthGrade,
    required this.pensionGrade,
    required this.labor,
    required this.employment,
    required this.injury,
    required this.wageFund,
    required this.health,
    required this.pension,
    required this.verified,
  });
  int get total => labor + employment + injury + wageFund + health + pension;
}

/// 一個人一個月的公司負擔；這個月份沒有表、投保薪資沒填就回 null（跟 ops app.employer_ins_calc 一樣）
EmployerInsCalc? calcEmployerInsurance(DateTime month, double? insured, {bool fullTime = false}) {
  final t = insuranceTableOn(month);
  if (t == null || insured == null || insured <= 0) return null;
  final ins = fullTime && insured < t.laborFirst ? t.laborFirst.toDouble() : insured;
  final lg = gradeFor(t.laborGrades, ins);
  final ig = gradeFor(injuryGradesOf(t), ins);
  final hg = gradeFor(t.healthGrades, ins);
  final pg = gradeFor(pensionGradesOf(t), ins);
  return EmployerInsCalc(
    laborGrade: lg,
    healthGrade: hg,
    pensionGrade: pg,
    labor: _round(lg * t.laborRate * 0.7),
    employment: _round(lg * t.employmentRate * 0.7),
    injury: _round(ig * injuryRateFood),
    wageFund: _round(lg * wageFundRate),
    health: _round(hg * t.healthRate * healthEmployerShare * (1 + healthAvgDependents)),
    pension: _round(pg * pensionRate),
    verified: t.verified,
  );
}
