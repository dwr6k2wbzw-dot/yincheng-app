import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/purchase_items_math.dart' show QuoteLine;
import '../data/repository.dart';
import '../data/store_docs.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'store_doc_detail_screen.dart';

/// 比價（ops 0176）：報價單上同一個品項，各家多少錢，對照最近一次實際進貨的單價。
/// 進貨價格只有看得到進貨的人才有（兼職沒有，就只比報價單）。
class StoreDocCompareScreen extends StatefulWidget {
  const StoreDocCompareScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<StoreDocCompareScreen> createState() => _StoreDocCompareScreenState();
}

class _StoreDocCompareScreenState extends State<StoreDocCompareScreen> {
  List<QuoteCompare>? _rows;
  String? _error;
  bool _started = false;
  bool _onlyOverpay = false;

  Repository get _repo => AppScope.of(context).repo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    final store = widget.membership.storeId;
    try {
      final r = await Future.wait(
          [_repo.storeDocs(store), _repo.storeDocQuoteItems(store)]);
      // 進貨價格：看不到進貨的人（兼職）讀不到，就只比報價單
      List<QuoteLine> lines = const [];
      if (!widget.membership.isPartTime) {
        try {
          lines = await _repo.purchaseQuoteLines(store);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _rows = compareQuotes(
            r[1] as List<DocQuoteItem>, r[0] as List<StoreDoc>, lines);
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  static final _money = NumberFormat('#,##0.##');

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final shown = rows == null
        ? const <QuoteCompare>[]
        : [
            for (final r in rows)
              if (!_onlyOverpay || r.overpay > 0) r
          ];
    final overCount = rows?.where((r) => r.overpay > 0).length ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('比價')),
      body: _error != null && rows == null
          ? ErrorView(message: _error!, onRetry: _load)
          : rows == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                    children: [
                      InfoLine(
                        icon: Icons.info_outline,
                        text: '報價單上的價格，對照最近一次實際進貨',
                        detail: '同一個品項各家報價由便宜到貴排；「最近進貨」是進貨紀錄裡最後一次的單價。'
                            '品名照文字比對，容量寫法不同可能對不起來；報價單的品項可以在文件裡修改。',
                      ),
                      if (overCount > 0) ...[
                        const SizedBox(height: 4),
                        Wrap(spacing: 8, children: [
                          SelectChip(
                              label: const Text('全部'),
                              selected: !_onlyOverpay,
                              onSelected: (_) =>
                                  setState(() => _onlyOverpay = false)),
                          SelectChip(
                              label: Text('進貨比報價貴（$overCount）'),
                              selected: _onlyOverpay,
                              onSelected: (_) =>
                                  setState(() => _onlyOverpay = true)),
                        ]),
                      ],
                      const SizedBox(height: 8),
                      if (rows.isEmpty)
                        SectionCard(
                          child: Text('報價單還沒有讀到品項。上傳報價單後，AI 會把品項和單價讀出來，這裡就能比價。',
                              style: TextStyle(
                                  color: AppColors.muted,
                                  fontSize: AppType.small,
                                  height: 1.5)),
                        ),
                      for (final r in shown) ...[
                        _CompareCard(
                            row: r,
                            money: _money,
                            onDoc: (id) => Navigator.of(context).push(
                                MaterialPageRoute(
                                    builder: (_) => StoreDocDetailScreen(
                                        membership: widget.membership,
                                        docId: id)))),
                        const SizedBox(height: 12),
                      ],
                    ],
                  ),
                ),
    );
  }
}

class _CompareCard extends StatelessWidget {
  const _CompareCard(
      {required this.row, required this.money, required this.onDoc});
  final QuoteCompare row;
  final NumberFormat money;
  final ValueChanged<String> onDoc;
  @override
  Widget build(BuildContext context) {
    final cheapest = row.offers.where((o) => !o.fromPurchase).firstOrNull;
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
              child: Text(row.name,
                  style: const TextStyle(
                      fontSize: AppType.title, fontWeight: AppFont.heading))),
          if (row.overpay > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                  color: AppColors.warn.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppRadius.xs)),
              child: Text('進貨貴 ${money.format(row.overpay)}',
                  style: TextStyle(
                      color: AppColors.warn,
                      fontSize: AppType.caption,
                      fontWeight: AppFont.label)),
            ),
        ]),
        const SizedBox(height: 6),
        for (final o in row.offers)
          InkWell(
            onTap: o.docId == null ? null : () => onDoc(o.docId!),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Icon(
                    o.fromPurchase
                        ? Icons.receipt_long_outlined
                        : Icons.request_quote_outlined,
                    size: 18,
                    color: o == cheapest ? AppColors.primary : AppColors.muted),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(o.vendor,
                            style: TextStyle(
                                fontSize: AppType.body,
                                fontWeight: o == cheapest
                                    ? AppFont.label
                                    : FontWeight.w400)),
                        Text(
                          o.fromPurchase
                              ? '最近進貨・${DateFormat('M/d').format(o.date!)}'
                              : (o.docTitle ?? '報價單'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: AppColors.muted,
                              fontSize: AppType.caption),
                        ),
                      ]),
                ),
                if (o == cheapest &&
                    row.offers.where((x) => !x.fromPurchase).length > 1) ...[
                  Text('最便宜',
                      style: TextStyle(
                          color: AppColors.primary,
                          fontSize: AppType.caption,
                          fontWeight: AppFont.label)),
                  const SizedBox(width: 8),
                ],
                Text(
                    '${money.format(o.price)}${o.unit == null ? '' : ' / ${o.unit}'}',
                    style: TextStyle(
                        fontSize: AppType.body,
                        fontWeight: AppFont.figure,
                        color: o == cheapest ? AppColors.primary : null)),
              ]),
            ),
          ),
      ]),
    );
  }
}
