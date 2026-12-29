import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/biz_time.dart' show bizMinute;
import '../data/comp_leave.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/next_shift.dart';
import '../data/schedule_month_memory.dart';
import '../data/store_hours.dart';
import '../data/repository.dart';
import '../data/schedule_health.dart';
import '../data/schedule_week.dart';
import '../data/shift_off_rules.dart';
import '../data/shift_photo_upload.dart';
import '../data/shift_marks.dart';
import '../data/store_features.dart';
import '../services/clock.dart';
import '../services/slip_scan.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'attendance_check_screen.dart' show editShiftMarkTimes;
import 'attendance_screen.dart';
import 'shift_history_screen.dart';
import 'shift_plan_screen.dart';
import 'shift_people_screen.dart';
import 'staff_leave_todo.dart';
import 'staff_screen.dart';
import '../data/saas_words.dart';
import '../widgets/follow_biz_day.dart';
import '../widgets/read_only.dart';
import '../widgets/special_leave_sheet.dart';
import '../data/schedule_publish.dart';

/// 班表（隱城、小城外）：一週一張表；最下面是每天人力。
/// 隱城：記號 V／休／指休／O，正職看「本週休」、兼職看「本週上班」。
/// 小城外：班別代碼 B／BH／RBK、休、指休；兼職填時段；以時數統計。
/// 老闆／店長可點格子改班、點日期加備註、管理人員、填統計數字、上傳原始班表照片。
class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key, required this.membership, this.allowWeekView, this.attendanceMembership});
  final Membership membership;
  /// 調過開關的人（ops 0275）：打卡卡片照「打卡管理」那一塊的身分，不照班表的（Codex 2026-12-16）
  final Membership? attendanceMembership;
  /// 有沒有「月／週」切換（修改清單 #52：只在公版；測試可以直接打開）
  final bool? allowWeekView;
  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

const _offColor = Color(0xFFE0A34A);
const _assignedColor = Color(0xFFE5735F);

/// 班表格子的底色（設定頁打開「班別與上班時間」也用同一套，修改清單 #31）
Color? scheduleMarkBg(String? m) => _markBg(m);

Color? _markBg(String? m) => switch (m) {
      '休' => _offColor.withValues(alpha: 0.40), // 2026-10-29：降低飽和度，保留紙本班表的顏色辨識
      '指休' => _assignedColor.withValues(alpha: 0.40),
      '特休' => const Color(0xFFC0392B).withValues(alpha: 0.50), // 照老闆紙本班表的紅色（0072）
      '病假' => const Color(0xFF4F9D8F).withValues(alpha: 0.45), // 請假（ops 0367）：跟休假的黃、橘、紅分開
      '事假' => const Color(0xFF8A7BB5).withValues(alpha: 0.45),
      'O' => AppColors.primary.withValues(alpha: 0.35),
      // 顏色照老闆班別表：R 白、R1 灰、RBK 粉紫、B 系藍、BHP 系黃
      // 淺色模式：米白底上淺灰看不見，換深一點的灰（程式審查 2026-12-08）
      'R' => AppColors.p.brightness == Brightness.light
          ? const Color(0xFF8A8478).withValues(alpha: 0.22)
          : const Color(0xFFE8E8E8).withValues(alpha: 0.30),
      'R1' => AppColors.p.brightness == Brightness.light
          ? const Color(0xFF8A8478).withValues(alpha: 0.40)
          : const Color(0xFFB0B0B0).withValues(alpha: 0.45),
      'RBK' => const Color(0xFFC77DB0).withValues(alpha: 0.55),
      'B' || 'BP' || 'BP+' || 'BH' || 'BH-' => const Color(0xFF6F9BE0).withValues(alpha: 0.50),
      'BHP' || 'BHP-' => const Color(0xFFF2C94C).withValues(alpha: 0.55),
      _ when m != null && ShiftMonth.isRange(m) => AppColors.primary.withValues(alpha: 0.22),
      // 自己新增的班別（0075）：跟 B 系同色
      _ when m != null && m != 'V' && RegExp(r'^[A-Z][A-Z0-9]{0,3}[+-]?$').hasMatch(m) => const Color(0xFF6F9BE0).withValues(alpha: 0.40),
      _ => null,
    };

const _markLabel = {'V': '上班', '休': '休假', '指休': '指定休', '特休': '特休', '病假': '病假', '事假': '事假', 'O': 'O'};
/// 格子裡顯示的字：時段拆成兩行
String _cellText(String? m) => m == null ? '' : (ShiftMonth.isRange(m) ? m.replaceFirst('-', '\n') : m);

/// 班表一欄（一天）。月檢視：這個月以外的日子 [day] 是 null（空欄）。
/// 週檢視（公版，修改清單 #52）：跨到另一個月的日子 [other]＝true，記號從那個月的班表來。
class _Col {
  const _Col(this.date, this.day, this.data, this.setup, {this.other = false});
  final DateTime? date;
  final int? day; // [data] 那個月的第幾天
  final ShiftMonth? data;
  final ShiftPlanSetup? setup;
  final bool other;
  bool get ok => day != null && data != null;
}

const _weekViewPref = 'schedule_week_view';


class _ScheduleScreenState extends State<ScheduleScreen> with FollowBizDay {
  // 營業日那個月（每月 1 號凌晨 6 點前還在上個月最後一天的班：先看到那個月、「今天」卡片才在）
  late DateTime _month = scheduleStartMonth(widget.membership.storeId);
  int _week = 0; // 第幾週（0 起算，以週日為一週開始）
  // 公版：週檢視（修改清單 #52，老闆 2026-12-07）：一週七天排滿、跨月也一樣，左右切上一週／下一週。
  // 跨月時另一個月的班表放在 [_spill]；點那個月的格子會先把那個月換成主要的月份（_month），改班照原本的流程。
  bool _weekView = false;
  bool _hasDraft = false;
  int _statusRead = 0;
  int _draftRead = 0;
  DateTime? _focusDay;
  final _weekCard = GlobalKey();
  DateTime _weekStart = sundayOf(bizToday());
  ShiftMonth? _spill;
  ShiftPlanSetup? _spillSetup;
  late Future<ShiftMonth> _future;
  ShiftMonth? _data;
  ShiftPlanSetup? _setup; // 每天要幾人、指休等（讀不到就是 null，不影響看班表）
  Map<String, SpecialLeave>? _leave; // 特休自動算（ops 0138；null＝資料庫還沒更新，照舊手動填）
  // 還沒設定特休的正職（ops 0363）：到職滿半年、App 卻是後來才開始算的，月統計下面提醒
  List<SpecialLeaveHint> _leaveHints = const [];
  // V／O 的時間（ops 0127「班的時間」）：用 V／O 記號的店（隱城），月統計的總時數照它算（老闆 2026-12-02）
  List<ShiftMarkTime> _markTimes = const [];
  // 營業時間（BIZ-1218 #10，只在公版）：班表標出營業時間內沒人上班的時段；讀不到就不標
  StoreHours? _hours;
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
  bool get _allowWeek => widget.allowWeekView ?? AppConfig.selfSignup;
  bool _legendOpen = true;
  static const _legendKey = 'schedule_legend_open';

  Future<void> _readLegend() async {
    try {
      final v = (await SharedPreferences.getInstance()).getBool(_legendKey);
      if (mounted && v == false) setState(() => _legendOpen = false);
    } catch (_) {}
  }

  void _toggleLegend() {
    setState(() => _legendOpen = !_legendOpen);
    SharedPreferences.getInstance().then((p) => p.setBool(_legendKey, _legendOpen)).ignore();
  }

  bool _isMe(ShiftPerson p) => p.userId != null && p.userId == _repo.currentUserId;

  // 我的下一班（第 5 批 D-14）：不管正在看哪個月，都從今天往後找；這個月沒有了就看下個月
  NextShift? _next;
  int _nextRead = 0;

  String? _rangeOf(String mark, DateTime day) => ShiftMonth.isRange(mark)
      ? mark
      : (mark == 'V' || mark == 'O') ? markTimeOn(_markTimes, mark, day) : _codeTimes[mark];

  Future<void> _loadNext(ShiftMonth shown) async {
    final gen = ++_nextRead;
    final me = _repo.currentUserId;
    final today = bizToday();
    final n = taipeiNow();
    final minute = bizMinute(n.hour * 60 + n.minute);
    NextShift? found;
    if (me != null) {
      try {
        for (final m in [DateTime(today.year, today.month), DateTime(today.year, today.month + 1)]) {
          final d = m.year == shown.month.year && m.month == shown.month.month ? shown : await _repo.shiftMonth(_store, m);
          final p = d.people.where((x) => _isMe(x) && x.active).firstOrNull;
          if (p == null) break; // 沒有連結到班表的人（老闆、打卡平板）不列
          final x = nextShiftIn(d, p.id, from: today, nowMinute: minute, rangeOf: _rangeOf);
          if (x == null) continue;
          final st = await _repo.shiftMonthStatus(_store, m).then<ShiftMonthStatus?>((v) => v, onError: (_) => null);
          found = NextShift(day: x.day, mark: x.mark, range: x.range, unpublished: st != null && !st.published);
          break;
        }
      } catch (_) {
        return; // 讀不到就照舊，不擋班表
      }
    }
    if (mounted && gen == _nextRead) setState(() => _next = found);
  }

  /// 班表最上面那一張：下一班、這個月排了幾天幾小時
  Widget _nextCard(ShiftMonth d) {
    final x = _next!;
    final me = d.people.where(_isMe).firstOrNull;
    final name = _labels[x.mark];
    final hours = me == null ? null : _personHours(d, me);
    final days = me == null ? 0 : d.workDays(me.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SectionCard(
        key: const Key('my-next-shift'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.event_available_outlined, color: AppColors.primary, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('你的下一班', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 2),
              Text(
                  '${nextShiftDay(x.day, bizToday())}${shiftAfterMidnight(x.range) ? '過了半夜' : ''}　${shiftSpanText(x.range)}'
                  '${name != null ? ' $name' : x.range == null ? '上班' : ''}',
                  style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading, fontFeatures: tabular)),
              if (x.unpublished)
                Text('${x.day.month} 月班表還沒公布，可能還會改', style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
              if (days > 0) ...[
                const SizedBox(height: 4),
                Text('${d.month.month} 月排了 $days 天${hours == null || hours <= 0 ? '' : '・${_num(hours)} 小時'}',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontFeatures: tabular)),
              ],
            ]),
          ),
        ]),
      ),
    );
  }

  /// 一個人這個月排了幾小時；有沒設時間的班（V 沒填時段）就回 null，不寫少算的數字
  double? _personHours(ShiftMonth d, ShiftPerson p) {
    if (_codeHours case final ch?) return d.hours(p.id, ch);
    var sum = 0.0;
    for (final e in (d.marks[p.id] ?? const <int, String>{}).entries) {
      final h = _markHours(e.value, e.key);
      if (h == null) return null;
      sum += h;
    }
    return sum;
  }
  bool get _photoApi => _photoAi == 'api';
  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  ShiftOptions? get _opts => _data?.options;
  List<String> get _marks => storeMarks(_store, _opts);
  /// 兼職時段選項（0075：兩家店都有，可自己新增刪除）
  List<String> get _ranges => storeRanges(_store, _opts);
  /// 以時數統計（小城外）：null 表示看天數（隱城）
  Map<String, double>? get _codeHours => storeCodeHours(_store, _opts);
  Map<String, String> get _codeTimes => storeCodeTimes(_store, _opts);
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
  String _markDesc(String m) => switch (_codeTimes[m]) { final t? => shiftSpanText(t, dash: '~'), _ => _markLabel[m] ?? m };

  @override
  void initState() {
    super.initState();
    settingsChanged.addListener(_onSettingsChanged);
    if (AppConfig.selfSignup) _readLegend();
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
      _week = _weekOf(bizToday()); // 停在別的月份（上面記住的）＝第一週
      _future = _load();
      if (_allowWeek) _loadViewPref();
    }
  }

  /// 上次用週檢視就照舊打開週檢視（記在這支手機）
  Future<void> _loadViewPref() async {
    try {
      final on = (await SharedPreferences.getInstance()).getBool(_weekViewPref) ?? false;
      if (on && mounted && !_weekView) _setWeekView(true, save: false);
    } catch (_) {}
  }

  /// 切換月／週檢視
  void _setWeekView(bool on, {bool save = true}) {
    if (on == _weekView) return;
    setState(() {
      _weekView = on;
      if (on) {
        // 從目前看的那一週開始
        final w = _weeks()[_week.clamp(0, _weeks().length - 1)];
        _weekStart = sundayOf(DateTime(_month.year, _month.month, w.$1));
      } else {
        final first = weekTouches(_weekStart, _month) && _weekStart.month == _month.month && _weekStart.year == _month.year
            ? _weekStart
            : DateTime(_month.year, _month.month, 1);
        _week = _weekOf(first);
      }
    });
    if (on) _ensureSpill();
    if (save) {
      SharedPreferences.getInstance().then((p) => p.setBool(_weekViewPref, on)).catchError((_) => false);
    }
  }

  /// 週檢視跨月：讀另一個月的班表（已經讀過就不再讀）
  Future<void> _ensureSpill() async {
    final sm = _weekView ? spillMonthOf(_weekStart, _month) : null;
    if (sm == null) return;
    if (_spill != null && _spill!.month.year == sm.year && _spill!.month.month == sm.month) return;
    final m = _month, ws = _weekStart;
    try {
      final r = await Future.wait<Object?>([
        _repo.shiftMonth(_store, sm),
        // 公休那天當 0 人（跟主要月份一樣，程式審查 2026-12-08：週檢視跨月公休日被標成缺人）
        shiftPlanSetupWithHours(_repo, _store, sm).then<ShiftPlanSetup?>((v) => v, onError: (_) => null),
      ]);
      if (!mounted || m != _month || ws != _weekStart) return;
      setState(() {
        _spill = r[0] as ShiftMonth;
        _spillSetup = r[1] as ShiftPlanSetup?;
      });
    } catch (_) {} // 讀不到另一個月：那幾天先空著，不擋這個月
  }

  /// 週檢視：上一週／下一週
  void _moveWeek(int n) {
    final ws = DateTime(_weekStart.year, _weekStart.month, _weekStart.day + 7 * n);
    final keep = weekTouches(ws, _month);
    setState(() {
      _swapFrom = keep ? _swapFrom : null;
      _weekStart = ws;
      if (!keep) {
        // 這週已經不在原本的月份：換成這週開始的那個月（另一個月剛好是讀過的那一個就直接拿來用）
        final nm = DateTime(ws.year, ws.month);
        final reuse = _spill != null && _spill!.month.year == nm.year && _spill!.month.month == nm.month;
        final oldData = _data, oldSetup = _setup;
        _month = nm;
        _pub = null;
        _hasDraft = false;
        rememberScheduleMonth(_store, nm);
        _data = reuse ? _spill : null;
        _setup = reuse ? _spillSetup : null;
        _spill = oldData;
        _spillSetup = oldSetup;
        _leave = null;
        _comp = null;
        _week = _weekOf(ws.month == nm.month ? ws : nm);
      }
    });
    if (keep) {
      _ensureSpill();
    } else {
      _reload();
    }
  }

  /// 這一週跨到兩個月：薪資按鈕、月統計看的是其中一個月，寫出來、可以直接換
  /// （原本從前一週、後一週過來看的是不同的月份，畫面上看不出來；全店實測 2026-12-30 A08）
  Widget _weekMonthPick() {
    final other = spillMonthOf(_weekStart, _month);
    if (other == null) return const SizedBox.shrink();
    final two = [_month, other]..sort();
    return Padding(
      key: const Key('week-month'),
      padding: const EdgeInsets.only(bottom: 4),
      child: Wrap(spacing: 8, runSpacing: 4, alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('薪資、月統計看', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        for (final m in two)
          SelectChip(
            label: Text('${m.month} 月'),
            selected: m == _month,
            onSelected: (_) async {
              if (m == _month) return;
              bool ready() => _spill?.month.year == m.year && _spill?.month.month == m.month;
              if (!ready()) await _ensureSpill(); // 另一個月還沒讀到：讀完再換
              if (mounted && ready()) await _useOtherMonth();
            },
          ),
      ]),
    );
  }

  /// 週檢視：點了另一個月的格子 → 把那個月換成主要的月份（畫面上還是同一週），再照原本的流程改
  Future<void> _useOtherMonth() async {
    final o = _spill;
    if (o == null) return;
    setState(() {
      final oldData = _data, oldSetup = _setup;
      _month = DateTime(o.month.year, o.month.month);
      _pub = null;
      _hasDraft = false;
      rememberScheduleMonth(_store, _month);
      _data = o;
      _setup = _spillSetup;
      _spill = oldData;
      _spillSetup = oldSetup;
      _leave = null;
      _comp = null;
    });
    _refreshStatus();
    // 特休剩餘、未休補休是每個月的：換月份後重讀（不重讀班表，才不會把剛改的格子蓋回去）
    final m = _month;
    try {
      final r = await Future.wait<Object?>([
        _repo.specialLeaveStatus(_store, m).then<Map<String, SpecialLeave>?>((v) => v, onError: (_) => null),
        _repo.compLeaveCarry(_store, m).then<Map<String, double>?>((v) => v, onError: (_) => null),
      ]);
      if (mounted && m == _month) {
        setState(() {
          _leave = r[0] as Map<String, SpecialLeave>?;
          _comp = r[1] as Map<String, double>?;
        });
      }
    } catch (_) {}
  }

  Future<ShiftMonth> _load() async {
    // 切月份時，上一個月份的資料比較晚回來也不能蓋掉現在看的月份（2026-11-13 健檢）
    final m = _month;
    final status = _refreshStatus(notify: false);
    // 只有用 V／O 的店要讀；讀不到就當沒設時間（V、O 不算時數，畫面會提醒），不擋班表
    final times = StoreFeatures.ofStore(_store).shiftCodes
        ? Future.value(const <ShiftMarkTime>[])
        : _repo.shiftMarkTimes(_store).then<List<ShiftMarkTime>>((v) => v, onError: (_) => const <ShiftMarkTime>[]);
    final comp = _repo.compLeaveCarry(_store, m).then<Map<String, double>?>((v) => v, onError: (_) => null);
    final hints = _canEdit
        ? _repo.specialLeaveHints(_store).then<List<SpecialLeaveHint>?>((v) => v, onError: (_) => null)
        : Future<List<SpecialLeaveHint>?>.value();
    final r = await Future.wait<Object?>([
      _repo.shiftMonth(_store, m),
      // 排班設定只拿來判斷「排好了沒」和標出缺人的日子；讀不到不擋班表（2026-11-16 健檢）
      shiftPlanSetupWithHours(_repo, _store, m).then<ShiftPlanSetup?>((v) => v, onError: (_) => null),
      _repo.specialLeaveStatus(_store, m).then<Map<String, SpecialLeave>?>((v) => v, onError: (_) => null),
      // 只有老闆、店長需要知道（員工、兼職看不到照片辨識）；讀一次就好
      if (_canEdit && !_photoAiLoaded) _repo.shiftPhotoAiMode(_store).then<String?>((v) => v, onError: (_) => null),
    ]);
    // 公布狀態（ops 0247）：讀不到就不顯示，不擋班表
    await status;
    final hours = AppConfig.selfSignup
        ? await _repo.storeHours(_store).then<StoreHours?>((v) => v, onError: (_) => null)
        : null;
    if (r.length > 3) {
      _photoAi = (r[3] as String?) ?? 'subscription';
      _photoAiLoaded = true;
    }
    final d = r[0] as ShiftMonth;
    final t = await times;
    final c = await comp;
    final lh = await hints;
    if (mounted && m == _month) {
      _leaveHints = lh ?? const [];
      _data = d;
      _setup = r[1] as ShiftPlanSetup?;
      _leave = r[2] as Map<String, SpecialLeave>?;
      _markTimes = t;
      _hours = hours;
      _comp = c;

      if (_weekView) {
        // 週檢視跨月：另一個月也重讀（重新整理、改完設定回來時兩個月都要是新的）
        _spill = null;
        _spillSetup = null;
        _ensureSpill();
      }
      _loadNext(d);
    }
    return d;
  }

  /// 這個月的公布狀態（ops 0247）；null＝資料庫還沒更新，不顯示
  ShiftMonthStatus? _pub;

  /// 換月時同步刷新草稿入口。手排修改後只更新異動數，避免蓋掉尚未存完的其他格。
  Future<void> _refreshStatus({bool notify = true, bool includeDraft = true}) async {
    final m = _month, generation = ++_statusRead;
    final repo = _repo, store = _store;
    final draftGeneration = includeDraft ? ++_draftRead : null;
    final status = Future<ShiftMonthStatus?>.sync(() => repo.shiftMonthStatus(store, m))
        .then<ShiftMonthStatus?>((v) => v, onError: (_) => null);
    final draft = includeDraft && _canEdit && !m.isBefore(bizMonth())
        ? Future<ShiftPlanDraft?>.sync(() => repo.shiftPlanDraft(store, m)).then<bool>((v) => v != null, onError: (_) => false)
        : null;
    final pub = await status;
    final hasDraft = await draft;
    if (!mounted || m != _month || store != _store) return;
    if (generation == _statusRead) _pub = pub;
    if (hasDraft != null && draftGeneration == _draftRead) _hasDraft = hasDraft;
    if (notify) setState(() {});
  }

  /// 班表頂部：公布了沒＋「公布班表」（實測 1210 #9，老闆 2026-12-11）。
  /// 格子本來就是改了就看得到，公布是通知大家這個月排好了
  Widget _publishBar(ShiftMonth d) {
    final s = _pub;
    if (s == null) return const SizedBox.shrink();
    final canPublish = _canEdit &&
        !_month.isBefore(bizMonth()) &&
        d.people.any((p) => List.generate(31, (i) => i + 1).any((day) => d.mark(p.id, day) != null));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: [
        Icon(s.published ? Icons.campaign_outlined : Icons.edit_calendar_outlined,
            size: 18, color: s.published ? AppColors.good : AppColors.warn),
        const SizedBox(width: 8),
        Expanded(
          child: Text(shiftPublishText(s, _month.month),
              key: const Key('schedule-publish-status'),
              style: TextStyle(color: s.published ? AppColors.muted : AppColors.warn, fontSize: AppType.small)),
        ),
        if (canPublish)
          ReadOnlyGate(
            label: '公布班表',
            child: TextButton(
              key: const Key('schedule-publish'),
              onPressed: _publish,
              child: Text(s.published ? '再公布一次' : '公布班表'),
            ),
          ),
      ]),
    );
  }

  ({int need, List<String> notes, List<String> gaps}) _coverage(ShiftMonth data, int day, ShiftPlanSetup setup) =>
      scheduleDayCoverage(data, day, setup, byCode: AppConfig.selfSignup && StoreFeatures.ofStore(_store).shiftCodes);

  /// 今天起哪幾天缺人；[partial]＝人數夠、但有一段時間少人的日子（實測 2026-12-30 A02）
  Map<int, String> _monthShortages(ShiftMonth d, {bool partial = false}) {
    final setup = _setup;
    if (!_canEdit || setup == null || !d.marks.values.any((r) => r.isNotEmpty)) return {};
    final today = bizToday();
    final out = <int, String>{};
    for (var day = 1; day <= d.days; day++) {
      if (DateTime(d.month.year, d.month.month, day).isBefore(today)) continue;
      final c = _coverage(d, day, setup);
      // 本來就列在缺人的那天，把少人的時段接在後面，不列兩次
      final says = partial ? (c.notes.isEmpty ? c.gaps : const <String>[]) : (c.notes.isEmpty ? c.notes : [...c.notes, ...c.gaps]);
      if (says.isNotEmpty) out[day] = says.join('、');
    }
    return out;
  }

  void _jumpToDay(int day) {
    final date = DateTime(_month.year, _month.month, day);
    setState(() {
      _focusDay = date;
      _week = _weekOf(date);
      if (_weekView) _weekStart = sundayOf(date);
    });
    if (_weekView) _ensureSpill();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = _weekCard.currentContext;
      if (mounted && card != null) Scrollable.ensureVisible(card, duration: const Duration(milliseconds: 180));
    });
  }

  Widget _shortageList(BuildContext dialogContext, Map<int, String> days) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final e in days.entries)
        TextButton(
          key: Key('schedule-short-${e.key}'),
          onPressed: () => Navigator.pop(dialogContext, e.key),
          child: Row(children: [
            Expanded(child: Text('${_month.month}/${e.key}　${e.value}')),
            const Icon(Icons.chevron_right),
          ]),
        ),
    ],
  );

  Future<void> _publish() async {
    final m = _month;
    final missing = _monthShortages(_data!), partial = _monthShortages(_data!, partial: true);
    final result = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('公布 ${m.month} 月班表？'),
        scrollable: true,
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (missing.isNotEmpty) ...[
            Text('還有 ${missing.length} 天缺人，點日期回去調整。', style: TextStyle(color: AppColors.warn)),
            _shortageList(c, missing),
          ],
          if (partial.isNotEmpty) ...[
            Text('有 ${partial.length} 天人數夠，但有一段時間少人：', key: const Key('publish-partial'), style: TextStyle(color: AppColors.warn)),
            _shortageList(c, partial),
          ],
          if (_setup == null) const Text('讀不到排班條件，暫時無法檢查缺班。'),
          if (_hasDraft) const Text('另有未公布的自動排班草稿，這次不會套用。'),
          const Text('手動改班後，員工就看得到。公布會通知大家這個月排好了，之後仍可改班。'),
        ]),
        actions: [
          TextButton(key: const Key('schedule-publish-back'), onPressed: () => Navigator.pop(c), child: const Text('先不要')),
          FilledButton(key: const Key('schedule-publish-go'), onPressed: () => Navigator.pop(c, 0),
              child: Text(missing.isEmpty ? '公布' : '仍要公布')),
        ],
      ),
    );
    if (result == null || !mounted || m != _month) return;
    if (result != 0) {
      _jumpToDay(result);
      return;
    }
    try {
      await _repo.publishShiftMonth(_store, m);
      markOverviewDataChanged(); // 班表改了：總覽的人事、損益跟著重算（驗收報告 GPT63C 01）
      if (!mounted) return;
      showMessage(context, '${m.month} 月班表公布了');
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  // 大括號：箭頭會把 Future 傳回給 setState，偵錯版會報錯（切月份時）
  void _reload() => setState(() {
        _future = _load();
      });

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
    rememberScheduleMonth(_store, _month);
    _pub = null;
    _hasDraft = false;
    _data = null; // 新月份的資料回來以前先轉圈，不拿舊月份的資料配新月份的日期
    _setup = null;
    _week = _weekOf(bizToday());
    _reload();
  }

  // App 開著過了換日：停在這個月的跟著換到新的今天（跨月就換到新的月份），「今天」卡片、「你的下一班」重讀；
  // 自己切到別的月份看的不動，只更新下一班
  @override
  void onBizDayChanged(DateTime was, DateTime now) {
    if (!_started) return;
    if (!isMonthOf(_month, was)) {
      if (_data case final d?) _loadNext(d);
      return;
    }
    if (_weekStart == sundayOf(was)) _weekStart = sundayOf(now);
    if (!isMonthOf(_month, now)) {
      _shiftMonth((now.year - _month.year) * 12 + now.month - _month.month);
      return;
    }
    if (_week == _weekOf(was)) _week = _weekOf(now);
    _reload();
  }

  // ---------------- 編輯 ----------------
  /// 兼職當初填「不能上」的日子（老闆 2026-12-02：調班時方便看哪幾天不能上；只開隱城＝功能開關
  /// showPartUnavailable，ops 0183）。正職只有排班條件打開「班表標出不能上的日子」的才標（0186，
  /// 老闆 2026-12-03：張國偉、杜龍豪）；一般員工只讀得到自己的排班條件，所以只看得到自己的。
  bool _cantWork(ShiftPerson p, int day) =>
      StoreFeatures.ofStore(_store).showPartUnavailable &&
      (!p.isFull || (_setup?.rules[p.id]?.markCantWork ?? false)) &&
      _setup?.requests[p.id]?[day] == 'off';

  /// 不能上的紅點
  static Widget _cantDot() => Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(color: AppColors.bad, shape: BoxShape.circle),
      );

  Future<void> _editCell(ShiftPerson p, int day, String? current) async {
    final editMonth = _month;
    var acceptedRange = false;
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
            if (p.isFull) ...[
              const SizedBox(height: 8),
              // ops 0367
              Text('病假、事假不算在應休裡。月薪的人算薪資時會自動扣，金額可以在薪資頁改。',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
            ],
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
                    if (v != null && c.mounted) {
                      acceptedRange = true;
                      Navigator.pop(c, v);
                    }
                  },
                ),
              ]),
            ],
            // 換班（ops 0200）：選這一格，再點另一格，兩格一次對調。空格沒有班可以換，不給這個按鈕
            // （第四份報告 Q24；要把班移到空格，從有班的那一格開始換）
            if (current != null) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                key: const Key('shift-swap-start'),
                onPressed: () => Navigator.pop(c, _swapPick),
                icon: const Icon(Icons.swap_horiz),
                label: const Text('換班：跟另一格對調'),
              ),
            ],
          ]),
          ),
        ),
      ),
    );
    if (!mounted || editMonth != _month) return;
    if (picked == _swapPick) {
      setState(() => _swapFrom = (month: _month, personId: p.id, day: day));
      return;
    }
    if (picked == null || picked == current || (picked.isEmpty && current == null)) return;
    final mark = picked.isEmpty ? null : picked;
    if (!acceptedRange && mark != null && ShiftMonth.isOn(mark)) {
      final range = ShiftMonth.isRange(mark) ? mark : _codeTimes[mark] ??
          markTimeOn(_markTimes, mark, DateTime(editMonth.year, editMonth.month, day));
      if (range != null && !await confirmDayRange(context, range)) return;
      if (!mounted || editMonth != _month) return;
    }
    if (ShiftMonth.isOn(mark) && !await _checkEdit(p, day, mark!)) return;
    // 特休不夠還要劃（實測 12/9：累計 0 天也能劃、變成 −1）：先問一句，可以照樣劃（例如老闆同意預支）
    if (mark == '特休' && current != '特休') {
      final left = _leave != null ? _leave![p.id]?.balance : _data!.stats[p.id]?.specialTotal;
      if (left != null && left < 1) {
        final go = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('特休不夠'),
            content: Text('${p.shortLabel} 剩 ${_num(left)} 天特休，劃了會變成 ${_num(left - 1)} 天。還是要劃嗎？'),
            actions: [
              TextButton(key: const Key('leave-short-back'), onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
              FilledButton(key: const Key('leave-short-go'), onPressed: () => Navigator.pop(c, true), child: const Text('還是劃')),
            ],
          ),
        );
        if (go != true || !mounted) return;
      }
    }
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
      await _repo.setShift(_store, p.id, DateTime(_month.year, _month.month, day), mark, compare: true, expected: current);
      markOverviewDataChanged(); // 班表改了：總覽的人事、損益跟著重算（驗收報告 GPT63C 01）
      if (mounted && editMonth == _month) _refreshStatus(includeDraft: false);
      // 劃上或拿掉「特休」：特休剩餘是資料庫算的，重新讀一次（Codex P2）
      if (_leave != null && (mark == '特休' || current == '特休')) _refreshLeave();
      if (mark == '特休') await _askLeaveHours(p);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      _reload();
    }
  }

  // 時薪的人劃特休要有「一天給幾小時」才算得出錢（ops 0369，D-23）：這一頁讀一次，還沒填的問一次
  Map<String, double?>? _leaveHours;
  Set<String>? _hourly;

  Future<void> _askLeaveHours(ShiftPerson p) async {
    final own = AppScope.of(context).memberships.where((m) => m.storeId == _store).firstOrNull ?? widget.membership;
    if (!(own.inArea('staff')?.isManager ?? false)) return;
    try {
      _leaveHours ??= await _repo.leaveDayHours(_store);
      if (_leaveHours == null || _leaveHours!.containsKey(p.id) && _leaveHours![p.id] != null) return;
      _hourly ??= {for (final e in await _repo.staffDirectory(_store)) if (paidByHour(e)) e.personId};
    } catch (_) {
      return; // 讀不到就不問；薪資頁會提醒還沒填
    }
    if (!mounted || !_hourly!.contains(p.id)) return;
    final h = await askLeaveDayHours(context, storeId: _store, personId: p.id, name: p.shortLabel);
    if (h == null || !mounted) return;
    _leaveHours![p.id] = h;
    showMessage(context, '記好了：${p.shortLabel} 休一天特休給 ${dayText(h)} 小時');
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
      setup = await shiftPlanSetupWithHours(_repo, _store, m0);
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
    final kindNote = swapKindNote(pa, p);
    final ok = await _confirm(
        '把這兩格對調？',
        '$what'
            '${setup == null ? '\n\n讀不到指休和另一家店的班（可能沒網路），這次沒辦法先檢查。' : ''}'
            '${soft.isEmpty ? '' : '\n\n這樣排會違反排班條件：\n${soft.map((t) => '・$t').join('\n')}'}'
            '${kindNote == null ? '' : '\n\n$kindNote'}',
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
      markOverviewDataChanged(); // 班表改了：總覽的人事、損益跟著重算（驗收報告 GPT63C 01）
      if (mounted && m0 == _month) _refreshStatus(includeDraft: false);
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
      setup = await shiftPlanSetupWithHours(_repo, _store, m);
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

  Future<String?> _askRange(BuildContext ctx, String? current) async {
    var raw = ShiftMonth.isRange(current) ? current! : '';
    String? err;
    return showDialog<String>(
      context: ctx,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('輸入時段'),
          scrollable: true,
          content: TextFormField(
            key: const Key('shift-manual-range'),
            initialValue: raw,
            autofocus: true,
            onChanged: (v) => set(() {
              raw = v;
              err = null;
            }),
            decoration: InputDecoration(hintText: '例：18:00-00:30', errorText: err, errorMaxLines: 3,
                helperText: manualShiftRange(raw)?.preview, helperMaxLines: 2),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                final range = manualShiftRange(raw);
                if (range == null) {
                  set(() => err = twoPartRange(raw)
                      ? '一天兩段的班：先到「排班設定 → 班別與上班時間」新增一個班別，再點格子選它'
                      : '格式：開始-結束，例 18:00-00:30');
                  return;
                }
                if (await confirmDayRange(d, range.value) && d.mounted) Navigator.pop(d, range.value);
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
      // 到職日先存：特休「改成剩幾天」是照當下算出來的天數補差額，到職日晚一步才存，
      // 照到職日自動加的那幾天會再加一次（GPT CR-HR-27）
      final hireChanged = hire != p.hireDate;
      if (hireChanged) {
        await _repo.saveShiftPerson(store, ShiftPerson(id: p.id, name: p.name, fullName: p.fullName, kind: p.kind, sortOrder: p.sortOrder, hireDate: hire, active: p.active, roleCode: p.roleCode, userId: p.userId, supportOnly: p.supportOnly));
      }
      await _repo.saveShiftStats(
          store,
          p.id,
          month,
          ShiftStats(shouldOff: off, prevUnused: st.prevUnused, compUnused: a, specialTotal: auto ? st.specialTotal : b));
      if (auto && b != null && (b != lv?.balance || hireChanged)) {
        await _repo.setSpecialLeave(p.id, b, month: month, note: '${month.month} 月統計調整');
      }
      // 剛填好到職日、已經滿半年：這一年的特休已經用了幾天（沒有人要問就直接過）
      if (hireChanged && hire != null && mounted) await askSpecialLeave(context, _repo, store, only: {p.id});
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 頁首捷徑、頁尾四個按鈕共用操作，維持相同權限及返回後的重讀規則。
  List<({String label, IconData icon, VoidCallback open})> _settings(ShiftMonth d) => [
    (label: '排班人員', icon: Icons.people_outline, open: () => _managePeople(d)),
    (label: '班別與上班時間', icon: Icons.schedule_outlined, open: () async {
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ShiftMarkOptionsScreen(membership: widget.membership, markBg: _markBg)));
      if (mounted) _reload();
    }),
    (label: '排班條件', icon: Icons.tune, open: () async {
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ShiftRulesScreen(
              membership: widget.membership, month: _month, people: d.people, options: d.options)));
      if (mounted) _reload();
    }),
    (label: '修改紀錄', icon: Icons.history, open: () async {
      final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
          builder: (_) => ShiftHistoryScreen(
              membership: widget.membership, month: _month, people: d.people, labels: _labels)));
      if (mounted && changed == true) _reload();
    }),
  ];

  Future<void> _showSettings(ShiftMonth d) async {
    final month = _month, store = _store;
    final index = await showModalBottomSheet<int>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          for (final (i, item) in _settings(d).indexed)
            ListTile(
              key: Key('schedule-action-$i'), leading: Icon(item.icon), title: Text(item.label),
              trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.pop(c, i),
            ),
        ]),
      ),
    );
    if (!mounted || index == null || !_canEdit || _month != month || _store != store) return;
    _settings(_data ?? d)[index].open();
  }

  Widget _scheduleActions(ShiftMonth d) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    children: [
      TextButton.icon(
        key: const Key('schedule-settings-top'),
        onPressed: () => _showSettings(d),
        icon: const Icon(Icons.tune, size: 18),
        label: const Text('排班設定'),
      ),
      if (isMonthScheduled(d, _setup) && !_month.isBefore(bizMonth()))
        TextButton.icon(
          key: const Key('replan-top'),
          onPressed: () async {
            if (storeReadOnly(context)) return showReadOnlyNotice(context);
            await Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => ShiftAutoPlanScreen(membership: widget.membership, month: _month, markBg: _markBg)));
            if (mounted) _reload();
          },
          icon: const Icon(Icons.auto_awesome_outlined, size: 18),
          label: Text(_hasDraft ? '繼續編輯 ${_month.month} 月草稿' : '重新自動排 ${_month.month} 月'),
        ),
    ],
  );

  /// 排班人員（老闆 2026-12-06）：排班身份（正職／兼職）、加入排班；還沒有人時直接到員工資料新增
  Future<void> _managePeople(ShiftMonth d) async {
    final staff = AppScope.of(context).staffPage(widget.membership);
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => d.people.isEmpty && staff != null
            ? StaffScreen(membership: staff)
            : ShiftPeopleScreen(membership: widget.membership)));
    if (mounted) _reload();
  }

  Future<void> _uploadPhoto() async {
    String? photo;
    try {
      photo = await pickSlipImage(fromLibrary: true); // 從相簿選已拍好的班表照片
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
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

  bool _openingDraft = false;

  Future<void> _openDraft(ShiftDraft dr) async {
    if (_openingDraft) return;
    final store = _store, month = _month, repo = _repo;
    _openingDraft = true;
    try {
      final preview = await repo.shiftPhotoPreview(store, month, dr.id);
      if (!mounted || _store != store || _month != month) return;
      final applied = await Navigator.of(context).push<bool>(MaterialPageRoute(
          builder: (_) => _DraftScreen(storeId: store, month: month, current: preview.current, draft: preview.draft,
              monthVersion: preview.monthVersion, notesVersion: preview.notesVersion, repo: repo, markBg: _markBg)));
      if (applied == true && mounted) showMessage(context, '已套用照片上的 ${month.month} 月班表');
    } catch (_) {
      if (mounted) showMessage(context, '讀不到完整的班表預覽，這次沒有套用。請重新整理後再試。', error: true);
    } finally {
      _openingDraft = false;
      if (mounted && _month == month && _store == store) _reload();
    }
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
          onTap: dr.isReady ? () => _openDraft(dr) : (canRead ? _readPhotos : null),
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
          final cols = _weekView ? _weekCols(d) : _monthCols(d, wk);
          // 週檢視跨月：另一個月有排班的人（已隱藏的）也列出來
          bool shows(ShiftPerson p) =>
              d.shows(p) || (_weekView && cols.any((c) => c.other && c.data != null && c.data!.shows(p)));
          final full = d.people.where((p) => shows(p) && p.isFull).toList();
          final part = d.people.where((p) => shows(p) && !p.isFull).toList();
          // 圖例：公版放在週格上面，先知道顏色、數字代表什麼再看格子（ChatGPT 驗收 ZG-10）；兩家店照舊在下面
          final legend = Wrap(spacing: 12, runSpacing: 4, children: [
            for (final m in _marks) _legend(_labels[m] ?? m, _markBg(m), _markDesc(m)),
            if (_ranges.isNotEmpty) _legend('時段', _markBg('18:00-00:30'), '兼職時段'),
            if (d.people.any((p) => _setup?.requests[p.id]?.keys.any((day) => _cantWork(p, day)) ?? false))
              Row(mainAxisSize: MainAxisSize.min, children: [
                _cantDot(),
                const SizedBox(width: 4),
                Text('填了不能上', style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
              ]),
            if (_setup != null)
              _legend(sw('人力'), AppColors.bad.withValues(alpha: 0.25),
                  AppConfig.selfSignup ? '紅「3/4」＝排 3 要 4；「4!」＝有一班缺人，或營業中有空檔、少人' : '紅色＝比需要的人少'),
          ]);
          // 這個月已經排好了，老闆、店長打開就先看到班表，打卡薪資、填指休移到班表下面
          // （操作驗收 2026-12-22：原本要滑過五塊才看得到格子；兩家店也開）；還沒排的月份、正職兼職照舊在上面
          final gridFirst = _canEdit && isMonthScheduled(d, _setup);
          final cards = [
            // 公用帳號（打卡平板）不放打卡卡片：打卡在第一頁（老闆 2026-11-18）
            if (AppScope.of(context).kiosk?.storeId != widget.membership.storeId)
              AttendanceCard(
                  membership: widget.attendanceMembership ?? widget.membership,
                  data: d,
                  codeTimes: _codeTimes,
                  alwaysOpen: gridFirst,
                  // 公版在員工資料新增的人，回來班表就看得到（隱城／小城外這一份不能從那裡新增人）
                  onPeopleChanged: AppConfig.selfSignup ? _reload : null),
            _draftCard(d),
            if (d.people.any((p) => p.active))
              ShiftPlanCard(
                  membership: widget.membership,
                  data: d,
                  viewMonth: _month,
                  scheduled: isMonthScheduled(d, _setup),
                  hasDraft: _hasDraft,
                  deadline: _setup?.deadline,
                  setup: _setup,
                  markBg: _markBg,
                  onChanged: _reload),
          ];
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              if (_next != null) _nextCard(d),
              if (_weekView)
                Row(children: [
                  IconButton(
                      key: const Key('week-prev'),
                      tooltip: '上一週',
                      onPressed: () => _moveWeek(-1),
                      icon: const Icon(Icons.chevron_left)),
                  Expanded(
                    child: Text(weekRangeText(_weekStart),
                        key: const Key('week-range'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: AppType.title, fontFeatures: [FontFeature.tabularFigures()])),
                  ),
                  IconButton(
                      key: const Key('week-next'),
                      tooltip: '下一週',
                      onPressed: () => _moveWeek(1),
                      icon: const Icon(Icons.chevron_right)),
                ])
              else
                Row(children: [
                  IconButton(tooltip: '上個月', onPressed: () => _shiftMonth(-1), icon: const Icon(Icons.chevron_left)),
                  Expanded(
                    child: Text(DateFormat('yyyy 年 M 月', 'zh_TW').format(_month),
                        textAlign: TextAlign.center, style: const TextStyle(fontSize: AppType.title)),
                  ),
                  IconButton(tooltip: '下個月', onPressed: () => _shiftMonth(1), icon: const Icon(Icons.chevron_right)),
                ]),
              if (_weekView) _weekMonthPick(),
              if (AppConfig.selfSignup && _canEdit && AppScope.of(context).kiosk?.storeId != _store)
                _scheduleActions(d),
              // 還沒有人的新店不先提醒「還沒公布」（操作驗收 2026-12-22）
              if (!_weekView && !(AppConfig.selfSignup && d.people.isEmpty)) _publishBar(d),
              _todayCard(d),
              if (!gridFirst) ...cards,
              const SizedBox(height: 8),
              // 公版：月／週檢視（修改清單 #52）
              if (_allowWeek) ...[
                Row(children: [
                  SegmentedButton<bool>(
                    key: const Key('schedule-view'),
                    segments: const [
                      // ZG-10：「月」其實是這個月分週看，名字照實際寫
                      ButtonSegment(value: false, label: Text('本月分週')),
                      ButtonSegment(value: true, label: Text('連續週')),
                    ],
                    selected: {_weekView},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) => _setWeekView(v.first),
                  ),
                  const Spacer(),
                  // 圖例看懂了就能收起來，之後一直收著（操作驗收 2026-12-22）
                  if (d.people.isNotEmpty)
                    TextButton.icon(
                      key: const Key('schedule-legend'),
                      onPressed: _toggleLegend,
                      icon: Icon(_legendOpen ? Icons.expand_less : Icons.expand_more, size: 18),
                      label: const Text('圖例'),
                    ),
                ]),
                const SizedBox(height: 8),
              ],
              if (!_weekView)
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
                        label: const Text('新增員工'),
                      ),
                    ],
                  ]),
                )
              else ...[
                if (AppConfig.selfSignup && (_legendOpen || !_allowWeek)) ...[legend, const SizedBox(height: 8)],
                if (_swapFrom case final s? when s.month == _month) _swapBanner(d, s),
                SectionCard(key: _weekCard, padding: const EdgeInsets.fromLTRB(8, 10, 8, 10), child: _weekGrid(d, cols, full, part)),
                _gapNote(cols),
              ],
              if (!AppConfig.selfSignup) ...[const SizedBox(height: 8), legend],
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
                  child: Text(
                      AppConfig.selfSignup
                          ? '右邊的數字：正職是這週休幾天，兼職是這週幾小時（過午夜算到隔天）'
                          : '兼職的「時」照時段實際時間算（過午夜算到隔天）；那週有 V／O 時改算班數',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
                ),
              // 圖例、數字的說明緊跟著格子，打卡薪資那幾張卡再往下
              if (gridFirst) ...cards,
              const SizedBox(height: 16),
              // 兩家店同一張月統計（老闆 2026-12-02：隱城改成跟小城外一樣）
              if (full.isNotEmpty || part.isNotEmpty) _hoursSummary(d, [...full, ...part].where(d.shows).toList()),
              const SizedBox(height: 12),
              _photoRow(d),
              const SizedBox(height: 16),
              // 下方按鈕排成同寬同高的格子（老闆 2026-11-17：原本大小不一、換行亂掉）：
              // 先是四個班表設定，再來匯出、重新自動排（字比較長，各佔兩格）
              _buttonGrid([
                if (_canEdit)
                  for (final item in _settings(d))
                    (
                      OutlinedButton.icon(
                        style: _gridButtonStyle, onPressed: item.open,
                        icon: Icon(item.icon), label: Text(item.label),
                      ),
                      false
                    ),
                // 排好的月份也留一個不顯眼的「重新自動排」（老闆 2026-11-16 同意；會保留已經排好的格子）
                // 公版放在上面「排班」那一區（ZG-09：本月在最下面、下月在最上面，位置不固定）
                if (!AppConfig.selfSignup &&
                    _canEdit &&
                    isMonthScheduled(d, _setup) &&
                    !_month.isBefore(bizMonth()))
                  (
                    // 跟其他格子同大小，但用灰字灰框，不比其他按鈕顯眼
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          foregroundColor: AppColors.muted,
                          side: BorderSide(color: AppColors.line)),
                      onPressed: () async {
                        if (storeReadOnly(context)) return showReadOnlyNotice(context);
                        await Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) =>
                                ShiftAutoPlanScreen(membership: widget.membership, month: _month, markBg: _markBg)));
                        _reload();
                      },
                      icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: Text(_hasDraft ? '繼續編輯 ${_month.month} 月草稿' : '重新自動排 ${_month.month} 月'),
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
        // 特休、病假、事假：格子裡的字就是意思，不用再寫一次
        if (label != m) ...[
          const SizedBox(width: 4),
          Flexible(child: Text(label, style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
        ],
      ]);

  Widget _todayCard(ShiftMonth d) {
    // 「今天」跟交接、提醒一樣以早上 6 點換日（凌晨還在營業時不會跳到隔天；2026-11-13）
    final now = bizToday();
    if (now.year != _month.year || now.month != _month.month) return const SizedBox.shrink();
    // 有班別與上班時間的店，名字後面帶班別（V、O 不用寫）
    final on = d.people.where((p) => d.shows(p) && ShiftMonth.isOn(d.mark(p.id, now.day))).map((p) {
      final m = d.mark(p.id, now.day)!;
      return (m == 'V' || m == 'O') ? p.shortLabel : '${p.shortLabel}（${_codeTimes[m] == null ? m : '${_labels[m] ?? m} ${shiftSpanText(_codeTimes[m], dash: '-')}'}）';
    }).toList();
    final off = [
      for (final p in d.people)
        if (d.mark(p.id, now.day) case final m? when d.shows(p) && ShiftMonth.isAway(m) && (p.isFull || ShiftMonth.isAbsence(m)))
          ShiftMonth.isAbsence(m) ? '${p.shortLabel}（$m）' : p.shortLabel
    ];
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

  /// 月檢視的一週：7 欄，這個月以外的日子空著
  List<_Col> _monthCols(ShiftMonth d, (int, int) wk) {
    final firstWd = DateTime(_month.year, _month.month, wk.$1).weekday % 7;
    return List<_Col>.generate(7, (i) {
      final day = wk.$1 + (i - firstWd);
      return (day >= wk.$1 && day <= wk.$2)
          ? _Col(DateTime(_month.year, _month.month, day), day, d, _setup)
          : const _Col(null, null, null, null);
    });
  }

  /// 週檢視：週日到週六 7 天，跨到另一個月的日子用那個月的班表（還沒讀到就先空著）
  List<_Col> _weekCols(ShiftMonth d) => List<_Col>.generate(7, (i) {
        final date = DateTime(_weekStart.year, _weekStart.month, _weekStart.day + i);
        if (date.year == _month.year && date.month == _month.month) return _Col(date, date.day, d, _setup);
        final o = _spill;
        final ok = o != null && o.month.year == date.year && o.month.month == date.month;
        return _Col(date, date.day, ok ? o : null, ok ? _spillSetup : null, other: true);
      });

  /// 某一欄那個人有沒有填不能上（同 [_cantWork]，但看那一欄那個月的排班設定）
  bool _cantWorkAt(_Col c, ShiftPerson p) =>
      StoreFeatures.ofStore(_store).showPartUnavailable &&
      (!p.isFull || (c.setup?.rules[p.id]?.markCantWork ?? false)) &&
      c.setup?.requests[p.id]?[c.day] == 'off';

  /// 點格子：另一個月的先換成主要的月份；換班中不能跨月（換班的檢查只看一個月的班表）
  void _tapCell(_Col c, ShiftPerson p) {
    // 只能看的店：格子照樣看得到，點了說原因（ZG-02）
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    final day = c.day!;
    if (c.other) {
      if (_swapping) {
        showMessage(context, '換班要選同一個月的兩格；跨月的請分兩次改', error: true);
        return;
      }
      _useOtherMonth();
      _editCell(p, day, _data!.mark(p.id, day));
      return;
    }
    final m = c.data!.mark(p.id, day);
    _swapping ? _swapTo(p, day, m) : _editCell(p, day, m);
  }

  void _tapNote(_Col c) {
    if (c.other) {
      if (_swapping) return;
      _useOtherMonth();
      _editNote(c.day!, _data!.notes[c.day!]);
      return;
    }
    _editNote(c.day!, c.data!.notes[c.day!]);
  }

  Widget _weekGrid(ShiftMonth d, List<_Col> cols, List<ShiftPerson> full, List<ShiftPerson> part) {
    // 一週固定 7 欄（月檢視：月初、月底不足的日子留空），寬度依螢幕平分
    const wd = ['日', '一', '二', '三', '四', '五', '六'];
    final today = bizToday();
    final spans = cols.where((c) => c.date != null).map((c) => c.date!.month).toSet().length > 1;
    return LayoutBuilder(builder: (context, box) {
      // 每格左右各有 1px 間距，要先扣掉，不然最右邊一欄會被裁掉（2026-10-29）
      const nameW = 52.0, sumW = 28.0;
      // 公版電腦版面：格子跟著卡片放大，不要只用一半寬（ChatGPT 驗收 ZG-12）
      final cellW = ((box.maxWidth - nameW - sumW) / 7 - 2).clamp(30.0, AppConfig.selfSignup ? 110.0 : 60.0);
      // [speech]：讀螢幕軟體念的一句（人名、日期、班別；修改清單 #40）
      Widget cell(Widget child, {Color? bg, VoidCallback? onTap, double h = 30, Border? border, String? speech, Key? key}) {
        final box = GestureDetector(
          key: key,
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
      // 系統放大字體：日期那一列要縮放，避免被拉得過高
      final enlarged = MediaQuery.textScalerOf(context).scale(AppType.small) > AppType.small;
      // 右側合計放不下就縮小、不換行（操作驗收 2026-12-22：「24.5」被折成「24.／5」兩行）
      Widget sum(String t, {Color? color}) => SizedBox(
            width: sumW,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(t,
                  maxLines: 1, softWrap: false, style: TextStyle(fontSize: AppType.small, color: color ?? AppColors.muted)),
            ),
          );
      String? markAt(_Col c, ShiftPerson p) => c.ok ? c.data!.mark(p.id, c.day!) : null;
      // 看天數的店（隱城）：這週兼職的班全是時段時，兼職也照時段算時數（0174；跨夜算到隔天）；有 V／O 就照舊算班數
      final partHours = _codeHours != null ||
          (() {
            final on = [
              for (final p in part)
                for (final c in cols)
                  if (ShiftMonth.isOn(markAt(c, p))) markAt(c, p)
            ];
            return on.isNotEmpty && on.every(ShiftMonth.isRange);
          })();
      Widget personRow(ShiftPerson p) {
        final ch = _codeHours ?? (partHours ? const <String, double>{} : null);
        final String total;
        if (ch != null && !p.isFull) {
          total = _num(cols.fold(0.0, (a, c) => a + ShiftMonth.hoursOf(markAt(c, p), ch)));
        } else {
          total = '${cols.where((c) {
            final m = markAt(c, p);
            return p.isFull ? ShiftMonth.isOff(m) : ShiftMonth.isOn(m);
          }).length}';
        }
        return Row(children: [
          InkWell(
            key: Key('schedule-week-hours-${p.id}'),
            onTap: () {
              var minutes = 0;
              final unknown = <String>[];
              final details = <String>[];
              for (final c in cols) {
                final date = c.date;
                if (date == null) continue;
                final m = markAt(c, p);
                if (!c.ok) {
                  unknown.add('${date.month}/${date.day}');
                  continue;
                }
                if (!ShiftMonth.isOn(m)) continue;
                final range = ShiftMonth.isRange(m) ? m : (m == 'V' || m == 'O')
                    ? markTimeOn(_markTimes, m!, date) : _codeTimes[m];
                final parsed = manualShiftRange(range ?? '');
                if (parsed == null) {
                  unknown.add('${date.month}/${date.day}');
                  continue;
                }
                minutes += (ShiftMonth.hoursOf(parsed.value, const {}) * 60).round();
                details.add('${date.month}/${date.day}　${parsed.preview}');
              }
              showDialog<void>(context: context, builder: (c) => AlertDialog(
                scrollable: true,
                title: Text('${p.label}・本週時數'),
                content: Text([
                  '畫面所列日期共 ${minutes ~/ 60} 小時${minutes % 60 == 0 ? '' : ' ${minutes % 60} 分鐘'}',
                  ...details,
                  if (unknown.isNotEmpty) '${unknown.join('、')} 缺少時段資料，未列入。',
                ].join('\n')),
                actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('關閉'))],
              ));
            },
            child: name(p.roleCode == null ? p.shortLabel : '${p.shortLabel}\n${p.roleCode}',
                // 自己那一列金色粗體，不用在一排名字裡找（操作驗收 2026-12-22，兩家店也一樣）
                bold: _isMe(p), color: _isMe(p) ? AppColors.primary : null),
          ),
          for (final c in cols)
            if (!c.ok)
              cell(const SizedBox.shrink())
            else
              () {
                final day = c.day!;
                final m = markAt(c, p);
                // 兼職填了不能上（老闆 2026-12-02，調班時看得到）：格子右上角一個紅點
                final cant = _cantWorkAt(c, p);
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
                final picked = !c.other &&
                    _swapFrom?.personId == p.id &&
                    _swapFrom?.day == day &&
                    _swapFrom?.month == _month;
                return cell(
                  cant
                      ? Stack(fit: StackFit.expand, children: [
                          Center(child: text),
                          Positioned(top: 2, right: 2, child: _cantDot()),
                        ])
                      : text,
                  key: _weekView ? Key('week-cell-${p.id}-${c.date!.month}-$day') : null,
                  h: AppConfig.selfSignup ? 44 : (_codeHours != null || _ranges.isNotEmpty ? 34 : 30),
                  bg: _markBg(m),
                  border: picked
                      ? Border.all(color: AppColors.primary, width: 2.5)
                      : _markBg(m) == null
                          ? Border.all(color: AppColors.cardHigh)
                          : null,
                  onTap: _canEdit ? () => _tapCell(c, p) : null,
                  speech: '${p.label}，${DateFormat('M/d（E）', 'zh_TW').format(c.date!)}，'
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
            for (final (i, c) in cols.indexed)
              () {
                // 今天：整格金色圓角底、字換深色，跟備註（架聖誕樹）的標籤一樣好找（老闆 2026-12-06；原本只有數字變金色）
                final date = c.date;
                final isToday = date != null && date.year == today.year && date.month == today.month && date.day == today.day;
                // 週檢視跨月：每個月的第一欄寫「12/1」，看得出換月了
                final label = date == null
                    ? ''
                    : (spans && (i == 0 || date.day == 1) ? '${date.month}/${date.day}' : '${date.day}');
                final focused = date != null && date == _focusDay;
                final header = Column(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
                  Text(wd[i], style: TextStyle(fontSize: AppType.micro, color: isToday ? AppColors.onPrimary : AppColors.muted)),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(label,
                        style: TextStyle(
                            fontSize: AppType.small,
                            fontWeight: FontWeight.w700,
                            color: isToday ? AppColors.onPrimary : null)),
                  ),
                ]);
                return cell(
                  // 保留原版日期的字級和位置。行高稍高於格子時讓字型的下緣留白延伸到間距。
                  enlarged || focused
                      ? FittedBox(fit: BoxFit.scaleDown, child: header)
                      : OverflowBox(alignment: Alignment.topCenter, minHeight: 36, maxHeight: double.infinity, child: header),
                  h: 36,
                  bg: isToday ? AppColors.primary : null,
                  border: focused ? Border.all(color: AppColors.warn, width: 2) : null,
                  onTap: c.ok && _canEdit ? () => _tapNote(c) : null,
                );
              }(),
            sum(''),
          ]),
          if (cols.any((c) => c.ok && c.data!.notes[c.day!] != null))
            Row(children: [
              name(''),
              for (final c in cols)
                () {
                  final note = c.ok ? c.data!.notes[c.day!] : null;
                  return cell(
                    Text(note ?? '',
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: AppType.micro, color: Colors.black)),
                    bg: note != null ? const Color(0xFF7CC6F2) : null,
                    h: 34, // 字放大到 12，兩行才放得下（2026-11-12）
                    onTap: c.ok && _canEdit ? () => _tapNote(c) : null,
                  );
                }(),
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
            for (final c in cols)
              () {
                if (!c.ok) return cell(const Text(''));
                final cd = c.data!, day = c.day!;
                final coverage = c.setup == null ? null : _coverage(cd, day, c.setup!);
                final details = coverage?.notes ?? const <String>[];
                final short = details.isNotEmpty &&
                    (isMonthScheduled(cd, c.setup) || cd.people.any((p) => cd.mark(p.id, day) != null));
                final need = coverage?.need ?? 0;
                final n = cd.staffing(day);
                final gaps = _gapsOn(c), gap = gaps.isNotEmpty;
                // 人數夠、但早班只排到中午這種：橘色的「1!」，哪一段寫在格子下面（實測 2026-12-30 A02）
                final partial = _partialOn(c), thin = !short && !gap && partial.isNotEmpty;
                // 保留班別與正職不足的判斷，沿用原本人力列的數字和顏色。
                // 人數夠、但有一班缺人或營業中有空檔：數字後面加「!」（第 5 批：原本只是紅色的「4」，圖例沒有寫是什麼意思）
                final count = Text(
                    AppConfig.selfSignup && short && n < need
                        ? '$n/$need'
                        : '$n${gap || thin || (AppConfig.selfSignup && short) ? '!' : ''}',
                    semanticsLabel: short || gap || thin
                        ? '$n 人，${[...details, if (gap) '${gaps.join('、')} 沒人上班', ...partial].join('、')}'
                        : null,
                    style: TextStyle(
                        fontSize: AppType.small,
                        fontWeight: FontWeight.w800,
                        color: short || gap ? AppColors.bad : thin ? AppColors.warn : AppColors.primary));
                return cell(
                  (short || thin) && _canEdit
                      ? Tooltip(message: [...details, ...partial].join('、'), excludeFromSemantics: true, child: count)
                      : count,
                  bg: short || gap ? AppColors.bad.withValues(alpha: 0.18) : thin ? AppColors.warn.withValues(alpha: 0.18) : null,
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

  /// 這一天營業時間內沒人上班的時段（BIZ-1218 #10，只在公版）。還沒排、公休、有人的班沒設時間（算不出來）都回空的
  List<String> _gapsOn(_Col c) {
    final h = _hours;
    if (!c.ok || h == null || !h.hasHours) return const [];
    final cd = c.data!, day = c.day!, date = c.date!;
    if (h.closed.contains(date.weekday)) return const [];
    final cm = DateTime(date.year, date.month);
    if (c.setup != null && dayNeed(cm, day, c.setup) == 0) return const [];
    final shifts = <String>[];
    for (final p in cd.people) {
      final m = cd.mark(p.id, day);
      if (!ShiftMonth.isOn(m)) continue;
      final t = ShiftMonth.isRange(m)
          ? m
          : (m == 'V' || m == 'O')
              ? markTimeOn(_markTimes, m!, date)
              : _codeTimes[m];
      if (t == null || t.isEmpty) return const []; // 有人的班沒設時間：算不出來，不標
      shifts.add(t);
    }
    if (shifts.isEmpty) return const []; // 這天還沒排
    return [for (final (o, c) in h.partsOn(date.weekday)) ...uncoveredTimes(o, c, shifts)];
  }

  /// 這一天人數夠、但有一段時間少人（實測 2026-12-30 A02）；營業時間內完全沒人的那一段已經另外寫了，不重複
  List<String> _partialOn(_Col c) {
    if (!c.ok || !_canEdit || c.setup == null) return const [];
    final nobody = _gapsOn(c);
    return [
      for (final g in _coverage(c.data!, c.day!, c.setup!).gaps)
        if (!nobody.any((n) => g.startsWith('$n '))) g
    ];
  }

  /// 週格下面：哪幾天、幾點到幾點沒人上班；人數夠、但少人的時段
  Widget _gapNote(List<_Col> cols) {
    List<String> rows(List<String> Function(_Col c) of) => [
          for (final c in cols)
            if (of(c) case final g when g.isNotEmpty)
              '${c.date!.month}/${c.date!.day}（${const ['日', '一', '二', '三', '四', '五', '六'][c.date!.weekday % 7]}）${g.join('、')}'
        ];
    final nobody = rows(_gapsOn), partial = rows(_partialOn);
    Widget line(String key, String text, Color color) => Padding(
          key: Key(key),
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
          child: Text(text, style: TextStyle(color: color, fontSize: AppType.small, height: 1.45)),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (nobody.isNotEmpty) line('schedule-gaps', '營業時間內沒人上班：${nobody.join('；')}', AppColors.bad),
      if (partial.isNotEmpty) line('schedule-partial', '人數夠，但有一段時間少人：${partial.join('；')}', AppColors.warn),
    ]);
  }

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
        .map((t) => '${t.mark}${t.weekday == 0 ? '' : '（${weekdayLabels[t.weekday]}）'} ${shiftSpanText(t.span, dash: '~')}')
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
                // 數字不換行（320 寬的手機「152.5」會折成兩行）：放不下就縮小一點（第四份報告 Q31）
                child: () {
                  final t = Text(c,
                      textAlign: i == 0 ? TextAlign.left : TextAlign.center,
                      maxLines: i == 0 || head ? null : 1,
                      softWrap: i == 0 || head,
                      style: TextStyle(
                          fontSize: head ? 11 : 13,
                          color: head ? AppColors.muted : null,
                          fontWeight: i == 0 && !head ? FontWeight.w600 : null));
                  return i == 0 || head ? t : FittedBox(fit: BoxFit.scaleDown, child: t);
                }(),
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
        // 這個月誰請了病假、事假（ops 0367）
        if ([
          for (final p in people)
            if ([
              for (final m in absenceMarks)
                if ((d.marks[p.id]?.values.where((x) => x == m).length ?? 0) case final n when n > 0) '$m $n 天'
            ] case final t when t.isNotEmpty) '${p.shortLabel} ${t.join('、')}'
        ] case final list when list.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('請假：${list.join('；')}', key: const Key('month-absence'), style: const TextStyle(fontSize: AppType.small, height: 1.45)),
          ),
        if (_leaveHints.isNotEmpty)
          Row(children: [
            Expanded(
              child: Text(specialLeaveHintText(_leaveHints),
                  key: const Key('leave-hint'), style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
            ),
            TextButton(
              key: const Key('leave-hint-set'),
              onPressed: () async {
                if (await showSpecialLeaveSheet(context, _repo, _leaveHints) && mounted) _reload();
              },
              child: const Text('設定'),
            ),
          ]),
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
                if (changed && mounted) _reload(); // 格子上的時間照新的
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
              ? '$how。\n已休＝休＋指休（特休、病假、事假另計）；應休由老闆或店長填。\n\n未休／補休：$_compRule\n\n特休：$_leaveRule'
              : '$how。\n已休＝休＋指休（特休、病假、事假另計）；應休、累計特休由老闆或店長填。\n\n未休／補休：$_compRule',
        ),
      ]),
    );
  }
}

String _num(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

/// 照片辨識草稿：整月預覽（跟目前班表不同的格子框起來）→ 套用或捨棄（0070）
class _DraftScreen extends StatefulWidget {
  const _DraftScreen(
      {required this.storeId,
      required this.month,
      required this.current,
      required this.monthVersion,
      required this.notesVersion,
      required this.draft,
      required this.repo,
      required this.markBg});
  final String storeId;
  final DateTime month;
  final ShiftMonth current;
  final String monthVersion, notesVersion;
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

  List<String> get _otherChanges {
    const labels = ['應休', '原未休特休', '未休／補休', '累計特休'];
    final changes = <String>[];
    for (var i = 1; i <= _days; i++) {
      final old = widget.current.notes[i], next = _d.notes[i];
      if (old != next) changes.add('$i 日備註：${old ?? '空白'} → ${next ?? '清空'}');
    }
    for (final e in _d.stats.entries) {
      final id = widget.current.people.where((p) => p.name == e.key).firstOrNull?.id;
      final old = (widget.current.stats[id] ?? const ShiftStats()).values;
      final next = e.value.values;
      for (var i = 0; i < labels.length; i++) {
        if (next[i] != null && next[i] != old[i]) {
          changes.add('${e.key} ${labels[i]}：${old[i] ?? '空白'} → ${next[i]}');
        }
      }
    }
    return changes;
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
          if (_otherChanges.isNotEmpty) '備註或統計也會更動 ${_otherChanges.length} 項，請先確認預覽中的差異。',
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
      await widget.repo.applyShiftDraft(_d, monthVersion: widget.monthVersion, notesVersion: widget.notesVersion);
      markOverviewDataChanged(); // 班表改了：總覽的人事、損益跟著重算（驗收報告 GPT63C 01）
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
        if (_otherChanges.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('備註與統計的變更', style: TextStyle(color: AppColors.warn)),
          for (final change in _otherChanges) Text(change),
        ],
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
