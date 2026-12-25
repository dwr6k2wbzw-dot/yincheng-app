import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/special_day_plan.dart';
import '../data/store_hours.dart' show dayRunsText, daysInRange;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/day_range_picker.dart';
import '../widgets/read_only.dart';
import '../widgets/special_day_dialog.dart';
import 'booked_impact.dart';

/// 特殊日期（0052；老闆、店長，ops 0374）：整天不開放（公休／包場，可寫說明給客人看）、只關幾個時段（ops 0365），或這天改名額
class SpecialDaysScreen extends StatefulWidget {
  const SpecialDaysScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<SpecialDaysScreen> createState() => _SpecialDaysScreenState();
}

class _SpecialDaysScreenState extends State<SpecialDaysScreen> {
  Future<(List<ReservationSpecialDay>, ReservationSettings?)>? _future;
  final _from = () {
    final t = bizToday();
    return DateTime(t.year, t.month, t.day);
  }();

  Repository get _repo => AppScope.of(context).repo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  Future<(List<ReservationSpecialDay>, ReservationSettings?)> _load() async {
    final store = widget.membership.storeId;
    // 訂位設定讀不到就整頁請他重試：不知道有哪些時段，存下去會把關掉的時段打開（Codex P2）
    final r = await Future.wait<dynamic>([
      _repo.specialDays(store, _from, _from.add(const Duration(days: 365))),
      _repo.reservationSettings(store),
    ]);
    return (r[0] as List<ReservationSpecialDay>, r[1] as ReservationSettings?);
  }

  // 大括號的寫法：箭頭會把 Future 交給 setState，測試模式會報錯
  void _reload() => setState(() {
        _future = _load();
      });

  Future<void> _edit(ReservationSpecialDay? d, List<ReservationSpecialDay> list, ReservationSettings? s) async {
    // 新增：可以選從哪天到哪天，一次設好（第 5 批 A-10）
    var days = [if (d != null) d.day];
    if (days.isEmpty) {
      final r = await pickDayRange(context, first: _from, last: _from.add(const Duration(days: 365)), help: '從哪天到哪天');
      if (r == null || !mounted) return;
      days = daysInRange(r.start, r.end);
      if (days.length > 60) {
        showMessage(context, '一次最多設 60 天', error: true);
        return;
      }
      // 只選一天、那天已經設過：就是要改那一筆（原本打開是空的，存了把之前設的蓋掉）
      if (days.length == 1) d = list.where((x) => sameDay(x.day, days.first)).firstOrNull;
    }
    List<String> slotsOf(DateTime x) => s?.slotsFor(x) ?? const [];
    final weekly = {...?s?.closedWeekdays};
    final v = await askSpecialDay(context,
        days: days,
        current: d,
        slots: s?.selfServiceSupported == true ? sortSlots({for (final x in days) ...slotsOf(x)}) : const [],
        reopens: days.every((x) => list.where((y) => sameDay(y.day, x)).firstOrNull?.closed ?? weekly.contains(x.weekday)));
    if (v == null || !mounted) return;
    final plan = planSpecialDays(days, v, slotsOf: slotsOf, weeklyOff: weekly, now: list, editing: d);
    // 這天已經有客人訂了：先問要取消通知、還是留著（掌櫃功能測試第二輪 #3：設成公休直接就存了，4 組照樣是已確認；B-22）
    final store = widget.membership.storeId;
    final asks = [for (final x in plan.save) if (x.closed || x.closedSlots.isNotEmpty) x];
    final booked = asks.isEmpty
        ? const BookedChoice()
        : await askBookedDays(context, _repo, store, [for (final x in asks) x.day],
            text: specialDayWhat(asks, slotsOf), only: specialDayHits(asks, list), dayOff: asks.any((x) => x.closed));
    if (booked == null || !mounted) return;
    var saved = 0;
    try {
      for (final x in plan.save) {
        await _repo.saveSpecialDay(store, x);
        saved++;
      }
      if (!mounted) return;
      await cancelBooked(context, _repo, store, booked,
          saved: plan.skipped.isEmpty ? '已儲存' : '已儲存。${dayRunsText(plan.skipped)}本來就不開放，沒有動');
      if (!mounted) return;
      _reload();
    } catch (e) {
      if (!mounted) return;
      if (saved == 0) return showMessage(context, friendlyError(e), error: true);
      final all = [for (final x in plan.save) x.day];
      await cancelBookedPartly(context, _repo, store, booked, done: all.take(saved).toList(), left: all.skip(saved).toList());
      if (mounted) _reload();
    }
  }

  Future<void> _delete(ReservationSpecialDay d) async {
    final store = widget.membership.storeId;
    // 整天不開放、只關幾個時段的：刪掉就會開始收訂位，先問（ZD25-04；原本手滑一下就開放了）
    if (d.closed || d.closedSlots.isNotEmpty) {
      var off = false;
      try {
        off = (await _repo.reservationSettings(store))?.closedWeekdays.contains(d.day.weekday) ?? false;
      } catch (_) {}
      if (!mounted) return;
      // 那天本來就是每週公休：刪掉照樣不開放，不用問
      if (!off) {
        final note = (d.note ?? '').trim();
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text('${dayRunsText([d.day])}要恢復收訂位嗎？'),
            content: Text('${note.isEmpty ? '' : '原本的備註：$note\n'}刪掉以後，客人馬上可以在網路上訂${d.closed ? '這一天' : '原本關掉的時段'}。'),
            actions: [
              TextButton(key: const Key('sp-del-keep'), onPressed: () => Navigator.pop(c, false), child: const Text('先不要')),
              FilledButton(key: const Key('sp-del-go'), onPressed: () => Navigator.pop(c, true), child: const Text('恢復收訂位')),
            ],
          ),
        );
        if (ok != true || !mounted) return;
      }
    }
    // 這天本來是每週公休、另外設成開放的：刪掉就變回公休，已經訂的客人一樣先問（B-14）
    var weeklyOff = false;
    if (!d.closed) {
      try {
        weeklyOff = (await _repo.reservationSettings(store))?.closedWeekdays.contains(d.day.weekday) ?? false;
      } catch (_) {}
      if (!mounted) return;
    }
    final booked = !weeklyOff ? const BookedChoice() : await askBookedDays(context, _repo, store, [d.day], why: '變回公休');
    if (booked == null || !mounted) return;
    try {
      await _repo.deleteSpecialDay(store, d.day, expectUpdatedAt: d.updatedAtRaw);
      if (!mounted) return;
      await cancelBooked(context, _repo, store, booked, saved: weeklyOff ? '已刪除，這天照每週公休' : '已刪除，這天照平常開放');
      if (!mounted) return;
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<(List<ReservationSpecialDay>, ReservationSettings?)>(
      future: _future,
      builder: (context, snap) => Scaffold(
            appBar: AppBar(title: const Text('特殊日期')),
            floatingActionButton: snap.data == null
                ? null
                : ReadOnlyGate(
                    label: '新增日期',
                    child: FloatingActionButton.extended(
                      onPressed: () => _edit(null, snap.data!.$1, snap.data!.$2),
                      icon: const Icon(Icons.add),
                      label: const Text('新增日期'),
                    )),
            body: _body(snap),
          ));

  Widget _body(AsyncSnapshot<(List<ReservationSpecialDay>, ReservationSettings?)> snap) {
    if (snap.hasError) return ErrorView(message: friendlyError(snap.error!), onRetry: _reload);
    if (!snap.hasData) return const Center(child: CircularProgressIndicator());
    final (list, settings) = snap.data!;
    if (list.isEmpty) {
      // 公版：空白頁說清楚可以拿來做什麼（操作驗收 2026-12-22）
      return Center(
          child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 0, 32, 96),
        child: AppConfig.selfSignup
            ? Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.event_busy_outlined, size: 40, color: AppColors.muted),
                const SizedBox(height: 12),
                const Text('還沒有特殊日期', style: TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Text('某一天包場、公休、提早打烊，或訂位名額跟平常不一樣時加在這裡，不影響其他天。',
                    textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, height: 1.6)),
              ])
            : Text('尚未設定特殊日期', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, height: 1.6)),
      ));
    }
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
      for (final d in list)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: ListTile(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
              title: Text(dayRunsText([d.day])),
              subtitle: Text(
                specialDayLine(d, settings?.slotsFor(d.day) ?? sortSlots(d.closedSlots)),
                style: TextStyle(color: d.closed || d.closedSlots.isNotEmpty ? AppColors.warn : AppColors.muted, fontSize: AppType.small),
              ),
              onTap: () => _edit(d, list, settings),
              trailing: IconButton(
                tooltip: '刪除',
                icon: Icon(Icons.delete_outline, color: AppColors.muted),
                onPressed: () => _delete(d),
              ),
            ),
          ),
        ),
    ]);
  }
}
