// 班表第二階段：自動算薪資、薪資單（資料庫 ops 0110，老闆 2026-11-15）。
// 金額以資料庫算的為準（payroll_entries.gross）；這裡的 [payrollTotal] 和資料庫 app.payroll_total 同一套公式，
// 只用在編輯畫面「按儲存前先試算」。

import 'person_names.dart';

double? _numOrNull(dynamic v) => v == null ? null : (v as num).toDouble();
double _num(dynamic v) => v == null ? 0 : (v as num).toDouble();
DateTime _date(dynamic v) => DateTime.parse(v as String);
DateTime? _tsOrNull(dynamic v) => v == null ? null : DateTime.parse(v as String).toLocal();

/// 計薪方式：日薪、月薪、時薪
String payrollTypeLabel(String? t) => switch (t) { 'daily' => '日薪', 'monthly' => '月薪', 'hourly' => '時薪', _ => '未設定' };

/// 加班費算法：固定時薪（預設 200）或依勞基法（月薪÷240，前 2 小時 ×1.34、第 3 小時起 ×1.67）
String otModeLabel(String m) => m == 'lsa' ? '依勞基法' : '固定時薪';

/// 四捨五入到元（.5 進位，負數也是離 0 遠的那邊；和 Postgres numeric 的 round 一樣）
int roundYuan(double v) => v >= 0 ? (v + 0.5 + 1e-9).floor() : -((-v) + 0.5 + 1e-9).floor();

/// 實發金額（和資料庫 app.payroll_total 同一套）。沒有薪率＝算不出來（null）。
/// - 日薪：日薪 × 天數（＋獎金−扣項；不扣勞健保、沒有加班）
/// - 月薪：底薪＋獎金−勞健保自付−扣項＋加班費（固定：時數×加班時薪；勞基法：月薪÷240×(1.34×前 2 小時＋1.67×之後)）
/// - 時薪：時薪 × 時數＋獎金−勞健保自付−扣項
/// 扣項（ops 0124）：三種計薪方式都從實發扣掉，扣的是什麼寫在備註
/// 其他薪資項目（ops 0126，[PayExtras]）：收入的加進獎金那一格、支出的加進扣項那一格再算；領現不影響實發
int? payrollTotal({
  required String payType,
  required double? base,
  double? days,
  double? hours,
  double otHours = 0,
  double otHours2 = 0,
  String otMode = 'fixed',
  double otRate = 200,
  double bonus = 0,
  double insurance = 0,
  double deduction = 0,
  PayExtras extras = const PayExtras(),
}) {
  if (base == null) return null;
  bonus += extras.income;
  deduction += extras.deduction;
  return switch (payType) {
    'daily' => roundYuan(base * (days ?? 0) + bonus - deduction),
    'hourly' => roundYuan(base * (hours ?? 0) + bonus - insurance - deduction),
    _ => roundYuan(base +
        bonus -
        insurance -
        deduction +
        (otMode == 'lsa' ? base / 240 * (1.34 * otHours + 1.67 * otHours2) : (otHours + otHours2) * otRate)),
  };
}

/// 時數只能是 0.5 小時的倍數（老闆 2026-11-15：打卡每段取整到半小時，手動輸入也一樣）
bool isHalfHour(double v) => (v * 2 - (v * 2).roundToDouble()).abs() < 1e-9;

/// 薪資數字欄位的檢查：空白＝沒填（null）；有錯回傳要顯示的紅字。
/// 格式不對（例 1..5、abc、負數）不能當成空白，不然會被當 0 存進去。
/// 小數位數與上限照 ops 0110 欄位定義：天數 numeric(4,1)、金額 numeric(10,2)；
/// 多的小數存進去會被資料庫四捨五入（1.25 天 → 1.3 天），和畫面試算不一樣，所以直接擋
String? payrollNumberError(String text, {required int decimals, int? max}) {
  final t = text.trim();
  if (t.isEmpty) return null;
  if (!RegExp(r'^\d*\.?\d*$').hasMatch(t) || !RegExp(r'\d').hasMatch(t)) {
    return '格式不對：只能填 0 或正數（例如 4、4.5、1500）';
  }
  final frac = t.contains('.') ? t.substring(t.indexOf('.') + 1).replaceFirst(RegExp(r'0+$'), '') : '';
  if (frac.length > decimals) return decimals == 1 ? '最多 1 位小數（例如 1.5）' : '最多 $decimals 位小數（例如 1500.25）';
  if (max != null && double.parse(t) > max) return '不能超過 $max';
  return null;
}

/// 自訂的薪資項目（ops 0126）：收入或支出、名稱、金額
class PayItem {
  final bool income; // true＝收入，false＝支出
  final String label;
  final double amount;
  const PayItem({required this.income, required this.label, required this.amount});
  factory PayItem.fromJson(Map<String, dynamic> j) =>
      PayItem(income: j['side'] == 'income', label: j['label'] as String? ?? '', amount: _num(j['amount']));
  Map<String, dynamic> toJson() => {'side': income ? 'income' : 'deduction', 'label': label, 'amount': amount};
}

/// 自訂項目最多幾項、名稱最多幾個字（跟資料庫 app.payroll_items_ok 一樣）
const payItemsMax = 12, payItemLabelMax = 20;

/// 薪資單上內建的其他項目＋自訂項目（ops 0126，老闆 2026-11-17：薪資單分收入／支出、有金額才列）。
/// 收入：全勤獎金；支出：勞保、健保、眷屬健保、所得稅；領現＝實發裡發現金的那一部分（不影響實發）。
class PayExtras {
  final double attendanceBonus;
  final double laborIns;
  final double healthIns;
  final double dependentsIns;
  final double incomeTax;
  final double cashPaid;
  final List<PayItem> items;
  const PayExtras({
    this.attendanceBonus = 0,
    this.laborIns = 0,
    this.healthIns = 0,
    this.dependentsIns = 0,
    this.incomeTax = 0,
    this.cashPaid = 0,
    this.items = const [],
  });
  factory PayExtras.fromRow(Map<String, dynamic> r) => PayExtras(
        attendanceBonus: _num(r['attendance_bonus']),
        laborIns: _num(r['labor_ins']),
        healthIns: _num(r['health_ins']),
        dependentsIns: _num(r['dependents_ins']),
        incomeTax: _num(r['income_tax']),
        cashPaid: _num(r['cash_paid']),
        items: [for (final j in (r['extra_items'] as List? ?? const [])) PayItem.fromJson(Map<String, dynamic>.from(j as Map))],
      );

  /// 加進收入的合計（全勤獎金＋自訂收入）
  double get income => attendanceBonus + items.where((i) => i.income).fold(0.0, (a, i) => a + i.amount);

  /// 加進支出的合計（勞保＋健保＋眷屬健保＋所得稅＋自訂支出）
  double get deduction =>
      laborIns + healthIns + dependentsIns + incomeTax + items.where((i) => !i.income).fold(0.0, (a, i) => a + i.amount);

  /// 存檔時送給資料庫的 p_more
  Map<String, dynamic> toJson() => {
        'attendance_bonus': attendanceBonus,
        'labor_ins': laborIns,
        'health_ins': healthIns,
        'dependents_ins': dependentsIns,
        'income_tax': incomeTax,
        'cash_paid': cashPaid,
        'extra_items': [for (final i in items) i.toJson()],
      };
}

/// 這個月薪資清單的一列（payroll_month）
class PayrollRow {
  final String personId;
  final String name;
  final String kind;
  final String status; // draft 草稿／published 已發布
  final String payType;
  final double? baseAmount;
  final double? autoDays; // 打卡帶入（隱城；已確認的出勤段）
  final double? autoHours;
  final double? daysOverride; // 店長手動改的（null＝用帶入值）
  final double? hoursOverride;
  final double? days; // 實際用來算的
  final double? hours;
  final double otHours;
  final double otHours2;
  final String otMode;
  final double otRate;
  final double bonus;
  final double insurance;
  /// 人事成本（ops 0208，第四份報告 Q03）：實際入帳＋代扣（勞保、健保、眷屬、所得稅、舊的合併勞健保欄）；
  /// 扣項、自訂支出照舊不算成本。同資料庫 app.payroll_cost
  double? get laborCost => gross == null
      ? null
      : roundYuan(gross! +
              (payType == 'daily' ? 0 : insurance) +
              extras.laborIns +
              extras.healthIns +
              extras.dependentsIns +
              extras.incomeTax)
          .toDouble();

  final double deduction; // 扣項（ops 0124）
  final PayExtras extras; // 全勤、勞保、健保、眷屬健保、所得稅、領現、自訂項目（ops 0126）
  final String slipName; // 薪資單上的姓名：全名（沒填全名才是班表上的名字）
  final String? note;
  final double? gross;
  final bool editable;
  final bool hidden; // 店長自己的那一列：只有名字
  final bool missingRate; // 應計薪名單上、還沒有這個月薪資列（沒有薪率，或薪率是帶入之後才加的）
  final bool exempt; // 老闆標了不計薪（不在應計薪名單上）
  final DateTime? updatedAt;
  /// 核准的加班帶入（ops 0127；月薪制、開了打卡的店）：null＝沒有帶入
  final double? autoOtHours, autoOtHours2;
  /// 店長手動改過加班時數（跟核准帶入的不一樣），之後不會被蓋掉
  final bool otManual;
  const PayrollRow({
    required this.personId,
    required this.name,
    this.kind = 'full',
    this.status = 'draft',
    required this.payType,
    this.baseAmount,
    this.autoDays,
    this.autoHours,
    this.daysOverride,
    this.hoursOverride,
    this.days,
    this.hours,
    this.otHours = 0,
    this.otHours2 = 0,
    this.otMode = 'fixed',
    this.otRate = 200,
    this.bonus = 0,
    this.insurance = 0,
    this.deduction = 0,
    this.extras = const PayExtras(),
    String? slipName,
    this.note,
    this.gross,
    this.editable = false,
    this.hidden = false,
    this.missingRate = false,
    this.exempt = false,
    this.updatedAt,
    this.autoOtHours,
    this.autoOtHours2,
    this.otManual = false,
  }) : slipName = slipName ?? name;
  factory PayrollRow.fromRow(Map<String, dynamic> r) => PayrollRow(
        personId: r['person_id'] as String,
        name: labelOfPerson(r['person_id'], r['name'] as String? ?? ''),
        kind: r['kind'] as String? ?? 'full',
        status: r['status'] as String? ?? 'draft',
        payType: r['pay_type'] as String? ?? 'hourly',
        baseAmount: _numOrNull(r['base_amount']),
        autoDays: _numOrNull(r['auto_days']),
        autoHours: _numOrNull(r['auto_hours']),
        daysOverride: _numOrNull(r['days_override']),
        hoursOverride: _numOrNull(r['hours_override']),
        days: _numOrNull(r['days']),
        hours: _numOrNull(r['hours']),
        otHours: _num(r['ot_hours']),
        otHours2: _num(r['ot_hours2']),
        otMode: r['ot_mode'] as String? ?? 'fixed',
        otRate: _numOrNull(r['ot_rate']) ?? 200,
        bonus: _num(r['bonus']),
        insurance: _num(r['insurance']),
        deduction: _num(r['deduction']),
        extras: PayExtras.fromRow(r),
        slipName: fullNameOfPerson(r['person_id'], r['name'] as String? ?? ''),
        note: r['note'] as String?,
        gross: _numOrNull(r['gross']),
        editable: r['editable'] as bool? ?? false,
        hidden: r['hidden'] as bool? ?? false,
        missingRate: r['missing_rate'] as bool? ?? false,
        exempt: r['exempt'] as bool? ?? false,
        updatedAt: _tsOrNull(r['updated_at']),
        autoOtHours: _numOrNull(r['auto_ot_hours']),
        autoOtHours2: _numOrNull(r['auto_ot_hours2']),
        otManual: r['ot_manual'] as bool? ?? false,
      );

  bool get published => status == 'published';
  bool get daysEdited => daysOverride != null;
  bool get hoursEdited => hoursOverride != null;
}

/// 月報（payroll_report）。total／costRate：店長少了自己那一列時是 null（避免反推自己的薪水）
class PayrollReport {
  final String? status; // null＝這個月還沒建立
  final int people;
  final double? total;
  final double? revenue;
  final double? costRate;
  final bool complete;
  final int missingRate;
  final double? visibleTotal;
  final List<String> missingNames; // 應計薪名單缺的人（不是空的就不能發布）
  /// 人事成本合計（ops 0208：實際入帳＋代扣）；資料庫還沒更新時是 null，成本率照舊是實際入帳算的
  final double? costTotal;
  const PayrollReport({
    this.status,
    this.people = 0,
    this.total,
    this.revenue,
    this.costRate,
    this.complete = false,
    this.missingRate = 0,
    this.visibleTotal,
    this.missingNames = const [],
    this.costTotal,
  });
  factory PayrollReport.fromRow(Map<String, dynamic> r) => PayrollReport(
        status: r['status'] as String?,
        people: (r['people'] as num?)?.toInt() ?? 0,
        total: _numOrNull(r['total']),
        revenue: _numOrNull(r['revenue']),
        costRate: _numOrNull(r['cost_rate']),
        complete: r['complete'] as bool? ?? false,
        missingRate: (r['missing_rate'] as num?)?.toInt() ?? 0,
        visibleTotal: _numOrNull(r['visible_total']),
        missingNames: [for (final n in (r['missing_names'] as List? ?? const [])) n as String],
        costTotal: _numOrNull(r['cost_total']),
      );
  bool get published => status == 'published';
}

/// 加班費設定（payroll_settings）
class PayrollSettings {
  final String otMode;
  final double otRate;
  /// 公司登記全名（薪資單抬頭，ops 0126；只有老闆能設）。沒設＝null，薪資單抬頭照舊用店名
  final String? companyName;
  const PayrollSettings({this.otMode = 'fixed', this.otRate = 200, this.companyName});
  factory PayrollSettings.fromRow(Map<String, dynamic> r) => PayrollSettings(
      otMode: r['ot_mode'] as String? ?? 'fixed',
      otRate: _numOrNull(r['ot_rate']) ?? 200,
      companyName: r['company_name'] as String?);
}

/// 薪資單上的一行：項目、說明、金額
typedef SlipLine = ({String label, String detail, double amount});

/// 我的薪資單（payroll_my_slips：已發布、綁定經老闆確認的本人）
class PayrollSlip {
  final DateTime month;
  final String storeName;
  final String personName;
  final String payType;
  final double? baseAmount;
  final double? days;
  final double? hours;
  final double otHours;
  final double otHours2;
  final String otMode;
  final double otRate;
  final double bonus;
  final double insurance;
  final double deduction;
  final PayExtras extras;
  /// 公司登記全名（薪資單抬頭）；沒設就用店名
  final String? companyName;
  final String? note;
  final double? gross;
  final DateTime? publishedAt;
  /// 已發布（管理頁的清單只知道狀態、沒有發布時間，所以另外帶）
  final bool published;
  const PayrollSlip({
    required this.month,
    required this.storeName,
    required this.personName,
    required this.payType,
    this.baseAmount,
    this.days,
    this.hours,
    this.otHours = 0,
    this.otHours2 = 0,
    this.otMode = 'fixed',
    this.otRate = 200,
    this.bonus = 0,
    this.insurance = 0,
    this.deduction = 0,
    this.extras = const PayExtras(),
    this.companyName,
    this.note,
    this.gross,
    this.publishedAt,
    bool? published,
  }) : published = published ?? publishedAt != null;
  factory PayrollSlip.fromRow(Map<String, dynamic> r) => PayrollSlip(
        month: _date(r['month']),
        storeName: r['store_name'] as String? ?? '',
        personName: r['person_name'] as String? ?? '', // 資料庫給的就是全名（沒填全名才是班表上的名字）
        payType: r['pay_type'] as String? ?? 'hourly',
        baseAmount: _numOrNull(r['base_amount']),
        days: _numOrNull(r['days']),
        hours: _numOrNull(r['hours']),
        otHours: _num(r['ot_hours']),
        otHours2: _num(r['ot_hours2']),
        otMode: r['ot_mode'] as String? ?? 'fixed',
        otRate: _numOrNull(r['ot_rate']) ?? 200,
        bonus: _num(r['bonus']),
        insurance: _num(r['insurance']),
        deduction: _num(r['deduction']),
        extras: PayExtras.fromRow(r),
        companyName: r['company_name'] as String?,
        note: r['note'] as String?,
        gross: _numOrNull(r['gross']),
        publishedAt: _tsOrNull(r['published_at']),
      );

  /// 老闆、店長在薪資清單上看的那一列，轉成同樣格式的薪資單（列印用）
  factory PayrollSlip.fromPayrollRow(PayrollRow r, DateTime month, String storeName, {String? companyName}) => PayrollSlip(
        month: month,
        storeName: storeName,
        personName: r.slipName,
        payType: r.payType,
        baseAmount: r.baseAmount,
        days: r.days,
        hours: r.hours,
        otHours: r.otHours,
        otHours2: r.otHours2,
        otMode: r.otMode,
        otRate: r.otRate,
        bonus: r.bonus,
        insurance: r.insurance,
        deduction: r.deduction,
        extras: r.extras,
        companyName: companyName,
        note: r.note,
        gross: r.gross,
        published: r.published,
      );

  /// 薪資單抬頭：公司登記全名；還沒設就用店名
  String get title => (companyName == null || companyName!.trim().isEmpty) ? storeName : companyName!.trim();

  /// 加班費（月薪制）
  int otPay() => payType != 'monthly' || baseAmount == null
      ? 0
      : roundYuan(otMode == 'lsa' ? baseAmount! / 240 * (1.34 * otHours + 1.67 * otHours2) : (otHours + otHours2) * otRate);

  static String _n(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toString();
  static double _r(double v) => roundYuan(v).toDouble();

  /// 收入那一欄（不含進位調整）：本薪、加班費、全勤獎金、獎金、自訂收入。有金額才列；金額都是正的、四捨五入到元
  List<SlipLine> _incomeItems() {
    final b = baseAmount ?? 0;
    return [
      switch (payType) {
        'daily' => (label: '日薪', detail: '${_n(b)} × ${_n(days ?? 0)} 天', amount: _r(b * (days ?? 0))),
        'hourly' => (label: '時薪', detail: '${_n(b)} × ${_n(hours ?? 0)} 小時', amount: _r(b * (hours ?? 0))),
        _ => (label: '底薪', detail: '', amount: _r(b)),
      },
      if (payType == 'monthly' && otHours + otHours2 > 0)
        (
          label: '加班費',
          detail: otMode == 'lsa'
              ? '依勞基法：${_n(b)}÷240 ×（1.34×${_n(otHours)}${otHours2 > 0 ? '＋1.67×${_n(otHours2)}' : ''} 小時）'
              : '${_n(otHours + otHours2)} 小時 × ${_n(otRate)}',
          amount: otPay().toDouble()
        ),
      if (extras.attendanceBonus != 0) (label: '全勤獎金', detail: '', amount: _r(extras.attendanceBonus)),
      if (bonus != 0) (label: '獎金', detail: '', amount: _r(bonus)),
      for (final i in extras.items)
        if (i.income) (label: i.label, detail: '', amount: _r(i.amount)),
    ];
  }

  /// 支出那一欄：勞保、健保、眷屬健保、所得稅、（舊的）勞健保自付額、扣項、自訂支出。有金額才列；金額都是正的
  List<SlipLine> deductionLines() => [
        // 老闆 2026-11-18：勞保、健保、眷屬健保前面加「代扣」
        if (extras.laborIns != 0) (label: '代扣勞保費', detail: '', amount: _r(extras.laborIns)),
        if (extras.healthIns != 0) (label: '代扣健保費', detail: '', amount: _r(extras.healthIns)),
        if (extras.dependentsIns != 0) (label: '代扣眷屬健保費', detail: '', amount: _r(extras.dependentsIns)),
        if (extras.incomeTax != 0) (label: '所得稅', detail: '', amount: _r(extras.incomeTax)),
        if (insurance != 0) (label: '代扣勞健保費', detail: '', amount: _r(insurance)),
        if (deduction != 0) (label: '扣項', detail: '', amount: _r(deduction)),
        for (final i in extras.items)
          if (!i.income) (label: i.label, detail: '', amount: _r(i.amount)),
      ];

  /// 每一項都先四捨五入到元；實發是整筆算完才四捨五入（和資料庫一樣），差的幾塊錢
  double get _roundingDiff => gross == null
      ? 0.0
      : gross!.roundToDouble() -
          (_incomeItems().fold<double>(0, (a, l) => a + l.amount) - deductionLines().fold<double>(0, (a, l) => a + l.amount));

  /// 收入那一欄；各項進位後跟實發對不上時多一行「進位調整」，讓 收入合計 − 支出合計 一定等於實發
  List<SlipLine> incomeLines() {
    final diff = _roundingDiff;
    return [..._incomeItems(), if (diff != 0) (label: '進位調整', detail: '各項四捨五入到元後與實發的差額', amount: diff)];
  }

  double get incomeTotal => incomeLines().fold<double>(0, (a, l) => a + l.amount);
  double get deductionTotal => deductionLines().fold<double>(0, (a, l) => a + l.amount);

  /// 領現金額（實發裡發現金的那一部分）；實際入帳＝實發−領現
  double get cashPaid => _r(extras.cashPaid);
  double? get transfer => gross == null ? null : gross!.roundToDouble() - cashPaid;

  /// 全部排成一欄：收入（正）、支出（負）、進位調整。每一行加起來一定等於實發。
  List<SlipLine> lines() {
    final diff = _roundingDiff;
    return [
      ..._incomeItems(),
      for (final l in deductionLines()) (label: l.label, detail: l.detail, amount: -l.amount),
      if (diff != 0) (label: '進位調整', detail: '各項四捨五入到元後與實發的差額', amount: diff),
    ];
  }
}

/// 薪資預估的一個人（ops 0129 payroll_estimate）。金額都是「應發」（還沒扣勞健保、所得稅、扣項）
class PayrollEstimateRow {
  final String personId;
  final String name;
  final String? payType;
  final double? rate;
  /// monthly 月薪／schedule 照班表／payroll 照薪資草稿（月份過完、草稿有填）／none 沒有薪率／
  /// exempt 標了不計薪但有排班（ops 0172，只是提醒，沒有金額）
  final String basis;
  final double? days;
  final double? hours;
  final int schedDays;
  final double schedHours;
  /// 班表上沒有時間的班（例如 O 還沒設時間），沒算進時數
  final int untimed;
  /// 草稿裡的獎金、全勤、自訂收入、加班費
  final double? extra;
  final double? estimate;
  /// 已發布的應發（沒發布＝null）
  final double? actual;
  final bool published;
  /// 店長自己那一列：金額都是 null
  final bool hidden;
  const PayrollEstimateRow({
    required this.personId,
    required this.name,
    this.payType,
    this.rate,
    this.basis = 'schedule',
    this.days,
    this.hours,
    this.schedDays = 0,
    this.schedHours = 0,
    this.untimed = 0,
    this.extra,
    this.estimate,
    this.actual,
    this.published = false,
    this.hidden = false,
  });
  factory PayrollEstimateRow.fromRow(Map<String, dynamic> r) => PayrollEstimateRow(
        personId: r['person_id'] as String,
        name: r['name'] as String? ?? '',
        payType: r['pay_type'] as String?,
        rate: _numOrNull(r['rate']),
        basis: r['basis'] as String? ?? 'schedule',
        days: _numOrNull(r['days']),
        hours: _numOrNull(r['hours']),
        schedDays: (r['sched_days'] as num?)?.toInt() ?? 0,
        schedHours: _numOrNull(r['sched_hours']) ?? 0,
        untimed: (r['untimed'] as num?)?.toInt() ?? 0,
        extra: _numOrNull(r['extra']),
        estimate: _numOrNull(r['estimate']),
        actual: _numOrNull(r['actual']),
        published: r['published'] as bool? ?? false,
        hidden: r['hidden'] as bool? ?? false,
      );

  /// 一行說明怎麼算的，例如「時薪 200 × 29.5 小時（班表）」
  String get howLabel {
    String n(num v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
    String g(num v) => v.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    final r = rate == null ? '' : ' ${g(rate!)}';
    final src = basis == 'payroll' ? '薪資草稿' : '班表';
    return switch (payType) {
      _ when basis == 'none' => '沒有薪資資料',
      _ when basis == 'exempt' => '不計薪',
      'monthly' => '月薪$r',
      'daily' => '日薪$r × ${n(days ?? 0)} 天（$src）',
      'hourly' => '時薪$r × ${n(hours ?? 0)} 小時（$src）',
      _ => '',
    };
  }
}

/// 薪資預估合計（給薪資頁、總覽的人事基底）
class PayrollEstimate {
  final List<PayrollEstimateRow> rows;
  const PayrollEstimate(this.rows);

  bool get published => rows.any((r) => r.published);
  /// 有看不到的列（店長自己）：合計不完整
  bool get hasHidden => rows.any((r) => r.hidden);
  /// 看得到的人的預估合計
  double get total => rows.fold(0.0, (a, r) => a + (r.estimate ?? 0));
  /// 已發布的實際應發合計（沒發布＝null）
  double? get actualTotal => published ? rows.fold<double>(0.0, (a, r) => a + (r.actual ?? 0)) : null;
  /// 總覽的人事基底沒手動填時用這個：發布了＝實際應發，沒發布＝預估
  double get autoBase => actualTotal ?? total;
  /// 沒有薪資資料、預估算 0 的人（不含看不到的那一列）
  List<String> get missingNames => [for (final r in rows) if (!r.hidden && r.basis == 'none') fullNameOfPerson(r.personId, r.name)];
  // ↑ 收尾清單 #4：畫面一律寫全名（班表讀過的人才認得全名，沒讀過照舊寫暱稱）
  /// 標了不計薪、卻有排班的人（ops 0172；沒算進預估，只提醒）
  List<PayrollEstimateRow> get exemptScheduled => [for (final r in rows) if (!r.hidden && r.basis == 'exempt') r];
  /// 算進預估、列在「每個人怎麼算」的人
  List<PayrollEstimateRow> get counted => [for (final r in rows) if (!r.hidden && r.basis != 'none' && r.basis != 'exempt') r];
  /// 預估不完整的提醒（沒有薪資資料的人、沒設時間的班）；沒有＝null
  String? get incompleteNote {
    final parts = [
      if (missingNames.isNotEmpty) '${missingNames.join('、')} 沒有薪資資料，算 0 元',
      // 只寫人數：這段也會寫進損益表 Excel，名字留在薪資頁
      if (exemptScheduled.isNotEmpty) '${exemptScheduled.length} 人標了不計薪但有排班，沒算進來',
      if (untimed > 0) '$untimed 班沒設時間，沒算進時數',
    ];
    return parts.isEmpty ? null : parts.join('；');
  }
  /// 班表上沒時間、沒算進時數的班（只算照班表算的時薪的人；用薪資草稿時數的不影響）。
  /// 日薪看天數、月薪固定，班有沒有設時間都不影響金額，不算（掌櫃功能測試第二輪 #1：日薪林志明 22 天被說「沒算進時數」）
  int get untimed => rows
      .where((r) => !r.hidden && r.basis == 'schedule' && r.payType == 'hourly')
      .fold(0, (a, r) => a + r.untimed);
  double totalOf(String type) => rows.where((r) => r.payType == type).fold(0.0, (a, r) => a + (r.estimate ?? 0));
  int countOf(String type) => rows.where((r) => r.payType == type && !r.hidden).length;
}

/// 薪資修改畫面的「帶入班表的 X 小時／天」（只在公版；班表頁盤點 2026-12-05）：
/// 沒開打卡的店、不用打卡的人，時數、天數原本要自己對著班表一格一格加。
class ScheduleFill {
  /// 要帶入的天數（日薪）／時數（時薪，已經取到 0.5 小時）
  final double value;
  /// 班表上實際的時數；跟 [value] 不一樣（取過半小時）才有
  final double? exact;
  /// 班表上沒設時間、沒算進時數的班（只有時薪會有）
  final int untimed;
  const ScheduleFill(this.value, {this.exact, this.untimed = 0});
}

/// 這個人可不可以帶入班表排的天數／時數；不行回 null。
///   * 月薪不用；有打卡帶入值（[auto]）的照打卡，不提供（老闆 12/5 兩家店也開）
///   * 日薪：班表上班天數；時薪：班表時數四捨五入到 0.5 小時（薪資時數只收 0.5 的倍數）
///   * 班表上沒排、或排的班都沒設時間（算不出時數）：不提供
/// [sched]：薪資預估裡這個人那一列（sched_days／sched_hours 一律照班表算）
ScheduleFill? scheduleFill({required String payType, double? auto, PayrollEstimateRow? sched}) {
  if (auto != null || sched == null) return null;
  if (payType == 'daily') {
    // 特休照算一天（掌櫃功能測試 #4，ops 0220）：薪資預估照班表算的天數含特休；資料庫還沒更新時跟上班天數一樣
    final d = sched.basis == 'schedule' && sched.days != null ? sched.days! : sched.schedDays.toDouble();
    return d > 0 ? ScheduleFill(d) : null;
  }
  if (payType != 'hourly') return null;
  final v = (sched.schedHours * 2).round() / 2;
  if (v <= 0) return null;
  return ScheduleFill(v, exact: (v - sched.schedHours).abs() < 1e-9 ? null : sched.schedHours, untimed: sched.untimed);
}

/// 打卡比班表少很多（掌櫃功能測試 #11，兩家店也是）：員工漏打卡就會少領，在那個人旁邊寫出來請老闆確認。
/// 日薪：少 2 天以上而且不到班表的八成；時薪：少 8 小時以上而且不到八成。手動改過天數／時數的不提醒（老闆已經看過了）
String? attendanceShortNote(PayrollRow r, PayrollEstimateRow? sched) {
  if (sched == null) return null;
  String n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
  if (r.payType == 'daily' && !r.daysEdited && r.autoDays != null) {
    final s = sched.schedDays.toDouble(), a = r.autoDays!;
    if (s - a >= 2 && a < s * 0.8) return '班表 ${n(s)} 天、打卡 ${n(a)} 天，請確認有沒有漏打卡';
  }
  if (r.payType == 'hourly' && !r.hoursEdited && r.autoHours != null) {
    final s = sched.schedHours, a = r.autoHours!;
    if (s - a >= 8 && a < s * 0.8) return '班表 ${n(s)} 小時、打卡 ${n(a)} 小時，請確認有沒有漏打卡';
  }
  return null;
}


/// 發布薪資前要提醒的事（實測 12/9：12/9 就能發布 12 月薪資；兼職 0 小時、$0，班表有 108 小時也沒提醒）。
/// 只提醒、不擋：月份還沒過完；時薪、日薪的人帶入的時數或天數是 0，但班表上有班。
/// 薪資預估（照班表）跟薪資草稿（照打卡／填的時數）不一樣的人（實測 1210 #2：上面預估 60,800、下面草稿 38,000，
/// 不知道差在哪）。只列草稿、照班表算的時薪／日薪；一樣的不列
List<String> estimateDraftDiffs(List<PayrollRow> rows, PayrollEstimate? est) {
  String n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
  final sched = {for (final s in est?.rows ?? const <PayrollEstimateRow>[]) s.personId: s};
  final out = <String>[];
  for (final r in rows) {
    if (r.exempt || r.hidden || r.missingRate || r.status == 'published') continue;
    final s = sched[r.personId];
    if (s == null || s.basis != 'schedule') continue;
    if (r.payType == 'hourly' && (r.hours ?? 0) != s.schedHours) {
      out.add('${r.slipName}：預估照班表 ${n(s.schedHours)} 小時，草稿是 ${n(r.hours ?? 0)} 小時');
    } else if (r.payType == 'daily' && s.days != null && (r.days ?? 0) != s.days) {
      out.add('${r.slipName}：預估照班表 ${n(s.days!)} 天，草稿是 ${n(r.days ?? 0)} 天');
    }
  }
  return out;
}

List<String> payrollPublishWarnings(DateTime month, DateTime today, List<PayrollRow> rows, PayrollEstimate? est) {
  String n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
  final out = <String>[];
  if (today.year < month.year || (today.year == month.year && today.month <= month.month)) {
    out.add('${month.month} 月還沒過完（今天 ${today.month}/${today.day}），之後的打卡、班表不會算進去');
  }
  final sched = {for (final s in est?.rows ?? const <PayrollEstimateRow>[]) s.personId: s};
  for (final r in rows) {
    if (r.exempt || r.hidden || r.missingRate) continue;
    final s = sched[r.personId];
    if (s == null) continue;
    if (r.payType == 'hourly' && (r.hours ?? 0) == 0 && s.schedHours > 0) {
      out.add('${r.slipName}：0 小時（班表有 ${n(s.schedHours)} 小時）');
    } else if (r.payType == 'daily' && (r.days ?? 0) == 0 && s.schedDays > 0) {
      out.add('${r.slipName}：0 天（班表有 ${s.schedDays} 天）');
    }
  }
  return out;
}
