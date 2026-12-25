import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../config.dart';
import '../data/insurance.dart';
import '../data/member_perms.dart' show revenueMoneyVisible;
import '../data/min_wage.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/payroll_insurance_save.dart';
import '../data/payroll_review.dart';
import '../data/staff_order.dart';
import '../data/store_features.dart';
import '../theme.dart';
import '../widgets/stale_dialog.dart';
import '../widgets/number_field.dart';
import '../widgets/common.dart';
import '../widgets/unsaved_guard.dart';
import 'attendance_manage_screen.dart' show StaffEditScreen, canEditStaffRate;
import 'attendance_check_screen.dart' show editShiftMarkTimes;
import 'payroll_settings_screen.dart';
import 'payables_screen.dart';
import 'staff_leave_todo.dart' show askLeaveDayHours;
import '../services/payroll_export.dart' as px;
import '../services/pl_export.dart' as pl;
import '../widgets/month_lock_bar.dart';

/// 薪資（老闆、店長；ops 0110）：每月帶入薪率與班表時數 → 逐人填獎金、勞健保、加班 → 發布給員工看薪資單。
/// 店長看不到、改不到自己的那一列，月報也不給總計（避免反推）。發布後不能改，老闆寫原因才能重新開啟。
/// 薪資頁一打開看哪個月：上個月（月初做上個月的薪資）
DateTime payrollDefaultMonth(DateTime today) => DateTime(today.year, today.month - 1, 1);

/// 班表頁打卡卡片的薪資按鈕：跟著班表正在看的月份，看 12 月班表就是 12 月薪資、打開也是 12 月
/// （實測 1210 #20，老闆 2026-12-11 改的；原本 12/7 決定寫上個月）
String payrollEntryLabel(DateTime month) => '${month.month} 月薪資';

class PayrollScreen extends StatefulWidget {
  const PayrollScreen(
      {super.key,
      required this.membership,
      required this.attendanceEnabled,
      this.onOpenStaff,
      this.insuranceCalc = AppConfig.selfSignup,
      this.initialMonth});
  final Membership membership;
  final bool attendanceEnabled; // 保留既有呼叫介面，計薪不依打卡開關切換
  final Future<void> Function()? onOpenStaff; // 缺薪率時「前往員工資料」
  /// 勞健保照投保級距試算（修改清單 #59，老闆 2026-12-06：只在公版）
  final bool insuranceCalc;
  /// 打開時看哪個月（帳務分頁帶過來）；空白＝上個月
  final DateTime? initialMonth;
  @override
  State<PayrollScreen> createState() => _PayrollScreenState();
}

String _n(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(v * 10 % 1 == 0 ? 1 : 2);

/// 勞健保試算（修改清單 #59）：員工資料填的投保級距；沒填的月薪制照月薪推級距；兩家店的日薪不扣勞健保
InsuranceCalc? insuranceCalcFor(DateTime month, PayrollRow r, double? insured) {
  if (!insuredPayType(r.payType)) return null;
  return calcInsurance(month, insured ?? (r.payType == 'monthly' ? r.baseAmount : null), fullTime: r.kind == 'full');
}

/// 填的勞保、健保、眷屬健保跟試算的不一樣（眷屬人數照填的金額推回）
bool insuranceDiffers(PayrollRow r, InsuranceCalc c) =>
    r.extras.laborIns != c.labor ||
    r.extras.healthIns != c.healthPerPerson ||
    r.extras.dependentsIns != c.dependents(c.dependentsFrom(r.extras.dependentsIns));

/// 一小段字整段不斷行：字跟字中間放 U+2060（不斷行）、空白換成不斷行空白
String _noBreak(String s) => s.replaceAll(' ', '\u00A0').runes.map(String.fromCharCode).join('\u2060');

/// 載入的結果和它是哪個月份綁在一起：切月時畫面上還是舊月份的資料，所有操作都用這個 month，不用 [_PayrollScreenState._month]
/// estimate：薪資預估（ops 0129）；讀不到（例如資料庫還沒更新）＝null，不影響其他部分
/// insured（公版，修改清單 #59）：每個人在員工資料填的投保級距（勞健保試算用；讀不到＝null，不試算）
/// pensions（ops 0360）：每個人現在的勞退自提（整個月的金額），發布前比草稿用；讀不到的人不在裡面，不比
typedef _MonthData = ({
  DateTime month,
  PayrollSettings settings,
  PayrollReport report,
  List<PayrollRow> rows,
  PayrollEstimate? estimate,
  ShiftPlanDraft? plan,
  Map<String, double?>? insured,
  Map<String, double?> pensions,
});

/// 這次打開 App 已經自動重新帶入過的月份（店-年-月）
final _autoPrepared = <String>{};

class _PayrollScreenState extends State<PayrollScreen> {
  late DateTime _month = widget.initialMonth == null
      ? payrollDefaultMonth(bizToday()) // 預設上個月（正在看／正在載入的月份）
      : DateTime(widget.initialMonth!.year, widget.initialMonth!.month);
  late Future<_MonthData> _future = _load();
  bool _busy = false;

  Repository get _repo => AppScope.of(context).repo;
  bool get _owner => widget.membership.role == Role.owner;
  String get _store => widget.membership.storeId;

  /// 公版、班表用「上班（V）」記號的店：沒設時間的班可以直接在這一頁設（用班別代碼的店，時間在「班別與上班時間」）
  bool get _setTimesHere => AppConfig.selfSignup && !StoreFeatures.ofStore(widget.membership.storeId).shiftCodes;

  Future<_MonthData> _load({bool autoPrepare = true}) async {
    final repo = AppScope.of(context).repo;
    final m = _month;
    final r = await Future.wait([
      repo.payrollSettings(_store),
      repo.payrollReport(_store, m),
      repo.payrollMonth(_store, m),
      repo.payrollEstimate(_store, m).then<PayrollEstimate?>((v) => v, onError: (_) => null),
      repo.shiftPlanDraft(_store, m).catchError((_) => null),
      // 這個月適用的薪率：公版的投保級距（勞健保試算；照薪率歷史挑，不拿最新的，Codex P2）、勞退自提；讀不到不影響其他部分
      repo.storePayRates(_store).then<Map<String, PayRate?>?>(
          (v) => {for (final e in v.entries) e.key: payRateOn(e.value, m)},
          onError: (_) => null),
    ]);
    final settings = r[0] as PayrollSettings;
    var report = r[1] as PayrollReport;
    var rows = r[2] as List<PayrollRow>;
    var estimate = r[3] as PayrollEstimate?;
    final rates = r[5] as Map<String, PayRate?>?;
    // 看不到薪率的人不列（不比）
    Map<String, double?> pensionsOf(List<PayrollRow> rows) => {
          for (final x in rows)
            if (rates?[x.personId] case final rate?) x.personId: pensionSelfMonth(m, rate, fullTime: x.kind == 'full'),
        };
    // 只替已整批使用班表的草稿補薪率。舊草稿、混合來源、沒有明細的月份都要明確按鈕才可切換。
    // 重新帶入不動手動填的天數、時數、獎金、勞健保；帶完還缺才是真的沒設薪資
    // 鑰匙帶上「預估裡有薪率的人」：缺薪資的人之後補上時薪，回來會再自動帶一次（GPT63U #03：
    // 補了時薪 250，預估寫 1,000，草稿卻還是 0 人、不能發布）
    final autoKey = payrollAutoPrepareKey(_store, m, estimate);
    final entries = rows.where((x) => !x.hidden && !x.exempt && !x.missingRate);
    final newlyRated = {
      for (final x in estimate?.rows ?? const <PayrollEstimateRow>[])
        if (!x.hidden && x.rate != null && x.basis != 'exempt') x.personId,
    };
    // 公版補好薪率先看整月差異，取消後重新進入也不可以在背景更新草稿。
    if (!AppConfig.selfSignup && autoPrepare && report.status != null && !report.published && entries.isNotEmpty &&
        entries.every((x) => x.scheduleBased && !payrollOvertimeChanged(x, settings)) &&
        payrollTypeChanges(m, rows, estimate).isEmpty &&
        payrollScheduleChanges(rows, estimate, settings: settings, pensions: pensionsOf(rows)).isEmpty &&
        rows.any((x) => x.missingRate && !x.hidden && !x.exempt && newlyRated.contains(x.personId)) &&
        _untimed(estimate) == 0 &&
        _autoPrepared.add(autoKey)) { // 同一個月這次打開 App 只自動帶一次，真的沒設薪資的不會一直重帶
      try {
        await repo.preparePayroll(_store, m);
        markOverviewDataChanged();
        final again = await Future.wait([
          repo.payrollReport(_store, m),
          repo.payrollMonth(_store, m),
          repo.payrollEstimate(_store, m).then<PayrollEstimate?>((v) => v, onError: (_) => null),
        ]);
        report = again[0] as PayrollReport;
        rows = again[1] as List<PayrollRow>;
        estimate = again[2] as PayrollEstimate?;
      } catch (_) {} // 帶不進去（沒有權限、只能看）就照原本的顯示
    }
    return (
      month: m,
      settings: settings,
      report: report,
      // 正職在前（2026-11-28）；沒有薪資資料、不計薪的照舊放後面
      rows: fullTimeFirst(rows, (x) => x.kind == 'full', group: (x) => (x.missingRate, x.exempt)),
      estimate: estimate,
      plan: r[4] as ShiftPlanDraft?,
      insured: widget.insuranceCalc ? rates?.map((k, v) => MapEntry(k, v?.insuredSalary)) : null,
      pensions: pensionsOf(rows),
    );
  }

  void _reload() => setState(() {
        _future = _load();
      });

  void _shiftMonth(int d) => setState(() {
        _month = DateTime(_month.year, _month.month + d, 1);
        _future = _load();
      });

  Future<void> _run(Future<void> Function() f, String done) async {
    setState(() => _busy = true);
    try {
      await f();
      markOverviewDataChanged(); // 收費前報告 資料準確性 7：總覽的人事、損益跟著重算（發布、重新開啟、帶入、不計薪）
      if (mounted) showMessage(context, done);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _reload();
      }
    }
  }

  /// facts：確認視窗上先列出的重點（一行一項）
  Future<bool> _confirm(String title, String body, String ok, {List<String> facts = const [], List<String> warns = const []}) async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(title),
          scrollable: true,
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final f in facts)
              Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(f, style: const TextStyle(fontWeight: AppFont.heading))),
            if (facts.isNotEmpty) const SizedBox(height: 8),
            if (warns.isNotEmpty) ...[
              const Text('發布前請確認：', key: Key('payroll-publish-warns'), style: TextStyle(fontWeight: AppFont.heading)),
              for (final w in warns)
                Padding(padding: const EdgeInsets.only(top: 2), child: Text('・$w')),
              const SizedBox(height: 8),
            ],
            Text(body),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(ok)),
          ],
        ),
      ) ==
      true;

  static const _prepareLabel = '照班表自動帶入薪資';
  static const _basis = '月薪按在職天數，時薪按班表時數，日薪按排班天數加有薪特休，都會加上已核准的加班。'
      '月薪的人在班表劃了病假、事假會自動扣。';

  int _untimed(PayrollEstimate? estimate) => estimate?.rows
      .where((x) => x.payType == 'hourly' && !x.hidden && x.basis != 'exempt')
      .fold<int>(0, (sum, x) => sum + x.untimed) ?? 0;

  // 點發布之前別人可能已經改過兩人的明細，實發合計恰好互抵。不能只核對總額。
  Map<String, Record> _entryVersions(_MonthData d) => {
    for (final e in d.rows)
      e.personId: (e.updatedAtRaw, e.hidden, e.exempt, e.missingRate, e.gross),
  };

  // 看過差異、打開確認框後若再改班或調薪，也須讓使用者重新確認。
  Map<String, Record> _reviewInputs(_MonthData d) => {
    'settings': (d.settings.otMode, d.settings.otRate, d.plan?.updatedAtRaw),
    for (final e in d.estimate?.counted ?? const <PayrollEstimateRow>[])
      'shift-${e.personId}': (e.payType, e.rate, e.schedHours, e.schedDays, e.schedPaidDays, e.untimed,
          e.schedLsa?.toJson().toString(), e.payType == 'monthly' ? (e.days, e.lsaExtra, e.leave.sick, e.leave.personal) : null,
          d.pensions[e.personId]),
  };

  List<PayrollChange> _changesOf(_MonthData d) =>
      payrollScheduleChanges(d.rows, d.estimate, settings: d.settings, pensions: d.pensions);

  Future<_MonthData?> _review(_MonthData shown, {bool afterConfirm = false}) async {
    if (_busy || shown.month != _month) return null;
    final store = _store;
    setState(() => _busy = true);
    try {
      final fresh = await _load(autoPrepare: false);
      if (!mounted || shown.month != _month || store != _store) return null;
      setState(() {
        _future = Future.value(fresh);
      });
      if (fresh.report.status != shown.report.status || fresh.report.people != shown.report.people ||
          fresh.report.total != shown.report.total || fresh.report.visibleTotal != shown.report.visibleTotal ||
          fresh.report.missingRate != shown.report.missingRate ||
          !mapEquals(_entryVersions(shown), _entryVersions(fresh))) {
        showMessage(context, '薪資草稿已變動，請重新確認。', error: true);
        return null;
      }
      if (afterConfirm && !mapEquals(_reviewInputs(shown), _reviewInputs(fresh))) {
        showMessage(context, '班表或薪資剛有變動，請重新核對後再確認。', error: true);
        return null;
      }
      if (fresh.estimate == null) {
        showMessage(context, '暫時無法核對主班表與薪資，請稍後重試。', error: true);
        return null;
      }
      return fresh;
    } catch (error) {
      if (mounted) showMessage(context, friendlyError(error), error: true);
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _overtimeChange(_MonthData d) {
    if (!d.rows.any((r) => payrollOvertimeChanged(r, d.settings))) return null;
    final rule = d.settings.otMode == 'lsa'
        ? '加班依勞基法試算'
        : '月薪、日薪的加班每小時 ${ntdExact(d.settings.otRate)}，時薪的人照自己的時薪';
    return '加班費設定已變更。重新帶入後，$rule。';
  }

  String _typeChange(PayTypeChange c) => [
    '${c.row.name}　${payrollTypeLabel(c.row.payType)} ${c.row.baseAmount == null ? '未設定' : ntdExact(c.row.baseAmount!)}'
        ' → ${payrollTypeLabel(c.next)} ${ntdExact(c.nextRate)}',
    if (c.removed.isNotEmpty)
      '會清除${c.removed.map((e) => '${e.name} ${ntdExact(e.amount)}').join('、')}。',
  ].join('\n');

  String _detail(PayrollChange c) {
    final row = c.row, unit = row.payType == 'daily' ? '天' : '小時';
    // 只有月薪的天數、國定假日或勞退自提變了：不用寫班表時數
    final sched = c.text == null || c.previous != c.scheduled || c.extrasChanged;
    return [
      sched
          ? '${row.name}　${row.autoSource}帶入 ${_n(c.previous)} → 主班表 ${_n(c.scheduled)} $unit'
          : '${row.name}　${c.text}',
      if (sched && c.text != null) c.text!,
      if (sched && c.manual != null) '保留手動調整的 ${_n(c.manual!)} $unit',
      if (c.extrasChanged) '加班或假日加給有變動',
      if (c.projected != null && row.gross != null)
        '實發 ${ntd(row.gross!)} → 預計 ${ntd(c.projected!)}',
    ].join('\n');
  }

  /// null 取消、true 更新並留在草稿、false 保留現值再進入發布確認。
  Future<bool?> _reviewChanges(_MonthData d, List<PayrollChange> changes, List<PayTypeChange> switches,
      String? overtimeChange) {
    final total = d.report.total;
    final rates = {for (final s in d.estimate!.counted) s.personId: s.rate};
    final canSum = _owner && total != null && switches.isEmpty && overtimeChange == null && !d.estimate!.hasHidden &&
        rates.length == d.rows.where((x) => !x.exempt).length &&
        _untimed(d.estimate) == 0 &&
        d.rows.every((x) => !x.hidden && (x.exempt || rates[x.personId] == x.baseAmount)) &&
        changes.every((c) => c.projected != null && c.row.gross != null);
    final delta = canSum ? changes.fold<int>(0, (n, c) => n + c.projected! - c.row.gross!.round()) : null;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('payroll-review-changes'),
        scrollable: true,
        title: Text(changes.isEmpty ? '薪資或計薪方式有變動' : '有 ${changes.length} 人的班表與薪資草稿不同'),
        content: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('${d.month.year} 年 ${d.month.month} 月・${widget.membership.storeName}'),
          if (delta != null && total != null) ...[
            const SizedBox(height: 10),
            Text('目前草稿實發 ${ntd(total)}'),
            Text('更新後預計實發 ${ntd(total + delta)}'),
            Text(delta == 0 ? '預計實發總額不變' : '實發預計${delta > 0 ? '增加' : '減少'} ${ntd(delta.abs())}',
                style: const TextStyle(fontWeight: AppFont.heading)),
            if (widget.attendanceEnabled && d.rows.any((r) => !r.exempt && r.payType == 'monthly' && !r.otManual))
              const Text('月薪加班費先按草稿試算，更新後請再核對新核准的加班。'),
          ],
          if (changes.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('查看差異'),
              children: [
                for (final c in changes)
                  Padding(padding: const EdgeInsets.only(bottom: 10), child: Align(
                      alignment: Alignment.centerLeft, child: Text(_detail(c)))),
              ],
            ),
          if (overtimeChange != null)
            Padding(padding: const EdgeInsets.only(top: 10), child: Text(overtimeChange)),
          for (final c in switches)
            Padding(padding: const EdgeInsets.only(top: 10), child: Text(_typeChange(c))),
          const SizedBox(height: 10),
          const Text('更新後仍是草稿，手動時數與天數會保留。發布前請再核對。'),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('保留目前草稿，繼續確認')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text(_prepareLabel)),
        ],
      ),
    );
  }

  Future<void> _askLeaveHours(PayrollEstimateRow r) async {
    final h = await askLeaveDayHours(context, storeId: _store, personId: r.personId, name: r.name);
    if (h != null && mounted) _reload();
  }

  /// 只讀取排班草稿已排的工時，與薪資草稿及主班表分開。未設定的時間不當作完整金額。
  Future<void> _planPreview(_MonthData d) async {
    final plan = d.plan;
    if (plan == null || d.estimate == null || _busy) return;
    final store = _store;
    setState(() => _busy = true);
    try {
      final values = await Future.wait<dynamic>([_repo.shiftMonth(store, d.month), _repo.shiftMarkTimes(store)]);
      if (!mounted || d.month != _month || store != _store) return;
      final sm = values[0] as ShiftMonth, times = values[1] as List<ShiftMarkTime>;
      final codes = {for (final c in sm.options?.allCodes ?? const <ShiftMarkOption>[])
        if (c.span != null) c.mark: ShiftMonth.hoursOf(c.span, const {})};
      final lines = <String>[];
      for (final r in d.estimate!.counted) {
        final marks = plan.plan[r.personId];
        if (marks == null || r.rate == null) continue;
        var days = 0, seconds = 0, untimed = 0;
        for (final e in marks.entries) {
          if (ShiftMonth.isLeave(e.value)) {
            days++;
          } else if (ShiftMonth.isOn(e.value)) {
            days++;
            final date = DateTime(d.month.year, d.month.month, e.key);
            final range = e.value == 'V' || e.value == 'O' ? markTimeOn(times, e.value, date) : e.value;
            final hours = ShiftMonth.hoursOf(range, codes);
            if (hours == 0) untimed++;
            seconds += (hours * 3600).round();
          }
        }
        final h = (seconds / 1800).round() / 2;
        final salary = switch (r.payType) {
          'daily' => '$days 天（含特休）　${ntd(roundYuan(days * r.rate!))}',
          'hourly' => '${_n(h)} 小時　${ntd(roundYuan(h * r.rate!))}${untimed > 0 ? '（另有 $untimed 班未設時間）' : ''}',
          _ => '月薪　${ntd(r.rate!)}',
        };
        lines.add('${r.name}　$salary');
      }
      await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: Text('${d.month.month} 月排班草稿預估'),
        scrollable: true,
        content: Text([
          '只列草稿中可查看且已設薪資的人。僅估底薪，未計加給、獎金、扣款與手動調整。',
          if (lines.isEmpty) '尚無可試算的人員。' else ...lines,
        ].join('\n\n')),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('關閉'))],
      ));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // 按人員 ID 比對，不能靠同名或兩份清單的人數差來猜哪位已補齊。
  List<PayrollEstimateRow> _newRates(_MonthData d) {
    final missing = {
      for (final r in d.rows)
        if (!r.hidden && !r.published && r.missingRate && !r.exempt) r.personId,
    };
    return [
      for (final e in d.estimate?.counted ?? const <PayrollEstimateRow>[])
        if (!e.published && e.rate != null && e.payType != null && missing.contains(e.personId)) e,
    ];
  }

  Future<void> _prepare(_MonthData shown, bool again, {bool reviewedChanges = false}) async {
    final d = await _review(shown, afterConfirm: reviewedChanges);
    if (d == null || !mounted) return;
    final switches = payrollTypeChanges(d.month, d.rows, d.estimate);
    final month = d.month;
    final untimed = _untimed(d.estimate);
    final confirm = again || untimed > 0 || d.plan != null;
    if (confirm &&
        !await _confirm(
            '${month.year} 年 ${month.month} 月薪資',
            [
              _basis,
              if (untimed > 0) '有 $untimed 班沒設時間，這些班不會算進時數。',
              if (d.plan != null) '${month.month} 月另有排班草稿，尚未算入。只使用主班表，包含尚未公布的修改。',
              if (again) '會更新薪資和計薪方式。計薪方式沒變時，保留手動調整的時數、天數、加給和獎金。${AppConfig.selfSignup ? '' : '日薪不扣勞健保。'}',
              if (_overtimeChange(d) case final message?) message,
              for (final c in switches) _typeChange(c),
              if (AppConfig.selfSignup && again)
                for (final e in _newRates(d))
                  '${e.name}　補入${payrollTypeLabel(e.payType)} ${ntdExact(e.rate!)}',
              // 誰會變、變多少（兩家店和公版都列；0360 之後算法有變，按下去之前要看得到）
              if (again)
                for (final c in _changesOf(d)) _detail(c),
              if (!_owner && d.rows.any((x) => x.hidden)) '你自己的薪資要請老闆帶入。',
            ].join('\n\n'),
            _prepareLabel)) {
      return;
    }
    if (!mounted || _busy || month != _month) return;
    if (confirm && await _review(d, afterConfirm: true) == null) return;
    if (!mounted || _busy || month != _month) return;
    final store = _store;
    await _run(() async {
      await _repo.preparePayroll(store, month);
      _autoPrepared.add(payrollAutoPrepareKey(store, month, d.estimate));
    }, again ? '已照班表更新薪資' : '已建立 ${month.month} 月薪資');
  }

  /// 發布前彙總只給老闆看總額，以免店長反推自己的薪水。
  Future<void> _publish(_MonthData shown) async {
    final d = await _review(shown);
    if (d == null || !mounted) return;
    final month = d.month, r = d.report;
    final changes = _changesOf(d);
    final switches = payrollTypeChanges(month, d.rows, d.estimate);
    final overtimeChange = _overtimeChange(d);
    final changed = changes.isNotEmpty || switches.isNotEmpty || overtimeChange != null;
    if (changed) {
      final decision = await _reviewChanges(d, changes, switches, overtimeChange);
      if (decision == null || !mounted || month != _month) return;
      if (decision) {
        await _prepare(d, true, reviewedChanges: true);
        return;
      }
    }
    final pending = !widget.attendanceEnabled ? null : await _repo.attendancePending(_store, month: month).catchError((_) => null);
    if (!mounted || month != _month) return;
    if (!await _confirm('發布 ${month.month} 月薪資', '員工會收到通知、看到自己的薪資單。發布不會匯款，要修改請老闆重新開啟。', '發布', facts: [
      '店別：${widget.membership.storeName}',
      '年月：${month.year} 年 ${month.month} 月',
      '計薪人數：${r.people} 人',
      '不計薪人數：${d.rows.where((x) => x.exempt).length} 人',
      if (changed) '已選擇保留目前草稿，未帶入最新變動。',
      if (d.plan != null) '未套用的排班草稿不計入本次薪資。',
      if (_untimed(d.estimate) > 0) '主班表有 ${_untimed(d.estimate)} 班未設時間，不計入時薪工時。',
      if (_owner && r.total != null) '薪資總額：${ntd(r.total!)}',
    ], warns: payrollPublishWarnings(month, bizToday(), d.rows, d.estimate,
        amendments: pending?.amendments ?? 0, overtime: pending?.overtime ?? 0))) {
      return;
    }
    if (!mounted || month != _month || _busy) return;
    if (await _review(d, afterConfirm: true) == null || !mounted) return;
    // 帶確認框上的人數、總額：之後有人改了就不發布（GPT CR-HR-17），_run 會重讀
    await _run(() => _repo.publishPayroll(_store, month, seen: r), '已發布');
  }

  /// 不計薪（只有老闆）：不領薪的人從應計薪名單拿掉，才能發布
  Future<void> _setExempt(String personId, String name, bool exempt) async {
    final ok = await _confirm(
        exempt ? '$name 設為不計薪' : '$name 取消不計薪',
        exempt
            ? '「不計薪」是這個員工的設定，不只這個月：之後每個還沒發布的月份都不會帶入他的薪資，也不算缺人。'
                '已經帶入的薪資列不會刪除，已發布的月份不受影響。\n\n'
                '要恢復：回到薪資清單點他的名字，按「取消不計薪」，有薪資後再按「$_prepareLabel」。'
                '要領薪的人請不要設，改到「員工資料」點人新增薪資。'
            : '取消後這個人回到應計薪名單（之後每個還沒發布的月份都算），要有薪資、按「$_prepareLabel」後才能發布。',
        exempt ? '設為不計薪' : '取消不計薪');
    if (!ok) return;
    await _run(() => _repo.setPayrollExempt(_store, personId, exempt), exempt ? '已設為不計薪' : '已取消不計薪');
  }

  Future<void> _reopen(DateTime month) async {
    final c = TextEditingController();
    String? err;
    final reason = await showDialog<String>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('重新開啟'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('重新開啟後員工暫時看不到這個月的薪資單，改好再發布一次。'),
            TextField(
                controller: c,
                autofocus: true,
                maxLength: 200,
                onChanged: (_) => err == null ? null : set(() => err = null),
                decoration: InputDecoration(labelText: '原因（必填）', errorText: err)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('取消')),
            FilledButton(
                onPressed: () {
                  // 沒寫原因：留在視窗裡說要填（原本按了沒反應）
                  if (c.text.trim().length < 2) {
                    set(() => err = '請寫原因（至少 2 個字）');
                    return;
                  }
                  Navigator.pop(d, c.text.trim());
                },
                child: const Text('重新開啟')),
          ],
        ),
      ),
    );
    if (reason == null) return;
    await _run(() => _repo.reopenPayroll(_store, month, reason), '已重新開啟');
  }

  Future<void> _editOvertime(PayrollSettings s) async {
    final v = await askPayrollOvertime(context, s);
    if (v == null) return;
    await _run(() => _repo.setPayrollOvertime(_store, v.mode, v.rate), '已儲存加班費算法');
  }

  /// 國定假日上班加倍還是不加發（只有老闆；ops 0360）
  Future<void> _editHoliday(_MonthData d) async {
    final v = await askPayrollHoliday(context, d.settings);
    if (v == null) return;
    await _run(() => _repo.setPayrollHoliday(_store, v.monthly, v.hourly, seen: d.settings),
        d.report.published ? '已儲存' : '已儲存，按「$_prepareLabel」更新 ${d.month.month} 月');
  }

  /// 薪資單抬頭用的公司登記全名（只有老闆能改；空白＝用店名）
  Future<void> _editCompany(PayrollSettings s) async {
    final name = await askPayrollCompany(context, s);
    if (name == null) return;
    await _run(() => _repo.setPayrollCompany(_store, name), name.isEmpty ? '已清掉，薪資單抬頭改回店名' : '已儲存薪資單抬頭');
  }

  /// 薪資預估（ops 0129）：薪率×班表；過完的月份草稿有填就用草稿的；發布後另外顯示實際應發
  Widget _estimateCard(DateTime month, PayrollEstimate e, {bool locked = false}) {
    final visible = e.counted;
    Widget part(String type, String label) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$label・${e.countOf(type)} 人', style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
            Text(ntd(e.totalOf(type)), style: const TextStyle(fontSize: AppType.small, fontFeatures: tabular)),
          ]),
        );
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text('${month.month} 月薪資預估（扣款前應發）', style: TextStyle(color: AppColors.muted))),
          if (e.published) Text('已發布', style: TextStyle(color: AppColors.good, fontSize: AppType.small)),
        ]),
        const SizedBox(height: 2),
        Text(ntd(e.total), style: const TextStyle(fontSize: AppType.display, fontWeight: AppFont.figure, fontFeatures: tabular)),
        if (e.actualTotal != null)
          Text('實際應發 ${ntd(e.actualTotal!)}',
              style: TextStyle(color: AppColors.good, fontSize: AppType.small, fontFeatures: tabular)),
        const SizedBox(height: 10),
        Row(children: [part('monthly', '月薪'), part('daily', '日薪'), part('hourly', '時薪')]),
        if (e.missingNames.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('${e.missingNames.join('、')} 沒有薪資資料，預估算 0 元。到「員工資料」點人新增薪資後會自動算進來。',
                style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          ),
        if (e.exemptScheduled.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
                '${[for (final r in e.exemptScheduled) '${r.name} 標了不計薪，但 ${month.month} 月有排 ${r.schedDays} 班'].join('；')}，沒算進預估。'
                '${_owner ? '' : '要算進來請老闆取消不計薪。'}',
                style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          ),
        // 老闆直接在提醒上取消（還沒建立薪資的月份，下面沒有清單可以點）
        if (_owner && e.exemptScheduled.isNotEmpty)
          Wrap(spacing: 8, children: [
            for (final r in e.exemptScheduled)
              TextButton(onPressed: locked ? null : () => _setExempt(r.personId, r.name, false), child: Text('取消 ${r.name} 的不計薪')),
          ]),
        if (e.untimed > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
                _setTimesHere
                    ? '有 ${e.untimed} 班沒有設時間，沒算進時數。設好後，已有草稿請再按「$_prepareLabel」。'
                    : '有 ${e.untimed} 班沒有設時間，沒算進時數。到「出勤管理 → 比對班表 → 班的時間」設定。已有草稿請再按「$_prepareLabel」。',
                style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          ),
        // 公版：沒開打卡的店沒有「出勤管理」可以去，直接在這裡設（班表頁盤點 2026-12-05）
        if (e.untimed > 0 && _setTimesHere)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: locked
                  ? null
                  : () async {
                      final changed = await editShiftMarkTimes(context, _store);
                      if (changed && mounted) _reload();
                    },
              icon: const Icon(Icons.schedule, size: 18),
              label: const Text('設定班的時間'),
            ),
          ),
        // 領時薪、劃了特休，還沒填一天給幾小時（ops 0369，D-23）：原本默默不算錢
        if (e.leaveUnpaid.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
                '${e.leaveUnpaid.map((r) => r.name).join('、')} 領時薪、${month.month} 月有劃特休，還沒填特休一天給幾小時，這幾天沒算錢。'
                '${e.published ? '' : '填好後，已有草稿請再按「$_prepareLabel」。'}',
                key: const Key('payroll-leave-unpaid'),
                style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          ),
          Wrap(spacing: 8, children: [
            for (final r in e.leaveUnpaid)
              TextButton(
                  key: Key('leave-hours-${r.personId}'),
                  onPressed: locked ? null : () => _askLeaveHours(r),
                  child: Text('${r.name}・填時數')),
          ]),
        ],
        if (e.hasHidden)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('不含你自己那一列', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
        // 預估卡有底色：ExpansionTile 包一層透明 Material，點按效果才看得到（也避免 Flutter 的 ListTile 檢查報錯，畫面整個畫不出來）
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: Material(type: MaterialType.transparency, child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            title: Text('每個人怎麼算（${visible.length} 人）', style: const TextStyle(fontSize: AppType.small)),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text('月薪按在職天數，日薪、時薪按主班表。月底後優先採用薪資草稿。',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
              ),
              for (final r in visible)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(r.name, style: const TextStyle(fontSize: AppType.small)),
                        Text(
                            [
                              r.howLabel,
                              // extra 已含 howLabel 列出的加班、假日加成，這裡只列其餘收入。
                              if (roundYuan(r.extra ?? 0) > roundYuan(r.lsaExtra ?? 0))
                                '其他收入 ＋${ntd(roundYuan(r.extra ?? 0) - roundYuan(r.lsaExtra ?? 0))}',
                              if (r.untimed > 0 && r.basis == 'schedule') '${r.untimed} 班沒設時間',
                            ].join('・'),
                            style: TextStyle(
                                color: r.untimed > 0 && r.basis == 'schedule' ? AppColors.warn : AppColors.muted, fontSize: AppType.caption)),
                      ]),
                    ),
                    Text(ntd(r.estimate ?? 0), style: const TextStyle(fontSize: AppType.small, fontFeatures: tabular)),
                  ]),
                ),
            ],
          )),
        ),
      ]),
    );
  }

  /// 匯出這個月的薪資表（Excel；老闆 2026-11-18）。數字跟薪資單同一套算法
  Future<void> _export(_MonthData d) async {
    final e = px.PayrollExport(
        storeName: widget.membership.storeName,
        companyName: d.settings.companyName,
        month: d.month,
        published: d.report.published,
        rows: d.rows,
        revenue: d.report.total == null ? null : d.report.revenue,
        costRate: d.report.costRate);
    try {
      final r = await pl.saveFile(px.buildPayrollXlsx(e), e.fileName, pl.xlsxMime);
      if (!mounted) return;
      if (r == 'downloaded') showMessage(context, '已下載 ${e.fileName}');
    } catch (err) {
      if (mounted) showMessage(context, '匯出失敗：$err', error: true);
    }
  }

  /// 薪資權限與員工資料權限可以分開授予。讀取名單前後都要用目前店別的真實權限。
  Membership? get _staffAccess {
    final actual = AppScope.of(context).memberships.where((m) => m.storeId == _store).firstOrNull;
    if (actual == null || !actual.sees('staff') || !actual.sees('payroll')) return null;
    return actual.inArea('staff');
  }

  Future<void> _fixRate(_MonthData d, PayrollRow row) async {
    if (_busy || d.month != _month || d.report.published || row.hidden ||
        row.published || row.exempt || _staffAccess == null) {
      return;
    }
    final store = _store;
    var changed = false;
    setState(() => _busy = true);
    try {
      final people = await _repo.staffDirectory(store);
      if (!mounted || _month != d.month || _store != store) return;
      final access = _staffAccess;
      final person = people.where((p) => p.personId == row.personId).firstOrNull;
      if (access == null || person == null ||
          !canEditStaffRate(context, access, person)) {
        showMessage(context, '無法修改這位員工的薪資，請聯絡老闆。', error: true);
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => StaffEditScreen(
              membership: access, entry: person, payMonth: d.month, onRatesChanged: () => changed = true)));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    // 更新的是員工薪資歷史。重新讀取後若本月薪率有變，先預覽整月差異才允許重新帶入。
    if (!changed || !mounted || _store != store || _month != d.month || _staffAccess == null) return;
    final fresh = await _review(d);
    if (!mounted || fresh == null || fresh.report.published || _staffAccess == null) return;
    if (_newRates(fresh).any((e) => e.personId == row.personId) ||
        payrollTypeChanges(fresh.month, fresh.rows, fresh.estimate).any((c) => c.row.personId == row.personId)) {
      await _prepare(fresh, true, reviewedChanges: true);
    } else {
      showMessage(context, '已重新讀取員工資料，薪資草稿維持原值。');
    }
  }

  Future<void> _editRow(DateTime month, PayrollRow r, String? companyName, PayrollEstimateRow? sched,
      Map<String, double?>? insured, double? pension, {bool editInsurance = false}) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => PayrollEditScreen(
            membership: widget.membership, month: month, row: r, companyName: companyName,
            sched: sched, insuranceCalc: insured != null, insured: insured?[r.personId], pension: pension,
            editInsurance: editInsurance)));
    if (changed == true) markOverviewDataChanged();
    if (changed == true && mounted) _reload();
  }

  Widget _fixLinks(_MonthData d, String action, List<PayrollRow> people, bool locked,
      {bool insurance = false}) {
    if (d.report.published || (!insurance && _staffAccess == null)) return const SizedBox.shrink();
    final available = people.where((r) => !r.published && !r.hidden && !r.exempt && (r.editable || r.missingRate));
    return Wrap(spacing: 8, children: [
      for (final r in available)
        TextButton(
          key: ValueKey('pay-fix-$action-${r.personId}'),
          onPressed: locked ? null : () => insurance
              ? _editRow(d.month, r, d.settings.companyName,
                  d.estimate?.rows.where((e) => e.personId == r.personId).firstOrNull, d.insured, d.pensions[r.personId],
                  editInsurance: true)
              : _fixRate(d, r),
          child: Text('${r.name}・$action'),
        ),
    ]);
  }

  /// 全部照試算帶入（第 5 批 F-16）：列出每個人會變成多少，看過按一下；不要改的人先取消勾選
  Future<void> _applyInsurance(_MonthData d, List<PayrollRow> people) async {
    final ins = d.insured;
    if (ins == null) return;
    final list = [
      for (final x in people)
        if (x.editable && !x.published)
          if (insuranceCalcFor(d.month, x, ins[x.personId]) case final c?) (row: x, calc: c)
    ];
    final on = {for (final e in list) e.row.personId};
    final ok = await showDialog<bool>(
      context: context,
      builder: (dc) => StatefulBuilder(
        builder: (dc, set) => AlertDialog(
          title: Text('${d.month.month} 月勞健保照試算帶入'),
          scrollable: true,
          contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text('65 歲以上、外籍移工不扣就業保險。這些人和公司另有規定的，請先取消勾選，再點他的名字自己改。',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
            ),
            const SizedBox(height: 4),
            for (final e in list)
              CheckboxListTile(
                key: ValueKey('ins-pick-${e.row.personId}'),
                value: on.contains(e.row.personId),
                onChanged: (v) => set(() => v == true ? on.add(e.row.personId) : on.remove(e.row.personId)),
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(e.row.name),
                subtitle: Text([
                  insuranceLine(e.calc.labor, e.calc.healthPerPerson,
                      e.calc.dependents(e.calc.dependentsFrom(e.row.extras.dependentsIns))),
                  if (e.row.extras.laborIns + e.row.extras.healthIns + e.row.extras.dependentsIns > 0)
                    '現在是 ${insuranceLine(e.row.extras.laborIns, e.row.extras.healthIns, e.row.extras.dependentsIns)}'
                  else
                    '現在還沒填',
                ].join('\n')),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dc, false), child: const Text('取消')),
            FilledButton(
                key: const Key('ins-apply-all-go'),
                onPressed: on.isEmpty ? null : () => Navigator.pop(dc, true),
                child: Text('帶入 ${on.length} 人')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted || _busy || d.month != _month) return;
    final store = _store;
    setState(() => _busy = true);
    final failed = <String>[];
    Object? err;
    var done = 0;
    for (final e in list) {
      if (!on.contains(e.row.personId)) continue;
      try {
        await savePayrollInsurance(_repo, store, d.month, e.row, e.calc);
        done++;
      } catch (x) {
        failed.add(e.row.name);
        err ??= x;
      }
    }
    if (done > 0) markOverviewDataChanged();
    if (!mounted) return;
    setState(() => _busy = false);
    _reload();
    showMessage(
        context,
        failed.isEmpty
            ? '已照試算帶入 $done 人的勞健保'
            : '${done > 0 ? '帶入了 $done 人；' : ''}${failed.join('、')}沒有存：${friendlyError(err!)}',
        error: failed.isNotEmpty);
  }

  /// locked：載入中（切月、重新整理）或正在做事，所有按鈕都先停用
  Widget _summary(_MonthData d, bool locked) {
    final r = d.report, s = d.settings, rows = d.rows, month = d.month;
    final actual = AppScope.of(context).memberships.where((m) => m.storeId == _store).firstOrNull;
    final accounts = actual != null && actual.sees('accounts') && actual.sees('payroll')
        ? actual.inArea('accounts') : null;
    // 「營收」關掉的人：營業額、成本率整個不列（測試報告 2026-12-23 A-04；資料庫 0363 也不給這兩個數字）
    final seesRevenue = actual == null ||
        revenueMoneyVisible(actual, staffMoney: AppScope.of(context).staffMoney, saas: AppConfig.selfSignup);
    final hidden = rows.any((x) => x.hidden);
    final missing = r.missingNames.isNotEmpty || r.missingRate > 0;
    final ready = AppConfig.selfSignup ? _newRates(d).map((e) => e.personId).toSet() : const <String>{};
    final needRates = rows.where((x) => x.missingRate && !x.exempt && !x.hidden && !ready.contains(x.personId)).toList();
    final canFix = AppConfig.selfSignup && !r.published && _staffAccess != null;
    final missingCount = r.missingNames.isNotEmpty ? r.missingNames.length : r.missingRate;
    // 公版：這個月的薪資低於最低工資的人（#17；兼職的月薪、日薪不比）
    final wage = AppConfig.selfSignup ? minWageOn(month) : null;
    final low = wage == null
        ? const <PayrollRow>[]
        : [
            for (final x in rows)
              if (!x.hidden &&
                  x.baseAmount != null &&
                  belowMinWage(x.payType, x.baseAmount!, month, fullTime: x.kind == 'full') != null)
                x
          ];
    // 公版：勞健保跟投保級距試算的不一樣、沒辦法試算（沒填投保級距的時薪制）的人（#59）
    final ins = d.insured;
    // insGuess：月薪制沒填投保級距，先照月薪推級距試算的人（第四份報告 Q26：原本不提醒）；
    // 日薪沒填投保級距的不列（偶爾來幫忙的多半沒有在這裡投保）
    final insDiff = <PayrollRow>[], insNone = <PayrollRow>[], insGuess = <PayrollRow>[];
    if (ins != null && !r.published && insuranceTableOn(month) != null) {
      for (final x in rows) {
        if (x.hidden || !x.editable || x.missingRate || x.exempt || x.insurance != 0) continue;
        if (x.payType == 'daily' && ins[x.personId] == null) continue;
        final c = insuranceCalcFor(month, x, ins[x.personId]);
        if (c == null) {
          insNone.add(x);
        } else {
          if (ins[x.personId] == null) insGuess.add(x);
          if (insuranceDiffers(x, c)) insDiff.add(x);
        }
      }
    }
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
              child: Text('${month.year} 年 ${month.month} 月・${r.people} 人',
                  style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading))),
          Text(r.published ? '已發布' : '草稿', style: TextStyle(color: r.published ? AppColors.good : AppColors.muted)),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 24, runSpacing: 8, children: [
          // 一個要計薪的人都沒有：不是「待補齊」（實測 1210 #26）
          _figure('${month.month} 月薪資（扣款後實發）', r.total != null ? ntd(r.total!) : (hidden ? '—' : r.people == 0 && !missing ? '這個月沒有要計薪的人' : '待補齊薪資資料')),
          if (r.costTotal != null) _figure('人事成本', ntd(r.costTotal!)),
          if (seesRevenue) _figure('營業額', r.revenue != null ? ntd(r.revenue!) : '—'),
          if (seesRevenue) _figure('人事成本率', pct(r.costRate)),
        ]),
        // 第四份報告 Q03（ops 0208）：成本率改用人事成本，寫清楚算了什麼、沒算什麼
        if (r.costTotal != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('人事成本不含雇主負擔的勞健保及 6% 勞退。',
                key: const Key('payroll-cost-note'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
        if (hidden)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('不含你自己那一列，看不到總計${seesRevenue ? '和成本率' : ''}；其他人合計 ${ntd(r.visibleTotal ?? 0)}',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
        if (missing)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(ready.isNotEmpty ? '$missingCount 人薪資待更新，還不能發布' : '$missingCount 人缺少薪資，還不能發布',
                  style: TextStyle(color: AppColors.bad, fontSize: AppType.small, fontWeight: AppFont.heading)),
              if (r.missingNames.isNotEmpty && (!canFix || needRates.length + ready.length != missingCount))
                Text(r.missingNames.join('、'), style: TextStyle(color: AppColors.bad, fontSize: AppType.small)),
              if (canFix)
                _fixLinks(d, '補薪資', needRates, locked)
              else if (AppConfig.selfSignup && needRates.isNotEmpty)
                Text('請有權限的同事補上本月薪資。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small))
              else if (!AppConfig.selfSignup)
                Text(
                  '沒有薪資的先到「員工資料」點人新增，薪資是之後才加的按「$_prepareLabel」${_owner ? '；不領薪的人可以在下面點他設為不計薪' : '；不領薪的人請老闆設為不計薪'}',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              // 預估裡已經有薪率、草稿還寫缺（GPT63U #03）：直接更新草稿，不用找「$_prepareLabel」
              if (!r.published && (AppConfig.selfSignup ? ready.isNotEmpty : d.estimate != null && d.estimate!.missingNames.length < missingCount))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: FilledButton.tonal(
                      key: const Key('payroll-refresh-draft'),
                      onPressed: locked ? null : () => _prepare(d, true),
                      child: Text(ready.isNotEmpty && needRates.isNotEmpty ? '已補上 ${ready.length} 人，預覽更新' : '薪資已補上，更新草稿')),
                ),
              if (widget.onOpenStaff != null && (!AppConfig.selfSignup ||
                  (!r.published && actual?.sees('staff') != false && (actual == null || needRates.isEmpty && ready.isEmpty))))
                TextButton.icon(
                    onPressed: locked
                        ? null
                        : () async {
                            await widget.onOpenStaff!();
                            if (mounted) _reload();
                          },
                    icon: const Icon(Icons.badge_outlined, size: 18),
                    label: const Text('前往員工資料')),
            ]),
          ),
        if (insDiff.isNotEmpty || insNone.isNotEmpty || insGuess.isNotEmpty)
          Padding(
            key: const Key('ins-summary'),
            padding: const EdgeInsets.only(top: 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (insDiff.isNotEmpty) ...[
                Text('${insDiff.length} 人的勞健保跟投保級距試算的不一樣',
                    style: TextStyle(color: AppColors.warn, fontSize: AppType.small, fontWeight: AppFont.heading)),
                if (AppConfig.selfSignup) ...[
                  if (insDiff.any((x) => x.editable && !x.published))
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: FilledButton.tonal(
                          key: const Key('ins-apply-all'),
                          onPressed: locked ? null : () => _applyInsurance(d, insDiff),
                          child: const Text('全部照試算帶入')),
                    ),
                  _fixLinks(d, '核對保費', insDiff, locked, insurance: true),
                ] else
                  Text(insDiff.map((x) => x.name).join('、'), style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
                if (!AppConfig.selfSignup)
                  Text('點人進去，在「修改」按「帶入試算」或「改用試算」。65 歲以上、外籍移工不扣就業保險，或公司另有規定的，照實際的填就好。',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ],
              if (canFix && insNone.isNotEmpty) ...[
                Text('未填投保級距，無法試算保費', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                _fixLinks(d, '填投保級距', insNone, locked),
              ] else if (insNone.isNotEmpty)
                Text('${insNone.map((x) => x.name).join('、')} 沒填投保級距，勞健保沒辦法試算（到「員工資料」點人，在薪資填）',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              if (canFix && insGuess.isNotEmpty) ...[
                Text('未填投保級距，先按月薪試算', key: const Key('ins-guess'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                _fixLinks(d, '填投保級距', insGuess, locked),
              ] else if (insGuess.isNotEmpty)
                Text(
                    key: const Key('ins-guess'),
                    '${insGuess.map((x) => x.name).join('、')} 沒填投保級距，先照月薪推級距試算（到「員工資料」點人，在薪資填）',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
        if (low.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${low.length} 人的薪資低於 ${wage!.from.year} 年的最低工資',
                  style: TextStyle(color: AppColors.warn, fontSize: AppType.small, fontWeight: AppFont.heading)),
              Text([for (final x in low) '${x.name} ${payTypeLabel(x.payType)} ${_n(x.baseAmount!)}'].join('、'),
                  style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
              Text(
                  '${wage.from.year} 年最低工資：時薪 ${_n(wage.hourly.toDouble())} 元、正職月薪 ${_n(wage.monthly.toDouble())} 元。'
                  '${AppConfig.selfSignup || r.published ? '' : '到「員工資料」點人新增一筆 ${month.month} 月 1 日起的薪資，再按「$_prepareLabel」。'}',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              if (canFix)
                _fixLinks(d, '改薪資', low, locked)
              else if (!AppConfig.selfSignup && widget.onOpenStaff != null && !r.published && !missing)
                TextButton.icon(
                    onPressed: locked
                        ? null
                        : () async {
                            await widget.onOpenStaff!();
                            if (mounted) _reload();
                          },
                    icon: const Icon(Icons.badge_outlined, size: 18),
                    label: const Text('前往員工資料')),
            ]),
          ),
        const Divider(height: 24),
        Row(children: [
          Expanded(
            child: Text('加班費：${otModeLabel(s.otMode)}${s.otMode == 'fixed' ? ' ${_n(s.otRate)} 元／小時' : ''}',
                style: const TextStyle(fontSize: AppType.small)),
          ),
          if (_owner) TextButton(onPressed: locked ? null : () => _editOvertime(s), child: const Text('修改')),
        ]),
        if (s.otMode == 'lsa')
          Row(children: [
            Expanded(child: Text('國定假日上班：${s.holidayLabel}', style: const TextStyle(fontSize: AppType.small))),
            if (_owner)
              TextButton(
                  key: const Key('payroll-holiday'), onPressed: locked ? null : () => _editHoliday(d), child: const Text('修改')),
          ]),
        Row(children: [
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                const TextSpan(text: '薪資單抬頭：'),
                TextSpan(text: s.companyName ?? widget.membership.storeName),
                if (s.companyName == null)
                  TextSpan(
                      text: _owner ? '（還沒填公司登記全名）' : '（公司登記全名請老闆填）',
                      style: TextStyle(color: AppColors.warn)),
              ]),
              style: const TextStyle(fontSize: AppType.small),
            ),
          ),
          if (_owner) TextButton(onPressed: locked ? null : () => _editCompany(s), child: Text(s.companyName == null ? '填寫' : '修改')),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (!r.published) ...[
            FilledButton(onPressed: locked || missing ? null : () => _publish(d), child: const Text('發布給員工')),
            OutlinedButton(onPressed: locked ? null : () => _prepare(d, true), child: const Text(_prepareLabel)),
          ],
          if (r.published && _owner) OutlinedButton(onPressed: locked ? null : () => _reopen(month), child: const Text('重新開啟')),
          OutlinedButton.icon(
              onPressed: locked ? null : () => _export(d), icon: const Icon(Icons.ios_share, size: 18), label: const Text('匯出薪資表')),
          if (_owner && accounts != null && accounts.role == Role.owner && !month.isAfter(bizMonth()))
            TextButton(
              key: const Key('payroll-open-payables'),
              onPressed: locked ? null : () async {
                await Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => PayablesScreen(membership: accounts, initialMonth: month, openSalary: true),
                ));
                if (mounted && _month == month) _reload();
              },
              child: Text('查看 ${month.month} 月薪資待匯款'),
            ),
        ]),
      ]),
    );
  }

  Widget _figure(String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
        Text(value, style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.figure)),
      ]);

  /// 手動調整過的天數／時數：清單上標「已手動調整」，原始帶入的放下一行（見 [_row]）
  String _qty(PayrollRow r) {
    String mark(double? auto, bool edited, String unit) => !edited && auto != null ? '（${r.autoSource}）' : '';
    return switch (r.payType) {
      // ops 0360：核准的加班算進來了（時薪在時數裡，日薪另外照加班算）
      'daily' => '${_n(r.days ?? 0)} 天${mark(r.autoDays, r.daysEdited, '天')}'
          '${r.approvedOt > 0 ? '＋加班 ${_n(r.approvedOt)} 小時' : ''}',
      'hourly' => '${_n(r.hours ?? 0)} 小時${mark(r.autoHours, r.hoursEdited, '小時')}'
          '${r.approvedOt > 0 && !r.hoursEdited ? '，含加班 ${_n(r.approvedOt)} 小時' : ''}',
      _ => [
          if (r.employedDays case final d? when d < 30) '在職 ${_n(d)} 天',
          if (r.otHours + r.otHours2 > 0) '加班 ${_n(r.otHours + r.otHours2)} 小時',
        ].join('・'),
    };
  }

  Widget _tag(String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(border: Border.all(color: AppColors.warn), borderRadius: BorderRadius.circular(4)),
        child: Text(label, style: TextStyle(color: AppColors.warn, fontSize: AppType.caption)),
      );

  /// 已發布的月份不在這裡改應計薪名單（要改先重新開啟）
  Widget _row(DateTime month, PayrollRow r, bool locked, bool published, String? companyName, PayrollEstimateRow? sched,
      Map<String, double?>? insured, double? pension) {
    if (r.hidden) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(r.name),
        subtitle: const Text('你自己的薪資由老闆處理，這裡看不到'),
        leading: const Icon(Icons.lock_outline),
      );
    }
    final edited = (r.payType == 'daily' && r.daysEdited) || (r.payType == 'hourly' && r.hoursEdited);
    final auto = r.payType == 'daily' ? r.autoDays : r.autoHours, unit = r.payType == 'daily' ? '天' : '小時';
    final parts = r.gross == null || r.missingRate || r.exempt
        ? null
        : payrollBreakdown(PayrollSlip.fromPayrollRow(r, month, widget.membership.storeName));
    final info = Text(r.missingRate
          ? AppConfig.selfSignup
              ? '尚未帶入薪資${_owner && !published ? '・點此設為不計薪' : ''}'
              : '應計薪但還沒帶入（沒有薪資，或薪資是之後才加的）${_owner && !published ? '・點這裡可設為不計薪' : ''}'
          : r.exempt
              ? '不計薪${_owner && !published ? '・點這裡取消' : ''}'
              : [
                  payrollTypeLabel(r.payType) + (r.baseAmount != null ? ' ${ntd(r.baseAmount!)}' : ''),
                  if (_qty(r).isNotEmpty) _qty(r),
                  if (parts != null && (parts.additional != 0 || parts.deductions > 0)) ...[
                    _noBreak('底薪 ${ntd(parts.base)}'),
                    if (parts.additional > 0) _noBreak('加給等 ＋${ntd(parts.additional)}'),
                    if (parts.additional < 0) _noBreak('進位調整 ${ntd(parts.additional)}'),
                    if (parts.deductions > 0) _noBreak('支出 ${ntdLess(parts.deductions)}'),
                  ],
                ].join('・'));
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(r.name),
      // 還沒有這個月薪資列的人（缺人、不計薪）只顯示狀態
      subtitle: !edited
          ? info
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [info, _tag('已手動調整')]),
              Text('原始帶入 ${auto == null ? '無' : '${_n(auto)} $unit'}',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
            ]),
      trailing: Text(r.exempt ? '' : (r.gross == null ? '—' : ntd(r.gross!)),
          semanticsLabel: r.gross == null || r.exempt ? null : '實發 ${ntd(r.gross!)}',
          style: TextStyle(fontSize: AppType.title, color: r.gross == null ? AppColors.bad : AppColors.text)),
      onTap: locked
          ? null
          : r.missingRate || r.exempt
              // 還沒有這個月的薪資列：沒東西可改，老闆可以設／取消不計薪
              ? (_owner && !published ? () => _setExempt(r.personId, r.name, !r.exempt) : null)
              : () => _editRow(month, r, companyName, sched, insured, pension),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(pageTitle('薪資', widget.membership.storeName))),
        body: FutureBuilder(
          future: _future,
          builder: (context, snap) {
            final header = Row(children: [
              IconButton(tooltip: '上個月', onPressed: () => _shiftMonth(-1), icon: const Icon(Icons.chevron_left)),
              Expanded(
                  child: Text('${_month.year} 年 ${_month.month} 月',
                      textAlign: TextAlign.center, style: const TextStyle(fontSize: AppType.title))),
              IconButton(tooltip: '下個月', onPressed: () => _shiftMonth(1), icon: const Icon(Icons.chevron_right)),
            ]);
            final loading = snap.connectionState != ConnectionState.done;
            if (snap.hasError && !loading) {
              return ListView(padding: const EdgeInsets.all(16), children: [
                header,
                ErrorView(message: friendlyError(snap.error!), onRetry: _reload),
              ]);
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            // 切月時 FutureBuilder 先留著上一個月的資料：顯示「載入中」並停用所有操作，月份一律用資料自己的 d.month
            final d = snap.data!;
            final locked = _busy || loading;
            return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              header,
              MonthLockBar(storeId: widget.membership.storeId, month: _month),
              if (loading) ...[
                const LinearProgressIndicator(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text('載入 ${_month.year} 年 ${_month.month} 月中，下面還是 ${d.month.year} 年 ${d.month.month} 月的資料',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ),
              ],
              if (d.plan != null && !d.report.published)
                SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('薪資使用主班表，包含尚未公布的修改。${d.month.month} 月另有排班草稿，尚未算入。'),
                  if (d.estimate != null)
                    TextButton(onPressed: locked ? null : () => _planPreview(d), child: const Text('看草稿預估')),
                ])),
              if (d.estimate != null) ...[_estimateCard(d.month, d.estimate!, locked: locked), const SizedBox(height: 8)],
              if (d.report.status == null)
                SectionCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${d.month.month} 月薪資還沒建立', style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
                    const SizedBox(height: 6),
                    Text(
                        '${_basis}勞保、健保預設帶上個月的。',
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                    const SizedBox(height: 12),
                    FilledButton(
                        onPressed: locked ? null : () => _prepare(d, false), child: Text('建立 ${d.month.month} 月薪資')),
                  ]),
                )
              else ...[
                _summary(d, locked),
                const SizedBox(height: 8),
                for (final r in d.rows)
                  _row(d.month, r, locked, d.report.published, d.settings.companyName,
                      d.estimate?.rows.where((e) => e.personId == r.personId).firstOrNull, d.insured, d.pensions[r.personId]),
              ],
            ]);
          },
        ),
      );
}

/// 編輯一個人這個月的薪資；儲存前先試算（和資料庫同一套公式）
class PayrollEditScreen extends StatefulWidget {
  const PayrollEditScreen(
      {super.key,
      required this.membership,
      required this.month,
      required this.row,
      this.companyName,
      this.sched,
      this.insuranceCalc = false,
      this.editInsurance = false,
      this.insured,
      this.pension});
  final bool editInsurance;
  final Membership membership;
  final DateTime month;
  final PayrollRow row;
  final String? companyName; // 薪資單抬頭（列印用）
  /// 薪資預估裡這個人那一列：公版「帶入班表的 X 小時／天」用（沒有就不提供）
  final PayrollEstimateRow? sched;
  /// 勞健保照投保級距試算（修改清單 #59，只在公版）；[insured]＝員工資料填的投保級距（沒填＝null）
  final bool insuranceCalc;
  final double? insured;
  /// 員工資料的自提率算出來的勞退自提（整個月）：拿掉自己加的那一筆時改回用這個（ops 0360）
  final double? pension;
  @override
  State<PayrollEditScreen> createState() => _PayrollEditScreenState();
}

class _PayrollEditScreenState extends State<PayrollEditScreen> {
  PayrollRow get r => widget.row;
  // 天數／時數：0 也照實顯示（空白代表「用自動帶入的」，不能和 0 混在一起）
  late final _qty = TextEditingController(text: switch (r.payType) {
    'daily' => r.days == null ? '' : _n(r.days!),
    'hourly' => r.hours == null ? '' : _n(r.hours!),
    _ => '',
  });
  late final _ot1 = TextEditingController(text: _fmt(r.otMode == 'lsa' ? r.otHours : r.otHours + r.otHours2));
  late final _ot2 = TextEditingController(text: _fmt(r.otHours2));
  // 時薪、日薪在依勞基法的店：平日加班、休息日、國定假日（ops 0283，必修 #7）
  late final _lOt1 = TextEditingController(text: _fmt(r.lsa.ot1));
  late final _lOt2 = TextEditingController(text: _fmt(r.lsa.ot2));
  late final _lR1 = TextEditingController(text: _fmt(r.lsa.rest1));
  late final _lR2 = TextEditingController(text: _fmt(r.lsa.rest2));
  late final _lR3 = TextEditingController(text: _fmt(r.lsa.rest3));
  late final _lHol = TextEditingController(text: _fmt(r.lsa.hol));
  late final _lHolDays = TextEditingController(text: _fmt(r.lsa.holDays));
  List<TextEditingController> get _lsaCtrls => [_lOt1, _lOt2, _lR1, _lR2, _lR3, _lHol, _lHolDays];
  late final _bonus = TextEditingController(text: _fmt(r.bonus));
  late final _ins = TextEditingController(text: _fmt(r.insurance));
  late final _ded = TextEditingController(text: _fmt(r.deduction));
  // ops 0126：全勤獎金、勞保、健保、眷屬健保、所得稅、自訂項目（領現 2026-11-20 移出畫面）
  late final _att = TextEditingController(text: _fmt(r.extras.attendanceBonus));
  late final _lab = TextEditingController(text: _fmt(r.extras.laborIns));
  late final _hea = TextEditingController(text: _fmt(r.extras.healthIns));
  late final _dep = TextEditingController(text: _fmt(r.extras.dependentsIns));
  late final _tax = TextEditingController(text: _fmt(r.extras.incomeTax));
  // ops 0360：月薪的在職天數、代扣的勞退自提、國定假日上班怎麼算
  late final _emp = TextEditingController(text: r.employedDays == null ? '' : _n(r.employedDays!));
  late final _pen = TextEditingController(text: _fmt(r.pensionSelf));
  late bool _penManual = r.pensionOverride != null;
  // ops 0367：請假扣薪（月薪、這個月班表上有病假或事假）
  late final _cut = TextEditingController(text: _fmt(r.leave.amount));
  late bool _cutManual = r.leave.override != null;
  late final Map<DateTime, HolidayPay> _hol = {for (final h in r.holidays) if (h.from == null) h.day: h};
  late final List<PayItem> _items = [...r.extras.items];
  late final _note = TextEditingController(text: r.note);
  final _reason = TextEditingController();
  bool _saving = false;
  // 改到一半按返回先問（掌櫃功能測試 #20）：打開時的內容
  late final String _start = _snap();
  String _snap() => [
        for (final c in [_qty, _ot1, _ot2, _bonus, _ins, _ded, _att, _lab, _hea, _dep, _tax, _emp, _pen, _cut, _note, _reason, ..._lsaCtrls]) c.text,
        for (final i in _items) '${i.income}:${i.advance}:${i.label}:${i.amount}',
        for (final h in _hol.values) '${h.day}:${h.choice}:${h.moveTo}',
      ].join('|');

  @override
  void initState() {
    super.initState();
    _start; // 記下打開時的內容
  }
  /// 點員工先看到他會收到的薪資單（老闆 2026-11-18）；「修改」分頁才是填數字的表單
  late bool _showSlip = !widget.editInsurance;

  // ---- 勞健保試算（修改清單 #59，只在公版）----
  late final InsuranceCalc? _calc =
      widget.insuranceCalc ? insuranceCalcFor(widget.month, r, widget.insured) : null;
  /// 眷屬幾人（照填的眷屬健保推回；最多算 3 人）
  late int _deps = _calc?.dependentsFrom(r.extras.dependentsIns) ?? 0;
  /// 要不要扣就業保險（65 歲以上、外籍移工不扣）
  bool _employment = true;

  /// 照「扣不扣就業保險」重算（_calc 有值時投保級距一定有：員工資料填的，或月薪）
  InsuranceCalc? get _calcNow => _calc == null || _employment
      ? _calc
      : calcInsurance(widget.month, widget.insured ?? r.baseAmount, employment: false, fullTime: r.kind == 'full');

  /// 畫面上填的跟試算的一樣（舊的勞健保合計還有金額就算不一樣）
  bool _sameAsCalc(InsuranceCalc c) =>
      (_parse(_lab) ?? 0) == c.labor &&
      (_parse(_hea) ?? 0) == c.healthPerPerson &&
      (_parse(_dep) ?? 0) == c.dependents(_deps) &&
      (!_legacyIns || (_parse(_ins) ?? 0) == 0);

  /// 勞保、健保、眷屬健保（和舊的合計）都還沒填
  bool get _insEmpty =>
      (_parse(_lab) ?? 0) == 0 && (_parse(_hea) ?? 0) == 0 && (_parse(_dep) ?? 0) == 0 && (!_legacyIns || (_parse(_ins) ?? 0) == 0);

  /// 換成試算：舊的勞健保合計一起清掉，不然會扣兩次（Codex P1）。
  /// 不在打開時自動帶入：分不出「還沒填」和「公司另有安排、刻意存 0」（Codex P2），一律按一下才換。
  void _applyCalc(InsuranceCalc c) => setState(() {
        _lab.text = _n(c.labor.toDouble());
        _hea.text = _n(c.healthPerPerson.toDouble());
        _dep.text = _fmt(c.dependents(_deps).toDouble());
        if (_legacyIns) _ins.text = '';
      });

  /// 試算卡：照投保級距算出來的勞保、健保、眷屬健保；不一樣時可以一鍵改用試算
  Widget _insuranceCard() {
    final c = _calcNow!;
    final src = widget.insured != null
        ? '投保級距 ${_n(widget.insured!)}（員工資料）'
        : '員工資料沒填投保級距，照月薪 ${_n(r.baseAmount ?? 0)} 推';
    final same = _sameAsCalc(c), empty = _insEmpty;
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);
    return Container(
      key: const Key('ins-calc'),
      margin: const EdgeInsets.only(top: 8, bottom: 4),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(border: Border.all(color: AppColors.line), borderRadius: BorderRadius.circular(AppRadius.sm)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('勞健保試算', style: TextStyle(fontSize: AppType.body, fontWeight: AppFont.heading)),
        Text(src, style: muted),
        const SizedBox(height: 6),
        Text('勞保（${_n(c.laborGrade.toDouble())} 級）${ntd(c.labor.toDouble())}・健保（${_n(c.healthGrade.toDouble())} 級）${ntd(c.healthPerPerson.toDouble())}',
            style: const TextStyle(fontSize: AppType.body)),
        const SizedBox(height: 6),
        // 手機上放不下就換行（390 寬放四個選項會超出）
        Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('眷屬', style: muted),
          for (final n in const [0, 1, 2, 3])
            ChoiceChip(
              key: Key('ins-deps-$n'),
              label: Text('$n 人'),
              selected: _deps == n,
              onSelected: r.editable ? (_) => setState(() => _deps = n) : null,
            ),
        ]),
        if (_deps > 0) Text('眷屬健保 ${ntd(c.dependents(_deps).toDouble())}（每人跟本人一樣，最多算 3 人）', style: muted),
        CheckboxListTile(
          key: const Key('ins-employment'),
          value: _employment,
          onChanged: r.editable ? (v) => setState(() => _employment = v ?? true) : null,
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('扣就業保險（65 歲以上、外籍移工不扣）', style: TextStyle(fontSize: AppType.small)),
        ),
        if (c.raisedToFirst)
          Text(
              '${_n(widget.insured ?? r.baseAmount ?? 0)} 低於 ${widget.month.year} 年勞保第 1 級，勞保照 ${_n(c.laborGrade.toDouble())} 算（勞保局 1 月會主動調整）'
              '${widget.insured != null ? '，員工資料的投保級距記得一起改' : ''}',
              key: const Key('ins-raised'),
              style: muted),
        if (!c.verified)
          Text('${widget.month.year} 年的健保級距是照最低工資推的，健保署的表公告後會再核對', style: muted),
        Row(children: [
          Icon(same ? Icons.check_circle_outline : Icons.edit_note, size: 18, color: same ? AppColors.good : AppColors.warn),
          const SizedBox(width: 6),
          Expanded(
              child: Text(
                  same
                      ? '下面填的跟試算一樣'
                      : empty
                          ? '勞健保還沒填'
                          : _legacyIns && (_parse(_ins) ?? 0) != 0
                              ? '下面填的是舊的勞健保合計；改用試算會分開填、把舊的合計清掉'
                              : '下面填的跟試算不一樣（公司另有規定就照實際的填）',
                  style: TextStyle(color: same ? AppColors.muted : AppColors.warn, fontSize: AppType.small))),
          if (!same && r.editable)
            TextButton(
                key: const Key('ins-apply'), onPressed: () => _applyCalc(c), child: Text(empty ? '帶入試算' : '改用試算')),
        ]),
        if (!same && r.editable)
          Text('試算結果需按「儲存」才生效', style: muted),
      ]),
    );
  }

  static String _fmt(double? v) => v == null || v == 0 ? '' : _n(v);
  double? _parse(TextEditingController c) {
    final (decimals, max) = _rules[c]!;
    if (payrollNumberError(c.text, decimals: decimals, max: max) != null) return null;
    return double.tryParse(c.text.trim());
  }

  /// 各欄位的小數位數與上限，照 ops 0110 payroll_entries 欄位定義：
  /// 天數 numeric(4,1) 0–31；時數 0–744、加班 0–400（都要 0.5 的倍數）；金額 numeric(10,2)
  String? _error(TextEditingController c) {
    final (decimals, max) = _rules[c]!;
    final e = payrollNumberError(c.text, decimals: decimals, max: max);
    if (e != null) return e;
    final halfHour = (c == _qty && r.payType == 'hourly') || c == _ot1 || c == _ot2 ||
        (c != _lHolDays && _lsaCtrls.contains(c));
    if (halfHour && !isHalfHour(_parse(c) ?? 0)) return '請以半小時為單位，例如 4 或 4.5 小時';
    if (c == _lHolDays && (_parse(c) ?? 0) % 1 != 0) return '只能填整數天數（例如 1、2）';
    if (c == _emp && !isHalfHour(_parse(c) ?? 0)) return '請填整天或半天，例如 16、16.5';
    return null;
  }
  Map<TextEditingController, (int, int)> get _rules => {
    _qty: r.payType == 'daily' ? (1, 31) : (1, 744),
    _ot1: (1, 400),
    _ot2: (1, 400),
    _bonus: (2, 99999999),
    _ins: (2, 99999999),
    _ded: (2, 99999999),
    _att: (2, 99999999),
    _lab: (2, 99999999),
    _hea: (2, 99999999),
    _dep: (2, 99999999),
    _tax: (2, 99999999),
    _emp: (1, 31),
    _pen: (2, 99999999),
    _cut: (2, 99999999),
    _lOt1: (1, 400),
    _lOt2: (1, 400),
    _lR1: (1, 400),
    _lR2: (1, 400),
    _lR3: (1, 400),
    _lHol: (1, 400),
    _lHolDays: (1, 31),
  };

  /// 舊的「勞健保自付額」（合計）：只有已經填過的才顯示，之後分開填勞保、健保
  bool get _legacyIns => insuredPayType(r.payType) && r.insurance != 0;

  /// 這個人會用到的數字欄位（欄位、哪一類）
  List<(TextEditingController, String)> get _fields => [
        if (r.payType == 'daily') (_qty, '天數'),
        if (r.payType == 'hourly') (_qty, '時數'),
        if (r.payType == 'monthly') ...[(_emp, '天數'), (_ot1, '時數')],
        if (r.payType == 'monthly' && _lsa) (_ot2, '時數'),
        if (r.lsaApplies) ...[
          for (final c in [_lOt1, _lOt2, _lR1, _lR2, _lR3]) (c, '時數'),
          r.payType == 'daily' ? (_lHolDays, '天數') : (_lHol, '時數'),
        ],
        (_bonus, '金額'),
        (_att, '金額'),
        if (insuredPayType(r.payType)) ...[(_lab, '金額'), (_hea, '金額'), (_dep, '金額')],
        if (_hasPension) (_pen, '金額'),
        if (_hasCut) (_cut, '金額'),
        (_tax, '金額'),
        if (_legacyIns) (_ins, '金額'),
        (_ded, '金額'),
      ];

  /// 有欄位格式、小數位數、上限不對或時數不是 0.5 的倍數：停止試算、不能存。回傳要顯示的哪一類（時數／天數／金額）
  String? get _blocked {
    for (final (c, kind) in _fields) {
      if (_error(c) != null) return kind;
    }
    return null;
  }

  /// 畫面上現在填的其他項目（兩家店的日薪不扣勞健保）
  PayExtras get _extras {
    final ins = insuredPayType(r.payType);
    return PayExtras(
        attendanceBonus: _parse(_att) ?? 0,
        laborIns: ins ? _parse(_lab) ?? 0 : 0,
        healthIns: ins ? _parse(_hea) ?? 0 : 0,
        dependentsIns: ins ? _parse(_dep) ?? 0 : 0,
        incomeTax: _parse(_tax) ?? 0,
        cashPaid: r.extras.cashPaid, // 老闆 2026-11-20：領現金額移出畫面，原本的值不動
        items: _items);
  }

  bool get _lsa => r.otMode == 'lsa';

  /// 畫面上現在填的勞基法時數（不適用的人照原本存的，不會送出）。日薪不顯示時數、時薪不顯示天數，
  /// 那一格也照控制項讀（打開時是原本存的，「改回自動帶入的」會一起換；Codex 審查：不然改不回自動帶入）
  LsaHours get _lsaNow => !r.lsaApplies
      ? (r.lsaManual ? r.lsa : _autoNow ?? r.lsa) // 月薪只有國定假日：照選的算
      : LsaHours(
          ot1: _parse(_lOt1) ?? 0,
          ot2: _parse(_lOt2) ?? 0,
          rest1: _parse(_lR1) ?? 0,
          rest2: _parse(_lR2) ?? 0,
          rest3: _parse(_lR3) ?? 0,
          hol: _parse(_lHol) ?? 0,
          holDays: _parse(_lHolDays) ?? 0,
        );
  double? get _auto => r.payType == 'daily' ? r.autoDays : r.autoHours;

  // ---- 國定假日上班（ops 0360）：每一天選加倍發、不加發，或調到別天 ----
  /// 畫面上現在選的。從別的月份調過來的那一天不能在這裡改，照原本的；這個月自己調的看原本那天選什麼
  List<HolidayPay> get _holNow => [
        for (final h in r.holidays)
          if (h.from == null)
            _hol[h.day]!
          else if (h.from!.year != widget.month.year || h.from!.month != widget.month.month)
            h
      ];
  ({LsaHours hours, List<LsaDay> days})? get _classified => r.payDays.isEmpty
      ? null
      : classifyPayDays(widget.month, r.payDays, payType: r.payType, doubled: doubledDays(widget.month, _holNow));
  /// 照現在的選擇，班表分出來的加班、休息日、國定假日（舊草稿沒有每天的時數＝原本存的）
  LsaHours? get _autoNow => _classified?.hours.halfRounded() ?? r.lsaAuto;
  List<LsaDay> get _daysNow => _classified?.days ?? r.lsaDays;

  void _choose(HolidayPay h) {
    // 時薪、日薪：時數沒有手動改過才跟著換
    final follow = r.lsaApplies && _autoNow != null && _lsaSame(_autoNow!);
    setState(() {
      _hol[h.day] = h;
      if (follow) _setLsa(_autoNow!);
    });
  }

  Future<void> _chooseMove(HolidayPay h) async {
    bool ok(DateTime d) => !lsaHolidays.contains(DateTime(d.year, d.month, d.day));
    var start = h.moveTo ?? h.day.add(const Duration(days: 1));
    while (!ok(start)) {
      start = start.add(const Duration(days: 1));
    }
    final d = await showDatePicker(
        context: context,
        initialDate: start,
        firstDate: h.day.subtract(const Duration(days: 180)),
        lastDate: h.day.add(const Duration(days: 180)),
        selectableDayPredicate: ok,
        helpText: '${h.day.month}/${h.day.day} 調到哪一天');
    if (d != null && mounted) _choose(h.choose('move', DateTime(d.year, d.month, d.day)));
  }

  String _md(DateTime d) => '${d.month}/${d.day}（${_wd[d.weekday - 1]}）';

  /// 國定假日加發多少：只算國定假日那幾天（不含一週第 7 天的例假）。時數手動改過就不寫
  int? get _holAdd {
    if (r.lsaApplies && !(_autoNow != null && _lsaSame(_autoNow!))) return null;
    final hol = [for (final d in _daysNow) if (d.kind == 'hol') d];
    final hours = hol.fold<double>(0, (n, d) => n + (d.hours > 8 ? 8 : d.hours));
    return roundYuan(LsaHours(hol: hours, holDays: hol.length.toDouble())
        .halfRounded()
        .extra(payType: r.payType, base: r.baseAmount, otMode: r.otMode));
  }

  List<Widget> _holidayForm() {
    final add = _holAdd;
    return [
      Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 2),
        child: Row(children: [
          const Expanded(child: Text('國定假日上班', style: TextStyle(fontWeight: AppFont.heading))),
          if (add != null)
            Text(add == 0 ? ntd(0) : '＋${ntd(add)}', key: const Key('hol-add'), style: const TextStyle(fontFeatures: tabular)),
        ]),
      ),
      for (final h in _holNow)
        if (h.from != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text('${_md(h.day)}${h.from!.month}/${h.from!.day} ${h.name}調過來', style: TextStyle(color: AppColors.muted)),
          )
        else ...[
          Padding(padding: const EdgeInsets.only(top: 6), child: Text('${_md(h.day)}${h.name}')),
          Wrap(spacing: 6, children: [
            for (final c in const ['double', 'none'])
              ChoiceChip(
                  key: Key('hol-${h.day.month}-${h.day.day}-$c'),
                  label: Text(holidayChoiceLabel(c)),
                  selected: h.choice == c,
                  onSelected: r.editable ? (_) => _choose(h.choose(c)) : null),
            ChoiceChip(
                key: Key('hol-${h.day.month}-${h.day.day}-move'),
                label: Text(h.moveTo == null ? holidayChoiceLabel('move') : '調到 ${_md(h.moveTo!)}'),
                selected: h.choice == 'move',
                onSelected: r.editable ? (_) => _chooseMove(h) : null),
          ]),
        ],
      const SizedBox(height: 10),
    ];
  }

  // ---- 在職天數、勞退自提（ops 0360）----
  /// 現在用來算的在職天數（null＝整個月）；留空＝自動算的
  double? get _empNow {
    // 時薪只有自提會用到，不能在這裡改：照草稿存的（null＝整個月），還沒重新帶入就不拿最新的在職天數來算。
    // 自己加的自提這次拿掉了，資料庫存檔時才會照現在的到職日重算
    if (r.payType != 'monthly') return !_penBack ? r.employedDays : (widget.sched?.days ?? 0) == 0 ? null : widget.sched!.days;
    final v = _parse(_emp) ?? r.empDays;
    return v == null || (r.empDays == null && v >= 30) ? null : v;
  }

  /// 這次把自己加的那一筆自提拿掉了：改回自動算
  bool get _penBack => hasSelfPensionItem(r.extras.items) && !hasSelfPensionItem(_items);

  /// 整個月的自提：自己加了一筆自提的支出就不自動扣，拿掉了改回自動（資料庫存檔時也一樣）
  double? get _penMonth => hasSelfPensionItem(_items) ? null : (_penBack ? widget.pension : r.pensionMonth);
  bool get _hasPension => insuredPayType(r.payType) && (_penMonth != null || r.pensionOverride != null || _penManual);
  double get _penAuto => payrollPensionDue(r.payType, month: _penMonth, empDays: _empNow);

  /// 加、拿掉自己填的項目
  void _changeItems(void Function() change) => setState(() {
        change();
        if (!_penManual) _pen.text = _fmt(_penAuto);
      });
  double get _penNow => !_hasPension ? 0 : (_penManual ? _parse(_pen) ?? 0 : _penAuto);

  // ---- 請假扣薪（ops 0367）----
  bool get _hasCut => r.payType == 'monthly' && r.leave.any && r.baseAmount != null;
  double get _cutAuto => !_hasCut ? 0 : LeaveCut.auto(r.baseAmount!, sick: r.leave.sick, personal: r.leave.personal, empDays: _empNow);
  /// 手動改過的金額（跟自動算的一樣＝不算手動）
  double? get _cutOverride {
    if (!_hasCut || !_cutManual) return null;
    final v = _parse(_cut) ?? 0;
    return v == _cutAuto ? null : v;
  }
  LeaveCut get _leaveNow => LeaveCut.of(r.payType, r.baseAmount,
      sick: r.leave.sick, personal: r.leave.personal, empDays: _empNow, override: _cutOverride);

  /// 跟打開時不一樣的才存
  PayrollAdjust get _adjust {
    final emp = _empNow == r.empDays ? null : _empNow;
    final pen = !_penManual || _penNow == _penAuto ? null : _penNow;
    return PayrollAdjust(
        setEmpDays: r.payType == 'monthly' && emp != r.empDaysOverride,
        empDays: emp,
        setPension: _hasPension && pen != r.pensionOverride,
        pension: pen,
        setLeaveCut: _hasCut && _cutOverride != r.leave.override,
        leaveCut: _cutOverride,
        holidays: [
          for (final h in r.holidays)
            if (h.from == null && !_hol[h.day]!.sameChoice(h)) _hol[h.day]!
        ]);
  }

  bool _lsaSame(LsaHours x) {
    final n = _lsaNow;
    return n.ot1 == x.ot1 && n.ot2 == x.ot2 && n.rest1 == x.rest1 && n.rest2 == x.rest2 &&
        n.rest3 == x.rest3 && n.hol == x.hol && n.holDays == x.holDays;
  }

  void _setLsa(LsaHours x) {
    String t(double v) => v == 0 ? '' : _n(v);
    _lOt1.text = t(x.ot1);
    _lOt2.text = t(x.ot2);
    _lR1.text = t(x.rest1);
    _lR2.text = t(x.rest2);
    _lR3.text = t(x.rest3);
    _lHol.text = t(x.hol);
    _lHolDays.text = t(x.holDays);
  }

  bool _editedExtras = false;

  Future<void> _fillSchedule(ScheduleFill f) async {
    final next = r.lsaApplies ? f.lsa : null;
    var replace = next != null && !_lsaSame(next);
    if (next != null && replace && (_editedExtras || keepScheduleExtras(r))) {
      const labels = ['平日第 9–10 小時', '平日第 11 小時起', '休息日前 2 小時', '休息日第 3–8 小時', '休息日第 9 小時起', '國定假日時數', '國定假日天數'];
      final values = [next.ot1, next.ot2, next.rest1, next.rest2, next.rest3, next.hol, next.holDays];
      final fields = _lsaCtrls;
      final choice = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('也要更換已填的加給嗎？'),
          content: SingleChildScrollView(child: Text([
            '目前填的 → 班表',
            for (var i = 0; i < fields.length; i++)
              if (_error(fields[i]) != null || (_parse(fields[i]) ?? 0) != values[i])
                '${labels[i]}：${fields[i].text.isEmpty ? '0' : fields[i].text} → ${_n(values[i])}',
          ].join('\n'))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('改用班表加給')),
            FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('保留已填加給')),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      replace = choice;
    }
    setState(() {
      _qty.text = _n(f.value);
      if (replace && next != null) _setLsa(next);
    });
  }

  /// 沒有自動帶入值的日薪、時薪，可以帶入班表排的天數／時數（沒得帶＝null）
  ScheduleFill? get _fill => scheduleFill(payType: r.payType, auto: _auto, sched: widget.sched);

  @override
  void dispose() {
    for (final c in [_qty, _ot1, _ot2, _bonus, _ins, _ded, _att, _lab, _hea, _dep, _tax, _emp, _pen, _cut, _note, _reason, ..._lsaCtrls]) {
      c.dispose();
    }
    super.dispose();
  }

  /// 天數／時數：留空或跟自動帶入的一樣＝不算手動改（存 null，用帶入值；秘書 2026-11-15）
  double? get _override {
    final v = _parse(_qty);
    return v == null || v == _auto ? null : v;
  }

  /// 核准的加班（加班申請核准後自動帶入）；跟目前填的不一樣時可以一鍵改回
  Widget _approvedOt(PayrollRow r) {
    final a1 = r.autoOtHours ?? 0, a2 = r.autoOtHours2 ?? 0;
    final same = _lsa ? (_parse(_ot1) ?? 0) == a1 && (_parse(_ot2) ?? 0) == a2 : (_parse(_ot1) ?? 0) == a1 + a2;
    final text = a1 + a2 == 0
        ? '這個月沒有核准的加班'
        : _lsa
            ? '核准的加班：前 2 小時 ${_n(a1)}、第 3 小時起 ${_n(a2)} 小時'
            : '核准的加班 ${_n(a1 + a2)} 小時';
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(children: [
        Icon(same ? Icons.check_circle_outline : Icons.edit_note, size: 18, color: same ? AppColors.good : AppColors.warn),
        const SizedBox(width: 6),
        Expanded(
            child: Text(same ? '$text（自動帶入）' : '$text；目前填的不一樣，之後核准的不會自動帶入',
                style: TextStyle(color: same ? AppColors.muted : AppColors.warn, fontSize: AppType.small))),
        if (!same)
          TextButton(
              onPressed: () => setState(() {
                    _ot1.text = _fmt(_lsa ? a1 : a1 + a2);
                    _ot2.text = _fmt(_lsa ? a2 : 0);
                  }),
              child: const Text('改回核准的')),
      ]),
    );
  }

  static const _wd = ['一', '二', '三', '四', '五', '六', '日'];

  /// 時薪、日薪的平日加班、休息日、國定假日（ops 0283，必修 #7；只有依勞基法的店）
  List<Widget> _lsaForm() {
    final daily = r.payType == 'daily', a = _autoNow, days = _daysNow;
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);
    final now = _lsaNow;
    final same = a != null && now.sameAs(a);
    final extra = roundYuan(now.extra(payType: r.payType, base: r.baseAmount, otMode: r.otMode));
    final unit = daily ? '日薪÷8' : '時薪';
    return [

      Text(
          '上班${daily ? '天數' : '時數'}已經照${daily ? '日薪' : '時薪'}算過，這裡只算加發的部分。'
          '一天超過 8 小時算加班；週一到週日第 6 個上班日當休息日，第 7 個比照國定假日。',
          style: muted),
      if (days.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
              '${r.autoSource}帶入：${[for (final d in days) '${d.day.month}/${d.day.day}（${_wd[d.day.weekday - 1]}）${d.kind == 'work' && d.hours <= 8 ? '核准的加班，當天' : lsaDayKindLabel(d.kind)}${d.hours == 0 ? '' : ' ${_n(d.hours)} 小時'}'].join('、')}',
              key: const Key('lsa-days'),
              style: muted),
        ),
      _num(_lOt1, '平日加班：第 9–10 小時', helper: '$unit × ${daily ? '1.34' : '0.34（加發的部分）'}'),
      _num(_lOt2, '平日加班：第 11 小時起', helper: '$unit × ${daily ? '1.67' : '0.67（加發的部分）'}'),
      _num(_lR1, '休息日：前 2 小時', helper: '$unit × 0.34（加發的部分）'),
      _num(_lR2, '休息日：第 3–8 小時', helper: '$unit × 0.67（加發的部分）'),
      _num(_lR3, '休息日：第 9 小時起', helper: '$unit × ${daily ? '2.67' : '1.67（加發的部分）'}'),
      daily
          ? _num(_lHolDays, '國定假日上班天數', helper: '每天加發一天日薪')
          : _num(_lHol, '國定假日上班時數', helper: '加倍：每小時多發一份時薪，每天最多算 8 小時'),
      if (a != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(children: [
            Icon(same ? Icons.check_circle_outline : Icons.edit_note, size: 18, color: same ? AppColors.good : AppColors.warn),
            const SizedBox(width: 6),
            Expanded(
                child: Text(same ? '跟${r.autoSource}帶入的一樣' : '已手動調整，更新薪資時會保留',
                    style: TextStyle(color: same ? AppColors.muted : AppColors.warn, fontSize: AppType.small))),
            if (!same)
              TextButton(
                  key: const Key('lsa-reset'),
                  onPressed: () => setState(() {
                        _lOt1.text = _fmt(a.ot1);
                        _lOt2.text = _fmt(a.ot2);
                        _lR1.text = _fmt(a.rest1);
                        _lR2.text = _fmt(a.rest2);
                        _lR3.text = _fmt(a.rest3);
                        _lHol.text = _fmt(a.hol);
                        _lHolDays.text = _fmt(a.holDays);
                      }),
                  child: Text('改回${r.autoSource}帶入的')),
          ]),
        ),
      if (_blocked == null && extra != 0)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('這個月加發 ${ntd(extra)}（$lsaNote）', key: const Key('lsa-extra'), style: const TextStyle(fontSize: AppType.body)),
        ),
    ];
  }

  int? get _preview => payrollTotal(
        payType: r.payType,
        base: r.baseAmount,
        days: r.payType == 'daily' ? (_override ?? _auto) : null,
        hours: r.payType == 'hourly' ? (_override ?? _auto) : null,
        otHours: r.payType == 'monthly' ? _parse(_ot1) ?? 0 : r.otHours, // 日薪、固定加班費的店：核准的加班
        otHours2: r.payType == 'monthly' && _lsa ? _parse(_ot2) ?? 0 : 0,
        otMode: r.otMode,
        otRate: r.otRate,
        bonus: _parse(_bonus) ?? 0,
        insurance: _legacyIns ? _parse(_ins) ?? 0 : 0,
        deduction: _parse(_ded) ?? 0,
        extras: _extras,
        lsa: _lsaNow,
        empDays: _empNow,
        pensionSelf: _penNow,
        leaveCut: _leaveNow.amount,
      );

  /// 這個人會收到的薪資單：照畫面上現在的數字（改了還沒儲存的也算進去）
  PayrollSlip get _draftSlip => PayrollSlip(
        month: widget.month,
        storeName: widget.membership.storeName,
        personName: r.slipName,
        payType: r.payType,
        baseAmount: r.baseAmount,
        days: r.payType == 'daily' ? (_override ?? _auto) : r.days,
        hours: r.payType == 'hourly' ? (_override ?? _auto) : r.hours,
        otHours: r.payType == 'monthly' ? _parse(_ot1) ?? 0 : r.otHours, // 日薪、固定加班費的店：核准的加班
        otHours2: r.payType == 'monthly' && _lsa ? _parse(_ot2) ?? 0 : 0,
        otMode: r.otMode,
        otRate: r.otRate,
        bonus: _parse(_bonus) ?? 0,
        insurance: _legacyIns ? _parse(_ins) ?? 0 : 0,
        deduction: _parse(_ded) ?? 0,
        extras: _extras,
        lsa: _lsaNow,
        empDays: _empNow,
        pensionSelf: _penNow,
        leave: _leaveNow,
        leaveHours: r.payType == 'hourly' && _override == null ? r.leaveHours : 0,
        holidays: r.lsaManual || (r.lsaApplies && !(_autoNow != null && _lsaSame(_autoNow!))) ? const [] : _holDoubled,
        companyName: widget.companyName,
        note: _note.text.trim(),
        gross: _preview?.toDouble(),
        published: false,
      );

  /// 薪資單上寫日期用：真的有加倍的那幾天（調到別天的，那天有上班才算）
  List<HolidayPay> get _holDoubled {
    final worked = {for (final d in _daysNow) if (d.kind == 'hol') d.day};
    return [
      for (final h in _holNow)
        if (h.choice == 'double' && worked.contains(h.day))
          h
        else if (h.choice == 'move' && worked.contains(h.moveTo))
          HolidayPay(day: h.moveTo!, name: h.name, choice: 'double', from: h.day),
    ];
  }

  /// 「薪資單」分頁：發布前預覽員工會看到的那一張
  List<Widget> _slipTab() => [
        Text(
            _dirty
                ? '預覽含未儲存的修改。請回「修改」儲存。'
                : '發布後${r.slipName}才能看到這份薪資單。',
            style: TextStyle(color: _dirty ? AppColors.warn : AppColors.muted, fontSize: AppType.small)),
        const SizedBox(height: 10),
        if (_blocked != null)
          Text('$_blocked格式不對，先到「修改」分頁改好才能預覽', style: TextStyle(color: AppColors.bad))
        else
          PayslipCard(slip: _draftSlip),
        OutlinedButton.icon(
            onPressed: () => setState(() => _showSlip = false), icon: const Icon(Icons.edit_outlined, size: 18), label: const Text('修改')),
      ];

  /// 畫面上的數字跟存起來的不一樣（預覽要提醒還沒儲存）
  bool get _dirty {
    final s = PayrollSlip.fromPayrollRow(r, widget.month, widget.membership.storeName, companyName: widget.companyName);
    final d = _draftSlip;
    String sig(PayrollSlip x) => [
          x.days, x.hours, x.otHours + x.otHours2, x.bonus, x.insurance, x.deduction, x.extras.toJson(), x.lsa.toJson(),
          x.empDays, x.pensionSelf, x.leave.amount, (x.note ?? '').trim(), x.gross
        ].join('|');
    return sig(s) != sig(d) || !_adjust.isEmpty;
  }

  Future<void> _save() async {
    if (_blocked != null) return;
    // 扣的比發的多：說清楚是支出太多（掌櫃功能測試 #18：原本資料庫回「領現金額不能比實發金額多」，沒填領現的人看不懂）
    final g = _preview;
    if (g != null && g < 0) {
      showMessage(context, '支出合計不能比收入多（現在實發會變成 ${ntd(g.toDouble())}），請檢查扣款、勞健保', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final o = _override, adjust = _adjust;
      await AppScope.of(context).repo.savePayrollEntry(widget.membership.storeId, r.personId, widget.month,
          days: r.payType == 'daily' ? o : null,
          hours: r.payType == 'hourly' ? o : null,
          otHours: r.payType == 'monthly' ? _parse(_ot1) ?? 0 : 0,
          otHours2: r.payType == 'monthly' && _lsa ? _parse(_ot2) ?? 0 : 0,
          bonus: _parse(_bonus) ?? 0,
          insurance: _legacyIns ? _parse(_ins) ?? 0 : 0,
          deduction: _parse(_ded) ?? 0,
          extras: _extras,
          lsa: r.lsaApplies ? _lsaNow : null,
          adjust: adjust.isEmpty ? null : adjust,
          note: _note.text.trim().isEmpty ? null : _note.text.trim(),
          reason: _reason.text.trim().isEmpty ? null : _reason.text.trim(),
          expectUpdatedAt: r.updatedAtRaw);
      if (mounted) Navigator.pop(context, true);
    } on StaleWrite catch (st) {
      // 打開之後被改過（別的主管核准了加班、補登重算；GPT CR-HR-03）：沒存，關掉讓清單重讀
      if (mounted) setState(() => _saving = false);
      if (mounted && await showStaleDialog(context, st, reloadLabel: '關掉重新打開') && mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  Widget _num(TextEditingController c, String label, {String? helper}) => NumberField(
        controller: c,
        enabled: r.editable,
        decimals: true,
        keepInvalid: true,
        onChanged: (_) => setState(() {
          if (_lsaCtrls.contains(c)) _editedExtras = true;
          if (c == _pen) _penManual = true;
          if (c == _cut) _cutManual = true;
          // 自提、請假扣薪沒有手動改過：跟著在職天數重算
          if (c == _emp && _hasPension && !_penManual && _error(_emp) == null) _pen.text = _fmt(_penAuto);
          if (c == _emp && _hasCut && !_cutManual && _error(_emp) == null) _cut.text = _fmt(_cutAuto);
        }),
        decoration: InputDecoration(
            labelText: label, helperText: helper, helperMaxLines: 3, errorText: _error(c), errorMaxLines: 2),
      );

  Widget _ro(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(color: AppColors.muted)),
          const SizedBox(width: 16),
          Expanded(child: Text(value, textAlign: TextAlign.right)),
        ]),
      );

  Widget _head(String text) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 2),
        child: Text(text, style: TextStyle(color: AppColors.primary, fontSize: AppType.small, fontWeight: AppFont.heading)),
      );

  /// 自訂項目：新增一項（收入或支出、名稱、金額）
  Future<void> _addItem(bool income) async {
    final name = TextEditingController(), amount = TextEditingController();
    String? err;
    bool? advance; // 沒按過＝看名稱（預支、借支先勾好）
    final item = await showDialog<PayItem>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text(income ? '新增收入項目' : '新增支出項目'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: name,
                autofocus: true,
                maxLength: payItemLabelMax,
                onChanged: (_) => set(() {}),
                decoration: InputDecoration(labelText: '項目名稱', hintText: income ? '例如：交通津貼' : '例如：制服費、預支薪水')),
            NumberField(
                controller: amount,
                decimals: true,
                keepInvalid: true,
                onChanged: (text) => set(() => err = payrollNumberError(text, decimals: 2, max: 9999999)),
                decoration: InputDecoration(labelText: '金額', errorText: err, errorMaxLines: 2)),
            // 原本只有「支出」一種：扣回預支也當成少付薪水，人事成本就少算了（D-11）
            if (!income)
              CheckboxListTile(
                  key: const Key('pay-item-advance'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: advance ?? PayItem.looksAdvance(name.text),
                  onChanged: (v) => set(() => advance = v),
                  title: const Text('這是預支的薪水'),
                  subtitle: Text('之前先給過了，這個月扣回來；人事成本照算', style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('取消')),
            FilledButton(
                onPressed: () {
                  final e = name.text.trim().isEmpty
                      ? '請填項目名稱'
                      : payrollNumberError(amount.text, decimals: 2, max: 9999999) ??
                          ((double.tryParse(amount.text.trim()) ?? 0) <= 0 ? '金額要大於 0' : null);
                  if (e != null) return set(() => err = e);
                  Navigator.pop(
                      d,
                      PayItem(
                          income: income,
                          label: name.text.trim(),
                          amount: double.parse(amount.text.trim()),
                          advance: !income && (advance ?? PayItem.looksAdvance(name.text))));
                },
                child: const Text('新增')),
          ],
        ),
      ),
    );
    // 不在這裡 dispose：對話框關閉動畫還會用到這兩個輸入框（跟其他對話框一樣交給回收）
    if (item != null && mounted) _changeItems(() => _items.add(item));
  }

  /// 自訂項目（收入或支出那一邊）：每一項可以拿掉；最多 [payItemsMax] 項
  List<Widget> _itemRows(bool income) => [
        for (final i in _items)
          if (i.income == income)
            Row(children: [
              Expanded(
                  child: Text.rich(TextSpan(text: i.label, children: [
                if (i.advance) TextSpan(text: '　預支，人事成本照算', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ]))),
              Text(income ? ntd(i.amount) : ntdLess(i.amount)),
              IconButton(
                  tooltip: '拿掉「${i.label}」',
                  onPressed: () => _changeItems(() => _items.remove(i)),
                  icon: const Icon(Icons.close, size: 20)),
            ]),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
              onPressed: _items.length >= payItemsMax ? null : () => _addItem(income),
              icon: const Icon(Icons.add, size: 18),
              label: Text(income ? '自己加一個收入項目' : '自己加一個支出項目')),
        ),
      ];

  /// 已發布：清楚的唯讀文字（不是整片灰掉的輸入框）
  Widget _readOnly() {
    final unit = r.payType == 'daily' ? '天' : '小時';
    final q = r.payType == 'daily' ? r.days : r.hours;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(border: Border.all(color: AppColors.warn), borderRadius: BorderRadius.circular(8)),
        child: Row(children: [
          Icon(Icons.lock_outline, color: AppColors.warn, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text('已發布，無法編輯（要改請老闆重新開啟這個月）', style: TextStyle(color: AppColors.warn))),
        ]),
      ),
      const SizedBox(height: 8),
      if (r.payType != 'monthly')
        _ro(r.payType == 'daily' ? '上班天數' : '上班時數',
            '${_n(q ?? 0)} $unit${_auto == null ? '' : (q == _auto ? '（${r.autoSource}帶入）' : '（已手動調整，原始帶入 ${_n(_auto!)} $unit）')}'),
      if (r.payType == 'monthly') ...[
        if (r.employedDays case final d? when d < 30) _ro('在職天數', '${_n(d)} 天'),
        if (_lsa) ...[
          _ro('加班時數（前 2 小時 ×1.34）', '${_n(r.otHours)} 小時'),
          _ro('加班時數（第 3 小時起 ×1.67）', '${_n(r.otHours2)} 小時'),
        ] else
          _ro('加班時數', '${_n(r.otHours + r.otHours2)} 小時 × ${_n(r.otRate)} 元'),
      ],
      const Divider(height: 24),
      PayslipCard(
          slip: PayrollSlip.fromPayrollRow(r, widget.month, widget.membership.storeName, companyName: widget.companyName)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if (!r.editable) {
      return Scaffold(appBar: AppBar(title: Text('${r.name}・${widget.month.month} 月')), body: _readOnly());
    }
    final unit = r.payType == 'daily' ? '天' : '小時';
    final g = _preview;
    return UnsavedGuard(dirty: () => _snap() != _start, busy: _saving, child: Scaffold(
      appBar: AppBar(title: Text('${r.name}・${widget.month.month} 月')),
      body: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('薪資單'), icon: Icon(Icons.receipt_long_outlined)),
                ButtonSegment(value: false, label: Text('修改'), icon: Icon(Icons.edit_outlined)),
              ],
              selected: {_showSlip},
              onSelectionChanged: (v) => setState(() => _showSlip = v.first),
            ),
            const SizedBox(height: 12),
            if (_showSlip) ..._slipTab() else ..._form(unit),
          ]),
        ),
        if (!_showSlip)
          SafeArea(top: false, child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              // 數字格式不對時不顯示新的試算，避免使用者把部分數字誤認為實發。
              _blocked != null
                  ? Text('實際入帳金額：$_blocked格式待修正，暫不計算',
                      style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading, color: AppColors.bad))
                  : Text('實際入帳金額 ${g == null ? '—' : ntd(g)}',
                      style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
              const SizedBox(height: 6),
              FilledButton(
                  onPressed: _saving || _blocked != null ? null : _save, child: Text(_saving ? '儲存中…' : '儲存')),
            ]),
          )),
      ]),
    ));
  }

  List<Widget> _form(String unit) => [
        if (widget.editInsurance && _calcNow != null) _insuranceCard(),
        InfoLine(
            text: '${payrollTypeLabel(r.payType)} ${r.baseAmount == null ? '（沒有薪資）' : ntd(r.baseAmount!)}',
            icon: Icons.payments_outlined,
            detail: '到「⋯ → 員工」改薪資後，回上一頁按「照班表自動帶入薪資」。'),
        if (r.payType != 'monthly')
          _num(_qty, r.payType == 'daily' ? '上班天數' : '上班時數',
              helper: _auto == null
                  ? (r.payType == 'hourly' ? '手動填，0.5 小時的倍數' : '手動填')
                  : r.scheduleBased && r.approvedOt > 0
                      ? (r.payType == 'hourly'
                          ? '班表 ${_n(_auto! - r.approvedOt)} 小時${r.leaveHours > 0 ? '（含特休 ${_n(r.leaveHours)} 小時）' : ''}＋核准的加班 ${_n(r.approvedOt)} 小時。留空就用這個數字。'
                          : '班表 ${_n(_auto!)} 天。核准的加班 ${_n(r.approvedOt)} 小時另外照加班算。')
                      : r.scheduleBased
                      ? '留空會使用班表帶入的 ${_n(_auto!)} $unit${r.payType == 'hourly' ? '（全月合計取到半小時${r.leaveHours > 0 ? '，含特休 ${_n(r.leaveHours)} 小時' : ''}）' : '（含有薪特休）'}。手動調整會保留紀錄。'
                      : '留空會使用打卡帶入的 ${_n(_auto!)} $unit（只算已確認的${r.payType == 'hourly' ? '，每段四捨五入到半小時' : ''}）；改了會保留原始值和修改紀錄'),
        if (r.payType != 'monthly' && _auto != null && _override != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
                onPressed: () => setState(() => _qty.text = _n(_auto!)), child: Text('改回${r.autoSource}帶入的 ${_n(_auto!)} $unit')),
          ),
        // 沒有自動值的舊草稿仍可逐人帶入班表（填的跟班表一樣就不用再出現）
        if (_fill case final f? when _parse(_qty) != f.value || (r.lsaApplies && f.lsa != null && !_lsaSame(f.lsa!))) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
                key: const Key('payroll-fill-schedule'),
                onPressed: () => _fillSchedule(f),
                icon: const Icon(Icons.event_note_outlined, size: 18),
                label: Text('帶入班表的 ${_n(f.value)} $unit${r.lsaApplies && f.lsa != null && !_lsaSame(f.lsa!) ? '（含加給）' : ''}')),
          ),
          if (f.exact != null || f.untimed > 0)
            Text(
                [
                  if (f.exact != null) '班表排 ${_n(f.exact!)} 小時，取到半小時',
                  if (f.untimed > 0) '另外有 ${f.untimed} 班沒設時間，沒算進來',
                ].join('；'),
                style: TextStyle(color: f.untimed > 0 ? AppColors.warn : AppColors.muted, fontSize: AppType.small)),
        ],
        if (r.payType == 'monthly')
          _num(_emp, '在職天數',
              helper: r.empDays == null ? '做滿整個月就留空' : '到職日、最後工作日算出來 ${_n(r.empDays!)} 天'),
        if (_lsa && r.holidays.isNotEmpty) ..._holidayForm(),
        if (r.lsaApplies)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('加班、休息日與假日加給'),
            subtitle: Text('${_lsaCtrls.any((c) => _error(c) != null) ? '請展開修正時數' : ntd(roundYuan(_lsaNow.extra(payType: r.payType, base: r.baseAmount, otMode: r.otMode)))}・$lsaNote'),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: _lsaForm(),
          ),
        if (r.payType == 'monthly') ...[
          if (_lsa) ...[
            _num(_ot1, '加班時數：每次前 2 小時（×1.34）'),
            _num(_ot2, '加班時數：每次第 3 小時起（×1.67）'),
          ] else
            _num(_ot1, '加班時數', helper: '× ${_n(r.otRate)} 元／小時'),
          // ops 0127：核准的加班自動帶入；手動改過的不會被蓋掉，可以一鍵改回
          if (r.autoOtHours != null) _approvedOt(r),
        ],
        _head('收入（有填金額的才會出現在薪資單上）'),
        _num(_att, '全勤獎金'),
        _num(_bonus, '獎金'),
        ..._itemRows(true),
        _head('支出'),
        // 班表上劃了病假、事假（ops 0367）
        if (_hasCut) ...[
          _num(_cut, '請假扣薪', helper: '班表上${r.leave.days}。事假扣一天、病假扣半天的薪水，可以改'),
          if (_cutOverride != null && _error(_cut) == null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                  key: const Key('leave-cut-reset'),
                  onPressed: () => setState(() {
                        _cutManual = false;
                        _cut.text = _fmt(_cutAuto);
                      }),
                  child: Text('改回自動算的 ${ntd(_cutAuto)}')),
            ),
        ] else if (r.leave.any)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('班表上${r.leave.days}。${payrollTypeLabel(r.payType)}請假那天本來就沒有算，不另外扣。',
                key: const Key('leave-note'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
        if (insuredPayType(r.payType)) ...[
          if (!widget.editInsurance && _calcNow != null) _insuranceCard(),
          _num(_lab, '勞保費（自付）',
              helper: _calc != null
                  ? '可以照上面的試算，也可以照投保單位的金額改；新月份會先帶上個月的'
                  : '照投保單位的金額手動填；勞保、健保、眷屬健保新月份會先帶上個月的'),
          _num(_hea, '健保費（自付）'),
          _num(_dep, '眷屬健保費'),
          if (_hasPension) ...[
            _num(_pen, '勞退自提'),
            if (_penManual && _penNow != _penAuto && _error(_pen) == null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                    key: const Key('pension-reset'),
                    onPressed: () => setState(() {
                          _penManual = false;
                          _pen.text = _fmt(_penAuto);
                        }),
                    child: Text('改回照自提率算的 ${ntd(_penAuto)}')),
              ),
          ],
        ],
        _num(_tax, '所得稅（代扣）'),
        if (_legacyIns) _num(_ins, '勞健保自付額（舊的合計欄位）', helper: '之後請分開填勞保、健保；這一格改成空白就不會再出現'),
        _num(_ded, '其他扣項'),
        ..._itemRows(false),
        TextField(controller: _note, enabled: r.editable, maxLength: 200, decoration: const InputDecoration(labelText: '備註（薪資單上看得到）')),
        TextField(controller: _reason, enabled: r.editable, maxLength: 200, decoration: const InputDecoration(labelText: '修改原因（記在修改紀錄，可空白）')),

      ];
}

/// 我的薪資單（員工本人：綁定經老闆確認、老闆或店長已發布的月份）
class MyPayslipsScreen extends StatefulWidget {
  const MyPayslipsScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<MyPayslipsScreen> createState() => _MyPayslipsScreenState();
}

class _MyPayslipsScreenState extends State<MyPayslipsScreen> {
  late Future<List<PayrollSlip>> _future = AppScope.of(context).repo.myPayslips(widget.membership.storeId);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('我的薪資單')),
        body: FutureBuilder<List<PayrollSlip>>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) {
              return ErrorView(
                  message: friendlyError(snap.error!),
                  onRetry: () => setState(() => _future = AppScope.of(context).repo.myPayslips(widget.membership.storeId)));
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            if (snap.data!.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: InfoLine(text: '還沒有發布的薪資單', icon: Icons.receipt_long_outlined, detail: '老闆或店長發布那個月的薪資後，這裡就看得到。'),
              );
            }
            return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              for (final s in snap.data!) PayslipCard(slip: s),
            ]);
          },
        ),
      );
}

/// 薪資單的表格（老闆 2026-11-17 指定的格式）：分「收入／支出」兩欄、有金額才列；
/// 下面收入合計／支出合計、實際入帳金額、備註欄（領現金額老闆 2026-11-20 移出）。
class PayslipTable extends StatelessWidget {
  const PayslipTable({super.key, required this.slip});
  final PayrollSlip slip;

  static String _m(double v) => ntd(v.round());

  Widget _column(String head, List<SlipLine> lines, String totalLabel, double total) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(head, style: TextStyle(color: AppColors.primary, fontSize: AppType.small, fontWeight: AppFont.heading)),
          const SizedBox(height: 4),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.label),
                    if (l.detail.isNotEmpty) Text(l.detail, style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
                  ]),
                ),
                const SizedBox(width: 6),
                Text(_m(l.amount)),
              ]),
            ),
          if (lines.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text('—', style: TextStyle(color: AppColors.muted))),
          const Spacer(),
          const Divider(height: 16),
          Row(children: [
            Expanded(child: Text(totalLabel, style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
            Text(_m(total), style: const TextStyle(fontWeight: AppFont.heading)),
          ]),
        ],
      );

  Widget _total(String label, String value, {bool big = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(label, style: TextStyle(fontWeight: big ? AppFont.heading : null))),
          Text(value, style: big ? const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading) : null),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: _column('收入', slip.incomeLines(), '收入合計', slip.incomeTotal)),
          const VerticalDivider(width: 24),
          Expanded(child: _column('支出', slip.deductionLines(), '支出合計', slip.deductionTotal)),
        ]),
      ),
      // 時薪、日薪的勞基法加成（ops 0283）：金額旁邊一定寫是試算
      // 國定假日給店家自己決定，不寫提醒（老闆 2026-12-23）
      if (slip.lsaLines().any((l) => l.label != '國定假日加倍'))
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('平日加班、休息日出勤：$lsaNote',
              key: const Key('lsa-note'), style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
        ),
      const Divider(height: 20),
      _total('實際入帳金額', slip.gross == null ? '—' : ntd(slip.gross!.round()), big: true),
      // 備註欄：一定有這一欄，沒寫就空著（老闆 2026-11-18）
      const Divider(height: 20),
      Text('備註', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      const SizedBox(height: 2),
      Text(slip.note == null || slip.note!.trim().isEmpty ? '—' : slip.note!,
          style: TextStyle(color: slip.note == null || slip.note!.trim().isEmpty ? AppColors.muted : null)),
    ]);
  }
}

/// 一張薪資單：抬頭（公司登記全名）、年月、姓名（全名）、收入／支出、備註。員工直接在 App 看（老闆 2026-11-18 拿掉列印）
class PayslipCard extends StatelessWidget {
  const PayslipCard({super.key, required this.slip});
  final PayrollSlip slip;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(slip.title, textAlign: TextAlign.center, style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
            Text('${slip.month.year} 年 ${slip.month.month} 月薪資單', textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text('姓名：${slip.personName}'),
            const Divider(height: 20),
            PayslipTable(slip: slip),
          ]),
        ),
      );
}
