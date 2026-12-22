import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../config.dart';
import '../data/repository.dart';
import '../data/reservation_models.dart';
import '../widgets/format.dart';
import '../services/open_external.dart';
import '../data/store_hours.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/settings_path.dart';
import '../widgets/time_picker24.dart';
import '../widgets/unsaved_guard.dart';

/// 要把某一天設成公休，卻讀不到那天有沒有訂位：講清楚再讓他決定（原本默默當成沒有訂位，客人會撲空；GPT CR-BK-32）
Future<bool> askUnknownBookings(BuildContext context, {required String go}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('closed-day-unknown'),
        title: const Text('讀不到這天的訂位'),
        content: const Text('現在連不上，不知道這天有沒有客人已經訂了。設成公休之後，已經訂的不會自動取消，要自己通知客人。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('先不要')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(go)),
        ],
      ),
    ) ??
    false;

/// 營業時間與公休（ops 0215，修改清單 #37；ops 0253 起兩家店也有）：設一次，訂位和排班一起用。
/// 公休跟「訂位設定」的每週公休是同一個；自動排班公休那天不排人。只有老闆能改（訂位設定也只有老闆能改）。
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

  bool get _owner => widget.membership.role == Role.owner;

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

  Future<void> _loadDays() async {
    final today = bizToday();
    try {
      final all = await AppScope.of(context)
          .repo
          .specialDays(widget.membership.storeId, today, today.add(const Duration(days: 366)));
      if (!mounted) return;
      setState(() {
        _days = [for (final d in all) if (isClosedDay(d)) d]..sort((a, b) => a.day.compareTo(b.day));
        _daysError = null;
      });
    } catch (e) {
      if (mounted) setState(() => _daysError = friendlyError(e));
    }
  }

  Future<void> _addDay() async {
    final today = bizToday();
    final day = await showDatePicker(
        context: context,
        initialDate: today,
        firstDate: today,
        lastDate: today.add(const Duration(days: 365)),
        helpText: '哪一天公休');
    if (day == null || !mounted) return;
    final repo = AppScope.of(context).repo;
    // 那天已經有確認的訂位：先列出來提醒要通知客人（訂位的特殊日期同一套；Codex P2）
    List<Reservation> booked = const [];
    try {
      booked = [
        for (final r in await repo.reservations(widget.membership.storeId, day, day))
          if (r.status == 'confirmed') r
      ]..sort((a, b) => a.time.compareTo(b.time));
    } catch (_) {
      if (!mounted || !await askUnknownBookings(context, go: '仍要設成公休')) return;
    }
    if (!mounted) return;
    // 那天原本的說明太長、加上「公休・」會超過上限：不截掉原文，請先改短（Codex P2）
    final curDay = await repo
        .specialDays(widget.membership.storeId, day, day)
        .then((v) => v.where((d) => isSameDay(d.day, day)).firstOrNull, onError: (_) => null);
    if (!mounted) return;
    if (closedNote(curDay?.note, wasClosed: curDay?.closed ?? false) == null) {
      showMessage(context, '${dateText(day)} 在訂位的特殊日期有一段很長的說明，請先到「訂位設定 → 特殊日期」改短一點再設公休', error: true);
      return;
    }
    if (booked.isNotEmpty) {
      final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('這天已經有 ${booked.length} 組訂位'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('設成公休之後，這幾組不會自動取消，記得通知客人：'),
              const SizedBox(height: 8),
              for (final r in booked)
                ListTile(
                  key: Key('hours-day-booked-${r.id}'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text('${r.time}・${r.name}・${r.party} 位'),
                  subtitle: r.phone.trim().isEmpty ? null : Text(r.phone),
                  trailing: r.phone.trim().isEmpty
                      ? null
                      : IconButton(
                          tooltip: '打電話給 ${r.name}',
                          icon: const Icon(Icons.call_outlined),
                          onPressed: () => openExternal('tel:${r.phone.replaceAll(RegExp(r'[^0-9+]'), '')}'),
                        ),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('仍要設成公休')),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }
    setState(() => _daysBusy = true);
    try {
      // 那天原本有設包場、改名額：照舊留著，只把「公休」打開
      final cur = (await repo.specialDays(widget.membership.storeId, day, day))
          .where((d) => isSameDay(d.day, day))
          .firstOrNull;
      await repo.saveSpecialDay(
          widget.membership.storeId,
          ReservationSpecialDay(
              day: day,
              closed: true,
              updatedAtRaw: cur?.updatedAtRaw,
              closedBeforeHoliday: cur != null && isClosedDay(cur)
                  ? closedAfterHoliday(cur)
                  : cur?.closed ?? false,
              maxGroups: cur?.maxGroups,
              maxGuests: cur?.maxGuests,
              maxLarge: cur?.maxLarge,
              note: closedNote(cur?.note, wasClosed: cur?.closed ?? false) ?? cur?.note));
      if (mounted) showMessage(context, '${dateText(day)} 設成公休了');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _daysBusy = false);
    }
    await _loadDays();
  }

  Future<void> _removeDay(ReservationSpecialDay d) async {
    final repo = AppScope.of(context).repo;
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
      if (stillClosed == null || !mounted) return;
      final other = stillClosed || d.maxGroups != null || d.maxGuests != null || d.maxLarge != null || restored != null;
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
                note: restored));
      } else {
        await repo.deleteSpecialDay(widget.membership.storeId, d.day, expectUpdatedAt: d.updatedAtRaw);
      }
      if (mounted) showMessage(context, '${dateText(d.day)} 不公休了');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _daysBusy = false);
    }
    await _loadDays();
  }

  Widget _daysCard() {
    final days = _days;
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('某一天公休', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text('單日公休會即時儲存。',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        const SizedBox(height: 8),
        if (_daysError != null)
          Text(_daysError!, style: TextStyle(color: AppColors.warn, fontSize: AppType.small))
        else if (days == null)
          const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator())
        else if (days.isEmpty)
          Text(AppConfig.selfSignup ? '目前沒有單日公休' : '一年內沒有', style: TextStyle(color: AppColors.muted))
        else
          for (final d in days)
            Row(key: Key('hours-day-${d.day.month}-${d.day.day}'), children: [
              Expanded(
                  child: Text(
                      '${dateText(d.day)}（${weekdayName(d.day.weekday)}）${d.note != null && d.note != '公休' ? '・${d.note}' : ''}')),
              if (_owner)
                TextButton(
                  onPressed: _daysBusy ? null : () => _removeDay(d),
                  child: const Text('不公休了'),
                ),
            ]),
        if (_owner) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('hours-day-add'),
            onPressed: _daysBusy ? null : _addDay,
            icon: const Icon(Icons.event_busy_outlined, size: 18),
            label: const Text('加一天公休'),
          ),
        ],
        if (!posStoreOf(context)) ...[
          const SizedBox(height: 8),
          Text('包場、某天改訂位名額：在「訂位設定」的特殊日期。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        ],
      ]),
    );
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
    try {
      final r = await repo.setStoreHours(store, closed: _closed.toList()..sort(), open: _open, close: _close);
      if (dropSlots != null) {
        await repo.saveReservationSettings(store, dropSlots);
        widget.onSlotsRemoved?.call(outside.toSet());
      }
      if (!mounted) return;
      showMessage(context, dropSlots != null ? '已儲存，${outside.join('、')} 也從訂位時段拿掉了' : '已儲存營業時間與公休', top: true);
      Navigator.pop(context, r);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 每天不同：存營業時間；訂位時段有落在外面的，照那一天拿掉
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
      if (empty.isNotEmpty) {
        showMessage(context, '已儲存。${partsText(empty)} 還沒有訂位時段，要收這段的訂位，到「訂位設定」加時段。');
      } else {
        showMessage(context, kept != null ? '已儲存，營業時間外的訂位時段也拿掉了' : '已儲存營業時間與公休', top: true);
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
            trailing: _closed.contains(d) || !_owner ? null : const Icon(Icons.chevron_right),
            onTap: _closed.contains(d) || !_owner || _saving ? null : () => _editDay(d),
          )),
      ];

  @override
  Widget build(BuildContext context) {
    final preview = StoreHours(
        closed: _closed.toList()..sort(), open: _open, close: _close);
    return UnsavedGuard(dirty: () => _owner && _snap() != _saved, busy: _saving, child: Scaffold(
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
            if (!_owner)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('只有老闆可以改。',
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
                          onSelected: !_owner || _saving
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
                          onSelected: !_owner || _saving ? null : (_) => _setVaries(on),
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
                        if (_owner)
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
                    if (_owner && !_varies) ...[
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
            if (_owner) ...[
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
