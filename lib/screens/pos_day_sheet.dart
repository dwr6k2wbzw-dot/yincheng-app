// 點單「今天收款」（ops 0278 pos_day_summary；老闆、店長、正職）：各付款方式、退款、還沒收的、各分類。
// 收款自動寫進每日營收（老闆 2026-12-16 選「完全自動」，資料庫收一筆、退一筆就更新那天），這裡只看。
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'pos_sales_screen.dart';

Future<void> showPosDaySheet(BuildContext context, Membership m) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _PosDaySheet(membership: m),
    );

class _PosDaySheet extends StatefulWidget {
  const _PosDaySheet({required this.membership});
  final Membership membership;
  @override
  State<_PosDaySheet> createState() => _PosDaySheetState();
}

class _PosDaySheetState extends State<_PosDaySheet> {
  Repository get _repo => AppScope.of(context).repo;
  late DateTime _day = bizToday();
  PosDaySummary? _s;
  Object? _err;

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

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final isToday = _day == bizToday();
    // 分類多也捲得到最下面（Codex P2）
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetTitle('點單收款'),
            // 銷售分析（ops 0285）：哪樣賣最多、幾點最忙
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const Key('pos-sales-open'),
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => PosSalesScreen(membership: widget.membership))),
                icon: const Icon(Icons.bar_chart),
                label: const Text('銷售分析：排行、時段'),
              ),
            ),
            Row(children: [
              IconButton(
                  key: const Key('pos-day-prev'),
                  tooltip: '前一天',
                  onPressed: () => _shift(-1),
                  icon: const Icon(Icons.chevron_left)),
              Expanded(
                  child: Text(
                      isToday ? '今天（${dateText(_day)}）' : dateText(_day),
                      textAlign: TextAlign.center)),
              IconButton(
                  key: const Key('pos-day-next'),
                  tooltip: '後一天',
                  onPressed: isToday ? null : () => _shift(1),
                  icon: const Icon(Icons.chevron_right)),
            ]),
            if (_err != null)
              ErrorView(message: friendlyError(_err!), onRetry: _load)
            else if (s == null)
              const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()))
            else ...[
              Text('淨收 ${ntd(s.paid)}',
                  key: const Key('pos-day-paid'),
                  style: const TextStyle(
                      fontSize: AppType.display, fontWeight: AppFont.figure)),
              Text('${s.paidCount} 張已收・共 ${s.orders} 張單${s.refundCount > 0 ? '・退款的已經扣掉' : ''}',
                  style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 12),
              for (final m in posPayMethods)
                if (s.byMethod[m] case final v?) ...[
                  _row(posPayText(m), ntd(v)),
                  // 現金的三行緊接在「現金」下面，不會看成行動支付的明細（GPT 第四輪 P2-3）
                  if (m == 'cash') ...[
                    _row('　收進來的現金', ntd(s.cashReceived), muted: true, key: const Key('pos-day-cash-in')),
                    _row('　找出去', ntd(s.cashReceived - v), muted: true),
                    _row('　現金淨收', ntd(v), muted: true),
                  ],
                ],
              if (s.refundCount > 0)
                // 退款已經從上面扣掉了，不要寫成 −$X 讓人以為還要再扣一次
                _row('退款 ${s.refundCount} 張（已從上面扣掉）', ntd(s.refunded),
                    color: AppColors.muted, key: const Key('pos-day-refund')),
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
              Row(children: [
                Icon(Icons.check_circle_outline, size: 16, color: AppColors.good),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('收的錢已經自動記進每日營收（隔天才退的款記在退款那天）。',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ),
              ]),
            ],
          ]),
    );
  }

  Widget _row(String label, String value, {Color? color, bool muted = false, Key? key}) =>
      Padding(
        key: key,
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
