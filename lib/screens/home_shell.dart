import 'package:flutter/material.dart';
import '../data/store_features.dart';

import '../app_state.dart';
import '../data/assistant.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/demo_notice.dart';
import '../widgets/lazy_indexed_stack.dart';
import '../data/repository.dart';
import '../config.dart';
import 'attendance_setup_screen.dart';
import 'platform_admin_wishes_screen.dart';
import 'platform_wishes_screen.dart';
import 'store_ai_screen.dart';
import 'cost_categories_screen.dart';
import 'store_line_screen.dart';
import 'store_docs_screen.dart';
import 'store_doc_ask_screen.dart';
import 'attendance_settings_screen.dart';
import 'change_password_screen.dart';
import 'create_store_screen.dart';
import 'dashboard_screen.dart';
import 'members_screen.dart';
import 'handover_screen.dart';
import 'notifications_screen.dart';
import 'pin_punch_screen.dart';
import 'purchases_screen.dart';
import 'revenue_screen.dart';
import 'stock_counts_screen.dart';
import 'schedule_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with SingleTickerProviderStateMixin {
  // 選到哪一頁記分頁名稱、不記位置：打卡頁（ops 0112）是背景讀到才插在最前面，原本選的頁不會跳成別頁
  String? _tabLabel;
  // 營收頁看的月份：頁面以店家 id 當 key，切換店家會重建，月份記在這裡才能停在原本的月份（老闆 2026-11-25）
  DateTime? _revenueMonth;
  // 切換分頁時整頁淡入（不重建頁面，各頁的捲動位置、輸入都保留）
  late final AnimationController _fade = AnimationController(vsync: this, duration: AppMotion.fast, value: 1);
  late final Animation<double> _fadeCurve = CurvedAnimation(parent: _fade, curve: AppMotion.curve);

  void _go(String label) {
    if (label == _tabLabel) return;
    setState(() => _tabLabel = label);
    _fade.forward(from: 0);
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 建立帳號時輸入的邀請碼自動使用後，顯示一次結果
    final state = AppScope.of(context);
    // 公版示範版：一進來就講明資料不會留下（老闆 2026-12-02）
    final cur = state.current;
    if (cur != null) maybeShowDemoWelcome(context, fresh: !state.repo.isSampleStore(cur.storeId));
    final msg = state.inviteResult;
    if (msg != null && !state.loading) {
      state.inviteResult = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showMessage(context, msg, error: msg.contains('無效') || msg.contains('錯誤'));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.loading && state.current == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (state.error != null) {
      return Scaffold(body: ErrorView(message: state.error!, onRetry: state.loadMemberships));
    }
    final m = state.current;
    if (m == null && AppConfig.selfSignup) {
      // 公版：還沒有任何店 → 自己建一家（ops 0119）
      return Scaffold(body: CreateStoreView(onEnterCode: () => enterInviteCode(context)));
    }
    if (m == null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.storefront_outlined, color: AppColors.muted, size: 48),
              const SizedBox(height: 12),
              const Text('這個帳號還沒有加入任何店家。\n請跟老闆要邀請碼，輸入後就能加入。', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => enterInviteCode(context),
                icon: const Icon(Icons.key_outlined),
                label: const Text('輸入邀請碼'),
              ),
              const SizedBox(height: 8),
              TextButton(onPressed: state.loadMemberships, child: const Text('重新整理')),
            ]),
          ),
        ),
        floatingActionButton: TextButton(onPressed: state.repo.signOut, child: const Text('登出')),
      );
    }
    // 以店家 id 當 key：切換店家時各分頁重新載入
    // 營收分頁只給老闆／店長（資料庫也只允許這兩種角色讀寫營收）
    // 打卡用帳號（ops 0112）：第一頁是密碼打卡，其他分頁照原本的權限
    final kiosk = state.kiosk;
    final tabs = <(Widget, NavigationDestination)>[
      if (kiosk != null && kiosk.storeId == m.storeId)
        (
          PinPunchScreen(key: ValueKey('pin-${m.storeId}'), kiosk: kiosk),
          const NavigationDestination(icon: Icon(Icons.dialpad), selectedIcon: Icon(Icons.dialpad), label: '打卡'),
        ),
      if (m.isPartTime) ...[
        (
          DashboardScreen(key: ValueKey('d-${m.storeId}'), membership: m),
          const NavigationDestination(icon: Icon(Icons.checklist_outlined), selectedIcon: Icon(Icons.checklist_outlined), label: '交接'),
        ),
        // 兼職也看得到、也能操作庫存（0067，老闆 2026-10-26）
        (
          StockCountsScreen(key: ValueKey('s-${m.storeId}'), membership: m),
          const NavigationDestination(
              icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2_outlined), label: '庫存'),
        ),
      ] else ...[
      (
        DashboardScreen(key: ValueKey('d-${m.storeId}'), membership: m),
        const NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_outlined), label: '總覽'),
      ),
      if (m.canSeeRevenue)
        (
          RevenueScreen(
              key: ValueKey('r-${m.storeId}'),
              membership: m,
              initialMonth: _revenueMonth,
              onMonthChanged: (month) => _revenueMonth = month),
          const NavigationDestination(
              icon: Icon(Icons.point_of_sale_outlined), selectedIcon: Icon(Icons.point_of_sale_outlined), label: '營收'),
        ),
      (
        PurchasesScreen(key: ValueKey('p-${m.storeId}'), membership: m),
        const NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long_outlined), label: '進貨'),
      ),
      // 庫存（老闆 2026-10-16：銷貨單分頁改回盤點、分頁名稱叫「庫存」；銷貨單照片已併到進貨）
      (
        StockCountsScreen(key: ValueKey('s-${m.storeId}'), membership: m),
        const NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2_outlined), label: '庫存'),
      ),
      ],
    ];
    final hasSchedule = StoreFeatures.of(m.storeName).schedule;
    if (hasSchedule) {
      tabs.add((
        ScheduleScreen(key: ValueKey('sc-${m.storeId}'), membership: m),
        const NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month_outlined), label: '班表'),
      ));
    }
    final labels = [for (final t in tabs) t.$2.label];
    final tab = labels.indexOf(_tabLabel ?? '').clamp(0, tabs.length - 1);
    // 這幾個分頁右下角有浮動按鈕（登記營收、新增進貨、開始盤點）：提示條往上抬，不蓋住按鈕
    // （公版試用報告 2026-12-02）。分頁自己有 Scaffold，但提示條一律畫在外面這一層，看不到裡面的按鈕，所以在這裡抬
    final theme = Theme.of(context);
    final fabTab = const {'營收', '進貨', '庫存'}.contains(labels[tab]);
    return Theme(
      data: fabTab
          ? theme.copyWith(
              snackBarTheme: theme.snackBarTheme.copyWith(insetPadding: const EdgeInsets.fromLTRB(15, 5, 15, 84)))
          : theme,
      child: Scaffold(
      appBar: AppBar(
        title: _StoreSwitcher(state: state),
        actions: [
          // AI 助理（ops 0180，老闆 2026-12-01：標題列右上角；老闆、店長）
          if (canUseAssistant(m))
            IconButton(
              key: ValueKey('ai-${m.storeId}'),
              tooltip: 'AI 助理',
              icon: const Icon(Icons.auto_awesome_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => StoreDocAskScreen(membership: m, assistant: true))),
            ),
          HandoverButton(key: ValueKey('ho-${m.storeId}'), membership: m),
          NotificationBell(
            key: ValueKey('bell-${m.storeId}'),
            membership: m,
            onOpenSchedule: hasSchedule ? () => _go('班表') : null,
          ),
          PopupMenuButton<String>(
            tooltip: '更多',
            onSelected: (v) async {
              if (v == 'docs') {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreDocsScreen(membership: m)));
                return;
              }
              if (v == 'members') {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => MembersScreen(membership: m)));
                return;
              }
              if (v == 'pwish') {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlatformWishesScreen(membership: m)));
                return;
              }
              if (v == 'padmin') {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PlatformAdminWishesScreen()));
                return;
              }
              if (v == 'ai') {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreAiScreen(membership: m)));
                return;
              }
              if (v == 'asetup') {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => AttendanceSetupScreen(membership: m)));
                return;
              }
              if (v == 'cats') {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => CostCategoriesScreen(membership: m)));
                return;
              }
              if (v == 'line') {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreLineScreen(membership: m)));
                return;
              }
              if (v == 'attset') {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => AttendanceSettingsScreen(membership: m)));
                return;
              }
              if (v == 'pwd') {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChangePasswordScreen()));
                return;
              }
              if (v == 'code') {
                enterInviteCode(context);
                return;
              }
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('登出'),
                  content: Text('確定要登出 ${state.repo.currentUserEmail ?? ''}？'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
                    FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('登出')),
                  ],
                ),
              );
              if (ok == true) await state.repo.signOut();
            },
            itemBuilder: (_) => [
              // 成員管理：老闆；0068 起店長也可以（邀請、看清單、取消自己發的邀請）
              if (m.role == Role.owner || m.role == Role.manager)
                const PopupMenuItem(value: 'members', child: ListTile(leading: Icon(Icons.group_outlined), title: Text('成員管理'))),
              // 資料庫（ops 0176，老闆 2026-11-30；12-01 排在成員管理後面）：兩家店、所有成員都有；看得到哪些文件照每份文件的設定
              const PopupMenuItem(value: 'docs', child: ListTile(leading: Icon(Icons.folder_copy_outlined), title: Text('資料庫'))),
              // 許願單（ops 0149）：公版那一份才有，老闆、店長把想要的功能送到平台待辦
              if (AppConfig.selfSignup && (m.role == Role.owner || m.role == Role.manager))
                const PopupMenuItem(value: 'pwish', child: ListTile(leading: Icon(Icons.lightbulb_outline), title: Text('許願單'))),
              // 客戶許願（平台）（ops 0159）：公版那一份、而且是平台管理者（後台加的）才有
              if (AppConfig.selfSignup && state.platformAdmin)
                const PopupMenuItem(value: 'padmin', child: ListTile(leading: Icon(Icons.inbox_outlined), title: Text('客戶許願（平台）'))),
              // AI 設定：老闆 2026-12-01 起兩家店也能接自己的 AI（AI 助理「預設店裡的 Claude，可改接自己的」）
              if (m.role == Role.owner)
                const PopupMenuItem(value: 'ai', child: ListTile(leading: Icon(Icons.memory_outlined), title: Text('AI 設定'))),
              // 進貨類別（ops 0165）：公版那一份才有，只有老闆；照日報表的店（隱城、小城外）不出現
              if (AppConfig.selfSignup && m.role == Role.owner && !StoreFeatures.of(m.storeName).excelSynced)
                const PopupMenuItem(value: 'cats', child: ListTile(leading: Icon(Icons.category_outlined), title: Text('進貨類別'))),
              if (AppConfig.selfSignup && m.role == Role.owner)
                const PopupMenuItem(value: 'line', child: ListTile(leading: Icon(Icons.forum_outlined), title: Text('LINE 官方帳號'))),
              // 打卡設定（ops 0163）：公版那一份才有，只有老闆；開打卡、寬限、起算日、補登上限、店長看薪資
              if (AppConfig.selfSignup && m.role == Role.owner)
                const PopupMenuItem(value: 'attset', child: ListTile(leading: Icon(Icons.fingerprint), title: Text('打卡設定'))),
              // 打卡開始使用（ops 0164）：公版那一份才有，老闆、店長一步一步把打卡設好
              if (AppConfig.selfSignup && (m.role == Role.owner || m.role == Role.manager))
                const PopupMenuItem(value: 'asetup', child: ListTile(leading: Icon(Icons.checklist_rtl), title: Text('打卡開始使用'))),
              // 修改自己的登入密碼（ops 0172）
              const PopupMenuItem(value: 'pwd', child: ListTile(leading: Icon(Icons.lock_outline), title: Text('修改登入密碼'))),
              const PopupMenuItem(value: 'code', child: ListTile(leading: Icon(Icons.key_outlined), title: Text('輸入邀請碼'))),
              const PopupMenuItem(value: 'logout', child: ListTile(leading: Icon(Icons.logout), title: Text('登出'))),
            ],
          ),
        ],
      ),
      body: FadeTransition(
        opacity: _fadeCurve,
        // 分頁第一次點到才建立、載入（原本一打開五個分頁同時載入；2026-11-30 健檢）
        child: LazyIndexedStack(index: tab, ids: labels, scope: m.storeId, children: [for (final t in tabs) t.$1]),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => _go(labels[i]),
        destinations: [for (final t in tabs) t.$2],
      ),
    ));
  }
}

/// 標題列的店家切換（PRD 畫面左上角「隱城 ▾」）
class _StoreSwitcher extends StatelessWidget {
  const _StoreSwitcher({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final m = state.current!;
    final logo = storeLogo(m.storeName);
    final multi = state.memberships.length > 1;
    final sample = state.repo.isSampleStore(m.storeId);
    const nameStyle = TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading);
    final tagStyle = TextStyle(fontSize: AppType.caption, color: AppColors.primary, fontWeight: AppFont.label);
    final title = LayoutBuilder(builder: (context, box) {
      // 店名優先（老闆 2026-12-02：手機上店名被擠成「小…」）：放不下時先拿掉身分、範例小標，
      // 還是放不下店名才顯示「…」（長店名不能蓋住右上角的按鈕，試用報告 2026-12-02）
      final base = DefaultTextStyle.of(context).style;
      final scaler = MediaQuery.textScalerOf(context);
      double textW(String s, TextStyle st) => (TextPainter(
              text: TextSpan(text: s, style: base.merge(st)),
              textDirection: TextDirection.ltr,
              maxLines: 1,
              textScaler: scaler)
            ..layout())
          .width;
      final need = (logo != null ? 50 : 0) + textW(m.storeName, nameStyle) + (multi ? 20 : 0);
      final tags = 8 + textW(roleLabel(m.role), tagStyle) + 16 + (sample ? 6 + textW('範例', tagStyle) + 14 : 0);
      final showTags = need + tags <= box.maxWidth;
      return Row(mainAxisSize: MainAxisSize.min, children: [
        if (logo != null) ...[
          Image.asset(logo, height: 40, filterQuality: FilterQuality.medium),
          const SizedBox(width: 10),
        ],
        Flexible(
          child: Text(m.storeName, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: nameStyle),
        ),
        if (multi) Icon(Icons.expand_more, size: 20, color: AppColors.muted),
        if (showTags) ...[
          const SizedBox(width: 8),
          // 身分：細框小字，不像系統標籤（2026-10-29）；放不下時藏起來，點店名的選單裡看得到
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
            decoration: BoxDecoration(
                border: Border.all(color: AppColors.primary.withValues(alpha: 0.45)),
                borderRadius: BorderRadius.circular(AppRadius.xs)),
            child: Text(roleLabel(m.role), style: tagStyle),
          ),
          // 示範版的範例店（資料是虛構的）：標「範例」，跟自己開的新店分得出來
          if (sample) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
              decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(AppRadius.xs)),
              child: Text('範例', style: tagStyle),
            ),
          ],
        ],
      ]);
    });
    if (state.memberships.length <= 1) return title;
    // 切換店家：從左上角店名正下方展開選單（老闆 2026-11-13，原本是從底部彈出）
    return PopupMenuButton<String>(
      tooltip: '切換店家',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      color: AppColors.card,
      elevation: 8,
      constraints: const BoxConstraints(minWidth: 240, maxWidth: 320),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: AppColors.line),
      ),
      onSelected: (id) {
        final x = state.memberships.where((x) => x.storeId == id).firstOrNull;
        if (x != null && x.storeId != m.storeId) state.switchStore(x);
      },
      itemBuilder: (c) => [
        for (final x in state.memberships)
          PopupMenuItem<String>(
            value: x.storeId,
            height: 60,
            child: Row(children: [
              storeLogo(x.storeName) != null
                  ? Image.asset(storeLogo(x.storeName)!, width: 32, height: 32, filterQuality: FilterQuality.medium)
                  : Icon(Icons.storefront_outlined, color: AppColors.primary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(x.storeName,
                      style: TextStyle(
                          fontSize: AppType.body,
                          fontWeight: x.storeId == m.storeId ? AppFont.heading : AppFont.label,
                          color: AppColors.text)),
                  const SizedBox(height: 2),
                  Text(roleLabel(x.role), style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
                ]),
              ),
              if (x.storeId == m.storeId) Icon(Icons.check, size: 20, color: AppColors.primary),
            ]),
          ),
      ],
      child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: title),
    );
  }
}

/// 已登入後輸入邀請碼（加入新店家）
Future<void> enterInviteCode(BuildContext context) async {
  final state = AppScope.of(context);
  final c = TextEditingController();
  // 錯誤直接寫在對話框裡、對話框不關（試用報告 2026-12-02：空白按「加入」直接關掉沒有提示；
  // 打錯的碼也是先關掉才從底部跳紅字，要重開重打）
  final joined = await showDialog<int>(
    context: context,
    builder: (d) {
      String? err;
      var busy = false;
      return StatefulBuilder(builder: (d, setState) {
        Future<void> join() async {
          final code = c.text.trim();
          if (code.isEmpty) {
            setState(() => err = '請輸入邀請碼（老闆傳給你的那一串）');
            return;
          }
          setState(() {
            busy = true;
            err = null;
          });
          try {
            final n = await state.claimCode(code);
            if (!d.mounted) return;
            if (n < 0) {
              setState(() {
                busy = false;
                err = '邀請碼無效、已用過或已過期，請確認有沒有打錯，或跟老闆要新的邀請碼。';
              });
              return;
            }
            Navigator.pop(d, n);
          } catch (e) {
            if (d.mounted) {
              setState(() {
                busy = false;
                err = friendlyError(e);
              });
            }
          }
        }

        return AlertDialog(
          title: const Text('輸入邀請碼'),
          content: TextField(
            controller: c,
            autofocus: true,
            enabled: !busy,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => err == null ? null : setState(() => err = null),
            onSubmitted: (_) => busy ? null : join(),
            decoration: InputDecoration(hintText: 'XXXXX-XXXXX', errorText: err, errorMaxLines: 3),
          ),
          actions: [
            TextButton(onPressed: busy ? null : () => Navigator.pop(d), child: const Text('取消')),
            FilledButton(
              onPressed: busy ? null : join,
              child: busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('加入'),
            ),
          ],
        );
      });
    },
  );
  c.dispose();
  if (joined != null && context.mounted) showMessage(context, '已加入 $joined 家店');
}
