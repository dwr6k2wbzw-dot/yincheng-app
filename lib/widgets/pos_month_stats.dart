// 早餐店、飲料店的總覽：這個月幾張單、平均一張多少（老闆 2026-12-22：多的可以刪、少的可以加）。
// 櫃檯不會一個一個數人頭，來客數、客單價一直是空的，換成點單自己算得出來的這兩個數字。點了看銷售分析。
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/member_perms.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../screens/pos_sales_screen.dart';
import '../theme.dart';
import 'common.dart';

class PosMonthStats extends StatefulWidget {
  const PosMonthStats({super.key, required this.membership, required this.month, this.after = 14});
  final Membership membership;
  final DateTime month;

  /// 下面留多少空白（沒有單的時候整段不出現，連空白也不留）
  final double after;
  @override
  State<PosMonthStats> createState() => _PosMonthStatsState();
}

class _PosMonthStatsState extends State<PosMonthStats> {
  PosSalesReport? _r;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void didUpdateWidget(PosMonthStats old) {
    super.didUpdateWidget(old);
    if (old.month != widget.month || old.membership.storeId != widget.membership.storeId) {
      _r = null;
      _load();
    }
  }

  Future<void> _load() async {
    if (!posSalesVisible(widget.membership)) return;
    final month = widget.month;
    final last = DateTime(month.year, month.month + 1, 0);
    final today = bizToday();
    try {
      final r = await AppScope.of(context)
          .repo
          .posSalesReport(widget.membership.storeId, DateTime(month.year, month.month), last.isAfter(today) ? today : last);
      if (mounted && month == widget.month) setState(() => _r = r);
    } catch (_) {
      // 讀不到就不放這兩格，不影響總覽其他數字
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    if (r == null || r.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: widget.after),
      child: InkWell(
        key: const Key('pos-month-stats'),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => PosSalesScreen(membership: widget.membership, month: widget.month))),
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: StatTile(label: '已收款訂單', value: '${r.orders}', unit: '張')),
            const SizedBox(width: 14),
            Expanded(child: StatTile(label: '平均一張', value: ntd(r.average))),
          ]),
        ),
      ),
    );
  }
}
