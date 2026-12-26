import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/books_period.dart';
import '../data/models.dart';
import '../data/month_books.dart';
import '../data/pos.dart';
import '../data/purchase_items_math.dart';
import '../data/repository.dart';
import '../data/store_features.dart';
import '../data/tax_period_load.dart';
import '../services/export_bundle.dart';
import '../services/export_xlsx.dart';
import '../services/period_xlsx.dart';
import '../services/pl_export.dart' as pl;
import '../services/product_xlsx.dart';
import '../services/reservation_xlsx.dart';
import '../services/revenue_xlsx.dart';
import '../services/staff_xlsx.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'booking_import_screen.dart';
import 'books_report_screen.dart';
import 'product_import_screen.dart';
import 'revenue_import_screen.dart';
import 'staff_import_screen.dart';

/// 匯出資料（公版；交辦任務 BILLING-01、條款第 7 條，2026-12-04）：店家的主要資料都從這裡匯出。
/// 原本 7 種匯出散在各頁（Gemini 實測以為只有營收、損益），這一頁全部列出來；
/// 進貨明細、帳務（支出、待匯款、廠商）、班表直接在這裡下載；其他點了到那一頁按「匯出」。
/// 老闆、店長（照各自看得到的資料；店長看不到損益、自己的薪資）；帳務打開的人（例：會計）也進得來，
/// 只列營收、進貨、帳務，客人電話、班表、員工名冊不給（A-14）
class ExportCenterScreen extends StatefulWidget {
  const ExportCenterScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<ExportCenterScreen> createState() => _ExportCenterScreenState();
}

class _ExportCenterScreenState extends State<ExportCenterScreen> {
  String? _busy; // 正在匯出哪一項
  bool _filesTax = false; // 這家店要自己申報營業稅（一般營業人）
  bool? _seesPay; // 看不看得到大家的薪資：員工名冊裡有沒有薪水、要不要寫薪資表在哪裡（GPT 驗收 RP26-09）；null＝還沒問到
  bool _payAsked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_payAsked) {
      _payAsked = true;
      final ask = _m.sees('payroll') ? AppScope.of(context).repo.payrollAccess(_m.storeId) : Future.value(false);
      ask.then((v) {
        if (mounted) setState(() => _seesPay = v);
      }, onError: (_) {});
    }
    if (!_owner || _filesTax) return;
    filesSalesTax(AppScope.of(context).repo, _m.storeId).then((v) {
      if (mounted && v) setState(() => _filesTax = true);
    }, onError: (_) {});
  }

  Membership get _m => widget.membership;
  Membership? get _acct => _m.sees('accounts') ? _m.inArea('accounts') : null; // 帳務那一塊的身分
  bool get _owner => _acct?.role == Role.owner;
  /// 看不看得到這一塊的錢：照打開之後的身分（兼職、調酒師也可以被打開；Codex P2）
  bool _money(String area) {
    final m = _m.inArea(area);
    return m != null && _m.sees(area) && AppScope.of(context).canSeeMoney(m, area: area);
  }

  bool get _rev => _money('revenue');
  bool get _pur => _money('purchases');
  /// 廠商資料、零用金照「進貨與成本」：管進貨的老闆、店長才看得到（資料庫 vendor_contacts、app.petty_access）。
  /// 會計、開了帳務的正職讀零用金會被擋下來，原本整份帳務都匯不出來（GPT 複驗 RP26B）
  bool get _vendors => _m.sees('purchases') && _m.inArea('purchases')!.isManager;
  bool get _punches => _m.isManager && _m.sees('attendance') && _m.inArea('attendance')!.isManager;
  String get _ledgerWhat => [if (_owner) '支出、待匯款', if (_vendors) '廠商資料'].join('、');
  /// 損益要營收、進貨都看得到才算得對（同總覽）
  bool get _books => _owner && _rev && _pur;

  Future<void> _run(String key, Future<String> Function() f) async {
    setState(() => _busy = key);
    try {
      final msg = await f();
      if (mounted) showMessage(context, msg);
    } catch (e) {
      if (mounted)
        showMessage(context, '匯出失敗：${friendlyError(e)}', error: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// 進貨明細：最近 24 個月（含這個月）。沒有資料回 null
  Future<_File?> _purchasesFile() async {
    final repo = AppScope.of(context).repo;
    final now = DateTime.now();
    // 一頁一頁讀到完：每個月不管幾筆都會全部匯出（Codex P2：原本每個月最多 2,000 筆，多的會默默不見）
    final data = await repo.purchaseExport(_m.storeId, DateTime(now.year, now.month - 23));
    final count = exportedPurchases(data).length;
    if (count == 0) return null;
    final cats = await repo.costCategories();
    final names = {
      for (final c in categoriesOfStore(cats, _m.storeId, _m.storeName))
        c.code: c.name
    };
    return _File(
        purchasesXlsxName(_m.storeName),
        buildPurchasesXlsx(data, (code) => names[code] ?? code, order: names.keys.toList()),
        '$count 筆');
  }

  /// 帳務（第 6 批 C-33）：最近 24 個月的支出、待匯款（老闆才有），廠商資料、零用金。什麼都沒有回 null
  Future<_File?> _ledgerFile() async {
    final repo = AppScope.of(context).repo, sid = _m.storeId, now = bizMonth();
    final all = [for (var i = 23; i >= 0; i--) DateTime(now.year, now.month - i)];
    final vendors = _vendors ? await repo.vendorContacts(sid) : null; // null＝看不到，沒有那一頁
    final petty = _vendors ? await repo.pettyCash(sid, from: all.first) : null;
    if (!_owner) {
      if ((vendors?.isEmpty ?? true) && !(petty?.used ?? false)) return null;
      return _File(ledgerXlsxName(_m.storeName), buildLedgerXlsx(vendors: vendors, petty: petty), '${vendors?.length ?? 0} 家廠商');
    }
    final r = await Future.wait<dynamic>([repo.firstBooksMonth(sid), repo.recurringExpenseItems(sid), repo.plAccounts(sid)]);
    // 還沒開始用的月份不列（每月固定支出沒寫從哪個月開始的，會往前列到很久以前）
    final since = r[0] as DateTime?, used = [for (final m in all) if (since != null && !m.isBefore(since)) m];
    final months = <LedgerMonth>[];
    for (var i = 0; i < used.length; i += 6) {
      // 一次讀半年，不一口氣送幾十個請求
      final part = used.skip(i).take(6).toList();
      final x = await Future.wait([for (final m in part) (repo.fixedCosts(sid, m), repo.expenseItems(sid, m)).wait]);
      months.addAll([for (final (k, m) in part.indexed) LedgerMonth(m, x[k].$1, x[k].$2)]);
    }
    // 待匯款自己看 24 個月：手動加的款項可能比第一筆營收、進貨還早（Codex P2）
    final payables = await repo.payablesExport(sid, all.first, now);
    if (months.isEmpty && payables.isEmpty && (vendors?.isEmpty ?? true) && !(petty?.used ?? false)) return null;
    return _File(
        ledgerXlsxName(_m.storeName),
        buildLedgerXlsx(
            months: months,
            recurring: r[1] as List<RecurringExpenseItem>,
            accounts: r[2] as List<PlAccount>,
            payables: payables,
            vendors: vendors,
            petty: petty),
        months.isEmpty && payables.isNotEmpty ? '${payables.length} 筆待匯款' : '${months.length} 個月');
  }

  Future<String> _exportLedger() async {
    final f = await _ledgerFile();
    if (f == null) return '還沒有$_ledgerWhat可以匯出';
    final r = await pl.saveFile(f.bytes, f.name, exportXlsxMime);
    return r == 'downloaded' ? '已下載 ${f.name}（${f.count}）' : '已匯出 ${f.count}';
  }

  /// 點單（第 6 批 E-27）：每張單、每一樣、哪樣賣多少。一次最多三個月（尖峰店一個月好幾千張，太多手機會卡住）
  Future<_File?> _posFile(DateTime from, DateTime to) async {
    final repo = AppScope.of(context).repo;
    final r = await Future.wait<dynamic>([repo.posOrdersBetween(_m.storeId, from, to), repo.posMenu(_m.storeId)]);
    final orders = r[0] as List<PosOrder>, menu = r[1] as PosMenu;
    if (orders.isEmpty) return null;
    final cats = {for (final c in menu.categories) c.id: c.name};
    final of = {for (final i in menu.items) i.id: cats[i.categoryId]};
    return _File(posXlsxName(_m.storeName, from, to), buildPosXlsx(orders, from, to, category: (id) => of[id]), '${orders.length} 張單');
  }

  static (DateTime, DateTime) _lastMonths(int n) {
    final t = bizToday();
    return (DateTime(t.year, t.month - n + 1), t);
  }

  Future<void> _exportPos() async {
    final t = bizToday();
    final span = await showModalBottomSheet<(DateTime, DateTime)>(
      context: context,
      useSafeArea: true,
      builder: (c) {
        Widget pick(String key, String label, (DateTime, DateTime) v) => ListTile(
            key: Key('export-pos-$key'), title: Text(label), subtitle: Text('${dateText(v.$1)}～${dateText(v.$2)}'), onTap: () => Navigator.pop(c, v));
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: SheetTitle('要匯出哪一段？')),
            pick('month', '這個月', _lastMonths(1)),
            pick('last', '上個月', (DateTime(t.year, t.month - 1), DateTime(t.year, t.month, 0))),
            pick('three', '最近三個月', _lastMonths(3)),
            ListTile(
              key: const Key('export-pos-custom'),
              title: const Text('自己選'),
              subtitle: const Text('一次最多三個月'),
              onTap: () async {
                final r = await showDateRangePicker(context: c, firstDate: DateTime(t.year - 5), lastDate: t, initialDateRange: DateTimeRange(start: DateTime(t.year, t.month), end: t));
                if (r != null && c.mounted) Navigator.pop(c, (r.start, r.end));
              },
            ),
          ]),
        );
      },
    );
    if (span == null || !mounted) return;
    if (span.$2.difference(span.$1).inDays > 92) return showMessage(context, '一次最多三個月，請分幾次匯出', error: true);
    await _run('pos', () async {
      final f = await _posFile(span.$1, span.$2);
      if (f == null) return '這段時間沒有點單';
      final r = await pl.saveFile(f.bytes, f.name, exportXlsxMime);
      return r == 'downloaded' ? '已下載 ${f.name}（${f.count}）' : '已匯出 ${f.count}';
    });
  }

  /// 打包用的損益表：今年一個月一欄（一月給去年整年），跟「年度報表」同一份
  Future<_File?> _booksFile() async {
    final repo = AppScope.of(context).repo, now = bizMonth(), year = now.month == 1 ? now.year - 1 : now.year;
    final since = await repo.firstBooksMonth(_m.storeId), months = BooksSpan.year.monthsOf(year, now, since: since);
    if (since == null || months.isEmpty) return null;
    final books = await loadMonthBooks(repo, _m.storeId, months);
    final p = PeriodStatement([for (final b in books) b.month],
        [for (final b in books) b.statement(b.summary!, storeId: _m.storeId, storeName: _m.storeName)]);
    return _File(periodXlsxName(_m.storeName, year, BooksSpan.year), buildPeriodXlsx(p, title: '${_m.storeName}　$year 年 損益表'),
        '${p.months.length} 個月');
  }

  Future<String> _exportPurchases() async {
    final f = await _purchasesFile();
    if (f == null) return '最近兩年還沒有進貨可以匯出';
    final r = await pl.saveFile(f.bytes, f.name, exportXlsxMime);
    return r == 'downloaded' ? '已下載 ${f.name}（${f.count}）' : '已匯出 ${f.count}';
  }

  /// 班表：最近 12 個月（含這個月）。沒有排過班回 null
  Future<_File?> _shiftsFile() async {
    final repo = AppScope.of(context).repo;
    final now = DateTime.now();
    final months = [
      for (var i = 11; i >= 0; i--) DateTime(now.year, now.month - i)
    ];
    final all = await Future.wait(
        [for (final m in months) repo.shiftMonth(_m.storeId, m)]);
    final used = [
      for (final s in all)
        if (s.marks.values.any((d) => d.isNotEmpty)) s
    ];
    if (used.isEmpty) return null;
    return _File(shiftsXlsxName(_m.storeName), buildShiftsXlsx(used), '${used.length} 個月');
  }

  Future<String> _exportShifts() async {
    final f = await _shiftsFile();
    if (f == null) return '最近一年還沒有排過班';
    final r = await pl.saveFile(f.bytes, f.name, exportXlsxMime);
    return r == 'downloaded' ? '已下載 ${f.name}（${f.count}）' : '已匯出 ${f.count}';
  }

  // 下面四種跟各自那一頁的「匯出」同一份（同樣的資料、同樣的表格），打包時用

  /// 每日營收：照這家店自己的收款方式、營收分類（讀不到分類就算失敗，不改用舊的固定欄位）
  Future<_File?> _revenueFile() async {
    final repo = AppScope.of(context).repo;
    final lines = await repo.revenueLines(_m.storeId);
    final rows = await repo.allRevenueEntries(_m.storeId);
    if (rows.isEmpty) return null;
    final multi = StoreFeatures.ofStore(_m.storeId).multiLineRevenue;
    return _File(revenueXlsxName(_m.storeName),
        buildRevenueXlsx(rows, multi: multi, lines: lines), '${rows.length} 天');
  }

  /// 品項、最後盤點量、進貨單價（成本價只有老闆的檔案有；「進貨與成本」關掉的店長沒有單價）
  String get _productsWhat => _pur ? '品項、最後盤點量、進貨單價' : '品項、最後盤點量';
  Future<_File?> _productsFile() async {
    final repo = AppScope.of(context).repo;
    final r = await Future.wait<dynamic>([
      repo.products(_m.storeId),
      repo.stockLastCounts(_m.storeId),
      _m.role == Role.owner ? repo.productCosts(_m.storeId) : Future.value(null),
      _pur ? repo.purchaseQuoteLines(_m.storeId) : Future.value(const <QuoteLine>[]),
      _pur ? repo.purchaseQuoteEdits(_m.storeId) : Future.value(const <QuoteEdit>[]),
      repo.costCategories(),
    ]);
    final products = r[0] as List<Product>;
    final quotes = buildQuotes(r[3] as List<QuoteLine>, r[4] as List<QuoteEdit>,
        quoteGroupOf(r[5] as List<CostCategory>));
    if (products.isEmpty && quotes.where((q) => !q.hidden).isEmpty) return null;
    return _File(
        productsXlsxName(_m.storeName),
        buildProductsXlsx(
          products: products,
          lastCounts: r[1] as Map<String, LastCount>,
          costs: r[2] as Map<String, double?>?,
          quotes: quotes,
        ),
        '${products.length} 個品項');
  }

  Future<_File?> _reservationsFile() async {
    final repo = AppScope.of(context).repo;
    final rows = await repo.allReservations(_m.storeId);
    if (rows.isEmpty) return null;
    return _File(reservationsXlsxName(_m.storeName),
        buildReservationsXlsx(_m.storeName, rows, tables: await reservationTableNames(repo, _m.storeId)), '${rows.length} 筆');
  }

  Future<_File?> _staffFile() async {
    final repo = AppScope.of(context).repo;
    final m = await repo.shiftMonth(_m.storeId, DateTime.now());
    if (m.people.isEmpty) return null;
    final dir = await repo.staffDirectory(_m.storeId);
    return _File(staffRosterXlsxName(_m.storeName),
        buildStaffRosterXlsx(m.people, dir), '${m.people.length} 位');
  }

  /// 全部打包下載（修改清單 #12）：一種一種讀（不要一次發太多請求），哪一種失敗就跳過、寫進說明
  Future<String> _exportAll() async {
    final files = <String, Uint8List>{};
    final included = <String>[];
    final skipped = <String>[];
    final parts = <(String, Future<_File?> Function())>[
      if (_rev) ('每日營收', _revenueFile),
      if (_pur) ('進貨明細（最近兩年）', _purchasesFile),
      if (_owner || _vendors) ('$_ledgerWhat${_owner ? '（最近兩年）' : ''}', _ledgerFile),
      if (_books) ('損益表（一個月一欄）', _booksFile),
      if (_m.isManager) ...[
        if (_m.sees('stock')) (_productsWhat, _productsFile),
        if (_m.sees('reservations'))
          if (posStoreOf(context))
            ('點單（最近三個月）', () {
              final (a, b) = _lastMonths(3);
              return _posFile(a, b);
            })
          else
            ('全部訂位', _reservationsFile),
        if (_m.sees('schedule')) ('班表（最近一年）', _shiftsFile),
        if (_m.sees('staff')) ('員工名冊', _staffFile),
      ],
    ];
    for (final (label, f) in parts) {
      try {
        final r = await f();
        if (r == null) {
          skipped.add('$label：還沒有資料');
        } else {
          files[r.name] = r.bytes;
          included.add('$label（${r.count}）：${r.name}');
        }
      } catch (e) {
        skipped.add('$label：讀取失敗（${friendlyError(e)}），請到那一頁單獨匯出');
      }
    }
    if (files.isEmpty) {
      return skipped.any((s) => s.contains('讀取失敗'))
          ? '讀取失敗，請稍後再試'
          : '還沒有任何資料可以匯出';
    }
    final name = exportZipName(_m.storeName);
    final zip = buildExportZip(files,
        readme: exportZipReadme(
          storeName: _m.storeName,
          included: included,
          skipped: skipped,
          elsewhere: [
            if (_books) '以前年度的損益表、營業稅資料：帳務 → 年度報表',
            if (_books) '單月損益表：總覽 → 本月損益 → 匯出損益表',
            if (_seesPay == true) '薪資表：班表 → 打卡・薪資（還沒開打卡的店叫「薪資」）→ ○ 月薪資 → 匯出薪資表',
            if (_punches) '打卡紀錄：班表 → 打卡・薪資 → 出勤管理 → 匯出 CSV',
          ],
        ));
    final r = await pl.saveFile(zip, name, exportZipMime);
    final failed = skipped.where((s) => s.contains('讀取失敗')).length;
    final head = r == 'downloaded' ? '已下載 $name（${files.length} 個檔案）' : '已匯出 ${files.length} 個檔案';
    return failed == 0 ? head : '$head；有 $failed 種讀取失敗沒放進去，壓縮檔裡的「說明」有寫';
  }

  /// 直接下載一份（不是老闆、店長的：那幾頁還有匯入，不給他們進去）
  void _save(String key, String none, Future<_File?> Function() f) => _run(key, () async {
        final x = await f();
        if (x == null) return none;
        final r = await pl.saveFile(x.bytes, x.name, exportXlsxMime);
        return r == 'downloaded' ? '已下載 ${x.name}（${x.count}）' : '已匯出 ${x.count}';
      });

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    Widget row(String key, IconData icon, String title, String sub,
            {VoidCallback? onTap, bool download = false}) =>
        ListTile(
          leading: Icon(icon, color: AppColors.muted),
          title: Text(title),
          subtitle: Text(sub, style: const TextStyle(fontSize: AppType.small)),
          minTileHeight: 64,
          trailing: _busy == key
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(download ? Icons.download_outlined : Icons.chevron_right),
          onTap: _busy != null ? null : onTap,
        );
    final apart = [if (_filesTax) '營業稅', if (_seesPay == true) '薪資表', if (_punches) '打卡紀錄'].join('、');
    return Scaffold(
      appBar: AppBar(title: Text(pageTitle('匯出資料', _m.storeName))),
      body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Text('試用結束或唯讀期間仍可匯出 Excel。',
                style: TextStyle(color: AppColors.muted, height: 1.5)),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const Key('export-all'),
                onPressed: _busy != null ? null : () => _run('all', _exportAll),
                icon: _busy == 'all'
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.folder_zip_outlined),
                label: Text(_busy == 'all' ? '正在打包…' : '全部打包下載（一個壓縮檔）'),
              ),
            ),
            const SizedBox(height: 6),
            Text('下面這些一次下載${apart.isEmpty ? '' : '；$apart另外匯出'}。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
            const SizedBox(height: 16),
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                if (_rev)
                  row('rev', Icons.payments_outlined, '每日營收',
                      '每天的收款、分類、來客；另有每月合計',
                      download: !_m.isManager,
                      onTap: () => _m.isManager
                          ? _open(RevenueImportScreen(membership: _m))
                          : _save('rev', '還沒有營收可以匯出', _revenueFile)),
                if (_pur)
                row('pur', Icons.receipt_long_outlined, '進貨明細',
                    '最近兩年每一筆進貨，有沒有進項發票、成本算在哪個月；另有每月合計',
                    download: true, onTap: () => _run('pur', _exportPurchases)),
                if (_owner || _vendors)
                  row('ledger', Icons.account_balance_wallet_outlined, _ledgerWhat,
                      _owner ? '最近兩年每個月的支出、匯過的款${_vendors ? '，廠商的聯絡方式和帳號' : ''}' : '廠商的聯絡方式、品項和帳號',
                      download: true, onTap: () => _run('ledger', _exportLedger)),
                if (_books)
                  row('books', Icons.summarize_outlined, '損益表', '全年、半年、一季，一個月一欄',
                      onTap: () => _open(BooksReportScreen(membership: _acct!))),
                if (_filesTax && _books)
                  row('tax', Icons.request_quote_outlined, '營業稅', '兩個月一期的銷項、進項，給會計師報稅用',
                      onTap: () => _open(BooksReportScreen(membership: _acct!, tax: true))),
                if (_m.isManager) ...[
                  if (_m.sees('stock'))
                    row('prod', Icons.inventory_2_outlined, _productsWhat,
                        _pur ? '庫存品項和最近的進貨單價' : '庫存品項和最後一次盤點',
                        onTap: () => _open(ProductImportScreen(membership: _m))),
                  if (_m.sees('reservations'))
                    if (posStoreOf(context))
                      row('pos', Icons.receipt_outlined, '點單', '每張單、每一樣、哪樣賣多少；選日期匯出',
                          download: true, onTap: _exportPos)
                    else
                      row('res', Icons.event_seat_outlined, '全部訂位', '每一組訂位（含已取消、未到）',
                          onTap: () => _open(BookingImportScreen(membership: _m))),
                  if (_m.sees('schedule'))
                    row('shift', Icons.calendar_month_outlined, '班表',
                        '最近一年每個月的班表，一個月一頁',
                        download: true, onTap: () => _run('shift', _exportShifts)),
                  if (_m.sees('staff'))
                    row('staff', Icons.badge_outlined, '員工名冊',
                        switch (_seesPay) {
                          true => '姓名、到職日、電話、計薪方式與薪資（身分證、銀行帳號不匯出）',
                          false => '姓名、到職日、電話，不含薪資（身分證、銀行帳號也不匯出）',
                          null => '姓名、到職日、電話',
                        },
                        onTap: () => _open(StaffImportScreen(
                            storeId: _m.storeId, storeName: _m.storeName))),
                ],
              ]),
            ),
            if (_books || _seesPay == true || _punches) ...[
            const SizedBox(height: 16),
            Text('在各自那一頁匯出的',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 6),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_books)
                        const _Where('單月損益表', '總覽 → 本月損益 → 匯出損益表'),
                      if (_seesPay == true)
                        const _Where('薪資表', '班表 → 打卡・薪資（還沒開打卡的店叫「薪資」）→ ○ 月薪資 → 匯出薪資表（每個月一份）'),
                      if (_punches)
                        const _Where(
                            '打卡紀錄', '班表 → 打卡・薪資 → 出勤管理 → 匯出 CSV（依法要保存 5 年）'),
                    ]),
              ),
            ),
            ],
          ]),
    );
  }
}

class _Where extends StatelessWidget {
  const _Where(this.title, this.path);
  final String title, path;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 84,
              child: Text(title,
                  style: const TextStyle(fontWeight: AppFont.label))),
          Expanded(
              child: Text(path,
                  style: TextStyle(color: AppColors.muted, height: 1.45))),
        ]),
      );
}

class _File {
  const _File(this.name, this.bytes, this.count);
  final String name;
  final Uint8List bytes;
  final String count; // 給提示用：「12 筆」「3 個月」
}
