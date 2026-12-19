import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../config.dart';
import '../data/insurance.dart';
import '../data/min_wage.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/staff_order.dart';
import '../data/store_features.dart';
import '../theme.dart';
import '../widgets/stale_dialog.dart';
import '../widgets/number_field.dart';
import '../widgets/common.dart';
import '../widgets/read_only.dart';
import '../widgets/unsaved_guard.dart';
import 'attendance_check_screen.dart' show editShiftMarkTimes;
import 'payroll_settings_screen.dart';
import '../services/payroll_export.dart' as px;
import '../services/pl_export.dart' as pl;

/// 薪資（老闆、店長；ops 0110）：每月帶入薪率與打卡時數 → 逐人填獎金、勞健保、加班 → 發布給員工看薪資單。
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
  final bool attendanceEnabled; // 有開打卡的店：時數、天數從已確認的出勤帶入
  final Future<void> Function()? onOpenStaff; // 缺薪率時「前往員工資料」
  /// 勞健保照投保級距試算（修改清單 #59，老闆 2026-12-06：只在公版）
  final bool insuranceCalc;
  /// 打開時看哪個月（帳務分頁帶過來）；空白＝上個月
  final DateTime? initialMonth;
  @override
  State<PayrollScreen> createState() => _PayrollScreenState();
}

String _n(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(v * 10 % 1 == 0 ? 1 : 2);

/// 勞健保試算（修改清單 #59）：員工資料填的投保級距；沒填的月薪制照月薪推級距；日薪制不扣勞健保
InsuranceCalc? insuranceCalcFor(DateTime month, PayrollRow r, double? insured) {
  if (r.payType == 'daily') return null;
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
typedef _MonthData = ({
  DateTime month,
  PayrollSettings settings,
  PayrollReport report,
  List<PayrollRow> rows,
  PayrollEstimate? estimate,
  Map<String, double?>? insured,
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

  Future<_MonthData> _load() async {
    final repo = AppScope.of(context).repo;
    final m = _month;
    final r = await Future.wait([
      repo.payrollSettings(_store),
      repo.payrollReport(_store, m),
      repo.payrollMonth(_store, m),
      repo.payrollEstimate(_store, m).then<PayrollEstimate?>((v) => v, onError: (_) => null),
      // 公版：這個月適用的投保級距（勞健保試算；照薪率歷史挑，不拿最新的，Codex P2）；讀不到不影響其他部分
      if (widget.insuranceCalc)
        repo.storePayRates(_store).then<Map<String, double?>?>(
            (v) => {for (final e in v.entries) e.key: insuredOn(e.value, m)},
            onError: (_) => null),
    ]);
    var report = r[1] as PayrollReport;
    var rows = r[2] as List<PayrollRow>;
    var estimate = r[3] as PayrollEstimate?;
    // 草稿寫「缺少薪資」：先自動重新帶入一次（公版實測 12/9：薪資明明設好了，要自己按「重新帶入」才正常）。
    // 重新帶入不動手動填的天數、時數、獎金、勞健保；帶完還缺才是真的沒設薪資
    // 鑰匙帶上「預估裡有薪率的人」：缺薪資的人之後補上時薪，回來會再自動帶一次（GPT63U #03：
    // 補了時薪 250，預估寫 1,000，草稿卻還是 0 人、不能發布）
    final autoKey = payrollAutoPrepareKey(_store, m, estimate);
    if (report.status != null && !report.published && (report.missingRate > 0 || report.missingNames.isNotEmpty) &&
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
      settings: r[0] as PayrollSettings,
      report: report,
      // 正職在前（2026-11-28）；沒有薪資資料、不計薪的照舊放後面
      rows: fullTimeFirst(rows, (x) => x.kind == 'full', group: (x) => (x.missingRate, x.exempt)),
      estimate: estimate,
      insured: r.length > 4 ? r[4] as Map<String, double?>? : null,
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
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final f in facts)
              Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(f, style: const TextStyle(fontWeight: AppFont.heading))),
            if (facts.isNotEmpty) const SizedBox(height: 8),
            if (warns.isNotEmpty) ...[
              Text('發布前請確認：', key: const Key('payroll-publish-warns'), style: TextStyle(color: AppColors.warn, fontWeight: AppFont.heading)),
              for (final w in warns)
                Padding(padding: const EdgeInsets.only(top: 2), child: Text('・$w', style: TextStyle(color: AppColors.warn))),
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

  Future<void> _prepare(DateTime month, bool again) async {
    if (again &&
        !await _confirm(
            '重新帶入',
            '重新帶入薪資、計薪方式${widget.attendanceEnabled ? '和打卡時數' : '（這家店沒開打卡，時數、天數不會從班表帶，要自己填）'}。手動填的天數、時數、獎金、勞健保、加班時數都不會動。',
            '重新帶入')) {
      return;
    }
    await _run(() => _repo.preparePayroll(_store, month), again ? '已重新帶入' : '已建立 ${month.month} 月薪資');
  }

  /// 發布前彙總：店別、年月、計薪人數、不計薪人數；總額只給老闆看（店長看不到總額，避免反推自己的薪水）
  /// 一次帶入班表時數（BIZ-1218 #17）：先列出誰、從多少改成多少，確認才存；手動改過的不在名單上
  Future<void> _batchFill(_MonthData d) async {
    final list = batchScheduleFills(d.rows, d.estimate);
    if (list.isEmpty) return;
    String n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('照班表一次帶入'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final x in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                    '${x.row.name}：${n((x.row.payType == 'daily' ? x.row.days : x.row.hours) ?? 0)} → ${n(x.fill.value)} '
                    '${x.row.payType == 'daily' ? '天' : '小時'}${x.fill.untimed > 0 ? '（${x.fill.untimed} 班沒設時間，沒算進去）' : ''}'),
              ),
            const SizedBox(height: 6),
            Text('手動改過時數、天數的人不在這裡。未填的加給會照班表帶入，已手填的加給會保留。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
        ),
        actions: [
          TextButton(key: const Key('payroll-batch-back'), onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
          FilledButton(key: const Key('payroll-batch-go'), onPressed: () => Navigator.pop(c, true), child: Text('帶入 ${list.length} 人')),
        ],
      ),
    );
    if (ok != true || !mounted || _busy) return;
    final repo = AppScope.of(context).repo;
    var done = 0;
    // 存的時候整頁的按鈕都停用（Codex P2：中途按發布或改別人，會只發布一半、或被這裡蓋掉）
    setState(() => _busy = true);
    try {
      for (final x in list) {
        final r = x.row;
        final version = r.updatedAtRaw;
        if (version == null || version.isEmpty) throw const StaleWrite('讀不到薪資版本，請重讀後再試。');
        await repo.savePayrollEntry(widget.membership.storeId, r.personId, d.month,
            expectUpdatedAt: version,
            days: r.payType == 'daily' ? x.fill.value : null,
            hours: r.payType == 'hourly' ? x.fill.value : null,
            bonus: r.bonus,
            insurance: r.payType == 'daily' ? 0 : r.insurance,
            deduction: r.deduction,
            extras: r.extras,
            // CR-HR-01：照班表帶入時，加給也照班表（手動改過加給的不蓋）
            lsa: !r.lsaApplies ? null : (!keepScheduleExtras(r) && x.fill.lsa != null ? x.fill.lsa : r.lsa),
            note: r.note,
            reason: '照班表一次帶入');
        done++;
      }
      if (mounted) showMessage(context, '已照班表帶入 $done 人', top: true);
    } catch (e) {
      if (mounted) {
        final saved = list.take(done).map((x) => x.row.name).join('、');
        final pending = list.skip(done).map((x) => x.row.name).join('、');
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('整批帶入已停止'),
            content: SingleChildScrollView(child: Text([
              e is StaleWrite ? e.message : friendlyError(e),
              if (done > 0) '已存 $done 人：$saved',
              '未確認存入或尚未處理：$pending',
              '請重讀後確認薪資再帶入。',
            ].join('\n\n'))),
            actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('重讀'))],
          ),
        );
      }
    } finally {
      markOverviewDataChanged();
      if (mounted) {
        setState(() => _busy = false);
        _reload();
      }
    }
  }

  Future<void> _publish(_MonthData d) async {
    final month = d.month, r = d.report;
    if (!await _confirm('發布 ${month.month} 月薪資', '發布後員工看得到自己的薪資單，而且不能再改（要改得請老闆重新開啟）。', '發布', facts: [
      '店別：${widget.membership.storeName}',
      '年月：${month.year} 年 ${month.month} 月',
      '計薪人數：${r.people} 人',
      '不計薪人數：${d.rows.where((x) => x.exempt).length} 人',
      if (_owner && r.total != null) '薪資總額：${ntd(r.total!)}',
    ], warns: payrollPublishWarnings(month, bizToday(), d.rows, d.estimate))) {
      return;
    }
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
                '要恢復：回到薪資清單點他的名字，按「取消不計薪」，有薪資後再按「重新帶入」。'
                '要領薪的人請不要設，改到「員工資料」點人新增薪資。'
            : '取消後這個人回到應計薪名單（之後每個還沒發布的月份都算），要有薪資、按「重新帶入」後才能發布。',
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
          Expanded(child: Text('${month.month} 月薪資預估（照班表）', style: TextStyle(color: AppColors.muted))),
          if (e.published) Text('已發布', style: TextStyle(color: AppColors.good, fontSize: AppType.small)),
        ]),
        const SizedBox(height: 2),
        Text(ntd(e.total), style: const TextStyle(fontSize: AppType.display, fontWeight: AppFont.figure, fontFeatures: tabular)),
        if (e.actualTotal != null)
          Text('實際應發 ${ntd(e.actualTotal!)}',
              style: TextStyle(color: AppColors.good, fontSize: AppType.small, fontFeatures: tabular)),
        const SizedBox(height: 10),
        Row(children: [part('monthly', '月薪'), part('daily', '日薪'), part('hourly', '時薪')]),
        const SizedBox(height: 10),
        Text('應發＝扣勞健保前。月薪算整月，日薪、時薪照班表的天數、時數；月份過完、薪資有填的改用填的；發布後改用實際應發。',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
        if (_owner)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text('總覽的人事薪資沒手動填時，自動用${e.published ? '實際應發' : '這個數字'}。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
          ),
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
                    ? '有 ${e.untimed} 班沒有設時間，沒算進時數。設好之後會自動算進來。'
                    : '有 ${e.untimed} 班沒有設時間，沒算進時數。到「出勤管理 → 比對班表 → 班的時間」設定後會自動算進來。',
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
                              if ((r.extra ?? 0) != 0) '獎金、加班等 ＋${ntd(r.extra!)}',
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

  /// locked：載入中（切月、重新整理）或正在做事，所有按鈕都先停用
  Widget _summary(_MonthData d, bool locked) {
    final r = d.report, s = d.settings, rows = d.rows, month = d.month;
    final hidden = rows.any((x) => x.hidden);
    final missing = r.missingNames.isNotEmpty || r.missingRate > 0;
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
    // insGuess：月薪制沒填投保級距，先照月薪推級距試算的人（第四份報告 Q26：原本不提醒）；日薪本來就不扣勞健保，不列
    final insDiff = <PayrollRow>[], insNone = <PayrollRow>[], insGuess = <PayrollRow>[];
    if (ins != null && !r.published && insuranceTableOn(month) != null) {
      for (final x in rows) {
        if (x.hidden || !x.editable || x.missingRate || x.exempt || x.payType == 'daily' || x.insurance != 0) continue;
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
          Text(r.published ? '已發布' : '草稿', style: TextStyle(color: r.published ? AppColors.good : AppColors.warn)),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 24, runSpacing: 8, children: [
          // 一個要計薪的人都沒有：不是「待補齊」（實測 1210 #26）
          _figure('薪資總計', r.total != null ? ntd(r.total!) : (hidden ? '—' : r.people == 0 && !missing ? '這個月沒有要計薪的人' : '待補齊薪資資料')),
          if (r.costTotal != null) _figure('人事成本', ntd(r.costTotal!)),
          _figure('營業額', r.revenue != null ? ntd(r.revenue!) : '—'),
          _figure('人事成本率', pct(r.costRate)),
        ]),
        // 第四份報告 Q03（ops 0208）：成本率改用人事成本，寫清楚算了什麼、沒算什麼
        if (r.costTotal != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('薪資總計＝實際入帳；人事成本＝實際入帳＋代扣的勞健保、所得稅（不含雇主負擔的勞健保、6% 勞退）',
                key: const Key('payroll-cost-note'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
        if (hidden)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('不含你自己那一列，看不到總計和成本率；其他人合計 ${ntd(r.visibleTotal ?? 0)}',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
        // 一次帶入班表的時數、天數（BIZ-1218 #17）：手動改過的不動
        if (!r.published && batchScheduleFills(d.rows, d.estimate).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ReadOnlyGate(
              label: '照班表一次帶入',
              child: OutlinedButton.icon(
                key: const Key('payroll-batch-fill'),
                onPressed: locked ? null : () => _batchFill(d),
                icon: const Icon(Icons.playlist_add_check, size: 18),
                label: Text('照班表一次帶入（${batchScheduleFills(d.rows, d.estimate).length} 人）'),
              ),
            ),
          ),
        // 班表有排、草稿是 0（GPT63D-04）：寫出差多少、怎麼補；發布前的確認也會再列一次
        if (!r.published && payrollScheduleGaps(d.rows, d.estimate).isNotEmpty)
          Padding(
            key: const Key('payroll-schedule-gaps'),
            padding: const EdgeInsets.only(top: 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('草稿跟班表對不起來', style: TextStyle(color: AppColors.warn, fontSize: AppType.small, fontWeight: AppFont.heading)),
              for (final g in payrollScheduleGaps(d.rows, d.estimate))
                Text(g, style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
              Text(
                  widget.attendanceEnabled
                      ? '草稿照打卡算；沒打卡的班不會算進去。確認過再點那個人補時數、天數'
                      : '這家店沒開打卡，時數、天數不會自動帶入：點下面那個人，照班表填上時數、天數',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
        if (missing)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$missingCount 人缺少薪資，還不能發布',
                  style: TextStyle(color: AppColors.bad, fontSize: AppType.small, fontWeight: AppFont.heading)),
              if (r.missingNames.isNotEmpty)
                Text(r.missingNames.join('、'), style: TextStyle(color: AppColors.bad, fontSize: AppType.small)),
              Text(
                  '沒有薪資的先到「員工資料」點人新增，薪資是之後才加的按「重新帶入」${_owner ? '；不領薪的人可以在下面點他設為不計薪' : '；不領薪的人請老闆設為不計薪'}',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              // 預估裡已經有薪率、草稿還寫缺（GPT63U #03）：直接更新草稿，不用找「重新帶入」
              if (!r.published && d.estimate != null && d.estimate!.missingNames.length < missingCount)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: FilledButton.tonal(
                      key: const Key('payroll-refresh-draft'),
                      onPressed: locked ? null : () => _run(() => _repo.preparePayroll(_store, month), '已更新草稿'),
                      child: const Text('薪資已補上，更新草稿')),
                ),
              if (widget.onOpenStaff != null)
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
                Text(insDiff.map((x) => x.name).join('、'), style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
                Text('點人進去，在「修改」按「帶入試算」或「改用試算」。65 歲以上、外籍移工不扣就業保險，或公司另有規定的，照實際的填就好。',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ],
              if (insNone.isNotEmpty)
                Text('${insNone.map((x) => x.name).join('、')} 沒填投保級距，勞健保沒辦法試算（到「員工資料」點人，在薪資填）',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              if (insGuess.isNotEmpty)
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
                  '${r.published ? '' : '到「員工資料」點人新增一筆 ${month.month} 月 1 日起的薪資，再按「重新帶入」。'}',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              if (widget.onOpenStaff != null && !r.published && !missing)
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
            child: Text('加班費：${otModeLabel(s.otMode)}${s.otMode == 'fixed' ? ' ${_n(s.otRate)} 元／小時' : '（月薪÷240，1.34／1.67）'}',
                style: const TextStyle(fontSize: AppType.small)),
          ),
          if (_owner) TextButton(onPressed: locked ? null : () => _editOvertime(s), child: const Text('修改')),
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
            OutlinedButton(onPressed: locked ? null : () => _prepare(month, true), child: const Text('重新帶入')),
          ],
          if (r.published && _owner) OutlinedButton(onPressed: locked ? null : () => _reopen(month), child: const Text('重新開啟')),
          OutlinedButton.icon(
              onPressed: locked ? null : () => _export(d), icon: const Icon(Icons.ios_share, size: 18), label: const Text('匯出薪資表')),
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
    String mark(double? auto, bool edited, String unit) => !edited && auto != null ? '（打卡）' : '';
    return switch (r.payType) {
      'daily' => '${_n(r.days ?? 0)} 天${mark(r.autoDays, r.daysEdited, '天')}',
      'hourly' => '${_n(r.hours ?? 0)} 小時${mark(r.autoHours, r.hoursEdited, '小時')}',
      _ => r.otHours + r.otHours2 > 0 ? '加班 ${_n(r.otHours + r.otHours2)} 小時' : '',
    };
  }

  Widget _tag(String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(border: Border.all(color: AppColors.warn), borderRadius: BorderRadius.circular(4)),
        child: Text(label, style: TextStyle(color: AppColors.warn, fontSize: AppType.caption)),
      );

  /// 已發布的月份不在這裡改應計薪名單（要改先重新開啟）
  Widget _row(DateTime month, PayrollRow r, bool locked, bool published, String? companyName, PayrollEstimateRow? sched,
      Map<String, double?>? insured) {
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
    final info = Text(r.missingRate
          ? '應計薪但還沒帶入（沒有薪資，或薪資是之後才加的）${_owner && !published ? '・點這裡可設為不計薪' : ''}'
          : r.exempt
              ? '不計薪${_owner && !published ? '・點這裡取消' : ''}'
              : [
                  payrollTypeLabel(r.payType) + (r.baseAmount != null ? ' ${ntd(r.baseAmount!)}' : ''),
                  if (_qty(r).isNotEmpty) _qty(r),
                  // 「支出 −$2,052」整段不斷行：放不下就整段到下一行，不會只剩一個「−」留在上一行
                  if (r.bonus + r.extras.income != 0) _noBreak('獎金等 ＋${ntd(r.bonus + r.extras.income)}'),
                  if (r.insurance + r.deduction + r.extras.deduction != 0)
                    _noBreak('支出 −${ntd(r.insurance + r.deduction + r.extras.deduction)}'),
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
          style: TextStyle(fontSize: AppType.title, color: r.gross == null ? AppColors.bad : AppColors.text)),
      onTap: locked
          ? null
          : r.missingRate || r.exempt
              // 還沒有這個月的薪資列：沒東西可改，老闆可以設／取消不計薪
              ? (_owner && !published ? () => _setExempt(r.personId, r.name, !r.exempt) : null)
              : () async {
                  final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
                      builder: (_) => PayrollEditScreen(
                          membership: widget.membership,
                          month: month,
                          row: r,
                          companyName: companyName,
                          sched: sched,
                          insuranceCalc: insured != null,
                          insured: insured?[r.personId])));
                  if (changed == true) markOverviewDataChanged(); // 改了草稿：總覽的人事跟著重算
                  if (changed == true && mounted) _reload();
                },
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
              if (loading) ...[
                const LinearProgressIndicator(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text('載入 ${_month.year} 年 ${_month.month} 月中，下面還是 ${d.month.year} 年 ${d.month.month} 月的資料',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ),
              ],
              if (d.estimate != null) ...[_estimateCard(d.month, d.estimate!, locked: locked), const SizedBox(height: 8)],
              if (d.report.status == null)
                SectionCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${d.month.month} 月薪資還沒建立', style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
                    const SizedBox(height: 6),
                    Text(
                        widget.attendanceEnabled
                            ? '建立時會帶入每個人的薪資，以及這個月「已確認」的打卡時數、天數（待確認的不算）。勞保、健保預設帶上個月的。'
                            : '這家店還沒開打卡：建立後時數、天數要自己填，點人進去可以直接帶入班表排的。勞保、健保預設帶上個月的。',
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                    const SizedBox(height: 12),
                    FilledButton(
                        onPressed: locked ? null : () => _prepare(d.month, false), child: Text('建立 ${d.month.month} 月薪資')),
                  ]),
                )
              else ...[
                _summary(d, locked),
                const SizedBox(height: 8),
                for (final r in d.rows)
                  _row(d.month, r, locked, d.report.published, d.settings.companyName,
                      d.estimate?.rows.where((e) => e.personId == r.personId).firstOrNull, d.insured),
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
      this.insured});
  final Membership membership;
  final DateTime month;
  final PayrollRow row;
  final String? companyName; // 薪資單抬頭（列印用）
  /// 薪資預估裡這個人那一列：公版「帶入班表的 X 小時／天」用（沒有就不提供）
  final PayrollEstimateRow? sched;
  /// 勞健保照投保級距試算（修改清單 #59，只在公版）；[insured]＝員工資料填的投保級距（沒填＝null）
  final bool insuranceCalc;
  final double? insured;
  @override
  State<PayrollEditScreen> createState() => _PayrollEditScreenState();
}

class _PayrollEditScreenState extends State<PayrollEditScreen> {
  PayrollRow get r => widget.row;
  // 天數／時數：0 也照實顯示（空白代表「用打卡帶入的」，不能和 0 混在一起）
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
  late final List<PayItem> _items = [...r.extras.items];
  late final _note = TextEditingController(text: r.note);
  final _reason = TextEditingController();
  bool _saving = false;
  // 改到一半按返回先問（掌櫃功能測試 #20）：打開時的內容
  late final String _start = _snap();
  String _snap() => [
        for (final c in [_qty, _ot1, _ot2, _bonus, _ins, _ded, _att, _lab, _hea, _dep, _tax, _note, _reason, ..._lsaCtrls]) c.text,
        for (final i in _items) '${i.income}:${i.label}:${i.amount}',
      ].join('|');

  @override
  void initState() {
    super.initState();
    _start; // 記下打開時的內容
  }
  /// 點員工先看到他會收到的薪資單（老闆 2026-11-18）；「修改」分頁才是填數字的表單
  bool _showSlip = true;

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
          Text('按了只換下面的數字，按「儲存」才會存起來', style: muted),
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
  /// 天數 numeric(4,1) 0–31；時數 0–744、加班 0–400（都要 0.5 的倍數，見 [_halfError]）；金額 numeric(10,2)
  String? _error(TextEditingController c) {
    final (decimals, max) = _rules[c]!;
    final e = payrollNumberError(c.text, decimals: decimals, max: max);
    if (e != null) return e;
    if (c == _lHolDays && (_parse(c) ?? 0) % 1 != 0) return '只能填整數天數（例如 1、2）';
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
    _lOt1: (1, 400),
    _lOt2: (1, 400),
    _lR1: (1, 400),
    _lR2: (1, 400),
    _lR3: (1, 400),
    _lHol: (1, 400),
    _lHolDays: (1, 31),
  };

  /// 舊的「勞健保自付額」（合計）：只有已經填過的才顯示，之後分開填勞保、健保
  bool get _legacyIns => r.payType != 'daily' && r.insurance != 0;

  /// 這個人會用到的數字欄位（欄位、哪一類）
  List<(TextEditingController, String)> get _fields => [
        if (r.payType == 'daily') (_qty, '天數'),
        if (r.payType == 'hourly') (_qty, '時數'),
        if (r.payType == 'monthly') (_ot1, '時數'),
        if (r.payType == 'monthly' && _lsa) (_ot2, '時數'),
        if (r.lsaApplies) ...[
          for (final c in [_lOt1, _lOt2, _lR1, _lR2, _lR3]) (c, '時數'),
          r.payType == 'daily' ? (_lHolDays, '天數') : (_lHol, '時數'),
        ],
        (_bonus, '金額'),
        (_att, '金額'),
        if (r.payType != 'daily') ...[(_lab, '金額'), (_hea, '金額'), (_dep, '金額')],
        (_tax, '金額'),
        if (_legacyIns) (_ins, '金額'),
        (_ded, '金額'),
      ];

  /// 有欄位格式、小數位數、上限不對或時數不是 0.5 的倍數：停止試算、不能存。回傳要顯示的哪一類（時數／天數／金額）
  String? get _blocked {
    for (final (c, kind) in _fields) {
      if (_error(c) != null) return kind;
    }
    return _halfError != null ? '時數' : null;
  }

  /// 畫面上現在填的其他項目（日薪制不扣勞健保）
  PayExtras get _extras {
    final ins = r.payType != 'daily';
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
  /// 那一格也照控制項讀（打開時是原本存的，「改回打卡帶入的」會一起換；Codex 審查：不然改不回自動帶入）
  LsaHours get _lsaNow => !r.lsaApplies
      ? r.lsa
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

  /// 沒有打卡帶入值的日薪、時薪，可以帶入班表排的天數／時數（沒得帶＝null）
  ScheduleFill? get _fill => scheduleFill(payType: r.payType, auto: _auto, sched: widget.sched);

  @override
  void dispose() {
    for (final c in [_qty, _ot1, _ot2, _bonus, _ins, _ded, _att, _lab, _hea, _dep, _tax, _note, _reason, ..._lsaCtrls]) {
      c.dispose();
    }
    super.dispose();
  }

  /// 天數／時數：留空或跟打卡帶入的一樣＝不算手動改（存 null，用帶入值；秘書 2026-11-15）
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
    final daily = r.payType == 'daily', a = r.lsaAuto;
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);
    final now = _lsaNow;
    final same = a != null && now.sameAs(a);
    final extra = roundYuan(now.extra(payType: r.payType, base: r.baseAmount, otMode: r.otMode));
    final unit = daily ? '日薪÷8' : '時薪';
    return [
      _head('加班、休息日、國定假日（$lsaNote）'),
      Text(
          '上班${daily ? '天數' : '時數'}已經照${daily ? '日薪' : '時薪'}算過，這裡只算加發的部分。'
          '一天超過 8 小時算加班；週一到週日第 6 個上班日當休息日，第 7 個比照國定假日。',
          style: muted),
      if (r.lsaDays.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
              '打卡帶入：${[for (final d in r.lsaDays) '${d.day.month}/${d.day.day}（${_wd[d.day.weekday - 1]}）${lsaDayKindLabel(d.kind)}${d.hours == 0 ? '' : ' ${_n(d.hours)} 小時'}'].join('、')}',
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
                child: Text(same ? '跟打卡帶入的一樣' : '跟打卡帶入的不一樣；改過的重新帶入不會蓋掉',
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
                  child: const Text('改回打卡帶入的')),
          ]),
        ),
      if (_blocked == null && extra != 0)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('這個月加發 ${ntd(extra)}（$lsaNote）', key: const Key('lsa-extra'), style: const TextStyle(fontSize: AppType.body)),
        ),
    ];
  }

  /// 時數、加班時數只能 0.5 的倍數（老闆 2026-11-15）
  String? get _halfError {
    final fields = [
      if (r.payType == 'hourly') _parse(_qty),
      if (r.payType == 'monthly') _parse(_ot1),
      if (r.payType == 'monthly' && _lsa) _parse(_ot2),
      if (r.lsaApplies) ...[
        for (final c in [_lOt1, _lOt2, _lR1, _lR2, _lR3]) _parse(c),
        if (r.payType == 'hourly') _parse(_lHol),
      ],
    ];
    return fields.any((v) => v != null && !isHalfHour(v)) ? '時數只能填 0.5 小時的倍數（例如 4、4.5）' : null;
  }

  int? get _preview => payrollTotal(
        payType: r.payType,
        base: r.baseAmount,
        days: r.payType == 'daily' ? (_override ?? _auto) : null,
        hours: r.payType == 'hourly' ? (_override ?? _auto) : null,
        otHours: r.payType == 'monthly' ? _parse(_ot1) ?? 0 : 0,
        otHours2: r.payType == 'monthly' && _lsa ? _parse(_ot2) ?? 0 : 0,
        otMode: r.otMode,
        otRate: r.otRate,
        bonus: _parse(_bonus) ?? 0,
        insurance: _legacyIns ? _parse(_ins) ?? 0 : 0,
        deduction: _parse(_ded) ?? 0,
        extras: _extras,
        lsa: _lsaNow,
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
        otHours: r.payType == 'monthly' ? _parse(_ot1) ?? 0 : 0,
        otHours2: r.payType == 'monthly' && _lsa ? _parse(_ot2) ?? 0 : 0,
        otMode: r.otMode,
        otRate: r.otRate,
        bonus: _parse(_bonus) ?? 0,
        insurance: _legacyIns ? _parse(_ins) ?? 0 : 0,
        deduction: _parse(_ded) ?? 0,
        extras: _extras,
        lsa: _lsaNow,
        companyName: widget.companyName,
        note: _note.text.trim(),
        gross: _preview?.toDouble(),
        published: false,
      );

  /// 「薪資單」分頁：發布前預覽員工會看到的那一張
  List<Widget> _slipTab() => [
        Text(
            _dirty
                ? '照你剛改、還沒儲存的數字預覽；按「修改」分頁下面的「儲存」才會存起來。'
                : '${r.slipName}會收到的薪資單長這樣。發布前員工看不到；要改數字到「修改」分頁。',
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
          (x.note ?? '').trim(), x.gross
        ].join('|');
    return sig(s) != sig(d);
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
      final o = _override;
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
    final item = await showDialog<PayItem>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text(income ? '新增收入項目' : '新增支出項目'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: name,
                autofocus: true,
                maxLength: payItemLabelMax,
                decoration: InputDecoration(labelText: '項目名稱', hintText: income ? '例如：交通津貼' : '例如：制服費')),
            NumberField(
                controller: amount,
                decimals: true,
                keepInvalid: true,
                onChanged: (text) => set(() => err = payrollNumberError(text, decimals: 2, max: 9999999)),
                decoration: InputDecoration(labelText: '金額', errorText: err, errorMaxLines: 2)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('取消')),
            FilledButton(
                onPressed: () {
                  final e = name.text.trim().isEmpty
                      ? '請填項目名稱'
                      : payrollNumberError(amount.text, decimals: 2, max: 9999999) ??
                          ((double.tryParse(amount.text.trim()) ?? 0) <= 0 ? '金額要大於 0' : null);
                  if (e != null) return set(() => err = e);
                  Navigator.pop(d, PayItem(income: income, label: name.text.trim(), amount: double.parse(amount.text.trim())));
                },
                child: const Text('新增')),
          ],
        ),
      ),
    );
    name.dispose();
    amount.dispose();
    if (item != null && mounted) setState(() => _items.add(item));
  }

  /// 自訂項目（收入或支出那一邊）：每一項可以拿掉；最多 [payItemsMax] 項
  List<Widget> _itemRows(bool income) => [
        for (final i in _items)
          if (i.income == income)
            Row(children: [
              Expanded(child: Text(i.label)),
              Text(income ? ntd(i.amount) : ntdLess(i.amount)),
              IconButton(
                  tooltip: '拿掉「${i.label}」',
                  onPressed: () => setState(() => _items.remove(i)),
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
            '${_n(q ?? 0)} $unit${_auto == null ? '' : (q == _auto ? '（打卡帶入）' : '（已手動調整，原始帶入 ${_n(_auto!)} $unit）')}'),
      if (r.payType == 'monthly') ...[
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
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('薪資單'), icon: Icon(Icons.receipt_long_outlined)),
            ButtonSegment(value: false, label: Text('修改'), icon: Icon(Icons.edit_outlined)),
          ],
          selected: {_showSlip},
          onSelectionChanged: (v) => setState(() => _showSlip = v.first),
        ),
        const SizedBox(height: 12),
        if (_showSlip) ..._slipTab() else ..._form(unit, g),
      ]),
    ));
  }

  List<Widget> _form(String unit, int? g) => [
        InfoLine(
            text: '${payrollTypeLabel(r.payType)} ${r.baseAmount == null ? '（沒有薪資）' : ntd(r.baseAmount!)}',
            icon: Icons.payments_outlined,
            detail: '薪資在「員工資料」點人改；改完回這裡按重新帶入。'),
        if (r.payType != 'monthly')
          _num(_qty, r.payType == 'daily' ? '上班天數' : '上班時數',
              helper: _auto == null
                  ? (r.payType == 'hourly' ? '手動填，0.5 小時的倍數' : '手動填')
                  : '留空會使用打卡帶入的 ${_n(_auto!)} $unit（只算已確認的${r.payType == 'hourly' ? '，每段四捨五入到半小時' : ''}）；改了會保留原始值和修改紀錄'),
        if (r.payType != 'monthly' && _auto != null && _override != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
                onPressed: () => setState(() => _qty.text = _n(_auto!)), child: Text('改回打卡帶入的 ${_n(_auto!)} $unit')),
          ),
        // 公版：沒開打卡的店、不用打卡的人，直接帶入班表排的（填的跟班表一樣就不用再出現）
        if (_fill case final f? when _parse(_qty) != f.value || (r.lsaApplies && f.lsa != null && !_lsaSame(f.lsa!))) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
                key: const Key('payroll-fill-schedule'),
                onPressed: () => _fillSchedule(f),
                icon: const Icon(Icons.event_note_outlined, size: 18),
                label: Text('帶入班表的 ${_n(f.value)} $unit')),
          ),
          if (f.exact != null || f.untimed > 0)
            Text(
                [
                  if (f.exact != null) '班表排 ${_n(f.exact!)} 小時，取到半小時',
                  if (f.untimed > 0) '另外有 ${f.untimed} 班沒設時間，沒算進來',
                ].join('；'),
                style: TextStyle(color: f.untimed > 0 ? AppColors.warn : AppColors.muted, fontSize: AppType.small)),
        ],
        if (r.lsaApplies) ..._lsaForm(),
        if (r.payType == 'monthly') ...[
          if (_lsa) ...[
            _num(_ot1, '加班時數：每次前 2 小時（×1.34）'),
            _num(_ot2, '加班時數：每次第 3 小時起（×1.67）'),
          ] else
            _num(_ot1, '加班時數', helper: '× ${_n(r.otRate)} 元／小時'),
          // ops 0127：核准的加班自動帶入；手動改過的不會被蓋掉，可以一鍵改回
          if (r.autoOtHours != null) _approvedOt(r),
        ],
        if (_halfError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_halfError!, style: TextStyle(color: AppColors.bad, fontSize: AppType.small)),
          ),
        _head('收入（有填金額的才會出現在薪資單上）'),
        _num(_att, '全勤獎金'),
        _num(_bonus, '獎金'),
        ..._itemRows(true),
        _head('支出'),
        if (r.payType != 'daily') ...[
          if (_calcNow != null) _insuranceCard(),
          _num(_lab, '勞保費（自付）',
              helper: _calc != null
                  ? '可以照上面的試算，也可以照投保單位的金額改；新月份會先帶上個月的'
                  : '照投保單位的金額手動填；勞保、健保、眷屬健保新月份會先帶上個月的'),
          _num(_hea, '健保費（自付）'),
          _num(_dep, '眷屬健保費'),
        ],
        _num(_tax, '所得稅（代扣）'),
        if (_legacyIns) _num(_ins, '勞健保自付額（舊的合計欄位）', helper: '之後請分開填勞保、健保；這一格改成空白就不會再出現'),
        _num(_ded, '其他扣項'),
        ..._itemRows(false),
        TextField(controller: _note, enabled: r.editable, maxLength: 200, decoration: const InputDecoration(labelText: '備註（薪資單上看得到）')),
        TextField(controller: _reason, enabled: r.editable, maxLength: 200, decoration: const InputDecoration(labelText: '修改原因（記在修改紀錄，可空白）')),
        const SizedBox(height: 12),
        // 數字格式不對時不顯示新的試算（避免看起來像算好了）
        _blocked != null
            ? Text('實際入帳金額：$_blocked格式待修正，暫不計算',
                style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading, color: AppColors.bad))
            : Text('實際入帳金額 ${g == null ? '—' : ntd(g)}',
                style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: _saving || _blocked != null ? null : _save, child: Text(_saving ? '儲存中…' : '儲存')),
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
      if (slip.lsaLines().isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('平日加班、休息日出勤、國定假日加倍：$lsaNote',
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
