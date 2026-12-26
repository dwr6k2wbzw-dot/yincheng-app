// 薪資只比較已存的主班表；排班草稿的試算另列，不能混入正式薪資。
import 'payroll.dart';

typedef PayrollChange = ({
  PayrollRow row,
  double previous,
  double scheduled,
  double? manual,
  int? projected,
  bool extrasChanged,
  /// 時數以外的變動寫成一句：月薪的在職天數、國定假日，和勞退自提（ops 0360）；沒有＝null
  String? text,
});

String _yuan(num v) => '\$${v.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}';

/// 0331 重新帶入會把草稿的加班算法改為店內當前設定。
/// 固定加班時薪用在月薪，和有核准加班的日薪（ops 0360）；時薪的加班照自己的時薪，跟這個單價無關
bool payrollOvertimeChanged(PayrollRow row, PayrollSettings settings) =>
    !row.published && !row.hidden && !row.missingRate && !row.exempt &&
    (row.otMode != settings.otMode ||
        (row.otMode == 'fixed' && row.otRate != settings.otRate &&
            (row.payType == 'monthly' || (row.payType == 'daily' && row.otHours != 0))));

/// 照 0331 按月加總後取半小時。不可直接拿預估的 hours、days 做比較：
/// 月份結束後，這兩欄可能已經改用舊薪資草稿的數字。
/// [pensions]：每個人現在的勞退自提（做滿整個月的金額，沒有自提＝null）；整個傳 null＝不比
List<PayrollChange> payrollScheduleChanges(List<PayrollRow> rows, PayrollEstimate? estimate,
    {PayrollSettings? settings, Map<String, double?>? pensions}) {
  final byId = {for (final s in estimate?.counted ?? const <PayrollEstimateRow>[]) s.personId: s};
  final changes = <PayrollChange>[];
  for (final r in rows) {
    if (r.published || r.hidden || r.missingRate || r.exempt) continue;
    final s = byId[r.personId];
    if (s == null || s.payType != r.payType) continue;
    final pension = _pensionNow(r, pensions);
    if (r.payType == 'monthly') {
      if (_monthlyChange(r, s, settings, pension) case final c?) changes.add(c);
      continue;
    }
    final daily = r.payType == 'daily';
    // 舊草稿可能沒有自動帶入值。用草稿實際計薪數量比，不能把整列略過。
    final auto = daily ? r.autoDays : r.autoHours;
    final previous = auto ?? (daily ? r.days : r.hours) ?? 0.0;
    final manual = daily ? r.daysOverride : r.hoursOverride;
    final scheduled = daily
        ? s.schedPaidDays ?? s.schedDays.toDouble()
        : ((s.schedHours * 3600).round() / 1800).round() / 2;
    final extra = !r.lsaApplies || keepScheduleExtras(r) ? r.lsa : s.schedLsa?.halfRounded();
    final extraChanged = extra != null && !r.lsa.sameAs(extra);
    // 時薪月中到職、離職：自提也照在職天數
    final self = payrollPensionDue(r.payType, month: pension, override: r.pensionOverride, empDays: (s.days ?? 0) == 0 ? null : s.days);
    if (auto != null && scheduled == previous && !extraChanged && self == r.pensionSelf) continue;
    // 加給未取得時不猜金額。保留任何手動覆寫（包含 0），以草稿本身扣款試算。
    final projected = extra == null || s.rate == null || s.rate != r.baseAmount ||
            (settings != null && payrollOvertimeChanged(r, settings))
        ? null
        : payrollTotal(
            payType: r.payType, base: r.baseAmount, days: daily ? manual ?? scheduled : null,
            hours: daily ? null : manual ?? scheduled, bonus: r.bonus, otMode: r.otMode,
            insurance: r.insurance, deduction: r.deduction, extras: r.extras, lsa: extra,
            otHours: r.otHours, otRate: r.otRate, pensionSelf: self);
    changes.add((row: r, previous: previous, scheduled: scheduled, manual: manual,
        projected: projected, extrasChanged: extraChanged,
        text: self == r.pensionSelf ? null : '勞退自提 ${_yuan(r.pensionSelf)} → ${_yuan(self)}'));
  }
  return changes;
}

/// 現在帶入的話，整個月的自提會是多少。自己加了一筆自提的支出就不自動扣（同 ops 0360）
double? _pensionNow(PayrollRow r, Map<String, double?>? pensions) {
  if (pensions == null || !pensions.containsKey(r.personId)) return r.pensionMonth;
  return hasSelfPensionItem(r.extras.items) ? null : pensions[r.personId];
}

/// 月薪的草稿跟現在算的不一樣：在職天數、國定假日加發、勞退自提（ops 0360）。手動改過的不比
PayrollChange? _monthlyChange(PayrollRow r, PayrollEstimateRow s, PayrollSettings? settings, double? pension) {
  if (s.rate == null || s.rate != r.baseAmount || (settings != null && payrollOvertimeChanged(r, settings))) return null;
  String n(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toString();
  String days(double? d) => d == null || d >= 30 ? '整個月' : '${n(d)} 天';
  final emp = r.empDaysOverride == null && days(r.empDays) != days(s.days);
  final now = r.lsa.extra(payType: r.payType, base: r.baseAmount, otMode: r.otMode);
  final next = r.lsaManual ? now : s.lsaExtra ?? now;
  final hol = (next - now).abs() >= 0.5;
  final empDays = emp ? s.days : r.employedDays;
  final self = payrollPensionDue(r.payType, month: pension, override: r.pensionOverride, empDays: empDays);
  final leave = !r.leave.sameDays(s.leave); // 班表上的病假、事假變了（ops 0367）
  if (!emp && !hol && !leave && self == r.pensionSelf) return null;
  final lsa = hol ? LsaHours(holDays: (next * 30 / r.baseAmount!).roundToDouble()) : r.lsa;
  return (
    row: r,
    previous: 0,
    scheduled: 0,
    manual: null,
    projected: payrollTotal(
        payType: r.payType, base: r.baseAmount, bonus: r.bonus, otMode: r.otMode, otRate: r.otRate,
        otHours: r.otHours, otHours2: r.otHours2, insurance: r.insurance, deduction: r.deduction, extras: r.extras,
        lsa: lsa, empDays: empDays, pensionSelf: self, leaveCut: s.leave.amount),
    extrasChanged: false,
    text: [
      if (emp) '在職 ${days(r.empDays)} → ${days(s.days)}',
      if (leave) '請假 ${r.leave.any ? r.leave.days : '沒有'} → ${s.leave.any ? s.leave.days : '沒有'}',
      if (hol) '國定假日加發 ${_yuan(now)} → ${_yuan(next)}',
      if (self != r.pensionSelf) '勞退自提 ${_yuan(r.pensionSelf)} → ${_yuan(self)}',
    ].join('，'),
  );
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
