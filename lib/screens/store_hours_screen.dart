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
      {super.key, required this.membership, required this.hours, this.onSlotsRemoved});
  final ValueChanged<Set<String>>? onSlotsRemoved;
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

  bool get _owner => widget.membership.role == Role.owner;

  // 某一天公休：今天起半年內的（訂位的特殊日期裡標了公休的）
  List<ReservationSpecialDay>? _days;
  String? _daysError;
  bool _daysBusy = false;

  @override
  void initState() {
    super.initState();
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
        const SizedBox(height: 8),
        Text('包場、某天改訂位名額：在「訂位設定」的特殊日期。',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
      ]),
    );
  }

  static String _hm(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  static TimeOfDay _tod(String? v, int fallbackHour) {
    final p = v?.split(':');
    if (p == null || p.length != 2)
      return TimeOfDay(hour: fallbackHour, minute: 0);
    return TimeOfDay(
        hour: int.tryParse(p[0]) ?? fallbackHour,
        minute: int.tryParse(p[1]) ?? 0);
  }

  Future<String?> _pick(String? cur, int fallbackHour, String help) async {
    // 一打開就是兩格數字可以直接打（第五份報告 U19：原本要轉圓形時鐘）；想用時鐘可以按左下角切換
    final t = await showTimePicker(
        context: context,
        initialTime: _tod(cur, fallbackHour),
        helpText: help,
        initialEntryMode: TimePickerEntryMode.input,
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!));
    return t == null ? null : _hm(t);
  }

  Future<void> _setHours() async {
    final o = await _pick(_open, 11, '幾點開門');
    if (o == null || !mounted) return;
    final c = await _pick(
        _close ?? (_open == null ? null : _close), 21, '幾點打烊（比開門早＝隔天）');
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

  @override
  Widget build(BuildContext context) {
    final preview = StoreHours(
        closed: _closed.toList()..sort(), open: _open, close: _close);
    return Scaffold(
      appBar: AppBar(title: settingsTitle('營業時間與公休')),
      body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Text(
                AppConfig.selfSignup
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
                    if (preview.hoursText != null)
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
                    if (_owner) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: const Key('hours-set'),
                        onPressed: _saving ? null : _setHours,
                        icon: const Icon(Icons.schedule, size: 18),
                        label: Text(preview.hasHours ? '改營業時間' : '設定營業時間'),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text('打烊時間早於開門時間，視為隔天打烊。',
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
    );
  }
}

bool isSameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
