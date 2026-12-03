import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 往下捲時把右下角的浮動按鈕收起來，往上捲、或捲回最上面時再放回來
/// （公版試用報告 2026-12-02：「開始盤點」蓋住庫存的數量、「新增進貨」蓋住報價的單價、「現場客」蓋住時間軸）。
/// 按鈕收起來時整個拿掉（Scaffold 自己會做縮放的動畫），所以點不到、讀螢幕也不會念到。
///
/// 用法：`ScrollHidesFab(builder: (_, showFab) => Scaffold(floatingActionButton: showFab ? fab : null, body: …))`
/// 只看直向、手指造成的捲動；內容短到不能捲時按鈕一直都在（清單最下面本來就留了空白）。
class ScrollHidesFab extends StatefulWidget {
  const ScrollHidesFab({super.key, required this.builder});
  final Widget Function(BuildContext context, bool showFab) builder;

  @override
  State<ScrollHidesFab> createState() => _ScrollHidesFabState();
}

class _ScrollHidesFabState extends State<ScrollHidesFab> {
  bool _show = true;

  bool _onScroll(UserScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    final show = switch (n.direction) {
      ScrollDirection.reverse => false, // 往下看（手指往上滑）
      ScrollDirection.forward => true, // 往回看
      ScrollDirection.idle =>
        n.metrics.pixels <= n.metrics.minScrollExtent ? true : _show,
    };
    if (show != _show) setState(() => _show = show);
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<UserScrollNotification>(
        onNotification: _onScroll,
        child: widget.builder(context, _show),
      );
}
