import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../services/theme_pref.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/install_app.dart';
import 'change_password_screen.dart';
import 'delete_account_screen.dart';
import 'export_center_screen.dart';
import 'help_screen.dart';
import 'home_shell.dart' show enterInviteCode;
import 'staff_screen.dart';
import 'payables_screen.dart';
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

/// 公版下方的「更多」分頁（修改清單 #31，老闆 2026-12-06：只改公版）：原本右上角「⋯」選單的東西都在這裡。
/// 這家店（設定、成員、方案…）、進階功能（AI、LINE、文件庫、許願單：寫清楚誰能用、會不會另外付費）、幫助、帳號。
class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key, required this.membership});
  final Membership membership;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final m = membership;
    final owner = m.role == Role.owner;
    final mgr = m.isManager;
    Future<void> push(Widget page) => Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));

    Widget card(List<Widget> tiles) => SectionCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: [
            for (final (i, t) in tiles.indexed) ...[
              if (i > 0) Divider(height: 1, indent: 56, color: AppColors.line),
              t,
            ],
          ]),
        );

    /// 進階功能：誰能用、費用寫在說明下面；這個身分不能用的照樣列出來（變淡、寫要什麼身分）
    Widget advanced(String key, IconData icon, String title, String desc,
            {required String who,
            required String fee,
            required bool allowed,
            required VoidCallback open}) =>
        SettingsTile(
          key: Key('more-$key'),
          icon: allowed ? icon : Icons.lock_outline,
          title: title,
          subtitle: desc,
          extra: ['誰能用：$who', '費用：$fee'],
          onTap: allowed ? open : null,
        );

    final store = [
      if (mgr)
        SettingsTile(
            key: const Key('more-settings'),
            icon: Icons.settings_outlined,
            title: '設定',
            subtitle: '訂位、班表、打卡、帳務的設定都在這一頁',
            onTap: () => push(SettingsScreen(membership: m))),
      if (mgr)
        SettingsTile(
            key: const Key('more-members'),
            icon: Icons.group_outlined,
            title: '員工',
            subtitle: '邀請同事、班表上的人、電話和薪資都在這一頁',
            onTap: () => push(StaffScreen(membership: m))),
      if (mgr)
        SettingsTile(
            key: const Key('more-store'),
            icon: Icons.storefront_outlined,
            title: '店家資料',
            subtitle: '店名、地址、電話、訂位網址',
            onTap: () => push(StoreInfoScreen(membership: m))),
      if (owner)
        SettingsTile(
            key: const Key('more-plan'),
            icon: Icons.credit_card_outlined,
            title: '方案與付款',
            subtitle: '試用、月費、新增分店、刪除店家',
            onTap: () => push(PlanScreen(membership: m))),
      // 整月待匯款（ops 0224，老闆 2026-12-08）：只有老闆
      if (owner)
        SettingsTile(
            key: const Key('more-payables'),
            icon: Icons.payments_outlined,
            title: '待匯款',
            subtitle: '薪資、廠商貨款校對完自動列進來，租金和其他手動加；匯好一筆勾一筆',
            onTap: () => push(PayablesScreen(membership: m))),
      // 信箱與雲端（ops 0225）：只有老闆
      if (owner)
        SettingsTile(
            key: const Key('more-cloud'),
            icon: Icons.cloud_sync_outlined,
            title: '信箱與雲端',
            subtitle: '連結 Gmail、Google 雲端硬碟、Dropbox，每天自動備份 Excel',
            onTap: () => push(CloudLinksScreen(membership: m))),
      if (mgr)
        SettingsTile(
            key: const Key('more-export'),
            icon: Icons.download_outlined,
            title: '匯出資料',
            subtitle: '營收、進貨、庫存、訂位、班表、員工名冊下載成 Excel',
            onTap: () => push(ExportCenterScreen(membership: m))),
    ];

    final adv = [
      // AI 助理只留標題列右上角那一個入口（老闆 2026-12-08）
      advanced('aiSettings', Icons.memory_outlined, 'AI 設定',
          '改接自己的 Claude、ChatGPT 或 Gemini',
          who: '老闆',
          fee: '接自己的 AI，費用直接付給那家公司',
          allowed: owner,
          open: () => push(StoreAiScreen(membership: m))),
      advanced(
          'line', Icons.forum_outlined, 'LINE 官方帳號', '把重要交接、通知發到店裡的 LINE 工作群組',
          who: '老闆',
          fee: 'LINE 的免費方案每個月能發的訊息有限，發到群組照群組人數算；不夠用要升級 LINE 的付費方案（付給 LINE）',
          allowed: owner,
          open: () => push(StoreLineScreen(membership: m))),
      advanced(
          'docs', Icons.folder_copy_outlined, '文件庫', '合約、報價單、保固、證照放這裡，到期前提醒',
          who: '每個人看得到自己能看的文件；老闆、店長上傳',
          fee: '不另外收費；AI 讀重點、問答算在每月 600 次裡',
          allowed: true,
          open: () => push(StoreDocsScreen(membership: m))),
      advanced(
          'wish', Icons.lightbulb_outline, '許願單', '想要的功能寫給我們，做不做、什麼時候做會回覆你',
          who: '老闆、店長',
          fee: '不收費；每家店每月 20 則',
          allowed: mgr,
          open: () => push(PlatformWishesScreen(membership: m))),
      if (state.platformAdmin)
        SettingsTile(
            key: const Key('more-padmin'),
            icon: Icons.inbox_outlined,
            title: '客戶許願（平台）',
            subtitle: '回覆所有店家的許願',
            onTap: () => push(const PlatformAdminWishesScreen())),
    ];

    final help = [
      if (owner)
        SettingsTile(
            key: const Key('more-todo'),
            icon: Icons.flag_outlined,
            title: '新手待辦',
            subtitle: '開店設定、打卡、第一筆營收，一件一件帶你做',
            onTap: () async {
              await push(StartTodoScreen(membership: m));
              markOverviewDataChanged(); // 回來時總覽的卡片重讀進度
            }),
      SettingsTile(
          key: const Key('more-help'),
          icon: Icons.help_outline,
          title: '說明',
          subtitle: '排班、打卡、薪資、盤點、損益怎麼用；常見問題',
          onTap: () => push(HelpScreen(membership: m))),
    ];

    final email = state.repo.currentUserEmail;
    final account = [
      // 外觀（修改清單 #54，老闆 2026-12-07：跟手機設定自動切，也能自己選；記在這支手機上）
      ValueListenableBuilder<ThemeChoice>(
        valueListenable: themeChoice,
        builder: (context, c, _) => SettingsTile(
            key: const Key('more-theme'),
            icon: Icons.contrast,
            title: '外觀',
            subtitle: '${themeChoiceLabel(c)}・只改這台裝置',
            onTap: () => pickThemeChoice(context)),
      ),
      // 加到手機桌面（老闆 2026-12-08）：已經從桌面打開、電腦上不出現
      if (installEntryShown(installWay()))
        SettingsTile(
            key: const Key('more-install'),
            icon: Icons.add_to_home_screen,
            title: '加到手機桌面',
            subtitle: '像一般 App 一樣從桌面打開',
            onTap: () => showInstallSheet(context)),
      // 手機通知（修改清單 #56、ops 0212；只在公版）：班表公布、自己的班被別人改了；打卡平板的公用帳號不給
      if (AppConfig.selfSignup && state.kiosk == null)
        SettingsTile(
            key: const Key('more-push'),
            icon: Icons.notifications_active_outlined,
            title: '手機通知',
            subtitle: '班表公布、你的班被換了、今天要做',
            onTap: () => push(const PushSettingsScreen())),
      SettingsTile(
          key: const Key('more-pwd'),
          icon: Icons.lock_outline,
          title: '修改登入密碼',
          onTap: () => push(const ChangePasswordScreen())),
      SettingsTile(
          key: const Key('more-code'),
          icon: Icons.key_outlined,
          title: '輸入邀請碼',
          subtitle: '加入另一家店',
          onTap: () => enterInviteCode(context)),
      SettingsTile(
          key: const Key('more-logout'),
          icon: Icons.logout,
          title: '登出',
          subtitle: email,
          onTap: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: const Text('登出'),
                content: Text('確定要登出 ${email ?? ''}？'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('登出')),
                ],
              ),
            );
            if (ok == true) {
              // 這支手機的通知一起關掉，換人登入不會收到上一個人的（只在公版有通知）
              await signOutWithCleanup(state.repo);
            }
          }),
      // 自己刪除帳號（ops 0190，#13）；打卡平板的公用帳號不給
      if (state.kiosk == null)
        SettingsTile(
            key: const Key('more-delacct'),
            icon: Icons.person_remove_outlined,
            title: '刪除帳號',
            danger: true,
            onTap: () => push(DeleteAccountScreen(membership: m))),
    ];

    return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          if (store.isNotEmpty) ...[
            const SettingsGroupTitle('這家店'),
            card(store)
          ],
          const SettingsGroupTitle('進階功能', note: '用得到再開。下面寫了誰能用、會不會另外付費。'),
          card(adv),
          const SettingsGroupTitle('幫助'),
          card(help),
          const SettingsGroupTitle('帳號'),
          card(account),
        ]);
  }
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
