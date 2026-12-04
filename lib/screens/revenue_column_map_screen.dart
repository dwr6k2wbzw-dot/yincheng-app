import 'package:flutter/material.dart';

import '../data/revenue_import.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 營收搬家：檔案看不懂時，自己選每一欄是什麼（#32，三份報告 2026-12-04：
/// 舊系統、別家 POS 匯出的欄名不一樣就整個看不懂，只能改檔案）。
/// 一開始照欄名猜（認得的先選好），其他預設「不要」；回傳 [RevenueColumnMap]。
class RevenueColumnMapScreen extends StatefulWidget {
  const RevenueColumnMapScreen(
      {super.key, required this.cells, required this.targets});

  /// 檔案每一列每一格的文字
  final List<List<String>> cells;

  /// 可以選的項目（key, 名稱），來自 [revenueImportTargets]
  final List<(String, String)> targets;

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

  /// 照表頭的字猜：跟某個項目名稱一樣（不分空白）就先選好
  void _guess() {
    _pick.clear();
    final row =
        _head < widget.cells.length ? widget.cells[_head] : const <String>[];
    String norm(String s) => s.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    final used = <String>{};
    for (var c = 0; c < row.length; c++) {
      final h = norm(row[c]);
      if (h.isEmpty) continue;
      for (final t in widget.targets) {
        if (!used.contains(t.$1) &&
            (norm(t.$2) == h ||
                (t.$1 == 'date' && const ['營業日', '日', 'date'].contains(h)))) {
          _pick[c] = t.$1;
          used.add(t.$1);
          break;
        }
      }
    }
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
    if (values.toSet().length != values.length) {
      setState(() => _error = '同一個項目只能選一欄');
      return;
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
            Text('選每一欄是什麼，不要的選「不要」。至少要有日期和一欄金額；同一個項目只能選一欄。',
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
