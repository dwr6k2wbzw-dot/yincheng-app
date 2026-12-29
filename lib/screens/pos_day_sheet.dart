// 點單「今天收款」（ops 0278 pos_day_summary；老闆、店長、正職）：各付款方式、退款、還沒收的、各分類。
// 收款自動寫進每日營收（老闆 2026-12-16 選「完全自動」，資料庫收一筆、退一筆就更新那天）。
// 打烊點現金從這裡進去（老闆 2026-12-22）：應有現金已經算好，填抽屜裡點到多少就知道差多少。
// ops 0368（老闆 2026-12-24 選「點單」）：交班點錢列在這裡；打折、退款、取消那三行點進去看是誰按的（老闆、店長）；退款可以只退幾樣。
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../data/revenue_stats.dart' show cashSinceText;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/pos_format.dart';
import '../widgets/pos_refund_sheet.dart';
import '../widgets/read_only.dart';
import 'pos_cash_count.dart';
import 'pos_day_events_screen.dart';
import 'pos_sales_screen.dart';
import 'revenue_screen.dart' show RevenueFormScreen;
import 'pos_screen.dart' show showPosCancelSheet;

/// [cashFloat]＝點單設定的找零金；null＝資料庫還沒 0368，交班點錢、誰按的都不放
/// [waiting]＝這台還有幾張離線的單沒送出去（還沒算進來）
Future<void> showPosDaySheet(BuildContext context, Membership m, {int? cashFloat, int waiting = 0}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _PosDaySheet(membership: m, cashFloat: cashFloat, waiting: waiting),
    );

class _PosDaySheet extends StatefulWidget {
  const _PosDaySheet({required this.membership, this.cashFloat, this.waiting = 0});
  final Membership membership;
  final int? cashFloat;
  final int waiting;
  @override
  State<_PosDaySheet> createState() => _PosDaySheetState();
}

class _PosDaySheetState extends State<_PosDaySheet> {
  Repository get _repo => AppScope.of(context).repo;
  late DateTime _day = bizToday();
  PosDaySummary? _s;
  RevenueEntry? _rev; // 這天記好的營收（點過現金了沒）
  List<PosCashCount> _counts = const []; // 這天交班點過幾次錢（ops 0368）
  Object? _err;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_s == null && _err == null) _load();
  }

  Future<void> _load() async {
    final day = _day;
    setState(() => _err = null);
    try {
      final s = await _repo.posDaySummary(widget.membership.storeId, day);
      // 換了日子才回來的舊結果不要（Codex P1：不然會把別天的數字帶進這一天的營收）
      if (mounted && day == _day) setState(() => _s = s);
    } catch (e) {
      if (mounted && day == _day) setState(() => _err = e);
      return;
    }
    if (widget.cashFloat != null) {
      _repo.posCashCounts(widget.membership.storeId, day).then((v) {
        if (mounted && day == _day) setState(() => _counts = v);
      }).ignore(); // 讀不到就不列
    }
    if (!mounted || !_canCount(day)) return;
    try {
      final sid = widget.membership.storeId;
      final r = await Future.wait<dynamic>([_repo.revenueEntryFor(sid, day), _repo.drawerCashDays(sid, day, day)]);
      // 從收銀機拿現金付的貨款要扣掉，不然這裡寫短收（ops 0361）
      final rev = (r[0] as RevenueEntry?)?.withDrawer((r[1] as Map<DateTime, DrawerOut>).values.firstOrNull);
      if (mounted && day == _day) setState(() => _rev = rev);
    } catch (_) {} // 讀不到就照沒點過，按鈕還是在
  }

  /// 能記這天的營收才有「打烊點現金」：正職沒開營收的，只有昨天、今天（跟營收頁同一套）
  bool _canCount(DateTime day) {
    final m = widget.membership;
    if (!m.canSeeRevenue) return false;
    return AppScope.of(context).canSeeMoney(m, area: 'revenue') || bizToday().difference(day).inDays <= 1;
  }

  Future<void> _count() async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    final day = _day;
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => RevenueFormScreen(membership: widget.membership, startDate: day, closing: true)));
    if (saved != true) return;
    markPosRevenueChanged(); // 營收頁、總覽跟著重讀
    if (mounted) _load();
  }

  Future<void> _shiftCount() async {
    if (await showPosCashCount(context, widget.membership, cashFloat: widget.cashFloat!) && mounted) _load();
  }

  Future<void> _voidCount(PosCashCount c) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    try {
      await _repo.posCashCountVoid(c.id);
      if (mounted) showMessage(context, '${timeText(c.at)} 點的那一次作廢了', top: true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
    if (mounted) _load();
  }

  /// 誰打折、誰退款、誰取消（老闆、店長）
  VoidCallback? get _events => widget.cashFloat == null || !widget.membership.isManager
      ? null
      : () => Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => PosDayEventsScreen(membership: widget.membership, day: _day)));

  /// 「打烊點現金」那一顆：點過了寫對不對得上；點完之後又收錢、退款的，請他再點一次（ops 0387）
  String get _countText {
    final rev = _rev, d = rev?.cashDiff;
    if (rev == null || d == null) return '打烊點現金';
    if (cashSinceText(rev) != null) return '再點一次現金';
    return '點過現金了・${_diffText(d)}';
  }

  static String _diffText(double d) => d.abs() < 1 ? '對得上' : d > 0 ? '多 ${ntd(d)}' : '少 ${ntd(-d)}';

  /// 「22:10 點過，對得上。點完之後又退了 $45 現金，要準的話再點一次。」
  String? get _sinceNote {
    final rev = _rev, d = rev?.cashDiff;
    if (rev == null || d == null) return null;
    final t = cashSinceText(rev);
    return t == null ? null : '${rev.cashCountedAt == null ? '' : '${timeText(rev.cashCountedAt!)} '}點過，${_diffText(d)}。$t';
  }

  void _shift(int d) {
    setState(() {
      _day = _day.add(Duration(days: d));
      _s = null;
      _rev = null;
      _counts = const [];
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final isToday = _day == bizToday();
    // 分類多也捲得到最下面（Codex P2）
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetTitle('點單收款'),
            if (posSalesVisible(widget.membership))
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const Key('pos-sales-open'),
                  onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => PosSalesScreen(membership: widget.membership))),
                  icon: const Icon(Icons.bar_chart),
                  label: const Text('銷售分析：排行、時段'),
                ),
              ),
            Row(children: [
              IconButton(
                  key: const Key('pos-day-prev'),
                  tooltip: '前一天',
                  onPressed: () => _shift(-1),
                  icon: const Icon(Icons.chevron_left)),
              Expanded(
                  child: Text(
                      isToday ? '今天（${dateText(_day)}）' : dateText(_day),
                      textAlign: TextAlign.center)),
              IconButton(
                  key: const Key('pos-day-next'),
                  tooltip: '後一天',
                  onPressed: isToday ? null : () => _shift(1),
                  icon: const Icon(Icons.chevron_right)),
            ]),
            if (widget.waiting > 0 && isToday)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('這台還有 ${widget.waiting} 張離線的單沒送出去，還沒算進來。',
                    key: const Key('pos-day-waiting'), textAlign: TextAlign.center, style: TextStyle(color: AppColors.warn)),
              ),
            if (_err != null)
              ErrorView(message: friendlyError(_err!), onRetry: _load)
            else if (s == null)
              const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()))
            else ...[
              Text('淨收 ${ntd(s.paid)}',
                  key: const Key('pos-day-paid'),
                  style: const TextStyle(
                      fontSize: AppType.display, fontWeight: AppFont.figure)),
              Text(posDayCountText(s), key: const Key('pos-day-count-text'), style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 12),
              for (final m in posPayMethods)
                if (s.byMethod[m] case final v?) ...[
                  _row(posPayText(m), ntd(v)),
                  // 現金的三行緊接在「現金」下面，不會看成行動支付的明細（GPT 第四輪 P2-3）
                  if (m == 'cash') ...[
                    // 找零只算真的找出去的；退款另外一行（GPT CR-POS-22：原本把退款算成找零）
                    if (posDayCash(s) case final c) ...[
                      _row('　收進來的現金', ntd(c.received), muted: true, key: const Key('pos-day-cash-in')),
                      _row('　找出去', ntd(c.change), muted: true, key: const Key('pos-day-cash-change')),
                      if (c.refund > 0)
                        _row('　退款退出去', ntd(c.refund), muted: true, key: const Key('pos-day-cash-refund')),
                      _row('　現金淨收', ntd(c.net), muted: true),
                    ],
                  ],
                ],
              if (s.discountCount > 0)
                _row('打折、招待 ${s.discountCount} 張（已從上面扣掉）', ntd(s.discount),
                    muted: true, key: const Key('pos-day-discount'), onTap: _events),
              if (s.refundCount > 0)
                // 退款已經從上面扣掉了，不要寫成 −$X 讓人以為還要再扣一次
                _row('退款 ${s.refundCount} 次（已從上面扣掉）', ntd(s.refunded),
                    color: AppColors.muted, key: const Key('pos-day-refund'), onTap: _events),
              if (s.unpaidCount > 0)
                _row('還沒收 ${s.unpaidCount} 張', ntd(s.unpaid),
                    color: AppColors.warn),
              // 分開付收到一半：錢已經在抽屜裡，單收滿了才算進「淨收」（ops 0387，實測 2026-12-30 B01）
              for (final m in posPayMethods)
                if ((s.partPaid[m] ?? 0) != 0)
                  _row(m == 'cash' ? '分開付先收的現金（已在抽屜，收滿才算進淨收）' : '分開付先收的${posPayText(m)}（收滿才算進淨收）', ntd(s.partPaid[m]!),
                      key: Key('pos-day-part-$m')),
              // 沒收錢就取消的，照取消那天算（GPT CR-POS-23）
              if (posDayCancelled(s) > 0)
                _row('取消 ${posDayCancelled(s)} 張（沒收錢）', '', muted: true, key: const Key('pos-day-cancelled'), onTap: _events),
              if (s.byCategory.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('各分類（已收的）', style: TextStyle(color: AppColors.muted)),
                for (final c in s.byCategory) _row(c.name, ntd(c.amount)),
              ],
              if (_counts.isNotEmpty) ...[
                const SizedBox(height: 12),
                PosCashCountList(counts: _counts, onVoid: _voidCount),
              ],
              const SizedBox(height: 8),
              if ((s.paidCount > 0 || (s.partPaid['cash'] ?? 0) > 0) && _canCount(_day)) ...[
                if (_sinceNote case final t?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(t, key: const Key('pos-day-since'), style: TextStyle(color: AppColors.warn, height: 1.45)),
                  ),
                FilledButton.icon(
                  key: const Key('pos-day-count'),
                  onPressed: _count,
                  icon: const Icon(Icons.payments_outlined),
                  label: Text(_countText),
                ),
                const SizedBox(height: 8),
              ],
              // 早班、晚班各點一次，每一班差多少各自看得到（測試報告 E-25）
              if (widget.cashFloat != null && isToday) ...[
                OutlinedButton.icon(
                  key: const Key('pos-shift-count'),
                  onPressed: _shiftCount,
                  icon: const Icon(Icons.swap_horiz),
                  label: const Text('交班點錢'),
                ),
                const SizedBox(height: 8),
              ],
              // 這天的每一張單：隔天才要退款的單從這裡找（GPT CR-POS-16：結案的單過了一天就不在出單畫面）
              OutlinedButton.icon(
                key: const Key('pos-day-orders'),
                onPressed: () async {
                  await Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => PosDayOrdersScreen(membership: widget.membership, day: _day, partRefund: widget.cashFloat != null)));
                  // 在裡面退過款：回來重讀這天的數字（Codex P2）
                  if (mounted) _load();
                },
                icon: const Icon(Icons.receipt_long_outlined),
                label: Text(isToday ? '看今天的每一張單' : '看這天的每一張單（可以退款）'),
              ),
              const SizedBox(height: 16),
              Row(children: [
                Icon(Icons.check_circle_outline, size: 16, color: AppColors.good),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('收款自動計入每日營收，退款記在退款當天。',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ),
              ]),
            ],
          ]),
    );
  }

  Widget _row(String label, String value, {Color? color, bool muted = false, Key? key, VoidCallback? onTap}) {
    final row = Padding(
      key: key,
      padding: EdgeInsets.symmetric(vertical: onTap == null ? 3 : 7),
      child: Row(children: [
        Expanded(
            child: Text(label,
                style: TextStyle(color: muted ? AppColors.muted : color))),
        Text(value,
            style: TextStyle(
                color: muted ? AppColors.muted : color,
                fontWeight: AppFont.label)),
        if (onTap != null) Icon(Icons.chevron_right, size: 18, color: AppColors.muted),
      ]),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

/// 某一天的每一張單（建單那天或收款那天是這一天）：隔天才要退款的單從這裡退（GPT CR-POS-16）。
/// 退款只有老闆、店長（資料庫也擋）；帶「打開時是已收款」，中間被別台退過就照實說
class PosDayOrdersScreen extends StatefulWidget {
  const PosDayOrdersScreen({super.key, required this.membership, required this.day, this.partRefund = false});
  final Membership membership;
  final DateTime day;

  /// 可以只退幾樣（ops 0368）；false＝資料庫還沒更新，照舊整張退
  final bool partRefund;
  @override
  State<PosDayOrdersScreen> createState() => _PosDayOrdersScreenState();
}

class _PosDayOrdersScreenState extends State<PosDayOrdersScreen> {
  Repository get _repo => AppScope.of(context).repo;
  List<PosOrder>? _list;
  Object? _err;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_list == null && _err == null) _load();
  }

  Future<void> _load() async {
    setState(() => _err = null);
    try {
      final l = await _repo.posOrdersOfDay(widget.membership.storeId, widget.day);
      if (mounted) setState(() => _list = l..sort((a, b) => a.createdAt.compareTo(b.createdAt)));
    } catch (e) {
      if (mounted) setState(() => _err = e);
    }
  }

  Future<void> _refund(PosOrder o) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    if (_busy) return;
    final addOns = addOnsOf(_list ?? const [], o.id);
    PosRefundPick? pick;
    String? reason;
    if (widget.partRefund) {
      pick = await showPosRefundSheet(context, o, addOns: addOns);
    } else {
      reason = await showPosCancelSheet(context, o, addOns: addOns);
    }
    if ((pick == null && reason == null) || !mounted) return;
    setState(() => _busy = true);
    try {
      final ({String text, bool already}) r;
      if (pick != null) {
        r = await refundPosOrder(_repo, o, pick);
      } else {
        final already = await _repo.posCancelOrder(o.id, reason!, expectPaid: true);
        r = (text: already ? '第 ${o.number} 號剛剛已經有人退款了，這次沒有再退' : '第 ${o.number} 號退款了（記在今天）', already: already);
      }
      markPosRevenueChanged();
      if (mounted) showMessage(context, r.text, error: r.already);
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _state(PosOrder o) => switch (o.payStatus) {
        'refunded' => '已退款',
        'paid' => '已收・${o.pays.isEmpty ? posPayText(o.payMethod) : posPartsText(o.pays)}${o.refunded > 0 ? '，退了 ${ntd(o.refunded)}' : ''}',
        _ => o.status == 'cancelled' ? '取消了' : '還沒收',
      };

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final canRefund = widget.membership.isManager;
    return Scaffold(
      appBar: AppBar(title: Text('${dateText(widget.day)}的單')),
      body: _err != null
          ? ErrorView(message: friendlyError(_err!), onRetry: _load)
          : list == null
              ? const Center(child: CircularProgressIndicator())
              : list.isEmpty
                  ? Center(child: Text('這天沒有點單', style: TextStyle(color: AppColors.muted)))
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      itemCount: list.length + 1,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        if (i == list.length) {
                          return Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: Text(
                                canRefund
                                    ? '退款記在今天，從今天的營收扣掉；原本收款那天的營收不動。'
                                    : '要退款請找老闆或店長。',
                                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                          );
                        }
                        final o = list[i];
                        return ListTile(
                          key: Key('pos-day-order-${o.id}'),
                          contentPadding: EdgeInsets.zero,
                          title: Text('第 ${o.number} 號・${ntd(o.total)}'),
                          subtitle: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_state(o),
                                  style: TextStyle(color: o.isPaid ? AppColors.muted : AppColors.warn)),
                              Text(posRefundIdentity(o),
                                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                              if (o.discount > 0)
                                Text(o.discountText,
                                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                            ],
                          ),
                          trailing: canRefund && o.isPaid && o.status != 'cancelled'
                              ? TextButton(
                                  key: Key('pos-day-refund-${o.id}'),
                                  onPressed: _busy ? null : () => _refund(o),
                                  child: const Text('退款'),
                                )
                              : null,
                        );
                      },
                    ),
    );
  }
}
