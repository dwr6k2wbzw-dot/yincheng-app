// 怎麼付：收 100／500／1000（算找零）、其他金額、行動支付、刷卡…。收款視窗、分開付一個一個收共用（ops 0375 從收款視窗搬出來）
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';

import '../data/pos.dart';
import 'common.dart';
import 'number_field.dart';

/// 怎麼收：付款方式、客人給了多少現金（null＝剛好、不是現金）
typedef PosPayPick = ({String method, int? given});

/// 收款按鈕上的字：「現金收訖 $90」「收 $100・找 $10」「行動支付已入帳 $90」
String posPayGoText(PosPayPick pick, int total) => switch (pick.method) {
      'cash' when pick.given != null => '收 ${ntd(pick.given!)}・找 ${ntd(pick.given! - total)}',
      'cash' => '現金收訖 ${ntd(total)}',
      'mobile' => '行動支付已入帳 ${ntd(total)}',
      'card' => '刷卡已入帳 ${ntd(total)}',
      'delivery' => '外送平台 ${ntd(total)}',
      _ => '其他方式已收 ${ntd(total)}',
    };

/// 客人給了多少現金（打數字）：比應收少不收，回 null＝不改
Future<int?> askGivenAmount(BuildContext context, int total) async {
  final ctl = TextEditingController();
  String? err;
  final v = await showDialog<int>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      void ok() {
        final n = int.tryParse(ctl.text.trim());
        if (n == null || n < total) {
          set(() => err = '要至少 ${ntd(total)}');
          return;
        }
        Navigator.pop(c, n);
      }

      final n = int.tryParse(ctl.text.trim());
      return AlertDialog(
        title: Text('客人給了多少？（應收 ${ntd(total)}）'),
        content: NumberField(
          key: const Key('pos-given-input'),
          controller: ctl,
          autofocus: true,
          grouping: false,
          decoration: InputDecoration(
              prefixText: '\$',
              errorText: err,
              helperText: n != null && n >= total ? '找 ${ntd(n - total)}' : ' '),
          onChanged: (_) => set(() => err = null),
          onSubmitted: (_) => ok(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(key: const Key('pos-given-ok'), onPressed: ok, child: const Text('好')),
        ],
      );
    }),
  );
  return v;
}

class PosPayChoice extends StatelessWidget {
  const PosPayChoice(
      {super.key, required this.total, required this.methods, required this.pick, required this.onPick, this.onSplit, this.scroll = false});
  final int total;
  final List<String> methods;
  final PosPayPick pick;

  /// null＝現在不能選（還沒勾、正在收）
  final ValueChanged<PosPayPick>? onPick;

  /// 有給的話最後面多一顆「分開付」
  final VoidCallback? onSplit;

  /// 排成一排左右滑，不往上長
  final bool scroll;

  @override
  Widget build(BuildContext context) {
    final notes = cashNotes(total), on = onPick;
    final other = pick.method == 'cash' && pick.given != null && !notes.contains(pick.given);
    // 打實收金額（GPT 第四輪 P2-7）
    final otherChip = SelectChip(
      key: const Key('pos-cash-other'),
      large: true,
      label: Text(other ? '收 ${pick.given}' : '其他金額'),
      selected: other,
      onSelected: on == null
          ? null
          : (_) async {
              final v = await askGivenAmount(context, total);
              if (v != null) on((method: 'cash', given: v));
            },
    );
    final chips = [
      for (final v in notes)
        SelectChip(
          key: Key('pos-cash-$v'),
          large: true,
          label: Text('收 $v'),
          selected: pick.method == 'cash' && pick.given == v,
          onSelected: on == null ? null : (_) => on(pick.given == v ? (method: 'cash', given: null) : (method: 'cash', given: v)),
        ),
      if (!scroll) otherChip,
      for (final m in methods)
        if (m != 'cash')
          SelectChip(
            key: Key('pos-pay-$m'),
            large: true,
            label: Text(posPayText(m)),
            selected: pick.method == m,
            onSelected: on == null ? null : (_) => on(pick.method == m ? (method: 'cash', given: null) : (method: m, given: null)),
          ),
      if (scroll) otherChip, // 只有一排：行動支付先露出來，跟櫃檯那一排同一個順序
      if (onSplit case final f?)
        SelectChip(key: const Key('pos-pay-split'), large: true, label: const Text('分開付'), selected: false, onSelected: (_) => f()),
    ];
    if (!scroll) return Wrap(spacing: 8, runSpacing: 8, children: chips);
    return SizedBox(
      height: 44,
      child: ScrollConfiguration(
        // 電腦用滑鼠也拖得動
        behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [for (final c in chips) Padding(padding: const EdgeInsets.only(right: 6), child: c)]),
        ),
      ),
    );
  }
}
