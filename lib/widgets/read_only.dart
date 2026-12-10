import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/subscription.dart';
import 'common.dart';

/// 公版試用結束、停用、申請刪除、分店關閉的時候這家店「只能看」（ChatGPT 驗收 ZG-02，2026-12-11）。
/// 兩家店、資料庫還沒更新的時候一律 false
bool storeReadOnly(BuildContext context) => AppScope.of(context).sub.readOnly;

/// 跳出「只能看」的提示（老闆的提示條上有「方案與付款」）
void showReadOnlyNotice(BuildContext context) =>
    showMessage(context, readOnlyNotice(AppScope.of(context).sub), error: true);

/// 寫入的按鈕、開關：只能看的時候照樣看得到，但變灰、讀螢幕軟體念「只能看」，點了說原因，不會打開表單。
/// 平常原樣顯示，什麼都不加
class ReadOnlyGate extends StatelessWidget {
  const ReadOnlyGate({super.key, required this.child, this.label});
  final Widget child;

  /// 給讀螢幕軟體念的按鈕名字（例如「登記營收」）
  final String? label;

  static const _grey = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0, 0, 0, 1, 0,
  ]);

  @override
  Widget build(BuildContext context) {
    if (!storeReadOnly(context)) return child;
    return Semantics(
      container: true,
      button: true,
      enabled: false,
      label: label == null ? '只能看' : '$label（只能看）',
      onTap: () => showReadOnlyNotice(context),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showReadOnlyNotice(context),
        child: AbsorbPointer(
          child: Opacity(opacity: 0.45, child: ColorFiltered(colorFilter: _grey, child: child)),
        ),
      ),
    );
  }
}
