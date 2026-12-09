import 'package:flutter/material.dart';

import '../theme.dart';

/// 名稱和金額中間的點點線（像菜單的價目），眼睛順著點走不會對錯行（老闆 2026-12-09：帳務的月結廠商）。
/// 放在 Row 裡的 Expanded 位置；點畫在字的下緣附近，名稱多長都會自己補滿中間。
class DotLeader extends StatelessWidget {
  const DotLeader({super.key, this.gap = 8});

  /// 兩頭和字之間留的空
  final double gap;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: gap),
          child: SizedBox(
            height: 14,
            child: CustomPaint(
                painter: _DotsPainter(AppColors.muted.withValues(alpha: 0.55))),
          ),
        ),
      );
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const step = 6.0, r = 1.0;
    final paint = Paint()..color = color;
    final y = size.height - r - 1;
    // 從右邊往左排，金額那一頭的點對齊
    for (var x = size.width - r; x >= r; x -= step) {
      canvas.drawCircle(Offset(x, y), r, paint);
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.color != color;
}

/// 一列「名稱 ·········· 後面的字」：名稱最寬佔這一列的 [nameMax]（太長加…），中間點點補滿
class LeaderRow extends StatelessWidget {
  const LeaderRow({super.key, required this.name, required this.trailing, this.nameMax = 0.55});
  final Widget name;
  final List<Widget> trailing;
  final double nameMax;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => Row(children: [
          ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * nameMax), child: name),
          const Expanded(child: DotLeader()),
          ...trailing,
        ]),
      );
}
