import 'package:flutter/material.dart';
import '../data/store_features.dart';

import '../app_state.dart';
import '../data/assistant.dart';
import '../data/data_changes.dart';
import '../data/invite_link.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/content_width_limit.dart';
import '../widgets/demo_notice.dart';
import '../widgets/lazy_indexed_stack.dart';
import '../widgets/terms_consent.dart';
import '../widgets/install_app.dart';
import '../data/subscription.dart';
import '../data/repository.dart';
import '../config.dart';
import 'add_branch_screen.dart';
import 'attendance_hub_screen.dart';
import 'attendance_manage_screen.dart' show AttendanceInboxScreen;
import 'payables_screen.dart';
import 'payroll_screen.dart' show MyPayslipsScreen;
import 'cloud_links_screen.dart';
import 'community_screen.dart';
import '../services/home_icon.dart';
import '../services/url_clean.dart' show dropAiAuthParam, dropCloudParams, dropInviteParam;
import 'plan_screen.dart';
import 'ai_hub_screen.dart';
import 'ledger_screen.dart';
import 'store_ledger_screen.dart';
import 'more_screen.dart';
import 'staff_screen.dart';
import 'settings_screen.dart';
import 'ai_connect_screen.dart';
import 'pos_screen.dart';
import 'reservations_screen.dart';
import 'cost_categories_screen.dart';
import 'store_line_screen.dart';
import 'store_docs_screen.dart';
import 'store_doc_ask_screen.dart';
import 'attendance_settings_screen.dart';
import 'change_password_screen.dart';
import 'no_store_screen.dart';
import 'dashboard_screen.dart';
import 'handover_screen.dart';
import 'notifications_screen.dart';
import 'pin_punch_screen.dart';
import 'kiosk_pair_screen.dart' show PairedKioskView, TabletWatch;
import 'purchases_screen.dart';
import 'revenue_screen.dart';
import 'stock_counts_screen.dart';
import 'store_owner_screen.dart';
import 'open_api_screen.dart';
import '../data/store_owner.dart';
import 'schedule_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, this.saasNav = AppConfig.selfSignup});

  /// 公版（老闆 2026-12-09：版面跟兩家店一樣）：下方分頁同樣是總覽、訂位、營收、帳務、進貨與庫存、班表，
  /// 右上角「⋯」換成公版的選單（[MoreMenuButton]）；兼職照舊交接、訂位、班表、庫存
  final bool saasNav;
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with SingleTickerProviderStateMixin {
  // 選到哪一頁記分頁名稱、不記位置：打卡頁（ops 0112）是背景讀到才插在最前面，原本選的頁不會跳成別頁
  String? _tabLabel;
  // 店裡共用的平板一打開停在哪一頁：連上（或店裡剛開打卡）之後「打卡」才補在最前面，正在點單的人不能被切走（ops 0384）
  String? _landed;
  // 畫面上是哪家店（切店時收掉上一家的提示條，BIZ-1218 #26）
  String? _shownStore;
  // 營收頁看的月份：頁面以店家 id 當 key，切換店家會重建，月份記在這裡才能停在原本的月份（老闆 2026-11-25）
  DateTime? _revenueMonth;
  // 切換分頁時整頁淡入（不重建頁面，各頁的捲動位置、輸入都保留）
  late final AnimationController _fade = AnimationController(vsync: this, duration: AppMotion.fast, value: 1);
  late final Animation<double> _fadeCurve = CurvedAnimation(parent: _fade, curve: AppMotion.curve);

  // 兩家店「進貨與庫存」分頁裡現在看哪一個（老闆 2026-12-08：進貨併到庫存，原本的進貨分頁改成帳務）
  final _stockSeg = ValueNotifier<String>('進貨');
  // 上一次畫面上的分頁名稱（_go 對照用）
  List<String> _labels = const [];

  /// 標題列右上角的 AI 助理（公版：掌櫃客服），公版帶目前的分頁名字
  void _openAssistant(Membership m, String tab) => Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StoreDocAskScreen(membership: m, assistant: true, screen: widget.saasNav ? tab : null)));

  void _go(String label) {
    if (const {'進貨', '庫存'}.contains(label) && _labels.contains('進貨與庫存')) {
      _stockSeg.value = label;
      label = '進貨與庫存';
    }
    if (label == _tabLabel) return;
    setState(() => _tabLabel = label);
    shownTab.value = label; // 收尾清單 #1：訂位頁切回來重讀
    _fade.forward(from: 0);
    if (AppConfig.selfSignup && label == '總覽') overviewScrollTop.value++;
  }

  // 別的畫面要求切分頁（開店設定、總覽「開始使用」）
  AppState? _state;
  void _onTabRequest() {
    final label = _state?.tabRequest.value;
    if (label == null) return;
    _state!.tabRequest.value = null;
    if (!mounted) return;
    if (label == '提醒') {
      // 點「今天要做」的推播（ops 0228）：打開那家店的提醒
      final m = _state!.current;
      if (m != null) {
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => HandoverScreen(membership: m, initialTab: 1)));
      }
      return;
    }
    if (label.startsWith('push:')) {
      _openFromPush(label.substring(5));
      return;
    }
    _go(label);
  }

  /// 點 ops 0292 的推播：待匯款、文件、那一天的訂位、方案（老闆的才打開；身分不對就回總覽）
  void _openFromPush(String what) {
    final m = _state?.current;
    if (m == null) return;
    if (what.startsWith('ledger')) {
      // 月結廠商要重新核對（ops 0342）：帳務切到那個月。等畫面換好（可能剛切店）再說，不要讓上一家店的帳務接走
      final month = DateTime.tryParse(what.split(':').skip(1).firstOrNull ?? '');
      _go('帳務');
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => ledgerMonthRequest.value = month)
        ..ensureVisualUpdate(); // 本來就在帳務、畫面沒有要重畫的時候，也要馬上切過去
      return;
    }
    final owner = m.role == Role.owner;
    Widget? page;
    if (what == 'payables' && owner) {
      page = PayablesScreen(membership: m);
    } else if (what == 'plan' && owner) {
      page = PlanScreen(membership: m);
    } else if (what == 'community' || what.startsWith('community:')) {
      page = CommunityScreen(membership: m, push: what.split(':').skip(1).firstOrNull ?? '');
    } else if (what == 'openapi' && owner) {
      page = OpenApiScreen(membership: m, client: _state!.openApiFor(m)); // 金鑰快到期（ops 0372）
    } else if (what == 'owner') {
      if (owner) {
        page = StoreOwnerScreen(membership: m);
      } else {
        // 被邀請的店長：點了通知就再問一次（剛剛按過「晚點再說」也問）
        _ownerLater.clear();
        _state!.loadOwnerInvites().then((ok) {
          if (ok && mounted && _state!.ownerInvites.isEmpty) showMessage(context, '這個邀請已經取消或過期了');
        });
      }
    } else if (what == 'docs') {
      page = StoreDocsScreen(membership: m);
    } else if (what == 'payslip') {
      page = MyPayslipsScreen(membership: m);
    } else if (what == 'attendance' && (m.inArea('attendance')?.isManager ?? false)) {
      page = AttendanceInboxScreen(membership: m);
    } else if (what.startsWith('reservations')) {
      final day = DateTime.tryParse(what.split(':').skip(1).firstOrNull ?? '');
      page = ReservationsScreen(membership: m, initialDay: day);
    }
    if (page == null) {
      _go('總覽');
      return;
    }
    final p = page;
    Navigator.of(context).push(MaterialPageRoute(
        settings: p is CommunityScreen ? const RouteSettings(arguments: communityRouteName) : null, builder: (_) => p));
  }

  /// 有人想加我當老闆、把店交給我（ops 0372）：畫面畫好就問，一次一個；「晚點再說」的這次打開不再問
  final _ownerLater = <String>{};
  bool _askingOwner = false;
  Future<void> _askOwnerInvite(AppState state) async {
    final i = state.ownerInvites.where((x) => !_ownerLater.contains(x.id)).firstOrNull;
    if (i == null || _askingOwner || !mounted) return;
    _askingOwner = true;
    try {
      final yes = await showOwnerInvite(context, i);
      if (!mounted) return;
      _ownerLater.add(i.id);
      if (yes == null) return;
      state.ownerInvites = [for (final x in state.ownerInvites) if (x.id != i.id) x];
      if (!yes) {
        showMessage(context, '已回覆「不要」');
        return;
      }
      await state.refreshRoles();
      final m = state.memberships.where((x) => x.storeId == i.storeId).firstOrNull;
      if (m == null || !mounted) return;
      await state.switchStore(m);
      state.loadTerms(); // 老闆才要看的條款，當老闆之後要同意
      if (!mounted) return;
      showMessage(context, '你現在是「${m.storeName}」的老闆了');
      if (i.transfer) {
        final s = await state.repo.ownerState(m.storeId).then<OwnerState?>((v) => v, onError: (_) => null);
        if (s != null && mounted) await showOwnerLinked(context, m.storeName, s.linked);
      }
    } finally {
      _askingOwner = false;
    }
  }

  /// 「只能看」擋下來的提示條上那顆「方案與付款」（掌櫃全 10 情境重測 P0 #1）：只有老闆，從主畫面打開方案頁
  VoidCallback? _planFromMessage(BuildContext _) {
    final m = _state?.current;
    if (!mounted || m == null || m.role != Role.owner) return null;
    return () {
      if (mounted) Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlanScreen(membership: m)));
    };
  }

  @override
  void dispose() {
    if (openPlanFromMessage == _planFromMessage) openPlanFromMessage = null;
    _state?.tabRequest.removeListener(_onTabRequest);
    _stockSeg.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 建立帳號時輸入的邀請碼自動使用後，顯示一次結果
    final state = AppScope.of(context);
    if (!identical(_state, state)) {
      _state?.tabRequest.removeListener(_onTabRequest);
      _state = state..tabRequest.addListener(_onTabRequest);
      openPlanFromMessage = _planFromMessage;
      // 還沒掛上就已經要求切分頁（點手機通知打開 App，修改清單 #56）：畫好第一個畫面再切
      if (state.tabRequest.value != null) WidgetsBinding.instance.addPostFrameCallback((_) => _onTabRequest());
    }
    // 公版示範版：一進來就講明資料不會留下（老闆 2026-12-02）
    final cur = state.current;
    if (cur != null) maybeShowDemoWelcome(context, fresh: !state.repo.isSampleStore(cur.storeId));
    // 加到手機桌面（老闆 2026-12-08）：每台裝置自動跳一次，之後在 ⋯／更多裡找得到。
    // 配對好的平板不跳：iPad 從主畫面打開的是另外一份登入，這時候才加會要重新配對（ops 0384）
    if (cur != null && !state.loading && !state.repo.isPairedKioskAccount) maybeShowInstallHint(context);
    if (cur != null && !state.loading && state.ownerInvites.isNotEmpty && state.termsAsked && state.termsPending.isEmpty && !_askingOwner) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _askOwnerInvite(state);
      });
    }
    // 公版：桌面上的名字、圖示換成這家店的（切店、改店名也跟著換）
    if (cur != null && !state.loading) syncHomeIcon(state.repo, cur).ignore();
    // 切到別家店：上一家的提示條（例如「已完成盤點」）收掉，不要留到這一家（BIZ-1218 #26）
    if (cur != null && _shownStore != null && _shownStore != cur.storeId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
      });
    }
    if (cur != null) _shownStore = cur.storeId;
    final msg = state.inviteResult;
    if (msg != null && !state.loading) {
      state.inviteResult = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showMessage(context, msg, error: msg.contains('無效') || msg.contains('錯誤'));
      });
    }
    // 公版：用帶邀請碼的連結打開、而且已經登入（或登入了）→ 問一次要不要用這個帳號加入（不自動加入，
    // 老闆自己點開連結檢查時，不能把員工的碼用掉）
    // 連結 Google／Dropbox 回來（ops 0225）：讀到店家清單就切到那家店、打開「信箱與雲端」跳結果
    final cr = pendingCloudReturn;
    if (cr != null && !state.loading && state.memberships.isNotEmpty) {
      pendingCloudReturn = null;
      dropCloudParams();
      final cm = state.memberships.where((x) => x.storeId == cr.storeId && x.role == Role.owner).firstOrNull;
      if (cm != null) {
        if (state.current?.storeId != cm.storeId) state.switchStore(cm);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => CloudLinksScreen(membership: cm, notice: cr)));
          }
        });
      }
    }
    // 外面的 AI 要接上（ops 0238）：登入、讀到店家清單後打開同意頁
    final aid = pendingAiAuth;
    if (aid != null && !state.loading && state.memberships.isNotEmpty) {
      pendingAiAuth = null;
      dropAiAuthParam();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => AiConsentScreen(authorizationId: aid)));
        }
      });
    }
    final link = inviteLinkCode;
    if (link != null && !state.loading && state.error == null) {
      consumeInviteLinkCode();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) enterInviteCode(context, prefill: link).whenComplete(dropInviteParam);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    // 公版：還沒進主畫面的這幾種畫面（讀取中、建店、條款）在電腦上照舊置中一欄
    Widget col(Widget w) => AppConfig.selfSignup ? ContentWidthLimit(maxWidth: saasColumnWidth, child: w) : w;
    if (state.loading && state.current == null) {
      return col(const Scaffold(body: Center(child: CircularProgressIndicator())));
    }
    if (state.error != null) {
      return col(Scaffold(body: ErrorView(message: state.error!, onRetry: state.loadMemberships)));
    }
    final m = state.current;
    if (state.kioskPairWaiting) {
      // 店裡的平板還沒確認完（連不上會一直重試）：先停在這裡，不顯示一般畫面
      return const Scaffold(
          key: Key('kiosk-pair-waiting'),
          body: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('店裡平板連線中…'),
          ])));
    }
    if (m == null && AppConfig.selfSignup) {
      // 公版：還沒有任何店 → 自己建一家（ops 0119）；必修 #4：沒說要開店的先問「加入店家」還是「建立新的店」
      return col(NoStoreView(onEnterCode: () => enterInviteCode(context)));
    }
    if (m == null) {
      return col(Scaffold(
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
      ));
    }
    // 公版：用配對碼設成「只打卡」的平板（ops 0290）只有打卡鍵盤，沒有分頁、沒有選單；退出要老闆的退出密碼
    final pairedKiosk = state.kiosk;
    if (AppConfig.selfSignup && state.kioskPaired && !state.repo.isSharedTablet && pairedKiosk != null && pairedKiosk.storeId == m.storeId) {
      return PairedKioskView(key: ValueKey('paired-${m.storeId}'), kiosk: pairedKiosk);
    }
    // 公版：條款改版，先看過、同意才進主畫面（ops 0188）。店裡的打卡平板（公用帳號）不擋
    if (AppConfig.selfSignup && state.termsPending.isNotEmpty && state.kiosk == null) {
      return col(Scaffold(body: TermsGateView(docs: state.termsPending)));
    }
    // 以店家 id 當 key：切換店家時各分頁重新載入
    // 營收分頁只給老闆／店長（資料庫也只允許這兩種角色讀寫營收）
    // 打卡用帳號（ops 0112）：第一頁是密碼打卡，其他分頁照原本的權限
    final kiosk = state.kiosk;
    final hasSchedule = StoreFeatures.ofStore(m.storeId).schedule;
    // 老闆調過這個人的開關（ops 0275）：分頁照開關排；沒調過的跟原本一模一樣
    final custom = m.customized;
    final tabs = custom
        ? _customTabs(m, kiosk, hasSchedule)
        : widget.saasNav && m.isPartTime
        ? _saasPartTimeTabs(m, kiosk, hasSchedule)
        : <(Widget, NavigationDestination)>[
            if (kiosk != null && kiosk.storeId == m.storeId)
              (
                PinPunchScreen(key: ValueKey('pin-${m.storeId}'), kiosk: kiosk),
                const NavigationDestination(icon: Icon(Icons.dialpad), selectedIcon: Icon(Icons.dialpad), label: '打卡'),
              ),
            if (m.isPartTime) ...[
              // 兩家店的公用帳號（兼職）：原本叫「交接」的第一頁其實是今日訂位卡，改成整頁訂位、叫「訂位」
              // （老闆 2026-12-14：跟公版一樣放在下方分頁）；交接、提醒照舊從標題列右上角的交接圖示進
              (
                ReservationsScreen(key: ValueKey('rv-${m.storeId}'), membership: m, embedded: true, labeled: true),
                const NavigationDestination(
                    icon: Icon(Icons.event_seat_outlined), selectedIcon: Icon(Icons.event_seat_outlined), label: '訂位'),
              ),
              // 兼職也看得到、也能操作庫存（0067，老闆 2026-10-26）
              (
                StockCountsScreen(key: ValueKey('s-${m.storeId}'), membership: m),
                const NavigationDestination(
                    icon: Icon(Icons.inventory_2_outlined),
                    selectedIcon: Icon(Icons.inventory_2_outlined),
                    label: '庫存'),
              ),
            ] else ...[
              (
                DashboardScreen(key: ValueKey('d-${m.storeId}'), membership: m),
                const NavigationDestination(
                    icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_outlined), label: '總覽'),
              ),
              // 訂位是前台天天在用的，放進下方分頁（公版：ChatGPT 驗收 ZG-09，老闆 2026-12-11；
              // 兩家店：老闆 2026-12-14「跟公版一樣」）。總覽的今日訂位卡照樣點得進去
              // 早餐店、小吃店沒設過線上訂位：這一格換成點單（ops 0278，老闆 2026-12-16）
              if (state.isPosMode(m.storeId))
                (
                  PosScreen(key: ValueKey('pos-${m.storeId}'), membership: m),
                  const NavigationDestination(
                      icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long_outlined), label: '點單'),
                )
              else
                (
                  ReservationsScreen(key: ValueKey('rv-${m.storeId}'), membership: m, embedded: true, labeled: true),
                  const NavigationDestination(
                      icon: Icon(Icons.event_seat_outlined), selectedIcon: Icon(Icons.event_seat_outlined), label: '訂位'),
                ),
              if (m.canSeeRevenue)
                (
                  RevenueScreen(
                      key: ValueKey('r-${m.storeId}'),
                      membership: m,
                      initialMonth: _revenueMonth,
                      onMonthChanged: (month) => _revenueMonth = month),
                  const NavigationDestination(
                      icon: Icon(Icons.point_of_sale_outlined),
                      selectedIcon: Icon(Icons.point_of_sale_outlined),
                      label: '營收'),
                ),
              // 帳務（老闆 2026-12-08）：原本的進貨分頁改成帳務；老闆、店長
              if (m.role == Role.owner || m.role == Role.manager)
                (
                  StoreLedgerScreen(key: ValueKey('led-${m.storeId}'), membership: m),
                  const NavigationDestination(
                      icon: Icon(Icons.account_balance_wallet_outlined),
                      selectedIcon: Icon(Icons.account_balance_wallet_outlined),
                      label: '帳務'),
                ),
              // 進貨與庫存（老闆 2026-12-08：進貨併到庫存，上面切換）
              (
                LedgerScreen(
                    key: ValueKey('ps-${m.storeId}'), membership: m, segment: _stockSeg, segments: const ['進貨', '庫存']),
                const NavigationDestination(
                    icon: Icon(Icons.inventory_2_outlined),
                    selectedIcon: Icon(Icons.inventory_2_outlined),
                    label: '進貨與庫存'),
              ),
            ],
          ];
    if (hasSchedule && !custom && !(widget.saasNav && m.isPartTime)) {
      tabs.add((
        ScheduleScreen(key: ValueKey('sc-${m.storeId}'), membership: m),
        const NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month_outlined), label: '班表'),
      ));
    }
    final labels = _labels = [for (final t in tabs) t.$2.label];
    // 早餐店、飲料店的正職、兼職一打開就是點單（老闆、店長照舊先看總覽；打卡平板先打卡；老闆 2026-12-22）
    final first = widget.saasNav && state.isPosMode(m.storeId) && !m.isManager && kiosk?.storeId != m.storeId ? '點單' : '';
    final tab = labels.indexOf(_tabLabel ?? _landed ?? first).clamp(0, tabs.length - 1);
    if (state.repo.isSharedTablet) _landed ??= labels[tab];
    // 這幾個分頁右下角有浮動按鈕（登記營收、新增進貨、開始盤點）：提示條往上抬，不蓋住按鈕
    // （公版試用報告 2026-12-02）。分頁自己有 Scaffold，但提示條一律畫在外面這一層，看不到裡面的按鈕，所以在這裡抬
    final theme = Theme.of(context);
    final fabTab = const {'營收', '進貨', '庫存', '帳務', '訂位', '進貨與庫存'}.contains(labels[tab]);
    final wideBar = widget.saasNav && isDesktop(context, saas: widget.saasNav) && state.kiosk == null;
    final openApi = widget.saasNav ? null : openApiMenuAction(context, state, m);
    final appBar = AppBar(
            title: _StoreSwitcher(state: state),
            actions: [
                    // AI 助理（ops 0180，老闆 2026-12-01：標題列右上角；老闆、店長）
                    // 公版電腦版面：AI、交接兩個圖示下面加字，不然對話框圖示常被當成交接（GPT63D-08）；手機照舊只有圖示
                    // 掌櫃客服（第 1 輪 B，老闆 2026-12-15）：公版改名，打開時帶目前的分頁；兩家店照舊叫 AI 助理
                    // 店裡的公用帳號不放（老闆 2026-12-28：跟兩家店的公用帳號一樣）
                    if (canUseAssistant(m) && kiosk?.storeId != m.storeId)
                      wideBar || widget.saasNav // 公版手機也加字（BIZ-1218 #25：第一次點到小掌櫃，第二次才進交接）
                          ? LabeledIconButton(
                              key: ValueKey('ai-${m.storeId}'),
                              icon: const Icon(Icons.forum_outlined),
                              label: supportTitle,
                              semanticLabel: supportTitle,
                              onPressed: () => _openAssistant(m, labels[tab]))
                          : IconButton(
                              key: ValueKey('ai-${m.storeId}'),
                              tooltip: widget.saasNav ? supportTitle : 'AI 助理',
                              // 一般的對話圖示，不用星星（unslop 檢查，老闆 2026-12-10）
                              icon: const Icon(Icons.forum_outlined),
                              onPressed: () => _openAssistant(m, labels[tab]),
                            ),
                    if (m.sees('handover'))
                      HandoverButton(
                          key: ValueKey('ho-${m.storeId}'), membership: m.inArea('handover')!, labeled: wideBar || widget.saasNav),
                    NotificationBell(
                      key: ValueKey('bell-${m.storeId}'),
                      membership: m,
                      onOpenSchedule: hasSchedule ? () => _go('班表') : null,
                    ),
                    // 公版的「⋯」選單（老闆 2026-12-09：原本下方的「更多」分頁收回這裡）
                    if (widget.saasNav) MoreMenuButton(key: ValueKey('more-${m.storeId}'), membership: m),
                    if (!widget.saasNav) PopupMenuButton<String>(
                      tooltip: '更多',
                      onSelected: (v) async {
                        if (v == 'open-api') {
                          await openApi?.call();
                          return;
                        }
                        if (v == 'docs') {
                          Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => StoreDocsScreen(membership: m.inArea('docs') ?? m)));
                          return;
                        }
                        if (v == 'payables') {
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => PayablesScreen(membership: m)));
                          return;
                        }
                        if (v == 'cloud') {
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => CloudLinksScreen(membership: m)));
                          return;
                        }
                        if (v == 'members') {
                          // 老闆 2026-12-16：兩家店的「新增員工」改叫「員工」，打開員工名單（跟公版一樣），加人在名單裡按「新增員工」
                          Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => StaffScreen(membership: m.inArea('staff') ?? m)))
                              .then((_) => markSettingsChanged()); // 班表換新名單（GPT63B-09）
                          return;
                        }
                        if (v == 'settings') {
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettingsScreen(membership: m)));
                          return;
                        }
                        if (v == 'ai') {
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => AiHubScreen(membership: m)));
                          return;
                        }
                        if (v == 'asetup') {
                          // 公版：打卡開始使用、打卡設定合成一頁（修改清單 #42）
                          Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => AttendanceHubScreen(membership: m)));
                          return;
                        }
                        if (v == 'cats') {
                          Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => CostCategoriesScreen(membership: m)));
                          return;
                        }
                        if (v == 'line') {
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreLineScreen(membership: m)));
                          return;
                        }
                        if (v == 'attset') {
                          Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => AttendanceSettingsScreen(membership: m)));
                          return;
                        }
                        if (v == 'pwd') {
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChangePasswordScreen()));
                          return;
                        }
                        if (v == 'theme') {
                          pickThemeChoice(context);
                          return;
                        }
                        if (v == 'install') {
                          showInstallSheet(context);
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
                      // 公版：分組、多「店家資料」「說明」（試用報告 2026-12-02：11 項沒分組）；隱城／小城外這一份照舊
                      itemBuilder: (_) => [
                        // 設定（老闆 2026-12-12）：訂位、排班、打卡、員工、薪資、廠商、損益的設定集中一頁
                        if (m.role == Role.owner || m.role == Role.manager)
                          const PopupMenuItem(
                              value: 'settings',
                              child: ListTile(leading: Icon(Icons.settings_outlined), title: Text('設定'))),
                        // 員工（老闆 2026-12-16 跟公版一樣）：照「員工資料」開關；沒調過開關的人跟原本一樣只有老闆、店長
                        if (m.sees('staff'))
                          const PopupMenuItem(
                              key: Key('menu-staff'),
                              value: 'members',
                              child: ListTile(leading: Icon(Icons.group_outlined), title: Text('員工'))),
                        // 資料庫（ops 0176，老闆 2026-11-30；12-01 排在成員管理後面）：兩家店、所有成員都有；看得到哪些文件照每份文件的設定
                        if (m.sees('docs'))
                        const PopupMenuItem(
                            value: 'docs',
                            child: ListTile(
                                leading: Icon(Icons.folder_copy_outlined),
                                title: Text(AppConfig.selfSignup ? '文件庫' : '資料庫'))),
                        // 待匯款搬到「帳務」分頁（老闆 2026-12-08）
                        // 信箱與雲端（ops 0225，老闆 2026-12-08）：只有老闆
                        if (m.role == Role.owner)
                          const PopupMenuItem(
                              key: Key('menu-cloud'),
                              value: 'cloud',
                              child: ListTile(leading: Icon(Icons.cloud_sync_outlined), title: Text('信箱與雲端'))),
                        if (openApi != null)
                          const PopupMenuItem(
                              key: Key('menu-open-api'),
                              value: 'open-api',
                              child: ListTile(leading: OpenApiMenuIcon(), title: Text('開放平台'))),
                        // 許願單、客戶許願（平台）：老闆 2026-12-15 拿掉
                        // AI：「接到我的 AI」（老闆、店長）＋「AI 設定」（老闆）合成一頁（老闆 2026-12-11）
                        if (m.role == Role.owner || m.role == Role.manager)
                          const PopupMenuItem(
                              key: Key('menu-ai'),
                              value: 'ai',
                              child: ListTile(leading: Icon(Icons.auto_awesome_outlined), title: Text('AI'))),
                        // 進貨類別（ops 0165）：公版那一份才有，只有老闆；照日報表的店（隱城、小城外）不出現
                        if (AppConfig.selfSignup && m.role == Role.owner && !StoreFeatures.ofStore(m.storeId).excelSynced)
                          const PopupMenuItem(
                              value: 'cats',
                              child: ListTile(leading: Icon(Icons.category_outlined), title: Text('進貨類別'))),
                        if (AppConfig.selfSignup && m.role == Role.owner)
                          const PopupMenuItem(
                              value: 'line',
                              child: ListTile(leading: Icon(Icons.forum_outlined), title: Text('LINE 官方帳號'))),
                        // 打卡設定（ops 0163）：公版那一份才有，只有老闆；開打卡、寬限、起算日、補登上限、店長看薪資
                        if (AppConfig.selfSignup && m.role == Role.owner)
                          const PopupMenuItem(
                              value: 'attset', child: ListTile(leading: Icon(Icons.fingerprint), title: Text('打卡設定'))),
                        // 打卡開始使用（ops 0164）：公版那一份才有，老闆、店長一步一步把打卡設好
                        if (AppConfig.selfSignup && (m.role == Role.owner || m.role == Role.manager))
                          const PopupMenuItem(
                              value: 'asetup',
                              child: ListTile(leading: Icon(Icons.checklist_rtl), title: Text('打卡開始使用'))),
                        // 加到手機桌面（老闆 2026-12-08）：已經從桌面打開、電腦上不出現
                        if (installEntryShown(installWay()))
                          const PopupMenuItem(
                              key: Key('menu-install'),
                              value: 'install',
                              child: ListTile(leading: Icon(Icons.add_to_home_screen), title: Text('加到手機桌面'))),
                        // 外觀（修改清單 #54，老闆 2026-12-07「兩家店也開」）：沒選過照舊深色；每台裝置自己記
                        const PopupMenuItem(
                            key: Key('menu-theme'),
                            value: 'theme',
                            child: ListTile(leading: Icon(Icons.contrast), title: Text('外觀'))),
                        // 修改自己的登入密碼（ops 0172）
                        const PopupMenuItem(
                            value: 'pwd', child: ListTile(leading: Icon(Icons.lock_outline), title: Text('修改登入密碼'))),
                        const PopupMenuItem(
                            value: 'code', child: ListTile(leading: Icon(Icons.key_outlined), title: Text('輸入邀請碼'))),
                        const PopupMenuItem(
                            value: 'logout', child: ListTile(leading: Icon(Icons.logout), title: Text('登出'))),
                      ],
                    ),
                  ],
          );
    final desktop = isDesktop(context, saas: widget.saasNav) && state.kiosk == null;
    Widget content(bool wide) => Column(children: [
          // 公版：試用剩幾天、只能看（ops 0188）。兩家店沒有訂閱紀錄，不會出現
          _SubscriptionBanner(membership: m, sub: state.sub),
          Expanded(
            child: FadeTransition(
              opacity: _fadeCurve,
              // 分頁第一次點到才建立、載入（原本一打開五個分頁同時載入；2026-11-30 健檢）
              child: LazyIndexedStack(index: tab, ids: labels, scope: m.storeId, children: [
                for (final (i, t) in tabs.indexed)
                  // 帳務是一張張卡片的清單：電腦上跟設定頁一樣窄一點（重測 12/10：拉到 1031 寬太散）
                  wide ? _DesktopPage(maxWidth: labels[i] == '帳務' ? saasColumnWidth : 1120, child: t.$1) : t.$1,
              ]),
            ),
          ),
        ]);
    // 公版電腦版面（修改清單 #55）：左側導覽、內容放寬；手機、平板照舊下方分頁
    if (desktop) {
      // 提示條在電腦上最寬 520、置中（寬度只能配浮動的提示條；showMessage 本來就一律浮動）
      return Theme(
          data: theme.copyWith(snackBarTheme: theme.snackBarTheme.copyWith(behavior: SnackBarBehavior.floating, width: 520)),
          child: Scaffold(
            appBar: appBar,
            body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _SideNav(
                labels: labels,
                icons: [for (final t in tabs) t.$2.icon],
                selected: tab,
                onSelect: (i) => _go(labels[i]),
              ),
              VerticalDivider(width: 1, thickness: 1, color: AppColors.line),
              Expanded(child: content(true)),
            ]),
          ));
    }
    final mobile = Theme(
        data: fabTab
            ? theme.copyWith(
                snackBarTheme: theme.snackBarTheme.copyWith(insetPadding: const EdgeInsets.fromLTRB(15, 5, 15, 84)))
            : theme,
        child: Scaffold(
          appBar: appBar,
          body: content(false),
          bottomNavigationBar: NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (i) => _go(labels[i]),
            labelTextStyle: _navLabelStyle(context, labels),
            // 下面已經寫了分頁名稱：不要再跳說明（手機上點一下會冒出來、蓋在畫面上不消失；第四份報告 Q28）
            destinations: [
              for (final t in tabs)
                NavigationDestination(icon: t.$2.icon, selectedIcon: t.$2.selectedIcon, label: t.$2.label, tooltip: ''),
            ],
          ),
        ));
    // 公版：平板、窄的電腦視窗照舊置中一欄（原本包在整個 App 外面；打卡平板滿版）
    if (AppConfig.selfSignup && state.kiosk == null) return ContentWidthLimit(maxWidth: saasColumnWidth, child: mobile);
    // 店裡共用的平板：定期問自己還能不能用，老闆解除了就登出
    return state.repo.isSharedTablet ? TabletWatch(child: mobile) : mobile;
  }

  /// 下方分頁的字：窄的手機（360 寬、6 個分頁）「進貨與庫存」放不下會折成兩行、把圖示往上擠，
  /// 縮小到一行放得下（驗收 2026-12-22）；放得下的照主題的大小（null）
  WidgetStateProperty<TextStyle?>? _navLabelStyle(BuildContext context, List<String> labels) {
    final longest = labels.fold<int>(0, (n, l) => l.length > n ? l.length : n);
    final fit = (MediaQuery.sizeOf(context).width / labels.length - 2) / longest;
    final base = Theme.of(context).navigationBarTheme.labelTextStyle;
    if (fit >= AppType.caption || base == null) return null;
    return WidgetStateProperty.resolveWith((s) => base.resolve(s)?.copyWith(fontSize: fit < 9 ? 9 : fit));
  }

  /// 老闆調過開關的人（ops 0275，老闆 2026-12-16）：每個分頁用那一塊的身分打開，關掉的分頁不出現。
  /// 真正擋的是資料庫；這裡只是不要讓他看到點了也是空的頁面
  List<(Widget, NavigationDestination)> _customTabs(Membership m, KioskMine? kiosk, bool hasSchedule) {
    NavigationDestination dest(IconData icon, String label) =>
        NavigationDestination(icon: Icon(icon), selectedIcon: Icon(icon), label: label);
    Membership? area(String k) => m.sees(k) ? m.inArea(k) : null;
    final rev = area('revenue'), pur = area('purchases'), stock = area('stock');
    // 進貨只看得到昨天和今天的，也不能放損益、成本率：讀回來的整月進貨是空的，會以為賺很多（A-12、GPT 驗收 RP26-08）
    final costs = pur != null && AppScope.of(context).readsMonthBuys(pur);
    // 店長只關了薪資：帳務分頁照樣在，月結廠商要他核對（資料庫 app.vendor_check_access 同一套）
    final acct = area('accounts') ?? area('payroll') ?? (m.isManager && pur != null ? m.inArea('accounts') : null);
    // 照這家店的預設走的兼職（沒有稱呼）：分頁先後跟原本一樣，老闆改一個開關不會整排換位置（ops 0377）
    final part = m.isPartTime && m.label == null;
    final schedule = [
      if (hasSchedule)
        (
          ScheduleScreen(
              key: ValueKey('sc-${m.storeId}'),
              membership: m.inArea('schedule') ?? m,
              attendanceMembership: m.inArea('attendance') ?? m),
          dest(Icons.calendar_month_outlined, '班表'),
        ),
    ];
    final scheduleFirst = widget.saasNav && part && pur == null; // 公版的兼職：班表在庫存前面
    final tabs = <(Widget, NavigationDestination)>[
      if (kiosk != null && kiosk.storeId == m.storeId)
        (PinPunchScreen(key: ValueKey('pin-${m.storeId}'), kiosk: kiosk), dest(Icons.dialpad, '打卡')),
      if (rev != null)
        (
          DashboardScreen(
              key: ValueKey('d-${m.storeId}'),
              membership: rev,
              // 帳務打開（那一塊是老闆）＝看得到本月損益；訂位關掉＝總覽也不放訂位卡片（Codex 2026-12-16）
              // 進貨被關掉就讀不到進貨，損益會少算成本：不放損益（GPT CR-AC-19／DB-14）
              showProfit: area('accounts')?.role == Role.owner && costs,
              showReservations: m.sees('reservations'),
              showCosts: costs),
          dest(Icons.home_outlined, '總覽'),
        )
      else if (area('handover') case final h? when widget.saasNav || !part) // 兩家店的兼職：交接從右上角進
        (
          HandoverScreen(key: ValueKey('ho-tab-${m.storeId}'), membership: h, embedded: true),
          dest(Icons.checklist_outlined, '交接'),
        ),
      // 早餐店、小吃店：這一格是點單（自訂權限的人也一樣，Codex P1）
      if (area('reservations') case final r?)
        AppScope.of(context).isPosMode(m.storeId)
            ? (PosScreen(key: ValueKey('pos-${m.storeId}'), membership: r), dest(Icons.receipt_long_outlined, '點單'))
            : (
                ReservationsScreen(key: ValueKey('rv-${m.storeId}'), membership: r, embedded: true, labeled: true),
                dest(Icons.event_seat_outlined, '訂位'),
              ),
      if (rev != null)
        (
          RevenueScreen(
              key: ValueKey('r-${m.storeId}'),
              membership: rev,
              initialMonth: _revenueMonth,
              onMonthChanged: (month) => _revenueMonth = month),
          dest(Icons.point_of_sale_outlined, '營收'),
        ),
      if (acct != null && (acct.role == Role.owner || acct.role == Role.manager))
        (
          // 薪資照「薪資」那一塊的身分，帳務打開不等於薪資打開（Codex 2026-12-16）
          StoreLedgerScreen(
              key: ValueKey('led-${m.storeId}'), membership: acct, payroll: area('payroll'), splitPayroll: true),
          dest(Icons.account_balance_wallet_outlined, '帳務'),
        ),
      if (scheduleFirst) ...schedule,
      if (pur != null)
        (
          LedgerScreen(
              key: ValueKey('ps-${m.storeId}'),
              membership: pur,
              segment: _stockSeg,
              segments: ['進貨', if (stock != null) '庫存']),
          dest(Icons.inventory_2_outlined, stock != null ? '進貨與庫存' : '進貨'),
        )
      else if (stock != null)
        (StockCountsScreen(key: ValueKey('s-${m.storeId}'), membership: stock), dest(Icons.inventory_2_outlined, '庫存')),
      if (!scheduleFirst) ...schedule,
    ];
    // 下面的分頁至少要兩個：開得太少時補一頁說明
    while (tabs.length < 2) {
      tabs.add((_NothingOpen(key: ValueKey('none-${m.storeId}-${tabs.length}')), dest(Icons.info_outline, '說明')));
    }
    return tabs;
  }

  /// 公版的兼職（看不到營收、進貨）。
  /// 店裡平板的公用帳號：打卡、訂位、庫存、班表，交接從右上角進，跟兩家店的公用帳號一樣（老闆 2026-12-28）；
  /// 兼職自己的帳號照舊：交接、訂位、班表、庫存
  List<(Widget, NavigationDestination)> _saasPartTimeTabs(Membership m, KioskMine? kiosk, bool hasSchedule) {
    NavigationDestination dest(IconData icon, String label) =>
        NavigationDestination(icon: Icon(icon), selectedIcon: Icon(icon), label: label);
    final desk = kiosk != null && kiosk.storeId == m.storeId;
    final stock = (StockCountsScreen(key: ValueKey('s-${m.storeId}'), membership: m), dest(Icons.inventory_2_outlined, '庫存'));
    return [
      if (desk && AppScope.of(context).punchTabFor(m.storeId))
        (PinPunchScreen(key: ValueKey('pin-${m.storeId}'), kiosk: kiosk), dest(Icons.dialpad, '打卡')),
      if (!desk)
        (HandoverScreen(key: ValueKey('ho-tab-${m.storeId}'), membership: m, embedded: true), dest(Icons.checklist_outlined, '交接')),
      // 早餐店、小吃店沒設過線上訂位：放點單（ops 0278，老闆 2026-12-16）
      if (AppScope.of(context).isPosMode(m.storeId))
        (PosScreen(key: ValueKey('pos-${m.storeId}'), membership: m), dest(Icons.receipt_long_outlined, '點單'))
      else
        (
          ReservationsScreen(key: ValueKey('rv-${m.storeId}'), membership: m, embedded: true, labeled: true),
          dest(Icons.event_seat_outlined, '訂位'),
        ),
      if (desk) stock,
      if (hasSchedule)
        (ScheduleScreen(key: ValueKey('sc-${m.storeId}'), membership: m), dest(Icons.calendar_month_outlined, '班表')),
      if (!desk) stock,
    ];
  }
}

/// 標題列下面一條：試用剩幾天、只能看（公版，ops 0188）。老闆點了到「方案與付款」
class _SubscriptionBanner extends StatelessWidget {
  const _SubscriptionBanner({required this.membership, required this.sub});
  final Membership membership;
  final SubscriptionStatus sub;

  @override
  Widget build(BuildContext context) {
    final owner = membership.role == Role.owner;
    final b = subscriptionBanner(sub, owner: owner, pos: posStoreOf(context));
    if (b == null) return const SizedBox.shrink();
    final color = b.warn ? AppColors.warn : AppColors.primary;
    return Material(
      color: color.withValues(alpha: 0.14),
      child: InkWell(
        onTap: owner
            ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlanScreen(membership: membership)))
            : null,
        child: Semantics(
          liveRegion: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(children: [
                Icon(b.warn ? Icons.lock_outline : Icons.schedule, size: 18, color: color),
                const SizedBox(width: 10),
                Expanded(
                    child: Text(b.text, style: TextStyle(fontSize: AppType.small, height: 1.4, color: AppColors.text))),
                if (owner) ...[
                  const SizedBox(width: 8),
                  // 只能看的時候寫「付款繼續使用」（第五份報告 U22）
                  Text(subscriptionBannerAction(sub), style: TextStyle(fontSize: AppType.small, color: color, fontWeight: AppFont.label)),
                  Icon(Icons.chevron_right, size: 18, color: color),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// 標題列的店家切換（PRD 畫面左上角「隱城 ▾」）
/// 店家選單裡「新增分店」那一項的值（店的 id 都是 uuid，不會撞到）
const _addBranch = '+branch';

class _StoreSwitcher extends StatelessWidget {
  const _StoreSwitcher({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final m = state.current!;
    final logo = storeLogo(m.storeId);
    final sample = state.repo.isSampleStore(m.storeId);
    // 公版的老闆：只有一家店也打得開選單，最下面「新增分店」（ops 0189，#48）。範例店不能加
    // 只能看（試用結束、申請刪除，ops 0190）的時候不能加
    final canBranch =
        AppConfig.selfSignup && m.role == Role.owner && !sample && state.kiosk == null && !state.sub.readOnly && state.sub.canAddBranch;
    final multi = state.memberships.length > 1 || canBranch; // 店名旁邊有箭頭＝點了有選單
    const nameStyle = TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading);
    final tagStyle = TextStyle(fontSize: AppType.caption, color: AppColors.primary, fontWeight: AppFont.label);
    // 公版店裡的公用帳號寫「前台工作台」，不寫「兼職」（ChatGPT 驗收 ZG-08）
    // 有稱呼就寫稱呼（測試報告 A-21：老闆幫他取名「會計」，他自己看到的卻是「兼職」）
    final roleText = AppConfig.selfSignup && state.kiosk?.storeId == m.storeId ? '前台工作台' : membershipTitle(m);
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
      final tags = 8 + textW(roleText, tagStyle) + 16 + (sample ? 6 + textW('範例', tagStyle) + 14 : 0);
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
          // 公版（老闆 2026-12-17）：身分、範例寫成一行灰色小字，不用框和底色
          if (AppConfig.selfSignup)
            Text(sample ? '$roleText・範例店' : roleText, style: TextStyle(fontSize: AppType.caption, color: AppColors.muted))
          else ...[
          // 身分：細框小字，不像系統標籤（2026-10-29）；放不下時藏起來，點店名的選單裡看得到
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
            decoration: BoxDecoration(
                border: Border.all(color: AppColors.primary.withValues(alpha: 0.45)),
                borderRadius: BorderRadius.circular(AppRadius.xs)),
            child: Text(roleText, style: tagStyle),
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
        ],
      ]);
    });
    if (!multi) return title;
    // 切換店家：從左上角店名正下方展開選單（老闆 2026-11-13，原本是從底部彈出）
    return PopupMenuButton<String>(
      tooltip: state.memberships.length > 1 ? '切換店家' : '新增分店',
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
        if (id == _addBranch) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => AddBranchScreen(membership: m)));
          return;
        }
        final x = state.memberships.where((x) => x.storeId == id).firstOrNull;
        if (x != null && x.storeId != m.storeId) state.switchStore(x);
      },
      itemBuilder: (c) => [
        for (final x in state.memberships)
          PopupMenuItem<String>(
            value: x.storeId,
            height: 60,
            child: Row(children: [
              storeLogo(x.storeId) != null
                  ? Image.asset(storeLogo(x.storeId)!, width: 32, height: 32, filterQuality: FilterQuality.medium)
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
                  Text(membershipTitle(x), style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
                ]),
              ),
              if (x.storeId == m.storeId) Icon(Icons.check, size: 20, color: AppColors.primary),
            ]),
          ),
        if (canBranch) ...[
          const PopupMenuDivider(),
          PopupMenuItem<String>(
            value: _addBranch,
            height: 52,
            child: Row(children: [
              Icon(Icons.add_business_outlined, color: AppColors.primary),
              const SizedBox(width: 14),
              const Expanded(child: Text('新增分店')),
            ]),
          ),
        ],
      ],
      child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: title),
    );
  }
}

/// 已登入後輸入邀請碼（加入新店家）。[prefill]：邀請連結帶來的碼（先問要不要用這個帳號加入）
Future<void> enterInviteCode(BuildContext context, {String? prefill}) async {
  final state = AppScope.of(context);
  final c = TextEditingController(text: prefill ?? '');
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
            setState(() => err = '請輸入老闆給你的邀請碼');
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
                err = '這組邀請碼不能用（打錯、用過或過期），請再確認一次，或跟老闆要新的。';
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

        final field = TextField(
          controller: c,
          autofocus: prefill == null,
          enabled: !busy,
          textCapitalization: TextCapitalization.characters,
          onChanged: (_) => err == null ? null : setState(() => err = null),
          onSubmitted: (_) => busy ? null : join(),
          decoration: InputDecoration(hintText: 'XXXXX-XXXXX', errorText: err, errorMaxLines: 3),
        );
        return AlertDialog(
          title: Text(prefill == null ? '輸入邀請碼' : '用邀請碼加入店家'),
          content: prefill == null
              ? field
              : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('這個連結帶了一組邀請碼。要用 ${state.repo.currentUserEmail ?? '這個帳號'} 加入嗎？',
                      style: TextStyle(color: AppColors.muted, height: 1.5)),
                  const SizedBox(height: 12),
                  field,
                ]),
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


/// 電腦版面的一個分頁（修改清單 #55）：內容置中、最寬 1120，不要拉得太散
class _DesktopPage extends StatelessWidget {
  const _DesktopPage({required this.child, this.maxWidth = 1120});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child),
      );
}

/// 電腦版面的左側導覽（修改清單 #55）：跟手機下方分頁同樣的分頁、同一套顏色；選到的整列淡金底
class _SideNav extends StatelessWidget {
  const _SideNav({required this.labels, required this.icons, required this.selected, required this.onSelect});
  final List<String> labels;
  final List<Widget> icons;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('desktop-nav'),
        width: 216,
        color: AppColors.p.nav,
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < labels.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Semantics(
                selected: i == selected,
                button: true,
                child: Material(
                  color: i == selected ? AppColors.primary.withValues(alpha: 0.14) : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: InkWell(
                    key: Key('side-nav-${labels[i]}'),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    onTap: () => onSelect(i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: Row(children: [
                        IconTheme(
                          data: IconThemeData(color: i == selected ? AppColors.primary : AppColors.muted, size: 22),
                          child: icons[i],
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(labels[i],
                              style: TextStyle(
                                  fontSize: AppType.body,
                                  color: i == selected ? AppColors.primary : AppColors.text,
                                  fontWeight: i == selected ? FontWeight.w700 : AppFont.label)),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      );
}

/// 老闆幾乎全部關掉時補上的一頁：告訴他為什麼這裡空空的
class _NothingOpen extends StatelessWidget {
  const _NothingOpen({super.key});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.lock_outline, size: 40, color: AppColors.muted),
            const SizedBox(height: 12),
            const Text('老闆只開放了部分功能給你', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
            const SizedBox(height: 6),
            Text('需要用到其他功能，請找老闆在「員工」頁幫你打開。',
                textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
          ]),
        ),
      );
}
