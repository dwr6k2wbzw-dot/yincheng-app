// 點單「今天收款」（ops 0275 pos_day_summary；老闆、店長、正職）：各付款方式、退款、還沒收的、各分類。
// 老闆、店長可以「帶入每日營收」：收款方式、營收分類照點單的數字填進那天的營收，
// 那天已經有營收的先問（只換點單對應到的那幾格，來客數、備註、實點現金照舊）；老闆按確認才存（老闆 2026-12-16）。
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';

Future<void> showPosDaySheet(BuildContext context, Membership m,
        {VoidCallback? onImported}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _PosDaySheet(membership: m, onImported: onImported),
    );

class _PosDaySheet extends StatefulWidget {
  const _PosDaySheet({required this.membership, this.onImported});
  final Membership membership;
  final VoidCallback? onImported;
  @override
  State<_PosDaySheet> createState() => _PosDaySheetState();
}

class _PosDaySheetState extends State<_PosDaySheet> {
  Repository get _repo => AppScope.of(context).repo;
  late DateTime _day = bizToday();
  PosDaySummary? _s;
  Object? _err;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_s == null && _err == null) _load();
  }

  Future<void> _load() async {
    final day = _day;
    setState(() => _err = null);
    try {
      final s = await _repo.posDaySummary(widget.membership.storeId, day);
      // 換了日子才回來的舊結果不要（Codex P1：不然會把別天的數字帶進這一天的營收）
      if (mounted && day == _day) setState(() => _s = s);
    } catch (e) {
      if (mounted && day == _day) setState(() => _err = e);
    }
  }

  void _shift(int d) {
    setState(() {
      _day = _day.add(Duration(days: d));
      _s = null;
    });
    _load();
  }

  Future<void> _import(PosDaySummary s) async {
    final day = s.date; // 帶入的是這份彙總那天：等待中換了日子也不會寫到別天（Codex P2）
    setState(() => _busy = true);
    try {
      final store = widget.membership.storeId;
      final set = await _repo.revenueLines(store);
      final old = await _repo.revenueEntryFor(store, day);
      final menu = await _repo.posMenu(store);
      final pay = [
        for (final l in set.pay)
          if (l.active) RevenueLineRef(l.id, l.name, l.bucket)
      ];
      final sale = [
        for (final l in set.sale)
          if (l.active) RevenueLineRef(l.id, l.name, l.bucket)
      ];
      final r = posRevenueLines(s, pay, sale);
      // 點單會寫到的格子先歸零再填：上次帶入後退款、整天沒有這種收款了，舊數字不會留著（Codex P1）
      final cleared = {
        for (final id in posManagedLineIds(menu.categories, pay, sale))
          if (!r.lines.containsKey(id) && (old?.lines?[id] ?? 0) != 0) id: 0.0,
      };
      final shown = {...r.lines, ...cleared};
      if (!mounted) return;
      if (shown.isEmpty) {
        showMessage(context, '這天沒有要帶入的數字');
        return;
      }
      final names = {for (final l in set.all) l.id: l.name};
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('帶入 ${dateText(day)} 的營收'),
          content: SingleChildScrollView(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (old != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text('這天已經有營收紀錄了。帶入會把下面這幾格換成點單的數字，其他格、來客數、備註照舊。',
                          style: TextStyle(color: AppColors.warn)),
                    ),
                  for (final e in shown.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(children: [
                        Expanded(child: Text(names[e.key] ?? e.key)),
                        if (old?.lines?[e.key] case final before?
                            when before != e.value)
                          Text('${ntd(before)} → ',
                              style: TextStyle(color: AppColors.muted)),
                        Text(ntd(e.value),
                            style:
                                const TextStyle(fontWeight: AppFont.heading)),
                      ]),
                    ),
                  if (s.unpaidCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                          '還有 ${s.unpaidCount} 張 ${ntd(s.unpaid)} 沒收錢，不會帶進去；收好之後可以再帶一次。',
                          style: TextStyle(color: AppColors.warn)),
                    ),
                  for (final n in r.notes)
                    Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(n,
                            style: TextStyle(
                                color: AppColors.muted,
                                fontSize: AppType.small))),
                ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('取消')),
            FilledButton(
                key: const Key('pos-import-go'),
                onPressed: () => Navigator.pop(c, true),
                child: const Text('帶入')),
          ],
        ),
      );
      if (ok != true) return;
      final lines = {...?old?.lines, ...shown};
      await _repo.saveRevenueEntry(
        store,
        RevenueEntry(
          id: old?.id,
          bizDate: day,
          guests: (old?.guests ?? 0) > 0 ? old!.guests : s.orders,
          lines: lines,
          note: old?.note,
          gapReason: old?.gapReason,
          gapPending: old?.gapPending ?? false,
          cashCounted: old?.cashCounted,
        ),
      );
      widget.onImported?.call();
      if (mounted) showMessage(context, '${dateText(day)} 的營收帶入了', top: true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final canImport = widget.membership.isManager;
    final isToday = _day == bizToday();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetTitle('點單收款'),
            Row(children: [
              IconButton(
                  key: const Key('pos-day-prev'),
                  tooltip: '前一天',
                  onPressed: _busy ? null : () => _shift(-1),
                  icon: const Icon(Icons.chevron_left)),
              Expanded(
                  child: Text(
                      isToday ? '今天（${dateText(_day)}）' : dateText(_day),
                      textAlign: TextAlign.center)),
              IconButton(
                  key: const Key('pos-day-next'),
                  tooltip: '後一天',
                  onPressed: isToday || _busy ? null : () => _shift(1),
                  icon: const Icon(Icons.chevron_right)),
            ]),
            if (_err != null)
              ErrorView(message: friendlyError(_err!), onRetry: _load)
            else if (s == null)
              const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()))
            else ...[
              Text('已收 ${ntd(s.paid)}',
                  key: const Key('pos-day-paid'),
                  style: const TextStyle(
                      fontSize: AppType.display, fontWeight: AppFont.figure)),
              Text('${s.paidCount} 張已收・共 ${s.orders} 張單',
                  style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 12),
              for (final m in posPayMethods)
                if (s.byMethod[m] case final v?) _row(posPayText(m), ntd(v)),
              if (s.cashReceived > (s.byMethod['cash'] ?? 0))
                _row('現金實收（含要找的）', ntd(s.cashReceived), muted: true),
              if (s.refundCount > 0)
                _row('退款 ${s.refundCount} 張', ntd(-s.refunded),
                    color: AppColors.bad),
              if (s.unpaidCount > 0)
                _row('還沒收 ${s.unpaidCount} 張', ntd(s.unpaid),
                    color: AppColors.warn),
              if (s.cancelled > s.refundCount)
                _row('取消 ${s.cancelled - s.refundCount} 張', '', muted: true),
              if (s.byCategory.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('各分類（已收的）', style: TextStyle(color: AppColors.muted)),
                for (final c in s.byCategory) _row(c.name, ntd(c.amount)),
              ],
              const SizedBox(height: 16),
              if (canImport)
                FilledButton(
                  key: const Key('pos-import'),
                  // 整天都退款（淨收 0）也能再帶一次，把之前帶入的數字歸零（Codex P2）
                  onPressed: _busy || (s.paidCount == 0 && s.refundCount == 0) || s.date != _day ? null : () => _import(s),
                  child: const Text('帶入每日營收'),
                )
              else
                Text('老闆、店長可以把這些數字帶入每日營收。',
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
            ],
          ]),
    );
  }

  Widget _row(String label, String value, {Color? color, bool muted = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(
              child: Text(label,
                  style: TextStyle(color: muted ? AppColors.muted : color))),
          Text(value,
              style: TextStyle(
                  color: muted ? AppColors.muted : color,
                  fontWeight: AppFont.label)),
        ]),
      );
}
