import 'package:flutter/material.dart';

import '../data/vendor_check.dart';
import '../data/vendor_check_import.dart';
import '../services/file_pick.dart';
import '../services/vendor_statement_reader.dart';
import '../theme.dart';
import '../widgets/common.dart';

import 'vendor_statement_review.dart';

const _sheetAccept = '.xlsx,.csv,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet,text/csv';

const _accept = '$_sheetAccept,.pdf,.jpg,.jpeg,.png,.webp,application/pdf,image/jpeg,image/png,image/webp';

/// 試算表在本機解析。PDF 及圖片先進入上傳同意畫面。
Future<Map<String, dynamic>?> showVendorCheckImport(
  BuildContext context, {
  required String storeName,
  required String vendor,
  required DateTime month,
  required List<VendorCheckLine> previous,
  required VendorCheck current,
  required StatementReader reader,
}) async {
  final PickedFile? file;
  try {
    file = await pickFile(_accept, maxMb: 4);
  } catch (_) {
    if (context.mounted) showMessage(context, '讀取失敗，請選擇 4 MB 以內的帳單。', error: true);
    return null;
  }
  final selected = file;
  if (selected == null || !context.mounted) return null;
  if (RegExp(r'\.(pdf|jpe?g|png|webp)$', caseSensitive: false).hasMatch(selected.name)) {
    return showVendorStatementReview(context, file: selected, storeName: storeName,
        current: current, month: month, reader: reader);
  }
  return Navigator.of(context).push<Map<String, dynamic>>(
    MaterialPageRoute(builder: (_) => _ImportPage(
      storeName: storeName,
      vendor: vendor,
      month: month,
      previous: previous,
      current: current,
      file: selected,
    )),
  );
}

class _ImportPage extends StatefulWidget {
  const _ImportPage({
    required this.storeName,
    required this.vendor,
    required this.month,
    required this.previous,
    required this.current,
    required this.file,
  });

  final String storeName, vendor;
  final DateTime month;
  final List<VendorCheckLine> previous;
  final VendorCheck? current;
  final PickedFile file;

  @override
  State<_ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<_ImportPage> {
  VendorCheckTable? _table;
  int? _date, _number, _amount;
  List<VendorCheckLine> _lines = [];
  VendorCheckResult? _trial;
  int _keptLinks = 0;
  int _keptWaits = 0;
  String? _error;
  String _filename = '';
  bool _busy = true, _closing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _read(widget.file);
    });
  }

  Future<void> _pick() async {
    setState(() => _busy = true);
    try {
      final next = await pickFile(_sheetAccept, maxMb: 4);
      if (next != null && mounted) _read(next);
    } catch (_) {
      if (mounted) showMessage(context, '請選擇 4 MB 以內的檔案。', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _read(PickedFile file) {
    setState(() {
      _filename = file.name;
      _table = null;
      _lines = [];
      _busy = false;
      try {
        final table = readVendorCheckTable(file.name, file.bytes);
        _table = table;
        _date = table.dateColumn;
        _number = table.numberColumn ?? (table.headers.length == 2 ? -1 : null);
        _amount = table.amountColumn;
        _preview();
      } on FormatException catch (e) {
        _error = e.message;
      } catch (_) {
        _error = '無法讀取，請改用 UTF-8 CSV。';
      }
    });
  }

  void _preview() {
    _lines = [];
    _trial = null;
    _keptLinks = 0;
    _keptWaits = 0;
    _error = null;
    if (_date == null || _number == null || _amount == null) {
      _error = '有些欄位看不出來，請指定要核對的欄位。';
      return;
    }
    try {
      final table = _table!;
      final lines = table.lines(widget.month, date: _date!, number: _number!, amount: _amount!);
      final existing = widget.current;
      if (existing != null) {
        // 預覽沿用換版規則。相同明細才能延用人工確認；變動的待回覆項目先提示。
        final preview = applyVendorCheckDemo(existing, 'import', table.payload(lines));
        _keptLinks = preview.links.length;
        _keptWaits = preview.waits.length;
        _trial = evaluateVendorCheck(preview);
      }
      _lines = lines;
    } on FormatException catch (e) {
      _error = e.message;
    }
  }

  Widget _column(String label, int? selected, ValueChanged<int?> update, {bool optional = false}) {
    final table = _table!;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, isDense: true),
        child: DropdownButtonHideUnderline(child: DropdownButton<int>(
          isExpanded: true,
          isDense: true,
          value: selected,
          hint: const Text('選擇欄位'),
          items: [
            if (optional) const DropdownMenuItem(value: -1, child: Text('帳單沒有單號')),
            for (final (i, header) in table.headers.indexed)
              DropdownMenuItem(
                value: i,
                child: Text('${i + 1}・$header　${table.example(i)}',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: _busy ? null : (i) => setState(() {
            update(i);
            _preview();
          }),
        )),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final month = widget.month;
    final replacing = widget.previous.isNotEmpty;
    final diff = vendorCheckDiff(widget.previous, _lines);
    final same = replacing && _lines.isNotEmpty &&
        widget.current?.statement?.fingerprint == _table?.fingerprint &&
        widget.previous.length == _lines.length &&
        _lines.indexed.every((item) {
          final original = widget.previous[item.$1], next = item.$2;
          return original.row == next.row && original.date == next.date &&
              original.number == next.number && original.cents == next.cents;
        });
    final total = _lines.fold<int>(0, (n, line) => n + line.cents);
    final missing = _lines.where((line) => line.normalized.isEmpty).length;
    final note = TextStyle(color: AppColors.muted, height: 1.5);
    return Scaffold(
      appBar: AppBar(title: const Text('確認帳單')),
      body: SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          itemCount: _lines.length + 1,
          itemBuilder: (context, index) {
            if (index > 0) {
              final line = _lines[index - 1];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(line.number.isEmpty ? '無單號' : line.number),
                subtitle: Text('第 ${line.row} 列・${dateText(line.date)}'),
                trailing: Text(ntdExact(line.cents / 100)),
              );
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('${widget.storeName}・${month.year} 年 ${month.month} 月', style: note),
              Text(widget.vendor, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 14),
              SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: Text(_filename, maxLines: 2, overflow: TextOverflow.ellipsis)),
                  TextButton(onPressed: _busy ? null : _pick, child: const Text('換檔案')),
                ]),
                if (_busy) const LinearProgressIndicator(),
                if (_table != null) ...[
                  _column('日期', _date, (i) => _date = i),
                  _column('銷貨單號', _number, (i) => _number = i, optional: true),
                  _column('金額', _amount, (i) => _amount = i),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: AppColors.warn)),
                ],
                if (_table == null && !_busy) ...[
                  const SizedBox(height: 8),
                  Text('請用一張 Excel 工作表或 UTF-8 CSV，第一列放日期、銷貨單號和金額。每張單一列，單號可空白。', style: note),
                ],
              ])),
              if (_lines.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text('${_lines.length} 筆・${ntdExact(total / 100)}',
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 6),
                if (!same && _trial != null) ...[
                  Text('預覽・相符 ${_trial!.matched.length} 筆，待確認 ${_trial!.issues.length} 筆'),
                  if (_trial!.gapCents != 0)
                    Text('${_trial!.gapCents! > 0 ? '廠商' : '掌櫃'}金額較高 ${ntdExact(_trial!.gapCents!.abs() / 100)}',
                        style: TextStyle(color: AppColors.warn)),
                ],
                if (same)
                  Text('明細與目前帳單相同，保留原本進度。', style: TextStyle(color: AppColors.good))
                else if (replacing) ...[
                  Text('新增 ${diff.added} 筆・變動 ${diff.changed} 筆・少了 ${diff.removed} 筆',
                      style: TextStyle(color: AppColors.warn)),
                  Text('新版會保留可確認未變動的人工配對 $_keptLinks 筆、待回覆 $_keptWaits 筆。其他明細重新比對。', style: note),
                ],
                if (missing > 0)
                  Text('$missing 筆沒有單號，需要手動核對。', style: TextStyle(color: AppColors.warn)),
                if (!same)
                  Text('請確認這份帳單屬於本店、本期和上方廠商。只儲存檔名、檔案識別碼與核對明細，不上傳原檔，也不會入帳或匯款。', style: note),
                const Divider(height: 24),
              ],
            ]);
          },
        ),
      ),
      bottomNavigationBar: _lines.isEmpty ? null : SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: FilledButton(
          onPressed: _busy ? null : () {
            if (_closing) return;
            _closing = true;
            Navigator.of(context).pop(same ? null : _table!.payload(_lines));
          },
          child: Text(same ? '回到對帳' : replacing ? '確認採用新版' : '確認廠商與明細，開始比對'),
        ),
      ),
    );
  }
}
