// 待收款：同一桌點了兩次，合成一張收（ops 0375，老闆 2026-12-25「動手」）。
// 平常的卡片和全螢幕的大字單子同一個排法，只差大小（[scale] null＝卡片）。
import 'package:flutter/material.dart';

import '../data/pos.dart';
import '../theme.dart';
import 'common.dart';
import 'read_only.dart';
import 'package:yincheng_ops/zg_now.dart';

class PosBillCard extends StatelessWidget {
  const PosBillCard({
    super.key,
    required this.bill,
    required this.onCash,
    required this.onPay,
    required this.onSplit,
    required this.onOnly,
    this.onAdd,
    this.busy = false,
    this.scale,
    this.fill = false,
  });
  final PosBill bill;

  /// 一下就收好（剛好的現金）、開收款視窗（找零、行動支付…）、分開付、只收其中一張、同一桌再點
  final VoidCallback onCash, onPay, onSplit;
  final ValueChanged<PosOrder> onOnly;
  final VoidCallback? onAdd;
  final bool busy;
  final double? scale;

  /// 高度有上限：餐點太多在裡面捲
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final now = zgNow(), s = scale;
    double f(double card, double ticket) => s == null ? card : ticket * s;
    // 全部都做好了、錢還沒收：最容易漏收，標紅（跟單張的卡片一樣）
    final alert = bill.orders.every((o) => o.servedUnpaid);
    final color = alert ? AppColors.bad : AppColors.warn;
    final muted = TextStyle(color: AppColors.muted, fontSize: f(AppType.small, 15).clamp(14, 30).toDouble());
    final lines = [
      for (final o in bill.orders) ...[
        Padding(
          padding: EdgeInsets.only(top: f(6, 8), bottom: f(2, 4)),
          child: Row(children: [
            Expanded(child: Text('第 ${o.number} 號・${o.sourceText}・${posAgoText(o, now)}', style: muted)),
            Text(o.status == 'pending' ? '等你接單' : o.makeStatus == 'served' ? '已完成' : '製作中',
                style: muted.copyWith(color: o.status == 'pending' ? AppColors.warn : null)),
          ]),
        ),
        for (final l in o.lines)
          Padding(
            padding: EdgeInsets.symmetric(vertical: f(3, 3)),
            child: Text.rich(TextSpan(children: [
              TextSpan(text: '${l.qty} × ${l.name}', style: TextStyle(fontSize: f(AppType.body, 24), fontWeight: AppFont.label)),
              if (l.options.isNotEmpty || (l.note ?? '').isNotEmpty)
                TextSpan(
                    text: '　${[if (l.options.isNotEmpty) l.optionText, if ((l.note ?? '').isNotEmpty) l.note!].join('・')}',
                    style: TextStyle(fontSize: f(AppType.small, 19), color: AppColors.muted)),
            ])),
          ),
      ],
    ];
    final h = s == null ? null : (52 * s).clamp(52.0, 76.0).toDouble();
    // 按鈕的字型樣式會整個換掉主題的：要帶字型，不然網路字型還沒到時整顆是空白
    final style = s == null ? null : AppFont.base.copyWith(fontSize: (18 * s).clamp(17.0, 26.0).toDouble(), fontWeight: AppFont.heading);
    return Container(
      key: Key('pos-bill-${bill.title}'),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: alert ? AppColors.bad : AppColors.line, width: alert ? 2 : 1),
      ),
      padding: EdgeInsets.all(f(12, 16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: f(130, 170)),
            child: Text(bill.title,
                maxLines: bill.tableId == null ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: bill.tableId == null ? f(AppType.heading, 34) : f(32, 56), height: 1.05, fontWeight: AppFont.heading)),
          ),
          SizedBox(width: f(10, 12)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${bill.orders.length} 張單', style: TextStyle(fontSize: f(AppType.body, 20), fontWeight: AppFont.heading)),
              Text(posSatText(bill.orders.first.boardTime, now), style: muted),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(ntd(bill.due), key: Key('pos-bill-due-${bill.title}'), style: TextStyle(fontSize: f(AppType.heading, 28), height: 1.1, fontWeight: AppFont.heading)),
            Text(bill.taken > 0 ? '一共 ${ntd(bill.total)}，收了 ${ntd(bill.taken)}' : (alert ? '已完成、還沒收錢' : '還沒收錢'),
                style: muted.copyWith(color: color, fontWeight: AppFont.label)),
          ]),
        ]),
        SizedBox(height: f(4, 6)),
        if (fill) Flexible(child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: lines))) else ...lines,
        SizedBox(height: f(10, 14)),
        Row(children: [
          Expanded(
            flex: 2,
            child: ReadOnlyGate(
              label: '分開付',
              child: SizedBox(
                height: h,
                child: OutlinedButton(
                    key: Key('pos-bill-split-${bill.title}'),
                    style: s == null ? null : OutlinedButton.styleFrom(textStyle: style),
                    onPressed: busy ? null : onSplit,
                    child: FittedBox(fit: BoxFit.scaleDown, child: Text(bill.taken > 0 ? '繼續收' : '分開付'))),
              ),
            ),
          ),
          SizedBox(width: f(8, 10)),
          Expanded(
            flex: 3,
            child: ReadOnlyGate(
              label: '收現 ${ntd(bill.due)}',
              child: SizedBox(
                height: h,
                child: FilledButton(
                    key: Key('pos-bill-cash-${bill.title}'),
                    style: s == null ? null : FilledButton.styleFrom(textStyle: style),
                    onPressed: busy ? null : onCash,
                    child: FittedBox(fit: BoxFit.scaleDown, child: Text('收現 ${ntd(bill.due)}'))),
              ),
            ),
          ),
          PopupMenuButton<Object>(
            key: Key('pos-bill-more-${bill.title}'),
            tooltip: '更多',
            onSelected: (v) => switch (v) {
              'pay' => onPay(),
              'add' => onAdd?.call(),
              final PosOrder o => onOnly(o),
              _ => null,
            },
            itemBuilder: (c) => [
              const PopupMenuItem(value: 'pay', child: Text('收款（找零、其他付法）')),
              for (final o in bill.orders)
                if (o.due > 0) PopupMenuItem(value: o, child: Text('只收第 ${o.number} 號 ${ntd(o.due)}')),
              if (onAdd != null) const PopupMenuItem(value: 'add', child: Text('這桌再點')),
            ],
          ),
        ]),
      ]),
    );
  }
}
