import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/read_only.dart';
import '../widgets/stale_dialog.dart';
import '../widgets/unsaved_guard.dart';

/// 客人先付的訂金（公版的老闆、店長；C-26）：誰先付了多少、哪天來、用掉了沒有
class GuestDepositsScreen extends StatefulWidget {
  const GuestDepositsScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<GuestDepositsScreen> createState() => _GuestDepositsScreenState();
}

class _GuestDepositsScreenState extends State<GuestDepositsScreen> {
  Future<List<GuestDeposit>?>? _future;
  bool _old = false, _busy = false;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _repo.guestDeposits(_store);
  }

  void _reload() => setState(() {
        _future = _repo.guestDeposits(_store);
      });

  Future<void> _edit(GuestDeposit? d) async {
    if (_busy) return;
    if (d == null && storeReadOnly(context)) return showReadOnlyNotice(context);
    final done = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false, // 往下滑會跳過「還沒儲存」的提醒
      backgroundColor: AppColors.card,
      builder: (_) => _DepositSheet(storeId: _store, deposit: d),
    );
    if (done == null || !mounted) return;
    if (done.isNotEmpty) showMessage(context, done, top: true);
    _reload();
  }

  Future<void> _use(GuestDeposit d) async {
    if (_busy) return;
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    setState(() => _busy = true);
    try {
      final today = bizToday();
      await _repo.saveGuestDeposit(_store, d.settled('applied', d.eventOn != null && d.eventOn!.isBefore(today) ? d.eventOn : today));
      if (mounted) showMessage(context, '記好了，${d.customer.isEmpty ? '這筆' : '${d.customer}的'}訂金用掉了', top: true);
    } on StaleWrite catch (s) {
      if (mounted) showMessage(context, '${s.message}。', error: true);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
    if (!mounted) return;
    _busy = false;
    _reload();
  }

  TextStyle get _muted => TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);

  Widget _row(GuestDeposit d, DateTime today) {
    final f = DateFormat('M/d');
    final due = d.due(today);
    return Card(
      key: Key('deposit-${d.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _edit(d),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(d.customer.isEmpty ? '沒寫名字' : d.customer, style: const TextStyle(fontWeight: AppFont.heading))),
              const SizedBox(width: 8),
              Text(ntd(d.amount), style: const TextStyle(fontWeight: AppFont.figure, fontFeatures: tabular)),
            ]),
            const SizedBox(height: 2),
            Text(
                [
                  '${f.format(d.receivedOn)} 收${d.method == null ? '' : '（${depositMethods[d.method]}）'}',
                  if (d.held) d.eventOn == null ? '沒寫哪天來' : '${f.format(d.eventOn!)} 來',
                  if (!d.held) '${f.format(d.settledOn!)} ${d.statusText}',
                  if (d.note != null) d.note!,
                ].join('・'),
                style: _muted),
            if (due)
              Row(children: [
                Expanded(
                    child: Text(d.eventOn == today ? '今天來，結帳記得扣掉' : '${f.format(d.eventOn!)} 來過了，用掉了嗎？',
                        style: _muted.copyWith(color: AppColors.warn))),
                TextButton(key: Key('deposit-use-${d.id}'), onPressed: _busy ? null : () => _use(d), child: const Text('用掉了')),
              ]),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('客人先付的訂金')),
        body: FutureBuilder<List<GuestDeposit>?>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) return ErrorView(message: friendlyError(snap.error!), onRetry: _reload);
            if (snap.connectionState != ConnectionState.done && !snap.hasData) return const Center(child: CircularProgressIndicator());
            final all = snap.data;
            if (all == null) return const Center(child: Text('還不能用，請過幾分鐘再試一次'));
            final held = [for (final d in all) if (d.held) d], old = [for (final d in all) if (!d.held) d];
            final today = bizToday();
            return UpdatingCover(
              updating: snap.connectionState != ConnectionState.done,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
                SectionCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(held.isEmpty ? '還留著的訂金' : '還留著的訂金・${held.length} 組', style: _muted),
                    Text(ntd(held.fold<double>(0, (a, d) => a + d.amount)),
                        key: const Key('deposit-total'),
                        style: const TextStyle(fontSize: AppType.display, fontWeight: AppFont.figure, fontFeatures: tabular)),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: ReadOnlyGate(
                          label: '記一筆訂金',
                          child: FilledButton(key: const Key('deposit-add'), onPressed: () => _edit(null), child: const Text('記一筆訂金'))),
                    ),
                  ]),
                ),
                const SizedBox(height: 12),
                Text('這裡只記誰先付了多少，不會算進營收。客人來的那天，登記營收時把訂金填在「訂金」那一格。', style: _muted),
                const SizedBox(height: 16),
                if (all.isEmpty)
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Text('包場、尾牙、大組客人先付的錢，記在這裡就不會忘記扣、忘記退。', textAlign: TextAlign.center, style: _muted)),
                for (final d in held) _row(d, today),
                if (old.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  InkWell(
                    key: const Key('deposit-old'),
                    onTap: () => setState(() => _old = !_old),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Row(children: [
                        Expanded(child: Text('用掉、退掉的（${old.length}）', style: _muted)),
                        Icon(_old ? Icons.expand_less : Icons.expand_more, color: AppColors.muted),
                      ]),
                    ),
                  ),
                  if (_old) for (final d in old) _row(d, today),
                ],
              ]),
            );
          },
        ),
      );
}

/// 記一筆、改一筆。存好回一句話（空字串＝不用說），取消回 null
class _DepositSheet extends StatefulWidget {
  const _DepositSheet({required this.storeId, this.deposit});
  final String storeId;
  final GuestDeposit? deposit;
  @override
  State<_DepositSheet> createState() => _DepositSheetState();
}

class _DepositSheetState extends State<_DepositSheet> {
  final _requestId = const Uuid().v4(); // 同一張表只算一筆：斷線重按不會記兩次
  late final GuestDeposit? _was = widget.deposit;
  late final _name = TextEditingController(text: _was?.customer ?? '');
  late final _amount = TextEditingController(text: _was == null ? '' : NumberFormat('#,##0.##').format(_was.amount));
  late final _note = TextEditingController(text: _was?.note ?? '');
  late DateTime _received = _was?.receivedOn ?? bizToday();
  late DateTime? _event = _was?.eventOn;
  late String? _method = _was?.method;
  late String _status = _was?.status ?? 'held';
  late DateTime? _settled = _was?.settledOn;
  String? _nameErr, _amountErr, _dateErr;
  bool _busy = false;
  late final List<Object?> _start = _now; // 打開時的內容：沒改過就直接關
  List<Object?> get _now => [_name.text, _amount.text, _note.text, _received, _event, _method, _status, _settled];

  @override
  void initState() {
    super.initState();
    _start;
  }

  @override
  void dispose() {
    for (final c in [_name, _amount, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  Repository get _repo => AppScope.of(context).repo;

  Future<void> _go(Future<void> Function() f, String done) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    setState(() => _busy = true);
    try {
      await f();
      if (mounted) Navigator.pop(context, done);
    } on StaleWrite catch (s) {
      if (!mounted) return;
      setState(() => _busy = false);
      if (await showStaleDialog(context, s) && mounted) Navigator.pop(context, '');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showMessage(context, friendlyError(e), error: true);
    }
  }

  void _save() {
    final v = double.tryParse(_amount.text.replaceAll(',', ''));
    setState(() {
      _nameErr = _name.text.trim().isEmpty ? '寫一下是誰，之後才找得到' : null;
      _amountErr = v == null || v <= 0 ? '請填大於 0 的金額' : v > 10000000 ? '金額太大了' : null;
      _dateErr = _event != null && _event!.isBefore(_received)
          ? '來的那天不能比收到的那天早'
          : _settled != null && _settled!.isBefore(_received)
              ? '${depositStatusText[_status]}的日期不能比收到的那天早'
              : null;
    });
    if (_nameErr != null || _amountErr != null || _dateErr != null) return;
    final d = GuestDeposit(
        id: _was?.id ?? '',
        receivedOn: _received,
        eventOn: _event,
        customer: _name.text.trim(),
        amount: v!,
        status: _status,
        settledOn: _settled,
        method: _method,
        note: _note.text.trim(),
        updatedAtRaw: _was?.updatedAtRaw);
    _go(() => _repo.saveGuestDeposit(widget.storeId, d, requestId: _requestId), _was == null ? '記好了' : '已修改');
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('刪掉這一筆？'),
        content: const Text('記錯了才刪。用掉了、退給客人了，改上面的狀態就好，之後還查得到。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('先不要')),
          FilledButton(
              key: const Key('deposit-delete-go'),
              style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('刪掉')),
        ],
      ),
    );
    if (ok == true && mounted) await _go(() => _repo.deleteGuestDeposit(_was!), '刪掉了');
  }

  Widget _date(String key, String label, DateTime? v, {required DateTime first, required DateTime last, required ValueChanged<DateTime?> on, bool clear = false}) =>
      ListTile(
        key: Key(key),
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(v == null ? '沒寫' : DateFormat('yyyy/M/d').format(v), style: TextStyle(fontSize: AppType.title, color: v == null ? AppColors.muted : null)),
          if (clear && v != null) IconButton(tooltip: '清掉', onPressed: _busy ? null : () => on(null), icon: const Icon(Icons.clear, size: 20)),
        ]),
        onTap: _busy
            ? null
            : () async {
                final init = v ?? bizToday();
                final d = await showDatePicker(
                    context: context,
                    initialDate: init.isBefore(first) ? first : init.isAfter(last) ? last : init,
                    firstDate: first,
                    lastDate: last);
                if (d != null && mounted) on(d);
              },
      );

  @override
  Widget build(BuildContext context) =>
      UnsavedGuard(dirty: () => !listEquals(_now, _start), busy: _busy, child: _form(context));

  Widget _form(BuildContext context) {
    final today = bizToday();
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SheetTitle(_was == null ? '記一筆訂金' : '修改這筆訂金'),
          const SizedBox(height: 8),
          TextField(
              key: const Key('deposit-name'),
              controller: _name,
              autofocus: _was == null,
              maxLength: 40,
              onChanged: (_) => _nameErr == null ? null : setState(() => _nameErr = null),
              decoration: InputDecoration(labelText: '客人', hintText: '例：陳小姐 生日包場', errorText: _nameErr, counterText: '')),
          const SizedBox(height: 12),
          NumberField.money(
              key: const Key('deposit-amount'),
              controller: _amount,
              onChanged: (_) => _amountErr == null ? null : setState(() => _amountErr = null),
              decoration: InputDecoration(labelText: '收了多少', prefixText: '\$ ', errorText: _amountErr)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final m in depositMethods.entries)
              SelectChip(
                  key: Key('deposit-method-${m.key}'),
                  label: Text(m.value),
                  selected: _method == m.key,
                  onSelected: _busy ? null : (on) => setState(() => _method = on ? m.key : null)),
          ]),
          _date('deposit-received', '哪天收的', _received,
              first: DateTime(today.year - 2), last: today, on: (d) => setState(() => _received = d ?? _received)),
          _date('deposit-event', '客人哪天來（不一定要填）', _event,
              first: _received, last: DateTime(today.year + 2, 12, 31), clear: true, on: (d) => setState(() => _event = d)),
          if (_was != null) ...[
            const SizedBox(height: 4),
            Text('現在', style: muted),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final s in depositStatusText.entries)
                SelectChip(
                    key: Key('deposit-status-${s.key}'),
                    label: Text(s.value),
                    selected: _status == s.key,
                    onSelected: _busy
                        ? null
                        : (_) => setState(() {
                              _status = s.key;
                              _settled = s.key == 'held' ? null : (_settled ?? today);
                            })),
            ]),
            if (_settled != null)
              _date('deposit-settled', '哪天${depositStatusText[_status]}', _settled,
                  first: _received, last: today, on: (d) => setState(() => _settled = d ?? _settled)),
          ],
          if (_dateErr != null) FieldNote(_dateErr!),
          TextField(
              key: const Key('deposit-note'), controller: _note, maxLength: 200, decoration: const InputDecoration(labelText: '備註（不一定要填）', counterText: '')),
          const SizedBox(height: 16),
          FilledButton(
              key: const Key('deposit-save'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: _busy ? null : _save,
              child: Text(_busy ? '儲存中…' : '儲存')),
          if (_was != null)
            TextButton(
                key: const Key('deposit-delete'),
                style: TextButton.styleFrom(foregroundColor: AppColors.bad, minimumSize: const Size.fromHeight(44)),
                onPressed: _busy ? null : _delete,
                child: const Text('刪掉這一筆')),
        ]),
      ),
    );
  }
}
