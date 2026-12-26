// 點單的銷售分析（ops 0285 pos_sales_report；老闆、店長、正職）：一天／7 天／一個月，左右箭頭看以前的、點日期自己選，
// 哪樣賣最多、加料和選項的排行、每個小時幾張單。只算收到錢的單（退款的不算）。
// 從點單頁上面的「今日 $X」→「銷售分析」進來。
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/biz_cutoff.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';

class PosSalesScreen extends StatefulWidget {
  const PosSalesScreen({super.key, required this.membership, this.month});
  final Membership membership;

  /// 一打開就看這個月（從總覽那個月點進來的）；null＝看今天
  final DateTime? month;
  @override
  State<PosSalesScreen> createState() => _PosSalesScreenState();
}

class _PosSalesScreenState extends State<PosSalesScreen> {
  Repository get _repo => AppScope.of(context).repo;
  late PosSalesRange _range = widget.month == null ? PosSalesRange.today : PosSalesRange.month;
  late DateTime? _anchor = widget.month; // 看以前的哪一段；null＝現在這一段
  PosSalesReport? _r;
  Object? _err;
  int _seq = 0;
  // 畫面上的數字是哪幾天的：標題照這個寫，不照「現在的今天」（過了換日時間，標題變成今天、
  // 數字還是昨天的；GPT CR-POS-37）
  (DateTime, DateTime) _span = (DateTime(0), DateTime(0));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_r == null && _err == null && _seq == 0) _load();
  }

  (DateTime, DateTime) get _want => posSalesRange(_range, bizToday(), anchor: _anchor);

  /// 換一段看；到今天就跟著今天走（放過了換日時間會自己換）
  void _go(DateTime? anchor) {
    setState(() => _anchor = anchor == null || !posSalesRange(_range, bizToday(), anchor: anchor).$2.isBefore(bizToday()) ? null : anchor);
    _load();
  }

  Future<void> _pick() async {
    final now = bizToday();
    final d = await showDatePicker(
        context: context, initialDate: _span.$2, firstDate: DateTime(now.year - 5), lastDate: now, helpText: _range == PosSalesRange.month ? '選那個月的哪一天都可以' : null);
    if (d != null && mounted) _go(d);
  }

  Future<void> _load() async {
    final seq = ++_seq;
    _span = _want;
    final (from, to) = _span;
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
    final (from, to) = _span;
    // 開著放過了換日時間：重讀新的那一段
    if (r != null && _span != _want) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _r != null) _load();
      });
    }
    return Scaffold(
      appBar: AppBar(title: const Text('銷售分析')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          SegmentedButton<PosSalesRange>(
            key: const Key('pos-sales-range'),
            segments: const [
              ButtonSegment(value: PosSalesRange.today, label: Text('一天')),
              ButtonSegment(value: PosSalesRange.week, label: Text('7 天')),
              ButtonSegment(value: PosSalesRange.month, label: Text('一個月')),
            ],
            selected: {_range},
            showSelectedIcon: false,
            onSelectionChanged: (v) {
              _range = v.first;
              _go(_anchor);
            },
          ),
          Row(children: [
            IconButton(
                key: const Key('pos-sales-prev'), tooltip: '往前', onPressed: () => _go(posSalesStep(_range, _span.$2, -1)), icon: const Icon(Icons.chevron_left)),
            Expanded(
              child: TextButton(
                key: const Key('pos-sales-pick'),
                onPressed: _pick,
                child: Text(from == to ? '${to == bizToday() ? '今天　' : ''}${dateText(from)}' : '${dateText(from)}～${dateText(to)}', textAlign: TextAlign.center),
              ),
            ),
            IconButton(
                key: const Key('pos-sales-next'),
                tooltip: '往後',
                onPressed: to.isBefore(bizToday()) ? () => _go(posSalesStep(_range, _span.$2, 1)) : null,
                icon: const Icon(Icons.chevron_right)),
          ]),
          const SizedBox(height: 4),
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
      if (r.discountOrders > 0) ...[
        const SizedBox(height: 4),
        Text('打折、招待 ${r.discountOrders} 張，一共少收 ${ntd(r.discount)}（上面的金額已經扣掉）',
            key: const Key('pos-sales-discount'),
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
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
      Text('點單張數只算已收款訂單，不含取消或全額退款的單。部分退款會從金額扣除。套餐飲料另列份數，金額計入套餐。',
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

  /// 選項照組分開看：加料賣幾份（備料用）、大小杯比例、甜度冰塊，不混成一串
  Widget _optionsCard(PosSalesReport r) {
    final groups = <String, List<PosSalesOption>>{};
    for (final o in r.options) {
      (groups[o.group] ??= []).add(o);
    }
    return SectionCard(
      key: const Key('pos-sales-options'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title('選項、加料各幾份'),
        for (final (n, e) in groups.entries.indexed) ...[
          if (n > 0) const SizedBox(height: 8),
          Text(e.key.isEmpty ? '其他' : e.key, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          for (final o in e.value)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(child: Text(o.name)),
                Text('${o.qty} 份', style: const TextStyle(fontFeatures: tabular)),
              ]),
            ),
        ],
      ]),
    );
  }

  Widget _hoursCard(PosSalesReport r) {
    if (r.hours.isEmpty) return const SizedBox.shrink();
    final top = r.hours.map((h) => h.orders).reduce((a, b) => a > b ? a : b);
    // 從換日時間排起：半夜的單接在晚上後面，不會跑到最上面（測試報告 E-35）
    final byHour = {for (final h in r.hours) h.hour: h};
    final order = posHourOrder([for (final h in r.hours) h.hour], bizCutoffOf(widget.membership.storeId));
    return SectionCard(
      key: const Key('pos-sales-hours'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title('每個小時'),
        for (final h in order)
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
