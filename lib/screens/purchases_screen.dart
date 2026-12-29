import 'dart:async';

import 'package:flutter/material.dart';
import '../data/store_features.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../widgets/cash_source_field.dart';
import '../widgets/follow_biz_day.dart';
import '../widgets/month_lock_bar.dart';
import '../data/sales_tax.dart';
import '../data/purchase_items_math.dart';
import '../data/quote_book.dart';
import '../data/quote_match.dart';
import '../data/purchase_slip.dart';
import '../data/purchase_review.dart';
import '../data/repository.dart';
import '../data/stock_math.dart' show fmtReceiveQty, purchaseStockBackText;
import '../data/vendor_rules.dart';
import '../theme.dart';
import '../services/slip_scan.dart';
import '../widgets/stale_dialog.dart';
import '../widgets/dot_leader.dart';
import '../widgets/common.dart';
import '../widgets/unsaved_guard.dart' show confirmDiscard;
import '../widgets/photo_thumb.dart';
import '../widgets/number_field.dart';
import '../widgets/scroll_hides_fab.dart';
import 'purchase_quotes_card.dart';
import 'quote_ask.dart';
import '../data/vendor_check.dart' show billPeriod;
import '../data/vendor_check_service.dart';
import 'slip_items_review.dart';
import 'stock_receive_screen.dart';
import 'vendor_contacts_screen.dart';
import '../data/saas_words.dart';
import '../widgets/read_only.dart';
import '../data/biz_cutoff.dart';

part 'purchase_extras.dart';

/// 「缺憑」是兩家店老闆用的說法；公版寫白話（試用報告 2026-12-02：看不懂「缺憑」）
const _noReceiptWord = AppConfig.selfSignup ? '沒單據' : '缺憑';

/// 進貨管理：本月進貨分成「月結廠商」與「現金支出」（原本叫零用金支出）兩大類，
/// 點大類展開各進貨類別的小計，點類別看該類別依廠商分組的明細（老闆／店長可在明細核銷）
class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> with FollowBizDay {
  late Future<_PurchData> _future;
  // 進貨報價（老闆 2026-11-13，取代本月進貨總表）：自己讀資料，跟月份無關；讀不到不影響上面的進貨
  final _quotesKey = GlobalKey<PurchaseQuotesCardState>();
  // 待確認清單（0104，只有老闆、店長）：App 有記、跟日報表對不太上的進貨
  Future<List<PurchaseMatch>>? _queueFuture;
  bool _picking = false;
  // 營業日的這個月：每月 1 號半夜記的進貨算前一天（上個月），清單也要還在上個月
  // （程式碼檢查 2026-12-25 第 4 件：存好了、清單卻是新月份的 0 筆，會以為沒存到又記一次）
  DateTime _month = bizMonth();
  final _open = <String>{}; // 已展開的大類
  bool _started = false;

  /// 今天的營業日（早上 6 點前算前一天）；用來標出「當日新增」（老闆 2026-10-12）
  DateTime? _today;

  AppState? _app;

  /// 「開始使用」的記進貨：切到這一頁就直接打開新增進貨（第四批驗收 2026-12-03）
  void _onAction() {
    final app = _app;
    if (app == null || app.actionRequest.value != 'purchases.new') return;
    app.actionRequest.value = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _add();
    });
  }

  Future<void> _add({bool camera = false}) async {
    if (_picking || storeReadOnly(context)) return;
    final app = AppScope.of(context);
    final user = app.repo.currentUserId;
    final member = widget.membership;
    String? photo;
    // 手機必須在按下按鈕的當下開相機。已有草稿則先接續，以免蓋掉上一張。
    if (camera && !_PurchaseFormScreenState._drafts.containsKey('${user ?? ''}|${member.storeId}')) {
      _picking = true;
      try {
        photo = await pickSlipImage();
      } catch (_) {
        if (mounted) showMessage(context, '讀不到照片，請重拍或手動新增。', error: true);
        return;
      } finally {
        _picking = false;
      }
      if (photo == null || !mounted || storeReadOnly(context) || !identical(app, _app) ||
          user != app.repo.currentUserId || member.storeId != widget.membership.storeId ||
          (app.current != null && app.current!.storeId != member.storeId) ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
    }
    DateTime? day;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
          builder: (_) => PurchaseFormScreen(membership: member, initialPhoto: photo, onAdded: (d) => day = d)),
    );
    if (!mounted || saved != true) return;
    // 記到別的月份（補記上個月的、先記下個月的）：清單跳到那一筆的月份，存好就看得到
    if (day case final d? when member.storeId == widget.membership.storeId) _month = DateTime(d.year, d.month);
    _reload();
  }

  // App 開著過了換日：停在這個月的換到新的月份，同一個月就重讀（「當日新增」跟著換）
  @override
  void onBizDayChanged(DateTime was, DateTime now) {
    if (!_started || !isMonthOf(_month, was)) return;
    _month = DateTime(now.year, now.month);
    _reload(quotes: false);
  }

  @override
  void initState() {
    super.initState();
    settingsChanged.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    _app?.actionRequest.removeListener(_onAction);
    settingsChanged.removeListener(_onSettingsChanged);
    super.dispose();
  }

  /// 公版「更多 → 設定」改了進貨類別、廠商名稱回來：重讀（修改清單 #31，Codex P2）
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
    _queueFuture = _loadQueue();
  }

  Future<List<PurchaseMatch>> _loadQueue() async {
    if (!widget.membership.isManager || !_synced)
      return const []; // 待確認是 App 跟日報表的配對，沒接日報表的店沒有

    try {
      return await AppScope.of(context)
          .repo
          .purchaseMatchQueue(widget.membership.storeId);
    } catch (_) {
      return const []; // 讀不到就不顯示，不影響進貨頁
    }
  }

  /// 進貨以 Dropbox 日報表為準的店：只能看，不能新增或核銷（核銷也以 Excel 的「核銷」欄為準）
  bool get _synced => StoreFeatures.ofStore(widget.membership.storeId).excelSynced;

  /// 顯示時合併的類別（0047）：例 咖啡吧-餐食、布布拉麵-餐食 → 餐食；只影響進貨頁分組，不改資料
  Map<String, String> _displayAs = {};

  /// 上個月進貨、成本算到這個月的合計（ops 0187）
  double _shiftedIn = 0;
  int _tagsSeq = 0; // 現金從哪裡來的那一小段：第幾次讀

  // 切月份時舊月份還在讀：每次讀記下是哪個月，畫面只用「現在這個月」讀回來的（GPT63U #01：
  // 切到 12 月先閃 11 月的 0 筆 0 元；改完金額回來還看到舊金額）
  Future<_PurchData> _load() async {
    final repo = AppScope.of(context).repo;
    final id = widget.membership.storeId;
    final m = _month;
    final r = await Future.wait(
        [repo.monthPurchases(id, m), repo.costCategories()]);
    await VendorRules.load(
        repo, id, widget.membership.storeName); // 廠商名稱設定（0166），讀不到用以前寫死的
    DateTime? today;
    try {
      today = await repo.businessDate(id);
    } catch (_) {
      today = null; // 取不到就不顯示當日新增，不影響列表
    }
    final cats = {for (final c in r[1] as List<CostCategory>) c.code: c.name};
    final displayAs = {
      for (final c in r[1] as List<CostCategory>)
        if (c.displayAs != null) c.code: c.displayAs!
    };
    final shiftedIn = await repo.purchasesShiftedIn(id, m); // 0187：上個月算到這個月成本的
    DateTime? last;
    if (_synced && widget.membership.canSeeRevenue)
      last = await repo.lastExcelSync(id);
    // 現金進貨是零用金、還是員工先墊的：背景讀，清單上寫在後面
    if (AppConfig.selfSignup) {
      final rows = r[0] as List<Purchase>, seq = ++_tagsSeq;
      unawaited(repo.purchaseCashSources(id, [for (final p in rows) if (p.paidBy == 'petty_cash') p.id]).then((v) {
        // 讀不到、或後來又讀過一次（慢回來的是舊的）：不動
        if (v != null && seq == _tagsSeq) purchaseCashTags.value = mergeCashTags(purchaseCashTags.value, {for (final p in rows) p.id}, v);
      }, onError: (_) {}));
    }
    // 比較晚回來的舊月份不能蓋掉現在這個月的數字
    if (m == _month) {
      _today = today;
      _displayAs = displayAs;
      _shiftedIn = shiftedIn;
    }
    return _PurchData(m, r[0] as List<Purchase>, cats, last);
  }

  void _reload({bool quotes = true}) {
    setState(() {
      _future = _load();
      _queueFuture = _loadQueue();
    });
    if (quotes) _quotesKey.currentState?.reload();
  }

  void _shiftMonth(int d) {
    _month = DateTime(_month.year, _month.month + d);
    _reload(quotes: false); // 進貨報價跟月份無關
  }

  Future<void> _openQueue() async {
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) =>
                PurchaseMatchScreen(membership: widget.membership)));
    _reload(quotes: false);
  }

  Future<void> _openDateList(
      List<Purchase> all, Map<String, String> cats) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PurchaseListScreen(
            membership: widget.membership,
            month: _month,
            items: all,
            categoryNames: cats,
            today: _today),
      ),
    );
    _reload();
  }

  Future<void> _openCategory(
      String title, List<Purchase> items, Map<String, String> cats,
      {bool Function(Purchase)? reloadFilter}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _CategoryPurchasesScreen(
          title: title,
          month: _month,
          items: items,
          categoryNames: cats,
          today: _today,
          canReconcile: widget.membership.isManager && !_synced,
          membership: widget.membership,
          // 月結廠商的類別：先顯示廠商區塊（老闆 2026-10-29），點區塊才看每筆
          vendorBlocks: reloadFilter != null,
          reloadFilter: reloadFilter,
        ),
      ),
    );
    _reload();
  }

  bool _firstPurchase(BuildContext context, _PurchData? data) =>
      AppConfig.selfSignup && data != null && data.month == _month && data.all.isEmpty &&
      !_synced && !storeReadOnly(context) && _month == bizMonth() &&
      AppScope.of(context).canSeeMoney(widget.membership, area: 'purchases');

  @override
  // 往下捲時浮動按鈕收起來，不蓋住報價的單價、進貨的金額（試用報告 2026-12-02）
  Widget build(BuildContext context) => ScrollHidesFab(
      builder: (_, showFab) => Scaffold(
            floatingActionButton: !showFab
                ? null
                : FutureBuilder<_PurchData>(
                    future: _future,
                    builder: (context, snap) => _firstPurchase(context, snap.data)
                        ? const SizedBox.shrink()
                        : ReadOnlyGate(label: '新增進貨', child: FloatingActionButton.extended(
                            onPressed: _add,
                            icon: const Icon(Icons.add),
                            label: const Text('新增進貨'),
                          )),
                  ),
            body:
                FutureBuilder<_PurchData>(
              future: _future,
              builder: (context, snap) {
                if (snap.hasError)
                  return ErrorView(
                      message: friendlyError(snap.error!), onRetry: _reload);
                // 別的月份的資料（剛切月份、還沒讀回來）不能掛在新月份的標題下面
                if (!snap.hasData || snap.data!.month != _month)
                  return const Center(child: CircularProgressIndicator());
                // 同一個月重讀中（剛改完、刪完回來）：先蓋一層「正在更新」、不能點，
                // 免得點進去拿到改之前的那幾筆
                final updating =
                    snap.connectionState != ConnectionState.done;
                final _PurchData(:all, :cats, :last) = snap.data!;
                // 已被 Excel 同一筆取代、或日報表已涵蓋（以日報表為準）的 App 暫記不計入
                final list = all.where((p) => p.counted).toList();
                final replaced = all.where((p) => p.superseded).length;
                final covered =
                    all.where((p) => !p.superseded && p.excelCovered).toList();
                final vendor =
                    list.where((p) => p.paidBy != 'petty_cash').toList();
                final petty =
                    list.where((p) => p.paidBy == 'petty_cash').toList();
                return UpdatingCover(
                  updating: updating,
                  child: RefreshIndicator(
                  onRefresh: () async => _reload(),
                  child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                      children: [
                        Row(children: [
                          IconButton(
                              tooltip: '上個月',
                              onPressed: () => _shiftMonth(-1),
                              icon: const Icon(Icons.chevron_left)),
                          Expanded(
                            child: Text(
                                DateFormat('yyyy 年 M 月', 'zh_TW')
                                    .format(_month),
                                textAlign: TextAlign.center,
                                style:
                                    const TextStyle(fontSize: AppType.title)),
                          ),
                          IconButton(
                              tooltip: '下個月',
                              // 進貨最多登記到下個月底，公版就停在下個月（驗收 2026-12-22）
                              onPressed: AppConfig.selfSignup &&
                                      _month.isAfter(bizMonth())
                                  ? null
                                  : () => _shiftMonth(1),
                              icon: const Icon(Icons.chevron_right)),
                        ]),
                        MonthLockBar(storeId: widget.membership.storeId, month: _month),
                        // 廠商資料（0076，老闆 2026-10-29）：只有老闆、店長看得到
                        if (widget.membership.isManager)
                          Align(
                            alignment: Alignment.centerRight,
                            child:
                                Wrap(alignment: WrapAlignment.end, children: [
                              // 廠商名稱設定收進廠商資料（重測 12/10）；回來重新分組（合併寫法可能改了），報價也重算（哪一家不放）
                              TextButton.icon(
                                onPressed: () async {
                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (_) => VendorContactsScreen(
                                            membership: widget.membership)),
                                  );
                                  if (mounted) _reload();
                                },
                                icon: const Icon(Icons.contacts_outlined,
                                    size: 18),
                                label: const Text('廠商資料'),
                              ),
                            ]),
                          ),
                        const SizedBox(height: 4),
                        FutureBuilder<List<PurchaseMatch>>(
                          future: _queueFuture,
                          builder: (context, q) => (q.data ?? const []).isEmpty
                              ? const SizedBox.shrink()
                              : Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: _PendingCard(
                                      queue: q.data!, onTap: _openQueue),
                                ),
                        ),
                        if (_synced) ...[
                          // 進貨以日報表為準（老闆 2026-10-13 晚上，0049）；說明收成一行＋ⓘ（老闆 2026-10-29）
                          InfoLine(
                            text:
                                '每小時從日報表帶入・最後 ${last == null ? '尚無紀錄' : DateFormat('M/d HH:mm').format(last)}',
                            detail: '日報表進貨要回原表修改。手動進貨先計入，日報表有同一筆時以日報表為準，不重複計算。',
                          ),
                          const SizedBox(height: 4),
                        ],
                        if (_firstPurchase(context, snap.data)) ...[
                          SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            const Text('本月還沒有進貨', style: TextStyle(fontWeight: AppFont.heading)),
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              key: const Key('purchase-first-camera'),
                              onPressed: () => _add(camera: true),
                              icon: const Icon(Icons.photo_camera_outlined),
                              label: const Text('拍送貨單'),
                            ),
                            TextButton(onPressed: _add, child: const Text('手動新增')),
                          ])),
                          const SizedBox(height: 12),
                        ],
                        _group('vendor', '月結廠商', '月結付款',
                            Icons.storefront_outlined, vendor, cats),
                        const SizedBox(height: 12),
                        // 老闆 2026-12-19：「零用金支出」改叫「現金支出」（兩家店和公版）
                        _group('petty', '現金支出', '現金付款',
                            Icons.payments_outlined, petty, cats),
                        const SizedBox(height: 12),
                        // 公版的正職、開關關著（ops 0209，第四份報告 Q09）：只看得到最近 2 天的進貨，不寫整月合計
                        if (AppScope.of(context)
                                .canSeeMoney(widget.membership, area: 'purchases') ||
                            !AppConfig.selfSignup)
                          Text(
                              // 明細裡還有不計入的（日報表已經記過那幾天）：摘要先說，跟「依日期看每一筆」對得起來（ZG-05）
                              '本月進貨合計 ${ntd(list.fold<double>(0, (t, p) => t + p.amount))}，計入 ${list.length} 筆'
                              '${covered.isEmpty ? '' : AppConfig.selfSignup ? '\n另有 ${covered.length} 筆沒算進來：報表裡已經有同一筆，才不會算兩次' : '，另有 ${covered.length} 筆不計入（日報表已經記過那幾天）'}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: AppColors.muted,
                                  fontSize: AppType.small))
                        else
                          Text('你看得到最近 2 天新增的、和昨天以後的進貨；整月的進貨、單價只有老闆、店長看得到',
                              key: const Key('purchases-money-note'),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: AppColors.muted,
                                  fontSize: AppType.small)),
                        // 成本算到下個月（ops 0187）：進貨照日報表的月份列，成本率照算在哪個月
                        if (list.any((p) => p.nextMonth) || _shiftedIn != 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              [
                                if (list.any((p) => p.nextMonth))
                                  '其中 ${ntd(list.where((p) => p.nextMonth).fold<double>(0, (t, p) => t + p.amount))} 算到 ${DateTime(_month.year, _month.month + 1).month} 月成本',
                                if (_shiftedIn != 0)
                                  '${DateTime(_month.year, _month.month - 1).month} 月進貨有 ${ntd(_shiftedIn)} 算進本月成本',
                              ].join('；'),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: AppColors.warn,
                                  fontSize: AppType.small),
                            ),
                          ),
                        if (all.isNotEmpty)
                          Center(
                            child: TextButton.icon(
                              onPressed: () => _openDateList(all, cats),
                              icon: const Icon(Icons.format_list_bulleted,
                                  size: 18),
                              label: const Text('依日期看每一筆'),
                            ),
                          ),
                        // 老闆、店長改看最上面的「待確認」和「依日期看每一筆」，這兩行只留給正職看（2026-11-13）
                        if (!widget.membership.isManager &&
                            _synced &&
                            (replaced > 0 || covered.isNotEmpty))
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              [
                                if (replaced > 0) '$replaced 筆 App 進貨已由日報表取代',
                                if (covered.isNotEmpty)
                                  AppConfig.selfSignup
                                      ? '${covered.length} 筆進貨已從報表帶入，不重複計算'
                                      : '${covered.length} 筆 App 進貨日報表已經記過那幾天，以日報表為準、不計入（點下方查看）',
                              ].join('；'),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: AppColors.warn,
                                  fontSize: AppType.small),
                            ),
                          ),
                        if (!widget.membership.isManager && covered.isNotEmpty)
                          Center(
                            child: TextButton(
                              onPressed: () => _openCategory(
                                  '以日報表為準（不計入）的暫記', covered, cats),
                              child: const Text('查看以日報表為準的暫記'),
                            ),
                          ),
                        const SizedBox(height: 16),
                        if (AppScope.of(context)
                                .canSeeMoney(widget.membership, area: 'purchases') ||
                            !AppConfig.selfSignup)
                          PurchaseQuotesCard(
                              key: _quotesKey, membership: widget.membership),
                      ]),
                ));
              },
            ),
          ));

  /// 這些進貨裡，進貨日期是今天（營業日）的合計
  double _todayAmount(List<Purchase> items) => _today == null
      ? 0
      : items
          .where((p) => isSameDay(p.purchaseDate, _today!))
          .fold(0.0, (t, p) => t + p.amount);

  /// 一個大類：標題列（總金額）＋展開後各進貨類別小計
  Widget _group(String key, String title, String sub, IconData icon,
      List<Purchase> items, Map<String, String> cats) {
    final total = items.fold<double>(0, (t, p) => t + p.amount);
    final byCat = <String, List<Purchase>>{};
    for (final p in items) {
      byCat
          .putIfAbsent(_displayAs[p.categoryCode] ?? p.categoryCode, () => [])
          .add(p);
    }
    // 依類別在設定中的順序排列
    final order = cats.keys.toList();
    final codes = byCat.keys.toList()
      ..sort((a, b) {
        final ia = order.indexOf(a), ib = order.indexOf(b);
        return (ia < 0 ? 999 : ia).compareTo(ib < 0 ? 999 : ib);
      });
    final open = _open.contains(key);
    return SectionCard(
      padding: EdgeInsets.zero,
      child: Column(children: [
        InkWell(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          onTap: () =>
              setState(() => open ? _open.remove(key) : _open.add(key)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
            child: Row(children: [
              Icon(icon, color: AppColors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: const TextStyle(
                              fontSize: AppType.title,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text('$sub・${items.length} 筆',
                          style: TextStyle(
                              color: AppColors.muted, fontSize: AppType.small)),
                    ]),
              ),
              Text(ntd(total),
                  style: const TextStyle(
                      fontSize: AppType.heading,
                      fontWeight: AppFont.figure,
                      fontFeatures: tabular)),
              const SizedBox(width: 4),
              Icon(open ? Icons.expand_less : Icons.expand_more,
                  color: AppColors.muted),
            ]),
          ),
        ),
        if (open) ...[
          const Divider(height: 1),
          if (codes.isEmpty)
            Padding(
              padding: EdgeInsets.all(16),
              child: Text('本月沒有資料', style: TextStyle(color: AppColors.muted)),
            ),
          for (final c in codes)
            Material(type: MaterialType.transparency, child: ListTile( // 卡片有底色，隔一層才看得到按下去的樣子
              contentPadding: const EdgeInsets.fromLTRB(20, 0, 12, 0),
              title: Text(cats[c] ?? c),
              subtitle: Text('${byCat[c]!.length} 筆',
                  style: const TextStyle(fontSize: AppType.small)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                // 當日新增金額（例：10/12 新增 $886）
                if (_todayAmount(byCat[c]!) != 0) ...[
                  Text(
                      '${DateFormat('M/d').format(_today!)} 新增${ntd(_todayAmount(byCat[c]!))}',
                      style: TextStyle(
                          color: AppColors.warn,
                          fontSize: AppType.small,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(width: 10),
                ],
                Text(ntd(byCat[c]!.fold<double>(0, (t, p) => t + p.amount)),
                    style: const TextStyle(
                        fontSize: AppType.body, fontWeight: FontWeight.w600)),
                Icon(Icons.chevron_right, color: AppColors.muted),
              ]),
              onTap: () => _openCategory(
                  '$title・${cats[c] ?? c}', byCat[c]!, cats,
                  reloadFilter: key == 'vendor'
                      ? (p) =>
                          p.counted &&
                          p.paidBy != 'petty_cash' &&
                          (_displayAs[p.categoryCode] ?? p.categoryCode) == c
                      : null),
            )),
          const SizedBox(height: 4),
        ],
      ]),
    );
  }
}

/// 帳務分頁的月結廠商卡點某個類別：打開跟「進貨與庫存」一樣的類別明細（先看廠商區塊、可核銷；老闆 2026-12-09）
Future<void> openVendorCategory(
  BuildContext context, {
  required Membership membership,
  required DateTime month,
  required String code,
  required String title,
  required List<Purchase> items,
  required Map<String, String> categoryNames,
  required Map<String, String> displayAs,
}) =>
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _CategoryPurchasesScreen(
          title: '月結廠商・$title',
          month: month,
          items: items,
          categoryNames: categoryNames,
          canReconcile: membership.isManager &&
              !StoreFeatures.ofStore(membership.storeId).excelSynced,
          membership: membership,
          vendorBlocks: true,
          reloadFilter: (p) =>
              p.counted &&
              p.paidBy != 'petty_cash' &&
              (displayAs[p.categoryCode] ?? p.categoryCode) == code,
        ),
      ),
    );

/// 某大類中某進貨類別的明細：依廠商分組，每組顯示小計；老闆／店長可核銷
class _CategoryPurchasesScreen extends StatefulWidget {
  const _CategoryPurchasesScreen({
    required this.title,
    required this.month,
    required this.items,
    required this.categoryNames,
    required this.canReconcile,
    required this.membership,
    this.today,
    this.vendorBlocks = false,
    this.reloadFilter,
  });
  final Membership membership;

  /// 先顯示廠商區塊（一行兩格：廠商名稱＋總金額），點區塊才看那家的每一筆（月結廠商用，老闆 2026-10-29）
  final bool vendorBlocks;

  /// 從廠商明細回來時重新讀這個月的進貨，用這個條件挑出這個類別的（核銷、刪除後金額才會對）
  final bool Function(Purchase)? reloadFilter;
  final DateTime? today; // 今天的營業日：當日新增的品項用橘色
  final String title;
  final DateTime month;
  final List<Purchase> items;
  final Map<String, String> categoryNames;
  final bool canReconcile;
  @override
  State<_CategoryPurchasesScreen> createState() =>
      _CategoryPurchasesScreenState();
}

class _CategoryPurchasesScreenState extends State<_CategoryPurchasesScreen> {
  late List<Purchase> _items = List.of(widget.items);
  // 廠商名稱設定（0166）：進貨頁讀過資料庫就用資料庫的，讀不到用以前寫死的
  VendorRules get _rules =>
      VendorRules.of(widget.membership.storeId, widget.membership.storeName);

  Future<void> _openVendor(String vendor) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _CategoryPurchasesScreen(
          title: '${widget.title}・$vendor',
          reloadFilter: (p) => widget.reloadFilter?.call(p) == true &&
              vendorGroupName(p, _rules) == vendor,
          month: widget.month,
          items: _items
              .where((p) => vendorGroupName(p, _rules) == vendor)
              .toList(),
          categoryNames: widget.categoryNames,
          canReconcile: widget.canReconcile,
          membership: widget.membership,
          today: widget.today,
        ),
      ),
    );
    await _reloadItems();
  }

  Future<void> _reloadItems() async {
    // 回來時重讀：在明細裡核銷、刪除、修改過，區塊的金額才會對
    final f = widget.reloadFilter;
    if (f == null || !mounted) return;
    try {
      final all = await AppScope.of(context)
          .repo
          .monthPurchases(widget.membership.storeId, widget.month);
      if (mounted) setState(() => _items = all.where(f).toList());
    } catch (_) {}
  }

  /// 廠商區塊：一行兩格，金額大的在前面
  Widget _blocks(double total) {
    final groups = <String, List<Purchase>>{};
    for (final p in _items) {
      groups.putIfAbsent(vendorGroupName(p, _rules), () => []).add(p);
    }
    double sum(List<Purchase> l) => l.fold<double>(0, (t, p) => t + p.amount);
    final names = groups.keys.toList()
      ..sort((a, b) => sum(groups[b]!).compareTo(sum(groups[a]!)));
    final today = widget.today;
    Widget block(String n) {
      final l = groups[n]!;
      final todayAmt = today == null
          ? 0.0
          : l
              .where((p) => isSameDay(p.purchaseDate, today))
              .fold(0.0, (t, p) => t + p.amount);
      final open = l.where((p) => !p.reconciled).length;
      return Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          onTap: () => _openVendor(n),
          child: SectionCard(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(n,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: AppType.body,
                      fontWeight: AppFont.heading,
                      height: 1.3)),
              const SizedBox(height: 10),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(ntd(sum(l)),
                    style: const TextStyle(
                        fontSize: AppType.heading,
                        fontWeight: AppFont.figure,
                        fontFeatures: tabular)),
              ),
              const SizedBox(height: 4),
              Text(
                '${l.length} 筆${open > 0 ? sw('・未核銷 $open') : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: AppColors.muted, fontSize: AppType.caption),
              ),
              if (todayAmt != 0)
                Text('${DateFormat('M/d').format(today!)} 新增${ntd(todayAmt)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: AppColors.warn,
                        fontSize: AppType.caption,
                        fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < names.length; i += 2) ...[
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: block(names[i])),
            const SizedBox(width: 10),
            Expanded(
                child: i + 1 < names.length
                    ? block(names[i + 1])
                    : const SizedBox()),
          ]),
        ),
        const SizedBox(height: 10),
      ],
    ]);
  }

  Future<void> _toggle(Purchase p) async {
    try {
      final fresh = await AppScope.of(context).repo.setReconciled(p.id, !p.reconciled);
      setState(() {
        final i = _items.indexWhere((x) => x.id == p.id);
        // 用改好之後讀回來的那一筆（內容和版本同一次讀的；之後點修改照這個版本比，Codex P2）
        final f = fresh ?? p;
        _items[i] = Purchase(
          id: f.id, purchaseDate: f.purchaseDate, categoryCode: f.categoryCode,
          supplierName: f.supplierName,
          vendorSlipNo: f.vendorSlipNo,
          memo: f.memo, amount: f.amount, paidBy: f.paidBy,
          reconciled: fresh?.reconciled ?? !p.reconciled, source: f.source,
          supersededBy: f.supersededBy, excelCovered: f.excelCovered,
          createdBy: f.createdBy,
          noReceipt: f.noReceipt,
          photoPath: p.photoPath ?? f.photoPath, // 核銷後照片縮圖要留著（Codex 審查）
          periodMonth: f.periodMonth ?? p.periodMonth,
          nextMonth: p.nextMonth, // 成本算到下個月的記號也要留著（0187，Codex P2）
          billMonth: p.billMonth,
          costMonthKnown: p.costMonthKnown,
          updatedAtRaw: fresh?.updatedAtRaw,
        );
      });
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 點一筆：看內容（照片、日期、類別…）；App 登記的可以修改／刪除（老闆 2026-11-13：日報表那筆也能點開看）
  Future<void> _actions(Purchase p) async {
    final r = await purchaseTapped(context, widget.membership, p,
        widget.categoryNames[p.categoryCode] ?? p.categoryCode);
    if (!mounted) return;
    if (r == 'edited') Navigator.pop(context);
    if (r == 'deleted') setState(() => _items.removeWhere((x) => x.id == p.id));
  }

  @override
  Widget build(BuildContext context) {
    // 有廠商用廠商名稱分組；沒有廠商的（零用金常見）用摘要分組
    final groups = <String, List<Purchase>>{};
    for (final p in _items) {
      groups.putIfAbsent(p.supplierName ?? p.memo ?? '（無摘要）', () => []).add(p);
    }
    // 最新的在最上面（老闆 2026-10-14）：每組內依日期新→舊；組與組之間依該組最新一筆的日期排
    for (final g in groups.values) {
      g.sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
    }
    final names = groups.keys.toList()
      ..sort((a, b) => groups[b]!
          .first
          .purchaseDate
          .compareTo(groups[a]!.first.purchaseDate));
    final total = _items.fold<double>(0, (t, p) => t + p.amount);
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.title,
              style: const TextStyle(fontSize: AppType.title))),
      body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            SectionCard(
              child: Row(children: [
                Text(DateFormat('M 月合計', 'zh_TW').format(widget.month),
                    style: TextStyle(color: AppColors.muted)),
                const Spacer(),
                Text(ntd(total),
                    style: const TextStyle(
                        fontSize: AppType.heading,
                        fontWeight: AppFont.figure,
                        fontFeatures: tabular)),
              ]),
            ),
            if (widget.vendorBlocks) ...[
              const SizedBox(height: 16),
              if (_items.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: Text('本月沒有資料',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.muted)),
                )
              else
                _blocks(total),
            ] else
              for (final n in names) ...[
                const SizedBox(height: 16),
                if (names.length > 1)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    // 廠商名稱和金額中間點點連起來（老闆 2026-12-09，跟帳務一樣）
                    child: LeaderRow(
                      name: Text(n,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      trailing: [
                        Text(
                            '${groups[n]!.length} 筆・${ntd(groups[n]!.fold<double>(0, (t, p) => t + p.amount))}',
                            style: TextStyle(color: AppColors.muted)),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                for (final p in groups[n]!) ...[
                  _PurchaseTile(
                    p: p,
                    isToday: widget.today != null &&
                        isSameDay(p.purchaseDate, widget.today!),
                    categoryName:
                        widget.categoryNames[p.categoryCode] ?? p.categoryCode,
                    canReconcile: widget.canReconcile,
                    synced: StoreFeatures.ofStore(widget.membership.storeId)
                        .excelSynced,
                    onToggle: () => _toggle(p),
                    onTap: () => _actions(p),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
          ]),
    );
  }
}

/// 讀過的現金進貨是從哪裡來的（進貨 id → 來源）：零用金、員工先墊的才有；清單和點開那一筆看
final purchaseCashTags = ValueNotifier<Map<String, CashSource>>(const {});

class _PurchaseTile extends StatelessWidget {
  const _PurchaseTile(
      {required this.p,
      required this.categoryName,
      required this.canReconcile,
      required this.onToggle,
      required this.onTap,
      this.synced = true,
      this.isToday = false});
  final Purchase p;

  /// 這家店的進貨以日報表為準：才標「日報表／App」（公版以 App 登記為準，試用報告 2026-12-02）
  final bool synced;
  final bool isToday; // 當日新增：廠商／品項與金額用橘色
  final String categoryName;
  final bool canReconcile;
  final VoidCallback onToggle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: SectionCard(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(children: [
            // 送貨單／發票照片（老闆 2026-10-16：銷貨單照片併到進貨），點了看大圖
            if (p.photoPath != null) ...[
              PhotoThumb(
                  key: ValueKey(p.photoPath), path: p.photoPath!, size: 44),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.supplierName ?? p.memo ?? categoryName,
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: isToday ? AppColors.warn : null)),
                    const SizedBox(height: 4),
                    ValueListenableBuilder(valueListenable: purchaseCashTags, builder: (_, tags, __) => Text(
                      '${DateFormat('M/d').format(p.purchaseDate)}・$categoryName'
                      '${p.paidBy != 'petty_cash' ? '' : '・${tags[p.id]?.tag ?? '現金'}'}${p.noReceipt ? '・$_noReceiptWord' : ''}'
                      '${p.nextMonth && p.counted ? '・算到 ${p.costMonth.month} 月成本' : ''}'
                      '${p.billMonth != null && p.counted ? '・貨款算 ${p.billMonth!.month} 月' : ''}'
                      '${!synced ? '' : p.source == 'import' ? '・日報表' : (p.counted ? '・App（點一下可改）' : '・以日報表為準，不計入')}',
                      style: TextStyle(
                          color: AppColors.muted, fontSize: AppType.small),
                    )),
                  ]),
            ),
            Text(ntd(p.amount),
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: isToday
                        ? AppColors.warn
                        : (p.amount < 0 ? AppColors.good : null))),
            const SizedBox(width: 4),
            // 公版：零用金是當場付的，不標「未付款」（掌櫃功能測試 #13）；兩家店照舊可以核銷零用金
            if (AppConfig.selfSignup && p.paidBy == 'petty_cash')
              IconButton(
                tooltip: '現金當場付清',
                onPressed: null,
                icon: Icon(Icons.verified,
                    color: AppColors.good.withValues(alpha: 0.6)),
              )
            else
              IconButton(
                tooltip:
                    sw(p.reconciled ? '已核銷' : (canReconcile ? '核銷' : '未核銷')),
                onPressed: canReconcile ? onToggle : null,
                icon: Icon(
                    p.reconciled
                        ? Icons.verified
                        : Icons.radio_button_unchecked,
                    color: p.reconciled ? AppColors.good : AppColors.muted),
              ),
          ]),
        ),
      );
}

/// 新增進貨（PRD 畫面 04）
class PurchaseFormScreen extends StatefulWidget {
  const PurchaseFormScreen({
    super.key,
    required this.membership,
    this.editing,
    this.stockReceive,
    this.selectPhoto,
    this.initialPhoto,
    this.onAdded,
    this.initialVendor,
    this.initialSlipNo,
    this.initialDate,
    this.initialAmount,
    this.initialLineId,
    this.billMonth,
    this.forVendor,
    this.vendorBillFrom,
    this.vendorBillTo,
  });
  final Membership membership;

  /// 新增的那筆存好了：記在哪一天（進貨頁用來跳到那個月）
  final ValueChanged<DateTime>? onAdded;

  /// 廠商核對頁按「新增進貨」：廠商先填好，日期先放在正在核對的那個月（照送貨單改）
  final (String, DateTime)? forVendor;

  /// 那家廠商這一期從哪天的單子開始、到哪天（設了每月結到幾號才有；ops 0370）
  final DateTime? vendorBillFrom, vendorBillTo;

  /// 廠商核對頁只帶入待補登的資料，仍由人確認收貨、選類別、存進貨。
  final String? initialVendor;
  final String? initialSlipNo;
  final DateTime? initialDate;
  final double? initialAmount;
  final String? initialLineId;

  /// 從對帳補登：這張單算哪個月的帳（結帳日之後的單子算下個月；ops 0370）。空的＝日期那個月
  final DateTime? billMonth;

  /// 修改既有的 App 暫記（null＝新增）
  final Purchase? editing;

  /// 存好後問要不要把品項加進庫存（0203；測試可以指定，預設只在公版）
  final bool? stockReceive;

  /// 測試時可依序提供兩張不同的單據，不開啟手機相機。
  final Future<String?> Function(bool fromLibrary)? selectPhoto;
  final String? initialPhoto;
  @override
  State<PurchaseFormScreen> createState() => _PurchaseFormScreenState();
}

/// 新增進貨填到一半的內容
class _PurchaseDraft {
  const _PurchaseDraft(
      {required this.requestId,
      this.photoRequestId,
      required this.paidBy,
      this.date,
      required this.dateTouched,
      this.category,
      required this.vendor,
      required this.slipNo,
      this.photoSlipNo,
      this.photoVendor,
      this.photoAmount,
      this.photoCategory,
      this.photoDate,
      this.dateBeforePhoto,
      this.itemsTouched = false,
      required this.amount,
      required this.isReturn,
      required this.memo,
      this.photo,
      required this.noReceipt,
      required this.items,
      this.inputInvoice = false,
      this.inputTouched = false,
      this.cash});
  final String requestId;
  final String? photoRequestId;
  final String paidBy;
  final DateTime? date;
  final bool dateTouched;
  final String? category;
  final String vendor;
  final String slipNo;
  final String? photoSlipNo;
  final String? photoVendor, photoAmount, photoCategory;
  final DateTime? photoDate, dateBeforePhoto;
  final bool itemsTouched;
  final String amount;
  final bool isReturn;
  final String memo;
  final String? photo;
  final bool noReceipt;
  final List<PurchaseItem> items;
  // 有進項發票（ops 0288）：自己點過的照留著，帶回來不再照廠商改掉（Codex P2）
  final bool inputInvoice;
  final bool inputTouched;
  // 這筆錢從哪裡來（ops 0361、0366）
  final CashSource? cash;
}

/// 隱城新增進貨：各付款方式不提供的進貨類別（老闆 2026-10-11 決定）
const _hiddenCatsByPaidBy = <String, Set<String>>{
  // 月結廠商不出現：零用金-其他雜支、現結酒商
  'vendor': {'petty_misc', 'liquor_cash'},
  // 零用金不出現：月結酒商、酒水副材料-德哥、清運／滅蟲／花藝
  'petty_cash': {'liquor_monthly', 'fruit', 'service'},
};

class _PurchaseFormScreenState extends State<PurchaseFormScreen> {
  /// 打開這筆時的修改時間（只有修改時有；GPT CR-AC-04）
  String? _openedAt;
  final _amount = TextEditingController();
  final _memo = TextEditingController();
  // 同一張表單只產生一次：網路重送時資料庫會以這個 id 擋下重複（帶回沒存的內容時沿用原本那個）
  String _requestId = const Uuid().v4();
  // 同張照片重試沿用路徑。換照片須換路徑，否則上次上傳成功、存檔失敗時會誤用舊圖。
  String? _photoRequestId;
  // 新增到一半離開（按到返回、切到別頁）：內容先留著，下次進來帶回（只留在這次開著的 App 裡，重開 App 就沒了）
  static final _drafts = <String, _PurchaseDraft>{};
  // 留著的內容照「登入的人＋店」分開：同一支手機換人登入，不會帶到別人填到一半的（Codex 審查）
  String _draftKey = '';
  bool _restored = false;
  bool _saved = false;
  bool _ready = false; // 資料讀完、填到一半的內容也帶回來了；在這之前離開不能動到留著的內容（Codex 審查）
  DateTime? _date;
  String? _category;
  final _vendor = TextEditingController(); // 廠商名稱：自行輸入（和既有廠商同名就自動對應）
  final _slipNo = TextEditingController();
  bool get _fromCheck => widget.editing == null && widget.initialVendor != null;
  Map<String, dynamic>? _checkVersion;
  // 月結廠商清單（老闆 2026-10-29：廠商名稱改成從清單選）：本月＋前兩個月出現過的月結廠商，依筆數多到少
  List<String> _monthlyVendors = [];
  List<String> _members = []; // 成員名字（填表人／請款人可從清單選）
  String? _photo; // 送貨單照片（JPEG data URL）
  List<Supplier> _sups = [];
  Map<String, String> _displayAs = {}; // 舊類別 → 合併後的類別（0048）
  String _paidBy = 'vendor';
  // 廠商名稱設定（0166）：讀不到資料庫時用以前寫死的
  late VendorRules _rules =
      VendorRules.of(widget.membership.storeId, widget.membership.storeName);
  // 常用廠商提示（只有公版顯示；兩家店 2026-10-13 起不顯示）
  VendorHints? _hints;
  // 依付款方式隱藏的類別（只有開了 paidByCategories 的店套用；目前是隱城）
  /// 某類別在某付款方式下可自動帶入的預設廠商名稱（依合併後類別比對、排除該付款方式不適用的來源類別；
  /// 店長自己在選的類別設「零用金不帶廠商」也排除，見 autoSupplierNames）
  List<String> _autoSuppliers(
          List<Supplier> sups, String category, String paidBy) =>
      autoSupplierNames(sups, _rules, _displayAs, category,
          petty: paidBy == 'petty_cash',
          sourceHidden: (c) => _sourceHidden(c, paidBy));

  /// 這個來源類別在某付款方式下要不要排除（合併提示、自動帶入廠商用）：
  /// 隱城依付款方式不提供的類別＋零用金不顯示提示的類別（Codex 審查）
  bool _sourceHidden(String? code, String paidBy) =>
      code != null &&
      ((StoreFeatures.ofStore(widget.membership.storeId).paidByCategories &&
              (_hiddenCatsByPaidBy[paidBy]?.contains(code) ?? false)) ||
          (paidBy == 'petty_cash' && _rules.pettyHintHide.contains(code)));

  Set<String> get _hiddenCats =>
      StoreFeatures.ofStore(widget.membership.storeId).paidByCategories
          ? (_hiddenCatsByPaidBy[_paidBy] ?? const <String>{})
          : const <String>{};
  bool _isReturn = false;
  bool _noReceipt = false; // 沒有照片時一定要勾「缺憑」才能儲存（老闆 2026-10-12）
  // 有進項發票（ops 0288，收費前 資料準確性 5）：只有公版老闆、課稅方式是一般營業人才顯示；
  // 新增時照同一家廠商上一筆帶入，自己點過就不再帶
  bool _inputShown = false; // 公版老闆、讀得到（修改時讀得到原本有沒有勾）
  bool _inputInvoice = false;
  bool? _inputStart; // 修改時原本有沒有勾
  bool _inputTouched = false;
  Map<String, bool> _inputByVendor = const {};
  // 這筆錢從哪裡來（ops 0361 收銀機、0366 零用金和員工先墊；只有公版、付款方式選現金才出來）：從收銀機拿的，打烊點現金的
  // 應有現金會扣掉它，不然 1,500 的菜錢會變成短收 1,500、損益又扣一次。新增時照這支手機上次選的，沒選過＝收銀機；
  // 修改時讀原本的，讀不到就不顯示
  bool _cashShown = false;
  bool _cashReady = false; // 資料庫有零用金、員工先墊了；沒有就照舊只問是不是收銀機拿的
  CashSource _cash = const CashSource(CashFrom.drawer);
  CashSource? _cashStart; // 修改時原本的
  CashSource _cashPref = const CashSource(CashFrom.drawer);
  List<({String id, String name})> _cashPeople = const [];
  String? _cashErr;
  String get _cashKey => 'purchase_cash_from_${widget.membership.storeId}';
  bool get _cashVisible => _cashShown && _paidBy == 'petty_cash';

  Future<void> _loadCash(Repository repo, String store, Purchase? e) async {
    _cashStart = await repo.purchaseCashSource(e?.id);
    _cashShown = _cashStart != null;
    _cashReady = repo.cashSourcesReady;
    String? self; // 班表上綁到這個帳號的那個人
    if (_cashReady) {
      try {
        final people = (await repo.shiftMonth(store, bizMonth())).people.where((p) => p.active);
        _cashPeople = [for (final p in people) (id: p.id, name: p.name)];
        self = people.where((p) => p.userId != null && p.userId == repo.currentUserId).firstOrNull?.id;
      } catch (_) {} // 名單讀不到：選員工先墊的時候會說
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final was = prefs.getString(_cashKey) ??
          (prefs.getBool('purchase_from_drawer_$store') == false ? CashFrom.other.key : CashFrom.drawer.key); // 0361 記的勾
      // 員工先墊只有「自己先墊」才照上次帶：老闆幫忙記過一次小美的，下一筆不能默默又記成小美先墊
      final from = was == CashFrom.staff.key && self == null || !_cashReady && was != CashFrom.other.key ? CashFrom.drawer : CashFrom.of(was);
      _cashPref = from != CashFrom.staff
          ? CashSource(from)
          : CashSource(from, personId: self, person: _cashPeople.firstWhere((p) => p.id == self).name);
    } catch (_) {} // 記不到就照預設：收銀機
    _cash = e == null ? _cashPref : _cashStart ?? _cashPref;
  }

  void _saveCashPref() {
    SharedPreferences.getInstance().then((p) => p.setString(_cashKey, _cash.from.key)).ignore();
  }
  final _vendorCats = <String, String>{}; // 公版：廠商 → 最近一次的進貨類別
  List<ItemQuote> _knownItems = const []; // 公版：以前進過的品項（補品項時挑，單位、單價自動帶入）

  /// 背景讀，不擋表單；讀不到（正職沒有看單價的權限、離線）就照舊自己打
  Future<void> _loadKnownItems(Repository repo) async {
    try {
      final list = (await QuoteBook.load(repo, widget.membership)).quotes;
      if (mounted) setState(() => _knownItems = list);
    } catch (_) {}
  }

  /// 兩家店的老闆、店長：存好進貨，第一次進的品項問一次要不要放進進貨報價（老闆 2026-12-27）。
  /// 掌燈存好要先問入庫，不再多跳一個；正職不能決定。這兩種都留在進貨報價最上面的待確認
  bool get _asksQuotes => !_receive && widget.editing == null && widget.membership.isManager;
  Future<QuoteBook>? _quoteBook; // 照片讀到品項就先在背後讀好，存檔時不用等

  Future<void> _askQuotes(List<PurchaseItem> rows, String vendor) async {
    final now = DateTime.now();
    final mine = [
      for (final it in rows)
        if (!isDiffLine(it.name))
          QuoteLine(name: it.name, unit: it.unit, unitPrice: it.unitPrice, qty: it.qty, date: _date!, at: now, vendor: vendor, categoryCode: _category!),
    ];
    if (mine.isEmpty) return;
    final List<ItemQuote> quotes;
    try {
      final book = await (_quoteBook ??= QuoteBook.load(AppScope.of(context).repo, widget.membership)).timeout(const Duration(seconds: 6));
      quotes = book.withLines(mine);
    } catch (_) {
      return; // 進貨已經存好了；讀不到就留在待確認
    }
    final at = [for (final l in mine) quoteOf(quotes, l)];
    final fresh = {for (final q in at) if (q != null && q.pending) q}.toList();
    if (fresh.isEmpty || !mounted || !_sameSession) return;
    await showQuoteAsk(context,
        storeId: widget.membership.storeId,
        items: fresh,
        updated: at.where((q) => q != null && q.listed).length,
        unread: mine.where((l) => unreadableItem(l.name)).length);
  }
  // 每個月的課稅方式（照進貨日期那個月，ops 0288 費率／課稅方式照月份；Codex P2）
  final _taxByMonth = <DateTime, SalesTaxMode?>{};
  final _taxLoading = <DateTime>{};
  // 成本算到下個月的，進項也算在下個月（資料庫 pl_month_settings 同一套），照那個月的課稅方式（GPT CR-AC-13）
  DateTime get _costMonth {
    final d = _date ?? DateTime.now();
    return DateTime(d.year, d.month + (widget.editing?.nextMonth == true && !_shiftDropped ? 1 : 0));
  }

  /// 標了「成本算到下個月」，日期卻改到別的月份：那個記號會拿掉，成本就算在新的那個月（ops 0369；
  /// 原本記號還在，11 月底的貨改成 12/1，成本會跑到 1 月，C-06）
  bool get _shiftDropped {
    final e = widget.editing, d = _date;
    return e != null && e.nextMonth && d != null && (d.year != e.bookMonth.year || d.month != e.bookMonth.month);
  }

  /// 這筆進貨那個月是一般營業人才顯示（還沒讀到那個月＝先不顯示，讀到再出來）
  bool get _inputVisible {
    if (!_inputShown) return false;
    final m = _costMonth;
    if (!_taxByMonth.containsKey(m)) {
      _loadTaxMonth(m);
      return false;
    }
    return _taxByMonth[m] == SalesTaxMode.general;
  }

  Future<void> _loadTaxMonth(DateTime m) async {
    if (_taxLoading.contains(m) || !mounted) return;
    _taxLoading.add(m);
    final repo = AppScope.of(context).repo;
    final id = widget.membership.storeId;
    SalesTaxMode? mode;
    try {
      final ms = await repo.plMonthSettings(id, [m]);
      mode = ms == null ? await repo.salesTaxMode(id) : ms[m]?.taxMode;
    } catch (_) {
      mode = null; // 讀不到就不顯示
    }
    _taxByMonth[m] = mode;
    if (mounted) setState(() {});
  }

  void _inputFromVendor() {
    if (_inputTouched || widget.editing != null || !_inputShown) return;
    // 沒有這家廠商的紀錄（或清空廠商）＝不勾，不沿用上一家帶入的（Codex P2）
    final v = _inputByVendor[_vendor.text.trim()] ?? false;
    if (v != _inputInvoice && mounted) setState(() => _inputInvoice = v);
  }
  bool _saving = false;
  // 改了沒存就按返回先問（掌櫃功能測試 #20 第二輪複查：新增進貨填到一半按返回沒提醒）
  String? _start; // 表單讀完時的內容；修改舊的進貨用來比有沒有改
  bool _discard = false; // 選了「不要了」：離開時不留草稿
  // 品項明細（0087，老闆 2026-11-01：拍照辨識 → 品項 → 庫存）
  List<PurchaseItem> _items = [];
  bool _itemsTouched = false;
  bool _hadItems = false;
  bool get _receive => widget.stockReceive ?? AppConfig.selfSignup;
  // 既有明細可能已經入庫，修改進貨只開放替「原本完全沒品項」的單補登。
  bool get _review => _receive && _itemsLoaded && !_hadItems;
  /// 掌燈：修改已經有品項的單，改了金額也要看得到跟品項差多少（實測 2026-12-30 A04：存好才看得到）
  ({double entered, double items, double diff})? get _difference =>
      _review || (AppConfig.selfSignup && widget.editing != null && _itemsLoaded && _hadItems)
          ? purchaseDifference(withoutDiffLine(_items), _amount.text)
          : null;

  void _fillItemsTotal(double total) => setState(() {
        _amount.text = total == total.roundToDouble() ? total.toStringAsFixed(0) : total.toStringAsFixed(2);
        _photoAmount = null;
        _amountErr = null;
      });

  /// 自己打的金額跟品項差很多：存之前先問。回 true＝就是這個金額，接著存。
  /// 照片讀到的總額不問（單子長、品項沒讀全很常見，差多少已經寫在按鈕上面）；原本就差這麼多、沒改金額的也不問
  Future<bool> _farOffOk(double raw) async {
    final d = _difference;
    final fromPhoto = _photoAmount != null && _amount.text == _photoAmount;
    if (!purchaseFarOff(d) || fromPhoto || raw == widget.editing?.amount.abs()) return true;
    final r = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('金額是不是打錯了？'),
        content: Text('打的是 ${ntdExact(d!.entered)}，品項加起來是 ${ntdExact(d.items)}，${d.diff > 0 ? '多' : '少'}了 ${ntdExact(d.diff.abs())}。',
            style: const TextStyle(height: 1.5)),
        actions: [
          TextButton(key: const Key('purchase-far-ok'), onPressed: () => Navigator.pop(c, 'ok'), child: const Text('就是這個金額')),
          FilledButton(key: const Key('purchase-far-items'), onPressed: () => Navigator.pop(c, 'items'), child: Text('改成 ${ntdExact(d.items)}')),
        ],
      ),
    );
    if (r == 'items' && mounted) _fillItemsTotal(d!.items);
    return r == 'ok' && mounted;
  }

  void _discardAutoItems() {
    // 已手動改過一行時，其他沒有改的辨識結果仍應該跟舊照片一起撤回。
    _items = _itemsTouched ? _items.where((it) => it.editedInReview).toList() : [];
    _itemsTouched = _items.isNotEmpty;
  }
  final _reviewKey = GlobalKey();
  late final String? _openedBy;
  late final String _openedStore;
  bool get _sameSession {
    if (!mounted) return false;
    final app = AppScope.of(context);
    return _openedBy == app.repo.currentUserId &&
        _openedStore == widget.membership.storeId &&
        (app.current == null || app.current!.storeId == _openedStore);
  }

  List<CostCategory> _cats = [];
  bool _itemsLoaded = true; // 修改時：讀得到原本的明細才能改（讀不到就不動明細）
  bool _reading = false; // 正在辨識照片
  int _readSeq = 0; // 換照片時丟掉舊的辨識結果
  String? _readMsg; // 辨識結果說明（帶入了什麼、要注意什麼）
  bool _readFailed = false;
  bool _dateTouched = false; // 自己選過日期：辨識結果不蓋掉（Codex 審查）
  // 照片帶入的欄位（移除照片時，之後沒改過的一起清掉；試用報告 2026-12-02）
  String? _photoVendor, _photoSlipNo, _photoAmount, _photoCategory;
  DateTime? _photoDate, _dateBeforePhoto;
  late Future<(List<CostCategory>, List<Supplier>)> _future;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _openedBy = AppScope.of(context).repo.currentUserId;
    _openedStore = widget.membership.storeId;
    _draftKey = '${_openedBy ?? ''}|$_openedStore';
    // 補登的草稿和日常新增分開，也不能帶到另一期或另一張單。
    if (_fromCheck) {
      _draftKey += '|check|${[
        widget.initialLineId ?? '',
        widget.initialVendor!,
        widget.initialSlipNo ?? '',
        widget.initialDate?.toIso8601String() ?? '',
        widget.initialAmount?.toString() ?? '',
      ].map(Uri.encodeComponent).join('|')}';
    } else if (widget.forVendor case (final vendor, final month)?) {
      _draftKey += '|vendor|${Uri.encodeComponent(vendor)}|${month.year}-${month.month}';
    }
    _future = _load();
  }

  void _fillForVendor() {
    final (vendor, month) = widget.forVendor!;
    _vendor.text = vendor;
    // 今天不在那一期：放最後一天（月底，或廠商的結帳日），忘了改也不會記到別期的帳
    final p = billPeriod(month, widget.vendorBillFrom, widget.vendorBillTo);
    if (_date!.isBefore(p.from) || _date!.isAfter(p.to)) _date = p.to;
  }

  void _fillCheckDraft() {
    _vendor.text = widget.initialVendor!.trim();
    _slipNo.text = widget.initialSlipNo?.trim() ?? '';
    final amount = widget.initialAmount;
    if (amount != null) {
      _amount.text = amount.abs().toStringAsFixed(2).replaceFirst(RegExp(r'\.00$'), '');
      _isReturn = amount < 0;
    }
    if (widget.initialDate != null) {
      _date = widget.initialDate;
      _dateTouched = true;
    }
  }

  Future<(List<CostCategory>, List<Supplier>)> _load() async {
    final repo = AppScope.of(context).repo;
    final id = widget.membership.storeId;
    final r = await Future.wait(
        [repo.costCategories(), repo.suppliers(id), repo.businessDate(id)]);
    _rules = await VendorRules.load(repo, id, widget.membership.storeName);
    if (AppConfig.selfSignup) {
      try {
        _hints = await repo.vendorHints(id);
      } catch (_) {} // 提示讀不到不影響新增
    }
    final e = widget.editing;
    if (e != null && _category == null) {
      // 清單讀到的修改時間：跟表單帶入的內容是同一次讀的；存的時候比，之後被別人改過就不存（GPT CR-AC-04、Codex P2）
      _openedAt = e.updatedAtRaw;
      _date = e.purchaseDate;
      _category = e.categoryCode;
      _vendor.text = e.supplierName ?? '';
      _slipNo.text = e.vendorSlipNo ?? '';
      _amount.text = e.amount.abs() == e.amount.abs().roundToDouble()
          ? e.amount.abs().toInt().toString()
          : e.amount.abs().toString();
      _isReturn = e.amount < 0;
      _paidBy = e.paidBy;
      _memo.text = e.memo ?? '';
    }
    _date ??= r[2] as DateTime;
    // 顯示合併（0047／0048）：舊類別對應到新類別（例：月結酒商、德哥 → 酒水），自動帶入預設廠商用
    _displayAs = {
      for (final c in r[0] as List<CostCategory>)
        if (c.displayAs != null) c.code: c.displayAs!
    };
    // 常用廠商提示已移除（老闆 2026-10-13）；改成月結廠商可從日報表廠商名單選、填表人可從成員名單選
    try {
      _members = await repo.memberNames(id);
    } catch (_) {} // 名單讀不到不影響新增
    try {
      _monthlyVendors =
          await _recentMonthlyVendors(repo, id, _rules, r[2] as DateTime,
              categories: AppConfig.selfSignup ? _vendorCats : null);
    } catch (_) {} // 讀不到時清單只剩「手動新增廠商」
    _sups = r[1] as List<Supplier>;
    if (AppConfig.selfSignup && widget.membership.role == Role.owner) {
      try {
        if (e != null) {
          _inputStart = await repo.purchaseInputInvoice(e.id);
          _inputInvoice = _inputStart ?? false;
          _inputShown = _inputStart != null; // 讀不到就不顯示（存的時候也不動）
        } else {
          _inputByVendor = await repo.inputInvoiceByVendor(id);
          _inputShown = true;
        }
      } catch (_) {} // 讀不到不影響新增
    }
    if (AppConfig.selfSignup) await _loadCash(repo, id, e);
    // ops 0165：只留這家店的類別（兩家店都有身分的人讀得到兩家的類別，同名的「酒水」不能混在一起）
    _cats = categoriesOfStore(
        r[0] as List<CostCategory>, id, widget.membership.storeName);
    if (AppConfig.selfSignup) unawaited(_loadKnownItems(repo));
    if (e != null) {
      try {
        _items = withoutDiffLine(await repo.purchaseItems(e.id));
        _hadItems = _items.isNotEmpty;
      } catch (_) {
        _itemsLoaded = false;
      }
    }
    // 填表人預設帶入自己的名字（可以改成請款人）
    if (_memo.text.isEmpty && e == null)
      _memo.text = widget.membership.displayName;
    final d = e == null ? _drafts[_draftKey] : null;
    if (d != null) {
      _requestId = d.requestId;
      _photoRequestId = d.photoRequestId;
      _paidBy = d.paidBy;
      _date = d.date ?? _date;
      _dateTouched = d.dateTouched;
      _category = d.category;
      _vendor.text = d.vendor;
      _slipNo.text = d.slipNo;
      _photoSlipNo = d.photoSlipNo;
      _photoVendor = d.photoVendor;
      _photoAmount = d.photoAmount;
      _photoCategory = d.photoCategory;
      _photoDate = d.photoDate;
      _dateBeforePhoto = d.dateBeforePhoto;
      _itemsTouched = d.itemsTouched;
      _amount.text = d.amount;
      _isReturn = d.isReturn;
      _memo.text = d.memo;
      _photo = d.photo;
      _noReceipt = d.noReceipt;
      _inputInvoice = d.inputInvoice;
      _inputTouched = d.inputTouched;
      _cash = d.cash ?? _cash;
      _items = d.items;
      _restored = true;
    } else if (_fromCheck) {
      _fillCheckDraft();
    } else if (e == null && widget.forVendor != null) {
      _fillForVendor();
    }
    _ready = true;
    _inputFromVendor();
    _vendor.addListener(_inputFromVendor);
    _start = _snap();
    final photo = widget.initialPhoto;
    if (photo != null && !_restored && e == null && !_fromCheck) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_sameSession && !storeReadOnly(context) && _photo == null && !_saving && !_saved) {
          _usePhoto(photo);
        }
      });
    }
    return (_cats, r[1] as List<Supplier>);
  }

  final _vendorFocus = FocusNode();

  /// 這個類別的常用廠商（依合併後類別比對；來源類別、畫面上選的類別兩層的排除都看），最多 6 個
  List<String> _hintsFor(String? category) {
    final h = _hints;
    if (h == null || category == null) return const [];
    final petty = _paidBy == 'petty_cash';
    return vendorHintsForCategory(
        petty ? h.petty : h.vendor, _rules, _displayAs, category,
        petty: petty, sourceHidden: (c) => _sourceHidden(c, _paidBy));
  }

  Widget _hintChips() {
    final list = _hintsFor(_category);
    if (list.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('常用廠商',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            for (final n in list)
              ActionChip(
                label: Text(n),
                onPressed: () => setState(() => _vendor.text = n),
              ),
          ]),
    );
  }

  String _snap() => [
        _paidBy,
        _date?.toIso8601String(),
        _category,
        _vendor.text.trim(),
        _slipNo.text.trim(),
        _amount.text.trim(),
        _isReturn,
        _memo.text.trim(),
        _photo?.length,
        _noReceipt,
        _inputInvoice,
        _cash.from.key,
        _cash.personId,
        for (final i in _items)
          '${i.name}|${i.qty}|${i.unit}|${i.unitPrice}|${i.productId}|${i.stockQty}',
      ].join('\u0001');

  /// 新增：填了照片、金額或廠商（跟留草稿同一個條件）；修改：跟打開時不一樣
  bool get _dirty => !_ready || _saved
      ? false
      : widget.editing == null
          ? _photo != null ||
              _items.isNotEmpty ||
              _slipNo.text.trim().isNotEmpty ||
              _amount.text.trim().isNotEmpty ||
              _vendor.text.trim().isNotEmpty
          : _start != null && _snap() != _start;

  Future<void> _onBack() async {
    if (!_dirty) {
      Navigator.pop(context, !_fromCheck);
      return;
    }
    if (widget.editing != null) {
      if (await confirmDiscard(context) && mounted)
        Navigator.pop(context, true);
      return;
    }
    final pick = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('還沒儲存，要離開嗎？'),
        content: Text(_fromCheck
            ? '可以先留著，下次從核對頁補登這張單會帶回剛剛填的。'
            : '可以先留著，下次按「新增進貨」會帶回剛剛填的。'),
        actions: [
          TextButton(
              key: const Key('purchase-leave-stay'),
              onPressed: () => Navigator.pop(c),
              child: const Text('留下來')),
          TextButton(
              key: const Key('purchase-leave-drop'),
              onPressed: () => Navigator.pop(c, 'drop'),
              child: const Text('不要了')),
          FilledButton(
              key: const Key('purchase-leave-keep'),
              onPressed: () => Navigator.pop(c, 'keep'),
              child: const Text('先留著')),
        ],
      ),
    );
    if (pick == null || !mounted) return;
    if (pick == 'drop') _discard = true;
    // 補登退出或只留草稿，不能回報成已經入帳。
    Navigator.pop(context, !_fromCheck);
  }

  void _clearDraft() {
    _drafts.remove(_draftKey);
    setState(() {
      _restored = false;
      _requestId = const Uuid().v4();
      _photoRequestId = null;
      _paidBy = 'vendor';
      _dateTouched = false;
      _category = null;
      _vendor.clear();
      _slipNo.clear();
      _photoSlipNo = null;
      _amount.clear();
      _isReturn = false;
      _memo.text = widget.membership.displayName;
      _photo = null;
      _noReceipt = false;
      _items = [];
      _itemsTouched = false;
      _readSeq++;
      _reading = false;
      _readMsg = null;
      _photoVendor = _photoAmount = _photoCategory = null;
      _photoDate = _dateBeforePhoto = null;
      _date = bizToday(); // 日期回到今天的營業日
      // 進項發票也回到沒手動勾的樣子，下一張照它自己的廠商帶（Codex P2）
      _inputInvoice = false;
      _inputTouched = false;
      _cash = _cashPref;
      _cashErr = null;
      if (_fromCheck) _fillCheckDraft();
      if (widget.forVendor != null) _fillForVendor();
    });
  }

  @override
  void dispose() {
    // 新增到一半（有照片、金額或廠商）就離開：留著，下次帶回
    if (widget.editing == null && !_saved && _ready) {
      final has = !_discard &&
          (_photo != null ||
              _items.isNotEmpty ||
              _slipNo.text.trim().isNotEmpty ||
              _amount.text.trim().isNotEmpty ||
              _vendor.text.trim().isNotEmpty);
      if (has) {
        _drafts[_draftKey] = _PurchaseDraft(
            requestId: _requestId,
            photoRequestId: _photoRequestId,
            paidBy: _paidBy,
            date: _date,
            dateTouched: _dateTouched,
            category: _category,
            vendor: _vendor.text,
            slipNo: _slipNo.text,
            photoSlipNo: _photoSlipNo,
            photoVendor: _photoVendor,
            photoAmount: _photoAmount,
            photoCategory: _photoCategory,
            photoDate: _photoDate,
            dateBeforePhoto: _dateBeforePhoto,
            itemsTouched: _itemsTouched,
            amount: _amount.text,
            isReturn: _isReturn,
            memo: _memo.text,
            photo: _photo,
            noReceipt: _noReceipt,
            items: _items,
            inputInvoice: _inputInvoice,
            inputTouched: _inputTouched,
            cash: _cash);
      } else {
        _drafts.remove(_draftKey);
      }
    }
    _amount.dispose();
    _memo.dispose();
    _vendor.removeListener(_inputFromVendor);
    _vendor.dispose();
    _slipNo.dispose();
    _vendorFocus.dispose();
    super.dispose();
  }

  /// 本月＋前兩個月的月結廠商（名稱照進貨區塊的合併規則），依出現筆數多到少。
  /// 老闆 2026-10-29：只列月結廠商，零用金的店家不要列入：
  /// - 只算付款方式＝月結廠商的進貨
  /// - 日報表 8 月以前是舊格式（零用金買的東西也記在月結那幾欄，例：上白糖、咖啡豆、花），匯入的舊月份不算
  /// - 同一段時間在零用金出現得比月結多（或一樣多）的名字（例：全聯）也排除；兩邊都有、月結比較多的（例：小郭）保留
  /// - 「廠商資料」裡的月結廠商一律列入（只有老闆、店長讀得到；讀不到就略過）
  static final _newReportFormatFrom = DateTime(2026, 9, 1);
  static Future<List<String>> _recentMonthlyVendors(Repository repo,
      String storeId, VendorRules rules, DateTime today, {Map<String, String>? categories}) async {
    final months = [
      for (var i = 0; i < 3; i++) DateTime(today.year, today.month - i, 1)
    ];
    final lists =
        await Future.wait(months.map((m) => repo.monthPurchases(storeId, m)));
    // 公版：每家最近一次記的類別（選了廠商自動帶入；操作驗收 2026-12-22）
    if (categories != null) {
      final all = [for (final p in lists.expand((l) => l)) if (p.counted) p]
        ..sort((a, b) => a.purchaseDate.compareTo(b.purchaseDate));
      for (final p in all) {
        final n = vendorGroupName(p, rules);
        if (n != '未填廠商') categories[rules.listAlias[n] ?? n] = p.categoryCode;
      }
    }
    final counts = <String, int>{};
    final petty = <String, int>{};
    for (final p in lists.expand((l) => l)) {
      // 已被日報表取代、不計入的 App 暫記不算（2026-10-29：隱城的小郭食材、薯條、布布拉麵就是這樣混進來的）
      if (!p.counted) continue;
      final n = vendorGroupName(p, rules);
      if (n == '未填廠商') continue;
      if (p.paidBy == 'petty_cash') {
        petty[n] = (petty[n] ?? 0) + 1;
        continue;
      }
      if (p.paidBy != 'vendor') continue;
      if (p.source == 'import' && p.purchaseDate.isBefore(_newReportFormatFrom))
        continue;
      final m = rules.listAlias[n] ?? n;
      counts[m] = (counts[m] ?? 0) + 1;
    }
    counts.removeWhere((v, c) {
      final inPetty = petty.entries
          .where((x) =>
              x.key == v || x.key.startsWith('$v ') || x.key.startsWith('$v.'))
          .fold<int>(0, (a, x) => a + x.value);
      return inPetty > 0 && inPetty >= c;
    });
    final e = counts.entries.toList()
      ..sort((a, b) => b.value != a.value
          ? b.value.compareTo(a.value)
          : a.key.compareTo(b.key));
    final out = [for (final x in e) x.key];
    try {
      for (final c in await repo.vendorContacts(storeId)) {
        if (c.kind != 'monthly') continue;
        final raw = normalizeVendorName(c.name, rules);
        // 清單改名也套到廠商資料帶進來的名字，免得同一家出現新舊兩個名字（Codex 第四輪）
        final n = raw == null ? null : (rules.listAlias[raw] ?? raw);
        if (n != null && !out.contains(n)) out.add(n);
      }
    } catch (_) {} // 正職、兼職讀不到廠商資料
    // 這家店的廠商名稱設定：不顯示、一定列出（0166；以前寫在 config.dart vendorListRemove／vendorListAdd）
    out.removeWhere(rules.listHide.contains);
    for (final n in rules.listAdd) {
      if (!out.contains(n)) out.add(n);
    }
    return out;
  }

  /// 月結廠商：從清單選；清單最下面「手動新增廠商」可以自己輸入（老闆 2026-10-29）
  /// 選好廠商：公版類別還空著時，照這家上次的帶入（同一家幾乎都同一類；操作驗收 2026-12-22）
  void _useVendor(String name) => setState(() {
        _vendor.text = name;
        if (!AppConfig.selfSignup || _category != null) return;
        final last = _vendorCats[name.trim()];
        final code = last == null ? null : (_displayAs[last] ?? last);
        if (code == null || _hiddenCats.contains(code)) return;
        if (_cats.any((c) => c.code == code && c.selectable)) {
          _category = code;
          _catErr = null;
        }
      });

  /// 公版的月結進貨：先選廠商、再選類別（選了廠商類別就帶好了）；其他照舊先類別
  List<Widget> _vendorAndCategory({required List<Widget> category, required List<Widget> vendor}) {
    final vendorFirst = AppConfig.selfSignup && _paidBy == 'vendor';
    return [
      ...(vendorFirst ? vendor : category),
      const SizedBox(height: 12),
      ...(vendorFirst ? category : vendor),
    ];
  }

  Future<void> _pickMonthlyVendor() async {
    FocusScope.of(context).unfocus();
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _NamePicker(
        title: '選擇廠商',
        note: '近三個月的月結廠商，常用優先',
        names: _monthlyVendors,
        addLabel: '手動新增廠商',
      ),
    );
    if (picked == null || !mounted) return;
    if (picked.startsWith(_NamePicker.addSentinel)) {
      final typed = picked.substring(_NamePicker.addSentinel.length).trim();
      // 公版：搜尋找不到時那一列直接寫「新增『XX』」，點了就用，不再跳視窗（第五份報告 U21）
      // 超過 60 字（資料庫的上限）照舊跳視窗，在視窗裡說原因（程式審查 2026-12-08）
      if (AppConfig.selfSignup && typed.isNotEmpty && typed.length <= 60) {
        _useVendor(typed);
        return;
      }
      final name = await _askVendorName(typed);
      if (name != null && mounted) _useVendor(name);
      return;
    }
    _useVendor(picked);
  }

  Future<String?> _askVendorName(String initial) async {
    final ctrl = TextEditingController(text: initial);
    // 沒填就按確定：留在視窗裡說原因（試用報告 2026-12-04）
    String? err;
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        void done() {
          final v = ctrl.text.trim();
          if (v.isEmpty) return set(() => err = '請填廠商名稱');
          Navigator.pop(ctx, v);
        }

        return AlertDialog(
          title: const Text('手動新增廠商'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            maxLength: 60,
            onChanged: (_) => err == null ? null : set(() => err = null),
            decoration: InputDecoration(labelText: '廠商名稱', errorText: err),
            onSubmitted: (_) => done(),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(onPressed: done, child: const Text('確定')),
          ],
        );
      }),
    );
    return (r == null || r.isEmpty) ? null : r;
  }

  Widget _monthlyVendorField() {
    final name = _vendor.text.trim();
    return InkWell(
      key: _vendorKey,
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: _saving ? null : _pickMonthlyVendor,
      child: InputDecorator(
        isEmpty: name.isEmpty,
        decoration: InputDecoration(
          labelText: '廠商名稱',
          hintText: '選擇廠商',
          errorText: name.isEmpty ? _vendorErr : null,
          suffixIcon: name.isEmpty
              ? const Icon(Icons.arrow_drop_down)
              : IconButton(
                  tooltip: '清除',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _vendor.clear()),
                ),
        ),
        child: Text(name, style: const TextStyle(fontSize: AppType.body)),
      ),
    );
  }

  /// 從清單選一個名字填進欄位（可搜尋）
  Future<void> _pick(String title, String note, List<String> names,
      TextEditingController target) async {
    FocusScope.of(context).unfocus();
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _NamePicker(title: title, note: note, names: names),
    );
    if (picked != null && mounted) setState(() => target.text = picked);
  }

  /// 拍照／選照片 → 自動辨識送貨單（0087，老闆 2026-11-01 改：推翻 10/14「金額一律手動輸入」）：
  /// 帶入廠商、日期、金額、類別、品項，店員核對後才存。fromLibrary＝true 從手機相簿選（老闆 2026-11-01）
  Future<void> _pickPhoto({bool fromLibrary = false}) async {
    String? photo;
    try {
      photo = await (widget.selectPhoto?.call(fromLibrary) ??
          pickSlipImage(fromLibrary: fromLibrary));
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return;
    }
    if (photo == null || !mounted || _saving || _saved || !_sameSession) return;
    await _usePhoto(photo);
  }

  Future<void> _usePhoto(String photo) async {
    setState(() {
      // 相機取消不改表單。拿到下一張時先撤回前一張的自動值，即使後續辨識失敗也不能混單。
      if (_photo != null) _undoPhotoFill();
      _discardAutoItems();
      _noReceipt = false;
      _photoErr = null;
      _photoRequestId = const Uuid().v4();
      _photo = photo;
    });
    await _readSlip(photo);
  }

  Future<void> _readSlip(String photo) async {
    final seq = ++_readSeq;
    setState(() {
      _reading = true;
      _readMsg = null;
      _readFailed = false;
    });
    try {
      final r = await AppScope.of(context)
          .repo
          .readSlip(widget.membership.storeId, photo);
      if (!mounted || seq != _readSeq || !_sameSession) return;
      await _applyReading(r, seq);
    } catch (e) {
      if (!mounted || seq != _readSeq) return;
      setState(() {
        _readFailed = true;
        _readMsg = friendlyError(e);
      });
    } finally {
      if (mounted && seq == _readSeq) setState(() => _reading = false);
    }
  }

  /// 自己填過的資料和新照片不一致時才詢問。月結補登的來源資料仍須依原單核對。
  Future<void> _applyReading(SlipReading r, int seq) async {
    final filled = <String>[];
    final vendor = (r.vendor ?? '').trim().isEmpty ? null : _matchVendor(r.vendor!);
    final cat = r.category == null ? null : _categoryFor(r.category!);
    final total = double.tryParse(_amount.text.replaceAll(',', ''));
    final now = DateTime.now();
    final date = r.date;
    final validDate = date != null && !date.isBefore(DateTime(now.year, now.month - 2)) &&
        !date.isAfter(DateTime(now.year, now.month + 2, 0));
    final differentVendor = !_fromCheck && vendor != null && vendor.isNotEmpty &&
        _vendor.text.trim().isNotEmpty && _vendor.text.trim() != vendor;
    final differentNumber = !_fromCheck && r.vendorSlipNo != null &&
        _slipNo.text.trim().isNotEmpty && _slipNo.text.trim() != r.vendorSlipNo;
    final differentAmount = !_fromCheck && total != null && (r.total ?? 0) > 0 && total != r.total;
    final differentDate = !_fromCheck && validDate && _dateTouched && _date != null && !isSameDay(_date!, date);
    final differentCat = cat != null && _category != null && _category != cat;
    final changes = [
      if (differentVendor) '廠商　${_vendor.text} → $vendor',
      if (differentNumber) '單號　${_slipNo.text} → ${r.vendorSlipNo}',
      if (differentAmount) '金額　${ntdExact(total)} → ${ntdExact(r.total!)}',
      if (differentDate) '日期　${dateText(_date!)} → ${dateText(date)}',
      if (differentCat) '類別　改用${r.category}',
      if (_itemsTouched) '手動調整的品項共 ${_items.length} 項，改用照片後剩 ${r.items.length} 項',
    ];
    var replace = false;
    if (changes.isNotEmpty) {
      // 辨識已結束，現在由對話框等使用者選擇，背景不再顯示讀取動畫。
      setState(() => _reading = false);
      replace = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('這些欄位要改用照片的內容嗎？'),
          content: SingleChildScrollView(child: Text(changes.join('\n'))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('保留手動內容')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('改用照片內容')),
          ],
        ),
      ) == true;
      if (!mounted || seq != _readSeq || !_sameSession) return;
    }
    if (_asksQuotes && r.items.isNotEmpty) (_quoteBook ??= QuoteBook.load(AppScope.of(context).repo, widget.membership)).ignore();
    setState(() {
      if (replace) {
        if (differentVendor) _vendor.clear();
        if (differentNumber) _slipNo.clear();
        if (differentAmount) _amount.clear();
        if (differentDate) _dateTouched = false;
        if (differentCat) _category = null;
        _itemsTouched = false;
      }
      if (!_itemsTouched) _items = withoutDiffLine(r.items);
      if (vendor != null && _vendor.text.trim().isEmpty) {
        _vendor.text = vendor;
        _photoVendor = _vendor.text;
        filled.add('廠商');
      }
      String? slipNote;
      if (r.vendorSlipNo != null) {
        if (_slipNo.text.trim().isEmpty) {
          _slipNo.text = r.vendorSlipNo!;
          _photoSlipNo = r.vendorSlipNo;
          filled.add('銷貨單號');
        } else if (_slipNo.text.trim() != r.vendorSlipNo) {
          slipNote = '照片上的單號是 ${r.vendorSlipNo}，跟已填的不同，請確認。';
        }
      }
      if (r.total != null && r.total! > 0 && _amount.text.trim().isEmpty) {
        _amount.text = r.total! == r.total!.roundToDouble()
            ? r.total!.toInt().toString()
            : r.total!.toStringAsFixed(2);
        _photoAmount = _amount.text;
        filled.add('金額');
      }
      final d = r.date;
      String? dateNote;
      if (d != null && _date != null && _dateTouched && !isSameDay(d, _date!)) {
        dateNote = '單據日期是 ${d.month}/${d.day}，跟你選的進貨日期不同，請確認。';
      } else if (d != null && _date != null) {
        if (validDate && !isSameDay(d, _date!)) {
          _dateBeforePhoto ??= _date;
          _date = DateTime(d.year, d.month, d.day);
          _photoDate = _date;
          filled.add('日期');
        }
      }
      if (r.category != null && _category == null) {
        final c = cat;
        if (c != null) {
          _category = c;
          _photoCategory = c;
          filled.add('類別');
          final match = _autoSuppliers(_sups, c, _paidBy);
          if (_vendor.text.trim().isEmpty && match.length == 1) {
            _vendor.text = match.first;
            _photoVendor = match.first;
          }
        }
      }
      _readFailed = !r.demoOnly && r.items.isEmpty && filled.isEmpty && changes.isEmpty;
      _readMsg = [
        if (filled.isNotEmpty)
          '已帶入${filled.join('、')}，請對照單據核對。'
        else if (!_readFailed && !r.demoOnly)
          '欄位都已經填了，沒有更動。',
        if (_itemsTouched)
          '已保留手動調整的品項，請再核對數量和單價。'
        else if (r.items.isNotEmpty)
          AppConfig.selfSignup
              ? '讀到 ${r.items.length} 個品項。'
              : '讀到 ${r.items.length} 個品項的單價，存檔後會更新進貨報價。${_asksQuotes ? '第一次進的，存好會問要不要放。' : ''}',
        if (dateNote != null) dateNote,
        if (slipNote != null) slipNote,
        if (r.notes != null && r.notes!.trim().isNotEmpty) r.notes!.trim(),
        if (_readFailed && (r.notes == null || r.notes!.trim().isEmpty))
          '這張照片讀不出內容，請手動輸入或重拍。',
      ].join('\n');
    });
  }

  /// 移除照片：照片帶入、之後沒改過的欄位一起清掉（試用報告 2026-12-02：移除照片後，讀到的廠商、金額
  /// 還留在表單裡，存檔就記進帳了）。自己改過的欄位不動。
  void _undoPhotoFill() {
    if (_photoVendor != null && _vendor.text == _photoVendor) _vendor.clear();
    if (_photoSlipNo != null && _slipNo.text == _photoSlipNo) _slipNo.clear();
    _photoSlipNo = null;
    if (_photoAmount != null && _amount.text == _photoAmount) _amount.clear();
    if (_photoCategory != null && _category == _photoCategory) _category = null;
    if (!_dateTouched && _photoDate != null &&
        _date != null &&
        isSameDay(_date!, _photoDate!) &&
        _dateBeforePhoto != null) {
      _date = _dateBeforePhoto;
    }
    _photoVendor = _photoAmount = _photoCategory = null;
    _photoDate = _dateBeforePhoto = null;
  }

  /// 讀到的廠商名稱對回月結廠商清單（例：「大倉捷股份有限公司」→「大倉捷」）
  String _matchVendor(String v) {
    final t = v.trim();
    for (final n in [..._monthlyVendors, ..._sups.map((s) => s.name)]) {
      if (n.isNotEmpty &&
          (t == n || t.contains(n) || (n.length >= 2 && n.contains(t))))
        return n;
    }
    return t.length > 60 ? t.substring(0, 60) : t;
  }

  /// 酒水／餐食／雜項 → 這家店、這個付款方式可以選的類別代碼
  String? _categoryFor(String label) {
    final m = widget.membership;
    final ok = _cats.where((c) =>
        c.belongsTo(m.storeId, m.storeName) &&
        c.selectable &&
        !_hiddenCats.contains(c.code));
    return ok.where((c) => c.name == label).firstOrNull?.code ??
        ok.where((c) => c.name.contains(label)).firstOrNull?.code;
  }

  Widget _scanCard(List<Supplier> sups) => SectionCard(
        child: Material(
          type: MaterialType.transparency,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.photo_camera_outlined, color: AppColors.primary),
            const SizedBox(width: 12),
            const Expanded(
              child: Text('拍單自動帶入',
                  style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ]),
          const SizedBox(height: 10),
          // 拍照／從相簿選（老闆 2026-11-01）
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _saving ? null : () => _pickPhoto(),
                icon: const Icon(Icons.photo_camera_outlined, size: 18),
                label: Text(_photo == null ? '拍照' : '重拍'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _saving ? null : () => _pickPhoto(fromLibrary: true),
                icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: Text(_photo == null ? '從相簿選擇' : '改選相簿照片'),
              ),
            ),
          ]),
          if (_reading)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(children: [
                const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('正在讀取送貨單…大約 10～20 秒',
                      style: TextStyle(
                          color: AppColors.primary, fontSize: AppType.small)),
                ),
              ]),
            )
          else if (_readMsg != null)
            Container(
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: (_readFailed ? AppColors.warn : AppColors.good)
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(
                    _readFailed
                        ? Icons.error_outline
                        : Icons.auto_awesome_outlined,
                    size: 16,
                    color: _readFailed ? AppColors.warn : AppColors.good),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(_readMsg!,
                      style: TextStyle(
                          fontSize: AppType.small,
                          height: 1.45,
                          color:
                              _readFailed ? AppColors.warn : AppColors.text)),
                ),
                if (_readFailed && _photo != null)
                  TextButton(
                      onPressed: () => _readSlip(_photo!),
                      child: const Text('再讀一次')),
              ]),
            ),
          if (_photo != null) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Image.memory(dataUrlBytes(_photo!),
                  height: 220, fit: BoxFit.contain),
            ),
            TextButton(
              onPressed: () => setState(() {
                _photo = null;
                _discardAutoItems();
                _readSeq++; // 丟掉還在讀的結果
                _reading = false;
                _readMsg = null;
                _undoPhotoFill();
              }),
              child: const Text('移除照片'),
            ),
          ],
          if (_photo == null)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _noReceipt,
              onChanged: (v) => setState(() {
                _noReceipt = v ?? false;
                if (_noReceipt) _photoErr = null;
              }),
              key: const Key('purchase-manual'),
              title: const Text('無單據手動記帳'),
            ),
          if (_photoErr != null && _photo == null && !_noReceipt)
            FieldNote(_photoErr!),
          if (_inputVisible) _inputInvoiceTile(),
          ]),
        ),
      );

  /// 有進項發票：新增放在拍單那張卡、修改放在金額下面（原本修改時沒有地方可以勾；GPT CR-AC-13）
  Widget _inputInvoiceTile() => CheckboxListTile(
        key: const Key('input-invoice'),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: _inputInvoice,
        onChanged: _saving
            ? null
            : (v) => setState(() {
                  _inputInvoice = v ?? false;
                  _inputTouched = true;
                }),
        title: const Text('有進項發票（可扣營業稅）'),
        subtitle: const Text('限有本店統編的發票',
            style: TextStyle(fontSize: AppType.small)),
      );

  /// 資料庫還沒有零用金、員工先墊（0366 之前）：照舊只問是不是從收銀機拿的
  Widget _drawerTile() => CheckboxListTile(
        key: const Key('from-drawer'),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: _cash.from == CashFrom.drawer,
        onChanged: _saving ? null : (v) => setState(() => _cash = CashSource(v == true ? CashFrom.drawer : CashFrom.other)),
        title: Text(_isReturn ? '退的錢放回收銀機' : '從收銀機拿的錢'),
        subtitle: Text(_isReturn ? '打烊點現金時，應有現金會加上這筆' : '打烊點現金時，應有現金會扣掉這筆，不會變成短收',
            style: const TextStyle(fontSize: AppType.small)),
      );

  /// 補登時讀整個廠商的當期進貨，不受進貨頁筆數上限影響。找不到來源或讀取失敗就先不寫。
  Future<Purchase?> _checkDuplicate(double amount) async {
    final vendor = widget.initialVendor!.trim();
    final date = widget.initialDate;
    final line = widget.initialLineId;
    final original = widget.initialAmount;
    if (date == null || line == null || original == null) {
      throw const VendorCheckException('請回核對頁重新選擇單據。');
    }
    final today = DateTime.now();
    if (date.isBefore(DateTime(2025)) || !date.isBefore(DateTime(today.year, today.month + 2))) {
      throw const VendorCheckException('這張單的日期不在可登記的範圍內，請先確認帳期。');
    }
    final month = widget.billMonth ?? DateTime(date.year, date.month);
    if (_date!.month != date.month || _date!.year != date.year ||
        _paidBy != 'vendor' ||
        (_vendor.text.trim() != vendor && normalizeVendorName(_vendor.text, _rules) != vendor)) {
      throw const VendorCheckException('補登需同一家月結廠商、同一帳期。其他進貨請從進貨頁新增。');
    }
    final initialNo = widget.initialSlipNo?.trim() ?? '';
    if (!isSameDay(_date!, date) || amount != original ||
        (initialNo.isNotEmpty && initialNo != _slipNo.text.trim())) {
      throw const VendorCheckException('補登的日期、金額和單號要與原單相同。有差異請回核對頁確認。');
    }
    final check = await VendorCheckService(
      membership: widget.membership, month: month, repo: AppScope.of(context).repo,
    ).load(vendor);
    if (!currentPurchaseSource(check, line, date, widget.initialSlipNo, (original * 100).round())) {
      throw const VendorCheckException('單據已變更、已核對或鎖帳。請回核對頁確認最新資料。');
    }
    _checkVersion = {
      'vendor': vendor, 'line': line,
      'revision': check.revision, 'snapshot': check.snapshot,
      if (month != DateTime(date.year, date.month)) 'bill_month': DateFormat('yyyy-MM-dd').format(month),
    };
    final row = duplicateCheckPurchase(check, _date!, _slipNo.text.trim(), (amount * 100).round());
    if (row == null) return null;
    return Purchase(id: row.id, purchaseDate: row.day, categoryCode: row.category,
        supplierName: vendor, vendorSlipNo: row.slip, amount: row.cents / 100, paidBy: 'vendor',
        reconciled: false, source: row.source);
  }

  /// 同一天、同付款方式、同金額的 App 進貨（還沒被日報表取代的）；查不到或讀取失敗回傳 null
  Future<Purchase?> _findDuplicate(double amount) async {
    try {
      final list = await AppScope.of(context)
          .repo
          .monthPurchases(widget.membership.storeId, _date!);
      return list
          .where((p) =>
              !p.fromExcel &&
              isSameDay(p.purchaseDate, _date!) &&
              p.paidBy == _paidBy &&
              p.amount == amount)
          .firstOrNull;
    } catch (_) {
      return null;
    }
  }

  // 公版的欄位提示（[_checkInline]）：沒填好的寫在那一欄下面
  String? _catErr, _amountErr, _photoErr;
  final _catKey = GlobalKey(),
      _amountKey = GlobalKey(),
      _photoKey = GlobalKey(),
      _cashFieldKey = GlobalKey(),
      _vendorKey = GlobalKey();

  /// 月結廠商一定要選是哪一家（掌櫃功能測試 #10：沒選也能存，月底對帳找不到是哪一家）；新增時才檢查（舊資料可能沒有廠商）
  bool get _vendorMissing =>
      widget.editing == null &&
      _paidBy == 'vendor' &&
      _vendor.text.trim().isEmpty;
  String? _vendorErr;

  /// 公版：照片（新增時）、類別、金額一次檢查完，全部寫在各自那一欄下面，捲到最上面那個；都沒問題回傳 true
  bool _checkInline(double? raw) {
    setState(() {
      _photoErr = widget.editing == null && _photo == null && !_noReceipt
          ? '請附上單據照片，或勾選「無單據手動記帳」'
          : null;
      _catErr = _category == null ? '請選進貨類別' : null;
      _amountErr = raw == null || raw <= 0 ? '請填大於 0 的金額' : null;
      _vendorErr = _vendorMissing ? '月結廠商要選是哪一家' : null;
      _cashErr = _cashVisible && _cash.from == CashFrom.staff && _cash.personId == null ? '請選是哪一位員工先付的' : null;
    });
    final first = [
      (_photoErr, _photoKey),
      (_cashErr, _cashFieldKey),
      (_catErr, _catKey),
      (_vendorErr, _vendorKey),
      (_amountErr, _amountKey)
    ].where((x) => x.$1 != null).map((x) => x.$2).firstOrNull;
    final ctx = first?.currentContext;
    if (ctx != null)
      Scrollable.ensureVisible(ctx, duration: AppMotion.fast, alignment: 0.15);
    return first == null;
  }

  /// 「海鹽琴酒 3 瓶、橄欖 2 罐」；很多項的只寫前三項
  static String _stockWords(List<PurchaseItem> lines) =>
      '${lines.take(3).map((l) => '${l.name.trim()} ${fmtReceiveQty(l.qty)}${(l.unit ?? '').isEmpty ? '' : ' ${l.unit}'}').join('、')}'
      '${lines.length > 3 ? ' 等 ${lines.length} 項' : ''}';

  /// 進貨改成退貨、退貨改回進貨：原本加進庫存的會被拿掉，要再確認一次。問得到「還有沒確認的」才問
  Future<bool> _flippedPending(String id, bool isReturn) async {
    final e = widget.editing;
    if (!_receive || e == null || (e.amount < 0) == isReturn) return false;
    try {
      final list = await AppScope.of(context).repo.pendingStockPurchases(widget.membership.storeId, _date!);
      return list.any((x) => x.id == id);
    } catch (_) {
      return false; // 問不到不擋：照舊留在庫存頁的「待入庫」
    }
  }

  /// 只有明確選擇只記帳才寫入跳過決定，返回與稍後都保留待辦。
  /// [flipped]：進貨改成退貨、或退貨改回進貨，原本加進庫存的已經拿掉（全店實測 2026-12-30 C08）
  Future<void> _askReceive(String purchaseId, List<PurchaseItem> lines,
      bool isReturn, String vendor, {bool flipped = false}) async {
    final recent = !_date!.isBefore(bizToday().subtract(const Duration(days: 30)));
    final pending = isReturn ? '退貨待扣庫存' : '待入庫';
    final now = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(flipped
            ? (isReturn ? '改成退貨了，要扣庫存嗎？' : '改回進貨了，要加回庫存嗎？')
            : (isReturn ? '退貨已記帳，要扣庫存嗎？' : '進貨已記帳，要入庫嗎？')),
        content: Text(flipped
            ? '${_stockWords(lines)}\n${isReturn ? '原本加進庫存的已經拿掉，退掉的數量還沒扣。' : '還沒加回庫存，確認後才會加。'}'
                '\n\n${recent ? '稍後可到庫存頁的「$pending」繼續。' : '這張已超過 30 天，不會出現在「$pending」，請現在確認。'}'
            : '共 ${lines.length} 項，${isReturn ? '確認後才會扣除庫存。' : '以前入過的會先帶好，確認後才會增加庫存。'}'
            '\n\n${recent ? '稍後可到庫存頁的「$pending」繼續。' : '這張已超過 30 天，不會出現在「$pending」，請現在確認。'}'
            '選「這張只記帳」就不再提醒。'),
        actions: [
          TextButton(
              key: const Key('stock-receive-skip'),
              onPressed: () => Navigator.pop(c, false),
              child: const Text('這張只記帳')),
          if (recent)
            TextButton(
                key: const Key('stock-receive-later'),
                onPressed: () => Navigator.pop(c),
                child: const Text('稍後處理')),
          FilledButton(
              key: const Key('stock-receive-now'),
              onPressed: () => Navigator.pop(c, true),
              child: Text(isReturn ? '現在扣庫存' : '現在入庫')),
        ],
      ),
    );
    if (!mounted) return;
    if (now != true || !_sameSession || storeReadOnly(context)) {
      if (now == false && _sameSession && !storeReadOnly(context)) {
        final done = await skipStockReceive(AppScope.of(context), purchaseId);
        if (!done && mounted && _sameSession) {
          showMessage(context, '已記帳，未能取消「$pending」提醒，請到庫存頁確認。', error: true);
        }
      }
      if (mounted) Navigator.pop(context, true);
      return;
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<bool>(
        builder: (_) => StockReceiveScreen(
          membership: widget.membership,
          purchaseId: purchaseId,
          categoryCode: _category,
          title:
              '${vendor.isEmpty ? '沒寫廠商' : vendor}・${DateFormat('M/d').format(_date!)}',
          hints: [
            for (final it in lines)
              (it.name.trim(), it.hintProductId, it.hintStockQty)
          ],
          afterSave: true,
        ),
      ),
      result: true,
    );
  }

  Future<void> _save() async {
    if (_saving || _saved) return; // 防連按：同一格畫面裡按兩下，按鈕還沒變灰（三份報告 2026-12-04）
    if (!_sameSession) {
      showMessage(context, '店別或登入身分已變更，請回清單重新打開。', error: true);
      return;
    }
    if (storeReadOnly(context)) {
      showReadOnlyNotice(context);
      return;
    }
    final slip = _slipNo.text.trim();
    if (slip.runes.length > 100 || slip.startsWith('待補-') || RegExp(r'[\x00-\x1f\x7f]').hasMatch(slip)) {
      showMessage(context, '請填單據上的完整單號，最多 100 字。不確定可以留空。', error: true);
      return;
    }
    final raw = double.tryParse(_amount.text.replaceAll(',', ''));
    if (AppConfig.selfSignup) {
      // 公版：每一個沒填好的寫在那一欄下面、一次列出來，捲到第一個（試用報告 2026-12-02：底部提示條一次只講一項）
      if (!_checkInline(raw)) return;
    } else {
      if (_category == null) {
        showMessage(context, '請選擇進貨類別', error: true);
        return;
      }
      if (raw == null || raw <= 0) {
        showMessage(context, '請輸入大於 0 的金額', error: true);
        return;
      }
      if (_vendorMissing) {
        showMessage(context, '月結廠商要選是哪一家', error: true);
        return;
      }
      // 新增進貨一定要附照片；沒有照片要勾「缺憑」（老闆 2026-10-12；修改舊資料不檢查）
      if (widget.editing == null && _photo == null && !_noReceipt) {
        showMessage(context, '請附上單據照片，或勾選「無單據手動記帳」', error: true);
        return;
      }
    }
    if (raw == null || raw <= 0) return; // 上面已經擋過（公版寫在欄位下面），這行讓金額確定有值
    if (_reading) {
      showMessage(context, '照片還在讀取中，請稍等', error: true);
      return;
    }
    if (!await _farOffOk(raw)) return;
    if (!mounted) return;
    // 同一天、同付款方式、同金額已經有一筆 App 進貨：先問是不是重複登記（2026-11 查到重複登記的例子）
    // 查的這段時間先把表單鎖住（跟存檔中一樣），不然查到一半又改欄位、又按一次儲存，會存到不一致的內容（Codex 審查）
    if (widget.editing == null) {
      setState(() => _saving = true);
      final Purchase? dup;
      try {
        final amount = _isReturn ? -raw : raw;
        dup = _fromCheck ? await _checkDuplicate(amount) : await _findDuplicate(amount);
      } catch (error) {
        if (mounted) {
          setState(() => _saving = false);
          showMessage(context, error is VendorCheckException ? error.message : '無法檢查是否已登記，請稍後重試。', error: true);
        }
        return;
      }
      if (!mounted) return;
      if (dup case final Purchase duplicate) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('這筆是不是登記過了？'),
            content: Text(_fromCheck
                ? '已有同單號或同日同額的進貨，請先確認是否為同一張單。\n'
                  '${DateFormat('M/d').format(duplicate.purchaseDate)}・${duplicate.vendorSlipNo ?? '未填單號'}・${ntdExact(duplicate.amount)}'
                : '${DateFormat('M/d').format(_date!)} 已經有一筆一樣金額的${_paidBy == 'petty_cash' ? '現金' : '月結'}進貨：\n'
                '「${duplicate.supplierName ?? '沒寫廠商'}」${ntdExact(duplicate.amount)}${(duplicate.memo ?? '').trim().isEmpty ? '' : '（${duplicate.memo!.trim()} 登記）'}'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: const Text('回去看看')),
              FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: const Text('不是同一筆，照樣新增')),
            ],
          ),
        );
        if (!mounted) return;
        if (ok != true) {
          setState(() => _saving = false);
          return;
        }
      }
    }
    if (!_sameSession || storeReadOnly(context)) {
      setState(() => _saving = false);
      showMessage(context, '店別或權限已變更，請回清單重新打開。', error: true);
      return;
    }
    final rows = itemsForSave(_items, raw);
    final name = _vendor.text.trim();
    final known = _sups.where((s) => s.name == name).firstOrNull;
    final app = AppScope.of(context);
    final isReturn = _isReturn;
    // 不動明細（原品項讀不到時）就傳 null；其他情況一律把目前畫面上的明細整份存進去（可能是空清單＝清掉）
    final itemsToSave = widget.editing != null && !_itemsLoaded ? null : rows;
    setState(() => _saving = true);
    try {
      // 主檔＋品項一次存完，全部成功才算（0089 修復）；新增時 clientRequestId 擋重送，
      // 斷線重送會接續存好既有那筆、不會被擋住（0089 修復）
      final savedId = await app.repo.savePurchaseWithItems(
        purchaseId: widget.editing?.id,
        purchase: NewPurchase(
          storeId: widget.membership.storeId,
          purchaseDate: _date!,
          categoryCode: _category!,
          supplierId: known?.id,
          vendorName: known == null && name.isNotEmpty ? name : null,
          vendorSlipNo: slip.isEmpty && widget.editing?.vendorSlipNo == null ? null : slip,
          photoJpeg: widget.editing == null && _photo != null
              ? dataUrlBytes(_photo!)
              : null,
          memo: _memo.text,
          amount: isReturn ? -raw : raw,
          paidBy: _paidBy,
          clientRequestId: _fromCheck
              ? checkPurchaseRequestId(widget.membership.storeId, widget.initialVendor!,
                  widget.initialDate!, widget.initialLineId!)
              : _requestId,
          photoRequestId: _photo == null ? null : _photoRequestId,
          vendorCheck: _fromCheck ? _checkVersion! : null,
          slipDraft: StoreFeatures.ofStore(widget.membership.storeId).vendorSlips,
          slipVendor: name.isEmpty ? null : name,
          noReceipt: _photo == null && _noReceipt,
        ),
        items: itemsToSave,
        negate: isReturn,
        expectedUpdatedAt: _openedAt,
        // 這筆錢從哪裡來（ops 0361、0366）：跟進貨一起存；選月結就把原本的拿掉
        cash: _cashVisible
            ? _cash
            : _cashShown && _cashStart != null && _cashStart!.from != CashFrom.other
                ? const CashSource(CashFrom.other)
                : null,
      );
      markOverviewDataChanged();
      if (itemsToSave != null) app.stockRevision.value++;
      // 有進項發票（ops 0288）：進貨存好之後另外記；沒存到不影響進貨本身
      final inputChanged = widget.editing == null ? _inputInvoice : _inputInvoice != _inputStart;
      if (mounted && _sameSession && _inputVisible && inputChanged) {
        try {
          await app.repo.setPurchaseInputInvoice(savedId, _inputInvoice);
        } catch (e) {
          if (mounted) showMessage(context, '進貨存好了，但「有進項發票」沒存到：${friendlyError(e)}', error: true);
        }
      }
      if (widget.editing == null && _cashVisible) _saveCashPref();
      if (mounted) {
        // 已經入帳，等使用者決定是否入庫時保留防連按鎖，停止儲存動畫。
        setState(() => _saved = true);
        // 只有存好「新增」才清掉填到一半的內容；修改別筆不能把它吃掉（Codex 審查）
        if (widget.editing == null) {
          _drafts.remove(_draftKey);
          widget.onAdded?.call(_date!);
        }
        if (!_sameSession) {
          Navigator.pop(context, true);
          return;
        }
        final feedback = widget.editing != null
            ? '已修改${_shiftDropped ? '，成本算在 ${_costMonth.month} 月' : ''}'
            : _receive && rows.isEmpty
                ? '已記${isReturn ? '退貨' : '進貨'} ${ntdExact(raw)}，未登庫存'
                : '已新增';
        showMessage(context, feedback, top: AppConfig.selfSignup);
        // 公版（0203，老闆 2026-12-06）：照片讀到品項的新進貨，存好馬上問要不要加進庫存（店員逐行確認）
        final stockLines = [
          for (final it in rows)
            if (!isDiffLine(it.name) && !it.toStock) it
        ];
        if (_review && stockLines.isNotEmpty) {
          await _askReceive(savedId, stockLines, isReturn, name);
          return;
        }
        if (stockLines.isNotEmpty && await _flippedPending(savedId, isReturn)) {
          if (mounted) await _askReceive(savedId, stockLines, isReturn, name, flipped: true);
          return;
        }
        if (!mounted) return;
        if (_asksQuotes && !isReturn) {
          await _askQuotes(rows, name);
          if (!mounted) return;
        }
        Navigator.pop(context, true);
      }
    } on StaleWrite catch (st) {
      // 打開之後別人改過這筆（GPT CR-AC-04）：沒存；看最新的＝關掉這頁、清單重讀後再打開
      if (mounted) setState(() => _saving = false);
      if (mounted && await showStaleDialog(context, st, reloadLabel: '關掉重新打開') && mounted) {
        _saved = true;
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false, // 存檔中不能離開（主檔、品項一次存完，不會有存一半的狀態）；填了東西先問
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_saving) _onBack();
        },
        // 存檔中（含存檔前查重複）整張表單不能點、不能改
        child: AbsorbPointer(absorbing: _saving, child: _scaffold(context)),
      );

  Widget _scaffold(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(_fromCheck ? '補登月結進貨' : widget.editing == null ? '新增進貨' : '修改進貨')),
        body: FutureBuilder<(List<CostCategory>, List<Supplier>)>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError)
              return ErrorView(
                  message: friendlyError(snap.error!),
                  onRetry: () => setState(() {
                        _future = _load();
                      }));
            if (!snap.hasData)
              return const Center(child: CircularProgressIndicator());
            final (cats, sups) = snap.data!;
            final diff = _difference;
            return ListView(padding: const EdgeInsets.all(16), children: [
              if (widget.editing != null && !_itemsLoaded)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warn.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Text('品項明細讀取失敗，暫時無法修改金額和退貨狀態。',
                      style: TextStyle(
                          color: AppColors.warn,
                          fontSize: AppType.small,
                          height: 1.45)),
                ),
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_restored)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Row(children: [
                      Expanded(
                        child: Text('已帶回上次還沒存的內容',
                            style: TextStyle(
                                color: AppColors.primary,
                                fontSize: AppType.small)),
                      ),
                      TextButton(
                          onPressed: _saving ? null : _clearDraft,
                          child: const Text('清掉重填')),
                    ]),
                  ),
                // 照片放最上面（2026-11-13）：先拍照，下面的欄位會自動帶入，只要核對
                if (widget.editing == null) ...[
                  KeyedSubtree(key: _photoKey, child: _scanCard(sups)),
                  const SizedBox(height: 16)
                ],
                // 付款方式：先選月結廠商／零用金，下面的類別選項才會對（老闆 2026-10-12）
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                        value: 'vendor',
                        label: Text('月結廠商'),
                        icon: Icon(Icons.storefront)),
                    ButtonSegment(
                        value: 'petty_cash',
                        label: Text('現金'),
                        icon: Icon(Icons.payments_outlined)),
                  ],
                  selected: {_paidBy},
                  onSelectionChanged: _fromCheck || (widget.editing != null &&
                          !widget.membership.isManager)
                      ? null // 付款方式建立後只有老闆、店長能改（資料庫也會擋）
                      : (v) => setState(() {
                            final old = _category;
                            final oldPaid = _paidBy;
                            _paidBy = v.first;
                            // 切換付款方式後，若原本選的類別在新付款方式下不提供，就清掉；
                            // 廠商若是依原類別自動帶入的（例：德哥），一併清掉，不留沒有類別的廠商
                            if (_hiddenCats.contains(old)) {
                              _category = null;
                              final auto = sups
                                  .where((s) => s.defaultCategory == old)
                                  .map((s) => s.name)
                                  .toList();
                              if (auto.length == 1 &&
                                  _vendor.text.trim() == auto.first)
                                _vendor.clear();
                            } else if (old != null) {
                              // 類別保留時，重新比對自動帶入的廠商：原付款方式自動帶入、新付款方式不適用的就清掉，
                              // 再依新付款方式補帶（Codex 審查）
                              final before = _autoSuppliers(sups, old, oldPaid);
                              final after = _autoSuppliers(sups, old, _paidBy);
                              final cur = _vendor.text.trim();
                              if (before.length == 1 &&
                                  cur == before.first &&
                                  !after.contains(cur)) _vendor.clear();
                              if (_vendor.text.trim().isEmpty &&
                                  after.length == 1) _vendor.text = after.first;
                            }
                            // 修改時從月結改成現金：這筆原本沒勾，照上次選的帶（不勾就會變短收）
                            if (_paidBy == 'petty_cash' && oldPaid != 'petty_cash' && widget.editing?.paidBy == 'vendor') _cash = _cashPref;
                            _cashErr = null;
                          }),
                ),
                if (_cashVisible)
                  _cashReady
                      ? CashSourceField(
                          key: _cashFieldKey,
                          value: _cash,
                          people: _cashPeople,
                          isReturn: _isReturn,
                          error: _cashErr,
                          onChanged: _saving || _cash.repaidOn != null
                              ? null
                              : (v) => setState(() {
                                    _cash = v;
                                    _cashErr = null;
                                  }))
                      : Material(type: MaterialType.transparency, child: _drawerTile()),
                const SizedBox(height: 8),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event),
                  title: const Text('進貨日期'),
                  subtitle: Text('${bizCutoffText()}前算前一個營業日',
                      style: const TextStyle(fontSize: AppType.small)),
                  trailing: Text(DateFormat('yyyy/M/d').format(_date!),
                      style: const TextStyle(fontSize: AppType.title)),
                  onTap: () async {
                    final d = await showDatePicker(
                      context: context,
                      initialDate: _date!,
                      firstDate: _fromCheck ? DateTime(_date!.year, _date!.month) : DateTime(2025),
                      // 老闆 2026-10-29：可以登記到下個月底（先記下個月的進貨）
                      lastDate: _fromCheck
                          ? DateTime(_date!.year, _date!.month + 1, 0)
                          : DateTime(DateTime.now().year, DateTime.now().month + 2, 0),
                    );
                    if (d != null) {
                      setState(() {
                        _date = d;
                        _dateTouched = true;
                      });
                    }
                  },
                ),
                if (widget.editing?.nextMonth == true)
                  Text(
                      _shiftDropped
                          ? '日期換了月份，成本也算在 ${_costMonth.month} 月（原本標的「算到下個月」會拿掉）'
                          : '成本算在 ${_costMonth.month} 月（標了「算到下個月」）',
                      key: const Key('purchase-cost-month'),
                      style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.45)),
                const SizedBox(height: 8),
                ..._vendorAndCategory(category: [
                DropdownButtonFormField<String>(
                  key: _catKey,
                  value: _category,
                  isExpanded: true,
                  // 拍照自動帶入類別後就不再顯示提示
                  decoration: InputDecoration(
                      labelText: '進貨類別',
                      errorText: _category == null ? _catErr : null),
                  items: [
                    for (final c in cats.where((c) =>
                        c.belongsTo(widget.membership.storeId,
                            widget.membership.storeName) &&
                        // 依付款方式隱藏、停用的類別（0046）不出現；但正在編輯的那筆既有類別仍保留，避免下拉值不在清單內
                        ((!_hiddenCats.contains(c.code) && c.selectable) ||
                            c.code == _category)))
                      DropdownMenuItem(
                        value: c.code,
                        child: Text(
                          () {
                            // 零用金付款時：部分類別改顯示名稱、不顯示廠商提示（月結廠商維持原樣）
                            final petty = _paidBy == 'petty_cash';
                            final label = (petty
                                    ? AppConfig.pettyCashCategoryLabel[c.code]
                                    : null) ??
                                c.name;
                            // 老闆 2026-10-13：不再顯示常用廠商提示，只有雜項顯示說明
                            final note = AppConfig.categoryNote[c.code];
                            return note == null ? label : '$label（$note）';
                          }(),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() {
                    _category = v;
                    _photoCategory = null;
                    _catErr = null;
                    // 只有一家預設廠商、而且還沒填廠商時自動帶入（例：水果＝德哥）
                    // 依合併後類別比對；零用金時排除「零用金不帶廠商」來源類別的廠商（與提示一致）
                    final match = v == null
                        ? const <String>[]
                        : _autoSuppliers(sups, v, _paidBy);
                    if (_vendor.text.trim().isEmpty && match.length == 1)
                      _vendor.text = match.first;
                  }),
                ),
                // 常用廠商提示（只有公版：照最近半年的進貨＋這家店的廠商名稱設定；點一下帶入廠商）
                if (AppConfig.selfSignup && _vendor.text.trim().isEmpty) _hintChips(),
                ], vendor: [
                if (_paidBy == 'vendor')
                  _monthlyVendorField()
                else
                  RawAutocomplete<String>(
                    textEditingController: _vendor,
                    focusNode: _vendorFocus,
                    optionsBuilder: (v) {
                      final q = v.text.trim();
                      if (q.isEmpty) return const Iterable<String>.empty();
                      return sups
                          .map((s) => s.name)
                          .where((n) => n.contains(q) && n != q)
                          .take(6);
                    },
                    fieldViewBuilder: (context, ctrl, focus, onSubmit) =>
                        TextField(
                      controller: ctrl,
                      focusNode: focus,
                      maxLength: 60,
                      decoration: InputDecoration(
                        labelText: '廠商名稱／品項（選填，自行輸入）',
                        counterText: '',
                      ),
                    ),
                    optionsViewBuilder: (context, onSelected, options) => Align(
                      alignment: Alignment.topLeft,
                      child: Material(
                        color: AppColors.cardHigh,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                              maxHeight: 240, maxWidth: 360),
                          child: ListView(
                              padding: EdgeInsets.zero,
                              shrinkWrap: true,
                              children: [
                                for (final o in options)
                                  ListTile(
                                      dense: true,
                                      title: Text(o),
                                      onTap: () => onSelected(o)),
                              ]),
                        ),
                      ),
                    ),
                  ),
                ]),
                if (_paidBy == 'vendor' || _slipNo.text.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('purchase-vendor-slip-no'),
                    controller: _slipNo,
                    enabled: !_saving,
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (_) => _photoSlipNo = null,
                    decoration: const InputDecoration(
                      labelText: '銷貨單號（選填）',
                      hintText: '照單據填，開頭的 0 要保留',
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                NumberField.money(
                  key: _amountKey,
                  controller: _amount,
                  enabled: widget.editing == null || _itemsLoaded,
                  // 退貨不是打負號（試用報告 2026-12-02：負號會被默默吃掉）
                  negative: '退貨請打開下面的「這是退貨／退單」，金額照樣填正數',
                  decoration: InputDecoration(
                    labelText: '金額（元）',
                    prefixText: '\$ ',
                    helperText: widget.editing != null && !_itemsLoaded
                        ? '品項明細讀不到，金額先鎖住'
                        : null,
                    // 拍照自動帶入金額後就不再顯示提示
                    errorText:
                        (double.tryParse(_amount.text.replaceAll(',', '')) ??
                                    0) >
                                0
                            ? null
                            : _amountErr,
                  ),
                  onChanged: (_) => setState(() {
                    _photoAmount = null;
                    _amountErr = null;
                  }),
                ),
                if (widget.editing != null && _inputVisible) ...[
                  const SizedBox(height: 4),
                  Material(type: MaterialType.transparency, child: _inputInvoiceTile()),
                ],
                if (_review && !_reading) ...[
                  SlipItemsReview(
                    key: _reviewKey,
                    known: _knownItems,
                    items: withoutDiffLine(_items),
                    photo: _photo != null && !_itemsTouched,
                    returning: _isReturn,
                    amount: _amount,
                    enabled: !_saving,
                    onChanged: (v) => setState(() {
                      _items = v;
                      _itemsTouched = true;
                    }),
                  ),
                  if (_items.isEmpty)
                    Text('只填總額會記帳，不會入庫。',
                        style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ],
                // 已經有品項的單：看得到買了什麼（F-06）。品項可能已經入庫，不在這裡改
                if (AppConfig.selfSignup && widget.editing != null && _hadItems) ...[
                  const SizedBox(height: 14),
                  Text('這張單的品項', style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: AppFont.label)),
                  const SizedBox(height: 4),
                  PurchaseItemsView(key: const Key('purchase-items'), items: _items, isReturn: _isReturn),
                  Text('品項不能在這裡改。數量打錯，請刪掉這筆重新登記，入庫的數量會跟著扣回來。',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
                ],
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('這是退貨／退單'),
                  subtitle: const Text('會以負數記錄，沖減當月成本',
                      style: TextStyle(fontSize: AppType.small)),
                  value: _isReturn,
                  onChanged: widget.editing != null && !_itemsLoaded
                      ? null
                      : (v) => setState(() => _isReturn = v),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _memo,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: '填表人／請款人（選填）',
                    suffixIcon: _members.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '選擇成員',
                            icon: const Icon(Icons.person_search_outlined),
                            onPressed: () => _pick(
                                '選擇填表人／請款人', '名單來自員工頁的成員', _members, _memo),
                          ),
                  ),
                ),
                const SizedBox(height: 12),
              ]),
              const SizedBox(height: 16),
              if (diff != null)
                Padding(
                  key: const Key('purchase-difference'),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('單據 ${ntdExact(diff.entered)}・品項 ${ntdExact(diff.items)}'),
                    Text('單據${diff.diff > 0 ? '多' : '少'} ${ntdExact(diff.diff.abs())}，請核對運費、稅或折讓。',
                        style: TextStyle(color: AppColors.warn, fontWeight: FontWeight.w600)),
                    Wrap(children: [
                      TextButton(
                        key: const Key('purchase-fill-items'),
                        onPressed: _saving ? null : () => _fillItemsTotal(diff.items),
                        child: Text('照品項合計填 ${ntdExact(diff.items)}'),
                      ),
                      if (_review)
                        TextButton(
                          onPressed: _saving ? null : () {
                            final ctx = _reviewKey.currentContext;
                            if (ctx != null) Scrollable.ensureVisible(ctx, duration: AppMotion.fast);
                          },
                          child: const Text('回去補品項或改金額'),
                        ),
                    ]),
                  ]),
                ),
              FilledButton(
                key: const Key('purchase-save'),
                onPressed: _saved || _saving || _reading ? null : _save,
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52)),
                child: _saved
                    ? const Text('已儲存')
                    : _saving
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(diff == null ? '儲存' : '列為其他差額並儲存',
                            style: const TextStyle(fontSize: AppType.title)),
              ),
            ]);
          },
        ),
      );
}

bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// 名字選單（月結廠商、填表人／請款人）：上方搜尋、下方清單
class _NamePicker extends StatefulWidget {
  const _NamePicker(
      {required this.title,
      required this.note,
      required this.names,
      this.addLabel});
  final String title;
  final String note;
  final List<String> names;

  /// 有設定時，清單最下面多一列（例：「手動新增廠商」），點了回傳 addSentinel
  final String? addLabel;
  static const addSentinel = '\u0000add';
  @override
  State<_NamePicker> createState() => _NamePickerState();
}

class _NamePickerState extends State<_NamePicker> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final list =
        widget.names.where((n) => _q.isEmpty || n.contains(_q)).toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.7,
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.title,
                  style: const TextStyle(
                      fontSize: AppType.title, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(widget.note,
                  style: TextStyle(
                      fontSize: AppType.small, color: AppColors.muted)),
              const SizedBox(height: 8),
              TextField(
                textAlignVertical: TextAlignVertical.center,
                decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: '搜尋',
                    isDense: true),
                onChanged: (v) => setState(() => _q = v.trim()),
              ),
            ]),
          ),
          Expanded(
            child: list.isEmpty && widget.addLabel == null
                ? Center(
                    child: Text('沒有符合的名字',
                        style: TextStyle(color: AppColors.muted)))
                : ListView.builder(
                    itemCount: list.length + (widget.addLabel == null ? 0 : 1),
                    itemBuilder: (_, i) => i < list.length
                        ? ListTile(
                            title: Text(list[i]),
                            onTap: () => Navigator.of(context).pop(list[i]))
                        : Column(mainAxisSize: MainAxisSize.min, children: [
                            if (list.isNotEmpty) const Divider(height: 1),
                            ListTile(
                              key: const Key('name-picker-add'),
                              leading:
                                  Icon(Icons.add, color: AppColors.primary),
                              // 公版：搜尋打了字就直接寫要新增的名字（第五份報告 U21）
                              title: Text(
                                  AppConfig.selfSignup &&
                                          _q.isNotEmpty &&
                                          !widget.names.contains(_q)
                                      ? '新增「$_q」'
                                      : widget.addLabel!,
                                  style: TextStyle(color: AppColors.primary)),
                              onTap: () => Navigator.of(context).pop(
                                  '${_NamePicker.addSentinel}$_q'), // 帶上搜尋字，當作預設名稱
                            ),
                          ]),
                  ),
          ),
        ]),
      ),
    );
  }
}

/// 這張進貨每一行都記成「不入庫存」（跟加進庫存頁每一行選「不入庫存」同一套：productId、數量都是空的）。
/// 失敗不擋（進貨已經存好了）：留在庫存頁的「待入庫」，之後照樣可以處理
Future<bool> skipStockReceive(AppState app, String purchaseId) async {
  final user = app.repo.currentUserId;
  final store = app.current?.storeId;
  try {
    final lines = await app.repo.stockReceiveLines(purchaseId);
    final send = [
      for (final l in lines)
        if (!l.done) StockReceiveDecision(l.itemId, null, null)
    ];
    if (send.isEmpty) return true;
    if (user != app.repo.currentUserId || store != app.current?.storeId || app.sub.readOnly) return false;
    await app.repo.receiveStock(purchaseId, send);
    app.stockRevision.value++;
    return true;
  } catch (_) {
    return false;
  }
}

/// 進貨頁一次讀回來的資料：記著是哪個月讀的（GPT63U #01）
class _PurchData {
  const _PurchData(this.month, this.all, this.cats, this.last);
  final DateTime month;
  final List<Purchase> all;
  final Map<String, String> cats;
  final DateTime? last;
}
