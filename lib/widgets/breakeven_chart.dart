import 'package:flutter/material.dart';

import '../config.dart';
import '../theme.dart';
import 'format.dart';

/// 總覽「本月營收」圖（老闆 2026-12-06 選 A 案）：金色累計線＋打平、營業額目標兩條水平虛線（ops 0206）。
/// 線旁寫名稱和金額，累計線越過打平線的那天標「M/D 過打平」、到營業額目標的那天標「M/D 達營業額目標」。
/// 沒設打平、營業額目標時只畫累計線（和上月淡線），跟原本一樣。顏色、間距照美工 12/6 的意見。

/// 累計線第一次到 [line] 的那天（1 起算）；還沒到、沒設＝null。
/// 跟金額下面的 [targetGapText] 用同一個取整（差額取整數元 ≤ 0 才算到），差半元時兩邊才不會一個說到、一個說還差 1 元
int? breakevenCrossDay(List<double> cumulative, double? line) {
  if (line == null || line <= 0) return null;
  for (var i = 0; i < cumulative.length; i++) {
    if ((line - cumulative[i]).round() <= 0) return i + 1;
  }
  return null;
}

/// [month] 這個月是不是已經過完：[today] 要傳台北時間（taipeiNow），手機在國外時才不會早一天、晚一天
bool isMonthEnded(DateTime month, DateTime today) =>
    !DateTime(month.year, month.month + 1).isAfter(DateTime(today.year, today.month, today.day));

/// 金額下面那句（老闆 2026-12-06 21:06 起，右上角留給較上月同期）：還沒到「距營業額目標還差 NT$ xx」、到了「超過營業額目標 NT$ xx」（老闆 2026-12-06 20:08 從「營業額目標」改名；下面另有每月營收目標的進度條）；已經結束的月份前面加「整月」。沒設目標＝null
String? targetGapText({required double revenue, required double? target, required bool monthEnded, String sign = 'NT\$ '}) {
  if (target == null) return null;
  final gap = (target - revenue).round();
  final amount = '$sign${money.format(gap.abs())}';
  final pre = monthEnded ? '整月' : '';
  if (gap == 0) return '$pre剛好達到營業額目標';
  return gap > 0 ? '$pre距營業額目標還差 $amount' : '$pre超過營業額目標 $amount';
}

/// 公版金額下面那一行：目標、達成、還差（或超過）濃縮成一句（unslop 檢查，老闆 2026-12-10）
/// 例：「目標 $480,000・達成 35.4%・還差 $309,970」；已經結束的月份「整月達成」
String? targetSummaryText({required double revenue, required double? target, required bool monthEnded}) {
  if (target == null) return null;
  final gap = (target - revenue).round();
  final rate = target == 0 ? '' : '・${monthEnded ? '整月' : ''}達成 ${pct(revenue / target)}';
  final tail = gap == 0 ? '・剛好達到' : (gap > 0 ? '・還差 ${ntd(gap)}' : '・超過 ${ntd(-gap)}');
  return '目標 ${ntd(target)}$rate$tail';
}

/// 達標金點離過打平圈太近（例如月初第一天同時跨過兩條線）就往旁邊挪，兩個記號都看得到
Offset separateMarker(Offset ring, Offset dot, double width, {double gap = 9}) {
  if ((dot - ring).distance >= gap) return dot;
  final right = ring.dx + gap;
  return Offset(right <= width ? right : ring.dx - gap, dot.dy);
}

class BreakevenChart extends StatelessWidget {
  const BreakevenChart({
    super.key,
    required this.month,
    required this.cumulative,
    required this.daysInMonth,
    this.prevCumulative = const [],
    this.breakeven,
    this.breakevenAuto = false,
    this.target,
    this.onTapTarget,
  });

  final DateTime month;
  final List<double> cumulative; // 本月 1 日到最後有資料那天的累計（含活動收入）
  final List<double> prevCumulative; // 上個月整月累計（有打平、目標線時不畫）
  final int daysInMonth;
  final double? breakeven, target;
  /// 打平是 App 自動算的（ops 0207；店裡沒手填）：線旁寫「打平（自動）」，手填的寫「打平（手動）」
  final bool breakevenAuto;
  /// 過打平那天的字。公版、打平是自動算的：寫「達估算打平點」，看得出是估的（老闆 2026-12-17）；其他照舊
  String _crossLabel(int cross) =>
      AppConfig.selfSignup && breakevenAuto ? '${month.month}/$cross 達估算打平點' : '${month.month}/$cross 過打平';
  String get _breakevenLabel => '打平（${breakevenAuto ? '自動' : '手動'}）${money.format(breakeven)}';
  /// 點金色營業額目標線或旁邊的字＝直接改目標（老闆 2026-12-06 20:16）；null＝不能點
  final VoidCallback? onTapTarget;
  static const wideWidth = 520.0; // 圖寬到這個就算電腦版

  bool get hasLines => breakeven != null || target != null;

  static const _breakevenDash = Color(0xFF5A5650);
  static const _axis = Color(0xFF6B665E);
  static const _fs = 11.0, _lh = 1.2; // 線旁的字 11px
  static const _gap = 4.0; // 字的底線離虛線 4px
  static const _axisH = 14.0; // 下面日期留的高度

  @override
  Widget build(BuildContext context) {
    final cross = breakevenCrossDay(cumulative, breakeven);
    final reach = breakevenCrossDay(cumulative, target);
    final style = TextStyle(fontSize: _fs, height: _lh, color: AppColors.muted, fontFeatures: tabular);
    final mark = style.copyWith(color: AppColors.primary, fontWeight: AppFont.label);
    return Semantics(
      label: [
        '本月累計 ${money.format(cumulative.isEmpty ? 0 : cumulative.last)}',
        if (breakeven != null) _breakevenLabel,
        if (target != null) '營業額目標 ${money.format(target)}',
        if (cross != null) _crossLabel(cross),
        if (reach != null) '${month.month}/$reach 達營業額目標',
      ].join('，'),
      child: LayoutBuilder(
        builder: (context, c) {
          // 有線時：卡片寬（電腦版）高 140、手機 104（美工）
          final h = !hasLines ? 56.0 : (c.maxWidth >= wideWidth ? 140.0 : 104.0);
          final s = _Scale(this, Size(c.maxWidth, h));
          final scaler = MediaQuery.textScalerOf(context);
          final labels = _placeLabels(
              s, cross, reach, DefaultTextStyle.of(context).style.merge(style), DefaultTextStyle.of(context).style.merge(mark), scaler);
          return SizedBox(
            height: h,
            width: double.infinity,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(child: CustomPaint(painter: _Painter(this, s, cross, reach))),
                // 目標線上下各 12px 都算點到（手機手指點得到）；字疊在上面，點字也一樣
                if (onTapTarget != null && target != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: s.y(target!) - 12,
                    height: 24,
                    child: _tapTarget(const Key('target-line'), const SizedBox.expand()),
                  ),
                for (final l in labels)
                  Positioned(
                      left: l.rect.left,
                      top: l.rect.top,
                      child: onTapTarget != null && target != null && l.text == _targetLabel
                          ? _tapTarget(const Key('target-label'), Text(l.text, style: l.style, textScaler: scaler))
                          : Text(l.text, style: l.style, textScaler: scaler)),
                if (hasLines) ...[
                  Positioned(left: 0, bottom: 0, child: Text('${month.month}/1', style: style.copyWith(fontSize: 10, color: _axis))),
                  Positioned(
                      right: 0, bottom: 0, child: Text('${month.month}/$daysInMonth', style: style.copyWith(fontSize: 10, color: _axis))),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  String get _targetLabel => '營業額目標 ${money.format(target)}';

  Widget _tapTarget(Key key, Widget child) => Semantics(
        button: true,
        label: '改營業額目標',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(key: key, behavior: HitTestBehavior.opaque, onTap: onTapTarget, child: child),
        ),
      );

  /// 線旁的字一個一個放：每個字有幾個候選位置（照順序試），跟已經放好的字重疊就換下一個，都不行才用第一個。
  /// 線的名稱放線上方左邊（打平放不下改右邊、再改線下方）。
  /// 「M/D 過打平」「M/D 達營業額目標」：累計線過了那條線之後在線上方、之前在線下方，交點的右下和左上是空的，
  /// 先試這兩個地方，才不會壓到金線；同一天過兩條線、兩條線很近時也錯得開（審查 P2）
  List<({String text, TextStyle style, Rect rect})> _placeLabels(
      _Scale s, int? cross, int? reach, TextStyle style, TextStyle mark, TextScaler scaler) {
    final w = s.size.width;
    final placed = <({String text, TextStyle style, Rect rect})>[];
    // 字會不會被線劃過：金色的累計線，或另一條虛線（兩條線只差一行字高時，打平的字放在線上方會被目標線劃過）
    final dashes = [if (target != null) s.y(target!), if (breakeven != null) s.y(breakeven!)];
    bool struck(Rect r) => s.crosses(cumulative, r) || dashes.any((y) => y > r.top - 1 && y < r.bottom + 1);
    Size measure(String t, TextStyle st) =>
        (TextPainter(text: TextSpan(text: t, style: st), textDirection: TextDirection.ltr, textScaler: scaler)..layout()).size;
    // 候選位置：(x 錨點, 字在錨點左邊?, 字在線上方?)
    void put(String text, TextStyle st, double lineY, List<(double, bool, bool)> spots, {bool isMark = false}) {
      final size = measure(text, st);
      // row 1＝再離線遠一行（前面的位置都被占走時才用），要在圖的範圍裡
      Rect at((double, bool, bool) p, int row) {
        final (x, left, above) = p;
        final l = (left ? x - size.width : x).clamp(0.0, (w - size.width).clamp(0.0, w));
        final off = _gap + row * (size.height + 6);
        return Rect.fromLTWH(l, above ? lineY - off - size.height : lineY + off, size.width, size.height);
      }

      final inside = [
        for (final row in [0, 1])
          [for (final p in spots) at(p, row)].where((r) => r.top >= 0 && r.bottom <= s.baseline).toList(),
      ];
      // 先挑沒有線穿過去的位置（第 5 批：「打平 226,884」的數字被累計線劃過）。
      // 線的名稱要貼著自己那條線，所以同一行優先；過線那天的字離遠一行也看得懂，先求不被劃過
      final free = [
        for (final rects in inside) rects.where((r) => !placed.any((o) => o.rect.inflate(2).overlaps(r))).toList(),
      ];
      Rect? clear(int row) => free[row].where((r) => !struck(r)).firstOrNull;
      final pick = (isMark
              ? clear(0) ?? clear(1) ?? free[0].firstOrNull ?? free[1].firstOrNull
              : clear(0) ?? free[0].firstOrNull ?? clear(1) ?? free[1].firstOrNull) ??
          [...inside[0], ...inside[1], at(spots.first, 0)].first;
      placed.add((text: text, style: st, rect: pick));
    }

    if (target != null) {
      put(_targetLabel, style.copyWith(color: AppColors.primary), s.y(target!), [(0, false, true), (w, true, true)]);
    }
    if (breakeven != null) {
      put(_breakevenLabel, style, s.y(breakeven!),
          [(0, false, true), (w, true, true), (0, false, false), (w, true, false)]);
    }
    if (cross != null) {
      final x = s.crossX(cumulative, breakeven!, cross);
      final below = (x + 6, false, false), above = (x - 6, true, true);
      put(_crossLabel(cross), mark, s.y(breakeven!),
          x > w * 0.7 ? [above, below, (x - 6, true, false)] : [below, above, (x + 6, false, true)], isMark: true);
    }
    if (reach != null) {
      final x = s.crossX(cumulative, target!, reach);
      final above = (x - 6, true, true), below = (x + 6, false, false);
      put('${month.month}/$reach 達營業額目標', mark, s.y(target!),
          x > w * 0.45 ? [above, below, (x + 6, false, true)] : [below, above, (x - 6, true, false)], isMark: true);
    }
    return placed;
  }
}

class _Scale {
  _Scale(BreakevenChart c, this.size)
      : days = c.daysInMonth,
        top = c.hasLines ? 0 : 3,
        bottom = c.hasLines ? BreakevenChart._axisH : 3,
        maxV = _max(c);
  final Size size;
  final int days;
  final double top, bottom, maxV;

  /// 有線時：最上面＝max(較高那條線 ×1.25, 累計 ×1.08)，線上方的字才放得下；沒線時照原本（本月、上月最大值）
  static double _max(BreakevenChart c) {
    double most(Iterable<double> v) => v.fold<double>(0, (a, b) => b > a ? b : a);
    if (!c.hasLines) return most([...c.cumulative, ...c.prevCumulative]);
    final line = most([if (c.breakeven != null) c.breakeven!, if (c.target != null) c.target!]);
    final cum = most(c.cumulative);
    return line * 1.25 > cum * 1.08 ? line * 1.25 : cum * 1.08;
  }

  double get baseline => size.height - bottom;
  double x(int i) => days <= 1 ? 0.0 : size.width * i / (days - 1);

  /// 累計線跟水平線的交點 x（在前一天和那一天之間照比例內插）
  double crossX(List<double> v, double line, int day) {
    final i = day - 1;
    if (i == 0 || v[i] == v[i - 1]) return x(i);
    return x(i - 1) + (x(i) - x(i - 1)) * ((line - v[i - 1]) / (v[i] - v[i - 1])).clamp(0.0, 1.0);
  }

  double y(double v) => maxV <= 0 ? baseline : baseline - (baseline - top) * v / maxV;

  /// 累計線有沒有穿過 [r]（一段一段看：那一段在 r 的左右範圍裡，高度有沒有碰到 r）
  bool crosses(List<double> v, Rect r) {
    for (var i = 1; i < v.length; i++) {
      final x0 = x(i - 1), x1 = x(i), y0 = y(v[i - 1]), y1 = y(v[i]);
      final l = x0 > r.left ? x0 : r.left, rr = x1 < r.right ? x1 : r.right;
      if (l > rr || x1 <= x0) continue;
      double at(double px) => y0 + (y1 - y0) * (px - x0) / (x1 - x0);
      final a = at(l), b = at(rr);
      final hi = a < b ? a : b, lo = a < b ? b : a;
      if (lo >= r.top - 1 && hi <= r.bottom + 1) return true;
    }
    return false;
  }
}

class _Painter extends CustomPainter {
  _Painter(this.c, this.s, this.cross, this.reach);
  final BreakevenChart c;
  final _Scale s;
  final int? cross, reach;

  /// 畫的時候的配色：切深淺色時資料沒變（月初還沒營收）也要重畫（程式審查 2026-12-08）
  final StorePalette palette = AppColors.p;

  @override
  void paint(Canvas canvas, Size size) {
    final base = s.baseline.roundToDouble() - 0.5;
    canvas.drawLine(Offset(0, base), Offset(size.width, base), Paint()..color = AppColors.line);
    if (s.maxV <= 0) return;
    void dashed(double v, Color color) {
      final y = s.y(v).roundToDouble() + 0.5; // 對齊像素，1px 線才不會糊
      final p = Paint()
        ..color = color
        ..strokeWidth = 1;
      for (var x = 0.0; x < size.width; x += 6) {
        canvas.drawLine(Offset(x, y), Offset((x + 3).clamp(0, size.width), y), p);
      }
    }

    if (c.breakeven != null) dashed(c.breakeven!, BreakevenChart._breakevenDash);
    if (c.target != null) dashed(c.target!, AppColors.primary.withValues(alpha: 0.55));

    Path path(List<double> v) {
      final p = Path();
      for (var i = 0; i < v.length; i++) {
        i == 0 ? p.moveTo(s.x(i), s.y(v[i])) : p.lineTo(s.x(i), s.y(v[i]));
      }
      return p;
    }

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (!c.hasLines && c.prevCumulative.isNotEmpty) {
      // 上月用上個月自己的天數排滿寬度（跟原本一樣）
      final p = Path();
      final n = c.prevCumulative.length;
      for (var i = 0; i < n; i++) {
        final x = n <= 1 ? 0.0 : size.width * i / (n - 1);
        i == 0 ? p.moveTo(x, s.y(c.prevCumulative[i])) : p.lineTo(x, s.y(c.prevCumulative[i]));
      }
      canvas.drawPath(
        p,
        stroke
          ..color = AppColors.muted.withValues(alpha: 0.45)
          ..strokeWidth = 1.2,
      );
    }
    if (c.cumulative.isEmpty) return;
    canvas.drawPath(
      path(c.cumulative),
      stroke
        ..color = AppColors.primary
        ..strokeWidth = 2,
    );
    final last = c.cumulative.length - 1;
    canvas.drawCircle(Offset(s.x(last), s.y(c.cumulative[last])), 3, Paint()..color = AppColors.primary);
    Offset? ring;
    if (cross != null) {
      // 過打平：空心圈
      final o = ring = Offset(s.crossX(c.cumulative, c.breakeven!, cross!), s.y(c.breakeven!));
      canvas.drawCircle(o, 4, Paint()..color = AppColors.card);
      canvas.drawCircle(
        o,
        4,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = AppColors.primary,
      );
    }
    if (reach != null) {
      // 達營業額目標：實心金點
      var dot = Offset(s.crossX(c.cumulative, c.target!, reach!), s.y(c.target!));
      if (ring != null) dot = separateMarker(ring, dot, s.size.width);
      canvas.drawCircle(dot, 3.5, Paint()..color = AppColors.primary);
    }
  }

  @override
  bool shouldRepaint(covariant _Painter old) =>
      old.c.cumulative != c.cumulative ||
      old.c.breakeven != c.breakeven ||
      old.c.target != c.target ||
      old.s.size != s.size ||
      !identical(old.palette, palette);
}
