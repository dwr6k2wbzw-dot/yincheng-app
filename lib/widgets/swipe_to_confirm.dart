// 一滑結帳（點單，老闆 2026-12-16）：從左邊的圓鈕往右滑過八成才算；中途放手退回去；
// 只認從圓鈕開始的水平拖動（上下捲畫面不會觸發）；不能用時（送出中）整條變灰。
// 金額變了（[resetKey] 換了）正在滑的那一下作廢。
import 'package:flutter/material.dart';

import '../theme.dart';

class SwipeToConfirm extends StatefulWidget {
  const SwipeToConfirm({
    super.key,
    required this.label,
    required this.onConfirm,
    this.enabled = true,
    this.resetKey,
    this.height = 56,
  });
  final String label;
  final VoidCallback onConfirm;
  final bool enabled;
  final Object? resetKey;
  final double height;

  @override
  State<SwipeToConfirm> createState() => _SwipeToConfirmState();
}

class _SwipeToConfirmState extends State<SwipeToConfirm> {
  double _dx = 0;
  bool _dragging = false;

  @override
  void didUpdateWidget(covariant SwipeToConfirm old) {
    super.didUpdateWidget(old);
    if (old.resetKey != widget.resetKey || !widget.enabled) {
      _dx = 0;
      _dragging = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.height;
    return LayoutBuilder(builder: (c, box) {
      final max = (box.maxWidth - h).clamp(1.0, double.infinity);
      final done = _dx / max;
      return Semantics(
        button: true,
        label: widget.label,
        hint: '往右滑到底確認',
        onTap: widget.enabled ? widget.onConfirm : null,
        child: Container(
          height: h,
          decoration: BoxDecoration(
            color: widget.enabled
                ? AppColors.primary.withValues(alpha: 0.18 + 0.5 * done)
                : AppColors.cardHigh,
            borderRadius: BorderRadius.circular(h / 2),
            border: Border.all(
                color: widget.enabled ? AppColors.primary : AppColors.line),
          ),
          child: Stack(children: [
            Center(
              child: Padding(
                padding: EdgeInsets.only(left: h * 0.8),
                child: Text('${widget.label}　›››',
                    style: TextStyle(
                        fontWeight: AppFont.heading,
                        fontSize: AppType.title,
                        color:
                            widget.enabled ? AppColors.text : AppColors.muted)),
              ),
            ),
            Positioned(
              left: _dx,
              top: 0,
              bottom: 0,
              child: GestureDetector(
                key: const Key('swipe-thumb'),
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: widget.enabled
                    ? (_) => setState(() => _dragging = true)
                    : null,
                onHorizontalDragUpdate: widget.enabled
                    ? (d) {
                        if (!_dragging) return;
                        setState(() => _dx = (_dx + d.delta.dx).clamp(0, max));
                      }
                    : null,
                onHorizontalDragEnd: widget.enabled
                    ? (_) {
                        final ok = _dragging && _dx >= max * 0.8;
                        setState(() {
                          _dx = 0;
                          _dragging = false;
                        });
                        if (ok) widget.onConfirm();
                      }
                    : null,
                onHorizontalDragCancel: () => setState(() {
                  _dx = 0;
                  _dragging = false;
                }),
                child: Container(
                  width: h,
                  height: h,
                  decoration: BoxDecoration(
                    color: widget.enabled ? AppColors.primary : AppColors.line,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.chevron_right,
                      size: 32, color: AppColors.onPrimary),
                ),
              ),
            ),
          ]),
        ),
      );
    });
  }
}
