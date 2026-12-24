// 交班點錢（ops 0368，測試報告 E-25）：早班、晚班各點一次抽屜，每一班差多少各自看得到。
// 填抽屜裡全部的錢就好，找零金（點單設定）自動扣；點完可以把營業額收走，只留找零金。
// 店裡的人都可以點；看不到營收的人（兼職）只知道自己點了多少，不會看到應該有多少。
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/pos_format.dart';
import '../widgets/read_only.dart';

/// 回 true＝點好了
Future<bool> showPosCashCount(BuildContext context, Membership m, {required int cashFloat}) async {
  if (storeReadOnly(context)) {
    showReadOnlyNotice(context);
    return false;
  }
  return await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _CountSheet(membership: m, cashFloat: cashFloat),
      ) ??
      false;
}

class _CountSheet extends StatefulWidget {
  const _CountSheet({required this.membership, required this.cashFloat});
  final Membership membership;
  final int cashFloat;
  @override
  State<_CountSheet> createState() => _CountSheetState();
}

class _CountSheetState extends State<_CountSheet> {
  final _amount = TextEditingController(), _note = TextEditingController();
  bool _take = false, _busy = false;
  String? _err;

  // 沒存成功再按一次：內容一樣就用同一個編號，不會記兩次；改過內容就是新的一次
  String _id = const Uuid().v4();
  String? _sent;

  double? get _v => double.tryParse(_amount.text.replaceAll(',', '').trim());
  double get _taken => ((_v ?? 0) - widget.cashFloat).clamp(0, double.infinity).toDouble();

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final v = _v;
    if (v == null) return setState(() => _err = '請填抽屜裡點到多少');
    if (_busy) return;
    final sig = '$v|$_take|${_note.text.trim()}';
    if (_sent != null && _sent != sig) _id = const Uuid().v4();
    _sent = sig;
    setState(() => _busy = true);
    try {
      final r = await AppScope.of(context)
          .repo
          .posCashCountAdd(widget.membership.storeId, requestId: _id, counted: v, take: _take, note: _note.text.trim().isEmpty ? null : _note.text.trim());
      if (!mounted) return;
      final took = r.taken > 0 ? '，收走 ${ntd(r.taken)}' : '';
      showMessage(context, r.shiftDiff == null ? '記好了，點到 ${ntd(r.counted)}$took' : '記好了，這一班${PosCashCount.diffText(r.shiftDiff!)}$took', top: true);
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _err = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final fl = widget.cashFloat, muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        const SheetTitle('交班點錢'),
        Text('把抽屜裡的錢全部數一數。${fl > 0 ? '找零金 ${ntd(fl)} 也算在裡面，不用自己扣。' : ''}', style: muted),
        const SizedBox(height: 14),
        NumberField.money(
          key: const Key('pos-count-amount'),
          controller: _amount,
          autofocus: true,
          onChanged: (_) => setState(() => _err = null),
          decoration: InputDecoration(labelText: '抽屜裡一共多少', prefixText: '\$ ', errorText: _err),
        ),
        const SizedBox(height: 6),
        CheckboxListTile(
          key: const Key('pos-count-take'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _take,
          onChanged: (v) => setState(() => _take = v ?? false),
          title: Text(fl > 0 ? '點完把錢收走，抽屜只留找零金' : '點完把錢收走'),
          subtitle: _take && _v != null ? Text('收走 ${ntd(_taken)}', style: const TextStyle(fontSize: AppType.small)) : null,
        ),
        const SizedBox(height: 6),
        TextField(
            key: const Key('pos-count-note'), controller: _note, maxLength: 60, decoration: const InputDecoration(labelText: '說明（不一定要填）', hintText: '例如 早班')),
        const SizedBox(height: 4),
        FilledButton(
          key: const Key('pos-count-save'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _busy ? null : _save,
          child: Text(_busy ? '存一下…' : '儲存'),
        ),
      ]),
    );
  }
}

/// 「點單收款」那一頁裡的：那天點過幾次，一次一行
class PosCashCountList extends StatelessWidget {
  const PosCashCountList({super.key, required this.counts, required this.onVoid});
  final List<PosCashCount> counts;
  final Future<void> Function(PosCashCount c) onVoid;

  Future<void> _open(BuildContext context, PosCashCount c) async {
    Widget row(String a, String b, {Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(a, style: TextStyle(color: AppColors.muted))),
            Text(b, style: TextStyle(fontFeatures: tabular, color: color, fontWeight: AppFont.label)),
          ]),
        );
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        scrollable: true,
        title: Text('${timeText(c.at)}　${c.who ?? ''}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          row('抽屜裡一共', ntd(c.counted)),
          if (c.cashFloat > 0) row('找零金', ntd(c.cashFloat)),
          row('今天到這時候應有的現金', ntd(c.expected)),
          row('這一班', PosCashCount.diffText(c.shiftDiff), color: c.shiftDiff <= -0.5 ? AppColors.bad : null),
          // 當天第一次點的，整天跟這一班是同一個數字，不用寫兩次
          if ((c.diff - c.shiftDiff).abs() >= 0.5) row('今天到這時候', PosCashCount.diffText(c.diff), color: c.diff <= -0.5 ? AppColors.bad : null),
          if (c.taken > 0) row('收走', ntd(c.taken)),
          if (c.note != null) Padding(padding: const EdgeInsets.only(top: 8), child: Align(alignment: Alignment.centerLeft, child: Text(c.note!))),
        ]),
        actions: [
          if (c.canVoid)
            TextButton(key: const Key('pos-count-void'), onPressed: () => Navigator.pop(d, true), child: Text('點錯了，作廢', style: TextStyle(color: AppColors.bad))),
          FilledButton(onPressed: () => Navigator.pop(d, false), child: const Text('好')),
        ],
      ),
    );
    if (ok == true) await onVoid(c);
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('交班點錢', style: TextStyle(color: AppColors.muted)),
        for (final (i, c) in counts.indexed)
          InkWell(
            key: Key('pos-count-$i'),
            onTap: () => _open(context, c),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Expanded(
                  child: Text([timeText(c.at), if (c.who != null) c.who!, if (c.note != null) c.note!].join('　'), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 8),
                Text(PosCashCount.diffText(c.shiftDiff),
                    style: TextStyle(
                        fontFeatures: tabular,
                        fontWeight: AppFont.label,
                        color: c.shiftDiff <= -0.5 ? AppColors.bad : c.shiftDiff.abs() < 0.5 ? AppColors.good : AppColors.warn)),
                Icon(Icons.chevron_right, size: 18, color: AppColors.muted),
              ]),
            ),
          ),
      ]);
}
