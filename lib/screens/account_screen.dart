import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/install_app.dart';
import 'change_password_screen.dart';
import 'delete_account_screen.dart';
import 'home_shell.dart' show enterInviteCode;
import 'more_screen.dart' show pickThemeChoice;
import 'push_settings_screen.dart';

/// 掌櫃右上角 ⋯「我的帳號」（老闆 2026-12-15：⋯ 選單瘦身）：只跟這個人、這支手機有關的設定收在這一頁——
/// 外觀、加到手機桌面、手機通知、修改登入密碼、輸入邀請碼、刪除帳號。登出照舊在 ⋯ 最下面。
class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key, required this.membership});
  final Membership membership;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final email = state.repo.currentUserEmail;
    final kiosk = state.kiosk != null;
    Future<void> push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    Widget tile(String key, IconData icon, String title, String? sub, VoidCallback onTap, {bool danger = false}) =>
        ListTile(
          key: Key('account-$key'),
          leading: Icon(icon, color: danger ? AppColors.bad : null),
          title: Text(title, style: danger ? TextStyle(color: AppColors.bad) : null),
          subtitle: sub == null ? null : Text(sub, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          trailing: const Icon(Icons.chevron_right),
          minVerticalPadding: 12,
          onTap: onTap,
        );
    return Scaffold(
      appBar: AppBar(title: const Text('我的帳號')),
      body: ListView(padding: const EdgeInsets.fromLTRB(8, 8, 8, 32), children: [
        if (email != null && email.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Text('登入中：$email', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
        // 外觀（修改清單 #54）：記在這支手機上
        tile('theme', Icons.contrast, '外觀', '深色、淺色或跟著手機', () => pickThemeChoice(context)),
        // 加到手機桌面：已經從桌面打開、電腦上不出現
        if (installEntryShown(installWay()))
          tile('install', Icons.add_to_home_screen, '加到手機桌面', null, () => showInstallSheet(context)),
        // 手機通知（ops 0212；只在公版）：打卡平板的公用帳號不給
        if (AppConfig.selfSignup && !kiosk)
          tile('push', Icons.notifications_active_outlined, '手機通知',
              posStoreOf(context) ? '選要收哪些：班表、每日摘要、待匯款…' : '選要收哪些：班表、訂位、待匯款…', () => push(const PushSettingsScreen())),
        // 前台工作台（公版店裡的公用帳號）不放個人帳號的選項（ChatGPT 驗收 ZG-08）
        if (!kiosk) ...[
          tile('pwd', Icons.lock_outline, '修改登入密碼', null, () => push(const ChangePasswordScreen())),
          tile('code', Icons.key_outlined, '輸入邀請碼', '加入另一家店', () => enterInviteCode(context)),
          const Divider(height: 24),
          // 自己刪除帳號（ops 0190，#13）
          tile('delacct', Icons.person_remove_outlined, '刪除帳號', null,
              () => push(DeleteAccountScreen(membership: membership)), danger: true),
        ],
      ]),
    );
  }
}
