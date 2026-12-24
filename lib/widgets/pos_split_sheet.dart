// 分開付（ops 0368，測試報告 E-22）：一張單分 2～6 筆，現金付一部分、行動支付付剩下的，或好幾個人各付各的。
// 打了前面幾筆，最後一筆自己補上剩下的錢；加起來剛好才能按「收好了」。
import 'package:flutter/material.dart';

import '../data/pos.dart';
import '../theme.dart';
import 'common.dart';
import 'number_field.dart';

/// 每一筆；[given]＝現金那幾筆客人一共給了多少（算找零），沒選是空的
typedef PosSplit = ({List<PosPart> parts, int? given});

/// [methods]＝店裡有開的收款方式；[now]＝現在分的那幾筆（改付款方式時帶著）。沒存回 null。
/// 每一筆都是同一種付款方式的話 [PosSplit.parts] 只會有一種 [PosPart.method]，呼叫端用 [posPartsTidy] 收成一般收款
Future<PosSplit?> showPosSplitSheet(BuildContext context,
        {required String title, required int total, required List<String> methods, List<PosPart> now = const [], String action = '收好了', bool askGiven = true}) =>
    showModalBottomSheet<PosSplit>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PosSplitSheet(title: title, total: total, methods: methods, now: now, action: action, askGiven: askGiven),
    );

class PosSplitSheet extends StatefulWidget {
  const PosSplitSheet({super.key, required this.title, required this.total, required this.methods, this.now = const [], this.action = '收好了', this.askGiven = true});
  final String title, action;
  final int total;
  final List<String> methods;
  final List<PosPart> now;
  final bool askGiven;

  @override
  State<PosSplitSheet> createState() => _PosSplitSheetState();
}

class _Row {
  _Row(this.method, [int? amount]) : ctl = TextEditingController(text: amount == null ? '' : '$amount');
  String method;
  final TextEditingController ctl;

  /// 自己打過金額：不會被「補上剩下的」蓋掉
  bool typed = false;
  int? get amount => int.tryParse(ctl.text.replaceAll(',', '').trim());
}

class _PosSplitSheetState extends State<PosSplitSheet> {
  late List<_Row> _rows = widget.now.length >= 2
      ? [for (final p in widget.now) _Row(p.method, p.amount)..typed = true]
      : [_Row(_first), _Row(widget.methods.where((m) => m != _first).firstOrNull ?? _first)];
  int? _given;

  String get _first => widget.methods.contains('cash') ? 'cash' : widget.methods.first;
  int get _sum => _rows.fold(0, (s, r) => s + (r.amount ?? 0));
  int get _cash => _rows.where((r) => r.method == 'cash').fold(0, (s, r) => s + (r.amount ?? 0));
  bool get _ok => _sum == widget.total && _rows.every((r) => (r.amount ?? 0) >= 1);

  @override
  void dispose() {
    for (final r in _rows) {
      r.ctl.dispose();
    }
    super.dispose();
  }

  /// 還沒自己打金額的最後一筆＝剩下的
  void _fill() {
    final rest = _rows.where((r) => !r.typed).lastOrNull;
    if (rest == null) return;
    final left = widget.total - _rows.where((r) => !identical(r, rest)).fold<int>(0, (s, r) => s + (r.amount ?? 0));
    final any = _rows.any((r) => !identical(r, rest) && r.amount != null);
    rest.ctl.text = any && left > 0 ? '$left' : '';
  }

  void _change(VoidCallback f) => setState(() {
        f();
        _fill();
        if (_given != null && _given! < _cash) _given = null;
      });

  void _even(int n) {
    final parts = posEvenSplit(widget.total, n), old = _rows;
    setState(() {
      _rows = [for (var i = 0; i < n; i++) _Row(i < old.length ? old[i].method : _first, parts[i])];
      _given = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final r in old) {
        r.ctl.dispose();
      }
    });
  }

  void _remove(_Row r) {
    _change(() => _rows = [for (final x in _rows) if (!identical(x, r)) x]);
    WidgetsBinding.instance.addPostFrameCallback((_) => r.ctl.dispose());
  }

  void _go() => Navigator.pop(context, (
        parts: [for (final r in _rows) (method: r.method, amount: r.amount!)],
        given: _cash > 0 ? _given : null,
      ));

  @override
  Widget build(BuildContext context) {
    final left = widget.total - _sum, muted = TextStyle(color: AppColors.muted, fontSize: AppType.small);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        SheetTitle(widget.title),
        Text('一共 ${ntd(widget.total)}',
            key: const Key('pos-split-total'), style: const TextStyle(fontSize: AppType.display, fontWeight: AppFont.figure)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final n in const [2, 3, 4])
            if (widget.total >= n)
              SelectChip(key: Key('pos-split-even-$n'), large: true, label: Text('平分 $n 人'), selected: false, onSelected: (_) => _even(n)),
        ]),
        for (final (i, r) in _rows.indexed) ...[
          const Divider(height: 25),
          Row(children: [
            Expanded(child: Text('第 ${i + 1} 筆', style: const TextStyle(fontWeight: AppFont.heading))),
            SizedBox(
              width: 150,
              child: NumberField(
                key: Key('pos-split-amount-$i'),
                controller: r.ctl,
                grouping: false,
                maxDigits: 7,
                style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.figure),
                decoration: const InputDecoration(prefixText: '\$ ', hintText: '\$ 多少'),
                onChanged: (_) => _change(() => r.typed = r.ctl.text.trim().isNotEmpty),
              ),
            ),
            if (_rows.length > 2)
              IconButton(key: Key('pos-split-remove-$i'), tooltip: '拿掉這一筆', onPressed: () => _remove(r), icon: const Icon(Icons.close)),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            // 外送平台的單是平台整張收，不會分開付
            for (final m in {...widget.methods.where((m) => m != 'delivery'), r.method})
              SelectChip(
                  key: Key('pos-split-$i-$m'), large: true, label: Text(posPayText(m)), selected: r.method == m, onSelected: (_) => _change(() => r.method = m)),
          ]),
        ],
        if (_rows.length < posPartsMax)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
                key: const Key('pos-split-more'),
                onPressed: () => _change(() => _rows = [..._rows, _Row(_first)]),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('再加一筆')),
          ),
        // 收現金的那幾筆合起來算找零（可以不選）
        if (widget.askGiven && _ok && _cash > 0) ...[
          const SizedBox(height: 6),
          Text('現金 ${ntd(_cash)}，客人給', style: muted),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            SelectChip(
                key: const Key('pos-split-given-exact'), large: true, label: const Text('剛好'), selected: _given == null, onSelected: (_) => setState(() => _given = null)),
            for (final v in cashNotes(_cash))
              SelectChip(key: Key('pos-split-given-$v'), large: true, label: Text('收 $v'), selected: _given == v, onSelected: (_) => setState(() => _given = v)),
          ]),
        ],
        const SizedBox(height: 12),
        Text(
            _ok
                ? (_given != null ? '找 ${ntd(_given! - _cash)}' : '加起來剛好')
                : left > 0
                    ? '還差 ${ntd(left)}'
                    : left < 0
                        ? '多了 ${ntd(-left)}'
                        : '每一筆都要填金額',
            key: const Key('pos-split-state'),
            style: TextStyle(color: _ok ? AppColors.good : AppColors.warn, fontWeight: AppFont.heading)),
        const SizedBox(height: 8),
        SizedBox(
          height: 56,
          child: FilledButton(
            key: const Key('pos-split-go'),
            onPressed: _ok ? _go : null,
            child: Text('${widget.action} ${ntd(widget.total)}', style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
          ),
        ),
        if (_rows.any((r) => r.method != 'cash')) ...[
          const SizedBox(height: 6),
          Text('請先確認客人真的付成功、店家有收到。', style: muted),
        ],
      ]),
    );
  }
}
