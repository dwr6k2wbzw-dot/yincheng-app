// 早餐店、小吃店的「點單」分頁（ops 0274、0275；老闆 2026-12-16，GPT 審過計畫）：
// 取代原本的「訂位」分頁。兩個畫面一鍵切換、記在這台裝置（`pos_view_<店>`）：
//   櫃檯點單：左分類、中間餐點按鈕、右邊這張單（手機：下面一條，點開看這張單）；送出就接單。
//   訂單看板：新單（掃碼要接單）／製作中／待取餐／待收款／今天全部；已出餐還沒收錢的卡片標紅。
// 收款算找零；還沒付款、還沒出餐的單可以改；已付款要加點另開一張追加單。
// 掃碼新單會念「有新的點單」、上面一直提醒到接單；連不上時寫清楚畫面可能不是最新的。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../services/voice.dart';
import '../theme.dart';
import '../widgets/auto_refresh.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/read_only.dart';
import 'pos_day_sheet.dart';

class PosScreen extends StatefulWidget {
  const PosScreen({super.key, required this.membership});
  final Membership membership;

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen>
    with WidgetsBindingObserver, AutoRefresh {
  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;

  PosMenu? _menu;
  List<PosOrder> _orders = const [];
  Object? _err;
  DateTime? _lastOk;
  bool _counter = true;
  PosBoardTab _tab = PosBoardTab.making;
  String _q = '';
  final Set<String> _seenPending = {};
  bool _firstOrders = true;
  bool _busy = false;

  // 櫃檯正在點的這張單
  List<PosDraftLine> _lines = const [];
  String _dine = 'out';
  String _source = 'counter';
  String? _cat;
  PosOrder? _editing; // 改單
  PosOrder? _parent; // 追加單
  String _clientKey = const Uuid().v4();
  final _guest = TextEditingController();
  final _tail = TextEditingController();
  final _note = TextEditingController();
  String? _tailErr;

  @override
  Duration get autoRefreshEvery => const Duration(seconds: 10);

  @override
  bool get autoRefreshPaused =>
      shownTab.value != null && shownTab.value != '點單';

  @override
  void initState() {
    super.initState();
    _loadView();
    posMenuChanged.addListener(_reloadMenu); // 菜單頁改了菜單：回來就是新的（Codex P2）
  }

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 第一次讀要等 initState 結束才能用 AppScope（在 initState 裡讀會出錯、畫面變成錯誤；Codex P2）
    if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void dispose() {
    posMenuChanged.removeListener(_reloadMenu);
    _guest.dispose();
    _tail.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _loadView() async {
    try {
      final v =
          (await SharedPreferences.getInstance()).getString('pos_view_$_store');
      if (v != null && mounted) setState(() => _counter = v != 'board');
    } catch (_) {}
  }

  void _setView(bool counter) {
    setState(() => _counter = counter);
    SharedPreferences.getInstance()
        .then((p) =>
            p.setString('pos_view_$_store', counter ? 'counter' : 'board'))
        .ignore();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait(
          [_repo.posMenu(_store), _repo.posOrders(_store, bizToday())]);
      if (!mounted) return;
      setState(() {
        _menu = r[0] as PosMenu;
        _takeOrders(r[1] as List<PosOrder>);
        _err = null;
        _lastOk = DateTime.now();
        _lastFull = DateTime.now();
        _fullDay = bizToday();
      });
    } catch (e) {
      if (mounted) setState(() => _err = e);
    }
    markRefreshed();
  }

  // 只抓有變動的單（老闆 2026-12-16）：每 5 分鐘、換營業日、或一次變動太多時才整批重抓
  DateTime? _lastFull;
  DateTime? _fullDay;

  @override
  Future<void> autoRefresh() async {
    try {
      final today = bizToday();
      final since = posDeltaSince(_orders);
      final full = since == null ||
          _lastFull == null ||
          _fullDay != today ||
          DateTime.now().difference(_lastFull!) >= const Duration(minutes: 5);
      var didFull = full;
      List<PosOrder> list;
      if (full) {
        list = await _repo.posOrders(_store, today);
      } else {
        final changed = await _repo.posOrdersChanged(_store, since);
        if (changed.length >= 500) {
          list = await _repo.posOrders(_store, today);
          didFull = true;
        } else {
          list = mergePosOrders(_orders, changed, today);
        }
      }
      if (!mounted) return;
      if (didFull) {
        _lastFull = DateTime.now();
        _fullDay = today;
      }
      setState(() {
        _takeOrders(list);
        _lastOk = DateTime.now();
      });
    } catch (_) {
      // 連不上：重畫一次，上面才會出現「連不上」那條（Codex P2）
      if (mounted) setState(() {});
      rethrow;
    }
  }

  /// 換上新的訂單；有沒看過的掃碼新單就念一聲
  void _takeOrders(List<PosOrder> list) {
    final pending = {
      for (final o in list)
        if (o.status == 'pending') o.id
    };
    final fresh = pending.difference(_seenPending);
    if (fresh.isNotEmpty && !_firstOrders) speak('有新的點單，${fresh.length} 張');
    _seenPending.addAll(pending);
    _firstOrders = false;
    _orders = list;
  }

  Future<void> _reloadMenu() async {
    try {
      final m = await _repo.posMenu(_store);
      if (mounted) setState(() => _menu = m);
    } catch (_) {}
  }

  Future<void> _act(Future<void> Function() f, {String? done}) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
      if (done != null && mounted) showMessage(context, done, top: true);
      await autoRefresh();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------- 櫃檯：這張單 ----------------
  void _clearDraft() => setState(() {
        _lines = const [];
        _editing = null;
        _parent = null;
        _guest.clear();
        _tail.clear();
        _note.clear();
        _tailErr = null;
        _dine = 'out';
        _source = 'counter';
        _clientKey = const Uuid().v4();
      });

  Future<void> _tapItem(PosItem it) async {
    if (_busy) return; // 送出中不能改購物車：送好會清空，新點的會不見（Codex P2）
    final menu = _menu!;
    if (it.soldOut) {
      showMessage(context, '「${it.name}」賣完了；長按可以改回有貨');
      return;
    }
    final groups = menu.groupsOf(it);
    if (groups.isEmpty) {
      setState(() => _lines = addDraftLine(_lines,
          PosDraftLine(itemId: it.id, name: it.name, unitPrice: it.price)));
      return;
    }
    final line = await showPosOptionSheet(context, it, groups);
    if (line != null && mounted && !_busy)
      setState(() => _lines = addDraftLine(_lines, line));
  }

  Future<void> _toggleSoldOut(PosItem it) async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(it.soldOut ? '「${it.name}」有貨了？' : '「${it.name}」賣完了？'),
              content: Text(it.soldOut
                  ? '改回有貨，客人和櫃檯又點得到。'
                  : '標賣完以後櫃檯、客人掃碼都點不到，有貨了再長按改回來。'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: Text(it.soldOut ? '改回有貨' : '標賣完')),
              ],
            ));
    if (ok != true) return;
    await _act(() => _repo.setPosSoldOut('item', it.id, !it.soldOut),
        done: it.soldOut ? '「${it.name}」有貨了' : '「${it.name}」標賣完了');
    await _reloadMenu();
  }

  bool _checkTail() {
    final t = _tail.text.trim();
    final bad = t.isNotEmpty && !RegExp(r'^\d{4}$').hasMatch(t);
    setState(() => _tailErr = bad ? '電話末碼請填 4 個數字' : null);
    return !bad;
  }

  Future<void> _submit({bool pay = false}) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    if (_lines.isEmpty || _busy || !_checkTail()) return;
    setState(() => _busy = true);
    _sheetSetState?.call(() {});
    String? payId;
    try {
      final note = _note.text.trim().isEmpty ? null : _note.text.trim();
      if (_editing != null) {
        await _repo.posEditOrder(_editing!.id, _lines, note: note ?? '');
        if (mounted)
          showMessage(context, '第 ${_editing!.number} 號改好了', top: true);
        payId = _editing!.id;
      } else {
        final r = await _repo.posCreateOrder(_store,
            clientKey: _clientKey,
            source: _source,
            dine: _dine,
            lines: _lines,
            note: note,
            guestName: _guest.text,
            phoneTail: _tail.text,
            parentId: _parent?.id);
        if (mounted) showMessage(context, '第 ${r.number} 號送出了', top: true);
        payId = r.id;
      }
      _clearDraft();
      if (mounted) Navigator.of(context).popUntil((r) => r is! ModalBottomSheetRoute);
      await autoRefresh();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      payId = null;
    } finally {
      if (mounted) setState(() => _busy = false);
      _sheetSetState?.call(() {});
    }
    if (pay && payId != null && mounted) {
      final o = _orders.where((o) => o.id == payId).firstOrNull;
      if (o != null && o.isUnpaid) await _pay(o);
    }
  }

  // ---------------- 看板：一張單的動作 ----------------
  Future<void> _pay(PosOrder o) async {
    final r = await showPosPaySheet(context, o);
    if (r == null) return;
    await _act(() => _repo.posPayOrder(o.id, r.method, received: r.received),
        done: r.method == 'cash' && r.received != null && r.received! > o.total
            ? '第 ${o.number} 號收好了，找 ${ntd(r.received! - o.total)}'
            : '第 ${o.number} 號收好了');
  }

  Future<void> _cancel(PosOrder o) async {
    final reason = await showPosCancelSheet(context, o);
    if (reason == null) return;
    await _act(() => _repo.posCancelOrder(o.id, reason),
        done: o.isPaid ? '第 ${o.number} 號退款了' : '第 ${o.number} 號取消了');
  }

  void _edit(PosOrder o) {
    if (_busy) return;
    final drafts = [for (final l in o.lines) draftFromLine(l)];
    if (drafts.contains(null)) {
      showMessage(context, '這張單有品項已經從菜單刪掉了，不能改；要加點請開追加單', error: true);
      return;
    }
    setState(() {
      _lines = drafts.cast<PosDraftLine>();
      _editing = o;
      _parent = null;
      _dine = o.dine;
      _guest.text = o.guestName ?? '';
      _tail.text = o.phoneTail ?? '';
      _note.text = o.note ?? '';
    });
    _setView(true);
  }

  void _addOn(PosOrder o) {
    if (_busy) return;
    _clearDraft();
    setState(() {
      _parent = o;
      _dine = o.dine;
      _guest.text = o.guestName ?? '';
      _tail.text = o.phoneTail ?? '';
    });
    _setView(true);
  }

  // ---------------- 畫面 ----------------
  @override
  Widget build(BuildContext context) {
    final menu = _menu;
    if (menu == null) {
      return _err != null
          ? ErrorView(message: friendlyError(_err!), onRetry: _load)
          : const Center(child: CircularProgressIndicator());
    }
    final pending = boardOrders(_orders, PosBoardTab.fresh, bizToday());
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _header(pending.length),
      if (_lastOk != null &&
          DateTime.now().difference(_lastOk!) > const Duration(seconds: 45))
        _strip(Icons.wifi_off, '連不上，畫面上的訂單可能不是最新的；網路好了會自己更新', AppColors.bad,
            key: const Key('pos-offline')),
      if (pending.isNotEmpty)
        InkWell(
          key: const Key('pos-pending-banner'),
          onTap: () {
            _setView(false);
            setState(() => _tab = PosBoardTab.fresh);
          },
          child: _strip(
              Icons.notifications_active_outlined,
              '${pending.length} 張掃碼新單等你接單（最久 ${pending.first.minutesSince(DateTime.now())} 分鐘）',
              pending.first.minutesSince(DateTime.now()) >= 3
                  ? AppColors.bad
                  : AppColors.warn),
        ),
      Expanded(child: _counter ? _counterView(menu) : _boardView()),
    ]);
  }

  Widget _strip(IconData icon, String text, Color color, {Key? key}) =>
      Container(
        key: key,
        color: color.withValues(alpha: 0.14),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
              child: Text(text,
                  style: TextStyle(color: color, fontWeight: AppFont.label))),
        ]),
      );

  Widget _header(int pendingCount) {
    final m = widget.membership;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(children: [
        Expanded(
          child: SegmentedButton<bool>(
            key: const Key('pos-view'),
            segments: [
              const ButtonSegment(
                  value: true,
                  label: Text('櫃檯點單'),
                  icon: Icon(Icons.point_of_sale_outlined)),
              ButtonSegment(
                  value: false,
                  label:
                      Text(pendingCount > 0 ? '訂單看板（$pendingCount）' : '訂單看板'),
                  icon: const Icon(Icons.view_kanban_outlined)),
            ],
            selected: {_counter},
            showSelectedIcon: false,
            onSelectionChanged: (v) => _setView(v.first),
          ),
        ),
        if (m.canSeeRevenue)
          IconButton(
            key: const Key('pos-day'),
            tooltip: '今天收款',
            icon: const Icon(Icons.summarize_outlined),
            onPressed: () => showPosDaySheet(context, m,
                onImported: () => markOverviewDataChanged()),
          ),
      ]),
    );
  }

  // ---------------- 櫃檯點單 ----------------
  Widget _counterView(PosMenu menu) {
    if (menu.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.restaurant_menu, size: 40, color: AppColors.muted),
            const SizedBox(height: 12),
            const Text('還沒有菜單',
                style: TextStyle(
                    fontSize: AppType.title, fontWeight: AppFont.heading)),
            const SizedBox(height: 6),
            Text(
                widget.membership.isManager
                    ? '到「右上角 ⋯ → 設定 → 菜單」建分類和餐點，建好就能點單。'
                    : '請老闆或店長先到「設定 → 菜單」建餐點。',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.muted)),
          ]),
        ),
      );
    }
    final cats = menu.liveCategories;
    final other = menu.uncategorized;
    // 選著的分類被停用、刪掉了：換回第一個（Codex P2）
    final valid = (_cat == '_other' && other.isNotEmpty) || cats.any((c) => c.id == _cat);
    final cat = valid ? _cat : (cats.isNotEmpty ? cats.first.id : (other.isNotEmpty ? '_other' : null));
    final items = cat == '_other' ? other : menu.itemsIn(cat);
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final catList = [
      for (final c in cats) (c.id, c.name),
      if (other.isNotEmpty) ('_other', '其他'),
    ];
    final grid = _itemGrid(items);
    if (wide) {
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 150,
          child: ListView(padding: const EdgeInsets.all(8), children: [
            for (final (id, name) in catList)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _catButton(id, name, id == cat),
              ),
          ]),
        ),
        Expanded(child: grid),
        Container(
          width: 360,
          decoration: BoxDecoration(
              border: Border(left: BorderSide(color: AppColors.line))),
          child: _cartPanel(),
        ),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 52,
        child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            children: [
              for (final (id, name) in catList)
                Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: _catButton(id, name, id == cat)),
            ]),
      ),
      Expanded(child: grid),
      _cartBar(),
    ]);
  }

  Widget _catButton(String id, String name, bool sel) => SelectChip(
        key: Key('pos-cat-$id'),
        label: Text(name),
        selected: sel,
        onSelected: (_) => setState(() => _cat = id),
      );

  Widget _itemGrid(List<PosItem> items) => LayoutBuilder(builder: (c, box) {
        final cols = (box.maxWidth / 150).floor().clamp(2, 6);
        return GridView.count(
          padding: const EdgeInsets.all(8),
          crossAxisCount: cols,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 1.45,
          children: [for (final it in items) _itemButton(it)],
        );
      });

  Widget _itemButton(PosItem it) {
    final n = _lines
        .where((l) => l.itemId == it.id)
        .fold<int>(0, (s, l) => s + l.qty);
    return Material(
      color:
          it.soldOut ? AppColors.card.withValues(alpha: 0.5) : AppColors.card,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(
              color: n > 0 ? AppColors.primary : AppColors.line,
              width: n > 0 ? 2 : 1)),
      child: InkWell(
        key: Key('pos-item-${it.id}'),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: () => _tapItem(it),
        onLongPress: () => _toggleSoldOut(it),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Text(it.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: AppType.title,
                      fontWeight: AppFont.heading,
                      color: it.soldOut ? AppColors.muted : AppColors.text,
                      decoration:
                          it.soldOut ? TextDecoration.lineThrough : null)),
            ),
            Row(children: [
              Text(it.soldOut ? '賣完' : ntd(it.price),
                  style: TextStyle(
                      color: it.soldOut ? AppColors.bad : AppColors.muted)),
              const Spacer(),
              if (n > 0)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(10)),
                  child: Text('$n',
                      style: TextStyle(
                          color: AppColors.onPrimary,
                          fontWeight: AppFont.heading)),
                ),
            ]),
          ]),
        ),
      ),
    );
  }

  /// 手機：最下面一條，點開看這張單
  Widget _cartBar() {
    final n = draftCount(_lines);
    return Material(
      color: AppColors.cardHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(children: [
            Expanded(
              child: InkWell(
                key: const Key('pos-cart-open'),
                onTap: _openCartSheet,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                      n == 0
                          ? (_editing != null
                              ? '改第 ${_editing!.number} 號：還沒有餐點'
                              : '點餐點加進這張單')
                          : '${_editing != null ? '改第 ${_editing!.number} 號・' : _parent != null ? '追加第 ${_parent!.number} 號・' : ''}$n 份・${ntd(draftTotal(_lines))}　看這張單 ›',
                      style: const TextStyle(fontWeight: AppFont.heading)),
                ),
              ),
            ),
            FilledButton(
              key: const Key('pos-submit-bar'),
              onPressed: n == 0 || _busy ? null : _openCartSheet,
              child: Text(_editing != null ? '更新' : '送出…'),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _openCartSheet() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (c) => StatefulBuilder(builder: (c, setSheet) {
          _sheetSetState = setSheet;
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
            child: SizedBox(
                height: MediaQuery.sizeOf(c).height * 0.85,
                child: _cartPanel(sheet: true)),
          );
        }),
      ).whenComplete(() => _sheetSetState = null);

  StateSetter? _sheetSetState;
  void _up(VoidCallback f) {
    if (_busy) return;
    setState(f);
    _sheetSetState?.call(() {});
  }

  Widget _cartPanel({bool sheet = false}) {
    final n = draftCount(_lines);
    final title = _editing != null
        ? '改第 ${_editing!.number} 號'
        : _parent != null
            ? '追加到第 ${_parent!.number} 號'
            : '這張單';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
        child: Row(children: [
          Expanded(
              child: Text(title,
                  style: const TextStyle(
                      fontSize: AppType.title, fontWeight: AppFont.heading))),
          if (_lines.isNotEmpty || _editing != null || _parent != null)
            TextButton(
                key: const Key('pos-clear'),
                onPressed: _busy ? null : () {
                  _clearDraft();
                  _sheetSetState?.call(() {});
                },
                child:
                    Text(_editing != null || _parent != null ? '不改了' : '清空')),
          if (sheet)
            IconButton(
                tooltip: '關閉',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close)),
        ]),
      ),
      Expanded(
        child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            children: [
              if (_editing == null)
                Wrap(spacing: 8, runSpacing: 8, children: [
                  SegmentedButton<String>(
                    key: const Key('pos-dine'),
                    segments: const [
                      ButtonSegment(value: 'out', label: Text('外帶')),
                      ButtonSegment(value: 'in', label: Text('內用'))
                    ],
                    selected: {_dine},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) => _up(() => _dine = v.first),
                  ),
                  if (_parent == null)
                    SegmentedButton<String>(
                      key: const Key('pos-source'),
                      segments: const [
                        ButtonSegment(value: 'counter', label: Text('現場')),
                        ButtonSegment(value: 'phone', label: Text('電話'))
                      ],
                      selected: {_source},
                      showSelectedIcon: false,
                      onSelectionChanged: (v) => _up(() => _source = v.first),
                    ),
                ]),
              if (_editing == null) ...[
                const SizedBox(height: 10),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      key: const Key('pos-guest'),
                      controller: _guest,
                      maxLength: 20,
                      decoration: const InputDecoration(
                          labelText: '稱呼（選填）',
                          hintText: '王先生',
                          counterText: ''),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: NumberField(
                      key: const Key('pos-tail'),
                      controller: _tail,
                      grouping: false,
                      maxDigits: 4,
                      tooLong: '末碼只要 4 個數字',
                      decoration: InputDecoration(
                          labelText: '電話末四碼', errorText: _tailErr),
                    ),
                  ),
                ]),
              ],
              const SizedBox(height: 8),
              if (_lines.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text('點左邊的餐點加進來',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.muted)),
                ),
              for (final (i, l) in _lines.indexed) _draftRow(i, l),
              if (_lines.isNotEmpty) ...[
                const SizedBox(height: 8),
                TextField(
                  key: const Key('pos-note'),
                  controller: _note,
                  maxLength: 100,
                  decoration: const InputDecoration(
                      labelText: '整張單的備註（選填）', counterText: ''),
                ),
              ],
            ]),
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        decoration: BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.line))),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text('$n 份', style: TextStyle(color: AppColors.muted)),
            const Spacer(),
            Text(ntd(draftTotal(_lines)),
                key: const Key('pos-total'),
                style: const TextStyle(
                    fontSize: AppType.display, fontWeight: AppFont.figure)),
          ]),
          const SizedBox(height: 8),
          if (_editing != null)
            ReadOnlyGate(
              label: '更新這張單',
              child: FilledButton(
                key: const Key('pos-update'),
                onPressed: _lines.isEmpty || _busy ? null : () => _submit(),
                child: const Text('更新這張單'),
              ),
            )
          else
            Row(children: [
              Expanded(
                child: ReadOnlyGate(
                  label: '送出',
                  child: OutlinedButton(
                    key: const Key('pos-submit'),
                    onPressed: _lines.isEmpty || _busy ? null : () => _submit(),
                    child: const Text('送出，等等收錢'),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ReadOnlyGate(
                  label: '送出並收款',
                  child: FilledButton(
                    key: const Key('pos-submit-pay'),
                    onPressed: _lines.isEmpty || _busy
                        ? null
                        : () => _submit(pay: true),
                    child: const Text('送出並收款'),
                  ),
                ),
              ),
            ]),
        ]),
      ),
    ]);
  }

  Widget _draftRow(int i, PosDraftLine l) => Padding(
        key: Key('pos-line-$i'),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.name, style: const TextStyle(fontWeight: AppFont.heading)),
              if (l.optionNames.isNotEmpty || (l.note ?? '').isNotEmpty)
                Text(
                    [
                      if (l.optionNames.isNotEmpty) l.optionText,
                      if ((l.note ?? '').isNotEmpty) l.note!
                    ].join('・'),
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
          IconButton(
            key: Key('pos-minus-$i'),
            tooltip: l.qty == 1 ? '拿掉' : '少一份',
            icon: Icon(l.qty == 1 ? Icons.delete_outline : Icons.remove),
            onPressed: () => _up(() => _lines = l.qty == 1
                ? [
                    for (final (j, x) in _lines.indexed)
                      if (j != i) x
                  ]
                : [
                    for (final (j, x) in _lines.indexed)
                      j == i ? x.withQty(x.qty - 1) : x
                  ]),
          ),
          Text('${l.qty}',
              style: const TextStyle(
                  fontSize: AppType.title, fontWeight: AppFont.heading)),
          IconButton(
            key: Key('pos-plus-$i'),
            tooltip: '多一份',
            icon: const Icon(Icons.add),
            onPressed: l.qty >= 99
                ? null
                : () => _up(() => _lines = [
                      for (final (j, x) in _lines.indexed)
                        j == i ? x.withQty(x.qty + 1) : x
                    ]),
          ),
          SizedBox(
              width: 64, child: Text(ntd(l.total), textAlign: TextAlign.right)),
        ]),
      );

  // ---------------- 訂單看板 ----------------
  Widget _boardView() {
    final today = bizToday();
    final list = searchOrders(
        boardOrders(_orders, _q.isEmpty ? _tab : PosBoardTab.today, today), _q);
    final wide = MediaQuery.sizeOf(context).width >= 760;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 52,
        child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            children: [
              for (final t in PosBoardTab.values)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: SelectChip(
                    key: Key('pos-tab-${t.name}'),
                    label: Text(() {
                      final c = boardOrders(_orders, t, today).length;
                      return t == PosBoardTab.today || c == 0
                          ? t.label
                          : '${t.label} $c';
                    }()),
                    selected: _q.isEmpty && _tab == t,
                    selectedColor: t == PosBoardTab.unpaid &&
                            boardOrders(_orders, t, today)
                                .any((o) => o.servedUnpaid)
                        ? AppColors.bad.withValues(alpha: 0.18)
                        : null,
                    onSelected: (_) => setState(() {
                      _tab = t;
                      _q = '';
                    }),
                  ),
                ),
            ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
        child: TextField(
          key: const Key('pos-search'),
          decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: '找取餐號、稱呼、末四碼',
              isDense: true),
          onChanged: (v) => setState(() => _q = v),
        ),
      ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: _load,
          child: list.isEmpty
              ? ListView(children: [
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(_q.isNotEmpty ? '今天沒有找到「$_q」' : _emptyText(),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.muted)),
                  )
                ])
              : wide
                  ? SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(8),
                      child: Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final o in list)
                          SizedBox(width: 340, child: _orderCard(o))
                      ]),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                      children: [
                        for (final o in list)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _orderCard(o))
                      ],
                    ),
        ),
      ),
    ]);
  }

  String _emptyText() => switch (_tab) {
        PosBoardTab.fresh => '沒有等你接的掃碼新單',
        PosBoardTab.making => '沒有要做的單',
        PosBoardTab.ready => '沒有等取餐的單',
        PosBoardTab.unpaid => '都收好錢了',
        PosBoardTab.today => '今天還沒有點單',
      };

  Widget _orderCard(PosOrder o) {
    final now = DateTime.now();
    final mins = o.minutesSince(now);
    final alert = o.servedUnpaid;
    final payText = switch (o.payStatus) {
      'paid' => '已收 ${posPayText(o.payMethod)}',
      'refunded' => '已退款',
      _ => alert ? '已出餐、還沒收錢' : '還沒收錢',
    };
    final payColor = o.payStatus == 'paid'
        ? AppColors.good
        : (o.payStatus == 'refunded'
            ? AppColors.muted
            : (alert ? AppColors.bad : AppColors.warn));
    return Container(
      key: Key('pos-order-${o.number}'),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
            color: alert ? AppColors.bad : AppColors.line,
            width: alert ? 2 : 1),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${o.number}',
              style: const TextStyle(
                  fontSize: 32, fontWeight: AppFont.heading, height: 1)),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(o.whoText,
                  style: const TextStyle(fontWeight: AppFont.heading)),
              Text(
                  [
                    o.sourceText,
                    if (o.isOpen) '$mins 分鐘前' else timeText(o.createdAt),
                    if (o.parentId != null) '追加單',
                    if (o.editedAt != null) '改過',
                  ].join('・'),
                  style: TextStyle(
                      color:
                          o.editedAt != null ? AppColors.warn : AppColors.muted,
                      fontSize: AppType.small)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(ntd(o.total),
                style: const TextStyle(
                    fontSize: AppType.title, fontWeight: AppFont.heading)),
            Text(payText,
                style: TextStyle(
                    color: payColor,
                    fontSize: AppType.small,
                    fontWeight: AppFont.label)),
          ]),
        ]),
        const SizedBox(height: 8),
        for (final l in o.lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text.rich(TextSpan(children: [
              TextSpan(
                  text: '${l.qty} × ${l.name}',
                  style: const TextStyle(fontWeight: AppFont.label)),
              if (l.options.isNotEmpty || (l.note ?? '').isNotEmpty)
                TextSpan(
                    text: '　${[
                      if (l.options.isNotEmpty) l.optionText,
                      if ((l.note ?? '').isNotEmpty) l.note!
                    ].join('・')}',
                    style: TextStyle(color: AppColors.muted)),
            ])),
          ),
        if ((o.note ?? '').isNotEmpty)
          Text('備註：${o.note}', style: TextStyle(color: AppColors.warn)),
        if (o.status == 'cancelled' && (o.cancelReason ?? '').isNotEmpty)
          Text('${o.payStatus == 'refunded' ? '退款' : '取消'}原因：${o.cancelReason}',
              style: TextStyle(color: AppColors.muted)),
        const SizedBox(height: 8),
        Row(children: [
          Text(o.stateText,
              style: TextStyle(
                  color: o.status == 'pending'
                      ? AppColors.warn
                      : AppColors.muted)),
          const Spacer(),
          ..._orderButtons(o),
          if (o.status != 'cancelled')
            PopupMenuButton<String>(
              key: Key('pos-more-${o.number}'),
              tooltip: '更多',
              onSelected: (v) => switch (v) {
                'edit' => _edit(o),
                'add' => _addOn(o),
                'cancel' => _cancel(o),
                'unserve' => _act(() => _repo.posMakeOrder(o.id, 'done'),
                    done: '第 ${o.number} 號改回等取餐'),
                _ => null,
              },
              itemBuilder: (c) => [
                if (o.editable)
                  const PopupMenuItem(value: 'edit', child: Text('改單')),
                const PopupMenuItem(value: 'add', child: Text('追加（另開一張）')),
                if (o.makeStatus == 'served' && o.isOpen)
                  const PopupMenuItem(value: 'unserve', child: Text('其實還沒出餐')),
                PopupMenuItem(
                    value: 'cancel',
                    child: Text(o.isPaid ? '退款（老闆、店長）' : '取消這張單')),
              ],
            ),
        ]),
      ]),
    );
  }

  List<Widget> _orderButtons(PosOrder o) {
    Widget b(String key, String text, VoidCallback f, {bool filled = true}) =>
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: ReadOnlyGate(
            label: text,
            child: filled
                ? FilledButton(
                    key: Key('pos-$key-${o.number}'),
                    onPressed: _busy ? null : f,
                    child: Text(text))
                : OutlinedButton(
                    key: Key('pos-$key-${o.number}'),
                    onPressed: _busy ? null : f,
                    child: Text(text)),
          ),
        );
    if (!o.isOpen) return const [];
    final out = <Widget>[];
    if (o.status == 'pending') {
      out.add(b(
          'accept',
          '接單',
          () => _act(() => _repo.posAcceptOrder(o.id),
              done: '第 ${o.number} 號接單了')));
    } else if (o.makeStatus == 'todo' || o.makeStatus == 'doing') {
      out.add(b(
          'done',
          '做好了',
          () => _act(() => _repo.posMakeOrder(o.id, 'done'),
              done: '第 ${o.number} 號做好了'),
          filled: o.isPaid));
    } else if (o.makeStatus == 'done') {
      out.add(b(
          'serve',
          '出餐',
          () => _act(() => _repo.posMakeOrder(o.id, 'served'),
              done: '第 ${o.number} 號出餐了'),
          filled: o.isPaid));
    }
    if (o.isUnpaid) out.add(b('pay', '收款', () => _pay(o)));
    return out;
  }
}

/// 時間「07:42」
String timeText(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

// ---------------- 選項（加蛋、冰塊…） ----------------
Future<PosDraftLine?> showPosOptionSheet(
    BuildContext context, PosItem it, List<PosOptionGroup> groups) {
  final picked = <String>{
    // 必選一個、只能選一個的群組：先選第一個還有貨的
    for (final g in groups)
      if (g.min == 1 && g.max == 1)
        if (g.liveOptions.where((o) => !o.soldOut).firstOrNull case final o?)
          o.id
  };
  var qty = 1;
  final note = TextEditingController();
  String? err;
  return showModalBottomSheet<PosDraftLine>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      final opts = [
        for (final g in groups)
          for (final o in g.liveOptions)
            if (picked.contains(o.id)) o
      ];
      final unit = it.price + opts.fold<int>(0, (s, o) => s + o.priceDelta);
      return Padding(
        padding: EdgeInsets.fromLTRB(
            16, 0, 16, 16 + MediaQuery.viewInsetsOf(c).bottom),
        child: SingleChildScrollView(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                SheetTitle(it.name),
                for (final g in groups) ...[
                  const SizedBox(height: 12),
                  Text('${g.name}　${g.ruleText}',
                      style: const TextStyle(fontWeight: AppFont.heading)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final o in g.liveOptions)
                      SelectChip(
                        key: Key('pos-opt-${o.id}'),
                        label: Text(
                            '${o.name}${o.priceDelta > 0 ? ' +${o.priceDelta}' : ''}${o.soldOut ? '（沒了）' : ''}'),
                        selected: picked.contains(o.id),
                        onSelected: o.soldOut
                            ? null
                            : (_) => set(() {
                                  err = null;
                                  if (picked.contains(o.id)) {
                                    picked.remove(o.id);
                                  } else {
                                    if (g.max == 1)
                                      picked.removeAll(
                                          g.options.map((x) => x.id));
                                    picked.add(o.id);
                                  }
                                }),
                      ),
                  ]),
                ],
                const SizedBox(height: 12),
                TextField(
                  key: const Key('pos-opt-note'),
                  controller: note,
                  maxLength: 60,
                  decoration: const InputDecoration(
                      labelText: '這一份的備註（選填）',
                      hintText: '不要醬、切開',
                      counterText: ''),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  const Text('份數'),
                  const Spacer(),
                  IconButton(
                      onPressed: qty <= 1 ? null : () => set(() => qty--),
                      icon: const Icon(Icons.remove)),
                  Text('$qty',
                      style: const TextStyle(
                          fontSize: AppType.title,
                          fontWeight: AppFont.heading)),
                  IconButton(
                      key: const Key('pos-opt-plus'),
                      onPressed: qty >= 99 ? null : () => set(() => qty++),
                      icon: const Icon(Icons.add)),
                ]),
                if (err != null) FieldNote(err!),
                const SizedBox(height: 8),
                FilledButton(
                  key: const Key('pos-opt-add'),
                  onPressed: () {
                    final bad = optionProblem(groups, picked);
                    if (bad != null) return set(() => err = bad);
                    Navigator.pop(
                        c,
                        PosDraftLine(
                          itemId: it.id,
                          name: it.name,
                          unitPrice: unit,
                          qty: qty,
                          optionIds: [for (final o in opts) o.id],
                          optionNames: [for (final o in opts) o.name],
                          note: note.text.trim().isEmpty
                              ? null
                              : note.text.trim(),
                        ));
                  },
                  child: Text('加進這張單　${ntd(unit * qty)}'),
                ),
              ]),
        ),
      );
    }),
  );
}

// ---------------- 收款（算找零） ----------------
Future<({String method, int? received})?> showPosPaySheet(
    BuildContext context, PosOrder o) {
  var method = 'cash';
  int? received = o.total;
  final custom = TextEditingController();
  return showModalBottomSheet<({String method, int? received})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      final change = received == null ? null : changeFor(o.total, received!);
      return Padding(
        padding: EdgeInsets.fromLTRB(
            16, 0, 16, 16 + MediaQuery.viewInsetsOf(c).bottom),
        child: SingleChildScrollView(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                SheetTitle('收款・第 ${o.number} 號'),
                Text('應收 ${ntd(o.total)}',
                    key: const Key('pos-pay-total'),
                    style: const TextStyle(
                        fontSize: AppType.display, fontWeight: AppFont.figure)),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final m in posPayMethods)
                    SelectChip(
                      key: Key('pos-pay-$m'),
                      label: Text(posPayText(m)),
                      selected: method == m,
                      onSelected: (_) => set(() => method = m),
                    ),
                ]),
                if (method == 'cash') ...[
                  const SizedBox(height: 16),
                  const Text('收了多少',
                      style: TextStyle(fontWeight: AppFont.heading)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final v in cashQuickAmounts(o.total))
                      SelectChip(
                        key: Key('pos-cash-$v'),
                        label: Text(v == o.total ? '剛好 $v' : '$v'),
                        selected: received == v && custom.text.isEmpty,
                        onSelected: (_) => set(() {
                          custom.clear();
                          received = v;
                        }),
                      ),
                  ]),
                  const SizedBox(height: 8),
                  NumberField.money(
                    key: const Key('pos-cash-custom'),
                    controller: custom,
                    decoration: const InputDecoration(labelText: '自己輸入'),
                    onChanged: (v) => set(
                        () => received = int.tryParse(v.replaceAll(',', ''))),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    change == null
                        ? '收的錢不夠 ${ntd(o.total)}'
                        : '找 ${ntd(change)}',
                    key: const Key('pos-change'),
                    style: TextStyle(
                        fontSize: AppType.display,
                        fontWeight: AppFont.figure,
                        color: change == null ? AppColors.bad : AppColors.text),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('pos-pay-go'),
                  onPressed: method == 'cash' && change == null
                      ? null
                      : () => Navigator.pop(c, (
                            method: method,
                            received: method == 'cash' ? received : null
                          )),
                  child: Text(method == 'cash'
                      ? '收好了'
                      : '確認已收到${posPayText(method)} ${ntd(o.total)}'),
                ),
                if (method != 'cash') ...[
                  const SizedBox(height: 6),
                  Text('按下去只是記錄收到了，請先確認客人真的付成功。',
                      style: TextStyle(
                          color: AppColors.muted, fontSize: AppType.small)),
                ],
              ]),
        ),
      );
    }),
  );
}

// ---------------- 取消／退款 ----------------
Future<String?> showPosCancelSheet(BuildContext context, PosOrder o) {
  const quick = ['客人不要了', '點錯了', '賣完了', '重複點單'];
  final ctrl = TextEditingController();
  String? err;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
              padding: EdgeInsets.fromLTRB(
                  16, 0, 16, 16 + MediaQuery.viewInsetsOf(c).bottom),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SheetTitle(
                        o.isPaid ? '退款・第 ${o.number} 號' : '取消第 ${o.number} 號'),
                    if (o.isPaid)
                      Text(
                          '這張已經收了 ${ntd(o.total)}（${posPayText(o.payMethod)}），取消就是整張退款，只有老闆、店長能做。記得把錢退給客人。',
                          style: TextStyle(color: AppColors.warn)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final q in quick)
                        SelectChip(
                            label: Text(q),
                            selected: ctrl.text == q,
                            onSelected: (_) => set(() => ctrl.text = q)),
                    ]),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('pos-cancel-reason'),
                      controller: ctrl,
                      maxLength: 60,
                      decoration:
                          InputDecoration(labelText: '原因', errorText: err),
                      onChanged: (_) => set(() => err = null),
                    ),
                    FilledButton(
                      key: const Key('pos-cancel-go'),
                      style: FilledButton.styleFrom(
                          backgroundColor: AppColors.bad),
                      onPressed: () {
                        if (ctrl.text.trim().isEmpty)
                          return set(() => err = '請寫原因');
                        Navigator.pop(c, ctrl.text.trim());
                      },
                      child: Text(o.isPaid ? '退款 ${ntd(o.total)}' : '取消這張單'),
                    ),
                  ]),
            )),
  );
}

/// 公版才有點單（兩家店不會用到這頁）
bool get posAvailable => AppConfig.selfSignup;

/// 總覽的「今日點單」卡（點單模式取代今日訂位卡）：幾張單、收了多少、還有幾張沒做、沒收錢。點了切到點單分頁
class PosTodayCard extends StatefulWidget {
  const PosTodayCard({super.key, required this.membership});
  final Membership membership;
  @override
  State<PosTodayCard> createState() => _PosTodayCardState();
}

class _PosTodayCardState extends State<PosTodayCard> with WidgetsBindingObserver, AutoRefresh {
  List<PosOrder>? _orders;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_orders == null) autoRefresh().catchError((_) {});
  }

  @override
  Future<void> autoRefresh() async {
    final list = await AppScope.of(context).repo.posOrders(widget.membership.storeId, bizToday());
    if (mounted) setState(() => _orders = list);
  }

  @override
  Widget build(BuildContext context) {
    final list = _orders;
    final today = bizToday();
    final all = list == null ? const <PosOrder>[] : boardOrders(list, PosBoardTab.today, today).where((o) => o.status != 'cancelled').toList();
    final making = list == null ? 0 : boardOrders(list, PosBoardTab.making, today).length + boardOrders(list, PosBoardTab.fresh, today).length;
    final unpaid = list == null ? const <PosOrder>[] : boardOrders(list, PosBoardTab.unpaid, today);
    final paid = all.where((o) => o.isPaid).fold<int>(0, (s, o) => s + o.total);
    final money = widget.membership.canSeeRevenue;
    return InkWell(
      key: const Key('pos-today-card'),
      borderRadius: BorderRadius.circular(AppRadius.lg),
      onTap: () => AppScope.of(context).tabRequest.value = '點單',
      child: SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.receipt_long_outlined, size: 18, color: AppColors.muted),
            const SizedBox(width: 6),
            Text('今日點單・${dateText(today)}', style: TextStyle(color: AppColors.muted)),
            const Spacer(),
            Icon(Icons.chevron_right, color: AppColors.muted),
          ]),
          const SizedBox(height: 8),
          if (list == null)
            const LinearProgressIndicator(minHeight: 2)
          else ...[
            Text(all.isEmpty ? '今天還沒有點單' : '${all.length} 張單${money ? '・已收 ${ntd(paid)}' : ''}',
                style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
            if (making > 0 || unpaid.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                  [
                    if (making > 0) '$making 張還沒做好',
                    if (unpaid.isNotEmpty) '${unpaid.length} 張還沒收錢${money ? '（${ntd(unpaid.fold<int>(0, (s, o) => s + o.total))}）' : ''}',
                  ].join('・'),
                  style: TextStyle(color: unpaid.any((o) => o.servedUnpaid) ? AppColors.bad : AppColors.warn)),
            ],
          ],
        ]),
      ),
    );
  }
}
