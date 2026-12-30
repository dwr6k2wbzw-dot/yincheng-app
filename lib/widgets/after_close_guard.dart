import 'dart:async';
import 'dart:ui' show SemanticsAction, SemanticsActionEvent, SemanticsActionEventCallback;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// 告訴 [AfterCloseGuard] 剛剛關掉了一頁（頁面、對話框、底部面板都算）
class AfterCloseObserver extends NavigatorObserver {
  VoidCallback? _closed;
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _closed?.call();
}

/// 連按兩下「儲存」：第一下把那一頁關掉，第二下落在後面那一頁的同一個地方——跳到別的分頁、又開一張空白的
/// （實測 2026-12-30：新增訂位跳到營收、寫交接又開空表、新增支出跳到班表）。
/// 關頁後 0.4 秒內，又按在同一個地方的那一下不收；按別的地方照常，點單手快的人不會被擋到。
/// 讀螢幕軟體、自動化工具按的不經過手指，認不出按在哪裡：看是不是同一顆按鈕（GPT 驗收 ZD30-06）。
class AfterCloseGuard extends StatefulWidget {
  const AfterCloseGuard({super.key, required this.observer, required this.child});
  final AfterCloseObserver observer;
  final Widget child;
  @override
  State<AfterCloseGuard> createState() => _AfterCloseGuardState();
}

class _AfterCloseGuardState extends State<AfterCloseGuard> {
  Offset? _last; // 最後一次按在哪裡
  Timer? _resting;
  int? _lastNode; // 最後一次按的是哪一顆（無障礙模式）
  SemanticsActionEventCallback? _was, _mine;

  void _onSemantics(SemanticsActionEvent e) {
    if (e.type == SemanticsAction.tap) {
      if (_resting != null && e.nodeId == _lastNode) return;
      _lastNode = e.nodeId;
    }
    _was?.call(e);
  }

  @override
  void initState() {
    super.initState();
    final d = WidgetsBinding.instance.platformDispatcher;
    _was = d.onSemanticsActionEvent;
    d.onSemanticsActionEvent = _mine = _onSemantics;
    widget.observer._closed = () {
      _resting?.cancel();
      _resting = Timer(const Duration(milliseconds: 400), () => _resting = null);
    };
  }

  @override
  void dispose() {
    _resting?.cancel();
    _resting = null; // 換配色會整棵重建，新的那一個還會經過這裡
    final d = WidgetsBinding.instance.platformDispatcher;
    if (d.onSemanticsActionEvent == _mine) d.onSemanticsActionEvent = _was;
    widget.observer._closed = null;
    super.dispose();
  }

  bool _blocks(Offset at) => _resting != null && _last != null && (at - _last!).distance < 40;

  @override
  Widget build(BuildContext context) => _Guard(blocks: _blocks, onDown: (at) => _last = at, child: widget.child);
}

class _Guard extends SingleChildRenderObjectWidget {
  const _Guard({required this.blocks, required this.onDown, super.child});
  final bool Function(Offset at) blocks;
  final ValueChanged<Offset> onDown;
  @override
  RenderObject createRenderObject(BuildContext context) => _GuardBox(blocks, onDown);
  @override
  void updateRenderObject(BuildContext context, _GuardBox box) => box
    ..blocks = blocks
    ..onDown = onDown;
}

class _GuardBox extends RenderProxyBox {
  _GuardBox(this.blocks, this.onDown);
  bool Function(Offset at) blocks;
  ValueChanged<Offset> onDown;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!blocks(position)) return super.hitTest(result, position: position);
    return true; // 這一下誰都收不到
  }

  @override
  bool hitTestSelf(Offset position) => true;

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent) onDown(entry.localPosition);
  }
}
