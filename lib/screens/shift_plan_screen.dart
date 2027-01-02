import 'package:flutter/material.dart';
import '../data/store_features.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/store_hours.dart';
import '../data/repository.dart';
import '../data/schedule_health.dart';
import '../data/serial_writes.dart';
import '../data/shift_off_rules.dart';
import '../data/shift_marks.dart';
import '../data/shift_templates.dart';
import '../theme.dart';
import '../widgets/common.dart';

import 'shift_template_picker.dart';
import 'attendance_check_screen.dart' show editShiftMarkTimes;
import 'store_hours_screen.dart';
import '../data/saas_words.dart';
import '../data/start_todo.dart' show markStaffingConfirmed;
import '../widgets/copy_text.dart';
import '../widgets/read_only.dart';
import '../widgets/unsaved_guard.dart';
import '../data/shift_code_auto.dart';
import '../widgets/settings_path.dart';
import '../widgets/shift_time_fields.dart';

part 'shift_auto_plan_screen.dart';

/// 起訖相同是跨整日。需明確確認，避免輸入誤差直接計入薪資。
Future<bool> confirmDayRange(BuildContext context, String value) async {
  final range = manualShiftRange(value);
  if (range == null || !range.fullDay) return true;
  return await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('確定要排 24 小時？'),
      content: Text('${range.preview}。這一班會計入 24 小時。'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('返回修改')),
        FilledButton(key: const Key('shift-confirm-24h'), onPressed: () => Navigator.pop(c, true),
            child: const Text('確認排到隔日')),
      ],
    ),
  ) == true;
}

/// 自動排班（老闆 2026-10-27，0073）
///   * 填想休／可以上：所有成員（含兼職），只能改自己的、下個月、截止日以前；老闆店長隨時可改任何人
///   * 排班條件：老闆、店長
///   * 自動排班：老闆、店長；App 端算 → 草稿預覽（可點格子改）→ 套用

typedef MarkBg = Color? Function(String?);

const _wdNames = ['一', '二', '三', '四', '五', '六', '日'];
String _wdName(int w) => '週${_wdNames[w - 1]}';
final _md = DateFormat('M/d', 'zh_TW');

List<String> _storeMarks(String storeId, ShiftOptions? o) =>
    storeMarks(storeId, o);
bool _isWork(String? m) => ShiftMonth.isOn(m);

/// 照班別設人數（公版試用報告 #19，ops 0191）：只在公版、用班別代碼的店；回傳要設人數的班別（停用的不算）。
/// 空的＝照每天總人數（兩家店照舊）
List<ShiftMarkOption> _markStaffCodes(String storeId, ShiftOptions? o) =>
    AppConfig.selfSignup && StoreFeatures.ofStore(storeId).shiftCodes ? (o?.codes ?? const []) : const [];

/// 一個星期幾每個班別要幾人：存過就照存的（停用的班別拿掉），沒存過先把總人數分給前兩個班別
Map<String, int> _markNeedOf(StaffingNeed? s, List<String> codes) => scheduleMarkNeed(s, codes);

/// 排班時算正職嗎（排班條件設「排班時當兼職」的正職，排班時跟兼職一樣；0074）
bool _planFull(ShiftPerson p, ShiftPlanSetup? s) =>
    p.isFull && !(s?.rules[p.id]?.planAsPart ?? false);

String _displayTime(String value) => shiftSpanText(value, dash: '～', nextDay: AppConfig.selfSignup);

/// 這家店沒設排班條件時，上班用的記號。公版：使用中的班別都能排（[openPlanMarks]）；兩家店：正職前兩個班別、兼職第一個時段
/// 班別清單讀得到、但班別（或時段）全部停用了 → 回空的，自動排班會先擋下來請店長處理，
/// 不會偷偷排回已經停用的 B／BH（Codex P2）
List<String> _defaultMarks(String storeId, bool full, ShiftOptions? o) {
  if (!StoreFeatures.ofStore(storeId).shiftCodes) return const ['V'];
  if (o == null) return const [];
  if (AppConfig.selfSignup) {
    return openPlanMarks(
        full: full,
        codes: [for (final c in o.codes) c.mark],
        ranges: o.ranges,
        codeTimes: {for (final c in o.allCodes) c.mark: c.span});
  }
  if (full) return [for (final c in o.codes.take(2)) c.mark];
  return o.ranges.isNotEmpty ? [o.ranges.first] : const [];
}

// =====================================================================
// 班表頁上的「排班」卡片
// =====================================================================
class ShiftPlanCard extends StatelessWidget {
  const ShiftPlanCard(
      {super.key,
      required this.membership,
      required this.data,
      required this.viewMonth,
      required this.scheduled,
      this.hasDraft = false,
      this.deadline,
      this.setup,
      required this.markBg,
      required this.onChanged});
  final Membership membership;
  final ShiftMonth data; // 目前看的月份（用它的人員名單）
  final DateTime viewMonth;
  /// 這個月排好了沒（班表頁用 isMonthScheduled 算：上班人次到當月需要的八成；2026-11-16 健檢）
  final bool scheduled;
  final bool hasDraft;
  /// 每月幾號前填好下個月（讀不到是 null）；看這個月時「填下個月指休」的入口用
  final int? deadline;
  final ShiftPlanSetup? setup;
  final MarkBg markBg;
  final VoidCallback onChanged;

  /// LINE 群組提醒填指休（0098）：LINE 發到群組照群組人數算則數，所以按了才發
  Future<void> _remind(BuildContext context, [DateTime? month]) async {
    final viewMonth = month ?? this.viewMonth;
    if (AppConfig.selfSignup) return remindShiftGroup(context, membership, viewMonth);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('提醒大家填 ${viewMonth.month} 月指休？'),
        content: const Text(
            '會發一則訊息到這家店的 LINE 工作群組，請大家跟店長說想休哪幾天、哪幾天可以上。\n\nLINE 是照群組人數算則數（群組 14 人＝一則算 14 則，每月免費 200 則），同一個月份最多發 2 次。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true), child: const Text('發送')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await AppScope.of(context)
          .repo
          .remindShiftRequests(membership.storeId, viewMonth);
      if (context.mounted) showMessage(context, '已經發到 LINE 群組');
    } catch (e) {
      if (context.mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 公版：看這個月時直接填下個月的指休（原本要先按「下個月」才有入口）。
  /// 員工：下個月已經排好就不能再填（跟原本「排好了入口就收起來」一樣），所以點了先看下個月排好了沒；
  /// 老闆、店長隨時可以替大家填、劃特休。
  Future<void> _openNextMonthRequests(BuildContext context, DateTime next) async {
    final repo = AppScope.of(context).repo;
    if (!membership.isManager) {
      try {
        final r = await Future.wait<Object?>([
          repo.shiftMonth(membership.storeId, next),
          shiftPlanSetupWithHours(repo, membership.storeId, next), // 跟班表頁、填寫頁一樣套公休
        ]);
        if (!context.mounted) return;
        if (isMonthScheduled(r[0] as ShiftMonth, r[1] as ShiftPlanSetup)) {
          showMessage(context, '${next.month} 月班表已經排好了，要改請找店長');
          return;
        }
      } catch (_) {
        // 讀不到就照常打開：填的時候資料庫照樣會檢查
        if (!context.mounted) return;
      }
    }
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ShiftRequestScreen(membership: membership, month: next)));
    onChanged();
  }

  /// 看這個月時，老闆、店長直接自動排下個月（老闆 2027-01-02：試用店填好 1 月指休，
  /// 卻只看得到「自動排 12 月」，1 月的自動排班要先切到下個月才找得到）。
  /// 下個月已經排好就不開，請他切到那個月（那邊有「重新自動排」）。
  Future<void> _openNextMonthPlan(BuildContext context, DateTime next) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    final repo = AppScope.of(context).repo;
    try {
      final r = await Future.wait<Object?>([
        repo.shiftMonth(membership.storeId, next),
        shiftPlanSetupWithHours(repo, membership.storeId, next),
      ]);
      if (!context.mounted) return;
      if (isMonthScheduled(r[0] as ShiftMonth, r[1] as ShiftPlanSetup)) {
        showMessage(context, '${next.month} 月班表已經排好了，切到 ${next.month} 月可以重新自動排');
        return;
      }
    } catch (_) {
      // 讀不到就照常打開：自動排班頁自己會讀
      if (!context.mounted) return;
    }
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ShiftAutoPlanScreen(membership: membership, month: next, markBg: markBg)));
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1);
    final manager = membership.isManager;
    Widget tile(IconData icon, String title, String sub, VoidCallback onTap, {Widget? progress}) =>
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Icon(icon, color: AppColors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(sub,
                          style: TextStyle(
                              color: AppColors.muted, fontSize: AppType.small)),
                      if (progress != null) progress,
                    ]),
              ),
              const Icon(Icons.chevron_right),
            ]),
          ),
        );
    Future<void> go(Widget w) async {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));
      onChanged();
    }

    // 跟著目前看的月份（老闆 2026-10-27）：
    //   * 這個月已經排好班 → 整張卡片不顯示，老闆店長也一樣（老闆 2026-11-13：排好了就不要再出現）。
    //     「排好了」＝上班人次到需要的八成（老闆 2026-11-16；原本「有任何一格」，先點一天特休卡片就不見）。
    //     排好後：排班條件、重新自動排改放在班表頁下方的按鈕
    //   * 「填指休」只在下個月以後才有（員工只能填下個月以後）；「自動排班」不排已經過去的月份
    // 自動排班和草稿讀取使用同一個營業月。指休截止日仍照日曆日。
    final thisMonth = bizMonth();
    // 前台工作台（公版店裡的公用帳號）不是一個人，不填個人指休（ChatGPT 驗收 ZG-08）
    final desk = AppConfig.selfSignup && AppScope.of(context).kiosk?.storeId == membership.storeId;
    final showRequest = !desk && !scheduled && !viewMonth.isBefore(next);
    final showAuto = manager && !scheduled && !viewMonth.isBefore(thisMonth);
    // 看這個月時，多一個直接填下個月的入口（班表頁盤點 2026-12-05）
    final nextHint =
        desk ? null : nextMonthRequestHint(manager: manager, today: now, viewMonth: viewMonth,
            deadline: deadline, showExpired: AppConfig.selfSignup);
    Widget? availability(DateTime target) {
      if (!AppConfig.selfSignup || !manager || desk || setup == null) return null;
      // 只看參與排班的兼職。正職沒劃指休不代表沒回覆，支援人員也不必填。
      final people = data.people.where((p) => p.active && !p.supportOnly && !p.isFull).toList();
      if (people.isEmpty) return null;
      final repo = AppScope.of(context).repo;
      return _PartAvailability(
        // 換店、換月或填完返回重新讀取時，捨棄舊請求和舊名單。
        key: ValueKey((repo, membership.storeId, target, data)),
        repo: repo, store: membership.storeId, month: target, people: people,
        setup: target == viewMonth ? setup : null,
        onPick: (id) => go(ShiftRequestScreen(membership: membership, month: target, personId: id)),
      );
    }
    final nextExpired = AppConfig.selfSignup && manager && viewMonth == next &&
        deadline != null && now.day > deadline!;
    // 帳號還沒對應到員工資料：入口直接說要先請店長對應，不讓他照著期限去填、點進去才發現不能填（GPT63D-13）
    final me = AppScope.of(context).repo.currentUserId;
    final unlinked = AppConfig.selfSignup && !manager && !data.people.any((p) => p.active && p.userId != null && p.userId == me);
    const unlinkedHint = '你的帳號還沒連到班表，請店長或老闆在「員工」點你、按「加到班表」，之後才能填';
    final tiles = <Widget>[
      if (nextHint != null)
        tile(Icons.event_busy_outlined, '填 ${next.month} 月指休／可以上的日子', unlinked ? unlinkedHint : nextHint,
            () => _openNextMonthRequests(context, next), progress: availability(next)),
      if (nextHint != null && manager)
        _NextMonthPlan(
          key: ValueKey((AppScope.of(context).repo, membership.storeId, next, data)),
          repo: AppScope.of(context).repo,
          store: membership.storeId,
          month: next,
          tiles: (draft) => [
            tile(
                Icons.auto_awesome_outlined,
                draft ? '繼續編輯 ${next.month} 月草稿' : '自動排 ${next.month} 月班表',
                draft ? '草稿尚未公布，員工看不到' : '指休、可以上填好了就能排；先出草稿，公布後員工才看得到',
                () => _openNextMonthPlan(context, next)),
            tile(Icons.campaign_outlined, '提醒大家填 ${next.month} 月指休',
                AppConfig.selfSignup ? '發到 LINE 工作群組，或複製文字自己貼' : '發一則到工作群組（一個月份最多 2 次）',
                () => _remind(context, next)),
          ],
        ),
      if (showRequest)
        tile(
            Icons.event_busy_outlined,
            '填 ${viewMonth.month} 月指休／可以上的日子',
            unlinked ? unlinkedHint : nextExpired
                ? '${now.month}/$deadline 已截止，店長仍可代填'
                : '正職點指休、兼職點可以上，排班會照著排',
            () => go(ShiftRequestScreen(membership: membership, month: viewMonth)),
            progress: availability(viewMonth)),
      if (showAuto)
        tile(
            Icons.auto_awesome_outlined,
            hasDraft ? '繼續編輯 ${viewMonth.month} 月草稿' : '自動排 ${viewMonth.month} 月班表',
            hasDraft ? '草稿尚未公布，員工看不到' : '先出草稿，可以存起來慢慢調；公布後員工才看得到',
            () => storeReadOnly(context)
                ? showReadOnlyNotice(context)
                : go(ShiftAutoPlanScreen(membership: membership, month: viewMonth, markBg: markBg))),
      if (manager && showRequest)
        // 公版：還沒接 LINE 的店也用得到（打開的視窗可以複製文字），標題不要只寫 LINE（操作驗收 2026-12-22）
        tile(Icons.campaign_outlined, AppConfig.selfSignup ? '提醒大家填指休' : '在 LINE 群組提醒大家填指休',
            AppConfig.selfSignup ? '發到 LINE 工作群組，或複製文字自己貼' : '發一則到工作群組（一個月份最多 2 次）',
            () => _remind(context)),
      if (showAuto)
        tile(
            Icons.tune,
            '排班條件',
            '每天要幾人、每個人的條件、填寫截止日',
            () => go(ShiftRulesScreen(
                membership: membership,
                month: viewMonth,
                people: data.people,
                options: data.options))),
    ];
    if (tiles.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SectionCard(
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        child: Column(children: [
          for (final (i, t) in tiles.indexed) ...[
            // 下個月那一塊自己決定要不要出現，分隔線放在它裡面（排好了整塊收起來，不留一條線）
            if (i > 0 && t is! _NextMonthPlan) Divider(height: 8, color: AppColors.cardHigh),
            t,
          ],
        ]),
      ),
    );
  }
}

/// 看這個月時，下個月的「自動排班」「提醒大家填指休」（老闆 2027-01-02）：
/// 下個月已經排好就整塊收起來；有還沒公布的草稿就寫「繼續編輯」。讀的時候、讀不到都先照沒有草稿顯示。
class _NextMonthPlan extends StatefulWidget {
  const _NextMonthPlan(
      {super.key, required this.repo, required this.store, required this.month, required this.tiles});
  final Repository repo;
  final String store;
  final DateTime month;
  final List<Widget> Function(bool draft) tiles;

  @override
  State<_NextMonthPlan> createState() => _NextMonthPlanState();
}

class _NextMonthPlanState extends State<_NextMonthPlan> {
  bool _scheduled = false, _draft = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = widget.repo, store = widget.store, m = widget.month;
    try {
      final r = await Future.wait<Object?>([
        repo.shiftMonth(store, m),
        shiftPlanSetupWithHours(repo, store, m),
        Future<ShiftPlanDraft?>.sync(() => repo.shiftPlanDraft(store, m))
            .then<ShiftPlanDraft?>((v) => v, onError: (_) => null),
      ]);
      if (!mounted) return;
      setState(() {
        _scheduled = isMonthScheduled(r[0] as ShiftMonth, r[1] as ShiftPlanSetup);
        _draft = r[2] != null;
      });
    } catch (_) {
      // 讀不到就照沒有草稿顯示；點了自動排班頁自己會讀
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_scheduled) return const SizedBox.shrink();
    return Column(children: [
      for (final t in widget.tiles(_draft)) ...[Divider(height: 8, color: AppColors.cardHigh), t],
    ]);
  }
}

// =====================================================================
// 填想休／可以上
// =====================================================================
/// 老闆、店長查看可上日。只有從這個月看下個月才需要補讀兩組 ID。
class _PartAvailability extends StatefulWidget {
  const _PartAvailability({super.key, required this.repo, required this.store, required this.month,
      required this.people, required this.setup, required this.onPick});
  final Repository repo;
  final String store;
  final DateTime month;
  final List<ShiftPerson> people;
  final ShiftPlanSetup? setup;
  final ValueChanged<String> onPick;

  @override
  State<_PartAvailability> createState() => _PartAvailabilityState();
}

class _PartAvailabilityState extends State<_PartAvailability> {
  late final _next = widget.repo.shiftRequestIds(widget.store, widget.month);

  Future<void> _review(List<ShiftPerson> missing) async {
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * .75),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 12, 20, 24), children: [
            Text('${widget.month.month} 月可上日待確認', style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
            const SizedBox(height: 6),
            Text('這些兼職還沒有登記可上日，請先確認再代填。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            for (final p in missing)
              ListTile(contentPadding: EdgeInsets.zero, title: Text(p.label),
                  trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.pop(c, p.id)),
          ]),
        ),
      ),
    );
    if (mounted && id != null) widget.onPick(id);
  }

  Widget _summary(Set<String> available, Set<String> departed) {
    final parts = widget.people.where((p) => !departed.contains(p.id)).toList();
    if (parts.isEmpty) return const SizedBox.shrink();
    final missing = parts.where((p) => !available.contains(p.id)).toList();
    final label = '兼職有填可上日 ${parts.length - missing.length}／${parts.length} 人';
    if (missing.isEmpty) return Text(label, style: TextStyle(fontSize: AppType.small, color: AppColors.muted));
    return TextButton(
      key: const Key('part-availability'),
      onPressed: () => _review(missing),
      style: TextButton.styleFrom(padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
      child: Text('$label・查看名單', style: const TextStyle(fontSize: AppType.small)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final setup = widget.setup;
    if (setup != null) {
      return _summary({for (final e in setup.requests.entries) if (e.value.containsValue('on')) e.key}, const {});
    }
    return FutureBuilder<ShiftRequestIds>(
      future: _next,
      builder: (_, snapshot) {
        if (snapshot.hasError) {
          return Text('暫時讀不到可上日', style: TextStyle(fontSize: AppType.small, color: AppColors.muted));
        }
        final ids = snapshot.data;
        return ids == null ? const SizedBox(height: 42) : _summary(ids.available, ids.departed);
      },
    );
  }
}

class ShiftRequestScreen extends StatefulWidget {
  const ShiftRequestScreen(
      {super.key, required this.membership, required this.month, this.personId});
  final Membership membership;
  final DateTime month;

  /// 老闆、店長從被擋下來的格子過來時，先選好那個人（其他人只能填自己的）
  final String? personId;
  @override
  State<ShiftRequestScreen> createState() => _ShiftRequestScreenState();
}

class _ShiftRequestScreenState extends State<ShiftRequestScreen> {
  late DateTime _month = widget.month;
  /// 畫面上的資料是哪個月的（GPT CR-HR-13：切月份時舊月份的資料還在畫面上，點下去寫到新月份）
  DateTime? _dataMonth;
  int _loadSeq = 0;
  bool get _ready => !_loading && _dataMonth == _month;
  ShiftMonth? _sm;
  ShiftPlanSetup? _setup;
  late String? _personId = widget.personId; // 正在填誰的
  final _writes = SerialWrites(); // 連點時照點的順序一筆一筆寫
  Map<int, Set<String>>? _takenDb; // ops 0137：哪幾天已經有正職指休（null＝資料庫還沒更新）
  Set<int> _closed = const {}; // 每週公休（1＝週一…7＝週日；公版「營業時間與公休」，兩家店沒有）
  Map<String, SpecialLeave>? _leave; // 特休還剩幾天（ops 0138；讀不到＝null，改看班表的累計）
  Object? _error;
  bool _loading = true;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  bool get _manager => widget.membership.isManager;

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load(first: true);
    }
  }

  Future<void> _load({bool first = false}) async {
    // 請求序號：快速切月份時只收最後一次（舊月份晚回來不蓋掉新月份，GPT CR-HR-13）
    final seq = ++_loadSeq, month = _month;
    if (!first) setState(() => _loading = true);
    try {
      final r = await Future.wait<dynamic>([
        _repo.shiftMonth(_store, month),
        shiftPlanSetupWithHours(_repo, _store, month),
        _repo.shiftOffTaken(_store, month),
        // 第三輪實測 #4：公休日不能劃指休、特休；特休不夠先問（跟班表格子一樣）
        // ops 0253 起兩家店也有營業時間與公休
        _repo.storeHours(_store).then<StoreHours?>((v) => v, onError: (_) => null),
        _repo.specialLeaveStatus(_store, month).then<Map<String, SpecialLeave>?>((v) => v, onError: (_) => null),
      ]);
      if (!mounted || seq != _loadSeq) return;
      final sm = r[0] as ShiftMonth;
      final me = sm.people
          .where((p) =>
              p.active && p.userId != null && p.userId == _repo.currentUserId)
          .firstOrNull;
      setState(() {
        _sm = sm;
        _setup = r[1] as ShiftPlanSetup;
        _takenDb = r[2] as Map<int, Set<String>>?;
        _closed = {...?(r[3] as StoreHours?)?.closed};
        _leave = r[4] as Map<String, SpecialLeave>?;
        // 帶進來的人已經不在名單上（隱藏了）：照平常的預選
        if (!sm.people.any((p) => p.active && p.id == _personId)) _personId = null;
        _personId ??= me?.id ??
            (_manager
                // 預選照班表排序的第一位（名單顯示改成正職在前，預選不跟著變；2026-11-28）
                ? (sm.people.where((p) => p.active).toList()
                      ..sort((a, b) => a.sortOrder != b.sortOrder ? a.sortOrder.compareTo(b.sortOrder) : a.name.compareTo(b.name)))
                    .firstOrNull
                    ?.id
                : null);
        if (!_manager) _personId = me?.id;
        _dataMonth = month;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  ShiftPerson? get _me => _sm?.people
      .where((p) =>
          p.active && p.userId != null && p.userId == _repo.currentUserId)
      .firstOrNull;
  ShiftPerson? get _person =>
      _sm?.people.where((p) => p.id == _personId).firstOrNull;

  DateTime get _deadline =>
      ShiftPlanSetup.deadlineFor(_month, _setup?.deadline ?? 20);
  bool get _open {
    if (_manager) return true;
    final today = DateTime.now();
    final d = DateTime(today.year, today.month, today.day);
    return !d.isAfter(_deadline) &&
        !DateTime(_month.year, _month.month)
            .isBefore(DateTime(today.year, today.month + 1));
  }

  Future<void> _tap(int day) async {
    final p = _person;
    if (p == null) return;
    // 還在讀、或畫面上還是別的月份的資料：先不收（GPT CR-HR-13）
    if (!_ready) return;
    final month = _dataMonth!;
    if (!_open) {
      showMessage(context, '已經過了填寫截止日，要改請找老闆或店長', error: true);
      return;
    }
    final cur = _setup!.requests[p.id]?[day];
    // 公休那天店沒開，不用填（之前填過的還是可以取消）
    if (_isClosed(day) && cur == null) {
      showMessage(context, '${_month.month}/$day 是公休日，不用填');
      return;
    }
    // 正職：想休 → 想上班 → 取消；兼職：可以上 → 不能上 → 取消
    // 老闆、店長替正職填時多一個「特休」（ops 0138；員工不能自己劃特休）
    final order = _planFull(p, _setup)
        ? (_manager ? [null, 'off', 'special', 'on'] : [null, 'off', 'on'])
        : p.isFull && _manager
            ? [null, 'on', 'off', 'special']
            : [null, 'on', 'off'];
    // 老闆、店長替正職填（有特休）：點了跳出選單直接選（原本一直點換下一種，劃特休要點兩下、容易點過頭；老闆 2026-12-05）
    String? next;
    if (order.contains('special')) {
      final picked = await _pickRequest(p, day, cur, order);
      if (picked == null || !mounted) return;
      next = picked.isEmpty ? null : picked;
      if (next == cur) return;
    } else {
      next = order[(order.indexOf(cur) + 1) % order.length];
    }
    // 特休不夠還要劃：先問一句（跟班表格子一樣，第三輪實測 #4）
    if (next == 'special' && cur != 'special') {
      final total = _leave != null ? _leave![p.id]?.balance : _sm!.stats[p.id]?.specialTotal;
      if (total != null) {
        // 這個月已經填了、還沒排進班表的特休也要扣
        final pending = (_setup!.requests[p.id] ?? const {}).entries
            .where((e) => e.value == 'special' && _sm!.marks[p.id]?[e.key] != '特休')
            .length;
        final left = total - pending;
        if (left < 1) {
          final go = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('特休不夠'),
              content: Text('${p.label} 剩 ${_num(left)} 天特休，劃了會變成 ${_num(left - 1)} 天。還是要劃嗎？'),
              actions: [
                TextButton(key: const Key('leave-short-back'), onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
                FilledButton(key: const Key('leave-short-go'), onPressed: () => Navigator.pop(c, true), child: const Text('還是劃')),
              ],
            ),
          );
          if (go != true || !mounted) return;
        }
      }
    }
    // ops 0137／0150：同一天最多幾位正職指休、每月最多幾天（每家店自己設）；員工直接擋，老闆店長提醒後可以超過
    if (next == 'off' && _planFull(p, _setup)) {
      final perDay = _setup!.offPerDay, monthMax = _setup!.offMonthMax;
      final c = offCheck(
          takenDays: _taken,
          mine: _setup!.requests[p.id] ?? const {},
          personId: p.id,
          day: day,
          perDay: perDay,
          monthMax: monthMax);
      if (c.dayFull || c.overLimit) {
        if (!_manager) {
          // 指休滿了還是可以說這天想上班（原本一直停在這一步，要先取消一天指休、標好想上班再補回去；全店實測 2026-12-30 A06）
          final picked = await _pickRequest(p, day, cur, order,
              offWhy: offBlockedText(dayFull: c.dayFull, perDay: perDay, monthMax: monthMax));
          if (picked != 'on' || !mounted) return;
          next = 'on';
        } else {
          final names = c.taken.map((id) => _sm?.people.where((x) => x.id == id).firstOrNull?.label ?? '').where((n) => n.isNotEmpty).join('、');
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text('還是要替${p.label}填 ${_month.month}/$day 指休？'),
              content: Text([
                if (c.dayFull) '這天${names.isEmpty ? '已經有正職' : names}指休了${perDay != null && perDay > 1 ? '（最多 $perDay 位）' : ''}。',
                if (c.overLimit) '${p.label}這個月已經指休 $monthMax 天。',
                '員工自己填會被擋下來，老闆、店長協調好可以超過。',
              ].join('\n')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('還是要填')),
              ],
            ),
          );
          if (ok != true || !mounted) return;
        }
      }
    }
    // 問的時候切了月份：不寫（日期要用這份資料所屬的月份）
    if (!_ready || _dataMonth != month) return;
    setState(() {
      final m = _setup!.requests.putIfAbsent(p.id, () => {});
      if (next == null) {
        m.remove(day);
      } else {
        m[day] = next;
      }
      if (_takenDb != null && _planFull(p, _setup)) {
        final t = _takenDb!.putIfAbsent(day, () => {});
        next == 'off' ? t.add(p.id) : t.remove(p.id);
      }
    });
    try {
      final repo = _repo, date = DateTime(month.year, month.month, day);
      await _writes.run(() => repo.setShiftRequest(_store, p.id, date, next));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      _load();
    }
  }

  /// 老闆、店長替正職點日子：選指休、特休、想上班（照排班時當正職或兼職的說法），或取消。
  /// 回傳選的種類；選「取消，不填」回空字串；關掉選單回 null。
  /// [offWhy]：這天不能再填指休的原因（員工自己填、指休滿了）：那一項變灰、寫原因，其他照樣能選
  Future<String?> _pickRequest(ShiftPerson p, int day, String? cur, List<String?> order, {String? offWhy}) {
    final full = _planFull(p, _setup);
    String label(String k) => switch (k) {
          'off' => full ? '指休' : '不能上',
          'on' => full ? '想上班' : '可以上',
          _ => '特休',
        };
    String note(String k) => switch (k) {
          'off' => full ? '排班時這天一定不排' : '排班時這天不排',
          'on' => full ? '排班時盡量排這天' : '排班時只排有填可以上的日子',
          _ => '不算在應休裡，累積特休會扣這天',
        };
    Color color(String k) => switch (k) {
          'off' => const Color(0xFFE0A34A),
          'on' => AppColors.good,
          _ => const Color(0xFFC0392B),
        };
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true, // 矮的螢幕（手機橫放）選項放不下時可以捲（Codex P2）
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('${p.label}・${_month.month}/$day',
                style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
          ),
          if (_manager && _sm != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text([
                for (final other in _sm!.people)
                  if (other.active && other.id != p.id)
                    if (_setup!.requests[other.id]?[day] case final String k)
                      '${other.shortLabel}・${k == 'special' ? '特休' : k == 'on' ? '可上班' : '休／不能上'}',
              ].join('　'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            ),
          for (final k in order.whereType<String>())
            ListTile(
              key: Key('request-pick-$k'),
              leading: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(color: color(k), borderRadius: BorderRadius.circular(AppRadius.xs))),
              enabled: k != 'off' || offWhy == null,
              title: Text(label(k)),
              subtitle: Text(k == 'off' && offWhy != null ? offWhy : note(k), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              trailing: k == cur ? Icon(Icons.check, color: AppColors.primary, semanticLabel: '目前') : null,
              onTap: () => Navigator.pop(ctx, k),
            ),
          if (cur != null)
            ListTile(
              key: const Key('request-pick-clear'),
              leading: const Icon(Icons.close),
              title: const Text('取消，不填'),
              onTap: () => Navigator.pop(ctx, ''),
            ),
          const SizedBox(height: 8),
            ]),
          ),
        ),
      ),
    );
  }

  // 特別日子有設要人（公休那天另外開）就不算公休，跟自動排班一樣（Codex P2，#412 補審）；
  // 某一天公休（要 0 人，見 shiftPlanSetupWithHours）也算公休：不然那天還劃得了特休、扣一天（GPT CR-HR-28）
  bool _isClosed(int day) {
    final need = _setup?.specialDays[day];
    return need != null ? need <= 0 : _closed.contains(DateTime(_month.year, _month.month, day).weekday);
  }

  static String _num(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

  Map<int, Set<String>> get _taken =>
      offTakenDays(fromDb: _takenDb, people: _sm?.people ?? const [], setup: _setup ?? const ShiftPlanSetup());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('${_month.month} 月指休／可以上')),
      body: _loading && _sm == null
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? ErrorView(message: friendlyError(_error!), onRetry: _load)
              : _body(),
    );
  }

  Widget _body() {
    final sm = _sm!;
    final active = sm.people.where((p) => p.active).toList();
    if (!_manager && _me == null) {
      // 0125：不用自己選名字了，帳號由老闆或店長對應
      return ListView(padding: const EdgeInsets.all(16), children: [
        const Text('你的帳號還沒連到班表',
            style: TextStyle(
                fontSize: AppType.title, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text('請店長或老闆在「員工」點你、按「加到班表」，就會自動連好，之後登入就能直接填想休、可以上班的日子。',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      ]);
    }
    final p = _person;
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final firstWd = DateTime(_month.year, _month.month, 1).weekday % 7; // 週日＝0
    final req = _setup!.requests;
    final mine = p == null ? const <int, String>{} : (req[p.id] ?? const {});
    int othersOff(int d) =>
        req.entries.where((e) => e.key != p?.id && e.value[d] == 'off').length;
    final offCount = mine.values.where((v) => v == 'off').length;
    final onCount = mine.values.where((v) => v == 'on').length;
    final specialCount = mine.values.where((v) => v == 'special').length;

    return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Row(children: [
            IconButton(
                tooltip: '上個月',
                onPressed: () {
                  setState(() => _month = DateTime(_month.year, _month.month - 1));
                  _load();
                },
                icon: const Icon(Icons.chevron_left)),
            Expanded(
              child: Text(DateFormat('yyyy 年 M 月', 'zh_TW').format(_month),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: AppType.title)),
            ),
            IconButton(
                tooltip: '下個月',
                onPressed: () {
                  setState(() => _month = DateTime(_month.year, _month.month + 1));
                  _load();
                },
                icon: const Icon(Icons.chevron_right)),
          ]),
          if (_manager)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DropdownButtonFormField<String>(
                value: _personId,
                decoration:
                    const InputDecoration(labelText: '填誰的（老闆、店長可以替大家填）'),
                items: [
                  for (final x in active)
                    DropdownMenuItem(
                        value: x.id,
                        child: Text(
                            '${x.label}（${x.isFull ? '正職' : '兼職'}）${x.id == _me?.id ? '・我' : ''}')),
                ],
                onChanged: (v) => setState(() => _personId = v),
              ),
            ),
          SectionCard(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p == null ? '' : '${p.label}・${p.isFull ? '正職' : '兼職'}',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                AppConfig.selfSignup && _manager && DateUtils.dateOnly(DateTime.now()).isAfter(_deadline)
                    ? '${_md.format(_deadline)} 已截止，店長仍可代填'
                    : _open
                    ? '${_md.format(_deadline)} 前可以改${_manager ? '（老闆、店長隨時可改）' : ''}'
                    : '已經過了填寫截止日（${_md.format(_deadline)}），要改請找老闆或店長',
                style: TextStyle(
                    color: _open ? AppColors.muted : AppColors.warn,
                    fontSize: AppType.small),
              ),
              const SizedBox(height: 4),
              Text(
                p == null
                    ? ''
                    : _planFull(p, _setup)
                        ? '${_manager ? '點日子選指休、特休或想上班' : '點一下＝指休，再點＝想上班，再點＝取消'}。目前指休 $offCount 天${onCount > 0 ? '、想上班 $onCount 天' : ''}${specialCount > 0 ? '、特休 $specialCount 天' : ''}。特休由店長劃，不算在應休裡。\n${offRuleText(_setup!.offPerDay, _setup!.offMonthMax)}'
                        : '${_manager && p.isFull ? '點日子選可以上、不能上或特休' : '點一下＝可以上，再點＝不能上，再點＝取消'}。有填可以上，排班就只排那些天。目前可以上 $onCount 天${offCount > 0 ? '、不能上 $offCount 天' : ''}${specialCount > 0 ? '、特休 $specialCount 天' : ''}。',
                style: const TextStyle(fontSize: AppType.small),
              ),
            ]),
          ),
          const SizedBox(height: 10),
          Row(children: [
            for (final w in ['日', '一', '二', '三', '四', '五', '六'])
              Expanded(
                  child: Text(w,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: AppColors.muted, fontSize: AppType.small))),
          ]),
          const SizedBox(height: 4),
          GridView.count(
            crossAxisCount: 7,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisExtent: 28 + MediaQuery.textScalerOf(context).scale(34),
            children: [
              for (var i = 0; i < firstWd; i++) const SizedBox.shrink(),
              for (var d = 1; d <= days; d++)
                _dayCell(d, mine[d], othersOff(d), sm.notes[d],
                    taken: p != null && _planFull(p, _setup) && mine[d] != 'off' && ({...?_taken[d]}..remove(p.id)).isNotEmpty),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 12, runSpacing: 4, children: [
            _legend(const Color(0xFFE0A34A), '指休／不能上'),
            _legend(AppColors.good, '可以上／想上班'),
            if (_manager) _legend(const Color(0xFFC0392B), '特休（店長劃）'),
            Text('右上小數字＝其他人指休',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
        ]);
  }

  Widget _legend(Color c, String t) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
                color: c, borderRadius: BorderRadius.circular(AppRadius.xs))),
        const SizedBox(width: 4),
        Text(t,
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      ]);

  Widget _dayCell(int d, String? kind, int others, String? note, {bool taken = false}) {
    final closed = _isClosed(d) && kind == null;
    final bg = kind == 'off'
        ? const Color(0xFFE0A34A).withValues(alpha: 0.85)
        : kind == 'special'
            ? const Color(0xFFC0392B).withValues(alpha: 0.75) // 跟班表的特休同一個紅色
        : kind == 'on'
            ? AppColors.good.withValues(alpha: 0.75)
            : null;
    return GestureDetector(
      onTap: _ready ? () => _tap(d) : null,
      child: Container(
        margin: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: closed ? AppColors.cardHigh.withValues(alpha: 0.5) : bg,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: bg == null && !closed ? Border.all(color: AppColors.cardHigh) : null,
        ),
        child: Stack(children: [
          Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('$d',
                  style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: _open && !closed ? null : AppColors.muted)),
              Text(
                  closed
                      ? '公休'
                      : kind == 'special'
                      ? '特休'
                      : kind == 'off'
                      ? (_person == null || _planFull(_person!, _setup)
                          ? '指休'
                          : '不能上')
                      : kind == 'on'
                          ? (_person == null || _planFull(_person!, _setup)
                              ? '想上'
                              : '可以上')
                          : taken
                              ? '已有人'
                              : (note ?? ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: AppType.micro)),
            ]),
          ),
          if (others > 0)
            Positioned(
              right: 4,
              top: 2,
              child: Text('$others',
                  style: TextStyle(
                      fontSize: AppType.micro,
                      color: AppColors.warn,
                      fontWeight: FontWeight.w700)),
            ),
        ]),
      ),
    );
  }
}

// =====================================================================
// 排班條件
// =====================================================================
class ShiftRulesScreen extends StatefulWidget {
  const ShiftRulesScreen(
      {super.key,
      required this.membership,
      required this.month,
      required this.people,
      this.options,
      this.confirmSetup = false});
  final bool confirmSetup;
  final Membership membership;
  final DateTime month;
  final List<ShiftPerson> people;
  final ShiftOptions? options;
  @override
  State<ShiftRulesScreen> createState() => _ShiftRulesScreenState();
}

class _ShiftRulesScreenState extends State<ShiftRulesScreen> {
  ShiftPlanSetup? _setup;
  // 班別與上班時間清單：一開始用班表頁傳進來的，套用業態範本之後重讀（Codex P2）
  late ShiftOptions? _options = widget.options;
  Map<int, StaffingNeed> _staff = {};
  final Set<int> _staffEdited = {}; // 還沒存的每日人力修改是哪幾天（星期）
  // 公版（ops 0215，修改清單 #37）：營業時間與公休，排班條件最上面顯示；公休那天自動排班不排人
  StoreHours? _hours;
  bool get _staffDirty => _staffEdited.isNotEmpty;
  bool get _onboarding => AppConfig.selfSignup && widget.confirmSetup && widget.membership.isManager;
  bool _confirming = false;

  Widget _staffAction({bool unsaved = false}) {
    final save = _staffDirty || unsaved || _setup!.staffing.isEmpty;
    return Align(
      alignment: Alignment.centerRight,
      child: FilledButton(
        key: const Key('confirm-shift-staffing'),
        onPressed: _confirming ? null : () async {
          if (!_onboarding) {
            await _saveStaff();
            return;
          }
          setState(() => _confirming = true);
          if (save) {
            if (!await _saveStaff()) {
              if (mounted) setState(() => _confirming = false);
              return;
            }
          } else {
            // 確認已有的範本人數，不把同一份舊資料再寫回去。
            await markStaffingConfirmed(_store);
            markOverviewDataChanged();
          }
          if (!mounted) return;
          if (ModalRoute.of(context)?.isCurrent == true) {
            Navigator.pop(context, true);
          } else {
            setState(() => _confirming = false);
          }
        },
        child: Text(save ? '儲存' : '這樣就對了'),
      ),
    );
  }
  Object? _error;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;


  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_setup == null && _error == null) _load();
  }

  /// 還沒存的人力修改留著，其他天換成剛讀到的（從 AI 助理回來，Codex P2；存了別的設定、斷網後自己重讀也一樣，GPT 複驗 SP30）
  Future<void> _load() async {
    try {
      final s = await _repo.shiftPlanSetup(_store, widget.month);
      StoreHours? h;
      try {
        h = await _repo.storeHours(_store); // ops 0253 起兩家店也有
      } catch (_) {} // 讀不到就不顯示，不擋排班條件
      if (!mounted) return; // 「存好再離開」：存完畫面已經關了
      setState(() {
        _setup = s;
        _hours = h;
        _staff = mergeStaffing(s.staffing, _staff, _staffEdited);
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _applyTemplate() async {
    var kind = defaultShiftTemplate;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('套用店型範本', style: TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
              const SizedBox(height: 4),
              Text('帶入這類店常見的每天人數、班別和時段，套完可以再改。只能套一次。',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 12),
              ShiftTemplatePicker(selected: kind, shifts: true, onChanged: (k) => set(() => kind = k)),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                child: const Text('套用'),
              ),
            ]),
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repo.applyShiftTemplate(_store, kind);
      await markStaffingConfirmed(_store);
      markOverviewDataChanged(); // 範本也會帶入每天的人數：新手待辦跟著打勾
      await _refreshAfterTemplate();
      if (mounted) {
        showMessage(context, '已套用「${shiftTemplates.firstWhere((t) => t.kind == kind).label}」範本，班別與上班時間也一起帶入了');
      }
      _staffEdited.clear(); // 人數換成範本的
      _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 套用範本會新增班別、打開班別代碼的開關：重讀班別清單和成員資格（成員資格會一起記下功能開關），
  /// 不然點人設排班條件時還是空的班別、預設記號也還是 V（Codex P2）。讀不到就留原本的，畫面照常。
  Future<void> _refreshAfterTemplate() async {
    try {
      await _repo.myMemberships();
    } catch (_) {}
    try {
      final m = await _repo.shiftMonth(_store, widget.month);
      if (mounted) setState(() => _options = m.options);
    } catch (_) {}
  }

  /// 照班別設人數的班別（只在公版、用班別代碼的店）
  List<ShiftMarkOption> get _markCodes => _markStaffCodes(_store, _options);

  /// 存每天要幾個人；存好回 true（沒存就返回時「存好再離開」用）
  Future<bool> _saveStaff() async {
    try {
      final codes = [for (final c in _markCodes) c.mark];
      // 照班別：七天都照畫面上的數字存（沒改過的那幾天也一起存，之後排班跟畫面一樣）
      final staff = codes.isEmpty
          ? _staff
          : {
              for (var w = 1; w <= 7; w++)
                w: () {
                  final m = _markNeedOf(_staff[w], codes);
                  final total = m.values.fold(0, (a, b) => a + b);
                  return StaffingNeed.byMarks(m, (_staff[w]?.minFull ?? 0).clamp(0, total));
                }(),
            };
      await _repo.saveShiftStaffing(_store, staff);
      await markStaffingConfirmed(_store);
      markOverviewDataChanged(); // 總覽的新手待辦「設好排班人力」跟著打勾（Codex P2）
      if (mounted) showMessage(context, '已儲存每天需要的人數');
      _staffEdited.clear(); // 存好了
      _load();
      return true;
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return false;
    }
  }

  /// 每天要幾個人改了還沒存就按返回：先問（第四份報告 Q24；兩家店也一樣）
  Future<bool> _confirmLeave() async {
    if (!_staffDirty) return true;
    final r = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('每天要幾個人還沒存，要離開嗎？'),
        content: const Text('不存的話，剛剛改的人數不會留下來。'),
        actions: [
          TextButton(
              key: const Key('rules-leave-discard'), onPressed: () => Navigator.pop(c, 'discard'), child: const Text('不存，離開')),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('留下來')),
          FilledButton(
              key: const Key('rules-leave-save'), onPressed: () => Navigator.pop(c, 'save'), child: const Text('存好再離開')),
        ],
      ),
    );
    if (r == 'discard') return true;
    if (r == 'save') return _saveStaff();
    return false;
  }

  Future<void> _addSpecial() async {
    final m = widget.month;
    final d = await showDatePicker(
        context: context,
        initialDate: DateTime(m.year, m.month, 1),
        firstDate: DateTime(m.year, m.month, 1),
        lastDate: DateTime(m.year, m.month + 1, 0));
    if (d == null || !mounted) return;
    final n = await _askNumber('${_md.format(d)} 要幾個人',
        (_setup!.specialDays[d.day] ?? _staff[d.weekday]?.need ?? 3) + 1);
    if (n == null) return;
    try {
      await _repo.setShiftStaffingDay(_store, d, n);
      _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<int?> _askNumber(String title, int initial) {
    var v = initial;
    return showDialog<int>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(title),
          content: _Stepper(
              value: v,
              min: 0,
              max: 50,
              onChanged: (x) => set(() => v = x),
              suffix: '人'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(c, v), child: const Text('確定')),
          ],
        ),
      ),
    );
  }

  Future<void> _editDeadline() async {
    var v = _setup!.deadline;
    final n = await showDialog<int>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('每月幾號前填好下個月'),
          content: _Stepper(
              value: v,
              min: 1,
              max: 28,
              onChanged: (x) => set(() => v = x),
              suffix: '號'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(c, v), child: const Text('儲存')),
          ],
        ),
      ),
    );
    if (n == null) return;
    try {
      await _repo.saveShiftDeadline(_store, n);
      _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _editRule(ShiftPerson p) async {
    final r0 = _setup!.rules[p.id] ?? ShiftRule(personId: p.id);
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => _RuleEditor(
            person: p,
            rule: r0,
            storeId: _store,
            repo: _repo,
            options: _options)));
    if (saved == true) _load();
  }

  String _pname(String id) =>
      widget.people.where((p) => p.id == id).firstOrNull?.label ?? '（已移除）';
  String _pairText(PairRule r) => r.isApart
      ? '${_pname(r.a)} 跟 ${_pname(r.b)} 不能同一天上班'
      : '${_pname(r.a)} 上班的日子，${_pname(r.b)} 也要上班';

  Widget _pairRulesCard() => SectionCard(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('自訂規則', style: TextStyle(fontWeight: FontWeight.w700)),
          Text('自動排班一定會套用，僅老闆、店長可見。',
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          const SizedBox(height: 4),
          if (_setup!.pairRules.isEmpty)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text('還沒有', style: TextStyle(color: AppColors.muted))),
          for (final r in _setup!.pairRules)
            Row(children: [
              Icon(r.isApart ? Icons.do_not_disturb_alt : Icons.group_outlined,
                  size: 18, color: r.isApart ? AppColors.warn : AppColors.good),
              const SizedBox(width: 8),
              Expanded(child: Text(_pairText(r))),
              IconButton(
                tooltip: '刪掉這條',
                icon: const Icon(Icons.close),
                onPressed: () async {
                  try {
                    await _repo.deleteShiftPairRule(r.id);
                    _load();
                  } catch (e) {
                    if (mounted)
                      showMessage(context, friendlyError(e), error: true);
                  }
                },
              ),
            ]),
          TextButton.icon(
              onPressed: _addPairRule,
              icon: const Icon(Icons.add),
              label: const Text('新增規則')),
        ]),
      );

  Future<void> _addPairRule() async {
    final ps = widget.people.where((p) => p.active).toList();
    if (ps.length < 2) return;
    String? a, b;
    var kind = 'apart';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('新增規則'),
          content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'apart', label: Text('不能同一天')),
                    ButtonSegment(value: 'with', label: Text('要一起上')),
                  ],
                  selected: {kind},
                  onSelectionChanged: (v) => set(() => kind = v.first),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: a,
                  decoration: InputDecoration(
                      labelText: kind == 'apart' ? '這個人' : '這個人上班的日子'),
                  items: [
                    for (final p in ps)
                      DropdownMenuItem(value: p.id, child: Text(p.label))
                  ],
                  onChanged: (v) => set(() {
                    a = v;
                    if (b == a) b = null;
                  }),
                ),
                DropdownButtonFormField<String>(
                  value: b,
                  decoration: InputDecoration(
                      labelText: kind == 'apart' ? '跟這個人不能同一天上班' : '這個人也要上班'),
                  items: [
                    for (final p in ps)
                      if (p.id != a)
                        DropdownMenuItem(value: p.id, child: Text(p.label))
                  ],
                  onChanged: (v) => set(() => b = v),
                ),
                const SizedBox(height: 8),
                Text(
                    kind == 'apart'
                        ? (AppConfig.selfSignup ? '例：阿明跟小安不能同一天上班' : '例：Perry 跟 Eason 不能同一天上班')
                        : '例：新人上班的日子，老手也要上班（反過來不一定）',
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
              ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('新增')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    if (a == null || b == null || a == b) {
      if (mounted) showMessage(context, '請選兩個不同的人', error: true);
      return;
    }
    try {
      await _repo.addShiftPairRule(_store, a!, b!, kind);
      _load();
    } catch (e) {
      if (mounted)
        showMessage(
            context,
            friendlyError(e).contains('duplicate') ||
                    friendlyError(e).contains('重複')
                ? '這條規則已經有了'
                : friendlyError(e),
            error: true);
    }
  }

  Future<void> _editPreferRun() async {
    var v = _setup!.preferRun ?? 5;
    final n = await showDialog<int>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text(AppConfig.selfSignup ? '連班偏好' : '盡量不要連上超過幾天'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            _Stepper(
                value: v,
                min: 1,
                max: 10,
                onChanged: (x) => set(() => v = x),
                suffix: '天'),
            const SizedBox(height: 8),
            Text(AppConfig.selfSignup
                ? '排不開時可超過偏好天數，但不能超過個人上限。未另設上限時最多連上 $defaultMaxConsecutive 天。'
                : '自動排班會盡量照這個排；真的排不開時，還是可以排到每個人的「最多連上幾天」（沒設＝6 天）。',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, 0), child: const Text('不設')),
            TextButton(
                onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(c, v), child: const Text('儲存')),
          ],
        ),
      ),
    );
    if (n == null) return;
    try {
      await _repo.saveShiftPreferRun(_store, n == 0 ? null : n);
      _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 0174 兼職的預設上班時段（依星期）：自動排班時，兼職沒指定班別與上班時間（或指定 V）就排這裡的時段
  Future<void> _editPartWeekdayMarks() async {
    final marks = {...?_setup!.partWeekdayMarks};
    // 下拉選單不能有兩個一樣的選項：用集合去掉重複，已經停用或不在清單上的目前值也留著
    final valid = storeRanges(_store, _options).toSet();
    final choices = <String>{...valid, ...marks.values}.toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('兼職預設時段'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final w in const [7, 1, 2, 3, 4, 5, 6])
                Row(children: [
                  SizedBox(width: 48, child: Text('週${_wdNames[w - 1]}')),
                  Expanded(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value: marks[w] ?? '',
                      items: [
                        const DropdownMenuItem(value: '', child: Text('不設')),
                        for (final m in choices)
                          DropdownMenuItem(
                              value: m,
                              child: Text(valid.contains(m) ? m.replaceFirst('-', '~') : '${m.replaceFirst('-', '~')}（已不在清單，請重選）',
                                  style: valid.contains(m) ? null : TextStyle(color: AppColors.bad))),
                      ],
                      onChanged: (v) => set(() => (v == null || v.isEmpty) ? marks.remove(w) : marks[w] = v),
                    ),
                  ),
                ]),
              const SizedBox(height: 8),
              Text(
                  choices.isEmpty
                      ? '時段清單還沒有時段，先到「班別與上班時間清單」新增。'
                      : '兼職依星期安排時段，個人設定優先。',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('儲存')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await _repo.saveShiftPartWeekdayMarks(_store, marks);
      _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 0150 員工指休規則：同一天最多幾位正職、每人每月最多幾天（每家店自己設；不限＝空白）
  Future<void> _editOffLimits() async {
    int? perDay = _setup!.offPerDay, monthMax = _setup!.offMonthMax;
    var dayVal = perDay ?? shiftOffPerDayDefault, monthVal = monthMax ?? shiftOffMonthMaxDefault;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          Widget row(String label, bool limited, ValueChanged<bool> onLimit, Widget stepper) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(limited ? '有上限' : '不限'),
                    value: limited,
                    onChanged: onLimit,
                  ),
                  if (limited) stepper,
                ],
              );
          return AlertDialog(
            title: const Text('員工指休規則'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                row('同一天最多幾位正職指休', perDay != null, (v) => set(() => perDay = v ? dayVal : null),
                    _Stepper(value: dayVal, min: 1, max: 20, onChanged: (x) => set(() => perDay = dayVal = x), suffix: ' 位')),
                const SizedBox(height: 4),
                row('每人每月最多指休幾天', monthMax != null, (v) => set(() => monthMax = v ? monthVal : null),
                    _Stepper(value: monthVal, min: 1, max: 31, onChanged: (x) => set(() => monthMax = monthVal = x), suffix: ' 天')),
                const SizedBox(height: 8),
                Text('先填先贏；員工超過會被擋，老闆、店長替人填可以超過。',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('儲存')),
            ],
          );
        },
      ),
    );
    if (ok != true) return;
    try {
      await _repo.saveShiftOffLimits(_store, perDay, monthMax);
      _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 照過去兩個月的班表整理每個人的習慣（哪幾天不上、一個月幾天、各星期的班別），店長勾選確認後才存成排班條件
  Future<void> _importHabits() async {
    final m = widget.month;
    List<ShiftMonth> past;
    try {
      past = await Future.wait([
        for (final k in [2, 1])
          _repo.shiftMonth(_store, DateTime(m.year, m.month - k))
      ]);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return;
    }
    if (!mounted) return;
    final rows = <(ShiftPerson, RuleSuggestion)>[];
    for (final p in widget.people.where((x) => x.active)) {
      final full = _planFull(p, _setup);
      final s = suggestRule([
        for (final sm in past)
          (sm.month, sm.marks[p.id] ?? const <int, String>{})
      ], full: full);
      if (s.worked == 0) continue;
      if (full ? s.weekdayMarks.isEmpty : (s.worked < 3)) continue;
      rows.add((p, s));
    }
    if (rows.isEmpty) {
      showMessage(context, '過去兩個月的班表資料不夠，整理不出習慣');
      return;
    }
    String desc(ShiftPerson p, RuleSuggestion s) => [
          if (s.noWeekdays.isNotEmpty)
            '只上${[
              for (var w = 1; w <= 7; w++)
                if (!s.noWeekdays.contains(w)) _wdNames[w - 1]
            ].join('、')}',
          if (s.minShifts != null)
            '一個月 ${s.minShifts == s.maxShifts ? s.minShifts : '${s.minShifts}～${s.maxShifts}'} 天',
          if (s.weekdayMarks.isNotEmpty)
            '班別：${(s.weekdayMarks.keys.toList()..sort()).map((w) => '${_wdNames[w - 1]} ${_markName(s.weekdayMarks[w]!)}').join('、')}',
        ].join('\n');
    final picked = {for (final r in rows) r.$1.id};
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SafeArea(
          child: ConstrainedBox(
            constraints:
                BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.85),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text('照過去兩個月的班表帶入',
                        style: TextStyle(
                            fontSize: AppType.title,
                            fontWeight: FontWeight.w700)),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                        '這只是過去的習慣，不代表那個人下個月真的可以。請看過、把不對的取消勾選；存了以後還可以一個一個改。'
                        '兼職沒上過的星期會設成「固定不排」，天數範圍會設成最少～最多。',
                        style: TextStyle(
                            color: AppColors.muted, fontSize: AppType.small)),
                  ),
                  Flexible(
                    child: ListView(shrinkWrap: true, children: [
                      for (final (p, s) in rows)
                        CheckboxListTile(
                          value: picked.contains(p.id),
                          onChanged: (v) => set(() => v == true
                              ? picked.add(p.id)
                              : picked.remove(p.id)),
                          title: Text(
                              '${p.label}（${p.isFull ? '正職' : '兼職'}・過去兩個月上 ${s.worked} 天）'),
                          subtitle: Text(desc(p, s),
                              style: const TextStyle(fontSize: AppType.small)),
                        ),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: FilledButton(
                        onPressed: picked.isEmpty
                            ? null
                            : () => Navigator.pop(c, true),
                        child: Text('存成排班條件（${picked.length} 人）')),
                  ),
                ]),
          ),
        ),
      ),
    );
    if (ok != true) return;
    try {
      for (final (p, s) in rows) {
        if (!picked.contains(p.id)) continue;
        final old = _setup!.rules[p.id] ?? ShiftRule(personId: p.id);
        final full = _planFull(p, _setup);
        await _repo.saveShiftRule(
            _store,
            ShiftRule(
              personId: p.id,
              planAsPart: old.planAsPart,
              markCantWork: old.markCantWork,
              monthOff: old.monthOff,
              minShifts: full ? old.minShifts : s.minShifts,
              maxShifts: full ? old.maxShifts : s.maxShifts,
              maxConsecutive: old.maxConsecutive,
              noWeekdays: full ? old.noWeekdays : s.noWeekdays,
              marks: old.marks,
              weekdayMarks:
                  s.weekdayMarks.isEmpty ? old.weekdayMarks : s.weekdayMarks,
              note: old.note,
            ));
      }
      if (mounted) showMessage(context, '已經存成排班條件，可以再一個一個調整');
      _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      _load();
    }
  }

  /// 照班別設人數：一天一列（L 2・D 2・正職至少 2），點了用下面的窗改
  Widget _markStaffCard(List<ShiftMarkOption> codes) {
    final names = [for (final c in codes) c.mark];
    // 班別的中文名稱（ops 0196；這張卡只在公版）
    final lab = {for (final c in codes) c.mark: c.label ?? c.mark};
    final unsaved = [for (var w = 1; w <= 7; w++) if (_staff[w]?.marks == null) w].isNotEmpty;
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('每天需要幾個人（照班別）', style: TextStyle(fontWeight: FontWeight.w700)),
        // 班別代碼是幾點到幾點（新店家看不懂代號；試用報告 2026-12-02）
        if (codes.any((c) => c.timeRange != null))
          Text(
            [for (final c in codes) if (c.timeRange != null) '${lab[c.mark]} ${_displayTime(c.span!)}'].join('・'),
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small),
          ),
        if (unsaved)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('還沒照班別存過：先把每天的人數分給${names.take(2).map((m) => lab[m]).join('、')}，改好按儲存。',
                style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          ),
        const SizedBox(height: 6),
        for (var w = 1; w <= 7; w++)
          () {
            if (_closedWd.contains(w)) return _closedRow(w);
            final m = _markNeedOf(_staff[w], names);
            final total = m.values.fold(0, (a, b) => a + b);
            final parts = [for (final e in m.entries) if (e.value > 0) '${lab[e.key]} ${e.value}'];
            return InkWell(
              onTap: () => _editMarkDay(w, codes),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(children: [
                  SizedBox(width: 44, child: Text(_wdName(w))),
                  Expanded(child: Text(total == 0 ? '不用排人' : '${parts.join('・')}（共 $total 人）')),
                  if (total > 0)
                    Text('正職至少 ${(_staff[w]?.minFull ?? 0).clamp(0, total)}',
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                  Icon(Icons.chevron_right, color: AppColors.muted),
                ]),
              ),
            );
          }(),
        if (_staffDirty || _onboarding) _staffAction(unsaved: unsaved),
      ]),
    );
  }

  /// 每週公休（公版「營業時間與公休」）：這天不排人，人數不能在這裡改（第一輪實測 7：週一公休還列要幾個人）
  Set<int> get _closedWd => AppConfig.selfSignup ? {...?_hours?.closed} : const {};

  Widget _closedRow(int w) => ConstrainedBox(
        key: Key('staff-closed-$w'),
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(children: [
          SizedBox(width: 44, child: Text(_wdName(w), style: TextStyle(color: AppColors.muted))),
          Expanded(
              child: Text('公休，不排人（在「營業時間與公休」改）',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
        ]),
      );

  Future<void> _editMarkDay(int w, List<ShiftMarkOption> codes) async {
    final m = _markNeedOf(_staff[w], [for (final c in codes) c.mark]);
    var full = _staff[w]?.minFull ?? 0;
    final also = <int>{};
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final total = m.values.fold(0, (a, b) => a + b);
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('${_wdName(w)}要幾個人', style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
              const SizedBox(height: 8),
              for (final o in codes)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(o.label ?? o.mark, style: const TextStyle(fontWeight: FontWeight.w600)),
                        if (o.timeRange != null)
                          Text(AppConfig.selfSignup ? _displayTime(o.span!) : shiftSpanText(o.span),
                              style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                      ]),
                    ),
                    _Stepper(value: m[o.mark] ?? 0, min: 0, max: 50, suffix: ' 人', onChanged: (x) => set(() => m[o.mark] = x)),
                  ]),
                ),
              const Divider(),
              Row(children: [
                const Expanded(child: Text('正職至少')),
                _Stepper(value: full.clamp(0, total), min: 0, max: total, suffix: ' 人', onChanged: (x) => set(() => full = x)),
              ]),
              Text('共 $total 人', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 12),
              Text('也改成一樣', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              Wrap(spacing: 6, children: [
                for (var o = 1; o <= 7; o++)
                  if (o != w)
                    FilterChip(
                      label: Text(_wdNames[o - 1]),
                      selected: also.contains(o),
                      onSelected: (v) => set(() => v ? also.add(o) : also.remove(o)),
                    ),
              ]),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                child: const Text('好'),
              ),
            ]),
          ),
        );
      }),
    );
    if (ok != true || !mounted) return;
    final total = m.values.fold(0, (a, b) => a + b);
    setState(() {
      for (final x in {w, ...also}) {
        _staff[x] = StaffingNeed.byMarks({...m}, full.clamp(0, total));
        _staffEdited.add(x);
      }
    });
  }

  /// 公版：班別寫中文名稱（ops 0196；兩家店沒有名稱，照舊寫代碼）
  String _markName(String m) => storeCodeLabels(_options)[m] ?? m;

  String _ruleSummary(ShiftPerson p) {
    final r = _setup!.rules[p.id];
    if (r == null || r.isEmpty) return '沒設（照預設排）';
    return [
      if (p.isFull && r.planAsPart) '像兼職那樣排',
      if (p.isFull && !r.planAsPart && r.monthOff != null)
        '每月休 ${_n(r.monthOff!)} 天',
      if (r.minShifts != null || r.maxShifts != null)
        '上 ${r.minShifts ?? 0}～${r.maxShifts ?? '不限'} 天',
      if (r.maxConsecutive != null) '最多連上 ${r.maxConsecutive} 天',
      if (r.noWeekdays.isNotEmpty)
        '不排${(r.noWeekdays.toList()..sort()).map(_wdName).join('、')}',
      if (r.marks.isNotEmpty) '排 ${r.marks.map(_markName).join('、')}',
      if (r.weekdayMarks.isNotEmpty)
        '依星期：${(r.weekdayMarks.keys.toList()..sort()).map((w) => '${_wdNames[w - 1]} ${_markName(r.weekdayMarks[w]!)}').join('、')}',
      if (r.note != null && r.note!.isNotEmpty) r.note!,
    ].join('・');
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_staffDirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) Navigator.of(context).pop();
      },
      child: _scaffold(context),
    );
  }

  Widget _scaffold(BuildContext context) {
    return Scaffold(
      // 用講的改排班設定（ops 0154）收進標題列的 AI 助理（老闆 2026-12-08「AI 助理只留一個入口」）
      appBar: AppBar(title: settingsTitle('排班條件')),
      body: _error != null
          ? ErrorView(message: friendlyError(_error!), onRetry: _load)
          : _setup == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                  children: [
                      if (_hours != null) ...[
                        _HoursCard(
                          hours: _hours!,
                          onTap: () async {
                            final r = await Navigator.of(context).push<StoreHours>(MaterialPageRoute(
                                builder: (_) => StoreHoursScreen(membership: widget.membership, hours: _hours!)));
                            if (r != null && mounted) setState(() => _hours = r);
                          },
                        ),
                        const SizedBox(height: 10),
                      ],
                      // ops 0152：全新的店（還沒有人力、也沒有班別）可以一鍵帶入業態範本；只有公版、只有老闆
                      if (showApplyTemplate(
                          isOwner: widget.membership.role == Role.owner,
                          staffingEmpty: _setup!.staffing.isEmpty,
                          optionsEmpty: _options?.items.isEmpty ?? true)) ...[
                        _ApplyTemplateCard(onTap: _applyTemplate),
                        const SizedBox(height: 10),
                      ],
                      if (_markCodes.isNotEmpty)
                        _markStaffCard(_markCodes)
                      else
                      SectionCard(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('每天需要幾個人',
                                  style:
                                      TextStyle(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 6),
                              if (AppConfig.selfSignup)
                                Row(children: [
                                  const SizedBox(width: 44),
                                  for (final label in ['總人數', '正職至少'])
                                    Expanded(child: Text(label, textAlign: TextAlign.center,
                                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
                                ]),
                              for (var w = 1; w <= 7; w++)
                                if (_closedWd.contains(w))
                                  _closedRow(w)
                                else
                                Row(children: [
                                  SizedBox(width: 44, child: Text(_wdName(w))),
                                  Expanded(
                                    child: _Stepper(
                                        column: AppConfig.selfSignup ? '${_wdName(w)}總人數' : null,
                                        value: _staff[w]!.need,
                                        min: 0,
                                        max: 50,
                                        suffix: '人',
                                        onChanged: (x) => setState(() {
                                              _staff[w] = StaffingNeed(
                                                  x,
                                                  _staff[w]!
                                                      .minFull
                                                      .clamp(0, x));
                                              _staffEdited.add(w);
                                            })),
                                  ),
                                  Expanded(
                                    child: _Stepper(
                                        column: AppConfig.selfSignup ? '${_wdName(w)}正職至少' : null,
                                        value: _staff[w]!.minFull,
                                        min: 0,
                                        max: _staff[w]!.need,
                                        prefix: '正職至少 ',
                                        onChanged: (x) => setState(() {
                                              _staff[w] = StaffingNeed(
                                                  _staff[w]!.need, x);
                                              _staffEdited.add(w);
                                            })),
                                  ),
                                ]),
                              if (_staffDirty || _onboarding) _staffAction(),
                            ]),
                      ),
                      const SizedBox(height: 10),
                      SectionCard(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${widget.month.month} 月特別日子（要多一點或少一點人）',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700)),
                              const SizedBox(height: 6),
                              if (_setup!.specialDays.isEmpty)
                                Text('沒有',
                                    style: TextStyle(color: AppColors.muted)),
                              for (final e
                                  in (_setup!.specialDays.entries.toList()
                                    ..sort((a, b) => a.key.compareTo(b.key))))
                                Row(children: [
                                  Expanded(
                                    child: Text(
                                        '${widget.month.month}/${e.key}（${_wdNames[DateTime(widget.month.year, widget.month.month, e.key).weekday - 1]}）要 ${e.value} 人'),
                                  ),
                                  IconButton(
                                    tooltip: '取消',
                                    icon: const Icon(Icons.close),
                                    onPressed: () async {
                                      try {
                                        await _repo.setShiftStaffingDay(
                                            _store,
                                            DateTime(widget.month.year,
                                                widget.month.month, e.key),
                                            null);
                                        _load();
                                      } catch (err) {
                                        if (mounted)
                                          showMessage(
                                              context, friendlyError(err),
                                              error: true);
                                      }
                                    },
                                  ),
                                ]),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                    onPressed: _addSpecial,
                                    icon: const Icon(Icons.add),
                                    label: const Text('加一天')),
                              ),
                            ]),
                      ),
                      const SizedBox(height: 10),
                      SectionCard(
                        child: InkWell(
                          onTap: _editDeadline,
                          child: Row(children: [
                            const Expanded(
                                child: Text('員工填寫截止日',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w700))),
                            Text('每月 ${_setup!.deadline} 號前填好下個月'),
                            const Icon(Icons.chevron_right),
                          ]),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SectionCard(
                        child: InkWell(
                          onTap: _editPreferRun,
                          child: AppConfig.selfSignup
                              ? Row(children: [
                                  Expanded(
                                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      Text(_setup!.preferRun == null
                                          ? '預設最多連上 $defaultMaxConsecutive 天'
                                          : '優先安排連上 ${_setup!.preferRun} 天以內',
                                          style: const TextStyle(fontWeight: FontWeight.w700)),
                                      Text(_setup!.preferRun == null
                                          ? '個人上限優先，點此設定連班偏好。'
                                          : '預設最多連上 $defaultMaxConsecutive 天，個人上限優先。',
                                          style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                                    ]),
                                  ),
                                  const Icon(Icons.chevron_right),
                                ])
                              : Row(children: [
                            const Expanded(
                                child: Text('盡量不要連上超過',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w700))),
                            Text(_setup!.preferRun == null
                                ? '沒設（只看每個人的最多連上）'
                                : '${_setup!.preferRun} 天'),
                            const Icon(Icons.chevron_right),
                          ]),
                        ),
                      ),
                      // ops 0174：只有看天數的店（沒開班別代碼，例隱城）；資料庫還沒有這個設定時不顯示
                      if (_setup!.partWeekdayMarks != null && !StoreFeatures.ofStore(_store).shiftCodes) ...[
                        const SizedBox(height: 10),
                        SectionCard(
                          child: InkWell(
                            onTap: _editPartWeekdayMarks,
                            child: AppConfig.selfSignup
                                ? Row(children: [
                                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      const Text('兼職預設時段', style: TextStyle(fontWeight: FontWeight.w700)),
                                      Text(partWeekdaySummary(_setup!.partWeekdayMarks!.map(
                                              (day, range) => MapEntry(day, _displayTime(range)))).replaceAll('・', '\n'),
                                          style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                                      if (_setup!.partWeekdayMarks!.values.any((m) => !storeRanges(_store, _options).contains(m)))
                                        Text('有時段已不在清單，請重選', style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
                                    ])),
                                    const Icon(Icons.chevron_right),
                                  ])
                                : Row(children: [
                              const Expanded(
                                  child: Text('兼職預設時段',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700))),
                              Flexible(
                                child: Text(
                                    partWeekdaySummary(_setup!.partWeekdayMarks!) +
                                        (_setup!.partWeekdayMarks!.values.any((m) => !storeRanges(_store, _options).contains(m))
                                            ? '\n有時段已不在清單，自動排班不會用，請重選'
                                            : ''),
                                    textAlign: TextAlign.end),
                              ),
                              const Icon(Icons.chevron_right),
                            ]),
                          ),
                        ),
                      ],
                      // ops 0150：指休規則的設定入口只在公版出現（隱城／小城外這一份畫面不變）
                      if (offLimitsSettingVisible) ...[
                        const SizedBox(height: 10),
                        SectionCard(
                          child: InkWell(
                            onTap: _editOffLimits,
                          child: Row(children: [
                            const Expanded(
                                child: Text('員工指休規則',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w700))),
                            Flexible(
                              child: Text(
                                  '${_setup!.offPerDay == null ? '每天不限' : '同一天 ${_setup!.offPerDay} 位'}・${_setup!.offMonthMax == null ? '每月不限' : '每月 ${_setup!.offMonthMax} 天'}',
                                  textAlign: TextAlign.end),
                            ),
                            const Icon(Icons.chevron_right),
                          ]),
                        ),
                      ),
                      ],
                      const SizedBox(height: 10),
                      _pairRulesCard(),
                      const SizedBox(height: 10),
                      SectionCard(
                        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('每個人的條件',
                                  style:
                                      TextStyle(fontWeight: FontWeight.w700)),
                              Text(
                                  AppConfig.selfSignup
                                      ? '正職依應休排班，兼職未填可上日仍可能排班。'
                                      : '沒設的照預設：正職照該月「應休」天數排休，最多連上 6 天；兼職當作每天都可以、大家平均分',
                                  style: TextStyle(
                                      color: AppColors.muted,
                                      fontSize: AppType.small)),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                    onPressed: _importHabits,
                                    icon: const Icon(Icons.history),
                                    label: const Text('照過去兩個月的班表帶入')),
                              ),
                              for (final p
                                  in widget.people.where((x) => x.active))
                                Material(type: MaterialType.transparency, child: ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                      '${p.label}（${p.isFull ? '正職' : '兼職'}）'),
                                  subtitle: Text(_ruleSummary(p),
                                      style: const TextStyle(
                                          fontSize: AppType.small)),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: () => _editRule(p),
                                )),
                            ]),
                      ),
                    ]),
    );
  }
}


String _n(double v) =>
    v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

class _Stepper extends StatelessWidget {
  const _Stepper(
      {required this.value,
      required this.min,
      required this.max,
      required this.onChanged,
      this.prefix = '',
      this.column,
      this.suffix = ''});
  final String? column;
  final int value, min, max;
  final ValueChanged<int> onChanged;
  final String prefix, suffix;
  @override
  Widget build(BuildContext context) {
    // 公版每日人數改用欄標題，窄螢幕也保留兩個操作區的高度。
    if (column != null) {
      return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Flexible(child: IconButton(
            tooltip: '減少$column', onPressed: value > min ? () => onChanged(value - 1) : null,
            icon: const Icon(Icons.remove_circle_outline))),
        Text('$value', semanticsLabel: '$column $value 人', style: const TextStyle(fontSize: AppType.small)),
        Flexible(child: IconButton(
            tooltip: '增加$column', onPressed: value < max ? () => onChanged(value + 1) : null,
            icon: const Icon(Icons.add_circle_outline))),
      ]);
    }
    return Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
            tooltip: '減少', // 不縮小：按鈕至少 48 點才好按（2026-11-12）
            onPressed: value > min ? () => onChanged(value - 1) : null,
            icon: const Icon(Icons.remove_circle_outline)),
        Text('$prefix$value$suffix',
            style: const TextStyle(fontSize: AppType.small)),
        IconButton(
            tooltip: '增加',
            onPressed: value < max ? () => onChanged(value + 1) : null,
            icon: const Icon(Icons.add_circle_outline)),
      ]);
  }
}

/// 一個人的排班條件
class _RuleEditor extends StatefulWidget {
  const _RuleEditor(
      {required this.person,
      required this.rule,
      required this.storeId,
      required this.repo,
      this.options});
  final ShiftOptions? options;
  final ShiftPerson person;
  final ShiftRule rule;
  final String storeId;
  final Repository repo;
  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  late final _off = TextEditingController(
      text: widget.rule.monthOff == null ? '' : _n(widget.rule.monthOff!));
  late final _min =
      TextEditingController(text: widget.rule.minShifts?.toString() ?? '');
  late final _max =
      TextEditingController(text: widget.rule.maxShifts?.toString() ?? '');
  late final _consec =
      TextEditingController(text: widget.rule.maxConsecutive?.toString() ?? '');
  late final _note = TextEditingController(text: widget.rule.note ?? '');
  late final Set<int> _noWd = {...widget.rule.noWeekdays};
  late final List<String> _marks = [...widget.rule.marks];
  late bool _asPart = widget.rule.planAsPart;
  late bool _markCant = widget.rule.markCantWork;
  late final Map<int, String> _wdMarks = {...widget.rule.weekdayMarks};
  bool _busy = false;

  /// 公版：班別寫中文名稱（ops 0196；兩家店沒有名稱，照舊寫代碼）
  late final Map<String, String> _labels = storeCodeLabels(widget.options);

  /// 沒選班別時排哪些：公版是每個班別都能排，不一個一個列
  String _noMarksText(List<String> marks) => marks.isEmpty
      ? '（沒有可用的班別，請到「班別與上班時間」恢復或新增）'
      : AppConfig.selfSignup && marks.length > 1
          ? '每個班別都可以排'
          : marks.map(_markName).join('、');
  String _markName(String m) => _labels[m] ?? m;

  List<String> get _choices {
    final work = _storeMarks(widget.storeId, widget.options)
        .where((m) => !ShiftMonth.isAway(m))
        .toList();
    final ranges = storeRanges(widget.storeId, widget.options);
    // 用集合去掉重複（好幾個星期用同一個、已經不在清單上的班別時，下拉選單不能有兩個一樣的選項；Codex P2）
    return <String>{...work, ...ranges, ..._marks, ..._wdMarks.values}.toList();
  }

  Future<void> _save() async {
    // 打錯的字不能當成「沒填」存檔（2026-11-16 健檢 C1）
    final bad = [
      if (widget.person.isFull && !_asPart && !parseDayNumber(_off.text).ok)
        '每月休幾天',
      if (!parseDayNumber(_min.text, integer: true).ok) '每月最少上幾天',
      if (!parseDayNumber(_max.text, integer: true).ok) '每月最多上幾天',
      if (!parseDayNumber(_consec.text, integer: true).ok) '最多連上幾天',
    ];
    if (bad.isNotEmpty) {
      showMessage(context, '「${bad.join('、')}」請只填數字（整數）', error: true);
      return;
    }
    int? i(TextEditingController c) =>
        parseDayNumber(c.text, integer: true).value?.toInt();
    final r = ShiftRule(
      personId: widget.person.id,
      monthOff: widget.person.isFull
          ? parseDayNumber(_off.text).value
          : null,
      planAsPart: widget.person.isFull && _asPart,
      markCantWork: widget.person.isFull && _markCant,
      minShifts: i(_min),
      maxShifts: i(_max),
      maxConsecutive: i(_consec),
      noWeekdays: _noWd,
      marks: _marks,
      weekdayMarks: {
        for (final e in _wdMarks.entries)
          if (!_noWd.contains(e.key)) e.key: e.value
      },
      note: _note.text.trim(),
    );
    if (r.minShifts != null &&
        r.maxShifts != null &&
        r.minShifts! > r.maxShifts!) {
      showMessage(context, '最少天數不能比最多天數多', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.repo.saveShiftRule(widget.storeId, r);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.person;
    const numKb = TextInputType.numberWithOptions(decimal: true);
    return Scaffold(
      appBar: AppBar(title: Text('${p.label} 的排班條件')),
      body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
          children: [
            if (p.isFull)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('不照每月休幾天排（像兼職那樣排）'),
                subtitle: const Text(
                    '他還是正職。打開後自動排班不看「這個月休幾天」，照最少／最多上幾天和他填的「可以上」排，沒上班的日子留空白',
                    style: TextStyle(fontSize: AppType.small)),
                value: _asPart,
                onChanged: (v) => setState(() => _asPart = v),
              ),
            // 0186：正職也在班表標出填了「不能上」的日子（只在有開這個功能的店）
            if (p.isFull && StoreFeatures.ofStore(widget.storeId).showPartUnavailable)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('班表標出不能上的日子'),
                subtitle: const Text('填了「不能上」的那天，班表格子右上角標一個紅點（兼職一律會標）',
                    style: TextStyle(fontSize: AppType.small)),
                value: _markCant,
                onChanged: (v) => setState(() => _markCant = v),
              ),
            if (p.isFull && !_asPart)
              TextField(
                  controller: _off,
                  keyboardType: numKb,
                  decoration: const InputDecoration(
                      labelText: '每月休幾天', helperText: '那個月班表下方有填「應休」就用應休')),
            Row(children: [
              Expanded(
                  child: TextField(
                      controller: _min,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '每月最少上幾天'))),
              const SizedBox(width: 12),
              Expanded(
                  child: TextField(
                      controller: _max,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '每月最多上幾天'))),
            ]),
            TextField(
                controller: _consec,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    labelText: '最多連上幾天', helperText: '沒填＝6 天')),
            const SizedBox(height: 16),
            const Text('固定不排', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (var w = 1; w <= 7; w++)
                SelectChip(
                  label: Text(_wdName(w)),
                  selected: _noWd.contains(w),
                  onSelected: (v) =>
                      setState(() => v ? _noWd.add(w) : _noWd.remove(w)),
                ),
            ]),
            const SizedBox(height: 16),
            Text('上班排哪些班別與上班時間（照點的順序，第一個優先）',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(
                '沒選＝${_noMarksText(_defaultMarks(widget.storeId, p.isFull && !_asPart, widget.options))}（有上個月的班就照上個月最常排的）',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final m in _choices)
                SelectChip(
                  label: Text(
                      _marks.contains(m) ? '${_marks.indexOf(m) + 1}. ${_markName(m)}' : _markName(m)),
                  selected: _marks.contains(m),
                  onSelected: (v) => setState(() {
                    if (v) {
                      if (_marks.length < 6) _marks.add(m);
                    } else {
                      _marks.remove(m);
                    }
                  }),
                ),
            ]),
            if (_choices.length > 1) ...[
              const SizedBox(height: 16),
              const Text('依星期排不同的班別與上班時間',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              Text('未設定的星期沿用第一個班別。',
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 6),
              for (var w = 1; w <= 7; w++)
                if (!_noWd.contains(w))
                  Row(children: [
                    SizedBox(width: 48, child: Text(_wdName(w))),
                    Expanded(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: _wdMarks[w] ?? '',
                        items: [
                          const DropdownMenuItem(
                              value: '', child: Text('照上面的第一個')),
                          for (final m in _choices)
                            DropdownMenuItem(value: m, child: Text(_markName(m))),
                        ],
                        onChanged: (v) => setState(() =>
                            (v == null || v.isEmpty)
                                ? _wdMarks.remove(w)
                                : _wdMarks[w] = v),
                      ),
                    ),
                  ]),
            ],
            const SizedBox(height: 12),
            TextField(
                controller: _note,
                maxLength: 200,
                decoration:
                    const InputDecoration(labelText: '備註（自己看的，例如：只能上晚班）')),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('儲存'),
            ),
          ]),
    );
  }
}

// =====================================================================
// 班別與上班時間清單（0075，老闆 2026-10-28：兩家店都可以新增、刪除）
// =====================================================================
class ShiftMarkOptionsScreen extends StatefulWidget {
  const ShiftMarkOptionsScreen(
      {super.key, required this.membership, required this.markBg, this.confirmSetup = false});
  final bool confirmSetup;
  final Membership membership;
  final MarkBg markBg;
  @override
  State<ShiftMarkOptionsScreen> createState() => _ShiftMarkOptionsScreenState();
}

class _ShiftMarkOptionsScreenState extends State<ShiftMarkOptionsScreen> {
  ShiftOptions? _o;
  Object? _error;
  bool _started = false;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  String get _storeName => widget.membership.storeName;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final sm = await _repo.shiftMonth(_store, DateTime.now());
      if (!mounted) return;
      setState(() {
        _o = sm.options;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  static final _rangeRe =
      RegExp(r'^([01]\d|2[0-3]):[0-5]\d-([01]\d|2[0-3]):[0-5]\d$');
  static final _codeRe = RegExp(r'^[A-Z][A-Z0-9]{0,3}[+-]?$');
  String _norm(String v) => v
      .trim()
      .replaceAll('：', ':')
      .replaceAll(RegExp(r'\s'), '')
      .replaceAll(RegExp('[~～－—–]'), '-');

  Future<void> _edit({required bool code, ShiftMarkOption? cur}) async {
    final m = TextEditingController(text: cur?.mark ?? '');
    final t = ShiftTimeInput(ShiftSpan.parse(cur?.span)); // 起訖、兩頭班、中間休息（ops 0367）
    final lb = TextEditingController(text: cur?.label ?? ''); // ops 0196：中文名稱（只在公版）
    String? errM, errT, errL;
    final init = '${m.text}|${t.state}|${lb.text}';
    final saved = await showDialog<ShiftMarkOption>(
      context: context,
      builder: (c) => StatefulBuilder(
        // 打了字按取消、點外面：先問要不要放棄（實測 1210 #15）
        builder: (c, set) => UnsavedGuard(
          dirty: () => '${m.text}|${t.state}|${lb.text}' != init,
          child: AlertDialog(
          title: Text(cur == null
              ? (code ? '新增班別' : '新增時段')
              : (code ? '修改班別' : '修改時段')),
          scrollable: true,
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            if (code)
              TextField(
                controller: m,
                autofocus: cur == null,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                    labelText: '班別代碼',
                    hintText: AppConfig.selfSignup ? '例：AM、PM、D' : '例：B、BH、RBK',
                    // 第三輪實測 #7：老闆不知道為什麼要取代碼；實測 1210 #21：新增時不填會自動取一個
                    helperText: cur == null
                        ? '班表格子裡顯示的縮寫；不填會照上班時間自動取（例：N、N2）'
                        : (AppConfig.selfSignup ? '班表格子裡顯示的縮寫，大寫英文開頭、最多 4 碼' : null),
                    helperMaxLines: 2,
                    errorText: errM),
              ),
            if (code) ...[
              const SizedBox(height: 10),
              ShiftTimeFields(input: t),
            ] else
              TextField(
                controller: m,
                onChanged: (_) => set(() => errT = null),
                autofocus: cur == null,
                decoration: InputDecoration(
                    labelText: '時段',
                    hintText: '例：18:00-00:30（過午夜照寫）',
                    errorText: errT,
                    helperText: manualShiftRange(m.text)?.preview,
                    helperMaxLines: 2,
                    // 跟別的地方一樣用 24 小時的選時間（實測 1210 #19）；也可以直接打
                    suffixIcon: IconButton(
                      key: const Key('mark-pick-time'),
                      tooltip: '選時間',
                      icon: const Icon(Icons.schedule),
                      onPressed: () async {
                        final x = await pickShiftTime(c, m.text);
                        if (x == null) return;
                        set(() {
                          m.text = x;
                          errT = null;
                        });
                      },
                    )),
              ),
            if (code && AppConfig.selfSignup) ...[
              const SizedBox(height: 10),
              TextField(
                controller: lb,
                maxLength: 8,
                decoration: InputDecoration(
                    labelText: '名稱（選填）',
                    hintText: '例：午班、晚班',
                    helperText: '班表上顯示名稱；代碼照樣用在排班和照片辨識',
                    helperMaxLines: 2,
                    errorText: errL),
              ),
            ],
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.maybePop(c), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                final span = code ? t.read() : null, tr = span?.range;
                // 新增班別沒填代碼：照上班時間自動取一個，不撞已有的（實測 1210 #21）
                final typed = m.text.trim().toUpperCase();
                final mk = code
                    ? (typed.isEmpty && cur == null
                        ? autoShiftCode([for (final x in _o?.items ?? const <ShiftMarkOption>[]) x.mark], tr ?? '')
                        : typed)
                    : _norm(m.text);
                errM = null;
                errT = null;
                errL = null;
                final label = lb.text.trim();
                if (label.length > 8) errL = '名稱最多 8 個字';
                if (code && (!_codeRe.hasMatch(mk) || mk == 'V' || mk == 'O'))
                  errM = '大寫英文開頭、最多 4 碼（可加 + 或 -），不能用 V、O';
                if (!code && !_rangeRe.hasMatch(mk)) errT = '格式：開始-結束，例 18:00-00:30';
                if (errM != null || errT != null || errL != null || (code && span == null)) {
                  set(() {});
                  return;
                }
                if (!await confirmDayRange(c, span?.code ?? mk) || !c.mounted) return;
                Navigator.pop(
                    c,
                    ShiftMarkOption(
                        id: cur?.id ?? '',
                        kind: code ? 'code' : 'range',
                        mark: mk,
                        timeRange: tr,
                        breakMinutes: span?.rest ?? 0,
                        breakStart: span?.restStart,
                        label: code && label.isNotEmpty ? label : null,
                        sortOrder: cur?.sortOrder ??
                            ((_o?.items.length ?? 0) + 1) * 10));
              },
              child: const Text('儲存'),
            ),
          ],
        ),
        ),
      ),
    );
    if (saved == null) return;
    try {
      await _repo.saveShiftMarkOption(_store, saved);
      _load();
    } catch (e) {
      if (mounted) {
        final msg = friendlyError(e);
        showMessage(
            context,
            msg.contains('duplicate') || msg.contains('23505')
                ? '已經有一樣的了'
                : msg,
            error: true);
      }
    }
  }

  Future<void> _delete(ShiftMarkOption x) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('刪掉「${x.mark}」？'),
        content: const Text('只是選單不再出現；已經排進班表的格子不會變。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true), child: const Text('刪除')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.deleteShiftMarkOption(x.id);
      _load();
    } catch (e) {
      if (!mounted) return;
      // 排過的班別不能刪（0113：過去的時數會跟著變）→ 改成停用
      if (x.isCode && '$e'.contains('SHIFT_CODE_USED')) {
        final hide = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text('「${x.mark}」已經排進班表'),
            content: const Text('排過的班別不能刪，不然過去的時數會跟著變。\n\n改成「停用」：點格子時不會再出現，已經排好的格子跟時數照舊，之後也可以恢復。'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('停用')),
            ],
          ),
        );
        if (hide == true) await _setHidden(x, true);
        return;
      }
      showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _setHidden(ShiftMarkOption x, bool hidden) async {
    try {
      await _repo.setShiftMarkOptionHidden(x.id, hidden);
      if (mounted) showMessage(context, hidden ? '「${x.mark}」停用了' : '「${x.mark}」恢復了');
      _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  bool _named(ShiftMarkOption x) => AppConfig.selfSignup && x.isCode && x.label != null;
  String _hours(ShiftMarkOption x) => shiftDuration(ShiftSpan.parse(x.isCode ? x.span : x.mark)?.minutes ?? 0);

  Widget _section(String title, String hint, List<ShiftMarkOption> items,
          {required bool code}) =>
      SectionCard(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(hint,
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          const SizedBox(height: 4),
          if (items.isEmpty)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text('還沒有', style: TextStyle(color: AppColors.muted))),
          for (final x in items)
            Material(type: MaterialType.transparency, child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                constraints: const BoxConstraints(minWidth: 48),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                decoration: BoxDecoration(
                    color: widget.markBg(x.mark),
                    borderRadius: BorderRadius.circular(AppRadius.sm)),
                child: Text(code ? x.mark : '時段',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              // 公版：有中文名稱的寫名稱（ops 0196），幾點到幾點放下一行（兩頭班的時間長，擠在一起會從中間斷開）
              title: Text(_named(x) ? '${x.label}・${_hours(x)}' : _displayTime(code ? x.span ?? '' : x.mark),
                  style: TextStyle(color: x.hidden ? AppColors.muted : null)),
              subtitle: Text(
                  '${x.hidden ? '已停用・' : ''}${_named(x) ? _displayTime(x.span ?? '') : _hours(x)}',
                  style: const TextStyle(fontSize: AppType.small)),
              onTap: x.hidden ? null : () => _edit(code: code, cur: x),
              trailing: x.hidden
                  ? TextButton(
                      onPressed: () => _setHidden(x, false),
                      child: const Text('恢復'))
                  : IconButton(
                      tooltip: '刪除',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _delete(x)),
            )),
          TextButton.icon(
              onPressed: () => _edit(code: code),
              icon: const Icon(Icons.add),
              label: Text(code ? '新增班別' : '新增時段')),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final o = _o;
    return Scaffold(
      appBar: AppBar(title: settingsTitle('班別與上班時間')),
      bottomNavigationBar: AppConfig.selfSignup && widget.confirmSetup && widget.membership.isManager &&
              _error == null && o != null
          ? SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(
                key: const Key('confirm-shift-options'),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('確認班別'),
              ),
            )
          : null,
      body: _error != null
          ? ErrorView(message: friendlyError(_error!), onRetry: _load)
          : o == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                      children: [
                          // 公版寫短一點（操作驗收 2026-12-22：「示範酒吧 的清單」、一句塞五件事）
                          Text(AppConfig.selfSignup
                                  ? '點一項可以修改。已經排進班表的不能改時段、不能刪，可以停用。'
                                  : '$_storeName 的清單，只影響這家店。點一項可以修改；已經排進班表的班別不能改時段、不能刪（過去的時數會跟著變），可以停用。',
                              style: TextStyle(
                                  color: AppColors.muted,
                                  fontSize: AppType.small)),
                          const SizedBox(height: 10),
                          // 不用班別代碼的店（班表上寫 V、O）：V、O 幾點到幾點也在這一頁設（老闆 2026-12-12「班別和上班時間合成一頁」）
                          if (!StoreFeatures.ofStore(_store).shiftCodes) ...[
                            SectionCard(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                // 公版的班表沒有 O，標題、按鈕不寫（操作驗收 2026-12-22）
                                const Text(AppConfig.selfSignup ? '「上班」是幾點到幾點' : '上班（V）、O 幾點到幾點',
                                    style: TextStyle(fontWeight: FontWeight.w600)),
                                const SizedBox(height: 4),
                                Text('打卡比對遲到早退、薪資算時數都照這個。平常一組，週五六可以另外設。',
                                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
                                const SizedBox(height: 8),
                                OutlinedButton.icon(
                                  key: const Key('marks-vo-times'),
                                  onPressed: () => editShiftMarkTimes(context, _store),
                                  icon: const Icon(Icons.schedule, size: 18),
                                  label: const Text(AppConfig.selfSignup ? '設定上班時間' : '設定 V、O 的時間'),
                                ),
                              ]),
                            ),
                            const SizedBox(height: 10),
                          ],
                          _section(
                              '班別',
                              AppConfig.selfSignup
                                  ? '排班時點格子可以選的班，例如早班 09:00～17:00'
                                  : '點格子排班時可以選的班別代碼（例 A＝09:00-17:00）${StoreFeatures.ofStore(_store).shiftCodes ? '；時數照時段算' : ''}',
                              o.allCodes,
                              code: true),
                          const SizedBox(height: 10),
                          _section(
                              '兼職時段',
                              '兼職排班時可以選的時段',
                              [
                                for (final x in o.items)
                                  if (!x.isCode) x
                              ],
                              code: false),
                        ]),
    );
  }
}

/// 排班條件頁最上面：全新的店一鍵帶入業態範本（ops 0152，只有公版）
class _ApplyTemplateCard extends StatelessWidget {
  const _ApplyTemplateCard({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return SectionCard(
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Row(children: [
            Icon(Icons.auto_awesome_outlined, color: AppColors.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('還沒設排班？先套用店型範本', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text('酒吧、咖啡廳、餐廳的常見人數和班別，一次帶入',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ]),
            ),
            const Icon(Icons.chevron_right),
          ]),
        ),
      ),
    );
  }
}

/// 排班條件最上面：營業時間與公休（ops 0215，公版）。點了打開設定（店長只能看）
class _HoursCard extends StatelessWidget {
  const _HoursCard({required this.hours, required this.onTap});
  final StoreHours hours;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: InkWell(
          key: const Key('rules-hours'),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          onTap: onTap,
          child: SectionCard(
            child: Row(children: [
              Icon(Icons.schedule_outlined, color: AppColors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('營業時間與公休', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(hours.summary, style: TextStyle(fontSize: AppType.small)),
                  if (hours.closed.isNotEmpty)
                    Text('公休那天自動排班不排人', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ]),
              ),
              Icon(Icons.chevron_right, color: AppColors.muted),
            ]),
          ),
        ),
      );
}
