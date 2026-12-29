import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/stock_count_text.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/stock_math.dart';
import 'product_import_screen.dart';
import 'stock_order_screen.dart';
import 'stock_receive_screen.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/scroll_hides_fab.dart';
import '../widgets/read_only.dart';
import '../widgets/unsaved_guard.dart';

/// 盤點（老闆 2026-10-16 重新設計）：
/// - 目的：只看庫存、低於安全量就提醒（不算成本）
/// - 品項由老闆／店長／正職在 App 新增（名稱、類別、單位、安全量）
/// - 酒類開過的：整瓶＋剩幾成（0.1 為單位）
/// - 誰盤都直接算數：盤完直接更新庫存，不用核准
/// 老闆 2026-11-13（進貨與庫存改善第一版）：
/// - 這裡的數字是「最後盤點量」：不加之後的進貨、不扣銷售，盤了才會更新；每一項標出幾天前盤的、誰盤的
/// - 重點品項（老闆、店長設定每天／每週盤）：該盤的列在最上面
/// - 盤點可以直接打數字、只盤一項、盤到一半離開會留著；送出一次存完（0104）
const stockCategories = barStockCategories;

String fmtQty(double q) => fmtReceiveQty(q);

String _qtyHint(Product p) => p.unit == '瓶'
    ? '開過的打小數：3 瓶又剩 4 成＝3.4'
    : '可以輸入兩位小數，例如 0.25 ${p.unit}';
const _qtyError = '請輸入 0 到 9999，最多兩位小數';

String _draftKeyFor(String store, String? user) => 'stock_draft_${store}_${user ?? ''}';

Future<Map<String, dynamic>?> _readDraft(String key) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null) return null;
    final d = jsonDecode(raw) as Map<String, dynamic>;
    final at = DateTime.fromMillisecondsSinceEpoch((d['t'] as num).toInt());
    if (DateTime.now().difference(at) > const Duration(hours: 18)) {
      await prefs.remove(key);
      return null;
    }
    return d['lines'] is Map ? d : null;
  } catch (_) {
    return null;
  }
}

int _catOrder(String c, List<String> base) {
  final i = base.indexOf(c);
  return i < 0 ? base.length : i;
}

List<Product> _sorted(List<Product> list, List<String> base) => [...list]
  ..sort((a, b) {
    final c = _catOrder(a.category, base).compareTo(_catOrder(b.category, base));
    return c != 0 ? c : a.name.compareTo(b.name);
  });

bool _isLow(Product p, double? current) => p.parLevel != null && current != null && current < p.parLevel!;

/// 品項、最後盤點、（公版）盤點之後加進庫存的進貨、待入庫的進貨、盤到一半的有幾項、那一輪只盤哪幾項（null＝全部）
typedef _StockData = (List<Product>, Map<String, LastCount>, Map<String, StockLevel>, List<PendingStockPurchase>, int, Set<String>?);

class StockCountsScreen extends StatefulWidget {
  const StockCountsScreen({super.key, required this.membership, this.saas});
  final Membership membership;

  /// 公版（測試可以指定；預設看建置參數）：庫存＝最後盤點量＋之後加進庫存的進貨、待入庫、叫貨單（0203）
  final bool? saas;
  @override
  State<StockCountsScreen> createState() => _StockCountsScreenState();
}

class _StockCountsScreenState extends State<StockCountsScreen> {
  late Future<_StockData> _future;

  bool get _saas => widget.saas ?? AppConfig.selfSignup;
  bool _started = false;
  String _cat = '全部';

  ValueNotifier<int>? _stockRev;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _future = _load();
    // 新增進貨把品項加進庫存後，分頁不用手動下拉就會更新
    _stockRev = AppScope.of(context).stockRevision..addListener(_onStockChanged);
  }

  void _onStockChanged() {
    if (mounted) _reload();
  }

  @override
  void dispose() {
    _stockRev?.removeListener(_onStockChanged);
    super.dispose();
  }

  Future<_StockData> _load() async {
    final repo = AppScope.of(context).repo;
    final store = widget.membership.storeId;
    final r = await Future.wait<dynamic>([
      repo.products(store),
      repo.stockLastCounts(store),
      _readDraft(_draftKeyFor(store, repo.currentUserId)),
      // 公版（0203）：盤點之後加進庫存的進貨、待入庫（近 30 天）；讀不到不影響盤點
      if (_saas) repo.latestStock(store).catchError((_) => <String, StockLevel>{}),
      if (_saas)
        repo
            .pendingStockPurchases(store, bizToday().subtract(const Duration(days: 30)))
            .catchError((_) => <PendingStockPurchase>[]),
    ]);
    final products = _sorted(r[0] as List<Product>, stockCategoriesOf(widget.membership));
    final draft = r[2] as Map<String, dynamic>?;
    final lines = draft?['lines'] as Map?;
    final scope = {
      for (final p in products)
        if ((draft?['only'] as List?)?.contains(p.id) ?? false) p.id
    };
    return (
      products,
      r[1] as Map<String, LastCount>,
      _saas ? r[3] as Map<String, StockLevel> : const <String, StockLevel>{},
      _saas ? r[4] as List<PendingStockPurchase> : const <PendingStockPurchase>[],
      products.where((p) => lines?[p.id] is num).length,
      scope.isEmpty || scope.length == products.length ? null : scope,
    );
  }

  /// 現在大概剩多少：公版＝最後盤點量＋之後加進庫存的進貨；兩家店＝最後盤點量
  double? _current(Product p, _StockData d) => _saas ? currentStockQty(d.$2[p.id], d.$3[p.id]) : d.$2[p.id]?.qty;

  // 入庫後又全退掉，淨增量為零，仍有可參考的估計數量。
  double? _estimate(Product p, _StockData d) {
    if (!_saas) return null;
    final q = _current(p, d);
    return d.$3[p.id]?.moved == true || q != d.$2[p.id]?.qty ? q : null;
  }

  /// 開始盤點的預填：公版照現在的量（含盤點後加進庫存的進貨；第四份報告 Q10：原本預填上次盤點量，
  /// 按「同上次」會把剛入庫的洗掉）；兩家店進貨不進庫存，照舊是上次盤點量
  Map<String, double> _currentMap(List<Product> ps, _StockData d) => {
        for (final p in ps)
          if (_estimate(p, d) case final q?) p.id: q,
      };

  // 只盤一項送出失敗時記下（送出編號, 數量），同樣數量再送就沿用
  final _quickTried = <String, (String, double)>{};
  // 正在送出的品項：送完之前不能再盤同一項（網路慢時舊的晚到會蓋掉新的；Codex 審查）
  final _quickPending = <String>{};

  /// 只盤這一項：點品項 → 打數量 → 送出（不用進整張盤點）
  Future<void> _quick(Product p, Map<String, LastCount> last, double? estimate) async {
    if (_quickPending.contains(p.id)) {
      showMessage(context, '「${p.name}」還在送出，請稍等');
      return;
    }
    final qty = await showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.card,
      builder: (_) => _QuickCountSheet(product: p, last: last[p.id], estimate: estimate),
    );
    if (qty == null || !mounted) return;
    // 上次送這一項失敗（可能其實已經存好）而且數量一樣：用同一個編號，資料庫認得是重送、不會存兩張（Codex 審查）
    final tried = _quickTried[p.id];
    final rid = tried != null && tried.$2 == qty ? tried.$1 : const Uuid().v4();
    setState(() => _quickPending.add(p.id));
    try {
      final r = await AppScope.of(context).repo.submitStockCount(widget.membership.storeId, {p.id: qty},
          requestId: rid, seenAt: _latestAt(last.values));
      _quickTried.remove(p.id);
      if (!mounted) return;
      showMessage(context, r.overlapped.isEmpty ? '已更新「${p.name}」：${fmtQty(qty)} ${p.unit}' : '已更新；剛剛也有人盤過「${p.name}」，以你這次的為準');
      _reload();
    } catch (e) {
      _quickTried[p.id] = (rid, qty);
      if (!mounted) return;
      showMessage(context, friendlyError(e), error: true);
      _reload(); // 可能其實已經存好了：重讀一次，畫面上的數量才是真的
    } finally {
      if (mounted) setState(() => _quickPending.remove(p.id));
    }
  }

  void _reload() => setState(() {
        _future = _load();
      });

  /// [always]：品項管理回來一律重讀（實測 1210 #16：停用品項後返回，清單、缺貨提醒還留著那一項）
  Future<void> _open(Widget screen, {bool always = false}) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => screen));
    if ((changed == true || always || screen is StockCountScreen) && mounted) _reload();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_StockData>(
        future: _future,
        builder: (context, snap) {
          final data = snap.data;
          final count = data?.$1.where((p) => _cat == '全部' || p.category == _cat).length ?? 0;
          final label = data != null && data.$5 > 0
              ? '繼續盤點 ${data.$5}/${data.$6?.length ?? data.$1.length}'
              : _cat == '全部' ? '開始盤點' : '盤點$_cat $count 項';
          // 往下捲時「開始盤點」收起來，不蓋住右邊的數量（試用報告 2026-12-02）
          return ScrollHidesFab(builder: (_, showFab) => Scaffold(
            floatingActionButton: !showFab || data == null || (count == 0 && data.$5 == 0)
                ? null
                : ReadOnlyGate(label: label, child: FloatingActionButton.extended(
                    onPressed: () => _open(StockCountScreen(membership: widget.membership, saas: _saas, products: data.$1, last: data.$2, current: _currentMap(data.$1, data),
                        only: data.$5 > 0 ? data.$6 : null, // 上次只盤重點那幾項，接著盤還是那幾項
                        initialCategory: count == 0 ? '全部' : _cat)),
                    icon: const Icon(Icons.fact_check_outlined),
                    label: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .55),
                      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  )),
            body: snap.hasError
                ? ErrorView(message: friendlyError(snap.error!), onRetry: _reload)
                : data == null
                    ? const Center(child: CircularProgressIndicator())
                    : RefreshIndicator(onRefresh: () async => _reload(), child: _body(data)),
          ));
        },
      );

  Widget _body(_StockData data) {
    final (products, last, _, pending, _, _) = data;
    // 品項管理：老闆、店長、正職（0051，老闆 2026-10-16）＋兼職（0067，老闆 2026-10-26）
    final isMgr = widget.membership.isManager || widget.membership.role == Role.staff || widget.membership.isPartTime;
    final low = products.where((p) => _isLow(p, _current(p, data))).toList();
    final key = products.where((p) => p.countCycle != null).toList();
    final due = key.where((p) => isCountDue(p, last[p.id])).toList();
    final base = stockCategoriesOf(widget.membership);
    final cats = ['全部', ...base, ...{for (final p in products) p.category}.where((c) => !base.contains(c))];
    final shown = products.where((p) => _cat == '全部' || p.category == _cat).toList();
    final arrivals = pending.where((p) => p.amount >= 0).toList();
    final returns = pending.where((p) => p.amount < 0).toList();
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
      Row(children: [
        Expanded(
            child: Text(_saas ? '估計庫存' : '最後盤點量',
                style: TextStyle(fontSize: AppType.small, color: AppColors.muted, letterSpacing: 2))),
        if (isMgr)
          TextButton.icon(
            onPressed: () => _open(ProductsScreen(membership: widget.membership), always: true),
            icon: const Icon(Icons.tune, size: 18),
            label: const Text('品項管理'),
          ),
        TextButton.icon(
          onPressed: () => _open(StockHistoryScreen(membership: widget.membership)),
          icon: const Icon(Icons.history, size: 18),
          label: const Text('盤點紀錄'),
        ),
      ]),
      // 待入庫（公版，0203）：進貨存好時還沒確認要不要加進庫存的品項。還沒有任何庫存品項也要列：
      // 第一張進貨按了「稍後」，要從這裡回去，用單據上的品項新增（Codex P2）
      if (arrivals.isNotEmpty) ...[_pendingCard(arrivals), const SizedBox(height: 12)],
      if (returns.isNotEmpty) ...[_pendingCard(returns, returning: true), const SizedBox(height: 12)],
      if (products.isEmpty)
        SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('還沒有盤點品項', style: TextStyle(fontWeight: FontWeight.w600)),
            if (_saas && isMgr && arrivals.isEmpty) ...[
              const SizedBox(height: 12),
              Wrap(spacing: 10, runSpacing: 8, children: [
                ReadOnlyGate(
                  label: '新增品項',
                  child: FilledButton.icon(
                    onPressed: () => _open(ProductFormScreen(membership: widget.membership, categories: base)),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('新增品項'),
                  ),
                ),
                if (widget.membership.isManager)
                  ReadOnlyGate(
                    label: '匯入 Excel',
                    child: OutlinedButton.icon(
                      onPressed: () => _open(ProductImportScreen(membership: widget.membership)),
                      icon: const Icon(Icons.file_upload_outlined, size: 18),
                      label: const Text('匯入 Excel'),
                    ),
                  ),
              ]),
            ] else ...[
              const SizedBox(height: 6),
              Text(
                  !isMgr
                      ? '請店內同事先到「品項管理」新增品項。'
                      : arrivals.isNotEmpty ? '從上方待入庫的進貨單新增品項。' : '請到「品項管理」新增品項。',
                  style: TextStyle(color: AppColors.muted, height: 1.5)),
            ],
          ]),
        )
      else ...[
        if (_saas)
          const InfoLine(
            icon: Icons.inventory_2_outlined,
            text: '上次盤點加上已入庫的進貨，未扣售出數量',
            detail: '盤點後會校正估計庫存。可單獨盤點，老闆、店長可設定每天或每週盤點的重點品項。',
          )
        else
          const InfoLine(
            icon: Icons.inventory_2_outlined,
            text: '僅顯示上次盤點量，未計入後續進貨或銷售',
            detail: '可單獨盤點，老闆、店長可設定每天或每週盤點的重點品項。',
          ),
        const SizedBox(height: 8),
        // 重點品項：該盤的排最上面（老闆 2026-11-13：正職盤、店長追蹤）
        if (key.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            decoration: BoxDecoration(
              color: (due.isEmpty ? AppColors.good : AppColors.primary).withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: (due.isEmpty ? AppColors.good : AppColors.primary).withValues(alpha: 0.4)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Icon(due.isEmpty ? Icons.task_alt : Icons.flag_outlined,
                    color: due.isEmpty ? AppColors.good : AppColors.primary, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(due.isEmpty ? '重點品項都盤了' : '重點品項・${due.length} 項該盤了',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                Text(_saas ? '已盤 ${key.length - due.length}／${key.length}' : '${key.length - due.length} / ${key.length}',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontFeatures: tabular)),
              ]),
              if (due.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (final p in due)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(children: [
                      Expanded(child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      Text('${cycleLabel(p.countCycle)}・${countAge(last[p.id])}',
                          style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                    ]),
                  ),
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  onPressed: () => _open(StockCountScreen(membership: widget.membership, saas: _saas, products: products, only: {for (final p in due) p.id}, last: last, current: _currentMap(products, data))),
                  icon: const Icon(Icons.fact_check_outlined, size: 18),
                  label: Text('盤這 ${due.length} 項'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                ),
              ],
            ]),
          ),
          const SizedBox(height: 12),
        ],
        // 低於安全量仍可能有庫存，零才是已用完。
        if (low.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.bad.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: AppColors.bad.withValues(alpha: 0.4)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.warning_amber_rounded, color: AppColors.bad, size: 20),
                const SizedBox(width: 8),
                Text('低於安全量・${low.length} 項', style: TextStyle(color: AppColors.bad, fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 8),
              for (final p in low)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  // 品名完整放一行，後面放不下就換到下一行（第四份報告 Q28：320 寬把品名擠成「Campa／ri」）
                  child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.end, children: [
                    Text(p.name),
                    Text.rich(TextSpan(children: [
                      TextSpan(
                          text: _current(p, data) == 0 ? '已用完'
                              : _current(p, data)! < 0 ? '數量為負，請盤點'
                              : '剩 ${fmtReceiveQty(_current(p, data)!)} ${p.unit}',
                          style: TextStyle(color: AppColors.bad, fontWeight: FontWeight.w600, fontFeatures: tabular)),
                      TextSpan(
                          text: '（安全量 ${fmtQty(p.parLevel!)}・${countAge(last[p.id], who: false)}）',
                          style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                    ])),
                  ]),
                ),
              // 叫貨單（公版，0203）：補到安全量、照最近一次進貨分廠商、複製文字傳給廠商
              if (_saas) ...[
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  key: const Key('stock-order-open'),
                  onPressed: () => _open(StockOrderScreen(
                    membership: widget.membership,
                    products: products,
                    current: {
                      for (final p in products)
                        if (_current(p, data) case final double c) p.id: c,
                    },
                  )),
                  icon: const Icon(Icons.local_shipping_outlined, size: 18),
                  label: const Text('產生叫貨單'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                ),
              ],
            ]),
          ),
          const SizedBox(height: 12),
        ],
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final c in cats)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: SelectChip(label: Text(c), selected: _cat == c, onSelected: (_) => setState(() => _cat = c)),
              ),
          ]),
        ),
        const SizedBox(height: 10),
        for (final p in shown) ...[_stockRow(p, data), const SizedBox(height: 8)],
      ],
    ]);
  }

  /// 待入庫（公版，0203）：哪幾筆進貨還有品項沒確認要不要加進庫存；點了一行一行確認
  Widget _pendingCard(List<PendingStockPurchase> pending, {bool returning = false}) {
    final n = pending.fold<int>(0, (t, x) => t + x.items);
    final action = returning ? '退貨待扣庫存' : '待入庫';
    return Container(
      key: Key(returning ? 'stock-return-card' : 'stock-pending-card'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.4)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(returning ? Icons.undo : Icons.move_to_inbox_outlined, color: AppColors.primary, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(returning ? '$action・${pending.length} 筆、$n 項' : '待入庫・${pending.length} 筆進貨、$n 項',
              style: const TextStyle(fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 4),
        for (final x in pending.take(6))
          Semantics(
            button: true,
            label: '${DateFormat('M/d').format(x.date)} ${(x.vendor ?? '').trim().isEmpty ? '沒寫廠商' : x.vendor!.trim()}，${x.items} 項$action',
            excludeSemantics: true,
            child: InkWell(
              key: Key('stock-pending-${x.id}'),
              borderRadius: BorderRadius.circular(AppRadius.md),
              onTap: () => _open(StockReceiveScreen(
                membership: widget.membership,
                purchaseId: x.id,
                categoryCode: x.categoryCode,
                title: '${(x.vendor ?? '').trim().isEmpty ? '沒寫廠商' : x.vendor!.trim()}・${DateFormat('M/d').format(x.date)}',
              )),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(children: [
                  SizedBox(
                    width: 52,
                    child: Text(DateFormat('M/d').format(x.date),
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontFeatures: tabular)),
                  ),
                  Expanded(
                    child: Text((x.vendor ?? '').trim().isEmpty ? '沒寫廠商' : x.vendor!.trim(),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  Text('${x.items} 項', style: TextStyle(color: AppColors.primary, fontSize: AppType.small)),
                  const SizedBox(width: 2),
                  Icon(Icons.chevron_right, color: AppColors.muted, size: 20),
                ]),
              ),
            ),
          ),
        if (pending.length > 6)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('還有 ${pending.length - 6} 筆，先處理上面的',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
      ]),
    );
  }

  Widget _stockRow(Product p, _StockData data) {
    final last = data.$2;
    final s = last[p.id];
    final cur = _current(p, data);
    final inflow = _saas ? (data.$3[p.id]?.purchased ?? 0) : 0.0;
    final low = _isLow(p, cur);
    final due = isCountDue(p, s);
    final stale = isStaleCount(s);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: () => _quick(p, last, _estimate(p, data)),
        child: SectionCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text.rich(
                  TextSpan(children: [
                    TextSpan(text: '${p.category}・'),
                    TextSpan(
                        text: countAge(s),
                        style: TextStyle(color: due ? AppColors.primary : (stale ? AppColors.warn : null))),
                    // 公版：盤點之後加進庫存的進貨（0203）
                    if (inflow != 0) TextSpan(text: '・${inflow > 0 ? '＋' : '−'}入庫 ${fmtReceiveQty(inflow.abs())}'),
                    if (p.countCycle != null) TextSpan(text: '・${cycleLabel(p.countCycle)}'),
                    if (p.parLevel != null) TextSpan(text: '・安全量 ${fmtQty(p.parLevel!)}'),
                  ]),
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small),
                ),
              ]),
            ),
            if (_quickPending.contains(p.id))
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            // 沒盤過（公版：也沒加進庫存過）：淡色「尚未盤點」，不顯示「— 瓶」（2026-10-29）
            else if (cur == null)
              Text('尚未盤點', style: TextStyle(fontSize: AppType.small, color: AppColors.muted))
            else
              Text.rich(TextSpan(children: [
                TextSpan(
                    // 收貨照實記到兩位小數（0.25 公斤），顯示也要（Codex P2）；盤點量只有一位，看起來一樣
                    text: fmtReceiveQty(cur),
                    style: TextStyle(
                        fontSize: AppType.heading,
                        fontWeight: AppFont.figure,
                        color: low ? AppColors.bad : (stale ? AppColors.muted : null),
                        fontFeatures: tabular)),
                TextSpan(text: ' ${p.unit}', style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
              ])),
          ]),
        ),
      ),
    );
  }
}

/// 開始盤之前看到的最新一次盤點時間（送出時帶給資料庫，之後別人也盤過的品項會回報）
DateTime? _latestAt(Iterable<LastCount> all) {
  DateTime? t;
  for (final c in all) {
    if (c.at != null && (t == null || c.at!.isAfter(t))) t = c.at;
  }
  return t;
}

/// 只盤一項
class _QuickCountSheet extends StatefulWidget {
  const _QuickCountSheet({required this.product, this.last, this.estimate});
  final double? estimate;
  final Product product;
  final LastCount? last;
  @override
  State<_QuickCountSheet> createState() => _QuickCountSheetState();
}

class _QuickCountSheetState extends State<_QuickCountSheet> {
  final _ctrl = TextEditingController();
  String? _error;

  void _submit() {
    final v = parseCountQty(_ctrl.text);
    if (v == null) return setState(() => _error = _qtyError);
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(p.name, style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text([
            if (widget.last != null) '上次 ${fmtQty(widget.last!.qty)} ${p.unit}',
            if (widget.estimate case final q?) '估計 ${fmtQty(q)} ${p.unit}' else countAge(widget.last),
          ].join('・'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          const SizedBox(height: 14),
          // 打 -3 不能變成 3（GPT63-07）：負號後面的數字也不收、欄位下面說原因
          NumberField(
            controller: _ctrl,
            autofocus: true,
            decimals: true,
            grouping: false,
            negative: '庫存不能打負號',
            style: const TextStyle(fontSize: AppType.display, fontFeatures: tabular),
            decoration: InputDecoration(
              labelText: '現在有多少',
              suffixText: p.unit,
              helperText: _error == null ? _qtyHint(p) : null,
              errorText: _error,
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _submit,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: const Text('只更新這一項'),
          ),
        ]),
      ),
    );
  }
}

/// 盤點保留兩位小數，瓶裝可選幾成。只有輸入或按確認的品項才會送出。
class StockCountScreen extends StatefulWidget {
  const StockCountScreen({super.key, required this.membership, required this.products, required this.last, this.only, this.current = const {}, this.initialCategory = '全部', this.saas = AppConfig.selfSignup});
  final bool saas;
  final Membership membership;
  final List<Product> products;

  /// 這一輪只盤哪幾項（重點品項）；null＝全部。暫存時一起記著，接著盤還是同一份清單
  /// （原本只記盤了什麼，回來變成全部 6 項；全店實測 2026-12-30 C06）
  final Set<String>? only;
  final Map<String, LastCount> last;
  /// 上次盤點之後有加進庫存的品項：現在的量（公版，0203）。預填和確認按鈕使用同一個數量
  final Map<String, double> current;
  final String initialCategory;
  @override
  State<StockCountScreen> createState() => _StockCountScreenState();
}

class _StockCountScreenState extends State<StockCountScreen> {
  final _whole = <String, int>{};
  final _fraction = <String, int>{};
  Map<String, double>? _cleared;
  final _done = <String>{};
  String _q = '';
  String _cat = '全部'; // 盤點時只看某一類（老闆 2026-10-27）
  bool _saving = false;
  // 送出失敗（可能其實已經存好、只是沒收到回應）時記下那次的編號和內容，跟草稿一起留著：
  // 內容沒變再送一次就用同一個編號（資料庫認得是重送，不會存兩張）；內容變了就換新編號（Codex 審查）
  String? _triedRid;
  Map<String, double>? _triedLines;
  int _restored = 0; // 帶回上次沒送出的幾項
  late Set<String>? _only = widget.only;
  List<Product> get _products =>
      _only == null ? widget.products : [for (final p in widget.products) if (_only!.contains(p.id)) p];
  // 草稿裡不在這次清單的品項（例：整張盤到一半，先去盤「重點品項」那幾項）：原樣留著，不能被這次蓋掉（Codex 審查）
  final _otherDraft = <String, double>{};

  // 草稿照「店＋登入的人」分開：同一支手機換人登入，不會帶到別人盤到一半的（Codex 審查）
  String _draftKey = '';
  bool _draftStarted = false;

  // 用百分之一保留收貨及上次盤點的精度，瓶裝的「幾成」只是輸入捷徑。
  void _put(String id, double qty) {
    final units = qty < 0 ? 0 : (qty * 100).round();
    _whole[id] = units ~/ 100;
    _fraction[id] = units % 100;
  }

  double _baseQty(Product p) => widget.current[p.id] ?? widget.last[p.id]?.qty ?? 0;

  // 沒有任何紀錄時，0 只是加減按鈕的起點，不可一按確認就把未知的量當成 0。
  bool _needsInput(Product p) => _baseQty(p) < 0 ||
      (widget.saas && !widget.current.containsKey(p.id) && !widget.last.containsKey(p.id));

  String _keepLabel(Product p) {
    final now = widget.current[p.id];
    if (_needsInput(p)) return '填實際數量';
    return countKeepLabel(
      hasNow: now != null, hasLast: widget.last[p.id] != null,
      amount: now == null ? null : '${fmtQty(now)} ${p.unit}',
    );
  }

  @override
  void initState() {
    super.initState();
    _cat = widget.initialCategory;
    for (final p in widget.products) {
      _put(p.id, _baseQty(p));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_draftStarted) return;
    _draftStarted = true;
    _draftKey = _draftKeyFor(widget.membership.storeId, AppScope.of(context).repo.currentUserId);
    _restoreDraft();
  }

  /// 盤到一半離開（切去看訊息、被叫去忙）：已經盤的留在這支手機裡，18 小時內再進來會帶回
  Future<void> _restoreDraft() async {
    try {
      final d = await _readDraft(_draftKey);
      if (d == null || !mounted) return;
      final lines = (d['lines'] as Map).cast<String, dynamic>();
      final mine = {for (final p in _products) p.id};
      if (d['rid'] is String && d['tried'] is Map) {
        _triedRid = d['rid'] as String;
        _triedLines = {for (final e in (d['tried'] as Map).entries) e.key as String: (e.value as num).toDouble()};
      }
      setState(() {
        for (final e in lines.entries) {
          if (!mine.contains(e.key)) {
            _otherDraft[e.key] = (e.value as num).toDouble();
            continue;
          }
          _put(e.key, (e.value as num).toDouble());
          _done.add(e.key);
        }
        _restored = _done.length;
      });
    } catch (_) {} // 讀不到就當作沒有
  }

  Future<void> _saveDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await _writeDraft(prefs, {..._otherDraft, for (final id in _done) id: _qty(id)});
    } catch (_) {}
  }

  Future<void> _writeDraft(SharedPreferences prefs, Map<String, double> lines) async {
    if (lines.isEmpty) {
      await prefs.remove(_draftKey);
    } else {
      await prefs.setString(
          _draftKey,
          jsonEncode({
            't': DateTime.now().millisecondsSinceEpoch,
            'lines': lines,
            // 還有別的品項盤到一半（先盤整張、再去盤重點品項）：那就是整張的，不記範圍
            if (_only != null && _otherDraft.isEmpty) 'only': [..._only!],
            if (_triedRid != null && _triedLines != null) ...{'rid': _triedRid, 'tried': _triedLines},
          }));
    }
  }

  /// 這次清單的草稿不要了（送出了、或清掉重盤）；不在這次清單的照樣留著
  Future<void> _dropDraft() async {
    try {
      await _writeDraft(await SharedPreferences.getInstance(), _otherDraft);
    } catch (_) {}
  }

  void _clearAll() {
    setState(() {
      _cleared = {for (final id in _done) id: _qty(id)};
      _done.clear();
      _restored = 0;
      for (final p in widget.products) {
        _put(p.id, _baseQty(p));
      }
    });
    _dropDraft();
  }

  /// 本來只盤重點品項，想順便補盤其他的
  void _showAll() {
    setState(() {
      _only = null;
      for (final p in widget.products) {
        final q = _otherDraft.remove(p.id);
        if (q == null) continue;
        _put(p.id, q);
        _done.add(p.id);
      }
    });
    _saveDraft();
  }

  void _undoClear() {
    final before = _cleared;
    if (before == null) return;
    setState(() {
      for (final item in before.entries) {
        _put(item.key, item.value);
        _done.add(item.key);
      }
      _restored = _done.length;
      _cleared = null;
    });
    _saveDraft();
  }

  double _qty(String id) => (_whole[id]! * 100 + _fraction[id]!) / 100;

  void _set(String id, {int? whole, int? fraction, double? qty}) {
    setState(() {
      _cleared = null;
      // 收貨後的庫存可能已超過手動輸入上限，減 1 仍須保留原來的量與小數。
      if (whole != null) _whole[id] = whole;
      if (fraction != null) _fraction[id] = fraction;
      if (qty != null) _put(id, qty);
      _done.add(id);
    });
    _saveDraft();
  }

  /// 直接打數量（數量多的時候不用一直按 ＋）
  Future<void> _type(Product p) async {
    final ctrl = TextEditingController();
    String? error;
    final v = await showDialog<double>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setD) {
          void ok() {
            final q = parseCountQty(ctrl.text);
            if (q == null) return setD(() => error = _qtyError);
            Navigator.pop(c, q);
          }

          return AlertDialog(
            title: Text(p.name),
            content: NumberField(
              controller: ctrl,
              autofocus: true,
              decimals: true,
              grouping: false,
              negative: '庫存不能打負號',
              decoration: InputDecoration(
                labelText: '現在有多少',
                suffixText: p.unit,
                helperText: error == null ? _qtyHint(p) : null,
                errorText: error,
              ),
              onSubmitted: (_) => ok(),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
              FilledButton(onPressed: ok, child: const Text('確定')),
            ],
          );
        },
      ),
    );
    if (v != null && mounted) _set(p.id, qty: v);
  }

  /// 跟上次差很多的（差 3 以上、而且超過上次的一半）：送出前請盤的人再看一眼，多半是按錯
  List<Product> _bigChanges() => [
        for (final p in _products)
          if (_done.contains(p.id) && widget.last[p.id] != null)
            if ((_qty(p.id) - widget.last[p.id]!.qty).abs() >= 3 &&
                (_qty(p.id) - widget.last[p.id]!.qty).abs() >= widget.last[p.id]!.qty * 0.5)
              p
      ];

  Future<void> _save(int outside) async {
    if (_saving) return;
    if (_done.isEmpty) {
      showMessage(context, '還沒有盤任何品項', error: true);
      return;
    }
    final left = _products.length - _done.length;
    final dueLeft = widget.saas
        ? _products.where((p) => !_done.contains(p.id) && isCountDue(p, widget.last[p.id])).length
        : 0;
    final big = _bigChanges();
    if (left > 0 || outside > 0 || big.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(big.isEmpty ? '完成盤點？' : '這幾項跟上次差很多'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final p in big)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('${p.name}：上次 ${fmtQty(widget.last[p.id]!.qty)} → 這次 ${fmtQty(_qty(p.id))} ${p.unit}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              if (big.isNotEmpty) const Text('確定沒有按錯再送出。'),
              if (big.isNotEmpty && (left > 0 || outside > 0)) const SizedBox(height: 10),
              if (left > 0)
                Text('這次會更新 ${_done.length} 項。其餘 $left 項維持原數量。')
              else if (outside > 0)
                Text('這次會更新 ${_done.length} 項。'),
              if (outside > 0) Text('其中 $outside 項已盤，但目前清單沒顯示。'),
              if (dueLeft > 0)
                Text('重點品項還有 $dueLeft 項該盤。', style: TextStyle(color: AppColors.warn)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(big.isEmpty ? '繼續盤' : '回去看看')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(big.isEmpty ? '完成' : '沒錯，送出')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final lines = {for (final id in _done) id: _qty(id)};
    final rid = _triedRid != null && mapEquals(_triedLines, lines) ? _triedRid! : const Uuid().v4();
    setState(() => _saving = true);
    final repo = AppScope.of(context).repo;
    try {
      // 一次存完（0104）：建立、每一項、送出在同一個交易；斷線重送不會存兩張。誰盤都直接算數（老闆 2026-10-16）
      final r = await repo.submitStockCount(widget.membership.storeId, lines, requestId: rid, seenAt: _latestAt(widget.last.values));
      if (rid == _triedRid) {
        _triedRid = null;
        _triedLines = null;
      }
      await _dropDraft();
      if (!mounted) return;
      showMessage(
          context,
          r.overlapped.isEmpty
              ? '${widget.membership.storeName}已完成盤點（${lines.length} 項）'
              : '${widget.membership.storeName}已完成盤點（${lines.length} 項）。${r.overlapped.join('、')} 剛剛也有人盤過，以你這次的為準');
      Navigator.pop(context, true);
    } catch (e) {
      _triedRid = rid;
      _triedLines = lines;
      await _saveDraft();
      if (mounted) {
        showMessage(context, friendlyError(e), error: true);
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _products
        .where((p) => _q.isEmpty || p.name.toLowerCase().contains(_q.toLowerCase()))
        .where((p) => _cat == '全部' || p.category == _cat)
        .toList();
    // 分類和搜尋只控制顯示，確認時要說清楚會連同其他已盤品項一起送出。
    final outside = _done.length - list.where((p) => _done.contains(p.id)).length;
    // 類別：照品項管理的順序，再接店裡自己加的類別
    final present = {for (final p in _products) p.category};
    final base = stockCategoriesOf(widget.membership);
    final cats = ['全部', ...base.where(present.contains), ...present.where((c) => !base.contains(c))];
    String chipLabel(String c) {
      final items = c == '全部' ? _products : _products.where((p) => p.category == c);
      final done = items.where((p) => _done.contains(p.id)).length;
      return '$c $done/${items.length}';
    }
    final groups = <String, List<Product>>{};
    for (final p in list) {
      groups.putIfAbsent(p.category, () => []).add(p);
    }
    return PopScope(
      // 儲存中不能離開（Codex 審查：避免伺服器已存但畫面沒更新、重複盤點）。
      // 盤了還沒送出就按返回：先問一句（掌櫃功能測試 #20）；離開的話已盤的照樣留著
      canPop: !_saving && _done.isEmpty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _saving) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text('已盤 ${_done.length} 項還沒送出，要離開嗎？'),
            content: const Text('進度會在這台裝置保留 18 小時。回庫存頁按「繼續盤點」就能接著盤，按「完成盤點」才會更新庫存。'),
            actions: [
              TextButton(key: const Key('unsaved-stay'), onPressed: () => Navigator.pop(c, false), child: const Text('留下來')),
              FilledButton(key: const Key('unsaved-leave'), onPressed: () => Navigator.pop(c, true), child: const Text('先離開')),
            ],
          ),
        );
        if (leave != true || !context.mounted) return;
        final n = _done.length;
        final messenger = ScaffoldMessenger.maybeOf(context);
        Navigator.of(context).pop();
        messenger
            ?.showSnackBar(SnackBar(content: Text('已暫存 $n 項，回庫存頁按「繼續盤點」'), behavior: SnackBarBehavior.floating));
      },
      child: Scaffold(
        appBar: AppBar(title: Text('盤點・${DateFormat('M/d').format(bizToday())}')),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 110), children: [
          TextField(
            textAlignVertical: TextAlignVertical.center,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '搜尋品項'),
            onChanged: (v) => setState(() => _q = v.trim()),
          ),
          if (outside > 0)
            Text('另有 $outside 項已盤，完成時會一起送出。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          if (_cleared != null)
            Row(children: [
              const Expanded(child: Text('已清除這次的盤點進度')),
              TextButton(onPressed: _saving ? null : _undoClear, child: const Text('復原')),
            ]),
          if (_restored > 0)
            Container(
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Row(children: [
                Expanded(
                  child: Text('已帶回上次盤到一半的 $_restored 項', style: TextStyle(color: AppColors.primary, fontSize: AppType.small)),
                ),
                TextButton(onPressed: _saving ? null : _clearAll, child: const Text('清掉重盤')),
              ]),
            ),
          const SizedBox(height: 10),
          // 類別：點一下只看那一類，數字是「已盤／總數」
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final c in cats)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: SelectChip(label: Text(chipLabel(c)), selected: _cat == c, onSelected: (_) => setState(() => _cat = c)),
                ),
            ]),
          ),
          for (final cat in groups.keys) ...[
            const SizedBox(height: 14),
            Text(cat, style: TextStyle(color: AppColors.primary, fontSize: AppType.small, letterSpacing: 2)),
            const SizedBox(height: 6),
            for (final p in groups[cat]!) ...[_countRow(p), const SizedBox(height: 8)],
          ],
          if (_only != null && _products.length < widget.products.length)
            Center(
              child: TextButton.icon(
                key: const Key('count-all'),
                onPressed: _saving ? null : _showAll,
                icon: const Icon(Icons.unfold_more, size: 18),
                label: Text('展開全部 ${widget.products.length} 項'),
              ),
            ),
          const SizedBox(height: 10),
          Text(
              countHelpText(list.where((p) => !widget.saas || !_done.contains(p.id)).map(_keepLabel),
                  hasBottles: list.any((p) => p.unit == '瓶')),
              key: const Key('count-help'),
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        ]),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
              onPressed: _saving || _done.isEmpty ? null : () => _save(outside),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              child: _saving
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text('完成盤點（已盤 ${_done.length} 項）'),
            ),
          ),
        ),
      ),
    );
  }

  Widget _keepButton(Product p) => TextButton(
        key: Key('count-keep-${p.id}'),
        onPressed: () {
          if (_needsInput(p)) {
            _type(p);
          } else {
            _set(p.id, qty: _baseQty(p));
          }
        },
        child: Text(_keepLabel(p)),
      );

  Widget _countHeader(Product p, bool done, LastCount? last, double? now) {
    final hint = [
      if (!done) '未盤',
      if (last != null) '上次 ${fmtQty(last.qty)} ${p.unit}',
      if (now != null) '估計 ${fmtQty(now)} ${p.unit}'
      else if (last != null) DateFormat('M/d').format(last.date),
    ];
    final accent = TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700, fontFeatures: tabular);
    return Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (hint.isNotEmpty)
            Text(hint.join('・'), key: Key('count-base-${p.id}'),
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ]),
      ),
      const SizedBox(width: 6),
      ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .36),
        child: done
            ? Wrap(spacing: 4, alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text('已盤', style: accent),
                Text(fmtQty(_qty(p.id)), style: accent),
                Text(p.unit, style: accent),
              ])
            : _keepButton(p),
      ),
    ]);
  }

  Widget _countRow(Product p) {
    final done = _done.contains(p.id);
    final last = widget.last[p.id];
    final now = widget.current[p.id]; // 盤點後有入庫：現在的量
    final w = _whole[p.id]!, fraction = _fraction[p.id]!;
    final bottle = p.unit == '瓶';
    final blank = widget.saas && !done && _needsInput(p);
    final muted = widget.saas && !done;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: done ? AppColors.primary.withValues(alpha: 0.6) : AppColors.line),
      ),
      child: Column(crossAxisAlignment: widget.saas ? CrossAxisAlignment.stretch : CrossAxisAlignment.start, children: [
        if (widget.saas)
          _countHeader(p, done, last, now)
        else
          Row(children: [
            if (done) ...[Icon(Icons.check_circle, size: 16, color: AppColors.primary), const SizedBox(width: 6)],
            Expanded(child: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600))),
            Flexible(flex: 2, child: Text(
                [
                  last == null ? '上次：沒盤過' : '上次 ${fmtQty(last.qty)}・${countAge(last, who: false)}',
                  if (now != null) '入庫後 ${fmtQty(now)}',
                ].join('・'),
                key: Key('count-base-${p.id}'),
                textAlign: TextAlign.end,
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
          ]),
        const SizedBox(height: 4),
        Wrap(spacing: widget.saas ? 4 : 0, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: '減 1',
              onPressed: w > 0 ? () => _set(p.id, whole: w - 1) : null,
              icon: const Icon(Icons.remove_circle_outline),
            ),
            InkWell(
              key: Key('count-type-${p.id}'),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              onTap: () => _type(p),
              child: Container(
                width: bottle ? (widget.saas ? 44 : 56) : 88,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.line),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(blank ? '' : bottle ? '$w' : fmtQty(_qty(p.id)),
                      semanticsLabel: blank ? '輸入${p.name}的實際數量' : null,
                      style: TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w600, fontFeatures: tabular,
                          color: muted ? AppColors.muted : null)),
                ),
              ),
            ),
            if (widget.saas) ...[
              const SizedBox(width: 5),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 52),
                child: Text(p.unit, style: TextStyle(color: AppColors.muted)),
              ),
            ],
            IconButton(
              tooltip: '加 1',
              onPressed: _qty(p.id) <= 9998 ? () => _set(p.id, whole: w + 1) : null,
              icon: const Icon(Icons.add_circle_outline),
            ),
          ]),
          if (bottle)
            DropdownButton<int>(
              value: fraction,
              key: Key('count-fraction-${p.id}'),
              // 這個樣式會整個換掉預設的：要帶字型，不然網路補字還沒到時「開瓶剩幾成」整段空白（驗收 2026-12-22）
              style: widget.saas ? AppFont.base.copyWith(fontSize: AppType.small, color: AppColors.text) : null,
              selectedItemBuilder: widget.saas
                  ? (_) => [
                      for (var i = 0; i <= 9; i++)
                        Center(child: Text(i == 0 ? '開瓶剩幾成' : '開瓶剩 $i 成',
                            style: TextStyle(color: muted || i == 0 ? AppColors.muted : AppColors.text))),
                      if (fraction % 10 != 0)
                        Center(child: Text('開瓶剩 ${fmtQty(fraction / 100)} 瓶',
                            style: TextStyle(color: muted ? AppColors.muted : AppColors.text))),
                    ]
                  : null,
              underline: const SizedBox.shrink(),
              items: [
                for (var i = 0; i <= 9; i++)
                  DropdownMenuItem(value: i * 10, enabled: !blank || i > 0,
                      child: Text(i == 0 ? (widget.saas ? '無開瓶' : '＋0') : '＋$i 成')),
                if (fraction % 10 != 0) DropdownMenuItem(value: fraction, child: Text('＋${fmtQty(fraction / 100)}')),
              ],
              onChanged: (v) {
                if (v != null) _set(p.id, fraction: v);
              },
            ),
          if (!widget.saas) ...[
            Text(p.unit, style: TextStyle(color: AppColors.muted)),
            if (!done)
              _keepButton(p)
            else
              Text(fmtQty(_qty(p.id)), style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700, fontFeatures: tabular)),
          ],
        ]),
      ]),
    );
  }
}

/// 刪除類別結果：moved＝品項移到 target；deactivated＝品項一起停用
class CategoryDeleteResult {
  const CategoryDeleteResult(this.target, this.ids, {this.complete = true});
  final String? target; // null＝一起停用
  final Set<String> ids; // 已處理的品項
  final bool complete; // false＝中途出錯，類別可能還在
}

/// 刪除類別（老闆 2026-10-16；2026-10-26 品項表單也能刪）：
/// 類別是跟著品項存的，所以刪除＝把裡面的品項移到別的類別，或一起停用。
/// 沒帶 items 就自己去讀這個類別的品項。取消回傳 null。酒水／餐食／雜項不能刪。
Future<CategoryDeleteResult?> deleteStockCategory(
    BuildContext context, Membership membership, String cat, List<String> cats,
    {List<Product>? items}) async {
  final base = stockCategoriesOf(membership);
  if (base.contains(cat)) return null;
  final repo = AppScope.of(context).repo;
  try {
    items ??= (await repo.products(membership.storeId)).where((p) => p.category == cat).toList();
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return null;
  }
  if (!context.mounted) return null;
  final list = items;
  final others = [...{...base, ...cats}].where((c) => c != cat).toList();
  String target = others.first;
  final action = await showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setD) => AlertDialog(
        title: Text('刪除「$cat」類別？'),
        content: list.isEmpty
            ? const Text('這個類別目前沒有品項，可以直接刪除。')
            : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('這個類別有 ${list.length} 個品項。要把它們移到：'),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final o in others)
                    SelectChip(label: Text(o), selected: target == o, onSelected: (_) => setD(() => target = o)),
                ]),
                const SizedBox(height: 12),
                Text('或是把這些品項一起停用（以前的盤點紀錄會保留）。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ]),
        actions: list.isEmpty
            ? [
                TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
                FilledButton(onPressed: () => Navigator.pop(c, 'move'), child: const Text('刪除')),
              ]
            : [
                TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
                TextButton(
                    onPressed: () => Navigator.pop(c, 'deactivate'),
                    child: Text('一起停用', style: TextStyle(color: AppColors.bad))),
                FilledButton(onPressed: () => Navigator.pop(c, 'move'), child: Text('移到「$target」')),
              ],
      ),
    ),
  );
  if (action == null || !context.mounted) return null;
  final done = <String>{};
  try {
    for (final p in list) {
      if (action == 'move') {
        await repo.saveProduct(membership.storeId, Product(p.id, p.name, target, p.unit, parLevel: p.parLevel, countCycle: p.countCycle));
      } else {
        await repo.deactivateProduct(p.id);
      }
      done.add(p.id);
    }
    if (context.mounted) {
      showMessage(
          context,
          list.isEmpty
              ? '「$cat」已刪除'
              : action == 'move'
                  ? '已把 ${list.length} 個品項移到「$target」，「$cat」已刪除'
                  : '已停用 ${list.length} 個品項，「$cat」已刪除');
    }
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return CategoryDeleteResult(action == 'move' ? target : null, done, complete: false);
  }
  return CategoryDeleteResult(action == 'move' ? target : null, done);
}

/// 品項管理（老闆／店長／正職，0051）：新增、修改、停用
class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  late Future<List<Product>> _future;
  bool _started = false;
  bool _changed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _future = _load();
  }

  Future<List<Product>> _load() async =>
      _sorted(await AppScope.of(context).repo.products(widget.membership.storeId), stockCategoriesOf(widget.membership));

  late List<String> _cats = stockCategoriesOf(widget.membership);

  Future<void> _deleteCategory(String cat, List<Product> items) async {
    final r = await deleteStockCategory(context, widget.membership, cat, _cats, items: items);
    if (r == null || !mounted) return;
    _changed = true;
    setState(() => _future = _load());
  }

  Future<void> _edit(Product? p, {String? category}) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => ProductFormScreen(membership: widget.membership, product: p, category: category, categories: _cats)));
    if (saved == true && mounted) {
      _changed = true;
      setState(() => _future = _load());
    }
  }

  Future<void> _openImport() async {
    final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => ProductImportScreen(membership: widget.membership)));
    if (changed == true && mounted) {
      _changed = true;
      setState(() => _future = _load());
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) Navigator.of(context).pop(_changed);
        },
        child: Scaffold(
          appBar: AppBar(title: const Text('品項管理'), actions: [
            // 品項搬家（ops 0167）：只有公版、只有老闆店長
            if (AppConfig.selfSignup && widget.membership.isManager)
              appBarAction(icon: Icons.import_export, label: '匯入匯出', tooltip: '匯入、匯出品項', onPressed: _openImport),
          ]),
          floatingActionButton: ReadOnlyGate(label: '新增品項', child: FloatingActionButton.extended(
            onPressed: () => _edit(null),
            icon: const Icon(Icons.add),
            label: const Text('新增品項'),
          )),
          body: FutureBuilder<List<Product>>(
            future: _future,
            builder: (context, snap) {
              if (snap.hasError) {
                return ErrorView(
                    message: friendlyError(snap.error!),
                    onRetry: () => setState(() {
                          _future = _load();
                        }));
              }
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final list = snap.data!;
              // 依類別分組（老闆 2026-10-16）：酒水、餐食、雜項一定出現，加上店裡已有的其他類別（例如副材料、水果）
              final base = stockCategoriesOf(widget.membership);
              final groups = <String, List<Product>>{for (final c in base) c: []};
              for (final p in list) {
                groups.putIfAbsent(p.category, () => []).add(p);
              }
              _cats = groups.keys.toList();
              return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
                for (final cat in groups.keys) ...[
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                      child: Text('$cat・${groups[cat]!.length} 項',
                          style: TextStyle(color: AppColors.primary, fontSize: AppType.small, letterSpacing: 2)),
                    ),
                    TextButton.icon(
                      onPressed: () => _edit(null, category: cat),
                      icon: const Icon(Icons.add, size: 18),
                      label: Text('新增$cat'),
                    ),
                    // 刪除類別（老闆 2026-10-16）：酒水／餐食／雜項是固定的，其他可以刪
                    if (!base.contains(cat))
                      IconButton(
                        tooltip: '刪除類別',
                        onPressed: () => _deleteCategory(cat, groups[cat]!),
                        icon: Icon(Icons.delete_outline, size: 20, color: AppColors.muted),
                      ),
                  ]),
                  if (groups[cat]!.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text('還沒有品項', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                    ),
                  for (final p in groups[cat]!)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: AppColors.card,
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                      child: ListTile(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                        title: Text(p.name),
                        subtitle: Text(
                            '${p.category}・${p.unit}${p.parLevel == null ? '' : '・安全量 ${fmtQty(p.parLevel!)}'}'
                            '${p.countCycle == null ? '' : '・${cycleLabel(p.countCycle)}'}',
                            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _edit(p),
                      ),
                    ),
                  ),
                ],
              ]);
            },
          ),
        ),
      );
}

class ProductFormScreen extends StatefulWidget {
  const ProductFormScreen(
      {super.key, required this.membership, this.product, this.category, this.categories = stockCategories});
  final Membership membership;
  final Product? product;
  final String? category; // 從某個類別按「新增」：預先選好
  final List<String> categories; // 店裡現有的類別
  @override
  State<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends State<ProductFormScreen> {
  late final _name = TextEditingController(text: widget.product?.name ?? '');
  late final _units = stockUnitsOf(widget.membership);
  late final _base = stockCategoriesOf(widget.membership);
  late final _unit = TextEditingController(text: widget.product?.unit ?? _units.first);
  late final _par = TextEditingController(text: widget.product?.parLevel == null ? '' : fmtQty(widget.product!.parLevel!));
  // 舊類別（例如「水果」）保留原本的，除非使用者自己改（Codex 審查）
  late String _cat = widget.product?.category ?? widget.category ?? _base.first;
  // 重點品項多久盤一次（0104）：只有老闆、店長能設
  late String? _cycle = widget.product?.countCycle;
  late final List<String> _cats = [
    ...{..._base, ...widget.categories, _cat}
  ];

  // 改了沒存就按返回先問（實測 1210 #15）
  String _snap() => '${_name.text}|${_unit.text}|${_par.text}|$_cat|$_cycle';
  late final String _initSnap;

  @override
  void initState() {
    super.initState();
    _initSnap = _snap(); // 打開時的樣子（不能等到按返回才算）
  }

  // 新增類別（老闆 2026-10-16）：輸入名稱，存了這個品項後就會出現在清單裡
  Future<void> _newCategory() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('新增類別'),
        content: TextField(controller: ctrl, autofocus: true, maxLength: 12, decoration: const InputDecoration(hintText: '例如：副材料')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text.trim()), child: const Text('確定')),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    setState(() {
      if (!_cats.contains(name)) _cats.add(name);
      _cat = name;
    });
  }
  bool _saving = false;
  bool _catChanged = false; // 這頁刪過類別：離開時要讓品項管理重新讀取

  /// 按類別的 ×：剛新增、還沒存過的直接拿掉；店裡已有的類別要處理裡面的品項（移走或停用）
  Future<void> _removeCategory(String c) async {
    final saved = widget.categories.contains(c) || c == widget.product?.category;
    if (!saved) {
      setState(() {
        _cats.remove(c);
        if (_cat == c) _cat = widget.category != c && widget.category != null ? widget.category! : '酒水';
      });
      return;
    }
    setState(() => _saving = true);
    final r = await deleteStockCategory(context, widget.membership, c, _cats);
    if (!mounted) return;
    setState(() => _saving = false);
    if (r == null) return;
    _catChanged = true;
    final mine = widget.product != null && r.ids.contains(widget.product!.id);
    // 正在修改的這個品項跟著類別一起停用了：直接回清單
    if (mine && r.target == null) {
      Navigator.pop(context, true);
      return;
    }
    if (!r.complete) return;
    setState(() {
      _cats.remove(c);
      if (_cat == c) _cat = r.target ?? '酒水';
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final unit = _unit.text.trim();
    final parText = _par.text.trim();
    final par = parText.isEmpty ? null : double.tryParse(parText);
    if (name.isEmpty) return showMessage(context, '請填品項名稱', error: true);
    if (unit.isEmpty) return showMessage(context, '請填單位', error: true);
    if (parText.isNotEmpty && (par == null || par < 0)) return showMessage(context, '安全量請填數字', error: true);
    setState(() => _saving = true);
    try {
      await AppScope.of(context).repo.saveProduct(
          widget.membership.storeId, Product(widget.product?.id ?? '', name, _cat, unit, parLevel: par, countCycle: _cycle),
          // 只有老闆、店長、而且真的改了才寫入（正職、兼職照舊可以改其他欄位）
          setCycle: widget.membership.isManager && _cycle != widget.product?.countCycle);
      if (!mounted) return;
      AppScope.of(context).stockRevision.value++; // 別的分頁的庫存清單一起重讀
      // 新品項還沒有庫存數字：說清楚怎麼出現（實測 1210 #16：存完回「目前庫存」看不到）
      if (widget.product == null) {
        showMessage(context, '已新增「$name」。盤點一次${AppConfig.selfSignup ? '（或進貨時加進庫存）' : ''}，就會出現在${AppConfig.selfSignup ? '估計庫存' : '最後盤點量'}');
      }
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        final msg = friendlyError(e);
        showMessage(context, msg.contains('duplicate') || msg.contains('unique') ? '已經有同名的品項' : msg, error: true);
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _deactivate() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('停用這個品項？'),
        content: Text('「${widget.product!.name}」之後不會出現在盤點清單，以前的盤點紀錄照常保留。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('停用')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await AppScope.of(context).repo.deactivateProduct(widget.product!.id);
      if (!mounted) return;
      AppScope.of(context).stockRevision.value++; // 庫存清單、缺貨提醒馬上拿掉這一項（實測 1210 #16）
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        showMessage(context, friendlyError(e), error: true);
        setState(() => _saving = false);
      }
    }
  }

  @override
  // 儲存／停用進行中不能離開（Codex 審查：避免清單沒更新、重複新增）
  Widget build(BuildContext context) => PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _saving) return;
        if (_snap() != _initSnap && !await confirmDiscard(context)) return;
        // 刪過類別：回上一頁時帶 true，品項管理才會重新讀取
        if (context.mounted) Navigator.of(context).pop(_catChanged ? true : null);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.product == null ? '新增品項' : '修改品項')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(controller: _name, maxLength: 60, decoration: const InputDecoration(labelText: '品項名稱', counterText: '')),
          const SizedBox(height: 14),
          Text('類別', style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in _cats)
              // 酒水／餐食／雜項固定；其他類別都可以按 × 刪除（老闆 2026-10-26）
              if (!_base.contains(c))
                InputChip(
                  label: Text(c),
                  selected: _cat == c,
                  onSelected: (_) => setState(() => _cat = c),
                  deleteButtonTooltipMessage: '刪除類別',
                  onDeleted: _saving ? null : () => _removeCategory(c),
                )
              else
                SelectChip(label: Text(c), selected: _cat == c, onSelected: (_) => setState(() => _cat = c)),
            ActionChip(avatar: Icon(Icons.add, size: 18, color: AppColors.primary), label: const Text('新增類別'), onPressed: _newCategory),
          ]),
          const SizedBox(height: 14),
          TextField(
              controller: _unit,
              maxLength: 10,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: '單位', counterText: '')),
          const SizedBox(height: 6),
          Wrap(spacing: 8, children: [
            // 選了哪個看得出來（試用報告 2026-12-04：選「包」後來顯示成「盒」，點到隔壁看不出來）
            for (final u in _units)
              SelectChip(
                  label: Text(u), selected: _unit.text.trim() == u, onSelected: (_) => setState(() => _unit.text = u)),
          ]),
          const SizedBox(height: 14),
          NumberField(
            controller: _par,
            decimals: true,
            grouping: false,
            negative: '安全量不能打負號',
            decoration: const InputDecoration(labelText: '安全量（選填，低於這個數量就提醒）'),
          ),
          if (widget.membership.isManager) ...[
            const SizedBox(height: 18),
            Text('重點品項（多久盤一次）', style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, children: [
              for (final o in const [(null, '不追蹤'), ('daily', '每天盤'), ('weekly', '每週盤')])
                SelectChip(label: Text(o.$2), selected: _cycle == o.$1, onSelected: (_) => setState(() => _cycle = o.$1)),
            ]),
          ] else if (_cycle != null) ...[
            const SizedBox(height: 14),
            Text('重點品項：${cycleLabel(_cycle)}（老闆、店長設定）', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ],
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: const Text('儲存'),
          ),
          if (widget.product != null) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: _saving ? null : _deactivate,
              child: Text('停用這個品項', style: TextStyle(color: AppColors.bad)),
            ),
          ],
        ]),
      ));
}

/// 盤點紀錄：最近 30 次，點進去看那次盤了哪些、各多少
class StockHistoryScreen extends StatefulWidget {
  const StockHistoryScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<StockHistoryScreen> createState() => _StockHistoryScreenState();
}

class _StockHistoryScreenState extends State<StockHistoryScreen> {
  Future<List<StockCount>>? _future;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  Future<List<StockCount>> _load() async => (await AppScope.of(context).repo.stockCounts(widget.membership.storeId))
      .where((c) => c.status == CountStatus.submitted || c.status == CountStatus.approved)
      .toList();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('盤點紀錄')),
        body: FutureBuilder<List<StockCount>>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) {
              return ErrorView(
                  message: friendlyError(snap.error!),
                  onRetry: () => setState(() {
                        _future = _load();
                      }));
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final list = snap.data!;
            if (list.isEmpty) return Center(child: Text('還沒有盤點紀錄', style: TextStyle(color: AppColors.muted)));
            return ListView(padding: const EdgeInsets.all(16), children: [
              for (final c in list)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    child: ListTile(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
                      title: Text(DateFormat('yyyy/M/d（E）', 'zh_TW').format(c.bizDate)),
                      // 同一天盤了兩次要分得出來：寫幾點盤的、同一天第幾次（GPT63D-11）
                      subtitle: Text(stockCountSubtitle(c, list), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _CountDetail(count: c))),
                    ),
                  ),
                ),
            ]);
          },
        ),
      );
}

class _CountDetail extends StatefulWidget {
  const _CountDetail({required this.count});
  final StockCount count;
  @override
  State<_CountDetail> createState() => _CountDetailState();
}

class _CountDetailState extends State<_CountDetail> {
  Future<List<CountLine>>? _future;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  Future<List<CountLine>> _load() => AppScope.of(context).repo.countLines(widget.count.id);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('${DateFormat('M/d').format(widget.count.bizDate)} 盤點')),
        body: FutureBuilder<List<CountLine>>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) {
              return ErrorView(
                  message: friendlyError(snap.error!),
                  onRetry: () => setState(() {
                        _future = _load();
                      }));
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            return ListView(padding: const EdgeInsets.all(16), children: [
              for (final l in snap.data!)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    Expanded(child: Text(l.productName)),
                    Text('${fmtQty(l.qty)} ${l.unit}', style: const TextStyle(fontFeatures: tabular)),
                  ]),
                ),
            ]);
          },
        ),
      );
}
