import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../app_state.dart';
import '../data/booking_import.dart' show ImportIssue, decodeCsvBytes, parseCsv;
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/store_features.dart';
import '../services/file_pick.dart';
import '../services/pl_export.dart' as pl;
import '../services/reservation_xlsx.dart'
    show readXlsxCells, reservationXlsxMime;
import '../services/revenue_xlsx.dart';
import 'revenue_column_map_screen.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../data/biz_cutoff.dart';

/// 營收搬家（ops 0168，公版階段 6；老闆、店長）：
/// 沒有日報表 Excel、沒有 iCHEF 的店，把過去的每日營收一次匯進來（先預覽、整批檢查、可以整批復原），
/// 以及匯出每日營收＋月份彙總。只在公版（自助註冊那一份）有入口。
class RevenueImportScreen extends StatefulWidget {
  const RevenueImportScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<RevenueImportScreen> createState() => _RevenueImportScreenState();
}

class _RevenueImportScreenState extends State<RevenueImportScreen> {
  static const _previewMax = 31, _issueMax = 100;
  String? _fileName;
  List<RevenueImportRow> _rows = const [];
  String _requestId = const Uuid().v4();
  RevenueImportResult? _preview;
  bool _replace = false; // ops 0193：同一天已經有 App 手記的營收，用檔案取代
  List<ImportIssue> _localSkipped = const [];
  String? _fileProblem;
  /// 讀到的檔案內容（看不懂時「自己對應欄位」用）
  List<List<String>>? _cells;
  /// 這次讀的是 iCHEF 關帳報表（預覽上方提醒要補來客數）
  bool _ichef = false;
  RevenueImportResult? _done;
  bool _busy = false, _exporting = false, _changed = false;
  String? _error;
  List<RevenueImportBatch>? _batches;
  String? _undoing;
  /// 用自己分類的店（ops 0185）：範本、讀檔、匯出照自己的收款方式、營收分類
  RevenueLineSet _lines = RevenueLineSet.empty;
  Future<void>? _linesLoad; // 讀好分類才產生範本、讀檔、匯出
  bool _linesOk = false;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  bool get _multi =>
      StoreFeatures.of(widget.membership.storeName).multiLineRevenue;
  static final _money = NumberFormat('#,##0');
  static final _ymd = DateFormat('yyyy/M/d');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_batches == null) {
      _loadBatches();
      _linesLoad = _loadLines()..catchError((Object _) {}); // 失敗的話用的時候再讀一次（_linesReady）
    }
  }

  Future<void> _loadLines() async {
    final l = await _repo.revenueLines(_store);
    if (!mounted) return;
    setState(() {
      _lines = l;
      _linesOk = true;
    });
  }

  /// 分類讀好了才產生範本、讀檔、匯出。一開始沒讀到（例如剛好斷線）就再讀一次，還是不行就說出來、不做
  /// （Codex P2：不然會默默用舊的固定欄位，自己的收款方式、營收分類整個不見）
  Future<bool> _linesReady() async {
    try {
      await _linesLoad;
    } catch (_) {}
    if (_linesOk) return true;
    try {
      _linesLoad = _loadLines();
      await _linesLoad;
      return _linesOk;
    } catch (e) {
      if (mounted) showMessage(context, '讀不到這家店的收款方式和營收分類，請稍後再試：${friendlyError(e)}', error: true);
      return false;
    }
  }

  Future<void> _loadBatches() async {
    try {
      final b = await _repo.revenueImports(_store);
      if (mounted) setState(() => _batches = b);
    } catch (e) {
      if (mounted) setState(() => _batches = const []);
    }
  }

  Future<void> _template() async {
    if (!await _linesReady()) return;
    try {
      const name = '營收匯入範本.xlsx';
      final r = await pl.saveFile(
          buildRevenueTemplate(multi: _multi, lines: _lines), name, reservationXlsxMime);
      if (mounted && r == 'downloaded') showMessage(context, '已下載 $name');
    } catch (e) {
      if (mounted) {
        showMessage(context, '下載失敗：${friendlyError(e)}', error: true);
      }
    }
  }

  Future<void> _pick() async {
    setState(() => _error = null);
    PickedFile? f;
    try {
      f = await pickFile(
          '.xlsx,.csv,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet,text/csv');
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
      return;
    }
    if (f == null || !mounted) return;
    if (!await _linesReady() || !mounted) return;
    final name = f.name;
    setState(() {
      _busy = true;
      _fileName = name;
      _preview = null;
      _done = null;
      _fileProblem = null;
      _cells = null;
      _ichef = false;
      _replace = false;
      _rows = const [];
      _requestId = const Uuid().v4(); // 新的檔案＝新的一批
    });
    try {
      final lower = name.toLowerCase();
      final List<List<String>> cells;
      if (lower.endsWith('.csv') || lower.endsWith('.txt')) {
        cells = parseCsv(decodeCsvBytes(f.bytes));
      } else if (lower.endsWith('.xlsx')) {
        bool accept(List<List<String>> c) => isIchefCloseReport(c) || readRevenueTable(c, lines: _lines).problem == null;
        var x = readXlsxCells(f.bytes, accept: accept);
        // iCHEF 關帳報表：時間要讀到秒（半夜 00:00:00、05:59:59 才分得出是哪個營業日）
        if (isIchefCloseReport(x.cells)) x = readXlsxCells(f.bytes, accept: accept, fullTime: true);
        if (x.problem != null) {
          setState(() => _fileProblem = x.problem);
          return;
        }
        cells = x.cells;
      } else {
        throw const FormatException(
            '只看得懂 Excel（.xlsx）或 CSV 檔；舊的 .xls 請先另存成 .xlsx');
      }
      setState(() => _cells = cells);
      if (isIchefCloseReport(cells)) {
        // iCHEF 的小結／關帳報表：營業淨額要記在哪一類由使用者選（報表沒有分酒水、餐食）
        final sale = await _askIchefSale();
        if (sale == null || !mounted) return;
        _ichef = true;
        await _previewTable(readIchefCloseReport(cells, lines: _lines, saleKey: sale));
        return;
      }
      await _previewTable(readRevenueTable(cells, lines: _lines));
    } on FormatException catch (e) {
      if (mounted) setState(() => _fileProblem = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 讀好的表交給資料庫預覽（看不懂就說原因）
  Future<void> _previewTable(RevenueImportTable t) async {
    if (t.problem != null) {
      setState(() => _fileProblem = t.problem);
      return;
    }
    if (t.rows.length > revenueImportMax) {
      setState(() => _fileProblem = '這個檔案有 ${t.rows.length} 天，一次最多 $revenueImportMax 天，請分成幾個檔案');
      return;
    }
    final p = t.rows.isEmpty ? const RevenueImportResult() : await _repo.previewRevenueImport(_store, t.rows, replace: _replace);
    if (!mounted) return;
    setState(() {
      _fileProblem = null;
      _rows = t.rows;
      _localSkipped = t.skipped;
      _preview = p.withLocal(t.skipped);
    });
  }

  /// iCHEF 的營業淨額要記在哪一類：固定欄位的店選酒水／餐食…，用自己分類的店選自己的營收分類
  Future<String?> _askIchefSale() async {
    final opts = <(String, String)>[
      for (final t in revenueImportTargets(multi: _multi, lines: _lines))
        if (t.$1.startsWith('sale:') || const ['drinks_revenue', 'food_revenue', 'coffee_revenue', 'ramen_revenue', 'project_amount'].contains(t.$1))
          t,
    ];
    if (opts.isEmpty) return null;
    var pick = opts.first.$1;
    return showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('這是 iCHEF 的關帳報表'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('每天的現金、刷卡會照報表帶進來（${bizCutoffText()}前關帳算前一天）。報表沒有分類，也沒有來客數：'
                  '營業淨額先整筆記在下面選的那一類，來客數匯入後到營收頁補。',
                  style: TextStyle(fontSize: AppType.small, height: 1.5)),
              const SizedBox(height: 12),
              Text('營業淨額記在', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              RadioGroup<String>(
                groupValue: pick,
                onChanged: (v) => set(() => pick = v ?? pick),
                child: Column(children: [
                  for (final o in opts)
                    RadioListTile<String>(contentPadding: EdgeInsets.zero, dense: true, value: o.$1, title: Text(o.$2)),
                ]),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, pick), child: const Text('讀這個檔案')),
          ],
        ),
      ),
    );
  }

  /// 看不懂的檔案：自己選每一欄是什麼（#32）
  Future<void> _mapColumns() async {
    final cells = _cells;
    if (cells == null || cells.isEmpty) return;
    final m = await Navigator.of(context).push<RevenueColumnMap>(MaterialPageRoute(
        builder: (_) => RevenueColumnMapScreen(cells: cells, targets: revenueImportTargets(multi: _multi, lines: _lines))));
    if (m == null || !mounted) return;
    setState(() {
      _busy = true;
      _ichef = false;
      _requestId = const Uuid().v4();
    });
    try {
      await _previewTable(readRevenueTable(cells, lines: _lines, mapping: m));
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 有問題的列先不匯入，其他照樣匯（#32：只匯入沒問題的列）
  Future<void> _dropErrors() async {
    final p = _preview;
    if (p == null || p.errors.isEmpty) return;
    if (p.errors.any((e) => e.line == 0)) return; // 整個檔案的問題（例如超過 2 年）不能只拿掉幾列
    final bad = {for (final e in p.errors) e.line};
    final keep = [for (final r in _rows) if (!bad.contains(r.line)) r];
    setState(() {
      _busy = true;
      _requestId = const Uuid().v4(); // 送出的列不一樣了＝新的一批
    });
    try {
      await _previewTable(RevenueImportTable(keep, null, [
        ..._localSkipped,
        for (final e in p.errors) ImportIssue(e.line, '先不匯入：${e.text}'),
      ]));
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final p = _preview;
    if (p == null || p.errors.isNotEmpty || p.ready == 0) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await _repo.importRevenue(_store, _rows, _fileName, _requestId, replace: _replace);
      if (r.errors.isEmpty) markOverviewDataChanged();
      if (!mounted) return;
      if (r.errors.isNotEmpty) {
        // 預覽之後日期剛好過了午夜、或有人改了功能開關：照新的結果再給老闆看一次
        setState(() => _preview = r.withLocal(_localSkipped));
        return;
      }
      setState(() {
        _done = r.withLocal(_localSkipped);
        _preview = null;
        _rows = const [];
        _changed = true;
      });
      showMessage(
          context,
          r.repeat
              ? '這個檔案剛剛已經匯入過了'
              : r.replaced > 0
                  ? '已匯入 ${r.inserted} 天的營收（其中 ${r.replaced} 天取代原本手記的）'
                  : '已匯入 ${r.inserted} 天的營收');
      _loadBatches();
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _undo(RevenueImportBatch b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('整批復原？'),
        content: Text(
            '這一批匯入的 ${b.inserted} 天會刪掉；匯入時取代掉的手記會放回去。\n匯入之後有人改過的那幾天、已經月結鎖帳的月份會留著；已經被日報表換掉的不受影響。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: AppColors.bad, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('整批復原'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _undoing = b.id);
    try {
      final (deleted, kept, restored) = await _repo.undoRevenueImport(b.id);
      markOverviewDataChanged();
      if (!mounted) return;
      _changed = true;
      final back = restored > 0 ? '，原本手記的 $restored 天放回去了' : '';
      showMessage(context,
          kept > 0 ? '已刪掉 $deleted 天，$kept 天改過或鎖帳所以留著$back' : '已復原，刪掉 $deleted 天$back');
      await _loadBatches();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _undoing = null);
    }
  }

  Future<void> _export() async {
    setState(() => _exporting = true);
    try {
      if (!await _linesReady()) return;
      final rows = await _repo.allRevenueEntries(_store);
      if (rows.isEmpty) {
        if (mounted) showMessage(context, '還沒有任何營收可以匯出');
        return;
      }
      final name = revenueXlsxName(widget.membership.storeName);
      final r = await pl.saveFile(
          buildRevenueXlsx(rows, multi: _multi, lines: _lines), name, reservationXlsxMime);
      if (mounted && r == 'downloaded') {
        showMessage(context, '已下載 $name（${rows.length} 天）');
      }
    } catch (e) {
      if (mounted) {
        showMessage(context, '匯出失敗：${friendlyError(e)}', error: true);
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('匯入、匯出營收')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              _importCard(),
              const SizedBox(height: 24),
              _label('匯入紀錄'),
              const SizedBox(height: 8),
              _batchList(),
              const SizedBox(height: 24),
              _label('匯出'),
              const SizedBox(height: 8),
              _exportCard(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(String t) => Text(t,
      style: TextStyle(
          color: AppColors.muted,
          fontSize: AppType.small,
          fontWeight: AppFont.label));

  Widget _importCard() => SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('把過去的營收搬過來',
              style: TextStyle(
                  fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 6),
          Text('舊系統或自己記的每日營收一次帶進來，成本率、損益、比較去年才有東西看。已經有營收的日子不會被蓋掉。',
              style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                  height: 1.5)),
          const SizedBox(height: 14),
          _step('1', _lines.inUse
              ? '下載範本填好，或用舊系統匯出的 Excel／CSV（第一列要有日期，加上這家店的收款方式和營收分類：'
                  '${[for (final l in [..._lines.shown('pay'), ..._lines.shown('sale')]) l.name].join('、')}）'
              : '下載範本填好，或用舊系統匯出的 Excel／CSV（第一列要有日期，加上現金、刷卡、酒水、餐食這些欄）'),
          _step('2', '選檔案，先看預覽，這時候還不會寫進去。看得懂 iCHEF「小結／關帳」下載的報表；欄名不一樣的可以自己對應'),
          _step('3', '沒問題就確認匯入；匯錯了可以整批復原（一次最多 $revenueImportMax 天、2 年）'),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _template,
                icon: const Icon(Icons.download_outlined, size: 20),
                label: const Text('下載範本'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: _busy ? null : _pick,
                icon: const Icon(Icons.upload_file_outlined, size: 20),
                label: Text(_fileName == null ? '選擇檔案' : '換一個檔案'),
              ),
            ),
          ]),
          if (_busy) ...[
            const SizedBox(height: 16),
            Row(children: [
              SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: AppColors.primary)),
              const SizedBox(width: 10),
              Text(_preview == null ? '正在檢查每一天…' : '正在匯入…',
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ],
          if (_fileProblem != null) ...[
            const SizedBox(height: 16),
            _notice(Icons.error_outline, AppColors.bad,
                '${_fileName ?? ''} 看不懂', _fileProblem!),
            if (_cells != null && _cells!.isNotEmpty && !_ichef) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _busy ? null : _mapColumns,
                icon: const Icon(Icons.table_chart_outlined, size: 20),
                label: const Text('自己對應欄位'),
              ),
            ],
          ],
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(_error!,
                style:
                    TextStyle(color: AppColors.bad, fontSize: AppType.small)),
          ],
          if (_done != null && !_busy) ...[
            const SizedBox(height: 16),
            _notice(
                Icons.check_circle_outline,
                AppColors.good,
                '已匯入 ${_done!.inserted} 天',
                [
                  if (_done!.dateFrom != null)
                    '${_ymd.format(_done!.dateFrom!)}～${_ymd.format(_done!.dateTo!)}。',
                  if (_done!.skipped.isNotEmpty)
                    '另外略過 ${_done!.skipped.length} 列（已經有了、公休或合計列）。',
                  '在營收頁切到那個月就看得到。',
                ].join('')),
          ],
          if (_preview != null && !_busy) ..._previewBlock(_preview!),
        ]),
      );

  Widget _step(String n, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 20,
            height: 20,
            margin: const EdgeInsets.only(top: 1),
            alignment: Alignment.center,
            decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.line)),
            child: Text(n,
                style: TextStyle(
                    fontSize: AppType.caption,
                    color: AppColors.muted,
                    fontFeatures: tabular)),
          ),
          const SizedBox(width: 10),
          Expanded(
              child: Text(text,
                  style:
                      const TextStyle(fontSize: AppType.small, height: 1.45))),
        ]),
      );

  Widget _notice(IconData icon, Color color, String title, String body) =>
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: TextStyle(fontWeight: AppFont.heading, color: color)),
              const SizedBox(height: 2),
              Text(body,
                  style:
                      const TextStyle(fontSize: AppType.small, height: 1.45)),
            ]),
          ),
        ]),
      );

  List<Widget> _previewBlock(RevenueImportResult p) {
    final bad = {for (final e in p.errors) e.line};
    final skip = {for (final e in p.skipped) e.line};
    final ok = [
      for (final r in _rows)
        if (!bad.contains(r.line) && !skip.contains(r.line)) r
    ];
    final hasErrors = p.errors.isNotEmpty;
    final total = ok.fold<double>(0, (a, r) => a + r.received);
    return [
      const SizedBox(height: 18),
      Divider(height: 1, color: AppColors.line),
      const SizedBox(height: 14),
      Text(_fileName ?? '',
          style: TextStyle(color: AppColors.muted, fontSize: AppType.caption),
          maxLines: 1,
          overflow: TextOverflow.ellipsis),
      const SizedBox(height: 8),
      Row(children: [
        _count('可以匯入', p.ready, AppColors.good),
        _count('略過', p.skipped.length, AppColors.muted),
        _count('有問題', p.errors.length,
            p.errors.isEmpty ? AppColors.muted : AppColors.bad),
      ]),
      if (!hasErrors && p.ready > 0 && p.dateFrom != null) ...[
        const SizedBox(height: 10),
        Text(
            '${_ymd.format(p.dateFrom!)}～${_ymd.format(p.dateTo!)}・收款合計 \$${_money.format(total)}',
            style: const TextStyle(
                fontSize: AppType.small, fontFeatures: tabular)),
      ],
      if (_ichef && p.ready > 0) ...[
        const SizedBox(height: 10),
        Text('iCHEF 的報表沒有來客數：匯入後到營收頁補，客單價才算得出來。',
            style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
      ],
      if (hasErrors) ...[
        const SizedBox(height: 14),
        Text('有問題的列：改好檔案後再選一次，或先匯入沒問題的（整個檔案都還沒匯入）',
            style: TextStyle(
                color: AppColors.bad,
                fontSize: AppType.small,
                fontWeight: AppFont.label)),
        const SizedBox(height: 6),
        ..._issues(p.errors, AppColors.bad),
      ],
      if (!hasErrors && p.warnings.isNotEmpty) ...[
        const SizedBox(height: 10),
        _expand('要留意的 ${p.warnings.length} 天（照樣會匯入）',
            _issues(p.warnings, AppColors.warn)),
      ],
      if (!hasErrors && (p.existing > 0 || _replace)) ...[
        const SizedBox(height: 14),
        _replaceChoice(p),
      ],
      if (p.skipped.isNotEmpty) ...[
        const SizedBox(height: 4),
        _expand('略過的 ${p.skipped.length} 列（已經有了、公休或合計列）',
            _issues(p.skipped, AppColors.muted)),
      ],
      if (!hasErrors && ok.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(
            ok.length > _previewMax
                ? '前 $_previewMax 天（共 ${ok.length} 天）'
                : '會匯入的營收',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        const SizedBox(height: 6),
        for (final r in ok.take(_previewMax)) _okRow(r),
      ],
      if (hasErrors && !p.errors.any((e) => e.line == 0) && _rows.length > p.errors.length) ...[
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: _busy ? null : _dropErrors,
          child: Text('有問題的 ${p.errors.length} 列先不匯入，看其他的'),
        ),
      ],
      const SizedBox(height: 16),
      SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: hasErrors || p.ready == 0 || _busy ? null : _import,
          child: Text(hasErrors
              ? '有 ${p.errors.length} 列要先改好'
              : p.ready == 0
                  ? '沒有要匯入的（全部都已經有了）'
                  : p.replace > 0
                      ? '確認匯入 ${p.ready} 天（取代 ${p.replace} 天）'
                      : '確認匯入 ${p.ready} 天'),
        ),
      ),
    ];
  }

  /// 同一天已經有營收：略過（照舊）或用檔案取代 App 手記的（ops 0193，三份報告 #32）
  Widget _replaceChoice(RevenueImportResult p) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(_replace ? '同一天已經有營收的日子' : '有 ${p.existing} 天已經有營收',
          style: const TextStyle(fontSize: AppType.small, fontWeight: AppFont.label)),
      const SizedBox(height: 8),
      SegmentedButton<bool>(
        segments: const [
          ButtonSegment(value: false, label: Text('略過，不蓋掉')),
          ButtonSegment(value: true, label: Text('用檔案取代')),
        ],
        selected: {_replace},
        showSelectedIcon: false,
        onSelectionChanged: _busy ? null : (v) => _setReplace(v.first),
      ),
      const SizedBox(height: 6),
      Text(
          _replace
              ? (p.replace > 0
                  ? '會取代 ${p.replace} 天 App 裡手記的營收。整批復原時會把原本的放回去。日報表、iCHEF 自動帶入、之前匯入的日子不會蓋。'
                  : '這些日子都不是 App 手記的（日報表、iCHEF 或之前匯入的），不會蓋。')
              : '選「用檔案取代」：App 裡手記的那幾天換成檔案的數字，整批復原時會放回去。',
          style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.5)),
    ]);
  }

  Future<void> _setReplace(bool v) async {
    if (v == _replace) return;
    setState(() {
      _replace = v;
      _busy = true;
      _requestId = const Uuid().v4(); // 選法不一樣＝新的一批
    });
    try {
      await _previewTable(RevenueImportTable(_rows, null, _localSkipped));
    } catch (e) {
      // 新的預覽沒拿到：選法改回去，畫面上的預覽才跟送出去的一致（Codex P2）
      if (mounted) {
        setState(() {
          _replace = !v;
          _error = friendlyError(e);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _expand(String title, List<Widget> children) => Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          title: Text(title,
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          children: children,
        ),
      );

  Widget _count(String label, int n, Color color) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$n',
              style: TextStyle(
                  fontSize: AppType.display,
                  fontWeight: AppFont.figure,
                  color: color,
                  fontFeatures: tabular)),
          Text(label,
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
        ]),
      );

  List<Widget> _issues(List<ImportIssue> list, Color color) => [
        for (final e in list.take(_issueMax))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 72,
                child: Text(e.line == 0 ? '整個檔案' : '第 ${e.line} 列',
                    style: TextStyle(
                        color: color,
                        fontSize: AppType.small,
                        fontFeatures: tabular)),
              ),
              Expanded(
                  child: Text(e.text,
                      style: const TextStyle(
                          fontSize: AppType.small, height: 1.4))),
            ]),
          ),
        if (list.length > _issueMax)
          Text('還有 ${list.length - _issueMax} 列',
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
      ];

  Widget _okRow(RevenueImportRow r) {
    final d = DateTime.tryParse(r.date);
    final day =
        d == null ? r.date : DateFormat('y/M/d（EEEEE）', 'zh_TW').format(d);
    final g = r.v('guests');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        Expanded(
            child: Text(day,
                style: const TextStyle(
                    fontSize: AppType.small, fontFeatures: tabular))),
        SizedBox(
            width: 56,
            child: Text(g.isEmpty ? '' : '$g 位',
                textAlign: TextAlign.right,
                style: TextStyle(
                    fontSize: AppType.small, color: AppColors.muted))),
        SizedBox(
            width: 96,
            child: Text('\$${_money.format(r.received)}',
                textAlign: TextAlign.right,
                style: const TextStyle(
                    fontSize: AppType.small, fontFeatures: tabular))),
      ]),
    );
  }

  Widget _batchList() {
    final b = _batches;
    if (b == null) {
      return const Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()));
    }
    if (b.isEmpty) {
      return SectionCard(
          child: Text('還沒有匯入過',
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.small)));
    }
    final at = DateFormat('M/d HH:mm');
    return SectionCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(children: [
        for (final x in b) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          '${at.format(x.createdAt.toLocal())}・${x.fileName ?? '未命名檔案'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: AppType.body)),
                      const SizedBox(height: 2),
                      Text(
                          '${_ymd.format(x.dateFrom)}～${_ymd.format(x.dateTo)}',
                          style: TextStyle(
                              color: AppColors.muted,
                              fontSize: AppType.caption,
                              fontFeatures: tabular)),
                      const SizedBox(height: 2),
                      Text(
                        x.undoneAt != null
                            ? '已復原・刪掉 ${x.undoneCount ?? 0} 天${(x.undoneKept ?? 0) > 0 ? '・留下 ${x.undoneKept} 天' : ''}'
                            : '匯入 ${x.inserted} 天${x.skipped > 0 ? '・略過 ${x.skipped} 列' : ''}',
                        style: TextStyle(
                            color: x.undoneAt != null
                                ? AppColors.muted
                                : AppColors.good,
                            fontSize: AppType.small),
                      ),
                    ]),
              ),
              if (x.undoneAt == null)
                _undoing == x.id
                    ? const SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                            child: SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))))
                    : TextButton(
                        onPressed: _undoing == null ? () => _undo(x) : null,
                        child: const Text('整批復原')),
            ]),
          ),
          if (x != b.last) Divider(height: 1, color: AppColors.line),
        ],
      ]),
    );
  }

  Widget _exportCard() => SectionCard(
        child: Row(children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('匯出每日營收',
                  style: TextStyle(
                      fontSize: AppType.title, fontWeight: AppFont.heading)),
              const SizedBox(height: 4),
              Text('Excel 檔：每一天一列，另一頁是每個月的加總。',
                  style: TextStyle(
                      color: AppColors.muted,
                      fontSize: AppType.small,
                      height: 1.45)),
            ]),
          ),
          const SizedBox(width: 12),
          OutlinedButton(
            onPressed: _exporting ? null : _export,
            child: _exporting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('匯出'),
          ),
        ]),
      );
}
