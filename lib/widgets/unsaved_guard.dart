import 'package:flutter/material.dart';

/// 改了還沒儲存就按返回：先問「還沒儲存，要離開嗎？」（掌櫃功能測試 #20，老闆 2026-12-08，兩家店也是）。
/// [dirty] 在按返回的那一刻才算（不用每打一個字就重畫）；沒改過就直接離開。存檔後用 Navigator.pop 離開不會問。
class UnsavedGuard extends StatelessWidget {
  const UnsavedGuard({super.key, required this.dirty, required this.child, this.busy = false});
  final bool Function() dirty;
  final Widget child;

  /// 存檔中：不能離開（不問）
  final bool busy;

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop || busy) return;
          if (dirty() && !await confirmDiscard(context)) return;
          if (context.mounted) Navigator.of(context).pop();
        },
        child: child,
      );
}

Future<bool> confirmDiscard(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('還沒儲存，要離開嗎？'),
        content: const Text('離開的話，剛剛改的不會留下來。'),
        actions: [
          TextButton(key: const Key('unsaved-stay'), onPressed: () => Navigator.pop(c, false), child: const Text('留下來')),
          FilledButton(key: const Key('unsaved-leave'), onPressed: () => Navigator.pop(c, true), child: const Text('不存，離開')),
        ],
      ),
    ) ??
    false;
