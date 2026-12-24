import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/purchase_items_math.dart';
import '../data/repository.dart';
import '../data/store_features.dart';
import '../services/export_bundle.dart';
import '../services/export_xlsx.dart';
import '../services/pl_export.dart' as pl;
import '../services/product_xlsx.dart';
import '../services/reservation_xlsx.dart';
import '../services/revenue_xlsx.dart';
import '../services/staff_xlsx.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'booking_import_screen.dart';
import 'product_import_screen.dart';
import 'revenue_import_screen.dart';
import 'staff_import_screen.dart';

/// 匯出資料（公版；交辦任務 BILLING-01、條款第 7 條，2026-12-04）：店家的主要資料都從這裡匯出。
/// 原本 7 種匯出散在各頁（Gemini 實測以為只有營收、損益），這一頁全部列出來；
/// 進貨明細、班表是這次新增的，直接在這裡下載；其他點了到那一頁按「匯出」。
/// 老闆、店長（照各自看得到的資料；店長看不到損益、自己的薪資）
class ExportCenterScreen extends StatefulWidget {
  const ExportCenterScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<ExportCenterScreen> createState() => _ExportCenterScreenState();
}

class _ExportCenterScreenState extends State<ExportCenterScreen> {
  String? _busy; // 正在匯出哪一項

  Membership get _m => widget.membership;
  bool get _owner => _m.role == Role.owner;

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
    final rows = await repo.purchasesForExport(_m.storeId, DateTime(now.year, now.month - 23));
    if (rows.isEmpty) return null;
    final cats = await repo.costCategories();
    final names = {
      for (final c in categoriesOfStore(cats, _m.storeId, _m.storeName))
        c.code: c.name
    };
    return _File(purchasesXlsxName(_m.storeName),
        buildPurchasesXlsx(rows, (code) => names[code] ?? code), '${rows.length} 筆');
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

  /// 品項、最後盤點量、進貨單價（成本價只有老闆的檔案有）
  Future<_File?> _productsFile() async {
    final repo = AppScope.of(context).repo;
    final r = await Future.wait<dynamic>([
      repo.products(_m.storeId),
      repo.stockLastCounts(_m.storeId),
      _owner ? repo.productCosts(_m.storeId) : Future.value(null),
      repo.purchaseQuoteLines(_m.storeId),
      repo.purchaseQuoteEdits(_m.storeId),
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
      ('每日營收', _revenueFile),
      ('進貨明細（最近兩年）', _purchasesFile),
      ('品項、最後盤點量、進貨單價', _productsFile),
      if (!posStoreOf(context)) ('全部訂位', _reservationsFile),
      ('班表（最近一年）', _shiftsFile),
      ('員工名冊', _staffFile),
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
            if (_owner) '損益表：總覽 → 本月損益 → 匯出損益表',
            '薪資表：班表 → 打卡・薪資（還沒開打卡的店叫「薪資」）→ ○ 月薪資 → 匯出薪資表',
            '打卡紀錄：班表 → 打卡・薪資 → 出勤管理 → 匯出 CSV',
          ],
        ));
    final r = await pl.saveFile(zip, name, exportZipMime);
    final failed = skipped.where((s) => s.contains('讀取失敗')).length;
    final head = r == 'downloaded' ? '已下載 $name（${files.length} 個檔案）' : '已匯出 ${files.length} 個檔案';
    return failed == 0 ? head : '$head；有 $failed 種讀取失敗沒放進去，壓縮檔裡的「說明」有寫';
  }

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
            Text('下面六種一次下載，損益表、薪資表、打卡紀錄是每個月一份，照舊在各自那一頁匯出。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
            const SizedBox(height: 16),
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                row('rev', Icons.payments_outlined, '每日營收',
                    '每天的收款、分類、來客；另有每月合計',
                    onTap: () => _open(RevenueImportScreen(membership: _m))),
                row('pur', Icons.receipt_long_outlined, '進貨明細',
                    '最近兩年每一筆進貨（日期、類別、廠商、金額、付款方式）',
                    download: true, onTap: () => _run('pur', _exportPurchases)),
                row('prod', Icons.inventory_2_outlined, '品項、最後盤點量、進貨單價',
                    '庫存品項和最近的進貨單價',
                    onTap: () => _open(ProductImportScreen(membership: _m))),
                if (!posStoreOf(context))
                  row('res', Icons.event_seat_outlined, '全部訂位', '每一組訂位（含已取消、未到）',
                      onTap: () => _open(BookingImportScreen(membership: _m))),
                row('shift', Icons.calendar_month_outlined, '班表',
                    '最近一年每個月的班表，一個月一頁',
                    download: true, onTap: () => _run('shift', _exportShifts)),
                row('staff', Icons.badge_outlined, '員工名冊',
                    '姓名、到職日、計薪方式與薪資（身分證、銀行帳號不匯出）',
                    onTap: () => _open(StaffImportScreen(
                        storeId: _m.storeId, storeName: _m.storeName))),
              ]),
            ),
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
                      if (_owner)
                        const _Where('損益表', '總覽 → 本月損益 → 匯出損益表（每個月一份）'),
                      const _Where('薪資表', '班表 → 打卡・薪資（還沒開打卡的店叫「薪資」）→ ○ 月薪資 → 匯出薪資表（每個月一份）'),
                      const _Where(
                          '打卡紀錄', '班表 → 打卡・薪資 → 出勤管理 → 匯出 CSV（依法要保存 5 年）'),
                    ]),
              ),
            ),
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
              width: 72,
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
