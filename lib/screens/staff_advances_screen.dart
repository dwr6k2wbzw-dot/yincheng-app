import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/dot_leader.dart';
import '../widgets/read_only.dart';

/// 員工代墊（第 6 批 C-24，ops 0366，只有公版的老闆、店長）：誰先墊了多少，還了打勾。
/// 記的地方在「新增進貨」：付款方式選現金、這筆錢從哪裡來選「員工先墊」。
class StaffAdvancesScreen extends StatefulWidget {
  const StaffAdvancesScreen({super.key, required this.membership, this.pettyUsed = false});
  final Membership membership;

  /// 店裡有在記零用金：還的時候才問是不是從零用金拿
  final bool pettyUsed;
  @override
  State<StaffAdvancesScreen> createState() => _StaffAdvancesScreenState();
}

class _StaffAdvancesScreenState extends State<StaffAdvancesScreen> {
  Future<List<StaffAdvance>>? _future;
  bool _busy = false;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  Future<List<StaffAdvance>> _load() async => await _repo.staffAdvances(_store) ?? const [];
  void _reload() => setState(() {
        _future = _load();
      });

  Future<void> _run(Future<void> Function() f, String done) async {
    setState(() => _busy = true);
    try {
      await f();
      markOverviewDataChanged(); // 從收銀機還的：那天的短收、溢收跟著變
      if (mounted) showMessage(context, done, top: true);
    } catch (e) {
      if (mounted) showMessage(context, e is StaleWrite ? '${e.message}。' : friendlyError(e), error: true);
    } finally {
      if (mounted) {
        _busy = false;
        _reload();
      }
    }
  }

  Future<void> _repay(String person, List<StaffAdvance> rows) async {
    if (_busy || storeReadOnly(context)) return;
    final total = rows.fold(0.0, (a, x) => a + x.amount), back = total < 0;
    final from = await showDialog<CashFrom>(
        context: context,
        builder: (_) => _RepayDialog(
            title: back ? '$person還回來 ${ntd(-total)}？' : '還$person ${ntd(total)}？',
            count: rows.length,
            back: back,
            petty: widget.pettyUsed));
    if (from == null || !mounted) return;
    await _run(() => _repo.repayAdvances(_store, [for (final x in rows) x.purchaseId], from, total),
        back ? '記好了，$person還回來 ${ntd(-total)}' : '記好了，還了$person ${ntd(total)}');
  }

  Future<void> _reopen(StaffAdvance x) async {
    if (_busy || storeReadOnly(context)) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('改回還沒還？'),
        content: Text('${x.person}　${_what(x)}　${ntd(x.amount)}\n\n會回到「還沒還」的清單${x.repaidFrom == CashFrom.drawer ? '，${_md(x.repaidOn!)}的應有現金也會加回來' : ''}。',
            style: const TextStyle(height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('先不要')),
          FilledButton(key: const Key('advance-reopen-go'), onPressed: () => Navigator.pop(c, true), child: const Text('改回還沒還')),
        ],
      ),
    );
    if (ok == true && mounted) await _run(() => _repo.reopenAdvance(x.purchaseId, x.repaidAt), '改回還沒還了');
  }

  static String _md(DateTime d) => '${d.month}/${d.day}';
  static String _what(StaffAdvance x) => x.title.isEmpty ? '進貨' : x.title;

  Widget _row(StaffAdvance x, {required VoidCallback onTap, String? sub}) => InkWell(
        key: Key('advance-${x.purchaseId}'),
        onTap: _busy ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            LeaderRow(
              name: Text('${_md(x.date)}　${_what(x)}', maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: [Text(ntd(x.amount)), Icon(Icons.chevron_right, size: 18, color: AppColors.muted)],
            ),
            if (sub != null) Text(sub, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('員工代墊')),
        body: FutureBuilder<List<StaffAdvance>>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) return ErrorView(message: friendlyError(snap.error!), onRetry: _reload);
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final open = advancesOpen(snap.data!), done = snap.data!.where((x) => !x.open).toList();
            final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);
            return UpdatingCover(
              updating: snap.connectionState != ConnectionState.done,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
                if (open.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Text(done.isEmpty ? '沒有人先墊錢。\n記現金進貨時選「員工先墊」，就會列在這裡。' : '都還清了。',
                        key: const Key('advances-empty'), textAlign: TextAlign.center, style: muted),
                  ),
                for (final p in open) ...[
                  SectionCard(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        Expanded(child: Text(p.person, style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600))),
                        Text(ntd(p.total), style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.figure, fontFeatures: tabular)),
                      ]),
                      if (p.total < 0) Text('他手上還有店裡的錢（退貨退回來的）。', style: muted),
                      const SizedBox(height: 4),
                      for (final x in p.rows) _row(x, onTap: () => _repay(p.person, [x])),
                      const SizedBox(height: 8),
                      ReadOnlyGate(
                        label: '還了',
                        child: FilledButton(
                            key: Key('advance-repay-${p.key}'),
                            onPressed: _busy ? null : () => _repay(p.person, p.rows),
                            child: Text(p.total < 0 ? '他還回來了 ${ntd(-p.total)}' : '還了 ${ntd(p.total)}${p.rows.length > 1 ? '（${p.rows.length} 筆）' : ''}')),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 12),
                ],
                if (open.any((p) => p.rows.length > 1)) Text('只還其中一筆的話，點那一筆。', style: muted),
                if (done.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text('最近兩個月還過的', style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600)),
                  for (final x in done)
                    _row(x,
                        onTap: () => _reopen(x),
                        sub: ['${x.person}　${_md(x.repaidOn!)} 還了', if (x.repaidFrom case final f? when f != CashFrom.other) '從${f.label}拿', if (x.repaidBy case final b?) b]
                            .join('・')),
                ],
              ]),
            );
          },
        ),
      );
}

/// 用哪裡的錢還
class _RepayDialog extends StatefulWidget {
  const _RepayDialog({required this.title, required this.count, required this.back, required this.petty});
  final String title;
  final int count;
  final bool back, petty;
  @override
  State<_RepayDialog> createState() => _RepayDialogState();
}

class _RepayDialogState extends State<_RepayDialog> {
  CashFrom _from = CashFrom.drawer;
  @override
  Widget build(BuildContext context) {
    final back = widget.back;
    Widget option(CashFrom f, String title, String sub) => RadioListTile(
        key: Key('repay-${f.key}'),
        contentPadding: EdgeInsets.zero,
        value: f,
        title: Text(title),
        subtitle: Text(sub, style: const TextStyle(fontSize: AppType.small)));
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (widget.count > 1) Text('一共 ${widget.count} 筆。', style: TextStyle(color: AppColors.muted)),
        RadioGroup<CashFrom>(
          groupValue: _from,
          onChanged: (v) => setState(() => _from = v!),
          child: Column(children: [
            option(CashFrom.drawer, back ? '放回收銀機' : '從收銀機拿', '今天打烊點現金時，應有現金會${back ? '加上' : '扣掉'}這筆。'),
            if (widget.petty) option(CashFrom.petty, back ? '放回零用金' : '從零用金拿', '零用金會${back ? '加上' : '扣掉'}這筆。'),
            option(CashFrom.other, '其他', back ? '直接還給老闆。' : '轉帳給他，或老闆自己拿的。'),
          ]),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('先不要')),
        FilledButton(key: const Key('repay-go'), onPressed: () => Navigator.pop(context, _from), child: Text(back ? '還回來了' : '還了')),
      ],
    );
  }
}
