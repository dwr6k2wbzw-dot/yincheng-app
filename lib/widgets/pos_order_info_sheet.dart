// 改時間、稱呼、桌號（ops 0368，測試報告 E-13）：客人換時間來拿、改成內用、換位子，不用取消重打，取餐號不變；收過錢的也可以改。
import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';

import '../data/pos.dart';
import '../services/clock.dart';
import '../theme.dart';
import 'common.dart';
import 'number_field.dart';
import 'pos_dialogs.dart' show PosPickupDays;
import 'time_picker24.dart';

/// 改成什麼（每一格都帶，沒改的照原本）
typedef PosInfoPick = ({DateTime? pickupAt, String guest, String tail, String dine, String? tableId});

/// 沒改回 null
Future<PosInfoPick?> showPosOrderInfoSheet(BuildContext context, PosOrder o, {required List<PosTable> tables}) => showModalBottomSheet<PosInfoPick>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PosOrderInfoSheet(order: o, tables: tables),
    );

class PosOrderInfoSheet extends StatefulWidget {
  const PosOrderInfoSheet({super.key, required this.order, required this.tables});
  final PosOrder order;
  final List<PosTable> tables;
  @override
  State<PosOrderInfoSheet> createState() => _PosOrderInfoSheetState();
}

class _PosOrderInfoSheetState extends State<PosOrderInfoSheet> {
  PosOrder get _o => widget.order;
  late DateTime? _pickup = _o.pickupAt;
  late String _dine = _o.dine;
  late String? _table = _o.tableId;
  late final _guest = TextEditingController(text: _o.guestName ?? '');
  late final _tail = TextEditingController(text: _o.phoneTail ?? '');

  @override
  void dispose() {
    _guest.dispose();
    _tail.dispose();
    super.dispose();
  }

  bool get _tailBad => _tail.text.trim().isNotEmpty && !RegExp(r'^\d{4}$').hasMatch(_tail.text.trim());

  void _go() {
    final same = _pickup == _o.pickupAt &&
        _dine == _o.dine &&
        _table == _o.tableId &&
        _guest.text.trim() == (_o.guestName ?? '') &&
        _tail.text.trim() == (_o.phoneTail ?? '');
    Navigator.pop<PosInfoPick>(context, same ? null : (pickupAt: _pickup, guest: _guest.text.trim(), tail: _tail.text.trim(), dine: _dine, tableId: _table));
  }

  Future<void> _pickTime() async {
    final now = zgNow();
    final t = await pickTime24(context, TimeOfDay.fromDateTime(toTaipei(_pickup ?? posPickupAfter(now, 15))), help: '客人幾點來拿');
    if (t != null && mounted) setState(() => _pickup = posPickupClock(zgNow(), t.hour, t.minute, was: _pickup));
  }

  @override
  Widget build(BuildContext context) {
    // 停用的桌子不給選；這張單原本就在那桌的留著
    final tables = [for (final t in widget.tables) if (t.active || t.id == _o.tableId) t];
    const head = TextStyle(fontWeight: AppFont.heading);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        SheetTitle('第 ${_o.number} 號改時間、稱呼${tables.isEmpty ? '' : '、桌號'}'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (v, label) in const [('in', '內用'), ('out', '外帶')])
            SelectChip(
                key: Key('pos-info-$v'),
                large: true,
                label: Text(label),
                selected: _dine == v,
                onSelected: (_) => setState(() {
                      _dine = v;
                      if (v == 'out') _table = null;
                    })),
        ]),
        if (_dine == 'in' && tables.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Text('桌號', style: head),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final t in tables)
              SelectChip(
                  key: Key('pos-info-table-${t.name}'),
                  large: true,
                  label: Text(t.name),
                  selected: _table == t.id,
                  onSelected: (_) => setState(() => _table = _table == t.id ? null : t.id)),
          ]),
        ],
        const SizedBox(height: 14),
        const Text('幾點來拿', style: head),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final m in posPickupMinutes)
            SelectChip(
                key: Key('pos-info-pickup-$m'),
                label: Text('$m 分鐘後'),
                selected: false,
                onSelected: (_) => setState(() => _pickup = posPickupAfter(zgNow(), m))),
          SelectChip(
              key: const Key('pos-info-pickup-custom'),
              label: Text(_pickup == null ? '自訂時間' : posPickupText(_pickup!)),
              selected: _pickup != null,
              onSelected: (_) => _pickTime()),
          if (_pickup != null)
            TextButton(key: const Key('pos-info-pickup-clear'), onPressed: () => setState(() => _pickup = null), child: const Text('現在就做')),
        ]),
        if (_pickup case final at?) ...[
          const SizedBox(height: 8),
          PosPickupDays(value: at, onChanged: (v) => setState(() => _pickup = v)),
        ],
        const SizedBox(height: 14),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            flex: 3,
            child: TextField(
                key: const Key('pos-info-guest'), controller: _guest, maxLength: 20, decoration: const InputDecoration(labelText: '稱呼', counterText: '')),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: NumberField(
              key: const Key('pos-info-tail'),
              controller: _tail,
              grouping: false,
              maxDigits: 4,
              tooLong: '末碼只要 4 個數字',
              decoration: InputDecoration(labelText: '電話末四碼', errorText: _tailBad ? '請填 4 個數字' : null),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ]),
        const SizedBox(height: 14),
        FilledButton(
          key: const Key('pos-info-save'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _tailBad ? null : _go,
          child: const Text('改好了'),
        ),
      ]),
    );
  }
}
