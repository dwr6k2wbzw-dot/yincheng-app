import 'ai_connect_screen.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/cloud_links.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../services/theme_pref.dart';
import '../theme.dart';
import '../widgets/install_app.dart';
import 'change_password_screen.dart';
import 'delete_account_screen.dart';
import 'export_center_screen.dart';
import 'help_screen.dart';
import 'home_shell.dart' show enterInviteCode;
import 'staff_screen.dart';
import 'cloud_links_screen.dart';
import 'plan_screen.dart';
import 'platform_admin_wishes_screen.dart';
import 'platform_wishes_screen.dart';
import 'push_settings_screen.dart';
import 'settings_screen.dart';
import 'start_todo.dart';
import 'store_ai_screen.dart';
import 'store_docs_screen.dart';
import 'store_info_screen.dart';
import 'store_line_screen.dart';

/// 公版右上角的「⋯」選單（老闆 2026-12-09：公版的版面跟兩家店一樣，原本下方的「更多」分頁收回這裡）。
/// 這家店（設定、員工、方案…）、進階功能（AI、LINE、文件庫、許願單）、幫助、帳號；這個身分不能用的不列。
class MoreMenuButton extends StatelessWidget {
  const MoreMenuButton({super.key, required this.membership});
  final Membership membership;

  // 公版：雲端服務問回來之後重畫一次（才知道要不要列「信箱與雲端」）
  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<bool?>(valueListenable: cloudAvailable, builder: (context, _, __) => _build(context));

  Widget _build(BuildContext context) {
    final state = AppScope.of(context);
    final m = membership;
    final owner = m.role == Role.owner;
    final mgr = m.isManager;
    final email = state.repo.currentUserEmail;
    if (AppConfig.selfSignup && owner) ensureCloudAvailable(state.repo.cloudProviders);
    Future<void> push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

    Future<void> logout() async {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('登出'),
          content: Text('確定要登出 ${email ?? ''}？'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('登出')),
          ],
        ),
      );
      // 這支手機的通知一起關掉，換人登入不會收到上一個人的（只在公版有通知）
      if (ok == true) await signOutWithCleanup(state.repo);
    }

    // 一組一組，中間畫一條線
    final groups = <List<_MoreItem>>[
      [
        if (mgr) _MoreItem('settings', Icons.settings_outlined, '設定', () => push(SettingsScreen(membership: m))),
        if (mgr) _MoreItem('members', Icons.group_outlined, '員工', () => push(StaffScreen(membership: m))),
        if (mgr) _MoreItem('store', Icons.storefront_outlined, '店家資料', () => push(StoreInfoScreen(membership: m))),
        if (owner) _MoreItem('plan', Icons.credit_card_outlined, '方案與付款', () => push(PlanScreen(membership: m))),
        // 待匯款在「帳務」分頁（跟兩家店一樣）
        // 信箱與雲端：公版只在有雲端服務開通時才列（ensureCloudAvailable）
        if (owner && (!AppConfig.selfSignup || cloudAvailable.value == true))
          _MoreItem('cloud', Icons.cloud_sync_outlined, '信箱與雲端', () => push(CloudLinksScreen(membership: m))),
        if (mgr) _MoreItem('export', Icons.download_outlined, '匯出資料', () => push(ExportCenterScreen(membership: m))),
      ],
      [
        // AI 助理只留標題列右上角那一個入口（老闆 2026-12-08）
        if (owner) _MoreItem('aiSettings', Icons.memory_outlined, 'AI 設定', () => push(StoreAiScreen(membership: m))),
        // 接到我的 AI（ops 0238，老闆 2026-12-10）：老闆、店長
        if (mgr) _MoreItem('aiConnect', Icons.hub_outlined, '接到我的 AI', () => push(AiConnectScreen(membership: m))),
        if (owner) _MoreItem('line', Icons.forum_outlined, 'LINE 官方帳號', () => push(StoreLineScreen(membership: m))),
        _MoreItem('docs', Icons.folder_copy_outlined, '文件庫', () => push(StoreDocsScreen(membership: m))),
        if (mgr) _MoreItem('wish', Icons.lightbulb_outline, '許願單', () => push(PlatformWishesScreen(membership: m))),
        if (state.platformAdmin)
          _MoreItem('padmin', Icons.inbox_outlined, '客戶許願（平台）', () => push(const PlatformAdminWishesScreen())),
      ],
      [
        if (owner)
          _MoreItem('todo', Icons.flag_outlined, '新手待辦', () async {
            await push(StartTodoScreen(membership: m));
            markOverviewDataChanged(); // 回來時總覽的卡片重讀進度
          }),
        _MoreItem('help', Icons.help_outline, '說明', () => push(HelpScreen(membership: m))),
      ],
      [
        // 外觀（修改清單 #54）：跟手機設定自動切，也能自己選；記在這支手機上
        _MoreItem('theme', Icons.contrast, '外觀', () => pickThemeChoice(context)),
        // 加到手機桌面（老闆 2026-12-08）：已經從桌面打開、電腦上不出現
        if (installEntryShown(installWay()))
          _MoreItem('install', Icons.add_to_home_screen, '加到手機桌面', () => showInstallSheet(context)),
        // 手機通知（修改清單 #56、ops 0212；只在公版）：打卡平板的公用帳號不給
        if (AppConfig.selfSignup && state.kiosk == null)
          _MoreItem('push', Icons.notifications_active_outlined, '手機通知', () => push(const PushSettingsScreen())),
        // 前台工作台（公版店裡的公用帳號）不放個人帳號的選項（ChatGPT 驗收 ZG-08）；兩家店的打卡平板照舊
        if (!(AppConfig.selfSignup && state.kiosk != null)) ...[
          _MoreItem('pwd', Icons.lock_outline, '修改登入密碼', () => push(const ChangePasswordScreen())),
          _MoreItem('code', Icons.key_outlined, '輸入邀請碼', () => enterInviteCode(context)),
        ],
        _MoreItem('logout', Icons.logout, '登出', logout),
        // 自己刪除帳號（ops 0190，#13）；打卡平板的公用帳號不給
        if (state.kiosk == null)
          _MoreItem('delacct', Icons.person_remove_outlined, '刪除帳號', () => push(DeleteAccountScreen(membership: m)),
              danger: true),
      ],
    ].where((g) => g.isNotEmpty).toList();
    final all = {for (final g in groups) for (final i in g) i.key: i};

    return PopupMenuButton<String>(
      key: const Key('more-menu'),
      tooltip: '更多',
      onSelected: (v) => all[v]?.open(),
      itemBuilder: (_) => [
        for (final (gi, g) in groups.indexed) ...[
          if (gi > 0) const PopupMenuDivider(),
          for (final i in g)
            PopupMenuItem<String>(
              key: Key('more-${i.key}'),
              value: i.key,
              child: ListTile(
                leading: Icon(i.icon, color: i.danger ? AppColors.bad : null),
                title: Text(i.title, style: i.danger ? TextStyle(color: AppColors.bad) : null),
              ),
            ),
        ],
      ],
    );
  }
}

/// 公版右上角 ⋯ 要不要列「信箱與雲端」：有任何一個雲端服務開通了才列（公版正式上線整理 2026-12-09：
/// 沒開通時整頁只有「準備中」按鈕，看起來像還沒做完）。null＝還沒問；問過一次就記著
final cloudAvailable = ValueNotifier<bool?>(null);
bool _cloudAsked = false;
Future<void> ensureCloudAvailable(Future<CloudProviders> Function() ask) async {
  if (_cloudAsked) return;
  _cloudAsked = true;
  final p = await ask();
  cloudAvailable.value = p.google || p.dropbox;
}

class _MoreItem {
  const _MoreItem(this.key, this.icon, this.title, this.open, {this.danger = false});
  final String key;
  final IconData icon;
  final String title;
  final FutureOr<void> Function() open;
  final bool danger;
}

/// 選外觀：跟手機設定、深色、淺色（選了馬上換）
Future<void> pickThemeChoice(BuildContext context) async {
  final v = await showDialog<ThemeChoice>(
    context: context,
    builder: (c) => SimpleDialog(
      title: const Text('外觀'),
      children: [
        for (final o in ThemeChoice.values)
          SimpleDialogOption(
            key: Key('theme-${o.name}'),
            onPressed: () => Navigator.pop(c, o),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            child: Row(children: [
              Icon(o == themeChoice.value ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                  color: o == themeChoice.value ? AppColors.primary : AppColors.muted, size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(themeChoiceLabel(o), style: const TextStyle(fontSize: AppType.body)),
                  if (o == ThemeChoice.system)
                    Text('手機設成深色就深色、淺色就淺色', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ]),
              ),
            ]),
          ),
      ],
    ),
  );
  if (v != null) await setThemeChoice(v);
}
