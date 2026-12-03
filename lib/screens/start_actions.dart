import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/start_actions.dart';
import '../theme.dart';
import 'attendance_setup_screen.dart';

export '../data/start_actions.dart';

/// 點了：分頁的事回到主畫面再切過去；打卡開「打卡開始使用」。[closeFirst]＝打卡那件先關掉目前這一頁（開店設定的完成頁）
Future<void> openStartAction(BuildContext context, Membership m, StartAction a,
    {bool closeFirst = false}) async {
  final state = AppScope.of(context);
  final nav = Navigator.of(context);
  if (a.tab != null) {
    // 開店設定可能是從店家資料、訂位頁打開的：一路關回主畫面，分頁才不會換在別的畫面後面（Codex 審查）
    nav.popUntil((r) => r.isFirst);
    state.actionRequest.value = a.open; // 登記營收、記進貨：切過去直接打開表單（第四批驗收 2026-12-03）
    state.tabRequest.value = a.tab;
    return;
  }
  final route = MaterialPageRoute<void>(
      builder: (_) => AttendanceSetupScreen(membership: m));
  if (closeFirst) {
    await nav.pushReplacement(route);
  } else {
    await nav.push(route);
  }
}

/// 一件事一列：圖示、名稱、一句話說明，整列都能點（高度至少 56）
class StartActionTile extends StatelessWidget {
  const StartActionTile({super.key, required this.action, required this.onTap});
  final StartAction action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Icon(action.icon, color: AppColors.primary, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(action.title,
                            style: const TextStyle(
                                fontSize: AppType.body,
                                fontWeight: AppFont.heading)),
                        const SizedBox(height: 2),
                        Text(action.desc,
                            style: TextStyle(
                                color: AppColors.muted,
                                fontSize: AppType.small,
                                height: 1.4)),
                      ]),
                ),
                Icon(Icons.chevron_right, color: AppColors.muted),
              ]),
            ),
          ),
        ),
      );
}
