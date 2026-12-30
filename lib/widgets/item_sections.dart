import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/models.dart';
import '../data/repository.dart' show friendlyError;
import '../data/store_features.dart';
import '../theme.dart';
import 'format.dart';
import 'retry_online.dart';
import 'revenue_colors.dart';

/// 審查 P2：鎖帳月份的品項沒有含服務費金額（ops 0101 不回填）。只要有一項沒有，整份都改用原價、
/// 標「原價／尚未分攤」，不讓同一張卡混到兩種算法；全部都有才用含服務費。
({List<ItemSale> items, bool net}) pricedItems(List<ItemSale> xs) {
  if (xs.every((x) => x.net)) return (items: xs, net: true);
  final list = [for (final x in xs) x.atListPrice()]
    ..sort((a, b) {
      final c = b.amount.compareTo(a.amount);
      return c != 0 ? c : a.name.compareTo(b.name);
    });
  return (items: list, net: false);
}

/// 金額說明：含服務費／原價（尚未分攤）
String priceLabel(bool net) => net ? '含服務費' : '原價／尚未分攤';

/// 每日營收卡片裡的品項銷售（老闆 2026-11-11；11-13 分酒水／餐食兩區、金額含服務費）：
/// 每區小計＝上面的酒水／餐食（ops 0101 分配，分毫不差），各自前 3 名，點「全部」展開。
/// 鎖帳月份沒有分攤的日子改顯示原價，標「品項銷售・原價／尚未分攤」。
class DayItemsBlock extends StatelessWidget {
  const DayItemsBlock({super.key, required this.items, this.coffee = false});
  final List<ItemSale> items;
  final bool coffee;

  @override
  Widget build(BuildContext context) {
    final p = pricedItems(items);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Divider(height: 1, color: AppColors.muted.withValues(alpha: 0.18)),
        const SizedBox(height: 10),
        Text('品項銷售・${priceLabel(p.net)}',
            style: TextStyle(color: p.net ? AppColors.muted : AppColors.warn, fontSize: AppType.caption, letterSpacing: 1.2)),
        ItemSections(items: p.items, top: 3, coffee: coffee),
      ]),
    );
  }
}

/// 品項分「酒水」「餐食」兩區：每區標題列有小計與份數，區內依金額排序，前 [top] 名、可展開全部。
/// 每日營收卡片與「當月銷售品項累計」共用。
class ItemSections extends StatelessWidget {
  const ItemSections({super.key, required this.items, this.top = 3, this.coffee = false});
  final List<ItemSale> items;
  final int top;

  /// iCHEF 已經含咖啡（ops 0388）：營收的「酒水」扣掉了咖啡，這裡的品項沒有，標題寫清楚小計才對得上
  final bool coffee;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final drink in [true, false])
          if (items.any((x) => x.isDrink == drink))
            _ItemSection(
                key: ValueKey(drink),
                title: !drink ? '餐食' : coffee ? '酒水＋咖啡' : '酒水',
                color: drink ? AppColors.primary : ramenColor,
                items: [for (final x in items) if (x.isDrink == drink) x],
                top: top),
      ]);
}

class _ItemSection extends StatefulWidget {
  const _ItemSection({super.key, required this.title, required this.color, required this.items, required this.top});
  final String title;
  final Color color;
  final List<ItemSale> items;
  final int top;
  @override
  State<_ItemSection> createState() => _ItemSectionState();
}

class _ItemSectionState extends State<_ItemSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final list = widget.items;
    final shown = _open ? list : list.take(widget.top).toList();
    final qty = list.fold<double>(0, (a, x) => a + x.qty);
    // 以分加總（不用浮點直接加），小計＝畫面上各列金額的和
    final total = list.fold<int>(0, (a, x) => a + (x.amount * 100).round()) / 100;
    const num = [FontFeature.tabularFigures()];
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.circle, size: 8, color: widget.color),
          const SizedBox(width: 6),
          Text(widget.title, style: const TextStyle(fontSize: AppType.small, fontWeight: FontWeight.w600)),
          const SizedBox(width: 6),
          Text('${list.length} 項・${_n(qty)} 份', style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
          const Spacer(),
          Text('小計 ${ntdExact(total)}',
              style: const TextStyle(fontSize: AppType.small, fontWeight: FontWeight.w600, fontFeatures: num)),
        ]),
        const SizedBox(height: 4),
        for (var i = 0; i < shown.length; i++) _row(i + 1, shown[i]),
        if (list.length > widget.top)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 6),
                  minimumSize: const Size(44, 40),
                  foregroundColor: AppColors.muted),
              onPressed: () => setState(() => _open = !_open),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_open ? '收起' : '全部 ${list.length} 項', style: const TextStyle(fontSize: AppType.small)),
                const SizedBox(width: 2),
                Icon(_open ? Icons.expand_less : Icons.expand_more, size: 18),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _row(int rank, ItemSale x) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          SizedBox(
            width: 22,
            child: Text('$rank',
                style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.caption,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ),
          Expanded(
            child: Text(x.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: AppType.small)),
          ),
          Text('× ${_n(x.qty)}',
              style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                  fontFeatures: const [FontFeature.tabularFigures()])),
          SizedBox(
            width: 84,
            child: Text(ntdExact(x.amount),
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: AppType.small, fontFeatures: [FontFeature.tabularFigures()])),
          ),
        ]),
      );
}

String _n(double v) => v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);

/// 當月銷售品項累計（老闆 2026-11-13）：當月到昨天、含服務費，分酒水／餐食兩區；
/// 沒有 iCHEF 資料（但有收入）的日子用警告色列出「未計入」。卡片外框由營收頁的 SectionCard 包。
class MonthItemsCard extends StatelessWidget {
  const MonthItemsCard(
      {super.key, required this.month, required this.items, required this.ichefDays, this.missing = const [], this.coffee = false});
  final DateTime month;
  final List<ItemSale> items;
  final Set<DateTime> ichefDays;
  final List<DateTime> missing;
  final bool coffee;

  /// 當月、在今天之前、有收入、但沒有 iCHEF 資料的營業日
  static List<DateTime> missingDays(List<RevenueEntry> entries, Set<DateTime> ichef, DateTime month, DateTime today) => [
        for (final e in entries)
          if (e.bizDate.year == month.year &&
              e.bizDate.month == month.month &&
              e.bizDate.isBefore(today) &&
              e.received > 0 &&
              !ichef.contains(DateTime(e.bizDate.year, e.bizDate.month, e.bizDate.day)))
            DateTime(e.bizDate.year, e.bizDate.month, e.bizDate.day)
      ]..sort();

  /// 11/1、11/2、11/3、11/5 → 11/1～11/3、11/5
  static String ranges(List<DateTime> ds) {
    if (ds.isEmpty) return '';
    final f = DateFormat('M/d');
    final out = <String>[];
    var start = ds.first, prev = ds.first;
    for (final d in [...ds.skip(1), null]) {
      if (d != null && d.difference(prev).inDays == 1) {
        prev = d;
        continue;
      }
      out.add(start == prev ? f.format(start) : '${f.format(start)}～${f.format(prev)}');
      if (d != null) start = prev = d;
    }
    return out.join('、');
  }

  @override
  Widget build(BuildContext context) {
    final days = ichefDays.where((d) => d.year == month.year && d.month == month.month).toList()..sort();
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small);
    final p = pricedItems(items);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${month.month} 月銷售品項累計', style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(
              'iCHEF ${days.length} 天${days.isEmpty ? '' : '・到 ${DateFormat('M/d').format(days.last)}'}'
              '・金額${priceLabel(p.net)}・每天早上更新',
              style: muted),
          if (!p.net) ...[
            const SizedBox(height: 4),
            Text('有日子沒有分攤服務費（已鎖帳的月份不回填），整張卡改用原價，小計跟每日營收的酒水／餐食對不上',
                style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          ],
          if (missing.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('未計入（那天沒有 iCHEF 資料）：${ranges(missing)}',
                style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          ],
          ItemSections(items: p.items, top: 5, coffee: coffee),
        ]);
  }
}

/// 月累計載入器（營收頁傳 repo.monthItemSales；測試傳假的）
typedef MonthItemsLoader = Future<List<ItemSale>> Function(String storeId, DateTime month);

/// 營收頁的「當月銷售品項累計」區塊（審查 P2）：
/// 店家、[version]（營收頁每次下拉更新／存檔後 +1）或月份（跨月）一變就重新查詢；
/// 查詢失敗顯示錯誤和「重試」，不再當成沒有資料。外框由 [wrap] 包（營收頁傳 SectionCard）。
class MonthItemsSection extends StatefulWidget {
  const MonthItemsSection({
    super.key,
    required this.storeId,
    required this.version,
    required this.load,
    required this.entries,
    required this.ichef,
    this.month,
    this.today,
    this.wrap,
  });
  final String storeId;
  final int version;
  final MonthItemsLoader load;
  final List<RevenueEntry> entries;
  final Set<DateTime> ichef;

  /// 要看的月份（營收頁 ◀ ▶ 切換，老闆 2026-11-25）；沒給就是到昨天為止的月份
  final DateTime? month;

  /// 營業日的今天（測試可指定；預設 bizToday()）
  final DateTime Function()? today;
  final Widget Function(Widget child)? wrap;

  @override
  State<MonthItemsSection> createState() => _MonthItemsSectionState();
}

class _MonthItemsSectionState extends State<MonthItemsSection> {
  /// 結果跟查詢的店家、月份綁在一起：切月份時 FutureBuilder 會先留著上一次的結果，不能拿舊月份的品項配新月份的標題
  Future<({Object of, List<ItemSale> items})>? _future;
  Object? _key;
  late DateTime _month;

  DateTime get _today => (widget.today ?? bizToday)();

  /// 到昨天為止：1 號看的是上個月
  DateTime _monthOf(DateTime today) {
    final y = today.subtract(const Duration(days: 1));
    return DateTime(y.year, y.month);
  }

  void _ensure({bool force = false}) {
    final month = widget.month ?? _monthOf(_today);
    final key = (widget.storeId, widget.version, month);
    if (!force && key == _key) return;
    _key = key;
    _month = month;
    final of = (widget.storeId, month);
    _future = widget.load(widget.storeId, month).then((items) => (of: of, items: items));
  }

  @override
  Widget build(BuildContext context) {
    _ensure(); // 店家、版本、月份沒變就沿用上一次的查詢
    return FutureBuilder<({Object of, List<ItemSale> items})>(
      future: _future,
      builder: (context, snap) {
        final wrap = widget.wrap ?? (w) => w;
        if (snap.hasError) {
          final error = friendlyError(snap.error!);
          void retry() => setState(() => _ensure(force: true));
          return wrap(RetryOnline.on(error,
              retry: retry,
              child: Row(children: [
                Icon(Icons.error_outline, color: AppColors.bad, size: 18),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('${_month.month} 月銷售品項累計載入失敗：$error', style: const TextStyle(fontSize: AppType.small)),
                ),
                TextButton(onPressed: retry, child: const Text('重試')),
              ])));
        }
        // 換店家或月份後、新的還沒回來：先空著（同店同月重新整理才沿用舊結果）
        final data = snap.data;
        final list = data != null && data.of == (widget.storeId, _month) ? data.items : null;
        if (list == null || list.isEmpty) return const SizedBox.shrink();
        return wrap(MonthItemsCard(
          month: _month,
          items: list,
          ichefDays: widget.ichef,
          missing: MonthItemsCard.missingDays(widget.entries, widget.ichef, _month, _today),
          coffee: widget.entries
              .any((e) => e.coffee > 0 && !e.coffeeOutside && StoreFeatures.ofStore(widget.storeId).ichefHasCoffee(e.bizDate)),
        ));
      },
    );
  }
}
