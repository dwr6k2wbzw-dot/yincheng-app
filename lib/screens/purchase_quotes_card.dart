// 進貨報價（老闆 2026-11-13：原本的「本月進貨總表」改成這個）
// 每個品項最近一次的進貨單價，分酒類、餐食、雜項。資料來自拍照讀到的進貨品項（自動帶進來的只有酒類、餐食）；
// 老闆、店長可以點一項修改品名／單位／單價、搬到別的類別，或把它從報價表拿掉（0105）；
// 也可以手動新增品項（0107，老闆 2026-11-13 18:31）。
// 老闆 2026-12-27：第一次進的在最上面留一行提醒，點進去選要不要放；讀錯字的併成一項，點開看得到併了哪些寫法、可以拆開或自己併。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/models.dart';
import '../data/purchase_items_math.dart';
import '../data/quote_book.dart';
import '../data/repository.dart';
import '../data/store_features.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/limit_counter.dart';
import '../widgets/read_only.dart';
import '../data/saas_words.dart';
import 'quote_ask.dart';

class PurchaseQuotesCard extends StatefulWidget {
  const PurchaseQuotesCard({super.key, required this.membership});
  final Membership membership;
  @override
  State<PurchaseQuotesCard> createState() => PurchaseQuotesCardState();
}

class PurchaseQuotesCardState extends State<PurchaseQuotesCard> {
  static const _fold = 12; // 超過就先收起來
  Future<List<ItemQuote>>? _future;
  String _group = 'drink';
  String _q = '';
  final _search = TextEditingController();
  bool _all = false;
  bool _showHidden = false;
  ValueNotifier<int>? _stock; // 掌燈：確認入庫過的不用再問要不要放，入庫後跟著重讀

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
    if (AppConfig.selfSignup) _stock ??= AppScope.of(context).stockRevision..addListener(reload);
  }

  Future<List<ItemQuote>> _load() async => (await QuoteBook.load(AppScope.of(context).repo, widget.membership)).quotes;

  @override
  void dispose() {
    _stock?.removeListener(reload);
    _search.dispose();
    super.dispose();
  }

  /// 進貨頁下拉重新整理、新增進貨後呼叫
  void reload() => setState(() {
        _future = _load();
      });

  /// 第一次進、還沒決定要不要放的：跟存好進貨時問的同一個面板
  Future<void> _ask(List<ItemQuote> pending) async {
    await showQuoteAsk(context, storeId: widget.membership.storeId, items: pending);
    if (mounted) reload();
  }

  bool get _canEdit => widget.membership.isManager;

  /// 公版照店型叫三類的名字（兩家店沒有店型，照舊）
  String? get _kind => StoreFeatures.ofStore(widget.membership.storeId).storeKind;

  /// was＝改的是畫面上哪一項：帶著當時讀到的版本，別台剛改過就不存、換成最新的
  Future<void> _save(ItemQuote? was, List<QuoteEdit> rows, String done, {List<String> gone = const []}) async {
    try {
      await AppScope.of(context).repo
          .savePurchaseQuoteEdits(widget.membership.storeId, rows, seen: was?.seen ?? const {}, gone: gone);
      if (!mounted) return;
      showMessage(context, done);
      reload();
    } catch (e) {
      if (!mounted) return;
      showMessage(context, friendlyError(e), error: true);
      if (e is StaleWrite) reload();
    }
  }

  Future<void> _edit(ItemQuote q, List<ItemQuote> all) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context); // 只能看：先講，不讓人填完才說不能存（測試報告 A-25）
    final r = await showModalBottomSheet<_SheetResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.card,
      builder: (_) => _QuoteEditSheet(
          quote: q, storeKind: _kind, others: [for (final x in all) if (x.listed && !x.custom && x.key != q.key) x]),
    );
    if (r == null || !mounted) return;
    switch (r.action) {
      case _Act.hide:
        await _save(q, q.toHide(), '已從報價表拿掉「${q.name}」');
      case _Act.delete:
        await _save(q, const [], '已刪除「${q.name}」', gone: [q.key]);
      case _Act.restore:
        await _save(q, q.toRestore(), '已還原成進貨資料');
      case _Act.merge:
        await _save(q, q.toMerge(r.other!.key), '已併到「${r.other!.name}」');
      case _Act.split:
        await _save(q, q.toSplit(r.other!.key), '已拆開「${r.other!.name}」');
      case _Act.move:
        await _save(q, q.toEdit(r.edit!), '已把「${q.name}」搬到${quoteGroupLabel(r.edit!.group!, _kind)}');
      case _Act.save:
        final e = r.edit!;
        // 進貨算出來的品項：什麼都沒改（也沒搬類別）就等於還原
        if (!e.manual && e.name == null && e.unit == null && e.unitPrice == null && e.group == null) {
          await _save(q, q.toRestore(), '已還原成進貨資料');
        } else {
          await _save(q, q.toEdit(e), '已修改');
        }
    }
  }

  /// 手動新增品項（0107）：預設放在目前看的這一類
  Future<void> _add() async {
    final r = await showModalBottomSheet<_SheetResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.card,
      builder: (_) => _QuoteEditSheet(group: _group, storeKind: _kind),
    );
    if (r == null || r.edit == null || !mounted) return;
    await _save(null, [r.edit!], '已新增「${r.edit!.name}」');
    if (mounted && r.edit!.group != null && r.edit!.group != _group) {
      // 換到新增的那一類：搜尋字一起清掉（跟點類別一樣，Codex 審查）
      setState(() {
        _group = r.edit!.group!;
        _q = '';
        _search.clear();
        _all = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<ItemQuote>>(
        future: _future,
        builder: (context, snap) {
          // 重讀的時候先留著原本的，不要整張卡片閃一下
          if (snap.connectionState != ConnectionState.done && !snap.hasData) {
            return const SizedBox(
                height: 80,
                child:
                    Center(child: CircularProgressIndicator(strokeWidth: 2)));
          }
          return _card(snap.data ?? const [], snap.hasError);
        },
      );

  Widget _card(List<ItemQuote> all, bool error) {
    final live = all.where((r) => r.listed).toList();
    final hidden = all.where((r) => r.hidden).toList();
    final pending = _canEdit ? all.where((r) => r.pending).toList() : const <ItemQuote>[];
    int count(String g) => live.where((r) => r.group == g).length;
    final rows = live.where((r) => r.group == _group).toList();
    final q = _q.toLowerCase();
    final hit = q.isEmpty
        ? rows
        : rows
            .where((r) =>
                r.name.toLowerCase().contains(q) ||
                (r.vendor ?? '').toLowerCase().contains(q))
            .toList();
    final shown = _all || q.isNotEmpty ? hit : hit.take(_fold).toList();
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.caption);
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.sell_outlined, color: AppColors.primary),
          const SizedBox(width: 12),
          Expanded(
              child: Text(sw('進貨報價'),
                  style: TextStyle(
                      fontWeight: FontWeight.w600, fontSize: AppType.title))),
          if (live.isNotEmpty)
            Text('${live.length} 項',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ]),
        const SizedBox(height: 4),
        Text(
          error
              ? sw('進貨報價暫時讀不到，下拉可以重新整理')
              : live.isEmpty && hidden.isEmpty
                  ? '尚無報價。拍送貨單後會帶入品項與單價。'
                  : '各品項最近一次的進貨單價',
          style: TextStyle(
              color: AppColors.muted, fontSize: AppType.small, height: 1.45),
        ),
        if (pending.isNotEmpty) ...[
          const SizedBox(height: 12),
          Material(
            key: const Key('quote-pending'),
            color: AppColors.primary.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              onTap: () => _ask(pending),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                // 「選一下」放左邊：右下角的「新增進貨」剛好會蓋住右邊
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('第一次進的 ${pending.length} 項，要放進來嗎？', style: const TextStyle(fontSize: AppType.small, height: 1.4)),
                  const SizedBox(height: 4),
                  Row(children: [
                    Text('選一下', style: TextStyle(color: AppColors.primary, fontSize: AppType.small, fontWeight: AppFont.label)),
                    Icon(Icons.chevron_right, size: 18, color: AppColors.primary),
                  ]),
                ]),
              ),
            ),
          ),
        ],
        if (live.isNotEmpty || hidden.isNotEmpty || _canEdit) ...[
          const SizedBox(height: 12),
          Wrap(runSpacing: 8, children: [
            for (final g in quoteGroupsFor(_kind))
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: SelectChip(
                  label: Text('${g.$2} ${count(g.$1)}'),
                  selected: _group == g.$1,
                  onSelected: (_) => setState(() {
                    _group = g.$1;
                    // 換分區時清掉搜尋字：另一區品項少的時候搜尋欄不會出現，留著會把東西藏起來清不掉（Codex 審查）
                    _q = '';
                    _search.clear();
                    _all = false;
                  }),
                ),
              ),
          ]),
          // 有搜尋字時搜尋欄一定留著：搬走、刪掉、拿掉之後品項變少，也還能清掉搜尋字（Codex 審查）
          if (rows.length > _fold || _q.isNotEmpty) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _search,
              textAlignVertical: TextAlignVertical.center,
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search, size: 20),
                  hintText: '搜尋品項或廠商',
                  isDense: true),
              onChanged: (v) => setState(() => _q = v.trim()),
            ),
          ],
          const SizedBox(height: 12),
          Row(children: [
            Expanded(flex: 7, child: Text('品項', style: muted)),
            Expanded(
                flex: 2,
                child: Text('單位', style: muted, textAlign: TextAlign.center)),
            Expanded(
                flex: 4,
                child: Text('進貨單價', style: muted, textAlign: TextAlign.right)),
          ]),
          const SizedBox(height: 6),
          Divider(height: 1, color: AppColors.line),
          for (final r in shown) _row(r, all),
          if (hit.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(rows.isEmpty ? '這一類還沒有資料' : '沒有符合的品項',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.muted)),
            ),
          if (q.isEmpty && rows.length > _fold)
            Center(
              child: TextButton(
                onPressed: () => setState(() => _all = !_all),
                child: Text(_all ? '收起' : '看全部 ${rows.length} 項'),
              ),
            ),
          if (_canEdit)
            Align(
              alignment: Alignment.centerLeft,
              child: ReadOnlyGate(
                label: '新增品項',
                child: TextButton.icon(
                  onPressed: _add,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text('新增${quoteGroupLabel(_group, _kind)}品項'),
                ),
              ),
            ),
          if (_canEdit && hidden.isNotEmpty) ...[
            Divider(height: 1, color: AppColors.line),
            InkWell(
              onTap: () => setState(() => _showHidden = !_showHidden),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(children: [
                  Expanded(
                    child: Text('已拿掉 ${hidden.length} 項',
                        style: TextStyle(
                            color: AppColors.muted, fontSize: AppType.small)),
                  ),
                  Icon(_showHidden ? Icons.expand_less : Icons.expand_more,
                      color: AppColors.muted, size: 20),
                ]),
              ),
            ),
            if (_showHidden)
              for (final r in hidden)
                Row(children: [
                  Expanded(
                    child: Text(
                        '${r.name}${r.unit == null ? '' : '／${r.unit}'}・${ntd(r.rawPrice)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: AppColors.muted, fontSize: AppType.small)),
                  ),
                  TextButton(
                    onPressed: () => _save(r, r.toList(), '已放回報價表'), // 拿掉之前改過的品名、類別這些照樣留著
                    child: const Text('放回去'),
                  ),
                ]),
          ],
        ],
      ]),
    );
  }

  Widget _row(ItemQuote r, List<ItemQuote> all) {
    final up = r.previous != null && r.price > r.previous!;
    final sub = [
      DateFormat('M/d').format(r.date),
      if ((r.vendor ?? '').trim().isNotEmpty) r.vendor!.trim(),
      if (r.custom) '手動新增' else if (r.manual) '手動改價' else if (r.edited) '已修改',
    ].join('・');
    return InkWell(
      onTap: _canEdit ? () => _edit(r, all) : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Expanded(
              flex: 7,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: AppType.small,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: r.manual || r.custom
                                ? AppColors.primary
                                : AppColors.muted,
                            fontSize: AppType.caption)),
                  ]),
            ),
            Expanded(
              flex: 2,
              child: Text(r.unit ?? '—',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.small)),
            ),
            Expanded(
              flex: 4,
              child:
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(ntd(r.price),
                    style: const TextStyle(
                        fontSize: AppType.body,
                        fontWeight: AppFont.label,
                        fontFeatures: tabular)),
                if (r.previous != null)
                  Text('${up ? '▲' : '▼'} 原 ${ntd(r.previous!)}',
                      style: TextStyle(
                          color: up ? AppColors.warn : AppColors.good,
                          fontSize: AppType.caption,
                          fontFeatures: tabular)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

enum _Act { save, move, hide, restore, delete, merge, split }

class _SheetResult {
  const _SheetResult(this.action, [this.edit, this.other]);
  final _Act action;
  final QuoteEdit? edit;
  final QuoteRef? other; // 併到哪一項、拆開哪個寫法
}

/// 修改一項報價（品名、單位、單價、搬到別的類別；拿掉或還原），或手動新增一項（quote＝null）
class _QuoteEditSheet extends StatefulWidget {
  const _QuoteEditSheet({this.quote, this.group = 'drink', this.storeKind, this.others = const []});
  final ItemQuote? quote;
  final List<ItemQuote> others; // 可以併過去的其他品項
  final String group; // 新增時預設的類別
  final String? storeKind; // 三類的名字照店型叫
  @override
  State<_QuoteEditSheet> createState() => _QuoteEditSheetState();
}

class _QuoteEditSheetState extends State<_QuoteEditSheet> {
  static String _num(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
  late final _name = TextEditingController(text: widget.quote?.name ?? '');
  late final _unit = TextEditingController(text: widget.quote?.unit ?? '');
  late final _price = TextEditingController(text: widget.quote == null ? '' : _num(widget.quote!.price));
  late String _newGroup = widget.group; // 只有新增時用
  String? _error;

  bool get _isNew => widget.quote == null;
  bool get _custom => _isNew || widget.quote!.custom;

  @override
  void dispose() {
    _name.dispose();
    _unit.dispose();
    _price.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final unit = _unit.text.trim();
    final price = double.tryParse(_price.text.trim());
    if (name.isEmpty) return setState(() => _error = '請填品名');
    if (price == null || price < 0) return setState(() => _error = '單價請填數字');
    final q = widget.quote;
    if (_custom) {
      // 手動新增的：每個欄位都照填的存
      final today = bizToday();
      Navigator.pop(
        context,
        _SheetResult(
          _Act.save,
          QuoteEdit(
            key: q?.key ?? 'manual:${const Uuid().v4()}',
            name: name,
            unit: unit.isEmpty ? null : unit,
            unitPrice: round2(price),
            asOf: q?.date ?? today,
            group: q?.group ?? _newGroup,
            manual: true,
          ),
        ),
      );
      return;
    }
    Navigator.pop(
      context,
      _SheetResult(
        _Act.save,
        QuoteEdit(
          key: q!.key,
          // 跟進貨資料一樣的欄位不存（之後進貨資料變了會跟著變）
          name: name == q.rawName ? null : name,
          unit: unit == (q.rawUnit ?? '') ? null : unit,
          unitPrice: round2(price) == q.rawPrice ? null : round2(price),
          asOf: q.date,
          asOfAt: q.at,
          group: q.edit?.group, // 搬過的類別保留
          sameAs: q.edit?.sameAs, // 拆開過的照樣自己一項
        ),
      ),
    );
  }

  /// 其實跟別項是同一樣（讀錯字、寫法不同，自動認不出來的）：自己選要併到哪一項
  Future<void> _merge() async {
    final like = widget.quote!.like?.key;
    final to = await showDialog<ItemQuote>(
      context: context,
      builder: (_) => _PickQuote(
          title: '「${widget.quote!.name}」跟哪一項是同一樣？',
          quotes: [...widget.others.where((q) => q.key == like), ...widget.others.where((q) => q.key != like)]),
    );
    if (to != null && mounted) Navigator.pop(context, _SheetResult(_Act.merge, null, (key: to.key, name: to.name, unit: to.unit)));
  }

  /// 搬到別的類別：其他修改照舊
  void _move(String g) {
    final q = widget.quote!;
    final base = q.edit ?? QuoteEdit(key: q.key, asOf: q.date, asOfAt: q.at);
    Navigator.pop(context, _SheetResult(_Act.move, base.copyWith(group: g)));
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.quote;
    final sub = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_isNew ? '新增品項' : '修改報價', style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700)),
            if (q != null) const SizedBox(height: 4),
            if (q != null && !q.custom)
              Text(
                '進貨資料：${q.rawName}${q.rawUnit == null ? '' : '／${q.rawUnit}'}・${ntd(q.rawPrice)}'
                '（${DateFormat('M/d').format(q.date)}${(q.vendor ?? '').isEmpty ? '' : ' ${q.vendor}'}）',
                style: sub,
              )
            else if (q != null)
              Text('手動新增・${DateFormat('M/d').format(q.date)}${(q.edit?.by ?? '').isEmpty ? '' : '・${q.edit!.by}'}', style: sub),
            const SizedBox(height: 14),
            TextField(
                controller: _name,
                autofocus: _isNew,
                maxLength: 80,
                buildCounter: nameLimitCounter,
                decoration: const InputDecoration(labelText: '品名')),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: TextField(
                    controller: _unit, maxLength: 20, decoration: const InputDecoration(labelText: '單位', counterText: '')),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _price,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  decoration: const InputDecoration(labelText: '進貨單價（元）', prefixText: '\$ '),
                ),
              ),
            ]),
            if (_isNew) ...[
              const SizedBox(height: 14),
              Text('類別', style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, children: [
                for (final g in quoteGroupsFor(widget.storeKind))
                  SelectChip(label: Text(g.$2), selected: _newGroup == g.$1, onSelected: (_) => setState(() => _newGroup = g.$1)),
              ]),
            ],
            const SizedBox(height: 6),
            Text(
                _error ??
                    (_custom ? '進貨不會覆蓋手動新增的品項。' : '下次進貨時會更新單價。'),
                style: TextStyle(color: _error == null ? AppColors.muted : AppColors.bad, fontSize: AppType.small, height: 1.45)),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _save,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              child: Text(_isNew ? '新增' : '儲存'),
            ),
            if (q != null) ...[
              const SizedBox(height: 18),
              Text('搬到其他類別（現在在${quoteGroupLabel(q.group, widget.storeKind)}）', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 8),
              Row(children: [
                for (final g in quoteGroupsFor(widget.storeKind).where((g) => g.$1 != q.group)) ...[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _move(g.$1),
                      icon: const Icon(Icons.drive_file_move_outline, size: 18),
                      label: Text('搬到${g.$2}'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                    ),
                  ),
                  if (g != quoteGroupsFor(widget.storeKind).where((g) => g.$1 != q.group).last) const SizedBox(width: 10),
                ],
              ]),
              if (q.also.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text('這些寫法也算這一項', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                for (final a in q.also)
                  Row(children: [
                    Expanded(child: Text('${a.name}${a.unit == null || a.unit == q.unit ? '' : '／${a.unit}'}', style: const TextStyle(fontSize: AppType.small))),
                    TextButton(
                      key: Key('quote-split-${a.key}'),
                      onPressed: () => Navigator.pop(context, _SheetResult(_Act.split, null, a)),
                      child: const Text('拆開'),
                    ),
                  ]),
              ],
              if (!q.custom && widget.others.isNotEmpty) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('quote-merge'),
                    onPressed: _merge,
                    icon: const Icon(Icons.call_merge, size: 18),
                    label: const Text('跟別項是同一樣，併過去'),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Row(children: [
                if (!q.custom && q.edited)
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context, const _SheetResult(_Act.restore)),
                      child: const Text('還原成進貨資料'),
                    ),
                  ),
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(
                        context,
                        _SheetResult(q.custom ? _Act.delete : _Act.hide)),
                    child: Text(q.custom ? '刪除這一項' : '從報價表拿掉', style: TextStyle(color: AppColors.bad)),
                  ),
                ),
              ]),
            ],
          ]),
        ),
      ),
    );
  }
}

/// 選一項：很像的排最前面，可以打字找
class _PickQuote extends StatefulWidget {
  const _PickQuote({required this.title, required this.quotes});
  final String title;
  final List<ItemQuote> quotes;
  @override
  State<_PickQuote> createState() => _PickQuoteState();
}

class _PickQuoteState extends State<_PickQuote> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final hit = [for (final q in widget.quotes) if (_q.isEmpty || q.name.toLowerCase().contains(_q)) q];
    return AlertDialog(
      title: Text(widget.title, style: const TextStyle(fontSize: AppType.title)),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      content: SizedBox(
        width: 420,
        height: 360,
        child: Column(children: [
          TextField(
            key: const Key('quote-pick-search'),
            textAlignVertical: TextAlignVertical.center,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search, size: 20), hintText: '搜尋品項', isDense: true),
            onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
          ),
          Expanded(
            child: hit.isEmpty
                ? Center(child: Text('沒有符合的品項', style: TextStyle(color: AppColors.muted)))
                : ListView.builder(
                    itemCount: hit.length,
                    itemBuilder: (_, i) => ListTile(
                      key: Key('quote-pick-${hit[i].key}'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(hit[i].name, style: const TextStyle(fontSize: AppType.small)),
                      trailing: Text(ntd(hit[i].price), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                      onTap: () => Navigator.pop(context, hit[i]),
                    ),
                  ),
          ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消'))],
    );
  }
}
