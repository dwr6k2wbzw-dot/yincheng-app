import 'package:flutter/material.dart';

import '../data/revenue_import.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 營收搬家：檔案看不懂時，自己選每一欄是什麼（#32，三份報告 2026-12-04：
/// 舊系統、別家 POS 匯出的欄名不一樣就整個看不懂，只能改檔案）。
/// 一開始照欄名猜（認得的先選好），其他預設「不要」；金額可以好幾欄選同一個（加起來）；回傳 [RevenueColumnMap]。
class RevenueColumnMapScreen extends StatefulWidget {
  const RevenueColumnMapScreen(
      {super.key, required this.cells, required this.targets, required this.guess});

  /// 檔案每一列每一格的文字
  final List<List<String>> cells;

  /// 可以選的項目（key, 名稱），來自 [revenueImportTargets]
  final List<(String, String)> targets;

  /// 照表頭先選好每一欄是什麼（跟自動讀檔同一套，[guessRevenueColumns]）
  final Map<int, String> Function(List<String> header) guess;

  @override
  State<RevenueColumnMapScreen> createState() => _RevenueColumnMapScreenState();
}

class _RevenueColumnMapScreenState extends State<RevenueColumnMapScreen> {
  static const _skip = '';
  late int _head = guessHeaderRow(widget.cells);
  final _pick = <int, String>{};
  String? _error;

  int get _width =>
      widget.cells.fold<int>(0, (w, r) => r.length > w ? r.length : w);

  @override
  void initState() {
    super.initState();
    _guess();
  }

  /// 照表頭的字先選好（只留這家店可以選的項目）
  void _guess() {
    final keys = {for (final t in widget.targets) t.$1};
    _pick
      ..clear()
      ..addAll({
        for (final e in widget.guess(_head < widget.cells.length ? widget.cells[_head] : const <String>[]).entries)
          if (keys.contains(e.value)) e.key: e.value,
      });
  }

  String _colName(int c) {
    var n = c, s = '';
    do {
      s = String.fromCharCode(65 + n % 26) + s;
      n = n ~/ 26 - 1;
    } while (n >= 0);
    return s;
  }

  List<String> _samples(int c) => [
        for (var i = _head + 1; i < widget.cells.length && i <= _head + 6; i++)
          if (c < widget.cells[i].length &&
              widget.cells[i][c].trim().isNotEmpty)
            widget.cells[i][c].trim(),
      ].take(3).toList();

  void _done() {
    final chosen = {
      for (final e in _pick.entries)
        if (e.value != _skip) e.key: e.value
    };
    final values = chosen.values.toList();
    // 金額可以好幾欄加起來（LINE Pay、街口都記在行動支付）；日期、來客數、退款、備註只能一欄
    for (final k in const ['date', 'guests', 'refund', 'note']) {
      if (values.where((v) => v == k).length > 1) {
        setState(() => _error = '「${widget.targets.firstWhere((t) => t.$1 == k).$2}」只能選一欄');
        return;
      }
    }
    if (!values.contains('date')) {
      setState(() => _error = '請選哪一欄是日期');
      return;
    }
    if (!values.any((v) => v != 'date' && v != 'note')) {
      setState(() => _error = '請至少選一欄金額或來客數');
      return;
    }
    Navigator.of(context).pop(RevenueColumnMap(_head, chosen));
  }

  @override
  Widget build(BuildContext context) {
    final head =
        _head < widget.cells.length ? widget.cells[_head] : const <String>[];
    final rows = widget.cells.length;
    return Scaffold(
      appBar: AppBar(title: const Text('自己對應欄位')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Text('至少選日期和一欄金額。好幾欄可以選同一個收款方式或營收分類，會加起來。',
                style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.small,
                    height: 1.5)),
            const SizedBox(height: 12),
            Row(children: [
              const Expanded(child: Text('表頭在第幾列')),
              IconButton(
                tooltip: '上一列',
                onPressed: _head == 0
                    ? null
                    : () => setState(() {
                          _head--;
                          _guess();
                        }),
                icon: const Icon(Icons.remove),
              ),
              Text('第 ${_head + 1} 列',
                  style: const TextStyle(fontFeatures: tabular)),
              IconButton(
                tooltip: '下一列',
                onPressed: _head >= rows - 2
                    ? null
                    : () => setState(() {
                          _head++;
                          _guess();
                        }),
                icon: const Icon(Icons.add),
              ),
            ]),
            const SizedBox(height: 4),
            for (var c = 0; c < _width; c++)
              SectionCard(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c < head.length && head[c].trim().isNotEmpty
                            ? '第 ${_colName(c)} 欄：${head[c].trim()}'
                            : '第 ${_colName(c)} 欄（沒有欄名）',
                        style: const TextStyle(fontWeight: AppFont.label),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _samples(c).isEmpty
                            ? '底下沒有資料'
                            : '例：${_samples(c).join('、')}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: AppColors.muted, fontSize: AppType.small),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        key: ValueKey('map-$_head-$c-${_pick[c]}'),
                        initialValue: _pick[c] ?? _skip,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '這一欄是'),
                        items: [
                          const DropdownMenuItem(
                              value: _skip, child: Text('不要')),
                          for (final t in widget.targets)
                            DropdownMenuItem(value: t.$1, child: Text(t.$2)),
                        ],
                        onChanged: (v) => setState(() {
                          _error = null;
                          if (v == null || v == _skip) {
                            _pick.remove(c);
                          } else {
                            _pick[c] = v;
                          }
                        }),
                      ),
                    ]),
              ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!,
                  style:
                      TextStyle(color: AppColors.bad, fontSize: AppType.small)),
            ],
            const SizedBox(height: 16),
            FilledButton(onPressed: _done, child: const Text('用這樣讀檔案')),
          ],
        ),
      ),
    );
  }
}
