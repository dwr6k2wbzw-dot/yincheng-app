import 'package:yincheng_ops/zg_now.dart';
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
import '../data/pos_report_import.dart';
import '../data/pay_method_map.dart';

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
  bool _replaceImported = false; // ops 0285：之前用檔案匯入過的日子，用這個檔案取代（收費前報告 資料準確性 9）
  List<ImportIssue> _localSkipped = const [];
  String? _fileProblem;

  /// 讀到的檔案內容（看不懂時「自己對應欄位」用）
  List<List<String>>? _cells;

  /// 這次讀的是 iCHEF 關帳報表（預覽上方提醒要補來客數）
  bool _ichef = false;

  /// 報表從哪一家 POS 來（老闆 2026-12-17「先做報表上傳」）：自動辨識或自己選
  PosSource _source = PosSource.auto;

  /// 這次是照 POS 報表讀的（Eats365、肚肚、其他）：讀的是哪一家、營業額記在哪、給人看的說明
  String? _posLabel, _posSale;
  List<String> _posNotes = const [];

  /// 一筆訂單一列的報表（自己對應欄位只看得懂一天一列，不放那顆按鈕）
  bool _perOrder = false;

  /// 哪些欄沒帶進來、要留意什麼（測試報告 2026-12-23 C-12）
  RevenueImportInfo _info = const RevenueImportInfo();

  /// 看不懂的欄選了「這幾欄不用」
  bool _skipUnknown = false;

  /// 報表裡有今天（可能還沒打烊）的訂單：先不匯入，除非選「今天已經打烊，一起匯入」
  String? _heldToday;
  bool _includeToday = false;
  RevenueImportResult? _done;
  bool _busy = false, _exporting = false, _changed = false;
  String? _error;
  List<RevenueImportBatch>? _batches;
  bool _allBatches = false; // 匯入紀錄平常只列最近 20 批
  String? _undoing;

  /// 用自己分類的店（ops 0185）：範本、讀檔、匯出照自己的收款方式、營收分類
  RevenueLineSet _lines = RevenueLineSet.empty;

  /// ops 0282：POS 報表的付款方式記在哪個收款方式（老闆選過的，payMethodKey → 收款方式 id）
  Map<String, String> _payMap = const {};

  /// 這次讀的 POS 報表裡有哪些付款方式、各記在哪（預覽上列出來，可以改）
  List<PayMethodUse> _payUses = const [];

  /// 照現在的對應再讀一次（改了付款方式的對應之後用）
  RevenueImportTable Function()? _reread;
  Future<void>? _linesLoad; // 讀好分類才產生範本、讀檔、匯出
  bool _linesOk = false;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;

  /// POS 報表上傳只開給酒吧、餐廳、咖啡廳（老闆 2026-12-17：早餐店、小吃店不用；看建店時選的店型）
  bool get _posOn => const {'bar', 'restaurant', 'cafe'}
      .contains(StoreFeatures.ofStore(widget.membership.storeId).storeKind);
  bool get _multi =>
      StoreFeatures.ofStore(widget.membership.storeId).multiLineRevenue;
  static final _money = NumberFormat('#,##0');
  static final _ymd = DateFormat('yyyy/M/d');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_batches == null) {
      _loadBatches();
      _linesLoad = _loadLines()
        ..catchError((Object _) {}); // 失敗的話用的時候再讀一次（_linesReady）
    }
  }

  Future<void> _loadLines() async {
    final l = await _repo.revenueLines(_store);
    // 付款方式的對應讀不到（例如剛好斷線）不擋：照名字、類別猜，猜不到的再問一次
    var map = const <String, String>{};
    if (l.inUse) {
      try {
        map = await _repo.revenuePayMap(_store);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _lines = l;
      _payMap = map;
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
      if (mounted)
        showMessage(context, '讀不到這家店的收款方式和營收分類，請稍後再試：${friendlyError(e)}',
            error: true);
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
          buildRevenueTemplate(multi: _multi, lines: _lines),
          name,
          reservationXlsxMime);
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
      _resetRead();
      _cells = null;
      _includeToday = false;
    });
    try {
      final lower = name.toLowerCase();
      final List<List<String>> cells;
      if (lower.endsWith('.csv') || lower.endsWith('.txt')) {
        cells = parseCsv(decodeCsvBytes(f.bytes));
      } else if (lower.endsWith('.xlsx')) {
        bool accept(List<List<String>> c) =>
            isIchefCloseReport(c) ||
            readRevenueTable(c, lines: _lines, payMap: _payMap).problem == null ||
            (_posOn && posReportHeader(c, more: _lines.inUse, own: ownPayNames(_lines, _payMap)) != null);
        var x = readXlsxCells(f.bytes, accept: accept);
        // iCHEF 關帳報表、POS 的交易明細：時間要讀到秒（半夜 00:00:00、05:59:59 才分得出是哪個營業日）
        if (isIchefCloseReport(x.cells) ||
            (_posOn && posReportHeader(x.cells, more: _lines.inUse, own: ownPayNames(_lines, _payMap)) != null)) {
          x = readXlsxCells(f.bytes, accept: accept, fullTime: true);
        }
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
      await _readCells(cells, name);
    } on FormatException catch (e) {
      if (mounted) setState(() => _fileProblem = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 換一個檔案、換讀法：清掉上一次讀的結果
  void _resetRead() {
    _preview = null;
    _done = null;
    _fileProblem = null;
    _ichef = false;
    _replace = false;
    _replaceImported = false;
    _rows = const [];
    _posLabel = null;
    _posSale = null;
    _posNotes = const [];
    _perOrder = false;
    _info = const RevenueImportInfo();
    _skipUnknown = false;
    _heldToday = null;
    _payUses = const [];
    _reread = null;
    _requestId = const Uuid().v4(); // 新的檔案＝新的一批
  }

  /// 照選的 POS（或自動辨識）讀檔案
  Future<void> _readCells(List<List<String>> cells, String name) async {
    final detected = _posOn ? detectPos(cells, fileName: name) : null;
    final src = !_posOn
        ? PosSource.auto
        : _source == PosSource.auto
            ? (detected ?? PosSource.auto)
            : _source;
    if (src == PosSource.ichef ||
        (src == PosSource.auto && isIchefCloseReport(cells))) {
      if (!isIchefCloseReport(cells)) {
        setState(
            () => _fileProblem = '這不是 iCHEF 的「小結／關帳」報表（找不到「操作完成時間」和「營業淨額」）。'
                '請從 iCHEF 後台的小結／關帳下載，或改選「自動辨識」');
        return;
      }
      // iCHEF 的小結／關帳報表：營業淨額要記在哪一類由使用者選（報表沒有分酒水、餐食）
      final sale = await _askSale(
          '這是 iCHEF 的關帳報表',
          '每天的現金、刷卡會照報表帶進來（${bizCutoffText()}前關帳算前一天）。報表沒有分類，也沒有來客數：'
              '營業淨額先整筆記在下面選的那一類，來客數匯入後到營收頁補。');
      if (sale == null || !mounted) return;
      _ichef = true;
      await _previewMapped(() => readIchefCloseReport(cells,
          lines: _lines, saleKey: sale, payMap: _payMap));
      return;
    }
    final pos = _posOn && posReportHeader(cells, more: _lines.inUse, own: ownPayNames(_lines, _payMap)) != null;
    if (src == PosSource.eats365 || src == PosSource.dudoo) {
      if (!pos) {
        setState(() => _fileProblem =
            '找不到日期和金額的欄位，看不出是 ${src.label} 的報表。可以自己對應欄位，或改選「自動辨識」');
        return;
      }
      await _readPos(cells, src.label);
      return;
    }
    // 自動辨識、其他：檔案自己有分營收分類（酒水、餐食…）就照範本讀，分類才留得住
    // （測試報告 2026-12-23 C-12：多一欄「合計」就被當成 POS 報表，分類全部不見、畫面只寫成功）；
    // 沒有分類、只有營業額或合計，或一天好幾列，照 POS 報表讀（問營業額記在哪一類）；
    // 寫到交易時間的（要照換日時間分、今天先不匯入）一律照 POS 報表讀
    RevenueImportTable own() => readRevenueTable(cells, lines: _lines, payMap: _payMap, skipUnknown: _skipUnknown);
    final t = own();
    if (pos &&
        (posReportHasTimes(cells) ||
            (!t.info.categories && (t.problem != null || t.info.mergedDays > 0 || t.info.hasTotal)))) {
      await _readPos(cells, src == PosSource.auto ? 'POS' : src.label);
      return;
    }
    await _previewMapped(own);
  }

  /// 讀 POS 報表（Eats365、肚肚、其他）：先問營業額記在哪一類
  Future<void> _readPos(List<List<String>> cells, String label) async {
    final sale = _posSale ??
        await _askSale(
            label == 'POS' ? '這是 POS 的報表' : '這是 $label 的報表',
            '每天的收款會照報表加總帶進來，作廢、退款的訂單不算（${bizCutoffText()}前的訂單算前一天）。'
            '營業額先整筆記在下面選的那一類。');
    if (sale == null || !mounted) return;
    setState(() {
      _posLabel = label;
      _posSale = sale;
    });
    await _previewMapped(() => _posTable(cells, label, sale));
  }

  /// 照現在的設定（今天要不要一起、付款方式的對應）讀 POS 報表；說明、今天先不匯入記下來
  RevenueImportTable _posTable(
      List<List<String>> cells, String label, String sale) {
    final r = readPosReport(cells,
        lines: _lines,
        saleKey: sale,
        now: zgNow(),
        includeToday: _includeToday,
        source: label,
        payMap: _payMap);
    _posNotes = r.notes;
    _perOrder = r.perOrder;
    _heldToday = r.heldToday;
    return r.table;
  }

  /// 讀報表（[read]）→ 有付款方式對不到收款方式就先請老闆選（選的記起來，ops 0282）→ 再讀一次 → 預覽
  Future<void> _previewMapped(RevenueImportTable Function() read) async {
    _reread = read;
    var t = read();
    if (t.needsPayMap) {
      setState(() => _payUses = t.payMethods);
      final ok = await _pickPayLines(t.payMethods, onlyMissing: true);
      if (!mounted) return;
      if (ok) t = read();
    }
    setState(() => _payUses = t.payMethods);
    await _previewTable(t);
  }

  /// 付款方式記在哪個收款方式：[onlyMissing]＝只列對不到的（第一次讀），不然全部列出來可以改。
  /// 存好回 true（存在資料庫，下次同一種寫法直接用）
  Future<bool> _pickPayLines(List<PayMethodUse> uses,
      {bool onlyMissing = false}) async {
    final list = [
      for (final u in uses)
        if (!onlyMissing || u.lineId == null) u
    ];
    final pay = [
      for (final l in _lines.pay)
        if (l.active) l
    ];
    if (list.isEmpty || pay.isEmpty) return false;
    final picks = <String, String?>{for (final u in list) u.key: u.lineId};
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('付款方式記在哪裡'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        onlyMissing
                            ? '報表裡這幾種付款方式，App 不知道要記在這家店的哪個收款方式。選一次之後會記起來，下次匯入就自動帶。'
                            : '每種付款方式記在這家店的哪個收款方式。改了會記起來，下次匯入照新的帶。',
                        style: const TextStyle(
                            fontSize: AppType.small, height: 1.5)),
                    const SizedBox(height: 12),
                    for (final u in list)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(children: [
                          Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(u.name,
                                      style: const TextStyle(
                                          fontSize: AppType.body,
                                          fontWeight: AppFont.label)),
                                  Text('合計 \$${_money.format(u.amount)}',
                                      style: TextStyle(
                                          color: AppColors.muted,
                                          fontSize: AppType.caption,
                                          fontFeatures: tabular)),
                                ]),
                          ),
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 150,
                            child: DropdownButton<String>(
                              key: Key('pay-map-${u.key}'),
                              isExpanded: true,
                              value: picks[u.key],
                              hint: const Text('選收款方式'),
                              items: [
                                for (final l in pay)
                                  DropdownMenuItem(
                                      value: l.id,
                                      child: Text(l.name,
                                          overflow: TextOverflow.ellipsis)),
                              ],
                              onChanged: (v) => set(() => picks[u.key] = v),
                            ),
                          ),
                        ]),
                      ),
                  ]),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('取消')),
            FilledButton(
                key: const Key('pay-map-save'),
                onPressed: picks.values.any((v) => v == null)
                    ? null
                    : () => Navigator.pop(c, true),
                child: const Text('記起來')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return false;
    // 只存老闆這次選的、或改掉的（猜的沒動就不存，之後店裡改了收款方式還能照新的猜）
    final changed = [
      for (final u in list)
        if (u.lineId == null || picks[u.key] != u.lineId)
          (key: u.key, name: u.name, lineId: picks[u.key])
    ];
    if (changed.isEmpty) return true;
    try {
      final m = await _repo.saveRevenuePayMap(_store, changed);
      if (!mounted) return false;
      setState(() => _payMap = m);
      return true;
    } catch (e) {
      if (mounted) {
        showMessage(context, '付款方式沒有記起來：${friendlyError(e)}', error: true);
      }
      return false;
    }
  }

  /// 改付款方式的對應（預覽上的「改」、或剛才沒選完）：選好之後照新的再讀一次
  Future<void> _editPayLines({bool onlyMissing = false}) async {
    final read = _reread;
    if (read == null || _busy) return;
    final ok = await _pickPayLines(_payUses, onlyMissing: onlyMissing);
    if (!ok || !mounted) return;
    setState(() {
      _busy = true;
      _preview = null;
      _rows = const [];
      _requestId = const Uuid().v4(); // 金額記的地方不一樣了＝新的一批
    });
    try {
      final t = read();
      setState(() => _payUses = t.payMethods);
      await _previewTable(t);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 換 POS：已經選了檔案就照新的讀法再讀一次
  Future<void> _setSource(PosSource v) async {
    if (v == _source) return;
    setState(() => _source = v);
    final cells = _cells, name = _fileName;
    if (cells == null || name == null || _busy) return;
    setState(() {
      _busy = true;
      _resetRead();
      _includeToday = false;
    });
    try {
      await _readCells(cells, name);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 今天已經打烊：今天也一起匯入（或改回先不匯入）
  Future<void> _setIncludeToday(bool v) async {
    final cells = _cells, label = _posLabel, sale = _posSale;
    if (cells == null || label == null || sale == null || _busy) return;
    setState(() {
      _includeToday = v;
      _busy = true;
      _preview = null;
      _rows = const [];
      _requestId = const Uuid().v4(); // 送出的天數不一樣了＝新的一批
    });
    try {
      await _previewMapped(() => _posTable(cells, label, sale));
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 看不懂的欄都用不到：其他的照樣帶進來（預覽會列在「沒帶進來的欄位」）
  Future<void> _dropUnknown() async {
    final read = _reread;
    if (read == null || _busy) return;
    setState(() {
      _skipUnknown = true;
      _busy = true;
    });
    try {
      await _previewMapped(read);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 讀好的表交給資料庫預覽（看不懂就說原因）
  Future<void> _previewTable(RevenueImportTable t) async {
    // 先清掉上一次的預覽：這次讀不出來（例如只剩今天、又改回先不匯入）就不能還拿舊的天數去匯入（Codex P2）
    void fail(String why) => setState(() {
          _fileProblem = why;
          _preview = null;
          _rows = const [];
          _localSkipped = const [];
          _info = t.info;
        });
    if (t.problem != null) return fail(t.problem!);
    if (t.rows.length > revenueImportMax) {
      return fail('這個檔案有 ${t.rows.length} 天，一次最多 $revenueImportMax 天，請分成幾個檔案');
    }
    final p = t.rows.isEmpty
        ? const RevenueImportResult()
        : await _repo.previewRevenueImport(_store, t.rows, replace: _replace, replaceImported: _replaceImported);
    if (!mounted) return;
    setState(() {
      _fileProblem = null;
      _rows = t.rows;
      _info = t.info;
      _localSkipped = t.skipped;
      _preview = p.withLocal(t.skipped);
    });
  }

  /// 報表的營業額要記在哪一類：固定欄位的店選酒水／餐食…，用自己分類的店選自己的營收分類
  Future<String?> _askSale(String title, String body) async {
    final opts = <(String, String)>[
      for (final t in revenueImportTargets(multi: _multi, lines: _lines))
        if (t.$1.startsWith('sale:') ||
            const [
              'drinks_revenue',
              'food_revenue',
              'coffee_revenue',
              'ramen_revenue',
              'project_amount'
            ].contains(t.$1))
          t,
    ];
    if (opts.isEmpty) return null;
    var pick = opts.first.$1;
    return showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(body,
                      style: const TextStyle(
                          fontSize: AppType.small, height: 1.5)),
                  const SizedBox(height: 12),
                  Text(_ichef || title.contains('iCHEF') ? '營業淨額記在' : '營業額記在',
                      style: TextStyle(
                          color: AppColors.muted, fontSize: AppType.small)),
                  RadioGroup<String>(
                    groupValue: pick,
                    onChanged: (v) => set(() => pick = v ?? pick),
                    child: Column(children: [
                      for (final o in opts)
                        RadioListTile<String>(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            value: o.$1,
                            title: Text(o.$2)),
                    ]),
                  ),
                ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(c, pick),
                child: const Text('讀這個檔案')),
          ],
        ),
      ),
    );
  }

  /// 看不懂的檔案：自己選每一欄是什麼（#32）
  Future<void> _mapColumns() async {
    final cells = _cells;
    if (cells == null || cells.isEmpty) return;
    final m = await Navigator.of(context).push<RevenueColumnMap>(
        MaterialPageRoute(
            builder: (_) => RevenueColumnMapScreen(
                cells: cells,
                targets: revenueImportTargets(multi: _multi, lines: _lines),
                guess: (row) => guessRevenueColumns(row, lines: _lines, payMap: _payMap))));
    if (m == null || !mounted) return;
    setState(() {
      _busy = true;
      _resetRead();
    });
    try {
      await _previewMapped(() => readRevenueTable(cells, lines: _lines, mapping: m, payMap: _payMap));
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
    final keep = [
      for (final r in _rows)
        if (!bad.contains(r.line)) r
    ];
    setState(() {
      _busy = true;
      _requestId = const Uuid().v4(); // 送出的列不一樣了＝新的一批
    });
    try {
      await _previewTable(RevenueImportTable(keep, null, [
        ..._localSkipped,
        for (final e in p.errors) ImportIssue(e.line, '先不匯入：${e.text}'),
      ], const [], const [], _info));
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
      final r = await _repo.importRevenue(_store, _rows, _fileName, _requestId,
          replace: _replace, replaceImported: _replaceImported, expect: p.expect);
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
                  ? '已匯入 ${r.inserted} 天的營收（其中 ${r.replaced} 天取代原本的，整批復原時會放回去）'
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
      showMessage(
          context,
          kept > 0
              ? '已刪掉 $deleted 天，$kept 天改過或鎖帳所以留著$back'
              : '已復原，刪掉 $deleted 天$back');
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
          buildRevenueXlsx(rows, multi: _multi, lines: _lines),
          name,
          reservationXlsxMime);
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

  Widget _importCard() {
    final own = _source == PosSource.auto || _source == PosSource.other;
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_posOn ? '匯入營收' : '把過去的營收搬過來',
            style: const TextStyle(
                fontSize: AppType.title, fontWeight: AppFont.heading)),
        const SizedBox(height: 6),
        Text(
            _posOn
                ? 'POS 下載的報表或舊系統的每日營收，先看預覽才寫進去。已經有營收的日子會略過，不會重複算。'
                : '舊系統或自己記的每日營收一次帶進來，成本率、損益、比較去年才有東西看。已經有營收的日子不會被蓋掉。',
            style: TextStyle(
                color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        if (_posOn) ...[
          const SizedBox(height: 16),
          Text('報表來自',
              style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                  fontWeight: AppFont.label)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final s in PosSource.values)
              ChoiceChip(
                key: Key('pos-${s.name}'),
                label: Text(s.label),
                selected: _source == s,
                showCheckmark: false,
                onSelected: _busy ? null : (_) => _setSource(s),
              ),
          ]),
          const SizedBox(height: 10),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            child: Text(_source.howTo,
                key: ValueKey(_source),
                style: const TextStyle(fontSize: AppType.small, height: 1.5)),
          ),
          if (own) ...[
            const SizedBox(height: 6),
            Text(_ownFileHint(),
                style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.caption,
                    height: 1.5)),
          ],
          const SizedBox(height: 16),
        ] else ...[
          const SizedBox(height: 14),
          _step('1', _ownFileHint()),
          _step('2', '選檔案，先看預覽，這時候還不會寫進去。看得懂 iCHEF「小結／關帳」下載的報表；欄名不一樣的可以自己對應'),
          _step('3', '沒問題就確認匯入；匯錯了可以整批復原（一次最多 $revenueImportMax 天、2 年）'),
          const SizedBox(height: 14),
        ],
        Row(children: [
          if (!_posOn || own) ...[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _template,
                icon: const Icon(Icons.download_outlined, size: 20),
                label: const Text('下載範本'),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: FilledButton.icon(
              key: const Key('revenue-import-pick'),
              onPressed: _busy ? null : _pick,
              icon: const Icon(Icons.upload_file_outlined, size: 20),
              label: Text(_fileName == null
                  ? (_posOn && !own ? '選 ${_source.label} 的報表' : '選擇檔案')
                  : '換一個檔案'),
            ),
          ),
        ]),
        if (_posOn) ...[
          const SizedBox(height: 8),
          Text('Excel（.xlsx）或 CSV；一次最多 $revenueImportMax 天、2 年，匯錯了可以整批復原。',
              style:
                  TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
        ],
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
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
        ],
        if (_fileProblem != null) ...[
          const SizedBox(height: 16),
          _payUses.any((u) => u.lineId == null)
              ? _notice(Icons.swap_horiz, AppColors.warn, '還要選付款方式記在哪',
                  _fileProblem!)
              : _heldToday != null && _rows.isEmpty
                  ? _notice(Icons.schedule_outlined, AppColors.warn,
                      '還沒有可以匯入的日子', _fileProblem!)
                  : _info.unknown.isNotEmpty
                      ? _notice(Icons.help_outline, AppColors.warn, '有 ${_info.unknown.length} 欄看不懂', _fileProblem!)
                      : _notice(Icons.error_outline, AppColors.bad,
                          '${_fileName ?? ''} 看不懂', _fileProblem!),
          if (_payUses.any((u) => u.lineId == null) && _reread != null) ...[
            const SizedBox(height: 10),
            FilledButton.icon(
              key: const Key('pay-map-open'),
              onPressed: _busy ? null : () => _editPayLines(onlyMissing: true),
              icon: const Icon(Icons.swap_horiz, size: 20),
              label: const Text('選付款方式記在哪'),
            ),
          ] else if (_cells != null &&
              _cells!.isNotEmpty &&
              !_ichef &&
              _heldToday == null) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 10, runSpacing: 10, children: [
              if (_info.unknown.isNotEmpty && _reread != null)
                FilledButton(
                  key: const Key('import-skip-unknown'),
                  onPressed: _busy ? null : _dropUnknown,
                  child: const Text('這幾欄不用'),
                ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _mapColumns,
                icon: const Icon(Icons.table_chart_outlined, size: 20),
                label: const Text('自己對應欄位'),
              ),
            ]),
          ],
        ],
        if (_error != null) ...[
          const SizedBox(height: 16),
          Text(_error!,
              style: TextStyle(color: AppColors.bad, fontSize: AppType.small)),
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
        if (_heldToday != null || (_includeToday && _posLabel != null)) ...[
          const SizedBox(height: 14),
          _todayChoice(),
        ],
        if (_preview != null && !_busy) ..._previewBlock(_preview!),
      ]),
    );
  }

  /// 自己整理的檔案要長什麼樣子
  String _ownFileHint() => _lines.inUse
      ? '自己整理的檔案：第一列要有日期，加上這家店的收款方式和營收分類（'
          '${[
          for (final l in [..._lines.shown('pay'), ..._lines.shown('sale')])
            l.name
        ].join('、')}），下載範本照著填最快'
      : '自己整理的檔案：第一列要有日期，加上現金、刷卡、酒水、餐食這些欄，下載範本照著填最快';

  /// 報表裡有今天的訂單：今天可能還沒打烊，先不匯入；打烊了可以一起匯入
  Widget _todayChoice() {
    final d = DateTime.tryParse(_heldToday ?? '');
    final day = d == null ? '今天' : '今天（${DateFormat('M/d').format(d)}）';
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardHigh,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: SwitchListTile(
        key: const Key('pos-include-today'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        value: _includeToday,
        onChanged: _busy ? null : _setIncludeToday,
        title:
            const Text('今天已經打烊，一起匯入', style: TextStyle(fontSize: AppType.body)),
        subtitle: Text(
            _includeToday
                ? '今天的訂單也會算進去。還沒打烊的話先關掉，打烊後再匯入一次'
                : '$day的訂單可能還沒結完，先不匯入',
            style: TextStyle(
                color: AppColors.muted,
                fontSize: AppType.caption,
                height: 1.4)),
      ),
    );
  }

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
    final refund = ok.fold<double>(0, (a, r) => a + r.refund);
    // 不記來客數的店（ops 0285）不用提醒補來客數
    final noGuests = StoreFeatures.ofStore(_store).noGuests;
    final notes = [for (final n in [..._posNotes, ..._info.notes]) if (!noGuests || !n.contains('沒有來客數')) n];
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
            '${_ymd.format(p.dateFrom!)}～${_ymd.format(p.dateTo!)}・收款合計 \$${_money.format(total)}'
            '${refund > 0 ? '・退款／折讓 \$${_money.format(refund)}' : ''}',
            style: const TextStyle(
                fontSize: AppType.small, fontFeatures: tabular)),
        // 每個營收分類帶進來多少：少一類、記錯類一眼看得出來（測試報告 2026-12-23 C-12）
        if (_saleTotals(ok) case final t when t.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(t,
              key: const Key('import-sales'),
              style: const TextStyle(fontSize: AppType.small, height: 1.45, fontFeatures: tabular)),
        ],
      ],
      if (_ichef && p.ready > 0) ...[
        const SizedBox(height: 10),
        Text('iCHEF 的報表沒有來客數：匯入後到營收頁補，客單價才算得出來。',
            style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
      ],
      if (notes.isNotEmpty && p.ready > 0) ...[
        const SizedBox(height: 10),
        for (final n in notes)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(n,
                style: TextStyle(
                    color: importNoteWarns(n) ? AppColors.warn : AppColors.muted,
                    fontSize: AppType.small,
                    height: 1.45)),
          ),
      ],
      if (!_ichef) ...[
        const SizedBox(height: 12),
        _unusedBlock(),
      ],
      if (_lines.inUse && _payUses.isNotEmpty && p.ready > 0) ...[
        const SizedBox(height: 12),
        _payUsesBlock(),
      ],
      if (hasErrors) ...[
        const SizedBox(height: 14),
        Text('尚未匯入。可修正檔案重選，或只匯入正確的列。',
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
      if (!hasErrors && (p.existing - (_replace ? 0 : p.imported) > 0 || _replace)) ...[
        const SizedBox(height: 14),
        _replaceChoice(p),
      ],
      if (!hasErrors && (p.imported > 0 || _replaceImported)) ...[
        const SizedBox(height: 14),
        _replaceImportedChoice(p),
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
      if (hasErrors &&
          !p.errors.any((e) => e.line == 0) &&
          _rows.length > p.errors.length) ...[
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

  /// 「酒水 \$551,048・餐食 \$220,736」：檔案帶進來的營收分類合計（沒有的不列）
  String _saleTotals(List<RevenueImportRow> rows) => [
        for (final t in revenueImportTargets(multi: _multi, lines: _lines))
          if (t.$1.startsWith('sale:') || t.$1.endsWith('_revenue') || t.$1 == 'project_amount')
            if (rows.fold<double>(0, (a, r) => a + (double.tryParse(r.v(t.$1)) ?? 0)) case final v when v != 0)
              '${t.$2} \$${_money.format(v)}',
      ].join('・');

  /// 檔案裡有資料、但沒帶進來的欄位（測試報告 2026-12-23 C-12）：合計、星期這種不用匯；少了要的就自己對應
  Widget _unusedBlock() {
    final u = _info.unused;
    return Container(
      key: const Key('import-unused'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 10),
      decoration: BoxDecoration(
        color: AppColors.cardHigh,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('沒帶進來的欄位',
                style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.small,
                    fontWeight: AppFont.label)),
          ),
          if (!_perOrder && _cells != null)
            TextButton(
              key: const Key('import-remap'),
              onPressed: _busy ? null : _mapColumns,
              child: const Text('自己對應欄位'),
            )
          else
            const SizedBox(height: 36),
        ]),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Text(
              u.isEmpty
                  ? '沒有，每一欄都帶進來了'
                  : u.length > 12
                      ? '${u.take(12).join('、')}…共 ${u.length} 欄'
                      : u.join('、'),
              style: const TextStyle(fontSize: AppType.small, height: 1.45)),
        ),
      ]),
    );
  }

  /// 報表的付款方式各記在哪個收款方式（ops 0282）：讓老闆確認，不對可以改
  Widget _payUsesBlock() {
    String lineName(String? id) => id == null ? '還沒選' : (_lines.byId(id)?.name ?? '還沒選');
    String how(PayMatch m) => switch (m) {
          PayMatch.remembered => '之前選的',
          PayMatch.sameName => '同名',
          PayMatch.guessed => '自動對',
          PayMatch.none => '',
        };
    return Container(
      key: const Key('pay-uses'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 6),
      decoration: BoxDecoration(
        color: AppColors.cardHigh,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('付款方式記在',
                style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.small,
                    fontWeight: AppFont.label)),
          ),
          TextButton(
            key: const Key('pay-map-edit'),
            onPressed: _busy ? null : () => _editPayLines(),
            child: const Text('改'),
          ),
        ]),
        for (final u in _payUses)
          Padding(
            padding: const EdgeInsets.only(bottom: 6, right: 8),
            child: Row(children: [
              Expanded(
                child: Text(u.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: AppType.small)),
              ),
              Text('\$${_money.format(u.amount)}',
                  style: TextStyle(
                      color: AppColors.muted,
                      fontSize: AppType.small,
                      fontFeatures: tabular)),
              const SizedBox(width: 8),
              Icon(Icons.arrow_forward, size: 14, color: AppColors.muted),
              const SizedBox(width: 8),
              SizedBox(
                width: 112,
                child: Text(
                    u.how == PayMatch.none
                        ? lineName(u.lineId)
                        : '${lineName(u.lineId)}（${how(u.how)}）',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: AppType.small)),
              ),
            ]),
          ),
      ]),
    );
  }

  /// 同一天已經有營收：略過（照舊）或用檔案取代 App 手記的（ops 0193，三份報告 #32）
  Widget _replaceChoice(RevenueImportResult p) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(_replace ? '同一天已經有營收的日子' : '有 ${p.existing - p.imported} 天已經有營收',
          style: const TextStyle(
              fontSize: AppType.small, fontWeight: AppFont.label)),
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
                  ? '會取代 App 裡手記的營收。整批復原時會把原本的放回去。日報表、iCHEF 自動帶入的日子不會蓋；之前匯入的看下面怎麼選。'
                  : '這些日子都不是 App 手記的（日報表、iCHEF 或之前匯入的），不會蓋。')
              : '選「用檔案取代」：App 裡手記的那幾天換成檔案的數字，整批復原時會放回去。',
          style: TextStyle(
              color: AppColors.muted, fontSize: AppType.caption, height: 1.5)),
    ]);
  }

  /// 之前用檔案匯入過的日子：略過（照舊）或用這個檔案取代（ops 0285，收費前報告 資料準確性 9）。
  /// 日報表、點單帶入的日子資料庫一律不蓋；整批復原這一批時，被取代的放回去、還算原本那一批的
  Widget _replaceImportedChoice(RevenueImportResult p) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(_replaceImported ? '之前匯入過的日子' : '有 ${p.imported} 天之前匯入過',
          style: const TextStyle(fontSize: AppType.small, fontWeight: AppFont.label)),
      const SizedBox(height: 8),
      SegmentedButton<bool>(
        key: const Key('replace-imported'),
        segments: const [
          ButtonSegment(value: false, label: Text('略過')),
          ButtonSegment(value: true, label: Text('取代這幾天')),
        ],
        selected: {_replaceImported},
        showSelectedIcon: false,
        onSelectionChanged: _busy ? null : (v) => _setReplaceImported(v.first),
      ),
      const SizedBox(height: 6),
      Text(
          _replaceImported
              ? '之前匯入的那幾天換成這個檔案的數字。這一批整批復原時會把原本的放回去；日報表、點單、iCHEF 帶入的日子不會蓋。'
              : '重新匯入同一段日子時選「取代這幾天」，不用先把之前那一批整批復原。',
          style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.5)),
    ]);
  }

  Future<void> _setReplaceImported(bool v) async {
    if (v == _replaceImported) return;
    setState(() {
      _replaceImported = v;
      _busy = true;
      _requestId = const Uuid().v4(); // 選法不一樣＝新的一批
    });
    try {
      await _previewTable(RevenueImportTable(_rows, null, _localSkipped, const [], const [], _info));
    } catch (e) {
      // 新的預覽沒拿到：選法改回去，畫面上的預覽才跟送出去的一致
      if (mounted) {
        setState(() {
          _replaceImported = !v;
          _error = friendlyError(e);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setReplace(bool v) async {
    if (v == _replace) return;
    setState(() {
      _replace = v;
      _busy = true;
      _requestId = const Uuid().v4(); // 選法不一樣＝新的一批
    });
    try {
      await _previewTable(RevenueImportTable(_rows, null, _localSkipped, const [], const [], _info));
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
            child: Text(r.refund > 0 ? '$day・退 \$${_money.format(r.refund)}' : day,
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
    final shown = _allBatches ? b : b.take(20).toList();
    return SectionCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(children: [
        for (final x in shown) ...[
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
          if (x != shown.last) Divider(height: 1, color: AppColors.line),
        ],
        if (shown.length < b.length)
          TextButton(
              key: const Key('import-more-batches'),
              onPressed: () => setState(() => _allBatches = true),
              child: Text('更早的 ${b.length - shown.length} 次匯入')),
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
