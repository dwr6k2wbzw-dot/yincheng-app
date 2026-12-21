import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_state.dart';
import 'config.dart';
import 'data/demo_repository.dart';
import 'data/repository.dart';
import 'data/row_cache.dart';
import 'data/supabase_repository.dart';
import 'screens/attendance_screen.dart';
import 'screens/change_password_screen.dart';
import 'screens/home_shell.dart';
import 'screens/kiosk_screen.dart';
import 'screens/login_screen.dart';
import 'services/app_update.dart';
import 'services/browser_theme_color.dart';
import 'services/error_report.dart';
import 'services/load_timing.dart';
import 'services/missed_punch.dart';
import 'services/theme_pref.dart';
import 'theme.dart';
import 'widgets/auto_updater.dart';
import 'widgets/content_width_limit.dart';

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
    await initializeDateFormatting('zh_TW');
    _ycStage = '日期格式完成，連線 Supabase 中';
    final Repository repo;
    if (AppConfig.demo) {
      repo = DemoRepository();
    } else {
      // 忘記密碼信裡的連結（網址帶 reset=1）：Supabase 初始化會把網址上的登入資料用掉，先記下來
      SupabaseRepository.recoveryLink = Uri.base.queryParameters['reset'] == '1';
      await Supabase.initialize(url: AppConfig.supabaseUrl, anonKey: AppConfig.supabaseKey)
          .timeout(const Duration(seconds: 20));
      repo = SupabaseRepository();
    }
    await RowCache.load(); // 上次讀到的資料（先顯示、背景更新）
    await loadThemeChoice(); // 外觀：跟手機／深色／淺色（修改清單 #54；兩家店也有）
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
    runApp(YinchengApp(state: state));
    // 只給預覽分支：示範版網址加 a11y=1 打開無障礙樹，方便自動點選檢查
    if (AppConfig.demo && Uri.base.queryParameters.containsKey('a11y')) {
      WidgetsBinding.instance.ensureSemantics();
      HardwareKeyboard.instance.addHandler(_previewScroll);
    }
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

class YinchengApp extends StatefulWidget {
  const YinchengApp({super.key, required this.state});
  final AppState state;

  @override
  State<YinchengApp> createState() => _YinchengAppState();
}

class _YinchengAppState extends State<YinchengApp> with WidgetsBindingObserver {
  StorePalette? _shown;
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
          // 自動更新：找到新版、這時候換不會打斷人才自己重新載入（老闆 2026-12-08；示範版重新整理資料就重來，不自動換）
          builder: (context, child) => AutoUpdater(
            navigatorKey: _navKey,
            enabled: !AppConfig.demo,
            // 換完新版不再提示「已更新到最新版」（老闆 2026-12-16 選「更新時不跳提示」：掌櫃和兩家店共用同一套程式，
            // 改掌櫃時兩家店也會換版，提示一直跳、看起來像沒更新也在更新）。回到更新前那一頁照舊（takeUpdated）
            check: checkAppUpdate,
            reload: autoReloadApp,
            prepare: prepareAppUpdate,
            child: widget.state.kiosk != null || AppConfig.selfSignup
                ? child!
                : ContentWidthLimit(maxWidth: 640, child: child!),
          ),
          locale: const Locale('zh', 'TW'),
          supportedLocales: const [Locale('zh', 'TW'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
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
    settings: RouteSettings(name: name), builder: (_) => name == '/kiosk' ? const KioskScreen() : const AuthGate());

/// 依登入狀態切換：未登入 → 登入頁；已登入 → 主畫面
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool? _signedIn;
  bool _missedChecked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_signedIn != null) return;
    final state = AppScope.of(context);
    _signedIn = state.repo.isSignedIn;
    if (_signedIn!) {
      state.loadMemberships();
      state.startRoleWatch();
    }
    state.repo.signedInChanges.listen((v) {
      if (!mounted || v == _signedIn) return;
      setState(() => _signedIn = v);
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
        child: ChangePasswordScreen(forced: true, recovery: AppScope.of(context).repo.recoveringPassword, onDone: () {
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
    return (_signedIn ?? false)
        ? const HomeShell()
        : const ContentWidthLimit(maxWidth: AppConfig.selfSignup ? saasColumnWidth : 640, child: LoginScreen());
  }
}


// 只給預覽分支：PageDown／PageUp 捲動畫面中間那個可以上下捲的區塊（自動檢查的瀏覽器沒有滾輪）
bool _previewScroll(KeyEvent e) {
  if (e is! KeyDownEvent) return false;
  final k = e.logicalKey;
  final double dir;
  if (k == LogicalKeyboardKey.pageDown) {
    dir = 1;
  } else if (k == LogicalKeyboardKey.pageUp) {
    dir = -1;
  } else {
    return false;
  }
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  final size = view.physicalSize / view.devicePixelRatio;
  final r = HitTestResult();
  WidgetsBinding.instance.hitTestInView(r, Offset(size.width / 2, size.height * 0.5), view.viewId);
  final order = <RenderObject, int>{};
  var n = 0;
  for (final en in r.path) {
    final t = en.target;
    if (t is RenderObject) order.putIfAbsent(t, () => n++);
  }
  ScrollPosition? best;
  var bestIdx = 1 << 30;
  void visit(Element el) {
    if (el is StatefulElement && el.state is ScrollableState) {
      final st = el.state as ScrollableState;
      final ro = el.renderObject;
      final idx = ro == null ? null : order[ro];
      final p = st.position;
      if (idx != null && idx < bestIdx && p.axis == Axis.vertical && p.maxScrollExtent > 0) {
        best = p;
        bestIdx = idx;
      }
    }
    el.visitChildren(visit);
  }
  final root = WidgetsBinding.instance.rootElement;
  if (root != null) visit(root);
  final p = best;
  if (p == null) return false;
  p.jumpTo((p.pixels + dir * size.height * 0.6).clamp(p.minScrollExtent, p.maxScrollExtent));
  return true;
}
