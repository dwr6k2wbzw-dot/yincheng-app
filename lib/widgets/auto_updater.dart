import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/auto_update.dart';
import '../data/data_changes.dart';

/// 自動更新（老闆 2026-12-08「客戶端有辦法做到自動更新嗎？不要手動按更新」；兩家店和公版都有，示範版沒有）：
/// 每 2 分鐘、從背景切回來時問一次有沒有新版；有的話等不會打斷人的時候自己重新載入：
/// 只有主畫面（沒有另外開的頁面、對話框、選單）、沒有在打字、沒有填到一半、2 分鐘沒碰（在背景的時間也算）。
/// 從背景切回來先等 2 秒（還沒送完的存檔先送完），這 2 秒內沒人碰才換。
/// 換不了（一直有人在用、開著別的頁面）就照舊由小鈴鐺提醒「App 有新版本」。
class AutoUpdater extends StatefulWidget {
  const AutoUpdater({
    super.key,
    required this.navigatorKey,
    required this.check,
    required this.reload,
    required this.child,
    this.enabled = true,
    this.announceUpdated,
    this.now = DateTime.now,
  });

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

  @override
  State<AutoUpdater> createState() => _AutoUpdaterState();
}

class _AutoUpdaterState extends State<AutoUpdater> with WidgetsBindingObserver {
  Timer? _timer;
  late DateTime _touched; // 最後一次有人碰畫面（打開的時候算一次）
  DateTime? _checked;
  bool _pending = false;
  bool _checking = false;
  bool _reloading = false;

  @override
  void initState() {
    super.initState();
    _touched = widget.now();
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
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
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
    _check(fresh: true)
        .then((_) => Future<void>.delayed(const Duration(seconds: 2), () {
              if (mounted && !_touched.isAfter(back)) _tryReload();
            }));
  }

  Future<void> _tick() async {
    final last = _checked;
    final due =
        last == null || widget.now().difference(last) >= autoUpdateCheckEvery;
    if (!_pending && due) await _check();
    _tryReload();
  }

  Future<void> _check({bool fresh = false}) async {
    if (_pending || _checking || _reloading) return;
    _checking = true;
    try {
      _pending = await widget.check(fresh: fresh);
    } catch (_) {
      _pending = false;
    } finally {
      _checked = widget.now();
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

  void _tryReload() {
    if (!_pending || !mounted || _reloading) return;
    final nav = widget.navigatorKey.currentState;
    final safe = autoUpdateSafe(
      atRoot: nav != null && !nav.canPop(),
      typing: _typing,
      blocked: autoUpdateBlocked(),
      idle: widget.now().difference(_touched),
    );
    if (!safe) return;
    if (widget.reload(shownTab.value)) {
      _reloading = true; // 正在重新載入：不再問、不再換
      _timer?.cancel();
      return;
    }
    // 換不了（這個新版剛自動換過、載回來還是舊的）：2 分鐘後再問，平常交給小鈴鐺
    _pending = false;
    _checked = widget.now();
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
