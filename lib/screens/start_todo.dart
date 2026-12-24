import 'dart:async';

import 'pos_menu_screen.dart';
import 'pos_qr_screen.dart';
import '../data/pos.dart';
import 'pos_setup_screen.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/attendance_setup.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/onboarding.dart';
import '../data/repository.dart';
import '../data/start_state.dart';
import '../data/start_todo.dart';
import '../data/store_features.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/read_only.dart';
import 'attendance_hub_screen.dart';
import 'schedule_screen.dart' show scheduleMarkBg;
import 'shift_plan_screen.dart';
import 'staff_screen.dart';
import 'onboarding_screen.dart';
import 'pl_settings_screen.dart';
import 'start_actions.dart';

/// 新手待辦（修改清單 #29，公版、老闆）：總覽「開始使用」、開店設定、打卡開始使用合成一份清單。
/// 總覽上是一張卡片（先問最想先解決什麼 → 接下來的三件 → 看全部）；⋯「新手待辦」打開整頁，收起來之後也從那裡回來。
class _Data {
  const _Data(this.status, this.list, this.focus);
  final OnboardingStatus status;
  final List<StartTodo> list;
  final String? focus;
}

DateTime _nextMonth() {
  final now = bizMonth();
  return DateTime(now.year, now.month + 1);
}

/// 只有先選排班的老闆需要這份進度。開店範本已有時段和人數，未確認前不打勾。
Future<StartScheduleProgress?> _scheduleProgress(
    Repository repo, Membership m, String? focus, SharedPreferences prefs) async {
  final store = m.storeId;
  if (!AppConfig.selfSignup || m.role != Role.owner || focus != 'schedule' || !StoreFeatures.ofStore(store).schedule) {
    return null;
  }
  final month = _nextMonth();
  final staff = await repo.hasScheduleStaff(store, month).then<bool?>((v) => v, onError: (_) => null);
  var planned = prefs.getBool(startFirstPlanKey(store)) == true;
  if (!planned && staff == true) {
    final plans = await Future.wait([
      repo.shiftPlanDraft(store, month).then((v) => v != null, onError: (_) => false),
      repo.shiftMonthStatus(store, month).then((v) => v?.published == true, onError: (_) => false),
    ]);
    planned = plans.any((v) => v);
    // 第一張草稿存過就算完成，不會下個月又要求店家重做一次。
    if (planned) {
      try {
        await prefs.setBool(startFirstPlanKey(store), true);
      } catch (_) {}
    }
  }
  return (hasStaff: staff, timesConfirmed: prefs.getBool(startShiftTimesKey(store)) == true, firstPlan: planned);
}

Future<_Data> _loadTodos(BuildContext context, Membership m) async {
  final state = AppScope.of(context);
  final repo = state.repo;
  final store = m.storeId;
  final prefs = await SharedPreferences.getInstance();
  final focus = prefs.getString(startFocusKey(store));
  final r = await Future.wait<Object?>([
    repo.onboardingStatus(store),
    // 記過營收、進貨了沒：各看有沒有任何一筆（看不到營收的人拿到空的＝沒有）
    repo.firstRevenueDate(store).then((d) => d != null),
    repo.recentPurchases(store, limit: 1).then((l) => l.isNotEmpty),
    // 打卡進度讀不到（資料庫還沒更新、沒權限）就當作還沒開始，不擋整張清單
    repo.attendanceSetupStatus(store).then<AttendanceSetupStatus?>((v) => v, onError: (_) => null),
    _scheduleProgress(repo, m, focus, prefs),
    // 點單的店（ops 0278）：有沒有菜單了
    if (state.isPosMode(store)) repo.posMenu(store).then<PosMenu?>((v) => v, onError: (_) => null),
  ]);
  // 每月固定支出（只有老闆看得到損益）：有房租或任何一筆每月固定支出就算填了；讀不到就當還沒填
  bool? fixed;
  if (AppConfig.selfSignup && m.role == Role.owner) {
    final f = await Future.wait<bool>([
      repo.recurringExpenseItems(store).then((l) => l.isNotEmpty, onError: (_) => false),
      repo.latestRent(store, bizMonth()).then((v) => v != null, onError: (_) => false),
    ]);
    fixed = f[0] || f[1];
  }
  var s = r[0] as OnboardingStatus;
  if (!s.page && prefs.getBool(onboardingPageOkKey(store)) == true) s = s.withPageDone();
  final menu = r.length > 5 ? r[5] as PosMenu? : null;
  final list = buildStartTodos(
    m: m,
    s: s,
    att: r[3] as AttendanceSetupStatus?,
    revenue: r[1] as bool,
    purchases: r[2] as bool,
    focus: focus,
    storeKind: StoreFeatures.ofStore(m.storeId).storeKind,
    skipped: {...?prefs.getStringList(startSkipKey(store))},
    staffingDone: s.staffing && prefs.getBool(startStaffingOkKey(store)) == true,
    scheduleProgress: r[4] as StartScheduleProgress?,
    posMenu: r.length > 5 ? !(menu?.isEmpty ?? true) : null,
    posQr: menu?.settings.acceptOnline ?? false,
    fixedCosts: fixed,
  );
  return _Data(s, list, focus);
}

/// 排班條件需要當月的人員和班別，點進去才讀。保留原頁的返回、錯誤與重試。
class _StartRules extends StatefulWidget {
  const _StartRules(this.m, this.month, this.repo);
  final Membership m;
  final DateTime month;
  final Repository repo;
  @override
  State<_StartRules> createState() => _StartRulesState();
}

class _StartRulesState extends State<_StartRules> {
  Future<ShiftMonth> _load() => widget.repo.shiftMonth(widget.m.storeId, widget.month);
  late Future<ShiftMonth> _future = _load();

  @override
  Widget build(BuildContext context) => FutureBuilder<ShiftMonth>(
        future: _future,
        builder: (context, snap) {
          final data = snap.data;
          if (data == null) {
            return Scaffold(
              appBar: AppBar(title: const Text('排班條件')),
              body: snap.hasError
                  ? ErrorView(message: friendlyError(snap.error!), onRetry: () => setState(() => _future = _load()))
                  : const Center(child: CircularProgressIndicator()),
            );
          }
          return ShiftRulesScreen(
              membership: widget.m, month: widget.month, people: data.people, options: data.options, confirmSetup: true);
        },
      );
}

Future<void> _openScheduleStep(BuildContext context, Membership m, StartTodo t, {DateTime? draftMonth}) async {
  final state = AppScope.of(context);
  if (!AppConfig.selfSignup || m.role != Role.owner || !StoreFeatures.ofStore(m.storeId).schedule ||
      state.current?.storeId != m.storeId || state.current?.role != Role.owner) {
    return;
  }
  if (storeReadOnly(context)) {
    showReadOnlyNotice(context);
    return;
  }
  final month = draftMonth ?? _nextMonth();
  final Widget page = switch (t.id) {
    'roster' => StaffScreen(membership: m),
    'shiftTimes' => ShiftMarkOptionsScreen(membership: m, markBg: scheduleMarkBg, confirmSetup: true),
    'schedule' => _StartRules(m, month, state.repo),
    'firstPlan' => ShiftAutoPlanScreen(membership: m, month: month, markBg: scheduleMarkBg),
    _ => throw StateError(t.id),
  };
  final ok = await Navigator.of(context).push(MaterialPageRoute<bool>(builder: (_) => page));
  if (ok == true && t.id == 'shiftTimes') {
    try {
      await (await SharedPreferences.getInstance()).setBool(startShiftTimesKey(m.storeId), true);
    } catch (_) {}
  }
  markSettingsChanged();
  markOverviewDataChanged();
}

/// 點一件：訂位那兩件開開店設定、邀請同事開成員管理、打卡開打卡開始使用；營收、進貨、排班回主畫面切分頁
Future<void> _openTodo(BuildContext context, Membership m, StartTodo t, _Data d) async {
  // 存好下月草稿後，直接回到這份草稿。若已公布或丟棄，就依原本的操作進班表分頁。
  if (t.id == 'firstPlan' && t.done && AppConfig.selfSignup && !storeReadOnly(context)) {
    final state = AppScope.of(context);
    bool canOpen() => m.role == Role.owner && state.current?.storeId == m.storeId &&
        state.current?.role == Role.owner && StoreFeatures.ofStore(m.storeId).schedule;
    if (!canOpen()) return;
    final month = _nextMonth();
    final hasDraft = await state.repo.shiftPlanDraft(m.storeId, month).then((v) => v != null, onError: (_) => false);
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true || !canOpen()) return;
    if (hasDraft) return _openScheduleStep(context, m, t, draftMonth: month);
  }
  // 「設好排班人力」：直接打開每天要幾個人，對的話按「這樣就對了」就打勾
  // （測試報告 A-11：原本只切到班表，最顯眼的是「新增員工」，找不到哪裡設人數）
  if (t.id == 'schedule' && !t.done && t.scheduleStep == null && AppConfig.selfSignup && m.role == Role.owner) {
    return _openScheduleStep(context, m, t);
  }
  if (t.scheduleStep != null && t.action == null) {
    final missingStaff = d.list.where((item) => item.id == 'roster' && !item.done).firstOrNull;
    if (t.id == 'firstPlan' && missingStaff != null) {
      showMessage(context, '請先確認至少有一位員工加入排班');
      return _openScheduleStep(context, m, missingStaff);
    }
    return _openScheduleStep(context, m, t);
  }
  final nav = Navigator.of(context);
  Widget? page = switch (t.id) {
    'booking' => OnboardingScreen(membership: m),
    'page' => OnboardingScreen(membership: m, initialStep: d.status.booking ? 2 : 0),
    'members' => StaffScreen(membership: m),
    // 菜單還沒建：走開店 3 步（範本→改價→收錢習慣）；建好了開菜單頁
    'menu' => t.done ? PosMenuScreen(membership: m) : PosSetupScreen(membership: m),
    'qr' => PosQrScreen(membership: m),
    'attendance' => AttendanceHubScreen(membership: m),
    'fixed' => PlSettingsScreen(membership: m, fixedCosts: true),
    _ => null,
  };
  if (page == null) {
    if (t.action != null) await openStartAction(context, m, t.action!);
    return;
  }
  await nav.push(MaterialPageRoute<void>(builder: (_) => page));
  markOverviewDataChanged(); // 回來時總覽的卡片、整頁清單重讀進度
}

/// 總覽最上面的卡片（公版、老闆）。已經記了 7 天以上營收的店收成一條「新手待辦還有 N 項」
/// （測試報告 F-14：用了兩個月的店，第一個畫面還是這張大卡片，本月營收要往下滑）
class StartTodoCard extends StatefulWidget {
  const StartTodoCard({super.key, required this.membership});
  final Membership membership;
  @override
  State<StartTodoCard> createState() => _StartTodoCardState();
}

class _StartTodoCardState extends State<StartTodoCard> {
  _Data? _d;
  int _loadSeq = 0;
  bool _hidden = true; // 讀完才知道；先不畫，免得收起來的卡片閃一下
  bool _synced = false;
  bool _established = false; // 記過 7 天以上營收

  String get _store => widget.membership.storeId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    overviewDataChanged.addListener(_load); // 記了營收、進貨，或從別的畫面回來
  }

  @override
  void dispose() {
    overviewDataChanged.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final seq = ++_loadSeq;
    final repo = AppScope.of(context).repo;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_synced) {
        // 先跟資料庫對一次：在別台選過、略過、收起來的，這台一樣（ops 0364）
        final days = await syncStartState(repo, _store, prefs);
        _synced = true;
        _established = (days ?? 0) >= startEstablishedDays;
      }
      final hidden = prefs.getBool(startHiddenKey(_store)) ?? false;
      if (!mounted || seq != _loadSeq || hidden) return;
      final d = await _loadTodos(context, widget.membership);
      if (mounted && seq == _loadSeq) {
        setState(() {
          _d = d;
          _hidden = hidden;
        });
      }
    } catch (e) {
      // 資料庫還沒更新到 0155（或沒權限）：不顯示卡片
      debugPrint('新手待辦讀不到進度：$e');
    }
  }

  Future<void> _hide() async {
    _loadSeq++;
    setState(() => _hidden = true);
    await saveStartHidden(AppScope.of(context).repo, _store, true);
    if (mounted) showMessage(context, '收起來了，之後從右上角「⋯ → 新手待辦」打開');
  }

  Future<void> _pick(String focus) async {
    await saveStartFocus(AppScope.of(context).repo, _store, focus);
    await _load();
  }

  Future<void> _openAll() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StartTodoScreen(membership: widget.membership)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    if (d == null || _hidden) return const SizedBox.shrink();
    final open = startTodoOpen(d.list);
    final steps = d.list.where((t) => t.scheduleStep != null).toList();
    final pending = startTodoOpen(steps);
    final planDone = pending.isEmpty && steps.any((t) => t.id == 'firstPlan' && t.done);
    final showSteps = planDone || pending.isNotEmpty;
    final (done, total) = startTodoProgress(showSteps ? steps : d.list);
    // 總覽不裝卡片時（老闆 2026-12-17）：下面接一條細線，不另外留空
    final flat = FlatSections.of(context);
    // 已經在用的店：只留一條，點了看全部；都做完就不佔位置
    if (_established) {
      if (open.isEmpty) return const SizedBox.shrink();
      final line = Row(children: [
        Expanded(
          child: InkWell(
            key: const Key('start-todo-line'),
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: _openAll,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(children: [
                Icon(Icons.flag_outlined, color: AppColors.primary, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text('新手待辦還有 ${open.length} 項', style: const TextStyle(fontSize: AppType.body))),
                Icon(Icons.chevron_right, color: AppColors.muted),
              ]),
            ),
          ),
        ),
        IconButton(
            key: const Key('start-todo-line-hide'),
            tooltip: '收起來',
            onPressed: _hide,
            icon: Icon(Icons.close, size: 20, color: AppColors.muted)),
      ]);
      return flat
          ? Column(children: [line, Divider(height: 1, color: AppColors.line)])
          : Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SectionCard(padding: const EdgeInsets.fromLTRB(16, 2, 4, 2), child: line));
    }
    final card = SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _TodoHeader(
              done: done,
              total: total,
              showProgress: d.focus != null,
              title: planDone ? '排班步驟已完成' : showSteps ? '排出第一張班表' : '新手待辦'),
          if (d.focus == null) ...[
            // 第一次：先問最想先解決什麼，照答案排順序（不再一進來就跳開店設定）
            const SizedBox(height: 4),
            Text('先選一項，之後可更改', style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
            const SizedBox(height: 10),
            _FocusChips(selected: null, onPick: _pick),
          ] else if (open.isEmpty) ...[
            const SizedBox(height: 6),
            Text(total == 0 ? '都略過了，需要時從「看全部」放回來。' : '都做完了。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
          ] else ...[
            const SizedBox(height: 4),
            for (final t in showSteps ? pending : open.take(3))
              _TodoTile(todo: t, onTap: () => _openTodo(context, widget.membership, t, d)),
          ],
          const SizedBox(height: 4),
          Wrap(spacing: 4, children: [
            if (planDone)
              TextButton(
                onPressed: () => _openTodo(context, widget.membership, steps.firstWhere((t) => t.id == 'firstPlan'), d),
                child: const Text('查看班表'),
              ),
            if (d.focus != null) TextButton(onPressed: _openAll, child: Text('看全部 ${d.list.length} 項')),
            TextButton(onPressed: _hide, child: Text(d.focus != null && open.isEmpty ? '知道了，收起來' : '收起來')),
          ]),
        ]),
      );
    return flat
        ? Column(children: [card, Divider(height: 1, color: AppColors.line)])
        : Padding(padding: const EdgeInsets.only(bottom: 12), child: card);
  }
}

/// 整頁（⋯「新手待辦」，或卡片的「看全部」）：可以改最想先解決的事、略過、放回來
class StartTodoScreen extends StatefulWidget {
  const StartTodoScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<StartTodoScreen> createState() => _StartTodoScreenState();
}

class _StartTodoScreenState extends State<StartTodoScreen> {
  Future<_Data>? _future;
  String get _store => widget.membership.storeId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 要用 AppScope，不能在 initState 讀（Codex P2）
    _future ??= _first();
  }

  /// 第一次打開：先跟資料庫對一次（在別台選過、略過的這台一樣）。從 ⋯ 打開＝想再看到：
  /// 總覽的卡片也放回來（收起來之後「可以再打開」）
  Future<_Data> _first() async {
    final repo = AppScope.of(context).repo;
    try {
      await syncStartState(repo, _store, await SharedPreferences.getInstance());
      await saveStartHidden(repo, _store, false);
    } catch (_) {}
    if (!mounted) return Completer<_Data>().future; // 已經離開這一頁，不用再讀
    return _loadTodos(context, widget.membership);
  }

  @override
  void initState() {
    super.initState();
    overviewDataChanged.addListener(_reload);
  }

  @override
  void dispose() {
    overviewDataChanged.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) setState(() => _future = _loadTodos(context, widget.membership));
  }

  Future<void> _pick(String focus) async {
    await saveStartFocus(AppScope.of(context).repo, _store, focus);
    _reload();
  }

  Future<void> _skip(StartTodo t, bool skip) async {
    await saveStartSkip(AppScope.of(context).repo, _store, t.id, skip);
    _reload();
    if (mounted) showMessage(context, skip ? '「${t.title}」略過了，在最下面可以放回來' : '「${t.title}」放回來了');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(pageTitle('新手待辦', widget.membership.storeName))),
        body: FutureBuilder<_Data>(
          future: _future,
          builder: (c, snap) {
            if (snap.hasError) {
              return ErrorView(message: friendlyError(snap.error!), onRetry: _reload);
            }
            final d = snap.data;
            if (d == null) return const Center(child: CircularProgressIndicator());
            final (done, total) = startTodoProgress(d.list);
            final open = startTodoOpen(d.list);
            final finished = [
              for (final t in d.list)
                if (t.done) t
            ];
            final skipped = [
              for (final t in d.list)
                if (t.skipped) t
            ];
            void go(StartTodo t) => _openTodo(context, widget.membership, t, d);
            return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
              _TodoHeader(done: done, total: total, showProgress: true),
              const SizedBox(height: 16),
              const Text('最想先解決什麼', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              _FocusChips(selected: d.focus, onPick: _pick),
              const SizedBox(height: 20),
              if (open.isNotEmpty) ...[
                const Text('還沒做', style: TextStyle(fontWeight: FontWeight.w600)),
                for (final t in open) _TodoTile(todo: t, onTap: () => go(t), onSkip: () => _skip(t, true)),
              ] else ...[
                Text('都做完了（或略過了）。', style: TextStyle(color: AppColors.muted)),
              ],
              if (finished.isNotEmpty) ...[
                const SizedBox(height: 20),
                const Text('做好了', style: TextStyle(fontWeight: FontWeight.w600)),
                for (final t in finished) _TodoTile(todo: t, onTap: () => go(t)),
              ],
              if (skipped.isNotEmpty) ...[
                const SizedBox(height: 20),
                const Text('略過的', style: TextStyle(fontWeight: FontWeight.w600)),
                for (final t in skipped) _TodoTile(todo: t, onTap: () => go(t), onRestore: () => _skip(t, false)),
              ],
            ]);
          },
        ),
      );
}

class _TodoHeader extends StatelessWidget {
  const _TodoHeader({required this.done, required this.total, required this.showProgress, this.title});
  final String? title;
  final int done;
  final int total;
  final bool showProgress;

  /// 整頁上面已經有標題，不再寫一次
  bool get showTitle => title != null;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          // 總覽不裝卡片時不放旗子圖示（每個標題前面都有圖示是套版感的來源，2026-12-17）
          if (showTitle && !FlatSections.of(context)) ...[
            Icon(Icons.flag_outlined, color: AppColors.primary, size: 22),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(title ?? '做好了',
                style: showTitle
                    ? const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)
                    : TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
          if (showProgress && total > 0) Text('$done／$total', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ]),
        if (showProgress && total > 0) ...[
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.xs),
            child: LinearProgressIndicator(
                value: done / total, minHeight: 4, color: AppColors.primary, backgroundColor: AppColors.line),
          ),
        ],
      ]);
}

class _FocusChips extends StatelessWidget {
  const _FocusChips({required this.selected, required this.onPick});
  final String? selected;
  final ValueChanged<String> onPick;
  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (id, label) in startFocusChoicesFor(pos: AppScope.of(context).current != null && AppScope.of(context).isPosMode(AppScope.of(context).current!.storeId)))
          SelectChip(label: Text(label), selected: id == selected, onSelected: (_) => onPick(id)),
      ]);
}

/// 一件事一列：做完的打勾、字變淡；還沒做的可以略過，略過的可以放回來（整列都能點，高度至少 56）
class _TodoTile extends StatelessWidget {
  const _TodoTile({required this.todo, required this.onTap, this.onSkip, this.onRestore});
  final StartTodo todo;
  final VoidCallback onTap;
  final VoidCallback? onSkip;
  final VoidCallback? onRestore;

  @override
  Widget build(BuildContext context) {
    final t = todo;
    final dim = t.done || t.skipped;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Row(children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: (t.done ? AppColors.good : AppColors.primary).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: t.scheduleStep != null && !t.done
                  ? Text('${t.scheduleStep}', style: TextStyle(color: AppColors.primary, fontWeight: AppFont.heading))
                  : Icon(t.done ? Icons.check : t.icon, color: t.done ? AppColors.good : AppColors.primary, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Semantics(
                button: true,
                label: '${t.title}${t.done ? '，做好了' : (t.skipped ? '，略過了' : '')}',
                excludeSemantics: true,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.title,
                      style: TextStyle(fontSize: AppType.body, fontWeight: AppFont.heading, color: dim ? AppColors.muted : null)),
                  if (t.desc.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(t.desc, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.4)),
                  ],
                ]),
              ),
            ),
            if (onSkip != null)
              TextButton(onPressed: onSkip, style: TextButton.styleFrom(minimumSize: const Size(48, 44)), child: const Text('略過'))
            else if (onRestore != null)
              TextButton(
                  onPressed: onRestore, style: TextButton.styleFrom(minimumSize: const Size(48, 44)), child: const Text('放回來'))
            else
              Icon(Icons.chevron_right, color: AppColors.muted),
          ]),
        ),
      ),
    );
  }
}
