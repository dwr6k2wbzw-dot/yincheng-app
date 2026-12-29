import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../services/clock.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/time_picker24.dart';
import 'attendance_check_screen.dart' show MyOvertimeSection;
import 'attendance_manage_screen.dart';
import 'staff_screen.dart';
import 'payroll_screen.dart';
import 'pin_punch_screen.dart' show editPunchPin;
import '../widgets/read_only.dart';
import '../data/biz_cutoff.dart';

/// 班表第一階段：打卡（ops 0109，老闆 2026-11-15；先在隱城試行）；時間一律是伺服器時間。
/// 2026-11-16 起改成在店裡的打卡用帳號輸入自己的 4 位數密碼（ops 0112），App 不再有掃碼打卡；
/// 已經設好的 QR 打卡機用手機相機掃（#/punch?…）還是打得到。

final _hm = DateFormat('HH:mm');
final _mdHm = DateFormat('M/d HH:mm');
final _md = DateFormat('M/d（E）', 'zh_TW');

String _taipeiHm(DateTime t) => _hm.format(toTaipei(t));
String _taipeiMdHm(DateTime t) => _mdHm.format(toTaipei(t));

/// 打卡並顯示結果：店名、上班／下班、伺服器時間；待確認的寫原因
/// 從網址帶進來、還沒打的卡（沒登入時先放著，登入後打）
PunchLink? pendingPunch;

/// 掃碼後去收信再登入：那次的碼沒帶過來，打卡沒打到
Future<void> showMissedPunch(BuildContext context) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        icon: Icon(Icons.error_outline, color: AppColors.bad, size: 44),
        title: const Text('這次沒打到卡'),
        content: const Text('剛剛掃的打卡 QR 碼在登入（收確認信）的過程中沒有送出，這次打卡沒有記錄。\n請回打卡機重新掃碼。'),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
      ),
    );

Future<void> punchAndShow(BuildContext context, PunchLink link) async {
  final repo = AppScope.of(context).repo;
  PunchResult r;
  try {
    r = await repo.punch(link);
  } catch (e) {
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('打卡沒有成功'),
          content: Text(friendlyError(e)),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
        ),
      );
    }
    return;
  }
  if (!context.mounted) return;
  final color = r.pending ? AppColors.warn : AppColors.good;
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      icon: Icon(r.pending ? Icons.error_outline : Icons.check_circle_outline, color: color, size: 44),
      title: Text('${r.storeName}・${punchTypeLabel(r.punchType)}'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(_taipeiHm(r.punchedAt), style: const TextStyle(fontSize: AppType.hero, fontWeight: AppFont.hero, fontFeatures: tabular)),
        Text('台北時間・營業日 ${_md.format(r.businessDate)}', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        const SizedBox(height: 12),
        if (r.pending)
          Text('已記下，待店長確認：${r.flags.map(punchFlagLabel).join('、')}',
              textAlign: TextAlign.center, style: TextStyle(color: AppColors.warn))
        else
          Text('打卡成功', style: TextStyle(color: AppColors.good)),
      ]),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('好'))],
    ),
  );
}

/// 班表頁的打卡卡片：這家店沒開放打卡（或資料庫還沒更新）就不顯示
class AttendanceCard extends StatefulWidget {
  const AttendanceCard(
      {super.key, required this.membership, required this.data, required this.codeTimes, this.onPeopleChanged, this.alwaysOpen = false});
  final Membership membership;
  /// 一直攤開、不放收合箭頭（這張卡移到班表下面的時候；操作驗收 2026-12-22）
  final bool alwaysOpen;
  final ShiftMonth data; // 補登「從班表帶入」用
  final Map<String, String> codeTimes;
  /// 從員工資料、出勤管理回來時（公版可以在員工資料新增人）：讓班表重新讀名單
  final VoidCallback? onPeopleChanged;
  @override
  State<AttendanceCard> createState() => _AttendanceCardState();
}

class _AttendanceCardState extends State<AttendanceCard> {
  Future<AttendanceMe?>? _future;
  PinStatus? _myPin; // 自己的打卡密碼設了沒（看不到密碼本身）
  bool _payrollOk = true; // ops 0139：小城外的店長看不到薪資頁
  AttendancePending? _pending; // 等我核准的補登、加班（ops 0367）
  // 班表頁第二批：打卡卡片預設收起來，班表往上移；按標題展開，記在這支手機（讀寫不到就照預設）
  static const _openKey = 'attendance_card_open';
  bool _openPref = false;
  bool get _open => widget.alwaysOpen || _openPref;

  @override
  void initState() {
    super.initState();
    attendanceSettingsSaved.addListener(_onSettingsSaved);
    () async {
      try {
        final v = (await SharedPreferences.getInstance()).getBool(_openKey) ?? false;
        if (mounted && v != _openPref) setState(() => _openPref = v);
      } catch (_) {}
    }();
  }

  void _toggle() {
    setState(() => _openPref = !_openPref);
    () async {
      try {
        await (await SharedPreferences.getInstance()).setBool(_openKey, _openPref);
      } catch (_) {}
    }();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  @override
  void didUpdateWidget(AttendanceCard old) {
    super.didUpdateWidget(old);
    if (old.membership.storeId != widget.membership.storeId) {
      _myPin = null;
      _pending = null;
      _future = _load();
    }
  }

  Future<AttendanceMe?> _load() async {
    final repo = AppScope.of(context).repo;
    final store = widget.membership.storeId;
    try {
      final me = await repo.attendanceMe(store);
      if (me != null && me.enabled && me.personId != null && !me.bindingPending) _loadPin(repo, store);
      if (me != null && me.enabled && me.canManage) _loadPending(repo, store);
      if (me != null && me.canManage && widget.membership.role == Role.manager) {
        // 讀不到就當作看不到（不要讓店長誤進一個打不開的頁面）
        final ok = await repo.payrollAccess(store).catchError((_) => false);
        if (mounted && store == widget.membership.storeId) _payrollOk = ok;
      } else {
        _payrollOk = true;
      }
      return me;
    } catch (_) {
      return null; // 打卡讀不到不影響班表
    }
  }

  Future<void> _loadPending(Repository repo, String store) async {
    try {
      final p = await repo.attendancePending(store);
      if (mounted && store == widget.membership.storeId) setState(() => _pending = p);
    } catch (_) {} // 讀不到就不放數字
  }

  /// 出勤管理。[tab]＝先看哪一頁（0 待處理、1 加班）；回來時重讀等核准的數字和班表名單
  void _openManage([int tab = 0]) => Navigator.of(context)
          .push(MaterialPageRoute(
              builder: (_) => AttendanceManageScreen(
                  membership: widget.membership, data: widget.data, codeTimes: widget.codeTimes, initialTab: tab)))
          .then((_) {
        if (mounted) _loadPending(AppScope.of(context).repo, widget.membership.storeId);
        widget.onPeopleChanged?.call();
      });

  /// 「等你核准：補登 2 筆、加班 1 筆」：卡片收起來也看得到，點了直接到那一頁（ops 0367）
  Widget _pendingRow(AttendancePending p) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Semantics(
          container: true,
          button: true,
          child: InkWell(
            key: const Key('attendance-pending'),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: () => _openManage(p.amendments == 0 ? 1 : 0),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                ExcludeSemantics(child: CountBadge(p.total)),
                const SizedBox(width: 8),
                Expanded(child: Text('等你核准：${p.text}', style: const TextStyle(fontWeight: AppFont.label))),
                Icon(Icons.chevron_right, color: AppColors.muted),
              ]),
            ),
          ),
        ),
      );

  Future<void> _loadPin(Repository repo, String store) async {
    try {
      final mine = (await repo.pinStatus(store))?.where((p) => p.mine).firstOrNull;
      if (mounted && store == widget.membership.storeId) setState(() => _myPin = mine);
    } catch (_) {}
  }

  void _reload() => setState(() {
        _future = _load();
      });

  /// 打卡設定在別的畫面（⋯ 選單）存好了：這張卡片留在 IndexedStack 裡不會重建，要自己重新讀。
  void _onSettingsSaved() {
    if (mounted && attendanceSettingsSaved.value == widget.membership.storeId) _reload();
  }

  @override
  void dispose() {
    attendanceSettingsSaved.removeListener(_onSettingsSaved);
    super.dispose();
  }

  /// 自己設打卡密碼（只有還沒設的時候；ops 0141 起店長也能自己設）
  Future<void> _editPin(PinStatus p) async {
    final changed = await editPunchPin(context, personId: p.personId, name: p.name, hasPin: p.hasPin, self: true);
    if (changed && mounted) _reload();
  }

  /// 還沒開放打卡的店：員工資料、確認本人跟打卡開關分開（程式審查 2026-11-15 第二輪）。
  /// 老闆、店長照樣進得了員工資料（老闆在這裡確認帳號綁定）；員工確認後才能到隱城掃碼支援。
  /// 薪資（第二階段 ops 0110）：老闆、店長做薪資；綁定經老闆確認的員工看自己的薪資單
  List<Widget> _payrollButtons(AttendanceMe me) => [
        if (me.canManage && _payrollOk)
          OutlinedButton(
            onPressed: () {
              final staff = AppScope.of(context).staffPage(widget.membership);
              Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => PayrollScreen(
                      membership: widget.membership,
                      initialMonth: widget.data.month,
                      attendanceEnabled: me.enabled,
                      onOpenStaff: staff == null
                          ? null
                          : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StaffScreen(membership: staff))))));
            },
            // 跟著班表正在看的月份（實測 1210 #20，老闆 2026-12-11；原本寫上個月）
            child: Text(payrollEntryLabel(widget.data.month)),
          ),
        if (me.personId != null && !me.bindingPending && !_owner)
          OutlinedButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => MyPayslipsScreen(membership: widget.membership))),
            child: const Text('我的薪資單'),
          ),
      ];

  /// 老闆帳號不放自己的打卡密碼、出勤、薪資單（老闆 2026-11-18；老闆帳號店裡也有人共用）
  bool get _owner => widget.membership.role == Role.owner;

  Widget _notEnabled(AttendanceMe me) {
    // 員工資料（老闆 2026-12-16「把打卡頁的員工資料並到員工裡」）：只在右上角 ⋯ →「員工」，這裡只剩薪資
    final payroll = _payrollButtons(me);
    if (!me.bindingPending && payroll.isEmpty) return const SizedBox.shrink();
    final manage = me.canManage && _payrollOk;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.badge_outlined, color: AppColors.primary),
            const SizedBox(width: 8),
            Expanded(
                child: Text(
                    manage
                        ? '薪資'
                        : me.bindingPending
                            ? '你的帳號'
                            : '薪資單',
                    style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading))),
          ]),
          const SizedBox(height: 6),
          if (manage)
            Text(AppConfig.selfSignup ? '看預估、建立薪資單' : '這家店還沒開放打卡；薪資照常可以用',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small))
          else if (me.bindingPending)
            Text('你的帳號還在等確認：店長或老闆打開「員工」就會自動確認',
                style: TextStyle(color: AppColors.warn, fontSize: AppType.small))
          else
            Text(
                AppConfig.selfSignup
                    ? '${me.personName ?? ''}・薪資單發布後在這裡看'
                    : '${me.personName ?? ''}・這家店還沒開放打卡，薪資單發布後在這裡看',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          if (payroll.isNotEmpty) ...[
            const SizedBox(height: 10),
            // 打卡設定在 右上角 ⋯ → 設定 → 打卡（老闆 2026-12-12：同一個設定只留一個入口）
            Wrap(spacing: 8, runSpacing: 8, children: payroll),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<AttendanceMe?>(
        future: _future,
        builder: (context, snap) {
          final me = snap.data;
          if (me == null) return const SizedBox.shrink();
          if (!me.enabled) return _notEnabled(me);
          final last = me.lastPunchedAt;
          // 老闆帳號：只留出勤管理、薪資，不放自己的打卡狀態與密碼
          final mine = me.personId != null && !_owner;
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SectionCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                InkWell(
                  onTap: widget.alwaysOpen ? null : _toggle,
                  child: Row(children: [
                    Icon(Icons.dialpad, color: AppColors.primary),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(
                            attendanceCardTitle(
                                canManage: me.canManage, payroll: _payrollOk, mine: mine && !me.bindingPending),
                            style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading))),
                    if (mine)
                      Text(me.onShift ? '上班中' : '未上班',
                          style: TextStyle(color: me.onShift ? AppColors.good : AppColors.muted, fontSize: AppType.small)),
                    if (!widget.alwaysOpen) Icon(_open ? Icons.expand_less : Icons.expand_more, color: AppColors.muted),
                  ]),
                ),
                const SizedBox(height: 6),
                if (AppScope.of(context).kiosk?.storeId == widget.membership.storeId)
                  Text('這是店裡的打卡用帳號：打卡請用第一頁「打卡」，輸入自己的 4 位數密碼',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small))
                else if (me.bindingPending)
                  Text('你的帳號還在等確認：店長或老闆打開「員工」就會自動確認，之後就能自己設打卡密碼、看自己的出勤',
                      style: TextStyle(color: AppColors.warn, fontSize: AppType.small))
                else if (!mine)
                  // 老闆、店長自己沒排班就不用提示（老闆 2026-11-18）；老闆帳號不放自己的打卡狀態
                  if (!me.canManage)
                    Text('你的帳號還沒連到班表：請店長或老闆在「員工」點你、按「加到班表」，就會自動連好，之後就能自己設打卡密碼、看自己的出勤',
                        style: TextStyle(color: AppColors.warn, fontSize: AppType.small))
                  else
                    const SizedBox.shrink()
                else
                  Text(
                      last == null
                          ? '${me.personName ?? ''}・最近沒有打卡'
                          : '${me.personName ?? ''}・上次${punchTypeLabel(me.lastPunchType ?? 'in')} ${_taipeiMdHm(last)}',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                // 手機上找「打卡」的人：這裡只能查，上下班要到店裡的平板打（全店實測 2026-12-30 A09、第三份報告）
                if (mine && !me.bindingPending && _myPin?.hasPin != false && AppScope.of(context).kiosk == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text('上下班請到店裡的平板，輸入你的 4 位數密碼',
                        key: const Key('punch-where'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                  ),
                if (mine && _myPin != null && !_myPin!.hasPin)
                  if (_myPin!.canSet)
                    // 老闆 2026-11-16：員工自己設密碼。沒設的人一定要看到
                    Container(
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                          color: AppColors.warn.withValues(alpha: 0.12),
                          border: Border.all(color: AppColors.warn),
                          borderRadius: BorderRadius.circular(AppRadius.sm)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('請先設定打卡密碼',
                            style: TextStyle(color: AppColors.warn, fontSize: AppType.title, fontWeight: AppFont.heading)),
                        const SizedBox(height: 2),
                        Text('按下面「打卡密碼」自己設 4 位數；之後在店裡的打卡平板輸入密碼就能打卡',
                            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                      ]),
                    )
                  else
                    Text('你還沒有打卡密碼，請老闆設定', style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
                // ops 0125：設過之後本人不能自己改，忘記或想換由店長重設
                if (_open && mine && _myPin != null && _myPin!.hasPin && !_myPin!.canSet)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                        widget.membership.role == Role.manager
                            ? '打卡密碼已經設好；忘記或想換，請找老闆重設'
                            : '打卡密碼已經設好；忘記或想換，請找店長重設',
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                  ),
                // 收起來時說裡面有什麼（薪資、員工資料、薪資單都收在這張卡片裡，只看到「打卡」兩個字找不到）
                if (!_open && AppScope.of(context).kiosk?.storeId != widget.membership.storeId)
                  if (attendanceCardHint(
                          canManage: me.canManage,
                          payroll: _payrollOk,
                          mine: mine && !me.bindingPending)
                      case final hint?)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(hint, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                    ),
                if (_pending case final p? when me.canManage && p.total > 0) _pendingRow(p),
                if (_open) const SizedBox(height: 10),
                if (_open)
                  Wrap(spacing: 8, runSpacing: 8, children: [
                  if (mine && _myPin != null && _myPin!.canSet)
                    FilledButton.tonalIcon(
                        onPressed: () => _editPin(_myPin!), icon: const Icon(Icons.dialpad), label: const Text('打卡密碼')),
                  if (mine)
                    OutlinedButton(
                      onPressed: () => Navigator.of(context)
                          .push(MaterialPageRoute(
                              builder: (_) => MyAttendanceScreen(
                                  membership: widget.membership, me: me, data: widget.data, codeTimes: widget.codeTimes)))
                          .then((_) => _reload()),
                      child: const Text('我的出勤・補登'),
                    ),
                  if (me.canManage)
                    OutlinedButton(onPressed: _openManage, child: const Text('出勤管理')),
                  // 員工資料（老闆 2026-12-16「把打卡頁的員工資料並到員工裡」）：只在右上角 ⋯ →「員工」，打卡卡片不再放
                  ..._payrollButtons(me),
                ]),
              ]),
            ),
          );
        },
      );
}

/// 我的出勤：最近 62 天的打卡與補登；可申請補登、撤回待審的補登
class MyAttendanceScreen extends StatefulWidget {
  const MyAttendanceScreen({super.key, required this.membership, required this.me, required this.data, required this.codeTimes});
  final Membership membership;
  final AttendanceMe me;
  final ShiftMonth data;
  final Map<String, String> codeTimes;
  @override
  State<MyAttendanceScreen> createState() => _MyAttendanceScreenState();
}

class _MyAttendanceScreenState extends State<MyAttendanceScreen> {
  late Future<List<MyAttendanceRecord>> _future = _load();

  Future<List<MyAttendanceRecord>> _load() {
    final today = bizToday();
    return AppScope.of(context).repo.myAttendance(widget.membership.storeId, today.subtract(const Duration(days: 62)), today);
  }

  Future<void> _amend() async {
    final ok = await showAmendmentForm(context,
        storeId: widget.membership.storeId,
        personId: widget.me.personId!,
        personName: widget.me.personName ?? '',
        data: widget.data,
        codeTimes: widget.codeTimes);
    if (ok == true && mounted) setState(() => _future = _load());
  }

  Future<void> _cancel(MyAttendanceRecord r) async {
    try {
      await AppScope.of(context).repo.cancelAmendment(r.id);
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Widget _monthTotal(List<MyAttendanceRecord> rows, DateTime m) {
    final t = myMonthTotal(rows,
        storeId: widget.membership.storeId, storeName: widget.membership.storeName, month: m, bizDay: (at) => bizToday(toTaipei(at)));
    final h = t.minutes ~/ 60, min = t.minutes % 60;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${m.month} 月', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      const SizedBox(height: 2),
      Text(t.days == 0 ? '—' : '$h 小時${min == 0 ? '' : ' $min 分'}',
          style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading, fontFeatures: tabular)),
      Text(t.days == 0 ? '還沒有' : '${t.days} 天', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
    ]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('我的出勤')),
        floatingActionButton: ReadOnlyGate(label: '補登', child: FloatingActionButton.extended(onPressed: _amend, icon: const Icon(Icons.edit_calendar), label: const Text('補登'))),
        body: FutureBuilder<List<MyAttendanceRecord>>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) return ErrorView(message: friendlyError(snap.error!), onRetry: () => setState(() => _future = _load()));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final rows = snap.data!;
            final missing = myMissingOutIds(rows, DateTime.now()); // 漏打下班不能顯示「正常」（老闆 2026-11-18）
            final missingIn = myMissingInIds(rows); // CR-HR-33：只有下班卡，這段也沒算進工時
            return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
              // ops 0127：加班要先申請；沒有事先申請的，事後申請寫原因
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SectionCard(
                  child: MyOvertimeSection(
                      storeId: widget.membership.storeId, personId: widget.me.personId!, personName: widget.me.personName ?? ''),
                ),
              ),
              // 這個月、上個月打卡合計（第 5 批 D-14）
              if (rows.any((r) => r.isPunch))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SectionCard(
                    key: const Key('my-month-total'),
                    child: Row(children: [
                      for (final (i, m) in [DateTime(bizToday().year, bizToday().month), DateTime(bizToday().year, bizToday().month - 1)].indexed) ...[
                        if (i > 0) const SizedBox(width: 16),
                        Expanded(child: _monthTotal(rows, m)),
                      ],
                    ]),
                  ),
                ),
              const InfoLine(
                  text: '近 62 天・台北時間',
                  icon: Icons.info_outline,
                  detail: '補登需經核准。待確認的打卡由店長確認。原始紀錄不得修改或刪除。'),
              if (rows.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('還沒有打卡紀錄'))),
              for (final r in rows)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(r.isPunch ? Icons.qr_code_2 : Icons.edit_calendar,
                      color: missing.contains(r.id) || missingIn.contains(r.id) ? AppColors.bad : r.status == 'pending' ? AppColors.warn : AppColors.muted),
                  title: Text('${punchTypeLabel(r.punchType)}・${_taipeiMdHm(r.at)}'),
                  subtitle: Text([
                    r.storeName,
                    missing.contains(r.id)
                        ? '漏打下班（請按「補登」補下班）'
                        : missingIn.contains(r.id)
                            ? '漏打上班（這段不計入工時，請按「補登」補上班）'
                            : r.statusLabel,
                    if (r.flags.isNotEmpty) r.flags.map(punchFlagLabel).join('、'),
                    if (r.note != null && r.note!.isNotEmpty) r.note!,
                  ].join('・')),
                  trailing: !r.isPunch && r.status == 'pending'
                      ? TextButton(onPressed: () => _cancel(r), child: const Text('撤回'))
                      : null,
                ),
            ]);
          },
        ),
      );
}

/// 補登表單（本人自己申請，或店長替店裡的人申請）。核准後才算；班表只能預填時間。
Future<bool?> showAmendmentForm(BuildContext context,
    {required String storeId,
    required String personId,
    required String personName,
    required ShiftMonth data,
    required Map<String, String> codeTimes,
    DateTime? date,
    String? punchType,
    String? planRange,
    bool approveNow = false}) =>
    showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _AmendmentForm(
          storeId: storeId,
          personId: personId,
          personName: personName,
          data: data,
          codeTimes: codeTimes,
          date: date,
          punchType: punchType,
          planRange: planRange,
          approveNow: approveNow),
    );

class _AmendmentForm extends StatefulWidget {
  const _AmendmentForm(
      {required this.storeId,
      required this.personId,
      required this.personName,
      required this.data,
      required this.codeTimes,
      this.date,
      this.punchType,
      this.planRange,
      this.approveNow = false});
  final String storeId, personId, personName;
  /// 老闆、店長替別人補登（實測 12/9）：送出就直接核准，不用再審一次
  final bool approveNow;
  final ShiftMonth data;
  final Map<String, String> codeTimes;
  final DateTime? date;
  final String? punchType;
  /// [date] 那天的班幾點到幾點（待處理帶過來的）：班表頁不在那個月的時候也帶得出時間
  final String? planRange;
  @override
  State<_AmendmentForm> createState() => _AmendmentFormState();
}

class _AmendmentFormState extends State<_AmendmentForm> {
  late DateTime _date = widget.date ?? bizToday();
  late String _type = widget.punchType ?? 'in';

  @override
  void initState() {
    super.initState();
    // 從漏打卡那一張打開（日子、上下班都知道）：時間先帶班表那一班的時間（實測 12/9：下班時間要自己選）
    if (widget.date != null && widget.punchType != null) {
      final s = _sched;
      if (s != null) {
        _time = _type == 'in' ? TimeOfDay(hour: s.inH, minute: s.inM) : TimeOfDay(hour: s.outH, minute: s.outM);
        _fromSchedule = true;
      }
    }
  }
  TimeOfDay? _time;
  bool _fromSchedule = false;
  // 同一張表單重送沿用同一個代號。第一次已生效但回應中斷時，伺服器會回傳原結果。
  final _requestId = const Uuid().v4();
  DateTime get _instant => amendInstant(_date, _type, _time!.hour, _time!.minute, _sched);
  final _reason = TextEditingController();
  bool _saving = false;
  /// 送不出去的原因：顯示在表單裡（提示條會被表單蓋住，看起來像按了沒反應；老闆 2026-11-18）
  String? _error;
  bool _tried = false;

  /// 班表那天這個人的記號（只看班表頁目前那個月；[planRange] 有給的那一天直接用它）
  String? get _mark {
    if (widget.planRange != null && _date == widget.date) return widget.planRange;
    final m = widget.data.month;
    if (_date.year != m.year || _date.month != m.month) return null;
    return widget.data.mark(widget.personId, _date.day);
  }

  ({int inH, int inM, int outH, int outM})? get _sched => scheduleTimes(_mark, widget.codeTimes);

  void _prefill() {
    final s = _sched;
    if (s == null) return;
    setState(() {
      _time = _type == 'in' ? TimeOfDay(hour: s.inH, minute: s.inM) : TimeOfDay(hour: s.outH, minute: s.outM);
      _fromSchedule = true;
    });
  }

  Future<void> _save() async {
    if (_time == null || _reason.text.trim().isEmpty) {
      setState(() {
        _tried = true;
        _error = _time == null && _reason.text.trim().isEmpty
            ? '請選時間、寫原因'
            : _time == null
                ? '請選時間'
                : '請寫原因';
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repo = AppScope.of(context).repo;
      final at = _instant;
      if (widget.approveNow) {
        // 替別人補登：送出＋核准在資料庫同一次做完（ops 0298，CR-HR-30；原本 0128 起只收本人申請，一定失敗）。
        // 核准不過（這個人這個月補登太多次，要老闆核准）就留在待審，回 false
        final ok = await repo.amendFor(widget.storeId, widget.personId, _type, at, _reason.text.trim(),
            fromSchedule: _fromSchedule, requestId: _requestId);
        if (mounted) Navigator.pop(context, ok);
        return;
      }
      await repo.requestAmendment(widget.storeId, widget.personId, _type, at, _reason.text.trim(),
          fromSchedule: _fromSchedule);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sched = _sched;
    final noTime = _tried && _time == null;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('補登・${widget.personName}', style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
        const SizedBox(height: 4),
        Text(widget.approveNow ? '你送出就直接核准、算數；${bizCutoffText()}前的時間算前一個營業日' : '店長核准後才算；${bizCutoffText()}前的時間算前一個營業日',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        const SizedBox(height: 12),
        Row(children: [
          SelectChip(label: const Text('上班'), selected: _type == 'in', onSelected: (_) => setState(() { _type = 'in'; _fromSchedule = false; })),
          const SizedBox(width: 8),
          SelectChip(label: const Text('下班'), selected: _type == 'out', onSelected: (_) => setState(() { _type = 'out'; _fromSchedule = false; })),
        ]),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event),
          title: Text('營業日 ${_md.format(_date)}'),
          onTap: () async {
            final today = bizToday();
            final d = await showDatePicker(
                context: context, initialDate: _date, firstDate: today.subtract(const Duration(days: 62)), lastDate: today);
            if (d != null) setState(() { _date = d; _fromSchedule = false; _time = null; });
          },
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.schedule, color: noTime ? AppColors.bad : null),
          title: Text(_time == null ? '選時間（必填）' : '${punchTypeLabel(_type)} ${DateFormat('yyyy/MM/dd HH:mm').format(toTaipei(_instant))}${_fromSchedule ? '（班表帶入）' : ''}',
              style: noTime ? TextStyle(color: AppColors.bad) : null),
          onTap: () async {
            final t = await pickTime24(context, _time ?? const TimeOfDay(hour: 18, minute: 0));
            if (t != null) setState(() { _time = t; _fromSchedule = false; _error = null; });
          },
          trailing: sched == null ? null : TextButton(onPressed: _prefill, child: const Text('從班表帶入')),
        ),
        TextField(
          controller: _reason,
          maxLength: 200,
          onChanged: (_) => setState(() => _error = null),
          decoration: InputDecoration(
              labelText: '原因（例如：忘了打卡、手機沒電）',
              errorText: _tried && _reason.text.trim().isEmpty ? '請寫原因' : null),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_error!, style: TextStyle(color: AppColors.bad, fontWeight: AppFont.heading)),
          ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? '送出中…' : widget.approveNow ? '補登並生效' : '送出補登')),
        ),
      ]),
    );
  }
}
