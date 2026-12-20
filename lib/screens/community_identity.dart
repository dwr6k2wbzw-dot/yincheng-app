import 'package:flutter/material.dart';
import '../theme.dart';
import '../data/community.dart';

/// 直接以公開名片欄位繪製，私有店務資訊不進預覽。
class CommunityIdentity extends StatelessWidget {
  const CommunityIdentity({super.key, required this.card, this.preview = false, this.onEdit});
  final CommunityCard card;
  final bool preview;
  final VoidCallback? onEdit;
  @override
  Widget build(BuildContext context) {
    final accent = AppColors.primary;
    final name = card.name.trim();
    final intro = card.intro?.trim() ?? '';
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.withValues(alpha: .45)),
        gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color.alphaBlend(accent.withValues(alpha: .12), AppColors.card), AppColors.card, AppColors.cardHigh]),
      ),
      child: Stack(children: [
        Positioned(
            right: 0,
            bottom: 0,
            child: ClipRRect(
                borderRadius: const BorderRadius.only(bottomRight: Radius.circular(20)),
                child: CustomPaint(size: const Size(144, 112), painter: _Arcade(accent.withValues(alpha: .38))))),
        Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 18, 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Icon(Icons.storefront_outlined, size: 18, color: accent),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(preview ? '名片預覽' : '公開名片',
                        style: TextStyle(color: accent, fontSize: 13, letterSpacing: 1.8, fontWeight: FontWeight.w600))),
                if (onEdit != null) TextButton(key: const Key('community-edit'), onPressed: onEdit, child: const Text('編輯')),
              ]),
              const SizedBox(height: 8),
              Padding(
                  padding: const EdgeInsets.only(right: 65),
                  child:
                      Text(name.isEmpty ? '你的店名' : name, style: const TextStyle(fontSize: 24, height: 1.3, fontWeight: FontWeight.w600))),
              const SizedBox(height: 6),
              Padding(
                  padding: const EdgeInsets.only(right: 108),
                  child: Text([if (card.shortArea.isNotEmpty) card.shortArea, card.kindLabel].join('　'),
                      style: TextStyle(color: Color.lerp(AppColors.muted, AppColors.text, .42), height: 1.5))),
              if (intro.isNotEmpty) ...[
                const SizedBox(height: 14),
                Padding(padding: const EdgeInsets.only(right: 120), child: Text(intro, style: const TextStyle(height: 1.5, fontSize: 14))),
              ],
              if (card.hours != null || card.ig != null) ...[
                const SizedBox(height: 10),
                Padding(
                    padding: const EdgeInsets.only(right: 120),
                    child: Text([if (card.hours != null) '營業 ${card.hours}', if (card.ig != null) 'IG @${card.ig}'].join('\n'),
                        style: TextStyle(height: 1.6, fontSize: 13, color: Color.lerp(AppColors.muted, AppColors.text, .42)))),
              ],
            ])),
      ]),
    );
  }
}

/// 以圓拱騎樓、窗櫺與雨棚構成的線刻街景。
class _Arcade extends CustomPainter {
  const _Arcade(this.tint);
  final Color tint;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = tint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.05;
    void line(double x, double y, double x2, double y2) => canvas.drawLine(Offset(x, y), Offset(x2, y2), pen);
    void arc(double x, double y, double w, double h) {
      final path = Path()
        ..moveTo(x, y + h)
        ..lineTo(x, y + w / 2)
        ..arcToPoint(Offset(x + w, y + w / 2), radius: Radius.circular(w / 2))
        ..lineTo(x + w, y + h);
      canvas.drawPath(path, pen);
    }

    for (final (x, y, w) in [(12.0, 66.0, 34.0), (46.0, 35.0, 54.0), (100.0, 54.0, 46.0)]) {
      line(x, y, x, 112);
      line(x, y, x + w, y);
      line(x, y + 4, x + w, y + 4);
      line(x, y + 9, x + w, y + 9);
      final unit = (w - 8) / 3;
      for (int i = 0; i < 3; i++) {
        final left = x + 5 + i * unit;
        arc(left, y + 13, unit - 3, 18);
        line(left, y + 31, left + unit - 3, y + 31);
        line(left + unit / 2 - 1.5, y + 16, left + unit / 2 - 1.5, y + 31);
      }
      if (y < 60) {
        line(x, y + 35, x + w, y + 35);
        line(x, y + 39, x + w, y + 39);
        for (int i = 0; i < 2; i++) {
          arc(x + 4 + i * (w / 2 - 1), y + 42, w / 2 - 7, 70 - y);
        }
      }
    }
    canvas.drawPath(
        Path()
          ..moveTo(50, 35)
          ..lineTo(50, 30)
          ..lineTo(59, 30)
          ..quadraticBezierTo(73, 10, 87, 30)
          ..lineTo(96, 30)
          ..lineTo(96, 35),
        pen);
    canvas.drawCircle(const Offset(73, 29), 3, pen);
    canvas.drawCircle(const Offset(118, 22), 12, pen);
    line(102, 28, 141, 28);
    line(111, 32, 136, 32);
    line(23, 53, 39, 53);
    line(30, 49, 44, 49);
  }

  @override
  bool shouldRepaint(_Arcade oldDelegate) => tint != oldDelegate.tint;
}
