// 第一次進的品項，要不要放進進貨報價（老闆 2026-12-27）：
// 存好進貨後問一次；沒選的留在進貨報價最上面的「待確認」，老闆、店長之後再選。選過就記住，不再問。
import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/purchase_items_math.dart';
import '../data/repository.dart' show StaleWrite, friendlyError;
import '../data/saas_words.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/format.dart';
import '../widgets/read_only.dart';

enum _Pick { add, same, hide }

/// 一項一項選：加入、同一樣（有很像的才出現）、不用。按了馬上存，再按一次同一顆＝還沒決定
class QuoteAskList extends StatefulWidget {
  const QuoteAskList({super.key, required this.storeId, required this.items, required this.onStale, this.fold, this.onSaved, this.onLeft});
  final String storeId;
  final List<ItemQuote> items;
  final ValueChanged<String> onStale; // 別台剛改過、這次沒有存：說原因，換成最新的
  final int? fold; // 超過幾項先收起來
  final VoidCallback? onSaved;
  final ValueChanged<int>? onLeft; // 還有幾項沒選
  @override
  State<QuoteAskList> createState() => _QuoteAskListState();
}

class _QuoteAskListState extends State<QuoteAskList> {
  // 選過的留在原地（標出選了什麼），不會一按就換下一項遞補上來，手指下面突然變成別的東西
  late final _shown = {for (final q in widget.items) q.key: q};
  final _picked = <String, _Pick>{};
  final _names = <String, String>{}; // 順手改的品名
  final _seen = <String, String?>{}; // 在這裡存過的那幾列現在的版本（改選別的、反悔要帶）
  final _busy = <String>{};
  final _resting = <String>{}; // 剛選好、剛展開的那幾項：半秒內再按不算，連按兩下才不會變成反悔、按到別項
  Timer? _rest;
  (String, String)? _failed; // 哪一項沒存到、為什麼（提示條會被面板蓋住，寫在那一項下面）
  bool _all = false;

  List<ItemQuote> get _left => [for (final q in _shown.values) if (!_picked.containsKey(q.key)) q];

  @override
  void didUpdateWidget(QuoteAskList old) {
    super.didUpdateWidget(old);
    final now = {for (final q in widget.items) q.key: q};
    // 別台已經選好的拿掉；新出現的接在後面；這裡選過的留著
    _shown.removeWhere((k, _) => !now.containsKey(k) && !_picked.containsKey(k) && !_busy.contains(k));
    for (final q in now.values) {
      _shown[q.key] = q;
    }
  }

  void _pause(Iterable<String> keys) {
    _resting.addAll(keys);
    _rest?.cancel();
    _rest = Timer(const Duration(milliseconds: 500), _resting.clear);
  }

  @override
  void dispose() {
    _rest?.cancel();
    super.dispose();
  }

  Future<void> _save(List<(ItemQuote, _Pick?)> picks, {String? name}) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    final repo = AppScope.of(context).repo, id = widget.storeId;
    final keys = {for (final (q, _) in picks) q.key};
    if (_busy.any(keys.contains)) return;
    setState(() {
      _busy.addAll(keys);
      _failed = null;
    });
    try {
      final gone = [for (final (q, p) in picks) if (p == null) ...q.keys]; // 反悔：當成還沒決定
      final now = await repo.savePurchaseQuoteEdits(id, [
        for (final (q, p) in picks)
          ...switch (p) {
            null => const [],
            _Pick.add => q.toList(name: name ?? _names[q.key]),
            _Pick.same => q.toMerge(q.like!.key),
            _Pick.hide => q.toHide(),
          },
      ], gone: gone, seen: {for (final (q, _) in picks) ...q.seen, ..._seen});
      _seen.addAll({for (final k in gone) k: null, ...now});
      if (!mounted) return;
      _pause(keys);
      setState(() {
        for (final (q, p) in picks) {
          p == null ? _picked.remove(q.key) : _picked[q.key] = p;
          if (name != null) _names[q.key] = name;
        }
      });
      widget.onLeft?.call(_left.length);
      widget.onSaved?.call();
    } on StaleWrite catch (e) {
      if (mounted) widget.onStale(friendlyError(e));
    } catch (e) {
      if (mounted) setState(() => _failed = (keys.first, friendlyError(e)));
    } finally {
      if (mounted) setState(() => _busy.removeAll(keys));
    }
  }

  Future<void> _rename(ItemQuote q) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    final name = await showDialog<String>(context: context, builder: (_) => _RenameDialog(name: _names[q.key] ?? q.name));
    if (name == null || name.isEmpty || !mounted) return;
    await _save([(q, _Pick.add)], name: name);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _shown.values.toList(), left = _left;
    final fold = widget.fold, folded = fold != null && !_all && rows.length > fold;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // 選到剩一兩項也留著這一列：拿掉的話下面整排往上移，連按兩下會按到別項
      if (rows.length >= 3)
        Row(children: [
          Expanded(child: Text(left.isEmpty ? '都選好了' : '剩下 ${left.length} 項', style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
          for (final (key, label, pick) in const [('quote-ask-all', '全部加入', _Pick.add), ('quote-ask-none', '全部不用', _Pick.hide)])
            TextButton(
              key: Key(key),
              style: pick == _Pick.add ? null : TextButton.styleFrom(foregroundColor: AppColors.text),
              onPressed: left.isEmpty ? null : () => _save([for (final q in left) (q, pick)]),
              child: Text(label),
            ),
        ]),
      for (final q in folded ? rows.take(fold) : rows) _row(q),
      if (folded)
        TextButton(
          key: const Key('quote-ask-more'),
          onPressed: () => setState(() {
            _all = true;
            _pause([for (final q in rows.skip(fold)) q.key]);
          }),
          child: Text('看其他 ${rows.length - fold} 項'),
        ),
    ]);
  }

  Widget _row(ItemQuote q) {
    final picked = _picked[q.key], busy = _busy.contains(q.key);
    final name = _names[q.key] ?? q.name;
    final sub = [
      if ((q.vendor ?? '').trim().isNotEmpty) q.vendor!.trim(),
      '${q.unit ?? ''}${q.unit == null ? '' : '・'}${ntd(q.price)}',
    ].join('・');
    Widget button(_Pick p, String label) {
      final on = picked == p;
      return Expanded(
        child: Semantics(
          selected: on,
          child: OutlinedButton(
            key: Key('quote-ask-${p.name}-${q.key}'),
            onPressed: busy
                ? null
                : () {
                    if (!_resting.contains(q.key)) _save([(q, on ? null : p)]);
                  },
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(44),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              backgroundColor: on ? AppColors.primary : null,
              foregroundColor: on ? AppColors.onPrimary : AppColors.text,
              side: BorderSide(color: on ? AppColors.primary : AppColors.line),
            ),
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.only(top: 12, bottom: 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: const TextStyle(fontSize: AppType.body, fontWeight: AppFont.label)),
              const SizedBox(height: 2),
              Text(sub, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              if (q.like != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text('跟「${q.like!.name}」很像', style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
                ),
            ]),
          ),
          IconButton(
            key: Key('quote-ask-rename-${q.key}'),
            tooltip: '改品名',
            onPressed: busy ? null : () => _rename(q),
            icon: Icon(Icons.edit_outlined, size: 20, color: AppColors.muted),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          if (q.like != null) ...[button(_Pick.same, '同一樣'), const SizedBox(width: 8)],
          button(_Pick.add, q.like == null ? '加入' : '是新的'),
          const SizedBox(width: 8),
          button(_Pick.hide, '不用'),
        ]),
        if (_failed case (final k, final why) when k == q.key)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text(why, style: TextStyle(color: AppColors.bad, fontSize: AppType.small))),
      ]),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.name});
  final String name;
  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _name = TextEditingController(text: widget.name);
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, _name.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('改品名'),
        content: TextField(
          key: const Key('quote-ask-name'),
          controller: _name,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(labelText: '品名', counterText: '', helperText: '之後同一樣東西都用這個名字'),
          onSubmitted: (_) => _done(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(key: const Key('quote-ask-name-ok'), onPressed: _done, child: const Text('改好並加入')),
        ],
      );
}

/// 存好進貨後問一次。updated：以前進過、單價已經更新的項數；unread：看不清楚、沒放進報價的項數
Future<void> showQuoteAsk(BuildContext context, {required String storeId, required List<ItemQuote> items, int updated = 0, int unread = 0}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.card,
      builder: (_) => _QuoteAskSheet(storeId: storeId, items: items, updated: updated, unread: unread),
    );

class _QuoteAskSheet extends StatefulWidget {
  const _QuoteAskSheet({required this.storeId, required this.items, required this.updated, required this.unread});
  final String storeId;
  final List<ItemQuote> items;
  final int updated, unread;
  @override
  State<_QuoteAskSheet> createState() => _QuoteAskSheetState();
}

class _QuoteAskSheetState extends State<_QuoteAskSheet> {
  late int _left = widget.items.length;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.86),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('有 ${widget.items.length} 項第一次進', style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(sw('要放進進貨報價嗎？選過就記住，以後不再問。'), style: muted),
            ]),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                QuoteAskList(
                  storeId: widget.storeId,
                  items: widget.items,
                  onLeft: (n) => setState(() => _left = n),
                  onStale: (why) {
                    showMessage(context, sw('$why。剩下的到進貨報價最上面選'), error: true);
                    Navigator.pop(context); // 面板會蓋住提示；那邊讀到的是最新的
                  },
                ),
                if (widget.updated > 0 || widget.unread > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 8),
                    child: Text(
                      [
                        if (widget.updated > 0) '另外 ${widget.updated} 項以前進過，單價已更新。',
                        if (widget.unread > 0) '${widget.unread} 項看不清楚，沒有放進報價。',
                      ].join('\n'),
                      style: muted,
                    ),
                  ),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: _left == 0
                ? FilledButton(
                    key: const Key('quote-ask-done'),
                    onPressed: () => Navigator.pop(context),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    child: const Text('完成'),
                  )
                : OutlinedButton(
                    key: const Key('quote-ask-later'),
                    onPressed: () => Navigator.pop(context),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    child: Text(_left == widget.items.length ? '晚點再選' : '剩下 $_left 項晚點再選'),
                  ),
          ),
        ]),
      ),
    );
  }
}
