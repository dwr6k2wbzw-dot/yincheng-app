// 看單的「合計」（老闆 2026-12-22，早餐店、飲料店最佳化）：所有在做的單合起來，同一樣一共要做幾份。
// 煎台一次煎 6 份蛋餅、飲料一次搖 4 杯珍奶，不用自己從一張一張單子加。做好了按「都好了」，每張單上那一樣一起打勾。
import 'package:flutter/material.dart';

import '../data/pos_kitchen.dart';
import '../theme.dart';

class PosTotalsView extends StatelessWidget {
  const PosTotalsView({super.key, required this.items, required this.later, this.onDone, this.big = true});
  final List<PosTodo> items;

  /// 30 分鐘之後才要拿的預訂還有幾份（先不算在上面）
  final int later;
  final void Function(PosTodo t)? onDone;

  /// 平板的全螢幕：字放大
  final bool big;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.check_circle_outline, size: 48, color: AppColors.muted),
            const SizedBox(height: 12),
            const Text('沒有要做的', style: TextStyle(fontSize: AppType.display, fontWeight: AppFont.heading)),
            if (later > 0) ...[
              const SizedBox(height: 6),
              Text('還有 $later 份是之後才要拿的預訂', style: TextStyle(color: AppColors.muted)),
            ],
          ]),
        ),
      );
    }
    return LayoutBuilder(builder: (c, box) {
      final cols = (box.maxWidth / (big ? 400 : 340)).floor().clamp(1, 4);
      final w = (box.maxWidth - 24 - 12.0 * (cols - 1)) / cols;
      return SingleChildScrollView(
        key: const Key('pos-totals'),
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 12, runSpacing: 12, children: [
            for (final t in items) SizedBox(width: w, child: _card(t, big && w >= 340 ? 1.2 : 1)),
          ]),
          if (later > 0)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text('另外 $later 份是 30 分鐘之後才要拿的預訂，先不算在上面', style: TextStyle(color: AppColors.muted)),
            ),
        ]),
      );
    });
  }

  Widget _card(PosTodo t, double s) => Container(
        key: Key('pos-total-${t.name}'),
        padding: EdgeInsets.fromLTRB(16 * s, 12 * s, 10 * s, 12 * s),
        decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: AppColors.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            ConstrainedBox(
              constraints: BoxConstraints(minWidth: 44 * s),
              child: Text('${t.qty}',
                  style: TextStyle(fontSize: 40 * s, height: 1.1, fontWeight: AppFont.heading, color: AppColors.primary)),
            ),
            SizedBox(width: 8 * s),
            Expanded(child: Text(t.name, style: TextStyle(fontSize: 24 * s, height: 1.25, fontWeight: AppFont.heading))),
            if (onDone != null)
              OutlinedButton(key: Key('pos-total-done-${t.name}'), onPressed: () => onDone!(t), child: const Text('都好了')),
          ]),
          if (!t.plain)
            for (final d in t.details)
              Padding(
                padding: EdgeInsets.only(top: 6 * s, left: 2),
                child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                  SizedBox(
                      width: 42 * s,
                      child: Text('${d.qty}', style: TextStyle(fontSize: 20 * s, fontWeight: AppFont.heading))),
                  SizedBox(width: 8 * s),
                  Expanded(
                    child: Text(d.text.isEmpty ? '一般' : d.text,
                        style: TextStyle(
                            fontSize: 18 * s,
                            height: 1.3,
                            color: d.text.isEmpty ? AppColors.muted : AppColors.warn,
                            fontWeight: AppFont.heading)),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text('${d.orders.join('、')} 號', style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
                  ),
                ]),
              ),
        ]),
      );
}
