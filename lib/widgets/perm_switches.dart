import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../theme.dart';
import 'common.dart';

/// 一排權限開關（ops 0275，老闆 2026-12-16「操作及解讀容易跟方便」；一個人的、一個身分的預設都用這個）：
/// 分三組（每天的工作／排班與員工／錢），每個開關下面一句話講「現在這樣他能做什麼」；
/// 跟預設不一樣的那幾個標出來，一眼看出動過哪裡。
/// [onChanged] 是 null＝只能看（店長、老闆自己、停權的人）。
class PermSwitchList extends StatelessWidget {
  const PermSwitchList({
    super.key,
    required this.role,
    required this.state,
    this.adjusted = const {},
    this.onChanged,
    this.busyKey,
    this.adjustedText = '已調整',
  });

  /// 誰的開關：公版正職的營收、進貨是三選一；有的說明照身分多寫一句（店長的「訂位」，ops 0374）
  final Role role;

  /// 11 塊現在的樣子（null＝只看昨天和今天）
  final Perms state;

  /// 跟預設不一樣的那幾塊
  final Set<String> adjusted;
  /// 按了：true 開、false 關、null 只看昨天和今天
  final void Function(String key, bool? v)? onChanged;

  /// 正在存的那一塊（轉圈、先不能再按）
  final String? busyKey;
  final String adjustedText;

  @override
  Widget build(BuildContext context) {
    final pos = posStoreOf(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
                  _tile(context, a, pos),
                ],
              ]),
            ),
          ),
        ],
      ]);
  }

  Widget _tile(BuildContext context, PermArea a, bool pos) {
    final v = state[a.key], on = v == true;
    final recent = state.containsKey(a.key) && v == null; // 只看昨天和今天
    final changed = adjusted.contains(a.key);
    final busy = busyKey == a.key;
    final locked = onChanged == null || busyKey != null;
    final title = Row(children: [
          Flexible(child: Text(a.titleFor(pos: pos), style: const TextStyle(fontSize: AppType.body, fontWeight: AppFont.label))),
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
        ]);
    final text = Text(recent ? a.recent! : a.textFor(on, pos: pos, role: role),
        style: TextStyle(
            fontSize: AppType.small,
            color: on || recent ? Theme.of(context).colorScheme.onSurfaceVariant : AppColors.muted, // 跟其他開關的說明同一個顏色
            height: 1.4));
    if (!recent && !permHasRecent(role, a.key)) {
      return MergeSemantics(
        child: SwitchListTile(
          key: Key('perm-switch-${a.key}'),
          contentPadding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
          value: on,
          onChanged: locked ? null : (x) => onChanged!(a.key, x),
          title: title,
          subtitle: text,
        ),
      );
    }
    // 三種的直接三選一：原本關著的開關下面再分兩種，灰色的看不出他還看不看得到（GPT 驗收 RP26-10）
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, const SizedBox(height: 2), text])),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (x, k, t) in const [(true, 'all', '全部'), (null, 'recent', '只看昨天和今天'), (false, 'none', '完全不給看')])
            SelectChip(
              key: Key('perm-$k-${a.key}'),
              label: Text(t),
              selected: v == x,
              onSelected: locked ? null : (_) => v == x ? null : onChanged!(a.key, x),
            ),
        ]),
      ]),
    );
  }
}

/// 自訂成員的設定區塊：稱呼、快速範本、開關。狀態放在外面（RolePick）；這裡只負責畫、把按了什麼傳回去。
class CustomPermsEditor extends StatelessWidget {
  const CustomPermsEditor({
    super.key,
    required this.keyPrefix,
    required this.label,
    required this.state,
    required this.base,
    required this.preset,
    required this.onLabelChanged,
    required this.onToggle,
    required this.onPreset,
    required this.onReset,
    this.labelErr,
  });

  /// 測試用的 key 開頭（例如 invite、staff-add）
  final String keyPrefix;
  final TextEditingController label;

  /// 他 11 塊現在的樣子、這家店兼職的預設
  final Perms state, base;

  /// 點了哪個快速範本（畫面標示用）
  final String? preset;
  final String? labelErr;
  final VoidCallback onLabelChanged;
  final void Function(String key, bool? v) onToggle;
  final void Function(String name, Map<String, bool> perms) onPreset;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final diff = permDiff(state, base);
    return Container(
        key: Key('$keyPrefix-custom-section'),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.line),
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            key: Key('$keyPrefix-custom-label'),
            controller: label,
            maxLength: 12,
            onChanged: (_) => onLabelChanged(),
            decoration: InputDecoration(
                labelText: '稱呼（名單上顯示，例如：會計）', prefixIcon: const Icon(Icons.sell_outlined), errorText: labelErr),
          ),
          Text('先選一個範本，再改需要的項目。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (name, p) in customPresetsFor(pos: posStoreOf(context)))
              SelectChip(
                key: Key('$keyPrefix-preset-$name'),
                label: Text(name),
                selected: preset == name,
                onSelected: (_) => onPreset(name, p),
              ),
            SelectChip(
              key: Key('$keyPrefix-preset-reset'),
              label: const Text('跟兼職一樣'),
              selected: diff.isEmpty && preset == null,
              onSelected: (_) => onReset(),
            ),
          ]),
          PermSwitchList(
            role: Role.parttime,
            state: state,
            adjusted: diff.keys.toSet(),
            adjustedText: '跟兼職不同',
            onChanged: onToggle,
          ),
          const SizedBox(height: 12),
        ]),
      );
  }
}

/// 邀請店長、把人改成店長時的「看得到大家的薪水」：老闆當場決定，預設關
/// （測試報告 2026-12-23 A-05：原本一加入就看得到大家的薪水，邀請時完全沒寫）
class ManagerPayrollSwitch extends StatelessWidget {
  const ManagerPayrollSwitch({super.key, required this.keyPrefix, required this.value, required this.onChanged});
  final String keyPrefix;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile(
        key: Key('$keyPrefix-payroll'),
        contentPadding: EdgeInsets.zero,
        value: value,
        onChanged: onChanged,
        title: const Text('看得到大家的薪水'),
        subtitle: Text(value ? '他能看、能算別人的薪資；他自己的那一份看不到。' : '別人的薪資他看不到。之後點他的名字，在「權限」可以打開。',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      );
}
