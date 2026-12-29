import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/cloud_links.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../later.dart' as later;
import '../services/theme_pref.dart';
import '../theme.dart';
import '../widgets/content_width_limit.dart' show communityRouteName;
import '../widgets/install_app.dart';
import 'push_settings_screen.dart' show signOutWithCleanup;

/// 公版與兩家店的 ⋯ 選單共用。只保留開啟時的帳號和店別，換店或降權時卸載金鑰與日報。
Future<void> Function()? openApiMenuAction(BuildContext context, AppState state, Membership member) {
  final viewer = state.repo.currentUserId;
  final storeId = member.storeId;
  if (member.role != Role.owner || viewer == null || !state.openApiVisible || storeId != state.current?.storeId) {
    return null;
  }
  return () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (context) {
    final live = AppScope.of(context);
    final store = live.current;
    if (live.repo.currentUserId != viewer || !live.openApiVisible || store == null || store.storeId != storeId) {
      return Scaffold(
        appBar: AppBar(title: const Text('開放平台')),
        body: const Center(child: Text('權限或分店已變更，請返回後重新開啟。')),
      );
    }
    return later.openApiScreen(membership: store, client: live.openApiFor(store));
  }));
}

/// 公版右上角的「⋯」選單（老闆 2026-12-09：公版的版面跟兩家店一樣，原本下方的「更多」分頁收回這裡）。
/// 這家店（設定、員工、方案…）、進階功能（AI 營運長、文件庫）、幫助、我的帳號、登出；這個身分不能用的不列。
/// 老闆 2026-12-15：拿掉許願單、客戶許願（平台）；「AI」改叫「AI 營運長」；員工那一頁全 App 叫「員工」
/// （早上一度改叫「邀請成員」，同一天改回來：設定裡也叫員工，同一頁只用一個名字）；個人帳號那幾項收進「我的帳號」。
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
    final openApi = openApiMenuAction(context, state, m);
    final desk = state.kiosk?.storeId == m.storeId; // 店裡平板的公用帳號：沒有「我的」東西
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
        if (mgr) _MoreItem('settings', Icons.settings_outlined, '設定', () => push(later.settingsScreen(membership: m))),
        // 員工（ops 0275）：照「員工資料」開關；沒調過開關的人跟原本一樣只有老闆、店長
        if (m.sees('staff'))
          _MoreItem('members', Icons.group_outlined, '員工', () => push(later.staffScreen(membership: m.inArea('staff')!))),
        // 店家資料在「設定」裡（老闆 2026-12-12：同一個設定只留一個入口）
        if (owner) _MoreItem('plan', Icons.credit_card_outlined, '方案與付款', () => push(later.planScreen(membership: m))),
        // 待匯款在「帳務」分頁（跟兩家店一樣）
        // 信箱與雲端：公版只在有雲端服務開通時才列（ensureCloudAvailable）
        if (owner && (!AppConfig.selfSignup || cloudAvailable.value == true))
          _MoreItem('cloud', Icons.cloud_sync_outlined, cloudMenuTitle, () => push(later.cloudLinksScreen(membership: m))),
        // 帳務打開的人（例：會計）也要拿得到報表，裡面只列他看得到的（A-14）
        if (mgr || m.sees('accounts')) _MoreItem('export', Icons.download_outlined, '匯出資料', () => push(later.exportCenterScreen(membership: m))),
      ],
      [
        // AI 助理只留標題列右上角那一個入口（老闆 2026-12-08）
        // AI：「接到我的 AI」（老闆、店長）＋「AI 設定」（老闆）合成一頁（老闆 2026-12-11）
        if (mgr) _MoreItem('aiHub', Icons.auto_awesome_outlined, 'AI 營運長', () => push(later.aiHubScreen(membership: m))),
        // 早餐店、飲料店用內建點單，不用接別家 POS：收到「設定」最下面，這裡不列（老闆 2026-12-22）
        if (openApi != null && !state.isPosMode(m.storeId))
          _MoreItem.custom('open-api', const OpenApiMenuIcon(), '開放平台', openApi),
        // LINE 集中在 設定 → LINE（老闆 2026-12-12：同一個設定只留一個入口）
        // 掌櫃商圈（ops 0305 試辦）：平台開關打開、店在試辦名單、老闆或老闆授權的店長才列
        if (state.community.available)
          _MoreItem('community', Icons.storefront_outlined, '掌燈商圈', () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(
                settings: const RouteSettings(arguments: communityRouteName), builder: (_) => later.communityScreen(membership: m)));
            state.loadCommunity(); // 回來時重讀未讀（紅點）
          }, dot: state.community.unread.total > 0),
        if (m.sees('docs'))
          _MoreItem('docs', Icons.folder_copy_outlined, '文件庫', () => push(later.storeDocsScreen(membership: m.inArea('docs')!))),
      ],
      [
        if (owner)
          _MoreItem('todo', Icons.flag_outlined, '新手待辦', () async {
            await push(later.startTodoScreen(membership: m));
            markOverviewDataChanged(); // 回來時總覽的卡片重讀進度
          }),
        _MoreItem('help', Icons.help_outline, '說明', () => push(later.helpScreen(membership: m))),
      ],
      [
        if (desk && installEntryShown(installWay()) && !state.repo.isPairedKioskAccount)
          _MoreItem('install', Icons.add_to_home_screen, '加到手機桌面', () => showInstallSheet(context)),
        // 只跟這個人、這支手機有關的（外觀、手機通知、加到桌面、改密碼、邀請碼、刪除帳號）收進「我的帳號」（老闆 2026-12-15）
        desk
            ? _MoreItem('theme', Icons.contrast, '外觀', () => pickThemeChoice(context))
            : _MoreItem('account', Icons.person_outline, '我的帳號', () => push(later.accountScreen(membership: m))),
        // 用配對碼設好的平板：退出要老闆的退出密碼（ops 0290）
        state.repo.isPairedKioskAccount
            ? _MoreItem('exit', Icons.logout, '退出', () => later.exitTablet(context))
            : _MoreItem('logout', Icons.logout, '登出', logout),
      ],
    ].where((g) => g.isNotEmpty).toList();
    final all = {for (final g in groups) for (final i in g) i.key: i};

    final screen = MediaQuery.of(context);
    final rowH = moreRowHeight(screen.size.height - screen.viewPadding.vertical - 16, [for (final g in groups) g.length]);
    // 有等你處理的（目前只有掌櫃商圈的新邀請、新訊息、新留言）：⋯ 和那一列都亮朱紅小點
    final dot = groups.any((g) => g.any((i) => i.dot));
    return PopupMenuButton<String>(
      key: const Key('more-menu'),
      tooltip: dot ? '更多（有新消息）' : '更多',
      icon: Badge(
        key: const Key('more-dot'),
        isLabelVisible: dot,
        smallSize: 8,
        backgroundColor: AppColors.seal,
        child: Icon(Icons.adaptive.more),
      ),
      onSelected: (v) => all[v]?.open(),
      itemBuilder: (_) => [
        for (final (gi, g) in groups.indexed) ...[
          if (gi > 0) const PopupMenuDivider(height: _moreDivider),
          for (final i in g)
            PopupMenuItem<String>(
              key: Key('more-${i.key}'),
              value: i.key,
              height: rowH,
              child: ListTile(
                minTileHeight: rowH,
                minVerticalPadding: 0,
                leading: i.leading,
                title: Text(i.title),
                trailing: i.dot
                    ? Container(width: 8, height: 8, decoration: BoxDecoration(color: AppColors.seal, shape: BoxShape.circle))
                    : null,
              ),
            ),
        ],
      ],
    );
  }
}

const _moreDivider = 12.0;

/// 選單一列多高（[room]＝選單最高多高，[groups]＝每一段幾列）：平常 56，螢幕矮一點就縮到 46，全部看得到；
/// 再矮就讓最下面剛好切在一列的中間，看得出下面還有（第三份報告 2026-12-30：「登出」被切掉，畫面沒有提示）。
/// 上下留白、分隔線都要算：漏掉的話會剛好停在完整的一列（GPT 驗收 ZD30，320×568）
double moreRowHeight(double room, List<int> groups) {
  const edge = 8.0; // 選單上下的留白
  final each = (room - edge * 2 - (groups.length - 1) * _moreDivider) / groups.fold<int>(0, (a, b) => a + b);
  if (each >= 46) return each > 56 ? 56 : each;
  for (var h = 56.0; h >= 44; h -= 0.5) {
    var y = edge;
    for (final (i, n) in groups.indexed) {
      if (i > 0) y += _moreDivider;
      for (var k = 0; k < n; k++, y += h) {
        final seen = (room - y) / h;
        if (seen >= 0.35 && seen <= 0.65) return h;
      }
    }
  }
  return 48;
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
  _MoreItem(this.key, IconData icon, this.title, this.open, {this.dot = false}) : leading = Icon(icon);
  const _MoreItem.custom(this.key, this.leading, this.title, this.open) : dot = false;
  final String key;
  final Widget leading;
  final String title;
  final FutureOr<void> Function() open;

  /// 有等你處理的新消息
  final bool dot;
}

/// 公版與兩店共用。更新後可能先載入上一版的圖示字型，直接畫出節點避免缺字。
class OpenApiMenuIcon extends StatelessWidget {
  const OpenApiMenuIcon({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    return CustomPaint(
      size: Size.square(theme.size ?? 24),
      painter: _OpenApiIconPainter(theme.color ?? Theme.of(context).colorScheme.onSurface),
    );
  }
}

class _OpenApiIconPainter extends CustomPainter {
  const _OpenApiIconPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    const center = Offset(5.5, 12);
    const radius = 2.4;
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    canvas.drawCircle(center, radius, stroke);
    for (final node in const [Offset(18.5, 5), Offset(18.5, 19)]) {
      final delta = node - center;
      final inset = delta * (radius / delta.distance);
      canvas.drawLine(center + inset, node - inset, stroke);
      canvas.drawCircle(node, radius, stroke);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OpenApiIconPainter oldDelegate) => oldDelegate.color != color;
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
              Expanded(child: Text(themeChoiceLabel(o), style: const TextStyle(fontSize: AppType.body))),
            ]),
          ),
      ],
    ),
  );
  if (v != null) await setThemeChoice(v);
}
