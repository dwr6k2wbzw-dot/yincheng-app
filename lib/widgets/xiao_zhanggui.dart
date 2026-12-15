import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// 小掌櫃（老闆 2026-12-15「小小的掌櫃人 logo 人，坐在辦公椅上打電腦」）：公版 AI 客服開場的小動畫。
///
/// 掌櫃的 logo 就是人：紅色印章圓點是頭、上面那一橫是肩膀、櫃子是身體（中間那一小橫是抽屜）。
/// 側面坐在辦公椅上，對著螢幕打字，螢幕上的字一行一行打出來、往上捲。
/// 只畫線條（照主題的 [AppColors.primary]），深色、淺色主題都看得清楚。
///
/// - 打 [loops] 輪（每輪約 5 秒）就停在打完一行、游標亮著的那一格；點一下再打一次。
///   一直動會搶走開場問題的注意力，也比較耗電。
/// - 系統「減少動態效果」打開時不動，只畫停住的那一格。
class XiaoZhanggui extends StatefulWidget {
  const XiaoZhanggui({super.key, this.width = 120, this.loops = 3});

  /// 寬度（高度照 5:4）
  final double width;

  /// 打幾輪就停
  final int loops;

  @override
  State<XiaoZhanggui> createState() => _XiaoZhangguiState();
}

class _XiaoZhangguiState extends State<XiaoZhanggui>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: _loop * widget.loops.clamp(1, 20));
  bool _reduce = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_reduce) {
      _c.value = 1; // 停住的那一格
    } else if (!_c.isAnimating && _c.value == 0) {
      _c.forward();
    }
  }

  void _replay() {
    if (_reduce || _c.isAnimating) return;
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.width;
    return ExcludeSemantics(
      child: GestureDetector(
        onTap: _replay,
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size(w, w * _h / _w),
            painter: _Painter(
              anim: _c,
              total: widget.loops.clamp(1, 20),
              ink: AppColors.primary,
              soft: AppColors.muted,
            ),
          ),
        ),
      ),
    );
  }
}

// ── 時間 ──
const _lineSec = 0.82; // 打一行
const _lines = 6; // 一輪六行（行寬照這六種輪流，所以一輪接一輪看不出接縫）
const _loop = Duration(milliseconds: 820 * _lines);
const _scrollSec = 0.2; // 新的一行開始：前面的字往上捲
const _typeFrom = 0.14, _typeTo = 0.6; // 這一段打字；之後游標閃
const _keys = 7; // 一行敲幾下

/// UI 的強 ease-out（不用內建的 easeOut，太軟）
const _easeOut = Cubic(0.23, 1, 0.32, 1);

// 畫在 120×96 的格子裡，再縮放
const double _w = 120, _h = 96;

/// 掌櫃 logo 的印章紅（跟 assets/logos/zhanggui.png 同一個紅）
const _seal = Color(0xFFB22C20);

/// 每一行的長度（佔螢幕可寫寬度的比例）和縮排，像在寫一段說明
const _widths = [0.92, 0.62, 0.78, 0.46, 0.84, 0.54];
const _indents = [0.0, 0.16, 0.16, 0.0, 0.16, 0.0];

class _Painter extends CustomPainter {
  _Painter(
      {required this.anim,
      required this.total,
      required this.ink,
      required this.soft})
      : super(repaint: anim);
  final Animation<double> anim;
  final int total;
  final Color ink, soft;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / _w, size.height / _h);
    final done = anim.value >= 1;
    // 全部時間 → 這一輪的第幾秒；停住時停在最後一行打完、游標亮著
    final all = anim.value * total * _lines * _lineSec;
    final t = done ? _lines * _lineSec - 0.01 : all % (_lines * _lineSec);
    final k = (t / _lineSec).floor(); // 正在打第幾行
    final f = t - k * _lineSec; // 這一行開始了幾秒
    final typing = ((f - _typeFrom) / (_typeTo - _typeFrom)).clamp(0.0, 1.0);
    final step = (typing * _keys).floor(); // 敲到第幾下
    final keying = !done && typing > 0 && typing < 1;

    Paint stroke(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final chair = stroke(soft.withValues(alpha: 0.75), 1.8);
    final body = stroke(ink, 2.4);

    // ── 桌子、螢幕、鍵盤（在人的右邊）──
    canvas.drawLine(const Offset(70, 57.5), const Offset(108, 57.5), chair); // 桌面
    canvas.drawLine(const Offset(103, 57.5), const Offset(103, 86), chair); // 桌腳
    const screen = Rect.fromLTRB(80, 27, 106, 47);
    final rscreen = RRect.fromRectAndRadius(screen, const Radius.circular(2.5));
    canvas.drawRRect(rscreen, Paint()..color = ink.withValues(alpha: 0.10));
    canvas.drawRRect(rscreen, stroke(ink, 1.8));
    canvas.drawLine(const Offset(93, 47), const Offset(93, 55.6), stroke(ink, 1.8)); // 支架
    canvas.drawLine(const Offset(88, 55.6), const Offset(98, 55.6), stroke(ink, 1.8));
    canvas.drawLine(const Offset(73, 55.6), const Offset(85, 55.6),
        stroke(ink.withValues(alpha: 0.7), 1.8)); // 鍵盤

    // 螢幕上的字：一行一行打，新的一行開始時往上捲
    canvas.save();
    canvas.clipRRect(rscreen.deflate(1.6));
    final text = stroke(ink.withValues(alpha: 0.85), 1.6);
    const left = 84.0, maxW = 18.0, baseY = 42.0, lh = 4.5;
    final s = done ? 0.0 : 1 - _easeOut.transform((f / _scrollSec).clamp(0.0, 1.0));
    for (var j = k - 3; j <= k; j++) {
      final y = baseY + (j - k + s) * lh;
      final i = j % _lines;
      final x0 = left + _indents[i] * maxW;
      final full = _widths[i] * (maxW - _indents[i] * maxW);
      final len = j < k ? full : full * (done ? 1 : step / _keys);
      if (len > 0.3) canvas.drawLine(Offset(x0, y), Offset(x0 + len, y), text);
      if (j == k) {
        // 游標：打字時跟著字，打完閃（停住時一直亮著）
        final blinkOn = done || keying || ((f * 3.2).floor() % 2 == 0);
        if (blinkOn) {
          final cx = x0 + len + (len > 0.3 ? 1.6 : 0);
          canvas.drawLine(Offset(cx, y - 1.6), Offset(cx, y + 1.6),
              stroke(ink, 1.3));
        }
      }
    }
    canvas.restore();

    // ── 辦公椅（在人的後面、下面）──
    final back = Path()
      ..moveTo(29, 44)
      ..quadraticBezierTo(26.5, 57, 29.5, 70);
    canvas.drawPath(back, chair); // 椅背
    canvas.drawLine(const Offset(29.5, 70), const Offset(61, 70), chair); // 椅墊
    canvas.drawLine(const Offset(46, 70), const Offset(46, 81), chair); // 氣壓棒
    canvas.drawLine(const Offset(36, 82), const Offset(56, 82), chair); // 椅腳
    final wheel = Paint()..color = soft.withValues(alpha: 0.75);
    for (final x in const [36.5, 46.0, 55.5]) {
      canvas.drawCircle(Offset(x, 84.4), 1.5, wheel);
    }

    // ── 小掌櫃：logo 的櫃子是身體 ──
    // 腿：從身體前面伸出來，坐著
    canvas.drawPath(
        Path()
          ..moveTo(57, 66)
          ..lineTo(67, 66.5)
          ..lineTo(67.5, 85),
        stroke(ink.withValues(alpha: 0.85), 2.1));
    canvas.drawLine(const Offset(67.5, 85), const Offset(71.5, 85),
        stroke(ink.withValues(alpha: 0.85), 2.1)); // 腳
    // 身體（櫃子）＋抽屜那一橫
    canvas.drawRect(const Rect.fromLTRB(35, 46, 58, 67), body);
    canvas.drawLine(const Offset(43.5, 53.5), const Offset(49.5, 53.5), body);

    // 頭會跟著打字輕輕點
    final bob = done ? 0.0 : 0.45 * math.sin(2 * math.pi * f / _lineSec);
    // 肩膀（logo 上面那一橫），比身體寬
    canvas.drawLine(Offset(31.5, 41.5 + bob * 0.3), Offset(61.5, 41.5 + bob * 0.3), body);

    // 兩隻手：後面那隻淡一點，輪流敲鍵盤
    final down = keying && step.isEven;
    final up = keying && step.isOdd;
    _arm(canvas, stroke(ink.withValues(alpha: 0.45), 2.0), 0, up ? 1.3 : 0);
    _arm(canvas, stroke(ink, 2.0), 2.2, down ? 1.3 : 0);

    // 頭：印章紅的圓點
    canvas.drawCircle(Offset(46.5, 33.2 + bob), 4.8, Paint()..color = _seal);
  }

  /// 手：肩膀前端 → 手肘 → 放在鍵盤上；[dx] 前後錯開，[tap] 敲下去多少
  void _arm(Canvas canvas, Paint p, double dx, double tap) {
    canvas.drawPath(
        Path()
          ..moveTo(59 + dx * 0.4, 43)
          ..lineTo(66 + dx * 0.5, 51.5)
          ..lineTo(74.5 + dx, 53.4 + tap * 0.6),
        p);
    canvas.drawCircle(Offset(75.5 + dx, 53.6 + tap * 0.8), 1.3,
        Paint()..color = p.color);
  }

  @override
  bool shouldRepaint(_Painter o) =>
      o.ink != ink || o.soft != soft || o.total != total || o.anim != anim;
}
