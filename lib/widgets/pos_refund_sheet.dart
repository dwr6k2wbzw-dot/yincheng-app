// 退款（ops 0368，測試報告 E-23）：整張退，或只退其中幾樣、選幾份；錢可以照原本付的方式退，也可以改拿現金退。
// 只有老闆、店長（資料庫也擋）。
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../data/pos.dart';
import '../data/repository.dart';
import '../theme.dart';
import 'common.dart';
import 'pos_format.dart';

/// [items] null＝整張（剩下的全部退）；[from] null＝照原本付的方式退
typedef PosRefundPick = ({List<PosRefundItem>? items, String reason, String? from});

/// 照選的退，回退好之後要說的那一句；[already]＝剛剛已經有人整張退過了，這次沒做事。
/// 帶畫面上看到已經退了多少：別台剛退過、或上一次其實有退成功，資料庫就不會再退一次
Future<({String text, bool already})> refundPosOrder(Repository repo, PosOrder o, PosRefundPick p) async {
  final r = await repo.posRefundOrder(o.id, items: p.items, reason: p.reason, from: p.from, seenRefunded: o.refunded, requestId: const Uuid().v4());
  if (r.already) return (text: '第 ${o.number} 號剛剛已經有人退款了，這次沒有再退', already: true);
  final ways = posPartsByMethod(r.pays);
  return (
    text: r.amount == 0 || ways.isEmpty
        ? '第 ${o.number} 號退款了'
        : ways.length > 1
            ? '第 ${o.number} 號退款：${posPartsText(ways)}'
            : '第 ${o.number} 號退了 ${ntd(r.amount)}，${ways.first.method == 'cash' ? '請拿現金給客人' : '記得從${posPayText(ways.first.method)}退給客人'}',
    already: false,
  );
}

Future<PosRefundPick?> showPosRefundSheet(BuildContext context, PosOrder o, {List<PosOrder> addOns = const []}) => showModalBottomSheet<PosRefundPick>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PosRefundSheet(order: o, addOns: addOns),
    );

class PosRefundSheet extends StatefulWidget {
  const PosRefundSheet({super.key, required this.order, this.addOns = const []});
  final PosOrder order;
  final List<PosOrder> addOns;
  @override
  State<PosRefundSheet> createState() => _PosRefundSheetState();
}

class _PosRefundSheetState extends State<PosRefundSheet> {
  PosOrder get _o => widget.order;
  bool _whole = true;
  final Map<String, int> _pick = {}; // 哪一行退幾份
  String? _from;
  bool _fromPicked = false;
  final _reason = TextEditingController();
  String? _err;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  List<PosOrderLine> get _left => [for (final l in _o.lines) if (l.leftQty > 0) l];

  /// 每一樣都選了、份數也都到底＝就是整張
  bool get _all => _whole || _left.every((l) => _pick[l.id] == l.leftQty);
  int get _amount => _all ? _o.total - _o.refunded : _left.fold(0, (s, l) => s + (_pick[l.id] == null ? 0 : posRefundOf(l, _pick[l.id]!)));

  void _set(PosOrderLine l, int n) => setState(() {
        if (n <= 0) {
          _pick.remove(l.id);
        } else {
          _pick[l.id] = n;
        }
        _err = null;
      });

  void _go() {
    if (!_whole && _pick.isEmpty) return setState(() => _err = '請先選要退哪幾樣');
    final reason = _reason.text.trim();
    if (reason.isEmpty) return setState(() => _err = '請寫原因');
    final ways = posRefundWays(_o, whole: _all);
    Navigator.pop<PosRefundPick>(context, (
      items: _all ? null : [for (final e in _pick.entries) (id: e.key, qty: e.value)],
      reason: reason,
      from: _fromPicked && ways.any((w) => w.from == _from) ? _from : ways.first.from,
    ));
  }

  Widget _line(PosOrderLine l) {
    final n = _pick[l.id] ?? 0;
    return InkWell(
      key: Key('pos-refund-line-${l.id}'),
      onTap: () => _set(l, n > 0 ? 0 : l.leftQty),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Checkbox(value: n > 0, onChanged: (v) => _set(l, v == true ? l.leftQty : 0)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.name),
              if (l.options.isNotEmpty) Text(l.optionText, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
          // 一樣好幾份：退幾份
          if (n > 0 && l.leftQty > 1) ...[
            IconButton(key: Key('pos-refund-less-${l.id}'), tooltip: '少退一份', onPressed: n > 1 ? () => _set(l, n - 1) : null, icon: const Icon(Icons.remove)),
            Text('$n', style: const TextStyle(fontWeight: AppFont.figure, fontSize: AppType.title)),
            IconButton(key: Key('pos-refund-add-${l.id}'), tooltip: '多退一份', onPressed: n < l.leftQty ? () => _set(l, n + 1) : null, icon: const Icon(Icons.add)),
          ],
          SizedBox(
            width: 72,
            child: Text(n > 0 ? ntd(posRefundOf(l, n)) : '× ${l.leftQty}',
                textAlign: TextAlign.right, style: TextStyle(color: n > 0 ? null : AppColors.muted, fontFeatures: tabular)),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final o = _o, muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);
    final ways = posRefundWays(o, whole: _all);
    final from = _fromPicked && ways.any((w) => w.from == _from) ? _from : ways.first.from;
    final many = _left.fold<int>(0, (s, l) => s + l.leftQty) > 1;
    final quick = _all
        ? [if (o.source == 'qr') ...['賣完了', '要打烊了'], '客人不要了', '點錯了', if (o.source != 'qr') '賣完了', '重複點單']
        : const ['賣完了', '客人不要了', '點錯了', '做錯了'];
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        SheetTitle('退款・第 ${o.number} 號'),
        Text(posRefundIdentity(o), key: const Key('pos-cancel-identity'), style: muted),
        Text('${o.payText}${o.refunded > 0 ? '，已經退過 ${ntd(o.refunded)}' : ''}', key: const Key('pos-refund-paid')),
        if (many) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            SelectChip(
                key: const Key('pos-refund-whole'),
                large: true,
                label: Text(o.refunded > 0 ? '剩下的全部退' : '整張退'),
                selected: _whole,
                onSelected: (_) => setState(() => _whole = true)),
            SelectChip(
                key: const Key('pos-refund-some'), large: true, label: const Text('只退幾樣'), selected: !_whole, onSelected: (_) => setState(() => _whole = false)),
          ]),
        ],
        const SizedBox(height: 8),
        if (_whole)
          for (final l in _left) Text('${l.name}${l.options.isEmpty ? '' : '（${l.optionText}）'} × ${l.leftQty}')
        else
          for (final l in _left) _line(l),
        const SizedBox(height: 14),
        // 錢從哪裡退：現金收的只有一種，寫清楚就好
        if (ways.length == 1)
          Text(ways.first.label, key: const Key('pos-refund-way'), style: TextStyle(color: AppColors.muted))
        else
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final w in ways)
              SelectChip(
                key: Key('pos-refund-from-${w.from ?? 'same'}'),
                large: true,
                label: Text(w.label),
                selected: from == w.from,
                onSelected: (_) => setState(() {
                  _from = w.from;
                  _fromPicked = true;
                }),
              ),
          ]),
        if (_amount > 0 && from == 'cash' && o.payMethod != 'cash')
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('從收銀機拿 ${ntd(_amount)} 給客人，打烊點現金會自動扣掉。', style: muted),
          ),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final q in quick)
            SelectChip(
                label: Text(q),
                selected: _reason.text == q,
                onSelected: (_) => setState(() {
                      _reason.text = q;
                      _err = null;
                    })),
        ]),
        const SizedBox(height: 8),
        TextField(
          key: const Key('pos-cancel-reason'),
          controller: _reason,
          maxLength: 60,
          decoration: InputDecoration(labelText: '原因', errorText: _err),
          onChanged: (_) => setState(() => _err = null),
        ),
        // 有追加單：退這張不會一起退，講清楚（GPT 第二輪 P1-05）
        if (_all && widget.addOns.isNotEmpty)
          Padding(
            key: const Key('pos-cancel-addons'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('這張有追加單：${widget.addOns.map((a) => '第 ${a.number} 號（${a.payText}）').join('、')}。退這張不會一起退，要的話另外退。',
                style: TextStyle(color: AppColors.warn)),
          ),
        if (o.source == 'qr')
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
                !_all
                    ? '客人的點餐頁會寫退了哪幾樣，不會寫這個原因。'
                    : const ['賣完了', '要打烊了', '重複點單'].contains(_reason.text.trim())
                        ? '客人的點餐頁會寫「${_reason.text.trim()}」。'
                        : '客人的點餐頁只會寫「店家取消了」，不會寫這個原因。',
                key: const Key('pos-cancel-told'),
                style: muted),
          ),
        FilledButton(
          key: const Key('pos-cancel-go'),
          style: FilledButton.styleFrom(backgroundColor: AppColors.bad, minimumSize: const Size.fromHeight(52)),
          onPressed: _go,
          child: Text(!_whole && _pick.isEmpty ? '選要退哪幾樣' : '退款 ${ntd(_amount)}'),
        ),
        if (o.refunded == 0) ...[
          const SizedBox(height: 8),
          Text('只是付款方式按錯？不用退款，到「⋯」選「改付款方式」。', style: muted),
        ],
      ]),
    );
  }
}
