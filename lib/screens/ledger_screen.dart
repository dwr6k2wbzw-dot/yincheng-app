import 'package:flutter/material.dart';

import '../data/models.dart';
import '../widgets/lazy_indexed_stack.dart';
import 'purchases_screen.dart';
import 'revenue_screen.dart';
import 'stock_counts_screen.dart';

/// 公版下方的「帳務」分頁（修改清單 #31，老闆 2026-12-06：只改公版）：營收、進貨、庫存放在同一頁，上面切換。
/// 原本是下方三個分頁；三頁本身沒有改，點到哪一個才建立、載入（跟下方分頁一樣，看過的留著）。
/// [segment]：現在看哪一個（「營收」「進貨」「庫存」）；主畫面的「開始使用」、通知要切過來時改它。
class LedgerScreen extends StatelessWidget {
  const LedgerScreen({
    super.key,
    required this.membership,
    required this.segment,
    this.revenueMonth,
    this.onRevenueMonthChanged,
    this.segments,
  });
  final Membership membership;
  final ValueNotifier<String> segment;
  final DateTime? revenueMonth;
  final ValueChanged<DateTime>? onRevenueMonthChanged;
  /// 只放這幾個（兩家店的「進貨與庫存」分頁＝['進貨', '庫存']，老闆 2026-12-08）；空白＝照身分
  final List<String>? segments;

  /// 這個身分看得到的幾個（營收只給看得到營收的人，跟原本的下方分頁一樣）
  static List<String> segmentsFor(Membership m) =>
      [if (m.canSeeRevenue) '營收', '進貨', '庫存'];

  static const _icons = {
    '營收': Icons.point_of_sale_outlined,
    '進貨': Icons.receipt_long_outlined,
    '庫存': Icons.inventory_2_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final m = membership;
    final segs = segments ?? segmentsFor(m);
    return ValueListenableBuilder<String>(
      valueListenable: segment,
      builder: (context, v, _) {
        final cur = segs.contains(v) ? v : segs.first;
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                key: const Key('ledger-seg'),
                showSelectedIcon: false,
                style: const ButtonStyle(
                    minimumSize: WidgetStatePropertyAll(Size(0, 44))),
                segments: [
                  for (final s in segs)
                    ButtonSegment(
                        value: s,
                        icon: Icon(_icons[s], size: 18),
                        label: Text(s)),
                ],
                selected: {cur},
                onSelectionChanged: (x) => segment.value = x.first,
              ),
            ),
          ),
          Expanded(
            child: LazyIndexedStack(
              index: segs.indexOf(cur),
              ids: segs,
              scope: m.storeId,
              children: [
                for (final s in segs)
                  switch (s) {
                    '營收' => RevenueScreen(
                        key: ValueKey('r-${m.storeId}'),
                        membership: m,
                        initialMonth: revenueMonth,
                        onMonthChanged: onRevenueMonthChanged),
                    '進貨' => PurchasesScreen(
                        key: ValueKey('p-${m.storeId}'), membership: m),
                    _ => StockCountsScreen(
                        key: ValueKey('s-${m.storeId}'), membership: m),
                  },
              ],
            ),
          ),
        ]);
      },
    );
  }
}
