import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/pay_method_map.dart';
import '../data/repository.dart';
import '../config.dart';
import '../data/store_features.dart';
import '../services/clock.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/settings_path.dart';
import '../widgets/from_month.dart';

/// 營收分類與收款方式（ops 0185，公版；只有老闆）。
/// 登記營收時照這些欄位填：收款方式（收到的錢分成幾種）、營收分類（賣了什麼，成本率照這裡算）。
/// 可以改名、新增、停用、拖曳排順序；已經有營收用到的不能刪（停用就好），也不能改算在哪一格（資料庫也會擋）。
/// 隱城、小城外（照日報表）沒有入口。
class RevenueLinesScreen extends StatefulWidget {
  const RevenueLinesScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<RevenueLinesScreen> createState() => _RevenueLinesScreenState();
}

class _RevenueLinesScreenState extends State<RevenueLinesScreen> {
  RevenueLineSet? _set;
  Object? _error;
  bool _seeding = false;
  bool _started = false;
  late String? _seedKind = _kind;

  String? get _kind => StoreFeatures.ofStore(widget.membership.storeId).storeKind;
  Repository get _repo => AppScope.of(context).repo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  double? _rate; // 刷卡手續費率（老闆 2026-12-12：從損益設定搬到這裡，跟「算刷卡手續費」的收款方式放一起）
  bool _posCard = false; // 點單有收刷卡（讀不到＝不提醒）
  bool _addingCard = false;

  Future<void> _load() async {
    try {
      final s = await _repo.revenueLines(widget.membership.storeId);
      final r = await _repo.cardFeeRate(widget.membership.storeId).then<double?>((v) => v, onError: (_) => null);
      if (mounted) {
        setState(() {
          _set = s;
          _rate = r;
          _error = null;
        });
      }
      // 沒有「刷卡」這一格才需要看點單收不收刷卡
      if (cardFallbackLine(s) != null) {
        final p = await _repo.posMenu(widget.membership.storeId).then<bool>(
            (m) => m.settings.enabled && m.settings.payMethods.contains('card'),
            onError: (_) => false);
        if (mounted && p != _posCard) setState(() => _posCard = p);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// 收款方式加一格「刷卡」（停用過的就打開），排在行動支付那一類後面。資料庫照現在的樣子做：
  /// 畫面打開之後別人改過停用的那一格，不會被這裡的舊名字蓋掉（Codex P1）
  Future<void> _addCard() async {
    if (_set == null || _addingCard) return;
    setState(() => _addingCard = true);
    try {
      final name = await _repo.addPosCardLine(widget.membership.storeId);
      if (mounted) showMessage(context, '加好了，之後刷卡的錢記在「$name」');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _addingCard = false);
    }
    _changed();
  }

  /// 點單有收刷卡、這裡沒有「刷卡」：錢會併進行動支付，對撥款、對刷卡機都對不起來（測試報告 2026-12-23 E-07）
  Widget _cardHint(RevenueLine into) => Container(
        key: const Key('card-line-missing'),
        margin: const EdgeInsets.only(bottom: 20),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        decoration: BoxDecoration(
          color: AppColors.warn.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.warn.withValues(alpha: 0.35)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('點單有收刷卡，這裡還沒有「刷卡」：刷卡的錢現在記在「${into.name}」。加一格之後會分開記，之前的日子不動。',
              style: const TextStyle(fontSize: AppType.small, height: 1.5)),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
                key: const Key('card-line-add'), onPressed: _addingCard ? null : _addCard, child: const Text('加一格「刷卡」')),
          ),
        ]),
      );

  void _changed() {
    markOverviewDataChanged(); // 總覽的收款、營收組成跟著換名字
    _load();
  }

  Future<void> _edit(String kind, RevenueLine? line) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => RevenueLineSheet(
        membership: widget.membership,
        kind: kind,
        line: line,
        existing: _set?.all ?? const [],
        storeKind: _kind,
        sharedRate: _rate,
      ),
    );
    if (saved == true) _changed();
  }

  /// 拖曳排順序：畫面先換，再存；存不進去就照資料庫重讀（[to] 已經扣掉拿起來的那一個）
  Future<void> _reorder(String kind, int from, int to) async {
    final set = _set;
    if (set == null) return;
    final active = [
      for (final l in kind == 'pay' ? set.pay : set.sale)
        if (l.active) l
    ];
    final moved = active.removeAt(from);
    active.insert(to, moved);
    final order = {for (final (i, l) in active.indexed) l.id: (i + 1) * 10};
    setState(() => _set = RevenueLineSet([
          for (final l in set.all)
            order.containsKey(l.id) ? l.copyWith(sortOrder: order[l.id]) : l,
        ]));
    try {
      await _repo.reorderRevenueLines(
          widget.membership.storeId, [for (final l in active) l.id]);
      markOverviewDataChanged();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      _load();
    }
  }

  Future<void> _seed() async {
    setState(() => _seeding = true);
    try {
      await _repo.seedRevenueLines(widget.membership.storeId, kind: _seedKind);
      if (mounted) showMessage(context, '已換成自己的收款方式、營收分類');
      _changed();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _seeding = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: settingsTitle('收款方式與營收分類')),
        body: _error != null
            ? ErrorView(message: friendlyError(_error!), onRetry: _load)
            : _set == null
                ? const Center(child: CircularProgressIndicator())
                : !_set!.inUse
                    ? _empty()
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                          children: [
                            Text('改名、新增或停用不影響原有金額。',
                                style: TextStyle(
                                    color: AppColors.muted,
                                    fontSize: AppType.small,
                                    height: 1.5)),
                            const SizedBox(height: 20),
                            if (_posCard)
                              if (cardFallbackLine(_set!) case final l?) _cardHint(l),
                            _LineSection(
                              key: const Key('section-pay'),
                              title: '收款方式',
                              note: '收到的錢分成幾種，加起來就是當天營收',
                              lines: _set!.pay,
                              storeKind: _kind,
                              onAdd: () => _edit('pay', null),
                              onTap: (l) => _edit('pay', l),
                              onReorder: (a, b) => _reorder('pay', a, b),
                            ),
                            if (_rate != null)
                              Material(
                                type: MaterialType.transparency,
                                child: ListTile(
                                  key: const Key('card-fee-rate'),
                                  contentPadding: EdgeInsets.zero,
                                  leading: Icon(Icons.percent, color: AppColors.primary),
                                  title: Text('刷卡手續費率 ${_pctText(_rate!)}%'),
                                  subtitle: Text(
                                      '標「算刷卡手續費」${_set!.hasOwnCardRate ? '、沒填自己費率' : ''}的收款加起來 × 這個費率，每個月自動從本月損益扣掉（「收款手續費」那一行）',
                                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: _editRate,
                                ),
                              ),
                            const SizedBox(height: 28),
                            _LineSection(
                              key: const Key('section-sale'),
                              title: '營收分類',
                              note: '賣了什麼。成本率照這裡算：${_groupNote()}',
                              lines: _set!.sale,
                              storeKind: _kind,
                              onAdd: () => _edit('sale', null),
                              onTap: (l) => _edit('sale', l),
                              onReorder: (a, b) => _reorder('sale', a, b),
                            ),
                            const SizedBox(height: 20),
                            _guestsTile(),
                            const SizedBox(height: 24),
                            Text('已用過的項目只能停用，無法刪除或改分類。',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    color: AppColors.muted,
                                    fontSize: AppType.caption,
                                    height: 1.5)),
                          ],
                        ),
                      ),
      );

  static String _pctText(double r) {
    final v = (r * 10000).round() / 100;
    return v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
  }

  Future<void> _editRate() async {
    final c = TextEditingController(text: _pctText(_rate ?? 0.02));
    String? err;
    final v = await showDialog<double>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('刷卡手續費率'),
          content: TextField(
            controller: c,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => err == null ? null : set(() => err = null),
            decoration: InputDecoration(labelText: '費率', suffixText: '%', errorText: err, helperText: '例如 2 或 1.91'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('取消')),
            FilledButton(
                onPressed: () {
                  final x = double.tryParse(c.text.trim());
                  if (x == null || x < 0 || x > 100) {
                    set(() => err = '請填 0～100 的數字（單位 %）');
                    return;
                  }
                  Navigator.pop(d, (x * 100).round() / 10000);
                },
                child: const Text('儲存')),
          ],
        ),
      ),
    );
    if (v == null || !mounted) return;
    // 公版（ops 0288）：費率有改就問從哪個月開始，之前的月份照原本的費率。
    // 沒改就不送：打開視窗之後別人剛改過的話，送出去會把新的蓋回舊的（GPT CR-AC-34）
    FromMonth? from;
    if (AppConfig.selfSignup) {
      if (v == _rate) return;
      from = await askFromMonth(context, taipeiNow(), what: '刷卡手續費率 ${_pctText(v)}% ');
      if (from == null || !mounted) return;
    }
    try {
      if (from != null) {
        await _repo.setCardFeeRateFrom(widget.membership.storeId, v, from.month);
      } else {
        await _repo.saveCardFeeRate(widget.membership.storeId, v);
      }
      markOverviewDataChanged();
      if (mounted) showMessage(context, '已儲存刷卡手續費率');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
    _load();
  }

  String _groupNote() {
    final n = costGroupNames(_kind);
    return '${n.drink}成本率＝${n.drink}進貨 ÷ 算在${n.drink}的營收，${n.food}也一樣';
  }

  /// 0185 之前建好的店：營收欄位是固定的；還沒有任何營收的話可以換成自己的分類
  Widget _empty() {
    const kinds = storeKinds;
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      children: [
        Icon(Icons.tune, size: 40, color: AppColors.primary),
        const SizedBox(height: 16),
        const Text('這家店的營收欄位是固定的',
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: AppType.title, fontWeight: AppFont.heading)),
        const SizedBox(height: 8),
        Text('收款：現金、刷卡、AE、訂金；營收：酒水、餐食、專案。\n還沒有登記任何營收的話，可以換成照你的店帶入、之後自己改的分類。',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted, height: 1.6)),
        const SizedBox(height: 24),
        Text('你的店比較像哪一種？',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final k in kinds)
            SelectChip(
              label: Text(storeKindLabel(k)),
              selected: (_seedKind ?? 'bar') == k,
              onSelected: (_) => setState(() => _seedKind = k),
            ),
        ]),
        const SizedBox(height: 24),
        FilledButton.icon(
          key: const Key('seed-lines'),
          onPressed: _seeding ? null : _seed,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: _seeding
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.playlist_add),
          label: const Text('換成自己的分類'),
        ),
        const SizedBox(height: 32),
        _guestsTile(),
      ],
    );
  }

  bool _guestsBusy = false;

  /// 收費前報告 操作便利性 1：不算客單價的店可以關掉來客數（ops 0285；這個畫面只有公版老闆進得來）
  Widget _guestsTile() {
    final off = StoreFeatures.ofStore(widget.membership.storeId).noGuests;
    return Material(
      type: MaterialType.transparency,
      child: SwitchListTile(
        key: const Key('no-guests'),
        contentPadding: EdgeInsets.zero,
        title: const Text('不記來客數'),
        subtitle: Text(
            off ? '日結不會問來客數，也不算客單價' : '沒在算客單價的話可以打開，日結就不會問來客數',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        value: off,
        onChanged: _guestsBusy ? null : _setGuestsOff,
      ),
    );
  }

  Future<void> _setGuestsOff(bool off) async {
    setState(() => _guestsBusy = true);
    try {
      await _repo.setGuestsOff(widget.membership.storeId, off);
      StoreFeatures.setNoGuests(widget.membership.storeId, off);
      markOverviewDataChanged(); // 總覽的來客數、客單價跟著藏起來或出現
      if (mounted) showMessage(context, off ? '已設定不記來客數' : '日結會再問來客數');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _guestsBusy = false);
    }
  }
}

/// 一區（收款方式或營收分類）：標題＋新增、使用中的可以拖曳排序、停用的列在下面
class _LineSection extends StatelessWidget {
  const _LineSection({
    super.key,
    required this.title,
    required this.note,
    required this.lines,
    required this.storeKind,
    required this.onAdd,
    required this.onTap,
    required this.onReorder,
  });
  final String title, note;
  final List<RevenueLine> lines;
  final String? storeKind;
  final VoidCallback onAdd;
  final void Function(RevenueLine) onTap;
  final void Function(int from, int to) onReorder;

  @override
  Widget build(BuildContext context) {
    final active = [
      for (final l in lines)
        if (l.active) l
    ];
    final off = [
      for (final l in lines)
        if (!l.active) l
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
            child: Text(title,
                style: const TextStyle(
                    fontSize: AppType.heading, fontWeight: AppFont.heading))),
        TextButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 20),
            label: const Text('新增')),
      ]),
      Text(note,
          style: TextStyle(
              color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
      const SizedBox(height: 12),
      ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        itemCount: active.length,
        onReorderItem: onReorder,
        proxyDecorator: (child, _, __) =>
            Material(color: Colors.transparent, elevation: 6, child: child),
        itemBuilder: (_, i) => Padding(
          key: ValueKey(active[i].id),
          padding: const EdgeInsets.only(bottom: 8),
          child: _LineTile(
            line: active[i],
            storeKind: storeKind,
            onTap: () => onTap(active[i]),
            handle: active.length < 2
                ? null
                : ReorderableDragStartListener(
                    index: i,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Icon(Icons.drag_handle, color: AppColors.muted),
                    ),
                  ),
          ),
        ),
      ),
      if (off.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('已停用（登記營收時不出現，舊的金額照算）',
            style: TextStyle(
                color: AppColors.muted,
                fontSize: AppType.caption,
                fontWeight: AppFont.label)),
        const SizedBox(height: 8),
        for (final l in off) ...[
          _LineTile(line: l, storeKind: storeKind, onTap: () => onTap(l)),
          const SizedBox(height: 8),
        ],
      ],
    ]);
  }
}

class _LineTile extends StatelessWidget {
  const _LineTile(
      {required this.line,
      required this.storeKind,
      required this.onTap,
      this.handle});
  final RevenueLine line;
  final String? storeKind;
  final VoidCallback onTap;
  final Widget? handle;

  @override
  Widget build(BuildContext context) {
    final sub = line.isPay
        ? payBucketLabel(line.bucket)
        : saleBucketLabel(line.bucket, storeKind);
    final card = line.isPay && line.bucket == 'card';
    final fee = line.feeRate == null ? '' : '・${line.isDelivery ? '抽成' : '手續費'} ${_RevenueLineSheetState._rateText(line.feeRate)}%';
    return Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 12, handle == null ? 12 : 4, 12),
          child: Row(children: [
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(line.name,
                        style: TextStyle(
                            fontSize: AppType.title,
                            fontWeight: AppFont.heading,
                            color: line.active ? null : AppColors.muted)),
                    const SizedBox(height: 3),
                    Row(children: [
                      if (card) ...[
                        Icon(Icons.credit_card,
                            size: 14, color: AppColors.muted),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                          child: Text('$sub$fee',
                              style: TextStyle(
                                  color: AppColors.muted,
                                  fontSize: AppType.small))),
                    ]),
                    // 沒填＝損益不扣，以為外送很賺（測試報告 C-09）；真的沒有抽成就填 0
                    if (line.active && line.isDelivery && line.feeRate == null)
                      Text('抽成還沒填，損益不會扣',
                          style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
                  ]),
            ),
            handle ?? Icon(Icons.chevron_right, color: AppColors.muted),
          ]),
        ),
      ),
    );
  }
}

/// 新增／修改一個收款方式或營收分類（底部表單）
class RevenueLineSheet extends StatefulWidget {
  const RevenueLineSheet({
    super.key,
    required this.membership,
    required this.kind,
    this.line,
    required this.existing,
    required this.storeKind,
    this.sharedRate,
  });

  /// 全店共用的刷卡手續費率（0.02＝2%）；讀不到＝null
  final double? sharedRate;
  final Membership membership;
  final String kind; // pay／sale
  final RevenueLine? line;
  final List<RevenueLine> existing;
  final String? storeKind;
  @override
  State<RevenueLineSheet> createState() => _RevenueLineSheetState();
}

class _RevenueLineSheetState extends State<RevenueLineSheet> {
  late final _name = TextEditingController(text: widget.line?.name ?? '');
  late String _bucket =
      widget.line?.bucket ?? (widget.kind == 'pay' ? 'cash' : 'food');
  late bool _active = widget.line?.active ?? true;
  // 外送平台的抽成 %（ops 0237）；刷卡、行動支付自己的手續費率（ops 0370，空白＝用共用的）
  late final _fee = TextEditingController(text: _rateText(widget.line?.feeRate));
  bool _saving = false, _deleting = false;

  static String _rateText(double? r) =>
      r == null ? '' : (r == r.roundToDouble() ? r.toInt().toString() : r.toString());
  String? _error;

  bool get _isNew => widget.line == null;
  bool get _pay => widget.kind == 'pay';
  bool get _hasFee => _pay && (_bucket == 'delivery' || _bucket == 'card');
  String get _what => _pay ? '收款方式' : '營收分類';

  @override
  void dispose() {
    _name.dispose();
    _fee.dispose();
    super.dispose();
  }

  /// App 先檢查一次（資料庫也會擋）
  String? _check() {
    final n = _name.text.trim();
    if (n.isEmpty) return '請輸入名稱';
    if (n.length > 12) return '名稱最多 12 個字';
    // 收款方式和營收分類也不能同名（匯入範本、損益表靠名稱分欄位；ops 0185）
    final same = widget.existing.where((l) => l.name == n && l.id != widget.line?.id).firstOrNull;
    if (same != null) {
      return same.kind == widget.kind ? '已經有同名的$_what了' : '「$n」已經是${same.kind == 'pay' ? '收款方式' : '營收分類'}的名字，請換一個';
    }
    if (_hasFee && _fee.text.trim().isNotEmpty) {
      final r = double.tryParse(_fee.text.trim()), what = _bucket == 'delivery' ? '抽成' : '手續費率';
      if (r == null || r < 0 || r > 100) return '$what要 0～100%';
      if (((r * 100).round() - r * 100).abs() > 1e-6) return '$what最多兩位小數';
    }
    return null;
  }

  Future<void> _save() async {
    final err = _check();
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await AppScope.of(context).repo.saveRevenueLine(
            widget.membership.storeId,
            id: widget.line?.id,
            kind: widget.kind,
            name: _name.text.trim(),
            bucket: _bucket,
            active: _active,
            feeRate: _hasFee ? double.tryParse(_fee.text.trim()) : null,
          );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('刪除「${widget.line!.name}」？'),
        content: const Text('只有還沒有營收用到的才能刪；用過的請改成停用。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: AppColors.bad, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('刪除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      await AppScope.of(context).repo.deleteRevenueLine(widget.line!.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(
        color: AppColors.muted, fontSize: AppType.small, height: 1.45);
    final n = costGroupNames(widget.storeKind);
    final busy = _saving || _deleting;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_isNew ? '新增$_what' : '修改$_what',
                  style: const TextStyle(
                      fontSize: AppType.heading, fontWeight: AppFont.heading)),
              const SizedBox(height: 16),
              if (_error != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          height: 1.45)),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                key: const Key('line-name'),
                controller: _name,
                autofocus: _isNew,
                maxLength: 12,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: '名稱',
                  hintText: _pay ? '例如 LINE Pay、街口支付' : '例如 甜點、外帶、包場',
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
              const SizedBox(height: 4),
              if (_pay) ...[
                Text('算在哪一種', style: muted),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (b, label) in [
                    ('cash', '一般收款'),
                    ('card', '算刷卡手續費'),
                    ('delivery', '外送平台'),
                  ])
                    SelectChip(
                      key: Key('line-pay-$b'),
                      label: Text(label),
                      selected: _bucket == b,
                      onSelected: busy
                          ? null
                          : (_) {
                              if (_bucket == b) return;
                              setState(() {
                                _bucket = b;
                                // 外送的 30% 不能留給刷卡用：換了就清掉，換回原本的那一種再帶回來
                                _fee.text = b == widget.line?.bucket ? _rateText(widget.line?.feeRate) : '';
                              });
                            },
                    ),
                ]),
                const SizedBox(height: 8),
                Text(
                    switch (_bucket) {
                      'card' => '信用卡、行動支付這類要付手續費的，自動扣在損益表',
                      'delivery' => 'Uber Eats、foodpanda 這類會抽成的。損益表的外送抽成＝每天的金額 × 抽成 %',
                      _ => '現金、匯款這類不用付手續費的',
                    },
                    style: muted),
                if (_hasFee) ...[
                  const SizedBox(height: 12),
                  NumberField(
                    key: const Key('line-fee'),
                    controller: _fee,
                    decimals: true,
                    maxDigits: 5,
                    tooLong: '最多到小數兩位',
                    grouping: false,
                    decoration: _bucket == 'card'
                        ? InputDecoration(
                            labelText: '手續費率',
                            floatingLabelBehavior: FloatingLabelBehavior.always, // 「空白＝用共用的 2%」要一直看得到
                            suffixText: '%',
                            hintText: widget.sharedRate == null ? '空白＝用共用的' : '空白＝用共用的 ${_rateText((widget.sharedRate! * 10000).round() / 100)}%')
                        : const InputDecoration(labelText: '抽成', suffixText: '%', hintText: '例如 30'),
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                  ),
                  const SizedBox(height: 4),
                  Text(_bucket == 'card' ? '跟別的收款方式不一樣才要填。填好只算之後新增或修改的營收。' : '新抽成只適用於之後新增或修改的營收。', style: muted),
                ],
              ]
              else ...[
                Text('成本率算在', style: muted),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (b, label) in [
                    ('drink', n.drink),
                    ('food', n.food),
                    ('other', '不算成本率')
                  ])
                    SelectChip(
                      key: Key('line-bucket-$b'),
                      label: Text(label),
                      selected: _bucket == b,
                      onSelected:
                          busy ? null : (_) => setState(() => _bucket = b),
                    ),
                ]),
                const SizedBox(height: 8),
                Text(
                    _bucket == 'other'
                        ? '例如零售商品、包場服務費：算進營收，不跟進貨比成本率'
                        : '${_bucket == 'drink' ? n.drink : n.food}成本率＝${_bucket == 'drink' ? n.drink : n.food}進貨 ÷ 算在${_bucket == 'drink' ? n.drink : n.food}的營收',
                    style: muted),
              ],
              if (!_isNew)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: !_active,
                  onChanged: busy ? null : (v) => setState(() => _active = !v),
                  title: const Text('停用'),
                  subtitle: Text('登記營收時不再出現；已經記好的金額照算', style: muted),
                ),
              if (!_isNew) ...[
                const SizedBox(height: 4),
                Text(_pay
                    ? '已經有營收用到的，只能改名字、停用，一般收款和外送平台可以互換。'
                    : '已經有營收用到的，只能改名字和停用。', style: muted),
              ],
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('line-save'),
                onPressed: busy ? null : _save,
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48)),
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('儲存'),
              ),
              if (!_isNew) ...[
                const SizedBox(height: 8),
                TextButton(
                  key: const Key('line-delete'),
                  onPressed: busy ? null : _delete,
                  style: TextButton.styleFrom(
                      foregroundColor: AppColors.bad,
                      minimumSize: const Size.fromHeight(44)),
                  child: _deleting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('刪除'),
                ),
              ],
            ]),
      ),
    );
  }
}
