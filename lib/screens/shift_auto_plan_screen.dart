part of 'shift_plan_screen.dart';

bool _canRemindShiftGroup(BuildContext context, Membership membership, DateTime month) {
  final now = DateTime.now();
  return AppConfig.selfSignup &&
      membership.isManager &&
      AppScope.of(context).kiosk?.storeId != membership.storeId &&
      !month.isBefore(DateTime(now.year, now.month + 1));
}

Future<void> _copyShiftReminder(BuildContext context, Membership membership, DateTime month) async {
  // 不列出員工名單，也不請已過截止日的同事再進 App 填。
  final text = '${membership.storeName} 要排 ${month.year} 年 ${month.month} 月班表了，'
      '還沒回覆的同事，請告訴店長想休或可以上班的日期，謝謝！';
  await copyAndTell(context, text, '已複製提醒文字');
}

/// 指休卡片與草稿共用。送到整個工作群組，同月次數和綁定狀態仍由伺服器檢查。
Future<void> remindShiftGroup(BuildContext context, Membership membership, DateTime month) async {
  if (!_canRemindShiftGroup(context, membership, month)) return;
  if (storeReadOnly(context)) return showReadOnlyNotice(context);
  final repo = AppScope.of(context).repo;
  var sending = false;
  String? error;
  final sent = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialog) => StatefulBuilder(builder: (c, update) {
      Future<void> send() async {
        if (sending || !context.mounted || !_canRemindShiftGroup(context, membership, month)) return;
        if (storeReadOnly(context)) return showReadOnlyNotice(context);
        update(() => sending = true);
        try {
          // 群組綁定資料只有老闆查得到。店長送出時由原本的 RPC 核對。
          if (membership.role == Role.owner && !await repo.lineGroupBound(membership.storeId)) {
            error = '這家店還沒綁定 LINE 群組，可以先複製提醒文字。';
          } else {
            if (!c.mounted || !context.mounted) return;
            await repo.remindShiftRequests(membership.storeId, month);
            if (c.mounted) Navigator.pop(c, true);
            return;
          }
        } catch (e) {
          error = friendlyError(e);
        }
        if (c.mounted) update(() => sending = false);
      }

      return PopScope(
        canPop: !sending,
        child: AlertDialog(
          scrollable: true,
          title: const Text('提醒 LINE 群組？'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${membership.storeName}・${month.year} 年 ${month.month} 月班表',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            const Text('工作群組所有人都會收到指休和可上班日期的提醒。每個排班月份最多 2 次，用量按群組人數計算。'),
            if (error != null) Text(error!, style: TextStyle(color: AppColors.warn)),
          ]),
          actions: [
            TextButton(onPressed: sending ? null : () => Navigator.pop(c), child: const Text('取消')),
            // 一開始就能複製：還沒接 LINE 的店不用先按一次、看到錯誤才知道（操作驗收 2026-12-22）
            TextButton(onPressed: sending ? null : () => Navigator.pop(c, false), child: const Text('複製提醒文字')),
            if (error == null)
              FilledButton(onPressed: sending ? null : send, child: Text(sending ? '傳送中…' : '傳到群組')),
          ],
        ),
      );
    }),
  );
  if (!context.mounted || sent == null) return;
  if (sent) {
    showMessage(context, AppConfig.demo ? '示範完成，未實際傳送' : '已送出 LINE 群組提醒');
  } else {
    await _copyShiftReminder(context, membership, month);
  }
}

// =====================================================================
// 自動排班草稿（第二版，老闆 2026-11-12 核定；資料庫 0098）
//   * 應休沒填 → 先確認（帶上個月的數字）才排
//   * 設定互相衝突 → 先講，不硬排
//   * 草稿可以改格子（改過的會鎖住，再排一次不動）、可以先存起來；公布後員工才看得到
//   * 每次改格子都用同一套檢查器重算；有「一定不行」的問題不能公布，缺人可以公布但要確認
//   * 公布時檢查班表有沒有被別人改過
// =====================================================================
class ShiftAutoPlanScreen extends StatefulWidget {
  const ShiftAutoPlanScreen({
    super.key,
    required this.membership,
    required this.month,
    required this.markBg,
  });
  final Membership membership;
  final DateTime month;
  final MarkBg markBg;
  @override
  State<ShiftAutoPlanScreen> createState() => _ShiftAutoPlanScreenState();
}

class _ShiftAutoPlanScreenState extends State<ShiftAutoPlanScreen> {
  ShiftMonth? _cur;
  ShiftMonth? _prev;
  ShiftMonth? _next;
  ShiftPlanSetup? _setup;
  String _version = '';
  ShiftPlanDraft? _saved; // 資料庫裡存的草稿
  Object? _error;
  bool _keep = false;
  int _seed = 0;
  int _tries = 0;
  final List<PlanConflict> _conflicts = [];
  Map<String, Map<int, String>>? _entries; // null＝還沒排出草稿
  final Map<String, Set<int>> _locked = {}; // 手動改過的格子
  PlanCheck? _check;
  List<PlanIssue> _pre = const [];
  final Map<String, double> _off = {}; // 等確認的應休
  bool _offAsk = false;
  bool _dirty = false;
  bool _busy = false;
  bool? _issuesOpen; // 問題清單：沒按過＝有一定要改、違反條件的才打開
  bool _legendOpen = false;
  List<ShiftMarkTime> _markTimes = const [];
  StoreHours? _hours;
  late final _hScroll = ScrollController(initialScrollOffset: _offsetFor(_pastDays + 1));
  double _offsetFor(int day) => (_cellW + 2) * (day - 1) +
      [for (var d = 2; d <= day; d++) if (_wd(d) == 1) d].length * 5.0;
  final _vScroll = ScrollController(); // 結果頁整頁：點問題清單時捲回草稿
  final _gridKey = GlobalKey(); // 草稿那一格：點問題清單時捲回來

  static const double _cellW = 40, _nameW = 68;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  String get _storeId => widget.membership.storeId;
  DateTime get _m => widget.month;
  int get _days => DateTime(_m.year, _m.month + 1, 0).day;

  /// 這個月已經過去的日子（今天之前，照營業日）：自動排班不排、不列問題，格子照現在的班表（公版實測 12/9：
  /// 12/9 排 12 月，12/1～12/8 也排了班，兼職多算 28 小時）。排下個月以後＝0；排已經過完的月份照舊整月排
  int get _pastDays {
    final t = bizToday();
    return t.year == _m.year && t.month == _m.month ? t.day - 1 : 0;
  }

  /// 這個人不能再排的日子（過去的、到職前、離職後）裡空白（沒排、也不是休）的天數：
  /// 要上幾天、最少／最多班照剩下的天數比例算
  int _pastBlank(String id) {
    final hire = _hireFrom(id) ?? _days + 1, leave = _leaveAfter(id) ?? _days;
    var n = 0;
    for (var d = 1; d <= _days; d++) {
      if (d > _pastDays && d >= hire && d <= leave) continue;
      final m = _cur!.marks[id]?[d];
      if (m == null || m.isEmpty) n++;
    }
    return n;
  }

  double _scaled(String id) => _days == 0 ? 1 : (_days - _pastBlank(id)) / _days;

  /// 問題清單拿掉只跟過去日子有關的
  PlanCheck _dropPast(PlanCheck c) {
    final past = _pastDays;
    if (past == 0) return c;
    return PlanCheck(
      [for (final i in c.issues) if (i.days.isEmpty || i.days.any((d) => d > past)) i],
      c.staffed, c.fulls, c.workDays, c.restDays, c.targets, c.score,
      markStaffed: c.markStaffed,
      partial: {for (final e in c.partial.entries) if (e.key > past) e.key: e.value},
    );
  }
  int _wd(int d) => DateTime(_m.year, _m.month, d).weekday;
  Map<String, double>? get _codeHours =>
      storeCodeHours(_storeId, _cur?.options);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_cur == null && _error == null) _load();
  }

  @override
  void dispose() {
    _hScroll.dispose();
    _vScroll.dispose();
    super.dispose();
  }

  int _loads = 0;

  Future<void> _load() async {
    final load = ++_loads; // 讀了兩次、先送的晚回來：不算，不能蓋掉後來讀到、已經在改的草稿（GPT 複驗 SP30）
    try {
      // 版本一定要比班表「先」讀（Codex P2）：這樣如果有人剛好在中間改了班表，拿到的是舊版本，
      // 公布時會被擋下來請你重新載入；反過來（班表舊、版本新）就會把沒看到的修改蓋掉。
      final version = await _repo.shiftMonthVersion(_store, _m);
      final r = await Future.wait<dynamic>([
        _repo.shiftMonth(_store, _m),
        _repo.shiftMonth(_store, DateTime(_m.year, _m.month - 1)),
        _repo.shiftMonth(_store, DateTime(_m.year, _m.month + 1)),
        shiftPlanSetupWithHours(_repo, _store, _m),
        _repo.shiftPlanDraft(_store, _m),
        // 到職日、離職日：到職前、最後工作日之後不排；讀不到照舊
        _repo.shiftPeopleDates(_store).then<Map<String, ({DateTime? hire, DateTime? leave})>>((v) => v,
            onError: (_) => const <String, ({DateTime? hire, DateTime? leave})>{}),
        // 營業時間（只在公版，跟班表頁一樣）：公布前先說哪一段沒人上班
        AppConfig.selfSignup ? _repo.storeHours(_store).then<StoreHours?>((v) => v, onError: (_) => null) : Future<StoreHours?>.value(),
        if (AppConfig.selfSignup && !StoreFeatures.ofStore(_store).shiftCodes)
          _repo.shiftMarkTimes(_store).then<List<ShiftMarkTime>>((v) => v, onError: (_) => const <ShiftMarkTime>[]),
      ]);
      if (!mounted || load != _loads) return;
      _cur = r[0] as ShiftMonth;
      _prev = r[1] as ShiftMonth;
      _next = r[2] as ShiftMonth;
      _setup = r[3] as ShiftPlanSetup;
      _version = version;
      _saved = r[4] as ShiftPlanDraft?;
      _hours = r[6] as StoreHours?;
      if (r.length > 7) _markTimes = r[7] as List<ShiftMarkTime>;
      _dates = r[5] as Map<String, ({DateTime? hire, DateTime? leave})>;
      _error = null;
      _keep = _cur!.marks.values.any((m) => m.isNotEmpty);
      _locked.clear();
      _off.clear();
      _dirty = false;
      _conflicts.clear();
      if (_saved != null) {
        final ids = {for (final p in _people) p.id};
        final restored = restorePlanDraft(ids: ids, days: _days, past: _pastDays,
            saved: _saved!, live: _cur!.marks);
        _entries = restored.entries;
        for (final e in _saved!.locked.entries) {
          if (ids.contains(e.key)) _locked[e.key] = e.value.where((d) => d > _pastDays).toSet();
        }
        _conflicts.addAll(restored.conflicts);
        for (final x in _conflicts) {
          // 主班表有調整的格子（含被清空）先鎖住，直到店長自己解除。
          _locked.putIfAbsent(x.id, () => {}).add(x.day);
        }
        _pre = _precheck();
        _validate();
        setState(() {});
        return;
      }
      _entries = null;
      _check = null;
      _begin();
    } catch (e) {
      if (mounted && load == _loads) setState(() => _error = e);
    }
  }

  /// 到職日、離職日（最後工作日）：到職前、離職後的日子不排，整個月都不在的人不列
  Map<String, ({DateTime? hire, DateTime? leave})> _dates = const {};

  /// 這個月第幾天才到職（之前的日子不排；GPT CR-HR-23）；這個月以前就到職、沒填＝1，這個月還沒到職＝null
  int? _hireFrom(String id) {
    final d = _dates[id]?.hire;
    if (d == null || !d.isAfter(DateTime(_m.year, _m.month))) return 1;
    return d.year == _m.year && d.month == _m.month ? d.day : null;
  }

  /// 最後工作日是這個月的第幾天之後就不排（不在這個月＝null）
  int? _leaveAfter(String id) {
    final d = _dates[id]?.leave;
    if (d == null) return null;
    if (d.isBefore(DateTime(_m.year, _m.month))) return 0;
    if (d.year == _m.year && d.month == _m.month) return d.day;
    return null;
  }

  List<ShiftPerson> get _people {
    // 只來支援的人（ops 0252）：自動排班不排他；這個月已經手動排了班的才列進來，那幾格照舊、算進人力（Codex P2）
    bool hasShift(ShiftPerson p) => (_cur!.marks[p.id] ?? const {}).values.any((m) => m.isNotEmpty);
    final ps = _cur!.people
        .where((p) => p.active && (!p.supportOnly || hasShift(p)) && _leaveAfter(p.id) != 0 && (_hireFrom(p.id) != null || hasShift(p)))
        .toList();
    return [...ps.where((p) => p.isFull), ...ps.where((p) => !p.isFull)];
  }

  double get _defaultOff => (_days * 9 / 31).roundToDouble();

  /// 還沒排：先看正職的應休有沒有填（老闆 2026-11-12：沒填不讓排，帶上個月的數字給店長確認）
  void _begin() {
    final missing = [
      for (final p in _people)
        if (_planFull(p, _setup) && _cur!.stats[p.id]?.shouldOff == null) p,
    ];
    if (missing.isNotEmpty) {
      for (final p in missing) {
        _off[p.id] = _prev?.stats[p.id]?.shouldOff ??
            _setup!.rules[p.id]?.monthOff ??
            _defaultOff;
      }
      setState(() => _offAsk = true);
      return;
    }
    _start();
  }

  Future<void> _confirmOff() async {
    setState(() => _busy = true);
    try {
      for (final e in _off.entries) {
        final old = _cur!.stats[e.key];
        if (old?.shouldOff == e.value) continue; // 沒改的不存，免得蓋掉別台剛改的補休
        await _repo.saveShiftStats(
          _store,
          e.key,
          _m,
          ShiftStats(
            shouldOff: e.value,
            prevUnused: old?.prevUnused,
            compUnused: old?.compUnused,
            specialTotal: old?.specialTotal,
          ),
        );
      }
      _cur = await _repo.shiftMonth(_store, _m);
      if (!mounted) return;
      _off.clear();
      _offAsk = false;
      _busy = false;
      _start();
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  /// 把所有正職的應休叫出來改（草稿上的「改應休天數」、設定衝突時用）
  void _editOff() {
    for (final p in _people) {
      if (_planFull(p, _setup))
        _off[p.id] = _cur!.stats[p.id]?.shouldOff ??
            _prev?.stats[p.id]?.shouldOff ??
            _defaultOff;
    }
    setState(() => _offAsk = true);
  }

  /// 已經有草稿、只是回頭改應休：不改就回草稿
  bool get _offEditing => _offAsk && _entries != null;

  void _cancelOff() => setState(() {
        _off.clear();
        _offAsk = false;
      });

  /// 停用的班別：新的排班不能再用（Codex P2）
  Set<String> get _hidden => hiddenCodes(_cur?.options);

  /// 上個月最常排的上班記號（沒設排班條件時用；停用的班別、隱城兼職預設裡已刪掉的時段不算）
  List<String> _usualMarks(ShiftPerson p) => usualWorkMarks(
        [for (final sm in [_prev, _cur]) sm?.marks[p.id] ?? const <int, String>{}],
        hidden: _hidden,
        stale: StoreFeatures.ofStore(_storeId).shiftCodes
            ? const {}
            : stalePartDefaults(_setup?.partWeekdayMarks ?? const {}, storeRanges(_storeId, _cur?.options)),
      );

  int _tailRun(ShiftMonth? sm, String id) {
    if (sm == null) return 0;
    var n = 0;
    for (var d = sm.days; d >= 1 && _isWork(sm.mark(id, d)); d--) {
      n++;
    }
    return n;
  }

  int _headRun(ShiftMonth? sm, String id) {
    if (sm == null) return 0;
    var n = 0;
    for (var d = 1; d <= sm.days && _isWork(sm.mark(id, d)); d++) {
      n++;
    }
    return n;
  }

  List<PlanPerson> _planPeople() {
    final s = _setup!;
    final hidden = _hidden;
    return [
      for (final p in _people)
        () {
          final r = s.rules[p.id];
          final full = _planFull(p, s);
          final usual = _usualMarks(p);
          // 排班條件裡選了已經停用的班別：自動排班不用它
          final ruleMarks = [for (final m in r?.marks ?? const <String>[]) if (!hidden.contains(m)) m];
          return PlanPerson(
            id: p.id,
            name: p.label,
            full: full,
            // 過去空白的日子沒上班、也不能再排：要上的天數照剩下的天數比例算（應休換算成整個月的天數）
            offTarget: _days -
                (_days -
                        (_cur!.stats[p.id]?.shouldOff ??
                            _off[p.id] ??
                            r?.monthOff ??
                            _defaultOff)) *
                    _scaled(p.id),
            minShifts: r?.minShifts == null ? null : (r!.minShifts! * _scaled(p.id)).round(),
            maxShifts: r?.maxShifts == null ? null : (r!.maxShifts! * _scaled(p.id)).round(),
            maxConsecutive: r?.maxConsecutive ?? defaultMaxConsecutive,
            noWeekdays: r?.noWeekdays ?? const {},
            marks: ruleMarks.isNotEmpty
                ? ruleMarks
                : (usual.isNotEmpty
                    ? usual
                    : _defaultMarks(_storeId, full, _cur!.options)),
            // 兼職沒指定班別與上班時間（或指定 V）的星期照店家的兼職預設時段（0174）
            weekdayMarks: planWeekdayMarks(
              part: !p.isFull,
              ruleMarks: ruleMarks,
              ruleWeekdayMarks: r?.weekdayMarks ?? const {},
              // 只有看天數的店（沒開班別代碼，例隱城）用；只用還在時段清單上的時段
              partDefault: StoreFeatures.ofStore(_storeId).shiftCodes ? const {} : s.partWeekdayMarks ?? const {},
              hidden: hidden,
              valid: {...storeRanges(_storeId, _cur!.options), 'V'},
            ),
            preferRun: s.preferRun,
            prevRun: _tailRun(_prev, p.id),
            nextRun: _headRun(_next, p.id),
            busy: s.otherStoreDays[p.id] ?? const {},
          );
        }(),
    ];
  }

  /// 照班別設人數的班別（只在公版、用班別代碼的店；ops 0191）
  List<String> get _markCodes => [for (final c in _markStaffCodes(_storeId, _cur?.options)) c.mark];

  /// 日 → 每個班別要幾人（特別日子只設總人數：照那個星期的比例分）；空＝照每天總人數
  Map<int, Map<String, int>> get _markNeed {
    final codes = _markCodes;
    if (codes.isEmpty) return const {};
    final past = _pastDays;
    return {
      for (var d = 1; d <= _days; d++)
        d: d <= past ? <String, int>{} : () {
          final base = _markNeedOf(_setup!.staffing[_wd(d)], codes);
          final sp = _setup!.specialDays[d];
          return sp == null ? base : scaleMarkNeed(base, sp);
        }(),
    };
  }

  /// 班別代碼 → 時段（兼職的時段算進最像的班別；停用的班別也放，舊格子照樣算得出來）
  Map<String, String?> get _codeTimes => {for (final c in _cur?.options?.allCodes ?? const <ShiftMarkOption>[]) c.mark: c.span};

  /// 公版：班別的中文名稱（ops 0196）。問題清單寫名稱，跟草稿格子一樣（兩家店是空的，照舊寫代碼）
  Map<String, String> get _markLabels => storeCodeLabels(_cur?.options);

  Map<int, int> get _need {
    final mk = _markNeed;
    final past = _pastDays;
    return {
      for (var d = 1; d <= _days; d++)
        d: d <= past
            ? 0
            : mk[d]?.values.fold<int>(0, (a, b) => a + b) ?? _setup!.specialDays[d] ?? _setup!.staffing[_wd(d)]?.need ?? 3,
    };
  }
  Map<int, int> get _minFull {
    final need = _need;
    return {
      for (var d = 1; d <= _days; d++)
        d: (_setup!.staffing[_wd(d)]?.minFull ?? 0).clamp(0, need[d]!),
    };
  }

  /// 排的時候不動的格子：已經排好的（有開「保留」）＋草稿裡手動改過的
  Map<String, Map<int, String>> _fixed({bool gapsOnly = false}) {
    final f = <String, Map<int, String>>{};
    for (final p in _people) {
      if (gapsOnly) {
        f[p.id] = fixedDraftGaps(
          draft: _entries![p.id] ?? const {},
          live: _cur!.marks[p.id] ?? const {},
          locked: _locked[p.id] ?? const {},
          days: _days,
          past: _pastDays,
          supportOnly: p.supportOnly,
          hireFrom: _hireFrom(p.id) ?? _days + 1,
          leaveAfter: _leaveAfter(p.id),
        );
        continue;
      }
      final row = <int, String>{};
      for (final e in (_cur!.marks[p.id] ?? const <int, String>{}).entries) {
        // 已經請好的病假、事假（ops 0367）：沒開「保留」也不能排班
        if (_keep || ShiftMonth.isAbsence(e.value)) row[e.key] = e.value;
      }
      // 過去的日子照現在的班表、不能改（空白＝留空白）
      for (var d = 1; d <= _pastDays; d++) {
        row[d] = _cur!.marks[p.id]?[d] ?? '';
      }
      // 只來支援：整個月照現在的班表（手動排的留著、其他天不排）
      if (p.supportOnly) {
        for (var d = 1; d <= _days; d++) {
          row[d] = _cur!.marks[p.id]?[d] ?? '';
        }
      }
      // 到職前：照現在的班表（手動排的留著），不幫他排
      final hire = _hireFrom(p.id) ?? _days + 1;
      for (var d = 1; d < hire; d++) {
        row[d] = _cur!.marks[p.id]?[d] ?? '';
      }
      // 最後工作日之後：不排
      final leave = _leaveAfter(p.id);
      if (leave != null) {
        for (var d = leave + 1; d <= _days; d++) {
          row[d] = '';
        }
      }
      for (final d in _locked[p.id] ?? const <int>{}) {
        if (d <= _pastDays || d < hire || (leave != null && d > leave)) continue;
        final m = _entries?[p.id]?[d];
        // 手動清成空白的格子也要鎖住（空字串＝這格留空白、不能排；Codex P2）
        row[d] = m ?? '';
      }
      f[p.id] = row;
    }
    return f;
  }

  /// 排前檢查＋沒有可以排的班別（停用光了）也要先擋下來，不能硬排（Codex P2）
  List<PlanIssue> _precheck() => [
        for (final p in _planPeople())
          if (p.marks.isEmpty)
            PlanIssue('noMark', 0, '${p.name} 沒有可以排的班別（班別都停用了），請到「班別與上班時間」恢復或新增一個',
                personId: p.id),
        ..._precheckCore(),
      ];

  List<PlanIssue> _precheckCore() => precheckPlan(
        year: _m.year,
        month: _m.month,
        people: _planPeople(),
        needByDay: _need,
        minFullByDay: _minFull,
        fixed: _fixed(),
        requests: _setup!.requests,
        pairRules: _setup!.pairRules,
        markNeedByDay: _markNeed,
        codeTimes: _codeTimes,
        markLabels: _markLabels,
      );

  void _start() {
    _pre = _precheck();
    if (_pre.any((i) => i.level == 0)) {
      // 設定互相衝突：不排。已經有草稿的話要留著（連同手動鎖住的格子），只跳出說明（Codex P2）；
      // 還沒有草稿時，畫面會顯示「先改好才能排」。
      // 留著的草稿要照新的設定重新檢查，不然畫面跟公布會用到舊的檢查結果（Codex P2）
      setState(() {
        if (_entries != null) _validate();
      });
      if (_entries != null) _showBlocked();
      return;
    }
    _run();
  }

  Future<void> _showBlocked() async {
    final r = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('有設定互相衝突，這次沒有重排'),
        content: SingleChildScrollView(
          child: Text(
            '${_pre.where((i) => i.level == 0).map((i) => '・${i.text}').join('\n')}\n\n目前的草稿（包含你改過的格子）都還在。改好設定後再按「整月重排」。',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('先不改')),
          TextButton(
              onPressed: () => Navigator.pop(c, 'off'),
              child: const Text('改應休天數')),
          FilledButton(
              onPressed: () => Navigator.pop(c, 'rules'),
              child: const Text('改排班條件')),
        ],
      ),
    );
    if (!mounted) return;
    if (r == 'off') _editOff();
    if (r == 'rules') _openRules();
  }

  Future<void> _run({bool gapsOnly = false}) async {
    final res = planShifts(
      year: _m.year,
      month: _m.month,
      people: _planPeople(),
      needByDay: _need,
      minFullByDay: _minFull,
      fixed: _fixed(gapsOnly: gapsOnly),
      gapsOnly: gapsOnly,
      requests: _setup!.requests,
      pairRules: _setup!.pairRules,
      markNeedByDay: _markNeed,
      codeTimes: _codeTimes,
      markLabels: _markLabels,
      seed: _seed,
    );
    final next = {for (final e in res.entries.entries) e.key: Map<int, String>.from(e.value)};
    // 特休套用與既有草稿都不可覆寫已過營業日。
    _retainPast(next);
    if (_entries != null) {
      final changes = _differences(_entries!, next);
      if (changes.isEmpty) {
        setState(_validate);
        showMessage(context, gapsOnly ? '找不到符合條件的空格，原本的班都保留了' : '這次結果跟原本的草稿一樣');
        return;
      }
      final accept = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(gapsOnly ? '補上 ${changes.length} 個班？' : '重排會改 ${changes.length} 格'),
          content: SingleChildScrollView(child: Text(changes.join('\n'))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('更新草稿')),
          ],
        ),
      );
      if (!mounted) return;
      if (accept != true) {
        setState(_validate);
        return;
      }
    }
    setState(() {
      _entries = next;
      _validate();
      _tries = res.tries;
      _dirty = true;
    });
  }

  void _retainPast(Map<String, Map<int, String>> plan) {
    final past = _pastDays;
    for (final entry in plan.entries) {
      for (var d = 1; d <= past; d++) {
        final mark = _cur!.mark(entry.key, d);
        if (mark == null) {
          entry.value.remove(d);
        } else {
          entry.value[d] = mark;
        }
      }
    }
  }

  List<String> _differences(Map<String, Map<int, String>> a, Map<String, Map<int, String>> b) {
    final labels = _markLabels;
    String label(String? m) => labels[m] ?? m ?? '空白';
    return [
      for (final p in _people)
        for (var d = 1; d <= _days; d++)
          if (a[p.id]?[d] != b[p.id]?[d])
            '${_m.month}/$d ${p.shortLabel}　${label(a[p.id]?[d])} → ${label(b[p.id]?[d])}',
    ];
  }

  Future<void> _reviewConflicts() async {
    final selected = <PlanConflict>{};
    final names = {for (final p in _people) p.id: p.shortLabel};
    final labels = _markLabels;
    String label(String? m) => labels[m] ?? m ?? '空白';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(
        title: const Text('草稿與主班表有差異'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('先保留主班表。想改回草稿的格子請打勾。'),
          for (final x in _conflicts)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${_m.month}/${x.day}　${names[x.id]}'),
              subtitle: Text('主班表 ${label(x.live)}　草稿 ${label(x.draft)}'),
              value: selected.contains(x),
              onChanged: (v) => update(() {
                if (v == true) { selected.add(x); } else { selected.remove(x); }
              }),
            ),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true),
              child: Text(selected.isEmpty ? '保留主班表' : '採用勾選的 ${selected.length} 格')),
        ],
      )),
    );
    if (!mounted || ok != true) return;
    setState(() {
      for (final x in selected) {
        if (x.day <= _pastDays) continue;
        if (x.draft == null) {
          _entries![x.id]!.remove(x.day);
        } else {
          _entries![x.id]![x.day] = x.draft!;
        }
      }
      _conflicts.clear();
      _dirty = true;
      _validate();
    });
  }

  void _validate() {
    _check = _dropPast(validateSchedule(
      year: _m.year,
      month: _m.month,
      people: _planPeople(),
      needByDay: _need,
      minFullByDay: _minFull,
      entries: _entries ?? const {},
      requests: _setup!.requests,
      pairRules: _setup!.pairRules,
      markNeedByDay: _markNeed,
      codeTimes: _codeTimes,
      markLabels: _markLabels,
      nobody: (d, marks) => nobodyTimes(_hours, DateTime(_m.year, _m.month, d), [
        for (final m in marks)
          ShiftMonth.isRange(m)
              ? m
              : _codeHours == null
                  ? markTimeOn(_markTimes, m, DateTime(_m.year, _m.month, d))
                  : _codeTimes[m],
      ]),
    ));
  }

  int get _changed {
    var n = 0;
    for (final p in _people) {
      for (var d = 1; d <= _days; d++) {
        if (_entries?[p.id]?[d] != _cur!.mark(p.id, d)) n++;
      }
    }
    return n;
  }

  // ---------------- 改格子 ----------------
  Future<void> _editCell(ShiftPerson p, int d) async {
    if (d <= _pastDays) return;
    final cur = _entries?[p.id]?[d];
    final locked = _locked[p.id]?.contains(d) ?? false;
    final req = _setup!.requests[p.id]?[d];
    final busy = _setup!.otherStoreDays[p.id]?.contains(d) ?? false;
    final date = DateTime(_m.year, _m.month, d);
    final dates = _dates[p.id];
    final outside = d < (_hireFrom(p.id) ?? _days + 1)
        ? '這天還沒到職（${DateFormat('M/d').format(dates!.hire!)} 到職）'
        : d > (_leaveAfter(p.id) ?? _days)
            ? '這天已經離職（最後工作日 ${DateFormat('M/d').format(dates!.leave!)}）'
            : null;
    String chipLabel(String mark) {
      final label = _markLabels[mark] ?? mark;
      if (!AppConfig.selfSignup || mark != 'V') return label;
      // V 是這一天店裡的班別時間。個人另排的時段是另一個選項，不套在 V 上。
      final range = _codeHours == null ? markTimeOn(_markTimes, mark, date) : _codeTimes[mark];
      final parsed = ShiftSpan.parse(range);
      return parsed == null ? '$label・未設定時間' : '$label・${parsed.text(nextDay: true)}';
    }
    final probs = [
      for (final i in _check?.issues ?? const <PlanIssue>[])
        if (i.personId == p.id && i.days.contains(d) && i.level <= 1) i.text,
    ];
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.card,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${p.label}・${DateFormat('M/d（E）', 'zh_TW').format(date)}',
                style: const TextStyle(
                  fontSize: AppType.title,
                  fontWeight: FontWeight.w700,
                ),
              ),
              // 特休（店長劃的）不能寫成「想上班」
              if (requestHint(req, full: _planFull(p, _setup)) case final hint?)
                Text(
                  hint,
                  style: TextStyle(
                    color: AppColors.warn,
                    fontSize: AppType.small,
                  ),
                ),
              // 自動排班不排這幾天，手動要排就先講清楚（GPT CR-HR-23）
              if (outside != null)
                Text(
                  outside,
                  style: TextStyle(
                    color: AppColors.warn,
                    fontSize: AppType.small,
                  ),
                ),
              if (busy)
                Text(
                  '這天在另一家店已經有班',
                  style: TextStyle(
                    color: AppColors.bad,
                    fontSize: AppType.small,
                  ),
                ),
              for (final t in probs)
                Text(
                  t,
                  style: TextStyle(
                    color: AppColors.bad,
                    fontSize: AppType.small,
                  ),
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final m in {
                    ..._storeMarks(_storeId, _cur!.options),
                    ...storeRanges(_storeId, _cur!.options),
                    if (AppConfig.selfSignup && ShiftMonth.isRange(cur)) cur!,
                    ..._usualMarks(p),
                    ...?_setup!.rules[p.id]?.weekdayMarks.values,
                  }.where((m) => m == cur || !_hidden.contains(m)))
                    SelectChip(
                      label: Text(chipLabel(m)),
                      selected: m == cur,
                      selectedColor: widget.markBg(m) ?? AppColors.cardHigh,
                      onSelected: (_) => Navigator.pop(c, m),
                    ),
                  ActionChip(
                    label: const Text('清除'),
                    onPressed: () => Navigator.pop(c, ''),
                  ),
                  if (locked)
                    ActionChip(
                      avatar: const Icon(Icons.lock_open, size: 16),
                      label: const Text('解除鎖定'),
                      onPressed: () => Navigator.pop(c, '\u0000'),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '手動修改後會鎖定，整月重排時保留。',
                style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || picked == null || d <= _pastDays) return;
    setState(() {
      _conflicts.removeWhere((x) => x.id == p.id && x.day == d);
      if (picked == '\u0000') {
        _locked[p.id]?.remove(d);
      } else {
        final m = _entries!.putIfAbsent(p.id, () => {});
        if (picked.isEmpty) {
          m.remove(d);
        } else {
          m[d] = picked;
        }
        _locked.putIfAbsent(p.id, () => {}).add(d);
      }
      _dirty = true;
      _validate();
    });
  }

  // ---------------- 存草稿／公布 ----------------
  Map<String, Map<int, String>> _planOut() {
    final plan = {
      for (final p in _people)
        p.id: Map<int, String>.from(_entries?[p.id] ?? const {}),
    };
    _retainPast(plan);
    return plan;
  }

  Future<bool> _saveDraft({bool quiet = false}) async {
    if (_conflicts.isNotEmpty) {
      await _reviewConflicts();
      if (!mounted || _conflicts.isNotEmpty) return false;
    }
    setState(() => _busy = true);
    try {
      final snapshot = snapshotPlanDraft(_planOut(), _cur!.marks);
      final at = await _repo.saveShiftPlanDraft(_store, _m, snapshot, _locked,
          check: true, expectedAt: _saved?.updatedAtRaw);
      if (!mounted) return true;
      setState(() {
        _busy = false;
        _dirty = false;
        _conflicts.clear();
        _saved = ShiftPlanDraft(
          snapshot,
          {
            for (final e in _locked.entries) e.key: {...e.value},
          },
          '你',
          DateTime.now(),
          updatedAtRaw: at,
        );
      });
      if (!quiet) showMessage(context, '草稿存好了，還沒公布（員工看不到）');
      return true;
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
      return false;
    }
  }

  Future<void> _discardDraft() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('丟掉這份草稿，重新排？'),
        content: const Text('草稿裡手動改過的格子都會不見。已經公布的班表不受影響。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('丟掉重排'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await _repo.deleteShiftPlanDraft(_store, _m, check: true, expectedAt: _saved?.updatedAtRaw);
      if (!mounted) return;
      _saved = null;
      _conflicts.clear();
      _locked.clear();
      _entries = null;
      _check = null;
      _dirty = false;
      _busy = false;
      _begin();
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  Future<void> _publish() async {
    if (_conflicts.isNotEmpty) {
      await _reviewConflicts();
      if (!mounted || _conflicts.isNotEmpty) return;
    }
    _retainPast(_entries!);
    setState(_validate);
    final c = _check!;
    final diffs = _differences(_cur!.marks, _entries!);
    final blocks = [
      for (final i in c.issues)
        if (i.level == 0) i.text,
    ];
    if (blocks.isNotEmpty) {
      // 這個月的「填指休」在班表頁上不一定有入口（已經排好、或是這個月）：被指休、特休擋下時直接帶過去
      final byRequest = c.issues.any((i) => i.level == 0 && i.code == 'off');
      final go = await showDialog<bool>(
        context: context,
        builder: (x) => AlertDialog(
          title: const Text('還不能公布'),
          content: SingleChildScrollView(
            child: Text(
              '${blocks.map((t) => '・$t').join('\n')}\n\n這幾格要先改掉（紅框的格子）。如果那個人真的可以來，請先到「填指休」把那天拿掉。',
            ),
          ),
          actions: [
            if (byRequest)
              TextButton(
                onPressed: () => Navigator.pop(x, true),
                child: const Text('去填指休'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(x),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
      if (go == true && mounted) await _openRequests();
      return;
    }
    final probs = [
      for (final i in c.issues)
        if (i.level == 1 || i.level == 2) i.text,
    ];
    final hasData = _cur!.marks.values.any((m) => m.isNotEmpty);
    final ok = await showDialog<bool>(
      context: context,
      builder: (x) => AlertDialog(
        title: Text('公布 ${_m.month} 月班表？'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (hasData && diffs.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text('查看 ${diffs.length} 格變動'),
                  children: [Text(diffs.join('\n'))],
                ),
              if (probs.isNotEmpty) ...[
                Text(
                  '還有 ${probs.length} 個問題沒處理：',
                  style: TextStyle(
                    color: AppColors.bad,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                for (final t in probs.take(6))
                  Text('・$t', style: const TextStyle(fontSize: AppType.small)),
                if (probs.length > 6)
                  Text(
                    '…還有 ${probs.length - 6} 個',
                    style: TextStyle(
                      color: AppColors.muted,
                      fontSize: AppType.small,
                    ),
                  ),
                const SizedBox(height: 12),
              ],
              // 人數夠、但早班只排到中午這種：公布前說一次是哪一段（實測 2026-12-30 A02）
              if (c.issues.any((i) => i.code == 'partial')) ...[
                for (final i in c.issues)
                  if (i.code == 'partial')
                    Text('・${i.text}', style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
                const SizedBox(height: 12),
              ],
              Text(
                [
                  if (hasData)
                    '${_m.month} 月目前的班會換成這份草稿（$_changed 格不同）。'
                  else
                    '會把這份草稿排進 ${_m.month} 月班表。',
                  '公布後員工就看得到，小鈴鐺會通知。',
                  '只會改班表上顯示中的人；備註、統計數字不動。公布後還是可以點格子修改。',
                ].join('\n\n'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(x, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(x, true),
            child: Text(probs.isEmpty ? '公布' : '還是要公布'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final n = await _repo.applyShiftPlan(
        _store,
        _m,
        _planOut(),
        expected: _version,
        draftCheck: true,
        draftAt: _saved?.updatedAtRaw,
      );
      markOverviewDataChanged(); // 總覽的人事、損益跟著重算（驗收報告 GPT63C 01）
      if (mounted) {
        _dirty = false;
        showMessage(context, '${_m.month} 月班表公布了（$n 格）');
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (!mounted) return;
      if ('$e'.contains('SHIFT_CHANGED')) {
        // 班表在調整的時候被別人改過：先把草稿存起來，重新載入後讓使用者對照再公布
        // 草稿沒存成功就不要重新載入（重新載入會把畫面上的草稿換掉）：留在原畫面讓使用者再試（Codex P2）
        final saved = await _saveDraft(quiet: true);
        if (!mounted) return;
        if (!saved) {
          setState(() => _busy = false);
          showMessage(context, '班表剛剛被別人改過，這次沒有公布；草稿也沒存成功，請先按「存草稿」再試一次',
              error: true);
          return;
        }
        await showDialog<void>(
          context: context,
          builder: (x) => AlertDialog(
            title: const Text('班表剛剛被別人改過'),
            content: const Text(
              '為了不蓋掉對方改的，這次沒有公布。\n\n你的草稿已經先存起來了。按「重新載入」後，框起來的格子＝跟現在班表不一樣的地方，確認後再公布一次。',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(x),
                child: const Text('重新載入'),
              ),
            ],
          ),
        );
        if (mounted) {
          setState(() {
            _busy = false;
            _cur = null;
          });
          _load();
        }
        return;
      }
      setState(() => _busy = false);
      showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _leave() async {
    final r = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('草稿還沒存'),
        content: const Text('現在離開的話，這份草稿（包含手動改的格子）會不見。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('繼續調整'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, 'drop'),
            child: const Text('不存，離開'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, 'save'),
            child: const Text('存草稿再離開'),
          ),
        ],
      ),
    );
    if (r == null || !mounted) return;
    if (r == 'save' && !await _saveDraft(quiet: true)) return;
    if (mounted) {
      setState(() => _dirty = false);
      Navigator.pop(context, false);
    }
  }

  Future<void> _openRules() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ShiftRulesScreen(
          membership: widget.membership,
          month: _m,
          people: _cur!.people,
          options: _cur!.options,
        ),
      ),
    );
    if (!mounted) return;
    await _afterSetupChanged();
  }

  /// 到「填指休」把擋住的指休、特休拿掉，回來照新的重新檢查
  Future<void> _openRequests() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ShiftRequestScreen(membership: widget.membership, month: _m),
      ),
    );
    if (!mounted) return;
    await _afterSetupChanged(rules: false);
  }

  /// [rules]：改的是排班條件（要提醒可以照新的條件再排一次）；只改了指休就不用
  Future<void> _afterSetupChanged({bool rules = true}) async {
    // 條件改了：重新讀設定。已經有草稿就只重新檢查（不動格子），還沒排出來就重排
    try {
      _setup = await shiftPlanSetupWithHours(_repo, _store, _m);
      if (!mounted) return;
      if (_entries == null ||
          (_saved == null && _locked.values.every((x) => x.isEmpty))) {
        // 還沒排出來，或草稿還沒手動改過、也沒存過 → 直接照新的條件重排
        _start();
      } else {
        // 草稿已經動過：不動格子，只照新的條件重新檢查
        setState(() {
          _pre = _precheck();
          _validate();
        });
        if (rules && !(_check?.clean ?? true)) {
          showMessage(context, '排班條件改了。按「整月重排」會照新的條件重排（鎖住的格子不動）');
        }
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _jumpTo(int d) async {
    // 問題清單在草稿下面：先把草稿捲回畫面上，再左右捲到那一天。
    // 往下捲很遠時，草稿已經離開清單的快取、還沒建立（Codex P2）：先捲回最上面，等它出現再捲。
    if (_gridKey.currentContext == null && _vScroll.hasClients) {
      await _vScroll.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    final grid = _gridKey.currentContext;
    if (grid != null && grid.mounted) {
      Scrollable.ensureVisible(
        grid,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    }
    if (!_hScroll.hasClients) return;
    _hScroll.animateTo(
      _offsetFor(d).clamp(0.0, _hScroll.position.maxScrollExtent),
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  // ---------------- 畫面 ----------------
  Widget _cell(
    String? text, {
    Color? bg,
    Color? frame,
    bool header = false,
    double w = _cellW,
    Color? dot,
    bool lock = false,
    bool conflict = false,
    VoidCallback? onTap,
    Color? color,
    double gap = 0,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          width: w,
          height: header ? 36 : 34,
          margin: EdgeInsets.fromLTRB(1 + gap, 1, 1, 1),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppRadius.xs),
            border: frame != null
                ? Border.all(color: frame, width: 2)
                : (bg == null && !header
                    ? Border.all(color: AppColors.cardHigh)
                    : null),
          ),
          child: Stack(
            children: [
              Center(
                child: Text(
                  text ?? '',
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: TextStyle(
                    fontSize: header
                        ? 11
                        : (text != null && text.length > 4 ? 10 : 12),
                    height: 1.1,
                    color: color,
                  ),
                ),
              ),
              if (dot != null)
                Positioned(
                  right: 2,
                  top: 2,
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration:
                        BoxDecoration(color: dot, shape: BoxShape.circle),
                  ),
                ),
              if (lock)
                Positioned(
                  left: 1,
                  top: 1,
                  child: Icon(Icons.lock, size: 9, color: AppColors.muted),
                ),
              if (conflict)
                Positioned(
                  right: 1,
                  bottom: 1,
                  child: Icon(Icons.error, size: 10, color: AppColors.bad, semanticLabel: '排班衝突'),
                ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final ready = _cur != null && _setup != null;
    return PopScope(
      canPop: !_offEditing && !(_dirty && _entries != null),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (!_offEditing) {
          _leave();
        } else if (!_busy) {
          _cancelOff();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('自動排 ${_m.month} 月班表'),
          actions: [
            if (ready)
              appBarAction(icon: Icons.tune, label: '排班條件', stacked: true, onPressed: _busy ? null : _openRules), // 上圖下字，標題才放得下
          ],
        ),
        body: _error != null
            ? ErrorView(message: friendlyError(_error!), onRetry: _load)
            : !ready
                ? const Center(child: CircularProgressIndicator())
                : _offAsk
                    ? _offBody()
                    : _entries == null
                        ? _blockedBody()
                        : _body(),
      ),
    );
  }

  /// 第一步：確認正職這個月休幾天
  Widget _offBody() {
    final holidays = [
      if (AppConfig.selfSignup)
        for (final day in lsaHolidays)
          if (day.year == _m.year && day.month == _m.month)
            '${_md.format(day)}（${_wdNames[day.weekday - 1]}）',
    ];
    final fulls = [
      for (final p in _people)
        if (_off.containsKey(p.id)) p,
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        Text(
          _offEditing ? '改 ${_m.month} 月正職應休天數' : '先確認 ${_m.month} 月正職休幾天',
          style: const TextStyle(
            fontSize: AppType.title,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _offEditing
              ? '存好會照新的天數重排，鎖住的格子不動。特休另計。'
              : AppConfig.selfSignup ? '確認後存入應休天數，特休另計。' : '預設沿用上月天數，特休另計。確認後存入班表「應休」。',
          style: TextStyle(color: AppColors.muted, fontSize: AppType.small),
        ),
        if (holidays.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            Text('國定假日', style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600)),
            for (final day in holidays) Text(day),
          ]),
        ],
        // 公版：預設沿用上個月，但每個月週末、國定假日天數不一樣（操作驗收 2026-12-22：1 月照上個月帶 9 天，
        // 其實是 10 個週末日＋元旦＝11 天）。只給參考，按了才改
        if (AppConfig.selfSignup) ..._offReference(),
        const SizedBox(height: 12),
        SectionCard(
          child: Column(
            children: [
              for (final p in fulls)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.shortLabel,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              // 休幾天右邊的加減就看得到，這裡只寫上幾天，手機上才不會折行（操作驗收 2026-12-22）
                              '上班 ${_days - _off[p.id]!.round()} 天'
                              '${_prev?.stats[p.id]?.shouldOff != null ? '・上個月休 ${_n(_prev!.stats[p.id]!.shouldOff!)} 天' : ''}',
                              style: TextStyle(
                                color: AppColors.muted,
                                fontSize: AppType.small,
                              ),
                            ),
                          ],
                        ),
                      ),
                      _Stepper(
                        value: _off[p.id]!.round(),
                        min: 0,
                        max: _days,
                        onChanged: (x) =>
                            setState(() => _off[p.id] = x.toDouble()),
                        suffix: ' 天',
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('plan-off-save'),
          onPressed: _busy || (_offEditing && _off.entries.every((e) => _cur!.stats[e.key]?.shouldOff == e.value))
              ? null
              : _confirmOff,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(_offEditing ? '存好並重排' : '確認，開始排班'),
        ),
        if (_offEditing) ...[
          const SizedBox(height: 8),
          TextButton(onPressed: _busy ? null : _cancelOff, child: const Text('取消')),
        ],
      ],
    );
  }

  List<Widget> _offReference() {
    final r = monthOffReference(_m);
    final total = r.weekends + (r.holidays ?? 0);
    final differs = _off.values.any((v) => v.round() != total);
    return [
      const SizedBox(height: 4),
      Row(children: [
        Expanded(
          child: Text(
              (r.holidays ?? 0) > 0
                  ? '週休二日 ${r.weekends} 天＋國定假日 ${r.holidays} 天＝$total 天'
                  : '週休二日是 ${r.weekends} 天',
              key: const Key('plan-off-reference'),
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ),
        if (differs)
          TextButton(
            key: const Key('plan-off-all'),
            onPressed: () => setState(() => _off.updateAll((_, __) => total.toDouble())),
            child: Text('都改成 $total 天'),
          ),
      ]),
    ];
  }

  /// 設定互相衝突：先講清楚，不硬排
  Widget _blockedBody() => ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text(
            '有設定互相衝突，先改好才能排',
            style: TextStyle(
              fontSize: AppType.title,
              fontWeight: FontWeight.w700,
              color: AppColors.bad,
            ),
          ),
          const SizedBox(height: 10),
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final i in _pre.where((i) => i.level == 0))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('・${i.text}'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _editOff,
                  child: const Text('改應休天數'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _openRules,
                  child: const Text('改排班條件'),
                ),
              ),
            ],
          ),
        ],
      );

  Widget _issueLine(PlanIssue i) => InkWell(
        onTap: i.days.isEmpty ? null : () => _jumpTo(i.days.first),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  '・${i.text}',
                  style: const TextStyle(fontSize: AppType.small),
                ),
              ),
              if (i.days.isNotEmpty)
                Icon(Icons.chevron_right, size: 16, color: AppColors.muted),
            ],
          ),
        ),
      );

  Future<void> _personSummary(ShiftPerson p) async {
    final row = _entries![p.id] ?? const <int, String>{};
    final labels = _markLabels;
    final times = _codeTimes;
    var defaults = const <ShiftMarkTime>[];
    if (_codeHours == null && (row.containsValue('V') || row.containsValue('O'))) {
      try {
        defaults = await _repo.shiftMarkTimes(_store);
      } catch (_) {
        // 查不到班別時間就標示未計時，不能把缺資料的班算成零小時。
      }
      if (!mounted || _entries?[p.id] != row) return;
    }
    var hours = 0.0, untimed = 0;
    final shifts = <String>[];
    for (var d = 1; d <= _days; d++) {
      final mark = row[d];
      if (mark == null || !_isWork(mark)) continue;
      final time = ShiftMonth.isRange(mark) ? mark
          : (mark == 'V' || mark == 'O') && _codeHours == null
              ? markTimeOn(defaults, mark, DateTime(_m.year, _m.month, d))
              : times[mark];
      if (time == null || time.isEmpty) {
        untimed++;
      } else {
        hours += ShiftMonth.hoursOf(time, const {});
      }
      final label = labels[mark] ?? (mark == 'V' ? '上班' : mark);
      shifts.add('${_m.month}/$d　$label${time == null || time.isEmpty ? '（缺時間）' : time == mark ? '' : '　${shiftSpanText(time, dash: '-')}'}');
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${p.label}・${_m.month} 月草稿'),
        content: SingleChildScrollView(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min,
          children: [
            Text('上班 ${shifts.length} 天，共 ${_n(hours)} 小時', style: const TextStyle(fontWeight: FontWeight.w700)),
            if (untimed > 0) Text('有 $untimed 班缺時間，未計入時數'),
            Text([
              '休 ${row.values.where(ShiftMonth.isOff).length} 天',
              '特休 ${row.values.where(ShiftMonth.isLeave).length} 天',
              for (final m in const ['病假', '事假'])
                if (row.containsValue(m)) '$m ${row.values.where((x) => x == m).length} 天',
            ].join('，')),
            if (shifts.isNotEmpty) ...[const Divider(), Text(shifts.join('\n'))],
          ],
        )),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('關閉'))],
      ),
    );
  }

  Widget _body() {
    final wdf = DateFormat('E', 'zh_TW');
    final people = _people;
    final req = _setup!.requests;
    final c = _check!;
    final need = _need, minFull = _minFull;
    final bad = c.badCells;
    final shortDays = c.shortDays;
    final hasData = _cur!.marks.values.any((m) => m.isNotEmpty);
    final ch = _codeHours;
    final hard = [
      for (final i in c.issues)
        if (i.level == 0) i,
    ];
    final rule = [
      for (final i in c.issues)
        if (i.level == 1) i,
    ];
    final short = [
      for (final i in c.issues)
        if (i.level == 2) i,
    ];
    final info = [
      for (final i in c.issues)
        if (i.level == 3 && i.code != 'pref') i,
      for (final i in _pre)
        if (i.level == 3) i,
    ];
    // 沒設條件、也沒填可以上的兼職：現在是「當作每天都可以、平均分」
    final loose = [
      for (final p in people)
        if (!_planFull(p, _setup) &&
            (AppConfig.selfSignup ? !p.supportOnly : _setup!.rules[p.id]?.minShifts == null &&
                _setup!.rules[p.id]?.maxShifts == null &&
                (_setup!.rules[p.id]?.noWeekdays.isEmpty ?? true)) &&
            !(req[p.id]?.values.any((v) => v == 'on') ?? false))
          p.shortLabel,
    ];
    // 正職應休設 0 天，但為了不連續上班太多天還是排了休：寫出來，不然跟設定對不上（掌櫃功能測試 #15）
    final forcedOff = [
      for (final pp in _planPeople())
        if (pp.full && pp.offTarget.round() == 0)
          if ((c.restDays[pp.id] ?? 0) case final off when off > 0)
            '${pp.name}設 0 天休，為了不連續上班超過 ${pp.maxConsecutive} 天，幫他排了 $off 天休',
    ];
    double gapOf(int d) => (d > 1 && _wd(d) == 1) ? 5 : 0; // 週一前面留一點空，一週一週看得出來
    // 照班別設人數：每個班別一列「排到/要」；缺人最多的班別寫進結論
    final markNeed = _markNeed;
    final labels = storeCodeLabels(_cur!.options); // 公版：班別的中文名稱（ops 0196）
    final markRows = [for (final code in _markCodes) if (markNeed.values.any((m) => (m[code] ?? 0) > 0)) code];
    String? mostShort;
    {
      var top = 0;
      for (final code in markRows) {
        var n = 0;
        for (final e in markNeed.entries) {
          if ((c.markStaffed[e.key]?[code] ?? 0) < (e.value[code] ?? 0)) n++;
        }
        if (n > top) {
          top = n;
          mostShort = labels[code] ?? '$code 班';
        }
      }
    }
    final nobody = marksNobodyCan(_planPeople(), markNeed, _codeTimes);
    final issuesOpen = _issuesOpen ?? (hard.isNotEmpty || rule.isNotEmpty);

    Widget nameCell(ShiftPerson p) => _cell(
          _planFull(p, _setup)
              ? p.shortLabel
              : '${p.shortLabel}\n${p.isFull ? '當兼職' : '兼職'}',
          w: _nameW,
          onTap: _busy ? null : () => _personSummary(p),
        );
    Widget dayRow(ShiftPerson p) {
      final row = _entries![p.id] ?? const <int, String>{};
      final full = _planFull(p, _setup);
      final work = row.values.where(_isWork).length;
      final rest = c.restDays[p.id] ?? 0;
      final target = c.targets[p.id];
      final offWant = target == null
          ? null
          : _days - target - leaveDaysIn(row);
      return Row(
        children: [
          for (var d = 1; d <= _days; d++)
            _cell(
              (labels[row[d]] ?? row[d])?.replaceFirst('-', '\n'),
              gap: gapOf(d),
              bg: widget.markBg(row[d]),
              frame: bad.containsKey('${p.id}|$d')
                  ? AppColors.bad
                  : (hasData && row[d] != _cur!.mark(p.id, d)
                      ? AppColors.primary
                      : null),
              conflict: AppConfig.selfSignup && bad.containsKey('${p.id}|$d'),
              lock: _locked[p.id]?.contains(d) ?? false,
              dot: (_setup!.otherStoreDays[p.id]?.contains(d) ?? false)
                  ? AppColors.bad
                  : (req[p.id]?[d] == 'off'
                      ? const Color(0xFFE0A34A)
                      : (req[p.id]?[d] == 'on' ? AppColors.good : null)),
              onTap: _busy || d <= _pastDays ? null : () => _editCell(p, d),
            ),
          _cell('$work', w: 34),
          _cell(
            full ? '$rest/${offWant ?? '-'}' : '',
            w: 44,
            color: full && offWant != null && rest != offWant
                ? AppColors.bad
                : null,
          ),
          if (ch != null)
            _cell(
              _n(
                row.values.fold<double>(
                  0,
                  (a, m) => a + ShiftMonth.hoursOf(m, ch),
                ),
              ),
              w: 44,
            ),
        ],
      );
    }

    final fulls = people.where((p) => p.isFull).toList(),
        parts = people.where((p) => !p.isFull).toList();
    final reminders = info.length + (loose.isEmpty ? 0 : 1);
    final otherReminders = AppConfig.selfSignup ? info.length : reminders;
    final issueSummary = [
      if (hard.isNotEmpty) '${hard.length} 個一定要改',
      if (rule.isNotEmpty) '${rule.length} 個違反排班條件',
      if (short.any((i) => i.code == 'noFull'))
        '缺正職 ${short.where((i) => i.code == 'noFull').length} 天',
      if (short.any((i) => i.code == 'short'))
        '缺人 ${short.where((i) => i.code == 'short').length} 天${mostShort == null ? '' : '（多半是 $mostShort）'}',
    ].join('、');
    final summaryPart = <Widget>[
        // 結論：有沒有排好，照實講；缺人收成一句，清單放在草稿下面
        SectionCard(
          child: Row(
            children: [
              Icon(
                c.clean
                    ? (reminders == 0 ? Icons.check_circle_outline : Icons.info_outline)
                    : Icons.error_outline,
                color: c.clean
                    ? (reminders == 0 ? AppColors.good : AppColors.primary)
                    : (hard.isNotEmpty ? AppColors.bad : AppColors.warn),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    c.clean
                        ? '人數已排足・尚未公布'
                        : AppConfig.selfSignup
                            ? '$issueSummary・尚未公布'
                            : '$issueSummary。${rule.isEmpty && hard.isEmpty && _locked.values.every((s) => s.isEmpty) ? '照現在的條件排不滿，' : ''}${short.isNotEmpty ? '日期是紅字的就是缺人，' : ''}清單在草稿下面。',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  // 整個月都沒有人能上的班別：排再多次也是 0 人，直接帶去設（測試報告 D-06）
                  if (nobody.isNotEmpty)
                    Padding(
                      key: const Key('plan-nobody'),
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                          '目前沒有人可以上${nobody.map((c) => '「${labels[c] ?? '$c 班'}」').join()}：大家的排班條件都沒勾（沒設條件的，照上個月排的）。',
                          style: TextStyle(color: AppColors.warn, fontSize: AppType.small, fontWeight: FontWeight.w600, height: 1.45)),
                    ),
                  if (nobody.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                          key: const Key('plan-nobody-go'), onPressed: _busy ? null : _openRules, child: const Text('去設定誰可以上')),
                    ),
                  if (otherReminders > 0)
                    Text('還有 $otherReminders 項提醒，請在公布前確認。',
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                  for (final t in forcedOff)
                    Padding(
                      key: ValueKey('plan-forced-off-$t'),
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(t, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
                    ),
                  // 還沒填可以上的兼職先當每天都能排：放在結論這裡講，不要只收在下面的提醒裡（ChatGPT 報告 ZG-04，老闆 2026-12-07）
                  if (loose.isNotEmpty)
                    Padding(
                      key: const Key('plan-loose-note'),
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        AppConfig.selfSignup
                            ? '${loose.length} 位還沒填可上班日期（${loose.join('、')}），仍可能排到班，公布前請先確認。'
                            : '${loose.length} 位還沒填可以上的日子（${loose.join('、')}），先當作每天都能排，公布前先跟他們確認。',
                        style: TextStyle(color: AppColors.warn, fontSize: AppType.small, fontWeight: FontWeight.w600, height: 1.45),
                      ),
                    ),
                  if (loose.isNotEmpty &&
                      _canRemindShiftGroup(context, widget.membership, _m) &&
                      !isMonthScheduled(_cur!, _setup))
                    Wrap(spacing: 4, children: [
                      TextButton(
                        onPressed: _busy ? null : () => remindShiftGroup(context, widget.membership, _m),
                        child: const Text('提醒 LINE 群組'),
                      ),
                      TextButton(
                        onPressed: _busy ? null : () => _copyShiftReminder(context, widget.membership, _m),
                        child: const Text('複製提醒文字'),
                      ),
                    ]),
                ]),
              ),
            ],
          ),
        ),
    ];
    final gridPart = <Widget>[
        if (AppConfig.selfSignup) ...[
          Row(children: [
            Expanded(child: Text('點姓名看工時，點格子改班', style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
            TextButton(
              onPressed: () => setState(() => _legendOpen = !_legendOpen),
              child: Text(_legendOpen ? '收合圖例' : '看圖例'),
            ),
          ]),
          if (_legendOpen)
            Text(
              '缺＝人力不足，「!」＝人數夠但有一段時間少人或沒人，金框＝與主班表不同，紅框＝要檢查。\n橘點＝指休／不能上，綠點＝可以上，紅點＝另一家店有班。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small),
            ),
        ] else ...[
          const SizedBox(height: 10),
          Text(
            '點姓名看工時，點格子改班。金框與主班表不同，紅框要檢查。\n橘點是指休／不能上，綠點是可以上，紅點是另一家店有班。',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small),
          ),
        ],
        if (_pastDays > 0)
          Text(
            _pastDays == 1
                ? '${_m.month}/1 已經過去，照現在的班表、不重排。'
                : '${_m.month}/1～${_m.month}/$_pastDays 已經過去，照現在的班表、不重排。',
            key: const Key('plan-past-note'),
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small),
          ),
        if (fulls.any((p) => _planFull(p, _setup)))
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: const Key('plan-edit-off'),
              onPressed: _busy ? null : _editOff,
              icon: const Icon(Icons.edit_calendar_outlined, size: 18),
              label: const Text('改應休天數'),
            ),
          )
        else
          const SizedBox(height: 6),
        SectionCard(
          key: _gridKey,
          padding: const EdgeInsets.all(6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 名字欄固定，左右滑的時候看得到是誰
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _cell('', w: _nameW, header: true),
                  for (final p in fulls) nameCell(p),
                  if (parts.isNotEmpty) const SizedBox(height: 6),
                  for (final p in parts) nameCell(p),
                  const SizedBox(height: 4),
                  _cell(sw('人力／要'), w: _nameW),
                  for (final code in markRows) _cell(labels[code] ?? '$code 班', w: _nameW),
                  _cell(AppConfig.selfSignup ? '正職人數' : '正職', w: _nameW),
                ],
              ),
              Expanded(
                child: SingleChildScrollView(
                  controller: _hScroll,
                  scrollDirection: Axis.horizontal,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          for (var d = 1; d <= _days; d++)
                            _cell(
                              '$d${AppConfig.selfSignup && shortDays.contains(d) ? ' 缺' : ''}\n${wdf.format(DateTime(_m.year, _m.month, d))}',
                              header: true,
                              gap: gapOf(d),
                              color: shortDays.contains(d)
                                  ? AppColors.bad
                                  : null,
                              bg: _setup!.specialDays.containsKey(d)
                                  ? AppColors.primary.withValues(alpha: 0.15)
                                  : ((_wd(d) == 5 || _wd(d) == 6)
                                      ? AppColors.cardHigh
                                      : null),
                            ),
                          _cell('上班', w: 34, header: true),
                          _cell('休/應休', w: 44, header: true),
                          if (ch != null) _cell('時數', w: 44, header: true),
                        ],
                      ),
                      for (final p in fulls) dayRow(p),
                      if (parts.isNotEmpty) const SizedBox(height: 6),
                      for (final p in parts) dayRow(p),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          for (var d = 1; d <= _days; d++)
                            // 已經過去的日子不排：只寫上了幾個人、淡色（不是「多排」）
                            d <= _pastDays
                                ? _cell('${c.staffed[d]}', gap: gapOf(d), color: AppColors.muted)
                                : _cell(
                              '${c.staffed[d]}/${need[d]}${c.partial.containsKey(d) && c.staffed[d]! >= need[d]! ? '!' : ''}',
                              gap: gapOf(d),
                              color: c.staffed[d]! < need[d]!
                                  ? AppColors.bad
                                  : (c.staffed[d]! > need[d]! || c.partial.containsKey(d)
                                      ? AppColors.warn
                                      : AppColors.primary),
                              bg: c.staffed[d]! < need[d]!
                                  ? AppColors.bad.withValues(alpha: 0.15)
                                  : null,
                            ),
                        ],
                      ),
                      for (final code in markRows)
                        Row(
                          children: [
                            for (var d = 1; d <= _days; d++)
                              () {
                                final n = markNeed[d]?[code] ?? 0;
                                final got = c.markStaffed[d]?[code] ?? 0;
                                return _cell(
                                  markNeed[d] == null || d <= _pastDays ? '' : '$got/$n',
                                  gap: gapOf(d),
                                  color: got < n
                                      ? AppColors.bad
                                      : (got > n ? AppColors.warn : AppColors.muted),
                                  bg: got < n ? AppColors.bad.withValues(alpha: 0.15) : null,
                                );
                              }(),
                          ],
                        ),
                      Row(
                        children: [
                          for (var d = 1; d <= _days; d++)
                            _cell(
                              '${c.fulls[d]}',
                              gap: gapOf(d),
                              color: c.fulls[d]! < minFull[d]!
                                  ? AppColors.bad
                                  : AppColors.muted,
                              bg: c.fulls[d]! < minFull[d]!
                                  ? AppColors.bad.withValues(alpha: 0.15)
                                  : null,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
    ];
    final keepPart = <Widget>[
        const SizedBox(height: 8),
        if (hasData)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('保留已經排好的格子'),
            subtitle: Text(
              _keep ? '重排時保留主班表已有的班' : '重排時可改主班表已有的班，鎖住的格子保留',
              style: const TextStyle(fontSize: AppType.small),
            ),
            value: _keep,
            onChanged: _busy ? null : (v) => setState(() => _keep = v),
          ),
    ];
    final issuesPart = <Widget>[
        if (hard.isNotEmpty ||
            rule.isNotEmpty ||
            short.isNotEmpty ||
            info.isNotEmpty ||
            loose.isNotEmpty) ...[
          const SizedBox(height: 8),
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  onTap: () => setState(() => _issuesOpen = !issuesOpen),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            // 只有提醒、沒有要改的問題時叫「提醒」（第四份報告 #23：上面寫「這份草稿沒有問題」，下面又寫問題清單（1））。
                            // 問題、提醒分開數（掌櫃全 10 情境重測 P2 #6-3：原本合在一起寫 43，公布時又說還有 40 個問題）
                            issuesTitle(hard.length + rule.length + short.length, info.length + (loose.isEmpty ? 0 : 1)),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Icon(issuesOpen ? Icons.expand_less : Icons.expand_more, color: AppColors.muted),
                      ],
                    ),
                  ),
                ),
                if (issuesOpen && hard.isNotEmpty) ...[
                  Text(
                    '一定要改（改好才能公布）',
                    style: TextStyle(
                      color: AppColors.bad,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final i in hard) _issueLine(i),
                ],
                if (issuesOpen && rule.isNotEmpty) ...[
                  Text(
                    '違反排班條件',
                    style: TextStyle(
                      color: AppColors.bad,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final i in rule) _issueLine(i),
                ],
                if (issuesOpen && short.isNotEmpty) ...[
                  Text(
                    '缺人',
                    style: TextStyle(
                      color: AppColors.warn,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final i in short) _issueLine(i),
                ],
                if (issuesOpen && (info.isNotEmpty || loose.isNotEmpty)) ...[
                  Text(
                    '提醒',
                    style: TextStyle(
                      color: AppColors.muted,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final i in info) _issueLine(i),
                  if (loose.isNotEmpty) ...[
                    Text(
                      AppConfig.selfSignup
                          ? '・${loose.join('、')} 尚未填可上班日期。'
                          : '・${loose.join('、')} 沒設條件、也沒填可以上：先當作每天都可以，大家平均分。',
                      style: const TextStyle(fontSize: AppType.small),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _busy ? null : _openRules,
                        icon: const Icon(Icons.history, size: 18),
                        label: const Text('到排班條件，照過去的班表帶入'),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ],
    ];
    return ListView(
      controller: _vScroll,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        if (_saved != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Icon(Icons.save_outlined, size: 18, color: AppColors.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '存起來的草稿${_saved!.updatedName == null ? '' : '（${_saved!.updatedName}'
                        '${_saved!.updatedAt == null ? '' : '・${DateFormat('M/d HH:mm').format(_saved!.updatedAt!)}'}）'}'
                    '${_dirty ? '，有新的修改還沒存' : ''}・還沒公布',
                    style: const TextStyle(fontSize: AppType.small),
                  ),
                ),
                TextButton(
                  onPressed: _busy ? null : _discardDraft,
                  child: const Text('丟掉重排'),
                ),
              ],
            ),
          ),
        // 草稿放最上面、問題清單收在下面（公版試用報告 #19；老闆 12/4：兩家店也換）
        if (_conflicts.isNotEmpty)
          TextButton.icon(
            key: const Key('plan-review-conflicts'),
            onPressed: _busy ? null : _reviewConflicts,
            icon: const Icon(Icons.compare_arrows),
            label: Text('先保留主班表的 ${_conflicts.length} 格，點此對照草稿'),
          ),
        ...summaryPart,
        ...gridPart,
        if (short.isNotEmpty) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const Key('plan-fill-gaps'),
            onPressed: _busy ? null : () {
              if (_planPeople().any((p) => p.marks.isEmpty)) {
                showMessage(context, '請先到「班別與上班時間」確認可用的班別', error: true);
                return;
              }
              _run(gapsOnly: true);
            },
            icon: const Icon(Icons.person_add_alt_1_outlined),
            label: const Text('只補缺班，保留其他安排'),
          ),
        ],
        ...issuesPart,
        ...keepPart,
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () {
                        _seed++;
                        _start();
                      },
                icon: const Icon(Icons.refresh),
                label: const Text('整月重排'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy || !_dirty ? null : () => _saveDraft(),
                icon: const Icon(Icons.save_outlined),
                label: Text(_dirty ? '存草稿' : '已存'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        FilledButton(
          onPressed: _busy ? null : _publish,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text('公布 ${_m.month} 月班表'),
        ),
        const SizedBox(height: 6),
        Text(
          '重排會保留鎖住的格子。公布後員工才看得到。${!AppConfig.selfSignup && _tries > 1 ? '\n本次從 $_tries 份排班中挑選。' : ''}',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.muted, fontSize: AppType.small),
        ),
      ],
    );
  }
}
