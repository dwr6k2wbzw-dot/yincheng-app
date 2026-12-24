import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/member_perms.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/serial_writes.dart';
import '../data/store_features.dart';
import '../data/vendor_check.dart';
import '../data/vendor_check_service.dart';
import '../data/vendor_ticks.dart';
import '../services/vendor_statement_reader.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/photo_thumb.dart';
import '../widgets/read_only.dart';
import '../widgets/unsaved_guard.dart' show confirmDiscard;
import 'purchases_screen.dart' show PurchaseFormScreen, purchaseTapped;
import 'vendor_camera_screen.dart';
import 'vendor_check_import.dart';
import 'vendor_check_purchase.dart';

/// 帳務點進一家月結廠商（老闆 2026-12-22 月結對帳簡化）：
/// 填請款金額 → 馬上看到差多少 → 一張一張核對進貨單 → 「已核對，列入待匯款」（或老闆照請款付）。
/// 填的金額、打的勾都自動存。這一頁不改進貨、不核銷、不匯款。離開時回傳要在帳務頁說的一句話（沒有＝null）。
class VendorBillScreen extends StatefulWidget {
  const VendorBillScreen({
    super.key,
    required this.membership,
    required this.month,
    required this.vendor,
    this.partners = const [],
  });

  /// vendorCheckMember 給的身分（帳務那一塊的老闆、店長）
  final Membership membership;
  final DateTime month;
  final String vendor;

  /// 跟這家一起匯（ops 0231）、還沒核對的那幾家：整組都核對好才會列入待匯款
  final List<String> partners;

  @override
  State<VendorBillScreen> createState() => _VendorBillScreenState();
}

class _VendorBillScreenState extends State<VendorBillScreen> {
  VendorCheckService? _service;
  VendorCheck? _check;
  Map<String, String> _categories = const {};
  String? _error;

  // 填的金額、逐張的勾：一個接一個送，畫面先變（後面的要用前一個回來的版本）
  final _writes = SerialWrites();
  final _marks = <String, bool>{};
  final _bill = TextEditingController();
  Timer? _billTimer;
  int? _billSaved;
  int _sending = 0, _failed = 0;
  bool _confirming = false, _leaving = false;

  bool get _owner => widget.membership.role == Role.owner;
  String get _sid => widget.membership.storeId;
  bool get _synced => StoreFeatures.ofStore(_sid).excelSynced;

  /// 這個人在「進貨」那一塊的身分（看進貨單、補登用）
  Membership? get _purchaseMember =>
      AppScope.of(context).memberships.where((m) => m.storeId == _sid).firstOrNull?.inArea('purchases');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_service != null) return;
    final repo = AppScope.of(context).repo;
    _service = VendorCheckService(
      membership: widget.membership,
      month: widget.month,
      repo: repo,
    );
    _load();
    _loadCategories(repo);
  }

  @override
  void dispose() {
    _billTimer?.cancel();
    _bill.dispose();
    super.dispose();
  }

  Future<void> _loadCategories(Repository repo) async {
    try {
      final cats = await repo.costCategories();
      if (mounted) setState(() => _categories = {for (final c in cats) c.code: c.name});
    } catch (_) {}
  }

  /// [quiet]＝已經說過原因了，重讀失敗不用再說一次
  Future<void> _load({bool quiet = false}) async {
    try {
      final v = await _service!.load(widget.vendor);
      if (!mounted) return;
      setState(() {
        _error = null;
        _show(v);
      });
    } catch (e) {
      if (!mounted) return;
      final why = e is VendorCheckException ? e.message : friendlyError(e);
      setState(() => _error = why);
      if (_check != null && !quiet) showMessage(context, why, error: true);
    }
  }

  void _show(VendorCheck v) {
    _check = v;
    _marks.clear();
    _billTimer?.cancel();
    _billSaved = v.quickCents ?? v.quickDraftCents;
    final text = _billSaved == null ? '' : '${_billSaved! ~/ 100}';
    if (_typed != _billSaved || _bill.text.trim().isEmpty) _bill.text = text;
  }

  /// 欄位裡的金額（分）；空白、0 是 null
  int? get _typed {
    final n = int.tryParse(
      halfWidthNumber(_bill.text).replaceAll(',', '').trim(),
    );
    return n == null || n <= 0 ? null : n * 100;
  }

  bool get _canEdit {
    final v = _check;
    return v != null && !v.done && !v.locked && !_confirming && !storeReadOnly(context);
  }

  /// 核對好、鎖帳之後只看：沒填的請款金額、沒打勾的格子都不畫，免得看起來像還沒做完
  static bool _fixed(VendorCheck v) => v.done || v.locked;

  /// 這張對過了沒：自己打的勾優先；沒動過的看電子帳單有沒有對上
  bool _seen(VendorCheck v, VendorBillMatch match, VendorCheckRow r) {
    final mark = v.markFor(r)?.status;
    return _marks[r.id] ?? (mark == null ? match.matched.contains(r.id) : mark == 'ok');
  }

  // ---------------- 存 ----------------

  /// 排進去送；失敗就說原因、重讀最新的。回 true＝存好了
  Future<bool> _send(
    Future<VendorCheck> Function(VendorCheck latest) job,
  ) async {
    setState(() => _sending++);
    try {
      await _writes.run(() async {
        try {
          final next = await job(_check!);
          if (mounted) setState(() => _check = next);
        } catch (_) {
          _failed++;
          rethrow;
        }
      });
      return true;
    } catch (e) {
      if (!mounted) return false;
      showMessage(
        context,
        e is VendorCheckException ? e.message : friendlyError(e),
        error: true,
      );
      await _load(quiet: true);
      return false;
    } finally {
      if (mounted) setState(() => _sending--);
    }
  }

  /// 還沒存的請款金額、排著的勾都存完（剛打勾就返回，帳務才會讀到新的）；有沒存成的回 false，畫面已經說原因、重讀過
  Future<bool> _flush() async {
    final before = _failed;
    if (!await _saveBill()) return false;
    await _writes.run(() async {});
    return _failed == before;
  }

  void _billChanged() {
    _billTimer?.cancel();
    _billTimer = Timer(const Duration(milliseconds: 900), _saveBill);
    setState(() {});
  }

  Future<bool> _saveBill() async {
    _billTimer?.cancel();
    final want = _typed;
    if (want == _billSaved || !mounted || _check == null || _check!.done || _check!.locked || storeReadOnly(context)) return true;
    final before = _billSaved;
    _billSaved = want;
    final ok = await _send(
      (v) => want == null
          ? (v.quickCents ?? v.quickDraftCents) == null
              ? Future.value(v)
              : _service!.save(
                  v,
                  'quick_clear',
                  const {},
                  requestId: const Uuid().v4(),
                )
          : _service!.save(
              v,
              'quick_draft',
              {
                'cents': want,
              },
              requestId: const Uuid().v4()),
    );
    // 連不上、最新的也讀不到：當作還沒存，等一下再送一次
    if (!ok && _billSaved == want) _billSaved = before;
    return ok;
  }

  Future<void> _mark(VendorCheckRow r, bool on) async {
    setState(() => _marks[r.id] = on);
    // 電子帳單對上的那幾張本來就算對過；要改成沒對，記成「有問題」
    await _send(
      (v) => _service!.save(
          v,
          'mark',
          {
            'id': r.id,
            'status': on
                ? 'ok'
                : VendorBillMatch.of(v).matched.contains(r.id)
                    ? 'issue'
                    : 'clear',
          },
          requestId: const Uuid().v4()),
    );
    if (mounted && _sending == 0) setState(_marks.clear);
  }

  /// [byBill]＝照請款金額付（只有老闆）；不是就照進貨付
  Future<void> _confirm({bool byBill = false}) async {
    if (_confirming || storeReadOnly(context)) return;
    if (!await _flush() || !mounted) return;
    final v = _check!;
    final cents = byBill ? _typed! : wholeCents(v.bookCents);
    setState(() => _confirming = true);
    final ok = await _send((latest) async {
      if (byBill)
        return _service!.save(
            latest,
            'quick',
            {
              'cents': cents,
            },
            requestId: const Uuid().v4());
      await _service!.tick([VendorTick.of(v)], true);
      return latest;
    });
    if (!mounted) return;
    setState(() => _confirming = false);
    if (!ok) return;
    _leave('「${v.vendor}」${_doneText(cents)}${_together == null ? '' : '。$_together'}');
  }

  /// 「已核對，列入待匯款 $40,610」；一起匯的還沒都核對就還沒列入
  String _doneText(int cents) => cents <= 0
      ? '已核對'
      : widget.partners.isEmpty
          ? '已核對，列入待匯款 ${centsText(cents)}'
          : '已核對 ${centsText(cents)}';

  String? get _together => widget.partners.isEmpty ? null : '跟${widget.partners.map((n) => '「$n」').join('')}一起匯，那邊也核對好才會列入待匯款';

  Future<void> _undo() async {
    if (_confirming || storeReadOnly(context)) return;
    final v = _check!;
    setState(() => _confirming = true);
    final ok = await _send((latest) async {
      await _service!.tick([VendorTick.of(v)], false);
      return _service!.load(v.vendor);
    });
    if (!mounted) return;
    setState(() {
      _confirming = false;
      if (ok) _show(_check!);
    });
    if (ok) showMessage(context, '已取消核對，待匯款也先拿掉了', top: true);
  }

  /// 存過請款金額，或以前對紙本留下的總額、張數、多出來的單
  static bool _hasBill(VendorCheck v) => (v.quickCents ?? v.quickDraftCents ?? v.total ?? v.count) != null || v.extras.isNotEmpty;

  /// 這個月沒有登記進貨、也不用付：請款金額拿掉，整家就從帳務的清單上消失
  Future<void> _drop() async {
    if (_confirming || storeReadOnly(context)) return;
    _billTimer?.cancel();
    setState(() => _confirming = true);
    final ok = await _send(
      (v) => _hasBill(v) ? _service!.save(v, 'quick_clear', const {}, requestId: const Uuid().v4()) : Future.value(v),
    );
    if (!mounted) return;
    setState(() => _confirming = false);
    if (ok) _leave('「${widget.vendor}」從 ${widget.month.month} 月的清單拿掉了');
  }

  /// 離開前把還沒存的都存好
  Future<void> _leave([String? said]) async {
    if (_leaving) return;
    _leaving = true;
    final ok = said != null || await _flush();
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(said);
      return;
    }
    _leaving = false;
    // 存不了也不要把人關在這一頁
    if (_typed != _billSaved && await confirmDiscard(context) && mounted) Navigator.of(context).pop();
  }

  // ---------------- 看進貨單、補登、電子帳單、相機 ----------------

  Future<void> _openSlip(VendorCheckRow r) async {
    final member = _purchaseMember;
    if (member == null) return;
    Purchase? p;
    try {
      p = await _service!.purchase(r.id);
    } catch (e) {
      if (mounted)
        showMessage(
          context,
          e is VendorCheckException ? e.message : friendlyError(e),
          error: true,
        );
      return;
    }
    if (!mounted) return;
    if (p == null) {
      showMessage(context, '這筆進貨剛剛變了，已經幫你重新讀取', error: true);
      return _load();
    }
    final changed = await purchaseTapped(
      context,
      member,
      p,
      _categories[p.categoryCode] ?? p.categoryCode,
    );
    if (changed != null) await _purchasesChanged();
  }

  Future<void> _purchasesChanged() async {
    if (!mounted) return;
    markOverviewDataChanged();
    await _flush();
    if (mounted) await _load();
  }

  Future<void> _addPurchase() async {
    final member = _purchaseMember;
    if (member == null || storeReadOnly(context)) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PurchaseFormScreen(
            membership: member, forVendor: (widget.vendor, widget.month), vendorBillFrom: _check?.from, vendorBillTo: _check?.to),
      ),
    );
    if (saved == true) await _purchasesChanged();
  }

  Future<void> _addMissing(VendorCheckLine line) async {
    final member = _purchaseMember;
    if (member == null || !await _flush() || !mounted) return;
    if (await openCheckPurchase(context, member, widget.month, _check!, line: line)) await _purchasesChanged();
  }

  /// 以前標過「等廠商回覆」的帳單明細：這一頁沒有這個狀態了，換帳單、移除帳單前先解除，不然會一直卡住
  Future<bool> _dropWaits() async {
    for (final row in {..._check!.waits}) {
      if (!await _send(
        (v) => v.waits.contains(row)
            ? _service!.save(v, 'wait', {'row': row, 'waiting': false}, requestId: const Uuid().v4())
            : Future.value(v),
      )) return false;
    }
    return mounted;
  }

  Future<void> _import() async {
    if (!await _flush() || !mounted || !_canEdit || !await _dropWaits()) return;
    final v = _check!;
    final payload = await showVendorCheckImport(
      context,
      storeName: widget.membership.storeName,
      vendor: v.vendor,
      month: widget.month,
      previous: v.statement?.lines ?? const [],
      current: v,
      reader: vendorStatementReader(
        _service!,
        v,
        canContinue: () => mounted && _canEdit && identical(_check, v),
      ),
    );
    if (!mounted || payload == null) return;
    if (payload['paper_only'] != true &&
        !await _send(
          (latest) => _service!.save(
            latest,
            'import',
            payload,
            requestId: const Uuid().v4(),
          ),
        )) return;
    if (!mounted) return;
    // 帳單上的總額直接帶進請款金額
    final total =
        payload['paper_only'] == true ? payload['total'] as int? : _check!.statement?.lines.fold<int>(0, (n, l) => n + l.cents);
    if (validQuickCents(total)) {
      _bill.text = '${total! ~/ 100}';
      await _saveBill();
    } else if (total != null) {
      showMessage(
        context,
        '帳單總額是 ${centsText(total)}，請款金額只能填正整數，請自己填一下',
        error: true,
      );
    }
  }

  Future<void> _removeStatement() async {
    final v = _check!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('移除電子帳單？'),
        content: Text('「${v.statement!.filename}」比對的結果會拿掉，自己打的勾和請款金額照樣留著。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('先不要'),
          ),
          FilledButton(
            key: const Key('bill-remove-statement-go'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || !await _dropWaits()) return;
    await _send(
      (latest) => _service!.save(
          latest,
          'withdraw',
          {
            'fingerprint': v.statement!.fingerprint,
            'note': '從廠商核對頁移除',
          },
          requestId: const Uuid().v4()),
    );
  }

  Future<void> _camera() async {
    if (!await _flush() || !mounted || !_canEdit) return;
    await showVendorCamera(
      context,
      storeName: widget.membership.storeName,
      month: widget.month,
      current: _check!,
      canContinue: () => mounted && _canEdit,
      save: (before, id, status, note) async {
        final next = await _service!.save(
            before,
            'mark',
            {
              'id': id,
              'status': status,
              'note': note,
            },
            requestId: const Uuid().v4());
        if (mounted) setState(() => _check = next);
        return next;
      },
    );
    if (mounted) await _load();
  }

  // ---------------- 畫面 ----------------

  @override
  Widget build(BuildContext context) {
    final v = _check;
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_confirming) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.vendor,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (v != null && _canEdit)
              PopupMenuButton<VoidCallback>(
                key: const Key('bill-more'),
                tooltip: '更多',
                onSelected: (run) => run(),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    key: const Key('bill-import'),
                    value: _import,
                    child: Text(
                      v.statement == null ? '匯入電子帳單，自動比對' : '換一份電子帳單',
                    ),
                  ),
                  if (v.statement != null)
                    PopupMenuItem(
                      key: const Key('bill-remove-statement'),
                      value: _removeStatement,
                      child: const Text('移除電子帳單'),
                    )
                  else
                    PopupMenuItem(
                      key: const Key('bill-camera'),
                      value: _camera,
                      child: const Text('用相機連續翻單'),
                    ),
                ],
              ),
          ],
        ),
        body: v == null
            ? _error == null
                ? const Center(child: CircularProgressIndicator())
                : ErrorView(
                    message: _error!,
                    onRetry: () {
                      setState(() => _error = null);
                      _load();
                    },
                  )
            : _body(v),
        bottomNavigationBar: v == null ? null : _bottom(v),
      ),
    );
  }

  TextStyle get _muted => TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45);

  /// 「（11/26～12/25 的貨）」：設了每月結到幾號的廠商才寫（ops 0370）
  String _periodText(VendorCheck v) {
    if (v.from == null && v.to == null) return '';
    final p = billPeriod(widget.month, v.from, v.to);
    return '（${p.from.month}/${p.from.day}～${p.to.month}/${p.to.day} 的貨）';
  }

  Widget _body(VendorCheck v) {
    final match = VendorBillMatch.of(v);
    final seen = v.rows.where((r) => _seen(v, match, r)).length;
    final ticks = !_fixed(v) || seen > 0;
    return RefreshIndicator(
      onRefresh: () async {
        await _flush();
        await _load();
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          Text(
            '${widget.month.month} 月的帳${_periodText(v)}，${DateTime(widget.month.year, widget.month.month + 1).month} 月付',
            key: const Key('bill-period'),
            style: _muted,
          ),
          const SizedBox(height: 10),
          if (_status(v) case final Widget status?) ...[
            status,
            const SizedBox(height: 12),
          ],
          _amounts(v),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    '進貨單',
                    style: TextStyle(
                      fontSize: AppType.title,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (v.rows.isNotEmpty)
                  Text(
                    ticks ? '已對 $seen／${v.rows.length} 張' : '${v.rows.length} 張',
                    key: const Key('bill-seen'),
                    style: TextStyle(
                      color: seen == v.rows.length ? AppColors.good : AppColors.muted,
                      fontSize: AppType.small,
                    ),
                  ),
              ],
            ),
          ),
          if (v.statement != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
              child: Text(
                '電子帳單「${v.statement!.filename}」${v.statement!.lines.length} 筆，日期、金額一樣的已經自動打勾',
                style: _muted,
              ),
            ),
          const SizedBox(height: 6),
          if (v.rows.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
              child: Text('${widget.month.month} 月沒有登記這家的進貨。', style: _muted),
            ),
          for (final r in v.rows) _slip(v, match, r, ticks),
          if (match.missing.isNotEmpty) ...[
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '帳單上有、這裡沒有（${match.missing.length} 筆）',
                key: const Key('bill-missing'),
                style: TextStyle(
                  color: AppColors.warn,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (final l in match.missing) _missing(l),
          ],
          if (!v.done) ...[const SizedBox(height: 12), _addHint()],
        ],
      ),
    );
  }

  /// 最上面一塊：已核對（誰、什麼時候）、進貨變了、鎖帳
  Widget? _status(VendorCheck v) {
    if (v.done) {
      final at = v.completedAt;
      final by = [
        if ((v.completedName ?? '').isNotEmpty) v.completedName!,
        if (at != null) DateFormat('M/d HH:mm').format(at),
      ].join('・');
      final cents = v.quickCents ?? wholeCents(v.bookCents);
      return _banner(
        Icons.check_circle,
        AppColors.good,
        [
          _doneText(cents),
          if (v.paid) '已經匯款',
        ].join('・'),
        [by, if (_together != null) _together!].where((x) => x.isNotEmpty).join('\n'),
        key: const Key('bill-done'),
      );
    }
    if (v.changed) {
      final from = v.fromCents;
      return _banner(
        Icons.error_outline,
        AppColors.warn,
        from == null || from == v.bookCents ? '進貨改過，請重新核對' : '進貨從 ${centsText(from)} 變成 ${centsText(v.bookCents)}，請重新核對',
        v.paid ? '這家已經標記匯款，請確認有沒有多付或少付。' : '重新核對之前，先不列入待匯款。',
        key: const Key('bill-changed'),
      );
    }
    if (v.locked && !storeReadOnly(context))
      return _banner(
        Icons.lock_outline,
        AppColors.muted,
        '這個月已鎖帳',
        '請款金額和逐張的勾不能再改，照樣可以核對。',
      );
    return null;
  }

  Widget _banner(
    IconData icon,
    Color color,
    String title,
    String sub, {
    Key? key,
  }) =>
      Container(
        key: key,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: color.withValues(alpha: 0.55)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(color: color, fontWeight: FontWeight.w600),
                  ),
                  if (sub.isNotEmpty) Text(sub, style: _muted),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _amounts(VendorCheck v) {
    final bill = _typed;
    final gap = bill == null ? null : bill - wholeCents(v.bookCents);
    final hint = gap == null || gap == 0 || v.done ? null : _gapHint(v, gap);
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _line('進貨合計（${v.rows.length} 筆）', centsText(v.bookCents), const Key('bill-book'), _figure),
          if (!_fixed(v)) ...[
            const SizedBox(height: 12),
            NumberField(
              key: const Key('bill-amount'),
              controller: _bill,
              enabled: _canEdit,
              maxDigits: moneyMaxDigits,
              tooLong: moneyTooLong,
              negative: '請款金額不能打負號',
              selectAllOnFocus: true,
              textInputAction: TextInputAction.done,
              onChanged: (_) => _billChanged(),
              onSubmitted: (_) => _saveBill(),
              decoration: InputDecoration(
                labelText: '廠商請款金額',
                prefixText: '\$ ',
                helperText: _canEdit ? '請款單上的總金額，填了會自動存' : null,
              ),
            ),
          ] else if (bill != null) ...[
            const SizedBox(height: 12),
            _line('廠商請款金額', centsText(bill), const Key('bill-billed'), _figure),
          ],
          if (gap != null) ...[
            const Divider(height: 24),
            _line(
              '差額',
              gap == 0 ? '一樣' : '請款${gap > 0 ? '多' : '少'} ${centsText(gap.abs())}',
              const Key('bill-gap'),
              TextStyle(
                fontSize: AppType.title,
                fontWeight: FontWeight.w600,
                color: gap == 0 ? AppColors.good : AppColors.warn,
              ),
            ),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(hint, key: const Key('bill-hint'), style: _muted),
              ),
          ],
        ],
      ),
    );
  }

  static const _figure = TextStyle(
    fontSize: AppType.heading,
    fontWeight: AppFont.figure,
    fontFeatures: tabular,
  );

  /// 左邊名稱、右邊金額：螢幕窄、金額很大時縮小，不會擠出去
  static Widget _line(String label, String value, Key key, TextStyle style) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(child: Text(label)),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(fit: BoxFit.scaleDown, child: Text(value, key: key, style: style)),
          ),
        ],
      );

  /// 差額剛好是某一張的金額：多半是那一張漏登、重複請款或還沒算到，先看那一張
  String? _gapHint(VendorCheck v, int gap) {
    final same = v.rows.where((r) => r.cents.abs() == gap.abs()).toList();
    return same.length == 1 ? '剛好等於 ${_day(same.single.day)}那張，先看那張。' : null;
  }

  static final _dayFormat = DateFormat('M/d（E）', 'zh_TW');
  static String _day(DateTime d) => _dayFormat.format(d);

  Widget _slip(VendorCheck v, VendorBillMatch match, VendorCheckRow r, bool ticks) {
    final seen = _seen(v, match, r);
    final other = match.different[r.id];
    final mark = v.markFor(r);
    final memo = (r.memo ?? '').trim();
    final many = v.rows.map((x) => x.category).toSet().length > 1;
    final sub = [
      if ((r.slip ?? '').trim().isNotEmpty) '單號 ${r.slip!.trim()}',
      if (many && r.category.isNotEmpty) _categories[r.category] ?? '',
      if (memo.isNotEmpty && memo != v.vendor) memo,
    ].where((x) => x.isNotEmpty).join('・');
    final problem = other != null
        ? '帳單上是 ${[if (other.date != r.day) _day(other.date), if (other.cents != r.cents) centsText(other.cents)].join('、')}'
        : !seen && v.statement != null && !match.matched.contains(r.id)
            ? '帳單上沒有這張'
            : (mark != null && mark.status != 'ok' && mark.note.isNotEmpty)
                ? mark.note
                : '';
    return Column(
      key: ValueKey('bill-slip-${r.id}'),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (!ticks)
              const SizedBox(width: 4)
            else if (_fixed(v))
              SizedBox(
                width: 40,
                child: seen ? Icon(Icons.check, size: 20, color: AppColors.good, semanticLabel: '對過了') : null,
              )
            else
              ReadOnlyGate(
                label: '${_day(r.day)} ${centsText(r.cents)} 對過了',
                child: Semantics(
                  label: '${_day(r.day)} ${centsText(r.cents)} 對過了',
                  child: Checkbox(
                    key: ValueKey('bill-slip-tick-${r.id}'),
                    value: seen,
                    onChanged: _canEdit ? (on) => _mark(r, on ?? false) : null,
                  ),
                ),
              ),
            Expanded(
              child: Semantics(
                container: true, // 沒有勾的時候，這一列照樣單獨念得到、點得開
                child: InkWell(
                  key: ValueKey('bill-slip-open-${r.id}'),
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                  onTap: () => _openSlip(r),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 52),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_day(r.day)),
                              if (sub.isNotEmpty)
                                Text(
                                  sub,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: _muted,
                                ),
                              if (problem.isNotEmpty)
                                Text(
                                  problem,
                                  style: _muted.copyWith(color: AppColors.warn),
                                ),
                            ],
                          ),
                        ),
                        if (r.photo != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: PhotoThumb(path: r.photo!, size: 40),
                          ),
                        Text(
                          centsText(r.cents),
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontFeatures: tabular,
                            color: r.cents < 0 ? AppColors.good : null,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: AppColors.muted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        Divider(height: 1, color: AppColors.line),
      ],
    );
  }

  Widget _missing(VendorCheckLine l) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 0, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_day(l.date)}　${centsText(l.cents)}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    l.number.isEmpty ? l.sourceLabel : '單號 ${l.number}・${l.sourceLabel}',
                    style: _muted,
                  ),
                ],
              ),
            ),
            if (!_synced && _canEdit && (_purchaseMember?.isManager ?? false))
              TextButton(
                key: ValueKey('bill-add-${l.row}'),
                onPressed: () => _addMissing(l),
                child: const Text('補登'),
              ),
          ],
        ),
      );

  Widget _addHint() {
    if (_synced) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text('少了哪一張？在日報表補上，App 會自己更新，這裡的合計跟著變。', style: _muted),
      );
    }
    return Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text('少了哪張就補登，合計會跟著變。', style: _muted),
          ),
        ),
        if (_purchaseMember != null)
          ReadOnlyGate(
            label: '新增進貨',
            child: TextButton.icon(
              key: const Key('bill-add-purchase'),
              onPressed: _addPurchase,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新增進貨'),
            ),
          ),
      ],
    );
  }

  Widget? _bottom(VendorCheck v) {
    final Widget child;
    if (v.done) {
      child = v.paid
          ? Text(
              '已經標記匯款。要重新核對，請先到待匯款取消「已匯款」。',
              textAlign: TextAlign.center,
              style: _muted,
            )
          : ReadOnlyGate(
              label: '取消核對',
              child: OutlinedButton(
                key: const Key('bill-undo'),
                onPressed: _confirming || (v.quickCents != null && !_owner) ? null : _undo,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                child: Text(
                  v.quickCents != null && !_owner ? '老闆照請款付的，請老闆取消' : '取消核對',
                ),
              ),
            );
    } else {
      final bill = _typed;
      final book = wholeCents(v.bookCents), differs = bill != null && bill != book;
      final none = v.rows.isEmpty;
      final drop = none && v.statement == null && !v.locked && (differs || _hasBill(v)); // 有電子帳單的，先從右上角移除
      if (none && !differs && !drop) return null;
      const tall = Size.fromHeight(50);
      final both = differs && _owner && (drop || !none); // 兩顆並排時字才分兩行
      final first = none
          ? !drop
              ? null
              : OutlinedButton(
                  key: const Key('bill-drop'),
                  onPressed: _confirming ? null : _drop,
                  style: OutlinedButton.styleFrom(minimumSize: tall),
                  child: Text(
                    both ? '不用付\n拿掉這家' : '不用付，拿掉這家',
                    textAlign: TextAlign.center,
                    style: const TextStyle(height: 1.3),
                  ),
                )
          : differs
              ? OutlinedButton(
                  key: const Key('bill-by-book'),
                  onPressed: _confirming ? null : _confirm,
                  style: OutlinedButton.styleFrom(minimumSize: tall),
                  child: _pay('照進貨付', centsText(book), both),
                )
              : FilledButton(
                  key: const Key('bill-confirm'),
                  onPressed: _confirming ? null : _confirm,
                  style: FilledButton.styleFrom(minimumSize: tall),
                  child: Text(_doneText(book)),
                );
      child = ReadOnlyGate(
        label: '已核對',
        child: !differs
            ? first!
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${none ? '還沒登記進貨' : '金額不一樣'}'
                    '${!_owner ? '。要照請款付，請老闆來按。' : none ? '，要照請款付嗎？' : '，照哪一個付？'}',
                    style: _muted,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (first != null) Expanded(child: first),
                      if (both) const SizedBox(width: 10),
                      if (_owner)
                        Expanded(
                          child: FilledButton(
                            key: const Key('bill-by-bill'),
                            onPressed: _confirming || v.locked ? null : () => _confirm(byBill: true),
                            style: FilledButton.styleFrom(minimumSize: tall),
                            child: _pay('照請款付', centsText(bill), both),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
      );
    }
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppConfig.selfSignup ? 848 : 640,
          ),
          child: child,
        ),
      ),
    );
  }

  static Widget _pay(String a, String b, bool twoLines) => Text(
        '$a${twoLines ? '\n' : ' '}$b',
        textAlign: TextAlign.center,
        style: const TextStyle(height: 1.3),
      );
}
