// 點單的銷售分析（ops 0285 pos_sales_report；老闆、店長、正職）：今天／近 7 天／本月，
// 哪樣賣最多、加料和選項的排行、每個小時幾張單。只算收到錢的單（退款的不算）。
// 從點單頁上面的「今日 $X」→「銷售分析」進來。
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';

enum PosSalesRange { today, week, month }

/// 範圍的第一天、最後一天（最後一天都是今天的營業日）
(DateTime, DateTime) posSalesRange(PosSalesRange r, DateTime today) {
  final t = DateTime(today.year, today.month, today.day);
  return switch (r) {
    PosSalesRange.today => (t, t),
    PosSalesRange.week => (t.subtract(const Duration(days: 6)), t),
    PosSalesRange.month => (DateTime(t.year, t.month, 1), t),
  };
}

class PosSalesScreen extends StatefulWidget {
  const PosSalesScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<PosSalesScreen> createState() => _PosSalesScreenState();
}

class _PosSalesScreenState extends State<PosSalesScreen> {
  Repository get _repo => AppScope.of(context).repo;
  PosSalesRange _range = PosSalesRange.today;
  PosSalesReport? _r;
  Object? _err;
  int _seq = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_r == null && _err == null && _seq == 0) _load();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    final (from, to) = posSalesRange(_range, bizToday());
    setState(() {
      _err = null;
      _r = null;
    });
    try {
      final r = await _repo.posSalesReport(widget.membership.storeId, from, to);
      // 切了範圍才回來的舊結果不要
      if (mounted && seq == _seq) setState(() => _r = r);
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _err = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    final (from, to) = posSalesRange(_range, bizToday());
    return Scaffold(
      appBar: AppBar(title: const Text('銷售分析')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          SegmentedButton<PosSalesRange>(
            key: const Key('pos-sales-range'),
            segments: const [
              ButtonSegment(value: PosSalesRange.today, label: Text('今天')),
              ButtonSegment(value: PosSalesRange.week, label: Text('近 7 天')),
              ButtonSegment(value: PosSalesRange.month, label: Text('本月')),
            ],
            selected: {_range},
            showSelectedIcon: false,
            onSelectionChanged: (v) {
              setState(() => _range = v.first);
              _load();
            },
          ),
          const SizedBox(height: 8),
          Text(
              from == to ? dateText(from) : '${dateText(from)}～${dateText(to)}',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 12),
          if (_err != null)
            ErrorView(message: friendlyError(_err!), onRetry: _load)
          else if (r == null)
            const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()))
          else if (r.isEmpty)
            Padding(
              key: const Key('pos-sales-empty'),
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Text('這段時間還沒有收到錢的單',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.muted)),
            )
          else
            ..._body(r),
        ],
      ),
    );
  }

  List<Widget> _body(PosSalesReport r) {
    final busiest = r.busiest;
    return [
      Row(children: [
        Expanded(
            child: StatTile(
                key: const Key('pos-sales-orders'),
                label: '收到錢的單',
                value: '${r.orders}',
                unit: '張')),
        const SizedBox(width: 8),
        Expanded(
            child: StatTile(
                key: const Key('pos-sales-amount'),
                label: '收到',
                value: ntd(r.amount))),
        const SizedBox(width: 8),
        Expanded(child: StatTile(label: '平均一張', value: ntd(r.average))),
      ]),
      if (busiest != null) ...[
        const SizedBox(height: 8),
        Text(
            '最忙的時段：${_hourText(busiest.hour)}，${busiest.orders} 張・${ntd(busiest.amount)}',
            key: const Key('pos-sales-busiest'),
            style: const TextStyle(fontWeight: AppFont.label)),
      ],
      const SizedBox(height: 16),
      _itemsCard(r),
      if (r.options.isNotEmpty) ...[
        const SizedBox(height: 16),
        _optionsCard(r)
      ],
      const SizedBox(height: 16),
      _hoursCard(r),
      const SizedBox(height: 12),
      Text('只算收到錢的單，退款的不算。套餐裡選的飲料，份數另外寫在那樣飲料下面，錢算在套餐上。',
          style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
    ];
  }

  static String _hourText(int h) =>
      '${h.toString().padLeft(2, '0')}:00～${((h + 1) % 24).toString().padLeft(2, '0')}:00';

  Widget _title(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(t,
            style: const TextStyle(
                fontSize: AppType.title, fontWeight: AppFont.heading)),
      );

  Widget _bar(double v) => ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: LinearProgressIndicator(
          value: v.clamp(0, 1),
          minHeight: 6,
          backgroundColor: AppColors.line,
          color: AppColors.primary,
        ),
      );

  Widget _itemsCard(PosSalesReport r) {
    final top = r.items.isEmpty
        ? 1
        : r.items.map((i) => i.totalQty).reduce((a, b) => a > b ? a : b);
    return SectionCard(
      key: const Key('pos-sales-items'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title('哪樣賣最多'),
        for (final (n, i) in r.items.indexed)
          Padding(
            key: Key('pos-sales-item-$n'),
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(
                        width: 28,
                        child: Text('${n + 1}',
                            style: TextStyle(
                                color:
                                    n < 3 ? AppColors.primary : AppColors.muted,
                                fontWeight: AppFont.figure))),
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(i.name,
                                style:
                                    const TextStyle(fontWeight: AppFont.label)),
                            if (i.comboQty > 0)
                              Text(
                                  i.qty > 0
                                      ? '另外在套餐裡 ${i.comboQty} 份'
                                      : '都在套餐裡',
                                  style: TextStyle(
                                      color: AppColors.muted,
                                      fontSize: AppType.small)),
                          ]),
                    ),
                    Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('${i.totalQty} 份',
                              style: const TextStyle(
                                  fontWeight: AppFont.figure,
                                  fontFeatures: tabular)),
                          if (i.amount > 0)
                            Text(ntd(i.amount),
                                style: TextStyle(
                                    color: AppColors.muted,
                                    fontSize: AppType.small,
                                    fontFeatures: tabular)),
                        ]),
                  ]),
                  const SizedBox(height: 4),
                  Padding(
                      padding: const EdgeInsets.only(left: 28),
                      child: _bar(i.totalQty / top)),
                ]),
          ),
      ]),
    );
  }

  Widget _optionsCard(PosSalesReport r) => SectionCard(
        key: const Key('pos-sales-options'),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _title('加料、選項'),
          for (final o in r.options)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: o.name),
                    TextSpan(
                        text: '　${o.group}',
                        style: TextStyle(
                            color: AppColors.muted, fontSize: AppType.small)),
                  ])),
                ),
                Text('${o.qty} 次',
                    style: const TextStyle(fontFeatures: tabular)),
              ]),
            ),
        ]),
      );

  Widget _hoursCard(PosSalesReport r) {
    if (r.hours.isEmpty) return const SizedBox.shrink();
    final top = r.hours.map((h) => h.orders).reduce((a, b) => a > b ? a : b);
    final first = r.hours.first.hour, last = r.hours.last.hour;
    final byHour = {for (final h in r.hours) h.hour: h};
    return SectionCard(
      key: const Key('pos-sales-hours'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title('每個小時'),
        for (var h = first; h <= last; h++)
          Padding(
            key: Key('pos-sales-hour-$h'),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              SizedBox(
                  width: 48,
                  child: Text('${h.toString().padLeft(2, '0')} 點',
                      style: TextStyle(
                          color: AppColors.muted, fontFeatures: tabular))),
              Expanded(child: _bar((byHour[h]?.orders ?? 0) / top)),
              SizedBox(
                width: 112,
                child: Text(
                    byHour[h] == null
                        ? '—'
                        : '${byHour[h]!.orders} 張・${ntd(byHour[h]!.amount)}',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                        fontSize: AppType.small,
                        fontFeatures: tabular,
                        color: byHour[h] == null ? AppColors.muted : null)),
              ),
            ]),
          ),
      ]),
    );
  }
}
