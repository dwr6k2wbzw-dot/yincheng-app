import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/month_lock.dart';
import '../data/payables.dart';
import '../data/repository.dart';
import '../data/saas_words.dart';
import '../data/serial_writes.dart';
import '../data/tax_period_load.dart';
import '../data/vendor_check_service.dart';
import '../data/vendor_rules.dart';
import '../data/vendor_ticks.dart';
import '../theme.dart';
import '../widgets/follow_biz_day.dart';
import '../widgets/salary_confirm.dart';
import '../widgets/common.dart';
import '../widgets/dot_leader.dart';
import '../widgets/month_lock_bar.dart';
import 'books_report_screen.dart';
import 'dashboard_screen.dart';
import 'payables_screen.dart';
import 'payroll_screen.dart';
import 'petty_cash_screen.dart';
import 'purchases_screen.dart';
import 'staff_advances_screen.dart';
import 'staff_screen.dart';
import 'vendor_bill_screen.dart';
import '../widgets/read_only.dart';

/// 兩家店下方的「帳務」分頁（老闆 2026-12-08）：原本的進貨分頁改成帳務（進貨併到「進貨與庫存」）。
/// 一次看一個月（一打開是上個月：月初校對、匯上個月的錢）：
///   薪資（老闆、店長）：校對完打開開關，那個月的才帶進待匯款（ops 0227）
///   月結廠商（老闆、店長）：每家一個「已核對」勾，勾了就列入待匯款；有問題才點進去（老闆 2026-12-22，ops 0342）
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
  VendorTicks? ticks; // null＝讀不到（或這個人不能核對）

  /// 鎖起來的月份（ops 0366）；null＝資料庫還沒更新，不放按鈕
  Map<DateTime, MonthLock>? locks;
  bool get locked => locks?.containsKey(month) ?? false;

  /// 員工代墊、零用金（ops 0366，只有公版）：不分月份，看現在還欠多少、剩多少；null＝沒有這個功能或看不到
  List<StaffAdvance>? advances;
  PettyCash? petty;

  /// 這家店要自己申報營業稅（公版選了一般營業人）：年度報表多一頁
  bool filesTax = false;

  /// 整家扣完是負的廠商（退貨比進貨多，只有公版列出來；第 6 批 C-28）：不用匯，下個月記得跟他扣
  List<_Vendor> owing = const [], lastOwing = const [];
}

class _StoreLedgerScreenState extends State<StoreLedgerScreen> with FollowBizDay {
  late DateTime _month;
  Future<_LedgerData>? _future;

  Membership get _m => widget.membership;
  String get _sid => _m.storeId;
  bool get _owner => _m.role == Role.owner;
  Membership? get _pm => widget.splitPayroll ? widget.payroll : _m; // 薪資那一塊的身分 // 調過開關的人由分頁傳進帳務那一塊的身分（ops 0275）
  Repository get _repo => AppScope.of(context).repo;
  Membership? get _checkMember {
    final app = AppScope.of(context);
    return vendorCheckMember(_m, app.memberships, seesMoney: (m) => app.canSeeMoney(m, area: 'purchases'));
  }
  /// 看不看得到進貨：看不到的人讀回來是空的，原本寫「12 月沒有月結的進貨」，其實有（A-12）
  /// 只看得到昨天和今天的也算看不到：整月的讀回來是空的（GPT 驗收 RP26-08）
  bool get _seesBuys {
    final app = AppScope.of(context), raw = app.memberships.where((m) => m.storeId == _sid).firstOrNull;
    final m = raw?.inArea('purchases');
    return raw == null || m != null && raw.sees('purchases') && app.readsMonthBuys(m);
  }
  String get _access => '$_sid/${_m.role.name}/${_pm?.role.name}/${_checkMember?.role.name}';
  String? _loadingAccess;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    final m = bizMonth();
    _month = DateTime(m.year, m.month - 1);
    if (_requestedMonth() case final month?) {
      _month = month;
      _firstLoad = false;
    }
    overviewDataChanged.addListener(_onDataChanged);
    ledgerMonthRequest.addListener(_onMonthRequest);
  }

  // App 開著過了換日、到了新的月份：停在「上個月的帳」的，換到新的上個月；自己切到別的月份看的不動
  @override
  void onBizDayChanged(DateTime was, DateTime now) {
    if (_future == null || isMonthOf(was, now) || !isMonthOf(_month, DateTime(was.year, was.month - 1))) return;
    _month = DateTime(now.year, now.month - 1);
    _reload();
  }

  // 點了「月結廠商請重新核對」的通知：切到那個月（ops 0342）
  DateTime? _requestedMonth() {
    final m = ledgerMonthRequest.value;
    if (m == null) return null;
    ledgerMonthRequest.value = null;
    return m.isAfter(bizMonth()) ? null : DateTime(m.year, m.month);
  }

  void _onMonthRequest() {
    if (!mounted) return;
    final month = _requestedMonth();
    if (month == null) return;
    _firstLoad = false;
    setState(() {
      _month = month;
      _future = _load();
    });
  }

  @override
  void dispose() {
    overviewDataChanged.removeListener(_onDataChanged);
    ledgerMonthRequest.removeListener(_onMonthRequest);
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
      repo.billPurchases(sid, m),
      if (owner)
        repo
            .payablesMonth(sid, m)
            .then<List<PayableItem>?>((v) => v, onError: (_) => null)
      else
        Future.value(null),
      _readTicks(repo, checkMember, m),
      repo.monthLocks(sid).then<Map<DateTime, MonthLock>?>((v) => v, onError: (_) => null),
      if (AppConfig.selfSignup && checkMember != null) ...[
        repo.staffAdvances(sid).then<List<StaffAdvance>?>((v) => v, onError: (_) => null),
        repo.pettyCash(sid).then<PettyCash?>((v) => v, onError: (_) => null),
        // 上個月退貨比進貨多的廠商：這個月記得扣
        repo.billPurchases(sid, DateTime(m.year, m.month - 1)).then<List<Purchase>>((v) => v, onError: (_) => const <Purchase>[]),
      ] else ...[
        Future.value(null),
        Future.value(null),
        Future.value(const <Purchase>[]),
      ],
      if (AppConfig.selfSignup && owner) filesSalesTax(repo, sid).then<bool>((v) => v, onError: (_) => false) else Future.value(false),
    ]);
    // 類別名稱、舊類別合併（0048）、廠商名稱設定（0166）：跟「進貨與庫存」同一套
    final costCats = await repo.costCategories().then<List<CostCategory>>((v) => v, onError: (_) => const <CostCategory>[]);
    final rules = await VendorRules.loadFor(repo, sid, store, m); // 打過勾的照打勾時的廠商名字（ops 0229）
    d.ticks = r[4] as VendorTicks?;
    d.confirms = r[0] as Set<String>?;
    d.payroll = r[1] as PayrollReport?;
    d.payrollHidden = !payrollOk;
    d.locks = r[5] as Map<DateTime, MonthLock>?;
    d.advances = r[6] as List<StaffAdvance>?;
    d.petty = r[7] as PettyCash?;
    d.filesTax = r[9] as bool;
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
    if (AppConfig.selfSignup) {
      d.owing = _owing(net);
      d.lastOwing = _owing(_netOf(r[8] as List<Purchase>, rules));
    }
    for (final c in byCat.values) {
      c.vendors.removeWhere((name, v) {
        if ((net[name] ?? 0) > 0 || d.ticks?[name] != null) return false; // 跟別家一起匯的，負的也要核對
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
    // 第一次打開是上個月；上個月什麼都沒有（新開的店）就改看這個月（實測 12/9：一進來 11 月整頁空的）
    if (_firstLoad && generation == _generation && mounted) {
      _firstLoad = false;
      final empty = (!payrollOk || d.payroll != null) && d.payroll?.status == null && d.vendorCats.isEmpty && (d.payables ?? const []).isEmpty &&
          (d.ticks?.rows ?? const []).isEmpty;
      final now = bizMonth();
      if (empty && m == DateTime(now.year, now.month - 1) && mounted) {
        _month = now;
        return _load();
      }
    }
    return d;
  }

  bool _firstLoad = true;

  /// 月結廠商各家扣完是多少
  static Map<String, double> _netOf(List<Purchase> rows, VendorRules rules) {
    final net = <String, double>{};
    for (final p in rows) {
      if (p.paidBy == 'petty_cash' || !p.counted) continue;
      final name = vendorGroupName(p, rules);
      net[name] = (net[name] ?? 0) + p.amount;
    }
    return net;
  }

  /// 扣完是負的（退貨比進貨多）：多的在前面
  static List<_Vendor> _owing(Map<String, double> net) => [
        for (final e in net.entries)
          if (e.value < 0 && e.key != '未填廠商') _Vendor(e.key)..total = e.value,
      ]..sort((a, b) => a.total.compareTo(b.total));

  void _shift(int n) {
    final next = DateTime(_month.year, _month.month + n);
    if (next.isAfter(bizMonth())) return;
    setState(() {
      _month = next;
      _future = _load();
    });
  }

  static Future<VendorTicks?> _readTicks(Repository repo, Membership? member, DateTime month) async {
    if (member == null) return null;
    try {
      return VendorTicks(await VendorCheckService(repo: repo, membership: member, month: month).vendors());
    } catch (_) {
      return null; // 核對進度讀不到，不影響薪資、進貨金額；卡片上寫請重新整理
    }
  }

  // ---------------- 月結廠商打勾（ops 0342）：畫面先變，一個接一個送出去 ----------------
  final _writes = SerialWrites();
  final _ticking = <String, (bool, Object)>{}; // 廠商 → 剛按的樣子（還沒存好）
  int _sending = 0;
  bool _payablesStale = false;

  bool _ticked(VendorTick v) => _ticking[v.vendor]?.$1 ?? v.done;

  Future<void> _tick(_LedgerData d, List<VendorTick> items, bool on) async {
    final member = _checkMember;
    if (member == null || items.isEmpty || storeReadOnly(context)) return;
    final month = d.month, access = d.access, token = Object();
    bool here() => mounted && _month == month && _access == access;
    final service = VendorCheckService(repo: _repo, membership: member, month: month);
    setState(() {
      for (final v in items) {
        _ticking[v.vendor!] = (on, token);
      }
      _sending++;
      _payablesStale = true;
    });
    String? problem;
    VendorTicks? next;
    try {
      next = VendorTicks(await _writes.run(() => service.tick(items, on)));
    } catch (e) {
      problem = e is VendorCheckException ? e.message : friendlyError(e);
    }
    _sending--;
    if (!mounted) return;
    setState(() {
      _ticking.removeWhere((_, x) => identical(x.$2, token));
      if (next != null && here()) d.ticks = next;
    });
    if (problem != null) showMessage(context, problem, error: true);
    if (!here()) return;
    if (problem != null) {
      _reload();
    } else if (_sending == 0) {
      await _readPayables(d);
    }
  }

  /// 勾完之後只重讀待匯款那張卡（老闆才有）
  Future<void> _readPayables(_LedgerData d) async {
    if (!_owner) return;
    List<PayableItem>? items;
    try {
      items = await _repo.payablesMonth(_sid, d.month);
    } catch (_) {}
    if (!mounted || _sending > 0 || d.month != _month || d.access != _access) return;
    setState(() {
      d.payables = items;
      _payablesStale = false;
    });
  }

  Future<void> _tapTick(_LedgerData d, VendorTick v) async {
    if (_ticked(v)) {
      if (v.paid) {
        showMessage(context, '「${v.vendor}」已經標記匯款。要重新核對，請先到待匯款取消「已匯款」。', error: true);
        return;
      }
      await _tick(d, [v], false);
    } else if (v.needsLook || v.count == 0) {
      await _openVendor(d, v.vendor!); // 請款跟進貨不一樣：點進去決定照哪個付
    } else {
      await _tick(d, [v], true);
    }
  }

  Future<void> _tickAll(_LedgerData d) async {
    final ticks = d.ticks;
    if (ticks == null || _sending > 0) return;
    final items = ticks.plain, look = ticks.look;
    final total = items.fold<int>(0, (n, v) => n + v.payCents);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('全部 ${items.length} 家打勾？'),
        content: Text([
          '會照進貨金額列入 ${d.month.month} 月的待匯款，共 ${centsText(total)}。請款單都對過了再勾。',
          if (look.isNotEmpty) '${look.map((v) => '「${v.vendor}」').join('')}金額對不起來或剛變過，不會一起勾，請點進去看。',
        ].join('\n\n'), style: const TextStyle(height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('先不要')),
          FilledButton(key: const Key('ledger-tick-all-go'), onPressed: () => Navigator.pop(c, true), child: const Text('全部打勾')),
        ],
      ),
    );
    if (ok == true && mounted && d.month == _month && d.access == _access) await _tick(d, items, true);
  }

  Future<void> _openVendor(_LedgerData d, String vendor) async {
    final member = _checkMember, month = d.month;
    if (!mounted || month != _month || member == null) return;
    final ticks = d.ticks, v = ticks?[vendor];
    final partners = v == null ? const <String>[] : [for (final n in ticks!.partnersOf(v)) if (!_ticked(ticks[n] ?? v)) n];
    final said = await Navigator.of(context).push(MaterialPageRoute<String>(
        builder: (_) => VendorBillScreen(membership: member, month: month, vendor: vendor, partners: partners)));
    if (!mounted || member.storeId != _sid) return;
    if (said != null) showMessage(context, said, top: true);
    _reload();
  }

  bool _confirming = false;

  Future<void> _setSalary(DateTime month, bool on, {String? payrollStatus}) async {
    if (_confirming) return;
    final sid = _sid;
    if (on) {
      final w = salaryConfirmWarning(payrollStatus, month.month);
      if (w != null && !await askSalaryConfirm(context, w)) return;
      if (!mounted) return;
    }
    if (_sid != sid || month != _month) return;
    setState(() => _confirming = true);
    try {
      await _repo.setPayableConfirm(_sid, month, 'salary', on);
      if (!mounted) return;
      showMessage(context, on ? '${month.month} 月薪資已列入待匯款' : '${month.month} 月薪資已移出待匯款', top: true);
    } catch (e) {
      if (mounted) showMessage(context, staleWriteOf(e)?.message ?? friendlyError(e), error: true);
    } finally {
      if (mounted) {
        _confirming = false;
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
                  if (d != null && d.locked)
                    Padding(padding: EdgeInsets.symmetric(horizontal: AppConfig.selfSignup ? 0 : 4), child: _lockedStrip(d)), // 跟下面的卡片對齊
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
                    if (_seesBuys) ...[
                      const SizedBox(height: 12),
                      _vendorCard(d),
                    ],
                    ..._cashCards(d),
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
                    if (_canLock(d)) ...[const SizedBox(height: 12), _lockCard(d)],
                    // 損益要算進貨：看不到進貨的人不放，不然淨利會少扣進貨、看起來賺很多（A-12）
                    if (_owner && _seesBuys) ...[
                      const SizedBox(height: 12),
                      _linkCard(
                          key: const Key('ledger-report'),
                          icon: Icons.summarize_outlined,
                          title: '年度報表',
                          line: d.filesTax ? '全年、半年、一季的損益，還有營業稅' : '全年、半年、一季的損益',
                          page: () => BooksReportScreen(membership: _m)),
                    ],
                    if (d.petty != null && !d.petty!.used) _pettyStart(),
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

  // ---------------- 這個月做完了，鎖起來（第 6 批 C-15，ops 0366） ----------------
  bool _locking = false;
  bool _canLock(_LedgerData d) => d.locks != null && !d.locked && d.month.isBefore(bizMonth()) && _m.isManager;

  /// 店裡真正的老闆才能解鎖（打開「帳務」的店長在這一頁看起來像老闆）
  bool get _realOwner => AppScope.of(context).memberships.any((m) => m.storeId == _sid && m.role == Role.owner);

  Widget _lockedStrip(_LedgerData d) => MonthLockStrip(
        '${d.month.month} 月的帳已經鎖起來',
        sub: [
          d.locks![d.month]!.who,
          if (!_realOwner) '要改請老闆解鎖',
        ].join('・'),
        action: !_realOwner
            ? null
            : ReadOnlyGate(
                label: '解鎖',
                child: TextButton(key: const Key('ledger-unlock'), onPressed: _locking ? null : () => _unlock(d), child: const Text('解鎖'))),
      );

  Widget _lockCard(_LedgerData d) => Card(
        key: const Key('ledger-lock-card'),
        margin: _cardMargin,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Row(children: [
            const Icon(Icons.lock_open_outlined, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${d.month.month} 月的帳做完了？', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                Text('鎖起來就不會再被改到。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              ]),
            ),
            const SizedBox(width: 8),
            ReadOnlyGate(
              label: '鎖起來',
              child: OutlinedButton(
                  key: const Key('ledger-lock'), onPressed: _locking ? null : () => _lock(d), child: Text(_locking ? '看一下…' : '鎖起來')),
            ),
          ]),
        ),
      );

  /// 鎖之前先看還有什麼沒做完：哪幾天沒記營收、差額待核對的，按下去才讀
  Future<List<String>> _lockTodo(_LedgerData d) async {
    final repo = _repo, sid = _sid, m = d.month, end = DateTime(m.year, m.month + 1, 0);
    Future<T> safe<T>(Future<T> f, T or) => f.then<T>((v) => v, onError: (_) => or);
    final r = await Future.wait<dynamic>([
      safe(repo.dailyRevenueBetween(sid, m, end), const <DailyRevenue>[]),
      safe<List<int>>(repo.storeHours(sid).then((h) => h?.closed ?? const <int>[]), const <int>[]),
      safe(repo.specialDays(sid, m, end), const <ReservationSpecialDay>[]),
      AppConfig.selfSignup ? safe(repo.revenueGapPendingDays(sid), const <DateTime>[]) : Future.value(const <DateTime>[]),
    ]);
    return monthLockTodo(
      m,
      payrollVisible: !d.payrollHidden,
      payrollRead: d.payroll != null,
      payrollStatus: d.payroll?.status,
      vendorsVisible: _checkMember != null,
      vendorsRead: d.ticks != null,
      vendorsOpen: d.ticks?.rows.where((v) => !_ticked(v)).length ?? 0,
      noRevenue: daysWithoutRevenue(m,
          recorded: [for (final x in r[0] as List<DailyRevenue>) x.date],
          weeklyOff: r[1] as List<int>,
          closed: [for (final x in r[2] as List<ReservationSpecialDay>) if (x.closed) x.day]),
      gapDays: (r[3] as List<DateTime>).where((x) => x.year == m.year && x.month == m.month).length,
    );
  }

  Future<void> _lock(_LedgerData d) async {
    setState(() => _locking = true);
    final todo = await _lockTodo(d);
    if (!mounted) return;
    setState(() => _locking = false);
    if (d.month != _month || d.access != _access) return;
    final m = d.month.month, muted = TextStyle(color: AppColors.muted, height: 1.5);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text('把 $m 月鎖起來？'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$m 月的營收、進貨、支出、薪資都不能再改，只有老闆能解鎖。待匯款照樣可以勾「已匯款」。', style: const TextStyle(height: 1.5)),
          if (!AppConfig.selfSignup) ...[
            const SizedBox(height: 10),
            Text('鎖了之後，日報表再改 $m 月，App 也不會跟著更新。', style: const TextStyle(height: 1.5)),
          ],
          const SizedBox(height: 16),
          if (todo.isEmpty)
            Text('該做的都做完了。', key: const Key('lock-ready'), style: TextStyle(color: AppColors.good, height: 1.5))
          else ...[
            Text('鎖之前先看一下', style: TextStyle(color: AppColors.warn, fontWeight: FontWeight.w600)),
            for (final t in todo) Padding(padding: const EdgeInsets.only(top: 6), child: Text(t, style: muted)),
          ],
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('先不要')),
          FilledButton(key: const Key('ledger-lock-go'), onPressed: () => Navigator.pop(c, true), child: const Text('鎖起來')),
        ],
      ),
    );
    if (ok == true && mounted) await _setLock(d.month, true);
  }

  Future<void> _unlock(_LedgerData d) async {
    final m = d.month.month;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('解鎖 $m 月？'),
        content: Text('解鎖之後，$m 月的營收、進貨、支出、薪資又可以改。改完記得再鎖起來。', style: const TextStyle(height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('先不要')),
          FilledButton(key: const Key('ledger-unlock-go'), onPressed: () => Navigator.pop(c, true), child: const Text('解鎖')),
        ],
      ),
    );
    if (ok == true && mounted) await _setLock(d.month, false, seen: d.locks?[d.month]);
  }

  Future<void> _setLock(DateTime month, bool on, {MonthLock? seen}) async {
    if (_locking) return;
    final sid = _sid;
    setState(() => _locking = true);
    try {
      await _repo.setMonthLock(sid, month, on, seen: seen);
      monthLocksChanged.value++;
      if (mounted) showMessage(context, on ? '${month.month} 月鎖起來了' : '${month.month} 月解鎖了', top: true);
    } catch (e) {
      if (mounted) showMessage(context, e is StaleWrite ? '${e.message}。' : friendlyError(e), error: true);
    } finally {
      if (mounted) {
        _locking = false;
        if (_sid == sid) _reload();
      }
    }
  }

  // ---------------- 員工代墊、零用金（第 6 批 C-24，ops 0366，只有公版） ----------------
  Widget _linkCard({required Key key, required IconData icon, required String title, required String line, String? value, required Widget Function() page}) =>
      Card(
        key: key,
        margin: _cardMargin,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page()));
            if (mounted) _reload();
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
            child: Row(children: [
              Icon(icon, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  Text(line, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ]),
              ),
              if (value != null) Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
              const Icon(Icons.chevron_right),
            ]),
          ),
        ),
      );

  /// 有人先墊過、記過零用金才放；沒用到的店不會多出東西
  List<Widget> _cashCards(_LedgerData d) {
    final open = advancesOpen(d.advances ?? const []);
    return [
      if ((d.advances ?? const []).isNotEmpty) ...[
        const SizedBox(height: 12),
        _linkCard(
            key: const Key('ledger-advances'),
            icon: Icons.volunteer_activism_outlined,
            title: '員工代墊',
            line: open.isEmpty ? '都還清了' : '還沒還：${open.map((p) => '${p.person} ${ntd(p.total)}').join('、')}',
            page: () => StaffAdvancesScreen(membership: _m, pettyUsed: d.petty?.used ?? false)),
      ],
      if (d.petty?.used ?? false) ...[
        const SizedBox(height: 12),
        _linkCard(
            key: const Key('ledger-petty'),
            icon: Icons.savings_outlined,
            title: '零用金',
            line: d.petty!.balance < 0 ? '花的比放進去的多，看看是不是漏記' : '現在應該剩',
            value: ntd(d.petty!.balance),
            page: () => PettyCashScreen(membership: _m)),
      ],
    ];
  }

  Widget _pettyStart() => Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: TextButton.icon(
              key: const Key('ledger-petty-start'),
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PettyCashScreen(membership: _m)));
                if (mounted) _reload();
              },
              icon: const Icon(Icons.savings_outlined, size: 18),
              label: const Text('店裡有放零用金？從這裡開始記')),
        ),
      );

  /// 公版：卡片跟別頁左右對齊（Card 預設內縮 4；驗收 2026-12-22）；兩家店照舊
  static const EdgeInsets? _cardMargin = AppConfig.selfSignup ? EdgeInsets.zero : null;

  /// 薪資「已校對完」開關（資料庫還沒更新時不顯示）
  Widget _salarySwitch(_LedgerData d) {
    if (d.confirms == null) return const SizedBox.shrink();
    final on = d.confirms!.contains('salary');
    final label = salaryConfirmTitle(_month.month);
    return ReadOnlyGate(label: label, child: SwitchListTile(
      key: const Key('ledger-confirm-salary'),
      contentPadding: EdgeInsets.zero,
      value: on,
      onChanged: _confirming || d.month != _month ? null : (v) => _setSalary(d.month, v, payrollStatus: d.payroll?.status),
      title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(salaryListingHint(on),
          style: TextStyle(color: on ? AppColors.good : AppColors.muted, fontSize: AppType.small)),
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
            _salarySwitch(d),
        ]),
      ),
    );
  }

  Future<void> _openPayroll() async {
    final month = _month, access = _access;
    final me = await _repo.attendanceMe(_sid).catchError((_) => null);
    if (!mounted || _month != month || _access != access || _pm == null) return;
    final staff = AppScope.of(context).staffPage(_pm ?? _m);
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PayrollScreen(
            membership: _pm ?? _m,
            attendanceEnabled: me?.enabled ?? false,
            initialMonth: _month,
            onOpenStaff: staff == null
                ? null
                : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StaffScreen(membership: staff))))));
    if (mounted) _reload();
  }

  Widget _vendorCard(_LedgerData d) {
    final ticks = d.ticks;
    final member = _checkMember;
    // 同一家可能橫跨酒水、餐食：勾放在第一次出現的地方，一次核對整家
    final shown = <String>{};
    final listed = {for (final c in d.vendorCats) ...c.vendors.keys};
    final loose = [for (final v in ticks?.rows ?? const <VendorTick>[]) if (!listed.contains(v.vendor)) v];
    final empty = d.vendorCats.isEmpty && loose.isEmpty;
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45);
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
          if (empty)
            Text('${_month.month} 月沒有月結的進貨', style: muted) // 只有退貨的寫在最下面
          else if (member == null)
            Text('要勾「已核對」，請用看得到進貨的老闆或店長帳號。', style: muted)
          else if (ticks == null)
            Row(children: [
              Expanded(child: Text('核對進度讀不到，先不能打勾。', style: muted.copyWith(color: AppColors.warn))),
              TextButton(key: const Key('ledger-ticks-retry'), onPressed: _reload, child: const Text('重新讀取')),
            ])
          else ...[
            _tickHead(d, ticks),
            Text(
                d.month == bizMonth()
                    ? '這個月還沒過完，勾好的廠商有新進貨會自動取消勾，月底再一起核對就好。'
                    : '跟請款單對過就打勾，勾了就列入待匯款。金額對不起來，點那一家進去看。',
                style: muted),
            const SizedBox(height: 10),
            Row(children: [
              SizedBox(width: 44, child: Text('已核對', softWrap: false, overflow: TextOverflow.visible, style: _caption)),
              const SizedBox(width: 6),
              Expanded(child: Text('廠商', style: _caption)),
              Text('進貨', style: _caption),
              const SizedBox(width: 18),
            ]),
          ],
          for (final c in d.vendorCats) ...[
            const SizedBox(height: 4),
            InkWell(
              key: Key('ledger-vendor-cat-${c.code}'),
              borderRadius: BorderRadius.circular(AppRadius.xs),
              onTap: () => _openCategory(d, c),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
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
              _vendorRow(d, ticks?[v.name], name: v.name, amount: v.total, open: v.open, count: v.count,
                  first: shown.add(v.name), onUnnamed: () => _openCategory(d, c), id: c.code),
          ],
          if (loose.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('這個月沒有登記進貨', style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600)),
            for (final v in loose)
              _vendorRow(d, v, name: v.vendor!, amount: v.cents / 100, open: 0, count: v.count, first: true, id: 'loose'),
          ],
          ..._owingLines(d, muted),
        ]),
      ),
    );
  }

  /// 退貨比進貨多的廠商：不用匯，但要讓店家知道、下個月記得扣（第 6 批 C-28；原本整家不見、也沒說）
  List<Widget> _owingLines(_LedgerData d, TextStyle muted) => [
        for (final v in d.owing)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('${v.name}退貨比進貨多 ${ntd(-v.total)}，這個月不用匯，下個月記得跟他扣。', key: Key('ledger-owing-${v.name}'), style: muted),
          ),
        for (final v in d.lastOwing)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('${v.name}上個月退貨還多 ${ntd(-v.total)}，這個月對帳記得扣掉。',
                key: Key('ledger-last-owing-${v.name}'), style: muted.copyWith(color: AppColors.warn)),
          ),
      ];

  static TextStyle get _caption => TextStyle(color: AppColors.muted, fontSize: AppType.caption);

  Future<void> _openCategory(_LedgerData d, _VendorCat c) async {
    await openVendorCategory(context,
        membership: AppScope.of(context).memberships.where((m) => m.storeId == _sid).firstOrNull?.inArea('purchases') ??
            _m.withRole(Role.staff),
        month: d.month,
        code: c.code,
        title: c.name,
        items: c.items,
        categoryNames: d.categoryNames,
        displayAs: d.displayAs);
    // 在明細裡核銷、改過：重讀，勾才照新的數字（Codex P2）
    if (mounted) _reload();
  }

  Widget _tickHead(_LedgerData d, VendorTicks ticks) {
    final done = ticks.rows.where(_ticked).length, all = ticks.rows.length;
    // 固定高度：勾到剩一家、「全部打勾」不見時，下面的清單不會跳
    return SizedBox(height: 48, child: Row(children: [
      Expanded(
        child: Semantics(
          liveRegion: true,
          child: Text('已核對 ${countText(done)}／${countText(all)} 家',
              key: const Key('ledger-tick-count'),
              style: TextStyle(fontWeight: FontWeight.w600, color: done == all ? AppColors.good : AppColors.text)),
        ),
      ),
      if (ticks.plain.where((v) => !_ticked(v)).length > 1)
        ReadOnlyGate(
          label: '全部打勾',
          child: TextButton(
              key: const Key('ledger-tick-all'), onPressed: _sending > 0 ? null : () => _tickAll(d), child: const Text('全部打勾')),
        ),
    ]));
  }

  /// 一家：左邊勾「已核對」，其他地方點了進去看進貨單。[first]＝這一家在清單上第一次出現（勾只放一次）
  Widget _vendorRow(_LedgerData d, VendorTick? v, {
    required String name, required double amount, required int open, required int count, required bool first,
    required String id, VoidCallback? onUnnamed,
  }) {
    final unnamed = name == '未填廠商';
    final on = v != null && _ticked(v);
    final (note, warn) = _vendorNote(d, v, unnamed: unnamed, amount: amount, first: first);
    return Row(key: ValueKey('ledger-vendor-$id-$name'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: 44,
        height: 48,
        child: v == null || !first
            ? null
            : ReadOnlyGate(
                label: '$name已核對',
                child: Semantics(
                  label: '$name已核對',
                  child: Checkbox(
                    key: ValueKey('ledger-tick-$name'),
                    value: on,
                    onChanged: (_) => _tapTick(d, v),
                  ),
                ),
              ),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: InkWell(
          key: ValueKey('ledger-check-$id-$name'),
          borderRadius: BorderRadius.circular(AppRadius.xs),
          onTap: unnamed ? onUnnamed : v == null ? null : () => _openVendor(d, name),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              LeaderRow(
                name: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: [
                  Text(ntd(amount), textAlign: TextAlign.right),
                  if (v != null || unnamed)
                    Icon(Icons.chevron_right, size: 18, color: AppColors.muted)
                  else
                    const SizedBox(width: 18),
                ],
              ),
              Text(
                  [
                    '${countText(count)} 筆進貨',
                    if (open > 0) sw('${countText(open)} 筆還沒核銷'),
                    if (on && v.paid) _paidText(d, v),
                  ].join('・'),
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              if (note.isNotEmpty)
                Text(note, style: TextStyle(color: warn ? AppColors.warn : AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
        ),
      ),
    ]);
  }

  /// 匯過之後廠商又補一張單：帳務這裡也要看得到還差多少（測試報告 C-21：原本只寫「已匯款」）。
  /// 好幾家一起匯的，差的是整組的，不寫金額免得每一家都看成自己差那麼多
  String _paidText(_LedgerData d, VendorTick v) {
    final owed = [
      for (final i in d.payables ?? const <PayableItem>[])
        if (i.kind == 'vendor' && i.name == (v.payee ?? v.vendor)) i.owed
    ].fold(0.0, (a, b) => a + b);
    if (owed <= 0) return '已匯款';
    return d.ticks!.isMerged(v) ? '已匯款，還要補匯' : '已匯款，還差 ${ntd(owed)}';
  }

  /// 第二行要講的事（true＝要處理，用提醒色）
  (String, bool) _vendorNote(_LedgerData d, VendorTick? v, {required bool unnamed, required double amount, required bool first}) {
    if (unnamed) return ('沒寫廠商，補上才能核對、列款', true);
    if (v == null) return ('', false);
    if (!first) return ('跟上面同一家，一起核對', false);
    final whole = (amount * 100).round() == v.cents ? '' : '整家共 ${centsText(v.cents)}・';
    if (_ticked(v)) {
      final partners = d.ticks!.partnersOf(v).where((n) => !_ticked(d.ticks![n] ?? v)).toList();
      if (partners.isNotEmpty) return ('$whole跟${partners.map((n) => '「$n」').join('')}一起匯，那邊還沒核對', true);
      final pay = v.done ? v.quickCents : null;
      if (pay != null && pay != wholeCents(v.cents)) return ('$whole照請款 ${centsText(pay)} 付', false);
      if (v.billCents != null && (v.gap ?? 0) != 0) return ('$whole請款 ${centsText(v.billCents!)}，照進貨付', false);
      return (whole.isEmpty ? '' : whole.substring(0, whole.length - 1), false);
    }
    if (v.changed) {
      return ('$whole${v.fromCents == null || v.fromCents == v.cents ? '進貨改過' : '進貨 ${centsText(v.fromCents!)} → ${centsText(v.cents)}'}，請重新核對', true);
    }
    if (v.count == 0 && v.billCents == null) return ('還沒對完，點進去看', true);
    final seen = v.seen > 0 && v.count > 0 ? '已對 ${v.seen}／${v.count} 張' : '';
    if (v.needsLook) return ('$whole請款 ${centsText(v.billCents!)}，${gapText(v.gap!)}${seen.isEmpty ? '' : '・$seen'}', true);
    final parts = [if (whole.isNotEmpty) whole.substring(0, whole.length - 1), if (seen.isNotEmpty) seen];
    return (parts.join('・'), false);
  }

  Widget _payablesCard(_LedgerData d, {bool updating = false}) {
    final items = d.payables;
    // 匯過之後又多出來的也算還沒匯（跟待匯款頁同一個算法）
    final t = PayablesTotal.of(items ?? const []);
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
                        updating || _payablesStale
                            ? '正在更新…'
                            : items == null
                            ? '讀不到待匯款'
                            : items.isEmpty
                                ? '目前還沒有列入的款項'
                                : t.unpaidCount == 0
                                ? '清單內的款項已匯'
                                : '還沒匯 ${t.unpaidCount} 筆・${ntd(t.unpaid)}',
                        style: TextStyle(
                            color: AppColors.muted, fontSize: AppType.small)),
                    if ((d.ticks?.rows.where((v) => !_ticked(v)).length ?? 0) case final n when n > 0)
                      Text('還有 ${countText(n)} 家月結廠商沒核對，勾了才會列進來。',
                          style: TextStyle(color: AppColors.muted, fontSize: AppType.caption))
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
