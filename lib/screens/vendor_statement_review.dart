import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import '../data/vendor_check.dart';
import '../data/vendor_statement.dart';
import '../services/file_pick.dart';
import '../services/vendor_statement_reader.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/unsaved_guard.dart';

const _space = SizedBox(height: 12);
const _heading = TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading);
String _cash(int cents) => ntdExact(cents / 100);
Widget _note(String text, {Color? color}) => Text(
  text, style: TextStyle(color: color ?? AppColors.muted, height: 1.45),
);

String _summary(StatementItem item) => [
  item.date == null ? '日期未讀清' : dateText(item.date!),
  item.number.isEmpty ? '無單號' : item.number,
  item.cents == null ? '金額未讀清' : _cash(item.cents!),
].join('・');

class _EditLine extends StatefulWidget {
  const _EditLine(this.month, this.original, this.item, this.problem);
  final DateTime month;
  final StatementItem original;
  final StatementItem item;
  final String? problem;

  @override
  State<_EditLine> createState() => _EditLineState();
}

class _EditLineState extends State<_EditLine> {
  late DateTime? _day = widget.item.date;
  late final _number = TextEditingController(text: widget.item.number);
  late final _initial = widget.item.cents?.abs().toString().padLeft(3, '0') ?? '';
  late final _raw = _initial.isEmpty ? '' :
      '${_initial.substring(0, _initial.length - 2)}.${_initial.substring(_initial.length - 2)}';
  late final _amount = TextEditingController(text: _raw);
  late bool _credit = (widget.item.cents ?? 0) < 0;
  String? _error;
  bool _leaving = false;

  @override
  void dispose() {
    _number.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _pickDay() async {
    final month = widget.month;
    final day = await showDatePicker(
      context: context,
      helpText: '選擇原單上的日期',
      initialDate: _day?.year == month.year && _day?.month == month.month ? _day : DateTime(month.year, month.month),
      firstDate: DateTime(month.year, month.month),
      lastDate: DateTime(month.year, month.month + 1, 0),
    );
    if (day != null && mounted) setState(() => _day = day);
  }

  void _save() {
    if (_leaving) return;
    try {
      final corrected = widget.item.confirm(widget.month,
        day: _day,
        slip: _number.text,
        amount: statementEditCents(halfWidthNumber(_amount.text), credit: _credit),
      );
      _leaving = true;
      Navigator.of(context).pop(corrected);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => UnsavedGuard(
    dirty: () => _number.text != widget.item.number || _amount.text != _raw ||
        _credit != ((widget.item.cents ?? 0) < 0) || _day != widget.item.date,
    child: Scaffold(
      appBar: AppBar(title: Text(widget.item.source)),
      body: SafeArea(child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _note('最初辨識結果'),
            Text(_summary(widget.original), style: _heading),
            if (widget.problem != null) _note(widget.problem!, color: AppColors.warn),
          ])),
          _space,
          _note('請照原單核對。只有辨識錯誤才更正，跨月的單據請分開處理。'),
          _space,
          OutlinedButton.icon(
            onPressed: _pickDay, icon: const Icon(Icons.calendar_today_outlined),
            label: Text(_day == null ? '選擇日期' : dateText(_day!)),
          ),
          _space,
          TextField(
            key: const Key('statement-number'), controller: _number, autocorrect: false, enableSuggestions: false,
            decoration: const InputDecoration(labelText: '銷貨單號（可空白）'),
          ),
          _space,
          NumberField(
            key: const Key('statement-amount'), controller: _amount, keepInvalid: true, decimals: true, selectAllOnFocus: true,
            decoration: const InputDecoration(labelText: '金額（元）'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero, title: const Text('退貨，從合計扣除'),
            value: _credit, onChanged: (value) => setState(() => _credit = value),
          ),
          if (_error != null) _note(_error!, color: AppColors.warn),
          _space,
          FilledButton(key: const Key('statement-confirm-line'), onPressed: _save, child: const Text('已核對這筆原單')),
        ],
      )),
    ),
  );
}

/// 選檔後先交代這一份帳單的去向。只有點同意才呼叫 reader，送出前不寫對帳。
Future<Map<String, dynamic>?> showVendorStatementReview(
  BuildContext context, {
  required PickedFile file,
  required String storeName,
  required VendorCheck current,
  required DateTime month,
  required StatementReader reader,
}) => Navigator.of(context).push<Map<String, dynamic>>(MaterialPageRoute(
  builder: (_) => _Review(file, storeName, current, month, reader),
));

class _Review extends StatefulWidget {
  const _Review(this.file, this.storeName, this.current, this.month, this.reader);
  final PickedFile file;
  final String storeName;
  final VendorCheck current;
  final DateTime month;
  final StatementReader reader;

  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  final _total = TextEditingController();
  final _edits = <int, StatementItem>{};
  VendorStatement? _doc;
  StatementPreview? _view;
  String? _error, _totalError;
  bool _busy = false, _confirming = false, _negative = false, _pendingOnly = false;
  String get _target => '${widget.storeName}・${widget.month.year} 年 ${widget.month.month} 月';

  @override
  void dispose() {
    _total.dispose();
    super.dispose();
  }

  bool _reused = false;
  late final String _fingerprint = sha256.convert(widget.file.bytes).toString();

  @override
  void initState() {
    super.initState();
    final old = widget.current.statement;
    if (old == null || old.source == null || old.pages == null || old.total == null ||
        old.fingerprint != _fingerprint || old.lines.any((l) => l.page == null)) return;
    // 同一份有效帳單再選一次，沿用上次人工覆核的結果，避免重送檔案與消耗額度。
    try {
      _doc = VendorStatement.fromJson({
        'ok': true, 'mode': old.source, 'pages': old.pages, 'page_kinds': old.pageKinds,
        'total': old.total, 'count': old.count, 'complete': true, 'warnings': const <String>[],
        'lines': [for (final line in old.lines) {...line.toJson(), 'uncertain': false}],
      }, filename: old.filename, fingerprint: old.fingerprint);
      _refresh();
      _reused = true;
    } on FormatException {
      _doc = null;
      _view = null;
      _error = '已存明細不完整，請重新核對原檔。';
    }
  }

  Future<void> _read() async {
    if (_busy || _doc != null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final json = await widget.reader(widget.file);
      if (!mounted) return;
      _doc = VendorStatement.fromJson(json, filename: widget.file.name,
          fingerprint: _fingerprint);
      _refresh();
    } on FormatException catch (e) {
      if (mounted) _error = e.message;
    } catch (_) {
      if (mounted) _error = '這次沒讀完，請檢查網路或換一份清楚的帳單。';
    } finally {
      if (mounted) setState(() {
        _busy = false;
        if (_error != null) _doc = null;
      });
    }
  }

  void _refresh() {
    int? manualTotal;
    _totalError = null;
    if (_total.text.trim().isNotEmpty) {
      try {
        manualTotal = statementEditCents(halfWidthNumber(_total.text), credit: _negative, total: true);
      } on FormatException catch (e) {
        _totalError = e.message;
      }
    }
    _view = _doc!.preview(
      current: widget.current, storeName: widget.storeName, period: widget.month,
      edits: _edits, manualTotal: manualTotal,
    );
    if (_view!.pending.isEmpty) _pendingOnly = false;
  }

  Future<void> _edit(StatementItem item) async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final edited = await Navigator.of(context).push<StatementItem>(MaterialPageRoute(
      builder: (_) => _EditLine(widget.month, _doc!.items[item.row - 2], item, _view!.pending[item.row]),
    ));
    if (!mounted || edited == null) return;
    setState(() {
      _edits[item.row] = edited;
      _refresh();
    });
  }

  Future<void> _confirm() async {
    final view = _view!;
    if (_confirming || !view.ready) return;
    _confirming = true;
    final paper = view.paperOnly;
    final offerQuick = paper && widget.current.quickSupported && validQuickCents(view.total);
    var useQuick = false;
    final replace = widget.current.statement != null;
    var answered = false;
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) {
        void answer(bool result) {
          if (answered) return;
          answered = true;
          Navigator.pop(dialog, result);
        }
        return AlertDialog(
          scrollable: true,
          title: Text(offerQuick ? '這份帳單只有總額' : paper ? '只記下廠商總額？' : replace ? '採用新版帳單？' : '確認帳單明細？'),
          content: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_target),
            Text(widget.current.vendor, style: _heading),
            _space,
            Text('${_doc!.pages} 頁・${paper ? '只有總額' : '${view.items.length} 筆'}・${_cash(view.total!)}'),
            _space,
            Text(offerQuick
                ? '請先核對原件和月份。要按這個金額付款，可帶到應付總額再確認。要逐張核對，請存成紙本總表。'
                : paper
                ? '請確認店家、廠商、月份和原件總額。儲存後還要逐張核對紙本。'
                : '請確認店家、廠商、月份及金額與原件相符，全部頁面都已讀到，沒有漏單或重複。'),
            if (replace) _note('新版會取代目前帳單，變動的明細需要重新核對。', color: AppColors.warn),
            _note('只更新對帳資料，不會入帳、匯款或完成對帳。'),
          ]),
          actions: [
            TextButton(key: const Key('statement-cancel'), onPressed: () => answer(false), child: const Text('再檢查')),
            FilledButton(
              key: const Key('statement-import'), onPressed: () => answer(true),
              child: Text(offerQuick ? '存成紙本總表' : paper ? '確認，只存總額' : '已核對，儲存帳單'),
            ),
            if (offerQuick)
              FilledButton(
                key: const Key('statement-quick'),
                onPressed: () {
                  if (answered) return;
                  useQuick = true;
                  answer(true);
                },
                child: const Text('帶到應付總額'),
              ),
          ],
        );
      },
    );
    if (!mounted) return;
    if (yes == true && identical(_view, view) && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(<String, dynamic>{
        ...view.submit(confirmed: true),
        if (useQuick) 'use_quick': true,
      });
    } else {
      _confirming = false;
    }
  }

  Widget _beforeRead() => SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Icon(Icons.description_outlined),
    _space,
    Text(widget.file.name, style: _heading),
    _note('${(widget.file.bytes.length / 1048576).toStringAsFixed(2)} MB・最多 8 頁、150 筆明細'),
    _space,
    if (_busy) ...[
      const LinearProgressIndicator(),
      _space,
      _note('正在辨識這份帳單。離開會捨棄結果，已送出的檔案無法收回。'),
    ] else ...[
      const Text('同意後，這份檔案會傳到掌櫃雲端，使用店家或平台設定的 AI 服務（OpenAI、Gemini 或 Claude），會依拍單規則計入用量。文字 PDF 送文字，掃描、含圖 PDF 或照片可能送整份檔案。'),
      _space,
      _note('請先確認有權提供檔案。辨識後可以逐筆更正，最後確認才會儲存對帳資料。不同意可返回改用紙本。'),
      if (_error != null) ...[_space, _note(_error!, color: AppColors.warn)],
    ],
  ]));

  Widget _summaryCard(VendorStatement doc, StatementPreview view) {
    final mode = switch (doc.mode) {
      'image' => '照片',
      'text' => '文字 PDF',
      _ => '掃描 PDF',
    };
    final comparison = view.comparison;
    final old = widget.current.statement;
    final next = view.trial?.statement;
    final difference = old != null && next != null ? vendorCheckDiff(old.lines, next.lines) : null;
    final gap = comparison?.gapCents;
    final period = doc.month;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(doc.filename, style: _heading),
        if (_reused) _note('與現有帳單相同，沿用已存明細，沒有重新上傳。', color: AppColors.good),
        _note('$mode・共 ${doc.pages} 頁'),
        if (doc.pageKinds.first == 'cover') _note('第 1 頁只讀到封面，請確認沒有明細。'),
        if (doc.pageKinds.last == 'summary') _note('第 ${doc.pages} 頁只有總計，請核對原件。'),
        _space,
        Text('帳單店名　${doc.store ?? '請核對原件'}'),
        Text('帳單廠商　${doc.vendor ?? '請核對原件'}'),
        Text('帳單月份　${period == null ? '請核對原件' : '${period.year} 年 ${period.month} 月'}'),
        const Divider(height: 24),
        if (doc.total == null && !view.paperOnly) ...[
          NumberField(
            key: const Key('statement-total'), controller: _total, decimals: true, keepInvalid: true,
            decoration: InputDecoration(labelText: '原件上的本期總額（元）', errorText: _totalError),
            onChanged: (_) => setState(_refresh),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero, title: const Text('總額為負數'), value: _negative,
            onChanged: (value) => setState(() {
              _negative = value;
              _refresh();
            }),
          ),
        ] else
          Text('廠商總額　${doc.total == null ? '未提供' : _cash(doc.total!)}', style: _heading),
        if (doc.count != null) _note('廠商列出 ${doc.count} 筆'),
        if (view.paperOnly)
          _note(widget.current.quickSupported && validQuickCents(view.total)
              ? '沒有逐筆明細，可帶入應付總額或改用紙本核對。'
              : '沒有逐筆明細，還要翻完紙本才能完成對帳。', color: AppColors.warn)
        else
          Text('明細 ${view.items.length} 筆・${view.sum == null ? '金額未齊' : _cash(view.sum!)}', style: _heading),
        for (final message in view.blockers) ...[_space, _note(message, color: AppColors.warn)],
        if (view.blockers.isNotEmpty) _note('可返回換檔案，或改用紙本核對。'),
        if (view.unchanged)
          _note('這份帳單已比對，保留原有進度。', color: AppColors.good)
        else if (comparison != null) ...[
          const Divider(height: 24),
          Text('掌櫃進貨　${_cash(comparison.bookCents)}'),
          if (gap != null && gap != 0)
            _note('${gap > 0 ? '廠商' : '掌櫃'}金額較高 ${_cash(gap.abs())}', color: AppColors.warn),
          if (!view.paperOnly) Text('比對預覽・相符 ${comparison.matched.length} 筆，待確認 ${comparison.issues.length} 筆'),
          if (difference != null) ...[
            _space,
            _note('新版新增 ${difference.added} 筆・變動 ${difference.changed} 筆・少了 ${difference.removed} 筆',
                color: AppColors.warn),
            _note('保留人工配對 ${view.trial!.links.length} 筆、待回覆 ${view.trial!.waits.length} 筆。'),
          ],
        ],
      ])),
      if (!view.paperOnly) ...[
        _space,
        const Text('逐筆檢查', style: _heading),
        _note('點開可更正日期、單號和金額。'),
        if (view.pending.isNotEmpty)
          Align(alignment: Alignment.centerLeft, child: FilterChip(
            label: Text('只看待確認 ${view.pending.length} 筆'), selected: _pendingOnly,
            onSelected: (value) => setState(() => _pendingOnly = value),
          )),
      ],
    ]);
  }


  Widget _line(StatementItem item, String? problem) => InkWell(
    key: Key('statement-line-${item.row}'),
    onTap: () => _edit(item),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _note(item.source),
          Text(_summary(item), style: _heading),
          if (problem != null) _note(problem, color: AppColors.warn)
          else if (item.reviewed) _note('已核對原單', color: AppColors.good),
        ])),
        const SizedBox(width: 8),
        Icon(Icons.edit_outlined, color: AppColors.muted, size: 20),
      ]),
    ),
  );

  Widget _button(StatementPreview? view) {
    if (view == null) return FilledButton(
      key: Key(_error == null ? 'statement-consent' : 'statement-retry'), onPressed: _read,
      child: Text(_error == null ? '同意傳送這份帳單並辨識' : '同意重新傳送並辨識'),
    );
    if (view.unchanged) return FilledButton(
      onPressed: () => Navigator.pop(context), child: const Text('回到對帳'),
    );
    return FilledButton(
      key: const Key('statement-review'),
      onPressed: view.ready ? _confirm : null,
      child: Text(view.pending.isNotEmpty ? '還有 ${view.pending.length} 筆要確認'
          : !view.ready ? '請先確認帳單' : view.paperOnly ? '核對總額' : '核對整份帳單'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final rows = view == null ? const <StatementItem>[] :
        _pendingOnly ? view.items.where((e) => view.pending.containsKey(e.row)).toList() : view.items;
    return UnsavedGuard(
      dirty: () => !_confirming && (_edits.isNotEmpty || _total.text.isNotEmpty),
      child: Scaffold(
        appBar: AppBar(title: Text(view == null ? '辨識帳單' : '確認辨識結果')),
        body: SafeArea(child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          itemCount: rows.length + 1,
          itemBuilder: (context, index) {
            if (index > 0) {
              final item = rows[index - 1];
              return _line(item, view!.pending[item.row]);
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _note(_target),
              Text(widget.current.vendor, style: Theme.of(context).textTheme.headlineSmall),
              _space,
              if (view == null) _beforeRead() else _summaryCard(_doc!, view),
            ]);
          },
        )),
        bottomNavigationBar: _busy ? null : SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12), top: false,
          child: _button(view),
        ),
      ),
    );
  }
}
