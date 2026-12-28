import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/min_wage.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/shift_marks.dart' show storeCodeTimes;
import '../data/staff_order.dart';
import '../services/attendance_csv.dart';
import '../services/clock.dart';
import '../services/pl_export.dart' as pl;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/special_leave_sheet.dart';
import '../widgets/unsaved_guard.dart';
import '../widgets/read_only.dart';
import 'staff_leave.dart';
import 'staff_leave_todo.dart';
import '../data/shift_off_rules.dart' show dayText;
import '../data/staff_leave_todo.dart' show nationalIdHint, staffPhoneHint;
import '../widgets/hint_text_field.dart';
import 'attendance_check_screen.dart';
import 'attendance_screen.dart' show showAmendmentForm;
import 'kiosk_screen.dart' show kioskIdPref;
import 'kiosk_setup_sheet.dart';
import 'pin_punch_screen.dart' show editPunchPin;
import '../data/saas_words.dart';
import '../data/biz_cutoff.dart';
import 'package:yincheng_ops/zg_now.dart';

/// 出勤管理（老闆、店長）：每天看異常清單、確認待確認的打卡、審補登、看出勤、匯出 CSV、設打卡機；
/// 員工資料：老闆全部可改（含薪率、身分證、帳號）；店長看得到遮罩的身分證、帳號，薪率看得到、可改別人的（ops 0110），自己的只能看。
/// 還沒開放打卡的店（小城外）老闆照樣能在這裡確認帳號綁定，員工才能到隱城掃碼支援。
class AttendanceManageScreen extends StatefulWidget {
  const AttendanceManageScreen(
      {super.key, required this.membership, required this.data, required this.codeTimes, this.initialTab = 0});
  final Membership membership;
  final ShiftMonth data;
  final Map<String, String> codeTimes;

  /// 0 異常（補登在這裡核准）、2 加班
  final int initialTab;

  @override
  State<AttendanceManageScreen> createState() => _AttendanceManageScreenState();
}

class _AttendanceManageScreenState extends State<AttendanceManageScreen> {
  /// 審核、補登成功就加一；異常、出勤、原始紀錄分頁聽這個重新讀取，切回來不會看到舊的合計
  final _changed = ValueNotifier<int>(0);
  AttendancePending? _pending; // 等我核准的，分頁上面放數字（ops 0367）

  @override
  void initState() {
    super.initState();
    _changed.addListener(_loadPending);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_pending == null) _loadPending();
  }

  Future<void> _loadPending() async {
    try {
      final p = await AppScope.of(context).repo.attendancePending(widget.membership.storeId);
      if (mounted) setState(() => _pending = p);
    } catch (_) {} // 讀不到就不放數字
  }

  /// 分頁名稱右上角的紅色數字；0＝不放
  Widget _tab(String text, [int n = 0]) =>
      Tab(child: CountBadge(n, child: Padding(padding: EdgeInsets.only(right: n > 0 ? 10 : 0), child: Text(text)))); // 數字不要蓋到字

  @override
  void dispose() {
    _changed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.membership;
    // 員工資料不放在出勤管理的分頁（老闆 2026-12-06）：在「員工」名單點人（修改清單 #30）
    return DefaultTabController(
      length: 6,
      initialIndex: widget.initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: Text(pageTitle('出勤管理', m.storeName)),
          // 手機 390 寬六個分頁要排得下（重測 12/10：「打卡機」被切到右邊只剩一角）
          bottom: TabBar(isScrollable: true, tabAlignment: TabAlignment.start, labelPadding: const EdgeInsets.symmetric(horizontal: 10), tabs: [
            _tab('異常', _pending?.amendments ?? 0), const Tab(text: '比對班表'), _tab('加班', _pending?.overtime ?? 0),
            const Tab(text: '出勤'), const Tab(text: '原始紀錄'), const Tab(text: '打卡機')
          ]),
        ),
        body: TabBarView(children: [
          _AnomalyTab(membership: m, data: widget.data, codeTimes: widget.codeTimes, changed: _changed),
          ScheduleCheckTab(membership: m, data: widget.data, codeTimes: widget.codeTimes, changed: _changed),
          OvertimeTab(membership: m, data: widget.data, changed: _changed),
          _SessionTab(membership: m, data: widget.data, changed: _changed),
          _RawTab(membership: m, changed: _changed),
          _KioskTab(membership: m),
        ]),
      ),
    );
  }
}

/// 從通知打開（補登、加班等你核准；ops 0367）：沒有經過班表頁，先讀這個月的班表再打開出勤管理
class AttendanceInboxScreen extends StatefulWidget {
  const AttendanceInboxScreen({super.key, required this.membership, this.overtime});
  final Membership membership;

  /// 先看哪一頁：true 加班、false 補登；null＝看現在等核准的是哪一種
  final bool? overtime;
  @override
  State<AttendanceInboxScreen> createState() => _AttendanceInboxScreenState();
}

class _AttendanceInboxScreenState extends State<AttendanceInboxScreen> {
  late final Membership _m = widget.membership.inArea('attendance') ?? widget.membership;
  late Future<({ShiftMonth data, int tab})> _future = _load();

  Future<({ShiftMonth data, int tab})> _load() async {
    final repo = AppScope.of(context).repo;
    final data = await repo.shiftMonth(_m.storeId, bizMonth());
    final p = widget.overtime == null ? await repo.attendancePending(_m.storeId).catchError((_) => null) : null;
    return (data: data, tab: widget.overtime ?? (p != null && p.amendments == 0 && p.overtime > 0) ? 2 : 0);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _future,
        builder: (context, snap) => switch (snap.data) {
          final d? => AttendanceManageScreen(
              membership: _m, data: d.data, codeTimes: storeCodeTimes(_m.storeId, d.data.options), initialTab: d.tab),
          _ => Scaffold(
              appBar: AppBar(title: Text(pageTitle('出勤管理', _m.storeName))),
              body: snap.hasError
                  ? ErrorView(message: friendlyError(snap.error!), onRetry: () => setState(() => _future = _load()))
                  : const Center(child: CircularProgressIndicator())),
        },
      );
}

/// 異常、出勤、原始紀錄分頁：切走也保留（選的期間不會跳回「今天」），
/// 所以靠 [changed] 在別的分頁審核、補登成功後重新讀取
mixin _ReloadOnChange<T extends StatefulWidget> on AutomaticKeepAliveClientMixin<T> {
  ValueNotifier<int> get changed;
  void reloadData();

  @override
  bool get wantKeepAlive => true;

  void _onChanged() {
    if (mounted) reloadData();
  }

  @override
  void initState() {
    super.initState();
    changed.addListener(_onChanged);
  }

  @override
  void dispose() {
    changed.removeListener(_onChanged);
    super.dispose();
  }
}

final _md = DateFormat('M/d（E）', 'zh_TW');
String _mdHm(DateTime t) => DateFormat('M/d HH:mm').format(toTaipei(t));

/// 期間：今天／近 7 天／本月／上個月（營業日；上個月：老闆 2026-12-03）
enum _Range { today, week, month, lastMonth }

({DateTime from, DateTime to}) _rangeDates(_Range r) {
  final t = bizToday();
  return switch (r) {
    _Range.today => (from: t, to: t),
    _Range.week => (from: t.subtract(const Duration(days: 6)), to: t),
    _Range.month => (from: DateTime(t.year, t.month, 1), to: t),
    _Range.lastMonth => (from: DateTime(t.year, t.month - 1, 1), to: DateTime(t.year, t.month, 0)),
  };
}

Widget _rangeChips(_Range value, ValueChanged<_Range> onChanged) => Wrap(spacing: 8, children: [
      for (final (r, label) in [(_Range.today, '今天'), (_Range.week, '近 7 天'), (_Range.month, '本月'), (_Range.lastMonth, '上個月')])
        SelectChip(label: Text(label), selected: value == r, onSelected: (_) => onChanged(r)),
    ]);

Future<String?> _askReason(BuildContext context, String title, {bool required = true}) async {
  final c = TextEditingController();
  final r = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true, maxLength: 200, decoration: const InputDecoration(labelText: '原因')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('取消')),
        FilledButton(
            onPressed: () {
              if (required && c.text.trim().isEmpty) return;
              Navigator.pop(d, c.text.trim());
            },
            child: const Text('確定')),
      ],
    ),
  );
  // 不在這裡 dispose：對話框關閉動畫還在用這個 controller（關掉後馬上 dispose 會出錯）
  return r;
}

// ---------------- 異常清單 ----------------

class _AnomalyTab extends StatefulWidget {
  const _AnomalyTab({required this.membership, required this.data, required this.codeTimes, required this.changed});
  final Membership membership;
  final ShiftMonth data;
  final Map<String, String> codeTimes;
  final ValueNotifier<int> changed;
  @override
  State<_AnomalyTab> createState() => _AnomalyTabState();
}

class _AnomalyTabState extends State<_AnomalyTab> with AutomaticKeepAliveClientMixin, _ReloadOnChange {
  _Range _range = _Range.week;
  late Future<_AnomalyData> _future = _load();

  Repository get _repo => AppScope.of(context).repo;

  /// 最近一次讀到的班別時間（V 這類照星期幾設時間的班別；替他補登時帶入班表時間用）
  List<ShiftMarkTime> _times = const [];

  /// 異常清單＋跟班表差超過 30 分鐘的（老闆 2026-11-18：列為異常並標紅）＋V／O 的時間（核准補登時對照班表用）
  Future<_AnomalyData> _load() async {
    final d = _rangeDates(_range), repo = _repo; // await 之後不再讀 context（離開頁面時元件已卸載）
    final store = widget.membership.storeId;
    final r = await Future.wait<Object>([
      repo.attendanceAnomalies(store, d.from, d.to),
      repo.scheduleCheck(store, d.from, d.to).catchError((_) => <ScheduleCheckRow>[]),
      repo.shiftMarkTimes(store).catchError((_) => <ShiftMarkTime>[]),
      attendanceSettingsOrFallback(repo, store), // 0163：寬限、補登上限每家店自己設
    ]);
    // 沒來打卡、沒排班卻有打卡也在這裡看完（第 5 批 D-09：原本要切到「比對班表」才看得到）
    const issues = {'early_in', 'late_in', 'early_out', 'late_out', 'no_punch', 'no_schedule'};
    final full = await fullTimeIdsAllStores(repo, store, widget.data); // 同一天裡正職在前（2026-11-28）
    return (
      anomalies: fullTimeFirst(r[0] as List<AttendanceAnomaly>, (x) => full.contains(x.personId), group: (x) => x.businessDate),
      offSchedule: fullTimeFirst([for (final x in r[1] as List<ScheduleCheckRow>) if (x.issues.any(issues.contains)) x],
          (x) => full.contains(x.personId), group: (x) => x.businessDate),
      markTimes: r[2] as List<ShiftMarkTime>,
      settings: r[3] as AttendanceSettings,
    );
  }

  /// 班表上這個人那天的時段（例 18:00-00:30）；只看得到班表頁目前那個月，其他月份＝null
  String? _planRange(String personId, DateTime day, List<ShiftMarkTime> times) {
    final m = widget.data.month;
    if (day.year != m.year || day.month != m.month) return null;
    final mark = widget.data.mark(personId, day.day);
    if (mark == null) return null;
    if (mark.contains(':')) return mark;
    return widget.codeTimes[mark] ?? markTimeOn(times, mark, day);
  }

  /// 核准補登時看的那一行：班表時間，跟補登時間差超過寬限（預設 30 分鐘，0163 每家店自己設）標紅
  Widget _planLine(AttendanceAnomaly a, List<ShiftMarkTime> times, int grace) {
    final day = a.businessDate;
    if (day == null || a.personId == null || a.at == null || a.punchType == null) return const SizedBox.shrink();
    final m = widget.data.month;
    final inMonth = day.year == m.year && day.month == m.month;
    final mark = inMonth ? widget.data.mark(a.personId!, day.day) : null;
    final range = _planRange(a.personId!, day, times);
    final diff = scheduleDiffMinutes(businessDate: day, range: range, punchType: a.punchType!, at: toTaipei(a.at!));
    final off = diff != null && diff.abs() > grace;
    final String text;
    if (!inMonth) {
      text = '班表：請到班表頁切到 ${day.month} 月對照';
    } else if (mark == null || !ShiftMonth.isOn(mark)) {
      text = '班表：這天${mark == null ? '沒排班' : '${ShiftMonth.isAbsence(mark) ? '請' : '排'}$mark'}';
    } else if (range == null) {
      text = '班表：$mark（沒設時間）';
    } else {
      final t = shiftSpanText(range);
      text = diff == null
          ? '班表 $t'
          : '班表 $t・${diff == 0 ? '跟班表一樣' : '比班表${diff > 0 ? '晚' : '早'} ${durationLabel(diff.abs())}'}';
    }
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(text,
          style: TextStyle(
              color: off || (inMonth && (mark == null || !ShiftMonth.isOn(mark))) ? AppColors.bad : AppColors.muted,
              fontSize: AppType.small,
              fontWeight: off ? AppFont.label : null,
              fontFeatures: tabular)),
    );
  }

  void _reload() => setState(() => _future = _load());
  @override
  ValueNotifier<int> get changed => widget.changed;
  @override
  void reloadData() => setState(() {
        _future = _load();
      });

  Future<void> _run(Future<void> Function() f, String done) async {
    try {
      await f();
      if (mounted) {
        showMessage(context, done);
        widget.changed.value++; // 這個分頁也會跟著重新讀取
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _decide(AttendanceAnomaly a, bool approve) async {
    String? note;
    if (!approve) {
      note = await _askReason(context, '退回補登');
      if (note == null) return;
    }
    await _run(() => _repo.decideAmendment(a.amendmentId!, approve, note: note), approve ? '已核准' : '已退回');
  }

  /// 漏打卡：店長在這裡替他送補登（資料庫本來就讓店長替店裡的人申請；核准照舊，店長不能審自己送的）。
  /// 第四份報告 Q29：異常卡片點不進去補登，只能叫本人自己補
  bool _missing(AttendanceAnomaly a) =>
      (a.kind == 'missing_out' || a.kind == 'missing_in') && a.personId != null && a.businessDate != null;

  bool _canAmend(AttendanceAnomaly a) => _missing(a) && widget.data.hasActivePerson(a.personId);

  Future<void> _amend(AttendanceAnomaly a) async {
    // 老闆、店長替別人補登：送出就直接核准（實測 12/9：自己補登還要自己再核准一次）。
    // 店長替自己補登照舊要老闆核准（店長不能審自己的）
    final role = widget.membership.role;
    final me = AppScope.of(context).repo.currentUserId;
    final self = me != null && widget.data.people.any((p) => p.id == a.personId && p.userId == me);
    final approveNow = role == Role.owner || (role == Role.manager && !self);
    // 班表那天的時間：班別代碼的時間只在 codeTimes，V 這類照星期幾設的在「班的時間」（重測 12/10：
    // 替他補登下班一打開是下午 6:00，沒有帶班表的 00:30）
    final day = a.businessDate!;
    final m = widget.data.month;
    final mark = day.year == m.year && day.month == m.month ? widget.data.mark(a.personId!, day.day) : null;
    final range = _planRange(a.personId!, day, _times);
    final ok = await showAmendmentForm(context,
        storeId: widget.membership.storeId,
        personId: a.personId!,
        personName: a.personName,
        data: widget.data,
        codeTimes: {...widget.codeTimes, if (mark != null && range != null && !mark.contains(':')) mark: range},
        date: a.businessDate,
        punchType: a.kind == 'missing_in' ? 'in' : 'out',
        approveNow: approveNow);
    if (ok == null || !mounted) return;
    showMessage(context, !ok ? '已送出補登，但這一筆要老闆核准才算（這個人這個月補登比較多次）' : approveNow ? '已補登，馬上算數' : '已送出補登，核准後才算');
    widget.changed.value++;
  }

  /// 整天沒打卡：替他補上班、再補下班，時間先帶班表的（第 5 批 D-09）
  Future<void> _amendDay(ScheduleCheckRow r) async {
    final role = widget.membership.role;
    final me = AppScope.of(context).repo.currentUserId;
    final self = me != null && widget.data.people.any((p) => p.id == r.personId && p.userId == me);
    final approveNow = role == Role.owner || (role == Role.manager && !self);
    final range = _planRange(r.personId, r.businessDate, _times);
    final mark = r.mark;
    bool? last;
    for (final type in const ['in', 'out']) {
      final ok = await showAmendmentForm(context,
          storeId: widget.membership.storeId,
          personId: r.personId,
          personName: r.personName,
          data: widget.data,
          codeTimes: {...widget.codeTimes, if (mark != null && range != null && !mark.contains(':')) mark: range},
          date: r.businessDate,
          punchType: type,
          approveNow: approveNow);
      if (!mounted) return;
      if (ok == null) break; // 只補了上班也沒關係：會變成「漏打下班」，下面照樣可以補
      last = ok;
    }
    if (last == null) return;
    showMessage(context, !last ? '已送出補登，但這一筆要老闆核准才算（這個人這個月補登比較多次）' : approveNow ? '已補登，馬上算數' : '已送出補登，等老闆核准');
    widget.changed.value++;
  }

  /// 一鍵處理（老闆 2026-12-12「每筆只選一個動作」，ops 0254）：原因自動寫好，原始打卡不動、記在異動紀錄
  static const _byInbox = '（店長在異常清單處理）';

  Future<void> _keep(AttendanceAnomaly a) => _run(() => _repo.reviewPunch(a.punchId!, true, '算數$_byInbox'), '已算數');

  Future<void> _drop(AttendanceAnomaly a) =>
      _run(() => _repo.reviewPunch(a.punchId!, false, '多按的$_byInbox'), a.kind == 'duplicate' ? '已刪除重複' : '已標多按的，不算');

  /// 漏打下班的那筆上班卡其實是下班（忘了打上班，離開時打的卡被當成上班）；漏打上班反過來
  Future<void> _flip(AttendanceAnomaly a) {
    final to = a.kind == 'missing_out' ? 'out' : 'in';
    return _run(() => _repo.correctPunchType(a.punchId!, to, '其實是${punchTypeLabel(to)}$_byInbox'),
        '已改成${punchTypeLabel(to)}${to == 'out' ? '，接著補上班時間' : '，接著補下班時間'}');
  }

  List<Widget> _actions(AttendanceAnomaly a) => switch (a.kind) {
        'pending' || 'duplicate' when a.punchId != null => [
            TextButton(key: Key('anomaly-keep-${a.punchId}'), onPressed: () => _keep(a), child: const Text('算數')),
            TextButton(
                key: Key('anomaly-drop-${a.punchId}'),
                onPressed: () => _drop(a),
                child: Text(a.kind == 'duplicate' ? '刪除重複' : '不採用')),
          ],
        'amendment' when a.amendmentId != null => [
            TextButton(onPressed: () => _decide(a, true), child: const Text('核准')),
            TextButton(onPressed: () => _decide(a, false), child: const Text('退回')),
          ],
        _ when _missing(a) => [
            if (a.punchId != null) ...[
              TextButton(
                  key: Key('anomaly-flip-${a.punchId}'),
                  onPressed: () => _flip(a),
                  child: Text(a.kind == 'missing_out' ? '其實是下班' : '其實是上班')),
              TextButton(key: Key('anomaly-drop-${a.punchId}'), onPressed: () => _drop(a), child: const Text('多按的，不算')),
            ],
            if (_canAmend(a))
              TextButton(
                  key: Key('anomaly-amend-${a.personId}'),
                  onPressed: () => _amend(a),
                  child: Text(a.kind == 'missing_out' ? '補下班時間' : '補上班時間'))
            else
              const Text('不在本店在職名單，無法代補。跨店支援請由本人申請補登，再由主管核准。'),
          ],
        _ => const [],
      };

  @override
  Widget build(BuildContext context) {
    super.build(context); // 保留分頁
    return RefreshIndicator(
        onRefresh: () async => _reload(),
        child: FutureBuilder<_AnomalyData>(
          future: _future,
          builder: (context, snap) {
            final list = snap.data?.anomalies ?? const <AttendanceAnomaly>[];
            final all = snap.data?.offSchedule ?? const <ScheduleCheckRow>[];
            final noPunch = [for (final r in all) if (r.issues.contains('no_punch')) r];
            final off = [for (final r in all) if (!r.issues.contains('no_punch')) r];
            final times = snap.data?.markTimes ?? const <ShiftMarkTime>[];
            _times = times;
            final set = snap.data?.settings ?? AttendanceSettings.fallback;
            final grace = set.graceMin;
            return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              _rangeChips(_range, (r) => setState(() {
                    _range = r;
                    _future = _load();
                  })),
              InfoLine(
                  text: '漏打、沒打卡、待審，或跟班表差超過 $grace 分鐘',
                  icon: Icons.info_outline,
                  detail: '每一筆按一個就好：漏打下班的那筆如果其實是離開時打的，按「其實是下班」，再補上班時間；多按的按「多按的，不算」；'
                      '真的忘了打就按「補下班時間」（老闆、店長替別人補，送出就算數）。10 分鐘內重複按的：「算數」或「刪除重複」。'
                      '本人也可以在「我的出勤」申請補登；${set.amendRuleLabel}。核准時對照班表時間，差超過 $grace 分鐘標紅。'
                      '按的都會記在異動紀錄；原始打卡不會被改掉。店長不能處理自己的打卡（老闆可以）。已經處理過的要改，到「原始紀錄」點那一筆重新審核。'),
              if (snap.hasError) ErrorView(message: friendlyError(snap.error!), onRetry: _reload),
              if (!snap.hasData && !snap.hasError) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
              if (snap.hasData && list.isEmpty && all.isEmpty)
                const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('沒有異常'))),
              if (snap.hasData)
                for (final a in list)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                      onTap: _canAmend(a) ? () => _amend(a) : null,
                      child: SectionCard(
                      padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Text(anomalyKindLabel(a.kind),
                              style: TextStyle(color: a.kind == 'amendment' ? AppColors.primary : AppColors.warn, fontWeight: AppFont.label)),
                          const SizedBox(width: 8),
                          Expanded(child: Text(a.personName, style: const TextStyle(fontWeight: AppFont.heading))),
                          if (a.businessDate != null) Text(_md.format(a.businessDate!), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                        ]),
                        const SizedBox(height: 2),
                        Text(
                            [
                              if (a.punchType != null && a.at != null) '${punchTypeLabel(a.punchType!)} ${_mdHm(a.at!)}',
                              if (a.detail != null && a.detail!.isNotEmpty) a.detail!,
                            ].join('・'),
                            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                        if (a.kind == 'amendment') _planLine(a, times, grace),
                        Wrap(alignment: WrapAlignment.end, children: _actions(a)),
                      ]),
                    ),
                    ),
                  ),
              if (noPunch.isNotEmpty) ...[
                Padding(
                  key: const Key('anomaly-no-punch'),
                  padding: const EdgeInsets.fromLTRB(4, 12, 0, 6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('有排班沒打卡・${noPunch.length}', style: TextStyle(color: AppColors.bad, fontWeight: AppFont.label)),
                    const SizedBox(height: 2),
                    // 怎麼處理寫一次就好，不要每一張卡片都寫一遍
                    Text('有來上班就補打卡；沒來的話，到班表把這天改成休、病假或事假，薪水才不會照班表算',
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
                  ]),
                ),
                for (final r in noPunch) _noPunchCard(r),
              ],
              if (off.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 0, 6),
                  child: Text('跟班表不一樣・${off.length}',
                      style: TextStyle(color: AppColors.bad, fontWeight: AppFont.label)),
                ),
              for (final r in off) _offCard(r),
            ]);
          },
        ),
      );
  }

  /// 整天沒打卡：有來的補打卡；沒來的要去改班表（時薪、日薪照班表算，不改薪水照給）
  Widget _noPunchCard(ScheduleCheckRow r) {
    String hm(DateTime? t) => t == null ? '—' : DateFormat('HH:mm').format(toTaipei(t));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SectionCard(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('沒打卡', style: TextStyle(color: AppColors.bad, fontWeight: AppFont.label)),
            const SizedBox(width: 8),
            Expanded(child: Text(r.personName, style: const TextStyle(fontWeight: AppFont.heading))),
            Text(_md.format(r.businessDate), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
          Row(children: [
            Expanded(
              child: Text('班表 ${r.planStart == null ? (r.mark ?? '有排班') : '${hm(r.planStart)}–${hm(r.planEnd)}'}',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45, fontFeatures: tabular)),
            ),
            if (widget.data.hasActivePerson(r.personId))
              TextButton(
                  key: Key('anomaly-amend-day-${r.personId}-${r.businessDate.day}'), onPressed: () => _amendDay(r), child: const Text('補打卡'))
            else
              const SizedBox(height: 28),
          ]),
        ]),
      ),
    );
  }

  /// 打卡跟班表差超過 30 分鐘、沒排班卻有打卡：標紅（老闆 2026-11-18）。詳細在「比對班表」分頁
  Widget _offCard(ScheduleCheckRow r) {
    const timeIssues = ['early_in', 'late_in', 'early_out', 'late_out', 'no_schedule'];
    final inOff = r.issues.contains('early_in') || r.issues.contains('late_in');
    final outOff = r.issues.contains('early_out') || r.issues.contains('late_out');
    String hm(DateTime? t) => t == null ? '—' : DateFormat('HH:mm').format(toTaipei(t));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SectionCard(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(timeIssues.where(r.issues.contains).map(r.issueText).join('、'),
                style: TextStyle(color: AppColors.bad, fontWeight: AppFont.label)),
            const SizedBox(width: 8),
            Expanded(child: Text(r.personName, style: const TextStyle(fontWeight: AppFont.heading))),
            Text(_md.format(r.businessDate), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
          const SizedBox(height: 2),
          Text.rich(
            TextSpan(children: [
              TextSpan(text: r.issues.contains('no_schedule') ? '班表 沒排班｜打卡 ' : '班表 ${hm(r.planStart)}–${hm(r.planEnd)}｜打卡 '),
              TextSpan(text: hm(r.firstIn), style: inOff ? TextStyle(color: AppColors.bad, fontWeight: AppFont.label) : null),
              const TextSpan(text: '–'),
              TextSpan(text: hm(r.lastOut), style: outOff ? TextStyle(color: AppColors.bad, fontWeight: AppFont.label) : null),
            ]),
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontFeatures: tabular),
          ),
        ]),
      ),
    );
  }
}

typedef _AnomalyData = ({List<AttendanceAnomaly> anomalies, List<ScheduleCheckRow> offSchedule, List<ShiftMarkTime> markTimes, AttendanceSettings settings});

// ---------------- 出勤與匯出 ----------------

class _SessionTab extends StatefulWidget {
  const _SessionTab({required this.membership, required this.data, required this.changed});
  final Membership membership;
  final ShiftMonth data; // 誰是正職（排序用）
  final ValueNotifier<int> changed;
  @override
  State<_SessionTab> createState() => _SessionTabState();
}

class _SessionTabState extends State<_SessionTab> with AutomaticKeepAliveClientMixin, _ReloadOnChange {
  _Range _range = _Range.today;
  late Future<List<AttendanceSession>> _future = _load();
  bool _exporting = false;

  @override
  ValueNotifier<int> get changed => widget.changed;
  @override
  void reloadData() => setState(() {
        _future = _load();
      });

  Repository get _repo => AppScope.of(context).repo;

  /// 同一天裡正職在前（2026-11-28）
  Future<List<AttendanceSession>> _load() async {
    final d = _rangeDates(_range), repo = _repo, full = await fullTimeIdsAllStores(repo, widget.membership.storeId, widget.data);
    return fullTimeFirst(await repo.attendanceSessions(widget.membership.storeId, d.from, d.to), (x) => full.contains(x.personId),
        group: (x) => x.businessDate);
  }

  Future<void> _export() async {
    setState(() => _exporting = true);
    try {
      final d = _rangeDates(_range);
      // 先用前後一天配對，輸出時只留所選營業日。以曆日加減避免手機所在地換季。
      final rows = await _repo.attendanceExport(widget.membership.storeId,
          DateTime(d.from.year, d.from.month, d.from.day - 1), DateTime(d.to.year, d.to.month, d.to.day + 1));
      final name = attendanceCsvName(widget.membership.storeName, d.from, d.to);
      final r = await pl.saveFile(attendanceCsvBytes(rows, from: d.from, to: d.to), name, csvMime);
      if (mounted && r == 'downloaded') showMessage(context, '已下載 $name');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  String _dur(int? m) => m == null ? '—' : '${m ~/ 60} 小時 ${m % 60} 分';

  Widget _totals(List<AttendanceSession> rows) {
    final counted = rows.fold<int>(0, (a, s) => a + s.countedMinutes);
    final pending = rows.where((s) => s.pending).length;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Text.rich(TextSpan(children: [
        TextSpan(text: '計入工時合計 ${_dur(counted)}', style: const TextStyle(fontWeight: AppFont.label, fontFeatures: tabular)),
        if (pending > 0) TextSpan(text: '・$pending 段待確認不計入', style: TextStyle(color: AppColors.warn)),
      ])),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // 保留分頁
    return FutureBuilder<List<AttendanceSession>>(
        future: _future,
        builder: (context, snap) => ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
          Row(children: [
            Expanded(
                child: _rangeChips(_range, (r) => setState(() {
                      _range = r;
                      _future = _load();
                    }))),
            OutlinedButton.icon(
                onPressed: _exporting ? null : _export, icon: const Icon(Icons.download, size: 18), label: const Text('匯出 CSV')),
          ]),
          InfoLine(
              text: '待確認的打卡，確認前不計入工時',
              icon: Icons.info_outline,
              detail: '上班配 14 小時內的下班，營業日${bizCutoffText()}換日。有一筆還在待確認的段會標「待確認・不計入」，工時合計不算它；到「異常」或「原始紀錄」確認後才算。不採用的打卡不算。匯出 CSV 會列出每一筆原始打卡，「算不算」一欄標「待確認（不計入工時）」。這階段不算薪資。'),
          if (snap.hasData && snap.data!.isNotEmpty) _totals(snap.data!),
          if (snap.hasError) ErrorView(message: friendlyError(snap.error!), onRetry: () => setState(() => _future = _load())),
          if (!snap.hasData && !snap.hasError) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
          if (snap.hasData && snap.data!.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('這段期間沒有出勤'))),
          if (snap.hasData)
            for (final s in snap.data!)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${s.personName}・${_md.format(s.businessDate)}'),
                subtitle: Text.rich(TextSpan(children: [
                  TextSpan(text: '${s.inAt == null ? '沒有上班' : _mdHm(s.inAt!)} → ${s.outAt == null ? '沒有下班' : _mdHm(s.outAt!)}'),
                  if (s.pending) TextSpan(text: '\n待確認・不計入工時', style: TextStyle(color: AppColors.warn)),
                  // 漏打下班：跟原始紀錄同一句（第四份報告 Q18）；上班還不到 14 小時＝還在上班，不算
                  if (!s.pending && s.inAt != null && s.outAt == null && zgNow().difference(s.inAt!) > const Duration(hours: 14))
                    TextSpan(text: '\n漏打下班（這段不計入工時，要補登下班）', style: TextStyle(color: AppColors.warn)),
                ])),
                trailing: Text(_dur(s.minutes),
                    style: TextStyle(
                        fontFeatures: tabular,
                        color: s.pending ? AppColors.muted : null,
                        decoration: s.pending && s.minutes != null ? TextDecoration.lineThrough : null)),
              ),
        ]),
      );
  }
}

// ---------------- 原始紀錄（每一筆打卡；可以重新審核） ----------------

class _RawTab extends StatefulWidget {
  const _RawTab({required this.membership, required this.changed});
  final Membership membership;
  final ValueNotifier<int> changed;
  @override
  State<_RawTab> createState() => _RawTabState();
}

class _RawTabState extends State<_RawTab> with AutomaticKeepAliveClientMixin, _ReloadOnChange {
  _Range _range = _Range.week;
  late Future<List<AttendanceExportRow>> _future = _load();

  @override
  ValueNotifier<int> get changed => widget.changed;
  @override
  void reloadData() => setState(() {
        _future = _load();
      });

  /// 跨營業日的上下班都要配對，和 CSV 一樣多讀前後一天。
  /// 畫面上只列選的期間。
  Future<List<AttendanceExportRow>> _load() {
    final d = _rangeDates(_range);
    return AppScope.of(context).repo.attendanceExport(
        widget.membership.storeId, DateTime(d.from.year, d.from.month, d.from.day - 1), DateTime(d.to.year, d.to.month, d.to.day + 1));
  }

  /// 選的期間裡的（照營業日）
  List<AttendanceExportRow> _shown(List<AttendanceExportRow> all) {
    final d = _rangeDates(_range);
    return [for (final r in all) if (inAttendanceRange(r, d.from, d.to)) r];
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // 保留分頁
    return RefreshIndicator(
        onRefresh: () async => setState(() => _future = _load()),
        child: FutureBuilder<List<AttendanceExportRow>>(
          future: _future,
          builder: (context, snap) {
            // 漏打下班（老闆 2026-11-18：不能顯示「正常」）
            final missing = snap.hasData ? missingOutPunchIds(snap.data!, zgNow()) : const <String>{};
            final missingIn = snap.hasData ? missingInPunchIds(snap.data!) : const <String>{};
            return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
            _rangeChips(_range, (r) => setState(() {
                  _range = r;
                  _future = _load();
                })),
            const InfoLine(
                text: '打卡歷程與重新審核',
                icon: Icons.info_outline,
                detail: '重新審核需填原因，以最後一次為準。保留原始打卡與歷次審核。'),
            if (snap.hasError) ErrorView(message: friendlyError(snap.error!), onRetry: () => setState(() => _future = _load())),
            if (!snap.hasData && !snap.hasError) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
            if (snap.hasData && _shown(snap.data!).isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('這段期間沒有打卡'))),
            if (snap.hasData)
              for (final r in _shown(snap.data!).reversed)
                _rawTile(r, missing.contains(r.punchId), missingIn.contains(r.punchId)),
          ]);
          },
        ),
      );
  }

  Widget _rawTile(AttendanceExportRow r, bool missingOut, [bool missingIn = false]) {
    final miss = missingOut || missingIn;
    return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(r.source == 'amendment' ? Icons.edit_calendar : (r.source == 'pin' ? Icons.dialpad : Icons.qr_code_2),
                      color: miss ? AppColors.bad : r.awaitingReview ? AppColors.warn : (r.counted ? AppColors.good : AppColors.muted)),
                  title: Text('${r.personName}・${punchTypeLabel(r.punchType)} ${_mdHm(r.punchedAt)}'),
                  subtitle: Text([
                    if (r.storeName != widget.membership.storeName) r.storeName,
                    if (missingOut) '漏打下班（這段不計入工時，要補登下班）'
                    else if (missingIn) '漏打上班（這段不計入工時，要補登上班）'
                    else if (!r.awaitingReview) rawReviewLabel(r), // 待確認已寫在最後的「待確認（不計入工時）」
                    if (r.flags.isNotEmpty) r.flags.split(' ').where((f) => f.isNotEmpty).map(punchFlagLabel).join('、'),
                    if (!miss) r.countedLabel,
                  ].join('・'), style: miss ? TextStyle(color: AppColors.bad) : null),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    // 審核成功就通知出勤、異常分頁一起更新（這個分頁也會重新讀取）
                    await Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => PunchDetailScreen(
                            row: r,
                            missingOut: missingOut,
                            missingIn: missingIn,
                            onReviewed: () => widget.changed.value++,
                            // 改了上下班之後重新配對，明細馬上寫對（GPT63B-15）
                            recheck: () async {
                              final rows = await _load();
                              return (
                                missingOut: missingOutPunchIds(rows, zgNow()).contains(r.punchId),
                                missingIn: missingInPunchIds(rows).contains(r.punchId),
                              );
                            })));
                  },
                );
  }
}

String rawReviewLabel(AttendanceExportRow r) => switch (r.review) {
      'confirmed' => '已確認',
      'rejected' => '不採用',
      _ => r.status == 'pending' ? '待確認' : (r.source == 'amendment' ? '補登' : '正常'),
    };

/// 一筆打卡：歷程（打卡、補登、每一次審核）＋重新審核
class PunchDetailScreen extends StatefulWidget {
  const PunchDetailScreen(
      {super.key, required this.row, this.missingOut = false, this.missingIn = false, this.onReviewed, this.recheck});
  final AttendanceExportRow row;
  /// 這筆上班卡之後沒有下班卡（漏打下班）
  final bool missingOut;
  /// 這筆下班卡之前沒有上班卡（漏打上班，GPT63-05）
  final bool missingIn;
  final VoidCallback? onReviewed;

  /// 改過上下班之後，重新讀這幾天的打卡、看這一筆現在有沒有配成一段（null＝只能回上一頁看）
  final Future<({bool missingOut, bool missingIn})> Function()? recheck;
  @override
  State<PunchDetailScreen> createState() => _PunchDetailScreenState();
}

class _PunchDetailScreenState extends State<PunchDetailScreen> {
  late Future<List<PunchHistoryEntry>> _future = _load();
  String? _decision; // 這次審核後的結果（畫面上先更新）

  Repository get _repo => AppScope.of(context).repo;
  Future<List<PunchHistoryEntry>> _load() => _repo.punchHistory(widget.row.punchId);

  Future<void> _review(bool confirm) async {
    final reason = await _askReason(context, confirm ? '確認這筆打卡算數' : '這筆打卡不採用');
    if (reason == null || !mounted) return;
    try {
      await _repo.reviewPunch(widget.row.punchId, confirm, reason);
      widget.onReviewed?.call();
      if (!mounted) return;
      showMessage(context, confirm ? '已確認' : '已標不採用');
      setState(() {
        _decision = confirm ? 'confirmed' : 'rejected';
        // 確認＝照原本記的類別（更正過的也改回）；回到原本的類別，原本的漏打下班照樣成立（Codex P2）
        if (confirm) {
          _type = _rawType;
          _changed = false;
        }
        _fresh = null;
        _future = _load();
      });
      await _recheck();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 改成另一種（ops 0254）：更正過的再按＝改回原本的（確認）
  Future<void> _flip(String to, bool revert) async {
    final reason = await _askReason(context, revert ? '改回${punchTypeLabel(to)}' : '這筆其實是${punchTypeLabel(to)}');
    if (reason == null || !mounted) return;
    try {
      if (revert) {
        await _repo.reviewPunch(widget.row.punchId, true, reason);
      } else {
        await _repo.correctPunchType(widget.row.punchId, to, reason);
      }
      widget.onReviewed?.call();
      if (!mounted) return;
      showMessage(context, '已改成${punchTypeLabel(to)}');
      setState(() {
        _decision = revert ? 'confirmed' : (to == 'in' ? 'as_in' : 'as_out');
        _type = to;
        _changed = !revert;
        _fresh = null;
        _future = _load();
      });
      await _recheck();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  String? _type; // 這次更正後的類別（畫面上先更新）
  bool _changed = false; // 這次改過上下班：原本的「漏打下班」不一定還成立，不再照它寫（Codex P2）
  ({bool missingOut, bool missingIn})? _fresh; // 改過之後重新配對的結果（GPT63B-15）

  bool get _missOut => _fresh?.missingOut ?? widget.missingOut;
  bool get _missIn => _fresh?.missingIn ?? widget.missingIn;

  /// 改完重新配對：讀得到就照新的結果寫（不再叫人回上一頁看）
  Future<void> _recheck() async {
    final f = widget.recheck;
    if (f == null) return;
    try {
      final x = await f();
      if (mounted) {
        setState(() {
          _fresh = x;
          _changed = false;
        });
      }
    } catch (_) {}
  }

  /// 原始記的類別：匯出給的是更正後的，更正過就反過來
  String get _rawType {
    final r = widget.row;
    final corrected = r.review == 'as_in' || r.review == 'as_out';
    return corrected ? (r.punchType == 'in' ? 'out' : 'in') : r.punchType;
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final current = _decision ?? r.review;
    final type = _type ?? r.punchType;
    final corrected = current == 'as_in' || current == 'as_out';
    final other = type == 'in' ? 'out' : 'in';
    return Scaffold(
      appBar: AppBar(title: const Text('打卡紀錄')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        Text('${r.personName}・${punchTypeLabel(type)}', style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
        Text('${_mdHm(r.punchedAt)}・${r.storeName}・營業日 ${_md.format(r.businessDate)}', style: TextStyle(color: AppColors.muted)),
        const SizedBox(height: 8),
        Text(switch (current) {
          // 改過之後重新配對過了（GPT63B-15）：直接寫結果
          _ when _fresh != null && current != 'rejected' && _missOut =>
            '目前：${corrected ? '店長改成${punchTypeLabel(type)}，' : ''}漏打下班（這段不計入工時，要本人補登下班）',
          _ when _fresh != null && current != 'rejected' && _missIn =>
            '目前：${corrected ? '店長改成${punchTypeLabel(type)}，' : ''}漏打上班（這段不計入工時，要補登上班）',
          // 上班卡：14 小時內還沒下班不算漏打（可能還在上班），配到下班卡才計入工時（Codex P2）
          _ when _fresh != null && current != 'rejected' && type == 'in' =>
            '目前：${corrected ? '店長改成上班（原本記成下班）' : '上班'}。有配到下班卡就計入工時；還在上班的，下班打卡後才算',
          _ when _fresh != null && current != 'rejected' => corrected
              ? '目前：店長改成${punchTypeLabel(type)}（計入工時；原本記成${punchTypeLabel(other)}）'
              : '目前：${punchTypeLabel(type)}（計入工時）',
          // 在這裡改過上下班（含改回原本的）：配不配得成一段要前後一起看，不寫「計入工時」（GPT63-05）
          _ when type != r.punchType && current != 'rejected' => corrected
              ? '目前：店長改成${punchTypeLabel(type)}（原本記成${punchTypeLabel(other)}）。有沒有計入工時要看前後有沒有配成一段，回上一頁看'
              : '目前：改回${punchTypeLabel(type)}。有沒有計入工時要看前後有沒有配成一段，回上一頁看',
          _ when widget.missingOut && !_changed && current != 'rejected' => '目前：漏打下班（這段不計入工時，要本人補登下班）',
          _ when widget.missingIn && !_changed && current != 'rejected' => '目前：漏打上班（這段不計入工時，要補登上班）',
          'confirmed' => '目前：已確認（計入工時）',
          'rejected' => '目前：不採用（不計入工時）',
          'as_in' || 'as_out' => '目前：店長改成${punchTypeLabel(type)}（計入工時；原本記成${punchTypeLabel(other)}）',
          _ => r.status == 'pending'
              ? '目前：待確認（確認前不計入工時）'
              : r.source == 'amendment'
                  ? '目前：補登已核准（計入工時）'
                  : '目前：正常（計入工時）',
        }, style: TextStyle(
            color: (_missOut || _missIn) && !_changed && (_fresh != null || type == r.punchType) && current != 'rejected'
                ? AppColors.bad
                : current == null && r.status == 'pending'
                    ? AppColors.warn
                    : null,
            fontWeight: AppFont.label)),
        // 已核准的（補登核准、已確認）不再顯示確認／不採用（老闆 2026-11-18）
        if (!(r.source == 'amendment' || current == 'confirmed')) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            if (!corrected)
              FilledButton.tonal(onPressed: current == 'confirmed' ? null : () => _review(true), child: Text(current == null ? '確認' : '改成確認')),
            OutlinedButton(onPressed: current == 'rejected' ? null : () => _review(false), child: Text(current == null ? '不採用' : '改成不採用')),
          ]),
        ],
        // 上下班記反了：確認過的也能改（Codex P2），不採用的不用改
        if (current != 'rejected') ...[
          const SizedBox(height: 8),
          OutlinedButton(
              key: const Key('punch-detail-flip'),
              onPressed: () => _flip(other, corrected),
              child: Text(corrected ? '改回${punchTypeLabel(other)}' : '其實是${punchTypeLabel(other)}')),
          const SizedBox(height: 4),
          Text('要寫原因；店長不能審自己的打卡（老闆可以）', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ],
        const Divider(height: 24),
        Text('歷程', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        FutureBuilder<List<PunchHistoryEntry>>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) return Text(friendlyError(snap.error!), style: TextStyle(color: AppColors.bad));
            if (!snap.hasData) return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
            return Column(children: [
              for (final h in snap.data!)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(
                      h.action == 'review' ? (h.decision == 'confirmed' ? Icons.check_circle_outline : Icons.block) : Icons.history,
                      size: 20,
                      color: AppColors.muted),
                  title: Text('${h.label}・${h.actorName ?? '—'}'),
                  subtitle: Text([
                    _mdHm(h.at),
                    if (h.action.endsWith('punch') && h.decision == 'pending') '待確認',
                    if (h.reason != null && h.reason!.isNotEmpty)
                      h.action.endsWith('punch') ? h.reason!.split(' ').map(punchFlagLabel).join('、') : h.reason!,
                  ].join('・')),
                ),
            ]);
          },
        ),
      ]),
    );
  }
}

// ---------------- 打卡機 ----------------

class _KioskTab extends StatefulWidget {
  const _KioskTab({required this.membership});
  final Membership membership;
  @override
  State<_KioskTab> createState() => _KioskTabState();
}

class _KioskTabState extends State<_KioskTab> {
  late Future<List<KioskInfo>> _future = _load();
  String? _thisDevice;

  Repository get _repo => AppScope.of(context).repo;
  bool get _owner => widget.membership.role == Role.owner;

  /// 公版：哪幾台是用配對碼設好的平板（ops 0290）
  Set<String> _paired = const {};

  Future<List<KioskInfo>> _load() async {
    final prefs = await SharedPreferences.getInstance();
    _thisDevice = prefs.getString(kioskIdPref);
    final repo = _repo;
    final list = await repo.kiosks(widget.membership.storeId);
    if (AppConfig.selfSignup) {
      try {
        _paired = await repo.kioskPairedIds(widget.membership.storeId);
      } catch (_) {}
    }
    return list;
  }

  /// 換成打卡機畫面：先登出（打卡機畫面自己也會再登出一次），清掉整個頁面堆疊，按返回回不到後台
  Future<void> _openKiosk() async {
    final nav = Navigator.of(context, rootNavigator: true);
    await _repo.signOut();
    nav.pushNamedAndRemoveUntil('/kiosk', (_) => false);
  }

  Future<void> _confirmOpenKiosk() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('打開打卡畫面'),
        content: const Text('打開後這台會登出你的帳號，之後要回後台得重新登入。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('登出並打開')),
        ],
      ),
    );
    if (ok == true && mounted) await _openKiosk();
  }

  /// 設定店裡的打卡平板：跟打卡「開始使用」同一個（老闆 2026-12-12「打卡平板只留一種設法」）
  Future<void> _setAccount() async {
    if (await showKioskSetup(context, widget.membership) && mounted) setState(() => _future = _load());
  }

  Future<void> _disable(KioskInfo k) async {
    final paired = _paired.contains(k.id);
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(paired
            ? '解除打卡平板「${k.accountName ?? k.name}」？'
            : k.isAccount
                ? '取消打卡用帳號「${k.accountName ?? k.name}」？'
                : '停用「${k.name}」？'),
        content: Text(paired
            ? '解除後那台平板會自動登出、不能再打卡。之前的打卡紀錄都保留。要再用請重新產生配對碼。'
            : k.isAccount
                ? '取消後這個帳號登入就沒有「打卡」頁，其他功能照舊。之前的打卡紀錄都保留。'
                : '停用後這台的 QR 碼掃了會標「打卡機已停用」待確認。不能再開回來。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: Text(paired ? '解除' : (k.isAccount ? '取消打卡用帳號' : '停用'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repo.disableKiosk(k.id);
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<KioskInfo>>(
        future: _future,
        builder: (context, snap) => ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
          const InfoLine(
              text: AppConfig.selfSignup ? '把店裡的平板設成打卡機，員工輸入密碼就能打卡' : '店裡共用的帳號登入，第一頁就是密碼打卡',
              icon: Icons.info_outline,
              detail: '員工在店裡的平板或手機輸入自己的 4 位數打卡密碼，再按「上班」或「下班」（系統猜的那顆先亮；同店密碼不能重複），時間一律是伺服器時間。連錯 5 次鎖 1 分鐘。10 分鐘內再按同一種算重複，等你確認。'
                  '打卡密碼：「新增員工」時自動產生，同一個人各家店都一樣；忘記或想換，由店長在「員工」點人重設（店長的由老闆設）。'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (_owner)
              FilledButton.icon(
                  onPressed: _setAccount, icon: const Icon(Icons.tablet_mac_outlined), label: const Text('設定店裡的打卡平板')),
            if (_thisDevice != null)
              OutlinedButton.icon(
                onPressed: _confirmOpenKiosk,
                icon: const Icon(Icons.qr_code_2),
                label: const Text('打開這台的打卡畫面'),
              ),
          ]),
          const SizedBox(height: 8),
          if (snap.hasError) ErrorView(message: friendlyError(snap.error!), onRetry: () => setState(() => _future = _load())),
          if (snap.hasData)
            for (final k in snap.data!)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(k.isAccount ? Icons.person_pin_outlined : Icons.tablet_mac,
                    color: k.active ? AppColors.good : AppColors.muted),
                title: Text(_paired.contains(k.id)
                    ? '打卡平板：${k.accountName ?? k.name}'
                    : k.isAccount
                        ? '打卡用帳號：${k.accountName ?? k.name}'
                        : '${k.name}${k.id == _thisDevice ? '（這台）' : ''}'),
                subtitle: Text(k.active
                    ? (k.lastSeenAt == null ? '還沒開過打卡畫面' : '最後連線 ${_mdHm(k.lastSeenAt!)}')
                    : (_paired.contains(k.id) ? '已解除' : (k.isAccount ? '已取消' : '已停用'))),
                // 打卡用帳號只有老闆能取消（店長取消會被資料庫擋）
                trailing: k.active && (!k.isAccount || _owner)
                    ? TextButton(
                        onPressed: () => _disable(k),
                        child: Text(_paired.contains(k.id) ? '解除' : (k.isAccount ? '取消' : '停用')))
                    : null,
              ),
        ]),
      );
}

// ---------------- 員工資料（名單在 staff_screen.dart 的「員工」，修改清單 #30） ----------------

class StaffEditScreen extends StatefulWidget {
  const StaffEditScreen({super.key, required this.membership, required this.entry, this.pin, this.punchExempt,
      this.payMonth, this.onRatesChanged});
  /// 從薪資草稿進來時，新增預設從該月初生效。修改既有薪率仍用原本日期。
  final DateTime? payMonth;
  final VoidCallback? onRatesChanged;
  final Membership membership;
  final StaffEntry entry;
  final PinStatus? pin; // 打卡密碼設了沒（ops 0112）；null＝資料庫還沒更新，不顯示
  final bool? punchExempt; // 不用打卡（ops 0134）；null＝資料庫還沒更新，不顯示
  @override
  State<StaffEditScreen> createState() => _StaffEditScreenState();
}

class _StaffEditScreenState extends State<StaffEditScreen> {
  late final _phone = TextEditingController(text: widget.entry.phone);
  late final _ec = TextEditingController(text: widget.entry.emergencyContact);
  late final _ep = TextEditingController(text: widget.entry.emergencyPhone);
  late final _nid = TextEditingController(text: widget.entry.identityMasked ? '' : widget.entry.nationalId);
  late final _bank = TextEditingController(text: widget.entry.identityMasked ? '' : widget.entry.bankCode);
  late final _acct = TextEditingController(text: widget.entry.identityMasked ? '' : widget.entry.bankAccount);
  late DateTime? _hire = widget.entry.hireDate;
  late DateTime? _leave = widget.entry.leaveDate;
  // 公版只在有生效日的薪率上選計薪方式，存聯絡資料不回寫舊的計薪方式。
  late String? _payType = widget.entry.payType;
  bool _rateBusy = false;
  bool _ratesSaved = false;
  late bool _verified = widget.entry.userVerified;
  /// 老闆按了「解除對應」（GPT CR-HR-07：原本的「取消確認」回員工頁又會被自動確認回去）
  bool _unlinked = false;
  late bool? _hasPin = widget.pin?.hasPin;
  late bool? _punchExempt = widget.punchExempt;
  Future<List<PayRate>>? _rates;
  bool _saving = false;

  /// 改了沒存就按返回先問（第三輪實測 #1：電話、身分、到職日改到一半按返回，直接不見）
  late final String _initial = _snap();
  String _snap() => [
        for (final c in [_phone, _ec, _ep, _nid, _bank, _acct]) c.text.trim(),
        _hire?.toIso8601String() ?? '',
        _leave?.toIso8601String() ?? '',
        _payType ?? '',
      ].join('\u0001');

  bool get _owner => widget.membership.role == Role.owner;

  /// 到職日：老闆、店長（班表人員資料的寫入權限，ops 0028）
  bool get _canEditHire => _owner || widget.membership.role == Role.manager;

  /// 離職日看開頁時的資料決定要不要顯示，編輯中清掉不會整行消失
  // 兩家店（老闆 2026-12-12）：還沒設離職日的一律用「設定離職…」（關掉顯示在班表的人也是），設好的才直接改日期
  bool get _showLeave => leaveRemovesFromList ? widget.entry.leaveDate != null : widget.entry.showsLeaveDate;

  /// 薪率、計薪方式：老闆全部；店長改別人的（ops 0110），自己的只能看（比照第一階段自審規則）
  bool get _canEditPay => canEditStaffRate(context, widget.membership, widget.entry);
  Repository get _repo => AppScope.of(context).repo;
  String? _t(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _initial; // 開頁時記下原本的內容
    if (canViewStaffRate(context, widget.membership, widget.entry)) _rates ??= _repo.payRates(widget.entry.personId);
    if (!_hoursAsked && _canEditHire && paidByHour(widget.entry)) _loadHours();
  }

  // 領時薪的人特休一天給幾小時（ops 0369）：改了馬上存，不用再按儲存
  bool _hoursAsked = false, _hoursReady = false;
  double? _leaveHours;
  Future<void> _loadHours() async {
    _hoursAsked = true;
    try {
      final all = await _repo.leaveDayHours(widget.membership.storeId);
      if (all != null && mounted) {
        setState(() {
          _hoursReady = true;
          _leaveHours = all[widget.entry.personId];
        });
      }
    } catch (_) {} // 讀不到就不顯示這一列
  }

  @override
  void dispose() {
    for (final c in [_phone, _ec, _ep, _nid, _bank, _acct]) {
      c.dispose();
    }
    super.dispose();
  }

  /// 帳號對應：平常在「班表人員」指定就生效（ops 0125）。這裡留給老闆確認／取消以前員工自己選的
  Future<void> _verify(bool verify) async {
    final e = widget.entry;
    if (verify) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('確認帳號綁定'),
          content: Text('確定「${e.userName ?? '這個帳號'}」就是 ${e.name} 本人？確認後這個帳號看得到 ${e.name} 的身分證、銀行帳號、薪資，也能用這個名字打卡。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('是本人，確認')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    try {
      await _repo.verifyBinding(e.personId, e.userId!, verify: verify);
      if (!mounted) return;
      setState(() => _verified = verify);
      showMessage(context, verify ? '已確認' : '已取消確認');
    } catch (err) {
      if (mounted) showMessage(context, friendlyError(err), error: true);
    }
  }

  /// 解除這個人跟 App 帳號的對應（不是本人、連錯人）：解除後不會再被自動確認回去
  Future<void> _unlink() async {
    final e = widget.entry;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('解除對應'),
        content: Text('「${e.userName ?? '這個帳號'}」不再是 ${e.name}：看不到他的出勤、薪資單，也不能用這個名字打卡。'
            '之後要連回來，再給他一組 App 邀請碼。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('解除')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repo.assignShiftAccount(e.personId, null);
      if (!mounted) return;
      setState(() {
        _unlinked = true;
        _verified = false;
      });
      showMessage(context, '已解除對應');
    } catch (err) {
      if (mounted) showMessage(context, friendlyError(err), error: true);
    }
  }

  Widget _binding() {
    final e = widget.entry;
    if (e.userId == null || _unlinked) {
      return InfoLine(
          text: sw('還沒對應 App 帳號'),
          icon: Icons.link_off,
          detail: '他用新增時給的 App 邀請碼加入，就會自動連好，不用另外設定。'
              '還沒連好的人照樣能在店裡的平板用密碼打卡，只是登入後看不到自己的出勤和薪資單。');
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      InfoLine(
          text: 'App 帳號 ${e.userName ?? '—'}・${_verified ? '已對應' : '還沒生效'}',
          icon: _verified ? Icons.verified_user_outlined : Icons.hourglass_empty,
          detail: '還沒生效的是以前員工自己選的：老闆或店長打開「員工」時會自動確認，也可以在這裡按「確認是本人」。'),
      if (_owner)
        Align(
          alignment: Alignment.centerLeft,
          child: _verified
              ? TextButton(key: const Key('binding-unlink'), onPressed: _unlink, child: const Text('解除對應'))
              : FilledButton.tonal(onPressed: () => _verify(true), child: const Text('確認是本人')),
        )
      else if (!_verified)
        // 帳號自動對應（老闆 2026-12-16）：打開「員工」就自動確認
        Text('打開「右上角 ⋯ → 員工」就會自動確認', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
    ]);
  }

  /// 打卡密碼：已設定／未設定（看不到密碼本身）；老闆、店長可設定、重設、清除；店長自己的：沒設時自己設，之後由老闆重設（ops 0141）
  Widget _pinRow() {
    final p = widget.pin!;
    final canClear = p.canSet && (_owner || widget.membership.role == Role.manager);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.dialpad, color: _hasPin! ? AppColors.good : AppColors.muted),
      title: Text(_hasPin! ? '打卡密碼：已設定' : '打卡密碼：未設定'),
      subtitle: Text(p.canSet
          ? '4 位數字、不能太好猜；設好之後誰都看不到。員工忘記了在這裡重設'
          : (p.mine
              // GPT63B-12：沒設定時原本也寫「已經設好了」
              ? (_hasPin! ? '已經設好了；忘記或想換，請老闆重設' : '還沒設定；請老闆幫你設')
              : '只有老闆、店長能設定')),
      trailing: !p.canSet
          ? null
          : OutlinedButton(
              onPressed: () async {
                final changed = await editPunchPin(context,
                    personId: p.personId, name: widget.entry.name, hasPin: _hasPin!, canClear: canClear, self: p.mine);
                if (!changed || !mounted) return;
                // 重新讀一次設了沒（清除、設定都會改）
                final fresh = (await _repo.pinStatus(widget.membership.storeId))?.where((x) => x.personId == p.personId).firstOrNull;
                if (mounted && fresh != null) setState(() => _hasPin = fresh.hasPin);
              },
              child: Text(_hasPin! ? '重設' : '設定'),
            ),
    );
  }

  /// 不用打卡（ops 0134，老闆 2026-11-18）：只有老闆能改，按了馬上生效
  Widget _punchExemptRow() => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _punchExempt!,
        onChanged: !_owner
            ? null
            : (v) async {
                try {
                  await _repo.setPunchExempt(widget.membership.storeId, widget.entry.personId, v);
                  if (!mounted) return;
                  setState(() => _punchExempt = v);
                  showMessage(context, v ? '${widget.entry.name} 不用打卡了' : '${widget.entry.name} 要照常打卡');
                } catch (e) {
                  if (mounted) showMessage(context, friendlyError(e), error: true);
                }
              },
        title: const Text('不用打卡'),
        subtitle: Text(
            _owner ? '沒打卡不會列異常，比對班表也不列他；薪資仍照班表帶入' : '只有老闆能改。開著＝沒打卡不會列異常、比對班表不列',
            style: const TextStyle(fontSize: AppType.small)),
      );

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final store = widget.membership.storeId, p = widget.entry.personId;
      // 只寫這次改了的欄位：開著這頁時別人設了離職日、改了緊急聯絡人，存電話不會蓋回去（GPT CR-HR-10）
      final e = widget.entry;
      String? n(String? v) => (v ?? '').trim().isEmpty ? null : v!.trim();
      final changed = {
        if (_t(_phone) != n(e.phone)) 'phone',
        if (_t(_ec) != n(e.emergencyContact)) 'ec',
        if (_t(_ep) != n(e.emergencyPhone)) 'ep',
        if (_leave != e.leaveDate) 'leave',
      };
      if (changed.isNotEmpty || (!AppConfig.selfSignup && _canEditPay && _payType != e.payType)) {
        await _repo.saveStaffHr(store, p,
            phone: _t(_phone),
            emergencyContact: _t(_ec),
            emergencyPhone: _t(_ep),
            leaveDate: _leave,
            payType: !AppConfig.selfSignup && _canEditPay ? _payType : null,
            only: changed);
      }
      if (_canEditHire && _hire != widget.entry.hireDate) await _repo.saveHireDate(store, p, _hire);
      // 從薪資草稿回來，沒改身分或帳號就不要重送開頁時的舊值。
      final identityChanged = _t(_nid) != (e.identityMasked ? null : n(e.nationalId)) ||
          _t(_bank) != (e.identityMasked ? null : n(e.bankCode)) ||
          _t(_acct) != (e.identityMasked ? null : n(e.bankAccount));
      if (_owner && (!AppConfig.selfSignup || identityChanged)) {
        await _repo.saveStaffIdentity(store, p, nationalId: _t(_nid), bankCode: _t(_bank), bankAccount: _t(_acct));
      }
      markOverviewDataChanged(); // 總覽的人事、損益跟著重算（驗收報告 GPT63C 01）
      // 剛填好到職日、已經滿半年：這一年的特休已經用了幾天（沒有人要問就直接過）
      if (mounted && _canEditHire && _hire != null && _hire != e.hireDate) {
        await askSpecialLeave(context, _repo, store, only: {p});
      }
      if (mounted) {
        showMessage(context, '已儲存');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  Future<void> _editRate([PayRate? old]) async {
    if (_rateBusy || _saving || !_canEditPay) return;
    setState(() => _rateBusy = true);
    try {
      final others = await _rates ?? const <PayRate>[];
      if (!mounted) return;
      final saved = await editStaffPayRate(context,
          membership: widget.membership,
          entry: widget.entry,
          old: old,
          others: others,
          preferredType: AppConfig.selfSignup ? others.firstOrNull?.payType ?? _payType : _payType,
          payMonth: widget.payMonth);
      if (!saved || !mounted) return;
      _refreshRates();
      showMessage(
          context,
          AppConfig.selfSignup
              ? '薪資已儲存，已發布的薪資單不變'
              : old == null
                  ? '薪資已存好（不用再按儲存）。下面的電話、身分資料改了才要按「儲存」'
                  : '薪資已修改。已經發布的薪資單不會跟著變',
          top: true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _rateBusy = false);
    }
  }

  void _refreshRates() {
    setState(() {
      _ratesSaved = true;
      _rates = _repo.payRates(widget.entry.personId);
    });
    widget.onRatesChanged?.call();
  }

  Future<void> _deleteRate(PayRate r) async {
    if (_rateBusy || _saving || !_canEditPay) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('刪除這筆薪資？'),
        content: Text('${DateFormat('yyyy/M/d').format(r.effectiveFrom)} 起・${payTypeLabel(r.payType)} ${ntd(r.amount)}\n\n已經發布的薪資單不會跟著變。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('刪除')),
        ],
      ),
    );
    if (ok != true || !mounted || !_canEditPay) return;
    if (AppConfig.selfSignup && storeReadOnly(context)) {
      showReadOnlyNotice(context);
      return;
    }
    setState(() => _rateBusy = true);
    try {
      if (!await _rateStillCurrent(context, widget.membership, widget.entry, r) || !mounted) return;
      await _repo.deletePayRate(r.id);
      markOverviewDataChanged(); // 總覽的人事、損益跟著重算（驗收報告 GPT63C 01）
      if (mounted) _refreshRates();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _rateBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    return UnsavedGuard(
      dirty: () => _snap() != _initial,
      busy: _saving || _rateBusy,
      child: Scaffold(
      appBar: AppBar(title: Text(e.name)),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        if (AppConfig.selfSignup && canViewStaffRate(context, widget.membership, e)) ...[
          _salaryHistory(),
          const Divider(),
        ],
        _binding(),
        if (_punchExempt != null) _punchExemptRow(),
        if (widget.pin != null && !(_punchExempt ?? false)) _pinRow(),
        const Divider(),
        HintTextField(controller: _phone, keyboardType: TextInputType.phone, label: '電話', hint: staffPhoneHint),
        TextField(controller: _ec, decoration: const InputDecoration(labelText: '緊急聯絡人')),
        HintTextField(controller: _ep, keyboardType: TextInputType.phone, label: '緊急聯絡電話', hint: staffPhoneHint),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(_hire == null ? '到職日：未填' : '到職日：${DateFormat('yyyy/M/d').format(_hire!)}'),
          subtitle: _hire == null && _canEditHire ? const Text('影響計薪名單；先加進來、之後才上班的填第一天') : null,
          trailing: _hire == null || !_canEditHire
              ? null
              : IconButton(tooltip: '清除', onPressed: () => setState(() => _hire = null), icon: const Icon(Icons.clear)),
          onTap: !_canEditHire
              ? null
              : () async {
                  final d = await showDatePicker(
                      context: context, initialDate: _hire ?? bizToday(), firstDate: DateTime(2010), lastDate: DateTime(bizToday().year + 1, 12, 31));
                  if (d != null) setState(() => _hire = d);
                },
        ),
        if (_hoursReady)
          ListTile(
            key: const Key('staff-leave-hours'),
            contentPadding: EdgeInsets.zero,
            title: Text('特休一天給幾小時：${_leaveHours == null ? '還沒填' : '${dayText(_leaveHours!)} 小時'}'),
            subtitle: Text(_leaveHours == null ? '他領時薪，沒填的話休特休不會算錢' : '他領時薪，休特休照這個時數算錢',
                style: TextStyle(color: _leaveHours == null ? AppColors.warn : null)),
            trailing: const Icon(Icons.chevron_right),
            onTap: _saving
                ? null
                : () async {
                    final h = await askLeaveDayHours(context,
                        storeId: widget.membership.storeId, personId: e.personId, name: e.name, now: _leaveHours);
                    if (h != null && mounted) setState(() => _leaveHours = h);
                  },
          ),
        // 離職：一個入口（兩份實測 12/9）——選最後工作日，之後的班一起清掉、提醒停帳號
        if (!AppConfig.selfSignup && !_showLeave && _canEditHire && (widget.entry.active || leaveRemovesFromList))
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('staff-leave'),
              onPressed: _saving
                  ? null
                  : () async {
                      final done = await showStaffLeaveFlow(context,
                          membership: widget.membership, entry: widget.entry, pin: widget.pin);
                      if (!done || !context.mounted) return;
                      showMessage(context, '已設定離職');
                      await offerStaffLeaveTodo(context, widget.membership.storeId, widget.entry.personId);
                      if (context.mounted) Navigator.pop(context);
                    },
              icon: const Icon(Icons.logout, size: 18),
              label: const Text('設定離職…'),
            ),
          ),
        if (_showLeave)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_leave == null ? '離職日：未填' : '離職日：${DateFormat('yyyy/M/d').format(_leave!)}'),
            trailing: _leave == null ? null : IconButton(tooltip: '清除', onPressed: () => setState(() => _leave = null), icon: const Icon(Icons.clear)),
            onTap: () async {
              final d = await showDatePicker(
                  context: context, initialDate: _leave ?? bizToday(), firstDate: DateTime(2020), lastDate: DateTime(bizToday().year + 1, 12, 31));
              if (d != null) setState(() => _leave = d);
            },
          ),
        const Divider(),
        Text('身分證、銀行帳號', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        if (!_owner) ...[
          InfoLine(text: '身分證 ${e.nationalId ?? '未填'}', icon: Icons.badge_outlined),
          InfoLine(text: '帳號 ${e.bankCode ?? ''} ${e.bankAccount ?? '未填'}', icon: Icons.account_balance_outlined),
        ] else ...[
          HintTextField(controller: _nid, label: '身分證字號', hint: nationalIdHint),
          TextField(controller: _bank, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '銀行代碼')),
          TextField(
              controller: _acct,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9-]'))],
              decoration: const InputDecoration(labelText: '帳號')),
        ],
        if (!AppConfig.selfSignup && (_owner || e.canSeePay)) ...[
          const Divider(),
          Row(children: [
            Text('計薪方式', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(width: 12),
            for (final t in const ['hourly', 'monthly', 'daily']) ...[
              SelectChip(
                  label: Text(payTypeLabel(t)),
                  selected: _payType == t,
                  onSelected: _canEditPay ? (_) => setState(() => _payType = t) : null),
              const SizedBox(width: 8),
            ],
          ]),
          if (!_canEditPay) Text('你自己的薪資只能看，要改請找老闆', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          _salaryHistory(),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _saving || _rateBusy ? null : _save,
          child: Text(_saving ? '儲存中…' : '儲存'),
        ),
      ]),
    ));
  }

  Widget _salaryHistory() => FutureBuilder<List<PayRate>>(
    future: _rates,
    builder: (context, snap) {
      final ready = snap.connectionState == ConnectionState.done && !snap.hasError;
      final canEdit = _canEditPay && !_saving && !_rateBusy && ready;
      final month = widget.payMonth;
      // 歷史由生效日新到舊排列，草稿帶入月底前最後一筆。
      final rates = snap.data ?? const <PayRate>[];
      final applied = month == null
          ? null
          : rates.where((r) => r.effectiveFrom.isBefore(DateTime(month.year, month.month + 1))).firstOrNull;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  month != null
                      ? '${month.year} 年 ${month.month} 月薪資'
                      : AppConfig.selfSignup
                      ? '薪資紀錄'
                      : '薪資（生效日歷史）',
                  style: AppConfig.selfSignup
                      ? const TextStyle(fontWeight: AppFont.heading)
                      : TextStyle(color: AppColors.muted, fontSize: AppType.small),
                ),
              ),
              if (_canEditPay)
                TextButton.icon(
                  key: const Key('staff-rate-add'),
                  onPressed: canEdit ? () => _editRate() : null,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text(AppConfig.selfSignup ? '新增薪資' : '新增'),
                ),
            ],
          ),
          if (snap.hasError) ...[
            Text(friendlyError(snap.error!), style: TextStyle(color: AppColors.bad)),
            TextButton(
              onPressed: () => setState(() => _rates = _repo.payRates(widget.entry.personId)),
              child: const Text('重試'),
            ),
          ] else if (!ready)
            const LinearProgressIndicator(),
          if (AppConfig.selfSignup && _ratesSaved)
            Text(
              '薪資已儲存，其他資料請另存',
              style: TextStyle(color: AppColors.good, fontSize: AppType.small),
            ),
          if (AppConfig.selfSignup && !_canEditPay)
            Text(
              '你自己的薪資只能看，要改請找老闆',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small),
            ),
          if (ready && month != null && applied == null)
            Text('這個月還沒有適用的薪資', style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          if (ready)
            for (final r in rates)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  '${DateFormat('yyyy/M/d').format(r.effectiveFrom)} 起・${payTypeLabel(r.payType)} ${ntd(r.amount)}',
                ),
                subtitle: Text(
                  [
                    if (month != null && r == applied) '${month.month} 月適用',
                    if (r.insuredSalary != null) '投保 ${ntd(r.insuredSalary!)}',
                    '勞退自提 ${r.pensionSelfRate.toStringAsFixed(r.pensionSelfRate % 1 == 0 ? 0 : 1)}%',
                  ].join('・'),
                ),
                onTap: canEdit ? () => _editRate(r) : null,
                trailing: _canEditPay
                    ? IconButton(
                        tooltip: '刪除',
                        onPressed: canEdit ? () => _deleteRate(r) : null,
                        icon: const Icon(Icons.delete_outline),
                      )
                    : null,
              ),
        ],
      );
    },
  );
}

/// 員工與薪資權限分開。員工頁拿到的身分可能是為了員工權限暫時調整過的。
bool canViewStaffRate(BuildContext context, Membership membership, StaffEntry entry) {
  if (membership.role == Role.owner) return true;
  if (!entry.canSeePay) return false;
  if (!AppConfig.selfSignup) return true;
  final actual = AppScope.of(context).memberships.where((m) => m.storeId == membership.storeId).firstOrNull;
  return (actual ?? membership).sees('payroll');
}

bool canEditStaffRate(BuildContext context, Membership membership, StaffEntry entry) =>
    membership.role == Role.owner ||
    (membership.role == Role.manager &&
        canViewStaffRate(context, membership, entry) &&
        entry.userId != AppScope.of(context).repo.currentUserId);

/// 從草稿或員工頁開著編輯視窗時，已被其他人改過的薪資歷史要先重讀。
Future<bool> _rateStillCurrent(BuildContext context, Membership membership, StaffEntry entry, PayRate seen) async {
  if (!AppConfig.selfSignup) return true;
  final repo = AppScope.of(context).repo;
  final rates = await repo.payRates(entry.personId);
  if (!context.mounted || !canEditStaffRate(context, membership, entry) || storeReadOnly(context)) return false;
  final current = rates.where((r) => r.id == seen.id).firstOrNull;
  if (current != null && current.effectiveFrom == seen.effectiveFrom && current.payType == seen.payType &&
      current.amount == seen.amount && current.insuredSalary == seen.insuredSalary &&
      current.pensionSelfRate == seen.pensionSelfRate && current.note == seen.note) {
    return true;
  }
  showMessage(context, '這筆薪資已變動，請重新開啟員工資料再確認。', error: true);
  return false;
}

/// 薪率獨立儲存，取消或儲存其他員工資料不覆蓋這筆紀錄。
Future<bool> editStaffPayRate(
  BuildContext context, {
  required Membership membership,
  required StaffEntry entry,
  required List<PayRate> others,
  PayRate? old,
  String? preferredType,
  DateTime? payMonth,
}) async {
  final repo = AppScope.of(context).repo;
  if (!canEditStaffRate(context, membership, entry)) return false;
  if (AppConfig.selfSignup && storeReadOnly(context)) {
    showReadOnlyNotice(context);
    return false;
  }
  String num0(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toString();
  final amount = TextEditingController(text: old == null ? '' : num0(old.amount)),
      insured = TextEditingController(text: old?.insuredSalary == null ? '' : num0(old!.insuredSalary!)),
      pension = TextEditingController(text: old == null ? '0' : num0(old.pensionSelfRate));
  // 新增正職預設月薪、兼職預設時薪（試用報告 2026-12-04：新增正職後計薪方式還是時薪）
  var type = old?.payType ?? preferredType ?? (entry.kind == 'full' ? 'monthly' : 'hourly');
  final month = payMonth;
  var from = old?.effectiveFrom ?? (month == null ? bizToday() : DateTime(month.year, month.month));
  final first = DateTime(2015);
  final last = DateTime(bizToday().year + 2, 12, 31);
  // 填錯時寫在欄位下面（試用報告 2026-12-04：金額空白、勞退自提超過 6 時按「新增」完全沒反應，以為存不了）
  String? amountErr, insuredErr, pensionErr;
  // 公版：低於最低工資時在金額下面提醒（不擋存檔，#17）。「現在」「下次調整後」照那天實際用的那一筆比
  String? wageNote() {
    final a = double.tryParse(amount.text.trim());
    if (!AppConfig.selfSignup || a == null || a <= 0) return null;
    return minWageNote(
      type,
      a,
      from,
      today: bizToday(),
      fullTime: entry.kind == 'full',
      later: [
        for (final x in others)
          if (x.id != old?.id && x.effectiveFrom.isAfter(from)) (from: x.effectiveFrom, type: x.payType, amount: x.amount)
      ],
    );
  }

  final route = DialogRoute<PayRate>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) => AlertDialog(
        title: Text(old == null ? '新增薪資' : '修改薪資'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  SelectChip(
                    label: const Text('時薪'),
                    selected: type == 'hourly',
                    onSelected: (_) => set(() => type = 'hourly'),
                  ),
                  SelectChip(
                    label: const Text('月薪'),
                    selected: type == 'monthly',
                    onSelected: (_) => set(() => type = 'monthly'),
                  ),
                  SelectChip(
                    label: const Text('日薪'),
                    selected: type == 'daily',
                    onSelected: (_) => set(() => type = 'daily'),
                  ),
                ],
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('生效日 ${DateFormat('yyyy/M/d').format(from)}'),
                subtitle: Text(rateMonthHint(from, others.where((x) => x.id != old?.id).map((x) => x.effectiveFrom))),
                trailing: const Icon(Icons.edit_calendar_outlined),
                onTap: () async {
                  final x = await showDatePicker(
                    context: d,
                    initialDate: from,
                    firstDate: from.isBefore(first) ? from : first,
                    lastDate: from.isAfter(last) ? from : last,
                  );
                  if (x != null && d.mounted) set(() => from = x);
                },
              ),
              // 負號、字母打了不收、欄位下面說原因（實測 1210 #14：-5000 打得進去）；時薪可以有小數
              NumberField(
                controller: amount,
                decimals: true,
                grouping: false,
                negative: '金額不能是負數',
                onChanged: (_) => set(() => amountErr = null),
                decoration: InputDecoration(
                  labelText: '金額',
                  errorText: amountErr,
                  helperText: wageNote(),
                  helperMaxLines: 3,
                  helperStyle: TextStyle(color: AppColors.warn),
                ),
              ),
              NumberField(
                controller: insured,
                grouping: false,
                onChanged: (_) => insuredErr == null ? null : set(() => insuredErr = null),
                decoration: InputDecoration(labelText: '投保薪資級距（可空白）', errorText: insuredErr),
              ),
              NumberField(
                controller: pension,
                decimals: true,
                grouping: false,
                onChanged: (_) => pensionErr == null ? null : set(() => pensionErr = null),
                decoration: InputDecoration(labelText: '勞退自提 %（0～6）', errorText: pensionErr),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final a = double.tryParse(amount.text.trim());
              final insText = insured.text.trim();
              final penText = pension.text.trim();
              final pr = penText.isEmpty ? 0.0 : double.tryParse(penText);
              set(() {
                amountErr = amount.text.trim().isEmpty ? '請填金額' : (a == null || a <= 0 ? '金額要是大於 0 的數字' : null);
                insuredErr = insText.isNotEmpty && double.tryParse(insText) == null ? '要是數字，或留空白' : null;
                pensionErr = pr == null || pr < 0 || pr > 6 ? '要在 0 到 6 之間' : null;
              });
              if (amountErr != null || insuredErr != null || pensionErr != null) return;
              Navigator.pop(
                d,
                PayRate(
                  id: old?.id ?? '',
                  effectiveFrom: from,
                  payType: type,
                  amount: a!,
                  insuredSalary: double.tryParse(insText),
                  pensionSelfRate: pr!,
                ),
              );
            },
            key: const Key('staff-rate-save'),
            child: Text(
              AppConfig.selfSignup
                  ? '儲存薪資'
                  : old == null
                  ? '新增'
                  : '儲存',
            ),
          ),
        ],
      ),
    ),
  );
  final r = await Navigator.of(context, rootNavigator: true).push(route);
  // 等退場動畫結束，數字欄位不再使用控制器時才釋放。
  route.completed.then((_) {
    for (final c in [amount, insured, pension]) {
      c.dispose();
    }
  });
  if (r == null || !context.mounted || !canEditStaffRate(context, membership, entry)) return false;
  if (AppConfig.selfSignup && storeReadOnly(context)) {
    showReadOnlyNotice(context);
    return false;
  }
  try {
    if (old == null) {
      await repo.addPayRate(membership.storeId, entry.personId, r);
    } else {
      if (!await _rateStillCurrent(context, membership, entry, old)) return false;
      await repo.updatePayRate(r);
    }
    markOverviewDataChanged(); // 總覽的人事、損益跟著重算（驗收報告 GPT63C 01）
    return true;
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
}
