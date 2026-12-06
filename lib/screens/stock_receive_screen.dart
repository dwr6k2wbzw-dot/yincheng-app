import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart' show friendlyError;
import '../data/stock_math.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'stock_counts_screen.dart' show fmtQty;

/// 進貨品項加進庫存（ops 0203，只在公版；老闆 2026-12-06）：
/// 拍單據讀出來的品項，店員一行一行確認「加進哪個庫存品項、加幾個」或「不入庫存」，確認過的才算。
/// 沒確認完的留在庫存頁的「待入庫」，之後再補。
class StockReceiveScreen extends StatefulWidget {
  const StockReceiveScreen({
    super.key,
    required this.membership,
    required this.purchaseId,
    this.title,
    this.hints = const {},
    this.afterSave = false,
  });
  final Membership membership;
  final String purchaseId;

  /// 「示範酒商A・12/6」
  final String? title;

  /// 拍照辨識建議的對應（品名 → (庫存品項 id, 加幾個)）：預先帶入，店員還是要確認
  final Map<String, (String, double?)> hints;

  /// 剛存好進貨就打開的：右上角多「稍後」
  final bool afterSave;

  @override
  State<StockReceiveScreen> createState() => _StockReceiveScreenState();
}

/// 一行的決定：skip＝不入庫存
class _Choice {
  const _Choice({this.productId, this.qty, this.skip = false});
  final String? productId;
  final double? qty;
  final bool skip;
  bool get complete => skip || (productId != null && qty != null && qty != 0);
}

class _StockReceiveScreenState extends State<StockReceiveScreen> {
  late Future<void> _future;
  bool _started = false;
  List<StockReceiveLine> _lines = const [];
  List<Product> _products = [];
  final _choice = <String, _Choice>{};
  final _confirmed = <String>{};
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _future = _load();
  }

  Future<void> _load() async {
    final repo = AppScope.of(context).repo;
    final r = await Future.wait<dynamic>([
      repo.stockReceiveLines(widget.purchaseId),
      repo.products(widget.membership.storeId),
    ]);
    _lines = r[0] as List<StockReceiveLine>;
    _products = r[1] as List<Product>;
    _choice.clear();
    _confirmed.clear();
    for (final l in _lines) {
      if (l.done) {
        _choice[l.itemId] = _Choice(
            productId: l.productId, qty: l.stockQty, skip: l.productId == null);
        _confirmed.add(l.itemId);
        continue;
      }
      final h = widget.hints[l.name.trim()];
      final s =
          suggestReceive(l, _products, hintProductId: h?.$1, hintQty: h?.$2);
      if (s != null) _choice[l.itemId] = _Choice(productId: s.$1, qty: s.$2);
    }
  }

  Product? _product(String? id) =>
      _products.where((p) => p.id == id).firstOrNull;

  /// 這一行可以確認了：不入庫存，或選了還在用的品項、打了數量
  bool _ready(String itemId) {
    final c = _choice[itemId];
    return c != null && c.complete && (c.skip || _product(c.productId) != null);
  }

  Future<void> _edit(StockReceiveLine l) async {
    final r = await showModalBottomSheet<(_Choice, Product?)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.card,
      builder: (_) => _ReceiveLineSheet(
        membership: widget.membership,
        line: l,
        products: _products,
        initial: _choice[l.itemId],
      ),
    );
    if (r == null || !mounted) return;
    setState(() {
      if (r.$2 != null && !_products.any((p) => p.id == r.$2!.id))
        _products = [..._products, r.$2!];
      _choice[l.itemId] = r.$1;
      _confirmed.add(l.itemId);
    });
  }

  void _toggle(StockReceiveLine l) {
    if (_confirmed.contains(l.itemId)) {
      setState(() => _confirmed.remove(l.itemId));
    } else if (_ready(l.itemId)) {
      setState(() => _confirmed.add(l.itemId));
    } else {
      _edit(l);
    }
  }

  /// 這次要送的：確認過、而且跟之前存的不一樣（或還沒存過）
  List<StockReceiveDecision> _toSend() => [
        for (final l in _lines)
          if (_confirmed.contains(l.itemId) &&
              _ready(l.itemId))
            if (!l.done ||
                (_choice[l.itemId]!.skip
                        ? null
                        : _choice[l.itemId]!.productId) !=
                    l.productId ||
                (_choice[l.itemId]!.skip ? null : _choice[l.itemId]!.qty) !=
                    l.stockQty)
              StockReceiveDecision(
                l.itemId,
                _choice[l.itemId]!.skip ? null : _choice[l.itemId]!.productId,
                _choice[l.itemId]!.skip ? null : _choice[l.itemId]!.qty,
              ),
      ];

  Future<void> _save() async {
    final send = _toSend();
    if (send.isEmpty) {
      Navigator.pop(context, false);
      return;
    }
    setState(() => _saving = true);
    final app = AppScope.of(context);
    try {
      await app.repo.receiveStock(widget.purchaseId, send);
      app.stockRevision.value++;
      if (!mounted) return;
      final added = send.where((d) => d.productId != null).length;
      final left = _lines.length - _confirmed.length;
      showMessage(
          context,
          [
            added > 0 ? '已加進庫存 $added 行' : '已存好',
            if (left > 0) '還有 $left 行在「待入庫」',
          ].join('，'),
          top: true);
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('加進庫存'),
          actions: [
            if (widget.afterSave)
              TextButton(
                  onPressed:
                      _saving ? null : () => Navigator.pop(context, false),
                  child: const Text('稍後')),
          ],
        ),
        body: FutureBuilder<void>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done)
              return const Center(child: CircularProgressIndicator());
            if (snap.hasError) {
              return ErrorView(
                  message: friendlyError(snap.error!),
                  onRetry: () => setState(() {
                        _future = _load();
                      }));
            }
            if (_lines.isEmpty) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text('這張單沒有要加進庫存的品項', textAlign: TextAlign.center),
                ),
              );
            }
            final returning = _lines.every((l) => l.qty < 0);
            return ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  if ((widget.title ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 4),
                      child: Text(widget.title!,
                          style: TextStyle(
                              color: AppColors.muted, fontSize: AppType.small)),
                    ),
                  InfoLine(
                    icon: Icons.inventory_2_outlined,
                    text:
                        returning ? '一行一行確認，確認過的才會從庫存扣掉' : '一行一行確認，確認過的才會加進庫存',
                    detail:
                        '點一行選它是哪個庫存品項、加幾個；單據跟庫存的單位不同要換算（例如 2 箱、一箱 24 瓶 → 48）。'
                        '運費、袋子這類不用管庫存的選「不入庫存」。還沒確認的會留在庫存頁的「待入庫」，之後再補。',
                  ),
                  const SizedBox(height: 8),
                  for (final l in _lines) ...[
                    _lineCard(l),
                    const SizedBox(height: 8)
                  ],
                ]);
          },
        ),
        bottomNavigationBar: FutureBuilder<void>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done ||
                snap.hasError ||
                _lines.isEmpty) {
              return const SizedBox.shrink();
            }
            final n = _confirmed.length;
            final returning = _lines.every((l) => l.qty < 0);
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton(
                  key: const Key('stock-receive-save'),
                  onPressed: _saving || n == 0 ? null : _save,
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52)),
                  child: Text(n == 0
                      ? '一行一行確認後就能存'
                      : '${returning ? '從庫存扣掉' : '加進庫存'}・已確認 $n／${_lines.length} 行'),
                ),
              ),
            );
          },
        ),
      );

  Widget _lineCard(StockReceiveLine l) {
    final c = _choice[l.itemId];
    final ok = _confirmed.contains(l.itemId);
    final p = _product(c?.productId);
    final String what;
    final Color? color;
    if (c == null || !c.complete && !c.skip && p == null) {
      what = '還沒選要加進哪一項';
      color = AppColors.warn;
    } else if (c.skip) {
      what = '不入庫存';
      color = AppColors.muted;
    } else if (p == null) {
      what = '品項已經停用，請重新選';
      color = AppColors.warn;
    } else if (c.qty == null) {
      what = '加進「${p.name}」・數量要換算成 ${p.unit}';
      color = AppColors.warn;
    } else {
      final q = c.qty!;
      what =
          '${q < 0 ? '從' : '加進'}「${p.name}」${q < 0 ? '扣掉' : ''} ${fmtQty(q.abs())} ${p.unit}';
      color = ok ? AppColors.good : null;
    }
    final unit = (l.unit ?? '').trim();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('stock-receive-line-${l.itemId}'),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: () => _edit(l),
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 6, 12, 6),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(
                color: ok
                    ? AppColors.good.withValues(alpha: 0.5)
                    : AppColors.line),
          ),
          child: Row(children: [
            Semantics(
              button: true,
              checked: ok,
              label: ok ? '取消確認：${l.name}' : '確認：${l.name}',
              excludeSemantics: true,
              child: IconButton(
                key: Key('stock-receive-check-${l.itemId}'),
                onPressed: () => _toggle(l),
                iconSize: 28,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: Icon(
                    ok ? Icons.check_circle : Icons.radio_button_unchecked,
                    color: ok ? AppColors.good : AppColors.muted),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                            child: Text(l.name,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600))),
                        Text(
                            '${l.qty < 0 ? '退 ' : ''}${fmtQty(l.qty.abs())}${unit.isEmpty ? '' : ' $unit'}',
                            style: TextStyle(
                                color: AppColors.muted,
                                fontSize: AppType.small,
                                fontFeatures: tabular)),
                      ]),
                      const SizedBox(height: 3),
                      Text(what,
                          style:
                              TextStyle(fontSize: AppType.small, color: color)),
                    ]),
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, color: AppColors.muted, size: 20),
          ]),
        ),
      ),
    );
  }
}

/// 一行的設定：加進哪個庫存品項、加幾個；或不入庫存
class _ReceiveLineSheet extends StatefulWidget {
  const _ReceiveLineSheet(
      {required this.membership,
      required this.line,
      required this.products,
      this.initial});
  final Membership membership;
  final StockReceiveLine line;
  final List<Product> products;
  final _Choice? initial;
  @override
  State<_ReceiveLineSheet> createState() => _ReceiveLineSheetState();
}

class _ReceiveLineSheetState extends State<_ReceiveLineSheet> {
  late bool _skip = widget.initial?.skip ?? false;
  late String? _productId = widget.initial?.productId;
  late final _qty = TextEditingController(
      text: widget.initial?.qty == null
          ? ''
          : fmtQty(widget.initial!.qty!.abs()));
  final _search = TextEditingController();
  late List<Product> _products = widget.products;
  Product? _created;
  String? _error;
  bool _creating = false;

  bool get _returning => widget.line.qty < 0;

  Product? get _product =>
      _products.where((p) => p.id == _productId).firstOrNull;

  List<Product> _ranked() {
    final q = _search.text.trim().toLowerCase();
    final list = productsByLikeness(widget.line.name, _products);
    return q.isEmpty
        ? list
        : [
            for (final p in list)
              if (p.name.toLowerCase().contains(q)) p
          ];
  }

  void _pick(Product p) {
    setState(() {
      _productId = p.id;
      _error = null;
      final unit = (widget.line.unit ?? '').trim();
      if (_qty.text.trim().isEmpty && (unit.isEmpty || unit == p.unit.trim()))
        _qty.text = fmtQty(widget.line.qty.abs());
    });
  }

  Future<void> _newProduct() async {
    final p = await showDialog<Product>(
      context: context,
      builder: (_) => _NewProductDialog(
          membership: widget.membership,
          name: widget.line.name,
          unit: widget.line.unit),
    );
    if (p == null || !mounted) return;
    setState(() => _creating = true);
    try {
      final id = await AppScope.of(context)
          .repo
          .saveProduct(widget.membership.storeId, p);
      final made = Product(id, p.name, p.category, p.unit);
      if (!mounted) return;
      setState(() {
        _created = made;
        _products = [..._products.where((x) => x.id != id), made];
        _search.clear();
      });
      _pick(made);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  void _submit() {
    if (_skip) {
      Navigator.pop(context, (const _Choice(skip: true), _created));
      return;
    }
    final p = _product;
    if (p == null) return setState(() => _error = '請選要加進哪個庫存品項，或選「不入庫存」');
    final v = parseQty(_qty.text);
    if (v == null || v == 0)
      return setState(() => _error = '請打加幾個 ${p.unit}（例如 6 或 0.5）');
    Navigator.pop(context,
        (_Choice(productId: p.id, qty: _returning ? -v : v), _created));
  }

  @override
  void dispose() {
    _qty.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.line;
    final unit = (l.unit ?? '').trim();
    final p = _product;
    final ranked = _ranked();
    final maxH = MediaQuery.of(context).size.height * 0.85;
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: SafeArea(
          top: false,
          child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              children: [
                Text(l.name,
                    style: const TextStyle(
                        fontSize: AppType.title, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(
                    '單據：${_returning ? '退貨 ' : ''}${fmtQty(l.qty.abs())}${unit.isEmpty ? '' : ' $unit'}',
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
                const SizedBox(height: 12),
                Wrap(spacing: 8, children: [
                  SelectChip(
                    label: Text(_returning ? '從庫存扣掉' : '加進庫存'),
                    selected: !_skip,
                    onSelected: (_) => setState(() {
                      _skip = false;
                      _error = null;
                    }),
                  ),
                  SelectChip(
                    label: const Text('不入庫存'),
                    selected: _skip,
                    onSelected: (_) => setState(() {
                      _skip = true;
                      _error = null;
                    }),
                  ),
                ]),
                if (_skip) ...[
                  const SizedBox(height: 10),
                  Text('運費、袋子、清潔服務這類不用管庫存的，選這個；之後不會再出現在待入庫。',
                      style: TextStyle(
                          color: AppColors.muted,
                          fontSize: AppType.small,
                          height: 1.5)),
                ] else ...[
                  const SizedBox(height: 14),
                  if (_products.length > 6)
                    TextField(
                      controller: _search,
                      decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search), hintText: '找庫存品項'),
                      onChanged: (_) => setState(() {}),
                    ),
                  if (_products.isEmpty)
                    Text('還沒有庫存品項，可以直接用這一行新增一個。',
                        style: TextStyle(
                            color: AppColors.muted, fontSize: AppType.small)),
                  for (final x in ranked.take(8))
                    _ProductOption(
                        product: x,
                        selected: x.id == _productId,
                        onTap: () => _pick(x)),
                  if (ranked.length > 8)
                    Padding(
                      padding: const EdgeInsets.only(top: 4, left: 4),
                      child: Text('還有 ${ranked.length - 8} 項，打字找',
                          style: TextStyle(
                              color: AppColors.muted, fontSize: AppType.small)),
                    ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const Key('stock-receive-new-product'),
                      onPressed: _creating ? null : _newProduct,
                      icon: const Icon(Icons.add, size: 18),
                      label: Text('新增成庫存品項「${l.name.trim()}」',
                          overflow: TextOverflow.ellipsis),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('stock-receive-qty'),
                    controller: _qty,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))
                    ],
                    style: const TextStyle(
                        fontSize: AppType.heading, fontFeatures: tabular),
                    decoration: InputDecoration(
                      labelText: _returning ? '從庫存扣掉幾個' : '加幾個',
                      suffixText: p?.unit,
                      helperText: p == null
                          ? null
                          : unit.isNotEmpty && unit != p.unit.trim()
                              ? '單據寫「$unit」，庫存用「${p.unit}」算：請換算成 ${p.unit}'
                              : '照單據帶入，實際收到的不一樣可以改',
                      helperMaxLines: 2,
                    ),
                    onSubmitted: (_) => _submit(),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!,
                      style: TextStyle(
                          color: AppColors.bad, fontSize: AppType.small)),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('stock-receive-line-ok'),
                  onPressed: _creating ? null : _submit,
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52)),
                  child: const Text('確認這一行'),
                ),
              ]),
        ),
      ),
    );
  }
}

class _ProductOption extends StatelessWidget {
  const _ProductOption(
      {required this.product, required this.selected, required this.onTap});
  final Product product;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(children: [
              Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: selected ? AppColors.primary : AppColors.muted,
                  size: 22),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(product.name,
                      maxLines: 1, overflow: TextOverflow.ellipsis)),
              Text('${product.category}・${product.unit}',
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
        ),
      );
}

/// 用單據上這一行新增一個庫存品項（名稱、類別、單位）
class _NewProductDialog extends StatefulWidget {
  const _NewProductDialog(
      {required this.membership, required this.name, this.unit});
  final Membership membership;
  final String name;
  final String? unit;
  @override
  State<_NewProductDialog> createState() => _NewProductDialogState();
}

class _NewProductDialogState extends State<_NewProductDialog> {
  late final _name = TextEditingController(text: widget.name.trim());
  late final List<String> _cats = stockCategoriesOf(widget.membership);
  late final List<String> _units = stockUnitsOf(widget.membership);
  late String _cat = _cats.first;
  late final _unit = TextEditingController(
      text: (widget.unit ?? '').trim().isEmpty
          ? _units.first
          : widget.unit!.trim());
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _unit.dispose();
    super.dispose();
  }

  void _ok() {
    final n = _name.text.trim();
    final u = _unit.text.trim();
    if (n.isEmpty) return setState(() => _error = '請寫品項名稱');
    if (u.isEmpty) return setState(() => _error = '請寫單位（瓶、包、公斤…）');
    Navigator.pop(context, Product('', n, _cat, u));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('新增庫存品項'),
        content: SingleChildScrollView(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: '名稱')),
                const SizedBox(height: 14),
                Text('類別',
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
                const SizedBox(height: 6),
                Wrap(spacing: 8, runSpacing: 4, children: [
                  for (final c in _cats)
                    SelectChip(
                        label: Text(c),
                        selected: _cat == c,
                        onSelected: (_) => setState(() => _cat = c)),
                ]),
                const SizedBox(height: 14),
                TextField(
                  controller: _unit,
                  decoration: const InputDecoration(
                      labelText: '庫存用什麼單位算', helperText: '盤點、叫貨都用這個單位'),
                ),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  for (final u in _units)
                    ActionChip(
                        label: Text(u),
                        onPressed: () => setState(() => _unit.text = u)),
                ]),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!,
                      style: TextStyle(
                          color: AppColors.bad, fontSize: AppType.small)),
                ],
              ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: _ok, child: const Text('新增')),
        ],
      );
}
