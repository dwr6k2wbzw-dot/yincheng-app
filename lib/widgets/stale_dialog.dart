import 'package:flutter/material.dart';

import '../data/repository.dart';

/// 打開之後被別人改過、這次沒有存（[StaleWrite]，GPT 第 5 批「多人同時操作」）：
/// 說明沒存的原因，按「看最新的」回 true（呼叫的地方重讀、或關掉這頁讓清單重讀）。
Future<bool> showStaleDialog(BuildContext context, StaleWrite s, {String reloadLabel = '看最新的'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      key: const Key('stale-write'),
      title: const Text('剛剛有人改過'),
      content: Text('${s.message}。\n\n按「$reloadLabel」會換成現在存的內容，你剛剛改的要再改一次。'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('先不要')),
        FilledButton(key: const Key('stale-write-reload'), onPressed: () => Navigator.pop(d, true), child: Text(reloadLabel)),
      ],
    ),
  );
  return r == true;
}
