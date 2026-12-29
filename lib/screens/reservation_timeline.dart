import 'dart:async';

import 'package:flutter/material.dart';

import '../config.dart';
import '../app_state.dart';
import '../data/biz_time.dart';
import '../data/models.dart' show bizToday;
import '../services/clock.dart';

export '../data/biz_time.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../data/saas_words.dart';
import '../widgets/read_only.dart';
import '../widgets/number_field.dart';
import '../widgets/settings_path.dart';

/// 訂位時間軸（0061，老闆 2026-10-17，參考 inline）：每張桌一列、橫向是時間，每組訂位一條色塊。
/// 沒入座的訂位佔到入座為止（同一桌下一組開始前），入座後佔到清桌為止（老闆選「不限，直到清桌」）。
/// 點色塊＝訂位動作；點空白處＝登記現場客（帶入那張桌）。
class ReservationTimeline extends StatefulWidget {
  const ReservationTimeline({
    super.key,
    required this.day,
    required this.isToday,
    required this.list,
    required this.tables,
    required this.slots,
    required this.onTapReservation,
    required this.onTapEmpty,
    this.alertsOf = noGuestAlerts,
    this.compact = false,
  });
  final DateTime day;
  final bool isToday;
  final List<Reservation> list;
  final List<ReservationTable> tables;
  final List<String> slots;

  /// 平板橫放、電腦：一張桌一列、列高 48（第 5 批 B-13：原本 64，1024×768 只看得到 3 張桌）
  final bool compact;
  final void Function(Reservation r) onTapReservation;
  final void Function(ReservationTable? table, int minute) onTapEmpty;

  /// 這組客人跟吃有關的提醒（過敏、吃素…），色塊上放一個紅色小圖示（B-05）
  final List<String> Function(Reservation r) alertsOf;

  @override
  State<ReservationTimeline> createState() => _ReservationTimelineState();
}

List<String> noGuestAlerts(Reservation r) => const [];

/// 「不能亂吃」的紅色小圖示：時間軸、座位圖共用，念給螢幕報讀聽的是內容（過敏、不吃花生…）
Widget foodAlertIcon(List<String> alerts, {double size = 12}) =>
    Icon(Icons.no_food, size: size, color: AppColors.bad, semanticLabel: alerts.join('、'));

/// 時間軸上的一段（一組訂位在一張桌上）
class _Block {
  _Block(this.r, this.start, this.end, {this.conflict = false});
  final Reservation r;
  final int start; // 營業日的分鐘數（凌晨 0～6 點算 24～30 點）
  int end;
  bool conflict;
  /// 同一桌時間撞在一起的第幾組（0＝第一組）：撞在一起的往下一層畫，這張桌的列跟著加高，兩組都看得到
  int lane = 0;
  /// 併桌但不相鄰的其他桌：只標「併桌」，人數只在第一段顯示（老闆 2026-10-19）
  bool secondary = false;
}

/// 併桌在相鄰的幾列合成一個色塊（老闆 2026-10-19：A1＋A2 坐 2 位要顯示成一組 2 位，不是各 2 位）
class _Span {
  _Span(this.block, this.firstRow, this.rowCount);
  final _Block block;
  final int firstRow; // 第幾列（含未排桌列）
  final int rowCount;
}

/// 同一桌、還沒入座的兩組開始時間差不到這麼久（分鐘）＝撞在一起，兩組都標紅框，時間軸上面列出來。
/// 修改清單 #45 實測（2026-12-05）：同一桌同時段兩組，原本前一組被縮成一小格、也沒有紅框，看不出訂重了。
/// 電話訂位照樣可以超收（資料庫不擋），這裡只提醒。
const _clashMin = 60;
/// 色塊最窄的寬度：撞在一起的那組被縮到下一組開始前，要放得下紅框（2px）和人數（原本 36，人數會被擠出去）
const _minBlockW = 44.0;
const _hourW = 104.0;
const _headH = 44.0;

class _ReservationTimelineState extends State<ReservationTimeline> {
  ScrollController? _h;
  Timer? _tick;

  // 手機：時間、姓名、備註三行加上衝突紅框及內距，避免備註被截掉；平板、電腦：姓名和備註同一行，兩行
  double get _rowH => widget.compact ? 48 : 64;

  /// 桌號欄的寬度：手機固定；平板、電腦「桌號　N 人」放一行，照最長的那張桌加寬，桌號不能被截掉
  double _labelWidth(BuildContext context, List<ReservationTable> tables) {
    if (!widget.compact) return 74;
    final base = DefaultTextStyle.of(context).style, scale = MediaQuery.textScalerOf(context);
    double w(String t, TextStyle s) =>
        (TextPainter(text: TextSpan(text: t, style: base.merge(s)), textDirection: Directionality.of(context), textScaler: scale, maxLines: 1)..layout()).width;
    var most = 0.0;
    for (final t in tables) {
      final x = w(t.name, const TextStyle(fontWeight: FontWeight.w700)) + 6 + w('${t.seats} 人', const TextStyle(fontSize: AppType.micro)) + (t.combinable ? 14 : 0);
      if (x > most) most = x;
    }
    return (most + 18).clamp(92.0, 168.0);
  }

  @override
  void initState() {
    super.initState();
    // 今天：每分鐘重畫一次（現在時間的紅線、未清桌的色塊）
    if (widget.isToday) _tick = Timer.periodic(const Duration(minutes: 1), (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _h?.dispose();
    super.dispose();
  }

  int get _now {
    final n = taipeiNow();
    return bizMinute(n.hour * 60 + n.minute);
  }

  int _minuteOf(DateTime t) {
    final l = toTaipei(t);
    // 跟營業日比：隔天凌晨的時間算 24 點以後
    final d = DateTime(l.year, l.month, l.day);
    final m = l.hour * 60 + l.minute;
    if (d.isAfter(widget.day)) return m + 1440 * calendarDaysBetween(widget.day, d);
    return bizMinute(m);
  }

  int _startOf(Reservation r) => seatedOn(r) != null ? _minuteOf(seatedOn(r)!) : bizMinute(minutesOf(r.time));

  @override
  Widget build(BuildContext context) {
    final shown = widget.list.where((r) => r.active).toList();
    final slotMins = [for (final s in widget.slots) bizMinute(minutesOf(s))];
    var from = slotMins.isEmpty ? 18 * 60 : slotMins.reduce((a, b) => a < b ? a : b);
    var to = slotMins.isEmpty ? 26 * 60 : slotMins.reduce((a, b) => a > b ? a : b) + 180;
    for (final r in shown) {
      final s = _startOf(r);
      if (s < from) from = s;
      if (clearedOn(r) != null && _minuteOf(clearedOn(r)!) > to) to = _minuteOf(clearedOn(r)!);
      if (s + 120 > to) to = s + 120;
    }
    if (widget.isToday && _now + 60 > to) to = _now + 60;
    final startH = (from ~/ 60) - (from % 60 == 0 ? 1 : 0);
    // 最多畫到早上 7 點；至少 4 小時（時段很晚的店也不會出錯；Codex 審查）
    final capH = (to + 59) ~/ 60 > 31 ? 31 : (to + 59) ~/ 60;
    final endH = capH < startH + 4 ? startH + 4 : capH;
    final t0 = startH * 60, t1 = endH * 60;
    double x(int m) => (m - t0) / 60 * _hourW;
    final width = (endH - startH) * _hourW;

    // 每張桌的色塊
    final tables = [
      ...widget.tables.where((t) => t.active),
      // 停用的桌如果這天還有訂位，也列出來
      ...widget.tables.where((t) => !t.active && shown.any((r) => r.tableIds.contains(t.id))),
    ];
    final known = {for (final t in widget.tables) t.id};
    final byTable = <String, List<_Block>>{};
    final unassigned = <_Block>[];
    _Block mk(Reservation r) {
      final s = _startOf(r);
      final e = clearedOn(r) != null ? _minuteOf(clearedOn(r)!) : (r.clearedAt != null ? s + 120 : t1);
      return _Block(r, s, e < s + 10 ? s + 10 : e);
    }

    for (final r in shown) {
      final ids = r.tableIds.where(known.contains).toList();
      if (ids.isEmpty) {
        unassigned.add(mk(r));
      } else {
        for (final id in ids) {
          byTable.putIfAbsent(id, () => []).add(mk(r));
        }
      }
    }
    final clash = <String, Set<Reservation>>{}; // 桌 → 時間撞在一起的訂位
    for (final e in byTable.entries) {
      final bs = e.value;
      bs.sort((a, b) => a.start.compareTo(b.start));
      var occupied = -1; // 前面已入座的組最晚佔到幾點（還沒清桌就到最右邊）
      for (var i = 0; i < bs.length; i++) {
        final b = bs[i];
        if (occupied > b.start) b.conflict = true; // 前面有一組還沒清桌（Codex 審查：往後每一組都要標）
        if (b.r.seatedAt != null) {
          if (b.end > occupied) occupied = b.end;
          continue;
        }
        // 還沒入座：畫到下一組（跟它沒撞在一起的那組）開始；開始時間差不到 _clashMin 的＝撞在一起，往下一層畫
        for (var j = i + 1; j < bs.length; j++) {
          final n = bs[j];
          // 下一組已經入座：照舊畫到它入座為止（Codex P2：不算撞在一起，不然沒來的這組會一直算到最右邊）
          if (n.r.seatedAt == null && n.start - b.start < _clashMin) {
            b.conflict = true;
            n.conflict = true;
            (clash[e.key] ??= {})..add(b.r)..add(n.r);
            if (n.lane <= b.lane) n.lane = b.lane + 1;
          } else {
            if (b.end > n.start) b.end = n.start;
            break;
          }
        }
      }
    }
    // 併桌：同一組訂位在相鄰列的桌合成一個色塊；不相鄰的其他段標「併桌」不重複顯示人數
    final rowOf = {for (var i = 0; i < tables.length; i++) tables[i].id: i};
    final hidden = <_Block>{};
    final mergedRows = <(int, int, _Block)>[]; // (桌的列序, 列數, 合併後的色塊)
    for (final r in shown) {
      final ids = r.tableIds.where(rowOf.containsKey).toSet().toList()..sort((a, b) => rowOf[a]!.compareTo(rowOf[b]!));
      if (ids.length < 2) continue;
      final runs = <List<String>>[];
      for (final id in ids) {
        if (runs.isNotEmpty && rowOf[id]! == rowOf[runs.last.last]! + 1) {
          runs.last.add(id);
        } else {
          runs.add([id]);
        }
      }
      for (var k = 0; k < runs.length; k++) {
        final parts = [for (final id in runs[k]) byTable[id]!.firstWhere((b) => b.r.id == r.id)];
        if (parts.length == 1) {
          parts.first.secondary = k > 0;
          continue;
        }
        // 這幾張桌有時間撞在一起的（分層畫）：不合成一塊，各桌各畫一段，才不會蓋住撞在一起的那組（Codex P2）
        if (runs[k].any(clash.containsKey)) {
          for (var q = 0; q < parts.length; q++) {
            parts[q].secondary = k > 0 || q > 0;
          }
          continue;
        }
        final m = _Block(r, parts.first.start, parts.map((b) => b.end).reduce((a, b) => a < b ? a : b),
            conflict: parts.any((b) => b.conflict))
          ..secondary = k > 0;
        // 合成一塊的結束時間照最早的那桌；上面整點人數也算到這裡（原本照各桌自己的，色塊結束了還在算；GPT CR-BK-28）
        for (final p in parts) {
          p.end = m.end;
        }
        hidden.addAll(parts);
        mergedRows.add((rowOf[runs[k].first]!, parts.length, m));
      }
    }

    // 未排桌：同時段的排成好幾列
    final lanes = <List<_Block>>[];
    unassigned.sort((a, b) => a.start.compareTo(b.start));
    for (final b in unassigned) {
      if (b.r.clearedAt == null) b.end = b.start + 120 < t1 ? b.start + 120 : (t1 > b.start + 30 ? t1 : b.start + 30);
      final lane = lanes.firstWhere((l) => l.last.end <= b.start, orElse: () {
        final l = <_Block>[];
        lanes.add(l);
        return l;
      });
      lane.add(b);
    }

    // 每個整點在店裡（或預計在店裡）的人數
    int guestsAt(int m) {
      final seen = <String>{};
      var n = 0;
      for (final bs in [...byTable.values, unassigned]) {
        for (final b in bs) {
          if (b.start <= m && m < b.end && seen.add(b.r.id)) n += b.r.party;
        }
      }
      return n;
    }

    // 一打開捲到看得到的地方：今天＝現在時間，其他天＝第一組訂位（實測 12/9：從 09:00 開始畫，12:00 的訂位要自己往右滑）
    final firstStart = [
      for (final bs in [...byTable.values, unassigned])
        for (final b in bs) b.start,
    ].fold<int?>(null, (a, v) => a == null || v < a ? v : a);
    // 左邊對齊整點：原本停在半路，「23:00」被切成「:00」（第二份報告 2026-12-30）
    double fromHour(int m) => (x(m) / _hourW).floorToDouble().clamp(0, double.infinity) * _hourW;
    _h ??= ScrollController(
        initialScrollOffset: widget.isToday
            ? fromHour(_now - 60)
            : firstStart != null
                ? fromHour(firstStart)
                : 0);

    // 桌號欄：平板、電腦「A1　2 人」一行；可以併桌的用小圖示（原本「・可併」在手機折成兩行）。[stack]：說明一律另起一行
    final labelW = _labelWidth(context, tables);
    Widget label(String a, String b, {Color? color, double? height, bool combinable = false, String extra = '', bool stack = false}) => Container(
          height: height ?? _rowH,
          width: labelW,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line, width: 0.6))),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(a, maxLines: 1, style: TextStyle(fontWeight: FontWeight.w700, color: color), overflow: TextOverflow.ellipsis)),
              if (widget.compact && !stack && b.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(b, maxLines: 1, style: TextStyle(fontSize: AppType.micro, color: AppColors.muted)),
                if (combinable) ...[
                  const SizedBox(width: 2),
                  Icon(Icons.join_full, size: 12, color: AppColors.muted, semanticLabel: '可併桌'),
                ],
              ],
            ]),
            if ((!widget.compact || stack) && b.isNotEmpty)
              Row(children: [
                Flexible(
                  child: Text(widget.compact ? b.replaceAll('\n', '') : b,
                      maxLines: 2, style: TextStyle(fontSize: AppType.micro, color: AppColors.muted, height: 1.2), overflow: TextOverflow.ellipsis),
                ),
                if (combinable) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.join_full, size: 12, color: AppColors.muted, semanticLabel: '可併桌'),
                ],
              ]),
            if (extra.isNotEmpty)
              Text(extra, maxLines: 1, style: TextStyle(fontSize: AppType.micro, color: AppColors.warn, height: 1.2), overflow: TextOverflow.ellipsis),
          ]),
        );

    Widget row(List<_Block> blocks, ReservationTable? table, {double? height}) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            final m = t0 + (d.localPosition.dx / _hourW * 60).round();
            widget.onTapEmpty(table, m);
          },
          child: Container(
            height: height ?? _rowH,
            width: width,
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line, width: 0.6))),
            child: Stack(children: [
              for (var h = startH; h < endH; h++)
                Positioned(left: x(h * 60), top: 0, bottom: 0, child: Container(width: 0.6, color: AppColors.line)),
              for (final b in blocks.where((b) => !hidden.contains(b)))
                Positioned(
                  left: x(b.start) + 1,
                  width: (x(b.end) - x(b.start) - 2).clamp(_minBlockW, width).toDouble(),
                  top: b.lane * _rowH + 3,
                  height: _rowH - 6,
                  child: _blockView(b, left: x(b.start) + 1, width: (x(b.end) - x(b.start) - 2).clamp(_minBlockW, width).toDouble()),
                ),
            ]),
          ),
        );

    final spans = [for (final m in mergedRows) _Span(m.$3, lanes.length + m.$1, m.$2)];
    // 每一列的高度：撞在一起的桌有幾層就加高幾倍
    double tableH(ReservationTable t) =>
        _rowH * (1 + (byTable[t.id] ?? const <_Block>[]).fold<int>(0, (a, b) => b.lane > a ? b.lane : a));
    final rowHs = [for (var i = 0; i < lanes.length; i++) _rowH, for (final t in tables) tableH(t)];
    double rowTop(int i) => rowHs.take(i).fold<double>(0, (a, h) => a + h);
    final rows = <(Widget, Widget)>[
      for (var i = 0; i < lanes.length; i++)
        // 說明拆兩行（試用報告 2026-12-02：欄寬只放得下四個字，「點一下排桌」被截成「點一下…」）
        (label(i == 0 ? '未排桌' : '', i == 0 ? '點一下\n排桌' : '', color: AppColors.warn, stack: true), row(lanes[i], null)),
      for (final t in tables)
        (
          label(t.name, '${t.seats} 人',
              combinable: t.combinable,
              extra: [
                if (t.deleted) '已刪除' else if (t.dayOff) '這天不開' else if (!t.active) '停用',
                if (t.onlyDate != null) '加開',
              ].join('・'),
              height: tableH(t)),
          row(byTable[t.id] ?? const [], t, height: tableH(t))
        ),
    ];

    // 位子不夠的（B-09：2 人桌排了 6 位，原本看不出來）
    _short = shortSeats(shown, widget.tables);
    final tableName = {for (final t in widget.tables) t.id: t.name};
    final shortText = [
      for (final r in shown)
        if (_short[r.id] case final n?) '${r.name} ${r.time}（${r.party} 位，${r.tableIds.map((id) => tableName[id]).join('、')} 只有 $n 個位子）'
    ];
    final clashText = [
      for (final t in tables)
        if (clash[t.id] != null)
          '${t.name}（${(clash[t.id]!.toList()..sort((a, b) => _startOf(a).compareTo(_startOf(b)))).map((r) => '${r.name} ${r.time}').join('、')}）'
    ];

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (clashText.isNotEmpty)
        Padding(
          key: const Key('timeline-clash'),
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.warning_amber_rounded, size: 18, color: AppColors.bad),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text('同一桌時間撞在一起：${clashText.join('；')}。點紅框的色塊可以換桌。',
                  style: TextStyle(color: AppColors.bad, fontSize: AppType.small, height: 1.4)),
            ),
          ]),
        ),
      if (shortText.isNotEmpty)
        Padding(
          key: const Key('timeline-short'),
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.event_seat_outlined, size: 18, color: AppColors.warn),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text('位子不夠：${shortText.join('；')}。點橘框的色塊可以換桌。',
                  style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.4)),
            ),
          ]),
        ),
      if (tables.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(sw('還沒有設定桌位：老闆或店長按右上角「桌位設定」新增桌子。'), style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
        ),
      Container(
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Column(children: [
            SizedBox(height: _headH, width: labelW),
            for (final r in rows) r.$1,
          ]),
          Expanded(
            child: LayoutBuilder(builder: (context, box) => SingleChildScrollView(
              controller: _h,
              scrollDirection: Axis.horizontal,
              // 右邊補到剛好幾個整點：捲到最右邊時，左邊也停在整點
              padding: EdgeInsets.only(right: width <= box.maxWidth ? 0 : (_hourW - (width - box.maxWidth) % _hourW) % _hourW),
              child: SizedBox(
                width: width,
                child: Stack(children: [
                  Column(children: [
                    SizedBox(
                      height: _headH,
                      child: Stack(children: [
                        for (var h = startH; h < endH; h++)
                          Positioned(
                            left: x(h * 60) + 6,
                            top: 6,
                            child: Row(children: [
                              Text(minuteLabel(h * 60), style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: tabular)),
                              const SizedBox(width: 6),
                              Icon(Icons.person, size: 12, color: AppColors.muted),
                              Text('${guestsAt(h * 60)}', style: TextStyle(fontSize: AppType.caption, color: AppColors.muted, fontFeatures: tabular)),
                            ]),
                          ),
                      ]),
                    ),
                    for (final r in rows) r.$2,
                  ]),
                  for (final sp in spans)
                    Positioned(
                      left: x(sp.block.start) + 1,
                      width: (x(sp.block.end) - x(sp.block.start) - 2).clamp(_minBlockW, width).toDouble(),
                      top: _headH + rowTop(sp.firstRow) + 3,
                      height: rowTop(sp.firstRow + sp.rowCount) - rowTop(sp.firstRow) - 6,
                      child: _blockView(sp.block,
                          left: x(sp.block.start) + 1,
                          width: (x(sp.block.end) - x(sp.block.start) - 2).clamp(_minBlockW, width).toDouble()),
                    ),
                  if (widget.isToday && _now >= t0 && _now <= t1)
                    Positioned(
                      left: x(_now) - 1,
                      top: _headH - 14,
                      bottom: 0,
                      child: IgnorePointer(
                        child: Column(children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            color: AppColors.bad,
                            child: Text(minuteLabel(_now), style: TextStyle(fontSize: AppType.micro, color: AppColors.bg)), // 紅底白字對比只有 2.5:1，改深色字 7.8:1（2026-11-12）
                          ),
                          Expanded(child: Container(width: 2, color: AppColors.bad)),
                        ]),
                      ),
                    ),
                ]),
              ),
            )),
          ),
        ]),
      ),
      const SizedBox(height: 8),
      Text('紅框表示前一組尚未清桌，或同桌訂位時間衝突；橘框是位子不夠坐。',
          style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.5)),
    ]);
  }

  Map<String, int> _short = const {}; // 位子不夠的訂位 → 排的桌一共幾個位子

  Widget _nameText(_Block b, bool cleared) => Text(b.secondary ? '併桌・${b.r.name}' : b.r.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: AppType.small, height: 1.15, color: cleared || b.secondary ? AppColors.muted : null));

  // 備註（老闆 2026-10-23：時間軸也要看得到）；太長的點色塊看完整內容
  bool _hasNote(_Block b) => !b.secondary && (b.r.note ?? '').trim().isNotEmpty;
  List<Widget> _noteBits(Reservation r, bool cleared) => [
        Icon(Icons.sticky_note_2_outlined, size: 11, color: cleared ? AppColors.muted : AppColors.warn),
        const SizedBox(width: 2),
        Flexible(
          child: Text(r.note!.trim().replaceAll('\n', ' '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: AppType.micro, height: 1.15, color: cleared ? AppColors.muted : AppColors.warn)),
        ),
      ];

  /// [left]、[width]：色塊在時間軸上的位置（字要跟著捲動停在看得到的地方用）
  Widget _blockView(_Block b, {required double left, required double width}) {
    final r = b.r;
    final cleared = r.clearedAt != null;
    final seated = r.seatedAt != null && !cleared;
    // 過了訂位時間 15 分鐘還沒入座：橘色、寫晚幾分鐘（第五份報告 U15）
    final late = reservationLateMinutes(r, taipeiNow());
    final base = cleared ? AppColors.muted : (seated ? AppColors.good : (late != null ? AppColors.warn : AppColors.primary));
    final tag = r.walkIn ? '現場' : (r.source == 'web' ? '網路' : '電話');
    final short = _short.containsKey(r.id);
    final alerts = b.secondary ? const <String>[] : widget.alertsOf(r);
    return GestureDetector(
      onTap: () => widget.onTapReservation(r),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: base.withValues(alpha: cleared ? 0.12 : 0.22),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(color: b.conflict ? AppColors.bad : short ? AppColors.warn : base.withValues(alpha: 0.7), width: b.conflict || short ? 2 : 1),
        ),
        // 色塊的開頭捲到左邊看不到的地方（例：提前入座、從早一點開始畫）：字跟著移到看得到的地方，
        // 不會躲在桌號欄後面只剩一半（第四份報告 Q29）
        child: AnimatedBuilder(
          animation: _h!,
          builder: (context, child) {
            final off = _h!.hasClients ? _h!.offset : 0.0;
            final room = width - _minBlockW;
            final shift = room <= 0 ? 0.0 : (off - left).clamp(0.0, room).toDouble();
            return Padding(padding: EdgeInsets.only(left: shift), child: child);
          },
          child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
              Text.rich(
                TextSpan(children: [
                  // 過敏、吃素放最前面：色塊再窄也看得到（B-05）
                  if (alerts.isNotEmpty) ...[
                    WidgetSpan(alignment: PlaceholderAlignment.middle, child: foodAlertIcon(alerts)),
                    const TextSpan(text: ' '),
                  ],
                  TextSpan(text: '$tag ${r.time}${seatedOn(r) != null ? '・${minuteLabel(_minuteOf(seatedOn(r)!))}入座' : ''}${cleared ? '・已清桌' : ''}${late != null ? '・${reservationLateLabel(late, short: true)}' : ''}'),
                ]),
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: TextStyle(fontSize: AppType.micro, color: base, fontWeight: FontWeight.w600),
              ),
              if (widget.compact)
                // 色塊很窄時放不下備註的圖示，會凸出去蓋到人數：先放名字，備註點開看
                LayoutBuilder(
                    builder: (_, box) => Row(children: [
                          Flexible(child: _nameText(b, cleared)),
                          if (_hasNote(b) && box.maxWidth >= 36) ...[const SizedBox(width: 6), ..._noteBits(r, cleared)],
                        ]))
              else ...[
                _nameText(b, cleared),
                if (_hasNote(b)) LayoutBuilder(builder: (_, box) => box.maxWidth < 20 ? const SizedBox.shrink() : Row(children: _noteBits(r, cleared))),
              ],
            ]),
          ),
          if (!b.secondary)
            Text('${r.party}', style: TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w600, color: cleared ? AppColors.muted : null)),
        ]),
        ),
      ),
    );
  }
}

/// 一組最多排幾張桌（資料庫 reservations_table_ids_max；GPT CR-BK-29：原本選超過存檔才失敗）
const maxTablesPerParty = 20;

/// 選桌（0061）：勾選一張或多張（併桌）；忙碌中的桌會標出來；「自動選桌」挑最合適的空桌
Future<List<String>?> pickTables(BuildContext context,
    {required List<ReservationTable> tables, required List<String> selected, required int party, required Map<String, List<String>> busy, bool suggest = false}) {
  final sel = {...selected};
  final act = tables.where((t) => t.active || selected.contains(t.id)).toList();
  List<String> auto() {
    final free = act.where((t) => t.active && !busy.containsKey(t.id)).toList();
    final single = free.where((t) => t.seats >= party).toList()..sort((a, b) => a.seats.compareTo(b.seats));
    if (single.isNotEmpty) return [single.first.id];
    // 可併的桌：同一層樓、而且在座位圖上相鄰的才併（健檢 2026-11-01 Bug 4：以前會把 1F 的 S1 跟 2F 的 A1 併成一組）
    // 沒排過座位圖位置的桌，退回照排序相鄰（sort 連號）
    final comb = free.where((t) => t.combinable).toList();
    bool adjacent(ReservationTable a, ReservationTable b) {
      if (a.floor != b.floor) return false;
      if (a.placed && b.placed) {
        // 兩張桌在座位圖上有共用的邊（上下或左右貼著）才算相鄰
        final ax = a.posX!, ay = a.posY!, bx = b.posX!, by = b.posY!;
        final overlapX = ax < bx + b.w && bx < ax + a.w;
        final overlapY = ay < by + b.h && by < ay + a.h;
        final touchX = ax + a.w == bx || bx + b.w == ax;
        final touchY = ay + a.h == by || by + b.h == ay;
        return (touchX && overlapY) || (touchY && overlapX);
      }
      return (a.sort - b.sort).abs() == 1;
    }
    // 從每張可併的桌開始往外長，長到夠坐為止；取總座位最接近人數的那組
    List<String> best = const [];
    var bestSeats = 1 << 30;
    for (final start in comb) {
      final group = [start];
      var seats = start.seats;
      var grown = true;
      while (seats < party && grown) {
        grown = false;
        for (final t in comb) {
          if (group.contains(t)) continue;
          if (group.any((g) => adjacent(g, t))) {
            group.add(t);
            seats += t.seats;
            grown = true;
            if (seats >= party) break;
          }
        }
      }
      if (seats >= party && seats < bestSeats && group.length <= maxTablesPerParty) {
        bestSeats = seats;
        best = [for (final t in group) t.id];
      }
    }
    return best;
  }

  // 要換桌時先幫忙挑好坐得下的空桌，按儲存就好（B-09）
  if (suggest) {
    final a = auto();
    if (a.isNotEmpty) {
      sel
        ..clear()
        ..addAll(a);
    }
  }

  return showModalBottomSheet<List<String>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: AppColors.card,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      final seats = act.where((t) => sel.contains(t.id)).fold<int>(0, (s, t) => s + t.seats);
      final chosenNow = act.where((t) => sel.contains(t.id)).toList();
      final cannotJoin = chosenNow.length > 1 ? [for (final t in chosenNow) if (!t.combinable) t.name] : const <String>[];
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(children: [
                Expanded(
                  child: Text('排桌・$party 位（已選 ${sel.length} 桌、$seats 個位子）',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                TextButton(
                  onPressed: () {
                    final a = auto();
                    if (a.isEmpty) {
                      showMessage(c, '找不到夠坐的空桌，請自己選', error: true);
                      return;
                    }
                    set(() => sel
                      ..clear()
                      ..addAll(a));
                  },
                  child: const Text('自動選桌'),
                ),
              ]),
            ),
            Flexible(
              child: act.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('還沒有設定桌位', style: TextStyle(color: AppColors.muted)),
                    )
                  : ListView(shrinkWrap: true, children: [
                      for (final t in act)
                        CheckboxListTile(
                          dense: true,
                          value: sel.contains(t.id),
                          onChanged: (v) => set(() => v == true ? sel.add(t.id) : sel.remove(t.id)),
                          title: Text(t.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text([
                            '${t.seats} 人',
                            if (t.combinable) '可併',
                            if (busy.containsKey(t.id)) '這時段有人（${busy[t.id]!.join('、')}）',
                            if (t.deleted) '已刪除' else if (t.dayOff) '這天不開' else if (!t.active) '已停用',
                          ].join('・'),
                              style: TextStyle(fontSize: AppType.small, color: busy.containsKey(t.id) ? AppColors.warn : AppColors.muted)),
                        ),
                    ]),
            ),
            if (cannotJoin.isNotEmpty)
              Padding(
                key: const Key('table-cannot-join'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                    '${cannotJoin.join('、')} 沒有打開「可以跟旁邊的桌子併桌」，不能跟別桌一起排。'
                    '要併桌：訂位設定 → 桌位 → 點這張桌，打開那個開關。',
                    style: TextStyle(color: AppColors.bad, fontSize: AppType.small, height: 1.45)),
              ),
            if (sel.length > maxTablesPerParty)
              Padding(
                key: const Key('table-too-many'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text('一組最多排 $maxTablesPerParty 張桌，現在選了 ${sel.length} 張。人數很多的包場可以分成幾筆訂位。',
                    style: TextStyle(color: AppColors.bad, fontSize: AppType.small, height: 1.45)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(children: [
                TextButton(onPressed: () => set(sel.clear), child: const Text('全部取消')),
                const Spacer(),
                TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: cannotJoin.isNotEmpty || sel.length > maxTablesPerParty ? null : () async {
                    final chosen = act.where((t) => sel.contains(t.id)).toList();
                    if (!await confirmTables(c, chosen: chosen, party: party, busy: busy)) return;
                    if (!c.mounted) return;
                    Navigator.pop(c, [for (final t in chosen) t.id]);
                  },
                  child: const Text('儲存'),
                ),
              ]),
            ),
          ]),
        ),
      );
    }),
  );
}

/// 排這幾張桌之前先問：這時段已經有人的、位子不夠的；都沒問題或照樣要排回 true。
/// 選桌、座位圖點空桌登記現場客共用（原本點空桌進來，人數加多了也不會提醒；GPT CR-BK-25）
Future<bool> confirmTables(BuildContext c,
    {required List<ReservationTable> chosen, required int party, required Map<String, List<String>> busy}) async {
  // 撞桌（第四份報告 #05）：選到這時段已經有人的桌，先講清楚是誰、幾點，確認了才排
  final clash = [for (final t in chosen) if (busy.containsKey(t.id)) '${t.name}：${busy[t.id]!.join('、')}'];
  if (clash.isNotEmpty) {
    final go = await showDialog<bool>(
      context: c,
      builder: (d) => AlertDialog(
        title: const Text('這時段已經有人'),
        content: Text('${clash.join('\n')}\n\n還是要排進去嗎？兩組會排在同一張桌，座位圖和時間軸會標紅提醒。'),
        actions: [
          TextButton(key: const Key('table-clash-back'), onPressed: () => Navigator.pop(d, false), child: const Text('回去換桌')),
          FilledButton(key: const Key('table-clash-go'), onPressed: () => Navigator.pop(d, true), child: const Text('還是排')),
        ],
      ),
    );
    if (go != true || !c.mounted) return false;
  }
  // 位子不夠（實測 12/9：6 位排進 2 人桌直接成立）：先問一句，可以照樣排（例如加椅子）
  final room = chosen.fold<int>(0, (s, t) => s + t.seats);
  if (chosen.isNotEmpty && room < party) {
    final go = await showDialog<bool>(
      context: c,
      builder: (d) => AlertDialog(
        title: const Text('位子不夠'),
        content: Text('這組 $party 位，選的桌只有 $room 個位子。還是要排嗎？'),
        actions: [
          TextButton(key: const Key('table-room-back'), onPressed: () => Navigator.pop(d, false), child: const Text('回去換桌')),
          FilledButton(key: const Key('table-room-go'), onPressed: () => Navigator.pop(d, true), child: const Text('還是排')),
        ],
      ),
    );
    if (go != true) return false;
  }
  return c.mounted;
}

/// 改了人數、時間之後，原本排的桌哪裡不行（B-09）：這時段有別組、位子不夠。都沒問題是空的
List<String> tableProblems(
    {required List<ReservationTable> tables, required List<String> ids, required int party, required Map<String, List<String>> busy}) {
  final mine = [for (final t in tables) if (ids.contains(t.id)) t];
  final room = mine.fold<int>(0, (s, t) => s + t.seats);
  return [
    for (final t in mine)
      if (busy[t.id] case final who?) '${t.name} 這時段有人：${who.join('、')}',
    if (mine.isNotEmpty && mine.length == ids.length && room < party) '${mine.map((t) => t.name).join('、')} 只有 $room 個位子，這組 $party 位',
  ];
}

/// 存之前先問要不要換桌：回要排的桌（照舊的、或換過的）；不存了回 null
Future<List<String>?> askMoveTables(BuildContext c,
    {required List<ReservationTable> tables, required List<String> ids, required int party, required Map<String, List<String>> busy}) async {
  final why = tableProblems(tables: tables, ids: ids, party: party, busy: busy);
  if (why.isEmpty) return ids;
  final go = await showDialog<bool>(
    context: c,
    builder: (d) => AlertDialog(
      key: const Key('table-move'),
      title: const Text('原本的桌子不合了'),
      content: Text('${why.join('\n')}\n\n要不要換桌？'),
      actions: [
        TextButton(key: const Key('table-move-back'), onPressed: () => Navigator.pop(d), child: const Text('先不改')),
        TextButton(key: const Key('table-move-keep'), onPressed: () => Navigator.pop(d, false), child: const Text('照樣坐這桌')),
        FilledButton(key: const Key('table-move-pick'), onPressed: () => Navigator.pop(d, true), child: const Text('換桌')),
      ],
    ),
  );
  if (go == null || !c.mounted) return null;
  return go ? await pickTables(c, tables: tables, selected: ids, party: party, busy: busy, suggest: true) : ids;
}

/// 看撞不撞桌照哪個時間：已經入座的看入座時間，還沒的看訂位時間（營業日的分鐘）。
/// 資料裡是真實時間點，要讀「幾點幾分」才轉台北時間（只轉一次；Codex 審查 PR #137）
int tableMinuteOf(Reservation? r, String time) {
  final seat = r == null || seatedOn(r) == null ? null : toTaipei(seatedOn(r)!);
  return bizMinute(seat != null ? seat.hour * 60 + seat.minute : minutesOf(time));
}

/// 撞桌的訂位（第四份報告 #05）：自己排的桌，在自己的時段裡已經有別組（同 [busyTables] 的算法）
Set<String> clashReservationIds(List<Reservation> all) {
  final out = <String>{};
  for (final r in all) {
    if (!r.active || r.clearedAt != null || r.tableIds.isEmpty) continue;
    final busy = busyTables(all, r, tableMinuteOf(r, r.time));
    if (r.tableIds.any(busy.containsKey)) out.add(r.id);
  }
  return out;
}

/// 這組訂位的時段裡，哪些桌已經有別組（還沒清桌）：桌 id → 那幾組（「林小姐 19:00」），選桌時寫出是誰
Map<String, List<String>> busyTables(List<Reservation> all, Reservation? me, int minute) {
  final out = <String, List<String>>{};
  for (final r in all) {
    if (me != null && r.id == me.id) continue;
    if (!r.active || r.clearedAt != null) continue;
    final seat = seatedOn(r);
    final s = seat != null ? bizMinute(toTaipei(seat).hour * 60 + toTaipei(seat).minute) : bizMinute(minutesOf(r.time));
    // 已入座：從入座到清桌都算忙；還沒入座：前後 2 小時內算忙
    final busy = r.seatedAt != null ? s <= minute + 120 : (s - minute).abs() < 120;
    if (!busy) continue;
    final who = '${r.name.trim().isEmpty ? '客人' : r.name.trim()} ${seat != null ? '${minuteLabel(s)} 入座' : r.time}';
    for (final id in r.tableIds) {
      out.putIfAbsent(id, () => []).add(who);
    }
  }
  return out;
}

/// 桌位設定（0061、0132）：老闆／店長新增、修改、停用、刪除（今天以後還有訂位的不能刪）
class ReservationTablesScreen extends StatefulWidget {
  const ReservationTablesScreen({super.key, required this.storeId, required this.storeName, this.day});
  final String storeId;
  final String storeName;
  /// 訂位管理畫面正在看的那一天：選「只有某一天」時預設帶這天
  final DateTime? day;
  @override
  State<ReservationTablesScreen> createState() => _ReservationTablesScreenState();
}

const _tableWd = ['一', '二', '三', '四', '五', '六', '日'];
String _tableDay(DateTime d) => '${d.month}/${d.day}（${_tableWd[d.weekday - 1]}）';

class _ReservationTablesScreenState extends State<ReservationTablesScreen> {
  Future<(List<ReservationTable>, List<TableDayOff>)>? _future;
  bool _changed = false;

  Repository get _repo => AppScope.of(context).repo;
  DateTime get _today => bizToday();

  DateTime get _defaultDay {
    final d = widget.day;
    return d == null || d.isBefore(_today) ? _today : DateTime(d.year, d.month, d.day);
  }

  Future<(List<ReservationTable>, List<TableDayOff>)> _load() async {
    final t = _today;
    final r = await Future.wait<dynamic>([
      _repo.reservationTables(widget.storeId),
      _repo.tableDaysOff(widget.storeId, t, t.add(const Duration(days: 365))).then<List<TableDayOff>>((v) => v, onError: (_) => <TableDayOff>[]),
    ]);
    _all = r[0] as List<ReservationTable>;
    return (_all, r[1] as List<TableDayOff>);
  }

  List<ReservationTable> _all = const [];

  /// 這家店有哪些樓層（至少 1F）
  List<String> get _floorOptions {
    final f = {'1F', for (final t in _all) if (!t.deleted) t.floor}.toList()..sort();
    return f;
  }

  /// 新桌預設放哪一層：桌號開頭英文跟哪些桌一樣就放那一層（A13 → A 桌那層），沒有就放桌子最多的那層
  String _guessFloor(String name) {
    final live = _all.where((t) => !t.deleted).toList();
    if (live.isEmpty) return '1F';
    String prefix(String n) => RegExp(r'^[^0-9]*').firstMatch(n.trim().toUpperCase())!.group(0)!;
    final p = prefix(name);
    final same = p.isEmpty ? <ReservationTable>[] : live.where((t) => prefix(t.name) == p).toList();
    final pool = same.isNotEmpty ? same : live;
    final count = <String, int>{};
    for (final t in pool) {
      count[t.floor] = (count[t.floor] ?? 0) + 1;
    }
    return (count.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  // 大括號：箭頭會把 Future 傳回給 setState，偵錯版會報錯
  void _reload() => setState(() {
        _future = _load();
      });

  Future<DateTime?> _pickDay(String help, DateTime initial) => showDatePicker(
        context: context,
        helpText: help,
        initialDate: initial,
        firstDate: _today,
        lastDate: _today.add(const Duration(days: 180)),
      );

  Future<void> _edit(ReservationTable? t, int nextSort) async {
    final name = TextEditingController(text: t?.name ?? '');
    final seats = TextEditingController(text: '${t?.seats ?? 2}');
    final sort = TextEditingController(text: '${t?.sort ?? nextSort}');
    var comb = t?.combinable ?? false;
    var active = t?.active ?? true;
    var oneDay = false; // 新增時：只有一天加開
    var day = _defaultDay;
    var floor = t?.floor ?? _guessFloor('');
    var floorPicked = t != null; // 自己選過樓層就不再照桌號猜
    final floors = {..._floorOptions, floor}.toList()..sort();
    // 桌號重複、人數不對：寫在欄位下面、視窗留著（公版實測 12/9：原本跳英文系統訊息、視窗關掉、內容不見）
    String? nameError, seatsError;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(t == null ? '新增桌位' : '修改桌位'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (t == null) ...[
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('每天都有')),
                    ButtonSegment(value: true, label: Text('只有一天加開')),
                  ],
                  selected: {oneDay},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => set(() => oneDay = v.first),
                ),
                if (oneDay)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.event_outlined, size: 18),
                      label: Text('${_tableDay(day)} 加開'),
                      onPressed: () async {
                        final d = await _pickDay('選哪一天加開', day);
                        if (d != null) set(() => day = d);
                      },
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(oneDay ? '只有這天看得到、排得到。' : '固定的桌，每天都出現。',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ),
              ] else if (t.onlyDate != null)
                Text('只有 ${_tableDay(t.onlyDate!)} 加開（日子不能改，要換日子請刪掉再加開一張）',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              TextField(
                controller: name,
                maxLength: 12,
                autofocus: t == null,
                decoration: InputDecoration(labelText: '桌號（例：A1、吧台1）', errorText: nameError),
                onChanged: (v) {
                  if (nameError != null) set(() => nameError = null);
                  if (!floorPicked) set(() => floor = _guessFloor(v));
                },
              ),
              if (floors.length > 1) ...[
                Text('在座位圖的哪一層', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  segments: [for (final f in floors) ButtonSegment(value: f, label: Text(f))],
                  selected: {floor},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => set(() {
                    floor = v.first;
                    floorPicked = true;
                  }),
                ),
                const SizedBox(height: 4),
              ],
              TextField(
                  controller: seats,
                  keyboardType: TextInputType.number,
                  onChanged: (_) {
                    if (seatsError != null) set(() => seatsError = null);
                  },
                  decoration: InputDecoration(labelText: '最多坐幾位', errorText: seatsError)),
              const SizedBox(height: 12), // 兩格黏在一起（操作驗收 2026-12-22）
              TextField(controller: sort, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '排序（數字小的排上面）')),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: comb,
                onChanged: (v) => set(() => comb = v),
                title: const Text('可以跟旁邊的桌子併桌'),
              ),
              if (t != null && t.onlyDate == null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: active,
                  onChanged: (v) => set(() => active = v),
                  title: const Text('使用中'),
                  subtitle: const Text('關掉＝每天都停用（不會出現在時間軸，舊的訂位紀錄保留）', style: TextStyle(fontSize: AppType.small)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(
                key: const Key('table-save'),
                onPressed: () {
                  final nm = name.text.trim();
                  final n = int.tryParse(seats.text.trim());
                  final only = t == null ? (oneDay ? day : null) : t.onlyDate;
                  final dup = nm.isNotEmpty && tableNameTaken(_all, nm, only, exceptId: t?.id);
                  set(() {
                    nameError = nm.isEmpty ? '請填桌號' : dup ? '已經有 $nm 這張桌了，換一個桌號' : null;
                    seatsError = n == null || n < 1 || n > 50 ? '請填 1～50 位' : null;
                  });
                  if (nameError == null && seatsError == null) Navigator.pop(c, true);
                },
                child: const Text('儲存')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final n = int.parse(seats.text.trim());
    final so = int.tryParse(sort.text.trim()) ?? 0;
    try {
      await _repo.saveReservationTable(
          widget.storeId,
          ReservationTable(
              id: t?.id ?? '', name: name.text.trim(), seats: n, combinable: comb, sort: so, active: active,
              floor: floor, onlyDate: t == null ? (oneDay ? day : null) : t.onlyDate));
      _changed = true;
      if (mounted) {
        showMessage(
            context,
            t == null && oneDay
                ? '已加開 ${name.text.trim()}：只有 ${_tableDay(day)} 的時間軸、座位圖（$floor）看得到'
                : t == null
                    ? '已新增 ${name.text.trim()}，在座位圖 $floor 最下面，可以到座位圖按「排版」拖到想要的位置'
                    : t.floor != floor
                        ? '已儲存，${name.text.trim()} 搬到座位圖 $floor 最下面'
                        : '已儲存',
            top: true); // 放上面，不要蓋住「新增桌位」（第 5 批 B-30）
      }
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 一次新增一排（實測 1210 #18）：前綴＋起迄數字，每天都有的桌；已經有的桌號跳過、存完說哪幾張跳過
  Future<void> _batch(int nextSort) async {
    final prefix = TextEditingController(text: 'A');
    final from = TextEditingController(text: '1');
    final to = TextEditingController(text: '6');
    final seats = TextEditingController(text: '2');
    var comb = true; // BIZ-1218 #05：一排的桌通常可以併；預設打開，不想要可以取消
    String? err;
    ({List<String> add, List<String> skip})? plan() =>
        batchTablePlan(_all, prefix.text, int.tryParse(from.text.trim()) ?? -1, int.tryParse(to.text.trim()) ?? -1);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final pl = plan();
        final preview = pl == null
            ? '起的數字要比迄小，一次最多 30 張'
            : pl.add.isEmpty
                ? '這些桌號都已經有了'
                : '會新增 ${pl.add.length == 1 ? pl.add.first : '${pl.add.first}～${pl.add.last}'}（${pl.add.length} 張）'
                    '${pl.skip.isEmpty ? '' : '；${pl.skip.join('、')} 已經有了，會跳過'}';
        return AlertDialog(
          title: const Text('一次新增一排桌'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(
                key: const Key('tables-batch-prefix'),
                controller: prefix,
                maxLength: 6,
                decoration: const InputDecoration(labelText: '桌號開頭（例：A、吧台）'),
                onChanged: (_) => set(() {}),
              ),
              Row(children: [
                Expanded(
                    child: NumberField(
                        key: const Key('tables-batch-from'),
                        controller: from,
                        decimals: false,
                        decoration: const InputDecoration(labelText: '從'),
                        onChanged: (_) => set(() {}))),
                const SizedBox(width: 12),
                Expanded(
                    child: NumberField(
                        key: const Key('tables-batch-to'),
                        controller: to,
                        decimals: false,
                        decoration: const InputDecoration(labelText: '到'),
                        onChanged: (_) => set(() {}))),
              ]),
              NumberField(
                  key: const Key('tables-batch-seats'),
                  controller: seats,
                  decimals: false,
                  decoration: InputDecoration(labelText: '每張最多坐幾位', errorText: err),
                  onChanged: (_) => set(() => err = null)),
              CheckboxListTile(
                key: const Key('tables-batch-comb'),
                contentPadding: EdgeInsets.zero,
                value: comb,
                onChanged: (v) => set(() => comb = v ?? false),
                title: const Text('可以跟旁邊的桌子併桌'),
              ),
              const SizedBox(height: 4),
              Text(preview,
                  key: const Key('tables-batch-preview'),
                  style: TextStyle(color: pl == null || pl.add.isEmpty ? AppColors.warn : AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(
                key: const Key('tables-batch-save'),
                onPressed: pl == null || pl.add.isEmpty
                    ? null
                    : () {
                        final n = int.tryParse(seats.text.trim());
                        if (n == null || n < 1 || n > 50) return set(() => err = '請填 1～50 位');
                        Navigator.pop(c, true);
                      },
                child: const Text('新增')),
          ],
        );
      }),
    );
    final pl = plan();
    if (ok != true || pl == null || !mounted) return;
    final n = int.parse(seats.text.trim());
    final floor = _guessFloor(prefix.text);
    var done = 0;
    try {
      for (final (i, nm) in pl.add.indexed) {
        await _repo.saveReservationTable(
            widget.storeId, ReservationTable(name: nm, seats: n, combinable: comb, sort: nextSort + i, floor: floor));
        done++;
      }
      _changed = true;
      if (mounted) {
        showMessage(context,
            '已新增 $done 張桌${pl.skip.isEmpty ? '' : '（${pl.skip.join('、')} 已經有了，跳過）'}，在座位圖 $floor 最下面，可以到座位圖按「排版」拖到想要的位置', top: true);
      }
    } catch (e) {
      if (mounted) showMessage(context, '新增到第 ${done + 1} 張時失敗（前 $done 張已存）：${friendlyError(e)}', error: true);
    }
    _reload();
  }

  /// 垃圾桶：每天都有的桌先問「只有某一天不開」還是「永久刪除」；加開的桌直接問要不要刪
  Future<void> _remove(ReservationTable t) async {
    if (t.onlyDate != null) return _delete(t);
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text('桌號 ${t.name}', style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700)),
          ),
          ListTile(
            leading: const Icon(Icons.event_busy_outlined),
            title: const Text('只有某一天不開'),
            subtitle: const Text('選一天，那天不能排這張桌；其他天照常'),
            onTap: () => Navigator.pop(c, 'day'),
          ),
          ListTile(
            leading: Icon(Icons.delete_outline, color: AppColors.bad),
            title: Text('永久刪除', style: TextStyle(color: AppColors.bad)),
            subtitle: const Text('每天都不再出現；舊訂位上的桌號保留'),
            onTap: () => Navigator.pop(c, 'delete'),
          ),
          const SizedBox(height: 12),
        ]),
      ),
    );
    if (!mounted || pick == null) return;
    if (pick == 'delete') return _delete(t);
    final d = await _pickDay('${t.name} 哪一天不開', _defaultDay);
    if (d == null || !mounted) return;
    try {
      await _repo.setTableDayOff(t.id, d, true);
      _changed = true;
      if (mounted) showMessage(context, '${t.name} ${_tableDay(d)} 不開，其他天照常', top: true);
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _undoDayOff(ReservationTable t, DateTime d) async {
    try {
      await _repo.setTableDayOff(t.id, d, false);
      _changed = true;
      if (mounted) showMessage(context, '已取消，${t.name} ${_tableDay(d)} 照常開', top: true);
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _delete(ReservationTable t) async {
    final extra = t.onlyDate != null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(extra ? '刪除加開的 ${t.name}（${_tableDay(t.onlyDate!)}）？' : '永久刪除桌號 ${t.name}？'),
        content: Text(extra
            ? '這天就不會再有這張桌。舊訂位上的桌號照樣保留。\n已經有訂位排在這張桌的話，要先換到別桌才能刪。'
            : '每天都不會再出現在桌位設定、座位圖和排桌。舊訂位上的桌號照樣保留。\n今天以後還有訂位排在這張桌的話，要先換到別桌才能刪。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('刪除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repo.deleteReservationTable(t.id);
      _changed = true;
      if (mounted) showMessage(context, '已刪除桌號 ${t.name}', top: true);
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Widget _tile(ReservationTable t, int next, List<DateTime> offs) => ListTile(
        onTap: () => _edit(t, next),
        title: Text(t.name, style: TextStyle(fontWeight: FontWeight.w700, color: t.active ? null : AppColors.muted)),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              [
                if (t.onlyDate != null) '只有 ${_tableDay(t.onlyDate!)}',
                if (_floorOptions.length > 1) t.floor,
                '${t.seats} 人',
                if (t.combinable) '可併桌',
                if (!t.active) '已停用',
                if (!AppConfig.selfSignup) '排序 ${t.sort}', // 公版：清單本來就照順序排，不寫數字（操作驗收 2026-12-22）
              ].join('・'),
              style: const TextStyle(fontSize: AppType.small)),
          if (offs.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(spacing: 6, runSpacing: 6, children: [
                for (final d in offs)
                  InputChip(
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    label: Text('${_tableDay(d)} 不開', style: TextStyle(fontSize: AppType.small, color: AppColors.warn)),
                    side: BorderSide(color: AppColors.warn.withValues(alpha: .5)),
                    deleteIcon: const Icon(Icons.close, size: 16),
                    deleteButtonTooltipMessage: '取消，${_tableDay(d)} 照常開',
                    onDeleted: () => _undoDayOff(t, d),
                    onPressed: () => _undoDayOff(t, d),
                  ),
              ]),
            ),
        ]),
        // 公版：每天都有的桌按下去是選單（某一天不開／永久刪除），圖示用「⋯」，不用垃圾桶
        // （看起來一按就刪，沒人敢按；操作驗收 2026-12-22）；加開的桌只能刪，照舊垃圾桶
        trailing: AppConfig.selfSignup && t.onlyDate == null
            ? IconButton(
                tooltip: '${t.name}：某一天不開、刪除',
                icon: Icon(Icons.more_horiz, color: AppColors.muted),
                onPressed: () => _remove(t),
              )
            : IconButton(
                tooltip: '刪除桌號 ${t.name}',
                icon: Icon(Icons.delete_outline, color: AppColors.muted),
                onPressed: () => _remove(t),
              ),
      );

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) Navigator.of(context).pop(_changed);
        },
        child: Scaffold(
          appBar: AppBar(title: AppConfig.selfSignup ? settingsTitle('桌位') : Text(pageTitle('桌位設定', widget.storeName))),
          body: FutureBuilder<(List<ReservationTable>, List<TableDayOff>)>(
            future: _future,
            builder: (context, snap) {
              if (snap.hasError) return ErrorView(message: friendlyError(snap.error!), onRetry: _reload);
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final (all, offs) = snap.data!;
              final today = _today;
              final live = all.where((t) => !t.deleted).toList(); // 刪掉的不列（舊訂位照樣看得到桌號）
              final daily = live.where((t) => t.onlyDate == null).toList();
              final extra = live.where((t) => t.onlyDate != null && !t.onlyDate!.isBefore(today)).toList()
                ..sort((a, b) => a.onlyDate != b.onlyDate ? a.onlyDate!.compareTo(b.onlyDate!) : a.sort.compareTo(b.sort));
              final next = all.isEmpty ? 1 : all.map((t) => t.sort).reduce((a, b) => a > b ? a : b) + 1;
              List<DateTime> offsOf(ReservationTable t) => [for (final o in offs) if (o.tableId == t.id) o.date];
              Widget head(String s) => Padding(
                    padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
                    child: Text(s, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: FontWeight.w700)),
                  );
              return Scaffold(
                floatingActionButton: ReadOnlyGate(label: '新增桌位', child: FloatingActionButton.extended(
                  onPressed: () => _edit(null, next),
                  icon: const Icon(Icons.add),
                  label: const Text('新增桌位'),
                )),
                body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
                  Text(
                      AppConfig.selfSignup
                          ? '點桌號可以修改；某一天不開、刪除，按右邊的「⋯」。'
                          : '桌位順序會同步到時間軸。單日停用請在刪除選單選「只有某一天不開」。',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ReadOnlyGate(
                      label: '一次新增一排桌',
                      child: TextButton.icon(
                        key: const Key('tables-batch'),
                        onPressed: () => _batch(next),
                        icon: const Icon(Icons.playlist_add, size: 18),
                        label: const Text('一次新增一排（例：A1～A6）'),
                      ),
                    ),
                  ),
                  if (extra.isNotEmpty) ...[
                    head('加開的桌（只有那一天）'),
                    SectionCard(
                        padding: EdgeInsets.zero,
                        // 點一下的水波紋要畫在卡片上，不然被卡片底色蓋住
                        child: Material(type: MaterialType.transparency, child: Column(children: [for (final t in extra) _tile(t, next, const [])]))),
                  ],
                  head('每天都有的桌'),
                  SectionCard(
                        padding: EdgeInsets.zero,
                        // 點一下的水波紋要畫在卡片上，不然被卡片底色蓋住
                        child: Material(type: MaterialType.transparency, child: Column(children: [for (final t in daily) _tile(t, next, offsOf(t))]))),
                ]),
              );
            },
          ),
        ),
      );
}

/// 桌號有沒有被用掉（跟資料庫 reservation_tables_day_guard 一樣，ops 0337）：每天都有的桌不能同名，也不能跟
/// 今天以後加開的同名；只有一天加開的桌，不能跟每天都有的、同一天加開的同名（原本只檢查一邊，那天會有兩張 A1；
/// GPT CR-BK-24）。刪掉的不算；[exceptId] 是正在改的那張
bool tableNameTaken(List<ReservationTable> all, String name, DateTime? onlyDate, {String? exceptId, DateTime? today}) =>
    all.any((x) {
      if (x.deleted || x.id == exceptId || x.name != name) return false;
      final d = x.onlyDate;
      if (d == null) return true;
      return onlyDate == null ? !d.isBefore(today ?? bizToday()) : sameDay(d, onlyDate);
    });

/// 一次新增一排桌（實測 1210 #18，老闆 2026-12-11）：前綴 A、1 到 6 → A1～A6；每天都有的桌已經有同名的就跳過。
/// 數字不對（起比迄大、超過 30 張）回 null
({List<String> add, List<String> skip})? batchTablePlan(List<ReservationTable> all, String prefix, int from, int to) {
  final p = prefix.trim();
  if (from < 0 || to < from || to - from + 1 > 30) return null;
  final names = [for (var i = from; i <= to; i++) '$p$i'];
  return (
    add: [for (final n in names) if (!tableNameTaken(all, n, null)) n],
    skip: [for (final n in names) if (tableNameTaken(all, n, null)) n],
  );
}
