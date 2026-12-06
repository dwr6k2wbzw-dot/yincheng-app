import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/comp_leave.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/next_shift.dart';
import '../data/repository.dart';
import '../data/schedule_health.dart';
import '../data/shift_off_rules.dart';
import '../data/shift_photo_upload.dart';
import '../data/shift_links.dart';
import '../data/shift_marks.dart';
import '../data/store_features.dart';
import '../services/slip_scan.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'attendance_check_screen.dart' show editShiftMarkTimes;
import 'attendance_screen.dart';
import 'shift_history_screen.dart';
import 'shift_plan_screen.dart';
import 'staff_import_screen.dart';
import '../data/saas_words.dart';

/// 班表（隱城、小城外）：一週一張表；最下面是每天人力。
/// 隱城：記號 V／休／指休／O，正職看「本週休」、兼職看「本週上班」。
/// 小城外：班別代碼 B／BH／RBK、休、指休；兼職填時段；以時數統計。
/// 老闆／店長可點格子改班、點日期加備註、管理人員、填統計數字、上傳原始班表照片。
class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

const _offColor = Color(0xFFE0A34A);
const _assignedColor = Color(0xFFE5735F);

/// 班表格子的底色（設定頁打開「班別／時段」也用同一套，修改清單 #31）
Color? scheduleMarkBg(String? m) => _markBg(m);

Color? _markBg(String? m) => switch (m) {
      '休' => _offColor.withValues(alpha: 0.40), // 2026-10-29：降低飽和度，保留紙本班表的顏色辨識
      '指休' => _assignedColor.withValues(alpha: 0.40),
      '特休' => const Color(0xFFC0392B).withValues(alpha: 0.50), // 照老闆紙本班表的紅色（0072）
      'O' => AppColors.primary.withValues(alpha: 0.35),
      // 顏色照老闆班別表：R 白、R1 灰、RBK 粉紫、B 系藍、BHP 系黃
      'R' => const Color(0xFFE8E8E8).withValues(alpha: 0.30),
      'R1' => const Color(0xFFB0B0B0).withValues(alpha: 0.45),
      'RBK' => const Color(0xFFC77DB0).withValues(alpha: 0.55),
      'B' || 'BP' || 'BP+' || 'BH' || 'BH-' => const Color(0xFF6F9BE0).withValues(alpha: 0.50),
      'BHP' || 'BHP-' => const Color(0xFFF2C94C).withValues(alpha: 0.55),
      _ when m != null && ShiftMonth.isRange(m) => AppColors.primary.withValues(alpha: 0.22),
      // 自己新增的班別（0075）：跟 B 系同色
      _ when m != null && m != 'V' && RegExp(r'^[A-Z][A-Z0-9]{0,3}[+-]?$').hasMatch(m) => const Color(0xFF6F9BE0).withValues(alpha: 0.40),
      _ => null,
    };

const _markLabel = {'V': '上班', '休': '休假', '指休': '指定休', '特休': '特休', 'O': 'O'};
final _rangeRe = RegExp(r'^([01]\d|2[0-3]):[0-5]\d-([01]\d|2[0-3]):[0-5]\d$');

/// 格子裡顯示的字：時段拆成兩行
String _cellText(String? m) => m == null ? '' : (ShiftMonth.isRange(m) ? m.replaceFirst('-', '\n') : m);

class _ScheduleScreenState extends State<ScheduleScreen> {
  // 營業日那個月（每月 1 號凌晨 6 點前還在上個月最後一天的班：先看到那個月、「今天」卡片才在）
  DateTime _month = bizMonth();
  int _week = 0; // 第幾週（0 起算，以週日為一週開始）
  late Future<ShiftMonth> _future;
  ShiftMonth? _data;
  ShiftPlanSetup? _setup; // 每天要幾人、指休等（讀不到就是 null，不影響看班表）
  Map<String, SpecialLeave>? _leave; // 特休自動算（ops 0138；null＝資料庫還沒更新，照舊手動填）
  // V／O 的時間（ops 0127「班的時間」）：用 V／O 記號的店（隱城），月統計的總時數照它算（老闆 2026-12-02）
  List<ShiftMarkTime> _markTimes = const [];
  // 上個月底的未休／補休（老闆 2026-12-02 自動累計）；null＝讀不到，照舊只顯示手動填的
  Map<String, double>? _comp;
  bool _started = false;
  // 班表照片辨識的方式（ops 0153）：api＝公版的店，上傳完直接請後臺辨識；subscription＝每小時同步（隱城、小城外，畫面照舊）
  String _photoAi = 'subscription';
  bool _photoAiLoaded = false;
  bool _reading = false;
  // 換班（ops 0200）：選了第一格、等著點第二格；換月份就作廢
  ({DateTime month, String personId, int day})? _swapFrom;
  static const _swapPick = '\u0000swap';
  bool get _swapping => _swapFrom != null && _swapFrom!.month == _month;

  bool get _canEdit => widget.membership.isManager;
  bool get _photoApi => _photoAi == 'api';
  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  String get _storeName => widget.membership.storeName;
  ShiftOptions? get _opts => _data?.options;
  List<String> get _marks => storeMarks(_storeName, _opts);
  /// 兼職時段選項（0075：兩家店都有，可自己新增刪除）
  List<String> get _ranges => storeRanges(_storeName, _opts);
  /// 以時數統計（小城外）：null 表示看天數（隱城）
  Map<String, double>? get _codeHours => storeCodeHours(_storeName, _opts);
  Map<String, String> get _codeTimes => storeCodeTimes(_storeName, _opts);
  /// 公版：班別的中文名稱（ops 0196；兩家店是空的，照舊顯示代碼）
  Map<String, String> get _labels => storeCodeLabels(_opts);

  /// 讀螢幕軟體念的班別：「早班 08:00~16:00」「休假」「時段 18:00~00:30」「沒排」
  String _markSpeech(String? m) {
    if (m == null) return '沒排';
    if (ShiftMonth.isRange(m)) return '時段 ${m.replaceFirst('-', '~')}';
    if (_markLabel[m] case final l?) return l; // V＝上班、休＝休假…
    final desc = _markDesc(m);
    final name = _labels[m] ?? m;
    return desc == m || desc == name ? name : '$name $desc';
  }
  /// 班別說明：B → 17:00~00:30（沒有時段的記號用中文說明）
  String _markDesc(String m) => _codeTimes[m]?.replaceFirst('-', '~') ?? _markLabel[m] ?? m;

  @override
  void initState() {
    super.initState();
    settingsChanged.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    settingsChanged.removeListener(_onSettingsChanged);
    super.dispose();
  }

  /// 公版「更多 → 設定」改了班別、排班條件回來：重讀（修改清單 #31，Codex P2）
  void _onSettingsChanged() {
    if (mounted && _started) _reload();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _week = _weekOf(bizToday());
      _future = _load();
      if (AppConfig.selfSignup) _next = _loadNext();
    }
  }

  Future<ShiftMonth> _load() async {
    // 切月份時，上一個月份的資料比較晚回來也不能蓋掉現在看的月份（2026-11-13 健檢）
    final m = _month;
    // 只有用 V／O 的店要讀；讀不到就當沒設時間（V、O 不算時數，畫面會提醒），不擋班表
    final times = StoreFeatures.of(_storeName).shiftCodes
        ? Future.value(const <ShiftMarkTime>[])
        : _repo.shiftMarkTimes(_store).then<List<ShiftMarkTime>>((v) => v, onError: (_) => const <ShiftMarkTime>[]);
    final comp = _repo.compLeaveCarry(_store, m).then<Map<String, double>?>((v) => v, onError: (_) => null);
    final r = await Future.wait<Object?>([
      _repo.shiftMonth(_store, m),
      // 排班設定只拿來判斷「排好了沒」和標出缺人的日子；讀不到不擋班表（2026-11-16 健檢）
      _repo.shiftPlanSetup(_store, m).then<ShiftPlanSetup?>((v) => v, onError: (_) => null),
      _repo.specialLeaveStatus(_store, m).then<Map<String, SpecialLeave>?>((v) => v, onError: (_) => null),
      // 只有老闆、店長需要知道（員工、兼職看不到照片辨識）；讀一次就好
      if (_canEdit && !_photoAiLoaded) _repo.shiftPhotoAiMode(_store).then<String?>((v) => v, onError: (_) => null),
    ]);
    if (r.length > 3) {
      _photoAi = (r[3] as String?) ?? 'subscription';
      _photoAiLoaded = true;
    }
    final d = r[0] as ShiftMonth;
    final t = await times;
    final c = await comp;
    if (m == _month) {
      _data = d;
      _setup = r[1] as ShiftPlanSetup?;
      _leave = r[2] as Map<String, SpecialLeave>?;
      _markTimes = t;
      _comp = c;
    }
    return d;
  }

  // 大括號：箭頭會把 Future 傳回給 setState，偵錯版會報錯（切月份時）
  /// [next]：要不要重讀「我的下一班」（只換看的月份時不用，它永遠從今天往後找）
  void _reload({bool next = true}) => setState(() {
        _future = _load();
        if (AppConfig.selfSignup && next) _next = _loadNext();
      });

  // 公版：我的下一班（試用報告 2026-12-02：員工打開班表要自己找哪一格是自己）；兩家店要先問老闆，先不放
  Future<NextShift?>? _next;

  /// 跟上面看哪個月無關：永遠從今天往後找（這個月沒有了才讀下個月）
  Future<NextShift?> _loadNext() async {
    try {
      final today = bizToday();
      final uid = _repo.currentUserId;
      if (uid == null) return null;
      final times = StoreFeatures.of(_storeName).shiftCodes
          ? const <ShiftMarkTime>[]
          : await _repo.shiftMarkTimes(_store).then<List<ShiftMarkTime>>((v) => v, onError: (_) => const <ShiftMarkTime>[]);
      final now = await _repo.shiftMonth(_store, DateTime(today.year, today.month));
      final first = findNextShift(months: [now], userId: uid, today: today, markTimes: times);
      if (first == null || !first.none) return first;
      final later = await _repo.shiftMonth(_store, DateTime(today.year, today.month + 1));
      return findNextShift(months: [now, later], userId: uid, today: today, markTimes: times);
    } catch (_) {
      return null; // 讀不到就不顯示，不影響看班表
    }
  }

  Widget _nextShiftCard() => FutureBuilder<NextShift?>(
        future: _next,
        builder: (context, snap) {
          final n = snap.data;
          if (n == null) return const SizedBox.shrink();
          final today = bizToday();
          final date = n.date;
          final time = n.timeRange?.replaceFirst('-', '\u2060–\u2060'); // 不把「18:00–01:00」拆成兩行
          // 班別有中文名稱（ops 0196）就寫名稱：「早班」，不寫「班別 AM」
          final codeName = n.mark == null || ShiftMonth.isRange(n.mark) || n.mark == 'V' ? null : n.mark;
          final codeLabel = codeName == null ? null : _labels[codeName];
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(
              button: date != null,
              label: date == null ? '我的下一班：還沒排到' : '我的下一班：${nextShiftDayText(date, today)}${time == null ? '' : ' $time'}',
              excludeSemantics: true,
              child: Material(
                color: AppColors.card,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.lg), side: BorderSide(color: AppColors.primary.withValues(alpha: 0.55))),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  // 點了跳到那一週（下個月的班就先換到下個月）
                  onTap: date == null
                      ? null
                      : () {
                          if (date.year != _month.year || date.month != _month.month) {
                            _month = DateTime(date.year, date.month);
                            _data = null;
                            _setup = null;
                            _reload(next: false);
                          }
                          setState(() => _week = _weekOf(date));
                        },
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                    child: Row(children: [
                      Icon(Icons.event_available_outlined, color: AppColors.primary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('我的下一班', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                          const SizedBox(height: 2),
                          Text(
                              date == null
                                  ? '這個月和下個月還沒排到你的班'
                                  : '${nextShiftDayText(date, today)}${time == null ? '' : '  $time'}',
                              style: TextStyle(
                                  fontSize: date == null ? AppType.body : AppType.title,
                                  fontWeight: date == null ? FontWeight.w400 : AppFont.heading,
                                  fontFeatures: const [FontFeature.tabularFigures()])),
                          if (codeName != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(codeLabel ?? '班別 $codeName', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                            ),
                        ]),
                      ),
                      if (date != null) Icon(Icons.chevron_right, color: AppColors.muted),
                    ]),
                  ),
                ),
              ),
            ),
          );
        },
      );

  /// 本月各週的日期範圍（週日～週六）
  List<(int, int)> _weeks() {
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final out = <(int, int)>[];
    var start = 1;
    while (start <= days) {
      final wd = DateTime(_month.year, _month.month, start).weekday % 7; // 週日＝0
      final end = (start + (6 - wd)).clamp(1, days);
      out.add((start, end));
      start = end + 1;
    }
    return out;
  }

  int _weekOf(DateTime d) {
    if (d.year != _month.year || d.month != _month.month) return 0;
    final w = _weeks();
    return w.indexWhere((x) => d.day >= x.$1 && d.day <= x.$2).clamp(0, w.length - 1);
  }

  void _shiftMonth(int n) {
    _month = DateTime(_month.year, _month.month + n);
    _data = null; // 新月份的資料回來以前先轉圈，不拿舊月份的資料配新月份的日期
    _setup = null;
    _week = _weekOf(bizToday());
    _reload(next: false);
  }

  // ---------------- 編輯 ----------------
  /// 兼職當初填「不能上」的日子（老闆 2026-12-02：調班時方便看哪幾天不能上；只開隱城＝功能開關
  /// showPartUnavailable，ops 0183）。正職只有排班條件打開「班表標出不能上的日子」的才標（0186，
  /// 老闆 2026-12-03：張國偉、杜龍豪）；一般員工只讀得到自己的排班條件，所以只看得到自己的。
  bool _cantWork(ShiftPerson p, int day) =>
      StoreFeatures.of(_storeName).showPartUnavailable &&
      (!p.isFull || (_setup?.rules[p.id]?.markCantWork ?? false)) &&
      _setup?.requests[p.id]?[day] == 'off';

  /// 不能上的紅點
  static Widget _cantDot() => Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(color: AppColors.bad, shape: BoxShape.circle),
      );

  Future<void> _editCell(ShiftPerson p, int day, String? current) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.card,
      isScrollControlled: true, // 多了換班按鈕，矮的螢幕放不下時可以捲
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.85),
          child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${p.label}・${DateFormat('M/d（E）', 'zh_TW').format(DateTime(_month.year, _month.month, day))}',
                style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700)),
            if (_cantWork(p, day))
              Text('這天填了不能上', style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final m in _marks)
                SelectChip(
                  label: Text(m == 'V'
                      ? 'V 上班'
                      : _codeTimes.containsKey(m)
                          ? '${_labels[m] ?? m}  ${_markDesc(m)}'
                          : m),
                  selected: m == current,
                  selectedColor: _markBg(m) ?? AppColors.cardHigh,
                  onSelected: (_) => Navigator.pop(c, m),
                ),
              ActionChip(label: const Text('清除'), onPressed: () => Navigator.pop(c, '')),
            ]),
            if (_ranges.isNotEmpty || p.kind == 'part') ...[
              const SizedBox(height: 16),
              Text('兼職時段', style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final r in _ranges)
                  SelectChip(
                    label: Text(r),
                    selected: r == current,
                    onSelected: (_) => Navigator.pop(c, r),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('其他時段'),
                  onPressed: () async {
                    final v = await _askRange(c, current);
                    if (v != null && c.mounted) Navigator.pop(c, v);
                  },
                ),
              ]),
            ],
            const SizedBox(height: 16),
            // 換班（ops 0200）：選這一格，再點另一格，兩格一次對調
            OutlinedButton.icon(
              key: const Key('shift-swap-start'),
              onPressed: () => Navigator.pop(c, _swapPick),
              icon: const Icon(Icons.swap_horiz),
              label: const Text('換班：跟另一格對調'),
            ),
          ]),
          ),
        ),
      ),
    );
    if (picked == _swapPick) {
      setState(() => _swapFrom = (month: _month, personId: p.id, day: day));
      return;
    }
    if (picked == null || picked == current || (picked.isEmpty && current == null)) return;
    final mark = picked.isEmpty ? null : picked;
    if (ShiftMonth.isOn(mark) && !await _checkEdit(p, day, mark!)) return;
    // 先改畫面，再存資料庫；失敗就重新載入
    setState(() {
      final m = _data!.marks.putIfAbsent(p.id, () => {});
      if (mark == null) {
        m.remove(day);
      } else {
        m[day] = mark;
      }
    });
    try {
      await _repo.setShift(_store, p.id, DateTime(_month.year, _month.month, day), mark);
      // 劃上或拿掉「特休」：特休剩餘是資料庫算的，重新讀一次（Codex P2）
      if (_leave != null && (mark == '特休' || current == '特休')) _refreshLeave();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      _reload();
    }
  }

  String _swapMarkName(String? m) => m == null ? '空白' : (_labels[m] ?? m);

  /// 換班第二格：兩格對調（先檢查、再問一次，一次寫進資料庫；ops 0200）
  Future<void> _swapTo(ShiftPerson p, int day, String? m) async {
    final from = _swapFrom;
    final data = _data;
    if (from == null || data == null) return;
    if (from.month != _month || (from.personId == p.id && from.day == day)) {
      setState(() => _swapFrom = null);
      return;
    }
    final a = data.mark(from.personId, from.day), b = m;
    if (a == null && b == null) {
      showMessage(context, '兩格都是空的，不用換；請點另一格', error: true);
      return;
    }
    if (a == b) {
      showMessage(context, '兩格一樣，不用換；請點另一格', error: true);
      return;
    }
    final pa = data.people.where((x) => x.id == from.personId).firstOrNull;
    if (pa == null) {
      setState(() => _swapFrom = null);
      return;
    }
    final m0 = _month;
    final da = DateTime(m0.year, m0.month, from.day), db = DateTime(m0.year, m0.month, day);
    String md(DateTime d) => '${d.month}/${d.day}（${'一二三四五六日'[d.weekday - 1]}）';
    final what = '${pa.label} ${md(da)}「${_swapMarkName(a)}」→「${_swapMarkName(b)}」\n'
        '${p.label} ${md(db)}「${_swapMarkName(b)}」→「${_swapMarkName(a)}」';
    // 跟改一格一樣：重新讀指休和另一家店的班再檢查
    ShiftPlanSetup? setup;
    try {
      setup = await _repo.shiftPlanSetup(_store, m0);
    } catch (_) {
      setup = null;
    }
    if (!mounted || m0 != _month || _data == null) return;
    var soft = <String>[];
    if (setup != null) {
      setState(() => _setup = setup);
      final issues =
          swapIssues(data: _data!, setup: setup, aPerson: pa.id, aDay: from.day, bPerson: p.id, bDay: day);
      final hard = [for (final i in issues) if (i.level == 0) i.text];
      if (hard.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('這兩格不能對調'),
            content: Text('${hard.map((t) => '・$t').join('\n')}\n\n請換另一格，或先處理上面的問題。'),
            actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
          ),
        );
        return;
      }
      soft = [for (final i in issues) if (i.level == 1) i.text];
    }
    if (!mounted) return;
    final ok = await _confirm(
        '把這兩格對調？',
        '$what'
            '${setup == null ? '\n\n讀不到指休和另一家店的班（可能沒網路），這次沒辦法先檢查。' : ''}'
            '${soft.isEmpty ? '' : '\n\n這樣排會違反排班條件：\n${soft.map((t) => '・$t').join('\n')}'}',
        '對調');
    if (!ok || !mounted || m0 != _month || _data == null) return;
    setState(() {
      _swapFrom = null;
      void put(String person, int d, String? v) {
        final mm = _data!.marks.putIfAbsent(person, () => {});
        if (v == null) {
          mm.remove(d);
        } else {
          mm[d] = v;
        }
      }

      put(pa.id, from.day, b);
      put(p.id, day, a);
    });
    try {
      await _repo.swapShift(_store, pa.id, da, p.id, db, a, b);
      if (mounted) showMessage(context, '已對調', top: true);
      if (_leave != null && (a == '特休' || b == '特休')) _refreshLeave();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      _reload();
    }
  }

  Future<void> _refreshLeave() async {
    final m = _month;
    try {
      final v = await _repo.specialLeaveStatus(_store, m);
      if (mounted && m == _month) setState(() => _leave = v);
    } catch (_) {}
  }

  /// 排上班前先檢查（2026-11-16 健檢 B1）：指休的日子、另一家店那天有班＝不能存；
  /// 違反排班條件（固定不排的星期、連上太多、不能同一天…）＝提醒後還是可以存。
  /// 每次都重新讀指休和另一家店的班，才不會用到舊的。
  Future<bool> _checkEdit(ShiftPerson p, int day, String mark) async {
    final m = _month;
    ShiftPlanSetup? setup;
    try {
      setup = await _repo.shiftPlanSetup(_store, m);
    } catch (_) {
      setup = null;
    }
    if (!mounted || m != _month || _data == null) return false;
    if (setup == null) {
      return await _confirm('沒辦法檢查', '讀不到指休和另一家店的班（可能沒網路），這次沒辦法檢查。還是要存嗎？', '還是要存');
    }
    setState(() => _setup = setup);
    final issues = editIssues(data: _data!, setup: setup, personId: p.id, day: day, mark: mark);
    final hard = [for (final i in issues) if (i.level == 0) i.text];
    if (hard.isNotEmpty) {
      // 排好的月份、這個月，班表頁上沒有「填指休」的入口：被指休、特休擋下時直接帶過去
      final byRequest = issues.any((i) => i.code == 'off');
      final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('這格不能排上班'),
          content: Text('${hard.map((t) => '・$t').join('\n')}\n\n'
              '${byRequest ? '如果他那天真的可以來，請先到「填指休」把那天拿掉。' : '請先跟另一家店確認，把那邊的班改掉。'}'),
          actions: [
            if (byRequest) TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('去填指休')),
            FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了')),
          ],
        ),
      );
      if (go == true && mounted) {
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => ShiftRequestScreen(membership: widget.membership, month: m, personId: p.id)));
        if (mounted) _reload();
      }
      return false;
    }
    final soft = [for (final i in issues) if (i.level == 1) i.text];
    if (soft.isEmpty) return true;
    return await _confirm('這樣排會違反排班條件', '${soft.map((t) => '・$t').join('\n')}\n\n確定要這樣排嗎？', '還是要排');
  }

  Future<bool> _confirm(String title, String body, String ok) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(body)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok)),
          ],
        ),
      ) ==
      true;

  /// 還沒對應班表名字的人：班表頁最上面常駐一行（2026-11-16 健檢 A1；原本只藏在「填指休」裡）
  Future<String?> _askRange(BuildContext ctx, String? current) async {
    final t = TextEditingController(text: ShiftMonth.isRange(current) ? current! : '');
    String? err;
    return showDialog<String>(
      context: ctx,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('輸入時段'),
          content: TextField(
            controller: t,
            autofocus: true,
            decoration: InputDecoration(hintText: '例：18:00-00:30', errorText: err),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                final v = t.text.trim().replaceAll('：', ':').replaceAll(RegExp(r'\s'), '').replaceAll(RegExp('[~～－—–]'), '-');
                if (!_rangeRe.hasMatch(v)) {
                  set(() => err = '格式：開始-結束，例 18:00-00:30');
                  return;
                }
                Navigator.pop(d, v);
              },
              child: const Text('確定'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editNote(int day, String? current) async {
    final c = TextEditingController(text: current ?? '');
    final v = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('${_month.month}/$day 備註'),
        content: TextField(controller: c, autofocus: true, maxLength: 20, decoration: const InputDecoration(hintText: AppConfig.selfSignup ? '例：盤點日、國慶日' : '例：月會日、國慶日')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('取消')),
          if (current != null) TextButton(onPressed: () => Navigator.pop(d, ''), child: const Text('刪除')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('儲存')),
        ],
      ),
    );
    if (v == null) return;
    try {
      await _repo.setShiftNote(_store, DateTime(_month.year, _month.month, day), v.isEmpty ? null : v);
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _editStats(ShiftPerson p, ShiftMonth d) async {
    // 開對話框時就固定月份：存檔途中切到別的月份，也要寫回這個月（程式審查 P1）
    final month = _month, store = _store;
    final st = d.stats[p.id] ?? const ShiftStats();
    // 兩家店統一填應休、未休／補休與特休（老闆 2026-12-02：隱城改成跟小城外一樣、卡片加上應休）
    String f(double? v) => v == null ? '' : (v == v.roundToDouble() ? v.toInt().toString() : v.toString());
    final o = TextEditingController(text: f(st.shouldOff));
    final s = TextEditingController(text: f(st.compUnused));
    // ops 0138：特休改成自動算，這裡只能「改成這個月月底剩幾天」（空白＝不改；0175 只動這個月和之後）
    final lv = _leave?[p.id];
    final auto = _leave != null && p.isFull;
    final u = TextEditingController(text: auto ? '' : f(st.specialTotal));
    DateTime? hire = p.hireDate;
    String? errO, errS, errU;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text('${p.label}・${month.month} 月'),
          // 手機鍵盤打開時放不下：內容可以捲，按鈕不會疊在欄位上
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: o, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: '本月應休（天）', errorText: errO)),
            if (_comp == null)
              TextField(controller: s, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  decoration: InputDecoration(labelText: '未休／補休（天）', errorText: errS))
            else ...[
              // 未休／補休自動累計（老闆 2026-12-02）；手動填＝這個月月底改成這個數字
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(() {
                  final carry = _comp![p.id];
                  final taken = d.offDays(p.id);
                  final end = compLeaveEnd(carry, shouldOff: st.shouldOff, taken: taken);
                  return st.shouldOff == null
                      ? '未休／補休自動算：沒填應休，沿用上個月底 ${carry == null ? '—' : _num(carry)} 天'
                      : '未休／補休自動算：上個月底 ${_num(carry ?? 0)} ＋ 應休 ${_num(st.shouldOff!)} − 已休 $taken ＝ ${_num(end!)} 天';
                }(), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ),
              TextField(controller: s, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  decoration: InputDecoration(labelText: '未休／補休 ${month.month} 月底改成（天）', errorText: errS,
                      helperText: '空白＝照自動算；填了之後的月份從這個數字接著算', helperMaxLines: 3)),
            ],
            if (auto) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                    [
                      '特休剩餘 ${lv?.balance == null ? '—' : _num(lv!.balance!)} 天（自動算，含 ${month.month} 月劃的特休）',
                      if (lv?.nextGrantDate != null)
                        '下次 ${DateFormat('yyyy/M/d').format(lv!.nextGrantDate!)} 照到職日自動加 ${_num(lv.nextGrantDays ?? 0)} 天',
                      if (hire == null) '沒填到職日，不會自動加特休',
                    ].join('\n'),
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ),
              TextField(controller: u, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: '特休 ${month.month} 月底改成剩幾天', errorText: errU,
                      helperText: '空白＝不改；只改 ${month.month} 月和之後，之前的月份不變；會記下是誰改的', helperMaxLines: 3)),
            ] else
              TextField(controller: u, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: '累計特休（天）', errorText: errU)),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('到職日'),
              trailing: Text(hire == null ? '未填' : DateFormat('yyyy/M/d').format(hire!)),
              onTap: () async {
                final x = await showDatePicker(
                    context: c, initialDate: hire ?? DateTime.now(), firstDate: DateTime(2015), lastDate: DateTime(2035));
                if (x != null) set(() => hire = x);
              },
            ),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            // 打錯的字不能當成空白存檔，會把原本的數字清掉（2026-11-16 健檢 C1）
            FilledButton(
                onPressed: () => set(() {
                      errO = parseDayNumber(o.text).ok ? null : '請只填數字（例：8 或 8.5）';
                      errS = parseDayNumber(s.text, negative: true).ok ? null : '請只填數字（例：8、8.5 或 -2）';
                      errU = parseDayNumber(u.text).ok ? null : '請只填數字（例：8 或 8.5）';
                      // 起算日之前的月份資料庫會拒絕；先擋下來，免得應休先存進去了（程式審查 P2）
                      final start = lv?.start;
                      if (errU == null && auto && parseDayNumber(u.text).value != null && start != null &&
                          DateTime(month.year, month.month + 1, 0).isBefore(start)) {
                        errU = '特休從 ${DateFormat('yyyy/M/d').format(start)} 才開始算，${month.month} 月還不能改';
                      }
                      if (errO == null && errS == null && errU == null) Navigator.pop(c, true);
                    }),
                child: const Text('儲存')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      final off = parseDayNumber(o.text).value, a = parseDayNumber(s.text, negative: true).value, b = parseDayNumber(u.text).value;
      await _repo.saveShiftStats(
          store,
          p.id,
          month,
          ShiftStats(shouldOff: off, prevUnused: st.prevUnused, compUnused: a, specialTotal: auto ? st.specialTotal : b));
      if (auto && b != null && b != lv?.balance) {
        await _repo.setSpecialLeave(p.id, b, month: month, note: '${month.month} 月統計調整');
      }
      if (hire != p.hireDate) {
        await _repo.saveShiftPerson(store, ShiftPerson(id: p.id, name: p.name, fullName: p.fullName, kind: p.kind, sortOrder: p.sortOrder, hireDate: hire, active: p.active, roleCode: p.roleCode, userId: p.userId));
      }
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _managePeople(ShiftMonth d) async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => _PeopleScreen(storeId: _store, people: d.people, isOwner: widget.membership.role == Role.owner, myUserId: _repo.currentUserId, storeName: widget.membership.storeName)));
    _reload();
  }

  Future<void> _uploadPhoto() async {
    String? photo;
    try {
      photo = await pickSlipImage(fromLibrary: true); // 從相簿選已拍好的班表照片
    } catch (e) {
      if (mounted) showMessage(context, '照片讀取失敗：$e', error: true);
      return;
    }
    if (photo == null) return;
    // 上傳前先拿好資料來源、店和月份，上傳、辨識整段不經過畫面（Codex P2 兩輪）：
    // 上傳途中切換月份、離開班表頁或切換店，照片和辨識都還是原本那家店、那個月，辨識照樣啟動；畫面還在才更新。
    final repo = _repo, store = _store, month = _month, api = _photoApi;
    try {
      final r = await uploadShiftPhotoThenRead(
        repo,
        storeId: store,
        month: month,
        bytes: dataUrlBytes(photo),
        // 公版（ops 0153）：上傳完直接辨識，不用等每小時同步
        read: api,
        onUploaded: () {
          if (!mounted) return;
          showMessage(context, '已新增 ${month.month} 月班表照片，開始辨識');
          setState(() {
            _reading = true;
            _future = _load();
          });
        },
      );
      if (!mounted) return;
      if (r.read) {
        showMessage(context, r.cells == null ? '照片在辨識途中有變動，請再按一次「開始辨識」' : '${month.month} 月班表照片辨識好了（讀到 ${r.cells} 格），請確認草稿');
      } else {
        showMessage(context, '已新增 ${month.month} 月班表照片，會自動辨識成草稿（1 小時內）');
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) {
        if (_reading) setState(() => _reading = false);
        _reload();
      }
    }
  }

  /// api 模式：按「開始辨識」時請後臺立刻辨識畫面上這個月的照片（讀完草稿卡片變成「辨識好了」）。
  /// 上傳完接著辨識走 [uploadShiftPhotoThenRead]，不經過這裡。
  Future<void> _readPhotos() async {
    if (_reading) return;
    final repo = _repo, target = _month, targetStore = _store;
    setState(() {
      _reading = true;
      _future = _load();
    });
    try {
      final cells = await repo.readShiftPhotos(targetStore, target);
      if (!mounted) return;
      showMessage(context, cells == null ? '照片在辨識途中有變動，請再按一次「開始辨識」' : '${target.month} 月班表照片辨識好了（讀到 $cells 格），請確認草稿');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) {
        setState(() => _reading = false);
        _reload();
      }
    }
  }

  Future<void> _showPhoto(String path) => showStoragePhoto(context, path);

  Future<void> _deletePhoto(ShiftPhoto ph, int no) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('刪掉照片 $no？'),
        content: const Text('只刪這張照片，已經排好的班不會變。剩下的照片會重新辨識一次。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('刪除')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.deleteShiftPhoto(ph.id);
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _openDraft(ShiftMonth d, ShiftDraft dr) async {
    final applied = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => _DraftScreen(storeId: _store, month: _month, current: d, draft: dr, repo: _repo, markBg: _markBg)));
    if (applied == true && mounted) showMessage(context, '已套用照片上的 ${_month.month} 月班表');
    _reload();
  }

  /// 照片辨識草稿卡片（只有老闆／店長看得到）
  Widget _draftCard(ShiftMonth d) {
    final dr = d.draft;
    if (dr == null || !_canEdit) return const SizedBox.shrink();
    final (IconData icon, Color color, String title, String sub) = dr.isReady
        ? (
            Icons.auto_awesome_outlined,
            AppColors.primary,
            '照片辨識好了，請確認',
            '讀到 ${dr.cellCount} 格${dr.warnings.isEmpty ? '' : '，${dr.warnings.length} 處要看'}・點這裡看草稿再決定要不要套用'
          )
        : dr.isFailed
            ? (Icons.error_outline, AppColors.warn, '照片辨識失敗', '${dr.message ?? ''}　可以刪掉照片重傳，或直接點格子排班')
            : _photoApi
                // 公版（ops 0153）：上傳完直接辨識；沒辨識成功的可以再按一次
                ? (_reading
                    ? (Icons.hourglass_top_outlined, AppColors.muted, '照片辨識中…', '通常不到一分鐘，請先不要離開這一頁')
                    : (
                        Icons.document_scanner_outlined,
                        AppColors.primary,
                        '照片還沒辨識',
                        (dr.message?.isNotEmpty ?? false) ? '${dr.message}　點這裡再試一次' : '點這裡開始辨識'
                      ))
                : (
                    Icons.hourglass_top_outlined,
                    AppColors.muted,
                    '照片辨識中…',
                    dr.message ?? '每小時處理一次，通常 1 小時內好，好了小鈴鐺會通知'
                  );
    final canRead = _photoApi && dr.isPending && !_reading;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SectionCard(
        child: InkWell(
          onTap: dr.isReady ? () => _openDraft(d, dr) : (canRead ? _readPhotos : null),
          child: Row(children: [
            Icon(icon, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: TextStyle(fontWeight: FontWeight.w600, color: color)),
                const SizedBox(height: 2),
                Text(sub, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ]),
            ),
            if (dr.isReady) const Icon(Icons.chevron_right),
            if (_photoApi && dr.isPending && _reading)
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            if (canRead) TextButton(onPressed: _readPhotos, child: const Text('開始辨識')),
          ]),
        ),
      ),
    );
  }

  Widget _photoRow(ShiftMonth d) {
    if (d.photos.isEmpty && !_canEdit) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(d.photos.isEmpty ? '原始班表照片' : '原始班表照片（${d.photos.length} 張）',
          style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (i, ph) in d.photos.indexed)
          InputChip(
            avatar: const Icon(Icons.image_outlined, size: 18),
            label: Text('照片 ${i + 1}'),
            onPressed: () => _showPhoto(ph.path),
            onDeleted: _canEdit ? () => _deletePhoto(ph, i + 1) : null,
            deleteButtonTooltipMessage: '刪掉這張',
          ),
        // 跟照片同一種小標籤，高度一致（老闆 2026-11-17：下方按鈕大小不一）
        if (_canEdit && d.photos.length < 10)
          ActionChip(
            avatar: const Icon(Icons.add_photo_alternate_outlined, size: 18),
            label: Text(d.photos.isEmpty ? '從相簿上傳班表照片' : '再加一張'),
            onPressed: _uploadPhoto,
          ),
      ]),
    ]);
  }

  // ---------------- 畫面 ----------------
  @override
  Widget build(BuildContext context) => FutureBuilder<ShiftMonth>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) return ErrorView(message: friendlyError(snap.error!), onRetry: _reload);
          // FutureBuilder 換新的 future 時還留著上一份資料，所以要看是不是載完了
          if (_data == null && (snap.connectionState != ConnectionState.done || !snap.hasData)) {
            return const Center(child: CircularProgressIndicator());
          }
          final d = _data ?? snap.data!;
          final weeks = _weeks();
          final wk = weeks[_week.clamp(0, weeks.length - 1)];
          final full = d.people.where((p) => d.shows(p) && p.isFull).toList();
          final part = d.people.where((p) => d.shows(p) && !p.isFull).toList();
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              Row(children: [
                IconButton(tooltip: '上個月', onPressed: () => _shiftMonth(-1), icon: const Icon(Icons.chevron_left)),
                Expanded(
                  child: Text(DateFormat('yyyy 年 M 月', 'zh_TW').format(_month),
                      textAlign: TextAlign.center, style: const TextStyle(fontSize: AppType.title)),
                ),
                IconButton(tooltip: '下個月', onPressed: () => _shiftMonth(1), icon: const Icon(Icons.chevron_right)),
              ]),
              if (AppConfig.selfSignup) _nextShiftCard(),
              _todayCard(d),
              // 公用帳號（打卡平板）不放打卡卡片：打卡在第一頁（老闆 2026-11-18）
              if (AppScope.of(context).kiosk?.storeId != widget.membership.storeId)
                AttendanceCard(
                    membership: widget.membership,
                    data: d,
                    codeTimes: _codeTimes,
                    // 公版在員工資料新增的人，回來班表就看得到（隱城／小城外這一份不能從那裡新增人）
                    onPeopleChanged: AppConfig.selfSignup ? _reload : null),
              _draftCard(d),
              if (d.people.any((p) => p.active))
                ShiftPlanCard(
                    membership: widget.membership,
                    data: d,
                    viewMonth: _month,
                    scheduled: isMonthScheduled(d, _setup),
                    deadline: _setup?.deadline,
                    markBg: _markBg,
                    onChanged: _reload),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final (i, w) in weeks.indexed)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: SelectChip(
                        label: Text(w.$1 == w.$2 ? '${_month.month}/${w.$1}' : '${_month.month}/${w.$1}–${w.$2}'),
                        selected: i == _week,
                        onSelected: (_) => setState(() => _week = i),
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 8),
              if (d.people.isEmpty)
                // 新店還沒有人：先加人才能排班（第四批驗收 2026-12-03：「自動排班」要先有人才會出現，畫面沒說）
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                  child: Column(children: [
                    Text(_canEdit ? '還沒有班表人員' : '這個月還沒有班表',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
                    if (_canEdit) ...[
                      const SizedBox(height: 6),
                      Text('先新增要排班的人，就能自動排班。',
                          textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, height: 1.5)),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: () => _managePeople(d),
                        icon: const Icon(Icons.person_add_alt_1),
                        label: const Text('新增班表人員'),
                      ),
                    ],
                  ]),
                )
              else ...[
                if (_swapFrom case final s? when s.month == _month) _swapBanner(d, s),
                SectionCard(padding: const EdgeInsets.fromLTRB(8, 10, 8, 10), child: _weekGrid(d, wk, full, part)),
              ],
              const SizedBox(height: 8),
              Wrap(spacing: 12, runSpacing: 4, children: [
                for (final m in _marks) _legend(_labels[m] ?? m, _markBg(m), _markDesc(m)),
                if (_ranges.isNotEmpty) _legend('時段', _markBg('18:00-00:30'), '兼職時段'),
                if (d.people.any((p) => _setup?.requests[p.id]?.keys.any((day) => _cantWork(p, day)) ?? false))
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    _cantDot(),
                    const SizedBox(width: 4),
                    Text('填了不能上', style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
                  ]),
                if (_setup != null) _legend(sw('人力'), AppColors.bad.withValues(alpha: 0.25), '紅色＝比需要的人少'),
              ]),
              if (_codeHours != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                      // 公版寫班別的中文名稱（跟格子、圖例一樣；兩家店沒有名稱，照舊寫代碼）
                      '時數：${_codeHours!.entries.where((e) => _marks.contains(e.key)).map((e) => '${_labels[e.key] ?? e.key} ${_num(e.value)}').join('、')}（小時）；兼職時段照實際時間算',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
                ),
              if (_codeHours == null && _ranges.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('兼職的「時」照時段實際時間算（過午夜算到隔天）；那週有 ${AppConfig.selfSignup ? 'V' : 'V／O'} 時改算班數',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
                ),
              const SizedBox(height: 16),
              // 兩家店同一張月統計（老闆 2026-12-02：隱城改成跟小城外一樣）
              if (full.isNotEmpty || part.isNotEmpty) _hoursSummary(d, [...full, ...part]),
              const SizedBox(height: 12),
              _photoRow(d),
              const SizedBox(height: 16),
              // 下方按鈕排成同寬同高的格子（老闆 2026-11-17：原本大小不一、換行亂掉）：
              // 先是四個班表設定，再來匯出、重新自動排（字比較長，各佔兩格）
              _buttonGrid([
                if (_canEdit) ...[
                  (
                    OutlinedButton.icon(
                      style: _gridButtonStyle,
                      onPressed: () => _managePeople(d),
                      icon: const Icon(Icons.people_outline),
                      label: const Text('班表人員'),
                    ),
                    false
                  ),
                  (
                    OutlinedButton.icon(
                      style: _gridButtonStyle,
                      onPressed: () async {
                        await Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => ShiftMarkOptionsScreen(membership: widget.membership, markBg: _markBg)));
                        _reload();
                      },
                      icon: const Icon(Icons.schedule_outlined),
                      label: const Text('班別／時段'),
                    ),
                    false
                  ),
                  // 排班條件常駐（2026-11-16 健檢 A3：原本這個月排好後就進不去）
                  (
                    OutlinedButton.icon(
                      style: _gridButtonStyle,
                      onPressed: () async {
                        await Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => ShiftRulesScreen(
                                membership: widget.membership, month: _month, people: d.people, options: d.options)));
                        _reload();
                      },
                      icon: const Icon(Icons.tune),
                      label: const Text('排班條件'),
                    ),
                    false
                  ),
                  // 修改紀錄、整批還原（0113）
                  (
                    OutlinedButton.icon(
                      style: _gridButtonStyle,
                      onPressed: () async {
                        final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
                            builder: (_) =>
                                ShiftHistoryScreen(membership: widget.membership, month: _month, people: d.people, labels: _labels)));
                        if (changed == true) _reload();
                      },
                      icon: const Icon(Icons.history),
                      label: const Text('修改紀錄'),
                    ),
                    false
                  ),
                ],
                // 排好的月份也留一個不顯眼的「重新自動排」（老闆 2026-11-16 同意；會保留已經排好的格子）
                if (_canEdit &&
                    isMonthScheduled(d, _setup) &&
                    !_month.isBefore(DateTime(DateTime.now().year, DateTime.now().month)))
                  (
                    // 跟其他格子同大小，但用灰字灰框，不比其他按鈕顯眼
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          foregroundColor: AppColors.muted,
                          side: BorderSide(color: AppColors.line)),
                      onPressed: () async {
                        await Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) =>
                                ShiftAutoPlanScreen(membership: widget.membership, month: _month, markBg: _markBg)));
                        _reload();
                      },
                      icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: Text('重新自動排 ${_month.month} 月'),
                    ),
                    true
                  ),
              ]),
              if (_canEdit)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: InfoLine(
                    icon: Icons.touch_app_outlined,
                    padding: EdgeInsets.zero,
                    text: '點格子改班、點日期加備註',
                    detail: '點格子改班（兼職可選時段）、點日期加備註、點下方統計填應休、未休／補休與特休。',
                  ),
                ),
            ]),
          );
        },
      );

  static final _gridButtonStyle = OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8));

  /// 按鈕排成格子：手機 2 欄、寬一點 4 欄，每格同寬、高 48；(按鈕, true) 的佔兩格。沒有按鈕就不佔位置。
  /// 系統字放大時：4 欄要更寬才用（不然字擠成兩行），字真的放不下時整列跟著變高，不會切掉字。
  Widget _buttonGrid(List<(Widget, bool)> items) {
    if (items.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, box) {
      const gap = 8.0;
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final cols = box.maxWidth >= 520 * scale ? 4 : 2;
      // 取整數，四格加起來才不會因為小數點多出一點點而被擠到下一行
      final cell = ((box.maxWidth - gap * (cols - 1)) / cols).floorToDouble();
      // 一列一列排，同一列的按鈕一樣高（字放大換行時整列一起變高）
      final rows = <List<(Widget, bool)>>[];
      var used = cols;
      for (final item in items) {
        final span = item.$2 ? 2 : 1;
        if (used + span > cols) {
          rows.add([]);
          used = 0;
        }
        rows.last.add(item);
        used += span;
      }
      return Column(mainAxisSize: MainAxisSize.min, children: [
        for (final (i, row) in rows.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
            child: IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (j, (button, wide)) in row.indexed) ...[
                  if (j > 0) const SizedBox(width: gap),
                  ConstrainedBox(
                      constraints: BoxConstraints.tightFor(width: wide ? cell * 2 + gap : cell).copyWith(minHeight: 48),
                      child: button),
                ],
              ]),
            ),
          ),
      ]);
    });
  }

  Widget _legend(String m, Color? bg, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          constraints: const BoxConstraints(minWidth: 30),
          height: 20,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: bg ?? Colors.transparent,
              border: bg == null ? Border.all(color: AppColors.cardHigh) : null,
              borderRadius: BorderRadius.circular(AppRadius.xs)),
          child: Text(m, style: const TextStyle(fontSize: AppType.caption)),
        ),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      ]);

  Widget _todayCard(ShiftMonth d) {
    // 「今天」跟交接、提醒一樣以早上 6 點換日（凌晨還在營業時不會跳到隔天；2026-11-13）
    final now = bizToday();
    if (now.year != _month.year || now.month != _month.month) return const SizedBox.shrink();
    // 有班別／時段的店，名字後面帶班別（V、O 不用寫）
    final on = d.people.where((p) => d.shows(p) && ShiftMonth.isOn(d.mark(p.id, now.day))).map((p) {
      final m = d.mark(p.id, now.day)!;
      return (m == 'V' || m == 'O') ? p.shortLabel : '${p.shortLabel}（${_codeTimes[m] == null ? m : '${_labels[m] ?? m} ${_codeTimes[m]}'}）';
    }).toList();
    final off = d.people.where((p) => d.shows(p) && p.isFull && ShiftMonth.isAway(d.mark(p.id, now.day))).map((p) => p.shortLabel).toList();
    final note = d.notes[now.day];
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('今天 ${DateFormat('M/d（E）', 'zh_TW').format(now)}', style: const TextStyle(fontWeight: FontWeight.w700)),
          const Spacer(),
          Text(sw('人力 ${on.length}'), style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700)),
        ]),
        if (note != null) Text(note, style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
        const SizedBox(height: 6),
        Text('上班：${on.isEmpty ? '—' : on.join('、')}', style: const TextStyle(fontSize: AppType.small)),
        if (off.isNotEmpty) Text('休：${off.join('、')}', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      ]),
    );
  }

  /// 換班中：上面一條說選了哪一格、再點哪一格（ops 0200）
  Widget _swapBanner(ShiftMonth d, ({DateTime month, String personId, int day}) s) {
    final p = d.people.where((x) => x.id == s.personId).firstOrNull;
    final date = '${s.month.month}/${s.day}';
    return Container(
      key: const Key('shift-swap-banner'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.14),
        border: Border.all(color: AppColors.primary),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(children: [
        Icon(Icons.swap_horiz, color: AppColors.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: '換班：${p?.label ?? ''} $date「${_swapMarkName(d.mark(s.personId, s.day))}」\n',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                TextSpan(text: '再點要對調的那一格（可以換別週）', style: TextStyle(color: AppColors.muted)),
              ]),
              style: const TextStyle(fontSize: AppType.small, height: 1.45)),
        ),
        TextButton(onPressed: () => setState(() => _swapFrom = null), child: const Text('取消')),
      ]),
    );
  }

  Widget _weekGrid(ShiftMonth d, (int, int) wk, List<ShiftPerson> full, List<ShiftPerson> part) {
    final scheduled = isMonthScheduled(d, _setup);
    // 一週固定 7 欄（月初、月底不足的日子留空），寬度依螢幕平分
    final firstWd = DateTime(_month.year, _month.month, wk.$1).weekday % 7;
    final cols = List<int?>.generate(7, (i) {
      final day = wk.$1 + (i - firstWd);
      return (day >= wk.$1 && day <= wk.$2) ? day : null;
    });
    const wd = ['日', '一', '二', '三', '四', '五', '六'];
    final today = bizToday();
    return LayoutBuilder(builder: (context, box) {
      // 每格左右各有 1px 間距，要先扣掉，不然最右邊一欄會被裁掉（2026-10-29）
      const nameW = 52.0, sumW = 28.0;
      final cellW = ((box.maxWidth - nameW - sumW) / 7 - 2).clamp(30.0, 60.0);
      // [speech]：讀螢幕軟體念的一句（人名、日期、班別；修改清單 #40）
      Widget cell(Widget child, {Color? bg, VoidCallback? onTap, double h = 30, Border? border, String? speech}) {
        final box = GestureDetector(
          onTap: onTap,
          child: Container(
            width: cellW,
            height: h,
            margin: const EdgeInsets.all(1),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadius.xs), border: border),
            child: child,
          ),
        );
        return speech == null
            ? box
            : Semantics(label: speech, button: onTap != null, excludeSemantics: true, child: box);
      }
      // 名字不斷行：太長就整個等比例縮小（老闆 2026-10-29）
      Widget name(String t, {bool bold = false, Color? color}) => SizedBox(
            width: nameW,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(t,
                  maxLines: 2,
                  style: TextStyle(fontSize: AppType.small, height: 1.2, fontWeight: bold ? FontWeight.w700 : FontWeight.w500, color: color)),
            ),
          );
      Widget sum(String t, {Color? color}) => SizedBox(
            width: sumW,
            child: Text(t, textAlign: TextAlign.center, style: TextStyle(fontSize: AppType.small, color: color ?? AppColors.muted)),
          );
      // 看天數的店（隱城）：這週兼職的班全是時段時，兼職也照時段算時數（0174；跨夜算到隔天）；有 V／O 就照舊算班數
      final partHours = _codeHours != null ||
          (() {
            final on = [
              for (final p in part)
                for (final day in cols.whereType<int>())
                  if (ShiftMonth.isOn(d.mark(p.id, day))) d.mark(p.id, day)
            ];
            return on.isNotEmpty && on.every(ShiftMonth.isRange);
          })();
      Widget personRow(ShiftPerson p) {
        final ch = _codeHours ?? (partHours ? const <String, double>{} : null);
        final String total;
        if (ch != null && !p.isFull) {
          total = _num(cols.whereType<int>().fold(0.0, (a, day) => a + ShiftMonth.hoursOf(d.mark(p.id, day), ch)));
        } else {
          total = '${cols.whereType<int>().where((day) {
            final m = d.mark(p.id, day);
            return p.isFull ? ShiftMonth.isOff(m) : ShiftMonth.isOn(m);
          }).length}';
        }
        return Row(children: [
          name(p.roleCode == null ? p.shortLabel : '${p.shortLabel}\n${p.roleCode}'),
          for (final day in cols)
            if (day == null)
              cell(const SizedBox.shrink())
            else
              () {
                final m = d.mark(p.id, day);
                // 兼職填了不能上（老闆 2026-12-02，調班時看得到）：格子右上角一個紅點
                final cant = _cantWork(p, day);
                // 公版格子加高到 44、時段的字放大（試用報告 2026-12-02：格子約 34px、兼職時段兩行字很小）；兩家店照舊
                // 窄的手機放不下時整個縮小，不要把「18:00」拆成兩半
                final text = FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: Text(_cellText(_labels[m] ?? m),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: ShiftMonth.isRange(m) ? (AppConfig.selfSignup ? 11 : 9) : (AppConfig.selfSignup ? 13 : 12),
                            height: 1.1,
                            fontWeight: FontWeight.w600)),
                  ),
                );
                return cell(
                  cant
                      ? Stack(fit: StackFit.expand, children: [
                          Center(child: text),
                          Positioned(top: 2, right: 2, child: _cantDot()),
                        ])
                      : text,
                  h: AppConfig.selfSignup ? 44 : (_codeHours != null || _ranges.isNotEmpty ? 34 : 30),
                  bg: _markBg(m),
                  border: _swapFrom?.personId == p.id && _swapFrom?.day == day && _swapFrom?.month == _month
                      ? Border.all(color: AppColors.primary, width: 2.5)
                      : _markBg(m) == null
                          ? Border.all(color: AppColors.cardHigh)
                          : null,
                  onTap: _canEdit ? () => _swapping ? _swapTo(p, day, m) : _editCell(p, day, m) : null,
                  speech: '${p.label}，${DateFormat('M/d（E）', 'zh_TW').format(DateTime(_month.year, _month.month, day))}，'
                      '${_markSpeech(m)}${cant ? '，填了不能上' : ''}',
                );
              }(),
          sum(total),
        ]);
      }

      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // 標題：星期、日期、備註
          Row(children: [
            name(''),
            for (final (i, day) in cols.indexed)
              () {
                // 今天：整格金色圓角底、字換深色，跟備註（架聖誕樹）的標籤一樣好找（老闆 2026-12-06；原本只有數字變金色）
                final isToday = day != null && today.year == _month.year && today.month == _month.month && today.day == day;
                return cell(
                  Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(wd[i], style: TextStyle(fontSize: AppType.micro, color: isToday ? AppColors.onPrimary : AppColors.muted)),
                    Text(day == null ? '' : '$day',
                        style: TextStyle(
                            fontSize: AppType.small,
                            fontWeight: FontWeight.w700,
                            color: isToday ? AppColors.onPrimary : null)),
                  ]),
                  h: 36,
                  bg: isToday ? AppColors.primary : null,
                  onTap: day != null && _canEdit ? () => _editNote(day, d.notes[day]) : null,
                );
              }(),
            sum(''),
          ]),
          if (cols.any((day) => day != null && d.notes[day] != null))
            Row(children: [
              name(''),
              for (final day in cols)
                cell(
                  Text(day == null ? '' : (d.notes[day] ?? ''),
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: AppType.micro, color: Colors.black)),
                  bg: day != null && d.notes[day] != null ? const Color(0xFF7CC6F2) : null,
                  h: 34, // 字放大到 12，兩行才放得下（2026-11-12）
                  onTap: day != null && _canEdit ? () => _editNote(day, d.notes[day]) : null,
                ),
              sum(''),
            ]),
          const SizedBox(height: 4),
          // 外面是橫向捲動（寬度不限），要給固定寬度 Spacer 才推得開；原本「休」會擠在「正職」旁邊（2026-11-10）
          SizedBox(
            width: nameW + sumW + (cellW + 2) * 7,
            child: Row(children: [name('正職', color: AppColors.muted), const Spacer(), sum('休', color: AppColors.muted)]),
          ),
          for (final p in full) personRow(p),
          if (part.isNotEmpty) ...[
            const SizedBox(height: 6),
            SizedBox(
              width: nameW + sumW + (cellW + 2) * 7,
              child: Row(children: [name('兼職', color: AppColors.muted), const Spacer(), sum(partHours ? '時' : '班', color: AppColors.muted)]),
            ),
            for (final p in part) personRow(p),
          ],
          const SizedBox(height: 4),
          Row(children: [
            name(sw('人力'), bold: true, color: AppColors.primary),
            for (final day in cols)
              () {
                // 比需要的人少就標紅（2026-11-16 健檢 B2；讀不到排班設定就不標；還沒開始排的日子不標，整片紅只會干擾）
                final short = day != null &&
                    _setup != null &&
                    (scheduled || d.people.any((p) => d.mark(p.id, day) != null)) &&
                    d.staffing(day) < dayNeed(_month, day, _setup);
                return cell(
                  Text(day == null ? '' : '${d.staffing(day)}',
                      style: TextStyle(
                          fontSize: AppType.small,
                          fontWeight: FontWeight.w800,
                          color: short ? AppColors.bad : AppColors.primary)),
                  bg: short ? AppColors.bad.withValues(alpha: 0.18) : null,
                );
              }(),
            sum(''),
          ]),
        ]),
      );
    });
  }

  static const _compRule =
      '每個月底自動累計＝上個月底＋（應休 − 已休）：沒休完的加進去、多休的扣掉（可以是負數）。'
      '沒填應休的月份不加不扣；老闆或店長改了某個月底的數字，之後的月份從它接著算。';

  static const _leaveRule =
      '剩餘＝起算的天數 − 班表上劃「特休」的天數 ＋ 照到職日自動加的天數。起算的天數點名字可以改。\n'
      '自動加照勞基法：滿半年 3 天、1 年 7 天、2 年 10 天、3～4 年 14 天、5～9 年 15 天，10 年起每年多 1 天，最多 30 天；'
      '加的天數到那天才算，之後排的特休排上去就先扣。沒填到職日不會自動加。';

  /// 用 V／O 的店（隱城）一格幾小時：時段照實際時間；V、O 照「班的時間」（那天的星期另設的優先）。
  /// null＝有上班但沒設時間，算不出時數。
  double? _markHours(String? m, int day) {
    if (!ShiftMonth.isOn(m)) return 0;
    if (ShiftMonth.isRange(m)) return ShiftMonth.hoursOf(m, const {});
    final t = (m == 'V' || m == 'O') ? markTimeOn(_markTimes, m!, DateTime(_month.year, _month.month, day)) : _codeTimes[m];
    return t == null || t.isEmpty ? null : ShiftMonth.hoursOf(t, const {});
  }

  /// 月統計（兩家店同一張；老闆 2026-12-02 隱城改成跟小城外一樣）：
  /// 總時數、上班天數、應休（手動）、已休（自動算）、未休／補休（自動累計）、累計特休（自動算）
  Widget _hoursSummary(ShiftMonth d, List<ShiftPerson> people) {
    final ch = _codeHours;
    String n(double? v) => v == null ? '—' : _num(v);
    // 用 V／O 的店：沒設時間的班不算時數，列出來提醒（記號 → 幾格）
    final untimed = <String, int>{};
    double hoursOf(ShiftPerson p) {
      if (ch != null) return d.hours(p.id, ch);
      var sum = 0.0;
      for (final e in (d.marks[p.id] ?? const <int, String>{}).entries) {
        final h = _markHours(e.value, e.key);
        if (h == null) {
          untimed.update(e.value, (c) => c + 1, ifAbsent: () => 1);
        } else {
          sum += h;
        }
      }
      return sum;
    }
    final hours = {for (final p in people) p.id: hoursOf(p)};
    final times = ([..._markTimes]..sort((a, b) => a.mark != b.mark ? a.mark.compareTo(b.mark) : a.weekday.compareTo(b.weekday)))
        .map((t) => '${t.mark}${t.weekday == 0 ? '' : '（${weekdayLabels[t.weekday]}）'} ${t.timeRange.replaceFirst('-', '~')}')
        .join('、');
    final how = ch != null
        ? '總時數＝整個月（含月底最後一天）'
        : '總時數＝整個月（含月底最後一天）；${AppConfig.selfSignup ? 'V' : 'V、O'} 照出勤管理的「班的時間」算（${times.isEmpty ? '還沒設' : times}），兼職時段照實際時間（過午夜算到隔天）';
    TableRow row(List<String> cells, {bool head = false, VoidCallback? onTap}) => TableRow(children: [
          for (final (i, c) in cells.indexed)
            InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                child: Text(c,
                    textAlign: i == 0 ? TextAlign.left : TextAlign.center,
                    style: TextStyle(
                        fontSize: head ? 11 : 13,
                        color: head ? AppColors.muted : null,
                        fontWeight: i == 0 && !head ? FontWeight.w600 : null)),
              ),
            ),
        ]);
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${_month.month} 月統計', style: TextStyle(color: AppColors.muted)),
        const SizedBox(height: 6),
        Table(
          columnWidths: const {0: FlexColumnWidth(1.3)},
          children: [
            row(['', '總時數', '上班\n天數', '本月\n應休', '本月\n已休', '未休\n補休', '累計\n特休'], head: true),
            for (final p in people)
              () {
                final st = d.stats[p.id] ?? const ShiftStats();
                return row([
                  p.isFull ? p.shortLabel : '${p.shortLabel}（兼）',
                  _num(hours[p.id]!),
                  '${d.workDays(p.id)}',
                  p.isFull ? n(st.shouldOff) : '—',
                  p.isFull ? '${d.offDays(p.id)}' : '—',
                  // 未休／補休自動累計（老闆 2026-12-02）：上個月底＋（應休 − 已休），手動填的優先；讀不到累計就只顯示手動填的
                  p.isFull
                      ? n(_comp == null
                          ? st.compUnused
                          : compLeaveEnd(_comp![p.id], manual: st.compUnused, shouldOff: st.shouldOff, taken: d.offDays(p.id)))
                      : '—',
                  p.isFull ? n(_leave != null ? _leave![p.id]?.balance : st.specialTotal) : '—',
                ], onTap: _canEdit && p.isFull ? () => _editStats(p, d) : null);
              }(),
          ],
        ),
        if (untimed.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
                '${untimed.entries.map((e) => '${e.key} ${e.value} 格').join('、')}沒設時間，沒算進總時數'
                // 公版在下面直接放按鈕；兩家店照舊寫去哪裡設
                '${_canEdit && !AppConfig.selfSignup ? '（到出勤管理的「班的時間」設定）' : ''}',
                style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          ),
        // 公版：沒開打卡的店沒有「出勤管理」可以去，直接在這裡設（班表頁盤點 2026-12-05）
        if (untimed.isNotEmpty && _canEdit && AppConfig.selfSignup)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () async {
                final changed = await editShiftMarkTimes(context, _store);
                if (changed && mounted) _reload(); // 「我的下一班」的時間也照新的
              },
              icon: const Icon(Icons.schedule, size: 18),
              label: const Text('設定班的時間'),
            ),
          ),
        const SizedBox(height: 4),
        InfoLine(
          icon: null,
          padding: EdgeInsets.zero,
          text: '怎麼算的',
          // 分成幾小段（第四批驗收 2026-12-03：一整段 12 行看不完）
          detail: _leave != null
              ? '$how。\n已休＝休＋指休（特休另計）；應休由老闆或店長填。\n\n未休／補休：$_compRule\n\n特休：$_leaveRule'
              : '$how。\n已休＝休＋指休（特休另計）；應休、累計特休由老闆或店長填。\n\n未休／補休：$_compRule',
        ),
      ]),
    );
  }
}

String _num(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

/// 班表人員：新增、全名／暱稱、正職／兼職、排序、隱藏、對應 App 帳號
class _PeopleScreen extends StatefulWidget {
  const _PeopleScreen({required this.storeId, required this.people, this.isOwner = false, this.myUserId, this.storeName = ''});
  final String storeId;
  final String storeName; // 匯出名冊的檔名（ops 0170，只有公版）
  final List<ShiftPerson> people;
  final bool isOwner; // 老闆：什麼都能改。店長：只能替別人對應還沒對應好的（0125）
  final String? myUserId;
  @override
  State<_PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<_PeopleScreen> {
  late List<ShiftPerson> _people = [...widget.people];
  List<ShiftAccountCandidate> _accounts = const [];
  List<ShiftLinkStore> _linkStores = const []; // 0098：我也是老闆的其他店（兩家店同一個人）
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _loadAccounts();
      _loadLinks();
    }
  }

  Future<void> _loadLinks() async {
    // 只在公版顯示（老闆 2026-11-27：隱城／小城外這一份畫面完全不變；兩店的連結照舊由後台處理）
    if (!AppConfig.selfSignup || !widget.isOwner) return;
    try {
      final l = await AppScope.of(context).repo.shiftLinkStores(widget.storeId);
      if (mounted) setState(() => _linkStores = l);
    } catch (_) {
      // 讀不到：不顯示連結
    }
  }

  /// 連到另一家店的同一個人：選店（只有一家就直接跳過）→ 選人 → 確認
  Future<void> _link(ShiftPerson p) async {
    final stores = linkableStores(p, _linkStores);
    if (stores.isEmpty) return;
    ShiftLinkStore? store = stores.length == 1 ? stores.first : null;
    store ??= await showModalBottomSheet<ShiftLinkStore>(
      context: context,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
          Text('「${p.label}」也在哪一家店上班？', style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          for (final st in stores)
            ListTile(contentPadding: EdgeInsets.zero, title: Text(st.storeName), trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pop(c, st)),
        ]),
      ),
    );
    if (store == null || !mounted) return;
    final st = store;
    final picked = await showModalBottomSheet<ShiftPerson>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
            Text('「${p.label}」在${st.storeName}的班表上是誰？', style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('連結後，兩家店不能同一天排這個人。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 8),
            if (st.people.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text('${st.storeName}的班表上還沒有人', style: TextStyle(color: AppColors.muted)),
              ),
            for (final q in linkCandidates(st))
              Builder(builder: (_) {
                final block = linkBlockReason(q, _people);
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  enabled: block == null,
                  title: Text(q.label),
                  subtitle: Text([
                    q.isFull ? '正職' : '兼職',
                    if (!q.active) '已隱藏',
                    if (block != null) block,
                  ].join('・'), style: const TextStyle(fontSize: AppType.small)),
                  onTap: () => Navigator.pop(c, q),
                );
              }),
          ]),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('「${p.label}」就是${st.storeName}的「${picked.label}」？'),
        content: const Text('連結後，兩家店不能同一天排這個人（手動排、自動排班、照片套用都會擋）。之後可以解除。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('連結')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppScope.of(context).repo.linkShiftPeople(p.id, picked.id);
      if (!mounted) return;
      showMessage(context, '連結好了：「${p.label}」也在${st.storeName}上班');
      await _reloadPeople();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _unlink(ShiftPerson p, ShiftLinkPeer peer) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('解除「${p.label}」和${peer.storeName}「${peer.person.label}」的連結？'),
        content: const Text('解除後兩家店會當成不同的人，可能同一天都排到他。已經排好的班不會變。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('解除')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      // 解除另一家店那一邊：這家店的人如果同時連到第三家店，那邊的連結不受影響
      await AppScope.of(context).repo.unlinkShiftPerson(peer.person.id);
      if (!mounted) return;
      showMessage(context, '已解除連結');
      await _reloadPeople();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _loadAccounts() async {
    try {
      final a = await AppScope.of(context).repo.shiftAccountCandidates(widget.storeId);
      if (mounted) setState(() => _accounts = a);
    } catch (_) {
      // 讀不到（資料庫還沒更新）：不顯示指定帳號
    }
  }

  String? _accountName(ShiftPerson p) => p.userId == null
      ? null
      : (_accounts.where((a) => a.userId == p.userId).firstOrNull?.name ?? '已對應的帳號');

  String _personLabelOf(String? id, String? fallback) =>
      _people.where((x) => x.id == id).firstOrNull?.label ?? fallback ?? '';

  /// 店長不能動的：自己的帳號、自己對應的那個人
  bool _mine(ShiftPerson p) => !widget.isOwner && p.userId != null && p.userId == widget.myUserId;

  Future<void> _reloadPeople() async {
    final d = await AppScope.of(context).repo.shiftMonth(widget.storeId, DateTime.now());
    if (mounted) setState(() => _people = d.people);
    await Future.wait([_loadAccounts(), _loadLinks()]);
  }

  /// 替這個人指定 App 帳號。老闆指定、店長替別人指定都直接生效；已經對應好的要改只有老闆（0125）
  Future<void> _assign(ShiftPerson p) async {
    const none = '\u0000';
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
            Text('「${p.label}」是哪一個 App 帳號？', style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
                widget.isOwner
                    ? '指定好就生效：那個人登入後直接是自己，可以打卡、看自己的出勤和薪資單。'
                    : '指定好就生效：那個人登入後直接是自己。對應好之後要改，請找老闆。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 8),
            for (final a in _accounts)
              Builder(builder: (_) {
                final elsewhere = a.personId != null && a.personId != p.id;
                final block = widget.isOwner
                    ? null
                    : a.userId == widget.myUserId
                        ? '自己的帳號要請老闆對應'
                        : elsewhere && a.verified
                            ? '已經對應到「${_personLabelOf(a.personId, a.personName)}」，要改請找老闆'
                            : null;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  enabled: block == null,
                  selected: a.userId == p.userId,
                  title: Text(a.name.isEmpty ? '（沒有名字）' : a.name),
                  subtitle: Text([
                    roleLabel(roleFrom(a.role)),
                    if (block != null) block,
                    if (block == null && elsewhere) '目前是「${_personLabelOf(a.personId, a.personName)}」，改指定會解除那邊',
                    if (a.personId == p.id) a.verified ? '目前就是這個帳號' : '目前就是這個帳號（還沒生效，點一下確認）',
                  ].join('・'), style: const TextStyle(fontSize: AppType.small)),
                  onTap: () => Navigator.pop(c, a.userId),
                );
              }),
            if (p.userId != null && (widget.isOwner || !p.userVerified))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.link_off),
                title: const Text('不指定（解除）'),
                onTap: () => Navigator.pop(c, none),
              ),
          ]),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    if (!widget.isOwner && picked != none) {
      final acc = _accounts.where((a) => a.userId == picked).firstOrNull?.name ?? '';
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('「${p.label}」就是帳號「$acc」？'),
          content: const Text('確定後馬上生效：這個帳號看得到這個人的出勤、薪資單和個人資料。對應好之後只有老闆能改。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('確定')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    try {
      await AppScope.of(context).repo.assignShiftAccount(p.id, picked == none ? null : picked);
      if (!mounted) return;
      showMessage(context, picked == none ? '已解除「${p.label}」的帳號' : '對應好了，「${p.label}」登入後就是自己');
      await _reloadPeople();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 修改人員的對話框裡：「也在 ○○ 上班：某某」＋解除；還能連的店有「另一家店也是這個人」
  List<Widget> _linkSection(BuildContext dialog, ShiftPerson p) {
    final peers = linkedPeers(p, _linkStores);
    final canLink = linkableStores(p, _linkStores).isNotEmpty;
    return [
      for (final peer in peers)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(children: [
            Icon(Icons.link, size: 18, color: AppColors.muted),
            const SizedBox(width: 8),
            Expanded(child: Text('也在${peer.storeName}上班：${peer.person.label}', style: const TextStyle(fontSize: AppType.small))),
            TextButton(
              onPressed: () {
                Navigator.pop(dialog, false);
                _unlink(p, peer);
              },
              child: const Text('解除連結'),
            ),
          ]),
        ),
      if (canLink)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.add_link, size: 18),
            label: Text(peers.isEmpty ? '另一家店也是這個人' : '還有別家店也是這個人'),
            onPressed: () {
              Navigator.pop(dialog, false);
              _link(p);
            },
          ),
        ),
    ];
  }

  Future<void> _edit(ShiftPerson? p) async {
    final name = TextEditingController(text: p?.name ?? '');
    final full = TextEditingController(text: p?.fullName ?? '');
    final order = TextEditingController(text: '${p?.sortOrder ?? (_people.length + 1) * 10}');
    var kind = p?.kind ?? 'full';
    final role = TextEditingController(text: p?.roleCode ?? '');
    var active = p?.active ?? true;
    String? errName;
    // 已經對應好的：店長不能改；店長自己那一列也不能動
    final locked = p != null && !widget.isOwner && (p.userVerified || _mine(p));
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(p == null ? (AppConfig.selfSignup ? '新增員工' : '新增人員') : '修改 ${p.label}'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: full,
                  maxLength: 40,
                  onChanged: (_) => errName == null ? null : set(() => errName = null),
                  decoration: InputDecoration(
                      labelText: '全名', hintText: '例：王小明', helperText: '班表、薪資單都用全名', errorText: errName)),
              TextField(
                  controller: name,
                  maxLength: 20,
                  decoration: const InputDecoration(
                      labelText: '暱稱', helperText: '班表照片辨識、排班用；畫面上一律顯示全名', helperMaxLines: 3)),
              SegmentedButton<String>(
                segments: const [ButtonSegment(value: 'full', label: Text('正職')), ButtonSegment(value: 'part', label: Text('兼職'))],
                selected: {kind},
                onSelectionChanged: (v) => set(() => kind = v.first),
              ),
              TextField(
                  controller: role,
                  maxLength: 10,
                  decoration: InputDecoration(
                      labelText: '職務／班別（選填）', helperText: AppConfig.selfSignup ? '例：吧台、外場' : '例：B、R', helperMaxLines: 2)),
              // 公版改成在名單上長按拖曳（修改清單 #40），這一格只留給兩家店
              if (!AppConfig.selfSignup)
                TextField(
                    controller: order,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '排在第幾個', helperText: '數字小的排在班表上面', helperMaxLines: 2)),
              if (p != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('顯示在班表'),
                  value: active,
                  onChanged: (v) => set(() => active = v),
                ),
              if (p != null && _accounts.isNotEmpty && !locked)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.how_to_reg_outlined, size: 18),
                    label: Text(p.userId == null
                        ? sw('對應 App 帳號')
                        : 'App 帳號：${_accountName(p)}${p.userVerified ? '（改指定）' : '（還沒生效，點這裡確認）'}'),
                    onPressed: () {
                      Navigator.pop(c, false);
                      _assign(p);
                    },
                  ),
                ),
              if (p != null && widget.isOwner && _linkStores.isNotEmpty) ..._linkSection(c, p),
              if (locked)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                        _mine(p) ? '這是你自己：你的 App 帳號由老闆對應' : 'App 帳號：${_accountName(p)}（要改請找老闆）',
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                  ),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(
                onPressed: () {
                  // 兩格都空白：留在視窗裡說要填什麼（原本視窗直接關掉、什麼都沒存）
                  if (full.text.trim().isEmpty && name.text.trim().isEmpty) {
                    set(() => errName = '請填全名');
                    return;
                  }
                  Navigator.pop(c, true);
                },
                child: const Text('儲存')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    // 只填全名的：暱稱先用全名（暱稱一定要有，班表照片辨識、排班靠它）
    final nick = name.text.trim().isEmpty ? full.text.trim() : name.text.trim();
    if (nick.isEmpty) return;
    final repo = AppScope.of(context).repo;
    final np = ShiftPerson(
        id: p?.id ?? '',
        name: nick.length > 20 ? nick.substring(0, 20) : nick,
        fullName: full.text.trim().isEmpty ? null : full.text.trim(),
        kind: kind,
        sortOrder: int.tryParse(order.text) ?? 0,
        hireDate: p?.hireDate,
        active: active,
        roleCode: role.text.trim().isEmpty ? null : role.text.trim(),
        userId: p?.userId);
    try {
      await repo.saveShiftPerson(widget.storeId, np, isNew: p == null);
      final d = await repo.shiftMonth(widget.storeId, DateTime.now());
      if (mounted) setState(() => _people = d.people);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 拖曳排序（公版）：照新的順序重編 10、20、30…，只存有變的人；正職一定排在兼職前面（名單本來就這樣排）
  bool _reordering = false; // 上一次拖曳還在存：先不接下一次（Codex P2：存到一半的順序跟資料庫對不上）
  bool _orderStale = false; // 存到一半失敗又重讀不到：重新打開這一頁之前不能再拖

  Future<void> _reorder(int from, int to) async {
    if (to > from) to -= 1;
    if (to == from) return;
    if (_reordering) {
      showMessage(context, '上一次調整的順序還在存，請稍等再拖');
      return;
    }
    if (_orderStale) {
      showMessage(context, '順序可能只存了一半，請重新打開這一頁再拖', error: true);
      return;
    }
    final next = [..._people];
    next.insert(to, next.removeAt(from));
    final firstPart = next.indexWhere((p) => !p.isFull);
    if (firstPart >= 0 && next.skip(firstPart).any((p) => p.isFull)) {
      showMessage(context, '正職排在兼職前面，請在同一組裡拖');
      return;
    }
    final before = _people;
    setState(() {
      _people = next;
      _reordering = true;
    });
    final repo = AppScope.of(context).repo;
    try {
      for (final (i, p) in next.indexed) {
        final order = (i + 1) * 10;
        if (p.sortOrder == order) continue;
        await repo.saveShiftPerson(
            widget.storeId,
            ShiftPerson(
                id: p.id,
                name: p.name,
                fullName: p.fullName,
                kind: p.kind,
                sortOrder: order,
                hireDate: p.hireDate,
                active: p.active,
                roleCode: p.roleCode,
                userId: p.userId,
                userVerified: p.userVerified, // 示範版會照這個存：不帶的話拖一下帳號就變成還沒生效（Codex P2）
                linkId: p.linkId));
      }
      final d = await repo.shiftMonth(widget.storeId, DateTime.now());
      if (mounted) setState(() => _people = d.people);
    } catch (e) {
      if (!mounted) return;
      showMessage(context, friendlyError(e), error: true);
      // 可能存了一半：照資料庫重讀；讀不到才放回拖之前的樣子
      try {
        final d = await repo.shiftMonth(widget.storeId, DateTime.now());
        if (mounted) setState(() => _people = d.people);
      } catch (_) {
        // 連重讀都失敗：畫面上的順序可能跟資料庫對不上，先不接受下一次拖曳（Codex P2）
        if (mounted) {
          setState(() {
            _people = before;
            _orderStale = true;
          });
        }
      }
    } finally {
      if (mounted) setState(() => _reordering = false);
    }
  }

  /// 班表人員一列（公版可以長按拖曳，兩家店照舊）
  Widget _personTile(ShiftPerson p) => ListTile(
        title: Text(p.label, style: TextStyle(color: p.active ? null : AppColors.muted)),
        subtitle: Text(
            [
              p.isFull ? '正職' : '兼職',
              if (p.roleCode != null) p.roleCode!,
              if (!p.active) '已隱藏',
              if (linkSummary(p, _linkStores) case final l?) l,
              if (p.fullName == null) '沒填全名',
              p.userId == null
                  ? sw('還沒對應 App 帳號')
                  : p.userVerified
                      ? 'App 帳號：${_accountName(p)}'
                      : 'App 帳號：${_accountName(p)}（還沒生效）',
            ].join('・'),
            style: TextStyle(
                fontSize: AppType.small,
                color: p.active && (p.userId == null || !p.userVerified) ? AppColors.warn : null)),
        trailing: const Icon(Icons.chevron_right),
        // 拖曳的順序還在存：先不開修改（存順序會一起送這個人的資料，同時改會被蓋掉；Codex P2）
        onTap: _reordering ? null : () => _edit(p),
      );

  Future<void> _openImport() async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => StaffImportScreen(storeId: widget.storeId, storeName: widget.storeName)));
    if (changed != true || !mounted) return;
    final repo = AppScope.of(context).repo;
    try {
      final d = await repo.shiftMonth(widget.storeId, DateTime.now());
      if (mounted) setState(() => _people = d.people);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _people.where((p) => p.active).toList();
    final noAccount = active.where((p) => p.userId == null || !p.userVerified).length;
    final noFull = active.where((p) => p.fullName == null).length;
    return Scaffold(
      appBar: AppBar(title: const Text('班表人員'), actions: [
        // 員工名冊搬家（ops 0170）：只有公版有入口；隱城／小城外這一份畫面不變
        if (AppConfig.selfSignup)
          appBarAction(icon: Icons.import_export, label: '匯入匯出', tooltip: '匯入、匯出員工名冊', onPressed: _openImport),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _reordering ? null : () => _edit(null),
        icon: const Icon(Icons.person_add_alt_1),
        // 公版跟員工資料的新增按鈕叫一樣的名字（第四批驗收 2026-12-03：同一份名單兩個叫法）
        label: Text(AppConfig.selfSignup ? '新增員工' : '新增人員'),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
        // 三份名單各是什麼（公版試用報告 2026-12-02：成員、員工、班表人員分不清）
        if (AppConfig.selfSignup)
          const InfoLine(
            icon: Icons.info_outline,
            text: '班表人員＝排班、打卡、薪資用的名單',
            detail: '不用 App 的兼職也可以放進來，店裡的平板照樣能用密碼打卡。要讓他用自己的手機看出勤、薪資單，'
                '點他「連結手機帳號」；帳號在「更多 → 成員管理」邀請。電話、薪資、身分資料在「員工資料」，名單跟這裡是同一份。',
          ),
        if (noAccount > 0 || noFull > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: SectionCard(
              child: Row(children: [
                Icon(Icons.info_outline, color: AppColors.warn),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                      [
                        if (noAccount > 0) sw('$noAccount 位還沒對應 App 帳號（平板照樣能打卡；對應之後，他的手機才看得到自己的出勤、薪資單）'),
                        if (noFull > 0) '$noFull 位還沒填全名',
                      ].join('\n'),
                      style: const TextStyle(fontSize: AppType.small)),
                ),
              ]),
            ),
          ),
        // 公版：長按拖曳調整順序（修改清單 #40）；兩家店照舊在人名裡改「排在第幾個」
        if (AppConfig.selfSignup && _people.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 2),
            child: Text('長按人名可以拖曳調整順序（正職排在兼職前面）',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
        if (AppConfig.selfSignup)
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorder: _reorder,
            children: [
              for (final (i, p) in _people.indexed)
                ReorderableDelayedDragStartListener(key: ValueKey(p.id), index: i, child: _personTile(p)),
            ],
          )
        else
          for (final p in _people) _personTile(p),
        const SizedBox(height: 8),
        Text(
            '人員不會被刪除（避免舊班表對不上）；不用了就關掉「顯示在班表」。\n'
            '每個人的 App 帳號在這裡對應一次（點人名），員工登入後就不用再自己選名字。'
            '${widget.isOwner ? '' : '店長可以替別人對應；自己的、已經對應好要改的，請找老闆。'}',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      ]),
    );
  }
}

/// 照片辨識草稿：整月預覽（跟目前班表不同的格子框起來）→ 套用或捨棄（0070）
class _DraftScreen extends StatefulWidget {
  const _DraftScreen(
      {required this.storeId,
      required this.month,
      required this.current,
      required this.draft,
      required this.repo,
      required this.markBg});
  final String storeId;
  final DateTime month;
  final ShiftMonth current;
  final ShiftDraft draft;
  final Repository repo;
  final Color? Function(String?) markBg;
  @override
  State<_DraftScreen> createState() => _DraftScreenState();
}

class _DraftScreenState extends State<_DraftScreen> {
  bool _busy = false;

  ShiftDraft get _d => widget.draft;
  int get _days => DateTime(widget.month.year, widget.month.month + 1, 0).day;

  String? _now(String name, int day) {
    final p = widget.current.people.where((x) => x.name == name).firstOrNull;
    return p == null ? null : widget.current.mark(p.id, day);
  }

  /// 跟目前班表不同的格子數（含目前有、照片上沒有的）
  int get _changed {
    var n = 0;
    final names = {..._d.entries.keys, ...widget.current.people.map((p) => p.name)};
    for (final name in names) {
      for (var day = 1; day <= _days; day++) {
        if ((_d.entries[name]?[day]) != _now(name, day)) n++;
      }
    }
    return n;
  }

  List<String> get _newPeople =>
      [for (final p in _d.people) if (!widget.current.people.any((x) => x.name == p.name)) p.name];

  /// 目前有排班、但照片上沒有的人（套用後這個月會變空白）
  List<String> get _dropped => [
        for (final p in widget.current.people)
          if ((widget.current.marks[p.id] ?? const {}).isNotEmpty && !_d.entries.containsKey(p.name)) p.name
      ];

  Future<void> _apply() async {
    // 資料庫會擋「指休那天排上班」「另一家店那天有班」，一格被擋整月都不會套用（0113）：先列出來
    setState(() => _busy = true);
    List<String>? conflicts;
    try {
      final setup = await widget.repo.shiftPlanSetup(widget.storeId, widget.month);
      conflicts = draftConflicts(month: widget.month, entries: _d.entries, people: widget.current.people, setup: setup);
    } catch (_) {
      conflicts = null; // 讀不到就交給資料庫擋
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (conflicts != null && conflicts.isNotEmpty) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('有 ${conflicts!.length} 格不能排上班'),
          content: SingleChildScrollView(
            child: Text('${conflicts.take(20).map((t) => '・$t').join('\n')}'
                '${conflicts.length > 20 ? '\n…還有 ${conflicts.length - 20} 格' : ''}\n\n'
                '照片上這幾天排了上班。請先到「填指休」把那天拿掉，或跟另一家店確認改班，再回來套用。'),
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
        ),
      );
      return;
    }
    final hasData = widget.current.marks.values.any((m) => m.isNotEmpty);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('套用到 ${widget.month.month} 月班表？'),
        content: Text([
          if (hasData) '${widget.month.month} 月目前的班會整個換成照片上的內容（$_changed 格不同）。'
          else '會把照片上的 ${_d.cellCount} 格排進 ${widget.month.month} 月班表。',
          if (_newPeople.isNotEmpty) '會新增班表人員：${_newPeople.join('、')}。',
          if (_dropped.isNotEmpty) '${_dropped.join('、')} 不在照片上，這個月的班會清空。',
          '套用後還是可以點格子修改。',
        ].join('\n\n')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('套用')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await widget.repo.applyShiftDraft(_d);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  Future<void> _dismiss() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('捨棄這份草稿？'),
        content: const Text('班表不會變動，照片會留著。之後再加照片或刪照片，會重新辨識一次。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('捨棄')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await widget.repo.dismissShiftDraft(_d.id);
      if (mounted) Navigator.pop(context, false);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  Widget _cell(String? text, {Color? bg, bool changed = false, bool header = false, double w = 44}) => Container(
        width: w,
        height: header ? 36 : 34,
        margin: const EdgeInsets.all(1),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppRadius.xs),
          border: changed ? Border.all(color: AppColors.primary, width: 2) : null,
        ),
        child: Text(text ?? '',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: header ? 11 : (text != null && text.length > 4 ? 9 : 12), height: 1.1)),
      );

  @override
  Widget build(BuildContext context) {
    final wd = DateFormat('E', 'zh_TW');
    final full = _d.people.where((p) => p.kind == 'full').toList();
    final part = _d.people.where((p) => p.kind != 'full').toList();
    Widget row(ShiftDraftPerson p) => Row(children: [
          _cell(p.name, w: 64),
          for (var day = 1; day <= _days; day++)
            _cell(
              (_d.entries[p.name]?[day])?.replaceFirst('-', '\n'),
              bg: widget.markBg(_d.entries[p.name]?[day]),
              changed: (_d.entries[p.name]?[day]) != _now(p.name, day),
            ),
        ]);
    return Scaffold(
      appBar: AppBar(title: Text('${widget.month.month} 月班表草稿')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        Text(
            '依 ${_d.photoCount ?? widget.current.photos.length} 張照片讀出 ${_d.cellCount} 格。'
            '${widget.current.marks.values.any((m) => m.isNotEmpty) ? '框起來的是跟目前班表不同的格子（$_changed 格）。' : ''}'
            '文字辨識可能讀錯，請對照照片看過再套用。',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        if (_d.warnings.isNotEmpty) ...[
          const SizedBox(height: 10),
          SectionCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('要特別看的地方', style: TextStyle(color: AppColors.warn, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              for (final w in _d.warnings)
                Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('・$w', style: const TextStyle(fontSize: AppType.small))),
            ]),
          ),
        ],
        if (_newPeople.isNotEmpty || _dropped.isNotEmpty) ...[
          const SizedBox(height: 10),
          if (_newPeople.isNotEmpty) Text('新的人（套用時自動加進班表人員）：${_newPeople.join('、')}', style: const TextStyle(fontSize: AppType.small)),
          if (_dropped.isNotEmpty)
            Text('照片上沒有、這個月會清空：${_dropped.join('、')}', style: TextStyle(fontSize: AppType.small, color: AppColors.warn)),
        ],
        const SizedBox(height: 12),
        SectionCard(
          padding: const EdgeInsets.all(6),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                _cell('', w: 64, header: true),
                for (var day = 1; day <= _days; day++)
                  _cell('$day\n${wd.format(DateTime(widget.month.year, widget.month.month, day))}', header: true),
              ]),
              if (_d.notes.isNotEmpty)
                Row(children: [
                  _cell('備註', w: 64),
                  for (var day = 1; day <= _days; day++)
                    _cell(_d.notes[day], bg: _d.notes[day] == null ? null : AppColors.primary.withValues(alpha: 0.15)),
                ]),
              for (final p in full) row(p),
              if (part.isNotEmpty) const SizedBox(height: 6),
              for (final p in part) row(p),
            ]),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (i, ph) in widget.current.photos.indexed)
            ActionChip(
              avatar: const Icon(Icons.image_outlined, size: 18),
              label: Text('看照片 ${i + 1}'),
              onPressed: () => showStoragePhoto(context, ph.path),
            ),
        ]),
        const SizedBox(height: 20),
        Row(children: [
          Expanded(
            child: OutlinedButton(onPressed: _busy ? null : _dismiss, child: const Text('捨棄')),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: FilledButton(
              onPressed: _busy ? null : _apply,
              child: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text('套用到 ${widget.month.month} 月班表'),
            ),
          ),
        ]),
      ]),
    );
  }
}
