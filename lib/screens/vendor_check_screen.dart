import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/vendor_check.dart';
import '../data/vendor_check_groups.dart';
import '../data/vendor_check_service.dart';
import '../data/vendor_check_summary.dart';
import '../services/clock.dart';
import '../services/vendor_statement_reader.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/month_switcher.dart';
import '../widgets/number_field.dart';
import '../widgets/photo_thumb.dart';
import '../widgets/read_only.dart';
import '../widgets/unsaved_guard.dart';
import 'payables_screen.dart' show PayablesScreen;
import 'vendor_camera_screen.dart';
import 'vendor_check_import.dart';
import 'vendor_check_purchase.dart';

part 'vendor_check_entry.dart';
part 'vendor_check_quick.dart';
part 'vendor_check_widgets.dart';
part 'vendor_check_review.dart';

const _quickEntryLabel = '輸入廠商請款金額';

/// 同一廠商、帳期只維護一份對帳紀錄。不在此畫面直接寫進貨或付款。
class VendorCheckScreen extends StatefulWidget {
  const VendorCheckScreen({
    super.key, required this.membership, required this.month, this.vendor, this.fromPayables = false,
    this.fromPurchaseRow = false,
  });
  final Membership membership;
  final DateTime month;
  final String? vendor;
  final bool fromPayables;
  final bool fromPurchaseRow;

  @override
  State<VendorCheckScreen> createState() => _VendorCheckScreenState();
}

class _VendorCheckScreenState extends State<VendorCheckScreen> {
  late VendorCheckService _service;
  Repository? _boundRepo;
  String? _user;
  bool _busy = false;
  bool _loading = true;
  String? _error;
  VoidCallback? _retry;
  List<Map<String, dynamic>> _vendors = [];
  final _finished = <String>{}; // 這次打開之後剛確認好的廠商（「下一家」跳過）
  VendorCheck? _check;
  VendorCheckResult? _result;
  late VendorReviewGroups _groups;
  String? _selected;
  bool _fromPurchaseRow = false;
  bool _paper = false;
  bool _choosing = false;
  int _sort = 0;
  String? _focus;
  int _generation = 0;
  final _scroll = ScrollController(keepScrollOffset: false);
  final _undo = <({String id, VendorCheckMark? before})>[];
  Timer? _tap;
  final _deferred = <String>{};
  late DateTime _month;
  bool get _owner => widget.membership.role == Role.owner;
  bool get _allowed => canCheckVendors(widget.membership);
  bool get _locked => _check?.locked == true || storeReadOnly(context) ||
      (!_owner && _check?.quickCents != null);
  bool get _canEdit => !_busy && !_locked && _check?.done == false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repo = AppScope.of(context).repo;
    if (!identical(repo, _boundRepo) || _user != repo.currentUserId) _start();
  }

  @override
  void didUpdateWidget(VendorCheckScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.membership.storeId != widget.membership.storeId ||
        oldWidget.month != widget.month || oldWidget.vendor != widget.vendor ||
        oldWidget.membership.role != widget.membership.role || oldWidget.membership.perms != widget.membership.perms) {
      _start();
    }
  }

  @override
  void dispose() {
    _tap?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _start({DateTime? overviewMonth}) {
    final repo = AppScope.of(context).repo;
    _boundRepo = repo;
    _user = repo.currentUserId;
    _generation++;
    _month = overviewMonth ?? DateTime(widget.month.year, widget.month.month);
    _selected = overviewMonth == null ? widget.vendor : null;
    _fromPurchaseRow = widget.fromPurchaseRow && _selected != null;
    _busy = false;
    _check = null;
    _vendors = [];
    _finished.clear();
    if (!_allowed) return;
    _service = VendorCheckService(membership: widget.membership, month: _month, repo: repo);
    _load();
  }

  void _top() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _select(String? name, {bool quick = false}) {
    if (_busy) return;
    _top();
    _selected = name;
    _fromPurchaseRow = false;
    _check = null;
    _load(openQuick: quick);
  }

  Future<void> _load({bool openQuick = false}) async {
    final generation = ++_generation;
    final name = _selected;
    final keepMode = _check != null;
    setState(() {
      _loading = true;
      _error = null;
      _retry = null;
      _undo.clear();
      _deferred.clear();
      _focus = null;
    });
    try {
      if (name == null) {
        final list = [...await _service.vendors()];
        if (!mounted || generation != _generation) return;
        int rank(Map<String, dynamic> item) => switch (item['status']) {
          'stale' => 0, 'active' => 1, 'waiting' => 2, 'done' => 4, _ => _legacyListed(item) ? 4 : 3,
        };
        list.sort((a, b) {
          final order = rank(a).compareTo(rank(b));
          return order != 0 ? order : (a['vendor'] as String? ?? '').compareTo(b['vendor'] as String? ?? '');
        });
        setState(() => _vendors = list);
      } else {
        final check = await _service.load(name);
        if (!mounted || generation != _generation) return;
        // 當月列款可固定舊名稱，進貨頁卻可能已改用新別名。不能從舊的進貨列
        // 直接打開另一個空帳，讓同一筆貨款被當成無進貨廠商再列一次。
        if (_fromPurchaseRow && check.rows.isEmpty) {
          _select(null);
          showMessage(context, '這家廠商的名稱或進貨已變動，請從本月對帳清單重新選擇。', top: true);
          return;
        }
        final result = evaluateVendorCheck(check, month: _month);
        setState(() {
          _check = check;
          _result = result;
          _groups = VendorReviewGroups(result);
          if (!keepMode) {
            // 有核對進度就接著做。新單先選方式，避免尚未選紙本就出現逐張儲存的按鈕。
            _choosing = AppConfig.selfSignup && !check.done && !_locked && check.statement == null &&
                check.marks.isEmpty && check.extras.isEmpty && check.total == null && check.count == null;
            _paper = !_choosing && check.statement == null &&
                (check.rows.isNotEmpty || check.extras.isNotEmpty || check.total != null || check.count != null);
          }
        });
        if (!check.enabled && !check.legacyMonth && !check.locked && _vendors.isEmpty) {
          unawaited(_readVendorCount(generation));
        }
        if (openQuick) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && generation == _generation && ModalRoute.of(context)?.isCurrent == true) {
              _quick(check, fromList: true);
            }
          });
        }
      }
    } catch (e) {
      if (mounted && generation == _generation) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  // 其他頁直達單一廠商時，背景讀取本月清單，不讓家數的載入擋住看單。
  Future<void> _readVendorCount(int generation) async {
    try {
      final items = await _service.vendors();
      if (mounted && generation == _generation && _allowed && _user == _service.repo.currentUserId) {
        setState(() => _vendors = items);
      }
    } catch (_) {
      // 讀不到仍說明對整個月的影響，不猜測家數。
    }
  }

  int? get _monthVendorCount {
    if (_vendors.isEmpty) return null;
    return <String>{
      for (final item in _vendors) if (item['vendor'] case final String name) name,
      if (_selected != null) _selected!,
    }.length;
  }

  Future<bool> _ask(String title, String submit, List<Widget> body) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start, children: body)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('回上一步')),
            FilledButton(key: const Key('vendor-check-confirm'), onPressed: () => Navigator.pop(dialog, true), child: Text(submit)),
          ],
        ),
      ) ?? false;

  // 所有操作都以打開時的快照及版號送出。掉線時不跳下一張，重送沿用完全相同的資料與代號。
  Future<void> _write(VendorCheck current, String action, Map<String, dynamic> data, String message,
      {String? requestId, VoidCallback? after}) async {
    if (!mounted || _busy || !_allowed || _locked || current != _check || _loading) return;
    final request = requestId ?? const Uuid().v4();
    final generation = _generation;
    setState(() {
      _busy = true;
      _error = null;
      _retry = null;
    });
    try {
      // 快速確認已在輸入頁核對金額及說明首次切換。存或清除草稿不切換整月。
      final quickAction = action == 'quick' || action == 'quick_draft' || action == 'quick_clear';
      if (!quickAction && (!current.enabled || current.legacyConfirmed) && requestId == null) {
        final go = await _ask(current.legacyConfirmed ? '改為逐筆核對這家廠商？' : '啟用本月逐家對帳？',
            current.legacyConfirmed ? '開始核對' : '啟用並儲存', [
          Text('${widget.membership.storeName}・${_monthName(_month)}', style: _heading),
          _gap,
          Text(_activationNote(current, _monthVendorCount)),
          _gap,
          _hint('已匯款紀錄保留。對帳不會自動付款。'),
        ]);
        if (!go || !mounted || generation != _generation || _locked) return;
      }
      final next = await _service.save(current, action, data, requestId: request);
      if (!mounted || generation != _generation) return;
      final result = evaluateVendorCheck(next, month: _month);
      setState(() {
        _check = next;
        _result = result;
        _groups = VendorReviewGroups(result);
        final advanced = next.revision > current.revision + 1 || next.snapshot != current.snapshot;
        if (next.done) _choosing = false;
        if (action == 'import') _paper = false;
        if (action == 'withdraw' && next.statement == null) {
          _paper = next.rows.isNotEmpty || next.extras.isNotEmpty;
        }
        if (advanced || action == 'import' || action == 'withdraw' || action == 'finish' || action == 'reopen' || action == 'quick') {
          _focus = null;
          _undo.clear();
          _deferred.clear();
        }
        if (!advanced) after?.call();
      });
      if (!current.enabled || current.legacyConfirmed || quickAction || action == 'finish' || action == 'reopen') {
        markOverviewDataChanged();
      }
      _top();
      if (next.revision > current.revision + 1 || next.snapshot != current.snapshot) {
        showMessage(context, '這家廠商另有更新，已載入最新進度。', top: true);
      } else if (message.isNotEmpty) {
        showMessage(context, message, top: true);
      }
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = friendlyError(e);
        if (e is VendorCheckException && e.retryable) {
          _retry = () => _write(current, action, data, message, requestId: request, after: after);
        }
      });
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<Map<String, dynamic>?> _edit(_EntryKind kind, {VendorCheckRow? row, VendorCheckLine? line}) {
    final v = _check;
    return Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(
      builder: (_) => _Entry(kind, _month, v?.vendor ?? '', row: row, line: line,
          total: kind == _EntryKind.totals ? v?.total : null, count: kind == _EntryKind.totals ? v?.count : null),
    ));
  }

  Future<void> _newVendor() async {
    final generation = _generation;
    final name = await _edit(_EntryKind.vendor);
    if (mounted && generation == _generation && name != null) _select(name['vendor'] as String);
  }

  Future<void> _import(VendorCheck v) async {
    if (!_canEdit) return;
    final generation = _generation;
    final payload = await showVendorCheckImport(context, storeName: widget.membership.storeName,
        reader: vendorStatementReader(_service, v, canContinue: () =>
            mounted && generation == _generation && _allowed && _canEdit && _check == v),
        vendor: v.vendor, month: _month, current: v, previous: v.statement?.lines ?? const []);
    if (!mounted || payload == null || _generation != generation || v != _check) return;
    if (payload['paper_only'] == true) {
      if (v.statement != null || v.total != null || v.count != null || payload['total'] == null) return;
      if (v.quickSupported && payload['use_quick'] == true) {
        await _quick(v, prefillCents: payload['total'] as int);
        return;
      }
      await _write(v, 'paper', {'total': payload['total'], 'count': payload['count']},
          '已記下總表，請繼續逐張核對', after: () => _paper = true);
      return;
    }
    await _write(v, 'import', payload, '帳單已比對');
  }

  Future<void> _camera(VendorCheck v) async {
    if (!_canEdit || !_allowed || _loading || _check != v || v.statement != null) return;
    final generation = _generation;
    final service = _service;
    bool valid() => mounted && generation == _generation && _allowed && !_locked &&
        !_loading && service.repo.currentUserId == _user && _user != null && _check == v;
    if (!v.enabled || v.legacyConfirmed) {
      final go = await _ask(v.legacyConfirmed ? '改為逐筆核對這家廠商？' : '啟用本月逐家對帳？', '繼續到相機說明', [
        Text('${widget.membership.storeName}・${_monthName(_month)}', style: _heading),
        _gap,
        Text(_activationNote(v, _monthVendorCount)),
        _gap,
        _hint('離開而未儲存不會啟用。翻單不會新增進貨或自動付款。'),
      ]);
      if (!go || !valid()) return;
    }
    var latest = v;
    var saving = false;
    await showVendorCamera(context, storeName: widget.membership.storeName, month: _month,
        current: v, canContinue: valid, save: (before, id, status, note) async {
      if (!valid() || saving || !identical(latest, before) || before.locked || before.done ||
          (status != 'ok' && status != 'clear')) {
        throw const VendorCheckException('請重新開啟對帳。');
      }
      saving = true;
      try {
        final next = await service.save(before, 'mark', {'id': id, 'status': status, 'note': note},
            requestId: const Uuid().v4());
        if (!before.enabled || before.legacyConfirmed) markOverviewDataChanged();
        if (!valid() || next.revision != before.revision + 1 || next.snapshot != before.snapshot) {
          throw const VendorCheckException('對帳已變動，請重新載入。');
        }
        return latest = next;
      } finally {
        saving = false;
      }
    });
    if (mounted && generation == _generation) await _load();
  }

  Future<void> _withdraw(VendorCheck v) async {
    final statement = v.statement;
    if (!_canEdit || statement == null || v != _check) return;
    if (v.waits.isNotEmpty) {
      showMessage(context, '這份電子帳單還有待回覆項目，請先確認回覆再撤回。', error: true);
      return;
    }
    final data = await _edit(_EntryKind.withdraw);
    if (!mounted || data == null || v != _check || !_canEdit) return;
    final go = await _ask('確定撤回這份帳單？', '確認撤回', [
      Text('${widget.membership.storeName}・${_monthName(_month)}'),
      Text(v.vendor, style: _heading),
      _gap,
      _pair('檔名', statement.filename),
      _pair('明細', '${statement.lines.length} 筆'),
      _pair('撤回原因', data['note'] as String),
      _gap,
      const Text('會移除這份帳單的比對結果，保留紙本進度和操作紀錄。原進貨、付款與本月逐家對帳設定不變。'),
    ]);
    if (mounted && go) {
      await _write(v, 'withdraw', {'fingerprint': statement.fingerprint, 'note': data['note']},
          '已撤回帳單，請選擇正確的廠商重新匯入。');
    }
  }

  Future<void> _finish(VendorCheck v) async {
    if (!_canEdit || _result?.ready != true) return;
    final result = _result!;
    final paper = v.statement == null;
    final go = await _ask('完成本期對帳', paper ? '已全部翻完，確認完成' : '確認完成對帳', [
      Text(v.vendor, style: _heading),
      _hint(_monthName(_month)),
      _gap,
      _pair('掌櫃進貨', _cash(result.bookCents)),
      _pair('廠商總額', result.vendorCents == null ? '未提供' : _cash(result.vendorCents!)),
      _pair('已相符', '${result.matched.length} 筆'),
      if (AppConfig.selfSignup && v.quickDraftCents != null)
        _hint('將依逐筆核對結果確認，清除原總額草稿 ${_cash(v.quickDraftCents!)}。',
            color: v.quickDraftCents == result.bookCents ? AppColors.muted : AppColors.warn),
      if (paper) ...[
        if (v.count != null) _pair('廠商提供張數', '${v.count} 張'),
        _gap, const Text('請確認紙本已全部翻完，手上沒有多出來的單據。'),
      ],
      _gap,
      _hint('完成後保留核對結果。請另至待匯款確認付款。'),
    ]);
    if (mounted && go) await _write(v, 'finish', {'all_seen': paper}, '已完成對帳，未變更付款紀錄');
  }

  Future<void> _reopen(VendorCheck v) async {
    if (v.quickCents != null && !_owner) return;
    final go = await _ask('重新核對這家廠商？', '重新核對', [
      Text('${v.vendor}・${_monthName(_month)}'),
      _gap,
      Text(v.quickCents == null
          ? '原本的比對紀錄會保留，重新完成前暫停列入待匯款。已匯款紀錄不變。'
          : '應付總額會改存草稿，這筆款項和同組合併款會暫停列入待匯款。已匯款的總額不能重新開啟。'),
    ]);
    if (mounted && go) await _write(v, 'reopen', {}, '已重新開啟對帳');
  }

  void _mode(bool paper) {
    if (_busy) return;
    _top();
    setState(() {
      _choosing = false;
      _paper = paper;
      _focus = null;
    });
  }

  Future<void> _totalsEntry(VendorCheck v) async {
    final data = await _edit(_EntryKind.totals);
    if (mounted && data != null && (data['count'] != v.count || data['total'] != v.total)) {
      await _write(v, 'paper', data, '已儲存紙本總表');
    }
  }

  Future<void> _extra(VendorCheck v) async {
    final data = await _edit(_EntryKind.extra);
    if (!mounted || data == null) return;
    final number = normalizeVendorNumber(data['number'] as String);
    if (v.extras.any((e) => normalizeVendorNumber(e.number) == number && e.cents == data['cents'] &&
        e.date == DateTime.parse(data['date'] as String))) {
      final another = await _ask('已記過相同的紙本', '確定是另一張', [
        const Text('同日已有相同單號、金額的紙本。請先確認手上確實有兩張不同的單據。'),
      ]);
      if (!another || !mounted) return;
    }
    if (number.isNotEmpty && v.rows.any((row) => normalizeVendorNumber(row.slip) == number)) {
      final ok = await _ask('掌櫃已有相同單號', '仍記為差異', [
        const Text('這可能是同一筆。請先找原單核對，確定手上多一張再記錄。'),
      ]);
      if (!ok || !mounted) return;
    }
    await _write(v, 'extra', data, '已記下紙本，沒有新增進貨');
  }

  @override
  Widget build(BuildContext context) {
    final v = _check;
    final visible = _allowed && !_loading && _error == null;
    final current = visible && v != null && _paper && !v.done ? _active(v) : null;
    final backToList = _selected != null && widget.vendor == null;
    final returnMonth = _month != DateTime(widget.month.year, widget.month.month) && Navigator.of(context).canPop();
    return PopScope<Object?>(
      canPop: !_busy && !backToList && !returnMonth,
      onPopInvokedWithResult: (popped, _) {
        if (popped || _busy) return;
        if (backToList) {
          _select(null);
        } else if (returnMonth) {
          Navigator.of(context).pop<DateTime>(_month);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('月結對帳'),
          actions: [
            if (_allowed) appBarAction(icon: Icons.refresh, label: '重讀', onPressed: _loading || _busy || _retry != null ? null : _load),
          ],
        ),
        body: SafeArea(top: false, child: !_allowed
            ? const ErrorView(message: '只有能管理進貨的老闆和店長可以對帳')
            : _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? _failure()
                    : Stack(children: [
                        AbsorbPointer(absorbing: _busy, child: RefreshIndicator(
                          onRefresh: () async { if (!_busy) await _load(); },
                          child: v == null ? _overview() : _detail(v, current),
                        )),
                        if (_busy) const LinearProgressIndicator(semanticsLabel: '儲存中'),
                      ])),
        bottomNavigationBar: visible && v != null && !_locked && (v.done || _paper || v.statement != null)
            ? _actions(v, current) : null,
      ),
    );
  }

  Widget _failure() => Center(child: SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.sync_problem_outlined, size: 40, color: AppColors.warn),
      _gap,
      Text(_retry == null ? '請重新讀取對帳資料' : '尚未確認是否已儲存', style: _heading),
      _gap,
      Text(_error!, textAlign: TextAlign.center),
      _gap,
      if (_retry != null) ...[
        _button('重送同一筆', _retry, key: const Key('vendor-check-retry')),
        _gap,
      ],
      _button('讀取最新進度', _load, primary: _retry == null),
    ]),
  ));

  bool _legacyListed(Map<String, dynamic> item) => VendorCheckProgress.previouslyConfirmed(item);

  String _monthRule(int assigned) {
    if (_vendors.any((v) => v['locked'] == true)) return '本月已鎖帳，只能查看。';
    if (_vendors.any((v) => v['legacy_month'] == true)) {
      return '本月已按進貨合計確認。改為逐家對帳後，其他已確認的廠商會保留。';
    }
    if (_vendors.any((v) => v['status'] == 'done' || v['legacy_confirmed'] == true)) {
      return '本月逐家確認後才列入待匯款。合併匯款需整組確認，已匯款紀錄保留。';
    }
    // 清單的 active 可能只是總額草稿，也可能已逐張儲存。首次啟用由單家明細的 enabled 判斷。
    return '本月共 $assigned 家。採逐家對帳時，確認後才列入待匯款。合併匯款需整組確認。';
  }

  /// 這家可以直接填請款總額（還沒確認、沒鎖帳）
  bool _canFill(Map<String, dynamic> item) =>
      item['vendor'] != null && item['status'] != 'done' && item['quick_supported'] == true &&
      item['locked'] != true && (_owner || item['quick_cents'] == null) && !storeReadOnly(context);

  /// 公版：確認完一家，直接接著填下一家（原本要回清單再點；驗收 2026-12-22）。
  /// [_vendors] 是進來時讀的清單，這次剛確認的記在 [_finished]
  String? _nextToFill(String current) {
    if (!AppConfig.selfSignup) return null;
    for (final item in _vendors) {
      final name = item['vendor'] as String?;
      if (name == null || name == current || _finished.contains(name)) continue;
      if (_canFill(item)) return name;
    }
    return null;
  }

  Widget _overview() {
    final progress = VendorCheckProgress.fromRows(_vendors);
    final done = progress?.confirmed ?? 0;
    final assigned = progress?.assigned ?? 0;
    final unassigned = progress?.unassigned ?? 0;
    return ListView.builder(
      key: PageStorageKey((widget.membership.storeId, _user, _month)),
      primary: false,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      itemCount: _vendors.length + 2,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Padding(padding: const EdgeInsets.only(bottom: 18), child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MonthSwitcher(
                month: _month, min: RevenueMonths.floor, max: bizMonth(),
                onChanged: (month) {
                  if (!_busy) _start(overviewMonth: month);
                },
              ),
              _hint(widget.membership.storeName),
              const SizedBox(height: 8),
              Text(progress == null ? '無法確認進度，請重新讀取' : assigned > 0 ? '已確認 $done / $assigned 家'
                  : unassigned > 0 ? '$unassigned 筆進貨未填廠商' : '本月還沒有月結進貨',
                  style: _digits.copyWith(fontSize: AppType.display)),
              if (assigned > 0) _progress(done, assigned, label: '已確認 $done 家，共 $assigned 家') else _gap,
              if (AppConfig.selfSignup && assigned > 0) _hint(_monthRule(assigned)),
              if (assigned > 0 && unassigned > 0)
                _hint('另有 $unassigned 筆未指定廠商，請回進貨補上。', color: AppColors.warn),
            ],
          ));
        }
        if (i > _vendors.length) {
          return Padding(padding: const EdgeInsets.only(top: 20), child: _button('其他廠商', _newVendor,
              primary: _vendors.isEmpty, icon: Icons.add, key: const Key('vendor-check-other')));
        }
        final item = _vendors[i - 1];
        final name = item['vendor'] as String?;
        final confirmed = item['status'] == 'done';
        final quick = confirmed ? item['quick_cents'] as int? : null;
        final draft = item['quick_draft_cents'] as int?;
        final book = item['cents'] as int;
        final legacy = _legacyListed(item);
        final showEntry = _canFill(item);
        final (status, color) = switch (item['status']) {
          'stale' => ('進貨已變更，請重查', AppColors.warn),
          _ when legacy => ('已按進貨合計確認', AppColors.muted),
          _ when quick != null => ('已確認總額', AppColors.good),
          _ when draft != null && !confirmed => ('總額草稿', AppColors.primary),
          'active' => ('核對中', AppColors.primary),
          'waiting' => ('待廠商回覆', AppColors.warn),
          'done' => ('已完成', AppColors.good),
          _ => ('尚未核對', AppColors.muted),
        };
        return Column(children: [
          if (i != 1) Divider(height: 1, color: AppColors.line),
          InkWell(
            key: name == null ? null : ValueKey('vendor-check-open-$name'),
            onTap: name == null ? null : () => _select(name),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: showEntry ? 9 : 16),
              child: LayoutBuilder(builder: (context, bounds) => Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  // 操作跟著廠商名稱走。名稱太長時，按鈕在左欄換行，金額保持靠右。
                  Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text(name ?? '尚未填寫廠商', style: _heading),
                    if (showEntry)
                      OutlinedButton(
                        key: ValueKey('vendor-check-fill-$name'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          tapTargetSize: MaterialTapTargetSize.padded,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          side: BorderSide(color: AppColors.line),
                        ),
                        onPressed: () => _select(name, quick: true),
                        child: const Text(_quickEntryLabel),
                      ),
                  ]),
                  if (!showEntry) const SizedBox(height: 5),
                  _hint(name == null ? '請先回進貨補上廠商' : '${item['count']} 筆・$status', color: color),
                  if (draft != null && !confirmed) _hint('草稿 ${_cash(draft)}', color: AppColors.primary),
                  if (quick != null && quick != book)
                    _hint(item['count'] == 0 ? '未登進貨' : '差 ${_cash((quick - book).abs())} 待查', color: AppColors.warn),
                ])),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: bounds.maxWidth * .4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    _hint(quick == null ? '進貨合計' : '本期應付'),
                    const SizedBox(height: 3),
                    _amount(quick ?? book, size: AppType.title),
                  ]),
                ),
                if (!showEntry && name != null)
                  Icon(Icons.chevron_right, color: AppColors.muted),
              ])),
            ),
          ),
        ]);
      },
    );
  }

  // 儲存成功才移到下一筆，重讀或切換廠商時丟棄上一份快照的撤回紀錄。
  List<VendorCheckRow> _ordered(VendorCheck v) {
    final sorted = [...v.rows];
    sorted.sort((a, b) {
      var by = _sort == 2 ? a.normalized.compareTo(b.normalized) : 0;
      if (by == 0) by = _sort == 1 ? b.day.compareTo(a.day) : a.day.compareTo(b.day);
      if (by == 0) by = a.normalized.compareTo(b.normalized);
      return by == 0 ? a.id.compareTo(b.id) : by;
    });
    return sorted;
  }

  List<VendorCheckRow> _queue(VendorCheck v) {
    final matched = {for (final m in _result!.matched) m.book?.id};
    final queue = _ordered(v).where((r) => v.markFor(r) == null && !matched.contains(r.id));
    return [...queue.where((r) => !_deferred.contains(r.id)), ...queue.where((r) => _deferred.contains(r.id))];
  }

  VendorCheckRow? _active(VendorCheck v) =>
      (_focus == null ? null : v.rows.where((r) => r.id == _focus).firstOrNull) ?? _queue(v).firstOrNull;

  void _jumpToCard(String id) {
    _top();
    setState(() {
      _choosing = false;
      _paper = true;
      _focus = id;
    });
  }

  void _skip(VendorCheck v, VendorCheckRow row) {
    final queue = _queue(v);
    final at = queue.indexWhere((r) => r.id == row.id);
    _top();
    setState(() {
      _focus = null;
      if (at >= 0) {
        _deferred.add(row.id);
        if (queue.every((r) => _deferred.contains(r.id))) _deferred.clear();
      }
    });
    if (at != -1) {
      showMessage(context, queue.length == 1 ? '只剩這一張待核對，可稍後再回來。' : '已跳過，這張仍待核對。', top: true);
    }
  }

  Future<void> _record(VendorCheck v, VendorCheckRow row, {bool issue = false}) async {
    if (!_canEdit || !issue && _tap?.isActive == true) return;
    _tap?.cancel();
    _tap = Timer(const Duration(milliseconds: 400), () {});
    final data = issue
        ? await _edit(_EntryKind.flag, row: row)
        : <String, dynamic>{'id': row.id, 'status': 'ok', 'note': ''};
    if (!mounted || data == null || v != _check) return;
    final previous = v.markFor(row);
    if (previous != null && previous.status != 'ok' && !issue) {
      final go = await _ask('這張的差異已確認？', '確認紙本相符', [
        Text(_slipNo(row.slip), style: _heading),
        if (previous.note.isNotEmpty) Text(previous.note),
        _gap,
        _hint('會把這張的紙本註記換成相符，電子帳單仍會另外比對。'),
      ]);
      if (!mounted || !go) return;
    }
    await _write(v, 'mark', data, issue ? '已記在待確認清單' : '', after: () {
      _undo.add((id: row.id, before: previous));
      _deferred.remove(row.id);
      _focus = null;
    });
  }

  Future<void> _undoLast(VendorCheck v) async {
    if (!_canEdit || _undo.isEmpty) return;
    final previous = _undo.last;
    await _write(v, 'mark', {
      'id': previous.id,
      'status': previous.before?.status ?? 'clear',
      'note': previous.before?.note ?? '',
    }, '已撤回上一張', after: () {
      _focus = previous.id;
      _undo.removeLast();
    });
  }

  Widget _actions(VendorCheck v, VendorCheckRow? current) {
    final result = _result!;
    final Widget action;
    if (v.done) {
      action = _doneActions(v);
    } else if (_paper && current != null) {
      action = Row(children: [
        Expanded(flex: 4, child: _button('這張有問題', () => _record(v, current, issue: true),
            primary: false, key: const Key('vendor-check-issue'))),
        const SizedBox(width: 10),
        Expanded(flex: 6, child: _button('相符，下一張', () => _record(v, current),
            icon: Icons.check, key: const Key('vendor-check-ok'))),
      ]);
    } else if (result.ready) {
      action = _button('完成對帳', () => _finish(v),
          icon: Icons.check_circle_outline, key: const Key('vendor-check-finish'));
    } else if (result.issues.isNotEmpty) {
      action = _button(result.pending.isEmpty ? '查看待回覆' : '確認下一筆', () => _review(v, result.issues.first),
          icon: Icons.arrow_forward, key: const Key('vendor-check-next'));
    } else if (v.quickSupported && validQuickCents(result.vendorCents) &&
        result.gapCents != null && result.gapCents != 0) {
      action = _button('按帳單總額確認', () => _quick(v, prefillCents: result.vendorCents),
          key: const Key('vendor-check-use-statement'));
    } else if (v.total != null || v.count != null) {
      action = _button('檢查紙本總表', () => _totalsEntry(v));
    } else {
      action = _button('記下多出來的紙本', () => _extra(v), key: const Key('vendor-check-extra'));
    }
    return DecoratedBox(
      decoration: BoxDecoration(color: AppColors.card, border: Border(top: BorderSide(color: AppColors.line))),
      child: SafeArea(top: false, child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
        child: AbsorbPointer(absorbing: _busy, child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_paper && !v.done && (v.rows.isNotEmpty || v.extras.isNotEmpty || v.total != null || v.count != null))
            SizedBox(width: double.infinity, child: Wrap(alignment: WrapAlignment.spaceBetween, children: [
              TextButton(key: const Key('vendor-check-undo'), onPressed: _undo.isEmpty ? null : () => _undoLast(v),
                  child: const Text('撤回上張')),
              TextButton(key: const Key('vendor-check-extra'), onPressed: () => _extra(v), child: const Text('多一張')),
              if (current != null)
                TextButton(key: const Key('vendor-check-skip'), onPressed: () => _skip(v, current),
                    child: Text(_focus == null || v.markFor(current) == null ? '跳過' : '回上一步')),
            ]))
          else
            const SizedBox(height: 6),
          action,
        ])),
      )),
    );
  }

  Widget _tab(String label, bool paper, IconData icon) {
    final selected = !_choosing && _paper == paper;
    final color = selected ? AppColors.primary : AppColors.muted;
    return Expanded(child: Semantics(selected: selected, button: true, child: InkWell(
      key: Key(paper ? 'vendor-check-paper' : 'vendor-check-electronic'),
      onTap: () => _mode(paper),
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 6),
        decoration: BoxDecoration(color: selected ? AppColors.cardHigh : null, borderRadius: BorderRadius.circular(AppRadius.sm)),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (!AppConfig.selfSignup) ...[
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 6),
          ],
          Flexible(child: Text(label, style: TextStyle(color: color, fontWeight: AppFont.heading))),
        ]),
      ),
    )));
  }

  Widget _methodPicker(VendorCheck v) {
    final count = _monthVendorCount;
    final scope = count == null ? '本月' : '本月 $count 家';
    Widget choice(String id, String label, IconData icon, VoidCallback pick) => ListTile(
      key: Key('vendor-check-$id'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      leading: Icon(icon, color: AppColors.primary),
      title: Text(label),
      trailing: const Icon(Icons.chevron_right),
      onTap: pick,
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!_locked && (v.legacyConfirmed || v.legacyMonth))
        _hint('改為逐筆核對後，這家完成前暫停列入待匯款。其他已確認的廠商保留。', color: AppColors.warn)
      else if (!_locked && !v.enabled)
        _hint('確認總額或儲存核對結果後，$scope改為逐家對帳。已確認的廠商才列入待匯款。', color: AppColors.warn),
      if (v.quickDraftCents != null && !_locked)
        _hint('總額草稿 ${_cash(v.quickDraftCents!)}・尚未採用', color: AppColors.primary)
      else if (v.quickCents != null && !_locked)
        _hint('進貨已變更，請重新確認上次的總額 ${_cash(v.quickCents!)}。', color: AppColors.warn),
      if (_choosing) ...[
        _gap,
        _pair('本期進貨 ${v.rows.length} 筆', _cash(_result!.bookCents)),
        _gap,
        const Text('廠商給你什麼？', style: _heading),
        const SizedBox(height: 8),
        Material(
          color: AppColors.card, borderRadius: BorderRadius.circular(AppRadius.md),
          child: Column(children: [
            if (v.quickSupported && !_locked) ...[
              choice('quick', '只有總額', Icons.payments_outlined, () => _quick(v)),
              const Divider(height: 1),
            ],
            choice('electronic', '電子帳單', Icons.upload_file_outlined, () => _mode(false)),
            const Divider(height: 1),
            choice('paper', '紙本單據', Icons.receipt_long_outlined, () => _mode(true)),
          ]),
        ),
      ] else ...[
        const SizedBox(height: 8),
        DecoratedBox(
          decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(AppRadius.md)),
          child: Padding(padding: const EdgeInsets.all(4), child: Row(children: [
            if (v.quickSupported && !_locked)
              Expanded(child: TextButton(
                key: const Key('vendor-check-quick'), onPressed: () => _quick(v),
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
                child: const Text('只有總額'),
              )),
            _tab('電子帳單', false, Icons.table_chart_outlined),
            _tab('紙本單據', true, Icons.receipt_long_outlined),
          ])),
        ),
      ],
    ]);
  }

  Widget _detail(VendorCheck v, VendorCheckRow? current) {
    final result = _result!;
    final time = v.completedAt == null ? null : toTaipei(v.completedAt!);
    final statement = v.statement;
    final count = result.matched.length;
    // 待確認的單據已在下方按工作分組。只排除重複的筆數訊息，保留真正的結案檢查。
    final reminders = result.blockers.where((s) => s != '還有 ${result.pending.length} 筆待確認');
    final emptyTab = !_paper && statement == null && !v.done;
    return ListView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        InkWell(
          onTap: () => _select(null),
          child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _hint('${widget.membership.storeName}・${_monthName(_month)}'),
              const SizedBox(height: 4),
              Text(v.vendor, style: _heading.copyWith(fontSize: AppType.heading)),
            ])),
            const SizedBox(width: 6),
            Icon(Icons.expand_more, color: AppColors.primary, semanticLabel: '切換廠商或月份'),
          ])),
        ),
        if (_locked) ...[
          _hint(v.locked ? '本月已鎖帳，只能查看。' : v.quickCents != null && !_owner
              ? '老闆已確認總額，只有老闆能修改。' : '目前只能查看。', color: AppColors.warn), _gap,
        ],
        if (v.done) ...[
          _gap,
          _tag(v.quickCents != null ? '只確認總額，未核明細' : '已完成對帳', AppColors.good, icon: Icons.check_circle_outline),
          const SizedBox(height: 8),
          _hint([
            if (v.completedName != null) v.completedName!,
            if (time != null) '${dateText(time)} ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
            '付款另行處理',
          ].join('・')),
          if (v.quickCents != null) ...[_gap, _quickSummary(v, result)],
          _hint('合併匯款要整組確認後才列入待匯款。'),
        ] else if (AppConfig.selfSignup) ...[
          _methodPicker(v),
        ] else ...[
          if (v.legacyConfirmed || v.legacyMonth && v.rows.isNotEmpty)
            _hint('已按整月進貨合計確認，未逐筆核對。'),
          if (v.quickSupported && !_locked) ...[
            const SizedBox(height: 6),
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(
              key: const Key('vendor-check-quick'), onPressed: () => _quick(v),
              icon: const Icon(Icons.payments_outlined, size: 18),
              label: const Text(_quickEntryLabel),
            )),
            if (v.quickDraftCents != null)
              _hint('草稿 ${_cash(v.quickDraftCents!)}・尚未採用這個金額', color: AppColors.primary)
            else if (v.quickCents != null)
              _hint('進貨已變更，請重新確認上次的總額 ${_cash(v.quickCents!)}。', color: AppColors.warn),
          ],
          const SizedBox(height: 6),
          DecoratedBox(
            decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(AppRadius.md)),
            child: Padding(padding: const EdgeInsets.all(4), child: Row(children: [
              _tab('電子帳單', false, Icons.table_chart_outlined),
              _tab('紙本銷貨單', true, Icons.receipt_long_outlined),
            ])),
          ),
        ],
        _gap,
        if (v.done && v.quickCents != null) ...[
          if (result.issues.isNotEmpty || result.matched.isNotEmpty)
            OutlinedButton.icon(
              onPressed: () => _all(v, [..._groups.pending, ...result.waiting, ...result.matched], '核對明細'),
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('查看核對明細'),
            ),
        ] else if (emptyTab && !_choosing) ...[
          SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('選擇廠商帳單', style: _heading),
            const SizedBox(height: 6),
            _hint('Excel、CSV、PDF 或照片，檔案上限 4 MB。PDF 最多 8 頁，掃描辨識最多 150 筆。'),
            if (_canEdit) ...[
              _gap,
              _button('選擇帳單，自動比對', () => _import(v), icon: Icons.upload_file,
                  key: const Key('vendor-check-import')),
            ],
            _gap,
            _hint(AppConfig.selfSignup
                ? 'Excel 和 CSV 在這台裝置讀取。PDF 和照片經你同意才送雲端辨識。核對後才儲存，保留紙本進度。'
                : '試算表在本機讀取，PDF 和照片先徵求同意再送雲端辨識。核對後才儲存，保留紙本進度。'),
            const Divider(height: 28),
            _totals('掌櫃・${v.rows.length} 筆', result.bookCents, '紙本總表', v.total),
          ])),
          if (!AppConfig.selfSignup) ...[
            _gap,
            TextButton.icon(onPressed: () => _mode(true), icon: const Icon(Icons.receipt_long), label: const Text('改用紙本核對')),
          ],
        ] else if (!_choosing || v.done) ...[
          if (_paper && !v.done) ...[
            _paperCard(v, current),
            _gap,
          ],
          _summary(v, result),
          if (statement != null) ...[
            Row(children: [
              Icon(Icons.description_outlined, size: 18, color: AppColors.muted),
              const SizedBox(width: 6),
              Expanded(child: _hint(statement.pages == null ? statement.filename :
                  '${statement.filename}・共 ${statement.pages} 頁，已人工覆核')),
            ]),
            if (_canEdit && (!AppConfig.selfSignup || !_paper))
              Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
                TextButton(onPressed: () => _import(v), child: const Text('換帳單')),
                TextButton(key: const Key('vendor-check-withdraw'),
                    onPressed: () => _withdraw(v), child: const Text('撤回選錯的帳單')),
              ]),
          ],
          if (_paper || v.total != null || v.count != null) _paperInfo(v),
          if (!v.done && reminders.isNotEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: 8),
                child: _hint(reminders.join('・'), color: AppColors.warn)),
          if (_groups.pending.isNotEmpty)
            ..._section(v, _groups.pending, v.statement == null && _paper && !_locked ? '差異' : '待確認', AppColors.warn),
          if (result.waiting.isNotEmpty) ..._section(v, result.waiting, '待廠商回覆', AppColors.primary),
          if (count > 0) ...[
            _gap,
            OutlinedButton.icon(
              key: const Key('vendor-check-matched'),
              onPressed: () => _all(v, result.matched, '已相符'),
              icon: Icon(Icons.check_circle_outline, color: AppColors.good),
              label: Text('查看已相符的 $count 筆'),
            ),
          ],
          if (_paper && !v.done) ...[
            _gap,
            _hint('每筆確認後自動儲存，可接續核對。'),
          ],
        ],
      ],
    );
  }

  Widget _paperCard(VendorCheck v, VendorCheckRow? row) {
    final matched = {for (final item in _result!.matched) item.book?.id};
    final remaining = v.rows.where((r) => v.markFor(r) == null && !matched.contains(r.id)).length;
    final done = v.rows.length - remaining;
    // 紙本已看過仍可能與電子帳單不同。相符數與結案使用同一份比對結果。
    final unresolved = done - matched.length;
    final issueLabel = v.statement == null ? '差異' : '待釐清';
    final detail = '相符 ${matched.length}・$issueLabel $unresolved・未看 $remaining';
    final progress = '已看 $done / ${v.rows.length} 張・$detail';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text('已看 $done / ${v.rows.length} 張', style: _digits)),
        TextButton.icon(key: const Key('vendor-check-find'), icon: const Icon(Icons.search, size: 18),
            onPressed: v.rows.isEmpty ? null : () => _find(v), label: const Text('找單號或金額')),
        PopupMenuButton<int>(
          tooltip: '核對順序',
          initialValue: _sort,
          onSelected: (sort) => setState(() { _sort = sort; _focus = null; }),
          icon: const Icon(Icons.sort),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 0, child: Text('日期由早到晚')),
            PopupMenuItem(value: 1, child: Text('日期由晚到早')),
            PopupMenuItem(value: 2, child: Text('按單號')),
          ],
        ),
      ]),
      _hint(detail),
      _progress(done, v.rows.length, label: progress, clear: _result!.ready),
      if (_canEdit && v.statement == null && remaining > 0)
        OutlinedButton.icon(key: const Key('vendor-check-camera'), onPressed: () => _camera(v),
            icon: const Icon(Icons.document_scanner_outlined), label: const Text('相機連續翻單')),
      if (row != null)
        SectionCard(key: ValueKey('vendor-check-row-${row.id}'), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _hint([dateText(row.day), if (row.source == 'import') '日報表', if (row.cents < 0) '退貨或折讓'].join('・')),
            const SizedBox(height: 6),
            Text(_slipNo(row.slip), style: _digits.copyWith(fontSize: AppType.heading)),
            const SizedBox(height: 5),
            _amount(row.cents, size: 38),
            const Divider(height: 26),
            _photo(context, row.photo),
            if (v.markFor(row)?.note.isNotEmpty == true) ...[
              const SizedBox(height: 8),
              _hint(v.markFor(row)!.note, color: AppColors.warn),
            ],
            if (v.statement != null) ...[
              const SizedBox(height: 8),
              _hint('紙本與電子共用進度，紙本相符仍要確認電子帳單的差異。'),
            ],
          ],
        ))
      else
        _hint(v.rows.isEmpty ? '還沒有這家廠商的月結進貨。如有紙本，請先記下多出來的單據。'
            : v.statement != null
                ? '電子已相符的單據不用重看。請用「找單號或金額」調出原單，核對其他差異。'
                : '已看完掌櫃這期的進貨。手上有多出來的單據，請另記「多一張」。'),
    ]);
  }

  Widget _summary(VendorCheck v, VendorCheckResult r) {
    final gap = r.gapCents;
    final color = gap == null ? AppColors.muted : gap == 0 ? AppColors.good : AppColors.warn;
    final n = v.statement?.lines.length ?? v.count;
    final draft = AppConfig.selfSignup && !_locked && r.vendorCents == null ? v.quickDraftCents : null;
    final pairs = _groups.pairs.length;
    final suggested = _groups.pending.where((m) => m.type == 'suggest').length;
    final others = _groups.pending.length - pairs - suggested;
    return SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (gap != null && gap != 0) ...[
        _hint(gap > 0 ? '本期帳單比進貨多' : '本期帳單比進貨少', color: color),
        const SizedBox(height: 2),
        _amount(gap.abs(), color: color, size: 32),
        if (_canEdit && v.quickSupported && validQuickCents(r.vendorCents))
          TextButton(
            key: const Key('vendor-check-gap-total'),
            onPressed: () => _quick(v, prefillCents: r.vendorCents),
            child: Text('改用帳單總額 ${_cash(r.vendorCents!)}'),
          ),
      ] else if (gap == 0 && v.statement == null && r.issues.isNotEmpty)
        _hint('總額相同，仍有明細待核對。', color: AppColors.primary)
      else if (gap == 0)
        _tag('兩邊金額相同', color, icon: Icons.check_circle_outline)
      else if (draft != null)
        _quickDifference(v, r.bookCents, draft)
      else
        _hint('未提供廠商總額，無法計算差額。'),
      _gap,
      _totals('掌櫃・${v.rows.length} 筆', r.bookCents,
          draft != null ? '請款草稿' : n == null ? '廠商' : '廠商・$n 筆', r.vendorCents ?? draft),
      if (v.statement != null) ...[
        _progress(r.matched.length, r.matched.length + _groups.pending.length + r.waiting.length,
            clear: r.ready || v.done),
        if (pairs == 0 && suggested == 0)
          _hint('已相符 ${r.matched.length} 筆・待確認 ${r.pending.length} 筆・待回覆 ${r.waiting.length} 筆')
        else
          _hint([
            '已相符 ${r.matched.length} 筆',
            if (suggested > 0) '$suggested 筆同日同額待確認單號',
            if (pairs > 0) '$pairs 組同日金額不同',
            if (others > 0) '另有 $others 筆待確認',
            if (r.waiting.isNotEmpty) '待回覆 ${r.waiting.length} 筆',
          ].join('・')),
      ],
    ]));
  }

  Widget _paperInfo(VendorCheck v) => Row(children: [
    Expanded(child: _hint([
      '紙本總表', v.total == null ? '未提供總額' : _cash(v.total!),
      if (v.count != null) '${v.count} 張',
    ].join('・'))),
    if (_canEdit && (!AppConfig.selfSignup || _paper)) TextButton(key: const Key('vendor-check-totals'), onPressed: () => _totalsEntry(v),
        child: Text(v.total == null && v.count == null ? '填紙本總表' : '修改總表')),
  ]);
}
