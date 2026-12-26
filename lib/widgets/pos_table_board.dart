// 桌況（ops 0375，老闆 2026-12-25「動手」）：每桌一格，一眼看得到空桌、等接單、在做、好了還沒收、用餐中，和坐了多久。
// 客人掃碼送單，那一格整格變色；點空桌直接幫那桌點餐，點有人的桌子看單子、加點、收錢。
import 'package:flutter/material.dart';

import '../data/pos.dart';
import '../theme.dart';
import 'common.dart';

/// 桌名開頭一樣的排在一起（A1、A2…一區，B1、B2…下一區）；分不出來就全部一區
List<List<PosTableNow>> posTableAreas(List<PosTableNow> tables) {
  String head(PosTableNow t) => RegExp(r'^[^0-9]*').stringMatch(t.table.name.trim()) ?? '';
  final out = <String, List<PosTableNow>>{};
  for (final t in tables) {
    (out[head(t)] ??= []).add(t);
  }
  return out.length > 1 && out.values.every((l) => l.length > 1) ? out.values.toList() : [tables];
}

/// 「空 4 桌・還沒收 $250」
String posTableSummary(List<PosTableNow> tables) {
  final free = tables.where((t) => t.state == PosTableState.empty).length;
  final due = tables.fold<int>(0, (s, t) => s + t.due);
  return ['空 $free 桌', if (due > 0) '還沒收 ${ntd(due)}'].join('・');
}

class PosTableBoard extends StatelessWidget {
  const PosTableBoard({super.key, required this.tables, required this.now, required this.onTap, this.big = false});
  final List<PosTableNow> tables;
  final DateTime now;
  final ValueChanged<PosTableNow> onTap;

  /// 全螢幕（平板）：格子和字大一號
  final bool big;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (c, box) {
        final gap = big ? 12.0 : 8.0, narrowest = big ? 168.0 : 108.0;
        final cols = ((box.maxWidth - gap) / (narrowest + gap)).floor().clamp(2, 8).toInt();
        // 手機一排只有三格：不分區，一路排下去，少捲一點
        final areas = cols < 4 ? [tables] : posTableAreas(tables);
        // 桌子不多的店：格子放大把螢幕用滿，站遠一點也看得到
        final row = areas.fold<int>(1, (m, a) => a.length > m ? a.length : m).clamp(1, cols).toInt();
        final most = big ? 240.0 : 180.0, fit = ((box.maxWidth - gap * (row + 1)) / row).floorToDouble();
        final w = cols < 4 ? ((box.maxWidth - gap * (cols + 1)) / cols).floorToDouble() : (fit < most ? fit : most);
        return ListView(
          key: const Key('pos-tables'),
          padding: EdgeInsets.fromLTRB(gap, 8, gap, 24),
          children: [
            for (final (i, area) in areas.indexed) ...[
              if (i > 0) SizedBox(height: gap * 2),
              Wrap(spacing: gap, runSpacing: gap, children: [
                for (final t in area) SizedBox(width: w, height: big ? 132 : 96, child: _tile(t)),
              ]),
            ],
          ],
        );
      });

  Widget _tile(PosTableNow t) {
    final s = t.state;
    final alarm = s == PosTableState.pending; // 要馬上處理的：整格變色
    final (Color line, Color label) = switch (s) {
      PosTableState.empty => (AppColors.line, AppColors.muted),
      PosTableState.pending => (AppColors.warn, AppColors.bg),
      PosTableState.making => (AppColors.primary.withValues(alpha: 0.55), AppColors.primary),
      PosTableState.toPay => (AppColors.bad, AppColors.bad),
      PosTableState.eating => (AppColors.line, AppColors.good),
    };
    final ink = alarm ? AppColors.bg : (s == PosTableState.empty ? AppColors.muted : AppColors.text);
    final sat = t.since == null ? null : posSatText(t.since!, now);
    final more = [if (sat != null) sat, if (t.orders.length > 1) '${t.orders.length} 張'].join('・');
    return Semantics(
      button: true,
      label: [t.table.name, s.label, if (t.due > 0) '還沒收 ${ntd(t.due)}', if (more.isNotEmpty) more].join('，'),
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.curve,
        decoration: BoxDecoration(
          color: alarm
              ? AppColors.warn
              : s == PosTableState.toPay
                  ? Color.alphaBlend(AppColors.bad.withValues(alpha: 0.12), AppColors.card)
                  : s == PosTableState.empty
                      ? Colors.transparent
                      : AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: line, width: s == PosTableState.toPay ? 2 : 1),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: Key('pos-table-tile-${t.table.name}'),
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: () => onTap(t),
            child: Padding(
              padding: EdgeInsets.fromLTRB(big ? 14 : 10, big ? 12 : 8, big ? 14 : 10, big ? 12 : 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                  Expanded(
                    child: Text(t.table.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: big ? 32 : 22, height: 1.1, fontWeight: AppFont.heading, color: ink)),
                  ),
                  if (t.due > 0)
                    Text(ntd(t.due), style: TextStyle(fontSize: big ? AppType.heading : AppType.body, fontWeight: AppFont.heading, color: ink)),
                ]),
                const Spacer(),
                Text(s.label,
                    maxLines: 1,
                    style: TextStyle(fontSize: big ? AppType.title : AppType.small, height: 1.3, fontWeight: AppFont.heading, color: label)),
                if (more.isNotEmpty)
                  Text(more,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: big ? AppType.small : AppType.caption, height: 1.35, color: alarm ? AppColors.bg : AppColors.muted)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
