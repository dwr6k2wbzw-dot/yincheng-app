import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/read_only.dart';

/// 零用金（第 6 批 C-24，ops 0366，只有公版的老闆、店長）：放進去多少、花了多少、現在應該剩多少；數一數，差多少記下來。
/// 花掉的自己會列進來：現金進貨選「零用金」、用零用金還員工代墊。
class PettyCashScreen extends StatefulWidget {
  const PettyCashScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<PettyCashScreen> createState() => _PettyCashScreenState();
}

class _PettyCashScreenState extends State<PettyCashScreen> {
  Future<PettyCash>? _future;
  bool _busy = false;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  Future<PettyCash> _load() async => await _repo.pettyCash(_store) ?? const PettyCash();
  void _reload() => setState(() {
        _future = _load();
      });

  Future<bool> _run(Future<void> Function() f, String done) async {
    setState(() => _busy = true);
    var ok = false;
    try {
      await f();
      ok = true;
      markOverviewDataChanged(); // 從收銀機拿的：那天的應有現金跟著變
      if (mounted) showMessage(context, done, top: true);
    } catch (e) {
      if (mounted) showMessage(context, e is StaleWrite ? '${e.message}。' : friendlyError(e), error: true);
    } finally {
      if (mounted) {
        _busy = false;
        _reload();
      }
    }
    return ok;
  }

  // 上一次沒存成的內容和編號（可能資料庫已經記下、只是斷線沒收到回應）：再打開時帶回來，
  // 內容沒改就用同一個編號，不會記成兩筆（Codex P2）
  _PettyIn? _againIn;
  _PettyCount? _againCount;

  Future<void> _add(PettyCash p) async {
    if (_busy || storeReadOnly(context)) return;
    final v = await showDialog<_PettyIn>(context: context, builder: (_) => _PettyInDialog(petty: p, again: _againIn));
    _againIn = null;
    if (v == null || !mounted) return;
    final ok = await _run(() => _repo.addPettyCash(_store, v.requestId, v.day, v.amount, fromDrawer: v.fromDrawer, note: v.note),
        p.lateNote(v.day) != null ? '記好了。${p.lateNote(v.day)}。' : v.amount < 0 ? '記好了，拿出 ${ntd(-v.amount)}' : '記好了，放進 ${ntd(v.amount)}');
    if (!ok) _againIn = v;
  }

  Future<void> _count(PettyCash p) async {
    if (_busy || storeReadOnly(context)) return;
    final v = await showDialog<_PettyCount>(context: context, builder: (_) => _PettyCountDialog(expect: p.balance, again: _againCount));
    _againCount = null;
    if (v == null || !mounted) return;
    final diff = v.counted - p.balance;
    final ok = await _run(() => _repo.countPettyCash(_store, v.requestId, v.counted, p.balance, note: v.note),
        diff == 0 ? '剛好，記下來了' : '記下來了，${diff > 0 ? '多' : '少'} ${ntd(diff.abs())}');
    if (!ok) _againCount = v;
  }

  Future<void> _tap(PettyRow r) async {
    if (_busy) return;
    if (r.kind == 'buy' || r.kind == 'repay') {
      showMessage(context, r.kind == 'buy' ? '這是現金進貨，要改到「進貨與庫存」點那一筆。' : '這是還員工代墊，要改到「帳務」的員工代墊。');
      return;
    }
    if (!r.canDelete) {
      showMessage(context, '這一筆之後已經數過了，差額已經調好。金額不對的話，再數一次。');
      return;
    }
    if (storeReadOnly(context)) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('刪掉這一筆？'),
        content: Text('${r.what}${r.kind == 'in' ? '　${ntd(r.amount.abs())}' : ''}\n${r.sub}', style: const TextStyle(height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('先不要')),
          FilledButton(
              key: const Key('petty-delete-go'),
              style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('刪掉')),
        ],
      ),
    );
    if (ok == true && mounted) await _run(() => _repo.deletePettyRow(_store, r.id), '刪掉了');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('零用金')),
        body: FutureBuilder<PettyCash>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) return ErrorView(message: friendlyError(snap.error!), onRetry: _reload);
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final p = snap.data!, muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);
            return UpdatingCover(
              updating: snap.connectionState != ConnectionState.done,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
                SectionCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('現在應該剩', style: muted),
                    Text(ntd(p.balance),
                        key: const Key('petty-balance'),
                        style: TextStyle(
                            fontSize: AppType.display,
                            fontWeight: AppFont.figure,
                            fontFeatures: tabular,
                            color: p.balance < 0 ? AppColors.bad : null)),
                    if (p.balance < 0) Text('花的比放進去的多，看看是不是有一次放錢忘了記。', style: muted.copyWith(color: AppColors.warn)),
                    const SizedBox(height: 14),
                    Row(children: [
                      Expanded(
                          child: ReadOnlyGate(
                              label: '放錢進去',
                              child: FilledButton(key: const Key('petty-add'), onPressed: _busy ? null : () => _add(p), child: const Text('放錢進去')))),
                      const SizedBox(width: 10),
                      Expanded(
                          child: ReadOnlyGate(
                              label: '數一數',
                              child: OutlinedButton(
                                  key: const Key('petty-count'), onPressed: _busy || !p.used ? null : () => _count(p), child: const Text('數一數')))),
                    ]),
                  ]),
                ),
                const SizedBox(height: 12),
                Text('買東西花掉的不用在這裡記：「新增進貨」選現金、選「零用金」，這裡會自己扣。', style: muted),
                const SizedBox(height: 16),
                if (p.rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Text(p.used ? '最近三個月沒有動過。' : '先記現在放了多少錢在裡面。', textAlign: TextAlign.center, style: muted),
                  ),
                for (final r in p.rows)
                  InkWell(
                    key: Key('petty-row-${r.id}'),
                    onTap: () => _tap(r),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(r.what, maxLines: 1, overflow: TextOverflow.ellipsis),
                            Text(r.sub, style: muted),
                          ]),
                        ),
                        const SizedBox(width: 10),
                        if (r.kind != 'count' || r.amount != 0)
                          Text('${r.amount > 0 ? '＋' : '−'}${ntd(r.amount.abs())}',
                              style: TextStyle(
                                  fontFeatures: tabular, color: r.kind == 'count' ? AppColors.warn : r.amount > 0 ? AppColors.good : null)),
                      ]),
                    ),
                  ),
              ]),
            );
          },
        ),
      );
}

typedef _PettyIn = ({String requestId, DateTime day, double amount, bool fromDrawer, String? note});

/// 帶著上一次沒存成的內容時，視窗最上面那一句
class _AgainHint extends StatelessWidget {
  const _AgainHint();
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text('上一次沒有存成功。內容一樣的話再按「儲存」就好，不會記兩次。',
            key: const Key('petty-again'), style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.5)),
      );
}

class _PettyInDialog extends StatefulWidget {
  const _PettyInDialog({required this.petty, this.again});
  final PettyCash petty;
  final _PettyIn? again;
  @override
  State<_PettyInDialog> createState() => _PettyInDialogState();
}

class _PettyInDialogState extends State<_PettyInDialog> {
  final _id = const Uuid().v4(); // 同一個視窗只算一筆：網路重送不會放兩次
  late final _was = widget.again;
  late final _amount = TextEditingController(text: _was == null ? '' : NumberFormat('0.##').format(_was.amount.abs()));
  late final _note = TextEditingController(text: _was?.note ?? '');
  late bool _out = (_was?.amount ?? 0) < 0, _drawer = _was?.fromDrawer ?? true;
  late DateTime _day = _was?.day ?? bizToday();
  String? _err;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final v = double.tryParse(_amount.text.replaceAll(',', ''));
    if (v == null || v <= 0) return setState(() => _err = '請填大於 0 的金額');
    if (v > 1000000) return setState(() => _err = '一次最多 1,000,000');
    final note = _note.text.trim();
    _PettyIn row(String id) => (
          requestId: id,
          day: DateTime(_day.year, _day.month, _day.day),
          amount: _out ? -v : v,
          fromDrawer: _drawer,
          note: note.isEmpty ? null : note,
        );
    // 跟上次沒存成的一模一樣：同一個編號再送一次；改過內容就是新的一筆
    final same = _was != null && row(_was.requestId) == _was;
    Navigator.pop(context, row(same ? _was.requestId : _id));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: const Text('零用金'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_was != null) const _AgainHint(),
            Wrap(spacing: 8, children: [
              SelectChip(key: const Key('petty-in'), label: const Text('放進去'), selected: !_out, onSelected: (_) => setState(() => _out = false)),
              SelectChip(key: const Key('petty-out'), label: const Text('拿出來'), selected: _out, onSelected: (_) => setState(() => _out = true)),
            ]),
            const SizedBox(height: 8),
            NumberField.money(
                key: const Key('petty-amount'),
                controller: _amount,
                autofocus: true,
                onChanged: (_) => _err == null ? null : setState(() => _err = null),
                decoration: InputDecoration(labelText: '金額', prefixText: '\$ ', errorText: _err)),
            const SizedBox(height: 4),
            CheckboxListTile(
              key: const Key('petty-drawer'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _drawer,
              onChanged: (v) => setState(() => _drawer = v ?? false),
              title: Text(_out ? '放回收銀機' : '從收銀機拿的'),
              subtitle: Text('打烊點現金時，應有現金會${_out ? '加上' : '扣掉'}這筆', style: const TextStyle(fontSize: AppType.small)),
            ),
            ListTile(
              key: const Key('petty-day'),
              contentPadding: EdgeInsets.zero,
              title: const Text('哪一天'),
              subtitle: switch (widget.petty.lateNote(_day)) {
                final s? => Text(s, key: const Key('petty-late'), style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.4)),
                _ => null,
              },
              trailing: Text('${_day.month}/${_day.day}', style: const TextStyle(fontSize: AppType.title)),
              onTap: () async {
                final today = bizToday();
                final d = await showDatePicker(
                    context: context, initialDate: _day, firstDate: DateTime(today.year, today.month, today.day - 90), lastDate: DateTime(today.year, today.month, today.day));
                if (d != null && mounted) setState(() => _day = d);
              },
            ),
            TextField(
                key: const Key('petty-note'),
                controller: _note,
                maxLength: 60,
                decoration: const InputDecoration(labelText: '說明（不一定要填）')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(key: const Key('petty-save'), onPressed: _save, child: const Text('儲存')),
        ],
      );
}

typedef _PettyCount = ({String requestId, double counted, String? note});

class _PettyCountDialog extends StatefulWidget {
  const _PettyCountDialog({required this.expect, this.again});
  final double expect;
  final _PettyCount? again;
  @override
  State<_PettyCountDialog> createState() => _PettyCountDialogState();
}

class _PettyCountDialogState extends State<_PettyCountDialog> {
  final _id = const Uuid().v4();
  late final _was = widget.again;
  late final _counted = TextEditingController(text: _was == null ? '' : NumberFormat('0.##').format(_was.counted));
  late final _note = TextEditingController(text: _was?.note ?? '');
  String? _err;

  @override
  void dispose() {
    _counted.dispose();
    _note.dispose();
    super.dispose();
  }

  double? get _v => double.tryParse(_counted.text.replaceAll(',', ''));

  void _save() {
    final v = _v;
    if (v == null) return setState(() => _err = '請填數到多少，沒有錢就填 0');
    if (v > 1000000) return setState(() => _err = '最多 1,000,000');
    final note = _note.text.trim(), n = note.isEmpty ? null : note;
    final same = _was != null && _was.counted == v && _was.note == n; // 同上：一樣的再送一次，不會記兩次
    Navigator.pop(context, (requestId: same ? _was.requestId : _id, counted: v, note: n));
  }

  @override
  Widget build(BuildContext context) {
    final v = _v, diff = v == null ? null : v - widget.expect;
    return AlertDialog(
      scrollable: true,
      title: const Text('數一數'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_was != null) const _AgainHint(),
          Text('現在應該剩 ${ntd(widget.expect)}', style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          NumberField.money(
              key: const Key('petty-counted'),
              controller: _counted,
              autofocus: true,
              onChanged: (_) => setState(() => _err = null),
              decoration: InputDecoration(labelText: '實際數到', prefixText: '\$ ', errorText: _err)),
          const SizedBox(height: 10),
          Text(
              diff == null
                  ? '填完會算差多少。'
                  : diff == 0
                      ? '剛好。'
                      : '${diff > 0 ? '多' : '少'} ${ntd(diff.abs())}。存了之後照數到的算，差的只記在這裡，不算進損益。',
              key: const Key('petty-diff'),
              style: TextStyle(color: diff == null || diff == 0 ? AppColors.muted : AppColors.warn, fontSize: AppType.small, height: 1.5)),
          const SizedBox(height: 10),
          TextField(
              key: const Key('petty-count-note'),
              controller: _note,
              maxLength: 60,
              decoration: const InputDecoration(labelText: '說明（不一定要填）')),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(key: const Key('petty-count-save'), onPressed: _save, child: const Text('儲存')),
      ],
    );
  }
}
