import 'package:flutter/material.dart';

import '../data/reservation_models.dart';
import '../data/special_day_plan.dart';
import '../data/store_hours.dart' show dayRunsText;
import '../theme.dart';
import 'common.dart';

/// 特殊日期的編輯視窗（第 6 批 B-26）：整天不開放、只關幾個時段、照常開只改名額，三選一。
/// [slots]＝選的那幾天裡有的時段；空的（讀不到、資料庫還沒更新）就沒有「只關幾個時段」。
/// [reopens]＝這幾天本來就不開放，存成另外兩種會變成開放。回 null＝按了取消
Future<SpecialDayDraft?> askSpecialDay(BuildContext context,
        {required List<DateTime> days, ReservationSpecialDay? current, List<String> slots = const [], bool reopens = false}) =>
    showDialog<SpecialDayDraft>(
        context: context, builder: (_) => _SpecialDayDialog(days: days, current: current, slots: slots, reopens: reopens));

class _SpecialDayDialog extends StatefulWidget {
  const _SpecialDayDialog({required this.days, this.current, required this.slots, required this.reopens});
  final List<DateTime> days;
  final ReservationSpecialDay? current;
  final List<String> slots;
  final bool reopens;
  @override
  State<_SpecialDayDialog> createState() => _SpecialDayDialogState();
}

class _SpecialDayDialogState extends State<_SpecialDayDialog> {
  late final _cur = widget.current;
  late SpecialDayKind _kind = _cur == null || _cur.closed
      ? SpecialDayKind.closed
      : closedSlotsText(_cur, widget.slots) != null
          ? SpecialDayKind.slots
          : SpecialDayKind.open;
  late final Set<String> _off = {for (final t in _cur?.closed == true ? const <String>[] : _cur?.closedSlots ?? const <String>[]) if (widget.slots.contains(t)) t};
  late final _note = TextEditingController(text: _cur?.note ?? '');
  late final _groups = TextEditingController(text: _cur?.maxGroups?.toString() ?? '');
  late final _guests = TextEditingController(text: _cur?.maxGuests?.toString() ?? '');
  late final _large = TextEditingController(text: _cur?.maxLarge?.toString() ?? '');
  // 只關時段時，名額平常不用動：收起來，本來就有設的才打開
  late bool _caps = _cur?.maxGroups != null || _cur?.maxGuests != null || _cur?.maxLarge != null;
  String? _slotErr;
  final _capErr = <TextEditingController, String>{};

  @override
  void dispose() {
    for (final c in [_note, _groups, _guests, _large]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _num(TextEditingController c) => c.text.trim().isEmpty ? null : int.tryParse(c.text.trim());

  void _save() {
    final caps = _kind == SpecialDayKind.open || (_kind == SpecialDayKind.slots && _caps);
    setState(() {
      _slotErr = _kind == SpecialDayKind.slots && _off.isEmpty ? '點一下要關掉的時段' : null;
      _capErr.clear();
      // 有填就一定要是 0～999 的整數；打錯不能默默當成「照平常」（Codex 審查）
      if (caps) {
        for (final c in [_groups, _guests, _large]) {
          final v = _num(c);
          if (c.text.trim().isNotEmpty && (v == null || v < 0 || v > 999)) _capErr[c] = '請填 0～999，或留空白';
        }
      }
    });
    if (_slotErr != null || _capErr.isNotEmpty) return;
    final note = _note.text.trim();
    Navigator.pop(
        context,
        SpecialDayDraft(_kind,
            off: _kind == SpecialDayKind.slots ? {..._off} : const {},
            note: note.isEmpty ? null : note,
            maxGroups: caps ? _num(_groups) : null,
            maxGuests: caps ? _num(_guests) : null,
            maxLarge: caps ? _num(_large) : null));
  }

  void _flip(List<String> group) => setState(() {
        _slotErr = null;
        group.every(_off.contains) ? _off.removeAll(group) : _off.addAll(group);
      });

  Widget _cap(TextEditingController c, String key, String label) => TextField(
      key: Key(key),
      controller: c,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(labelText: label, errorText: _capErr[c]));

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);
    final half = splitNoon(widget.slots);
    final all = widget.slots.isNotEmpty && widget.slots.every(_off.contains);
    return AlertDialog(
      key: const Key('sp-dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      // 好幾天的標題長：字小一點，手機上不要斷成兩行
      title: widget.days.length > 1
          ? Text('${dayRunsText(widget.days)}・${widget.days.length} 天', style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600))
          : Text(dayRunsText(widget.days)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            RadioGroup<SpecialDayKind>(
              groupValue: _kind,
              onChanged: (v) => setState(() => _kind = v!),
              child: Column(children: [
                const RadioListTile(
                    key: Key('sp-closed'),
                    contentPadding: EdgeInsets.zero,
                    value: SpecialDayKind.closed,
                    title: Text('整天不開放線上訂位'),
                    subtitle: Text('公休、包場', style: TextStyle(fontSize: AppType.small))),
                if (widget.slots.isNotEmpty)
                  const RadioListTile(
                      key: Key('sp-slots'),
                      contentPadding: EdgeInsets.zero,
                      value: SpecialDayKind.slots,
                      title: Text('只關幾個時段'),
                      subtitle: Text('中午包場、提早打烊', style: TextStyle(fontSize: AppType.small))),
                const RadioListTile(
                    key: Key('sp-open'),
                    contentPadding: EdgeInsets.zero,
                    value: SpecialDayKind.open,
                    title: Text('照常開，只改名額'),
                    subtitle: Text('空白的照平常', style: TextStyle(fontSize: AppType.small))),
              ]),
            ),
            if (widget.reopens && _kind != SpecialDayKind.closed)
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 4),
                child: Text('這${widget.days.length == 1 ? '天' : '幾天'}本來不開放，存了就會開放線上訂位。',
                    key: const Key('sp-reopens'), style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.5)),
              ),
            if (_kind == SpecialDayKind.slots) ...[
              const SizedBox(height: 8),
              Text('點一下要關掉的時段', style: muted),
              const SizedBox(height: 8),
              if (half.noon.isNotEmpty && half.evening.isNotEmpty) ...[
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (key, label, group) in [('sp-noon', '中午全關', half.noon), ('sp-evening', '晚上全關', half.evening)])
                    SelectChip(key: Key(key), label: Text(label), selected: group.every(_off.contains), onSelected: (_) => _flip(group)),
                ]),
                const SizedBox(height: 4),
                Divider(color: AppColors.line),
                const SizedBox(height: 4),
              ],
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final t in widget.slots)
                  SelectChip(key: Key('sp-slot-$t'), label: Text(slotChipText(t)), selected: _off.contains(t), onSelected: (_) => _flip([t])),
              ]),
              const SizedBox(height: 8),
              Text(
                  _slotErr ??
                      (_off.isEmpty
                          ? '已經訂好的客人，存的時候會先問你怎麼處理。'
                          : all
                              ? '每個時段都關了，會存成整天不開放。'
                              : '${slotRunsText(_off, widget.slots)} 不收，其他時段照收。'),
                  key: const Key('sp-off-line'),
                  style: _slotErr == null ? muted : muted.copyWith(color: AppColors.bad)),
            ],
            const SizedBox(height: 8),
            TextField(
                key: const Key('sp-note'),
                controller: _note,
                maxLength: 100,
                // 標題太長在手機上被切掉（實測 12/9）：標題只寫「說明」，其他放下面的說明字（會換行）
                decoration: InputDecoration(
                    labelText: '說明',
                    helperText: '會顯示在訂位頁，例如：${_kind == SpecialDayKind.slots ? '中午包場' : '包場'}。英文、日文的客人看到的也是這一句',
                    helperMaxLines: 2)),
            if (_kind == SpecialDayKind.slots && !_caps)
              TextButton(key: const Key('sp-caps'), onPressed: () => setState(() => _caps = true), child: const Text('這天的名額也要改')),
            if (_kind == SpecialDayKind.open || (_kind == SpecialDayKind.slots && _caps)) ...[
              const SizedBox(height: 8),
              Text('這天改名額（空白＝照平常）', style: muted),
              _cap(_groups, 'sp-groups', '最多幾組'),
              _cap(_guests, 'sp-guests', '最多幾位'),
              _cap(_large, 'sp-large', '大桌最多幾組'),
            ],
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(key: const Key('sp-save'), onPressed: _save, child: const Text('儲存')),
      ],
    );
  }
}
