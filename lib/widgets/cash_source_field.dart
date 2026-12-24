import 'package:flutter/material.dart';

import '../data/cash_source.dart';
import '../theme.dart';
import 'common.dart';

/// 新增、修改現金進貨：這筆錢從哪裡來（第 6 批 C-24，ops 0366）。
/// [people]＝在職員工（id, 名字）；選「員工先墊」才問是誰。[isReturn]＝退貨，錢是反過來放回去
class CashSourceField extends StatelessWidget {
  const CashSourceField(
      {super.key, required this.value, required this.onChanged, this.people = const [], this.isReturn = false, this.error});
  final CashSource value;

  /// null＝不能改（已經還給員工了、正在存）
  final ValueChanged<CashSource>? onChanged;
  final List<({String id, String name})> people;
  final bool isReturn;
  final String? error;

  String get _hint => isReturn
      ? switch (value.from) {
          CashFrom.drawer => '打烊點現金時，應有現金會加上這筆。',
          CashFrom.petty => '放回零用金。',
          CashFrom.staff => '錢先放在這位員工那裡，還代墊時一起扣掉。',
          CashFrom.other => '不影響收銀機和零用金。',
        }
      : switch (value.from) {
          CashFrom.drawer => '打烊點現金時，應有現金會扣掉這筆，不會變成短收。',
          CashFrom.petty => '從店裡的零用金扣。放了多少錢進去，在「帳務」的零用金記。',
          CashFrom.staff => '會列在「帳務」的員工代墊，還他錢的時候到那裡記。',
          CashFrom.other => '老闆自己付的，不影響收銀機和零用金。',
        };

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45);
    // 離職的人不在名單上，但這筆本來就是他的：照樣看得到
    final list = [
      ...people,
      if (value.personId != null && !people.any((p) => p.id == value.personId)) (id: value.personId!, name: value.person ?? ''),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Column(key: const Key('cash-source'), crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(isReturn ? '退的錢放回哪裡' : '這筆錢從哪裡來', style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final f in CashFrom.values)
            SelectChip(
                key: Key('cash-${f.key}'),
                label: Text(f.label),
                selected: value.from == f,
                onSelected: onChanged == null ? null : (_) => onChanged!(f == value.from ? value : CashSource(f))),
        ]),
        if (value.from == CashFrom.staff) ...[
          const SizedBox(height: 12),
          Text(isReturn ? '錢在誰那裡' : '誰先付的', style: muted),
          const SizedBox(height: 8),
          if (list.isEmpty)
            Text('還沒有員工名單，請老闆到「右上角 ⋯ → 員工」加人。', style: muted)
          else
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final p in list)
                SelectChip(
                    key: Key('cash-person-${p.id}'),
                    label: Text(p.name),
                    selected: value.personId == p.id,
                    onSelected: onChanged == null
                        ? null
                        : (_) => onChanged!(CashSource(CashFrom.staff, personId: p.id, person: p.name))),
            ]),
        ],
        const SizedBox(height: 8),
        Text(
            error ??
                (value.repaidOn == null
                    ? _hint
                    : '${value.repaidOn!.month}/${value.repaidOn!.day} 已經還給${value.person}了。要改這一筆，先到「帳務」的員工代墊按「改回還沒還」。'),
            key: const Key('cash-hint'),
            style: error == null ? muted : muted.copyWith(color: AppColors.bad)),
      ]),
    );
  }
}
