/// 勞健保・勞退的公司負擔（掌櫃收費前該做：資料準確性 4，ops 0287；只在公版）。
///
/// 資料庫 `public.employer_ins_month(店, 月)` 照每個人那個月的投保級距算（同一份費率在 lib/data/insurance.dart，
/// 示範版用 [calcEmployerInsurance] 算）；`store_settings.employer_ins_auto` 關掉＝老闆自己在其他支出記，總覽不另外加。
/// 總覽本月損益、匯出損益表、打平自動算、待匯款（資料庫那邊）都用這同一個數字。
library;

import 'models.dart';

class EmployerInsRow {
  /// 0304：有帳務但沒有薪資權限時，整個月只傳一列合計，沒有個人資料。
  final String? personId;
  bool get isSummary => personId == null;
  final String name;
  final String? payType;
  final double? insured;
  /// 時薪沒填投保級距：沒算（提醒老闆填）
  final bool missing;
  final double labor, employment, injury, wageFund, health, pension, total;
  final bool verified;
  const EmployerInsRow({
    required this.personId,
    required this.name,
    this.payType,
    this.insured,
    this.missing = false,
    this.labor = 0,
    this.employment = 0,
    this.injury = 0,
    this.wageFund = 0,
    this.health = 0,
    this.pension = 0,
    this.total = 0,
    this.verified = true,
  });
  static double _n(Object? v) => v is num ? v.toDouble() : 0;
  factory EmployerInsRow.fromRow(Map<String, dynamic> r) => EmployerInsRow(
        personId: r['person_id'] as String?,
        name: r['person_id'] == null ? '' : (r['name'] as String? ?? ''),
        payType: r['person_id'] == null ? null : r['pay_type'] as String?,
        insured: r['person_id'] != null && r['insured'] is num ? (r['insured'] as num).toDouble() : null,
        missing: r['missing'] as bool? ?? false,
        labor: _n(r['labor']),
        employment: _n(r['employment']),
        injury: _n(r['injury']),
        wageFund: _n(r['wage_fund']),
        health: _n(r['health']),
        pension: _n(r['pension']),
        total: (r['total'] as num).toDouble(),
        verified: r['verified'] as bool? ?? true,
      );

  /// 勞保局那張（勞保＋就保＋職災＋墊償）
  double get laborBill => labor + employment + injury + wageFund;
}

class EmployerInsMonth {
  final DateTime month;
  final List<EmployerInsRow> rows;
  /// 自動算打開（store_settings.employer_ins_auto，預設打開）
  final bool auto;
  const EmployerInsMonth({required this.month, this.rows = const [], this.auto = true});

  double get total => rows.fold(0.0, (a, r) => a + r.total);
  double get laborBill => rows.fold(0.0, (a, r) => a + r.laborBill);
  double get health => rows.fold(0.0, (a, r) => a + r.health);
  double get pension => rows.fold(0.0, (a, r) => a + r.pension);
  bool get summaryOnly => rows.any((r) => r.isSummary);
  bool get summaryMissing => rows.any((r) => r.isSummary && r.missing);
  List<EmployerInsRow> get counted => [for (final r in rows) if (!r.isSummary && !r.missing) r];
  List<String> get missingNames => [for (final r in rows) if (!r.isSummary && r.missing) r.name];
  /// 用到還沒跟官方表逐級核對過的年份（資料庫 app.ins_rate_years 的 verified）
  bool get unverified => rows.any((r) => (r.isSummary || !r.missing) && !r.verified);

  /// 算進損益的金額（關掉自動算＝0）
  double get cost => auto ? total : 0;
}

/// 畫面、匯出都寫這一句（老闆交辦：註明以繳費單為準）
const employerInsNote = '依投保級距試算，請以勞保局、健保署繳費單為準';
const employerInsIncomplete = '部分員工沒填投保級距，公司負擔只算已填的部分。';

/// 本月損益、損益表裡那一筆的名稱
const employerInsName = '勞健保・勞退（公司負擔）';

/// 算進人事的那一筆（假的支出明細，不能點、不存資料庫）：本月損益、匯出、打平都把它當人事的一筆
ExpenseItem? employerInsItem(EmployerInsMonth? m, {String? accountId}) => m == null || m.cost <= 0
    ? null
    : ExpenseItem(
        id: 'employer_ins',
        name: employerInsName,
        category: 'payroll',
        amount: m.cost,
        accountId: accountId,
        note: employerInsNote,
      );

/// 會計科目裡最像勞健保的那個（名稱有勞健保、勞保、健保、保險費、勞退，大項是人事），匯出損益表時這一筆放那裡
String? employerInsAccountId(List<PlAccount> accounts) {
  for (final k in ['勞健保', '勞保', '健保', '保險費', '勞退']) {
    for (final a in accounts) {
      if (a.active && a.category == 'payroll' && a.name.contains(k)) return a.id;
    }
  }
  return null;
}

/// 其他支出裡老闆自己記的勞健保（人事大項、名稱有勞保、健保、勞退）：自動算打開時可能重複算，要提醒
List<String> manualInsuranceNames(List<ExpenseItem> items, List<RecurringExpenseItem> recurring, DateTime month) {
  bool looks(String n) => RegExp('勞保|健保|勞退|勞健保').hasMatch(n);
  return [
    for (final e in items)
      if (e.category == 'payroll' && looks(e.name)) e.name,
    for (final e in recurring)
      if (e.category == 'payroll' && looks(e.name) && !e.notStartedBy(month) && e.amountFor(month) != 0) e.name,
  ];
}
