import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/staff_order.dart';
import '../data/store_features.dart';
import '../services/clock.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/read_only.dart';
import 'attendance_check_screen.dart' show attendancePill, editShiftMarkTimes;
import 'attendance_screen.dart' show showAmendmentForm;

/// 出勤管理「待處理」（ops 0386，老闆 2026-12-29）：原本的「異常」和「比對班表」合成一頁。
/// 一個人一天一筆，那天所有的問題都在裡面；沒問題的勾起來，一次「確認正常」。
/// 列最近兩個月還沒處理的，不用選期間：處理完就清空了。
class AttendanceTodoTab extends StatefulWidget {
  const AttendanceTodoTab(
      {super.key, required this.membership, required this.data, required this.codeTimes, required this.changed, required this.count});
  final Membership membership;
  final ShiftMonth data;
  final Map<String, String> codeTimes;

  /// 別的分頁審核、補登成功就加一，這裡跟著重讀；這裡做完也加一
  final ValueNotifier<int> changed;

  /// 還有幾筆（分頁名稱旁邊的數字）
  final ValueNotifier<int> count;
  @override
  State<AttendanceTodoTab> createState() => _AttendanceTodoTabState();
}

typedef _Loaded = ({List<AttendanceTodo> list, List<AttendanceConfirmed> done, List<ShiftMarkTime> times, AttendanceSettings settings});

final _md = DateFormat('M/d（E）', 'zh_TW');
String _hm(DateTime? t) => t == null ? '—' : DateFormat('HH:mm').format(toTaipei(t));

/// 差多少標紅；沒排班、漏打標黃；補登是有人在等，用金色
Color _color(String kind) => switch (kind) {
      'amendment' => AppColors.primary,
      'no_schedule' || 'missing_in' || 'missing_out' || 'pending' || 'duplicate' || 'long_shift' || 'short_shift' => AppColors.warn,
      _ => AppColors.bad,
    };

class _AttendanceTodoTabState extends State<AttendanceTodoTab> with AutomaticKeepAliveClientMixin {
  late Future<_Loaded> _future = _load();
  _Loaded? _now; // 畫面上這一份
  final _picked = <String, String>{}; // 勾了哪幾筆 → 勾的時候看到的內容
  String? _group; // 只看哪一類
  bool _busy = false;
  int _reads = 0; // 第幾次讀：先送出去、比較晚回來的那一份不要蓋掉新的
  final _acting = <String>{}; // 單獨處理的那幾件：送出去到重讀回來之前，再按一次不重複送
  bool _showDone = false;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.changed.addListener(_reload);
  }

  @override
  void dispose() {
    widget.changed.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _future = _load();
    });
  }

  Future<_Loaded> _load() async {
    final read = ++_reads;
    final repo = _repo, to = bizToday(), from = DateTime(to.year, to.month, to.day - 62); // await 之後不再讀 context
    final r = await Future.wait<Object>([
      repo.attendanceTodo(_store, from, to),
      repo.attendanceConfirmed(_store, from, to).catchError((_) => <AttendanceConfirmed>[]),
      repo.shiftMarkTimes(_store).catchError((_) => <ShiftMarkTime>[]),
      attendanceSettingsOrFallback(repo, _store),
      fullTimeIdsAllStores(repo, _store, widget.data),
    ]);
    final full = r[4] as Set<String>;
    final d = (
      list: fullTimeFirst(r[0] as List<AttendanceTodo>, (t) => full.contains(t.personId), group: (t) => t.businessDate), // 同一天裡正職在前
      done: r[1] as List<AttendanceConfirmed>,
      times: r[2] as List<ShiftMarkTime>,
      settings: r[3] as AttendanceSettings,
    );
    if (mounted && read == _reads) {
      _now = d;
      final same = {for (final t in d.list) t.id: t.content};
      _picked.removeWhere((id, content) => same[id] != content); // 不見了、內容變了的，不算勾過
      if (_group case final g? when !d.list.any((t) => t.inGroup(g))) _group = null; // 這一類處理完了，回到全部
      _acting.clear();
      widget.count.value = d.list.length;
    }
    return d;
  }

  List<AttendanceTodo> get _shown => [
        for (final t in _now?.list ?? const <AttendanceTodo>[])
          if (_group == null || t.inGroup(_group!)) t
      ];
  List<AttendanceTodo> get _chosen => [for (final t in _now?.list ?? const <AttendanceTodo>[]) if (_picked.containsKey(t.id)) t];

  void _pick(AttendanceTodo t, bool on) => setState(() => on ? _picked[t.id] = t.content : _picked.remove(t.id));

  // ---------------- 一次確認正常 ----------------

  Future<void> _confirm() async {
    final list = _chosen;
    if (list.isEmpty || _busy) return;
    final notes = todoConfirmNotes(list);
    if (notes.isNotEmpty) {
      final go = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('確認 ${list.length} 筆正常？'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final n in notes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('・', style: TextStyle(color: AppColors.primary)),
                    Expanded(child: Text(n, style: const TextStyle(height: 1.5))),
                  ]),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('取消')),
            FilledButton(key: const Key('todo-confirm-go'), onPressed: () => Navigator.pop(d, true), child: const Text('確認正常')),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }
    setState(() => _busy = true);
    List<TodoFailure> bad;
    try {
      bad = await _repo.confirmTodos(_store, list);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false); // 沒送出去，勾著的都還在
      showMessage(context, friendlyError(e), error: true, above: _barKey);
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _picked.clear();
    });
    widget.changed.value++;
    final ok = [for (final t in list) if (!bad.any((f) => f.personId == t.personId && f.businessDate == t.businessDate)) t];
    final back = ok.where((t) => t.undoable).length;
    if (ok.isNotEmpty) {
      final where = back == 0 ? '' : back == ok.length ? '，要改回在最下面的「已確認」' : '，其中 $back 筆可以在最下面的「已確認」改回';
      showMessage(context, '已確認 ${ok.length} 筆$where', top: true);
    }
    if (bad.isNotEmpty) await _tellFailures(list, bad);
  }

  Future<void> _tellFailures(List<AttendanceTodo> list, List<TodoFailure> bad) {
    String name(TodoFailure f) => list.firstWhere((t) => t.personId == f.personId).personName;
    return showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('有 ${bad.length} 筆沒有確認'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final f in bad)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: '${name(f)} ${_md.format(f.businessDate)}\n', style: const TextStyle(fontWeight: AppFont.label)),
                      TextSpan(text: f.reason, style: TextStyle(color: AppColors.muted)),
                    ]),
                    style: const TextStyle(height: 1.5)),
              ),
          ]),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('知道了'))],
      ),
    );
  }

  // ---------------- 單獨處理：漏打、待確認、重複、補登、沒打卡 ----------------

  /// [key]：哪一件（同一件連按兩下只送一次）
  Future<void> _run(String key, Future<void> Function() f, String done) async {
    if (!_acting.add(key)) return;
    try {
      await f();
      if (!mounted) return;
      showMessage(context, done, top: true);
      widget.changed.value++;
    } catch (e) {
      _acting.remove(key);
      if (!mounted) return;
      showMessage(context, e is StaleWrite ? e.message : friendlyError(e), error: true, above: _barKey);
      if (e is StaleWrite) widget.changed.value++; // 剛剛被別人改過：換成最新的
    }
  }

  /// 一鍵處理（老闆 2026-12-12「每筆只選一個動作」，ops 0254）：原因自動寫好，原始打卡不動、記在異動紀錄
  static const _by = '（店長在待處理按的）';

  Future<void> _flip(TodoIssue i) {
    final to = i.kind == 'missing_out' ? 'out' : 'in';
    return _run(i.key, () => _repo.correctPunchType(i.punchId!, to, '其實是${punchTypeLabel(to)}$_by'),
        '已改成${punchTypeLabel(to)}${to == 'out' ? '，接著補上班時間' : '，接著補下班時間'}');
  }

  Future<void> _decide(TodoIssue i, bool approve) async {
    String? note;
    if (!approve) {
      note = await askReason(context, '退回補登');
      if (note == null) return;
    }
    await _run(i.key, () => _repo.decideAmendment(i.amendmentId!, approve, note: note), approve ? '已核准' : '已退回');
  }

  /// 老闆、店長替別人補打卡：送出就直接核准（實測 12/9）；店長替自己補照舊要老闆核准。時間先帶班表那一班的。
  /// [types]：整天沒打卡的先補上班、再補下班（第 5 批 D-09）
  Future<void> _amend(AttendanceTodo t, List<String> types) async {
    final role = widget.membership.role;
    final approveNow = role == Role.owner || (role == Role.manager && !t.mine);
    bool? last;
    for (final type in types) {
      final ok = await showAmendmentForm(context,
          storeId: _store,
          personId: t.personId,
          personName: t.personName,
          data: widget.data,
          codeTimes: widget.codeTimes,
          planRange: t.planRange,
          date: t.businessDate,
          punchType: type,
          approveNow: approveNow);
      if (!mounted) return;
      if (ok == null) break; // 只補了上班也沒關係：會變成「漏打下班」，照樣可以補
      last = ok;
    }
    if (last == null) return;
    showMessage(context, !last ? '已送出補登，但這一筆要老闆核准才算（這個人這個月補登比較多次）' : approveNow ? '已補登，馬上算數' : '已送出補登，等老闆核准',
        top: true);
    widget.changed.value++;
  }

  // ---------------- 畫面 ----------------

  final _barKey = GlobalKey();

  /// 班表用 V（沒開班別代碼）而且還沒設 V 的時間：早到、遲到、早退、晚走比不出來
  bool _needsVTime(List<ShiftMarkTime> times) => !StoreFeatures.ofStore(_store).shiftCodes && !times.any((t) => t.mark == 'V');

  @override
  Widget build(BuildContext context) {
    super.build(context); // 保留分頁
    return FutureBuilder<_Loaded>(
      future: _future,
      builder: (context, snap) {
        final d = snap.data ?? _now;
        final shown = _shown;
        return Column(children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                _reload();
                await _future.then((_) {}, onError: (_) {});
              },
              child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
                InfoLine(
                    text: '沒問題的勾起來，一次確認正常',
                    icon: Icons.info_outline,
                    detail: '最近兩個月還沒處理的，一個人一天一筆：漏打、沒打卡、沒排班有打卡、補登，和跟班表差超過 ${d?.settings.graceMin ?? 30} 分鐘的。\n'
                        '跟班表有差的，確認正常只是收起來，打卡、工時、薪水都不會動；之後打卡或班表改了，會再列出來。\n'
                        '${d?.settings.earlyBefore == null ? '' : '${d!.settings.earlyBefore} 以前上班、沒排在班表上的早班不列；同一天後面有排班的，分開算。\n'}'
                        '申請過加班的在「加班」核准。${d?.settings.amendRuleLabel ?? ''}。店長不能確認自己的（老闆可以）。'),
                if (d != null && _needsVTime(d.times)) _vTimeNote(),
                if (snap.hasError) ErrorView(message: friendlyError(snap.error!), onRetry: _reload),
                if (d == null && !snap.hasError)
                  const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                if (d != null) ...[
                  _groups(d.list),
                  if (d.list.isEmpty && !snap.hasError)
                    const Padding(padding: EdgeInsets.symmetric(vertical: 40), child: Center(child: Text('沒有要處理的'))),
                  // 怎麼處理寫一次就好，不要每一張卡片都寫一遍（第 5 批 D-09）
                  if (shown.any((t) => t.has('no_punch')))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                      child: Text('沒打卡的：有來上班就補打卡；沒來的話，到班表把那天改成休、病假或事假，薪水才不會照班表算',
                          style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
                    ),
                  for (final (i, t) in shown.indexed) ...[
                    if (i == 0 || shown[i - 1].businessDate.month != t.businessDate.month) _monthHead(t.businessDate, shown),
                    _card(t),
                  ],
                  if (d.done.isNotEmpty) _done(d.done),
                ],
              ]),
            ),
          ),
          if (d != null && d.list.any((t) => !t.mine)) _bar(), // 只剩自己的：沒有可以勾的
        ]);
      },
    );
  }

  Widget _vTimeNote() => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
        decoration: BoxDecoration(
          color: AppColors.warn.withValues(alpha: 0.12),
          border: Border.all(color: AppColors.warn),
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('「V」還沒設上班時間', style: TextStyle(color: AppColors.warn, fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 2),
          Text('請先設定 V 的時間，才能比對出勤。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
                onPressed: () async {
                  if (await editShiftMarkTimes(context, _store) && mounted) _reload();
                },
                child: const Text('設定班的時間')),
          ),
        ]),
      );

  /// 只看某一類：筆數多才放。換分類就把勾的清掉，看不到的不會被默默勾著
  Widget _groups(List<AttendanceTodo> list) {
    final n = {for (final g in todoGroups) g.$1: list.where((t) => t.inGroup(g.$1)).length}..removeWhere((_, v) => v == 0);
    if (_group == null && (list.length <= 8 || n.length < 2)) return const SizedBox.shrink(); // 正在用的分類不會自己不見
    void set(String? g) => setState(() {
          _group = g;
          _picked.clear();
        });
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        SelectChip(label: Text('全部 ${list.length}'), selected: _group == null, onSelected: (_) => set(null)),
        for (final g in todoGroups)
          if (n[g.$1] case final k?)
            SelectChip(label: Text('${g.$2} $k'), selected: _group == g.$1, onSelected: (_) => set(_group == g.$1 ? null : g.$1)),
      ]),
    );
  }

  /// 每個月一列「全選」（算薪水是一個月一個月看）；自己的不會勾到，只剩自己的就只寫幾月、幾筆
  Widget _monthHead(DateTime day, List<AttendanceTodo> shown) {
    final can = [for (final t in shown) if (t.businessDate.year == day.year && t.businessDate.month == day.month && !t.mine) t];
    final on = can.where((t) => _picked.containsKey(t.id)).length;
    final all = can.isNotEmpty && on == can.length;
    void toggle() => setState(() {
          for (final t in can) {
            all ? _picked.remove(t.id) : _picked[t.id] = t.content;
          }
        });
    return Semantics(
      container: true,
      child: InkWell(
        key: Key('todo-all-${day.year}-${day.month}'),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: can.isEmpty ? null : toggle,
        child: Row(children: [
          if (can.isEmpty)
            const SizedBox(width: 14, height: 44)
          else
            Checkbox(value: all ? true : on > 0 ? null : false, tristate: true, onChanged: (_) => toggle()),
          Text('${can.isEmpty ? '' : '全選 '}${day.month} 月', style: const TextStyle(fontWeight: AppFont.label)),
          const SizedBox(width: 8),
          Text('${shown.where((t) => t.businessDate.year == day.year && t.businessDate.month == day.month).length} 筆',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontFeatures: tabular)),
        ]),
      ),
    );
  }

  String _cardKey(String person, DateTime d) => '$person-${d.year}-${d.month}-${d.day}';

  Widget _card(AttendanceTodo t) {
    final on = _picked.containsKey(t.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: t.mine ? null : () => _pick(t, !on),
        child: SectionCard(
          padding: const EdgeInsets.fromLTRB(4, 4, 12, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 44,
                height: 44,
                child: t.mine
                    ? Icon(Icons.lock_outline, size: 18, color: AppColors.muted)
                    : Checkbox(
                        key: Key('todo-pick-${_cardKey(t.personId, t.businessDate)}'),
                        value: on,
                        semanticLabel: '${t.personName} ${_md.format(t.businessDate)}',
                        onChanged: (v) => _pick(t, v == true)),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(t.personName, style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading))),
                      Text(_md.format(t.businessDate), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                    ]),
                    const SizedBox(height: 2),
                    _times(t),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 6, children: [for (final i in t.issues) attendancePill(i.text, _color(i.kind))]),
                    if (t.otPending || (t.otApproved ?? 0) > 0)
                      _small(t.otPending ? '已申請加班，早到、晚走的部分在「加班」核准' : '已核准加班 ${hoursLabel(t.otApproved!)} 小時'),
                    if (t.mine) _small('自己的，請老闆或另一位店長確認'),
                  ]),
                ),
              ),
            ]),
            for (final i in t.issues) _fix(t, i),
          ]),
        ),
      ),
    );
  }

  Widget _small(String s) =>
      Padding(padding: const EdgeInsets.only(top: 6), child: Text(s, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)));

  /// 班表一行、打卡一行：差太多的那個時間標紅；沒排在班表上的早班另外寫
  Widget _times(AttendanceTodo t) {
    if (!t.planKnown) return const SizedBox.shrink();
    final m = t.mark;
    final span = '${_hm(t.planStart)}–${_hm(t.planEnd)}';
    final plan = m == null
        ? '沒排班'
        : ShiftMonth.isAway(m)
            ? (ShiftMonth.isAbsence(m) ? '請$m' : '排$m')
            : t.planStart == null
                ? '$m（沒設時間）'
                : span;
    final early = [for (final p in t.pieces) if (p.early) p], main = [for (final p in t.pieces) if (!p.early) p];
    final red = TextStyle(color: AppColors.bad, fontWeight: AppFont.label);
    final inOff = t.has('early_in') || t.has('late_in'), outOff = t.has('early_out') || t.has('late_out');
    // 最早的上班、最晚的下班才是拿來比的那兩個
    final firstIn = main.map((p) => p.inAt).whereType<DateTime>().fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
    final lastOut = main.map((p) => p.outAt).whereType<DateTime>().fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: '班表 $plan\n'),
        if (early.isNotEmpty) TextSpan(text: '早班 ${early.map((p) => '${_hm(p.inAt)}–${_hm(p.outAt)}').join('、')}\n'),
        if (main.isEmpty)
          TextSpan(text: early.isEmpty ? '沒有打卡' : '後面那一班沒有打卡')
        else ...[
          const TextSpan(text: '打卡 '),
          for (final (k, p) in main.indexed) ...[
            if (k > 0) const TextSpan(text: '、'),
            TextSpan(text: p.inAt == null ? '沒上班' : _hm(p.inAt), style: inOff && p.inAt != null && p.inAt == firstIn ? red : null),
            const TextSpan(text: '–'),
            TextSpan(text: p.outAt == null ? '沒下班' : _hm(p.outAt), style: outOff && p.outAt != null && p.outAt == lastOut ? red : null),
          ],
        ],
      ]),
      style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5, fontFeatures: tabular),
    );
  }

  /// 要動手的那幾種：哪一筆打卡、可以怎麼處理。跟班表的差異沒有東西要按
  Widget _fix(AttendanceTodo t, TodoIssue i) {
    final punch = i.punchId;
    Widget b(String key, String label, VoidCallback f) => ReadOnlyGate(
        label: label,
        child: TextButton(
            key: Key(key),
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), minimumSize: const Size(44, 44)),
            onPressed: _busy ? null : f,
            child: Text(label)));
    final canAmend = widget.data.hasActivePerson(t.personId);
    final (String? say, List<Widget> buttons) = switch (i.kind) {
      'pending' || 'duplicate' when punch != null => (
          '${punchTypeLabel(i.punchType ?? 'in')} ${_hm(i.at)}・${i.detail ?? ''}',
          [
            b('anomaly-keep-$punch', '算數', () => _run(i.key, () => _repo.reviewPunch(punch, true, '算數$_by'), '已算數')),
            b('anomaly-drop-$punch', i.kind == 'duplicate' ? '刪除重複' : '不採用',
                () => _run(i.key, () => _repo.reviewPunch(punch, false, '多按的$_by'), i.kind == 'duplicate' ? '已刪除重複' : '已標不採用')),
          ]
        ),
      'amendment' when i.amendmentId != null => (
          '補${punchTypeLabel(i.punchType ?? 'in')} ${_hm(i.at)}・${i.detail ?? ''}${_planNote(t, i)}',
          [
            b('todo-approve-${i.amendmentId}', '核准', () => _decide(i, true)),
            b('todo-reject-${i.amendmentId}', '退回', () => _decide(i, false)),
          ]
        ),
      'missing_in' || 'missing_out' => (
          [
            // 那天只有這一段打卡的，上面那行已經看得出來
            if (t.pieces.length != 1) '${_hm(i.at)} ${i.kind == 'missing_out' ? '上班之後沒有打下班' : '下班之前沒有打上班'}',
            if (!canAmend) '不在本店在職名單，無法代補；跨店支援請本人申請補登',
          ].join('。'),
          [
            if (canAmend)
              b('anomaly-amend-${t.personId}', i.kind == 'missing_out' ? '補下班時間' : '補上班時間',
                  () => _amend(t, [i.kind == 'missing_in' ? 'in' : 'out'])),
            if (punch != null) ...[
              b('anomaly-flip-$punch', i.kind == 'missing_out' ? '其實是下班' : '其實是上班', () => _flip(i)),
              // 同一筆還在待確認、重複的：上面已經有「不採用」「刪除重複」
              if (!t.issues.any((x) => x.punchId == punch && const {'pending', 'duplicate'}.contains(x.kind)))
                b('anomaly-drop-$punch', '多按的，不算', () => _run(i.key, () => _repo.reviewPunch(punch, false, '多按的$_by'), '已標多按的，不算')),
            ],
          ]
        ),
      'no_punch' when canAmend => (
          null,
          [b('anomaly-amend-day-${t.personId}-${t.businessDate.day}', '補打卡', () => _amend(t, const ['in', 'out']))]
        ),
      _ => (null, const <Widget>[]),
    };
    final note = say ?? '';
    if (note.isEmpty && buttons.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 44, top: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (note.isNotEmpty) Text(note, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45, fontFeatures: tabular)),
        Transform.translate(offset: const Offset(-10, 0), child: Wrap(children: buttons)),
      ]),
    );
  }

  /// 補登的時間跟班表差多少（核准時對照用）
  String _planNote(AttendanceTodo t, TodoIssue i) {
    if (i.at == null || i.punchType == null) return '';
    final diff = scheduleDiffMinutes(businessDate: t.businessDate, range: t.planRange, punchType: i.punchType!, at: toTaipei(i.at!));
    return switch (diff) {
      null => '',
      0 => '（跟班表一樣）',
      _ => '（比班表${diff > 0 ? '晚' : '早'} ${durationLabel(diff.abs())}）',
    };
  }

  Widget _done(List<AttendanceConfirmed> done) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          InkWell(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: () => setState(() => _showDone = !_showDone),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
              child: Row(children: [
                Expanded(child: Text('已確認（${done.length}）', style: TextStyle(color: AppColors.muted, fontWeight: AppFont.label))),
                Icon(_showDone ? Icons.expand_less : Icons.expand_more, color: AppColors.muted),
              ]),
            ),
          ),
          if (_showDone)
            for (final c in done)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 0, 4),
                child: Row(children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(children: [
                        TextSpan(text: '${c.personName} ${_md.format(c.businessDate)}\n'),
                        TextSpan(
                            text: '${c.keys.map(todoKeyText).toSet().join('、')}・${c.confirmedBy ?? ''} ${DateFormat('M/d HH:mm').format(toTaipei(c.confirmedAt))} 確認',
                            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                      ]),
                      style: const TextStyle(height: 1.45, fontFeatures: tabular),
                    ),
                  ),
                  ReadOnlyGate(
                    label: '改回',
                    child: TextButton(
                        key: Key('todo-undo-${_cardKey(c.personId, c.businessDate)}'),
                        onPressed: () => _run('undo:${_cardKey(c.personId, c.businessDate)}', () => _repo.unconfirmTodo(_store, c), '已改回，重新列在上面'),
                        child: const Text('改回')),
                  ),
                ]),
              ),
        ]),
      );

  Widget _bar() {
    final n = _picked.length;
    return Material(
      key: _barKey,
      color: AppColors.card,
      child: Container(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: ReadOnlyGate(
              label: '確認正常',
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  key: const Key('todo-confirm'),
                  onPressed: n == 0 || _busy ? null : _confirm,
                  child: _busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(n == 0 ? '確認正常' : '確認正常（$n 筆）'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 問原因（退回補登、改審核都要寫）；取消回 null
Future<String?> askReason(BuildContext context, String title, {bool required = true}) async {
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
