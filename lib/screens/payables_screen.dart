import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/payable_pending.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/member_perms.dart';
import '../data/models.dart';
import '../data/payroll_snapshot.dart';
import '../data/repository.dart';
import '../data/saas_words.dart';
import '../data/vendor_check_service.dart';
import '../data/vendor_rules.dart';
import '../data/vendor_ticks.dart';
import '../theme.dart';
import '../widgets/salary_confirm.dart';
import '../data/gmail_link.dart';
import '../services/open_external.dart';
import 'attendance_manage_screen.dart' show StaffEditScreen;
import 'payroll_screen.dart' show PayrollScreen;
import 'staff_screen.dart' show StaffScreen;
import 'vendor_contacts_screen.dart' show VendorContactFormScreen;
import '../widgets/common.dart';
import '../widgets/copy_button.dart';
import '../widgets/month_switcher.dart';
import '../widgets/number_field.dart';
import '../widgets/read_only.dart';

/// 整月待匯款明細（ops 0224，老闆 2026-12-08）：員工薪資、月結廠商、租金、固定支出。
/// 只有老闆（入口只給老闆、資料庫也擋）。看的是「某個月的帳」，下個月付；一打開是上個月的帳。
class PayablesScreen extends StatefulWidget {
  const PayablesScreen({super.key, required this.membership, this.initialMonth, this.openSalary = false});
  final bool openSalary;
  final Membership membership;
  /// 打開時看哪個月的帳（帳務分頁帶過來）；空白＝上個月
  final DateTime? initialMonth;

  @override
  State<PayablesScreen> createState() => _PayablesScreenState();
}

class _PayablesScreenState extends State<PayablesScreen> {
  late DateTime _month;
  List<PayableItem>? _items;
  // 帳務那邊每一家核對了沒（ops 0342）：只用來說還差幾家；讀不到、看不到進貨＝null
  VendorTicks? _vendors;
  bool _vendorsFailed = false;
  int _loadId = 0;
  // 廠商照類別分段用（這個月的月結進貨、類別、廠商認法）；讀不到就不分段
  (List<Purchase>, List<CostCategory>, VendorRules)? _vendorCtx;
  /// 這個月的薪資校對完了沒（ops 0227）；null＝讀不到，不顯示開關
  Set<String>? _confirms;
  /// 同一個收款人合併（ops 0231）；null＝資料庫還沒更新，不顯示合併按鈕
  List<PayableVendorMerge>? _merges;
  /// 手動那幾筆附的原信件連結（ops 0248，只有兩家店）：'man:<id>' → 網址；讀不到＝空的
  Map<String, String> _links = const {};
  Map<String, String> get _payee => payeeMapFor(_merges ?? const [], _month);
  Object? _error;
  final _busy = <String>{};
  // 上面的分頁（老闆 2026-12-08「像公版的帳務那樣分類」）：廠商、薪資、租金、其他
  String _tab = payableTabs.first;

  String get _sid => widget.membership.storeId;
  Repository get _repo => AppScope.of(context).repo;

  static DateTime get _max => bizMonth();

  @override
  void initState() {
    super.initState();
    final m = bizMonth();
    final i = widget.initialMonth;
    if (widget.openSalary) _tab = 'salary';
    _month = i != null ? DateTime(i.year, i.month) : DateTime(m.year, m.month - 1); // 這個月要付的是上個月的帳
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    final m = _month, sid = _sid, id = ++_loadId;
    final app = AppScope.of(context);
    final checker = vendorCheckMember(widget.membership, app.memberships,
        seesMoney: (x) => app.canSeeMoney(x, area: 'purchases'));
    bool current() => mounted && id == _loadId && m == _month && sid == _sid;
    setState(() {
      _items = null;
      _vendors = null;
      _vendorsFailed = false;
      _recheck = null;
      _error = null;
    });
    try {
      final r = await Future.wait<dynamic>([
        _repo.payablesMonth(_sid, m),
        _repo.payableConfirms(_sid, m).then<Set<String>?>((v) => v, onError: (_) => null),
        _repo.payableVendorMerges(_sid).then<List<PayableVendorMerge>?>((v) => v, onError: (_) => null),
        // 原信件連結只有兩家店（世代現金匯回由每天的例行檢查寫入）；資料庫還沒 0248 就當沒有
        if (AppConfig.selfSignup)
          Future<Map<String, String>>.value(const {})
        else
          _repo.payableLinks(_sid, m).then<Map<String, String>>((v) => v, onError: (_) => const <String, String>{}),
        if (checker == null)
          Future<VendorTicks?>.value()
        else
          VendorCheckService(repo: _repo, membership: checker, month: m)
              .vendors()
              .then<VendorTicks?>(VendorTicks.new, onError: (_) => null),
        // 讀不到就照身分（按了資料庫會擋）
        if (_raw.role == Role.owner)
          Future.value(true)
        else
          _repo.payrollAccess(_sid).then<bool>((v) => v, onError: (_) => true),
      ]);
      if (!current()) return;
      final items = r[0] as List<PayableItem>;
      (List<Purchase>, List<CostCategory>, VendorRules)? ctx;
      if (_seesBuys && items.any((i) => i.kind == 'vendor')) {
        try {
          final x = await Future.wait<dynamic>([
            _repo.billPurchases(_sid, m),
            _repo.costCategories(),
            VendorRules.loadFor(_repo, _sid, widget.membership.storeName, m),
          ]);
          ctx = (x[0] as List<Purchase>, x[1] as List<CostCategory>, x[2] as VendorRules);
        } catch (_) {}
        if (!current()) return;
      }
      setState(() {
        _items = items;
        _confirms = r[1] as Set<String>?;
        _merges = r[2] as List<PayableVendorMerge>?;
        _links = r[3] as Map<String, String>;
        _vendorCtx = ctx;
        _vendors = r[4] as VendorTicks?;
        _vendorsFailed = checker != null && _vendors == null;
        _payrollOk = r[5] as bool;
      });
    } catch (e) {
      if (!current()) return;
      setState(() => _error = e);
      return;
    }
    // 薪資已經列進來、還是草稿：班表後來改了要說，不然清單空空的，以為沒有薪水要付（實測 2026-12-30 A01）。
    // 讀不到就不說（勾已匯款前還會再核對一次）
    if (!_seesPayroll || !(_confirms?.contains('salary') ?? false)) return;
    try {
      final report = await _repo.payrollReport(sid, m);
      if (report.published || !current()) return;
      final shot = await readPayrollSnapshot(_repo, sid, m, report: report);
      if (current()) setState(() => _recheck = shot.recheck);
    } catch (_) {}
  }

  /// 列進來的薪資草稿跟現在的班表、薪率不一樣
  ({int people, int? delta})? _recheck;

  String _recheckText(({int people, int? delta}) r) => '班表或薪資改過，${r.people} 人的薪資要再核對'
      '${switch (r.delta) {
        null => '',
        0 => '，實發總額不變',
        final d => '，照現在的班表實發${d > 0 ? '多' : '少'} ${ntd(d.abs())}',
      }}。';

  Widget _recheckNote(({int people, int? delta}) r) => Container(
        key: const Key('payable-salary-recheck'),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        decoration: BoxDecoration(
          color: AppColors.warn.withValues(alpha: 0.08),
          border: Border.all(color: AppColors.warn.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Row(children: [
          Expanded(child: Text(_recheckText(r), style: const TextStyle(fontSize: AppType.small, height: 1.45))),
          TextButton(key: const Key('payable-salary-recheck-go'), onPressed: _openPayroll, child: const Text('去薪資核對')),
        ]),
      );

  Future<void> _openPayroll() async {
    final month = _month, i = widget.initialMonth;
    // 從薪資頁過來、還在同一個月：回去就是
    if (widget.openSalary && i != null && month == DateTime(i.year, i.month) && Navigator.canPop(context)) return Navigator.pop(context);
    final raw = _raw, member = raw.inArea('payroll') ?? raw;
    final me = await _repo.attendanceMe(_sid).then<AttendanceMe?>((v) => v, onError: (_) => null);
    if (!mounted || _month != month) return;
    final staff = AppScope.of(context).staffPage(member);
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PayrollScreen(
            membership: member,
            attendanceEnabled: me?.enabled ?? false,
            initialMonth: month,
            onOpenStaff: staff == null
                ? null
                : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StaffScreen(membership: staff))))));
    if (mounted) await _load();
  }

  bool _manualBusy = false;

  // 上次回應中斷。先查伺服器，讓店家區分同一筆重試與有意新增。
  Future<String?> _prepareManual(Repository repo, String store, DateTime month,
      PendingPayable pending, String? previous) async {
    if (previous == null) return const Uuid().v4();
    final found = (await repo.payableManuals(store)).where((x) => x.requestId == previous).firstOrNull;
    if (!mounted || store != _sid || month != _month || repo.currentUserId != pending.user) return null;
    if (found != null) {
      await pending.finish(previous);
      if (!mounted) return null;
      showMessage(context, '上次那筆已儲存「${found.name}」${ntd(found.amount)}，已讀回最新資料，這次沒有新增');
      await _load();
      return null;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('上次的新增還沒確認'),
        content: const Text('目前查不到上次那筆。要重試同一筆，還是新增另一筆？如果上次已經送達，重試不會改寫原金額。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('回去核對')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'new'), child: const Text('另加一筆')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'retry'), child: const Text('重試同一筆')),
        ],
      ),
    );
    if (choice == null) return null;
    return choice == 'retry' ? previous : const Uuid().v4();
  }

  Future<void> _toggle(PayableItem it, bool paid) async {
    if (_busy.contains(it.key)) return;
    final month = _month, sid = _sid, loadId = _loadId;
    setState(() => _busy.add(it.key));
    try {
      // 列入待匯後仍可能改班。核對完才顯示已匯，取消或核對失敗都不動原本實付紀錄。
      if (paid && it.isStaffPay) {
        bool current() => loadId == _loadId && sid == _sid && month == _month && _seesPayroll;
        if (!await confirmSalaryListing(context, widget.membership, month, isCurrent: current, markPaid: it)) return;
        if (!mounted || !current()) return;
      }
      setState(() {
        _items = [
          for (final i in _items!)
            if (i.key == it.key) i.copyWith(paid: paid, paidAmount: it.amount) else i,
        ];
      });
      await _repo.payableMark(sid, month, it.key, paid, seen: it);
      // 取消已付時若原單有變動，該筆要先移回待確認，不能直接用舊版再勾。
      if (mounted && _month == month &&
          (it.checkVersion != null || (_items?.every((i) => i.settled) ?? false))) {
        await _load();
      }
    } on StaleWrite catch (st) {
      // 金額、合併的廠商剛剛變了（GPT CR-AC-16）：沒勾，換成最新的
      if (!mounted) return;
      showMessage(context, st.message, error: true);
      await _load();
    } catch (e) {
      if (!mounted) return;
      showMessage(context, friendlyError(e), error: true);
      await _load();
    } finally {
      if (mounted) setState(() => _busy.remove(it.key));
    }
  }

  Future<void> _editPayee(PayableItem it) async {
    final payee = TextEditingController(text: it.payee ?? '');
    final bank = TextEditingController(text: it.bank ?? '');
    final account = TextEditingController(text: it.account ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('「${it.name}」匯給誰'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                key: const Key('payee-name'),
                controller: payee,
                maxLength: 60,
                decoration: const InputDecoration(labelText: '收款人（例：房東王先生）')),
            TextField(
                key: const Key('payee-bank'),
                controller: bank,
                maxLength: 40,
                decoration: const InputDecoration(labelText: '銀行（例：玉山 808）')),
            TextField(
                key: const Key('payee-account'),
                controller: account,
                maxLength: 40,
                decoration: const InputDecoration(labelText: '帳號')),
            Text('每個月都會帶這組帳號；三格都清空＝不記帳號。',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              key: const Key('payee-save'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('儲存')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repo.savePayablePayee(_sid, it.key,
          payee: payee.text, bank: bank.text, account: account.text);
      if (!mounted) return;
      showMessage(context, '已儲存收款帳號', top: true);
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _editDays() async {
    PayableSettings s;
    try {
      s = await _repo.payableSettings(_sid);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return;
    }
    if (!mounted) return;
    final c = {
      'salary': TextEditingController(text: '${s.salaryDay}'),
      'rent': TextEditingController(text: '${s.rentDay}'),
      'fixed': TextEditingController(text: '${s.fixedDay}'),
      'vendor': TextEditingController(text: '${s.vendorDay}'),
    };
    final errs = <String, String?>{};
    final saved = await showDialog<PayableSettings>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('每個月幾號付'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final k in payableKinds)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: NumberField(
                    key: Key('payable-day-$k'),
                    controller: c[k]!,
                    grouping: false,
                    maxDigits: 2,
                    decoration: InputDecoration(
                        labelText: payableKindLabels[k],
                        suffixText: '號',
                        errorText: errs[k]),
                  ),
                ),
              Text(
                  '某個月的帳，在下個月的這一天付；那個月沒有這一天就算月底。'
                  '廠商資料有填「幾號付款」的照廠商的。到期當天早上 10 點會提醒。',
                  style: TextStyle(
                      color: AppColors.muted,
                      fontSize: AppType.small,
                      height: 1.5)),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              key: const Key('payable-days-save'),
              onPressed: () {
                errs.clear();
                for (final k in payableKinds) {
                  final e = payableDayError(c[k]!.text);
                  if (e != null) errs[k] = e;
                }
                if (errs.isNotEmpty) {
                  setD(() {});
                  return;
                }
                int v(String k) => int.parse(c[k]!.text.trim());
                Navigator.pop(
                    ctx,
                    PayableSettings(
                        salaryDay: v('salary'),
                        rentDay: v('rent'),
                        fixedDay: v('fixed'),
                        vendorDay: v('vendor')));
              },
              child: const Text('儲存'),
            ),
          ],
        ),
      ),
    );
    if (saved == null || !mounted) return;
    try {
      await _repo.savePayableSettings(_sid, saved);
      if (!mounted) return;
      showMessage(context, '已儲存付款日', top: true);
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final initial = widget.initialMonth;
    final returnMonth = initial != null && _month != DateTime(initial.year, initial.month) &&
        Navigator.of(context).canPop();
    return PopScope<Object?>(
      canPop: !returnMonth,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && returnMonth) Navigator.of(context).pop<DateTime>(_month);
      },
      child: Scaffold(
      appBar: AppBar(
        title: const Text('待匯款'),
        actions: [
          IconButton(
            key: const Key('payable-days'),
            tooltip: '每個月幾號付',
            onPressed: _editDays,
            icon: const Icon(Icons.event_outlined),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            MonthSwitcher(
              month: _month,
              min: RevenueMonths.floor,
              max: _max,
              onChanged: (m) {
                setState(() => _month = m);
                _load();
              },
            ),
            Text(
                _tab == 'salary'
                    ? salaryPeriodText(_month)
                    : '${_month.month} 月的帳，${DateTime(_month.year, _month.month + 1).month} 月付',
                style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.small,
                    height: 1.5)),
            const SizedBox(height: 12),
            if (_error != null)
              ErrorView(message: friendlyError(_error!), onRetry: _load)
            else if (items == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              if (items.isNotEmpty) ...[
                _summary(items),
                const SizedBox(height: 12),
              ],
              if (_recheck case final r?) _recheckNote(r),
              _tabs(items),
              const SizedBox(height: 12),
              ..._tabBody(items),
            ],
          ],
        ),
      ),
    ));
  }

  Widget _tabs(List<PayableItem> items) => SizedBox(
        width: double.infinity,
        child: SegmentedButton<String>(
          key: const Key('payable-tabs'),
          showSelectedIcon: false,
          style: const ButtonStyle(
              minimumSize: WidgetStatePropertyAll(Size(0, 44)),
              padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4))),
          segments: [
            for (final t in payableTabs)
              ButtonSegment(
                value: t,
                label: Text(_tabLabel(t, items), key: Key('payable-tab-$t')),
              ),
          ],
          selected: {_tab},
          onSelectionChanged: (x) => setState(() => _tab = x.first),
        ),
      );

  /// 分頁上的字：還沒匯的筆數寫在後面（都匯好了不寫）
  static String _tabLabel(String t, List<PayableItem> items) {
    final n = payablesInTab(items, t).where((i) => !i.settled).length;
    return n == 0 ? payableTabLabels[t]! : '${payableTabLabels[t]} $n';
  }

  /// 薪資「已校對完」（ops 0227）：打開才帶進待匯款。月結廠商在帳務逐家勾「已核對」（ops 0342）
  Future<void> _setSalary(bool on) async {
    // 一開始就固定是哪個月：問的時候切了月份，也只會校對按下去那個月（GPT CR-AC-17）
    final month = _month, sid = _sid;
    if (!_seesPayroll || !_busy.add('confirm-salary')) return;
    final loadId = _loadId;
    bool current() => loadId == _loadId && sid == _sid && month == _month && _seesPayroll;
    try {
      if (on && !await confirmSalaryListing(context, widget.membership, month, isCurrent: current)) return;
      if (!mounted || !current()) return;
      await _repo.setPayableConfirm(sid, month, 'salary', on);
      if (!mounted) return;
      showMessage(context, on ? '${month.month} 月已帶進待匯款' : '${month.month} 月已拿出待匯款', top: true);
      await _load();
    } catch (e) {
      if (!mounted) return;
      final stale = staleWriteOf(e);
      showMessage(context, stale?.message ?? friendlyError(e), error: true);
      if (stale != null) await _load();
    } finally {
      _busy.remove('confirm-salary');
    }
  }

  Widget _salaryTile() {
    final on = _confirms!.contains('salary');
    final label = salaryConfirmTitle(_month.month);
    return Card(
      margin: AppConfig.selfSignup ? EdgeInsets.zero : null,
      child: ReadOnlyGate(label: label, child: SwitchListTile(
        key: const Key('payable-confirm-salary'),
        value: on,
        onChanged: _setSalary,
        title: Text(label),
        subtitle: Text(salaryListingHint(on), style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
      )),
    );
  }

  /// 廠商分頁：還沒在帳務勾「已核對」的不會列進來，說還差幾家、到哪裡勾（老闆 2026-12-22：核對只放在帳務）
  String? _vendorWaiting() {
    final v = _vendors;
    if (v == null) return _vendorsFailed ? '讀不到廠商核對進度，往下拉重新整理再看一次。' : null;
    if (v.waiting == 0 && v.unnamed.isEmpty) return null;
    final again = v.rows.where((x) => !x.done && x.changed).length;
    return [
      if (v.waiting > 0) '還有 ${v.waiting} 家沒核對，到「帳務」勾「已核對」就會列進來。',
      if (again > 0) '其中 $again 家的進貨後來變了，要重新核對。',
      if (v.unnamed.isNotEmpty) '另外有 ${v.unnamed.length} 筆進貨沒寫廠商，補上廠商才能核對。',
    ].join();
  }

  /// 這個人原本的身分（從帳務分頁進來的是「帳務那一塊」的身分，會被當成老闆；Codex P2）
  Membership get _raw {
    try {
      return AppScope.of(context).memberships.where((x) => x.storeId == _sid).firstOrNull ?? widget.membership;
    } catch (_) {
      return widget.membership;
    }
  }

  /// 看不看得到員工薪資。店長的薪資是整家店的設定，光看身分不知道，要問資料庫
  /// （原本關掉了還放著開關，按了只說讀取失敗；GPT 複驗 RP26B-06）
  bool _payrollOk = true;
  bool get _seesPayroll => _payrollOk && _raw.sees('payroll');

  /// 看不看得到整個月的進貨。看不到的人只有每一家要付多少：逐筆的讀回來是空的，原本寫「找不到這家的進貨」，像是漏登（GPT 複驗 RP26C-02）
  bool get _seesBuys => AppScope.of(context).seesMonthBuys(_sid);

  List<Widget> _tabBody(List<PayableItem> items) {
    final list = payablesInTab(items, _tab);
    final out = <Widget>[];
    if (_tab == 'salary' && _seesPayroll && _confirms != null) {
      out.add(_salaryTile());
      out.add(const SizedBox(height: 8));
    }
    // 一筆員工薪資都沒有：其他支出「列入薪資」的（ops 0381）照樣列，下面這兩句也照樣講
    final noStaff = _tab == 'salary' && !list.any((i) => i.isStaffPay);
    // 還沒校對完：不是「沒有要匯的」，是還沒列進來（ChatGPT 驗收 ZG-11）
    final waiting = noStaff && _confirms != null && !_confirms!.contains('salary');
    final unchecked = _tab == 'vendor' ? _vendorWaiting() : null;
    if (noStaff && !_seesPayroll) {
      // 帳務開、薪資關：員工薪資和帳號不列（ops 0304，老闆 2026-12-18，GPT CR-AC-43）
      out.add(_salaryNote(const Key('payable-salary-hidden'), '員工薪資和帳號只有看得到「薪資」的人看得到，要匯薪資請找老闆。', alone: list.isEmpty));
    } else if (unchecked != null && list.isEmpty) {
      out.add(Padding(
        key: const Key('payable-waiting'),
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Text('${_month.month} 月還沒有列入的廠商款。\n$unchecked',
            textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, height: 1.5)),
      ));
    } else if (waiting) {
      out.add(_salaryNote(const Key('payable-waiting'), '${_month.month} 月${list.isEmpty ? '' : '員工'}薪資尚未列入。核對好實發金額後，打開上方開關。',
          alone: list.isEmpty, warn: true));
    } else if (list.isEmpty && _tab == 'salary' && _recheck != null) {
      out.add(_salaryNote(const Key('payable-salary-empty'), '薪資草稿裡還沒有要匯的，先到「薪資」照班表帶入。', alone: true));
    } else if (list.isEmpty) {
      out.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Text(
            '${_month.month} 月${_tab == 'vendor' && _vendors == null ? '還沒有列入的' : '沒有要匯的'}${switch (_tab) {
              'vendor' => '月結廠商貨款',
              'salary' => '薪資',
              'rent' => '租金',
              _ => '其他款項',
            }}。',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted)),
      ));
    }
    if (list.isNotEmpty) {
      if (unchecked != null) {
        out.add(Padding(
          key: const Key('payable-unchecked'),
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text(unchecked, style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.45)),
        ));
      }
      out.add(_sectionHeader(_tab, list));
      out.add(const SizedBox(height: 6));
      // 廠商：酒水、餐食、雜項分段，各段金額從高到低（老闆 2026-12-09）
      final ctx = _vendorCtx;
      final groups = _tab == 'vendor' && ctx != null ? vendorPayableGroups(list, ctx.$1, ctx.$2, ctx.$3, payee: _payee) : null;
      if (groups != null) {
        for (final (cat, items) in groups) {
          out.add(Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 6),
            child: Row(children: [
              Expanded(
                child: Text(cat,
                    key: Key('payable-cat-$cat'),
                    style: TextStyle(color: AppColors.primary, fontSize: AppType.small, fontWeight: FontWeight.w600)),
              ),
              Text(ntd(items.fold<double>(0, (t, i) => t + i.amount)),
                  style: TextStyle(color: AppColors.primary, fontSize: AppType.small, fontWeight: FontWeight.w600)),
            ]),
          ));
          for (final it in items) {
            out.add(_tile(it));
            out.add(const SizedBox(height: 8));
          }
        }
        return out; // 廠商分頁下面沒有其他按鈕
      }
      String? last;
      for (final it in list) {
        // 其他：固定支出、手動加的各自一個小標；薪資：員工薪資、其他支出列進來的也是
        if ((_tab == 'other' || _tab == 'salary') && it.kindLabel != last && list.any((x) => x.kindLabel != it.kindLabel)) {
          out.add(Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 6),
            child: Text(it.kindLabel,
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: FontWeight.w600)),
          ));
        }
        last = it.kindLabel;
        out.add(_tile(it));
        out.add(const SizedBox(height: 8));
      }
    }
    if (_tab == 'other' || _tab == 'rent') {
      out.add(SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          key: const Key('payable-manual-add'),
          onPressed: () => _editManual(null, category: _tab == 'rent' ? 'rent' : 'other'),
          icon: const Icon(Icons.add),
          label: const Text('手動加一筆'),
        ),
      ));
      // 手動加的不算成本、損益（老闆 2026-12-13，三家都放；GPT63U #07）
      out.add(const SizedBox(height: 8));
      out.add(_manualNote(const Key('payable-manual-note')));
    }
    return out;
  }

  /// 薪資頁少了員工薪資時的說明：[alone]＝這一頁沒有別的（放中間），不然放在清單上面一小行
  Widget _salaryNote(Key key, String text, {required bool alone, bool warn = false}) => Padding(
        key: key,
        padding: alone ? const EdgeInsets.symmetric(vertical: 24) : const EdgeInsets.fromLTRB(4, 0, 4, 12),
        child: Text(text,
            textAlign: alone ? TextAlign.center : TextAlign.start,
            style: TextStyle(
                color: warn && !alone ? AppColors.warn : AppColors.muted, fontSize: alone ? null : AppType.small, height: 1.5)),
      );

  Widget _manualNote(Key key) => Container(
        key: key,
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: AppColors.warn.withValues(alpha: 0.08),
          border: Border.all(color: AppColors.warn.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(Icons.info_outline, size: 16, color: AppColors.warn),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(PayablesScreenNote.text,
                style: TextStyle(color: AppColors.text, fontSize: AppType.small, height: 1.5)),
          ),
        ]),
      );

  /// 這個月的帳、下個月幾號付；那個月沒有這一天就是月底（跟待匯款明細同一套，Codex P2：1 月的帳 31 號付＝2/28，不是 3/3）
  DateTime _dueOf(int day) {
    final last = DateTime(_month.year, _month.month + 2, 0).day;
    return DateTime(_month.year, _month.month + 1, day.clamp(1, last));
  }

  /// 刪掉／停用手動那一筆前的確認：寫出是哪一筆、哪個月的帳、之後的月份會不會跟著不見（GPT63U #06）
  Future<bool> _confirmStop(PayableManual cur, int payMonth) async {
    final stopping = cur.recurring && cur.fromMonth != null && _month.isAfter(cur.fromMonth!);
    final effect = stopping
        ? '從 ${_month.month} 月的帳（$payMonth 月付）起不再出現；之前月份的帳不會動。'
        : cur.recurring
            ? '這是每個月都有的，刪掉後每個月的帳都不會再出現，刪了救不回來。'
            // 那個月沒有這一天就寫月底（GPT63E：11 月的帳設 31 號，原本寫「11 月 31 號付」）
            : '只刪 ${_month.month} 月的帳（${_dueOf(cur.payDay).month}/${_dueOf(cur.payDay).day} 付）這一筆，其他月份不受影響。';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(stopping ? '從 ${_month.month} 月起不用了？' : '刪掉這一筆？'),
        // 單次的寫到期日，只有每個月都有的才寫「每月幾號付」（GPT63D-05）
        content: Text(
            '「${cur.name}」${ntd(cur.amount)}，'
            '${cur.recurring ? '每月 ${cur.payDay} 號付' : '${DateFormat('yyyy/M/d').format(_dueOf(cur.payDay))} 到期'}\n\n$effect',
            style: const TextStyle(height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('先不要')),
          FilledButton(
            key: const Key('manual-stop-confirm'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(stopping ? '確定不用了' : '確定刪掉'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// 手動加一筆／改（ops 0226）：[it] 空白＝新增（從現在看的這個月的帳開始）
  Future<void> _editManual(PayableItem? it, {String category = 'other'}) async {
    if (_manualBusy) return;
    _manualBusy = true;
    try {
      await _editManualOnce(it, category);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      _manualBusy = false;
    }
  }

  Future<void> _editManualOnce(PayableItem? it, String category) async {
    final store = _sid;
    final month = _month;
    final repo = _repo;
    final user = repo.currentUserId;
    String? requestId;
    PendingPayable? pending;
    if (it == null) {
      if (AppConfig.demo) {
        requestId = const Uuid().v4();
      } else {
        if (user == null) return;
        pending = PendingPayable(await SharedPreferences.getInstance(), user, store, month);
        final previous = await pending.read();
        if (!mounted || _sid != store || _month != month || user != repo.currentUserId) return;
        requestId = await _prepareManual(repo, store, month, pending, previous);
        if (requestId == null) return;
      }
    }
    PayableManual? cur;
    if (it != null) {
      try {
        // 正在看的那個月用的那一段（改金額只影響改的那個月起，ops 0361）
        cur = (await _repo.payableManuals(_sid)).where((x) => x.id == it.manualId).firstOrNull?.at(month).item;
      } catch (e) {
        if (mounted) showMessage(context, friendlyError(e), error: true);
        return;
      }
      if (cur == null) {
        if (mounted) showMessage(context, '這一筆已經不在了，請重新整理', error: true);
        return;
      }
    }
    if (!mounted) return;
    final name = TextEditingController(text: cur?.name ?? '');
    final amount = TextEditingController(text: cur == null ? '' : cur.amount.round().toString());
    final day = TextEditingController(text: '${cur?.payDay ?? 10}');
    final payee = TextEditingController(text: cur?.payee ?? '');
    final bank = TextEditingController(text: cur?.bank ?? '');
    final account = TextEditingController(text: cur?.account ?? '');
    final note = TextEditingController(text: cur?.note ?? '');
    // 關掉過、這個月是最後一個月：開關是關的，再打開就接著往下每個月都有
    var recurring = cur != null && cur.recurring && !cur.endsAt(month);
    var cat = cur?.category ?? category;
    var errs = <String, String>{};
    final payMonth = DateTime(_month.year, _month.month + 1).month;
    // 'save'、'stop'
    final act = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(cur == null ? '手動加一筆' : '改「${cur.name}」'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<String>(
                  key: const Key('manual-category'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'rent', label: Text('租金')),
                    ButtonSegment(value: 'other', label: Text('其他')),
                  ],
                  selected: {cat},
                  onSelectionChanged: (x) => setD(() => cat = x.first),
                ),
              ),
              const SizedBox(height: 12),
              // 一打開就看得到：手動加的不算成本、損益（老闆 2026-12-13，三家都放）
              _manualNote(const Key('manual-pl-note')),
              const SizedBox(height: 4),
              TextField(
                  key: const Key('manual-name'),
                  controller: name,
                  maxLength: 40,
                  decoration: InputDecoration(labelText: '名稱（例：勞健保費）', errorText: errs['name'])),
              NumberField(
                  key: const Key('manual-amount'),
                  controller: amount,
                  decimals: false,
                  decoration: InputDecoration(labelText: '金額', prefixText: '\$ ', errorText: errs['amount'])),
              const SizedBox(height: 8),
              NumberField(
                  key: const Key('manual-day'),
                  controller: day,
                  grouping: false,
                  maxDigits: 2,
                  // 單次的不寫「每月」（GPT63D-05）
                  decoration: InputDecoration(
                      labelText: recurring ? '每月幾號付' : '$payMonth 月幾號付', suffixText: '號', errorText: errs['day'])),
              const SizedBox(height: 4),
              SwitchListTile(
                key: const Key('manual-recurring'),
                contentPadding: EdgeInsets.zero,
                value: recurring,
                onChanged: (v) => setD(() => recurring = v),
                title: const Text('每個月都有'),
                subtitle: Text(payableScopeText(month: month, recurring: recurring, cur: cur),
                    key: const Key('manual-scope'),
                    style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
              ),
              TextField(
                  key: const Key('manual-payee'),
                  controller: payee,
                  maxLength: 60,
                  decoration: const InputDecoration(labelText: '收款人（選填）')),
              TextField(
                  key: const Key('manual-bank'),
                  controller: bank,
                  maxLength: 60,
                  decoration: const InputDecoration(labelText: '銀行（選填）', hintText: '例：玉山 808')),
              TextField(
                  key: const Key('manual-account'),
                  controller: account,
                  maxLength: 40,
                  decoration: const InputDecoration(labelText: '帳號（選填）')),
              TextField(
                  key: const Key('manual-note'),
                  controller: note,
                  maxLength: 60,
                  decoration: const InputDecoration(labelText: '備註（選填）')),
            ]),
          ),
          actions: [
            if (cur != null)
              TextButton(
                key: const Key('manual-stop'),
                onPressed: () => Navigator.pop(ctx, 'stop'),
                child: Text(
                    cur.recurring && cur.fromMonth != null && _month.isAfter(cur.fromMonth!)
                        ? '從 ${_month.month} 月起不用了'
                        : '刪掉這一筆',
                    style: TextStyle(color: AppColors.bad)),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              key: const Key('manual-save'),
              onPressed: () {
                errs = payableManualErrors(name: name.text, amount: amount.text, day: day.text);
                if (errs.isNotEmpty) {
                  setD(() {});
                  return;
                }
                Navigator.pop(ctx, 'save');
              },
              child: const Text('儲存'),
            ),
          ],
        ),
      ),
    );
    if (act == null || !mounted || store != _sid || month != _month || user != repo.currentUserId) return;
    // 刪掉、停用前先確認（GPT63U #06：原本一按就刪，沒說會不會影響之後的月份）
    if (act == 'stop' && !await _confirmStop(cur!, payMonth)) return;
    if (!mounted) return;
    try {
      if (act == 'stop') {
        final r = await _repo.stopPayableManual(_sid, cur!.id!, _month);
        if (!mounted) return;
        showMessage(context, r == 'stopped' ? '「${cur.name}」從 ${_month.month} 月的帳起不再出現' : '已刪掉「${cur.name}」',
            top: true);
      } else {
        if (pending != null) await pending.begin(requestId!);
        if (!mounted || store != _sid || month != _month || user != repo.currentUserId) return;
        await repo.savePayableManual(
            store,
            month,
            PayableManual(
              id: cur?.id,
              updatedAtRaw: cur?.updatedAtRaw,
              name: name.text.trim(),
              amount: amountOf(amount.text, cur?.amount),
              payDay: int.parse(day.text.trim()),
              recurring: recurring,
              payee: payee.text,
              bank: bank.text,
              account: account.text,
              note: note.text,
              category: cat,
            ),
            requestId: requestId,
            resume: recurring && cur != null && cur.endsAt(month));
        if (pending != null) await pending.finish(requestId!);
        if (!mounted) return;
        showMessage(context, cur == null ? '已加進待匯款' : '已儲存', top: true);
      }
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      // 可能其實存好了、只是沒收到回應：重讀，畫面上看得到（Codex P2）
      if (mounted) await _load();
    }
  }

  Widget _summary(List<PayableItem> items) {
    final t = PayablesTotal.of(items);
    final saving = _busy.isNotEmpty;
    final done = t.unpaidCount == 0;
    // 全部匯完才打勾：還有廠商沒核對（還沒列進來）、或讀不到核對進度，都不說完成
    final clear = done && !saving && _vendors != null && _vendorWaiting() == null && _recheck == null;
    return SectionCard(
      child: Row(children: [
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('已列款項合計',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            Text(ntd(t.total),
                key: const Key('payables-total'),
                style: const TextStyle(
                    fontSize: AppType.display, fontWeight: FontWeight.w700)),
          ]),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(saving ? '正在儲存…' : done ? '清單內的款項已匯' : '還沒匯（${countText(t.unpaidCount)} 筆）',
                style: TextStyle(
                    color: clear ? AppColors.good : AppColors.muted,
                    fontSize: AppType.small)),
            Text(saving ? '—' : clear ? '✓' : ntd(t.unpaid),
                key: const Key('payables-unpaid'),
                style: TextStyle(
                    fontSize: AppType.heading,
                    fontWeight: FontWeight.w600,
                    color: clear ? AppColors.good : AppColors.text)),
          ]),
        ),
      ]),
    );
  }

  Widget _sectionHeader(String tab, List<PayableItem> list) {
    final t = PayablesTotal.of(list);
    return Row(children: [
      Expanded(
        child: Text(switch (tab) {
          'vendor' => '月結廠商',
          'salary' => list.any((i) => i.fromExpense) ? '薪資' : '員工薪資',
          'rent' => '租金',
          _ => '其他',
        },
            style: const TextStyle(
                fontSize: AppType.title, fontWeight: FontWeight.w600)),
      ),
      Text(
          t.unpaidCount == 0
              ? ntd(t.total)
              : '${ntd(t.total)}・還沒匯 ${ntd(t.unpaid)}',
          style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
    ]);
  }

  Widget _tile(PayableItem it) {
    final today = bizToday();
    final overdue = it.overdue(today);
    final soon = it.dueSoon(today);
    final dueColor =
        overdue ? AppColors.bad : (soon ? AppColors.warn : AppColors.muted);
    final days = it.dueDate
        .difference(DateTime(today.year, today.month, today.day))
        .inDays;
    final owed = it.paid ? it.owed : 0.0; // 匯過之後又多出來、還要補的
    final dueText = it.paid
        ? (it.autoPaid
            ? sw('進貨都已核銷')
            : '已匯款${it.paidAt == null ? '' : '（${dateText(it.paidAt!)}）'}')
        : overdue
            ? '${dateText(it.dueDate)} 到期・已過 ${-days} 天'
            : days == 0
                ? '今天到期'
                : '${dateText(it.dueDate)} 到期${soon ? '・還有 $days 天' : ''}';
    final acct = it.accountText;
    final busy = _busy.contains(it.key);
    return SectionCard(
      key: Key('payable-${it.key}'),
      padding: const EdgeInsets.fromLTRB(4, 8, 12, 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ReadOnlyGate(
          label: '${it.name}已匯款',
          child: Semantics(
            label: '${it.name}已匯款',
            child: Checkbox(
              key: Key('payable-check-${it.key}'),
              value: it.paid,
              onChanged:
                  it.autoPaid || busy ? null : (v) => _toggle(it, v ?? false),
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Text(it.name,
                      style: TextStyle(
                          fontSize: AppType.body,
                          fontWeight: FontWeight.w600,
                          color: it.settled ? AppColors.muted : AppColors.text)),
                ),
                // 勞健保・勞退是照投保級距試算的（ops 0287），跟已經校對的金額分開看得出來（BIZ-1218 #08）
                if (it.key == 'ins')
                  Padding(
                    padding: const EdgeInsets.only(left: 6, top: 2),
                    child: Text('試算', key: const Key('payable-ins-estimate'),
                        style: TextStyle(color: AppColors.warn, fontSize: AppType.caption, fontWeight: FontWeight.w600)),
                  ),
                const SizedBox(width: 8),
                Text(ntd(it.amount),
                    style: TextStyle(
                        fontSize: AppType.body,
                        fontWeight: FontWeight.w600,
                        color: it.settled ? AppColors.muted : AppColors.text)),
              ]),
              if (it.detail.isNotEmpty)
                Text(it.detail,
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
              // 月結廠商：同一家不分類別合併一行，點這裡看各類別的明細（老闆 2026-12-09）；
              // 同一個收款人合併過來的（ops 0231），點進去分開看每一家
              if (it.kind == 'vendor')
                Wrap(spacing: 4, children: [
                  if (_seesBuys || _membersOf(it).isNotEmpty)
                    TextButton.icon(
                      key: Key('vendor-detail-${it.key}'),
                      onPressed: () => _vendorDetail(it),
                      icon: const Icon(Icons.list_alt_outlined, size: 18),
                      label: Text(!_seesBuys
                          ? '看合併了哪幾家'
                          : _membersOf(it).isEmpty
                              ? (it.detail.contains('照請款') ? '看進貨明細' : '看各類別明細')
                              : '分開看各家明細'),
                    ),
                  if (_merges != null && (_items ?? const []).where((x) => x.kind == 'vendor').length > 1)
                    TextButton.icon(
                      key: Key('vendor-merge-${it.key}'),
                      onPressed: () => _mergeVendor(it),
                      icon: const Icon(Icons.merge_outlined, size: 18),
                      label: const Text('跟別家合併匯款'),
                    ),
                ]),
              const SizedBox(height: 2),
              Text(dueText,
                  style: TextStyle(
                      color: owed > 0 ? AppColors.muted : it.paid ? AppColors.good : dueColor,
                      fontSize: AppType.small,
                      fontWeight: overdue || soon
                          ? FontWeight.w600
                          : FontWeight.normal)),
              // 匯過之後金額變了（廠商又補一張單）：還差多少，補匯好按一下（ops 0361，測試報告 C-21）
              if (owed > 0) ...[
                Text('已匯 ${ntd(it.paidAmount!)}，還差 ${ntd(owed)}',
                    key: Key('payable-owed-${it.key}'),
                    style: TextStyle(color: AppColors.warn, fontSize: AppType.small, fontWeight: FontWeight.w600)),
                if (!it.needsRecheck)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: ReadOnlyGate(
                      label: '${it.name}補匯',
                      child: OutlinedButton.icon(
                        key: Key('payable-topup-${it.key}'),
                        onPressed: busy ? null : () => _toggle(it, true),
                        icon: const Icon(Icons.check, size: 18),
                        label: Text('${ntd(owed)} 補匯好了'),
                      ),
                    ),
                  ),
              ] else if (it.overpaid > 0)
                Text('已匯 ${ntd(it.paidAmount!)}，比現在的金額多 ${ntd(it.overpaid)}',
                    key: Key('payable-over-${it.key}'),
                    style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
              const SizedBox(height: 4),
              if (acct != null)
                Row(children: [
                  Expanded(
                    child: SelectableText(acct,
                        style: TextStyle(
                            fontSize: AppType.small, color: AppColors.text)),
                  ),
                  if ((it.account ?? '').trim().isNotEmpty)
                    CopyButton(text: it.account!.trim(), label: '複製帳號'),
                ])
              else if (_canFill(it))
                // 沒有帳號：直接點過去填（重測 12/10：「到廠商資料填」只是字，點不了）
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: Key('no-account-${it.key}'),
                    onPressed: () => _fillAccount(it),
                    icon: const Icon(Icons.account_balance_outlined, size: 18),
                    label: Text(it.kind == 'vendor' ? '還沒有帳號：到廠商資料填' : '還沒有帳號：到員工資料填'),
                  ),
                )
              else
                Text(it.key == 'ins' ? '照勞保局、健保署寄來的繳費單繳' : _noAccountHint(it.manualId != null ? 'manual' : it.fromExpense ? 'expense' : it.kind),
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
              if (_links[it.key] case final url?)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: Key('payable-source-${it.key}'),
                    onPressed: () => openExternal(gmailOpenUrl(url)),
                    icon: const Icon(Icons.mail_outline, size: 18),
                    label: const Text('看原信件'),
                  ),
                ),
              if (it.manualId != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: Key('manual-edit-${it.key}'),
                    onPressed: () => _editManual(it),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('改這一筆'),
                  ),
                ),
              if (it.payeeEditable)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: Key('payee-edit-${it.key}'),
                    onPressed: () => _editPayee(it),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: Text(acct == null ? '填收款帳號' : '改收款帳號'),
                  ),
                ),
            ]),
          ),
        ),
      ]),
    );
  }

  /// 併到這一筆的那幾家（ops 0231）
  List<String> _membersOf(PayableItem it) =>
      it.kind == 'vendor' ? mergedInto(it.name, _merges ?? const [], _month) : const [];

  /// 跟別家合併匯款（ops 0231，老闆 2026-12-09）：這家併到選的那一家，從這個月的帳起每個月都合併
  Future<void> _mergeVendor(PayableItem it) async {
    final others = [
      for (final x in _items ?? const <PayableItem>[])
        if (x.kind == 'vendor' && x.key != it.key) x,
    ]..sort((a, b) => b.amount.compareTo(a.amount));
    final target = await showModalBottomSheet<PayableItem>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            children: [
              Text('「${it.name}」跟哪一家匯給同一個人？',
                  style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text('合併成一筆，帳號、到期日照選的那一家；點進去可以分開看各家明細',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 8),
              for (final x in others)
                ListTile(
                  key: Key('merge-target-${x.key}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(x.name),
                  trailing: Text(ntd(x.amount)),
                  onTap: () => Navigator.pop(c, x),
                ),
            ],
          ),
        ),
      ),
    );
    if (target == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('合併匯款'),
        content: Text('「${it.name}」併到「${target.name}」，合計 ${ntd(it.amount + target.amount)}。\n'
            '從 ${_month.month} 月的帳開始，之後每個月都會自動合併；帳務、進貨頁照舊分開。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(key: const Key('merge-confirm'), onPressed: () => Navigator.pop(c, true), child: const Text('合併')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repo.setPayableVendorMerge(_sid, _month, it.name, target.name);
      if (!mounted) return;
      showMessage(context, '已合併成一筆：${target.name}');
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 拆開（ops 0231）：[name] 不再併到 [target]
  Future<bool> _unmerge(String name, String target) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('拆開，分開匯？'),
        content: Text('「$name」不再併到「$target」，之後每個月分開列。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(key: const Key('unmerge-confirm'), onPressed: () => Navigator.pop(c, true), child: const Text('拆開')),
        ],
      ),
    );
    if (ok != true || !mounted) return false;
    try {
      await _repo.clearPayableVendorMerge(_sid, name);
      if (!mounted) return false;
      showMessage(context, '已拆開：$name');
      await _load();
      return true;
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return false;
    }
  }

  /// 這家廠商這個月的月結進貨照類別分（跟帳務、進貨頁同一套：類別順序、舊類別合併、廠商認法）；
  /// 有別家併過來的（ops 0231），先分各家、各家再照類別分
  Future<void> _vendorDetail(PayableItem it) async {
    final repo = _repo, month = _month, seesBuys = _seesBuys;
    final members = _membersOf(it);
    final names = {it.name, ...members}.map((n) => n.toLowerCase()).toSet();
    // 照請款付的那幾家：廠商 → 請款金額
    final quick = {
      for (final v in _vendors?.rows ?? const <VendorTick>[])
        if (v.done && v.quickCents != null && names.contains(v.vendor!.toLowerCase())) v.vendor!.toLowerCase(): v,
    };
    double listedAmount(PayeePart part) {
      final cents = quick[part.vendor.toLowerCase()]?.quickCents;
      return cents == null ? part.total : cents / 100;
    }

    final future = () async {
      if (!seesBuys) return [for (final n in [it.name, ...members]) PayeePart(n, const [])];
      final list = await repo.billPurchases(_sid, month);
      final cats = await repo.costCategories().then<List<CostCategory>>((v) => v, onError: (_) => const <CostCategory>[]);
      final rules = await VendorRules.loadFor(repo, _sid, widget.membership.storeName, month);
      final result = members.isEmpty
          ? [PayeePart(it.name, vendorCategoryBreakdown(list, cats, rules, it.name))]
          : payeeBreakdown(list, cats, rules, it.name, members);
      // 照請款付、還沒補登進貨的合併成員也有金額，不能從各家明細消失。
      for (final MapEntry(:key, :value) in quick.entries) {
        if (!result.any((v) => v.vendor.toLowerCase() == key)) result.add(PayeePart(value.vendor!, const []));
      }
      return result;
    }();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: FutureBuilder<List<PayeePart>>(
          future: future,
          builder: (c, snap) {
            if (snap.hasError) {
              return Padding(padding: const EdgeInsets.all(24), child: Text(friendlyError(snap.error!)));
            }
            final vendors = snap.data;
            if (vendors == null) {
              return const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()));
            }
            return ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                children: [
                  Row(children: [
                    Expanded(
                      child: Text('${it.name}・${month.month} 月',
                          style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
                    ),
                    Text(ntd(it.amount), style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
                  ]),
                  const SizedBox(height: 4),
                  Text(
                      quick.isNotEmpty || it.detail.contains('照請款')
                          ? '上面是照廠商請款付的金額，下面是登記的進貨。成本照進貨算。'
                          : members.isEmpty
                          ? '同一家不分類別合併成一筆匯款；退貨照扣'
                          : '${[it.name, ...members].map((n) => '「$n」').join('')}匯給同一個人，合併成一筆；退貨照扣',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                  if (!seesBuys || quick.isEmpty && vendors.every((v) => v.parts.isEmpty))
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(seesBuys ? '找不到這家的進貨' : '進貨沒有開放給你看，各家多少請問老闆。', style: TextStyle(color: AppColors.muted)),
                    ),
                  for (final v in vendors) ...[
                    if (members.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      Row(children: [
                        Expanded(
                          child: Text(v.vendor,
                              key: Key('payee-part-${v.vendor}'),
                              style: const TextStyle(fontSize: AppType.body, fontWeight: FontWeight.w600)),
                        ),
                        if (seesBuys)
                          Text(ntd(listedAmount(v)),
                              style: const TextStyle(fontSize: AppType.body, fontWeight: FontWeight.w600)),
                      ]),
                      if (v.vendor.toLowerCase() != it.name.toLowerCase())
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            key: Key('unmerge-${v.vendor}'),
                            onPressed: () async {
                              if (await _unmerge(v.vendor, it.name) && c.mounted) Navigator.pop(c);
                            },
                            icon: const Icon(Icons.call_split, size: 18),
                            label: const Text('拆開，分開匯'),
                          ),
                        ),
                    ],
                    if (quick.containsKey(v.vendor.toLowerCase()))
                      Text(v.parts.isEmpty ? '還沒登記進貨，成本會少算' : '照請款付，登記的進貨是 ${ntdExact(v.total)}',
                          style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
                    for (final part in v.parts) ...[
                      const SizedBox(height: 16),
                      Row(children: [
                        Expanded(
                          child: Text(part.category,
                              style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600)),
                        ),
                        Text(ntd(part.total), style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600)),
                      ]),
                      for (final p in part.items)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 0, 0),
                          child: Row(children: [
                            Text(dateText(p.purchaseDate), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text((p.memo ?? '').trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                            ),
                            Text(ntd(p.amount), style: const TextStyle(fontSize: AppType.small)),
                          ]),
                        ),
                    ],
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// 填得了帳號的人才給按鈕：廠商資料照「進貨與成本」、員工資料照「員工資料」；只開帳務的人（會計）看得到要匯多少，填要請老闆
  bool _canFill(PayableItem it) => switch (it.kind) {
        'vendor' => _raw.sees('purchases') && _raw.inArea('purchases')!.isManager,
        'salary' => it.isStaffPay && _raw.sees('staff'), // 其他支出「列入薪資」的不是員工，帳號用「填收款帳號」
        _ => false,
      };

  /// 還沒有帳號的那一筆：廠商打開那一家的廠商資料（沒建過就新建、先填好名字），薪資打開那個人的員工資料
  Future<void> _fillAccount(PayableItem it) async {
    try {
      if (it.kind == 'vendor') {
        final all = await _repo.vendorContacts(_sid);
        final v = all.where((c) => c.name.trim().toLowerCase() == it.name.trim().toLowerCase()).firstOrNull;
        if (!mounted) return;
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) =>
                VendorContactFormScreen(membership: widget.membership, vendor: v, kind: 'monthly', initialName: it.name)));
      } else {
        final pid = it.key.startsWith('pay:') ? it.key.substring(4) : null;
        final e = (await _repo.staffDirectory(_sid)).where((x) => x.personId == pid).firstOrNull;
        if (!mounted) return;
        if (e == null) {
          showMessage(context, '找不到這個人的員工資料，請到「班表 → 員工資料」填', error: true);
          return;
        }
        await Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => StaffEditScreen(membership: widget.membership, entry: e)));
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return;
    }
    if (mounted) _load();
  }

  static String _noAccountHint(String kind) => switch (kind) {
        'salary' => '還沒有帳號，請老闆到員工資料補',
        'vendor' => '還沒有帳號，請老闆到廠商資料補',
        'manual' => '還沒有收款帳號：按「改這一筆」填',
        _ => '還沒有收款帳號',
      };
}

/// 手動加的待匯款只提醒付款的說明（老闆 2026-12-13 定的句子，三家一樣）
abstract final class PayablesScreenNote {
  static const text = '手動新增只提醒付款，不會算進成本和損益。要入帳請到「其他支出明細」新增。';
}
