import 'package:flutter/material.dart';

import '../theme.dart';
import 'common.dart';

/// 人數直接點（第 5 批 F-15：原本從 1 一下一下加，4 位要按三下）：1～8 一下就好，9 位以上點最後一格打數字
class PartyPicker extends StatelessWidget {
  const PartyPicker({super.key, required this.value, required this.onPick, this.max = 9999});

  /// null＝還沒選（現場客從空桌進來時，點了就直接入座）
  final int? value;
  final ValueChanged<int> onPick;
  final int max;

  static const _most = 8, _cols = 5;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: LayoutBuilder(builder: (context, box) {
          const gap = 8.0;
          final w = (box.maxWidth - gap * (_cols - 1)) / _cols;
          final more = value != null && value! > _most;
          return Wrap(spacing: gap, runSpacing: gap, children: [
            for (var i = 1; i <= _most && i <= max; i++)
              SizedBox(
                width: w,
                child: SelectChip(
                  key: Key('party-$i'),
                  large: true,
                  expand: true,
                  selected: value == i,
                  label: Text('$i', style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600, fontFeatures: tabular)),
                  onSelected: (_) => onPick(i),
                ),
              ),
            if (max > _most)
              SizedBox(
                width: w * 2 + gap - 0.01,
                child: SelectChip(
                  key: const Key('party-more'),
                  large: true,
                  expand: true,
                  selected: more,
                  label: Text(more ? '$value 位' : '9 位以上'),
                  onSelected: (_) async {
                    final v = await askPartySize(context, more ? value : null, max);
                    if (v != null) onPick(v);
                  },
                ),
              ),
          ]);
        }),
      );
}

/// 打數字：9 位以上的團、包場
Future<int?> askPartySize(BuildContext context, int? now, int max) {
  final c = TextEditingController(text: now == null ? '' : '$now');
  return showDialog<int>(
    context: context,
    builder: (ctx) {
      String? err;
      return StatefulBuilder(builder: (ctx, set) {
        void done() {
          final v = int.tryParse(c.text.trim());
          if (v == null || v < 1 || v > max) {
            set(() => err = '請填 1～$max');
            return;
          }
          Navigator.pop(ctx, v);
        }

        return AlertDialog(
          title: const Text('幾位'),
          content: TextField(
            key: const Key('party-input'),
            controller: c,
            autofocus: true,
            keyboardType: TextInputType.number,
            onSubmitted: (_) => done(),
            decoration: InputDecoration(suffixText: '位', errorText: err),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(key: const Key('party-ok'), onPressed: done, child: const Text('確定')),
          ],
        );
      });
    },
  );
}
