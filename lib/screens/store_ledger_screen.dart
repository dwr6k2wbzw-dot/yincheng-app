import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/payables.dart';
import '../data/repository.dart';
import '../data/saas_words.dart';
import '../data/vendor_rules.dart';
import '../data/vendor_check_summary.dart';
import '../widgets/vendor_check_link.dart';
import 'vendor_check_screen.dart';
import '../theme.dart';
import '../widgets/salary_confirm.dart';
import '../widgets/common.dart';
import '../widgets/dot_leader.dart';
import 'dashboard_screen.dart';
import 'payables_screen.dart';
import 'payroll_screen.dart';
import 'purchases_screen.dart';
import 'staff_screen.dart';
import '../widgets/read_only.dart';

/// 兩家店下方的「帳務」分頁（老闆 2026-12-08）：原本的進貨分頁改成帳務（進貨併到「進貨與庫存」）。
/// 一次看一個月（一打開是上個月：月初校對、匯上個月的錢）：
///   薪資、月結廠商兩張卡（老闆、店長）：校對完打開開關，那個月的才帶進待匯款（ops 0227）
///   待匯款、其他支出明細（只有老闆；其他支出明細從總覽最下面搬過來）
class StoreLedgerScreen extends StatefulWidget {
  const StoreLedgerScreen({super.key, required this.membership, this.payroll, this.splitPayroll = false});
  final Membership membership;
  /// 調過開關的人（ops 0275）：[splitPayroll] 時薪資照 [payroll]（「薪資」那一塊的身分；null＝關掉），
  /// 不照帳務那一塊的身分（Codex 2026-12-16）
  final Membership? payroll;
  final bool splitPayroll;
  @override
  State<StoreLedgerScreen> createState() => _StoreLedgerScreenState();
}

/// 月結廠商的一個類別（酒水、餐食、雜項…）：底下各家廠商（老闆 2026-12-09：跟進貨頁的月結廠商一樣分類、認廠商）
class _VendorCat {
  final String code, name;
  final List<Purchase> items = [];
  final Map<String, _Vendor> vendors = {};
  double total = 0;
  _VendorCat(this.code, this.name);
  List<_Vendor> get sorted => vendors.values.toList()..sort((a, b) => b.total.compareTo(a.total));
}

/// 月結廠商一家的加總
class _Vendor {
  final String name;
  int count = 0, open = 0; // 幾筆、幾筆還沒核銷
  double total = 0, unpaid = 0;
  _Vendor(this.name);
}

class _LedgerData {
  _LedgerData(this.month, [this.access = '']);

  /// 這份資料是照哪個身分讀的（帳務、薪資那一塊）：開關改了，舊身分讀的資料不留在畫面上（Codex 2026-12-16）
  final String access;

  /// 這份資料是哪個月的（Codex P2：切月時舊資料還在畫面上，開關要寫這份資料的月份，不是剛切過去的）
  final DateTime month;
  Set<String>? confirms; // null＝資料庫還沒更新（不顯示開關）
  PayrollReport? payroll;
  bool payrollHidden = false; // 這個店長看不到薪資（ops 0139）
  List<_VendorCat> vendorCats = const [];
  Map<String, String> categoryNames = const {};
  Map<String, String> displayAs = const {};
  int vendorCount = 0, vendorOpen = 0;
  double vendorTotal = 0;
  List<PayableItem>? payables; // 只有老闆
  VendorCheckSummary progress = VendorCheckSummary.unread;
  Map<String, String> payee = const {};
  bool mergesAvailable = false;
}

class _StoreLedgerScreenState extends State<StoreLedgerScreen> {
  late DateTime _month;
  Future<_LedgerData>? _future;
  final _busy = <String>{};

  Membership get _m => widget.membership;
  String get _sid => _m.storeId;
  bool get _owner => _m.role == Role.owner;
  Membership? get _pm => widget.splitPayroll ? widget.payroll : _m; // 薪資那一塊的身分 // 調過開關的人由分頁傳進帳務那一塊的身分（ops 0275）
  Repository get _repo => AppScope.of(context).repo;
  Membership? get _checkMember => vendorCheckMember(_m, AppScope.of(context).memberships);
  String get _access => '$_sid/${_m.role.name}/${_pm?.role.name}/${_checkMember?.role.name}';
  String? _loadingAccess;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    final m = bizMonth();
    _month = DateTime(m.year, m.month - 1);
    overviewDataChanged.addListener(_onDataChanged);
  }

  @override
  void dispose() {
    overviewDataChanged.removeListener(_onDataChanged);
    super.dispose();
  }

  // 進貨、營收改了（lib/data/data_changes.dart）：帳務在畫面上就重讀，不在就等切回來再讀
  // （Codex P2：在「進貨與庫存」改了月結進貨再切回來，廠商合計還是舊的，開關會照舊數字按下去）
  bool _visible = true, _stale = false;
  void _onDataChanged() {
    if (!mounted || _future == null) return;
    if (_visible) {
      _reload();
    } else {
      _stale = true;
    }
  }

  // 老闆改了帳務、薪資的開關（refreshRoles 換了身分）：照新的身分重讀，不留舊的薪資、應付款（Codex 2026-12-16）
  @override
  void didUpdateWidget(covariant StoreLedgerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_future != null &&
        (oldWidget.membership.storeId != widget.membership.storeId ||
            oldWidget.membership.role != widget.membership.role ||
            oldWidget.membership.perms != widget.membership.perms ||
            oldWidget.payroll?.role != widget.payroll?.role ||
            oldWidget.splitPayroll != widget.splitPayroll)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reload();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_visible && _stale) {
      _stale = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reload();
      });
    }
    _visible = visible;
    if (_future == null || _loadingAccess != _access) _future = _load();
  }

  void _reload() => setState(() {
        _future = _load();
      });

  Future<_LedgerData> _load() async {
    final m = _month, repo = _repo, d = _LedgerData(m, _access);
    _loadingAccess = d.access;
    final generation = ++_generation;
    final pm = _pm, checkMember = _checkMember, sid = _sid, store = _m.storeName;
    final owner = _owner;
    final payrollOk = pm != null &&
        (pm.role == Role.owner || await repo.payrollAccess(sid).catchError((_) => false));
    final r = await Future.wait<dynamic>([
      repo
          .payableConfirms(sid, m)
          .then<Set<String>?>((v) => v, onError: (_) => null),
      if (payrollOk)
        repo
            .payrollReport(sid, m)
            .then<PayrollReport?>((v) => v, onError: (_) => null)
      else
        Future.value(null),
      repo.monthPurchases(sid, m),
      if (owner)
        repo
            .payablesMonth(sid, m)
            .then<List<PayableItem>?>((v) => v, onError: (_) => null)
      else
        Future.value(null),
      readVendorProgress(repo, checkMember, m),
      if (owner && checkMember != null)
        repo.payableVendorMerges(sid).then<List<PayableVendorMerge>?>((v) => v, onError: (_) => null)
      else
        Future.value(const <PayableVendorMerge>[]),
    ]);
    // 類別名稱、舊類別合併（0048）、廠商名稱設定（0166）：跟「進貨與庫存」同一套
    final costCats = await repo.costCategories().then<List<CostCategory>>((v) => v, onError: (_) => const <CostCategory>[]);
    final rules = await VendorRules.load(repo, sid, store);
    d.confirms = r[0] as Set<String>?;
    d.payroll = r[1] as PayrollReport?;
    d.payrollHidden = !payrollOk;
    d.categoryNames = {for (final c in costCats) c.code: c.name};
    d.displayAs = {for (final c in costCats) if (c.displayAs != null) c.code: c.displayAs!};
    final byCat = <String, _VendorCat>{};
    final names = <String>{};
    for (final p in r[2] as List<Purchase>) {
      if (p.paidBy == 'petty_cash' || !p.counted) continue;
      final code = d.displayAs[p.categoryCode] ?? p.categoryCode;
      final cat = byCat.putIfAbsent(code, () => _VendorCat(code, d.categoryNames[code] ?? code))
        ..items.add(p)
        ..total += p.amount;
      final name = vendorGroupName(p, rules);
      names.add(name);
      final v = cat.vendors.putIfAbsent(name, () => _Vendor(name))
        ..count += 1
        ..total += p.amount;
      d.vendorTotal += p.amount;
      if (!p.reconciled) {
        v
          ..open += 1
          ..unpaid += p.amount;
        d.vendorOpen += 1;
      }
    }
    // 整家扣完是負的（只有退貨、二店轉出，例：布布拉麵（二店））＝不用匯，卡片上不列（老闆 2026-12-09）；
    // 待匯款那邊資料庫本來就只列扣完是正的。同一家有進貨也有退貨的照樣列、退貨照扣
    final net = <String, double>{};
    for (final c in byCat.values) {
      for (final v in c.vendors.values) {
        net[v.name] = (net[v.name] ?? 0) + v.total;
      }
    }
    for (final c in byCat.values) {
      c.vendors.removeWhere((name, v) {
        if ((net[name] ?? 0) > 0) return false;
        c.total -= v.total;
        d.vendorTotal -= v.total;
        d.vendorOpen -= v.open;
        names.remove(name);
        return true;
      });
    }
    byCat.removeWhere((_, c) => c.vendors.isEmpty);
    // 類別：酒水 → 餐食 → 雜項（老闆 2026-12-09，categoryOrder）；各類別裡的廠商金額從高到低（_VendorCat.sorted）
    final order = categoryOrder(costCats);
    d.vendorCats = byCat.values.toList()..sort((a, b) => order(a.code, b.code));
    d.vendorCount = names.length;
    d.payables = r[3] as List<PayableItem>?;
    d.mergesAvailable = r[5] != null;
    d.payee = payeeMapFor((r[5] as List<PayableVendorMerge>?) ?? const [], m);
    d.progress = checkMember == null ? VendorCheckSummary.restricted : VendorCheckSummary.fromRows(
      r[4] as List<Map<String, dynamic>>?, d.confirms,
      items: d.payables, payee: d.payee,
    );
    // 第一次打開是上個月；上個月什麼都沒有（新開的店）就改看這個月（實測 12/9：一進來 11 月整頁空的）
    if (_firstLoad && generation == _generation && mounted) {
      _firstLoad = false;
      final empty = (!payrollOk || d.payroll != null) && d.payroll?.status == null && d.vendorCats.isEmpty && (d.payables ?? const []).isEmpty &&
          (r[4] == null || (r[4] as List).isEmpty);
      final now = bizMonth();
      if (empty && m == DateTime(now.year, now.month - 1) && mounted) {
        _month = now;
        return _load();
      }
    }
    return d;
  }

  bool _firstLoad = true;

  void _shift(int n) {
    final next = DateTime(_month.year, _month.month + n);
    if (next.isAfter(bizMonth())) return;
    setState(() {
      _month = next;
      _future = _load();
    });
  }

  Future<void> _openChecks(DateTime month, {String? vendor}) async {
    if (!mounted || month != _month) return;
    final member = _checkMember;
    if (member == null) return;
    final selected = await Navigator.of(context).push(MaterialPageRoute<DateTime>(
      builder: (_) => VendorCheckScreen(
        membership: member, month: month, vendor: vendor, fromPurchaseRow: vendor != null,
      ),
    ));
    if (!mounted || member.storeId != _sid) return;
    if (selected != null) _month = DateTime(selected.year, selected.month);
    _reload();
  }

  Future<void> _setConfirm(DateTime month, String kind, bool on, {String? payrollStatus, int vendorOpen = 0}) async {
    if (_busy.contains(kind)) return;
    final sid = _sid;
    if (on && kind == 'salary') {
      final w = salaryConfirmWarning(payrollStatus, month.month);
      if (w != null && !await askSalaryConfirm(context, w)) return;
      if (!mounted) return;
    }
    if (on && kind == 'vendor' && vendorOpen > 0) {
      if (!await askVendorConfirm(context, vendorOpen, month.month,
          onReview: _checkMember == null ? null : () => _openChecks(month))) return;
      if (!mounted) return;
    }
    if (_sid != sid || month != _month) return;
    setState(() => _busy.add(kind));
    try {
      await _repo.setPayableConfirm(_sid, month, kind, on);
      if (!mounted) return;
      showMessage(
          context,
          kind == 'vendor'
              ? (on ? '${month.month} 月已照進貨合計列款' : '${month.month} 月已取消整月列款')
              : on
              ? '${month.month} 月薪資已列入待匯款'
              : '${month.month} 月薪資已移出待匯款',
          top: true);
    } catch (e) {
      if (mounted) showMessage(context, staleWriteOf(e)?.message ?? friendlyError(e), error: true);
    } finally {
      if (mounted) {
        _busy.remove(kind);
        _reload();
      }
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_LedgerData>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError)
            return ErrorView(
                message: friendlyError(snap.error!), onRetry: _reload);
          // 切月時還留著上個月的資料：當作還在讀，不顯示舊數字、也不能按開關
          final d = snap.data?.month == _month && snap.data?.access == _access ? snap.data : null;
          // 同一個月重讀中（例：從待匯款加完一筆回來）：舊數字先變淡、寫「正在更新」，
          // 不會先說「還沒有要匯的」再跳成「還沒匯 1 筆」（GPT63U #02）
          final updating = snap.connectionState != ConnectionState.done;
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  _monthBar(),
                  if (d == null)
                    const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(child: CircularProgressIndicator()))
                  else
                    UpdatingCover(
                      updating: updating,
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                    _payrollCard(d),
                    const SizedBox(height: 12),
                    _vendorCard(d),
                    if (_owner) ...[
                      const SizedBox(height: 12),
                      _payablesCard(d, updating: updating),
                      const SizedBox(height: 12),
                      Card(
                        margin: _cardMargin,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                          child: DashboardScreen(
                              key: ValueKey(
                                  'exp-$_sid-${_month.year}-${_month.month}'),
                              membership: _m,
                              expensesMonth: _month),
                        ),
                      ),
                    ],
                  ])),
                ]),
          );
        },
      );

  Widget _monthBar() {
    final canNext =
        DateTime(_month.year, _month.month + 1).isAfter(bizMonth()) == false;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: [
        IconButton(
            key: const Key('ledger-prev'),
            tooltip: '上個月',
            onPressed: () => _shift(-1),
            icon: const Icon(Icons.chevron_left)),
        Expanded(
          child: Column(children: [
            Text('${_month.year} 年 ${_month.month} 月',
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            Text(
                '${_month.month} 月的帳，${DateTime(_month.year, _month.month + 1).month} 月付',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
        ),
        IconButton(
            key: const Key('ledger-next'),
            tooltip: '下個月',
            onPressed: canNext ? () => _shift(1) : null,
            icon: const Icon(Icons.chevron_right)),
      ]),
    );
  }

  /// 公版：卡片跟別頁左右對齊（Card 預設內縮 4；驗收 2026-12-22）；兩家店照舊
  static const EdgeInsets? _cardMargin = AppConfig.selfSignup ? EdgeInsets.zero : null;

  /// 「已校對完」開關（資料庫還沒更新時不顯示）
  Widget _confirmSwitch(_LedgerData d, String kind, {bool enabled = true}) {
    if (d.confirms == null) return const SizedBox.shrink();
    if (usesVendorChecks(d.confirms, kind)) return const SizedBox.shrink();
    final on = d.confirms!.contains(kind);
    final label = confirmSwitchTitle(kind, _month.month);
    return ReadOnlyGate(label: label, child: SwitchListTile(
      key: Key('ledger-confirm-$kind'),
      contentPadding: EdgeInsets.zero,
      value: on,
      onChanged: !enabled || _busy.contains(kind) || d.month != _month
          ? null
          : (v) => _setConfirm(d.month, kind, v, payrollStatus: d.payroll?.status, vendorOpen: d.vendorOpen),
      title: Text(label,
          style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(
          kind == 'vendor'
              ? vendorListingHint(on)
              : salaryListingHint(on),
          style: TextStyle(
              color: on ? AppColors.good : AppColors.muted,
              fontSize: AppType.small)),
    ));
  }

  Widget _payrollCard(_LedgerData d) {
    final r = d.payroll;
    final status = d.payrollHidden
        ? '這家店的薪資由老闆處理'
        : r == null
            ? '薪資狀態讀取失敗，請重試'
            : r.status == null
            ? '${_month.month} 月的薪資還沒建立'
            : '${r.status == 'published' ? '已發布給員工' : '草稿（還沒發布）'}・${r.people} 人';
    return Card(
      key: const Key('ledger-payroll'),
      margin: _cardMargin,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.payments_outlined, size: 20),
            const SizedBox(width: 8),
            const Text('薪資',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const Spacer(),
            if (!d.payrollHidden)
              TextButton(
                key: const Key('ledger-open-payroll'),
                onPressed: _openPayroll,
                child: const Text('打開薪資'),
              ),
          ]),
          if (!d.payrollHidden)
            Text(salaryPeriodText(d.month), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          Text(status, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          if (!d.payrollHidden && r == null)
            TextButton(key: const Key('ledger-payroll-retry'), onPressed: _reload, child: const Text('重新讀取薪資')),
          if (_owner && r?.total != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('扣款後實發 ${ntd(r!.total!)}',
                  style: TextStyle(fontSize: AppType.small)),
            ),
          // 公版：薪資還沒建立就沒有東西可以列，先不放開關（空白新店一打開兩個用不到的開關；驗收 2026-12-22）
          if (!d.payrollHidden && r != null && (!AppConfig.selfSignup || r.status != null || (d.confirms?.contains('salary') ?? false)))
            _confirmSwitch(d, 'salary'),
        ]),
      ),
    );
  }

  Future<void> _openPayroll() async {
    final month = _month, access = _access;
    final me = await _repo.attendanceMe(_sid).catchError((_) => null);
    if (!mounted || _month != month || _access != access || _pm == null) return;
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PayrollScreen(
            membership: _pm ?? _m,
            attendanceEnabled: me?.enabled ?? false,
            initialMonth: _month,
            onOpenStaff: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => StaffScreen(membership: _pm ?? _m))))));
    if (mounted) _reload();
  }

  Widget _vendorCard(_LedgerData d) {
    final empty = d.vendorCats.isEmpty;
    // 同一廠商可能橫跨類別。請款是整家當月的金額，僅在首次出現的位置標一次。
    final shown = <String>{};
    final bills = <String, String>{
      for (final v in d.progress.quickAmounts.keys)
        v: d.progress.billLabel(v, d.mergesAvailable ? d.payables : null, d.payee),
    };
    final member = _checkMember;
    return Card(
      key: const Key('ledger-vendor'),
      margin: _cardMargin,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.local_shipping_outlined, size: 20),
            const SizedBox(width: 8),
            const Text('月結廠商',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const Spacer(),
            if (!empty)
              Text(ntd(d.vendorTotal),
                  style: const TextStyle(fontWeight: FontWeight.w600)),
          ]),
          Text(
              empty
                  ? '${_month.month} 月沒有月結的進貨'
                  : '${countText(d.vendorCount)} 家・${d.vendorOpen == 0 ? '進貨單都已核銷' : '${countText(d.vendorOpen)} 筆進貨還沒核銷'}（核銷不代表已匯款）',
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          if (member != null)
            VendorCheckLink(
              key: const Key('ledger-vendor-checks'),
              month: d.month,
              notice: d.progress.notice,
              onTap: () => _openChecks(d.month),
            ),
          for (final c in d.vendorCats) ...[
            const SizedBox(height: 8),
            InkWell(
              key: Key('ledger-vendor-cat-${c.code}'),
              borderRadius: BorderRadius.circular(AppRadius.xs),
              onTap: () async {
                await openVendorCategory(context,
                    membership: member ?? _m.withRole(Role.staff),
                    month: d.month,
                    code: c.code,
                    title: c.name,
                    items: c.items,
                    categoryNames: d.categoryNames,
                    displayAs: d.displayAs);
                // 在明細裡核銷、改過：重讀，開關才照新的數字（Codex P2）
                if (mounted) _reload();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Expanded(
                      child: Text(c.name,
                          style: TextStyle(
                              color: AppColors.primary,
                              fontWeight: FontWeight.w600))),
                  Text(ntd(c.total),
                      style: TextStyle(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w600)),
                  Icon(Icons.chevron_right, size: 18, color: AppColors.muted),
                ]),
              ),
            ),
            for (final v in c.sorted)
              InkWell(
                key: ValueKey('ledger-check-${c.code}-${v.name}'),
                onTap: member == null || v.name == '未填廠商' ? null : () => _openChecks(d.month, vendor: v.name),
                child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 0, 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  LeaderRow(
                    name: Text(v.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: [
                      Text(ntd(v.total), textAlign: TextAlign.right),
                      if (member != null && v.name != '未填廠商')
                        Icon(Icons.chevron_right, size: 18, color: AppColors.muted),
                    ],
                  ),
                  if (bills.containsKey(v.name) && shown.add(v.name))
                    Text(bills[v.name]!, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text('進貨 ${v.count} 筆${v.open > 0 ? sw('・明細未核銷 ${v.open} 筆') : '・明細已核銷'}',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ]),
              )),
          ],
          if (!AppConfig.selfSignup || !empty || (d.confirms?.contains('vendor') ?? false)) _confirmSwitch(d, 'vendor'),
        ]),
      ),
    );
  }

  Widget _payablesCard(_LedgerData d, {bool updating = false}) {
    final items = d.payables;
    final unpaid =
        items?.where((i) => !i.paid).toList() ?? const <PayableItem>[];
    final sum = unpaid.fold(0.0, (a, i) => a + i.amount);
    return Card(
      key: const Key('ledger-payables'),
      margin: _cardMargin,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: () async {
          final accounts = _m;
          final selected = await Navigator.of(context).push(MaterialPageRoute<DateTime>(
              builder: (_) => PayablesScreen(membership: accounts, initialMonth: d.month)));
          if (!mounted || accounts.storeId != _sid) return;
          if (selected != null) _month = DateTime(selected.year, selected.month);
          _reload();
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Row(children: [
            const Icon(Icons.account_balance_outlined, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('待匯款',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                    Text(
                        updating
                            ? '正在更新…'
                            : items == null
                            ? '讀不到待匯款'
                            : items.isEmpty
                                ? '目前還沒有列入的款項'
                                : unpaid.isEmpty
                                ? '清單內的款項已匯'
                                : '還沒匯 ${unpaid.length} 筆・${ntd(sum)}',
                        style: TextStyle(
                            color: AppColors.muted, fontSize: AppType.small)),
                    if (!updating && d.progress.hasWork)
                      Text(d.progress.notice, style: TextStyle(color: AppColors.warn, fontSize: AppType.small))
                    else
                      Text(
                        AppConfig.selfSignup
                            // 公版：每月固定的租金自己列進去（ops 0241，第三輪實測 #9）
                            ? '自動帶入已核對的薪資、月結款與固定租金。'
                            : '自動帶入已核對的薪資與月結款，租金需手動新增。',
                        style: TextStyle(
                            color: AppColors.muted, fontSize: AppType.caption)),
                  ]),
            ),
            const Icon(Icons.chevron_right),
          ]),
        ),
      ),
    );
  }
}
