import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/stock_math.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_button.dart';
import '../widgets/number_field.dart';
import 'stock_counts_screen.dart' show fmtQty;

/// 叫貨單（ops 0203，只在公版；老闆 2026-12-06）：
/// 低於安全量的品項，建議叫「補到安全量」；照最近一次加進庫存的進貨分廠商（可以改）；
/// 每家廠商一段文字，複製後自己貼到 LINE 或簡訊傳。
class StockOrderScreen extends StatefulWidget {
  const StockOrderScreen(
      {super.key,
      required this.membership,
      required this.products,
      required this.current});
  final Membership membership;
  final List<Product> products;

  /// 品項 id → 現在大概剩多少（最後盤點量＋之後加進庫存的進貨）；不知道的不放
  final Map<String, double> current;

  @override
  State<StockOrderScreen> createState() => _StockOrderScreenState();
}

class _StockOrderScreenState extends State<StockOrderScreen> {
  late Future<void> _future;
  bool _started = false;
  Map<String, String> _vendors = {};
  final _qty = <String, int>{};

  late final List<Product> _items = [
    for (final p in widget.products)
      if (suggestOrderQty(p.parLevel, widget.current[p.id]) != null) p,
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    for (final p in _items) {
      _qty[p.id] = suggestOrderQty(p.parLevel, widget.current[p.id])!;
    }
    _future = _load();
  }

  Future<void> _load() async {
    final v = await AppScope.of(context)
        .repo
        .stockOrderVendors(widget.membership.storeId);
    _vendors = {...v};
  }

  /// 廠商 → 品項（照名字排）；沒有廠商的放最後
  List<(String?, List<Product>)> _groups() {
    final by = <String?, List<Product>>{};
    for (final p in _items) {
      final v = (_vendors[p.id] ?? '').trim();
      by.putIfAbsent(v.isEmpty ? null : v, () => []).add(p);
    }
    final keys = by.keys.whereType<String>().toList()..sort();
    return [
      for (final k in keys)
        (k, by[k]!..sort((a, b) => a.name.compareTo(b.name))),
      if (by.containsKey(null))
        (null, by[null]!..sort((a, b) => a.name.compareTo(b.name))),
    ];
  }

  Future<void> _edit(Product p) async {
    final known = {
      ..._vendors.values.map((v) => v.trim()).where((v) => v.isNotEmpty)
    }.toList()
      ..sort();
    final r = await showModalBottomSheet<(int, String)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.card,
      builder: (_) => _OrderLineSheet(
        product: p,
        current: widget.current[p.id],
        qty: _qty[p.id] ?? 0,
        vendor: _vendors[p.id] ?? '',
        vendors: known,
      ),
    );
    if (r == null || !mounted) return;
    setState(() {
      _qty[p.id] = r.$1;
      if (r.$2.trim().isEmpty) {
        _vendors.remove(p.id);
      } else {
        _vendors[p.id] = r.$2.trim();
      }
    });
  }

  String _text(String? vendor, List<Product> list) =>
      stockOrderText(widget.membership.storeName, vendor, [
        for (final p in list)
          if ((_qty[p.id] ?? 0) > 0) (p.name, _qty[p.id]!, p.unit),
      ]);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('叫貨單')),
        body: FutureBuilder<void>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done)
              return const Center(child: CircularProgressIndicator());
            // 廠商讀不到不影響叫貨：照樣列，只是不分廠商
            return ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  const InfoLine(
                    icon: Icons.local_shipping_outlined,
                    text: '低於安全量的品項，建議叫到補滿安全量',
                    detail: '數量＝安全量減掉現在大概剩多少（最後盤點量加上之後加進庫存的進貨，賣掉的不會自動扣），'
                        '無條件進位。廠商照最近一次加進庫存的進貨帶；點一項可以改數量、換廠商。'
                        '每家廠商一段文字，複製後貼到 LINE 或簡訊傳給廠商。',
                  ),
                  const SizedBox(height: 8),
                  if (_items.isEmpty)
                    SectionCard(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('目前沒有低於安全量的品項',
                                style: TextStyle(fontWeight: FontWeight.w600)),
                            const SizedBox(height: 6),
                            Text(
                                '在「品項管理」幫常用的品項設安全量，低於就會列在這裡；還沒盤過、也沒加進庫存的品項不知道剩多少，不會列。',
                                style: TextStyle(
                                    color: AppColors.muted, height: 1.5)),
                          ]),
                    )
                  else
                    for (final (vendor, list) in _groups()) ...[
                      _vendorCard(vendor, list),
                      const SizedBox(height: 12)
                    ],
                ]);
          },
        ),
      );

  Widget _vendorCard(String? vendor, List<Product> list) {
    final n = list.where((p) => (_qty[p.id] ?? 0) > 0).length;
    final text = _text(vendor, list);
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text(vendor ?? '還沒有廠商',
                style: TextStyle(
                    fontSize: AppType.title,
                    fontWeight: FontWeight.w700,
                    color: vendor == null ? AppColors.muted : null)),
          ),
          Text('$n 項',
              style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                  fontFeatures: tabular)),
        ]),
        if (vendor == null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('之前沒有加進庫存的進貨，不知道跟哪家叫；點品項可以填廠商',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
        const SizedBox(height: 6),
        for (final p in list) _row(p),
        if (n > 0) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.cardHigh,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: SelectableText(text, style: const TextStyle(height: 1.6)),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: CopyButton(
              key: Key('stock-order-copy-${vendor ?? '-'}'),
              text: text,
              label: vendor == null ? '複製叫貨文字' : '複製給$vendor的叫貨文字',
            ),
          ),
        ],
      ]),
    );
  }

  Widget _row(Product p) {
    final q = _qty[p.id] ?? 0;
    final cur = widget.current[p.id];
    return InkWell(
      key: Key('stock-order-item-${p.id}'),
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: () => _edit(p),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.name,
                  style: TextStyle(color: q == 0 ? AppColors.muted : null)),
              Text(
                  '剩 ${cur == null ? '—' : fmtQty(cur)}・安全量 ${fmtQty(p.parLevel!)} ${p.unit}',
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
          Text(q == 0 ? '不叫' : '$q ${p.unit}',
              style: TextStyle(
                  fontSize: AppType.title,
                  fontWeight: AppFont.figure,
                  color: q == 0 ? AppColors.muted : AppColors.primary,
                  fontFeatures: tabular)),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right, color: AppColors.muted, size: 20),
        ]),
      ),
    );
  }
}

/// 一項：叫幾個、跟哪家叫
class _OrderLineSheet extends StatefulWidget {
  const _OrderLineSheet({
    required this.product,
    required this.current,
    required this.qty,
    required this.vendor,
    required this.vendors,
  });
  final Product product;
  final double? current;
  final int qty;
  final String vendor;
  final List<String> vendors;
  @override
  State<_OrderLineSheet> createState() => _OrderLineSheetState();
}

class _OrderLineSheetState extends State<_OrderLineSheet> {
  late final _qty =
      TextEditingController(text: widget.qty == 0 ? '' : '${widget.qty}');
  late final _vendor = TextEditingController(text: widget.vendor);

  @override
  void dispose() {
    _qty.dispose();
    _vendor.dispose();
    super.dispose();
  }

  void _ok() => Navigator.pop(context,
      (int.tryParse(_qty.text.replaceAll(',', '').trim()) ?? 0, _vendor.text));

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 0, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(p.name,
                  style: const TextStyle(
                      fontSize: AppType.title, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                  '剩 ${widget.current == null ? '—' : fmtQty(widget.current!)}・安全量 ${fmtQty(p.parLevel ?? 0)} ${p.unit}',
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 14),
              NumberField(
                key: const Key('stock-order-qty'),
                controller: _qty,
                autofocus: true,
                grouping: false,
                decoration: InputDecoration(
                    labelText: '叫幾個',
                    suffixText: p.unit,
                    helperText: '打 0 或清空＝這次不叫'),
                onSubmitted: (_) => _ok(),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('stock-order-vendor'),
                controller: _vendor,
                decoration: const InputDecoration(labelText: '跟哪家叫'),
              ),
              if (widget.vendors.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  for (final v in widget.vendors)
                    ActionChip(
                        label: Text(v),
                        onPressed: () => setState(() => _vendor.text = v)),
                ]),
              ],
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('stock-order-line-ok'),
                onPressed: _ok,
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52)),
                child: const Text('好'),
              ),
            ]),
      ),
    );
  }
}
