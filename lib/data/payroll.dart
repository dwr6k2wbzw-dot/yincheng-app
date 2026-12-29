// 班表第二階段：自動算薪資、薪資單（資料庫 ops 0110，老闆 2026-11-15）。
// 金額以資料庫算的為準（payroll_entries.gross）；這裡的 [payrollTotal] 和資料庫 app.payroll_total 同一套公式，
// 只用在編輯畫面「按儲存前先試算」。

import 'package:intl/intl.dart' show NumberFormat;

import 'insurance.dart' show insuredPayType;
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
/// - 日薪：日薪 × 天數（＋獎金−勞健保自付−扣項，沒有加班；兩家店的日薪不扣勞健保，公版可以，ops 0372）
/// - 月薪：底薪＋獎金−勞健保自付−扣項＋加班費（固定：時數×加班時薪；勞基法：月薪÷240×(1.34×前 2 小時＋1.67×之後)）
/// - 時薪：時薪 × 時數＋獎金−勞健保自付−扣項
/// 扣項（ops 0124）：三種計薪方式都從實發扣掉，扣的是什麼寫在備註
/// 其他薪資項目（ops 0126，[PayExtras]）：收入的加進獎金那一格、支出的加進扣項那一格再算；領現不影響實發
/// ops 0360：[empDays] 月薪沒做滿的在職天數（null＝整個月）、[pensionSelf] 代扣的勞退自提；
/// 日薪在固定加班費的店，核准的加班（[otHours]）照固定時薪算
/// ops 0367：[leaveCut] 請病假、事假少給的（[LeaveCut.amount]）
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
  LsaHours lsa = const LsaHours(),
  double? empDays,
  double pensionSelf = 0,
  double leaveCut = 0,
}) {
  if (base == null) return null;
  bonus += extras.income + lsa.extra(payType: payType, base: base, otMode: otMode) + _dailyOt(payType, otMode, otRate, otHours);
  deduction += extras.deduction + pensionSelf + payrollPartCut(payType, base, empDays) + leaveCut;
  return switch (payType) {
    'daily' => roundYuan(base * (days ?? 0) + bonus - (insuredPayType(payType) ? insurance : 0) - deduction),
    'hourly' => roundYuan(base * (hours ?? 0) + bonus - insurance - deduction),
    _ => roundYuan(base +
        bonus -
        insurance -
        deduction +
        (otMode == 'lsa' ? base / 240 * (1.34 * otHours + 1.67 * otHours2) : (otHours + otHours2) * otRate)),
  };
}

/// 月薪沒做滿整個月：少給多少（月薪 − 月薪÷30×在職天數；同資料庫 app.payroll_part_cut）
double payrollPartCut(String payType, double base, double? empDays) =>
    payType == 'monthly' && empDays != null && empDays < 30 ? base - base * empDays / 30 : 0;

/// 這個月班表上的病假、事假，和月薪的人因此少給多少（ops 0367；同資料庫 app.payroll_leave_cut）：
/// 月薪照 30 天算一天，事假扣一天、病假扣半天，最多扣到底薪為止。時薪、日薪請假那天本來就沒有算，不另外扣
class LeaveCut {
  final double sick, personal;
  final double amount;
  /// 手動改過的金額（null＝自動算）
  final double? override;
  const LeaveCut({this.sick = 0, this.personal = 0, this.amount = 0, this.override});

  factory LeaveCut.of(String payType, double? base, {required double sick, required double personal, double? empDays, double? override}) {
    final monthly = payType == 'monthly' && base != null && sick + personal > 0;
    return LeaveCut(
        sick: sick, personal: personal, override: monthly ? override : null,
        amount: !monthly ? 0 : override ?? auto(base, sick: sick, personal: personal, empDays: empDays));
  }
  factory LeaveCut.fromRow(Map<String, dynamic> r) => LeaveCut(
      sick: _num(r['sick_days']), personal: _num(r['personal_days']), amount: _num(r['leave_cut']), override: _numOrNull(r['leave_cut_override']));

  /// 月薪自動扣多少
  static double auto(double base, {required double sick, required double personal, double? empDays}) {
    final cut = base * (personal + sick / 2) / 30, left = base - payrollPartCut('monthly', base, empDays);
    return roundYuan(cut < left ? cut : left).toDouble();
  }

  bool get any => sick + personal > 0;
  bool sameDays(LeaveCut o) => sick == o.sick && personal == o.personal;

  /// 「病假 1 天、事假 2 天」；沒請假是空的
  String get days => [if (sick > 0) '病假 ${_day(sick)} 天', if (personal > 0) '事假 ${_day(personal)} 天'].join('、');
  static String _day(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toString();
}

/// 日薪、固定加班費的店：核准的加班照固定時薪（同資料庫 app.payroll_daily_ot）
double _dailyOt(String payType, String otMode, double otRate, double hours) =>
    payType == 'daily' && otMode == 'fixed' ? hours * otRate : 0;

/// 店家自己加了一筆自提的支出（名稱有「自提」或「勞退」）：有的話就不再自動扣（同資料庫 app.payroll_has_self_item）
bool hasSelfPensionItem(Iterable<PayItem> items) =>
    items.any((x) => !x.income && (x.label.contains('自提') || x.label.contains('勞退')));

/// 這個月代扣的勞退自提：手動填的優先；不然整個月的金額照在職天數（同資料庫 app.payroll_pension_due）
double payrollPensionDue(String payType, {double? month, double? override, double? empDays}) {
  if (!insuredPayType(payType)) return 0;
  if (override != null) return override;
  if (month == null) return 0;
  final days = empDays == null || empDays > 30 ? 30 : empDays;
  return roundYuan(month * days / 30).toDouble();
}

/// 時薪、日薪的加班、休息日、國定假日（ops 0283，必修 #7）旁邊固定寫的提醒
const lsaNote = '依勞基法試算，請自行確認';

/// 時薪、日薪的人在「依勞基法」的店：平日加班、休息日出勤、國定假日（含例假）出勤的時數（ops 0283）。
/// 打卡帶入：一天超過 8 小時的部分是平日加班（第 9–10 小時、第 11 小時起）；週一到週日第 6 個上班日當休息日
/// （前 2 小時、第 3–8 小時、第 9 小時起）；國定假日、同一週第 7 個上班日當國定假日加倍（每天最多 8 小時）。
/// 加發的只有「加成」那一部分：上班時數本身已經照時薪、日薪算過一次。
class LsaHours {
  /// 平日加班：第 9–10 小時、第 11 小時起
  final double ot1, ot2;
  /// 休息日：前 2 小時、第 3–8 小時、第 9 小時起
  final double rest1, rest2, rest3;
  /// 國定假日（含例假）出勤時數（每天最多 8 小時；時薪用）
  final double hol;
  /// 國定假日（含例假）出勤天數（日薪用：加發一日工資）
  final double holDays;
  const LsaHours({this.ot1 = 0, this.ot2 = 0, this.rest1 = 0, this.rest2 = 0, this.rest3 = 0, this.hol = 0, this.holDays = 0});

  /// 薪資列上的七格（lsa_ot1…lsa_hol_days）
  factory LsaHours.fromRow(Map<String, dynamic> r) => LsaHours(
        ot1: _num(r['lsa_ot1']),
        ot2: _num(r['lsa_ot2']),
        rest1: _num(r['lsa_rest1']),
        rest2: _num(r['lsa_rest2']),
        rest3: _num(r['lsa_rest3']),
        hol: _num(r['lsa_hol']),
        holDays: _num(r['lsa_hol_days']),
      );

  /// 打卡／班表帶入的分類（lsa_auto、sched_lsa：ot1…hol_days）；沒有＝null
  static LsaHours? fromAuto(dynamic j) {
    if (j is! Map) return null;
    return LsaHours(
      ot1: _num(j['ot1']),
      ot2: _num(j['ot2']),
      rest1: _num(j['rest1']),
      rest2: _num(j['rest2']),
      rest3: _num(j['rest3']),
      hol: _num(j['hol']),
      holDays: _num(j['hol_days']),
    );
  }

  /// 薪資只收 0.5 小時的倍數、整數天（班表 09:00–17:15 會分出 0.25 小時的加班；Codex P2）：
  /// 每一格四捨五入到半小時，跟時數帶入一樣
  LsaHours halfRounded() {
    // 先還原秒數，避免 8 小時 5 分的三段加班合計因浮點誤差略低於 15 分鐘。
    double h(double v) => ((v * 3600).round() / 1800).round() / 2;
    return LsaHours(
        ot1: h(ot1), ot2: h(ot2), rest1: h(rest1), rest2: h(rest2), rest3: h(rest3), hol: h(hol), holDays: holDays.roundToDouble());
  }

  /// 存檔時併進 p_more 的七格
  Map<String, dynamic> toJson() => {
        'lsa_ot1': ot1,
        'lsa_ot2': ot2,
        'lsa_rest1': rest1,
        'lsa_rest2': rest2,
        'lsa_rest3': rest3,
        'lsa_hol': hol,
        'lsa_hol_days': holDays,
      };

  List<double> get _all => [ot1, ot2, rest1, rest2, rest3, hol, holDays];
  bool get isZero => _all.every((v) => v == 0);
  bool sameAs(LsaHours o) {
    final a = _all, b = o._all;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// 這個月加發的金額（還沒四捨五入；同資料庫 app.payroll_lsa_extra）。
  /// 只有「依勞基法」的店、時薪或日薪才有；其他一律 0（小城外、隱城是固定時薪，不受影響）
  /// - 時薪：時薪 ×（0.34×平日第 9–10 小時＋0.67×第 11 小時起＋0.34×休息日前 2 小時＋0.67×第 3–8 小時＋1.67×第 9 小時起＋國定假日時數）
  /// - 日薪：日薪÷8 ×（1.34×平日第 9–10 小時＋1.67×第 11 小時起＋0.34×休息日前 2 小時＋0.67×第 3–8 小時＋2.67×第 9 小時起）＋日薪×國定假日天數
  /// - 月薪（ops 0360）：月薪÷30×國定假日天數
  double extra({required String payType, required double? base, required String otMode}) {
    if (otMode != 'lsa' || base == null) return 0;
    return switch (payType) {
      'hourly' => base * (0.34 * ot1 + 0.67 * ot2 + 0.34 * rest1 + 0.67 * rest2 + 1.67 * rest3 + hol),
      'daily' => base * (1.34 * ot1 + 1.67 * ot2 + 0.34 * rest1 + 0.67 * rest2 + 2.67 * rest3) / 8 + base * holDays,
      'monthly' => base * holDays / 30,
      _ => 0,
    };
  }
}

/// 打卡／班表帶入時，一天被算成什麼：rest 休息日、hol 國定假日、off 同一週第 7 個上班日（例假，比照國定假日）、work 一般上班超過 8 小時
typedef LsaDay = ({DateTime day, double hours, String kind});

List<LsaDay> lsaDaysFrom(dynamic auto) => [
      if (auto is Map)
        for (final d in (auto['days'] as List? ?? const []))
          if (d is Map) (day: _date(d['d']), hours: _num(d['h']), kind: d['k'] as String? ?? 'work'),
    ];

String lsaDayKindLabel(String k) => switch (k) { 'rest' => '休息日', 'hol' => '國定假日', 'off' => '例假（一週第 7 天）', _ => '超過 8 小時' };

/// 國定假日（勞動部公告的勞工放假日，只算當天，不含公務員的補假；同資料庫 app.lsa_holidays，ops 0283）
final lsaHolidays = <DateTime>{
  for (final d in const [
    '2026-01-01', '2026-02-15', '2026-02-16', '2026-02-17', '2026-02-18', '2026-02-19', '2026-02-28', '2026-04-04',
    '2026-04-05', '2026-05-01', '2026-06-19', '2026-09-25', '2026-09-28', '2026-10-10', '2026-10-25', '2026-12-25',
    '2027-01-01', '2027-02-04', '2027-02-05', '2027-02-06', '2027-02-07', '2027-02-08', '2027-02-28', '2027-04-04',
    '2027-04-05', '2027-05-01', '2027-06-09', '2027-09-15', '2027-09-28', '2027-10-10', '2027-10-25', '2027-12-25',
  ])
    DateTime.parse(d),
};

/// 這個月照週休二日＋國定假日是幾天（排班第一步給老闆參考；操作驗收 2026-12-22）。
/// 國定假日剛好在週末的另外補一天，所以直接相加；[holidays] 是 null＝那一年的國定假日還沒放進 App
({int weekends, int? holidays}) monthOffReference(DateTime month) {
  final days = DateTime(month.year, month.month + 1, 0).day;
  final weekends = [
    for (var d = 1; d <= days; d++)
      if (DateTime(month.year, month.month, d).weekday >= DateTime.saturday) d
  ].length;
  final known = lsaHolidays.any((d) => d.year == month.year);
  return (
    weekends: weekends,
    holidays: known ? lsaHolidays.where((d) => d.year == month.year && d.month == month.month).length : null,
  );
}

/// 國定假日的名稱（跟 [lsaHolidays] 同一批日子，照順序）
String lsaHolidayName(DateTime d) => switch ((d.month, d.day)) {
      (1, 1) => '開國紀念日',
      (2, 28) => '和平紀念日',
      (4, 4) => '兒童節',
      (4, 5) => '民族掃墓節',
      (5, 1) => '勞動節',
      (9, 28) => '教師節',
      (10, 10) => '國慶日',
      (10, 25) => '臺灣光復節',
      (12, 25) => '行憲紀念日',
      (6, _) => '端午節',
      (9, _) => '中秋節',
      _ => '春節',
    };

/// 計薪用的一天：班表時數、核准的加班時數、班表有沒有排（ops 0360 payroll_prepare_inputs 的 by_day）
typedef PayDay = ({DateTime day, double hours, double ot, bool sched});

/// 每天的時數 → 這個月的分類（同資料庫 app.payroll_breakdown；示範版、修改畫面試算用）。
/// [src] 要從 [month] 第一天那一週的週一開始給（才知道月初那幾天是一週第幾個上班日）；只算 [month] 裡的日子。
/// [doubled]：照國定假日加倍的日子，其他的當成一般的日子。月薪只數班表上有上班、要加倍的國定假日
({LsaHours hours, List<LsaDay> days}) classifyPayDays(DateTime month, List<PayDay> src,
    {required String payType, required Set<DateTime> doubled}) {
  final sorted = [...src]..sort((a, b) => a.day.compareTo(b.day));
  DateTime? week;
  var n = 0;
  double ot1 = 0, ot2 = 0, r1 = 0, r2 = 0, r3 = 0, h = 0, hd = 0;
  double clamp(double x, double hi) => x < 0 ? 0 : (x > hi ? hi : x);
  final days = <LsaDay>[];
  for (final e in sorted) {
    final d = DateTime(e.day.year, e.day.month, e.day.day);
    final w = DateTime(d.year, d.month, d.day - (d.weekday - 1));
    if (w != week) {
      week = w;
      n = 0;
    }
    n++;
    if (d.year != month.year || d.month != month.month) continue;
    if (payType == 'monthly' && !e.sched) continue;
    final t = e.hours + e.ot;
    final kind = doubled.contains(d)
        ? 'hol'
        : payType == 'monthly'
            ? 'work'
            : (n >= 7 ? 'off' : (n == 6 ? 'rest' : 'work'));
    final holiday = kind == 'hol' || kind == 'off';
    // 平日加班（國定假日、例假超過 8 小時的部分也在這裡）。日薪一天含 8 小時，核准的加班整筆另外算
    final over = switch (payType) {
      'monthly' => 0.0,
      'daily' when !e.sched => holiday ? clamp(e.ot - 8, double.infinity) : e.ot,
      _ when kind == 'rest' => 0.0,
      'daily' => clamp(e.hours - 8, double.infinity) + e.ot,
      _ => clamp(t - 8, double.infinity),
    };
    ot1 += clamp(over, 2);
    ot2 += clamp(over - 2, double.infinity);
    if (kind == 'rest' && (payType != 'daily' || e.sched)) {
      r1 += clamp(t, 2);
      r2 += clamp(t - 2, 6);
      r3 += clamp(t - 8, double.infinity);
    }
    if (holiday) {
      if (payType != 'monthly') h += clamp(t, 8);
      hd += 1;
    }
    if (kind != 'work' || over > 0) days.add((day: d, hours: t, kind: kind));
  }
  return (hours: LsaHours(ot1: ot1, ot2: ot2, rest1: r1, rest2: r2, rest3: r3, hol: h, holDays: hd), days: days);
}

/// 只有每天時數（時薪）的簡單版：國定假日全部加倍
({LsaHours hours, List<LsaDay> days}) lsaBreakdown(DateTime month, Map<DateTime, double> byDay, {Set<DateTime>? holidays}) =>
    classifyPayDays(month, [for (final e in byDay.entries) (day: e.key, hours: e.value, ot: 0, sched: true)],
        payType: 'hourly', doubled: holidays ?? lsaHolidays);

/// 國定假日上班怎麼算（ops 0360）：double 加倍發、none 不加發、move 調到別天（那天又上班就換那天加倍）
String holidayChoiceLabel(String c) => switch (c) { 'double' => '加倍發', 'move' => '調到別天', _ => '不加發' };

/// 這個月有上班的國定假日，或從別天調過來又上班的那一天（lsa_auto 的 hols）
class HolidayPay {
  final DateTime day;
  final String name;
  final double hours;
  /// double／none／move
  final String choice;
  /// 調到哪一天（只有 move）
  final DateTime? moveTo;
  /// 這一天是從哪個國定假日調來的（有值＝這一列只顯示，要改到原本那天改）
  final DateTime? from;
  const HolidayPay({required this.day, required this.name, this.hours = 0, required this.choice, this.moveTo, this.from});

  static List<HolidayPay> listFrom(dynamic auto) => [
        if (auto is Map)
          for (final x in (auto['hols'] as List? ?? const []))
            if (x is Map)
              HolidayPay(
                  day: _date(x['d']),
                  name: x['n'] as String? ?? '國定假日',
                  hours: _num(x['h']),
                  choice: x['c'] as String? ?? 'double',
                  moveTo: x['to'] == null ? null : _date(x['to']),
                  from: x['from'] == null ? null : _date(x['from'])),
      ];

  HolidayPay choose(String c, [DateTime? to]) =>
      HolidayPay(day: day, name: name, hours: hours, choice: c, moveTo: c == 'move' ? to : null, from: from);
  bool sameChoice(HolidayPay o) => choice == o.choice && moveTo == o.moveTo;

  static String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  Map<String, dynamic> toJson() => {'d': _iso(day), 'c': choice, if (moveTo != null) 'to': _iso(moveTo!)};
}

/// 照這些選擇，這個月哪幾天加倍（給 [classifyPayDays]）。
/// 從這個月的國定假日調來的，照現在選的算；從別的月份調來的照原本的
Set<DateTime> doubledDays(DateTime month, Iterable<HolidayPay> list) => {
      for (final h in list)
        if (h.from == null) ...[
          if (h.choice == 'double') h.day,
          if (h.choice == 'move' && h.moveTo != null) h.moveTo!,
        ] else if (h.from!.year != month.year || h.from!.month != month.month)
          h.day,
    };

/// 薪資草稿存著的每天時數（lsa_auto 的 src）
List<PayDay> payDaysFrom(dynamic auto) => [
      if (auto is Map)
        for (final x in (auto['src'] as List? ?? const []))
          if (x is Map) (day: _date(x['d']), hours: _num(x['h']), ot: _num(x['o']), sched: x['s'] as bool? ?? true),
    ];

/// 存檔時要改的在職天數、勞退自提、國定假日怎麼算（ops 0360）；沒設的不動
class PayrollAdjust {
  /// 要不要存在職天數；[empDays]＝null 是改回自動算的
  final bool setEmpDays;
  final double? empDays;
  final bool setPension;
  final double? pension;
  /// 只放改過的那幾天
  final List<HolidayPay> holidays;
  /// 請假扣薪（ops 0367）；[leaveCut]＝null 是改回自動算的
  final bool setLeaveCut;
  final double? leaveCut;
  const PayrollAdjust(
      {this.setEmpDays = false, this.empDays, this.setPension = false, this.pension, this.holidays = const [],
      this.setLeaveCut = false, this.leaveCut});
  bool get isEmpty => !setEmpDays && !setPension && holidays.isEmpty && !setLeaveCut;
  Map<String, dynamic> toJson() => {
        if (setEmpDays) 'emp_days': empDays,
        if (setPension) 'pension_self': pension,
        if (setLeaveCut) 'leave_cut': leaveCut,
        if (holidays.isNotEmpty) 'holidays': [for (final h in holidays) h.toJson()],
      };
}

/// 已分好工作日、休息日和假日的明細。同 0283 的七格合計，不重新判定日期。
LsaHours _classifiedHours(Iterable<LsaDay> days) {
  double ot1 = 0, ot2 = 0, r1 = 0, r2 = 0, r3 = 0, h = 0, hd = 0;
  double clamp(double x, double hi) => x < 0 ? 0 : (x > hi ? hi : x);
  for (final day in days) {
    final v = day.hours, kind = day.kind;
    if (kind == 'rest') {
      r1 += clamp(v, 2);
      r2 += clamp(v - 2, 6);
      r3 += clamp(v - 8, double.infinity);
    } else {
      ot1 += clamp(v - 8, 2);
      ot2 += clamp(v - 10, double.infinity);
    }
    if (kind == 'hol' || kind == 'off') {
      h += clamp(v, 8);
      hd += 1;
    }
  }
  return LsaHours(ot1: ot1, ot2: ot2, rest1: r1, rest2: r2, rest3: r3, hol: h, holDays: hd);
}

/// 0283 的班表預估每天先捨到 0.01 小時，0331 帶入則先按月合計。
/// 0075、0127 的班表精度為分鐘，單日誤差最多 0.3 分鐘，可還原為整分鐘。
/// 只讀 sched_lsa；打卡、已儲存的 lsa_auto 和預估卡金額維持原值。
LsaHours? _scheduleLsa(dynamic raw) {
  if (raw is! Map) return null;
  const fields = ['ot1', 'ot2', 'rest1', 'rest2', 'rest3', 'hol', 'hol_days'];
  for (final key in fields) {
    final value = raw[key];
    if (value != null && (value is! num || !value.isFinite)) return null;
  }
  final original = LsaHours.fromAuto(raw)!;
  final days = raw['days'];
  if (days is! List || days.isEmpty || days.length > 31 || fields.any((k) => raw[k] == null)) return original;
  const kinds = {'work', 'rest', 'hol', 'off'};
  final seen = <String>{};
  final reported = <LsaDay>[], restored = <LsaDay>[];
  for (final item in days) {
    if (item is! Map) return original;
    final date = item['d'], kind = item['k'], h = item['h'];
    if (date is! String || date.length != 10 || kind is! String || !kinds.contains(kind) ||
        h is! num || !h.isFinite || h < 0 || h > 24 || (kind == 'work' && h <= 8)) {
      return original;
    }
    final day = DateTime.tryParse(date);
    if (day == null || !day.toIso8601String().startsWith('${date}T') || !seen.add(date)) return original;
    if (date.substring(0, 7) != seen.first.substring(0, 7)) return original;
    final hours = (h * 60).round() / 60;
    if ((hours * 100).round() / 100 != h) return original;
    reported.add((day: day, hours: h.toDouble(), kind: kind));
    restored.add((day: day, hours: hours, kind: kind));
  }
  final summary = _classifiedHours(reported)._all, expected = original._all;
  for (var i = 0; i < summary.length; i++) {
    if ((summary[i] - expected[i]).abs() > 1e-9) return original;
  }
  return _classifiedHours(restored);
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

  /// 之前先給他的薪水（預支、借支；ops 0369）：從實發扣回來，但這筆薪水早就付了，人事成本照算
  final bool advance;
  const PayItem({required this.income, required this.label, required this.amount, this.advance = false});
  factory PayItem.fromJson(Map<String, dynamic> j) => PayItem(
      income: j['side'] == 'income', label: j['label'] as String? ?? '', amount: _num(j['amount']), advance: j['side'] == 'advance');
  Map<String, dynamic> toJson() =>
      {'side': income ? 'income' : (advance ? 'advance' : 'deduction'), 'label': label, 'amount': amount};

  /// 看名稱像不像先給的薪水：是的話先替店家勾好，不是再關掉
  static bool looksAdvance(String label) => RegExp('預支|借支|預借|先領|先拿|先支').hasMatch(label);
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

  /// 這個月扣回來的預支薪水
  double get advances => items.where((i) => i.advance).fold(0.0, (a, i) => a + i.amount);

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
  /// 以這筆草稿建立／更新時的來源為準。舊版資料、舊月份不能誤標為班表。
  final bool scheduleBased;
  String get autoSource => scheduleBased ? '班表' : '打卡';
  final double? autoDays;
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
  /// 人事成本（ops 0208，第四份報告 Q03）：實際入帳＋代扣（勞保、健保、眷屬、所得稅、舊的合併勞健保欄）＋扣回的預支（0369）；
  /// 扣項、其他自訂支出照舊不算成本。同資料庫 app.payroll_cost
  double? get laborCost => gross == null
      ? null
      : roundYuan(gross! +
              (insuredPayType(payType) ? insurance : 0) +
              extras.laborIns +
              extras.healthIns +
              extras.dependentsIns +
              extras.incomeTax +
              extras.advances +
              pensionSelf)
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
  /// 資料庫給的原字串（網頁的 DateTime 只到毫秒，比對版本要用原字串；GPT CR-HR-03）
  final String? updatedAtRaw;
  /// 核准的加班帶入（ops 0127；月薪制、開了打卡的店）：null＝沒有帶入
  final double? autoOtHours, autoOtHours2;
  /// 店長手動改過加班時數（跟核准帶入的不一樣），之後不會被蓋掉
  final bool otManual;
  /// 時薪、日薪在「依勞基法」的店：平日加班、休息日、國定假日時數（ops 0283）
  final LsaHours lsa;
  /// 自動帶入的分類（舊月份可能是打卡）
  final LsaHours? lsaAuto;
  /// 自動帶入時哪幾天被算成休息日、國定假日、超過 8 小時
  final List<LsaDay> lsaDays;
  /// 店長手動改過（跟自動帶入的不一樣），重新帶入不會蓋掉
  final bool lsaManual;
  /// 月薪這個月在職幾天（到職日到最後工作日的日曆天；做滿整個月＝null，ops 0360）
  final double? empDays;
  /// 手動改的在職天數（null＝用 [empDays]）
  final double? empDaysOverride;
  /// 實際用來算的在職天數（null＝整個月）
  double? get employedDays => empDaysOverride ?? empDays;
  /// 勞退自提，做滿整個月的金額（提繳級距×自提率；沒有自提＝null）
  final double? pensionMonth;
  final double? pensionOverride;
  /// 這個月代扣的勞退自提
  double get pensionSelf => payrollPensionDue(payType, month: pensionMonth, override: pensionOverride, empDays: employedDays);
  /// 有上班的國定假日怎麼算（依勞基法的店才有）
  final List<HolidayPay> holidays;
  /// 這筆草稿帶入時每天的時數：改國定假日怎麼算的時候用同一份重新分類
  final List<PayDay> payDays;
  /// 病假、事假和扣多少（ops 0367）
  final LeaveCut leave;
  /// 自動帶入的時數裡，有幾小時是特休（時薪，ops 0369）
  final double leaveHours;
  /// 時薪、日薪：算進來的核准加班時數
  double get approvedOt => payType == 'monthly' ? 0 : autoOtHours ?? 0;
  /// 這個人會算勞基法的加班、休息日、國定假日（依勞基法的店、時薪或日薪）
  bool get lsaApplies => otMode == 'lsa' && (payType == 'hourly' || payType == 'daily');
  const PayrollRow({
    required this.personId,
    required this.name,
    this.kind = 'full',
    this.status = 'draft',
    required this.payType,
    this.baseAmount,
    this.scheduleBased = false,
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
    this.updatedAtRaw,
    this.autoOtHours,
    this.autoOtHours2,
    this.otManual = false,
    this.lsa = const LsaHours(),
    this.lsaAuto,
    this.lsaDays = const [],
    this.lsaManual = false,
    this.empDays,
    this.empDaysOverride,
    this.pensionMonth,
    this.pensionOverride,
    this.holidays = const [],
    this.payDays = const [],
    this.leave = const LeaveCut(),
    this.leaveHours = 0,
  }) : slipName = slipName ?? name;
  factory PayrollRow.fromRow(Map<String, dynamic> r) => PayrollRow(
        personId: r['person_id'] as String,
        name: labelOfPerson(r['person_id'], r['name'] as String? ?? ''),
        kind: r['kind'] as String? ?? 'full',
        status: r['status'] as String? ?? 'draft',
        payType: r['pay_type'] as String? ?? 'hourly',
        baseAmount: _numOrNull(r['base_amount']),
        scheduleBased: r['schedule_based'] == true,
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
        updatedAtRaw: r['updated_at'] as String?,
        autoOtHours: _numOrNull(r['auto_ot_hours']),
        autoOtHours2: _numOrNull(r['auto_ot_hours2']),
        otManual: r['ot_manual'] as bool? ?? false,
        lsa: LsaHours.fromRow(r),
        lsaAuto: LsaHours.fromAuto(r['lsa_auto']),
        lsaDays: lsaDaysFrom(r['lsa_auto']),
        lsaManual: r['lsa_manual'] as bool? ?? false,
        empDays: _numOrNull(r['emp_days']),
        empDaysOverride: _numOrNull(r['emp_days_override']),
        pensionMonth: _numOrNull(r['pension_month']),
        pensionOverride: _numOrNull(r['pension_self_override']),
        holidays: HolidayPay.listFrom(r['lsa_auto']),
        payDays: payDaysFrom(r['lsa_auto']),
        leave: LeaveCut.fromRow(r),
        leaveHours: _num(r['leave_hours']),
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
        // 資料庫還沒建立這個月時回 'none'（ops 0208／0216），App 一律當 null（CR-HR-04：原本只是打開薪資頁就自動建草稿）
        status: switch (r['status']) { final String s when s != 'none' => s, _ => null },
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
  /// 國定假日上班：double 加倍發、none 不加發（ops 0360；依勞基法的店才有作用）
  final String holMonthly, holHourly;
  const PayrollSettings(
      {this.otMode = 'fixed', this.otRate = 200, this.companyName, this.holMonthly = 'double', this.holHourly = 'double'});
  factory PayrollSettings.fromRow(Map<String, dynamic> r) => PayrollSettings(
      otMode: r['ot_mode'] as String? ?? 'fixed',
      otRate: _numOrNull(r['ot_rate']) ?? 200,
      companyName: r['company_name'] as String?,
      holMonthly: r['hol_monthly'] as String? ?? 'double',
      holHourly: r['hol_hourly'] as String? ?? 'double');
  /// 「加倍發」，或分開選的「月薪不加、時薪日薪加倍」（手機上一行放得下）
  String get holidayLabel => holMonthly == holHourly
      ? (holMonthly == 'double' ? '加倍發' : '不加發')
      : '月薪${holMonthly == 'double' ? '加倍' : '不加'}、時薪日薪${holHourly == 'double' ? '加倍' : '不加'}';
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
  /// 時薪、日薪的平日加班、休息日、國定假日時數（ops 0283；只有依勞基法的店才會有）
  final LsaHours lsa;
  /// 月薪沒做滿的在職天數（整個月＝null）、代扣的勞退自提、加發的是哪幾天國定假日（ops 0360）
  final double? empDays;
  final double pensionSelf;
  final List<HolidayPay> holidays;
  /// 病假、事假和扣多少（ops 0367）
  final LeaveCut leave;
  /// 時數裡有幾小時是特休（時薪，ops 0369；手動改過時數就不寫，分不出來）
  final double leaveHours;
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
    this.lsa = const LsaHours(),
    this.empDays,
    this.pensionSelf = 0,
    this.holidays = const [],
    this.leave = const LeaveCut(),
    this.leaveHours = 0,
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
        lsa: LsaHours.fromRow(r),
        empDays: _numOrNull(r['emp_days']),
        pensionSelf: _num(r['pension_self']),
        holidays: [
          for (final x in (r['holidays'] as List? ?? const []))
            HolidayPay(day: _date((x as Map)['d']), name: x['n'] as String? ?? '國定假日', choice: 'double')
        ],
        leave: LeaveCut.fromRow(r),
        leaveHours: _num(r['leave_hours']),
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
        lsa: r.lsa,
        empDays: r.employedDays,
        pensionSelf: r.pensionSelf,
        holidays: r.lsaManual ? const [] : [for (final h in r.holidays) if (h.choice == 'double') h],
        leave: r.leave,
        leaveHours: r.hoursEdited ? 0 : r.leaveHours,
        companyName: companyName,
        note: r.note,
        gross: r.gross,
        published: r.published,
      );

  /// 薪資單抬頭：公司登記全名；還沒設就用店名
  String get title => (companyName == null || companyName!.trim().isEmpty) ? storeName : companyName!.trim();

  /// 加班費（月薪制；日薪在固定加班費的店，核准的加班照固定時薪，ops 0360）
  int otPay() => payType == 'daily' && baseAmount != null
      ? roundYuan(_dailyOt(payType, otMode, otRate, otHours))
      : payType != 'monthly' || baseAmount == null
      ? 0
      : roundYuan(otMode == 'lsa' ? baseAmount! / 240 * (1.34 * otHours + 1.67 * otHours2) : (otHours + otHours2) * otRate);

  static String _n(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toString();
  static double _r(double v) => roundYuan(v).toDouble();

  /// 時薪、日薪的勞基法加成（ops 0283）：平日加班、休息日出勤、國定假日加倍，各一行；有時數才列。
  /// 上班時數本身已經算在「時薪」「日薪」那一行，這裡只列加發的部分
  List<SlipLine> lsaLines() {
    final b = baseAmount;
    if (otMode != 'lsa' || b == null) return const [];
    // 知道是哪幾天就寫日期（手動改過天數、時數的不寫）。時薪、日薪一週第 7 天的例假也算在這一行
    final days = [
      for (final h in holidays) '${h.day.month}/${h.day.day} ${h.name}',
      if (holidays.isNotEmpty && payType != 'monthly' && lsa.holDays > holidays.length) '一週第 7 天的例假',
    ].join('、');
    if (payType == 'monthly') {
      return [
        if (lsa.holDays > 0)
          (
            label: '國定假日加倍',
            detail: '${_n(b)}÷30 × ${_n(lsa.holDays)} 天${days.isEmpty ? '' : '（$days）'}',
            amount: _r(b * lsa.holDays / 30)
          ),
      ];
    }
    if (payType != 'hourly' && payType != 'daily') return const [];
    final daily = payType == 'daily';
    final unit = daily ? '${_n(b)}÷8' : _n(b);
    final per = daily ? b / 8 : b;
    final ot = daily ? [(1.34, lsa.ot1), (1.67, lsa.ot2)] : [(0.34, lsa.ot1), (0.67, lsa.ot2)];
    final rest = [(0.34, lsa.rest1), (0.67, lsa.rest2), (daily ? 2.67 : 1.67, lsa.rest3)];
    double sum(List<(double, double)> t) => t.fold(0.0, (a, e) => a + e.$1 * e.$2);
    String terms(List<(double, double)> t) => [for (final e in t) if (e.$2 > 0) '${_n(e.$1)}×${_n(e.$2)}'].join('＋');
    final hol = daily ? lsa.holDays : lsa.hol;
    return [
      if (sum(ot) > 0) (label: '平日加班', detail: '$unit ×（${terms(ot)} 小時）', amount: _r(per * sum(ot))),
      if (sum(rest) > 0) (label: '休息日出勤', detail: '$unit ×（${terms(rest)} 小時）', amount: _r(per * sum(rest))),
      if (hol > 0)
        (label: '國定假日加倍', detail: '${_n(b)} × ${_n(hol)} ${daily ? '天' : '小時'}${days.isEmpty ? '' : '（$days）'}', amount: _r(b * hol)),
    ];
  }

  /// 收入那一欄（不含進位調整）：本薪、加班費、全勤獎金、獎金、自訂收入。有金額才列；金額都是正的、四捨五入到元
  List<SlipLine> _incomeItems() {
    final b = baseAmount ?? 0;
    return [
      switch (payType) {
        'daily' => (label: '日薪', detail: '${_n(b)} × ${_n(days ?? 0)} 天', amount: _r(b * (days ?? 0))),
        'hourly' => (
            label: '時薪',
            detail: '${_n(b)} × ${_n(hours ?? 0)} 小時${leaveHours > 0 ? '（含特休 ${_n(leaveHours)} 小時）' : ''}',
            amount: _r(b * (hours ?? 0))
          ),
        _ when payrollPartCut(payType, b, empDays) > 0 =>
          (label: '底薪', detail: '${_n(b)}÷30 × 在職 ${_n(empDays!)} 天', amount: _r(b * empDays! / 30)),
        _ => (label: '底薪', detail: '', amount: _r(b)),
      },
      if (payType == 'daily' && otPay() > 0)
        (label: '加班費', detail: '${_n(otHours)} 小時 × ${_n(otRate)}', amount: otPay().toDouble()),
      if (payType == 'monthly' && otHours + otHours2 > 0)
        (
          label: '加班費',
          detail: otMode == 'lsa'
              ? '依勞基法：${_n(b)}÷240 ×（1.34×${_n(otHours)}${otHours2 > 0 ? '＋1.67×${_n(otHours2)}' : ''} 小時）'
              : '${_n(otHours + otHours2)} 小時 × ${_n(otRate)}',
          amount: otPay().toDouble()
        ),
      ...lsaLines(),
      if (extras.attendanceBonus != 0) (label: '全勤獎金', detail: '', amount: _r(extras.attendanceBonus)),
      if (bonus != 0) (label: '獎金', detail: '', amount: _r(bonus)),
      for (final i in extras.items)
        if (i.income) (label: i.label, detail: '', amount: _r(i.amount)),
    ];
  }

  /// 請假扣薪怎麼算的：自動算的寫出算式，手動改過、扣到底薪為止的只寫天數
  String get _leaveDetail {
    final b = baseAmount ?? 0, n = leave.personal + leave.sick / 2;
    if (leave.amount != roundYuan(b * n / 30)) return leave.days;
    return '${_n(b)}÷30 × ${_n(n)} 天（${[
      if (leave.personal > 0) '事假 ${_n(leave.personal)} 天',
      if (leave.sick > 0) '病假 ${_n(leave.sick)} 天算一半',
    ].join('、')}）';
  }

  /// 支出那一欄：請假扣薪、勞保、健保、眷屬健保、所得稅、（舊的）勞健保自付額、扣項、自訂支出。有金額才列；金額都是正的
  List<SlipLine> deductionLines() => [
        if (leave.amount != 0) (label: '請假扣薪', detail: _leaveDetail, amount: _r(leave.amount)),
        // 老闆 2026-11-18：勞保、健保、眷屬健保前面加「代扣」
        if (extras.laborIns != 0) (label: '代扣勞保費', detail: '', amount: _r(extras.laborIns)),
        if (extras.healthIns != 0) (label: '代扣健保費', detail: '', amount: _r(extras.healthIns)),
        if (extras.dependentsIns != 0) (label: '代扣眷屬健保費', detail: '', amount: _r(extras.dependentsIns)),
        if (pensionSelf != 0) (label: '代扣勞退自提', detail: '', amount: _r(pensionSelf)),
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
  /// 依勞基法的店、時薪或日薪：照班表分出來的平日加班、休息日、國定假日（ops 0283；照薪資草稿算時是 null）
  final LsaHours? schedLsa;
  /// 班表上班天數＋特休天數（日薪照班表帶入用，不管預估照草稿還是班表；ops 0299，資料庫還沒有＝null）
  final double? schedPaidDays;
  /// 算進預估的勞基法加成（平日加班、休息日、國定假日；沒有＝null 或 0）
  final double? lsaExtra;
  /// 班表上的病假、事假，和預估裡扣掉多少（ops 0367；發布了照薪資列）
  final LeaveCut leave;
  /// 時薪的特休算了幾小時（ops 0369；資料庫還沒更新、看不到薪資＝null）
  final double? leaveHours;
  /// 班表劃了特休、卻還沒填「特休一天給幾小時」的時薪人員：這幾天沒算錢
  bool get leaveUnpaid =>
      !published && payType == 'hourly' && leaveHours == 0 && basis != 'none' && basis != 'exempt' && (schedPaidDays ?? 0) > schedDays;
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
    this.schedLsa,
    this.schedPaidDays,
    this.lsaExtra,
    this.leave = const LeaveCut(),
    this.leaveHours,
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
        schedLsa: _scheduleLsa(r['sched_lsa']),
        schedPaidDays: _numOrNull(r['sched_paid_days']),
        lsaExtra: _numOrNull(r['lsa_extra']),
        leave: LeaveCut.fromRow(r),
        leaveHours: _numOrNull(r['leave_hours']),
      );

  /// 一行說明怎麼算的，例如「時薪 200 × 29.5 小時（班表）」
  String get howLabel {
    String n(num v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
    String g(num v) => v.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    final r = rate == null ? '' : ' ${g(rate!)}';
    final src = basis == 'payroll' ? '薪資草稿' : '班表';
    // 依勞基法的加成（ops 0283）：只有時薪、日薪，而且有金額才寫
    final lsa = (lsaExtra ?? 0) <= 0
        ? ''
        : payType == 'monthly' ? '＋國定假日 ${g(lsaExtra!)}' : '＋加班、假日加成 ${g(lsaExtra!)}';
    return switch (payType) {
      _ when basis == 'none' => '沒有薪資資料',
      _ when basis == 'exempt' => '不計薪',
      // ops 0360：沒做滿的月份才有天數
      'monthly' => '月薪$r${days == null || days! >= 30 ? '' : '，在職 ${n(days!)} 天'}${leave.amount > 0 ? '，請假扣 ${g(leave.amount)}' : ''}$lsa',
      'daily' => '日薪$r × ${n(days ?? 0)} 天$lsa（$src）',
      'hourly' => '時薪$r × ${n(hours ?? 0)} 小時$lsa（$src${(leaveHours ?? 0) > 0 ? '，含特休 ${n(leaveHours!)} 小時' : ''}）',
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
  /// 沒發布、一個算得到薪水的人都沒有（店長看不到自己的那一列不算「沒有人」）
  bool get nobody => !published && !hasHidden && counted.isEmpty;
  /// 預估不完整的提醒（沒有薪資資料的人、沒設時間的班）；沒有＝null
  String? get incompleteNote {
    final parts = [
      if (missingNames.isNotEmpty) '${missingNames.join('、')} 沒有薪資資料，算 0 元',
      // 只寫人數：這段也會寫進損益表 Excel，名字留在薪資頁
      if (exemptScheduled.isNotEmpty) '${exemptScheduled.length} 人標了不計薪但有排班，沒算進來',
      if (untimed > 0) '$untimed 班沒設時間，沒算進時數',
      if (leaveUnpaid.isNotEmpty) '${leaveUnpaid.length} 人領時薪、劃了特休，還沒填特休一天給幾小時，沒算錢',
    ];
    return parts.isEmpty ? null : parts.join('；');
  }
  /// 領時薪、劃了特休，還沒填一天給幾小時的人（ops 0369，D-23）
  List<PayrollEstimateRow> get leaveUnpaid => [for (final r in rows) if (!r.hidden && r.leaveUnpaid) r];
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
  /// 依勞基法的店：照班表分出來的平日加班、休息日、國定假日（CR-HR-01：原本只帶時數、天數，加給漏掉）
  final LsaHours? lsa;
  const ScheduleFill(this.value, {this.exact, this.untimed = 0, this.lsa});
}

/// 這個人可不可以帶入班表排的天數／時數；不行回 null。
///   * 月薪不用；有自動帶入值（[auto]）的用該值，不提供（老闆 12/5 兩家店也開）
///   * 日薪：班表上班天數；時薪：班表時數四捨五入到 0.5 小時（薪資時數只收 0.5 的倍數）
///   * 班表上沒排、或排的班都沒設時間（算不出時數）：不提供
/// [sched]：薪資預估裡這個人那一列（sched_days／sched_hours 一律照班表算）
ScheduleFill? scheduleFill({required String payType, double? auto, PayrollEstimateRow? sched}) {
  if (auto != null || sched == null) return null;
  if (payType == 'daily') {
    // 特休照算一天（掌櫃功能測試 #4，ops 0220）：薪資預估照班表算的天數含特休；資料庫還沒更新時跟上班天數一樣
    // CR-HR-02：月份過完、已經有草稿以後，預估改照草稿（basis＝payroll），days 就不是班表的了；
    // 一律用資料庫另外給的「班表上班＋特休」天數（ops 0299 sched_paid_days），沒有才退回舊算法
    final d = sched.schedPaidDays ??
        (sched.basis == 'schedule' && sched.days != null ? sched.days! : sched.schedDays.toDouble());
    return d > 0 ? ScheduleFill(d, lsa: sched.schedLsa?.halfRounded()) : null;
  }
  if (payType != 'hourly') return null;
  final v = (sched.schedHours * 2).round() / 2;
  if (v <= 0) return null;
  return ScheduleFill(v,
      exact: (v - sched.schedHours).abs() < 1e-9 ? null : sched.schedHours, untimed: sched.untimed, lsa: sched.schedLsa?.halfRounded());
}

bool _lsaEq(LsaHours a, LsaHours b) =>
    a.ot1 == b.ot1 && a.ot2 == b.ot2 && a.rest1 == b.rest1 && a.rest2 == b.rest2 &&
    a.rest3 == b.rest3 && a.hol == b.hol && a.holDays == b.holDays;

/// 沒有打卡基準時，舊草稿的 lsa_manual 可能一直是 false，不能用班表取代已填的加給。
bool keepScheduleExtras(PayrollRow row) =>
    row.lsaManual || (row.lsaAuto == null && !row.lsa.isZero);

/// 時薪、日薪，還是草稿、可以改、沒有打卡帶入值，**還沒手動改過時數／天數**，班表算得出來而且跟現在的不一樣的人。
/// 手動改過的不列（老闆自己決定的數字不蓋掉）
List<({PayrollRow row, ScheduleFill fill})> batchScheduleFills(List<PayrollRow> rows, PayrollEstimate? est) {
  final sched = {for (final s in est?.rows ?? const <PayrollEstimateRow>[]) s.personId: s};
  final out = <({PayrollRow row, ScheduleFill fill})>[];
  for (final r in rows) {
    if (r.status != 'draft' || !r.editable || r.hidden || r.exempt || r.missingRate) continue;
    final daily = r.payType == 'daily';
    if (daily ? r.daysOverride != null : r.hoursOverride != null) continue;
    final f = scheduleFill(payType: r.payType, auto: daily ? r.autoDays : r.autoHours, sched: sched[r.personId]);
    if (f == null) continue;
    final now = (daily ? r.days : r.hours) ?? 0;
    // CR-HR-01：時數一樣但加給跟班表不一樣（沒手動改過）也要帶
    final lsaDiff = r.lsaApplies && !keepScheduleExtras(r) && f.lsa != null && !_lsaEq(f.lsa!, r.lsa);
    if ((now - f.value).abs() < 1e-9 && !lsaDiff) continue;
    out.add((row: r, fill: f));
  }
  return out;
}

/// 發布薪資前要提醒的事（實測 12/9：12/9 就能發布 12 月薪資；兼職 0 小時、$0，班表有 108 小時也沒提醒）。
/// 只提醒、不擋：月份還沒過完；時薪、日薪的人帶入的時數或天數是 0，但班表上有班；
/// 這個月還有補登、加班沒核准（ops 0367；[amendments]、[overtime] 各幾筆）。
List<String> payrollPublishWarnings(DateTime month, DateTime today, List<PayrollRow> rows, PayrollEstimate? est,
    {int amendments = 0, int overtime = 0}) {
  final out = <String>[];
  if (amendments + overtime > 0) {
    out.add('${month.month} 月還有${[if (amendments > 0) '補登 $amendments 筆', if (overtime > 0) '加班 $overtime 筆'].join('、')}等你核准'
        '${overtime > 0 ? '。發布以後才核准的加班，不會算進這個月' : ''}');
  }
  if (today.year < month.year || (today.year == month.year && today.month <= month.month)) {
    out.add('${month.month} 月還沒過完（今天 ${today.month}/${today.day}），發布後再改班表，薪資不會跟著變');
  }
  // 只在最後確認提醒人數，不在薪資頁或對話框逐人列出差異。
  final count = payrollScheduleGaps(rows, est).length;
  if (count > 0) out.add('有 $count 人排了班，計薪時數或天數仍是 0。請確認後再發布。');
  final minus = payrollNegative(rows);
  if (minus.isNotEmpty) {
    out.add('${payrollNegativeNames(minus)} 的實發是負的（扣的比領的多），待匯款不會列。沒上班的月份，請先把保費清成 0 或設為不計薪');
  }
  final unpaid = est?.leaveUnpaid ?? const <PayrollEstimateRow>[];
  if (unpaid.isNotEmpty) {
    out.add('${[for (final r in unpaid) fullNameOfPerson(r.personId, r.name)].join('、')} 劃了特休，還沒填特休一天給幾小時，這幾天沒算錢。'
        '到 員工 → 點他 → 電話、薪資、身分資料 填');
  }
  return out;
}

/// 實發是負的人：這個月沒上班（或上得很少）、保費照扣（第三份報告 2026-12-30：薪資頁合計少了 449，跟待匯款對不起來）
List<PayrollRow> payrollNegative(List<PayrollRow> rows) => [for (final r in rows) if (!r.hidden && !r.exempt && (r.gross ?? 0) < 0) r];
String payrollNegativeNames(List<PayrollRow> minus) =>
    [for (final r in minus) '${r.name} −\$${NumberFormat('#,##0').format((r.gross ?? 0).abs().round())}'].join('、');

/// 班表有排、薪資草稿卻是 0 的時薪／日薪人員（GPT63D-04：預估照班表 1,250、草稿 0 元，畫面沒說差在哪、怎麼補）。
/// 僅供發布前統計。
List<String> payrollScheduleGaps(List<PayrollRow> rows, PayrollEstimate? est) {
  String n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
  final out = <String>[];
  final sched = {for (final s in est?.rows ?? const <PayrollEstimateRow>[]) s.personId: s};
  for (final r in rows) {
    if (r.exempt || r.hidden || r.missingRate) continue;
    final s = sched[r.personId];
    if (s == null) continue;
    if (r.payType == 'hourly' && (r.hours ?? 0) == 0 && s.schedHours > 0) {
      out.add('${r.slipName}：0 小時（班表有 ${n(s.schedHours)} 小時）');
    } else if (r.payType == 'daily' && (r.days ?? 0) == 0 && (s.schedPaidDays ?? s.schedDays) > 0) {
      out.add('${r.slipName}：0 天（班表有 ${s.schedPaidDays ?? s.schedDays} 天）');
    }
  }
  return out;
}

/// 薪資草稿自動重新帶入的鑰匙（同一個鑰匙這次打開 App 只自動帶一次）。
/// 帶上預估裡「有薪率的人」：缺薪資的人之後補上時薪，鑰匙就變了，會再自動帶一次（GPT63U #03）；
/// 真的沒設薪資的人，鑰匙不變，不會一直重帶。
String payrollAutoPrepareKey(String store, DateTime month, PayrollEstimate? est) {
  final rated = [
    for (final r in est?.rows ?? const <PayrollEstimateRow>[])
      if (!r.hidden && r.basis != 'none') r.personId
  ]..sort();
  return '$store-${month.year}-${month.month}-${rated.join(',')}';
}
