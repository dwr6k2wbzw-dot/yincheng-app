// 第四份報告 Q27（老闆 2026-12-07 選 B，只在公版）：照片讀到的品項存檔前列出來，
// 點一行可以改品名、數量、單位、單價，也可以刪掉、加一行。兩家店照 11/13 的決定不顯示。
// 存檔照舊用 itemsForSave：品項加總跟進貨金額不同時自動補「其他差額」那一行。
import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/purchase_items_math.dart';
import '../data/purchase_review.dart';
import '../data/saas_words.dart';
import '../theme.dart';
import '../widgets/format.dart';
import '../widgets/limit_counter.dart';
import '../widgets/number_field.dart';

String _qtyText(double q) => q == q.roundToDouble() ? q.toInt().toString() : q.toString();

class SlipItemsReview extends StatelessWidget {
  const SlipItemsReview({
    super.key,
    required this.items,
    required this.amount,
    required this.onChanged,
    this.enabled = true,
    this.photo = true,
    this.returning = false,
    this.known = const [],
  });

  /// 以前進過的品項（進貨單價表）：打品名時列出來，選了單位、單價自動帶入（操作驗收 2026-12-22）
  final List<ItemQuote> known;

  /// 不含「其他差額」那一行
  final List<PurchaseItem> items;

  /// 進貨金額欄（算差額用）
  final TextEditingController amount;
  final ValueChanged<List<PurchaseItem>> onChanged;
  final bool enabled;
  final bool photo;
  final bool returning; // 退貨：不拿來更新報價

  Future<void> _edit(BuildContext context, int? index) async {
    final old = index == null ? null : items[index];
    final r = await showDialog<_EditResult>(context: context, builder: (c) => _ItemDialog(item: old, known: known));
    if (r == null) return;
    final next = [for (final it in items) it.copy()];
    if (r.delete) {
      if (index != null) next.removeAt(index);
    } else if (index == null) {
      next.add(r.item!);
    } else {
      next[index] = r.item!;
    }
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const Key('slip-item-add'),
          onPressed: enabled ? () => _edit(context, null) : null,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('補品項（選填）'),
        ),
      );
    }
    return Container(
      key: const Key('slip-items'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(photo ? '照片讀到的品項（${items.length} 項）' : '進貨品項（${items.length} 項）', style: const TextStyle(fontWeight: FontWeight.w600)),
        Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 4),
          child: Text(sw(returning ? '退貨不會動進貨報價。' : '存檔後會更新進貨報價。'),
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.4)),
        ),
        for (var i = 0; i < items.length; i++)
          InkWell(
            key: Key('slip-item-$i'),
            onTap: enabled ? () => _edit(context, i) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(items[i].name, style: const TextStyle(fontSize: AppType.body)),
                    Text(
                      '${_qtyText(items[i].qty)}${items[i].unit ?? ''} × '
                      '${items[i].unitPrice == null ? '沒有單價' : ntdExact(items[i].unitPrice!)}',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small),
                    ),
                  ]),
                ),
                const SizedBox(width: 8),
                Text(ntdExact(items[i].amount), style: const TextStyle(fontSize: AppType.body)),
                Icon(Icons.chevron_right, size: 18, color: AppColors.muted),
              ]),
            ),
          ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: amount,
          builder: (context, v, _) {
            final preview = purchaseDifference(items, v.text);
            final total = itemsTotal(itemsForSave(items, 0).where((it) => !isDiffLine(it.name)));
            final diff = preview?.diff ?? 0.0;
            return Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                diff == 0
                    ? '品項合計 ${ntdExact(total)}'
                    : '品項合計 ${ntdExact(total)}，跟進貨金額差 ${ntdExact(diff)}，存檔時會記成「$diffItemName」。',
                key: const Key('slip-items-total'),
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.4),
              ),
            );
          },
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('slip-item-add'),
            onPressed: enabled ? () => _edit(context, null) : null,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('加一行'),
          ),
        ),
      ]),
    );
  }
}

class _EditResult {
  const _EditResult.save(PurchaseItem this.item) : delete = false;
  const _EditResult.remove()
      : item = null,
        delete = true;
  final PurchaseItem? item;
  final bool delete;
}

class _ItemDialog extends StatefulWidget {
  const _ItemDialog({this.item, this.known = const []});
  final List<ItemQuote> known;
  final PurchaseItem? item;

  @override
  State<_ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<_ItemDialog> {
  late final _name = TextEditingController(text: widget.item?.name ?? '');
  late final _qty = TextEditingController(text: widget.item == null ? '1' : _qtyText(widget.item!.qty.abs()));
  late final _unit = TextEditingController(text: widget.item?.unit ?? '');
  late final _price =
      TextEditingController(text: widget.item?.unitPrice == null ? '' : _qtyText(widget.item!.unitPrice!));
  String? _nameErr, _qtyErr;

  @override
  void initState() {
    super.initState();
    // 補好就把紅字拿掉
    _name.addListener(() {
      if (_nameErr != null) setState(() => _nameErr = null);
    });
    _qty.addListener(() {
      if (_qtyErr != null) setState(() => _qtyErr = null);
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _qty.dispose();
    _unit.dispose();
    _price.dispose();
    super.dispose();
  }

  /// 打的字對得到、又還沒整個一樣的，最多列 4 個（改既有的那一行不列）
  Iterable<ItemQuote> _matches() {
    final q = _name.text.trim().toLowerCase();
    if (widget.item != null || q.isEmpty) return const [];
    return widget.known.where((x) => !x.hidden && x.name.toLowerCase().contains(q) && x.name != _name.text.trim()).take(4);
  }

  void _use(ItemQuote q) => setState(() {
        _name.text = q.name;
        _name.selection = TextSelection.collapsed(offset: q.name.length);
        if (_unit.text.trim().isEmpty) _unit.text = q.unit ?? '';
        if (_price.text.trim().isEmpty) _price.text = _qtyText(q.price);
        _nameErr = null;
      });

  void _save() {
    final name = _name.text.trim();
    final qty = double.tryParse(_qty.text.replaceAll(',', '').trim());
    setState(() {
      _nameErr = name.isEmpty ? '請填品名' : isDiffLine(name) ? '這是系統保留的差額名稱，請換個品名' : null;
      _qtyErr = qty == null || qty <= 0 ? '請填數量' : null;
    });
    if (_nameErr != null || _qtyErr != null || qty == null) return;
    final price = double.tryParse(_price.text.replaceAll(',', '').trim());
    final base = widget.item;
    final keepHint = sameReceiveLine(base, name, _unit.text, qty);
    Navigator.pop(
      context,
      _EditResult.save(PurchaseItem(
        name: name,
        qty: qty,
        unit: _unit.text.trim().isEmpty ? null : _unit.text.trim(),
        unitPrice: price,
        source: base?.source ?? 'manual',
        editedInReview: true,
        sure: true,
        decided: true,
        hintProductId: keepHint ? base?.hintProductId : null,
        hintStockQty: keepHint ? base?.hintStockQty : null,
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.item == null ? '加一行品項' : '改這一行'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            key: const Key('slip-item-name'),
            controller: _name,
            autofocus: widget.item == null,
            maxLength: 120,
            buildCounter: nameLimitCounter,
            onChanged: widget.known.isEmpty ? null : (_) => setState(() {}),
            decoration: InputDecoration(labelText: '品名', errorText: _nameErr),
          ),
          for (final q in _matches())
            ListTile(
              key: Key('slip-item-known-${q.key}'),
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: Text(q.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Text('上次 ${ntdExact(q.price)}${q.unit == null ? '' : '／${q.unit}'}',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              onTap: () => _use(q),
            ),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: NumberField(
                key: const Key('slip-item-qty'),
                controller: _qty,
                decimals: true,
                grouping: false,
                decoration: InputDecoration(labelText: '數量', errorText: _qtyErr),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                key: const Key('slip-item-unit'),
                controller: _unit,
                maxLength: 10,
                decoration: const InputDecoration(labelText: '單位', hintText: '瓶、箱、斤', counterText: ''),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          NumberField(
            key: const Key('slip-item-price'),
            controller: _price,
            decimals: true,
            grouping: false,
            decoration: const InputDecoration(labelText: '單價（元）', prefixText: '\$ '),
          ),
        ]),
      ),
      actions: [
        if (widget.item != null)
          TextButton(
            key: const Key('slip-item-delete'),
            onPressed: () => Navigator.pop(context, const _EditResult.remove()),
            style: TextButton.styleFrom(foregroundColor: AppColors.bad),
            child: const Text('刪掉這一行'),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(key: const Key('slip-item-save'), onPressed: _save, child: const Text('好')),
      ],
    );
  }
}
