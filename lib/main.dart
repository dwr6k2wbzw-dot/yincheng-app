import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_state.dart';
import 'config.dart';
import 'data/demo_repository.dart';
import 'data/expired_login.dart' show databaseClient;
import 'data/home_icon_settings.dart' show initialMembership;
import 'data/member_perms.dart';
import 'data/models.dart' show Membership;
import 'data/pos.dart' show posFullKey;
import 'data/repository.dart';
import 'data/row_cache.dart';
import 'data/signup_from.dart' show rememberSignupFrom;
import 'data/supabase_repository.dart';
import 'later.dart' as later;
import 'screens/attendance_screen.dart';
import 'screens/home_shell.dart';
import 'screens/kiosk_pair_screen.dart' show TabletWatch;
import 'screens/login_screen.dart';
import 'services/app_update.dart';
import 'services/browser_theme_color.dart';
import 'services/error_report.dart';
import 'services/load_timing.dart';
import 'services/missed_punch.dart';
import 'services/photo_cache.dart';
import 'services/theme_pref.dart';
import 'theme.dart';
import 'widgets/after_close_guard.dart';
import 'widgets/auto_updater.dart';
import 'widgets/content_width_limit.dart';
import 'zh_tw.dart';

/// 啟動進度（顯示在網頁的錯誤畫面上，方便診斷）
@JS('ycStage')
external set _ycStage(String v);

// 錯誤回報有開時（公版、有 SENTRY_DSN）整個 App 包在 zone 裡，才接得到網頁版的非同步錯誤；
// 沒開時（兩家店）直接跑，跟以前一樣。
void main() => ErrorReport.run(_start);

Future<void> _start() async {
  _ycStage = 'Dart 已啟動';
  markLoad('程式下載完、開始執行');
  WidgetsFlutterBinding.ensureInitialized();
  // 錯誤回報（公版、建置時有給 SENTRY_DSN 才動作；兩家店那一份完全不送）
  if (ErrorReport.enabled) ErrorReport.install(release: runningBuild());
  // 畫面元件出錯時顯示錯誤文字（預設是一片灰），方便截圖回報
  ErrorWidget.builder = (d) => Material(
        color: AppColors.bg,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('畫面發生錯誤（請截圖回報後臺）\n\n${d.exceptionAsString()}',
                style: TextStyle(color: AppColors.bad, fontSize: AppType.body)),
          ),
        ),
      );
  try {
    initTaiwanDates();
    _ycStage = '日期格式完成，連線 Supabase 中';
    final Repository repo;
    if (AppConfig.demo) {
      repo = DemoRepository(paidMonth: true);
    } else {
      // 忘記密碼信裡的連結（網址帶 reset=1）：Supabase 初始化會把網址上的登入資料用掉，先記下來
      SupabaseRepository.recoveryLink = Uri.base.queryParameters['reset'] == '1';
      await Supabase.initialize(url: AppConfig.supabaseUrl, anonKey: AppConfig.supabaseKey, httpClient: databaseClient())
          .timeout(const Duration(seconds: 20));
      repo = SupabaseRepository();
    }
    await RowCache.load(); // 上次讀到的資料（先顯示、背景更新）
    await loadThemeChoice(); // 外觀：跟手機／深色／淺色（修改清單 #54；兩家店也有）
    if (AppConfig.selfSignup) await rememberSignupFrom(Uri.base); // 從 IG、臉書還是哪裡點進來的
    _ycStage = 'Supabase 完成，開始畫畫面';
    markLoad('連上資料庫');
    // 員工用手機相機掃打卡機的 QR → 開 App 網址 #/punch?…：登入後自動打卡
    pendingPunch = PunchLink.parse(Uri.base.toString());
    if (pendingPunch != null && !repo.isSignedIn) {
      try {
        await markPunchStarted(); // 如果他去收信再登入，這次會沒打到：登入後要提醒重掃
      } catch (_) {}
    }
    // 剛自動更新完（或按了小鈴鐺的「更新」）：回到更新前那一頁（老闆 2026-12-08）
    final updated = takeUpdated();
    final state = AppState(repo);
    if (updated != null && updated.tab.isNotEmpty && repo.isSignedIn) state.tabRequest.value = updated.tab;
    await _loadFirstScreen(repo);
    runApp(YinchengApp(state: state));
    // 其他畫面等主畫面出來、第一批資料送出去之後再讀（老闆 2026-12-28；lib/later.dart）
    Future<void>.delayed(const Duration(milliseconds: 1200), () {
      final store = state.current;
      later.warmUp(withPos: store != null && state.isPosMode(store.storeId));
    });
  } catch (e, st) {
    if (ErrorReport.enabled) ErrorReport.capture(e, st, where: '啟動');
    runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: AppColors.bg,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('啟動失敗（請截圖回報後臺）\n\n$e', style: TextStyle(color: AppColors.bad, fontSize: AppType.body)),
          ),
        ),
      ),
    ));
  }
}

/// 一打開不是總覽、也不是登入頁的（早餐店員工先看到點單；看不到營收的人先看到訂位、交接；店裡的平板先看到打卡或點單）：
/// 先把那一塊載入好，第一個畫面就有東西，不會先轉圈。猜錯、載入不到都沒關係，那一頁自己會再載入
Future<void> _loadFirstScreen(Repository repo) async {
  try {
    final parts = {if (Uri.base.fragment.startsWith('/kiosk') || repo.isPairedKioskAccount) later.deskPart};
    final stores = repo.isSignedIn ? repo.peekMemberships() ?? const <Membership>[] : const <Membership>[];
    if (stores.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      final m = initialMembership(stores, last: prefs.getString('last_store_id'))!;
      if (AppConfig.selfSignup &&
          prefs.getString('order_mode_${m.storeId}') == 'pos' &&
          (!m.isManager || prefs.getBool(posFullKey(m.storeId)) == true)) {
        parts.add(later.posPart);
      } else if (!m.sees('revenue')) {
        parts.add(later.deskPart);
      }
    }
    await Future.wait([for (final p in parts) p.load()]).timeout(const Duration(seconds: 8));
  } catch (_) {}
}

class YinchengApp extends StatefulWidget {
  const YinchengApp({super.key, required this.state});
  final AppState state;

  @override
  State<YinchengApp> createState() => _YinchengAppState();
}

class _YinchengAppState extends State<YinchengApp> with WidgetsBindingObserver {
  StorePalette? _shown;
  final _closed = AfterCloseObserver();
  final _navKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    themeChoice.addListener(_changed);
    // 公版：電腦版面、淺色時，另外開的頁面一樣置中一欄、底色跟著換（修改清單 #54、#55）
    if (AppConfig.selfSignup) {
      pageWrap = (context, route, child) => widget.state.kiosk != null ? child : pageWidthLimit(route, child);
    }
  }

  @override
  void dispose() {
    themeChoice.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _changed() => setState(() {});

  // 手機切深色／淺色（例如日落自動切）
  @override
  void didChangePlatformBrightness() {
    setState(() {});
  }

  /// 顏色都從 AppColors 讀（不是從 Theme），換配色後整棵畫面重畫一次才會全部換掉；
  /// 不重建畫面，填到一半的表單、開著的頁面都留著
  void _repaintAll() {
    void visit(Element e) {
      e.markNeedsBuild();
      e.visitChildren(visit);
    }

    if (mounted) (context as Element).visitChildren(visit);
  }

  @override
  Widget build(BuildContext context) => AppScope(
        state: widget.state,
        // 每家店一套配色（老闆 2026-10-14）；另外照「外觀」換深色／淺色（修改清單 #54；兩家店 2026-12-07 也開）
        child: ListenableBuilder(listenable: widget.state, builder: (context, _) {
          final palette = paletteFor(
              choice: themeChoice.value,
              platform: WidgetsBinding.instance.platformDispatcher.platformBrightness);
          if (_shown != null && !identical(_shown, palette)) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _repaintAll());
          }
          if (!identical(_shown, palette)) applyBrowserThemeColor(palette);
          _shown = palette;
          AppColors.p = palette;
          return MaterialApp(
          // 公版那一份叫「掌櫃」（老闆 2026-12-02 定名；瀏覽器分頁的名字會被這裡蓋過去，要跟 index.html 一致）
          title: AppConfig.selfSignup ? (AppConfig.demo ? '掌燈（示範版）' : '掌燈') : '小城外',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(palette),
          // 公用帳號（打卡用帳號）在平板上滿版（老闆 2026-11-18）；其他帳號在電腦、平板上置中一欄
          // 公版那一份在電腦上放寬一點（老闆 2026-12-02：手機優先，電腦先放寬；櫃台用電腦排班、對帳）
          // 公版的主畫面在電腦上改成左側導覽＋寬版面（修改清單 #55），一欄的限制改由主畫面、各頁自己決定
          navigatorKey: _navKey,
          navigatorObservers: [_closed],
          // 自動更新：找到新版、這時候換不會打斷人才自己重新載入（老闆 2026-12-08；示範版重新整理資料就重來，不自動換）
          builder: (context, child) => AutoUpdater(
            navigatorKey: _navKey,
            enabled: !AppConfig.demo,
            // 換完新版不再提示「已更新到最新版」（老闆 2026-12-16 選「更新時不跳提示」：掌櫃和兩家店共用同一套程式，
            // 改掌櫃時兩家店也會換版，提示一直跳、看起來像沒更新也在更新）。回到更新前那一頁照舊（takeUpdated）
            check: checkAppUpdate,
            reload: autoReloadApp,
            prepare: prepareAppUpdate,
            // 連按兩下「儲存」，第二下不會落到後面那一頁（實測 2026-12-30）
            child: AfterCloseGuard(
              observer: _closed,
              child: widget.state.kiosk != null || AppConfig.selfSignup
                  ? child!
                  : ContentWidthLimit(maxWidth: 640, child: child!),
            ),
          ),
          locale: const Locale('zh', 'TW'),
          supportedLocales: const [Locale('zh', 'TW')],
          localizationsDelegates: taiwanLocalizations,
          // #/kiosk＝打卡機畫面（不用登入，重新整理也留在打卡機）；其他網址（含 #/punch?…）都回主畫面
          // （有 onGenerateInitialRoutes 就不能再給 home，'/' 由 onGenerateRoute 產生）
          onGenerateInitialRoutes: (name) => [_route(name.startsWith('/kiosk') ? '/kiosk' : '/')],
          onGenerateRoute: appRoute,
        );
        }),
      );
}

Route<void>? appRoute(RouteSettings s) => s.name == '/kiosk' || s.name == '/' ? _route(s.name!) : null;

Route<void> _route(String name) => MaterialPageRoute(
    settings: RouteSettings(name: name), builder: (_) => name == '/kiosk' ? later.kioskScreen() : const AuthGate());

/// 依登入狀態切換：未登入 → 登入頁；已登入 → 主畫面
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool? _signedIn;
  bool _missedChecked = false;
  // 這次登入的是配對的平板（ops 0384）：老闆隨時可能解除，登出時上面開著的頁面要一起收掉，店裡的資料不留在畫面上
  bool _tablet = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_signedIn != null) return;
    final state = AppScope.of(context);
    _signedIn = state.repo.isSignedIn;
    if (_signedIn!) {
      _tablet = state.repo.isPairedKioskAccount;
      state.loadMemberships();
      state.startRoleWatch();
    } else {
      clearPhotoCache();
    }
    state.repo.signedInChanges.listen((v) {
      if (!mounted || v == _signedIn) return;
      clearPhotoCache(); // 登出、換人登入都清
      if (!v && _tablet) Navigator.of(context).popUntil((r) => r.isFirst);
      setState(() {
        _signedIn = v;
        _tablet = v && state.repo.isPairedKioskAccount;
      });
      if (v) {
        state.loadMemberships();
        state.startRoleWatch();
      } else {
        state.stopRoleWatch();
        state.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // 老闆幫他重設過登入密碼（ops 0172）：用臨時密碼登入後一定要先設新的。
    // 放在打卡連結前面：設好新密碼之前不打卡，連結留著，設好後才處理（Codex P2）
    if ((_signedIn ?? false) && AppScope.of(context).repo.mustResetPassword) {
      return ContentWidthLimit(
        maxWidth: AppConfig.selfSignup ? saasColumnWidth : 640,
        child: later.changePasswordScreen(forced: true, recovery: AppScope.of(context).repo.recoveringPassword, onDone: () {
          if (mounted) setState(() {});
        }),
      );
    }
    final link = pendingPunch;
    if ((_signedIn ?? false) && link != null) {
      pendingPunch = null;
      _missedChecked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          await clearPunchStarted();
        } catch (_) {}
        if (mounted) punchAndShow(context, link);
      });
    } else if ((_signedIn ?? false) && !_missedChecked) {
      // 掃碼後去收信再登入（新頁面沒有那次的碼）：明確說沒打到
      _missedChecked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final missed = await takeMissedPunch().catchError((_) => false);
        if (missed && mounted) showMissedPunch(context);
      });
    }
    // 公版：登入頁在電腦上照舊置中一欄（主畫面自己決定要不要用電腦版面，修改清單 #55）
    // 平板的解除檢查包在主畫面外面：解除之後店家清單會先空掉，主畫面裡面那一層整個換掉也照樣問得到
    return (_signedIn ?? false)
        ? (_tablet ? const TabletWatch(child: HomeShell()) : const HomeShell())
        : const ContentWidthLimit(maxWidth: AppConfig.selfSignup ? saasColumnWidth : 640, child: LoginScreen());
  }
}
