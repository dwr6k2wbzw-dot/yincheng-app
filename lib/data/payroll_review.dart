// 薪資只比較已存的主班表；排班草稿的試算另列，不能混入正式薪資。
import 'payroll.dart';

typedef PayrollChange = ({
  PayrollRow row,
  double previous,
  double scheduled,
  double? manual,
  int? projected,
  bool extrasChanged,
});

/// 0331 重新帶入會把草稿的加班算法改為店內當前設定。固定加班時薪只套用月薪制。
bool payrollOvertimeChanged(PayrollRow row, PayrollSettings settings) =>
    !row.published && !row.hidden && !row.missingRate && !row.exempt &&
    (row.otMode != settings.otMode ||
        (row.payType == 'monthly' && row.otMode == 'fixed' && row.otRate != settings.otRate));

/// 照 0331 按月加總後取半小時。不可直接拿預估的 hours、days 做比較：
/// 月份結束後，這兩欄可能已經改用舊薪資草稿的數字。
List<PayrollChange> payrollScheduleChanges(List<PayrollRow> rows, PayrollEstimate? estimate, {PayrollSettings? settings}) {
  final byId = {for (final s in estimate?.counted ?? const <PayrollEstimateRow>[]) s.personId: s};
  final changes = <PayrollChange>[];
  for (final r in rows) {
    if (r.published || r.hidden || r.missingRate || r.exempt || r.payType == 'monthly') continue;
    final s = byId[r.personId];
    if (s == null || s.payType != r.payType) continue;
    final daily = r.payType == 'daily';
    final previous = daily ? r.autoDays : r.autoHours;
    final manual = daily ? r.daysOverride : r.hoursOverride;
    if (previous == null) continue;
    final scheduled = daily
        ? s.schedPaidDays ?? s.schedDays.toDouble()
        : ((s.schedHours * 3600).round() / 1800).round() / 2;
    final extra = !r.lsaApplies || keepScheduleExtras(r) ? r.lsa : s.schedLsa?.halfRounded();
    final extraChanged = extra != null && !r.lsa.sameAs(extra);
    if (scheduled == previous && !extraChanged) continue;
    // 加給未取得時不猜金額。保留任何手動覆寫（包含 0），以草稿本身扣款試算。
    final projected = extra == null || s.rate == null || s.rate != r.baseAmount ||
            (settings != null && payrollOvertimeChanged(r, settings))
        ? null
        : payrollTotal(
            payType: r.payType, base: r.baseAmount, days: daily ? manual ?? scheduled : null,
            hours: daily ? null : manual ?? scheduled, bonus: r.bonus, otMode: r.otMode,
            insurance: r.insurance, deduction: r.deduction, extras: r.extras, lsa: extra);
    changes.add((row: r, previous: previous, scheduled: scheduled, manual: manual,
        projected: projected, extrasChanged: extraChanged));
  }
  return changes;
}

/// 只告知切換方式時確實會清掉的項目，不把獎金、所得稅也算成會清除。
typedef PayTypeChange = ({PayrollRow row, String next, double nextRate, List<({String name, double amount})> removed});

List<PayTypeChange> payrollTypeChanges(DateTime month, List<PayrollRow> rows, PayrollEstimate? estimate) {
  final byId = {for (final s in estimate?.counted ?? const <PayrollEstimateRow>[]) s.personId: s};
  final result = <PayTypeChange>[];
  for (final r in rows) {
    final s = byId[r.personId];
    final next = s?.payType, nextRate = s?.rate;
    if (r.published || r.hidden || r.exempt || r.missingRate || next == null || nextRate == null) continue;
    // 班表和計薪方式都沒變，也可能已經調薪。日薪重帶時會歸零保費（0331）。
    if (next == r.payType && nextRate == r.baseAmount) continue;
    final removed = <({String name, double amount})>[];
    void item(String name, double amount) {
      if (amount > 0) removed.add((name: name, amount: amount));
    }
    if (next == 'daily') {
      item('勞健保合計', r.insurance);
      item('勞保', r.extras.laborIns);
      item('健保', r.extras.healthIns);
      item('眷屬健保', r.extras.dependentsIns);
    }
    if (next != r.payType && (r.payType == 'monthly' || next == 'monthly')) {
      final slip = PayrollSlip.fromPayrollRow(r, month, '');
      if (r.payType == 'monthly') item('月薪加班費', slip.otPay().toDouble());
      if (next == 'monthly') {
        for (final line in slip.lsaLines()) {
          item(line.label, line.amount);
        }
      }
    }
    result.add((row: r, next: next, nextRate: nextRate, removed: removed));
  }
  return result;
}

/// 用同一張薪資單的元進位規則，顯示的底薪、其餘收入與扣款必須加減回實發。
({double base, double additional, double deductions}) payrollBreakdown(PayrollSlip slip) {
  final income = slip.incomeLines();
  final base = income.first.amount;
  return (base: base, additional: income.skip(1).fold<double>(0, (v, line) => v + line.amount),
      deductions: slip.deductionTotal);
}
