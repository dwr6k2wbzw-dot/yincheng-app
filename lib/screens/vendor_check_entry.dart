part of 'vendor_check_screen.dart';

enum _EntryKind { vendor, totals, extra, flag, link, withdraw }

/// 只有在按下確認時回傳草稿，沒有連動進貨或匯款。
class _Entry extends StatefulWidget {
  const _Entry(this.kind, this.month, this.vendor, {this.total, this.count, this.row, this.line});
  final _EntryKind kind;
  final DateTime month;
  final String vendor;
  final int? total, count;
  final VendorCheckRow? row;
  final VendorCheckLine? line;

  @override
  State<_Entry> createState() => _EntryState();
}

class _EntryState extends State<_Entry> {
  final _name = TextEditingController();
  final _note = TextEditingController();
  final _number = TextEditingController();
  late final _amount = TextEditingController(text: widget.total == null ? '' : _raw(widget.total!.abs()));
  late final _count = TextEditingController(text: widget.count?.toString() ?? '');
  late bool _negative = (widget.total ?? 0) < 0;
  DateTime? _day;
  String? _error;
  String _flag = 'missing';
  bool _sent = false;

  String _raw(int c) => c % 100 == 0 ? '${c ~/ 100}' : '${c ~/ 100}.${(c % 100).toString().padLeft(2, '0')}';
  bool get _dirty => _flag != 'missing' || _name.text.isNotEmpty || _note.text.isNotEmpty || _number.text.isNotEmpty ||
      _amount.text != (widget.total == null ? '' : _raw(widget.total!.abs())) ||
      _count.text != (widget.count?.toString() ?? '') || _negative != ((widget.total ?? 0) < 0) || _day != null;

  @override
  void dispose() {
    for (final field in [_name, _note, _number, _amount, _count]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate() async {
    final month = widget.month;
    final d = await showDatePicker(
      context: context,
      helpText: '紙本上的日期',
      initialDate: _day ?? DateTime(month.year, month.month),
      firstDate: DateTime(month.year, month.month),
      lastDate: DateTime(month.year, month.month + 1, 0),
    );
    if (d != null && mounted) setState(() => _day = d);
  }

  void _submit() {
    if (_sent) return;
    final amountText = halfWidthNumber(_amount.text.trim());
    final countText = halfWidthNumber(_count.text.trim());
    final note = _note.text.trim();
    final number = _number.text.trim();
    final cents = parseVendorCents(amountText);
    final signed = cents == null ? null : _negative ? -cents : cents;
    final count = int.tryParse(countText);
    void invalid(String message) => setState(() => _error = message);
    final needsAmount = widget.kind == _EntryKind.extra ||
        (widget.kind == _EntryKind.flag && _flag == 'amount') ||
        (widget.kind == _EntryKind.totals && amountText.isNotEmpty);
    if (needsAmount && (cents == null || cents < 0 || amountText.contains('-'))) {
      invalid('請填有效的金額，最多到小數點後兩位。負數請打開下方開關。');
      return;
    }
    if (needsAmount && cents != null && cents > 999999999999) {
      invalid('金額超過可核對的上限，請確認輸入單位是元。');
      return;
    }
    final Map<String, dynamic> data;
    switch (widget.kind) {
      case _EntryKind.vendor:
        if (_name.text.trim().isEmpty || _name.text.trim() == '未填廠商') {
          invalid('請填廠商名稱');
          return;
        }
        data = {'vendor': _name.text.trim()};
      case _EntryKind.totals:
        if (countText.isNotEmpty && (count == null || count < 0 || count > 99999 || !RegExp(r'^\d+$').hasMatch(countText))) {
          invalid('張數請填 0 至 99,999 的整數，沒有提供就留白。');
          return;
        }
        data = {'total': signed, 'count': count};
      case _EntryKind.extra:
        if (_day == null) {
          invalid('請選紙本上的日期');
          return;
        }
        data = {'id': const Uuid().v4(), 'date': _day!.toIso8601String().substring(0, 10),
          'number': number, 'cents': signed, 'note': note};
      case _EntryKind.flag:
        if (_flag == 'amount' && signed == widget.row!.cents) {
          invalid('金額與掌櫃一樣，請再看一次。');
          return;
        }
        if (_flag == 'other' && note.isEmpty) {
          invalid('請記下這張單據哪裡不同');
          return;
        }
        final reason = switch (_flag) {
          'missing' => '找不到紙本',
          'amount' => '紙本 ${_cash(signed!)}',
          _ => '其他差異',
        };
        data = {'id': widget.row!.id, 'status': 'issue', 'note': note.isEmpty ? reason : '$reason・$note'};
      case _EntryKind.link:
        if (note.isEmpty) {
          invalid('請記下能確認是同一筆的原因');
          return;
        }
        data = {'id': widget.row!.id, 'row': widget.line!.row, 'note': note};
      case _EntryKind.withdraw:
        if (note.isEmpty || note.runes.length > 500) {
          invalid('請填寫撤回原因，最多 500 字。');
          return;
        }
        data = {'note': note};
    }
    _sent = true;
    Navigator.pop(context, data);
  }

  Widget _amountField(String label) => Column(children: [
    NumberField(
      key: const Key('vendor-check-amount'),
      controller: _amount,
      decimals: true,
      keepInvalid: true,
      selectAllOnFocus: true,
      decoration: InputDecoration(labelText: label, suffixText: '元'),
    ),
    SwitchListTile.adaptive(
      title: Text(widget.kind == _EntryKind.totals ? '本期總額為負數' : '這張是退貨或折讓'),
      contentPadding: EdgeInsets.zero,
      value: _negative,
      onChanged: (value) => setState(() => _negative = value),
    ),
  ]);

  @override
  Widget build(BuildContext context) {
    final (title, submit) = switch (widget.kind) {
      _EntryKind.vendor => ('找不到廠商？', '查看這家廠商'),
      _EntryKind.totals => ('紙本總表', '儲存總表'),
      _EntryKind.extra => ('手上多一張', '記下這張紙本'),
      _EntryKind.flag => ('這張哪裡不一樣？', '記下差異，下一張'),
      _EntryKind.link => ('確認同一筆', '已核對原單，確認同一筆'),
      _EntryKind.withdraw => ('撤回選錯的帳單', '下一步，確認撤回內容'),
    };
    final row = widget.row;
    final line = widget.line;
    return UnsavedGuard(
      dirty: () => _dirty && !_sent,
      child: Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(child: ListView(
          padding: const EdgeInsets.all(16),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            _hint([_monthName(widget.month), if (widget.vendor.isNotEmpty) widget.vendor].join('  ·  ')),
            _gap,
            if (row != null) ...[
              SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _pair('掌櫃進貨', '${dateText(row.day)}・${_slipNo(row.slip)}'),
                if (line != null) _pair('帳單${line.sourceLabel}', '${dateText(line.date)}・${_slipNo(line.number)}'),
                _pair(line == null ? '掌櫃金額' : '兩邊金額', _cash(row.cents)),
                const Divider(height: 26),
                _photo(context, row.photo),
              ])),
              _gap,
            ],
            if (widget.kind == _EntryKind.vendor) ...[
              _hint('本月還沒登記進貨也能先核對帳單。請填店內使用的廠商全名，避免同一家重複建檔。'),
              _gap,
              TextField(controller: _name, autofocus: true, maxLength: 600,
                  decoration: const InputDecoration(labelText: '廠商名稱')),
            ],
            if (widget.kind == _EntryKind.totals) ...[
              _hint('總表用來核對整月紙本，儲存後仍要逐張核對。只算本期，不含上期欠款。沒有的欄位留白，清空再存可取消原設定。'),
              _gap,
              _amountField('廠商本期總額（選填）'),
              NumberField(controller: _count, keepInvalid: true, grouping: false,
                  decoration: const InputDecoration(labelText: '廠商提供的張數（選填）', suffixText: '張')),
            ],
            if (widget.kind == _EntryKind.extra) ...[
              _hint('先記下單據，確認是否重複或跨期。確認收貨後，再決定是否補登。'),
              _gap,
              _button(_day == null ? '選擇紙本日期' : dateText(_day!), _pickDate, primary: false, icon: Icons.calendar_today_outlined),
              _gap,
              TextField(controller: _number, maxLength: 100,
                  decoration: const InputDecoration(labelText: '完整銷貨單號', helperText: '請保留開頭的 0')),
              _gap,
              _amountField('紙本金額'),
            ],
            if (widget.kind == _EntryKind.flag) ...[
              Wrap(spacing: 8, children: [
                for (final item in const [('missing', '找不到這張'), ('amount', '金額不同'), ('other', '其他')])
                  ChoiceChip(label: Text(item.$2), selected: _flag == item.$1,
                      onSelected: (_) => setState(() => _flag = item.$1)),
              ]),
              _gap,
              if (_flag == 'amount') _amountField('紙本金額'),
            ],
            if (widget.kind == _EntryKind.link) ...[
              _hint('請先比對原始單據，確認兩邊是同一筆交易。此操作只記錄關聯，不會更改進貨。'),
              _gap,
            ],
            if (widget.kind == _EntryKind.withdraw) ...[
              const Text('選錯廠商或帳期時才需要撤回。廠商寄來更正版，請用「換帳單」。'),
              _gap,
              _hint('撤回原因會保留在店內的操作紀錄。'),
              _gap,
            ],
            if (row != null || widget.kind == _EntryKind.extra || widget.kind == _EntryKind.withdraw)
              TextField(
                key: const Key('vendor-check-note'),
                controller: _note,
                minLines: 2, maxLines: 4, maxLength: widget.kind == _EntryKind.flag ? 460 : 500,
                decoration: InputDecoration(labelText: switch (widget.kind) {
                  _EntryKind.withdraw => '撤回原因（必填）',
                  _EntryKind.link => '確認原因（必填）',
                  _ => _flag == 'other' ? '差異說明（必填）' : '備註（選填）',
                }),
              ),
            if (_error != null) _hint(_error!, color: AppColors.bad),
            _gap,
            _button(submit, _submit, key: const Key('vendor-check-submit')),
          ],
        )),
      ),
    );
  }
}
