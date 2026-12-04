import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../services/export_xlsx.dart';
import '../services/pl_export.dart' as pl;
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

  /// 進貨明細：最近 24 個月（含這個月）
  Future<String> _exportPurchases() async {
    final repo = AppScope.of(context).repo;
    final now = DateTime.now();
    final months = [
      for (var i = 23; i >= 0; i--) DateTime(now.year, now.month - i)
    ];
    final lists = await Future.wait(
        [for (final m in months) repo.monthPurchases(_m.storeId, m)]);
    final rows = [for (final l in lists) ...l];
    if (rows.isEmpty) return '最近兩年還沒有進貨可以匯出';
    final cats = await repo.costCategories();
    final names = {
      for (final c in categoriesOfStore(cats, _m.storeId, _m.storeName))
        c.code: c.name
    };
    final name = purchasesXlsxName(_m.storeName);
    final r = await pl.saveFile(
        buildPurchasesXlsx(rows, (code) => names[code] ?? code),
        name,
        exportXlsxMime);
    return r == 'downloaded'
        ? '已下載 $name（${rows.length} 筆）'
        : '已匯出 ${rows.length} 筆';
  }

  /// 班表：最近 12 個月（含這個月）
  Future<String> _exportShifts() async {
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
    if (used.isEmpty) return '最近一年還沒有排過班';
    final name = shiftsXlsxName(_m.storeName);
    final r = await pl.saveFile(buildShiftsXlsx(used), name, exportXlsxMime);
    return r == 'downloaded'
        ? '已下載 $name（${used.length} 個月）'
        : '已匯出 ${used.length} 個月';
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
            Text('店裡的資料隨時都可以匯出成 Excel，帶走、備份或交給會計都可以。試用結束、只能看的時候也照樣能匯出。',
                style: TextStyle(color: AppColors.muted, height: 1.5)),
            const SizedBox(height: 12),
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
                      const _Where('薪資表', '班表 → 薪資 → 匯出薪資表（每個月一份）'),
                      const _Where(
                          '打卡紀錄', '班表 → 打卡 → 出勤管理 → 匯出 CSV（依法要保存 5 年）'),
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
