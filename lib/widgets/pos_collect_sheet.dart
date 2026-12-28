// 分開付：一個一個收（ops 0375，老闆 2026-12-25「動手」）。
// 每個人勾自己點的（也可以平分、直接打金額），收一個記一個：錢和勾過的餐點馬上記在單上，關掉再打開、換一台都接得下去；
// 收滿了單子才變成已收、進營收。同一桌好幾張單的一起勾。按錯了在下面「已經收的」退回那一份。
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../data/pos.dart';
import '../data/pos_wait.dart' show posNoNetwork;
import '../data/repository.dart' show friendlyError;
import '../theme.dart';
import 'common.dart';
import 'number_field.dart';
import 'pos_format.dart';
import 'pos_pay_choice.dart';
import 'read_only.dart';
import 'swipe_to_confirm.dart';
import 'package:yincheng_ops/zg_now.dart';

/// 最後一份收好的樣子：狀態列寫「A3 收好了，找 $60」，旁邊可以復原那一份
/// [part]＝前面還有別人付的（復原只退最後這一份）
typedef PosCollectDone = ({String title, int total, int change, String key, List<String> orders, bool part});

/// [now]＝重讀最新的單，回這一桌現在的樣子；[collect]、[undo]＝真的去收、去退（丟例外就是沒收到）。
/// 收滿了回 [PosCollectDone]，自己關掉的回 null（收過的都記著）
Future<PosCollectDone?> showPosCollectSheet(BuildContext context,
        {required PosBill bill,
        required PosSettings settings,
        required Future<PosBill> Function(PosBill was) now,
        required Future<PosCollected> Function(String key, String method, List<PosShare> shares, int? received) collect,
        required Future<void> Function(String key, List<String> orders) undo}) =>
    showModalBottomSheet<PosCollectDone>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PosCollectSheet(bill: bill, settings: settings, now: now, collect: collect, undo: undo),
    );

enum _Mode { items, even, amount }

typedef _Ask = ({String key, String method, List<PosShare> shares, int? received});

class PosCollectSheet extends StatefulWidget {
  const PosCollectSheet({super.key, required this.bill, required this.settings, required this.now, required this.collect, required this.undo});
  final PosBill bill;
  final PosSettings settings;
  final Future<PosBill> Function(PosBill was) now;
  final Future<PosCollected> Function(String key, String method, List<PosShare> shares, int? received) collect;
  final Future<void> Function(String key, List<String> orders) undo;

  @override
  State<PosCollectSheet> createState() => _PosCollectSheetState();
}

class _PosCollectSheetState extends State<PosCollectSheet> {
  late PosBill _bill = widget.bill;
  _Mode _mode = _Mode.items;
  final Map<String, int> _ticks = {}; // 這位勾了哪幾樣：餐點那一行 → 幾份
  int _people = 2; // 平分：還有幾個人沒付
  final _amount = TextEditingController();
  PosPayPick _pick = (method: 'cash', given: null);
  bool _busy = false;
  _Ask? _retry; // 不確定有沒有收到的那一份：再按一次送的是同一份，不會收兩次
  ({_Ask ask, int total, int change})? _last; // 剛收好的那一份：寫找多少、可以復原
  String? _err;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  /// 這位要付多少、從哪幾張單收
  List<PosShare> get _shares {
    if (_retry case final r?) return r.shares;
    switch (_mode) {
      case _Mode.items:
        return _bill.pick(_ticks);
      case _Mode.even:
        return _bill.due == 0 ? const [] : _bill.spread(posEvenSplit(_bill.due, _people).first);
      case _Mode.amount:
        final n = int.tryParse(_amount.text.replaceAll(',', '').trim()) ?? 0;
        return n < 1 || n > _bill.due ? const [] : _bill.spread(n);
    }
  }

  void _change(VoidCallback f) => setState(() {
        f();
        _err = null;
        _pick = (method: _pick.method, given: null); // 金額變了，面額重選
      });

  Future<void> _go() async {
    if (_busy) return;
    final shares = _shares;
    if (shares.isEmpty) return;
    final ask = _retry ??
        (key: const Uuid().v4(), method: _pick.method, shares: shares, received: _pick.method == 'cash' ? _pick.given : null);
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      final r = await widget.collect(ask.key, ask.method, ask.shares, ask.received);
      if (!mounted) return;
      _retry = null;
      if (r.already) {
        // 別台剛剛都收好了：這次沒有收，照最新的看
        await _reload(note: '這幾張剛剛在別台收好了，這次沒有收');
        if (mounted && _bill.due == 0) Navigator.pop(context);
        return;
      }
      final next = posBillAfter(_bill, ask.key, ask.method, ask.shares, zgNow());
      if (next.due == 0 && next.orders.every((o) => !o.isUnpaid)) {
        Navigator.pop<PosCollectDone>(context, (
          title: next.title,
          total: next.total,
          change: r.change,
          key: ask.key,
          orders: [for (final s in ask.shares) s.order.id],
          part: next.payers.length > 1,
        ));
        return;
      }
      setState(() {
        _bill = next;
        _last = (ask: ask, total: r.total, change: r.change);
        _ticks.clear();
        if (_mode == _Mode.even && _people > 1) _people--;
        _amount.clear();
        _pick = (method: 'cash', given: null);
      });
      _reload().ignore();
    } catch (e) {
      if (!mounted) return;
      final lost = posNoNetwork(e);
      setState(() {
        _retry = lost ? ask : null;
        _err = lost ? '連不上，不確定有沒有收到。請再按一次，不會收兩次' : friendlyError(e);
      });
      if (!lost) await _reload(note: _err);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 照最新的單：別台剛收的、剛加點的都看得到
  Future<void> _reload({String? note}) async {
    PosBill? now;
    try {
      now = await widget.now(_bill);
    } catch (_) {} // 讀不到：先照畫面上的，真的收的時候資料庫會再比一次
    if (!mounted) return;
    setState(() {
      if (now != null) _bill = now;
      for (final o in _bill.orders) {
        for (final l in o.lines) {
          final left = o.isUnpaid ? l.qty - posTakenQty(o, l.id) : 0;
          if ((_ticks[l.id] ?? 0) > left) left == 0 ? _ticks.remove(l.id) : _ticks[l.id] = left;
        }
      }
      if (note != null) _err = note;
    });
  }

  Future<void> _back(PosPayer p) async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('退回這一份 ${ntd(p.amount)}？'),
        content: Text('${p.method == 'cash' ? '現金記得還給客人' : '${posPayText(p.method)}的錢要另外退給客人'}，這一份會改回還沒收。', style: const TextStyle(height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不退')),
          FilledButton(key: const Key('pos-collect-back-ok'), onPressed: () => Navigator.pop(c, true), child: const Text('退回')),
        ],
      ),
    );
    if (ok == true && mounted) await _undo(p.key, p.orders);
  }

  Future<void> _undo(String key, List<String> orders) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      await widget.undo(key, orders);
      if (!mounted) return;
      setState(() {
        if (_last?.ask.key == key) _last = null;
        // 先換畫面，接著重讀
        _bill = PosBill([
          for (final o in _bill.orders)
            orders.contains(o.id) ? o.withTakes([for (final t in o.takes) if (t.key != key) t], paid: false) : o
        ]);
      });
      await _reload();
    } catch (e) {
      if (mounted) await _reload(note: friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final shares = _shares, sum = posSharesSum(shares);
    final locked = _busy || _retry != null;
    return ConstrainedBox(
      // 高度固定：換分法、收掉一樣時下面的按鈕不會上下跳，連著收才按得準
      constraints: BoxConstraints(minHeight: media.size.height * 0.62, maxHeight: media.size.height * 0.94),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
          child: SheetTitle('${_bill.title} 分開付'),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 10), child: _progress()),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: SegmentedButton<_Mode>(
            key: const Key('pos-collect-mode'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _Mode.items, label: Text('照餐點')),
              ButtonSegment(value: _Mode.even, label: Text('平分')),
              ButtonSegment(value: _Mode.amount, label: Text('打金額')),
            ],
            selected: {_mode},
            onSelectionChanged: locked ? null : (v) => _change(() => _mode = v.first),
          ),
        ),
        Flexible(
          fit: FlexFit.tight,
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 12), children: [
            ...switch (_mode) {
              _Mode.items => _itemRows(locked),
              _Mode.even => [_evenPicker(locked)],
              _Mode.amount => [_amountField(locked)],
            },
            if (_bill.payers.isNotEmpty) ..._payerRows(),
          ]),
        ),
        _bottom(shares, sum, locked, media.viewInsets.bottom),
      ]),
    );
  }

  /// 還差多少最大；下面一條線看收到哪裡
  Widget _progress() {
    final total = _bill.total, due = _bill.due;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(
          child: Text(_bill.taken == 0 ? '應收 ${ntd(due)}' : '還差 ${ntd(due)}',
              key: const Key('pos-collect-due'), style: const TextStyle(fontSize: AppType.display, fontWeight: AppFont.figure)),
        ),
        if (_bill.taken > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text('一共 ${ntd(total)}・收了 ${ntd(_bill.taken)}',
                key: const Key('pos-collect-taken'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
      ]),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: total == 0 ? 0 : _bill.taken / total),
          duration: AppMotion.fast,
          curve: AppMotion.curve,
          builder: (_, v, __) => LinearProgressIndicator(value: v, minHeight: 4, color: AppColors.good, backgroundColor: AppColors.line),
        ),
      ),
    ]);
  }

  List<Widget> _itemRows(bool locked) => [
        for (final o in _bill.orders) ...[
          if (_bill.many)
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 10, 0, 2),
              child: Text(o.isUnpaid ? '第 ${o.number} 號' : '第 ${o.number} 號・收好了',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: AppFont.label)),
            ),
          for (final l in o.lines) _itemRow(o, l, locked),
        ],
      ];

  Widget _itemRow(PosOrder o, PosOrderLine l, bool locked) {
    final paid = o.isUnpaid ? posTakenQty(o, l.id) : l.qty, left = l.qty - paid, n = _ticks[l.id] ?? 0;
    final gone = left <= 0, on = n > 0;
    final extra = [if (l.options.isNotEmpty) l.optionText, if ((l.note ?? '').isNotEmpty) l.note!].join('・');
    final price = gone ? l.net : posLineDue(o, l, on ? n : 1);
    void step(int to) => _change(() => to <= 0 ? _ticks.remove(l.id) : _ticks[l.id] = to);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: on ? AppColors.primary.withValues(alpha: 0.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          key: Key('pos-collect-${l.id}'),
          borderRadius: BorderRadius.circular(AppRadius.md),
          // 一份的：點一下勾、再點取消；好幾份的：點一下多一份，滿了回到沒勾
          onTap: gone || locked ? null : () => step(n >= left ? 0 : n + 1),
          child: Semantics(
            checked: gone ? null : on,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                child: Row(children: [
                  SizedBox(
                    width: 32,
                    child: gone
                        ? Icon(Icons.check, size: 20, color: AppColors.muted)
                        : on && left > 1
                            ? _count(n)
                            : Icon(on ? Icons.check_circle : Icons.circle_outlined, size: 24, color: on ? AppColors.primary : AppColors.muted),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(l.qty > 1 ? '${l.name} ×${gone ? l.qty : left}' : l.name,
                          style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.label, color: gone ? AppColors.muted : null)),
                      if (extra.isNotEmpty) Text(extra, style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
                      if (!gone && paid > 0) Text('收過 $paid 份', style: TextStyle(fontSize: AppType.small, color: AppColors.good)),
                    ]),
                  ),
                  if (on && left > 1)
                    IconButton(
                        key: Key('pos-collect-less-${l.id}'),
                        tooltip: '少一份',
                        onPressed: locked ? null : () => step(n - 1),
                        icon: const Icon(Icons.remove_circle_outline)),
                  Text(gone ? '收過了' : '${ntd(price)}${!on && left > 1 ? ' 一份' : ''}',
                      style: TextStyle(fontWeight: on ? AppFont.heading : AppFont.label, color: gone || !on ? AppColors.muted : null)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _count(int n) => Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        margin: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
        child: Text('$n', style: TextStyle(color: AppColors.onPrimary, fontWeight: AppFont.heading)),
      );

  Widget _evenPicker(bool locked) {
    final each = posEvenSplit(_bill.due, _people);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(children: [
        Text(_bill.taken == 0 ? '幾個人平分' : '還有幾個人沒付', style: TextStyle(color: AppColors.muted)),
        const SizedBox(height: 8),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton.filledTonal(
              key: const Key('pos-collect-people-less'),
              tooltip: '少一個人',
              iconSize: 28,
              onPressed: locked || _people <= 1 ? null : () => _change(() => _people--),
              icon: const Icon(Icons.remove)),
          SizedBox(
            width: 132,
            child: Text('$_people 人',
                key: const Key('pos-collect-people'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 34, fontWeight: AppFont.figure)),
          ),
          IconButton.filledTonal(
              key: const Key('pos-collect-people-more'),
              tooltip: '多一個人',
              iconSize: 28,
              onPressed: locked || _people >= 20 || _people >= _bill.due ? null : () => _change(() => _people++),
              icon: const Icon(Icons.add)),
        ]),
        const SizedBox(height: 10),
        Text(_people == 1 ? '最後一位付 ${ntd(_bill.due)}' : each.first == each.last ? '一人 ${ntd(each.first)}' : '一人 ${ntd(each.last)}～${ntd(each.first)}',
            key: const Key('pos-collect-each'), style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
      ]),
    );
  }

  Widget _amountField(bool locked) {
    final n = int.tryParse(_amount.text.replaceAll(',', '').trim());
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: NumberField(
        key: const Key('pos-collect-amount'),
        controller: _amount,
        grouping: false,
        maxDigits: 7,
        enabled: !locked,
        style: const TextStyle(fontSize: AppType.display, fontWeight: AppFont.figure),
        decoration: InputDecoration(
          labelText: '這位付多少',
          prefixText: '\$ ',
          errorText: n != null && n > _bill.due ? '最多 ${ntd(_bill.due)}' : null,
          helperText: '還差 ${ntd(_bill.due)}',
          suffixIcon: TextButton(
              onPressed: locked ? null : () => _change(() => _amount.text = '${_bill.due}'), child: const Text('剩下的')),
        ),
        onChanged: (_) => _change(() {}),
      ),
    );
  }

  List<Widget> _payerRows() => [
        const SizedBox(height: 14),
        Text('已經收的', style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: AppFont.label)),
        for (final p in _bill.payers)
          Padding(
            key: Key('pos-collect-payer-${p.key}'),
            padding: const EdgeInsets.only(top: 2),
            child: Row(children: [
              Expanded(
                child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: '${posPayText(p.method)} ${ntd(p.amount)}', style: const TextStyle(fontWeight: AppFont.heading)),
                      if (p.names.isNotEmpty) TextSpan(text: '　${p.names.join('、')}', style: TextStyle(color: AppColors.muted)),
                      if (p.at != null) TextSpan(text: '　${timeText(p.at!)}', style: TextStyle(color: AppColors.muted)),
                    ]),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
              ),
              TextButton(
                  key: Key('pos-collect-back-${p.key}'), onPressed: _busy || _retry != null ? null : () => _back(p), child: const Text('退回')),
            ]),
          ),
      ];

  /// 下面固定的一塊：剛收的找多少、這位多少、怎麼付、收好了
  Widget _bottom(List<PosShare> shares, int sum, bool locked, double keyboard) {
    final s = widget.settings, pick = _retry == null ? _pick : (method: _retry!.method, given: _retry!.received);
    final label = _retry != null ? '再確認一次 ${ntd(sum)}' : posPayGoText(pick, sum);
    final ready = shares.isNotEmpty && !_busy;
    final allTicked = _mode == _Mode.items && _bill.orders.every((o) => !o.isUnpaid || o.lines.every((l) => (_ticks[l.id] ?? 0) + posTakenQty(o, l.id) >= l.qty));
    return Material(
      color: AppColors.cardHigh,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 10, 16, 14 + keyboard),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          if (_err case final e?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                Icon(Icons.error_outline, size: 18, color: AppColors.bad),
                const SizedBox(width: 6),
                Expanded(child: Text(e, key: const Key('pos-collect-error'), style: TextStyle(color: AppColors.bad, fontWeight: AppFont.label, height: 1.35))),
              ]),
            )
          else if (_last case final l?)
            Row(children: [
              Icon(Icons.check_circle, size: 20, color: AppColors.good),
              const SizedBox(width: 6),
              Expanded(
                child: Text(l.change > 0 ? '收了 ${ntd(l.total)}，找 ${ntd(l.change)}' : '收了 ${ntd(l.total)}',
                    key: const Key('pos-collect-last'),
                    style: TextStyle(fontSize: l.change > 0 ? AppType.heading : AppType.title, fontWeight: AppFont.heading)),
              ),
              TextButton(
                  key: const Key('pos-collect-undo'),
                  onPressed: locked ? null : () => _undo(l.ask.key, [for (final x in l.ask.shares) x.order.id]),
                  child: const Text('復原')),
            ]),
          Row(children: [
            Expanded(
              child: Text(
                  shares.isEmpty
                      ? switch (_mode) {
                          _Mode.items => '勾這位點的',
                          _Mode.amount => '打這位付多少',
                          _ => '都收好了',
                        }
                      : '這位 ${ntd(sum)}',
                  key: const Key('pos-collect-sum'),
                  style: TextStyle(
                      fontSize: AppType.heading, fontWeight: AppFont.heading, color: shares.isEmpty ? AppColors.muted : null)),
            ),
            if (_mode == _Mode.items && !allTicked)
              TextButton(
                  key: const Key('pos-collect-all'),
                  onPressed: locked
                      ? null
                      : () => _change(() {
                            for (final o in _bill.orders) {
                              if (!o.isUnpaid) continue;
                              for (final l in o.lines) {
                                final left = l.qty - posTakenQty(o, l.id);
                                if (left > 0) _ticks[l.id] = left;
                              }
                            }
                          }),
                  child: Text(_bill.taken == 0 ? '全部勾' : '剩下的全部勾')),
          ]),
          const SizedBox(height: 6),
          PosPayChoice(
            total: sum,
            methods: s.payMethods.where((m) => m != 'delivery').toList(), // 外送平台的單是平台整張收，不會分開付
            pick: pick,
            onPick: shares.isEmpty || locked ? null : (p) => setState(() => _pick = p),
            scroll: true,
          ),
          const SizedBox(height: 10),
          ReadOnlyGate(
            label: '收款',
            child: s.swipePay && _retry == null
                ? SwipeToConfirm(
                    key: const Key('pos-collect-swipe'), label: label, onConfirm: _go, enabled: ready, resetKey: '$sum|${pick.method}|${pick.given}|${_bill.taken}|$_err')
                : SizedBox(
                    height: 56,
                    child: FilledButton(
                      key: const Key('pos-collect-go'),
                      onPressed: ready ? _go : null,
                      child: Text(_busy ? '收款中…' : label, style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
                    ),
                  ),
          ),
          if (pick.method != 'cash') ...[
            const SizedBox(height: 6),
            Text('請先確認客人真的付成功、店家有收到。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ],
        ]),
      ),
    );
  }
}
