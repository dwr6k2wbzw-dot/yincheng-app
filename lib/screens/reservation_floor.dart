import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../services/clock.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../data/saas_words.dart';
import 'reservation_timeline.dart' show bizMinute, minuteLabel, seatedOn, clearedOn, noGuestAlerts, foodAlertIcon;

/// 訂位座位圖（老闆 2026-11-01，照 iCHEF 座位表的樣子）：平面圖 10 格寬，每張桌一個圓（吧台、小圓桌）或方塊（方桌），
/// 整張圖一次看完，兩指可以放大看人名；上方選時間（今天預設「現在」），每張桌顯示那個時間的狀態。
/// 點桌子＝訂位動作或登記現場客。老闆／店長可按「排版」長按拖曳桌子、點一下改桌形與大小，存在資料庫全店共用。
class ReservationFloorPlan extends StatefulWidget {
  const ReservationFloorPlan({
    super.key,
    required this.storeId,
    required this.day,
    required this.isToday,
    required this.list,
    required this.tables,
    required this.slots,
    required this.canArrange,
    required this.onTapReservation,
    required this.onTapEmpty,
    required this.onLayoutSaved,
    this.alertsOf = noGuestAlerts,
  });
  final String storeId;
  final DateTime day;
  final bool isToday;
  final List<Reservation> list;
  final List<ReservationTable> tables;
  final List<String> slots;
  final bool canArrange;
  final void Function(Reservation r) onTapReservation;
  final void Function(ReservationTable? table, int minute) onTapEmpty;
  final VoidCallback onLayoutSaved;

  /// 這組客人跟吃有關的提醒（過敏、吃素…），桌上放一個紅色小圖示（B-05）
  final List<String> Function(Reservation r) alertsOf;

  @override
  State<ReservationFloorPlan> createState() => _ReservationFloorPlanState();
}

/// 平面圖的格子：10 格寬（隱城吧台 A1～A8 一排 8 張、右邊還放得下 B／C／D 桌）；一格 64 邏輯像素，縮到手機寬度剛好整張看完
const _cols = 10;
const _cell = 64.0;
const _gap = 6.0;
const _minRows = 7; // 排版時至少留幾列，才有地方拖
const _viewRows = 4; // 平常看的時候：桌子只有一兩列就不要留一大片空白（B-08）

/// 一張桌在某個時間的狀態
enum _Seat { free, upcoming, seated, cleared }

class _TableState {
  _TableState(this.seat, this.r, {this.next, this.later = 0, this.primary = true, this.on = const []});
  final _Seat seat;
  /// 同一個時間點佔著這張桌的每一組（2 組以上＝撞桌，第四份報告 #05：座位圖原本只顯示其中一組）
  final List<Reservation> on;
  int get clash => on.length;
  final Reservation? r; // 佔著這張桌的訂位
  final Reservation? next; // 空桌時：接下來的訂位（排好桌、還沒到時間）
  final int later; // 空桌時：之後還有幾組排在這張桌（含 next）
  final bool primary; // 併桌：只在第一張桌顯示完整資料
}

class _ReservationFloorPlanState extends State<ReservationFloorPlan> {
  int? _minute; // null＝現在（只有今天可以）
  Timer? _tick;
  bool _arranging = false;
  bool _saving = false;
  late List<ReservationTable> _draft; // 排版中的位置
  final _tc = TransformationController();
  double _fit = 1; // 整張圖剛好塞進寬度的縮放
  double _viewW = 360; // 平面圖可視範圍的寬
  double _scale = 1; // 目前縮放（決定桌子上顯示多少字）
  bool _zoomed = false;
  static String? _floorPick; // 記住上次看的樓層（換天、重開頁面都一樣）

  @override
  void initState() {
    super.initState();
    if (widget.isToday) _tick = Timer.periodic(const Duration(minutes: 1), (_) => mounted ? setState(() {}) : null);
    _draft = _autoPlace(widget.tables);
    _tc.addListener(_onTransform);
  }

  @override
  void didUpdateWidget(covariant ReservationFloorPlan old) {
    super.didUpdateWidget(old);
    if (!_arranging && old.tables != widget.tables) _draft = _autoPlace(widget.tables);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _tc.removeListener(_onTransform);
    _tc.dispose();
    super.dispose();
  }

  bool _shownDetailed = false; // 上次畫的時候是不是「放大版」（跨過門檻才重畫，手指動不重畫整張圖）
  void _onTransform() {
    _scale = _tc.value.getMaxScaleOnAxis();
    if (_detailed != _shownDetailed) setState(() {});
  }

  bool get _detailed => _tc.value.getMaxScaleOnAxis() >= _fit * 1.6;

  Repository get _repo => AppScope.of(context).repo;

  int get _nowMinute {
    final n = taipeiNow();
    return bizMinute(n.hour * 60 + n.minute);
  }

  /// 正在看的時間（營業日分鐘數）
  int get _viewMinute {
    if (_minute != null) return _minute!;
    if (widget.isToday) return _nowMinute;
    final s = [for (final s in widget.slots) bizMinute(minutesOf(s))];
    return s.isEmpty ? 19 * 60 : s.reduce((a, b) => a < b ? a : b);
  }

  int _minuteOf(DateTime t) {
    final l = toTaipei(t);
    final d = DateTime(l.year, l.month, l.day);
    final m = l.hour * 60 + l.minute;
    if (d.isAfter(widget.day)) return m + 1440 * calendarDaysBetween(widget.day, d);
    return bizMinute(m);
  }

  /// 沒排過位置的桌子：照 sort 由左到右、由上到下排在已排的桌子下面
  /// [dayOff]：排版時連「這天不開」的桌一起放。位置是每天共用的，看不到它就會把別張桌拖到它上面，
  /// 隔天開了兩張疊在一起（GPT CR-BK-27）
  static List<ReservationTable> _autoPlace(List<ReservationTable> tables, {bool dayOff = false}) {
    // 每個樓層各自排（位置是每層自己的座標）
    final act = tables.where((t) => t.active || (dayOff && t.dayOff)).toList();
    final floors = {for (final t in act) t.floor};
    return [for (final f in floors) ..._autoPlaceFloor(act.where((t) => t.floor == f).toList())];
  }

  static List<ReservationTable> _autoPlaceFloor(List<ReservationTable> act) {
    act.sort((a, b) => a.sort != b.sort ? a.sort.compareTo(b.sort) : a.name.compareTo(b.name));
    final placed = <ReservationTable>[], loose = <ReservationTable>[];
    final taken = <(int, int)>{};
    for (final t in act) {
      final cells = [
        if (t.placed)
          for (var x = 0; x < t.w; x++)
            for (var y = 0; y < t.h; y++) (t.posX! + x, t.posY! + y),
      ];
      // 沒排過、超出右邊、或已經被別張桌佔走的（以前就疊到的）：放到下面的空位
      if (cells.isEmpty || t.posX! + t.w > _cols || cells.any(taken.contains)) {
        loose.add(t);
      } else {
        placed.add(t);
        taken.addAll(cells);
      }
    }
    final out = [...placed];
    var x = 0, y = placed.isEmpty ? 0 : placed.map((t) => t.posY! + t.h).reduce(math.max);
    for (final t in loose) {
      while (taken.contains((x, y))) {
        x++;
        if (x >= _cols) {
          x = 0;
          y++;
        }
      }
      out.add(t.copyWith(posX: x, posY: y, w: 1, h: 1));
      taken.add((x, y));
      x++;
      if (x >= _cols) {
        x = 0;
        y++;
      }
    }
    return out;
  }

  /// 每張桌在 _viewMinute 的狀態
  Map<String, _TableState> _states(List<ReservationTable> tables) {
    final m = _viewMinute;
    final shown = widget.list.where((r) => r.active).toList();
    final out = <String, _TableState>{};
    for (final t in tables) {
      Reservation? occ;
      var seat = _Seat.free;
      Reservation? next;
      var bestNext = 1 << 30;
      var later = 0;
      final on = <Reservation>[];
      for (final r in shown.where((r) => r.tableIds.contains(t.id))) {
        final seatedAt = seatedOn(r);
        final clearedAt = clearedOn(r);
        final start = seatedAt != null ? _minuteOf(seatedAt) : bizMinute(minutesOf(r.time));
        // 這個時間點佔著桌的（已入座沒清桌、入座到清桌之間、還沒入座的 2 小時內）都算，數到 2 組以上＝撞桌
        if (clearedAt != null ? (start <= m && m < _minuteOf(clearedAt)) : (seatedAt != null ? m >= start : (start <= m && m < start + 120))) {
          on.add(r);
        }
        if (clearedAt != null) {
          final end = _minuteOf(clearedAt);
          if (start <= m && m < end) {
            occ = r;
            seat = _Seat.seated;
          } else if (end <= m && m < end + 20 && occ == null) {
            occ = r; // 剛清桌 20 分鐘內：淡淡標一下，方便知道剛走
            seat = _Seat.cleared;
          }
          continue;
        }
        if (seatedAt != null) {
          // 已入座還沒清桌：從入座起一直佔著
          if (m >= start) {
            occ = r;
            seat = _Seat.seated;
          }
          continue;
        }
        // 還沒入座：預計佔 2 小時
        if (start <= m && m < start + 120) {
          if (occ == null || seat != _Seat.seated) {
            occ = r;
            seat = _Seat.upcoming;
          }
        } else if (start > m) {
          later++;
          if (start < bestNext) {
            bestNext = start;
            next = r;
          }
        }
      }
      // 併桌：同一組佔多張桌，只在第一張（照位置順序）顯示完整資料
      var primary = true;
      if (occ != null && occ.tableIds.length > 1) {
        final mine = tables.where((x) => occ!.tableIds.contains(x.id)).toList()
          ..sort((a, b) => (a.posY ?? 0) != (b.posY ?? 0) ? (a.posY ?? 0).compareTo(b.posY ?? 0) : (a.posX ?? 0).compareTo(b.posX ?? 0));
        primary = mine.isNotEmpty && mine.first.id == t.id;
      }
      // 之後排在這張桌的訂位（老闆 2026-11-01：排完桌，座位圖要看得到是誰）；併桌也只在第一張顯示名字
      var nextPrimary = true;
      if (occ == null && next != null && next.tableIds.length > 1) {
        final mine = tables.where((x) => next!.tableIds.contains(x.id)).toList()
          ..sort((a, b) => (a.posY ?? 0) != (b.posY ?? 0) ? (a.posY ?? 0).compareTo(b.posY ?? 0) : (a.posX ?? 0).compareTo(b.posX ?? 0));
        nextPrimary = mine.isNotEmpty && mine.first.id == t.id;
      }
      out[t.id] = _TableState(seat, occ,
          next: occ == null ? next : null, later: occ == null ? later : 0, primary: occ == null ? nextPrimary : primary, on: on);
    }
    return out;
  }

  // ---------------- 縮放 ----------------

  /// 放大後桌上的人名、時間要到手機上 12 點以上才看得清楚（2026-11-12 健檢）：
  /// 原本最多放大到 1 倍，手機上整張圖約 0.5 倍，放大後實際字只有 9 點左右；改成至少 1.3 倍
  double get _zoomScale => math.max(_fit * 1.8, 1.3);

  /// 平面圖那一塊的高度：平常剛好放整張圖；放大時桌子只有一兩列也留高一點，看得到上下
  double _viewHeight(double canvasH, bool zoomed) =>
      zoomed ? math.min(canvasH * _zoomScale, math.max(canvasH * _fit, 320.0)) : canvasH * _fit;

  /// 放大時要看哪裡：有客人（或等一下有客人）的桌裡，離大家中間最近的那張；都沒有就全部的桌。
  /// 原本照整張圖的正中央放大，桌子都排在上面一列的店只看得到一片空白（B-08）
  Offset _zoomFocus(List<ReservationTable> tables, Map<String, _TableState> states) {
    const u = _cell + _gap;
    Offset mid(ReservationTable t) => Offset((t.posX! + t.w / 2) * u, (t.posY! + t.h / 2) * u);
    final busy = [for (final t in tables) if (states[t.id]?.r != null || states[t.id]?.next != null) mid(t)];
    final all = busy.isEmpty ? [for (final t in tables) mid(t)] : busy;
    if (all.isEmpty) return Offset.zero;
    final c = all.reduce((a, b) => a + b) / all.length.toDouble();
    return all.reduce((a, b) => (a - c).distance <= (b - c).distance ? a : b);
  }

  void _setZoom(bool zoomIn, {required Size canvas, required Offset focus}) {
    final s = zoomIn ? _zoomScale : _fit;
    // 縮小：回到左上整張圖。放大：那張桌放中間，但不要露出圖外面的空白
    double at(double view, double size, double p) =>
        !zoomIn || size * s <= view ? 0 : (view / 2 - p * s).clamp(view - size * s, 0.0).toDouble();
    _tc.value = Matrix4.identity()
      ..translateByDouble(at(_viewW, canvas.width, focus.dx), at(_viewHeight(canvas.height, zoomIn), canvas.height, focus.dy), 0, 1)
      ..scaleByDouble(s, s, s, 1);
    setState(() => _zoomed = zoomIn);
  }

  // ---------------- 排版 ----------------

  void _startArrange() => setState(() {
        _arranging = true;
        _draft = _autoPlace(widget.tables, dayOff: true);
      });

  Future<void> _saveArrange() async {
    setState(() => _saving = true);
    try {
      await _repo.saveTableLayout(widget.storeId, _draft);
      if (!mounted) return;
      setState(() {
        _arranging = false;
        _saving = false;
      });
      showMessage(context, '座位圖已儲存');
      widget.onLayoutSaved();
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showMessage(context, friendlyError(e), error: true);
    }
  }

  bool _fits(ReservationTable t, int x, int y, int w, int h) {
    if (x < 0 || y < 0 || x + w > _cols) return false;
    for (final o in _draft) {
      if (o.id == t.id || o.floor != t.floor) continue;
      final ox = o.posX!, oy = o.posY!;
      if (x < ox + o.w && ox < x + w && y < oy + o.h && oy < y + h) return false;
    }
    return true;
  }

  void _move(ReservationTable t, int x, int y) {
    if (!_fits(t, x, y, t.w, t.h)) return;
    setState(() => _draft = [for (final o in _draft) o.id == t.id ? o.copyWith(posX: x, posY: y) : o]);
  }

  Future<void> _editTable(ReservationTable t) async {
    var w = t.w, h = t.h, round = t.isRound, floor = t.floor;
    const floorOptions = ['1F', '2F', '3F'];
    final ok = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      backgroundColor: AppColors.card,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('${t.name}・桌形與大小', style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
              const SizedBox(height: 4),
              Text('圓＝吧台、小圓桌；方＝方桌、沙發區。長桌可以拉成 2～3 格寬。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 14),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, icon: Icon(Icons.circle_outlined), label: Text('圓桌')),
                  ButtonSegment(value: false, icon: Icon(Icons.crop_square), label: Text('方桌')),
                ],
                selected: {round},
                showSelectedIcon: false,
                onSelectionChanged: (v) => set(() => round = v.first),
              ),
              const SizedBox(height: 10),
              Row(children: [
                const Text('樓層', style: TextStyle(fontSize: AppType.body)),
                const Spacer(),
                SegmentedButton<String>(
                  segments: [for (final f in floorOptions) ButtonSegment(value: f, label: Text(f))],
                  selected: {floorOptions.contains(floor) ? floor : floorOptions.first},
                  showSelectedIcon: false,
                  style: const ButtonStyle(visualDensity: VisualDensity(horizontal: -2, vertical: 0)),
                  onSelectionChanged: (v) => set(() => floor = v.first),
                ),
              ]),
              const SizedBox(height: 4),
              _stepper('寬', w, (v) => set(() => w = v)),
              _stepper('高', h, (v) => set(() => h = v)),
              const SizedBox(height: 12),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('確定')),
            ]),
          ),
        ),
      ),
    );
    if (ok != true) return;
    final shape = round ? 'round' : 'square';
    final moved = t.copyWith(floor: floor);
    if (floor != t.floor) {
      // 換樓層：放到那層最下面的空位，順便切過去看
      final onFloor = _draft.where((o) => o.floor == floor && o.id != t.id).toList();
      final startY = onFloor.isEmpty ? 0 : onFloor.map((o) => o.posY! + o.h).reduce(math.max);
      for (var y = startY; y < startY + 20; y++) {
        for (var x = 0; x <= _cols - w; x++) {
          if (_fits(moved, x, y, w, h)) {
            setState(() {
              _draft = [for (final o in _draft) o.id == t.id ? o.copyWith(posX: x, posY: y, w: w, h: h, shape: shape, floor: floor) : o];
              _floorPick = floor;
            });
            return;
          }
        }
      }
      // 那層找不到空位：不要退回舊樓層的座標找（會跟舊樓層的桌重疊；健檢 2026-11-01 Bug 6）
      if (mounted) showMessage(context, '$floor 放不下這張桌，先把那層的桌子移一移', error: true);
      return;
    }
    final x = t.posX!, y = t.posY!;
    // 放不下就往左上找最近的空位
    for (var dy = 0; dy < 12; dy++) {
      for (var dx = 0; dx < _cols; dx++) {
        final nx = x - dx, ny = y - dy;
        if (_fits(moved, nx, ny, w, h)) {
          setState(() => _draft = [for (final o in _draft) o.id == t.id ? o.copyWith(posX: nx, posY: ny, w: w, h: h, shape: shape) : o]);
          return;
        }
      }
    }
    if (mounted) showMessage(context, '這個大小放不進去，先把旁邊的桌子移開', error: true);
  }

  Widget _stepper(String label, int v, ValueChanged<int> onChanged) => Row(children: [
        Text(label, style: const TextStyle(fontSize: AppType.body)),
        const Spacer(),
        IconButton(onPressed: v > 1 ? () => onChanged(v - 1) : null, icon: const Icon(Icons.remove_circle_outline)),
        SizedBox(width: 40, child: Text('$v 格', textAlign: TextAlign.center, style: const TextStyle(fontFeatures: tabular))),
        IconButton(onPressed: v < 3 ? () => onChanged(v + 1) : null, icon: const Icon(Icons.add_circle_outline)),
      ]);

  // ---------------- 畫面 ----------------

  List<String> get _floors {
    final f = {for (final t in widget.tables.where((t) => t.active)) t.floor, for (final t in _draft) t.floor}.toList()..sort();
    return f.isEmpty ? const ['1F'] : f;
  }

  String get _floor {
    final fs = _floors;
    if (_floorPick != null && fs.contains(_floorPick)) return _floorPick!;
    // 預設看桌子最多的那層（隱城主要座位在二樓）
    final all = _arranging ? _draft : widget.tables.where((t) => t.active).toList();
    String best = fs.first;
    var bestN = -1;
    for (final f in fs) {
      final n = all.where((t) => t.floor == f).length;
      if (n > bestN) {
        bestN = n;
        best = f;
      }
    }
    return best;
  }

  Map<String, int> _short = const {}; // 位子不夠的訂位 → 排的桌一共幾個位子（B-09）

  @override
  Widget build(BuildContext context) {
    _short = shortSeats(widget.list, widget.tables);
    final allTables = _arranging ? _draft : _autoPlace(widget.tables);
    final floor = _floor;
    final tables = allTables.where((t) => t.floor == floor).toList();
    final states = _arranging ? const <String, _TableState>{} : _states(allTables);
    final shown = widget.list.where((r) => r.active).toList();
    final known = {for (final t in widget.tables) t.id};
    final unassigned = shown.where((r) => !r.tableIds.any(known.contains)).toList()..sort((a, b) => a.time.compareTo(b.time));
    final m = _viewMinute;
    // 已排桌、還沒入座、時間還沒到的訂位（老闆 2026-11-01：排完桌要看得到是誰坐哪）
    final tableName = {for (final t in widget.tables) t.id: t.name};
    final assigned = shown
        .where((r) => r.tableIds.any(known.contains) && seatedOn(r) == null && clearedOn(r) == null)
        .where((r) => bizMinute(minutesOf(r.time)) > m)
        .toList()
      ..sort((a, b) => bizMinute(minutesOf(a.time)).compareTo(bizMinute(minutesOf(b.time))));
    // 這個時間店裡（或預計）的人數、空桌數
    final seenRes = <String>{};
    var guests = 0, freeTables = 0;
    // 已經入座、還沒排桌的也算進人數，另外寫幾組還沒排桌（第三輪實測 #8：上面 3 組 5 位、座位圖寫 0 人）
    final seatedNoTable = unassigned.where((r) {
      final at = seatedOn(r);
      return at != null && clearedOn(r) == null && _minuteOf(at) <= m;
    }).toList();
    for (final r in seatedNoTable) {
      if (seenRes.add(r.id)) guests += r.party;
    }
    for (final t in allTables) {
      final s = states[t.id];
      if (s == null) continue;
      // 撞桌的每一組都要算（原本只算畫在桌上的那組，店內人數會少；GPT CR-BK-26）
      for (final r in s.on) {
        if (seenRes.add(r.id)) guests += r.party;
      }
      if (s.on.isEmpty && t.floor == floor) freeTables++;
    }
    final used = tables.isEmpty ? 0 : tables.map((t) => t.posY! + t.h).reduce(math.max);
    final rows = _arranging ? math.max(_minRows, used) + 2 : math.max(_viewRows, used);
    const canvasW = _cols * _cell + (_cols - 1) * _gap;
    final canvasH = rows * _cell + (rows - 1) * _gap;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.tables.where((t) => t.active).isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(sw('還沒有設定桌位：老闆或店長按右上角「桌位設定」新增桌子。'), style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
        ),
      if (!_arranging) _timeBar(),
      if (!_arranging) const SizedBox(height: 10),
      Container(
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: _arranging ? AppColors.primary.withValues(alpha: 0.6) : AppColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // 樓層分頁（照 iCHEF：1F／2F…；只有一層就不顯示）
          if (_floors.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
              child: Row(children: [
                for (final f in _floors) ...[
                  ChoiceChip(
                    selected: f == floor,
                    showCheckmark: false,
                    label: Text(f, style: TextStyle(fontFeatures: tabular, fontWeight: f == floor ? FontWeight.w700 : FontWeight.w500)),
                    onSelected: (_) => setState(() {
                      _floorPick = f;
                      _zoomed = false;
                      _tc.value = Matrix4.identity()..scaleByDouble(_fit, _fit, _fit, 1);
                    }),
                    visualDensity: VisualDensity.compact,
                  ),
                  const SizedBox(width: 6),
                ],
                const Spacer(),
                Text('${tables.length} 桌', style: TextStyle(fontSize: AppType.caption, color: AppColors.muted, fontFeatures: tabular)),
              ]),
            ),
          // 標題列：時間、人數、空桌、放大；排版時換成說明＋取消／儲存
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 6, 0),
            child: Row(children: [
              Expanded(
                child: _arranging
                    ? Text('長按桌子拖到想要的位置；點一下改圓／方、大小、樓層', style: TextStyle(color: AppColors.muted, fontSize: AppType.small))
                    // 320 寬的手機放不下一行就換行，不會跑到放大鈕底下（第四份報告 Q28）
                    : Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                        Text(_minute == null && widget.isToday ? '現在 ${minuteLabel(m)}' : minuteLabel(m),
                            style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: tabular)),
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.person, size: 13, color: AppColors.muted),
                          const SizedBox(width: 2),
                          Text('$guests', style: TextStyle(fontSize: AppType.small, color: AppColors.muted, fontFeatures: tabular)),
                        ]),
                        Text('空 $freeTables 桌', style: TextStyle(fontSize: AppType.small, color: AppColors.muted, fontFeatures: tabular)),
                        if (seatedNoTable.isNotEmpty)
                          Text('${seatedNoTable.length} 組入座了還沒排桌',
                              key: const Key('floor-no-table'), style: TextStyle(fontSize: AppType.small, color: AppColors.warn)),
                      ]),
              ),
              if (!_arranging)
                IconButton(
                  tooltip: _zoomed ? '看整張圖' : '放大看人名',
                  onPressed: () => _setZoom(!_zoomed, canvas: Size(canvasW, canvasH), focus: _zoomFocus(tables, states)),
                  icon: Icon(_zoomed ? Icons.zoom_out_map : Icons.zoom_in, size: 20),
                ),
              if (widget.canArrange && !_arranging)
                TextButton.icon(
                  onPressed: _startArrange,
                  icon: const Icon(Icons.open_with, size: 16),
                  label: const Text('排版'),
                ),
              if (_arranging) ...[
                TextButton(onPressed: _saving ? null : () => setState(() => _arranging = false), child: const Text('取消')),
                FilledButton(
                  onPressed: _saving ? null : _saveArrange,
                  child: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('儲存'),
                ),
              ],
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            child: LayoutBuilder(builder: (c, box) {
              final fit = math.min(1.0, box.maxWidth / canvasW);
              if (fit != _fit) {
                _fit = fit;
                if (!_zoomed) {
                  // 第一次（或寬度變了）：整張圖剛好塞進寬度
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && !_zoomed) _tc.value = Matrix4.identity()..scaleByDouble(fit, fit, fit, 1);
                  });
                }
              }
              // 排版時用 1:1 的格子（手指才抓得到），畫面高度固定、可以拖著看
              final arrangeScale = math.max(fit, 0.85);
              final viewH = _arranging ? math.min(canvasH * arrangeScale, 460.0) : _viewHeight(canvasH, _zoomed);
              _viewW = box.maxWidth;
              return SizedBox(
                height: viewH,
                child: InteractiveViewer(
                  transformationController: _tc,
                  constrained: false,
                  minScale: fit,
                  maxScale: 2.5,
                  boundaryMargin: const EdgeInsets.all(8),
                  panEnabled: true,
                  child: SizedBox(
                    width: canvasW,
                    height: canvasH,
                    child: _canvas(tables, states, rows),
                  ),
                ),
              );
            }),
          ),
        ]),
      ),
      if (!_arranging) ...[
        const SizedBox(height: 10),
        _legend(),
        if (unassigned.isNotEmpty) ...[
          const SizedBox(height: 14),
          Row(children: [
            Icon(Icons.table_restaurant_outlined, size: 16, color: AppColors.warn),
            const SizedBox(width: 6),
            Text('未排桌 ${unassigned.length} 組', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.warn)),
            const SizedBox(width: 8),
            Text('點一下排桌', style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final r in unassigned)
              ActionChip(
                onPressed: () => widget.onTapReservation(r),
                avatar: Text('${r.party}', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.warn, fontFeatures: tabular)),
                label: Text('${r.time} ${r.name}'),
                side: BorderSide(color: AppColors.warn.withValues(alpha: 0.6)),
              ),
          ]),
        ],
        if (assigned.isNotEmpty) ...[
          const SizedBox(height: 14),
          Row(children: [
            Icon(Icons.event_seat_outlined, size: 16, color: AppColors.primary),
            const SizedBox(width: 6),
            Text('之後已排桌 ${assigned.length} 組', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final r in assigned)
              ActionChip(
                onPressed: () => widget.onTapReservation(r),
                avatar: Text('${r.party}', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary, fontFeatures: tabular)),
                label: Text('${r.time} ${[for (final id in r.tableIds) if (tableName[id] != null) tableName[id]!].join('＋')} ${r.name}'),
                side: BorderSide(color: AppColors.primary.withValues(alpha: 0.5)),
              ),
          ]),
        ],
        const SizedBox(height: 8),
        Text('點空桌登記現場客，雙指放大查看姓名。',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.5)),
      ],
    ]);
  }

  Widget _canvas(List<ReservationTable> tables, Map<String, _TableState> states, int rows) {
    // 這裡在 LayoutBuilder 裡面建，_fit 已經算好；記下這次畫的是哪一版，縮放跨過門檻才重畫
    _shownDetailed = _detailed;
    double px(int v) => v * (_cell + _gap);
    return Stack(children: [
      // 排版時：每一格都是放置區
      if (_arranging)
        for (var y = 0; y < rows; y++)
          for (var x = 0; x < _cols; x++)
            Positioned(
              left: px(x),
              top: px(y),
              width: _cell,
              height: _cell,
              child: DragTarget<ReservationTable>(
                onWillAcceptWithDetails: (d) => _fits(d.data, x, y, d.data.w, d.data.h),
                onAcceptWithDetails: (d) => _move(d.data, x, y),
                builder: (c, cand, rej) => Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    border: Border.all(color: cand.isNotEmpty ? AppColors.primary : AppColors.line.withValues(alpha: 0.7), width: cand.isNotEmpty ? 2 : 0.6),
                    color: cand.isNotEmpty ? AppColors.primary.withValues(alpha: 0.12) : null,
                  ),
                ),
              ),
            ),
      for (final t in tables)
        Positioned(
          left: px(t.posX!),
          top: px(t.posY!),
          width: px(t.w) - _gap,
          height: px(t.h) - _gap,
          child: _arranging
              ? LongPressDraggable<ReservationTable>(
                  data: t,
                  delay: const Duration(milliseconds: 200),
                  feedback: Transform.scale(
                    scale: math.max(_scale, 0.85),
                    alignment: Alignment.topLeft,
                    child: SizedBox(width: px(t.w) - _gap, height: px(t.h) - _gap, child: _tableCard(t, null, lifted: true)),
                  ),
                  childWhenDragging: Opacity(opacity: 0.25, child: _tableCard(t, null)),
                  child: GestureDetector(onTap: () => _editTable(t), child: _tableCard(t, null)),
                )
              : _tableCard(t, states[t.id]),
        ),
    ]);
  }

  /// 時間列：今天有「現在」，之後是每個時段
  Widget _timeBar() {
    // 今天已經過了的時段收起來（第三輪實測 #8；正在看的那個留著）
    final now = widget.isToday ? _nowMinute : null;
    final slots = [
      for (final s in widget.slots)
        if (now == null || bizMinute(minutesOf(s)) >= now || bizMinute(minutesOf(s)) == _minute) bizMinute(minutesOf(s))
    ]..sort();
    final chips = <(int?, String)>[
      if (widget.isToday) (null, '現在'),
      for (final s in slots) (s, minuteLabel(s)),
    ];
    final cur = _minute;
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: chips.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (c, i) {
          final (v, label) = chips[i];
          final sel = v == cur || (v == null && cur == null && widget.isToday) || (cur == null && !widget.isToday && i == 0);
          return ChoiceChip(
            selected: sel,
            showCheckmark: false,
            label: Text(label, style: TextStyle(fontFeatures: tabular, fontWeight: sel ? FontWeight.w700 : FontWeight.w500)),
            onSelected: (_) => setState(() => _minute = v),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
            visualDensity: VisualDensity.compact,
          );
        },
      ),
    );
  }

  Widget _legend() {
    Widget dot(Color c, String label, {bool outline = false}) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: outline ? null : c.withValues(alpha: 0.35),
              border: Border.all(color: c.withValues(alpha: outline ? 0.6 : 0.9)),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
        ]);
    return Wrap(spacing: 14, runSpacing: 6, children: [
      dot(AppColors.muted, '空桌', outline: true),
      dot(AppColors.primary, '有訂位'),
      dot(AppColors.good, '已入座'),
      dot(AppColors.muted, '剛清桌'),
      if (widget.list.any((r) => r.active && widget.alertsOf(r).isNotEmpty))
        Row(key: const Key('floor-legend-food'), mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.no_food, size: 12, color: AppColors.bad),
          const SizedBox(width: 5),
          Text('過敏、吃素', style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
        ]),
    ]);
  }

  Future<void> _bookedTableMenu(ReservationTable t, Reservation next, int later) async {
    final view = _viewMinute;
    final pick = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: AppColors.card,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('${t.name}・${t.seats} 人桌',
                style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700)),
          ),
          ListTile(
            leading: Icon(Icons.event_seat_outlined, color: AppColors.primary),
            title: Text('${next.time}　${next.name}・${next.party} 位'),
            subtitle: Text(later > 1 ? '之後還有 ${later - 1} 組排在這桌' : '已排在這桌，點開看訂位'),
            onTap: () => Navigator.pop(c, 0),
          ),
          ListTile(
            leading: const Icon(Icons.person_add_alt_outlined),
            title: const Text('現在先坐其他客人／新增訂位'),
            subtitle: Text('${next.time} 前要把桌子空出來', style: TextStyle(color: AppColors.muted)),
            onTap: () => Navigator.pop(c, 1),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (!mounted || pick == null) return;
    if (pick == 0) {
      widget.onTapReservation(next);
    } else {
      widget.onTapEmpty(t, view);
    }
  }

  /// 一張桌：圓（吧台、小圓桌）或方；縮小時只放桌號＋人數（像 iCHEF），放大才放人名、時間
  Widget _tableCard(ReservationTable t, _TableState? s, {bool lifted = false}) {
    final seat = s?.seat ?? _Seat.free;
    final r = s?.r;
    final Color accent = switch (seat) {
      _Seat.free => AppColors.muted,
      _Seat.upcoming => AppColors.primary,
      _Seat.seated => AppColors.good,
      _Seat.cleared => AppColors.muted,
    };
    final filled = seat == _Seat.upcoming || seat == _Seat.seated;
    // 空桌但之後有排訂位：金色細框＋淡底，一眼看得出這桌晚點有人
    final booked = !filled && !_arranging && s?.next != null;
    final bg = filled
        ? accent.withValues(alpha: 0.24)
        : booked
            ? AppColors.primary.withValues(alpha: 0.12)
            : (seat == _Seat.cleared ? AppColors.muted.withValues(alpha: 0.12) : AppColors.cardHigh);
    final border = _arranging
        ? AppColors.primary.withValues(alpha: 0.5)
        : (filled ? accent.withValues(alpha: 0.85) : (booked ? AppColors.primary.withValues(alpha: 0.85) : AppColors.line));
    final secondary = s != null && !s.primary; // 併桌的第二張以後
    final round = t.isRound && t.w == t.h;
    final detailed = _detailed && !_arranging;
    final nameColor = filled ? accent : AppColors.text;

    // 桌號 + 人數（永遠有）
    final count = r != null && filled && !secondary
        ? Text('${r.party}', style: TextStyle(fontSize: detailed ? 15 : 17, fontWeight: FontWeight.w600, height: 1, color: accent, fontFeatures: tabular))
        : secondary
            ? Text('併', style: TextStyle(fontSize: 11, height: 1.1, color: accent))
            // 整張圖縮到手機寬時 11 只剩 5px、看不見（操作驗收 2026-12-22）：公版縮小時放大一號
            : Text('${t.seats}', style: TextStyle(fontSize: detailed || !AppConfig.selfSignup ? 11 : 16, height: 1.1, color: AppColors.muted.withValues(alpha: 0.9), fontFeatures: tabular));
    final nameStyle = TextStyle(fontWeight: FontWeight.w700, fontSize: detailed ? 15 : 19, height: 1, color: nameColor);
    // 短桌號（A1）跟人數同一行；吧台1、靠窗沙發這種放不下的自己一行：縮小到放得下，會縮到看不清楚就分兩行
    // （2026-12-23 測試報告 B-07：原本放不下整個變空白，分不出哪張是哪張）
    Widget headFor(double width) {
      double widthOf(double size) {
        final p = TextPainter(
            text: TextSpan(text: t.name, style: nameStyle.copyWith(fontSize: size)),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1)
          ..layout();
        final w = p.width;
        p.dispose();
        return w;
      }

      if (widthOf(nameStyle.fontSize!) <= width - 15) {
        return Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(t.name, maxLines: 1, style: nameStyle),
          const SizedBox(width: 3),
          count,
        ]);
      }
      return Column(mainAxisSize: MainAxisSize.min, children: [
        if (widthOf(11) <= width)
          FittedBox(fit: BoxFit.scaleDown, child: Text(t.name, maxLines: 1, style: nameStyle))
        else
          Text(t.name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: nameStyle.copyWith(fontSize: 12, height: 1.1)),
        if (!_arranging) ...[const SizedBox(height: 2), count], // 排版時下面那行已經寫「4 人」
      ]);
    }

    Widget? sub;
    if (_arranging) {
      sub = Text(t.dayOff ? '這天不開' : '${t.seats} 人', style: TextStyle(fontSize: 11, color: t.dayOff ? AppColors.warn : AppColors.muted));
    } else if (detailed && r != null && filled) {
      sub = Column(mainAxisSize: MainAxisSize.min, children: [
        Text(secondary ? '併桌' : r.name,
            maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, height: 1.2, color: secondary ? AppColors.muted : AppColors.text)),
        Text(
          seat == _Seat.seated ? '${seatedOn(r) != null ? minuteLabel(_minuteOf(seatedOn(r)!)) : r.time} 入座' : '${r.time}${r.walkIn ? ' 現場' : ''}',
          maxLines: 1,
          style: TextStyle(fontSize: 9.5, height: 1.2, color: accent, fontWeight: FontWeight.w600, fontFeatures: tabular),
        ),
      ]);
    } else if (detailed && r != null && seat == _Seat.cleared) {
      sub = Text('剛清桌', style: TextStyle(fontSize: 10, color: AppColors.muted));
    } else if (s?.next != null) {
      // 之後排在這張桌的訂位：時間＋名字（＋還有幾組）；併桌第二張只標「併」
      final nx = s!.next!;
      final more = s.later > 1 ? ' +${s.later - 1}' : '';
      final n = nx.name.trim();
      sub = Column(mainAxisSize: MainAxisSize.min, children: [
        Text('${nx.time}${s.primary ? '' : ' 併'}$more',
            maxLines: 1,
            style: TextStyle(fontSize: detailed ? 9.5 : 12, height: 1.15, color: AppColors.primary, fontWeight: FontWeight.w700, fontFeatures: tabular)),
        if (s.primary && detailed)
          Text('$n ${nx.party}位',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 10, height: 1.15, color: AppColors.text.withValues(alpha: 0.85))),
      ]);
    } else if (!detailed && r != null && filled && !secondary) {
      // 縮小時：人名縮成兩個字，看得出是誰
      final n = r.name.trim();
      sub = Text(n.length > 3 ? n.substring(0, 3) : n, maxLines: 1, overflow: TextOverflow.clip,
          style: TextStyle(fontSize: 10.5, height: 1.1, color: AppColors.text.withValues(alpha: 0.85)));
    } else if (!detailed && seat == _Seat.cleared) {
      sub = Icon(Icons.cleaning_services_outlined, size: 11, color: AppColors.muted);
    }

    // 撞桌（第四份報告 #05）：同一時間兩組以上排在這張桌，紅框＋寫幾組，點進去看是哪幾組
    final clash = !_arranging && (s?.clash ?? 0) >= 2;
    if (clash) {
      final tag = Text('撞桌 ${s!.clash} 組',
          key: Key('floor-clash-${t.id}'),
          maxLines: 1,
          style: TextStyle(fontSize: detailed ? 9.5 : 11, height: 1.15, color: AppColors.bad, fontWeight: FontWeight.w700));
      sub = sub == null ? tag : Column(mainAxisSize: MainAxisSize.min, children: [sub, tag]);
    }
    // 這桌現在、或等一下那組：位子不夠標橘色；跟吃有關的提醒放一個紅色小圖示
    final who = _arranging || seat == _Seat.cleared ? null : (filled ? r : s?.next);
    final short = !clash && who != null && _short.containsKey(who.id);
    if (short && s!.primary) {
      final tag = Text('位子不夠',
          key: Key('floor-short-${t.id}'),
          maxLines: 1,
          style: TextStyle(fontSize: detailed ? 9.5 : 11, height: 1.15, color: AppColors.warn, fontWeight: FontWeight.w700));
      sub = sub == null ? tag : Column(mainAxisSize: MainAxisSize.min, children: [sub, tag]);
    }
    final alerts = who == null || !s!.primary ? const <String>[] : widget.alertsOf(who);
    final card = Material(
      color: Colors.transparent,
      child: Container(
        decoration: BoxDecoration(
          color: bg,
          shape: round ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: round ? null : BorderRadius.circular(AppRadius.sm + 2),
          border: Border.all(color: clash ? AppColors.bad : short ? AppColors.warn : border, width: clash || short ? 2 : (filled || booked ? 1.5 : 1)),
          boxShadow: lifted ? [BoxShadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 14, offset: const Offset(0, 6))] : null,
        ),
        padding: EdgeInsets.symmetric(horizontal: round ? 6 : 5, vertical: 4),
        child: LayoutBuilder(
          builder: (context, c) => Center(
            // 桌號兩行又有人名、時間時高度不夠：整塊縮一點，不要蓋出去
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(
                width: c.maxWidth,
                child: Column(mainAxisSize: MainAxisSize.min, children: [headFor(c.maxWidth), if (sub != null) ...[const SizedBox(height: 3), sub]]),
              ),
            ),
          ),
        ),
      ),
    );
    if (_arranging) return card;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (r != null && filled) {
          widget.onTapReservation(r);
        } else if (s?.next != null) {
          _bookedTableMenu(t, s!.next!, s.later); // 點有排訂位的空桌：看那組，或先登記其他客人
        } else {
          widget.onTapEmpty(t, _viewMinute);
        }
      },
      child: alerts.isEmpty
          ? card
          : Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
              card,
              Positioned(
                key: Key('floor-alert-${t.id}'),
                top: -2,
                right: -2,
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(color: AppColors.card, shape: BoxShape.circle),
                  child: foodAlertIcon(alerts, size: detailed ? 13 : 18),
                ),
              ),
            ]),
    );
  }
}
