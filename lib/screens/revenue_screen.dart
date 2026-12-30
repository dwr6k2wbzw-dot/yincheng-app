import 'package:flutter/material.dart';
import '../data/biz_cutoff.dart';
import '../data/store_features.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/pos_money.dart' show PosDrawerSetup, posDrawerOf, posNetCounted;
import '../data/repository.dart';
import '../data/revenue_stats.dart';
import '../data/store_hours.dart' show StoreHours;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/follow_biz_day.dart';
import '../widgets/unsaved_guard.dart';
import '../widgets/item_sections.dart';
import '../widgets/month_switcher.dart';
import '../widgets/revenue_mix.dart';
import '../widgets/number_field.dart';
import '../widgets/pos_format.dart' show timeText;
import '../widgets/scroll_hides_fab.dart';
import '../services/pl_export.dart' as pl;
import '../services/reservation_xlsx.dart' show reservationXlsxMime;
import '../services/revenue_xlsx.dart';
import 'guest_deposits_screen.dart';
import 'revenue_import_screen.dart';
import 'revenue_lines_screen.dart';
import '../widgets/month_lock_bar.dart';
import '../widgets/read_only.dart';

/// 匯入的那一天（日報表 Excel、POS 報表檔案）：正職只能看
bool _importedRow(RevenueEntry e) => e.source == 'import' || e.fileImportId != null;

/// 每日營收：列表＋手動登記／修改。老闆／店長／正職可手動登記暫記（source=app）；
/// 營收以 Dropbox 日報表為準，匯入同一天會自動覆蓋暫記。Excel 匯入的那筆只有老闆／店長能改。
class RevenueScreen extends StatefulWidget {
  const RevenueScreen({super.key, required this.membership, this.initialMonth, this.onMonthChanged});
  final Membership membership;

  /// 切換店家時沿用的月份（老闆 2026-11-25：兩家店對照用，不跳回本月）；沒給就是本月
  final DateTime? initialMonth;
  final ValueChanged<DateTime>? onMonthChanged;
  @override
  State<RevenueScreen> createState() => _RevenueScreenState();
}

class _RevenueScreenState extends State<RevenueScreen> with FollowBizDay {
  late Future<_RevenueData> _future;
  /// 已載入的品項（依營業日快取，捲動回來不重抓）
  final _items = <DateTime, Future<List<ItemSale>>>{};
  bool _started = false;

  /// 正在看的月份（◀ ▶ 切換，老闆 2026-11-25）；下拉更新、登記／修改後留在這個月
  late DateTime _month = widget.initialMonth ?? RevenueMonths.initial(bizToday());

  /// 可手動登記營收：老闆／店長／正職（兼職、調酒師看不到這頁）
  bool get _canWrite => widget.membership.canSeeRevenue;

  /// 外送抽成、各自的手續費跟現在的 % 對不上（BIZ-1218 #01、A-19）：寫幾天、差多少，按了勾選要重算的日子
  Widget _feeMismatchCard(_RevenueData data) {
    final m = deliveryFeeMismatches(data.entries, data.lines, sharedRate: data.cardRate);
    final what = _feeWord(data);
    final diff = m.fold<double>(0, (a, x) => a + x.$3 - x.$2);
    return Padding(
      key: const Key('fee-mismatch'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: SectionCard(
        child: Row(children: [
          Expanded(
            child: Text('$what有 ${m.length} 天是照當時的 % 算的，跟現在的不一樣'
                '（照現在的 % ${diff >= 0 ? '要多扣' : '要少扣'} ${ntd(diff.abs())}）',
                style: TextStyle(fontSize: AppType.small, height: 1.45)),
          ),
          const SizedBox(width: 8),
          ReadOnlyGate(
            label: '重算$what',
            child: TextButton(key: const Key('fee-recalc'), onPressed: () => _recalcFees(m, what), child: Text(what == '外送抽成' ? '重算抽成' : '重算')),
          ),
        ]),
      ),
    );
  }

  /// 只有外送在用就叫「外送抽成」；有刷卡、行動支付填了自己的費率，叫「手續費和抽成」
  static String _feeWord(_RevenueData d) {
    final own = d.lines.hasOwnCardRate || d.entries.any((e) => e.cardOwn != 0);
    return !own ? '外送抽成' : d.lines.hasDelivery ? '手續費和抽成' : '手續費';
  }

  Future<void> _recalcFees(List<(RevenueEntry, double, double)> m, String what) async {
    final picks = [for (final x in m) _FeePick(x.$1, x.$2, x.$3)];
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final sum = picks.where((p) => p.on).fold<double>(0, (a, p) => a + p.now - p.had);
        return AlertDialog(
          title: Text('照現在的 % 重算$what'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('只重算勾的日子的$what，收款金額、備註都不動。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              for (final p in picks)
                CheckboxListTile(
                  key: Key('fee-pick-${p.e.bizDate.month}-${p.e.bizDate.day}'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: p.on,
                  onChanged: (v) => set(() => p.on = v ?? false),
                  title: Text('${p.e.bizDate.month}/${p.e.bizDate.day}：${ntd(p.had)} → ${ntd(p.now)}'),
                ),
              const SizedBox(height: 6),
              Text('本月損益${sum >= 0 ? '多扣' : '少扣'} ${ntd(sum.abs())}', style: const TextStyle(fontWeight: FontWeight.w600)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
            FilledButton(
                key: const Key('fee-recalc-go'),
                onPressed: picks.any((p) => p.on) ? () => Navigator.pop(c, true) : null,
                child: const Text('重算')),
          ],
        );
      }),
    );
    if (ok != true || !mounted) return;
    final days = [for (final p in picks) if (p.on) p.e.bizDate];
    try {
      final r = await AppScope.of(context).repo.revenueFeeRecalc(widget.membership.storeId, days);
      markOverviewDataChanged();
      if (mounted) showMessage(context, '已重算 ${r.days} 天的$what${what == '外送抽成' ? ' ${ntd(r.before)} → ${ntd(r.after)}' : ''}', top: true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
    if (mounted) _reload();
  }

  /// 這店營收是否由 Dropbox 日報表同步（隱城、小城外都是）
  bool get _excelSynced => StoreFeatures.ofStore(widget.membership.storeId).excelSynced;

  /// 能不能點開這一筆：老闆／店長／正職都能點開看；
  /// 能不能「改」由表單判斷（Excel 匯入的那筆正職只能看，見 RevenueFormScreen._readOnly）
  bool _canOpenRow(RevenueEntry e) => _canWrite;

  /// 這一天點進去改得了嗎：匯入的資料只有老闆、店長能改（GPT63B-10：正職在日結明細看到「修改」，按進去才說不能改；
  /// 跟修改頁的 `_readOnly` 同一套）
  /// 檔案匯入（POS 報表、Excel 搬家）的也算匯入：資料庫一樣只收老闆、店長改（GPT CR-AC-25）
  bool _canEditRow(RevenueEntry e) => _canOpenRow(e) && (widget.membership.isManager || !_importedRow(e));

  /// 營收搬家（ops 0168）：老闆、店長匯入過去的營收、匯出。老闆 2026-11-27：公版功能只在公版（自助註冊那一份）出現，
  /// 隱城／小城外這一份畫面不變
  bool get _canImport => AppConfig.selfSignup && widget.membership.isManager;

  /// POS 報表上傳只開給酒吧、餐廳、咖啡廳（老闆 2026-12-17：早餐店、小吃店不用）
  bool get _posImport => const {'bar', 'restaurant', 'cafe'}.contains(StoreFeatures.ofStore(widget.membership.storeId).storeKind);

  Future<void> _openImport() async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => RevenueImportScreen(membership: widget.membership)),
    );
    if (changed == true) _reload();
  }

  /// 兩家店的老闆、店長：只開匯出（每日營收＋月份彙總，含客單；老闆 2026-12-05「開給兩家店」），不開匯入
  bool get _canExportOnly => !AppConfig.selfSignup && widget.membership.isManager;
  bool _exporting = false;

  Future<void> _exportAll() async {
    setState(() => _exporting = true);
    try {
      final rows = await AppScope.of(context).repo.allRevenueEntries(widget.membership.storeId);
      if (rows.isEmpty) {
        if (mounted) showMessage(context, '還沒有任何營收可以匯出');
        return;
      }
      final name = revenueXlsxName(widget.membership.storeName);
      final r = await pl.saveFile(
          buildRevenueXlsx(rows, multi: isMultiLineStore(widget.membership.storeId)), name, reservationXlsxMime);
      if (mounted && r == 'downloaded') showMessage(context, '已下載 $name（${rows.length} 天）');
    } catch (e) {
      if (mounted) showMessage(context, '匯出失敗：${friendlyError(e)}', error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Widget _exportEntry() => SectionCard(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        child: _toolRow(
            Icons.file_download_outlined,
            '營收匯出成 Excel（含客單）',
            TextButton(
                key: const Key('revenue-export'),
                onPressed: _exporting ? null : _exportAll,
                child: Text(_exporting ? '匯出中…' : '匯出'))),
      );

  /// 營收分類與收款方式（ops 0185）：只有老闆、只在公版、不是照日報表的店
  bool get _canEditLines => AppConfig.selfSignup && widget.membership.role == Role.owner && !_excelSynced;

  Future<void> _openLines() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => RevenueLinesScreen(membership: widget.membership)),
    );
    if (mounted) _reload();
  }

  Widget _toolRow(IconData icon, String text, Widget button) => Row(children: [
        Icon(icon, size: 20, color: AppColors.muted),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
        button,
      ]);

  Widget _importEntry() => SectionCard(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        child: Column(children: [
          if (_canEditLines)
            _toolRow(Icons.tune, '收款方式、營收分類照你的店調整',
                TextButton(key: const Key('revenue-lines'), onPressed: _openLines, child: const Text('調整'))),
          if (_canEditLines) Divider(height: 1, color: AppColors.line),
          _toolRow(Icons.import_export, _posImport ? '上傳 POS 報表（iCHEF、Eats365、肚肚）帶入營收，或匯出 Excel' : '從舊系統搬營收過來、或匯出 Excel',
              TextButton(key: const Key('revenue-import'), onPressed: _openImport, child: const Text('匯入、匯出'))),
        ]),
      );

  /// 補登前幾天：先列出還沒記的日子，點了直接打開那一天（第三份報告 2026-12-30：原本打開昨天，昨天記過了變成修改營收）
  Future<void> _openPast() async {
    final t = bizToday(), yesterday = DateTime(t.year, t.month, t.day - 1);
    final app = AppScope.of(context), id = widget.membership.storeId;
    // 只看得到昨天和今天的正職：能補的就是昨天
    if (!app.canSeeMoney(widget.membership, area: 'revenue')) return _open(startDate: yesterday);
    final (data, hours) = await (
      _future.then<_RevenueData?>((v) => v, onError: (_) => null),
      app.repo.storeHours(id).then<StoreHours?>((v) => v, onError: (_) => null),
    ).wait;
    if (!mounted) return;
    if (data == null) return _open(startDate: yesterday);
    final days = revenueMissingDays([for (final e in [...data.week, ...data.entries]) e.bizDate], t, first: data.first, closed: hours?.closed ?? const []);
    final other = DateTime(1);
    var d = await showModalBottomSheet<DateTime>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('補登哪一天？', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
            const SizedBox(height: 4),
            Text(days.isEmpty ? '最近一個月都記好了。' : '最近一個月還有 ${days.length} 天沒記：', key: const Key('rev-past-note'), style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final x in days)
                OutlinedButton(
                  key: Key('rev-miss-${x.month}-${x.day}'),
                  onPressed: () => Navigator.pop(c, x),
                  child: Text(DateFormat('M/d（E）', 'zh_TW').format(x)),
                ),
            ]),
            const SizedBox(height: 12),
            TextButton(key: const Key('rev-past-other'), onPressed: () => Navigator.pop(c, other), child: const Text('選別的日子')),
          ]),
        ),
      ),
    );
    if (d == other && mounted) {
      d = await showDatePicker(context: context, initialDate: yesterday, firstDate: DateTime(2025), lastDate: t, currentDate: t);
    }
    if (d != null && mounted) await _open(startDate: d);
  }

  /// 公版：上面的工具收成一排（圖示＋小字，跟訂位頁同一種）。原本是一顆按鈕加兩列長說明，
  /// 再加星期平均，要往下滑一整頁才看得到最近一天的營收（操作驗收 2026-12-22）。
  /// 還沒有任何營收的店照舊用 [_importEntry]（有說明，第一次才知道可以搬資料進來）
  Widget _toolbar() => Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
        // 補登前幾天（修改清單 #39：按鈕只寫今天，不知道可以補登）：從昨天開始，表單裡點日期可以換
        if (_canWrite)
          ReadOnlyGate(
            label: '補登前幾天',
            child: LabeledIconButton(
              key: const Key('rev-past'),
              icon: const Icon(Icons.history),
              label: '補登前幾天',
              color: AppColors.primary,
              onPressed: _openPast,
            ),
          ),
        if (_canEditLines)
          LabeledIconButton(
              key: const Key('revenue-lines'),
              icon: const Icon(Icons.tune),
              label: '收款方式',
              color: AppColors.primary,
              onPressed: _openLines),
        // 客人先付的訂金（ops 0370，C-26）；早餐店、飲料店沒有這種客人，不放
        if (AppConfig.selfSignup && widget.membership.isManager && !posStoreOf(context))
          LabeledIconButton(
              key: const Key('revenue-deposits'),
              icon: const Icon(Icons.savings_outlined),
              label: '訂金',
              color: AppColors.primary,
              onPressed: () => Navigator.push<void>(
                  context, MaterialPageRoute(builder: (_) => GuestDepositsScreen(membership: widget.membership)))),
        if (_canImport)
          LabeledIconButton(
              key: const Key('revenue-import'),
              icon: const Icon(Icons.import_export),
              label: '匯入匯出',
              color: AppColors.primary,
              onPressed: _openImport),
      ]);

  /// 這個月合計、登記幾天、平均一天多少（原本營收頁看不到本月合計，要回總覽看；操作驗收 2026-12-22，兩家店也開）。
  /// 已扣退款／折讓、含另計的活動收入 [events]（null＝讀不到，不寫合計），跟總覽同一個數字；
  /// 整天沒做生意（全是 0）的日子不算進平均
  Widget _monthTotal(DateTime month, List<RevenueEntry> list, DateTime today, double? events) {
    final past = [for (final e in list) if (!e.bizDate.isAfter(today)) e];
    final days = past.where((e) => e.received != 0 || e.guests > 0).length;
    final sum = list.fold<double>(0, (a, e) => a + e.netReceived);
    // 平均只算到今天：先記到以後的（以前記的、匯入的）不能只加錢、不加天數。只有退款的那天不算一天，退的錢照樣扣（Codex P2）
    final soFar = past.fold<double>(0, (a, e) => a + e.netReceived);
    final now = bizMonth();
    final title = month.year == now.year && month.month == now.month ? '本月營收' : '${month.month} 月營收';
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5, fontFeatures: tabular);
    return SectionCard(
      key: const Key('revenue-month-total'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 2),
            if (events == null)
              Text('合計讀不到，往下拉再試一次', style: muted.copyWith(color: AppColors.warn))
            else
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(ntd((sum + events).round()),
                    style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.figure, fontFeatures: tabular)),
              ),
            if (events != null && events != 0) Text('含活動收入 ${ntd(events.round())}', style: muted),
          ]),
        ),
        if (days > 0)
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('登記 $days 天', style: muted),
            Text('平均每天 ${ntd((soFar / days).round())}', style: muted),
          ]),
      ]),
    );
  }

  AppState? _app;

  /// 「開始使用」的登記營收：切到這一頁就直接打開今天的表單（登記過就是修改，不會重複；第四批驗收 2026-12-03）
  void _onAction() {
    final app = _app;
    if (app == null || app.actionRequest.value != 'revenue.new') return;
    app.actionRequest.value = null;
    if (!_canWrite) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _open(closing: posStoreOf(context));
    });
  }

  @override
  void initState() {
    super.initState();
    settingsChanged.addListener(_onSettingsChanged);
    posRevenueChanged.addListener(_onPosRevenue);
    overviewDataChanged.addListener(_onDataChanged);
    shownTab.addListener(_onShownTab);
  }

  @override
  void dispose() {
    _app?.actionRequest.removeListener(_onAction);
    settingsChanged.removeListener(_onSettingsChanged);
    posRevenueChanged.removeListener(_onPosRevenue);
    overviewDataChanged.removeListener(_onDataChanged);
    shownTab.removeListener(_onShownTab);
    super.dispose();
  }

  /// 點單收錢、退款了：營收頁看得到就馬上重讀，看不到就等切回來（GPT 第二輪 P0）
  bool _posStale = false;
  void _onPosRevenue() {
    if (!mounted || !_started) return;
    if (shownTab.value == null || shownTab.value == '營收') {
      _reload();
    } else {
      _posStale = true;
    }
  }

  /// 掌燈：在別頁用收銀機的錢付貨款、還代墊、放零用金，那天的應有現金會變：切回來再重讀（在這一頁改的，存好自己就會重讀）
  void _onDataChanged() {
    if (AppConfig.selfSignup && mounted && _started && shownTab.value != null && shownTab.value != '營收') _posStale = true;
  }

  void _onShownTab() {
    if (_posStale && mounted && shownTab.value == '營收') {
      _posStale = false;
      _reload();
    }
  }

  /// 公版「更多 → 設定」改了收款方式、營收分類回來：重讀（修改清單 #31，Codex P2）
  void _onSettingsChanged() {
    if (mounted && _started) _reload();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (!identical(app, _app)) {
      _app?.actionRequest.removeListener(_onAction);
      _app = app..actionRequest.addListener(_onAction);
      _onAction();
    }
    if (_started) return;
    _started = true;
    _future = _load();
  }

  Future<_RevenueData> _load() async {
    final repo = AppScope.of(context).repo;
    final id = widget.membership.storeId;
    final month = _month;
    final today = bizToday();
    final monthEnd = DateTime(month.year, month.month + 1, 0);
    // 星期平均（本月／近 4 週／近 12 週）以今天為準，不跟著切換的月份
    final weekFrom = today.subtract(const Duration(days: 84));
    final (list, week, last, ichef, first, lines, all) = await (
      repo.revenueDays(id, month, monthEnd),
      repo.revenueEntriesBetween(id, weekFrom, DateTime(today.year, today.month + 1, 0)),
      _excelSynced ? repo.lastExcelSync(id) : Future<DateTime?>.value(),
      // iCHEF 沒資料或讀不到（舊資料庫）不影響營收列表
      repo.ichefDays(id, from: month, to: monthEnd).catchError((_) => <DateTime>{}),
      repo.firstRevenueDate(id),
      // 用自己分類的店（ops 0185）：每天的收款方式、營收分類照自己的
      repo.revenueLines(id),
      // 兩家店的日報表有另計的「活動收入」（不在每天那幾列）：月合計要含它，才跟總覽的本月營收一樣
      // 讀不到是 null：合計那一格直接說讀不到，不能當成沒有活動收入、少算了還看不出來（Codex P2）
      AppConfig.selfSignup
          ? Future<List<DailyRevenue>?>.value(const [])
          : repo.dailyRevenueBetween(id, month, monthEnd, withEvents: true).then<List<DailyRevenue>?>((v) => v, onError: (_) => null),
    ).wait;
    final events = all?.where((r) => r.event).fold<double>(0, (a, r) => a + r.revenue);
    final own = lines.hasOwnCardRate || list.any((e) => e.cardOwn != 0);
    // 共用的費率照看的那個月（老闆可以設「從哪個月開始」），跟損益同一個；只有老闆讀得到，店長是 null（Codex P2）
    double? rate = 0;
    if (own) {
      final ms = await repo.plMonthSettings(id, [month]);
      rate = ms?[DateTime(month.year, month.month)]?.cardFeeRate;
    }
    return _RevenueData(month, list, week, last, ichef, first, lines, events, rate);
  }

  Future<List<ItemSale>> _itemsFor(DateTime d) =>
      _items[d] ??= AppScope.of(context).repo.itemSales(widget.membership.storeId, d);

  /// 每次重新載入 +1：月累計卡跟著重新查詢（審查 P2）
  int _version = 0;

  void _reload() => setState(() {
        _items.clear();
        _version++;
        _future = _load();
      });

  // App 開著過了換日：停在這個月的換到新的月份，同一個月就重讀（「今天」、星期平均跟著換）
  @override
  void onBizDayChanged(DateTime was, DateTime now) {
    if (!_started || !isMonthOf(_month, was)) return;
    isMonthOf(_month, now) ? _reload() : _switchMonth(DateTime(now.year, now.month));
  }

  void _switchMonth(DateTime m) {
    widget.onMonthChanged?.call(m);
    setState(() {
      _month = m;
      _future = _load();
    });
  }

  Future<void> _open({RevenueEntry? entry, DateTime? startDate, bool closing = false}) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
          builder: (_) => RevenueFormScreen(
              membership: widget.membership, entry: entry, startDate: startDate, closing: closing)),
    );
    if (saved == true) _reload();
  }

  /// 日結明細（公版，ZG-04）：收款合計、分類合計、差額一眼看完；查帳不用進修改畫面
  Future<void> _showDay(RevenueEntry e, RevenueLineSet lines) async {
    final d = _dayCheck(e, lines, widget.membership.storeId);
    final amounts = e.lines ?? const <String, double>{};
    final pays = lines.inUse && e.lines != null
        ? [for (final l in lines.shown('pay', amounts)) if ((amounts[l.id] ?? 0) != 0) (l.name, amounts[l.id]!)]
        : [('現金', e.cash), ('刷卡', e.creditCard + e.amex)];
    final edit = _canEditRow(e);
    Widget row(String k, String v, {Color? color, bool bold = false, Key? key}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(k, style: TextStyle(color: bold ? null : AppColors.muted))),
            Text(v, key: key, style: TextStyle(color: color, fontWeight: bold ? FontWeight.w700 : null)),
          ]),
        );
    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${DateFormat('M/d（E）', 'zh_TW').format(e.bizDate)} 日結',
                style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
            const SizedBox(height: 4),
            if (!StoreFeatures.guestsOff(widget.membership.storeId))
              Text(_guestText(e.guests), style: TextStyle(color: AppColors.muted)),
            const Divider(height: 24),
            row(e.refundTotal > 0 ? '原收' : '收款合計', ntd(e.received), bold: e.refundTotal == 0, key: const Key('day-received')),
            for (final (k, v) in pays) row('　$k', ntd(v)),
            // 退款／折讓（ops 0288，公版）：從這天的營收扣
            if (e.refundTotal > 0) ...[
              row('退款／折讓', ntdLess(e.refundTotal), color: AppColors.bad, key: const Key('day-refund')),
              if (e.posRefund > 0) row('　點單退款（自動）', ntdLess(e.posRefund)),
              if (e.posRefund > 0 && e.refund > 0) row('　手記', ntdLess(e.refund)),
              row('淨收', ntd(e.netReceived), bold: true),
            ],
            // 打烊實點現金（第 5 批 C-19）
            if (e.cashCounted != null) ...[
              const SizedBox(height: 8),
              row('實點現金', ntd(e.cashCounted!), bold: true, key: const Key('day-counted')),
              if (e.cashDue != null) row('　應有現金', ntd(e.cashDue!), key: const Key('day-cash-due')),
              // 怎麼算的：拿收銀機的錢付過貨款、還過代墊的日子，跟上面的現金收入不會一樣
              if (cashDueText(e) case final t?)
                Padding(
                  padding: const EdgeInsets.only(left: 14, bottom: 4),
                  child: Text(t, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
                ),
              if (e.cashDiff case final x?)
                x.abs() < 1
                    ? row('　對得上', '')
                    : row('　${x < 0 ? '短收' : '溢收'}', ntd(x.abs()), color: x < 0 ? AppColors.bad : null, key: const Key('day-cash-diff')),
              // 點完之後又收、又退（ops 0387）：上面的應有是點的那時候的
              if (cashSinceText(e) case final t?)
                Text(t, key: const Key('day-cash-since'), style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
            ],
            const SizedBox(height: 8),
            row('分類合計', d.noLines ? '未填分類' : ntd(d.base), bold: true, key: const Key('day-base')),
            for (final p in d.parts) row('　${p.label}', ntd(p.amount)),
            if (d.mismatch) ...[
              const Divider(height: 24),
              row('差額', ntd(d.gap.round()),
                  bold: true, color: e.gapPending || e.gapReason == null ? AppColors.warn : null, key: const Key('day-gap')),
              if (e.gapPending) row('', '待核對', color: AppColors.warn),
              if (e.gapReason != null) Text('原因：${e.gapReason}', style: TextStyle(color: AppColors.muted)),
            ],
            if (edit) ...[
              const SizedBox(height: 20),
              ReadOnlyGate(
                label: '修改',
                child: OutlinedButton.icon(
                  key: const Key('day-edit'),
                  onPressed: () => Navigator.pop(c, true),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('修改'),
                ),
              ),
            ],
          ]),
        ),
      ),
    );
    if (go == true && mounted) _open(entry: e);
  }

  /// 日報表先打好、還沒營業的日子（例：隱城 11/8 員旅，全是 0）不顯示（老闆 2026-11-05）
  static List<RevenueEntry> _shown(List<RevenueEntry> all, DateTime today) => [
        for (final e in all)
          if (!(e.bizDate.isAfter(today) && e.received == 0 && e.guests == 0 && e.detailTotal == 0)) e
      ];

  /// 今天已經登記過了沒（公版：按鈕寫「修改今天的營收」，試用報告 2026-12-02 B）；重新載入中先用上一次的
  bool _hasToday = false;

  @override
  // 往下捲時浮動按鈕收起來，不蓋住清單右邊的金額（試用報告 2026-12-02）
  Widget build(BuildContext context) => ScrollHidesFab(builder: (_, showFab) => Scaffold(
        floatingActionButton: !showFab || !_canWrite
            ? null
            : FutureBuilder<_RevenueData>(
                future: _future,
                builder: (context, snap) {
                  final data = snap.data;
                  if (AppConfig.selfSignup && data != null) {
                    final t = bizToday();
                    _hasToday = data.week.any((e) => DateUtils.isSameDay(e.bizDate, t));
                  }
                  final edit = AppConfig.selfSignup && _hasToday;
                  // 早餐店、飲料店：點單收的錢自動記好了，打烊只要點現金（老闆 2026-12-22）
                  final closing = edit && posStoreOf(context);
                  final main = ReadOnlyGate(label: closing ? '打烊點現金' : '登記營收', child: FloatingActionButton.extended(
                    heroTag: 'rev-main',
                    onPressed: () => _open(closing: closing),
                    icon: Icon(closing ? Icons.payments_outlined : edit ? Icons.edit_outlined : Icons.add),
                    label: Text(closing ? '打烊點現金' : edit ? '修改今天的營收' : '登記營收'),
                  ));
                  // 公版的「補登前幾天」搬到清單最上面（ChatGPT 驗收 ZG-07：兩顆浮動按鈕疊起來會蓋住當天的資料）
                  return main;
                },
              ),
        body: FutureBuilder<_RevenueData>(
          future: _future,
          builder: (context, snap) {
            final loading = snap.connectionState != ConnectionState.done;
            if (snap.hasError && !loading) return ErrorView(message: friendlyError(snap.error!), onRetry: _reload);
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            // 換月份載入中：先留著上一個月的畫面（變淡），月份列已經換成新的月份
            final data = snap.data!;
            final today = bizToday();
            final list = _shown(data.entries, today);
            final banner = _excelSynced ? _SyncBanner(last: data.last, canWrite: _canWrite) : null;
            final min = RevenueMonths.earliest(data.first);
            final nav = MonthSwitcher(
              key: const Key('revenue-month'),
              month: _month,
              min: min,
              max: RevenueMonths.latest(today),
              onChanged: _switchMonth,
            );
            if (data.first == null && list.isEmpty) {
              // 最後一張卡片要整張捲得到浮動按鈕上面（BIZ-1218 #23）
              return ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 128), children: [
                if (banner != null) banner,
                if (_canImport) _importEntry(),
                if (_canExportOnly) _exportEntry(),
                const SizedBox(height: 120),
                Text(
                    !_canWrite
                        ? '還沒有同步到營收資料'
                        // 公版正職（開關關著）只看得到近兩天：空的不代表這家店沒有紀錄（GPT63D-12）
                        : AppConfig.selfSignup && !AppScope.of(context).canSeeMoney(widget.membership, area: 'revenue')
                            ? '昨天、今天還沒有日結\n按右下角「登記營收」記今天的'
                            : '還沒有營收紀錄\n按右下角「登記營收」新增第一天',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.muted)),
              ]);
            }
            // 列表上方：月份切換＋同步說明（若有）＋星期平均＋這個月的品項累計
            final total = list.isNotEmpty && AppScope.of(context).canSeeMoney(widget.membership, area: 'revenue')
                ? _monthTotal(data.month, list, today, data.events)
                : null;
            final headers = <Widget>[
              nav,
              // 固定佔一格：載入條出現、消失時，下面的卡片位置不變，品項累計才不會被重建、重查
              SizedBox(height: 2, child: loading ? const LinearProgressIndicator(minHeight: 2) : null),
              MonthLockBar(storeId: widget.membership.storeId, month: _month),
              // 兩家店也有這個月的合計（老闆 2026-12-22）：沒有公版那排按鈕，直接放在月份下面
              if (!AppConfig.selfSignup && total != null) total,
              if (banner != null) banner,
              if (AppConfig.selfSignup && (_canWrite || _canImport)) _toolbar(),
              if (_canExportOnly) _exportEntry(),
              if (AppConfig.selfSignup && total != null) total,
              // 外送抽成跟現在的抽成 % 對不上的日子（BIZ-1218 #01）：老闆、店長可以勾選、看差額、重算
              if (widget.membership.isManager && deliveryFeeMismatches(data.entries, data.lines, sharedRate: data.cardRate).isNotEmpty)
                _feeMismatchCard(data),
              // 公版的正職、開關關著（ops 0209，第四份報告 Q09）：只看得到昨天和今天，不算星期平均
              if (AppConfig.selfSignup && !AppScope.of(context).canSeeMoney(widget.membership, area: 'revenue'))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text('僅顯示今天和昨天的日結，歷史紀錄與月合計限老闆、店長查看。',
                      key: const Key('revenue-money-note'),
                      textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                )
              else
                _WeekdayStats(
                    month: data.month,
                    monthEntries: list,
                    entries: _shown(data.week, today),
                    multi: isMultiLineStore(widget.membership.storeId),
                    noGuests: StoreFeatures.guestsOff(widget.membership.storeId)),
              // 銷售品項累計（老闆 2026-11-13）：只算有 iCHEF 的日子，沒有的列「未計入」；跟著切換的月份
              if (data.ichef.isNotEmpty)
                MonthItemsSection(
                  storeId: widget.membership.storeId,
                  version: _version,
                  load: AppScope.of(context).repo.monthItemSales,
                  entries: list,
                  ichef: data.ichef,
                  month: data.month,
                  wrap: (child) => SectionCard(child: child),
                ),
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: Text('${data.month.year} 年 ${data.month.month} 月沒有營收紀錄',
                      textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
                ),
            ];
            final offset = headers.length;
            return RefreshIndicator(
              onRefresh: () async => _reload(),
              child: ListView.separated(
                // 月份只有幾天、清單不滿一頁也要能下拉更新
                physics: const AlwaysScrollableScrollPhysics(),
                // 底部留 96：浮動按鈕高 56＋邊距 16，再多一點，捲到底最後一列才不會被蓋住
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 128),
                itemCount: list.length + offset,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  if (i < offset) return headers[i];
                  final e = list[i - offset];
                  final day = DateTime(e.bizDate.year, e.bizDate.month, e.bizDate.day);
                  final fromIchef = data.ichef.contains(day);
                  return Opacity(
                    opacity: loading ? 0.5 : 1,
                    child: _RevenueTile(
                        e: e,
                        lines: data.lines,
                        storeId: widget.membership.storeId,
                        ichef: fromIchef,
                        items: fromIchef ? _itemsFor(day) : null,
                        // 公版：先看日結明細（收款、分類、差額），要改再按「修改」（ChatGPT 驗收 ZG-04）
                        onTap: AppConfig.selfSignup
                            ? () => _showDay(e, data.lines)
                            : _canOpenRow(e)
                                ? () => _open(entry: e)
                                : null),
                  );
                },
              ),
            );
          },
        ),
      ));
}

/// 營收頁一次載入的資料：[month] 是這批資料的月份（換月份載入中，畫面上的月份列可能已經是下一個月）
class _FeePick {
  _FeePick(this.e, this.had, this.now);
  final RevenueEntry e;
  final double had, now;
  bool on = true;
}

class _RevenueData {
  const _RevenueData(this.month, this.entries, this.week, this.last, this.ichef, this.first, this.lines, this.events, this.cardRate);
  final DateTime month;
  /// 這個月的每日營收（新到舊）
  final List<RevenueEntry> entries;
  /// 星期平均用：近 12 週＋本月
  final List<RevenueEntry> week;
  final DateTime? last;
  /// 這個月有 iCHEF 資料的營業日
  final Set<DateTime> ichef;
  /// 最早一筆營收的營業日（月份最早切到哪）
  final DateTime? first;
  /// 這家店的收款方式、營收分類（ops 0185；沒有＝空的，照原本的固定欄位）
  final RevenueLineSet lines;
  /// 這個月另計的活動收入（只有兩家店的日報表有；列表只列每天的，月合計要加上）；null＝讀不到
  final double? events;
  /// 全店共用的刷卡費率（有收款方式填了自己的費率才讀；ops 0370）
  final double? cardRate; // 那個月共用的刷卡費率；讀不到＝null
}

/// 一天的收款合計 vs 分類合計（列表和日結明細同一套）
/// 當日占比：分母＝各項合計，與總覽的占比條同一算法；小城外的明細含訂金，隱城不含（用各組成項加總，依店別）
/// 公版：營收分類一個都沒填（只記實收）寫「未填分類」、不標橘色，不是「明細不符」（ChatGPT 報告 ZG-03，老闆 2026-12-07）
({List<RevenuePart> parts, double base, bool noLines, bool mismatch, double gap}) _dayCheck(
    RevenueEntry e, RevenueLineSet lines, String storeId) {
  final amounts = e.lines ?? const <String, double>{};
  final parts = lines.inUse && e.lines != null
      ? lineParts(lines, amounts, onlyNonZero: true)
      : revenueParts(storeId,
          drinks: e.drinks, food: e.food, project: e.project, coffee: e.coffee, ramen: e.ramen, deposit: e.deposit);
  final base = parts.fold<double>(0, (a, p) => a + p.amount);
  final noLines = AppConfig.selfSignup && base.abs() < 1 && e.received.abs() >= 1;
  final gap = e.received - base;
  return (parts: parts, base: base, noLines: noLines, mismatch: !noLines && gap.abs() >= 1, gap: gap);
}

/// 列表上的差額標記：兩家店照舊「明細不符」；公版寫了原因就寫原因、標了待核對就寫待核對（ops 0197，修改清單 #33）。
/// 公版連差多少一起寫，不用點進去才知道（ChatGPT 驗收 ZG-04）
String _gapMark(RevenueEntry e, double gap) {
  if (!AppConfig.selfSignup) return '・明細不符';
  final amt = ntd(gap.abs().round());
  if (e.gapPending) return '・差 $amt 待核對';
  final r = e.gapReason;
  if (r == null) return '・差 $amt';
  return '・差 $amt：${r.characters.length > 10 ? '${r.characters.take(10)}…' : r}';
}

/// 咖啡該打進 iCHEF 的日子，iCHEF 裡的咖啡比咖啡收入少（ops 0388；清單、表單共用）
String _coffeeShortText(RevenueEntry e) => 'iCHEF 的咖啡只有 ${ntd(e.ichefCoffee!)}：可能漏打，或品項沒放在「咖啡」類別';

class _RevenueTile extends StatelessWidget {
  const _RevenueTile(
      {required this.e, required this.onTap, required this.storeId, this.lines = RevenueLineSet.empty, this.ichef = false, this.items});
  final RevenueEntry e;
  final RevenueLineSet lines;
  final String storeId;
  final VoidCallback? onTap;
  /// 這天的來客、酒水、餐食、現金、刷卡由 iCHEF 帶入（0096）
  final bool ichef;
  final Future<List<ItemSale>>? items;

  @override
  Widget build(BuildContext context) {
    final multi = isMultiLineStore(storeId);
    // 小城外的客單＝調酒收入 ÷ 來客數（與小城外 Excel 相同）；其他用扣掉退款的營收，跟總覽一樣（測試報告 C-16）
    final avg = ticketOf([e], multi: multi);
    final amounts = e.lines ?? const <String, double>{};
    final useLines = lines.inUse && e.lines != null;
    final d = _dayCheck(e, lines, storeId);
    final parts = d.parts;
    final base = d.base;
    final noLines = d.noLines;
    final mismatch = d.mismatch;
    // 有 iCHEF 的日子照 iCHEF；日報表不一樣的寫出來，要有人看一下（ops 0388，只有咖啡該打進 iCHEF 的日子有日報表的數字）
    final off = ichef ? e.reportDiff : 0;
    double share(double v) => base > 0 ? v / base : 0;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.lg),
      onTap: onTap,
      child: SectionCard(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // 日期放大一級並用主題金色（老闆 2026-11-13），原本是預設 14、白字
                Text(DateFormat('M/d（E）', 'zh_TW').format(e.bizDate),
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: AppType.title, color: AppColors.primary)),
                const SizedBox(height: 4),
                Text(
                  '${StoreFeatures.guestsOff(storeId) ? '' : '${_guestText(e.guests)}${avg == null ? '' : '・客單 ${ntd(avg.round())}'}'}'
                  // 來源：只有接了日報表的店才分 Excel／App（試用報告 2026-12-02：公版以 App 登記為準，標「App」看不懂）
                  '${ichef ? '・iCHEF' : StoreFeatures.ofStore(storeId).excelSynced ? (e.source == 'import' ? '・Excel' : '・App') : (_importedRow(e) ? '・匯入' : '')}'
                  '${noLines ? '・未填分類' : mismatch ? _gapMark(e, d.gap) : ''}'
                  '${off == 0 ? '' : '・${noBreak('日報表${off > 0 ? '多' : '少'} ${ntd(off.abs().round())}')}'}',
                  style: TextStyle(
                      color: off != 0 || mismatch && (e.gapPending || e.gapReason == null) ? AppColors.warn : AppColors.muted,
                      fontSize: AppType.small),
                ),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(e.refundTotal > 0 ? '淨收 ${ntd(e.netReceived)}' : ntd(e.netReceived),
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: AppType.title)),
              const SizedBox(height: 2),
              // 退款／折讓（ops 0288，公版）：記在退款那天、從當天營收扣
              if (e.refundTotal > 0) ...[
                Text('原收 ${ntd(e.received)}', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                Text('退款 ${ntdLess(e.refundTotal)}',
                    key: const Key('tile-refund'), style: TextStyle(color: AppColors.bad, fontSize: AppType.small)),
              ],
              // 打烊點現金對不上的日子（第 5 批 C-19：原本要點進「修改」才看得到）
              if ((e.cashDiff ?? 0).abs() >= 1)
                Text('${e.cashDiff! < 0 ? '短收' : '溢收'} ${ntd(e.cashDiff!.abs())}',
                    key: const Key('tile-cash-diff'),
                    style: TextStyle(color: e.cashDiff! < 0 ? AppColors.bad : AppColors.muted, fontSize: AppType.small)),
              if (useLines) ...[
                for (final l in lines.shown('pay', amounts))
                  if ((amounts[l.id] ?? 0) != 0)
                    Text('${l.name} ${ntd(amounts[l.id]!)}', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ] else ...[
                Text('現金 ${ntd(e.cash)}', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                Text('刷卡 ${ntd(e.creditCard + e.amex)}', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                if (e.deposit != 0 && !multi)
                  Text('訂金 ${ntd(e.deposit)}', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ],
            ]),
            if (onTap != null) Icon(Icons.chevron_right, color: AppColors.muted),
          ]),
          if (base > 0) ...[
            const SizedBox(height: 10),
            // 一律用 Wrap：窄螢幕放不下就換行，金額不會被截成「85…」
            Wrap(spacing: 12, runSpacing: 4, children: [
              for (final p in parts) _chip(p.label, p.amount, share(p.amount), p.color),
            ]),
            const SizedBox(height: 8),
            MixBar(parts: parts, height: 6, showLegend: false),
          ],
          if (e.coffeeOutside || e.coffeeShort) ...[
            const SizedBox(height: 8),
            Text(e.coffeeOutside ? '咖啡 ${ntd(e.report?.coffee ?? e.coffee)} 沒打進 iCHEF，照日報表加上去了' : _coffeeShortText(e),
                style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
          ],
          if (items != null)
            _ItemSales(
                items: items!, coffee: e.coffee > 0 && !e.coffeeOutside && StoreFeatures.ofStore(storeId).ichefHasCoffee(e.bizDate)),
        ]),
      ),
    );
  }

  Widget _chip(String label, double v, double share, Color dot) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.circle, size: 7, color: dot),
        const SizedBox(width: 5),
        Flexible(
          child: Text('$label ${ntd(v)}・${pct(share)}',
              overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: AppType.small)),
        ),
      ]);
}

/// 星期平均（老闆 2026-10-12）：週一～週日各自的平均營業額、平均來客數、客單價。
/// 營業額＝收款合計扣退款（與列表大字相同）；客單＝合計營業額÷合計來客（小城外用調酒收入，與小城外 Excel 相同）。
class _WeekdayStats extends StatefulWidget {
  const _WeekdayStats({required this.entries, required this.month, required this.monthEntries, required this.multi, this.noGuests = false});
  final List<RevenueEntry> entries;
  /// 上面正在看的月份，和那個月的營收（第 5 批 C-31：切到 11 月，「本月」還是 12 月的）
  final DateTime month;
  final List<RevenueEntry> monthEntries;
  final bool multi;
  /// 公版店家選了不記來客數（ops 0285）：不列來客、客單
  final bool noGuests;
  @override
  State<_WeekdayStats> createState() => _WeekdayStatsState();
}

class _WeekdayStatsState extends State<_WeekdayStats> {
  String _range = '4w'; // month＝正在看的月份、4w＝近 4 週、12w＝近 12 週
  static bool _open = false; // 公版：點開過就一路開著（換月份、切分頁回來不用再點）
  Map<String, String> get _ranges => {'month': '${widget.month.month} 月', '4w': '近 4 週', '12w': '近 12 週'};
  static const _names = ['一', '二', '三', '四', '五', '六', '日'];

  List<RevenueEntry> _pick() {
    final today = bizToday();
    if (_range == 'month') return [for (final e in widget.monthEntries) if (!e.bizDate.isAfter(today)) e];
    final days = _range == '4w' ? 28 : 84;
    final from = today.subtract(Duration(days: days));
    return widget.entries.where((e) => e.bizDate.isAfter(from) && !e.bizDate.isAfter(today)).toList();
  }

  @override
  Widget build(BuildContext context) {
    // 公版：登記不到兩週，每個星期只有一天，平均沒有意義（修改清單 #43）；先說還差幾天
    if (AppConfig.selfSignup) {
      final today = bizToday();
      final n = widget.entries.where((e) => !e.bizDate.isAfter(today)).length;
      if (n < 14) {
        return SectionCard(
          child: Row(children: [
            Icon(Icons.insights_outlined, size: 20, color: AppColors.muted),
            const SizedBox(width: 8),
            Expanded(
              child: Text('星期平均：登記滿兩週（14 天）的營收後出現，現在 $n 天',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            ),
          ]),
        );
      }
    }
    final rows = List.generate(7, (_) => <RevenueEntry>[]);
    for (final e in _pick()) {
      rows[e.bizDate.weekday - 1].add(e);
    }
    // 扣掉退款／折讓，跟月合計同一個算法（程式碼檢查 AC-37，2026-12-22）；來客只除以有填的天數
    final stats = [for (final r in rows) r.isEmpty ? null : weekdayStat(r, multi: widget.multi)];
    final avg = [for (final s in stats) s?.avg];
    final best = avg.whereType<double>().fold<double>(0, (a, v) => v > a ? v : a);
    final head = TextStyle(color: AppColors.muted, fontSize: AppType.small);
    const cell = TextStyle(fontSize: AppType.small, fontFeatures: [FontFeature.tabularFigures()]);
    final chips = [
      for (final k in _ranges.keys)
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: SelectChip(
            label: Text(_ranges[k]!, style: const TextStyle(fontSize: AppType.small)),
            selected: _range == k,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => setState(() => _range = k),
          ),
        ),
    ];
    // 公版：平常只寫哪一天最好，點開才看整張表（操作驗收 2026-12-22）；兩家店照舊整張攤開
    final foldable = AppConfig.selfSignup;
    final top = best > 0 ? avg.indexOf(best) : -1;
    final header = Semantics(
      button: true,
      child: InkWell(
        key: const Key('weekday-toggle'),
        onTap: () => setState(() => _open = !_open),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(children: [
            const Text('星期平均', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(top < 0 ? '' : '週${_names[top]}最高 ${ntd(best.round())}',
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontFeatures: tabular)),
            ),
            const SizedBox(width: 4),
            Icon(_open ? Icons.expand_less : Icons.expand_more, color: AppColors.muted),
          ]),
        ),
      ),
    );
    if (foldable && !_open) {
      return SectionCard(padding: const EdgeInsets.fromLTRB(16, 4, 12, 4), child: header);
    }
    return SectionCard(
      padding: foldable ? const EdgeInsets.fromLTRB(16, 4, 12, 16) : const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (foldable) ...[
          header,
          Row(mainAxisAlignment: MainAxisAlignment.end, children: chips),
        ] else
          Row(children: [
            const Expanded(child: Text('星期平均', style: TextStyle(fontWeight: FontWeight.w600))),
            ...chips,
          ]),
        const SizedBox(height: 8),
        Row(children: [
          SizedBox(width: 44, child: Text('星期', style: head)),
          Expanded(child: Text('平均營業額', textAlign: TextAlign.right, style: head)),
          if (!widget.noGuests) ...[
            SizedBox(width: 64, child: Text('來客', textAlign: TextAlign.right, style: head)),
            SizedBox(width: 72, child: Text('客單', textAlign: TextAlign.right, style: head)),
          ],
        ]),
        const Divider(height: 12),
        for (var i = 0; i < 7; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: () {
              final r = rows[i];
              if (r.isEmpty) {
                // 每一欄各放一個「—」，跟上面的數字對齊（第四批驗收 2026-12-03：只有營業額那欄有，看起來像漏了）
                final none = cell.copyWith(color: AppColors.muted);
                return Row(children: [
                  SizedBox(width: 44, child: Text('週${_names[i]}', style: cell)),
                  Expanded(child: Text('—', textAlign: TextAlign.right, style: none)),
                  if (!widget.noGuests) ...[
                    SizedBox(width: 64, child: Text('—', textAlign: TextAlign.right, style: none)),
                    SizedBox(width: 72, child: Text('—', textAlign: TextAlign.right, style: none)),
                  ],
                ]);
              }
              final s = stats[i]!;
              final top = avg[i] == best && best > 0;
              return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 44,
                  child: Text('週${_names[i]}',
                      style: cell.copyWith(fontWeight: top ? FontWeight.w700 : null, color: top ? AppColors.primary : null)),
                ),
                Expanded(
                  child: Text('${ntd(avg[i]!.round())}（${r.length}天）',
                      textAlign: TextAlign.right,
                      style: cell.copyWith(fontWeight: top ? FontWeight.w700 : null, color: top ? AppColors.primary : null)),
                ),
                // 整數就不帶小數（試用報告 2026-12-02：「12.0 位」）
                if (!widget.noGuests) ...[
                  SizedBox(
                      width: 64,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text(s.guests == null ? '—' : '${countText(s.guests!)} 位', textAlign: TextAlign.right, style: cell),
                        // 沒填來客的日子不算進平均，寫出來免得看起來人少（測試報告 C-17）
                        if (s.missing > 0)
                          Text('${s.missing} 天沒填',
                              style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, fontFeatures: tabular)),
                      ])),
                  SizedBox(
                    width: 72,
                    child: Text(s.ticket == null ? '—' : ntd(s.ticket!.round()), textAlign: TextAlign.right, style: cell),
                  ),
                ],
              ]);
            }(),
          ),
        const SizedBox(height: 4),
        InfoLine(
          icon: null,
          padding: EdgeInsets.zero,
          text: '粗體是平均最高的那天',
          detail: widget.noGuests
              ? '平均營業額＝該星期幾每天的平均。'
              : '平均營業額＝該星期幾每天的平均；來客、客單只算有填來客的日子；客單＝${widget.multi ? '酒吧收入' : '營業額'}合計 ÷ 來客合計。',
        ),
      ]),
    );
  }
}

/// 營收由 Dropbox 同步時，列表上方的一行狀態（點 ⓘ 看完整說明）
class _SyncBanner extends StatelessWidget {
  const _SyncBanner({required this.last, required this.canWrite});
  final DateTime? last;
  final bool canWrite;
  @override
  Widget build(BuildContext context) => InfoLine(
        text: '每 2 小時從日報表同步・${last == null ? '尚無紀錄' : '最後更新 ${DateFormat('M/d HH:mm').format(last!)}'}',
        detail: canWrite
            ? '營收以 Dropbox 日報表為準。還沒進日報表的日子可以先手動登記（暫記）；之後日報表匯入同一天時，會自動以日報表為準覆蓋暫記。'
            : '營收以 Dropbox 日報表為準，早上 7 點到晚上 11 點每 2 小時檢查一次，有變動就更新。',
      );
}

/// 新增／修改一天的營收
class RevenueFormScreen extends StatefulWidget {
  const RevenueFormScreen({super.key, required this.membership, this.entry, this.startDate, this.closing = false});
  final Membership membership;
  final RevenueEntry? entry;
  /// 早餐店、飲料店打烊：點單收的錢已經自動記好，先只放點現金那一段，要補別的再打開（老闆 2026-12-22）
  final bool closing;
  /// 新增時先開哪一天（沒給＝今天的營業日）；公版「補登前幾天的營收」從昨天開始
  final DateTime? startDate;
  @override
  State<RevenueFormScreen> createState() => _RevenueFormScreenState();
}

class _RevenueFormScreenState extends State<RevenueFormScreen> {
  static const _fields = ['cash', 'card', 'amex', 'deposit', 'guests', 'drinks', 'food', 'project', 'coffee', 'ramen'];
  final _c = {for (final f in _fields) f: TextEditingController()};
  final _note = TextEditingController();
  // 日結差額（ops 0197，修改清單 #33；只有公版）：差額原因、先標待核對
  final _gapReason = TextEditingController();
  bool _gapPending = false;
  // 打烊實點現金（ops 0237，只有用自己分類的店）：跟「現金」那一格比，算溢收／短收
  final _cashCount = TextEditingController();
  // 點單的店（ops 0368，測試報告 E-25）：那一格改填抽屜裡全部的錢，找零金、交班收走的由 App 算；null＝照舊自己扣
  PosDrawerSetup? _setup;
  // 退款／折讓（ops 0288，只有用自己分類的店）：記在退款那天，從當天營收扣
  final _refund = TextEditingController();
  // 手記退款是從收銀機退現金（ops 0295）：應有現金跟著扣，不然實點對了也被算成短收、退款扣兩次（Codex P2）
  bool _refundCash = false;
  /// 用自己分類的店（ops 0185）：照店的收款方式、營收分類填，一個一格（key＝分類的 id）
  RevenueLineSet _lineSet = RevenueLineSet.empty;
  final _lc = <String, TextEditingController>{};
  bool get _useLines => _lineSet.inUse;
  RevenueEntry? _existing; // 這一天已有的紀錄（修改模式）
  IchefDay? _ichef; // 小城外這天的 iCHEF（沒有 iCHEF 資料是 null），見 _cashAuto
  // 那天從收銀機拿現金付的貨款（ops 0361，只有公版）：應有現金扣掉；讀不到要說，不然會被當成短收
  DrawerOut? _drawerOut;
  bool _drawerFailed = false;
  // 這天要來、先付過訂金的客人（ops 0370，只有公版的老闆、店長）：提醒填進「訂金」那一格；讀不到就不提醒
  List<GuestDeposit> _depositsDue = const [];
  String? _ichefError; // 讀 iCHEF 現金失敗（跟「沒有 iCHEF 資料」不同）：不能儲存，要重試
  bool _ichefRetrying = false;
  String? _savedCheck; // 存檔後讀回來，資料庫算出的數字跟畫面不同時的說明
  // 公版：收款一個都沒填時寫在收款那一欄下面（[_save]）
  String? _payErr;
  bool _more = false; // 打烊點現金：打開了下面的收款明細
  String? _countErr;
  /// 只放點現金那一段（那天還沒有收款紀錄、不用自己分類的店照一般的表單）
  bool get _closingOnly => widget.closing && !_more && _useLines && _lineSet.drawerLine != null && _existing != null && !_readOnly;
  final _payKey = GlobalKey();
  bool _wrote = false; // 已經寫進資料庫（留在這頁時，離開要通知列表重新載入）
  bool _newRowUnread = false; // 新增成功但沒讀回那筆（不知道 id）：再存前要先讀回，免得再新增一筆撞同日唯一索引
  DateTime? _date;
  int _dayGen = 0; // 每換一次營業日就加 1：換日前送出、換日後才回來的回應一律丟掉，見 _stale
  bool _loading = true;
  bool _saving = false;
  String? _error;
  bool _started = false;
  // 填到一半按返回先問（公版實測 12/9）：讀完那天的資料時記一份，離開時跟現在比
  String _start = '';
  String _snap() => [
        for (final c in _c.values) c.text,
        for (final e in _lc.entries) '${e.key}=${e.value.text}',
        _note.text,
        _gapReason.text,
        '$_gapPending',
        _cashCount.text,
        _refund.text,
        '$_refundCash',
      ].join('|');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    for (final c in _c.values) {
      c.addListener(() => setState(() {}));
    }
    _cashCount.addListener(() => setState(() {}));
    _refund.addListener(() => setState(() {}));
    if (AppConfig.selfSignup) _readClosingPref();
    _init();
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    for (final c in _lc.values) {
      c.dispose();
    }
    _note.dispose();
    _gapReason.dispose();
    _cashCount.dispose();
    _refund.dispose();
    super.dispose();
  }

  /// 讀這家店的收款方式、營收分類，每一個一格（已經有的格子保留打好的字）
  Future<void> _loadLines({int? generation}) async {
    final set = await AppScope.of(context).repo.revenueLines(widget.membership.storeId);
    if (!mounted || (generation != null && _stale(generation))) return;
    _lineSet = set;
    for (final l in set.all) {
      _lc.putIfAbsent(l.id, () => TextEditingController()..addListener(() => setState(() {})));
    }
    // 刪掉的分類：格子拿掉，打過的金額也不要送（Codex P2：不然存檔會被擋、畫面上又看不到是哪一格）
    final ids = {for (final l in set.all) l.id};
    for (final id in [..._lc.keys]) {
      if (ids.contains(id)) continue;
      final c = _lc.remove(id)!;
      WidgetsBinding.instance.addPostFrameCallback((_) => c.dispose()); // 等這一格從畫面上拿掉再釋放
    }
  }

  /// 老闆從表單去調整分類，回來重新讀（新增的分類多一格，打好的字留著）
  Future<void> _adjustLines() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => RevenueLinesScreen(membership: widget.membership)),
    );
    if (!mounted) return;
    try {
      await _loadLines();
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _init() async {
    try {
      await _loadLines();
      if (widget.entry != null) {
        if (!await _ensureLines(widget.entry!, _dayGen)) return;
        await _loadSetup(widget.entry!.bizDate);
        _fill(widget.entry!);
        await Future.wait([_loadIchefCash(widget.entry!.bizDate), _loadDrawer(widget.entry!.bizDate), _loadDeposits(widget.entry!.bizDate)]);
        _start = _snap();
      } else {
        final d = widget.startDate ?? await AppScope.of(context).repo.businessDate(widget.membership.storeId);
        await _loadDate(d);
      }
    } catch (e) {
      _error = friendlyError(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 送出請求後營業日換了（或頁面關了）：回來的是舊回應，不能套到現在畫面上
  bool _stale(int gen) => !mounted || gen != _dayGen;

  /// 選了日期：那天已有紀錄就帶入（改成修改），沒有就清空
  Future<void> _loadDate(DateTime d) async {
    final gen = ++_dayGen;
    _savedCheck = null;
    final e = await AppScope.of(context).repo.revenueEntryFor(widget.membership.storeId, d);
    if (_stale(gen)) return;
    await _loadSetup(d);
    if (_stale(gen)) return;
    _newRowUnread = false;
    if (e != null) {
      if (!await _ensureLines(e, gen)) return;
      _fill(e);
    } else {
      _existing = null;
      _date = d;
      for (final c in [..._c.values, ..._lc.values]) {
        c.text = '';
      }
      _note.text = '';
      _gapReason.text = '';
      _gapPending = false;
      _cashCount.text = '';
      _refund.text = ''; // 不能帶到別天，不然同一筆退款會扣兩次（Codex P1）
      _refundCash = false;
    }
    await Future.wait([_loadIchefCash(d), _loadDrawer(d), _loadDeposits(d)]);
    _start = _snap();
    if (mounted) setState(() {});
  }

  /// 找零金、那天交班收走多少（只有點單的店）。讀不到就照舊自己扣找零金，畫面上會寫
  Future<void> _loadSetup(DateTime d) async {
    if (!AppConfig.selfSignup || !_useLines || !posStoreOf(context)) return;
    final gen = _dayGen;
    PosDrawerSetup? s;
    var failed = false;
    try {
      s = await AppScope.of(context).repo.posDrawerSetup(widget.membership.storeId, d);
    } catch (_) {
      failed = true;
    }
    if (_stale(gen)) return;
    _setup = s;
    _setupFailed = failed;
  }

  bool _setupFailed = false;

  /// 那一格打的數字換成要存的實點現金（扣掉找零金、加回交班收走的）
  double? get _counted {
    final v = _cashCount.text.trim().isEmpty ? null : double.tryParse(_cashCount.text.replaceAll(',', ''));
    return v == null || _setup == null ? v : posNetCounted(v, _setup!);
  }

  /// 那天從收銀機拿現金付了多少貨款（ops 0361，測試報告 2026-12-23 C-08）
  Future<void> _loadDrawer(DateTime d) async {
    if (!AppConfig.selfSignup || !_useLines) return;
    final gen = _dayGen;
    DrawerOut? out;
    var failed = false;
    try {
      out = (await AppScope.of(context).repo.drawerCashDays(widget.membership.storeId, d, d)).values.firstOrNull;
    } catch (_) {
      failed = true;
    }
    if (_stale(gen)) return;
    _drawerOut = out;
    _drawerFailed = failed;
  }

  Future<void> _loadDeposits(DateTime d) async {
    if (!AppConfig.selfSignup || !_useLines || widget.closing || !widget.membership.isManager || posStoreOf(context)) return;
    final gen = _dayGen;
    final all = await AppScope.of(context).repo.guestDeposits(widget.membership.storeId).then<List<GuestDeposit>?>((v) => v, onError: (_) => null);
    if (_stale(gen)) return;
    _depositsDue = [
      for (final x in all ?? const <GuestDeposit>[])
        if (x.held && x.eventOn != null && DateUtils.isSameDay(x.eventOn, d)) x
    ];
  }

  Future<void> _openDeposits() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => GuestDepositsScreen(membership: widget.membership)));
    if (!mounted || _date == null) return;
    await _loadDeposits(_date!);
    if (mounted) setState(() {});
  }

  /// 這天來的客人先付過訂金（C-26）：不提醒的話，常常忘記扣、忘記填
  Widget _depositNote() {
    final has = _lineSet.pay.any((l) => l.active && l.name.contains('訂金'));
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(key: const Key('deposit-due'), children: [
        Expanded(
          child: Text(
              '這天來的客人先付過訂金：${[for (final x in _depositsDue) '${x.customer} ${ntd(x.amount)}'].join('、')}。'
              '${has ? '填在「訂金」那一格' : '收款方式加一格「訂金」再填'}，再到清單按「用掉了」。',
              style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.45)),
        ),
        TextButton(key: const Key('deposit-due-open'), onPressed: _openDeposits, child: const Text('看清單')),
      ]),
    );
  }

  /// 只有小城外需要：有 iCHEF 的日子現金自動算。
  /// 沒有 iCHEF 資料（null）→ 照舊手動填；讀取失敗 → 記下錯誤、暫停儲存，避免把錯的現金存進去
  /// 讀完才換掉舊值：重試讀取中畫面仍維持「讀不到」（不會短暫變成手動填現金）
  Future<void> _loadIchefCash(DateTime d) async {
    final gen = _dayGen;
    IchefDay? ichef;
    String? error;
    if (_multi && mounted) {
      final repo = AppScope.of(context).repo;
      try {
        ichef = await repo.ichefDay(widget.membership.storeId, d);
      } catch (e) {
        error = friendlyError(e);
      }
    }
    if (_stale(gen)) return;
    _ichef = ichef;
    _ichefError = error;
  }

  /// 重試讀取中（_ichefRetrying）不能儲存，見 _save 與儲存鈕
  Future<void> _retryIchef() async {
    setState(() => _ichefRetrying = true);
    await _loadIchefCash(_date!);
    if (mounted) setState(() => _ichefRetrying = false);
  }

  // 先重讀未知的分類，不能拿新版日結配上舊欄位回存（AC-02）。
  Future<bool> _ensureLines(RevenueEntry entry, int generation) async {
    if (_stale(generation)) return false;
    if (!_lineSet.coversAmounts(entry.lines)) {
      await _loadLines(generation: generation);
      if (_stale(generation)) return false;
      if (!_lineSet.coversAmounts(entry.lines)) {
        throw StateError('有收款方式或營收分類還沒讀到，請重新開啟這天的日結');
      }
    }
    return true;
  }

  /// 上次點到多少（點單的店是抽屜裡全部的錢）
  String _countedText(RevenueEntry e) =>
      e.cashCounted == null ? '' : NumberFormat('0.##').format(_setup == null ? e.cashCounted : posDrawerOf(e.cashCounted!, _setup!));

  /// 打烊點現金：點完之後又收了、退了，上次點的跟現在抽屜裡的不能比
  bool get _staleCount => _closingOnly && cashSinceText(_existing!) != null;

  void _fill(RevenueEntry e) {
    String t(num v) => v == 0 ? '' : NumberFormat('0.##').format(v);
    _existing = e;
    _date = e.bizDate;
    _c['cash']!.text = t(e.cash);
    _c['card']!.text = t(e.creditCard);
    _c['amex']!.text = t(e.amex);
    _c['deposit']!.text = t(e.deposit);
    _c['guests']!.text = t(e.guests);
    _c['drinks']!.text = t(e.drinks);
    _c['food']!.text = t(e.food);
    _c['project']!.text = t(e.project);
    _c['coffee']!.text = t(e.coffee);
    _c['ramen']!.text = t(e.ramen);
    for (final x in _lc.entries) {
      x.value.text = t(e.lines?[x.key] ?? 0);
    }
    _note.text = e.note ?? '';
    _gapReason.text = e.gapReason ?? '';
    _gapPending = e.gapPending;
    // 點完之後又收錢、退款：上次的數字不帶進來（會先看到短收），等他重新點（GPT 驗收 ZD30）
    _cashCount.text = _staleCount ? '' : _countedText(e);
    _refund.text = e.refund == 0 ? '' : NumberFormat('0.##').format(e.refund);
    _refundCash = e.refundCash > 0;
  }

  bool get _multi => isMultiLineStore(widget.membership.storeId);

  /// 公版店家選了不記來客數（ops 0285，收費前報告 操作便利性 1）；兩家店一律照舊
  bool get _noGuests => StoreFeatures.guestsOff(widget.membership.storeId);

  /// 公版：明細是選填，寫清楚填了有什麼用（收費前報告 操作便利性 1）；兩家店照舊
  String get _saleLabel => AppConfig.selfSignup ? '營業收入明細（選填：填了才看得到各類占比）' : '營業收入明細';

  /// Excel 匯入的那筆，只有老闆／店長能改；正職打開只能看
  bool get _readOnly => _existing != null && _importedRow(_existing!) && !widget.membership.isManager;

  /// 小城外有 iCHEF 的日子：現金＝iCHEF 現金＋咖啡＋拉麵（老闆 2026-11-14），不用手動填。
  /// 資料庫 0096 每次寫入都從 iCHEF 現金重算，所以重存、改、清空咖啡拉麵都不會重複加
  bool get _cashAuto => _ichef != null;

  /// 這天的咖啡該打進 iCHEF 了（小城外 2027 年起，ops 0388）
  bool get _coffeeDay => _cashAuto && StoreFeatures.ofStore(widget.membership.storeId).ichefHasCoffee(_date!);

  /// 整份忘了打進 iCHEF 的那天（資料庫看得出來，coffeeOutside）：現金、刷卡照日報表的
  DayReport? get _forgot => _coffeeDay && (_existing?.coffeeOutside ?? false) ? _existing!.report : null;

  /// 那種日子的酒水、餐食照 iCHEF 自動算，扣掉咖啡；忘了打的那天，日報表多出來的先算在酒水再扣（跟資料庫同一套）。
  /// iCHEF 還分不出酒水、餐食時是 null（照舊自己填）
  ({double drinks, double food})? get _autoSplit {
    final i = _ichef, r = _forgot;
    if (i == null || i.drinks == null || !_coffeeDay) return null;
    final food = i.food ?? 0;
    return withoutCoffee(r == null ? i.drinks! : r.cash + r.card - food, food, _v('coffee'));
  }

  double _v(String f) => double.tryParse(_c[f]!.text.replaceAll(',', '')) ?? 0;
  double _lv(String id) => double.tryParse(_lc[id]!.text.replaceAll(',', '')) ?? 0;

  double get _refundAmount => double.tryParse(_refund.text.replaceAll(',', '')) ?? 0;

  /// 重新點過：打烊點現金，或改了點到的金額。照現在抽屜應該有的比；沒有重新點的照點的那時候比（ops 0387）
  bool get _recount {
    final now = _counted, was = _existing?.cashCounted;
    return now != null && (_closingOnly || was == null || (now - was).abs() >= 0.005);
  }

  RevenueEntry get _draft => _useLines
      ? RevenueEntry.withLines(
          id: _existing?.id,
          bizDate: _date!,
          lines: {for (final id in _lc.keys) if (_lineSet.byId(id) != null) id: _lv(id)},
          set: _lineSet,
          guests: _v('guests').round(),
          note: _note.text,
          source: _existing?.source ?? 'app',
          cashCounted: _counted,
          cashFloat: _counted == null ? null : _setup?.cashFloat,
          refund: _refundAmount,
          posRefund: _existing?.posRefund ?? 0,
          posRefundCash: _existing?.posRefundCash ?? 0,
          // 收銀機那格（現金）才有應有現金；沒有現金收款方式的店不會打勾
          refundCash: _refundCash && _lineSet.drawerLine != null ? _refundAmount : 0,
          drawer: _drawerOut,
          posOpenCash: _existing?.posOpenCash ?? 0,
          cashSince: _counted == null || _recount ? 0 : _existing?.cashSince ?? 0,
          cashCountedAt: _existing?.cashCountedAt,
          recount: _recount,
          updatedAt: _existing?.updatedAt,
        )
      : RevenueEntry(
        id: _existing?.id,
        bizDate: _date!,
        cash: !_cashAuto ? _v('cash') : _v('ramen') + (_forgot?.cash ?? _ichef!.cash + (_coffeeDay ? 0 : _v('coffee'))),
        creditCard: _v('card'),
        amex: _v('amex'),
        deposit: _v('deposit'),
        guests: _v('guests').round(),
        drinks: _autoSplit?.drinks ?? _v('drinks'),
        food: _autoSplit?.food ?? _v('food'),
        project: _v('project'),
        coffee: _v('coffee'),
        ramen: _v('ramen'),
        note: _note.text,
        source: _existing?.source ?? 'app',
        updatedAt: _existing?.updatedAt,
      );

  /// 明細合計（依店別；小城外含訂金，隱城不含）＝各組成項加總；用自己分類的店＝營收分類加總
  double _detailOf(RevenueEntry d) => _useLines
      ? _lineSet.saleTotal(d.lines ?? const {})
      : revenueParts(widget.membership.storeId,
          drinks: d.drinks, food: d.food, project: d.project, coffee: d.coffee, ramen: d.ramen, deposit: d.deposit)
      .fold<double>(0, (a, p) => a + p.amount);

  /// 公版：來客數旁邊直接顯示客單（修改清單 #39：客單在最下面，填來客時看不到）；兩家店照舊空著
  Widget _guestAvgBox() {
    if (!AppConfig.selfSignup) return const SizedBox();
    final avg = _avgOf(_draft);
    return InputDecorator(
      decoration: const InputDecoration(labelText: '客單價', border: InputBorder.none, filled: false),
      child: Text(avg == null ? '—' : ntd(avg), style: const TextStyle(fontSize: AppType.title, fontFeatures: tabular)),
    );
  }

  /// 客單價（小城外＝調酒收入÷來客數；其他＝扣掉退款的營收÷來客數，與列表、總覽一致）
  int? _avgOf(RevenueEntry d) => ticketOf([d], multi: _multi)?.round();

  Future<bool> _confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          // 比較安全的「回去修改」當主要按鈕（第四批驗收 2026-12-03：順手一按就存進去了）
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('仍要儲存')),
            FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('回去修改')),
          ],
        ),
      ) ??
      false;

  /// 防連按（三份報告 2026-12-04：快速連按兩下「更新」，一次留下黑畫面）：
  /// 一進來就鎖，整個流程（含確認視窗、讀回）跑完才放；第二下直接不理。
  /// 只看按鈕變灰不夠：按鈕要等下一個畫面才變灰，同一格畫面裡的兩下都會進來，存完各關一次頁面。
  bool _submitting = false;

  Future<void> _save() async {
    if (_submitting) return;
    _submitting = true;
    try {
      await _saveOnce();
    } finally {
      _submitting = false;
    }
  }

  Future<void> _saveOnce() async {
    if (_ichefRetrying) {
      showMessage(context, '正在重新讀取 iCHEF 現金，請稍候', error: true);
      return;
    }
    if (_ichefError != null) {
      showMessage(context, '還沒讀到這天的 iCHEF 現金，請先按「重試」', error: true);
      return;
    }
    final gen = _dayGen;
    if (_newRowUnread && !await _rereadNewRow()) return;
    if (!mounted || _stale(gen)) return;
    if (!_lineSet.coversAmounts(_existing?.lines)) {
      showMessage(context, '日結有還沒讀到的分類，為免漏記金額，請重新開啟這天的日結', error: true);
      return;
    }
    final d = _draft;
    // 只有退款、沒有收款的那天也可以存（ops 0288：以前收的錢今天退）
    // 點單跨日退款的日子（沒收款、只有點單退款）也能改備註、實點現金（Codex P2）；只有分開付先收了一部分的也是（ops 0387）
    if (d.received <= 0 && !(_useLines && (d.refundTotal > 0 || d.posOpenCash != 0))) {
      if (AppConfig.selfSignup) {
        // 公版：寫在收款那一欄下面、捲過去（試用報告 2026-12-02：底部提示條看不到是哪一欄）
        setState(() => _payErr = '至少填一種收款金額');
        final ctx = _payKey.currentContext;
        if (ctx != null) Scrollable.ensureVisible(ctx, duration: AppMotion.fast, alignment: 0.1);
      } else {
        showMessage(context, '請至少填一種收款金額', error: true);
      }
      return;
    }
    final detail = _detailOf(d);
    final diff = d.received - detail;
    // 比平常多 10 倍以上：多問一句，可能多打了一個 0（掌櫃功能測試 #19，兩家店也是）
    final recent = await _recentDays();
    if (!mounted || _stale(gen)) return;
    final huge = _hugeNote(d.received, recent);
    // 公版：有差額時寫了原因或標了待核對＝已經知道了，存檔前不再問差額（列表照樣標出來）
    final hasGap = diff.abs() >= 1 && detail > 0;
    final explained = hasGap && (_gapReason.text.trim().isNotEmpty || _gapPending);
    if (AppConfig.selfSignup) {
      // 公版：要確認的事一次列出來，不要一個對話框接一個（試用報告 2026-12-02）
      final warns = [
        if (huge != null) huge,
        // 平常沒在記來客數的店不問：上面寫了「下面都是選填」（第三份報告 2026-12-30）
        if (d.guests <= 0 && !_noGuests && usuallyCountsGuests([for (final r in recent.reversed) (revenue: r.revenue, guests: r.guests)]))
          '來客數沒填，這天的客單價會算不出來。${widget.membership.role == Role.owner ? '以後都不記的話，在「營收 → 收款方式」最下面可以關掉。' : ''}',
        // 退款比當天收的還多：多問一句（可能填錯格）
        if (d.refund > 0 && d.refund > d.received)
          '退款 ${ntd(d.refund)} 比這天收的 ${ntd(d.received)} 還多；以前收的錢今天退沒關係，確定金額對嗎？',
        // 營收分類一個都沒填＝只記實收，不是記錯，存檔前不問；列表標「未填分類」（ChatGPT 報告 ZG-03）
        if (diff.abs() >= 1 && !explained && detail.abs() >= 1)
          '收款合計 ${ntd(d.received)}，明細合計 ${ntd(detail)}，相差 ${ntd(diff)}；成本率是用營業收入明細算的，建議先核對。',
      ];
      if (warns.isNotEmpty &&
          !await _confirm(warns.length == 1 ? '儲存前請確認' : '儲存前請確認這 ${warns.length} 件事',
              warns.length == 1 ? warns.single : [for (final w in warns) '・$w'].join('\n\n'))) {
        return;
      }
    } else {
      if (huge != null && !await _confirm('金額比平常多很多', huge)) return;
      if (d.guests <= 0 && !await _confirm('來客數是 0', '客單價會無法計算。確定這天沒有來客嗎？')) return;
      if (diff.abs() >= 1 &&
          !await _confirm('收款與明細不符',
              '收款合計 ${ntd(d.received)}，明細合計 ${ntd(detail)}，相差 ${ntd(diff)}。\n成本率是用營業收入明細計算，建議先核對。')) {
        return;
      }
    }
    if (_existing?.source == 'import' &&
        StoreFeatures.ofStore(widget.membership.storeId).excelSynced &&
        !await _confirm('修改 Excel 匯入的資料',
            '這天是從日報表 Excel 匯入的。在 App 修改後，之後重新匯入 Excel 時會先停下來，避免蓋掉你的修改。')) {
      return;
    }
    if (!mounted || _stale(gen)) return;
    setState(() => _saving = true);
    try {
      final repo = AppScope.of(context).repo;
      // 沒有差額了就把原因、待核對清掉
      await repo.saveRevenueEntry(widget.membership.storeId,
          AppConfig.selfSignup ? d.withGap(reason: hasGap ? _gapReason.text : null, pending: hasGap && _gapPending) : d);
      _wrote = true;
      markOverviewDataChanged();
      if (_stale(gen)) return;
      _newRowUnread = d.id == null;
      // 小城外：資料庫寫入時會依 iCHEF 重算現金、刷卡（0096），讀回來確認實際存進去的數字
      if (_multi && await _checkSaved(repo, d)) return;
      if (mounted) {
        final gap = _closingOnly ? d.cashDiff : null;
        showMessage(
            context,
            gap != null
                ? (gap.abs() < 1 ? '點好了，現金對得上' : '點好了，${gap > 0 ? '溢收' : '短收'} ${ntd(gap.abs())}')
                : _existing == null
                    ? '已登記'
                    : '已更新',
            top: AppConfig.selfSignup);
        Navigator.pop(context, true);
      }
    } on RevenueConflict catch (c) {
      if (mounted) setState(() => _saving = false);
      if (mounted && !_stale(gen)) await _onConflict(c);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 存檔時發現這天在打開之後被別人改過、新增過或刪掉了（收費前報告 資料準確性 8）：
  /// 不蓋掉別人的數字，問要不要看最新的；看最新的＝重讀這一天（自己剛打的數字會換掉），不要＝留在畫面上
  Future<void> _onConflict(RevenueConflict c) async {
    final reload = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        key: const Key('revenue-conflict'),
        title: const Text('剛剛有人改過，要看最新的嗎？'),
        content: Text('${c.message}為了不蓋掉別人的數字，這次沒有存。\n\n'
            '按「看最新的」會換成現在存在 App 裡的數字（你剛剛打的會不見，可以再改一次）。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('先不要')),
          FilledButton(
              key: const Key('revenue-conflict-reload'),
              onPressed: () => Navigator.pop(d, true),
              child: const Text('看最新的')),
        ],
      ),
    );
    if (reload != true || !mounted) return;
    setState(() => _loading = true);
    try {
      // 收款方式也重讀（別人可能新增了一種、記了錢；只重讀這天的話舊畫面不認得那一格，
      // 再存一次就把它清掉；GPT CR-AC-02）
      if (AppConfig.selfSignup) await _loadLines();
      await _loadDate(_date!);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 這天收款是最近 60 天平常一天的 10 倍以上：回提醒的話；讀不到、沒有可比的日子回 null
  /// 前 60 天每天的營收（舊到新）；讀不到回空的，不擋存檔
  Future<List<DailyRevenue>> _recentDays() async {
    final day = _date;
    if (day == null) return const [];
    try {
      final rows = await AppScope.of(context)
          .repo
          .dailyRevenueBetween(widget.membership.storeId, day.subtract(const Duration(days: 60)), day.subtract(const Duration(days: 1)));
      return [...rows]..sort((a, b) => a.date.compareTo(b.date));
    } catch (_) {
      return const [];
    }
  }

  String? _hugeNote(double received, List<DailyRevenue> rows) {
    final vals = [for (final r in rows) if (r.revenue > 0) r.revenue];
    if (vals.length < 5) return null;
    final avg = vals.reduce((a, b) => a + b) / vals.length;
    if (avg <= 0 || received < avg * 10) return null;
    return '這天收款 ${ntd(received)}，是最近平常一天（約 ${ntd(avg)}）的 ${(received / avg).floor()} 倍，確定沒有多打一個 0 嗎？';
  }

  /// 讀回存檔結果；現金或刷卡跟畫面不同（例如存檔前 iCHEF 剛更新）就留在這頁顯示實際數字，回傳 true
  Future<bool> _checkSaved(Repository repo, RevenueEntry d) async {
    final gen = _dayGen;
    RevenueEntry? saved;
    try {
      saved = await repo.revenueEntryFor(widget.membership.storeId, d.bizDate);
      if (_stale(gen)) return true;
      if (saved != null && !DateUtils.isSameDay(saved.bizDate, d.bizDate)) throw StateError('讀回的營業日不同');
      if (saved != null) _newRowUnread = false;
    } catch (_) {
      if (mounted) setState(() => _savedCheck = '已儲存，但讀不回存檔結果，請回營收列表確認這天的現金。');
      return true;
    }
    if (saved != null && (saved.cash - d.cash).abs() < 0.5 && (saved.creditCard - d.creditCard).abs() < 0.5) {
      return false;
    }
    if (!mounted) return true;
    if (saved != null) {
      if (!await _ensureLines(saved, gen)) return true;
      _fill(saved);
      await _loadIchefCash(saved.bizDate);
      _start = _snap();
    }
    if (!mounted) return true;
    setState(() => _savedCheck = saved == null
        ? '已儲存，但讀不到這天的紀錄，請回營收列表確認。'
        : '已儲存。資料庫依 iCHEF 算出的是現金 ${ntd(saved.cash)}、刷卡 ${ntd(saved.creditCard)}'
            '（畫面原本是 ${ntd(d.cash)}、${ntd(d.creditCard)}），畫面已換成存進去的數字，請確認。');
    return true;
  }

  /// 剛新增的那筆沒讀回來：先讀回取得 id（只記下那筆，不改畫面上的數字），之後改成更新而不是再新增。
  /// 讀不到就不存，回傳 false
  Future<bool> _rereadNewRow() async {
    final gen = _dayGen;
    final day = _date!;
    setState(() => _saving = true);
    try {
      final e = await AppScope.of(context).repo.revenueEntryFor(widget.membership.storeId, day);
      if (_stale(gen)) return false;
      if (e != null && !DateUtils.isSameDay(e.bizDate, day)) throw StateError('讀回的營業日不同');
      if (e != null) {
        // 收到新的版本也要同步顯示該版內容，不拿舊草稿套用新版本。
        if (!await _ensureLines(e, gen)) return false;
        _fill(e);
        _start = _snap();
        _newRowUnread = false;
        if (mounted) showMessage(context, '剛才的日結已存好，已讀回最新內容，請重新核對');
        return false;
      }
      _newRowUnread = false;
      return true;
    } catch (e) {
      if (mounted) showMessage(context, '讀不回剛才存的紀錄（${friendlyError(e)}），請稍後再試，避免重複新增', error: true);
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // 打了負號、小數點、字母時那一下不收，欄位下面說為什麼（試用報告 2026-12-02：-500 變 500、12.5 變 125 都沒有提示）
  // 金額最多 8 位數（三份報告 2026-12-04：15 位數照收）；來客數最多 5 位數
  Widget _num(String f, String label, {bool money = true}) => money
      ? NumberField.money(
          controller: _c[f],
          enabled: !_readOnly,
          decoration: InputDecoration(labelText: label, prefixText: '\$ '),
        )
      : NumberField(
          controller: _c[f],
          enabled: !_readOnly,
          negative: '人數不能打負號',
          maxDigits: 5,
          decoration: InputDecoration(labelText: label, suffixText: '位'),
        );

  Widget _lineNum(RevenueLine l) => NumberField.money(
        key: Key('line-${l.id}'),
        controller: _lc[l.id],
        enabled: !_readOnly,
        decoration: InputDecoration(labelText: l.active ? l.name : '${l.name}（已停用）', prefixText: '\$ '),
      );

  /// 用自己分類的店（ops 0185）：收款方式、來客數、營收分類（停用的只有這天有金額才列）
  List<Widget> _lineFields() {
    // 停用的分類：存過的金額、或現在格子裡打了字的才列（Codex P2：打了金額之後去停用，格子不能消失、金額卻還算進去）
    final amounts = <String, double>{
      ...?_existing?.lines,
      for (final e in _lc.entries)
        if (_lv(e.key) != 0) e.key: _lv(e.key),
    };
    List<Widget> grid(List<RevenueLine> ls) => [
          for (var i = 0; i < ls.length; i += 2) ...[
            if (i > 0) const SizedBox(height: 12),
            _pair(_lineNum(ls[i]), i + 1 < ls.length ? _lineNum(ls[i + 1]) : const SizedBox()),
          ],
        ];
    final owner = AppConfig.selfSignup && widget.membership.role == Role.owner && !_readOnly;
    return [
      Row(key: _payKey, children: [
        const Expanded(child: _Label('收款方式')),
        if (owner)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: TextButton.icon(
              key: const Key('adjust-lines'),
              onPressed: _saving ? null : _adjustLines,
              icon: const Icon(Icons.tune, size: 18),
              label: const Text('調整欄位'),
            ),
          ),
      ]),
      ...grid(_lineSet.shown('pay', amounts)),
      if (_payErr != null && _draft.received <= 0) FieldNote(_payErr!),
      if (_depositsDue.isNotEmpty) _depositNote(),
      ..._feeNotes(),
      const SizedBox(height: 8),
      // 十幾格看起來都要填（操作驗收 2026-12-22）：先說填到這裡就能存
      Text('填收到的錢就能儲存，下面都是選填。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
      const SizedBox(height: 16),
      if (!_noGuests) _pair(_num('guests', '來客數', money: false), _guestAvgBox()),
      const SizedBox(height: 20),
      _Label(_saleLabel),
      ...grid(_lineSet.shown('sale', amounts)),
      const SizedBox(height: 8),
      ..._closing(),
    ];
  }

  /// 打烊點現金、退款／折讓：平常收起來，填過（或自己點開過）就一直開著（操作驗收 2026-12-22）
  bool? _closingTap;
  bool _closingPref = false;
  String get _closingKey => 'rev_closing_open_${widget.membership.storeId}';
  bool get _closingOpen =>
      _closingTap ??
      (_closingPref || _cashCount.text.trim().isNotEmpty || _refund.text.trim().isNotEmpty || _draft.posRefund > 0);

  Future<void> _readClosingPref() async {
    try {
      final v = (await SharedPreferences.getInstance()).getBool(_closingKey) ?? false;
      if (mounted && v) setState(() => _closingPref = true);
    } catch (_) {} // 記不到就照平常收起來
  }

  List<Widget> _closing() {
    final open = _closingOpen;
    return [
      InkWell(
        key: const Key('rev-closing'),
        onTap: () {
          setState(() => _closingTap = !open);
          SharedPreferences.getInstance().then((p) => p.setBool(_closingKey, !open)).ignore();
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(children: [
            const Expanded(child: Text('打烊點現金、退款')),
            Text('選填', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(width: 4),
            Icon(open ? Icons.expand_less : Icons.expand_more, color: AppColors.muted),
          ]),
        ),
      ),
      if (open) ..._cashCountFields(),
      const SizedBox(height: 8),
    ];
  }

  /// 外送抽成（ops 0237，只有用自己分類的店）：寫在收款方式下面
  List<Widget> _feeNotes() {
    final d = _draft;
    // 存下去會是多少（BIZ-1218 #01）：只改備註、來客數，照原本存的，不照現在的 % 重算
    final feeNow = d.deliveryFee ?? 0;
    final fee = _useLines ? deliveryFeeAfterSave(_existing, d.lines ?? const {}, _lineSet) : feeNow;
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45);
    return [
      if (fee > 0 || feeNow > 0) ...[
        const SizedBox(height: 8),
        Text('外送抽成 ${ntd(fee)}（記在本月損益）', key: const Key('delivery-fee-note'), style: muted),
      ],
      if ((fee - feeNow).abs() >= 1) ...[
        const SizedBox(height: 4),
        Text('這天記的是當時的抽成 %；只改備註、來客數不會照現在的 % 重算（會是 ${ntd(feeNow)}）。要重算，到營收頁上面按「重算抽成」',
            key: const Key('delivery-fee-old'), style: muted),
      ],
    ];
  }

  /// 打烊實點現金、溢收／短收、退款（ops 0237，只有用自己分類的店）
  /// [countOnly]：只要點現金（退款在點單那張單上按就自動算，不用在這裡再打一次）
  List<Widget> _cashCountFields({bool countOnly = false}) {
    final drawer = _lineSet.drawerLine;
    final d = _draft;
    final diff = d.cashDiff;
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45);
    return [
      if (drawer != null) ...[
        // 上次點完之後又收錢、退款：這次照現在的算（ops 0387）
        if (_staleCount) ...[
          Text(
              '${_existing!.cashCountedAt == null ? '上次' : '${timeText(_existing!.cashCountedAt!)} '}點過 \$${NumberFormat('#,##0.##').format(double.parse(_countedText(_existing!)))}，'
              '${cashDiffText(_existing!.cashDiff!)}。之後${_existing!.cashSince > 0 ? '又收了' : '又退了'} ${ntd(_existing!.cashSince.abs())} 現金，'
              '照現在抽屜裡的錢重新點一次。',
              key: const Key('cash-recount'),
              style: muted.copyWith(color: AppColors.warn)),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 4),
        _pair(
          NumberField.money(
            key: const Key('cash-counted'),
            controller: _cashCount,
            enabled: !_readOnly,
            decoration: InputDecoration(labelText: _setup == null ? '實點現金' : '抽屜裡一共多少', prefixText: '\$ ', hintText: '選填'),
          ),
          InputDecorator(
            key: const Key('cash-diff'),
            decoration: InputDecoration(
                labelText: diff == null ? (_setup == null ? '應有現金' : '應該要有') : (diff > 0 ? '溢收' : diff < 0 ? '短收' : '現金對得上'),
                border: InputBorder.none, filled: false),
            child: Text(
              // 點單的店填抽屜裡全部的錢：旁邊也寫全部應該有多少，兩個數字才能比
              diff == null ? ntd(_setup == null ? d.cashDue ?? 0 : posDrawerOf(d.cashDue ?? 0, _setup!)) : ntd(diff.abs()),
              style: TextStyle(
                  fontSize: AppType.title,
                  fontFeatures: tabular,
                  color: diff != null && diff < 0 ? AppColors.bad : null),
            ),
          ),
        ),
        // 退現金給客人、拿現金付貨款：寫出應有現金怎麼算的，才知道不是自己點錯（ops 0361）
        if (cashDueText(d, drawer: drawer.name) case final t?) ...[
          const SizedBox(height: 4),
          Text(t, key: const Key('cash-due'), style: muted.copyWith(color: AppColors.text, fontFeatures: tabular)),
        ],
        if (_drawerFailed) ...[
          const SizedBox(height: 4),
          Text('讀不到這天的現金進貨。有從收銀機拿錢付貨款的話，應有現金還要再扣掉。',
              key: const Key('drawer-failed'), style: muted.copyWith(color: AppColors.warn)),
        ],
        if (_setupFailed) ...[
          const SizedBox(height: 4),
          Text('讀不到找零金和交班收走多少，這次要自己算：抽屜裡的錢 − 找零金 ＋ 收走的。',
              key: const Key('drawer-setup-failed'), style: muted.copyWith(color: AppColors.warn)),
        ],
        const SizedBox(height: 4),
        // 點單的店：直接數抽屜全部的錢，找零金、交班收走的 App 算（ops 0368）。
        // 其他店照舊：原本寫「實收現金」，欄位叫「實點現金」；也沒說要先扣找零金（操作驗收 2026-12-22）
        Text(
            _setup == null
                ? '打烊點抽屜的錢，先扣掉備用的找零金。跟「${drawer.name}」差多少會記成短收或溢收，算進本月損益。'
                : [
                    '把抽屜裡的錢全部數一數就好。',
                    if (_setup!.cashFloat > 0 || _setup!.taken > 0)
                      [
                        '應該要有的＝',
                        if (_setup!.cashFloat > 0) '找零金 ${ntd(_setup!.cashFloat)} ＋ ',
                        '${cashDueText(d, drawer: drawer.name) == null ? '收的現金' : '應有現金'} ${ntd(d.cashDue ?? 0)}',
                        if (_setup!.taken > 0) ' − 交班收走的 ${ntd(_setup!.taken)}',
                        '。',
                      ].join(),
                    '差多少會記成短收或溢收，算進本月損益。',
                  ].join(),
            key: const Key('cash-count-help'),
            style: muted),
      ],
      if (countOnly && d.refundTotal == 0) ...const <Widget>[] else ...[
      // 退款／折讓（ops 0288）：記在退款那天，從當天營收扣，不用回頭改原本那天（那個月鎖帳了也記得進來）
      const SizedBox(height: 12),
      _pair(
        NumberField.money(
          key: const Key('refund'),
          controller: _refund,
          enabled: !_readOnly,
          decoration: const InputDecoration(labelText: '退款／折讓', prefixText: '\$ ', hintText: '選填'),
        ),
        (d.posRefund > 0)
            ? InputDecorator(
                key: const Key('pos-refund'),
                decoration: const InputDecoration(labelText: '點單退款（自動）', border: InputBorder.none, filled: false),
                child: Text(ntdLess(d.posRefund), style: TextStyle(fontSize: AppType.title, fontFeatures: tabular, color: AppColors.bad)),
              )
            : const SizedBox(),
      ),
      // 手記退款從收銀機退現金（ops 0295）：應有現金也扣，實點對得上就不會被算成短收
      if (drawer != null && d.refund > 0)
        CheckboxListTile(
          key: const Key('refund-cash'),
          value: _refundCash,
          onChanged: _readOnly ? null : (v) => setState(() => _refundCash = v ?? false),
          contentPadding: EdgeInsets.zero,
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('從收銀機退現金給客人'),
          subtitle: Text('打勾的話，${drawer.name}的應有現金也扣掉這筆，打烊點收銀機才對得上', style: muted),
        ),
      const SizedBox(height: 4),
      Text('從這天的營收扣，不用回頭改原本收款那天。', style: muted),
      ],
    ];
  }

  /// 自動算的現金：只顯示，不能改
  Widget _auto(String f, String label, double v) => InputDecorator(
        key: Key('auto-$f'),
        decoration: InputDecoration(labelText: '$label（自動）', prefixText: '\$ ', enabled: false),
        child: Text(NumberFormat('#,##0.##').format(v)),
      );

  // 上緣對齊：一格下面出現提示字時，旁邊那格不會被擠到中間（試用報告 2026-12-02 數字欄提示）
  Widget _pair(Widget a, Widget b) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]);

  @override
  Widget build(BuildContext context) {
    final editing = _existing != null;
    // 已寫入但留在這頁（讀回不同或讀回失敗）：離開時一樣回傳 true，讓列表重新載入
    // 儲存／讀回中不能離開：等結果回來，才知道列表要不要重新載入
    return PopScope<bool>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_saving) {
          showMessage(context, '正在儲存，請稍候', error: true);
          return;
        }
        // 改了還沒儲存：先問（讀取中、讀取失敗不問）
        if (!_loading && _error == null && _snap() != _start && !await confirmDiscard(context)) return;
        if (!context.mounted) return;
        if (_wrote) {
          Navigator.pop(context, true);
        } else {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(title: Text(!_loading && _closingOnly ? '打烊點現金' : editing ? '修改營收' : '登記營收')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? ErrorView(
                    message: _error!,
                    onRetry: () {
                      setState(() {
                        _error = null;
                        _loading = true;
                      });
                      _init();
                    })
                : _form(editing),
      ),
    );
  }

  Widget _form(bool editing) {
    final d = _draft;
    final detail = _detailOf(d);
    final diff = d.received - detail;
    final mismatch = diff.abs() >= 1 && detail > 0;
    final avg = _avgOf(d);
    final split = _autoSplit;
    return ListView(padding: const EdgeInsets.all(16), children: [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.event),
        title: const Text('營業日'),
        subtitle: Text(
          // 跟下面的按鈕叫同一個名字（第四批驗收 2026-12-03：上面寫儲存、按鈕寫更新）
          _closingOnly ? '點單收的錢已經自動記好，這裡只要點現金' : editing ? '這天已有紀錄（${_existing!.source == 'import' ? 'Excel 匯入' : _existing!.fileImportId != null ? '檔案匯入' : 'App 登記'}），按「更新」會改掉原本的數字' : '${bizCutoffText()}前算前一個營業日',
          style: TextStyle(fontSize: AppType.small, color: editing && !_closingOnly ? AppColors.warn : null),
        ),
        trailing: Text(DateFormat('yyyy/M/d（E）', 'zh_TW').format(_date!), style: const TextStyle(fontSize: AppType.title)),
        // 儲存、讀回、重試 iCHEF 中不能換日：回應回來時要對得上同一天
        onTap: widget.entry != null || _saving || _ichefRetrying
            ? null
            : () async {
                // 公版正職、開關關著：只看得到、也只寫得進昨天和今天（ops 0209），日期就只給選這兩天（GPT63D-12：
                // 原本能選到 12/2，送出才被擋，存了也看不到）
                final limited = AppConfig.selfSignup && !AppScope.of(context).canSeeMoney(widget.membership, area: 'revenue');
                final today = bizToday();
                final p = await showDatePicker(
                  context: context,
                  initialDate: _date!.isAfter(today) ? today : _date!,
                  firstDate: limited ? DateTime(today.year, today.month, today.day - 1) : DateTime(2025),
                  // 最晚登記到今天的營業日，圈起來的「今天」也是它：半夜打烊時，日曆上的今天是還沒開始的下一天
                  // （第三份報告 2026-12-30：12/29 打烊記到 12/31，平均、比較都跟著錯。正職的資料庫也擋，ops 0336）
                  lastDate: today,
                  currentDate: today,
                );
                if (p != null) {
                  setState(() => _loading = true);
                  try {
                    await _loadDate(p);
                  } catch (e) {
                    if (mounted) showMessage(context, friendlyError(e), error: true);
                  } finally {
                    if (mounted) setState(() => _loading = false);
                  }
                }
              },
      ),
      const SizedBox(height: 8),
      if (_readOnly)
        SectionCard(
          child: Row(children: [
            Icon(Icons.lock_outline, color: AppColors.muted, size: 20),
            SizedBox(width: 10),
            Expanded(
                child: Text(
                    StoreFeatures.ofStore(widget.membership.storeId).excelSynced
                        ? '這天是從日報表 Excel 匯入的，只有老闆／店長能修改。'
                        : '這天是匯入的資料，只有老闆／店長能修改。',
                    style: const TextStyle(fontSize: AppType.small))),
          ]),
        )
      // 「暫記」只有接了日報表的店才有（公版以 App 登記為準，試用報告 2026-12-02）
      else if (!editing && StoreFeatures.ofStore(widget.membership.storeId).excelSynced)
        SectionCard(
          child: Row(children: [
            Icon(Icons.info_outline, color: AppColors.primary, size: 20),
            SizedBox(width: 10),
            Expanded(
                child: Text('手動登記是「暫記」，之後日報表匯入同一天時，會自動以日報表為準覆蓋這筆。',
                    style: TextStyle(fontSize: AppType.small))),
          ]),
        ),
      if (_savedCheck != null) ...[
        const SizedBox(height: 8),
        SectionCard(
          key: const Key('saved-check'),
          child: Row(children: [
            Icon(Icons.fact_check_outlined, color: AppColors.warn, size: 20),
            const SizedBox(width: 10),
            Expanded(child: Text(_savedCheck!, style: const TextStyle(fontSize: AppType.small))),
          ]),
        ),
      ],
      if (_ichefError != null && !_readOnly) ...[
        const SizedBox(height: 8),
        SectionCard(
          key: const Key('ichef-error'),
          child: Row(children: [
            Icon(Icons.error_outline, color: AppColors.bad, size: 20),
            const SizedBox(width: 10),
            Expanded(
                child: Text('讀不到這天的 iCHEF 現金（$_ichefError），先暫停儲存，避免現金算錯。',
                    style: const TextStyle(fontSize: AppType.small))),
            TextButton(onPressed: _ichefRetrying || _saving ? null : _retryIchef, child: const Text('重試')),
          ]),
        ),
      ],
      if (_cashAuto && !_readOnly) ...[
        const SizedBox(height: 8),
        SectionCard(
          child: Row(children: [
            Icon(Icons.auto_awesome_outlined, color: AppColors.primary, size: 20),
            const SizedBox(width: 10),
            Expanded(
                child: Text(
                    !_coffeeDay
                        ? '這天有 iCHEF 資料：現金會自動算成 iCHEF 現金 ${ntd(_ichef!.cash)}＋咖啡＋拉麵，只要填咖啡、拉麵。'
                        : _forgot != null
                            ? '這天的咖啡沒打進 iCHEF：現金、刷卡照日報表，只要填咖啡、拉麵。'
                            : _existing?.coffeeShort ?? false
                                ? _coffeeShortText(_existing!)
                                : '這天有 iCHEF 資料，咖啡也在裡面：'
                                    '${split == null ? '現金不會再加一次咖啡。' : '酒水自動扣掉咖啡，只要填咖啡、拉麵。'}',
                    style: const TextStyle(fontSize: AppType.small))),
          ]),
        ),
      ],
      const SizedBox(height: 8),
      if (_closingOnly) ...[
        ..._cashCountFields(countOnly: true),
        if (_countErr != null && _cashCount.text.trim().isEmpty) FieldNote(_countErr!),
      ] else if (_useLines) ..._lineFields()
      else ...[
      _Label('收款方式', key: _payKey),
      _pair(_cashAuto ? _auto('cash', '現金', d.cash) : _num('cash', '現金'), _num('card', '信用卡')),
      const SizedBox(height: 12),
      _pair(_num('amex', 'AMEX'), _num('deposit', '訂金')),
      if (_payErr != null && d.received <= 0) FieldNote(_payErr!),
      const SizedBox(height: 12),
      if (!_noGuests) _pair(_num('guests', '來客數', money: false), _guestAvgBox()),
      const SizedBox(height: 20),
      _Label(_saleLabel),
      if (_multi) ...[
        _pair(_num('coffee', '咖啡'), split != null ? _auto('drinks', '酒水', split.drinks) : _num('drinks', '酒水')),
        const SizedBox(height: 12),
        _pair(split != null ? _auto('food', '餐食', split.food) : _num('food', '餐食'), _num('ramen', '拉麵')),
      ] else ...[
        _pair(_num('drinks', '酒水'), _num('food', '餐食')),
        const SizedBox(height: 12),
        _pair(_num('project', '專案'), const SizedBox()),
      ],
      ],
      const SizedBox(height: 16),
      SectionCard(
        child: Column(children: [
          _sumRow(d.refundTotal > 0 ? '原收' : '收款合計', ntd(d.received), bold: d.refundTotal == 0),
          if (d.refundTotal > 0) ...[
            _sumRow('退款合計', ntdLess(d.refundTotal), color: AppColors.bad),
            _sumRow('淨收', ntd(d.netReceived), bold: true),
          ],
          if (!_closingOnly || mismatch) _sumRow('明細合計', ntd(detail)),
          if (avg != null && d.received > 0 && !_noGuests) _sumRow(_multi ? '客單（酒吧）' : '客單價', ntd(avg)),
          if (mismatch) _sumRow('差額', ntd(diff), color: AppColors.warn),
        ]),
      ),
      // 日結差額（修改清單 #33，公版）：寫原因或先標待核對，提醒照樣留著
      if (AppConfig.selfSignup && mismatch && !_readOnly) ...[
        const SizedBox(height: 12),
        TextField(
          controller: _gapReason,
          maxLength: 60,
          decoration: InputDecoration(labelText: '差額 ${ntd(diff)} 的原因（選填）', hintText: '例：找零少收、招待、發票還沒對'),
        ),
        CheckboxListTile(
          value: _gapPending,
          onChanged: (v) => setState(() => _gapPending = v ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: const Text('先標「待核對」，之後再查'),
        ),
      ],
      const SizedBox(height: 12),
      TextField(controller: _note, maxLines: 2, decoration: const InputDecoration(labelText: '備註（選填）')),
      const SizedBox(height: 24),
      if (!_readOnly)
        FilledButton(
          onPressed: _saving || _ichefRetrying || _ichefError != null
              ? null
              : _closingOnly && _cashCount.text.trim().isEmpty && (_staleCount || _snap() == _start) // 還沒重新點就存，上次點的會不見
                  ? () => setState(() => _countErr = '填一下抽屜裡點到多少現金')
                  : _save,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          child: _saving
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(_closingOnly ? '存好' : editing ? '更新' : '儲存', style: const TextStyle(fontSize: AppType.title)),
        ),
      if (_closingOnly) ...[
        const SizedBox(height: 12),
        // 外面收的、忘了打進點單的：打開照原本的表單補
        TextButton(
          key: const Key('rev-closing-more'),
          onPressed: _saving
              ? null
              : () => setState(() {
                    // 沒有要重新點：上次點到的照舊留著，不能因為格子空著就存成沒點過
                    final stale = _staleCount && _cashCount.text.trim().isEmpty, clean = _snap() == _start;
                    _more = true;
                    if (stale) _cashCount.text = _countedText(_existing!);
                    if (clean) _start = _snap();
                  }),
          child: const Text('有沒打進點單的收入要補'),
        ),
      ],
      if (_canDelete && !_closingOnly) ...[
        const SizedBox(height: 12),
        TextButton.icon(
          onPressed: _saving ? null : _delete,
          style: TextButton.styleFrom(foregroundColor: AppColors.bad, minimumSize: const Size.fromHeight(48)),
          icon: const Icon(Icons.delete_outline, size: 20),
          label: const Text('刪除這天的營收'),
        ),
      ],
    ]);
  }

  /// 公版：記錯了可以整天刪掉（試用報告 2026-12-02 B：營收沒有刪除鈕）。以日報表為準的店不給刪。
  /// 權限同資料庫（0192，老闆 12/4）：只有老闆、店長能刪；正職登錯找店長改
  bool get _canDelete {
    final e = _existing;
    if (!AppConfig.selfSignup || e?.id == null || _readOnly || _wrote) return false;
    if (StoreFeatures.ofStore(widget.membership.storeId).excelSynced) return false;
    return widget.membership.isManager;
  }

  Future<void> _delete() async {
    if (_submitting) return;
    _submitting = true;
    try {
      await _deleteOnce();
    } finally {
      _submitting = false;
    }
  }

  Future<void> _deleteOnce() async {
    final e = _existing;
    final id = e?.id;
    if (e == null || id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('刪除這天的營收'),
        content: Text('刪除 ${DateFormat('M/d（E）', 'zh_TW').format(e.bizDate)} 的營收？刪掉就不會算進總覽和報表，不能復原。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('刪除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      // 帶打開時的修改時間：打開之後別人改過（或點單剛寫進收款）就不刪（GPT CR-AC-03、POS-09）
      await AppScope.of(context).repo.deleteRevenueEntry(widget.membership.storeId, id, updatedAt: e.updatedAt);
      _wrote = true;
      markOverviewDataChanged();
      if (mounted) {
        showMessage(context, '已刪除');
        Navigator.pop(context, true);
      }
    } on RevenueConflict catch (c) {
      if (mounted) setState(() => _saving = false);
      if (mounted) await _onConflict(c);
    } catch (err) {
      if (mounted) showMessage(context, friendlyError(err), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _sumRow(String k, String v, {bool bold = false, Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Text(k, style: TextStyle(color: color ?? AppColors.muted)),
          const Spacer(),
          Text(v, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500, color: color, fontSize: bold ? 18 : 14)),
        ]),
      );
}

class _Label extends StatelessWidget {
  const _Label(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, letterSpacing: 0.5)),
      );
}

/// 每日營收卡片裡的品項銷售（畫面在 item_sections.dart 的 DayItemsBlock，測試得到）
class _ItemSales extends StatelessWidget {
  const _ItemSales({required this.items, required this.coffee});
  final Future<List<ItemSale>> items;
  final bool coffee;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<ItemSale>>(
        future: items,
        builder: (context, snap) {
          final list = snap.data;
          if (list == null || list.isEmpty) return const SizedBox.shrink();
          return DayItemsBlock(items: list, coffee: coffee);
        },
      );
}

/// 幾位客人；公版沒記人數（點單自動記的營收常常是 0）寫「沒記人數」，不寫「0 位」（GPT 第二輪 P2-07）
String _guestText(int guests) => guests == 0 && AppConfig.selfSignup ? '沒記人數' : '$guests 位';
