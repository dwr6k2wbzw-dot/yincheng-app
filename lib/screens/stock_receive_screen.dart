import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/quote_match.dart' show guessedItem, plainUnit, unreadableItem;
import '../data/repository.dart' show friendlyError;
import '../data/stock_math.dart';
import '../data/stock_receive_history.dart';
import '../data/stock_receive_plan.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/unsaved_guard.dart';

/// 進貨品項加進庫存（ops 0203，只在公版；老闆 2026-12-06）：
/// 拍單據讀出來的品項，店員確認「加進哪個庫存品項、加幾個」或「不入庫存」，打勾的才算。
/// 以前同一家入過的先帶好、打好勾，新品先放這張單的類別（老闆 2026-12-27，見 [planReceive]）。
/// 沒確認完的留在庫存頁的「待入庫」，之後再補。
class StockReceiveScreen extends StatefulWidget {
  const StockReceiveScreen({
    super.key,
    required this.membership,
    required this.purchaseId,
    this.title,
    this.categoryCode,
    this.hints = const [],
    this.afterSave = false,
  });
  final Membership membership;
  final String purchaseId;

  /// 「示範酒商A・12/6」
  final String? title;

  /// 這張進貨單的類別：新品先放這一類
  final String? categoryCode;

  /// 拍照辨識的 (品名, 庫存品項 id, 加幾個)。品項吻合才使用換算數量。
  /// 照順序對、品名也要一樣才用（同一張單有兩行同名、數量不同時不會互相套用，Codex P2）
  final List<(String, String?, double?)> hints;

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
  StockReceiveHistory _history = StockReceiveHistory();
  String? _category; // 新品先放這一類（照這張單）
  final _plans = <String, ReceivePlan>{};
  final _drafts = <String, Product>{};
  final _off = <String>{}; // 自己拿掉勾的，「都打勾」不要又勾回來
  bool _touched = false; // 一打開就打好的勾不算改過，離開不用問
  Timer? _rest; // 剛按「都打勾」：按鈕收起來、那裡換成某一行，半秒內再按不算（連按兩下）
  int _sequence = 0;

  // 讀不到以前的紀錄、這張單的類別，照樣能入庫，只是要自己選。
  Future<String?> _loadCategory() async {
    if (widget.categoryCode == null) return null;
    final m = widget.membership;
    try {
      final all = await AppScope.of(context).repo.costCategories().timeout(const Duration(seconds: 5));
      return stockCategoryFor(m, all.where((c) => c.code == widget.categoryCode && c.belongsTo(m.storeId, m.storeName)).firstOrNull);
    } on Exception {
      return null;
    }
  }

  Future<StockReceiveHistory> _loadHistory() async {
    try {
      return await AppScope.of(context).repo
          .stockReceiveHistory(widget.membership.storeId, widget.purchaseId)
          .timeout(const Duration(seconds: 5));
    } on Exception {
      return StockReceiveHistory();
    }
  }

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
      _loadHistory(),
      _loadCategory(),
    ]);
    _lines = r[0] as List<StockReceiveLine>;
    _products = r[1] as List<Product>;
    _history = r[2] as StockReceiveHistory;
    _category = r[3] as String?;
    _plans.clear();
    _drafts.clear();
    _choice.clear();
    _confirmed.clear();
    _off.clear();
    _touched = false;
    _suggest(initial: true);
  }

  /// 還沒確認的每一行先帶好；一打開的時候，以前入過的直接打勾
  void _suggest({bool initial = false}) {
    for (final (i, l) in _lines.indexed) {
      final id = l.itemId;
      final confirmed = _confirmed.contains(id);
      if (confirmed && _choice[id]?.skip != true) continue;
      if (l.done) {
        if (!confirmed) {
          _choice[id] = _Choice(productId: l.productId, qty: l.stockQty, skip: l.productId == null);
          if (initial) _confirmed.add(id);
        }
        if (l.productId != null && _product(l.productId) != null) continue;
      }
      final h = i < widget.hints.length && widget.hints[i].$1 == l.name.trim() ? widget.hints[i] : null;
      final plan = _plans[id] = planReceive(l, _products, _history, hintProductId: h?.$2, hintQty: h?.$3, category: _category);
      if (confirmed || l.done) continue;
      if (plan.fill == ReceiveFill.skip || plan.fill == ReceiveFill.fee) {
        _choice[id] = const _Choice(skip: true);
      } else if (plan.productId != null) {
        _choice[id] = _Choice(productId: plan.productId, qty: plan.qty);
      } else {
        _choice.remove(id);
      }
      if (initial && plan.fill == ReceiveFill.known) _confirmed.add(id);
    }
  }

  Product? _product(String? id) => _products.where((p) => p.id == id).firstOrNull;

  bool _ready(String itemId) {
    final c = _choice[itemId];
    return c != null && c.complete && (c.skip || _product(c.productId) != null);
  }

  /// 暫存新品，讓同張單的其他行也能套用。整張單儲存前不建立品項。
  void _discardUnusedDrafts() {
    final used = {for (final id in _confirmed) _choice[id]?.productId};
    final unused = _drafts.keys.where((id) => !used.contains(id)).toSet();
    if (unused.isEmpty) return;
    _products = _products.where((p) => !unused.contains(p.id)).toList();
    _drafts.removeWhere((id, _) => unused.contains(id));
    _suggest();
  }

  @override
  void dispose() {
    _rest?.cancel();
    super.dispose();
  }

  bool get _wait => _saving || (_rest?.isActive ?? false);

  Future<void> _edit(StockReceiveLine l) async {
    if (_wait) return;
    final initial = _choice[l.itemId];
    final current = _product(initial?.productId);
    final plan = _plans[l.itemId];
    final planned = current == null ? _product(plan?.productId) : null; // 選了不入庫存又改回來：先帶的那一項還在
    final options = [if (planned != null) planned, ...?plan?.candidates];
    final editDraft = _confirmed.contains(l.itemId) && _drafts.containsKey(initial?.productId) &&
        !_confirmed.any((id) => id != l.itemId && _choice[id]?.productId == initial?.productId);
    final draftToEdit = editDraft ? current : null;
    final r = await showModalBottomSheet<(_Choice, Product?)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.card,
      builder: (_) => _ReceiveLineSheet(
        membership: widget.membership,
        line: l,
        products: editDraft ? _products.where((x) => x.id != draftToEdit?.id).toList() : _products,
        candidates: options,
        preset: newStockProduct(l, _category),
        draft: draftToEdit,
        initial: initial,
        remembered: current != null && _history.matches(l).contains(current.id),
      ),
    );
    if (r == null || !mounted) return;
    setState(() {
      final draft = r.$2;
      if (draft != null) {
        _addNew(l, draft, r.$1.qty!);
      } else {
        _choice[l.itemId] = r.$1;
        _check(l);
      }
      _discardUnusedDrafts();
      if (draft != null) _suggest();
    });
  }

  void _check(StockReceiveLine l) {
    _confirmed.add(l.itemId);
    _off.remove(l.itemId);
    _touched = true;
  }

  void _addNew(StockReceiveLine l, Product draft, double qty) {
    final id = 'new:${_sequence++}';
    final made = Product(id, draft.name, draft.category, draft.unit);
    _drafts[id] = made;
    _products = [..._products, made];
    _choice[l.itemId] = _Choice(productId: id, qty: qty);
    _check(l);
  }

  /// 帶好、還沒打勾的：以前選過的、認得出來的、新品。數量突然變多的、自己拿掉勾的不算
  bool _canCheck(StockReceiveLine l) {
    final plan = _plans[l.itemId];
    return plan != null && !plan.look && !_confirmed.contains(l.itemId) && !_off.contains(l.itemId) &&
        (_ready(l.itemId) || plan.fill == ReceiveFill.fresh);
  }

  void _checkAll() {
    _rest = Timer(const Duration(milliseconds: 500), () {});
    setState(() {
      for (final l in _lines.where(_canCheck).toList()) {
        final draft = _ready(l.itemId) ? null : _plans[l.itemId]!.draft!;
        if (draft == null) {
          _check(l);
          continue;
        }
        // 同一張單兩行同一個新品：用同一個。單位不同的留給人換算
        final twin = _drafts.values.where((d) => normalizedStockName(d.name) == normalizedStockName(draft.name)).firstOrNull;
        if (twin == null) {
          _addNew(l, draft, _plans[l.itemId]!.qty!);
        } else if (twin.unit == draft.unit) {
          _choice[l.itemId] = _Choice(productId: twin.id, qty: _plans[l.itemId]!.qty);
          _check(l);
        }
      }
      _suggest();
    });
  }

  void _toggle(StockReceiveLine l) {
    if (_wait) return;
    if (_confirmed.contains(l.itemId)) {
      setState(() {
        _confirmed.remove(l.itemId);
        _off.add(l.itemId);
        _touched = true;
        _discardUnusedDrafts();
      });
    } else if (_ready(l.itemId)) {
      setState(() => _check(l));
    } else if (_plans[l.itemId] case ReceivePlan(fill: ReceiveFill.fresh, :final draft?, :final qty?)) {
      setState(() {
        _addNew(l, draft, qty);
        _suggest(); // 同一張單的其他行也能用這個新品
      });
    } else {
      _edit(l);
    }
  }

  /// 同畫面重試時沿用剛剛成功建立的 id，不再建立第二個品項。
  Future<void> _createProducts() async {
    if (_drafts.isEmpty) return;
    final repo = AppScope.of(context).repo;
    final storeId = widget.membership.storeId;
    final active = await repo.products(storeId);
    if (!mounted) return;
    final names = {for (final p in active) normalizedStockName(p.name)};
    // 另一位店員也可能剛建好。碰到同名先讓店員確認，不默默改加到不同品項。
    for (final draft in _drafts.values.toList()) {
      final key = normalizedStockName(draft.name);
      if (names.contains(key)) {
        setState(() {
          _products = [...active, ..._drafts.values];
          _confirmed.removeWhere((line) => _choice[line]?.productId == draft.id);
          _discardUnusedDrafts();
        });
        throw Exception('message: 已有相同品名，請重新確認庫存品項,');
      }
    }
    for (final draft in _drafts.values.toList()) {
      final String id;
      try {
        id = await repo.saveProduct(storeId, Product('', draft.name, draft.category, draft.unit));
      } catch (_) {
        // 其他品項可能已建立；下次開啟這一行時不能再使用先前的暫存 id。
        _suggest();
        rethrow;
      }
      if (!mounted) return;
      _drafts.remove(draft.id);
      _products = [for (final p in _products) p.id == draft.id ? Product(id, draft.name, draft.category, draft.unit) : p];
      _choice.updateAll((_, c) => c.productId == draft.id ? _Choice(productId: id, qty: c.qty) : c);
    }
    _suggest();
  }

  /// 這次要送的：確認過、而且跟之前存的不一樣（或還沒存過）
  List<StockReceiveDecision> _toSend() => [
        for (final l in _lines)
          if (_confirmed.contains(l.itemId) && _ready(l.itemId))
            if (!l.done ||
                (_choice[l.itemId]!.skip ? null : _choice[l.itemId]!.productId) != l.productId ||
                (_choice[l.itemId]!.skip ? null : _choice[l.itemId]!.qty) != l.stockQty)
              StockReceiveDecision(
                l.itemId,
                _choice[l.itemId]!.skip ? null : _choice[l.itemId]!.productId,
                _choice[l.itemId]!.skip ? null : _choice[l.itemId]!.qty,
              ),
      ];

  Future<void> _save() async {
    if (_saving) return;
    if (_toSend().isEmpty) {
      Navigator.pop(context, false);
      return;
    }
    setState(() => _saving = true);
    final app = AppScope.of(context);
    try {
      await _createProducts();
      if (!mounted) return;
      final send = _toSend();
      await app.repo.receiveStock(widget.purchaseId, send);
      app.stockRevision.value++;
      if (!mounted) return;
      final changes = send.where((d) => d.productId != null).toList();
      final removed = changes.where((d) => d.qty! < 0).toList();
      final added = changes.length - removed.length;
      final single = removed.length == 1 ? removed.single : null;
      final unit = _product(single?.productId)?.unit;
      final modified = _lines.any((line) => line.done && send.any((d) => d.itemId == line.itemId));
      final left = _lines.length - _confirmed.length;
      showMessage(
          context,
          [
            if (modified) '已更新庫存紀錄' else ...[
              if (added > 0) '已加進庫存 $added 行',
              if (single != null && unit != null) '已扣除 ${fmtReceiveQty(single.qty!.abs())} $unit'
              else if (removed.isNotEmpty) '已從庫存扣除 ${removed.length} 行',
              if (changes.isEmpty) '已存好',
            ],
            if (left > 0) '還有 $left 行在「${_lines.every((line) => line.qty < 0) ? '退貨待扣庫存' : '待入庫'}」',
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
  Widget build(BuildContext context) => UnsavedGuard(
        busy: _saving,
        dirty: () => _touched && _toSend().isNotEmpty,
        child: _screen(context),
      );

  Widget _screen(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: FutureBuilder<void>(
            future: _future,
            builder: (_, snap) => Text(snap.connectionState != ConnectionState.done || _lines.isEmpty
                ? '確認庫存'
                : _lines.every((l) => l.qty < 0) ? '退貨扣庫存'
                : _lines.any((l) => l.qty < 0) ? '確認庫存異動' : '加進庫存'),
          ),
          actions: [
            if (widget.afterSave)
              TextButton(onPressed: _saving ? null : () => Navigator.maybePop(context), child: const Text('稍後')),
          ],
        ),
        body: FutureBuilder<void>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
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
            final known = _lines.where((l) => _plans[l.itemId]?.fill == ReceiveFill.known && _confirmed.contains(l.itemId)).length;
            return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
              if ((widget.title ?? '').isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 4),
                  child: Text(widget.title!, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ),
              InfoLine(
                icon: Icons.inventory_2_outlined,
                text: returning
                    ? '打勾的才會從庫存扣掉'
                    : known > 0 ? '以前入過的 $known 項已經打勾' : '打勾的才會加進庫存',
                detail: returning
                    ? '單位不同時請先換算。不用扣除的品項選「不扣庫存」。'
                    : '跟同一家廠商買過、入過庫存的會先帶好、打勾；新品先放這張單的類別，點那一行可以改。\n'
                        '單位不同時請先換算。運費等費用選「不入庫存」，下次會記得。沒打勾的可以之後再處理。',
              ),
              const SizedBox(height: 8),
              for (final l in _lines) ...[_lineCard(l), const SizedBox(height: 8)],
            ]);
          },
        ),
        bottomNavigationBar: FutureBuilder<void>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done || snap.hasError || _lines.isEmpty) {
              return const SizedBox.shrink();
            }
            final n = _confirmed.length;
            final more = _lines.where(_canCheck).length;
            final returning = _lines.every((l) => l.qty < 0);
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (more > 1) ...[
                    OutlinedButton.icon(
                      key: const Key('stock-receive-check-all'),
                      onPressed: _saving ? null : _checkAll,
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      icon: const Icon(Icons.done_all, size: 20),
                      label: Text('帶好的 $more 項都打勾'),
                    ),
                    const SizedBox(height: 8),
                  ],
                  FilledButton(
                    key: const Key('stock-receive-save'),
                    onPressed: _saving || n == 0 ? null : _save,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    child: Text(n == 0 ? '打勾後就能存' : '${returning ? '從庫存扣掉' : '加進庫存'}・已確認 $n／${_lines.length} 行'),
                  ),
                ]),
              ),
            );
          },
        ),
      );

  /// 這一行現在的決定，或還缺什麼
  (String, Color?) _what(StockReceiveLine l) {
    final c = _choice[l.itemId];
    final p = _product(c?.productId);
    final plan = _plans[l.itemId];
    final ok = _confirmed.contains(l.itemId);
    final returning = l.qty < 0;
    String amount(double q, String unit) => '${fmtReceiveQty(q)}\u00a0$unit'; // 數字和單位不拆成兩行
    String added(Product p, double qty) => '新品・加到「${p.category}」 ${amount(qty, p.unit)}'
        '${p.name == l.name.trim() ? '' : '\n品名用「${p.name}」'}';

    if (c?.skip == true) {
      final why = switch (plan?.fill) { ReceiveFill.skip => '・以前也是', ReceiveFill.fee => '・費用不算庫存', _ => '' };
      return ('${returning ? '不扣庫存' : '不入庫存'}$why', AppColors.muted);
    }
    if (p != null) {
      final q = c!.qty;
      if (q == null) {
        return (returning ? '從「${p.name}」扣除幾${p.unit}？' : '加進「${p.name}」・要換算成幾${p.unit}', AppColors.warn);
      }
      if (_drafts.containsKey(p.id) && q > 0) return (added(p, q), ok ? AppColors.good : null);
      final planned = c.productId == plan?.productId && q == plan?.qty;
      final note = [
        if (planned && plan?.rate != null) '\n照以前 1 ${plainUnit(l.unit ?? '').isEmpty ? '個' : plainUnit(l.unit!)}算 ${amount(plan!.rate!, p.unit)}',
        if (planned && plan?.usual != null) '\n以前 1 ${plainUnit(l.unit!)}入 ${amount(plan!.usual!, p.unit)}',
        if (planned && plan?.most != null) '\n以前一次最多 ${amount(plan!.most!, p.unit)}',
      ].join();
      return (
        '${q < 0 ? '從' : '加進'}「${p.name}」${q < 0 ? '扣掉' : ''} ${amount(q.abs(), p.unit)}$note',
        ok ? AppColors.good : planned && plan!.look ? AppColors.warn : null,
      );
    }
    if (c?.productId != null) return ('品項已經停用，請重新選', AppColors.warn);
    if (plan?.draft case final draft?) return (added(draft, plan!.qty!), null);
    return (
      (plan?.candidates ?? const []).isNotEmpty
          ? '有相似品項，請確認'
          : returning
              ? '請選擇扣除品項'
              : unreadableItem(l.name)
                  ? '品名看不清楚，點開打品名'
                  : _history.matches(l).isNotEmpty
                      ? '以前入的品項停用了，請重新選'
                      : guessedItem(l.name)
                      ? '品名不確定，點開看一下'
                      : _category == null
                          ? '選擇類別，新增品項'
                          : plainUnit(l.unit ?? '').isEmpty
                              ? '新品・沒寫單位，點開填好'
                              : '新品・整${plainUnit(l.unit!)}的，點開確認單位',
      AppColors.warn,
    );
  }

  Widget _lineCard(StockReceiveLine l) {
    final ok = _confirmed.contains(l.itemId);
    final (what, color) = _what(l);
    final unit = (l.unit ?? '').trim();
    return Material(
      color: Colors.transparent,
      child: Semantics(
        button: true,
        // 讀螢幕軟體：整行念「品名，單據幾個，決定」；打勾那顆另外是一個核取方塊
        label: '${l.name}，單據${l.qty < 0 ? '退' : ''} ${fmtReceiveQty(l.qty.abs())}${unit.isEmpty ? '' : ' $unit'}，${what.replaceAll('\n', '，')}',
        child: InkWell(
          key: Key('stock-receive-line-${l.itemId}'),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          onTap: () => _edit(l),
          child: Container(
            padding: const EdgeInsets.fromLTRB(4, 6, 12, 6),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: ok ? AppColors.good.withValues(alpha: 0.5) : AppColors.line),
            ),
            child: Row(children: [
              Semantics(
                checked: ok,
                label: '確認：${l.name}',
                excludeSemantics: true,
                // 蓋掉了按鈕本身的語意，點的動作要自己給（不然讀螢幕軟體點了會變成點整行）
                onTap: () => _toggle(l),
                child: IconButton(
                  key: Key('stock-receive-check-${l.itemId}'),
                  onPressed: () => _toggle(l),
                  iconSize: 28,
                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                  icon: Icon(ok ? Icons.check_circle : Icons.radio_button_unchecked,
                      color: ok ? AppColors.good : AppColors.muted),
                ),
              ),
              Expanded(
                child: ExcludeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text(l.name, style: const TextStyle(fontWeight: FontWeight.w600))),
                        Text('${l.qty < 0 ? '退 ' : ''}${fmtReceiveQty(l.qty.abs())}${unit.isEmpty ? '' : ' $unit'}',
                            style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontFeatures: tabular)),
                      ]),
                      const SizedBox(height: 3),
                      Text(what, style: TextStyle(fontSize: AppType.small, color: color)),
                    ]),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, color: AppColors.muted, size: 20),
            ]),
          ),
        ),
      ),
    );
  }
}

/// 同名或曾配過的品項直接帶入，相似的先選，找不到的直接選類別。
class _ReceiveLineSheet extends StatefulWidget {
  const _ReceiveLineSheet({
    required this.membership,
    required this.line,
    required this.products,
    required this.candidates,
    required this.preset,
    required this.remembered,
    this.draft,
    this.initial,
  });
  final Membership membership;
  final StockReceiveLine line;
  final List<Product> products;
  final List<Product> candidates;

  /// 要新增的話先填好的品名、類別、單位
  final Product preset;
  final bool remembered;
  final Product? draft;
  final _Choice? initial;

  @override
  State<_ReceiveLineSheet> createState() => _ReceiveLineSheetState();
}

class _ReceiveLineSheetState extends State<_ReceiveLineSheet> {
  late bool _skip = widget.initial?.skip ?? false;
  late Product? _selected = widget.products.where((p) => p.id == widget.initial?.productId).firstOrNull;
  late bool _new = widget.draft != null || (_selected == null && widget.candidates.isEmpty && !_returning);
  late final Product _fill = widget.draft ?? widget.preset;
  late final _name = TextEditingController(text: _fill.name);
  late final _unit = TextEditingController(text: _fill.unit);
  late final _qty = TextEditingController(text: widget.initial?.qty != null
      ? fmtReceiveQty(widget.initial!.qty!.abs()) : _new ? _originalQty : '');
  final _search = TextEditingController();
  bool _searching = false;
  // 品名看不清楚、AI 也沒把握是哪一樣（疑似 Ten）：品名直接打開來改，標題照單據寫的
  late bool _rename = _fill.name.isEmpty || (widget.draft == null && guessedItem(widget.line.name));
  late String? _category = _fill.category.isEmpty ? null : _fill.category;
  String? _error;

  bool get _returning => widget.line.qty < 0;
  String get _originalQty => fmtReceiveQty(widget.line.qty.abs());
  String get _sourceUnit => plainUnit(widget.line.unit ?? '');
  String get _targetUnit => _new ? _unit.text.trim() : _selected?.unit.trim() ?? '';
  bool get _convert => _sourceUnit.isNotEmpty && _sourceUnit != plainUnit(_targetUnit);
  late final _available = productsFitting(widget.line, widget.products);

  void _pick(Product? product) {
    setState(() {
      final previous = _targetUnit;
      final changed = _selected?.id != product?.id;
      _selected = product;
      _new = product == null;
      _searching = false;
      _search.clear();
      _error = null;
      if (previous != _targetUnit || _qty.text.trim().isEmpty || (changed && _convert)) {
        _qty.text = _convert ? '' : _originalQty;
      }
    });
  }

  void _submit() {
    if (_skip) {
      Navigator.pop(context, (const _Choice(skip: true), null));
      return;
    }
    void error(String message) => setState(() => _error = message);
    Product? draft;
    if (_new) {
      final name = _name.text.trim();
      final key = normalizedStockName(name);
      if (key.isEmpty) return error('請填寫品名');
      if (widget.products.any((p) => normalizedStockName(p.name) == key)) {
        return error('已有相同品名，請選擇現有品項');
      }
      if (_category == null) return error('請選擇類別');
      if (_targetUnit.isEmpty) return error('請填寫庫存單位');
      draft = Product('', name, _category!, _targetUnit);
      if (!stockFitsLine(widget.line, draft)) return error('規格與單據不同，請確認品名與單位');
    } else if (_selected == null) {
      return error(_returning ? '請選擇要扣除的品項' : '請選擇現有品項，或新增品項');
    }
    final v = parseReceiveQty(_qty.text);
    if (v == null || v == 0) return error(_returning ? '請輸入扣除數量' : '請輸入入庫數量');
    Navigator.pop(context, (_Choice(productId: _selected?.id, qty: _returning ? -v : v), draft));
  }

  @override
  void dispose() {
    _name.dispose();
    _unit.dispose();
    _qty.dispose();
    _search.dispose();
    super.dispose();
  }

  Widget _option(Product p) => _ProductOption(product: p, selected: !_new && p.id == _selected?.id, onTap: () => _pick(p));

  List<Widget> _findProducts() {
    final query = normalizedStockName(_search.text);
    final choices = _available.where((p) => query.isEmpty || normalizedStockName(p.name).contains(query)).toList();
    return [
      TextField(
        key: const Key('stock-receive-search'),
        controller: _search,
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          hintText: '搜尋庫存品項',
          suffixIcon: IconButton(
            tooltip: '關閉搜尋', icon: const Icon(Icons.close),
            onPressed: () => setState(() {
              _searching = false;
              _search.clear();
            }),
          ),
        ),
        onChanged: (_) => setState(() {}),
      ),
      if (choices.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('沒有符合的品項')),
      if (choices.isNotEmpty)
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240),
          child: ListView.builder(
            shrinkWrap: true,
            primary: false,
            itemCount: choices.length,
            itemBuilder: (_, i) => _option(choices[i]),
          ),
        ),
    ];
  }

  List<Widget> _newFields() => [
    Row(children: [
      const Expanded(child: Text('新品類別', style: TextStyle(fontWeight: FontWeight.w600))),
      TextButton.icon(
        onPressed: () => setState(() => _rename = !_rename),
        icon: const Icon(Icons.edit_outlined, size: 17),
        label: Text(_rename ? '完成' : '修改品名'),
      ),
    ]),
    if (_rename) ...[
      TextField(controller: _name, decoration: const InputDecoration(labelText: '庫存品名')),
      const SizedBox(height: 8),
    ],
    Wrap(spacing: 8, runSpacing: 6, children: [
      for (final category in stockCategoriesOf(widget.membership))
        SelectChip(
          label: Text(category),
          selected: _category == category,
          onSelected: (_) => setState(() {
            _category = category;
            _error = null;
          }),
        ),
    ]),
  ];

  void _unitChanged() => setState(() {
        _error = null;
        if (_sourceUnit.isNotEmpty) _qty.text = _convert ? '' : _originalQty;
      });

  Widget _quantity() {
    final quantity = NumberField(
      key: const Key('stock-receive-qty'),
      controller: _qty,
      decimals: true,
      grouping: false,
      negative: _returning ? '退貨會自動從庫存扣掉，這裡打正數' : '不能打負號',
      decoration: InputDecoration(
        labelText: _returning ? '扣除數量' : '入庫數量',
        suffixText: _new ? null : _targetUnit,
      ),
      onSubmitted: (_) => _submit(),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (_new)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 3, child: quantity),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: TextField(
            key: const Key('stock-receive-unit'),
            controller: _unit,
            decoration: const InputDecoration(labelText: '單位'),
            onChanged: (_) => _unitChanged(),
          )),
        ])
      else quantity,
      // 單據沒寫單位、整箱進的：按一下選庫存用什麼單位算
      if (_new && (_sourceUnit.isEmpty || isBulkUnit(_sourceUnit)))
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Wrap(spacing: 8, runSpacing: 6, children: [
            for (final u in stockUnitsOf(widget.membership))
              SelectChip(
                key: Key('stock-receive-unit-$u'),
                label: Text(u),
                selected: _targetUnit == u,
                onSelected: (_) {
                  _unit.text = u;
                  _unitChanged();
                },
              ),
          ]),
        ),
      if (_convert && _targetUnit.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('單據寫「$_sourceUnit」，庫存用「$_targetUnit」算，請換算成幾$_targetUnit',
              style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.line;
    final selected = _selected;
    final candidates = widget.candidates;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: SafeArea(
          top: false,
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
            Text(_new && !_skip && !_rename && _name.text.trim().isNotEmpty ? _name.text.trim() : l.name,
                style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('單據：${_returning ? '退貨 ' : ''}$_originalQty${_sourceUnit.isEmpty ? '' : ' $_sourceUnit'}',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 12),
            Wrap(spacing: 8, children: [
              for (final skip in [false, true])
                SelectChip(
                  label: Text(_returning ? (skip ? '不扣庫存' : '從庫存扣掉') : (skip ? '不入庫存' : '加進庫存')),
                  selected: _skip == skip,
                  onSelected: (_) => setState(() {
                    _skip = skip;
                    _searching = false;
                    _error = null;
                  }),
                ),
            ]),
            if (!_skip) ...[
              const SizedBox(height: 12),
              if (_searching)
                ..._findProducts()
              else if (_new)
                ..._newFields()
              else if (selected != null) ...[
                if (widget.remembered && selected.id == widget.initial?.productId)
                  Text('上次這家廠商的對應品項', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                _option(selected),
              ] else if (candidates.isNotEmpty) ...[
                const Text('可能是同一品項', style: TextStyle(fontWeight: FontWeight.w600)),
                for (final x in candidates.take(3)) _option(x),
              ] else if (_available.isEmpty)
                const Text('沒有符合的品項'),
              if (!_searching && (_new || selected != null)) ...[
                const SizedBox(height: 16),
                _quantity(),
              ],
              Wrap(spacing: 8, children: [
                if (!_searching && _available.isNotEmpty)
                  TextButton.icon(
                    key: const Key('stock-receive-find'),
                    onPressed: () => setState(() {
                      _searching = true;
                      _error = null;
                    }),
                    icon: const Icon(Icons.search, size: 18),
                    label: Text(_new ? '選擇現有品項' : '搜尋其他品項'),
                  ),
                if (!_new)
                  TextButton.icon(
                    key: const Key('stock-receive-new-product'),
                    onPressed: () => _pick(null),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('新增品項'),
                  ),
              ]),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: AppColors.bad, fontSize: AppType.small)),
            ],
            if (!_searching) ...[
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('stock-receive-line-ok'),
                onPressed: !_skip && !_new && selected == null ? null : _submit,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                child: const Text('確認這一行'),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class _ProductOption extends StatelessWidget {
  const _ProductOption({required this.product, required this.selected, required this.onTap});
  final Product product;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        button: true,
        label: '${product.name}，${product.category}，以${product.unit}計',
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(children: [
              Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: selected ? AppColors.primary : AppColors.muted, size: 22),
              const SizedBox(width: 12),
              Expanded(child: Text(product.name)),
              const SizedBox(width: 8),
              ConstrainedBox(constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.32),
                child: Text('${product.category}・${product.unit}',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
            ]),
          ),
        ),
      );
}
