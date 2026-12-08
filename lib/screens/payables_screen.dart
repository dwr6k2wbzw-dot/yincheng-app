import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/saas_words.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_button.dart';
import '../widgets/month_switcher.dart';
import '../widgets/number_field.dart';

/// 整月待匯款明細（ops 0224，老闆 2026-12-08）：員工薪資、月結廠商、租金、固定支出。
/// 只有老闆（入口只給老闆、資料庫也擋）。看的是「某個月的帳」，下個月付；一打開是上個月的帳。
class PayablesScreen extends StatefulWidget {
  const PayablesScreen({super.key, required this.membership});
  final Membership membership;

  @override
  State<PayablesScreen> createState() => _PayablesScreenState();
}

class _PayablesScreenState extends State<PayablesScreen> {
  late DateTime _month;
  List<PayableItem>? _items;
  Object? _error;
  final _busy = <String>{};

  String get _sid => widget.membership.storeId;
  Repository get _repo => AppScope.of(context).repo;

  static DateTime get _max => bizMonth();

  @override
  void initState() {
    super.initState();
    final m = bizMonth();
    _month = DateTime(m.year, m.month - 1); // 這個月要付的是上個月的帳
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final m = _month;
    setState(() {
      _items = null;
      _error = null;
    });
    try {
      final items = await _repo.payablesMonth(_sid, m);
      if (!mounted || m != _month) return;
      setState(() => _items = items);
    } catch (e) {
      if (!mounted || m != _month) return;
      setState(() => _error = e);
    }
  }

  Future<void> _toggle(PayableItem it, bool paid) async {
    if (_busy.contains(it.key)) return;
    setState(() {
      _busy.add(it.key);
      _items = [
        for (final i in _items!)
          if (i.key == it.key)
            i.copyWith(paid: paid, paidAmount: it.amount)
          else
            i,
      ];
    });
    try {
      await _repo.payableMark(_sid, _month, it.key, paid);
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
                  '廠商資料有寫結帳日的（例：每月 25 號）照廠商的。到期前 3 天小鈴鐺會提醒。',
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
    return Scaffold(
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
                '${_month.month} 月的帳，${DateTime(_month.year, _month.month + 1).month} 月付。'
                '匯好了就勾起來；${sw('已核銷')}的進貨自動算付過了。',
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
            else if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Text('${_month.month} 月沒有要匯款的帳（薪資、月結進貨、租金、固定支出都沒有）。',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.muted)),
              )
            else ...[
              _summary(items),
              for (final e in payablesByKind(items).entries) ...[
                const SizedBox(height: 16),
                _sectionHeader(e.key, e.value),
                const SizedBox(height: 6),
                for (final it in e.value) ...[
                  _tile(it),
                  const SizedBox(height: 8),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _summary(List<PayableItem> items) {
    final t = PayablesTotal.of(items);
    final done = t.unpaidCount == 0;
    return SectionCard(
      child: Row(children: [
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('合計',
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
            Text(done ? '都匯好了' : '還沒匯（${'${countText(t.unpaidCount)} 筆'}）',
                style: TextStyle(
                    color: done ? AppColors.good : AppColors.muted,
                    fontSize: AppType.small)),
            Text(done ? '✓' : ntd(t.unpaid),
                key: const Key('payables-unpaid'),
                style: TextStyle(
                    fontSize: AppType.heading,
                    fontWeight: FontWeight.w600,
                    color: done ? AppColors.good : AppColors.text)),
          ]),
        ),
      ]),
    );
  }

  Widget _sectionHeader(String kind, List<PayableItem> list) {
    final t = PayablesTotal.of(list);
    return Row(children: [
      Expanded(
        child: Text(payableKindLabels[kind]!,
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
        Semantics(
          label: '${it.name}已匯款',
          child: Checkbox(
            key: Key('payable-check-${it.key}'),
            value: it.paid,
            onChanged:
                it.autoPaid || busy ? null : (v) => _toggle(it, v ?? false),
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
                          color: it.paid ? AppColors.muted : AppColors.text)),
                ),
                const SizedBox(width: 8),
                Text(ntd(it.amount),
                    style: TextStyle(
                        fontSize: AppType.body,
                        fontWeight: FontWeight.w600,
                        color: it.paid ? AppColors.muted : AppColors.text)),
              ]),
              if (it.detail.isNotEmpty)
                Text(it.detail,
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 2),
              Text(dueText,
                  style: TextStyle(
                      color: it.paid ? AppColors.good : dueColor,
                      fontSize: AppType.small,
                      fontWeight: overdue || soon
                          ? FontWeight.w600
                          : FontWeight.normal)),
              if (it.changed)
                Text(
                    '勾的時候是 ${ntd(it.paidAmount!)}，現在變成 ${ntd(it.amount)}，請再確認一次',
                    style: TextStyle(
                        color: AppColors.warn, fontSize: AppType.small)),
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
              else
                Text(_noAccountHint(it.kind),
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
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

  static String _noAccountHint(String kind) => switch (kind) {
        'salary' => '還沒有帳號：到員工資料填銀行代碼、帳號',
        'vendor' => '還沒有帳號：到廠商資料填匯款帳號',
        _ => '還沒有收款帳號',
      };
}
