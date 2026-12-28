import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/books_period.dart';
import '../data/models.dart';
import '../data/month_books.dart';
import '../data/repository.dart';
import '../data/tax_period_load.dart';
import '../services/period_xlsx.dart';
import '../services/pl_export.dart' as pl;
import '../theme.dart';
import '../widgets/common.dart';

/// 年度報表（第 6 批 C-25）：全年、半年、一季的損益，一個月一列，匯出是一個月一欄；
/// 公版選了一般營業人的店多一頁「營業稅」：兩個月一期的銷項、進項。看得到「本月損益」的人才進得來。
class BooksReportScreen extends StatefulWidget {
  const BooksReportScreen({super.key, required this.membership, this.tax = false});
  final Membership membership;

  /// 一打開就看營業稅那一頁
  final bool tax;
  @override
  State<BooksReportScreen> createState() => _BooksReportScreenState();
}

class _BooksReportScreenState extends State<BooksReportScreen> {
  late bool _tax = widget.tax;
  late bool _files = widget.tax; // 這家店要自己申報營業稅
  late int _year;
  BooksSpan _span = BooksSpan.year;
  TaxPeriod _period = TaxPeriod.current(bizToday());
  DateTime? _since; // 這家店從哪個月開始有帳
  bool _pickedYear = false; // 自己按過「前一年／後一年」
  final _loaded = <DateTime, MonthBooks>{};
  final _done = ValueNotifier<int>(0);
  int _wanted = 0;
  Future<PeriodStatement>? _books;
  Future<TaxPeriodData>? _taxData;
  bool _busy = false;

  Repository get _repo => AppScope.of(context).repo;
  String get _sid => widget.membership.storeId;
  String get _name => widget.membership.storeName;

  @override
  void initState() {
    super.initState();
    // 一月打開看的是去年整年；去年沒有帳的店（今年 1 月才開始）讀到從哪個月開始之後改看今年（_loadBooks）
    _year = defaultBooksYear(bizMonth());
  }

  @override
  void dispose() {
    _done.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_books != null || _taxData != null) return;
    if (AppConfig.selfSignup && !_files) {
      filesSalesTax(_repo, _sid).then((v) {
        if (mounted) setState(() => _files = v);
      }, onError: (_) {});
    }
    _tax ? _taxData = _loadTax() : _books = _loadBooks();
  }

  // ---------------- 損益 ----------------
  Future<PeriodStatement> _loadBooks() async {
    final repo = _repo, first = _since == null;
    var span = _span;
    final since = _since ??= await repo.firstBooksMonth(_sid);
    if (since == null) return PeriodStatement(const [], const []); // 一筆帳都還沒有
    // 第一次讀到這家店從哪個月開始有帳：一月預設的「去年」如果一個月都沒有，改看今年（自己選過年份的不動）
    if (first && !_pickedYear) {
      final now = bizMonth(), y = defaultBooksYear(now, since: since);
      if (y != _year && mounted) {
        setState(() {
          _year = y;
          _span = startedSpan(_span, y, now); // 讀取中先按了「下半年」：今年還沒開始，回到全年
        });
      }
      span = startedSpan(span, _year, now); // 這一次載入也照回到全年的那一段讀
    }
    final year = _year;
    final months = span.monthsOf(year, bizMonth(), since: since);
    final want = [for (final m in months) if (!_loaded.containsKey(m)) m];
    _wanted = want.length;
    _done.value = 0;
    if (want.isNotEmpty) {
      final books = await loadMonthBooks(repo, _sid, want, onProgress: (n) {
        if (mounted) _done.value = n;
      });
      for (final b in books) {
        _loaded[b.month] = b;
      }
    }
    return PeriodStatement(months, [for (final m in months) _loaded[m]!.statement(_loaded[m]!.summary!, storeId: _sid, storeName: _name)]);
  }

  void _pick({int? year, BooksSpan? span}) => setState(() {
        if (year != null) _pickedYear = true;
        _year = year ?? _year;
        // 換到今年，選的那一段還沒開始：回到全年
        _span = startedSpan(span ?? _span, _year, bizMonth());
        _books = _loadBooks();
      });

  // ---------------- 營業稅 ----------------
  Future<TaxPeriodData> _loadTax() => loadTaxPeriod(_repo, _sid, _name, _period);
  void _pickPeriod(TaxPeriod p) => setState(() {
        _period = p;
        _taxData = _loadTax();
      });

  void _show(bool tax) => setState(() {
        _tax = tax;
        if (tax) {
          _taxData ??= _loadTax();
        } else {
          _books ??= _loadBooks();
        }
      });

  Future<void> _save(String name, Uint8List Function() build) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final r = await pl.saveFile(build(), name, pl.xlsxMime);
      if (mounted && r == 'downloaded') showMessage(context, '已下載 $name');
    } catch (e) {
      if (mounted) showMessage(context, '匯出失敗：${friendlyError(e)}', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------- 畫面 ----------------
  TextStyle get _muted => TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(pageTitle('年度報表', _name))),
        body: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
              if (_files) ...[
                Row(children: [
                  for (final (t, label) in const [(false, '損益'), (true, '營業稅')]) ...[
                    SelectChip(
                        key: Key(t ? 'report-tax' : 'report-pl'), large: true, label: Text(label), selected: _tax == t, onSelected: (_) => _show(t)),
                    const SizedBox(width: 8),
                  ],
                ]),
                const SizedBox(height: 4),
              ],
              ...(_tax ? _taxBody() : _plBody()),
            ]),
          ),
          _exportBar(),
        ]),
      );

  Widget _yearBar(int year, void Function(int) go, {required bool canNext}) => Row(children: [
        IconButton(key: const Key('report-prev'), tooltip: '前一年', onPressed: () => go(year - 1), icon: const Icon(Icons.chevron_left)),
        Expanded(
            child: Text('$year 年',
                key: const Key('report-year'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: AppFont.heading))),
        IconButton(key: const Key('report-next'), tooltip: '後一年', onPressed: canNext ? () => go(year + 1) : null, icon: const Icon(Icons.chevron_right)),
      ]);

  Widget _exportBar() => Container(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: _tax
              ? _exportButton<TaxPeriodData>(
                  _taxData,
                  (_) => true,
                  (d) => _save(
                      taxXlsxName(_name, d.period),
                      () => buildTaxXlsx(
                          storeName: _name, period: d.period, totals: d.totals, inputs: d.inputs, days: d.days, unticked: d.unticked)))
              : _exportButton<PeriodStatement>(
                  _books,
                  (p) => p.months.isNotEmpty,
                  (p) => _save(periodXlsxName(_name, _year, _span),
                      () => buildPeriodXlsx(p, title: '$_name　$_year 年${_span.key == 'year' ? '' : ' ${_span.label}'} 損益表'))),
        ),
      );

  Widget _exportButton<T>(Future<T>? future, bool Function(T) any, void Function(T) go) => FutureBuilder<T>(
        future: future,
        builder: (context, snap) {
          final ready = snap.connectionState == ConnectionState.done && snap.hasData && any(snap.data as T);
          return SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
                key: const Key('report-export'),
                onPressed: ready && !_busy ? () => go(snap.data as T) : null,
                icon: const Icon(Icons.ios_share, size: 18),
                label: Text(_busy ? '準備檔案…' : '匯出 Excel')),
          );
        },
      );

  List<Widget> _plBody() {
    final now = bizMonth();
    return [
      _yearBar(_year, (y) => _pick(year: y), canNext: _year < now.year),
      const SizedBox(height: 4),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final s in BooksSpan.all)
          if (s.monthsOf(_year, now).isNotEmpty)
            SelectChip(key: Key('report-span-${s.key}'), label: Text(s.label), selected: s.key == _span.key, onSelected: (_) => _pick(span: s)),
      ]),
      const SizedBox(height: 16),
      FutureBuilder<PeriodStatement>(
        future: _books,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return _loading();
          if (snap.hasError) return ErrorView(message: friendlyError(snap.error!), onRetry: () => _pick());
          final p = snap.data!;
          if (p.months.isEmpty) {
            return Padding(padding: const EdgeInsets.symmetric(vertical: 40), child: Center(child: Text('$_year 年還沒有帳', style: _muted)));
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _totals(p),
            const SizedBox(height: 12),
            _months(p),
            const SizedBox(height: 12),
            _spending(p),
            if (p.warnings.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('這幾個月還缺資料，淨利會跟實際不一樣：', style: _muted.copyWith(color: AppColors.warn)),
              for (final w in p.warnings) Text(w, style: _muted),
            ],
          ]);
        },
      ),
    ];
  }

  Widget _loading() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Column(children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 14),
          ValueListenableBuilder<int>(
              valueListenable: _done,
              builder: (_, n, __) => Text(_tax || _wanted < 2 ? '整理中…' : '正在整理 $_wanted 個月的帳（$n／$_wanted）', style: _muted)),
        ]),
      );

  Widget _totals(PeriodStatement p) {
    final profit = p.profit.total, revenue = p.revenueTotal.total;
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(p.months.length == 1 ? '${p.months.first.month} 月淨利' : '${p.months.first.month}～${p.months.last.month} 月淨利', style: _muted),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(ntd(profit),
              key: const Key('report-profit'),
              style: TextStyle(fontSize: AppType.display, fontWeight: AppFont.figure, fontFeatures: tabular, color: profit < 0 ? AppColors.bad : null)),
        ),
        const SizedBox(height: 2),
        Text(
            [
              '營收 ${ntd(revenue)}',
              '支出 ${ntd(revenue.round() - profit.round())}',
              if (revenue > 0) '淨利率 ${pct(profit / revenue)}',
            ].join('・'),
            style: _muted),
        if (p.hasTax) Text('扣掉預估營業稅後 ${ntd(p.profitAfterTax.total)}', key: const Key('report-after-tax'), style: _muted),
      ]),
    );
  }

  /// 表格裡的金額：不寫錢字號，負的照樣用「−」
  static String _plain(num v) => ntd(v).replaceFirst('\$', '');

  /// 一格金額：太長就縮小，不換行
  Widget _cell(String text, {TextStyle? style}) => Expanded(
        flex: 3,
        child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(text, style: const TextStyle(fontSize: AppType.small, fontFeatures: tabular).merge(style))),
      );

  Widget _months(PeriodStatement p) {
    Widget row(String name, double revenue, double profit, {Key? key, bool bold = false}) {
      final w = bold ? AppFont.heading : FontWeight.w400;
      return Padding(
        key: key,
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: MergeSemantics(
          child: Row(children: [
            SizedBox(width: 48, child: Text(name, style: TextStyle(fontSize: AppType.small, fontWeight: w))),
            _cell(_plain(revenue), style: TextStyle(fontWeight: w)),
            const SizedBox(width: 8),
            _cell(_plain(revenue.round() - profit.round()), style: TextStyle(fontWeight: w)), // 四捨五入之後再減，一列加得起來
            const SizedBox(width: 8),
            _cell(_plain(profit), style: TextStyle(fontWeight: w, color: profit < 0 ? AppColors.bad : null)),
          ]),
        ),
      );
    }

    final head = TextStyle(color: AppColors.muted, fontSize: AppType.caption);
    return SectionCard(
      child: Column(children: [
        Row(children: [
          const SizedBox(width: 48),
          _cell('營收', style: head),
          const SizedBox(width: 8),
          _cell('支出', style: head),
          const SizedBox(width: 8),
          _cell('淨利', style: head),
        ]),
        const SizedBox(height: 4),
        for (final (i, m) in p.months.indexed) ...[
          Divider(height: 1, color: AppColors.line),
          row('${m.month} 月', p.revenueTotal.amounts[i], p.profit.amounts[i], key: Key('report-month-${m.month}')),
        ],
        if (p.months.length > 1) ...[
          Divider(height: 1, thickness: 1, color: AppColors.muted),
          row('合計', p.revenueTotal.total, p.profit.total, bold: true),
        ],
      ]),
    );
  }

  Widget _spending(PeriodStatement p) {
    final revenue = p.revenueTotal.total;
    final rows = [
      for (final (name, r) in [('進貨', p.purchaseTotal), ('人事', p.payrollTotal), ('租金', p.rentTotal), ('雜項', p.miscTotal)])
        if (r.total != 0) (name, r.total),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('花在哪裡', style: _muted),
        const SizedBox(height: 4),
        for (final (name, v) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: MergeSemantics(
              child: Row(children: [
                Expanded(child: Text(name)),
                Text(ntd(v), style: const TextStyle(fontFeatures: tabular)),
                SizedBox(
                    width: 64,
                    child: Text(revenue > 0 ? pct(v / revenue) : '',
                        textAlign: TextAlign.right, style: _muted.copyWith(fontFeatures: tabular))),
              ]),
            ),
          ),
        if (revenue > 0) Text('％是占營收多少。', style: _muted),
      ]),
    );
  }

  List<Widget> _taxBody() {
    final now = bizToday(), periods = TaxPeriod.of(_period.year, now);
    return [
      _yearBar(_period.year, (y) => _pickPeriod(TaxPeriod.of(y, now).first), canNext: _period.year < now.year),
      const SizedBox(height: 4),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final p in periods.reversed)
          SelectChip(key: Key('report-period-${p.first}'), label: Text(p.label), selected: p == _period, onSelected: (_) => _pickPeriod(p)),
      ]),
      const SizedBox(height: 16),
      FutureBuilder<TaxPeriodData>(
        future: _taxData,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return _loading();
          if (snap.hasError) return ErrorView(message: friendlyError(snap.error!), onRetry: () => _pickPeriod(_period));
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _taxCards(snap.data!, now));
        },
      ),
    ];
  }

  List<Widget> _taxCards(TaxPeriodData d, DateTime now) {
    final t = d.totals, p = d.period;
    Widget line(String name, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: MergeSemantics(
              child: Row(children: [Expanded(child: Text(name)), Text(value, style: const TextStyle(fontFeatures: tabular))])),
        );
    final open = !p.to.isBefore(DateTime(now.year, now.month, now.day));
    return [
      SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t.carry > 0 ? '這一期不用繳，可以留到下一期扣' : '這一期大約要繳', style: _muted),
          Text(ntd(t.carry > 0 ? t.carry : t.due),
              key: const Key('report-tax-due'),
              style: const TextStyle(fontSize: AppType.display, fontWeight: AppFont.figure, fontFeatures: tabular)),
          Text('${p.due.year == p.year ? '' : '${p.due.year}/'}${p.due.month}/${p.due.day} 前申報${open ? '・這一期還沒過完，數字會再變' : ''}', style: _muted),
          const SizedBox(height: 10),
          Divider(height: 1, color: AppColors.line),
          line('營收（含稅）', ntd(t.sales)),
          line('銷項稅額', ntd(t.output)),
          line('進項稅額（${d.inputs.length} 筆有發票）', ntdLess(t.input)),
          const SizedBox(height: 6),
          Text('上一期留下來可以扣的沒有算進來。申報的銷售額以實際開出的發票為準。', style: _muted),
        ]),
      ),
      if (d.unticked.isNotEmpty) ...[
        const SizedBox(height: 12),
        SectionCard(
          padding: EdgeInsets.zero,
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: Material(type: MaterialType.transparency, child: ExpansionTile(
              key: const Key('report-unticked'),
              title: Text('${d.unticked.length} 筆進貨沒勾「有進項發票」'),
              subtitle: Text('共 ${ntd(d.unticked.fold(0.0, (a, x) => a + x.amount))}。有拿到發票的，到「進貨與庫存」點那一筆打勾。', style: _muted),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              children: [
                for (final x in d.unticked)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      SizedBox(width: 52, child: Text('${x.date.month}/${x.date.day}', style: _muted)),
                      Expanded(child: Text(x.name.isEmpty ? x.category : x.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      Text(ntd(x.amount), style: const TextStyle(fontFeatures: tabular)),
                    ]),
                  ),
              ],
            )),
          ),
        ),
      ],
    ];
  }
}
