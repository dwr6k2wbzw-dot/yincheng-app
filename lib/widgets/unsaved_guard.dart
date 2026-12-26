import 'package:flutter/material.dart';

import '../config.dart';
import '../theme.dart';

/// 改了還沒儲存就按返回：先問「還沒儲存，要離開嗎？」（掌櫃功能測試 #20，老闆 2026-12-08，兩家店也是）。
/// [dirty] 在按返回的那一刻才算（不用每打一個字就重畫）；沒改過就直接離開。存檔後用 Navigator.pop 離開不會問。
class UnsavedGuard extends StatelessWidget {
  const UnsavedGuard({super.key, required this.dirty, required this.child, this.busy = false, this.ask});
  final bool Function() dirty;
  final Widget child;

  /// 問的那一句要換的話（標題、內容）；按返回的那一刻才算
  final (String, String) Function()? ask;

  /// 存檔中：不能離開（不問）
  final bool busy;

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop || busy) return;
          if (dirty() && !await confirmDiscard(context, ask?.call())) return;
          if (context.mounted) Navigator.of(context).pop();
        },
        child: child,
      );
}

Future<bool> confirmDiscard(BuildContext context, [(String, String)? ask]) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(ask?.$1 ?? '還沒儲存，要離開嗎？'),
        content: Text(ask?.$2 ?? '離開的話，剛剛改的不會留下來。'),
        // 公版：主按鈕是不會丟資料的那一個（原本金色的是「不存，離開」，容易順手按到；驗收 2026-12-22）；兩家店照舊
        actions: AppConfig.selfSignup
            ? [
                TextButton(
                    key: const Key('unsaved-leave'),
                    style: TextButton.styleFrom(foregroundColor: AppColors.bad),
                    onPressed: () => Navigator.pop(c, true),
                    child: const Text('不存，離開')),
                FilledButton(key: const Key('unsaved-stay'), onPressed: () => Navigator.pop(c, false), child: const Text('留下來')),
              ]
            : [
                TextButton(key: const Key('unsaved-stay'), onPressed: () => Navigator.pop(c, false), child: const Text('留下來')),
                FilledButton(key: const Key('unsaved-leave'), onPressed: () => Navigator.pop(c, true), child: const Text('不存，離開')),
              ],
      ),
    ) ??
    false;
