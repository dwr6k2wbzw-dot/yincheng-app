import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../config.dart';
import '../data/biz_cutoff.dart';
import '../data/cutoff_split.dart';
import '../data/repository.dart';
import '../data/reservation_models.dart';
import '../widgets/format.dart';
import '../data/store_hours.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/day_range_picker.dart';
import '../widgets/retry_online.dart';
import '../widgets/settings_path.dart';
import '../widgets/time_picker24.dart';
import '../widgets/unsaved_guard.dart';
import 'booked_impact.dart';

/// 營業時間與公休（ops 0215，修改清單 #37；ops 0253 起兩家店也有）：設一次，訂位和排班一起用。
/// 公休跟「訂位設定」的每週公休是同一個；自動排班公休那天不排人。老闆、店長能改（訂位設定也是；ops 0374）。
/// 某一天公休（老闆 2026-12-12「設公休那天兩邊一起」）：存在訂位的特殊日期（不開放線上訂位），自動排班那天也不排人。
class StoreHoursScreen extends StatefulWidget {
  const StoreHoursScreen(
      {super.key, required this.membership, required this.hours, this.onSlotsRemoved, this.onDaySlotsRemoved});
  final ValueChanged<Set<String>>? onSlotsRemoved;

  /// 每天營業時間不同時，從哪幾天拿掉了哪些訂位時段（訂位設定頁還開著，那邊的畫面跟著拿掉）
  final ValueChanged<Map<int, List<String>>>? onDaySlotsRemoved;
  final Membership membership;
  final StoreHours hours;

  @override
  State<StoreHoursScreen> createState() => _StoreHoursScreenState();
}

class _StoreHoursScreenState extends State<StoreHoursScreen> {
  late final Set<int> _closed = {...widget.hours.closed};
  late String? _open = widget.hours.open;
  late String? _close = widget.hours.close;
  bool _saving = false;
  String? _closedErr;

  // 每天不同（掌櫃上線驗收 2026-12-22：平日假日打烊不一樣、午晚兩段的店設不了；同一天老闆說兩家店也開）
  late bool _varies = widget.hours.varies;
  // 每天不同時只帶真的設過的（取消公休、還沒設時間的那天要自己填，不能默默帶「最早開門、最晚打烊」）
  late final Map<int, List<HoursPart>> _byDay = widget.hours.varies
      ? {...widget.hours.days}
      : {
          if (widget.hours.hasHours)
            for (var d = 1; d <= 7; d++) d: [(widget.hours.open!, widget.hours.close!)],
        };
  String? _hoursErr;

  /// 改了沒存就離開要先問：跟打開時比（公休、營業時間；某一天公休是改了馬上存的，不算）
  late final String _saved = _snap();
  String _snap() => [
        (_closed.toList()..sort()).join(','),
        _varies ? '' : '$_open-$_close',
        if (_varies)
          for (var d = 1; d <= 7; d++)
            if (!_closed.contains(d)) '$d ${_byDay[d]}',
      ].join('|');

  /// 從排班條件進來的可能是照「排班」換過身分的（打開排班的正職），所以回 App 狀態找原本那一筆
  Membership get _mine =>
      AppScope.of(context).memberships.where((x) => x.storeId == widget.membership.storeId).firstOrNull ?? widget.membership;

  /// 老闆、店長（ops 0374）；「訂位」被老闆關掉的店長不行
  bool get _canEdit => _mine.inArea('reservations')?.isManager ?? false;

  // 某一天公休：今天起半年內的（訂位的特殊日期裡標了公休的）
  List<ReservationSpecialDay>? _days;
  String? _daysError;
  bool _daysBusy = false;

  @override
  void initState() {
    super.initState();
    _saved; // 一打開就記下來，不能等到第一次比較才算
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDays());
  }

  int _loads = 0;

  Future<void> _loadDays() async {
    final load = ++_loads; // 只認最後一次讀的：先送的晚回來，剛存好的公休會從畫面上不見（GPT 複查 SP30-17）
    final today = bizToday();
    try {
      final all = await AppScope.of(context)
          .repo
          .specialDays(widget.membership.storeId, today, today.add(const Duration(days: 366)));
      if (!mounted || load != _loads) return;
      setState(() {
        _days = [for (final d in all) if (isClosedDay(d)) d]..sort((a, b) => a.day.compareTo(b.day));
        _daysError = null;
      });
    } catch (e) {
      if (mounted && load == _loads) setState(() => _daysError = friendlyError(e));
    }
  }

  /// 加公休：選從哪天到哪天（第 5 批 A-10：過年六天原本要一天一天加，約 30 下）
  Future<void> _addDay() async {
    final today = bizToday();
    final range = await pickDayRange(context, first: today, last: today.add(const Duration(days: 365)), help: '從哪天公休到哪天');
    if (range == null || !mounted) return;
    final days = daysInRange(range.start, range.end);
    if (days.length > 60) {
      showMessage(context, '一次最多設 60 天', error: true);
      return;
    }
    final repo = AppScope.of(context).repo;
    final store = widget.membership.storeId;
    setState(() => _daysBusy = true);
    var saved = 0;
    var todo = const <DateTime>[];
    BookedChoice? booked;
    try {
      final list = await repo.specialDays(store, days.first, days.last);
      ReservationSpecialDay? cur(DateTime d) => list.where((x) => isSameDay(x.day, d)).firstOrNull;
      String? noteOf(DateTime d) => closedNote(cur(d)?.note, wasClosed: cur(d)?.closed ?? false);
      if (!mounted) return;
      // 那天原本的說明太長、加上「公休・」會超過上限：不截掉原文，請先改短（Codex P2）
      final long = [for (final d in days) if (noteOf(d) == null) d];
      if (long.isNotEmpty) {
        showMessage(context, '${dayRunsText(long)}在訂位的特殊日期有一段很長的說明，請先到「訂位設定 → 特殊日期」改短一點再設公休', error: true);
        return;
      }
      todo = [for (final d in days) if (cur(d) case final x when x == null || !isClosedDay(x)) d];
      // 那幾天已經有客人訂了：先問要取消通知、還是留著（訂位的特殊日期同一套；Codex P2、B-14）。
      // 本來就是公休的也一起問：上次存到一半斷線，那幾天的客人可能還沒處理
      booked = await askBookedDays(context, repo, store, days, why: '公休');
      if (booked == null || !mounted) return;
      if (todo.isEmpty) {
        await cancelBooked(context, repo, store, booked, saved: '${dayRunsText(days)}本來就是公休');
        return;
      }
      for (final day in todo) {
        // 那天原本有設包場、改名額：照舊留著，只把「公休」打開
        final c = cur(day);
        await repo.saveSpecialDay(
            store,
            ReservationSpecialDay(
                day: day,
                closed: true,
                updatedAtRaw: c?.updatedAtRaw,
                closedBeforeHoliday: c?.closed ?? false,
                maxGroups: c?.maxGroups,
                maxGuests: c?.maxGuests,
                maxLarge: c?.maxLarge,
                closedSlots: c?.closedSlots ?? const [],
                note: noteOf(day)));
        saved++;
      }
      if (mounted) await cancelBooked(context, repo, store, booked, saved: '${dayRunsText(todo)}設成公休了');
    } catch (e) {
      // 存到一半斷線：說清楚存到哪一天，剩下的再加一次就好
      if (!mounted) return;
      if (saved == 0) {
        showMessage(context, friendlyError(e), error: true);
      } else {
        await cancelBookedPartly(context, repo, store, booked, done: todo.take(saved).toList(), left: todo.skip(saved).toList());
      }
    } finally {
      if (mounted) setState(() => _daysBusy = false);
    }
    await _loadDays();
  }

  /// 一段公休（例如過年六天）：問哪幾天不公休了，預設整段
  Future<void> _removeRun(List<ReservationSpecialDay> run) async {
    if (run.length == 1) {
      await _removeDay(run.first);
      return;
    }
    final sel = {for (final d in run) d.day};
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('哪幾天不公休了？'),
          content: SingleChildScrollView(
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final d in run)
                SelectChip(
                  label: Text(dayRunsText([d.day])),
                  selected: sel.contains(d.day),
                  onSelected: (v) => set(() => v ? sel.add(d.day) : sel.remove(d.day)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(
                key: const Key('hours-run-go'),
                onPressed: sel.isEmpty ? null : () => Navigator.pop(c, true),
                child: Text(sel.length == run.length ? '這 ${run.length} 天都不公休' : '這 ${sel.length} 天不公休')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    for (final d in run) {
      if (!sel.contains(d.day)) continue;
      if (!mounted || !await _removeDay(d, quiet: true)) return;
    }
    // 放上面：放下面會蓋住「儲存」，按下去沒存到（D-24）
    if (mounted) showMessage(context, '${dayRunsText(sel)}不公休了', top: true);
  }

  /// 取消一天的公休；存好回 true。[quiet]＝整段一起取消時，最後才講一次
  Future<bool> _removeDay(ReservationSpecialDay d, {bool quiet = false}) async {
    final repo = AppScope.of(context).repo;
    var done = false;
    setState(() => _daysBusy = true);
    try {
      final restored = reopenedNote(d.note);
      // 設公休之前那天就不開放（包場）：取消公休照樣不開放（GPT CR-BK-11）
      final stillClosed = closedAfterHoliday(d) ?? await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('取消公休後，要開放線上訂位嗎？'),
          content: Text('${dateText(d.day)}${restored == null ? '' : '・$restored'}\n沒有設定公休前的紀錄，請確認是否有包場。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('開放訂位')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('維持不開放')),
          ],
        ),
      );
      if (stillClosed == null || !mounted) return false;
      final other = stillClosed || d.maxGroups != null || d.maxGuests != null || d.maxLarge != null || d.closedSlots.isNotEmpty || restored != null;
      if (other) {
        await repo.saveSpecialDay(
            widget.membership.storeId,
            ReservationSpecialDay(
                day: d.day,
                closed: stillClosed,
                updatedAtRaw: d.updatedAtRaw,
                maxGroups: d.maxGroups,
                maxGuests: d.maxGuests,
                maxLarge: d.maxLarge,
                closedSlots: d.closedSlots,
                note: restored));
      } else {
        await repo.deleteSpecialDay(widget.membership.storeId, d.day, expectUpdatedAt: d.updatedAtRaw);
      }
      done = true;
      if (mounted && !quiet) showMessage(context, '${dateText(d.day)} 不公休了', top: true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _daysBusy = false);
    }
    await _loadDays();
    return done;
  }

  Widget _daysCard() {
    final days = _days;
    return RetryOnline.on(_daysError, retry: _loadDays, child: SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('某幾天公休', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text('過年、店休旅遊。選好日期馬上存，不用按儲存。',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        const SizedBox(height: 8),
        if (_daysError != null)
          Text(_daysError!, style: TextStyle(color: AppColors.warn, fontSize: AppType.small))
        else if (days == null)
          const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator())
        else if (days.isEmpty)
          Text(AppConfig.selfSignup ? '目前沒有' : '一年內沒有', style: TextStyle(color: AppColors.muted))
        else
          for (final run in closedRuns(days))
            Row(key: Key('hours-day-${run.first.day.month}-${run.first.day.day}'), children: [
              Expanded(
                  child: Text('${dayRunsText([for (final d in run) d.day])}${run.length > 1 ? '・${run.length} 天' : ''}'
                      '${run.first.note != null && run.first.note != '公休' ? '・${run.first.note}' : ''}')),
              if (_canEdit)
                TextButton(
                  onPressed: _daysBusy ? null : () => _removeRun(run),
                  child: const Text('不公休了'),
                ),
            ]),
        if (_canEdit) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('hours-day-add'),
            onPressed: _daysBusy ? null : _addDay,
            icon: const Icon(Icons.event_busy_outlined, size: 18),
            label: const Text('加公休'),
          ),
        ],
        if (!posStoreOf(context)) ...[
          const SizedBox(height: 8),
          Text('包場、某天改訂位名額：在「訂位設定」的特殊日期。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        ],
      ]),
    ));
  }

  Future<void> _setHours() async {
    final o = await _pickHm(context, _open, 11, '幾點開門');
    if (o == null || !mounted) return;
    final c = await _pickHm(context, _close, 21, '幾點打烊（比開門早＝隔天）');
    if (c == null || !mounted) return;
    if (o == c) {
      showMessage(context, '開門跟打烊不能是同一個時間', error: true);
      return;
    }
    setState(() {
      _open = o;
      _close = c;
    });
  }

  Future<void> _save() async {
    if (_closed.length >= 7) {
      setState(() => _closedErr = '不能每天都公休');
      return;
    }
    // 每天不同：有營業的日子都要填
    final missing = _varies ? [for (var d = 1; d <= 7; d++) if (!_closed.contains(d) && _byDay[d] == null) d] : const <int>[];
    if (missing.isNotEmpty) {
      setState(() => _hoursErr = '${weekdaysLabel(missing)}還沒設時間；沒有營業請在上面選成公休');
      return;
    }
    if (!await _cutoffOk() || !mounted) return;
    if (_varies) return _saveByDay();
    final repo = AppScope.of(context).repo;
    final store = widget.membership.storeId;
    setState(() => _saving = true);
    // 訂位時段落在營業時間外：先問要不要一起拿掉（掌櫃功能測試第二輪 #2）。讀不到訂位設定就照常存
    ReservationSettings? rs;
    try {
      rs = await repo.reservationSettings(store);
    } catch (_) {}
    final outside = rs == null ? const <String>[] : slotsOutsideHours(rs, _open, _close);
    Map<String, dynamic>? dropSlots;
    if (outside.isNotEmpty && mounted) {
      final without = slotsWithout(rs!, outside);
      final pick = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('有 ${outside.length} 個訂位時段在營業時間外'),
          content: Text(without == null
              ? '${outside.join('、')} 不在 ${_open ?? ''}～${_close ?? ''} 裡面，客人還訂得到。全部時段都在外面，請到「訂位設定」重新設時段。'
              : '${outside.join('、')} 不在 ${_open ?? ''}～${_close ?? ''} 裡面，客人還訂得到。要一起從訂位時段拿掉嗎？'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(c, 'keep'), child: Text(without == null ? '先存營業時間' : '留著')),
            if (without != null)
              FilledButton(key: const Key('hours-drop-slots'), onPressed: () => Navigator.pop(c, 'drop'), child: const Text('一起拿掉')),
          ],
        ),
      );
      if (!mounted) return;
      if (pick == null) {
        setState(() => _saving = false);
        return;
      }
      if (pick == 'drop') dropSlots = without;
    }
    final booked = await _askBooked(rs,
        hours: StoreHours(closed: _closed.toList()..sort(), open: _open, close: _close), drop: dropSlots == null ? const {} : outside.toSet());
    if (booked == null) return;
    try {
      final r = await repo.setStoreHours(store, closed: _closed.toList()..sort(), open: _open, close: _close);
      if (dropSlots != null) {
        await repo.saveReservationSettings(store, dropSlots);
        widget.onSlotsRemoved?.call(outside.toSet());
      }
      if (!mounted) return;
      await cancelBooked(context, repo, store, booked,
          saved: dropSlots != null ? '已儲存，${outside.join('、')} 也從訂位時段拿掉了' : '已儲存營業時間與公休');
      if (!mounted) return;
      Navigator.pop(context, r);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 改完公休、營業時間、時段之後會落空的客人：先問怎麼處理（B-14）。回 null＝不要存
  Future<BookedChoice?> _askBooked(ReservationSettings? rs,
      {required StoreHours hours, Set<String> drop = const {}, Map<int, List<String>>? weekday}) async {
    if (rs == null || !mounted) return const BookedChoice(); // 沒開訂位的店
    final before = OpenPlan(closed: {...widget.hours.closed}, slots: rs.slots, weekdaySlots: rs.weekdaySlotTimes, hours: widget.hours);
    List<String> keep(List<String> l) => [for (final t in l) if (!drop.contains(t)) t];
    final after = OpenPlan(
      closed: {..._closed},
      slots: keep(rs.slots),
      weekdaySlots: weekday ??
          {
            // 某個星期另設的時段全拿掉了，那天照平常的時段（同 slotsWithout）
            for (final e in rs.weekdaySlotTimes.entries)
              if (keep(e.value).isNotEmpty) e.key: keep(e.value),
          },
      hours: hours,
    );
    final added = [for (final d in _closed) if (!widget.hours.closed.contains(d)) d];
    final r = await askBookedImpact(context, AppScope.of(context).repo, widget.membership.storeId,
        before: before,
        after: after,
        what: added.isEmpty ? '營業時間改了' : '${weekdaysLabel(added)}改成公休');
    if (r == null && mounted) setState(() => _saving = false);
    return r;
  }

  /// 每天不同：存營業時間；訂位時段有落在外面的，照那一天拿掉
  /// 營業到換日之後（例如換日 6 點、開到 7 點）：先說一聲，原本就這樣的不重複問（測試報告 A-16）。回 false＝先不要存
  Future<bool> _cutoffOk() async {
    final cutoff = bizCutoffOf(widget.membership.storeId);
    final split = cutoffSplits(cutoff, [
      if (!_varies && _open != null && _close != null)
        '$_open-$_close'
      else if (_varies)
        for (var d = 1; d <= 7; d++)
          if (!_closed.contains(d))
            for (final (o, c) in _byDay[d] ?? const <HoursPart>[]) '$o-$c',
    ]);
    final was = cutoffSplits(cutoff, [
      for (var d = 1; d <= 7; d++)
        for (final (o, c) in widget.hours.partsOn(d)) '$o-$c',
    ]);
    if (split == null || split == was) return true;
    return await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('營業時間跨過了換日時間'),
            content: Text(
                '$split'
                '${AppConfig.selfSignup ? '\n\n換日時間在「設定 → 店家資料」可以改。' : ''}',
                style: const TextStyle(height: 1.5)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('回去改')),
              FilledButton(
                  key: const Key('hours-cutoff-anyway'), onPressed: () => Navigator.pop(c, true), child: const Text('照樣儲存')),
            ],
          ),
        ) ==
        true;
  }

  Future<void> _saveByDay() async {
    final repo = AppScope.of(context).repo;
    final store = widget.membership.storeId;
    final closed = _closed.toList()..sort();
    final days = {for (var d = 1; d <= 7; d++) if (!_closed.contains(d)) d: _byDay[d]!};
    setState(() => _saving = true);
    ReservationSettings? rs;
    try {
      rs = await repo.reservationSettings(store);
    } catch (_) {}
    final any = days.values.first.first;
    final hours = StoreHours(closed: closed, open: any.$1, close: any.$2, days: days);
    final out = rs == null ? const <int, List<String>>{} : slotsOutsideByDay(rs, hours);
    Map<int, List<String>>? kept;
    if (out.isNotEmpty && mounted) {
      final without = weekdaySlotsWithout(rs!, out);
      final pick = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('有訂位時段在營業時間外'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final l in {for (final v in out.values) v.join('、')})
                Text('${weekdaysLabel([for (final e in out.entries) if (e.value.join('、') == l) e.key])}：$l'),
              const SizedBox(height: 8),
              Text(without == null
                  ? '客人還訂得到。有一天的時段全部都在外面，請到「訂位設定」重新設時段。'
                  : '客人還訂得到。要一起從這幾天的訂位時段拿掉嗎？'),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(c, 'keep'), child: Text(without == null ? '先存營業時間' : '留著')),
            if (without != null)
              FilledButton(key: const Key('hours-drop-slots'), onPressed: () => Navigator.pop(c, 'drop'), child: const Text('一起拿掉')),
          ],
        ),
      );
      if (!mounted) return;
      if (pick == null) {
        setState(() => _saving = false);
        return;
      }
      if (pick == 'drop') kept = without;
    }
    final booked = await _askBooked(rs, hours: hours, weekday: kept);
    if (booked == null) return;
    try {
      final r = await repo.setStoreHours(store, closed: closed, days: days);
      if (kept != null) {
        await repo.saveReservationSettings(store, {
          'weekday_slot_times': {for (final e in kept.entries) '${e.key}': e.value},
        });
        widget.onDaySlotsRemoved?.call(out);
      }
      if (!mounted) return;
      // 有一段（例如新加的中午）一個訂位時段都沒有：客人看得到有營業、卻訂不到，講清楚去哪裡加
      final empty = rs == null || !rs.enabled ? const <HoursPart>[] : partsWithoutSlots(rs, hours);
      final saved = empty.isNotEmpty
          ? '已儲存。${partsText(empty)} 還沒有訂位時段，要收這段的訂位，到「訂位設定」加時段'
          : kept != null
              ? '已儲存，營業時間外的訂位時段也拿掉了'
              : '已儲存營業時間與公休';
      if (empty.isNotEmpty && booked.cancel.isEmpty) {
        showMessage(context, '$saved。', top: true);
      } else {
        await cancelBooked(context, repo, store, booked, saved: saved);
        if (!mounted) return;
      }
      Navigator.pop(context, r);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showMessage(context, friendlyError(e), error: true);
    }
  }

  void _setVaries(bool on) => setState(() {
        _varies = on;
        _hoursErr = null;
        if (on) {
          // 先照原本那一組帶進每一天，再改不一樣的
          for (var d = 1; d <= 7; d++) {
            if (!widget.hours.varies && _open != null && _close != null) _byDay.putIfAbsent(d, () => [(_open!, _close!)]);
          }
        } else if (_byDay.values.firstOrNull?.firstOrNull case final p? when _open == null) {
          _open = p.$1;
          _close = p.$2;
        }
      });

  Future<void> _editDay(int d) async {
    final r = await showModalBottomSheet<({Set<int> days, List<HoursPart> parts})>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _DayHoursSheet(
        day: d,
        parts: _byDay[d] ?? const [],
        others: [for (var i = 1; i <= 7; i++) if (i != d && !_closed.contains(i)) i],
      ),
    );
    if (r == null || !mounted) return;
    setState(() {
      for (final x in r.days) {
        _byDay[x] = r.parts;
      }
      _hoursErr = null;
    });
  }

  /// 每天不同：一天一列，點了設時間
  List<Widget> _dayRows() => [
        for (var d = 1; d <= 7; d++)
          // 卡片有底色：自己放一層透明的 Material，按下去的水波紋才看得到
          Material(
              type: MaterialType.transparency,
              child: ListTile(
            key: Key('hours-row-$d'),
            contentPadding: EdgeInsets.zero,
            minTileHeight: 48,
            leading: SizedBox(width: 40, child: Text(weekdayName(d), style: const TextStyle(fontSize: AppType.body, fontWeight: AppFont.label))),
            title: Text(
                _closed.contains(d)
                    ? '公休'
                    : _byDay[d] == null
                        ? '還沒設時間'
                        : partsText(_byDay[d]!),
                style: TextStyle(
                    fontFeatures: tabular,
                    color: _closed.contains(d)
                        ? AppColors.muted
                        : _byDay[d] == null
                            ? AppColors.warn
                            : null)),
            trailing: _closed.contains(d) || !_canEdit ? null : const Icon(Icons.chevron_right),
            onTap: _closed.contains(d) || !_canEdit || _saving ? null : () => _editDay(d),
          )),
      ];

  @override
  Widget build(BuildContext context) {
    final preview = StoreHours(
        closed: _closed.toList()..sort(), open: _open, close: _close);
    return UnsavedGuard(dirty: () => _canEdit && _snap() != _saved, busy: _saving, child: Scaffold(
      appBar: AppBar(title: settingsTitle('營業時間與公休')),
      body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Text(
                posStoreOf(context)
                    ? '公休那天自動排班不排人；休息時間客人看得到掃碼菜單，但不能送單。'
                    : AppConfig.selfSignup
                    ? '公休不開放線上訂位，也不自動排班。營業時間同步至訂位頁。'
                    : '公休不開放線上訂位，也不自動排班。訂位頁的營業時間請在「訂位頁的樣子」修改。',
                style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.small,
                    height: 1.5)),
            if (!_canEdit)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(_mine.isManager ? '老闆沒有把「訂位」開放給你，這裡只能看。' : '只有老闆、店長可以改。',
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
              ),
            const SizedBox(height: 12),
            SectionCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('每週公休',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      for (var d = 1; d <= 7; d++)
                        SelectChip(
                          key: Key('hours-closed-$d'),
                          label: Text(weekdayName(d)),
                          selected: _closed.contains(d),
                          onSelected: !_canEdit || _saving
                              ? null
                              : (v) => setState(() {
                                    v ? _closed.add(d) : _closed.remove(d);
                                    _closedErr = null;
                                  }),
                        ),
                    ]),
                    if (_closedErr != null) FieldNote(_closedErr!),
                  ]),
            ),
            const SizedBox(height: 12),
            SectionCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('營業時間',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, children: [
                      for (final (on, label) in const [(false, '每天一樣'), (true, '每天不同・分兩段')])
                        SelectChip(
                          key: Key('hours-mode-${on ? 'days' : 'same'}'),
                          label: Text(label),
                          selected: _varies == on,
                          onSelected: !_canEdit || _saving ? null : (_) => _setVaries(on),
                        ),
                    ]),
                    const SizedBox(height: 8),
                    if (_varies) ..._dayRows()
                    else if (preview.hoursText != null)
                      Row(children: [
                        Expanded(
                          child: Text(preview.hoursText!,
                              key: const Key('hours-text'),
                              style:
                                  const TextStyle(fontSize: AppType.heading)),
                        ),
                        if (_canEdit)
                          TextButton(
                            key: const Key('hours-clear'),
                            onPressed: _saving
                                ? null
                                : () => setState(() => _open = _close = null),
                            child: const Text('清掉'),
                          ),
                      ])
                    else
                      Text('還沒設定', style: TextStyle(color: AppColors.muted)),
                    if (_hoursErr != null) FieldNote(_hoursErr!),
                    if (_canEdit && !_varies) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: const Key('hours-set'),
                        onPressed: _saving ? null : _setHours,
                        icon: const Icon(Icons.schedule, size: 18),
                        label: Text(preview.hasHours ? '改營業時間' : '設定營業時間'),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                        _varies
                            ? '點一天設時間，可以一次套用到好幾天；中間休息的分兩段。'
                            : '打烊時間早於開門時間，視為隔天打烊。',
                        style: TextStyle(
                            color: AppColors.muted,
                            fontSize: AppType.small,
                            height: 1.5)),
                  ]),
            ),
            const SizedBox(height: 20),
            _daysCard(),
            // 儲存放最下面（老闆 2026-12-12 晚上）；某一天公休改了馬上存，這顆存上面的每週公休、營業時間
            if (_canEdit) ...[
              const SizedBox(height: 20),
              FilledButton(
                key: const Key('hours-save'),
                onPressed: _saving ? null : _save,
                child: Text(_saving ? '儲存中…' : '儲存'),
              ),
            ],
          ]),
    ));
  }
}

bool isSameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// 選幾點幾分，回 HH:mm（一打開就是兩格數字可以直接打；第五份報告 U19）
Future<String?> _pickHm(BuildContext context, String? cur, int fallbackHour, String help) async {
  final p = cur?.split(':');
  final t = await pickTime24(
      context,
      TimeOfDay(
          hour: p?.length == 2 ? int.tryParse(p![0]) ?? fallbackHour : fallbackHour,
          minute: p?.length == 2 ? int.tryParse(p![1]) ?? 0 : 0),
      help: help);
  return t == null ? null : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

/// 一天的營業時間：一段或兩段（中間休息），可以一起套用到別天
class _DayHoursSheet extends StatefulWidget {
  const _DayHoursSheet({required this.day, required this.parts, required this.others});
  final int day;
  final List<HoursPart> parts;
  final List<int> others; // 其他有營業的日子
  @override
  State<_DayHoursSheet> createState() => _DayHoursSheetState();
}

class _DayHoursSheetState extends State<_DayHoursSheet> {
  late final List<List<String?>> _parts = [
    for (final (o, c) in widget.parts) [o, c],
    if (widget.parts.isEmpty) [null, null],
  ];
  final Set<int> _also = {};
  String? _err;

  Future<void> _set(int i, int k) async {
    final v = await _pickHm(context, _parts[i][k], k == 0 ? (i == 0 ? 11 : 17) : (i == 0 && _parts.length == 2 ? 14 : 21),
        k == 0 ? '幾點開門' : '幾點打烊（比開門早＝隔天）');
    if (v != null && mounted) {
      setState(() {
        _parts[i][k] = v;
        _err = null;
      });
    }
  }

  void _done() {
    if (_parts.any((p) => p[0] == null || p[1] == null)) return setState(() => _err = '開門、打烊都要填');
    if (_parts.any((p) => p[0] == p[1])) return setState(() => _err = '開門跟打烊不能是同一個時間');
    final parts = <HoursPart>[for (final p in _parts) (p[0]!, p[1]!)]..sort((a, b) => a.$1.compareTo(b.$1));
    if (partsOverlap(parts)) return setState(() => _err = '兩段時間重疊了');
    Navigator.pop(context, (days: {widget.day, ..._also}, parts: parts));
  }

  Widget _time(int i, int k) {
    final [o, c] = _parts[i];
    final next = k == 1 && o != null && c != null && c.compareTo(o) < 0;
    return Expanded(
      child: OutlinedButton(
        key: Key('hours-part-$i-${k == 0 ? 'open' : 'close'}'),
        style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12)),
        onPressed: () => _set(i, k),
        child: Text('${k == 0 ? '開門' : '打烊'}${next ? ' 隔天' : ''} ${_parts[i][k] ?? '選時間'}',
            maxLines: 1, style: const TextStyle(fontFeatures: tabular)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${weekdayName(widget.day)}的營業時間', style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
            const SizedBox(height: 12),
            for (var i = 0; i < _parts.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              Row(children: [_time(i, 0), const SizedBox(width: 8), _time(i, 1)]),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('hours-part-toggle'),
                onPressed: () => setState(() {
                  _parts.length == 1 ? _parts.add([null, null]) : _parts.removeLast();
                  _err = null;
                }),
                icon: Icon(_parts.length == 1 ? Icons.add : Icons.close, size: 18),
                label: Text(_parts.length == 1 ? '中間休息，再加一段' : '不分段，拿掉第二段'),
              ),
            ),
            if (_err != null) FieldNote(_err!),
            if (widget.others.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('也套用到', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final d in widget.others)
                  SelectChip(
                    key: Key('hours-also-$d'),
                    label: Text(weekdayName(d)),
                    selected: _also.contains(d),
                    onSelected: (v) => setState(() => v ? _also.add(d) : _also.remove(d)),
                  ),
              ]),
            ],
            const SizedBox(height: 16),
            FilledButton(key: const Key('hours-day-done'), onPressed: _done, child: const Text('完成')),
          ]),
        ),
      );
}
