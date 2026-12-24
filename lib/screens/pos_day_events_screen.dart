// 誰打折、誰退款、誰取消（ops 0368，測試報告 E-26；只有老闆、店長）：從「點單收款」那三行點進來。
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/pos_format.dart';

class PosDayEventsScreen extends StatefulWidget {
  const PosDayEventsScreen({super.key, required this.membership, required this.day});
  final Membership membership;
  final DateTime day;
  @override
  State<PosDayEventsScreen> createState() => _PosDayEventsScreenState();
}

class _PosDayEventsScreenState extends State<PosDayEventsScreen> {
  Future<PosDayEvents>? _future;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  Future<PosDayEvents> _load() => AppScope.of(context).repo.posDayEvents(widget.membership.storeId, widget.day);

  Widget _tile(PosDayEvent e, String title, String amount, List<String> more, {Color? color}) => Padding(
        key: Key('pos-event-${e.orderId}'),
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: AppFont.label)),
              Text([timeText(e.at), if (e.who != null) e.who!, ...more.where((s) => s.isNotEmpty)].join('・'),
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
            ]),
          ),
          const SizedBox(width: 10),
          Text(amount, style: TextStyle(color: color, fontFeatures: tabular, fontWeight: AppFont.figure)),
        ]),
      );

  Widget _section(String title, List<Widget> rows) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
            const SizedBox(height: 4),
            ...rows,
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('打折、退款、取消')),
        body: FutureBuilder<PosDayEvents>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) {
              return ErrorView(message: friendlyError(snap.error!), onRetry: () => setState(() => _future = _load()));
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final d = snap.data!;
            if (d.isEmpty) return Center(child: Text('這天沒有打折、退款、取消', style: TextStyle(color: AppColors.muted)));
            int sum(List<PosDayEvent> l) => l.fold(0, (s, e) => s + e.amount);
            return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
              Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(dateText(widget.day), style: TextStyle(color: AppColors.muted))),
              if (d.discounts.isNotEmpty)
                _section('打折、招待 ${d.discounts.length} 張，少收 ${ntd(sum(d.discounts))}', [
                  for (final e in d.discounts)
                    _tile(e, '第 ${e.number} 號・${e.rule?.label ?? '折扣'}', ntdLess(e.amount), ['收 ${ntd(e.total ?? 0)}']),
                ]),
              if (d.refunds.isNotEmpty)
                _section('退款 ${d.refunds.length} 次，退了 ${ntd(sum(d.refunds))}', [
                  for (final e in d.refunds)
                    _tile(
                        e,
                        '第 ${e.number} 號・${e.whole ? '整張退' : '退${e.itemText}'}',
                        ntdLess(e.amount),
                        [
                          e.pays.isEmpty ? '' : e.sameWay ? '退回${posPartsByMethod(e.pays).map((p) => posPayText(p.method)).join('、')}' : '拿現金退',
                          if (e.bizDate != null && !DateUtils.isSameDay(e.bizDate, widget.day)) '${dateText(e.bizDate!)}的單',
                          e.reason ?? '',
                        ],
                        color: AppColors.bad),
                ]),
              if (d.cancels.isNotEmpty)
                _section('取消 ${d.cancels.length} 張（還沒收錢）', [
                  for (final e in d.cancels) _tile(e, '第 ${e.number} 號', ntd(e.amount), [e.reason ?? '']),
                ]),
            ]);
          },
        ),
      );
}
