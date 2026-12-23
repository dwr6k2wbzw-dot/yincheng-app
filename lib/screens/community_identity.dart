import 'dart:math' as math;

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
      // 有「編輯」的時候留高一點，街景才不會疊到那顆按鈕（老闆 2026-12-23）
      child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: onEdit == null ? 0 : 172),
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
                  child: Text([if (card.shortArea.isNotEmpty) card.shortArea, if (card.kind.isNotEmpty) card.kindLabel].join('　'),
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
      ])),
    );
  }
}

/// 加入前那一頁的街景：這一區有幾家店就點亮幾間（最多畫四間），最右邊是你的店、掛著一盞燈等你點（老闆 2026-12-23）
class CommunityStreet extends StatelessWidget {
  const CommunityStreet({super.key, required this.lit});
  final int lit;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          height: 156,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.line),
            gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [AppColors.card, Color.alphaBlend(AppColors.primary.withValues(alpha: .10), AppColors.card)]),
          ),
          clipBehavior: Clip.antiAlias,
          child: CustomPaint(
              size: Size.infinite, painter: _Street(lit: math.min(lit, 4), accent: AppColors.primary, text: AppColors.text)),
        ),
      );
}

class _Street extends CustomPainter {
  const _Street({required this.lit, required this.accent, required this.text});
  final int lit;
  final Color accent;
  final Color text;

  @override
  void paint(Canvas canvas, Size size) {
    const n = 5;
    final base = size.height - 30; // 地面
    const gap = 8.0, side = 18.0;
    final w = math.min((size.width - side * 2 - gap * (n - 1)) / n, 74.0);
    final left = (size.width - w * n - gap * (n - 1)) / 2;
    const heights = [76.0, 94.0, 68.0, 86.0, 80.0];
    final ground = Paint()
      ..color = accent.withValues(alpha: .35)
      ..strokeWidth = 1.2;
    for (var i = 0; i < n; i++) {
      final mine = i == n - 1;
      _house(canvas, Rect.fromLTWH(left + i * (w + gap), base - heights[i], w, heights[i]), on: i < lit, mine: mine, shape: i);
    }
    canvas.drawLine(Offset(left - 10, base), Offset(left + n * w + (n - 1) * gap + 10, base), ground);
    final label = TextPainter(
        text: TextSpan(text: '你的店', style: AppFont.base.copyWith(color: text, fontSize: AppType.caption, fontWeight: FontWeight.w600)),
        textDirection: TextDirection.ltr)
      ..layout();
    label.paint(canvas, Offset(left + (n - 1) * (w + gap) + (w - label.width) / 2, base + 8));
  }

  void _house(Canvas canvas, Rect r, {required bool on, required bool mine, required int shape}) {
    final pen = Paint()
      ..color = mine ? accent : accent.withValues(alpha: on ? .75 : .28)
      ..style = PaintingStyle.stroke
      ..strokeWidth = mine ? 1.6 : 1.1;
    final glass = Paint()
      ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [accent.withValues(alpha: .85), accent.withValues(alpha: .35)]).createShader(r);
    // 亮著的店：騎樓前面有一片光
    if (on) {
      canvas.drawOval(
          Rect.fromCenter(center: Offset(r.center.dx, r.bottom), width: r.width * 1.1, height: 14),
          Paint()
            ..color = accent.withValues(alpha: .22)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
    }
    void line(double x, double y, double x2, double y2) => canvas.drawLine(Offset(x, y), Offset(x2, y2), pen);
    Path arch(double x, double y, double w, double h) => Path()
      ..moveTo(x, y + h)
      ..lineTo(x, y + w / 2)
      ..arcToPoint(Offset(x + w, y + w / 2), radius: Radius.circular(w / 2))
      ..lineTo(x + w, y + h)
      ..close();
    // 屋身、屋簷
    canvas.drawRect(r, pen);
    line(r.left - 2, r.top, r.right + 2, r.top);
    line(r.left, r.top + 5, r.right, r.top + 5);
    // 山牆：三種輪流，街屋才不會長得一樣
    final cx = r.center.dx, top = r.top;
    if (shape % 3 == 1) {
      canvas.drawPath(
          Path()
            ..moveTo(cx - r.width * .28, top)
            ..quadraticBezierTo(cx, top - 18, cx + r.width * .28, top),
          pen);
      canvas.drawCircle(Offset(cx, top - 3.5), 2.4, pen);
    } else if (shape % 3 == 2) {
      canvas.drawPath(
          Path()
            ..moveTo(cx - r.width * .24, top)
            ..lineTo(cx, top - 10)
            ..lineTo(cx + r.width * .24, top),
          pen);
    }
    // 二樓三扇拱窗
    final floor = top + r.height * .46, unit = (r.width - 12) / 3, winH = r.height * .46 - 17;
    for (var i = 0; i < 3; i++) {
      final a = arch(r.left + 6 + i * unit + 1.5, top + 11, unit - 3, winH);
      if (on) canvas.drawPath(a, glass);
      canvas.drawPath(a, pen);
    }
    line(r.left, floor, r.right, floor);
    line(r.left, floor + 4, r.right, floor + 4);
    // 一樓騎樓：兩個大拱
    final doorW = (r.width - 14) / 2, doorTop = floor + 9;
    for (var i = 0; i < 2; i++) {
      final a = arch(r.left + 5 + i * (doorW + 4), doorTop, doorW, r.bottom - doorTop);
      if (on) canvas.drawPath(a, glass);
      canvas.drawPath(a, pen);
    }
    // 你的店：門口掛一盞燈
    if (mine) {
      final c = Offset(cx, floor + 12);
      canvas.drawCircle(
          c,
          16,
          Paint()
            ..color = accent.withValues(alpha: .35)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
      canvas.drawLine(Offset(cx, floor + 4), Offset(cx, floor + 7), pen);
      canvas.drawOval(Rect.fromCenter(center: c, width: 11, height: 12), Paint()..color = accent);
    }
  }

  @override
  bool shouldRepaint(_Street old) => old.lit != lit || old.accent != accent || old.text != text;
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
