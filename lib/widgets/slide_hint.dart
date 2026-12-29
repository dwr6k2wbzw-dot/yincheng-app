import 'package:flutter/material.dart';

import '../theme.dart';

/// 左右滑的一排，右邊還有東西：淡出、加一個「›」。
/// 原本最右邊那顆剛好切在價錢上（「布丁 +10」只看到「布丁 +」），看不出要加多少、也看不出可以滑（實測 2026-12-30）
class SlideHint extends StatefulWidget {
  const SlideHint({super.key, required this.child});
  final Widget child;
  @override
  State<SlideHint> createState() => _SlideHintState();
}

class _SlideHintState extends State<SlideHint> {
  bool _more = false;

  bool _look(ScrollMetrics m) {
    final more = m.axis == Axis.horizontal && m.extentAfter > 4;
    if (more != _more) {
      // 量好大小的當下不能重畫，等這一格畫完
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && more != _more) setState(() => _more = more);
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => _look(n.metrics),
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) => _look(n.metrics),
          child: Stack(children: [
            ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => LinearGradient(
                colors: [Colors.black, Colors.black, _more ? Colors.transparent : Colors.black],
                stops: [0, r.width <= 56 ? 0 : 1 - 56 / r.width, 1],
              ).createShader(r),
              child: widget.child,
            ),
            if (_more)
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Icon(Icons.chevron_right, key: const Key('slide-more'), color: AppColors.primary, semanticLabel: '右邊還有'),
                ),
              ),
          ]),
        ),
      );
}
