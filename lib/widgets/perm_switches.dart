import 'package:flutter/material.dart';

import '../data/member_perms.dart';
import '../theme.dart';
import 'common.dart';

/// 一個人的權限開關（ops 0275，老闆 2026-12-16「操作及解讀容易跟方便」）：
/// 分三組（每天的工作／排班與員工／錢），每個開關下面一句話講「現在這樣他能做什麼」；
/// 跟身分預設不一樣的那幾個標「已調整」，一眼看出動過哪裡。
/// [onChanged] 是 null＝只能看（店長、老闆自己、停權的人）。
class PermSwitchList extends StatelessWidget {
  const PermSwitchList({
    super.key,
    required this.values,
    required this.adjusted,
    this.onChanged,
    this.busyKey,
    this.adjustedText = '已調整',
  });

  /// 11 塊現在開著還是關著
  final Map<String, bool> values;

  /// 跟預設不一樣的那幾塊
  final Set<String> adjusted;
  final void Function(String key, bool on)? onChanged;

  /// 正在存的那一塊（轉圈、先不能再按）
  final String? busyKey;
  final String adjustedText;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final g in permGroups) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
            child:
                Text(g, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: AppFont.label)),
          ),
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            // ListTile 的水波紋畫在最近的 Material 上，卡片有底色會蓋掉
            child: Material(
              type: MaterialType.transparency,
              child: Column(children: [
                for (final (i, a) in permAreas.where((a) => a.group == g).indexed) ...[
                  if (i > 0) Divider(height: 1, indent: 16, endIndent: 16, color: AppColors.line),
                  _tile(a),
                ],
              ]),
            ),
          ),
        ],
      ]);

  Widget _tile(PermArea a) {
    final on = values[a.key] ?? false;
    final changed = adjusted.contains(a.key);
    final busy = busyKey == a.key;
    return MergeSemantics(
      child: SwitchListTile(
        key: Key('perm-switch-${a.key}'),
        contentPadding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
        value: on,
        onChanged: onChanged == null || busyKey != null ? null : (v) => onChanged!(a.key, v),
        title: Row(children: [
          Flexible(child: Text(a.title, style: const TextStyle(fontSize: AppType.body, fontWeight: AppFont.label))),
          if (changed) ...[
            const SizedBox(width: 8),
            Container(
              key: Key('perm-adjusted-${a.key}'),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: AppColors.warn.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(AppRadius.xs),
              ),
              child: Text(adjustedText, style: TextStyle(color: AppColors.warn, fontSize: AppType.caption)),
            ),
          ],
          if (busy) ...[
            const SizedBox(width: 8),
            const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          ],
        ]),
        subtitle: Text(on ? a.on : a.off,
            style: TextStyle(fontSize: AppType.small, color: on ? null : AppColors.muted, height: 1.4)),
      ),
    );
  }
}
