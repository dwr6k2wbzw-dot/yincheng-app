import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/auto_update.dart';
import '../data/data_changes.dart';

/// 自動更新（老闆 2026-12-08「客戶端有辦法做到自動更新嗎？不要手動按更新」；兩家店和公版都有，示範版沒有）：
/// 老闆 2026-12-10「為什麼 App 會沒事一段時間自己跳更新」→ 選「只在打開時換」：用到一半不換，
/// 只有從背景切回來（重新打開）時問一次有沒有新版，有的話：
/// 只有主畫面（沒有另外開的頁面、對話框、選單）、沒有在打字、沒有填到一半、在背景夠久（2 分鐘），
/// 切回來先等 2 秒（還沒送完的存檔先送完），這 2 秒內沒人碰才換。
/// 換不了就等下一次打開。
/// 老闆 2026-12-16「為什麼 App 一直更新（小鈴鐺一直說有新版本）」→ 選「打開就自己換成新版」：
/// 打開時也問一次（App 打開時先用裝置裡存的上一版，所以上新版後第一次打開跑的都是舊版）；
/// 有新版就先請 service worker 把新版的啟動檔和主程式下載存好（[prepare]），存好才重新載入，只換一次；
/// 剛打開的 [launchWindow] 內就算點過畫面也換（不然一打開就點永遠換不到），過了就等下次打開。小鈴鐺不再提醒新版。
class AutoUpdater extends StatefulWidget {
  const AutoUpdater({
    super.key,
    required this.navigatorKey,
    required this.check,
    required this.reload,
    required this.child,
    this.enabled = true,
    this.announceUpdated,
    this.now = zgNow,
    this.prepare = _ready,
    this.checkOnLaunch = true,
  });

  static Future<bool> _ready() async => true;

  /// 剛打開多久內換新版不管有沒有點過畫面
  static const launchWindow = Duration(seconds: 20);

  /// 打開後等多久再問（讓主畫面先出來、別的請求先送）
  static const launchDelay = Duration(seconds: 3);

  /// 用來看畫面上是不是只有主畫面、放「已更新到最新版」
  final GlobalKey<NavigatorState> navigatorKey;

  /// 有沒有新版（fresh＝不要用一分鐘內問過的答案）
  final Future<bool> Function({bool fresh}) check;

  /// 重新載入成新版，帶著現在的分頁；這個新版剛自動換過（載回來還是舊的）就不換，回 false
  final bool Function(String? tab) reload;
  final Widget child;
  final bool enabled;

  /// 這次打開是剛更新完：等主畫面出來，用這個在上面提示「已更新到最新版」（null＝不是剛更新完）
  final void Function(OverlayState overlay)? announceUpdated;
  final DateTime Function() now;

  /// 重新載入前先把新版下載存好；失敗也照樣換（只是載回來可能還要再換一次）
  final Future<bool> Function() prepare;

  /// 打開時也問有沒有新版（測試舊行為時關掉）
  final bool checkOnLaunch;

  @override
  State<AutoUpdater> createState() => _AutoUpdaterState();
}

class _AutoUpdaterState extends State<AutoUpdater> with WidgetsBindingObserver {
  late DateTime _touched; // 最後一次有人碰畫面（打開的時候算一次）
  late DateTime _launched;
  bool _pending = false;
  bool _checking = false;
  bool _reloading = false;

  @override
  void initState() {
    super.initState();
    _touched = widget.now();
    _launched = _touched;
    final announce = widget.announceUpdated;
    if (announce != null) {
      // 等載入畫面收掉、主畫面出來再說
      Future<void>.delayed(const Duration(milliseconds: 1200), () {
        final overlay = widget.navigatorKey.currentState?.overlay;
        if (mounted && overlay != null) announce(overlay);
      });
    }
    if (!widget.enabled) return;
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onKey);
    if (widget.checkOnLaunch) Future<void>.delayed(AutoUpdater.launchDelay, _onLaunch);
  }

  Future<void> _onLaunch() async {
    if (!mounted) return;
    await _check(fresh: true);
    if (!_pending || !mounted) return;
    await _prepare();
    if (mounted) _tryReload(launch: true);
  }

  Future<void> _prepare() async {
    try {
      await widget.prepare();
    } catch (_) {}
  }

  @override
  void dispose() {
    if (widget.enabled) {
      WidgetsBinding.instance.removeObserver(this);
      HardwareKeyboard.instance.removeHandler(_onKey);
    }
    super.dispose();
  }

  void _touch() => _touched = widget.now();

  bool _onKey(KeyEvent _) {
    _touch();
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s != AppLifecycleState.resumed) return;
    final back = widget.now();
    _pending = false; // 每次打開重新問
    _check(fresh: true)
        .then((_) => _pending ? _prepare() : null)
        .then((_) => Future<void>.delayed(const Duration(seconds: 2), () {
              if (mounted && !_touched.isAfter(back)) _tryReload();
            }));
  }

  Future<void> _check({bool fresh = false}) async {
    if (_pending || _checking || _reloading) return;
    _checking = true;
    try {
      _pending = await widget.check(fresh: fresh);
    } catch (_) {
      _pending = false;
    } finally {
      _checking = false;
    }
  }

  /// 游標在輸入框裡（打字中）
  bool get _typing {
    final ctx = FocusManager.instance.primaryFocus?.context;
    return ctx != null &&
        (ctx.widget is EditableText ||
            ctx.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  void _tryReload({bool launch = false}) {
    if (!_pending || !mounted || _reloading) return;
    final nav = widget.navigatorKey.currentState;
    final now = widget.now();
    final justOpened = launch && now.difference(_launched) <= AutoUpdater.launchWindow;
    final safe = autoUpdateSafe(
      atRoot: nav != null && !nav.canPop(),
      typing: _typing,
      blocked: autoUpdateBlocked(),
      idle: justOpened ? autoUpdateIdle : now.difference(_touched),
    );
    if (!safe) return;
    if (widget.reload(shownTab.value)) {
      _reloading = true; // 正在重新載入：不再問、不再換
      return;
    }
    // 換不了（這個新版剛自動換過、載回來還是舊的）：等下一次打開
    _pending = false;
  }

  @override
  Widget build(BuildContext context) => !widget.enabled
      ? widget.child
      : Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _touch(),
          onPointerSignal: (_) => _touch(),
          onPointerPanZoomStart: (_) => _touch(),
          child: widget.child,
        );
}
