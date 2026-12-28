import 'pos_menu_screen.dart';
import 'pos_qr_screen.dart';
import 'pos_setup_screen.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/reservation_models.dart';
import '../data/store_features.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'attendance_hub_screen.dart';
import 'booking_import_screen.dart';
import 'booking_page_screen.dart';
import 'cost_categories_screen.dart';
import 'line_hub_screen.dart';
import 'more_screen.dart' show openApiMenuAction;
import 'onboarding_screen.dart';
import 'payroll_settings_screen.dart';
import 'pl_settings_screen.dart';
import 'reservation_timeline.dart';
import 'reservations_screen.dart';
import 'revenue_lines_screen.dart';
import 'schedule_screen.dart' show scheduleMarkBg;
import 'shift_plan_screen.dart';
import 'staff_screen.dart';
import 'store_hours_screen.dart';
import 'store_info_screen.dart';
import 'store_tablets_screen.dart';
import 'vendor_contacts_screen.dart';

/// 設定（公版，修改清單 #31，老闆 2026-12-06：設定集中一頁）。
/// 原本訂位設定在訂位頁、排班條件在班表頁、營收欄位在營收頁…分散在各處；這裡照「訂位、班表與人事、帳務」列出全部，
/// 點了打開原本那個設定畫面（各頁原本的入口都還在）。只列這個身分能改的。
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

/// 一項設定：圖示、名稱、一句說明、點了做什麼
typedef _Item = (
  String key,
  IconData icon,
  String title,
  String desc,
  Future<void> Function() open
);

class _SettingsScreenState extends State<SettingsScreen> {
  /// 正在讀資料的那一項（訂位設定要先讀訂位設定、排班條件要先讀班表）
  String? _busy;

  Membership get m => widget.membership;
  bool get _owner => m.role == Role.owner;
  Repository get _repo => AppScope.of(context).repo;

  Future<void> _push(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    // 回來之後：留在下方分頁裡的班表、訂位、營收、進貨、總覽重讀（Codex P2）
    markSettingsChanged();
    markOverviewDataChanged();
  }

  /// 先讀資料再打開（讀的時候那一列轉圈，讀不到說原因）
  Future<void> _load<T>(String key, Future<T> Function() load,
      Future<void> Function(T v) then) async {
    if (_busy != null) return;
    setState(() => _busy = key);
    try {
      final v = await load();
      if (!mounted) return;
      setState(() => _busy = null);
      await then(v);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = null);
      showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 要有訂位設定才能打開的；還沒設好 → 老闆帶去開店設定的訂位那一步（店長不能設第一次）
  Future<void> _withBooking(
          String key, Widget Function(ReservationSettings rs) page) =>
      _load(
        key,
        () => _repo.reservationSettings(m.storeId),
        (ReservationSettings? rs) async {
          if (rs != null) return _push(page(rs));
          if (_owner) return _push(OnboardingScreen(membership: m, initialStep: 1));
          showMessage(context, '還沒設定線上訂位，第一次要老闆來設', error: true);
        },
      );

  List<(String, List<_Item>)> _groups() {
    final features = StoreFeatures.ofStore(m.storeId);
    final mgr = m.isManager;
    // 照老闆開的那一塊：關掉的店長，設定裡也不列（原本只看是不是店長，關了「訂位」還進得去匯出訂位；GPT 複驗 RP26B）
    bool may(String area) => m.sees(area) && m.inArea(area)!.isManager;
    final booking = may('reservations'); // 點單店也是這一塊
    return [
      (
        '店家',
        [
          if (mgr)
            (
              'store',
              Icons.storefront_outlined,
              '店家資料',
              AppScope.of(context).isPosMode(m.storeId) ? '店名、地址、電話、抬頭' : '店名、地址、電話、訂位網址、抬頭',
              () => _push(StoreInfoScreen(membership: m))
            ),
          // 修改清單 #37（ops 0215，只在公版）：營業時間與公休設一次，訂位和排班一起用；老闆、店長能改（ops 0374）
          // ops 0253 起兩家店也有（老闆 2026-12-12）
          if (mgr)
            (
              'hours',
              Icons.door_front_door_outlined,
              '營業時間與公休',
              AppScope.of(context).isPosMode(m.storeId) ? '套用至掃碼點餐與排班' : '公休日套用至訂位與排班',
              () => _load(
                    'hours',
                    () => _repo.storeHours(m.storeId),
                    (h) => h == null
                        ? Future<void>.sync(() => showMessage(context, '現在讀不到營業時間的設定，請稍後再試', error: true))
                        : _push(StoreHoursScreen(membership: m, hours: h)),
                  )
            ),
          // 店裡平板用的公用帳號，不用 Email（老闆 2026-12-28，ops 0384；只有公版，兩家店用自己的公用帳號）
          if (_owner && AppConfig.selfSignup)
            (
              'tablets',
              Icons.tablet_mac_outlined,
              '店裡的平板',
              AppScope.of(context).isPosMode(m.storeId) ? '打卡、點單、庫存大家一起用，不用 Email' : '打卡、訂位、庫存大家一起用，不用 Email',
              () => _push(StoreTabletsScreen(membership: m))
            ),
        ]
      ),
      // 早餐店、小吃店放點單：這一段換成點單（ops 0278，老闆 2026-12-16）
      if (AppScope.of(context).isPosMode(m.storeId))
        (
          '點單',
          [
            if (m.sees('reservations'))
            (
              'posMenu',
              Icons.restaurant_menu,
              '菜單',
              booking ? '分類、餐點、價錢、加料這類選項' : '看菜單、標賣完',
              () => _push(PosMenuScreen(membership: m))
            ),
            if (booking)
              (
                'posCounter',
                Icons.point_of_sale_outlined,
                '點單設定',
                '先收後做或先做後收、收哪些錢、一滑結帳',
                () => _push(PosCounterSettingsScreen(membership: m))
              ),
            if (booking)
              (
                'posQr',
                Icons.qr_code_2,
                '掃碼點餐',
                '打開客人掃碼點餐、暫停、外帶網址、桌子 QR',
                () => _push(PosQrScreen(membership: m))
              ),
          ]
        )
      else
      (
        '訂位',
        [
          if (booking)
            (
              'booking',
              Icons.tune,
              '訂位設定',
              '時段、每天名額、暫停線上訂位',
              () => _withBooking(
                  'booking',
                  (rs) =>
                      ReservationSettingsScreen(membership: m, settings: rs))
            ),
          if (booking)
            (
              'bookingPage',
              Icons.palette_outlined,
              '訂位頁的樣子',
              '配色、logo、封面照、介紹、低消',
              () => _withBooking('bookingPage',
                  (rs) => BookingPageScreen(membership: m, settings: rs))
            ),
          if (booking)
            (
              'tables',
              Icons.table_restaurant_outlined,
              '桌位',
              '新增、刪除桌號，某一天加開或不開',
              () => _push(ReservationTablesScreen(
                  storeId: m.storeId, storeName: m.storeName))
            ),
          if (booking)
            (
              'bookingImport',
              Icons.import_export,
              '匯入、匯出訂位',
              '從舊系統搬未來的訂位；全部訂位下載成 Excel',
              () => _withBooking(
                  'bookingImport', (_) => BookingImportScreen(membership: m))
            ),
        ]
      ),
      (
          '班表與人事',
          [
            // 員工（老闆 2026-12-12：設定集中一頁）：新增員工、正職兼職、App 帳號、打卡密碼、薪資都在這裡
            if (m.sees('staff'))
              (
                'staff',
                Icons.badge_outlined,
                '員工',
                '新增員工、App 帳號、打卡密碼${_owner ? '、薪資、權限' : ''}', // 店長不一定看得到薪資，權限只有老闆能調
                () => _push(StaffScreen(membership: m.inArea('staff')!))
              ),
            if (may('schedule') && features.schedule)
              (
                'rules',
                Icons.event_note_outlined,
                '排班條件',
                '每天要幾個人、每個人休幾天、哪幾天不能排',
                () => _load(
                        'rules', () => _repo.shiftMonth(m.storeId, bizMonth()),
                        (ShiftMonth d) {
                      return _push(ShiftRulesScreen(
                          membership: m,
                          month: d.month,
                          people: d.people,
                          options: d.options));
                    })
              ),
            if (may('schedule') && features.schedule)
              (
                'marks',
                Icons.schedule_outlined,
                '班別與上班時間',
                '有哪些班、幾點到幾點',
                () => _push(ShiftMarkOptionsScreen(
                    membership: m, markBg: scheduleMarkBg))
              ),
            // 薪資設定（老闆 2026-12-12：原本要打開某個月的薪資才改得到）
            if (_owner)
              (
                'payroll',
                Icons.request_quote_outlined,
                '薪資設定',
                '加班費算法',
                () => _push(PayrollSettingsScreen(membership: m))
              ),
            if (may('attendance'))
              (
                'attendance',
                Icons.fingerprint,
                '打卡',
                '平板打卡、寬限幾分鐘、補登規則',
                () => _push(AttendanceHubScreen(membership: m))
              ),
          ]
        ),
      (
        '帳務',
        [
          if (_owner && !features.excelSynced)
            (
              'revenueLines',
              Icons.payments_outlined,
              '收款方式與營收分類',
              '現金、刷卡、行動支付；飲料、餐點怎麼分',
              () => _push(RevenueLinesScreen(membership: m))
            ),
          if (_owner && !features.excelSynced)
            (
              'cats',
              Icons.category_outlined,
              '進貨類別',
              '進貨分成哪幾類、算不算成本率',
              () => _push(CostCategoriesScreen(membership: m))
            ),
          // 廠商名稱（合併寫法）收進廠商資料：每一家的「也叫做」，進階設定在廠商資料最下面（重測 12/10）
          if (may('purchases'))
            (
              'vendors',
              Icons.contacts_outlined,
              '廠商資料',
              '聯絡方式、匯款帳號、幾號付款、同一家的不同寫法',
              () => _push(VendorContactsScreen(membership: m))
            ),
          if (_owner)
            (
              'pl',
              Icons.account_balance_outlined,
              '損益設定',
              features.excelSynced
                  ? '會計科目、刷卡手續費率、每月固定支出'
                  : AppConfig.selfSignup ? '營業稅、會計科目' : '會計科目、每月固定支出、營業稅',
              () => _push(PlSettingsScreen(membership: m))
            ),
          // 每月固定支出（掌櫃收費前該做：操作便利性 2，只有公版）：房租、水電、網路、勞健保一頁
          if (_owner && AppConfig.selfSignup)
            (
              'fixed',
              Icons.event_repeat_outlined,
              '每月固定支出',
              '房租、水電、網路與勞健保公司負擔',
              () => _push(PlSettingsScreen(membership: m, fixedCosts: true))
            ),
        ]
      ),
      (
        '通知',
        [
          // LINE 集中一頁（老闆 2026-12-12）：官方帳號、群組、要發哪些通知、私訊助理
          if (mgr)
            (
              'line',
              Icons.forum_outlined,
              'LINE',
              _owner
                  ? (features.excelSynced ? '綁定店裡的 LINE 群組、重要交接、私訊助理' : '綁定店裡的 LINE 群組、要發哪些通知、私訊助理')
                  : '綁定我的 LINE 私訊助理',
              () => _push(LineHubScreen(membership: m))
            ),
        ]
      ),
      // 早餐店、飲料店的 ⋯ 不列開放平台，要接外面的系統從這裡進（老闆 2026-12-22）
      if (AppScope.of(context).isPosMode(m.storeId))
        (
          '進階',
          [
            if (openApiMenuAction(context, AppScope.of(context), m) case final open?)
              ('openApi', Icons.hub_outlined, '開放平台', '接外面的會計、報表系統', () => open()),
          ]
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final groups = [
      for (final g in _groups())
        if (g.$2.isNotEmpty) g
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: groups.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('這個身分沒有可以改的設定，要改請找老闆。',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.muted, height: 1.5)),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                  for (final (title, items) in groups) ...[
                    SettingsGroupTitle(title),
                    SectionCard(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(children: [
                        for (final (i, it) in items.indexed) ...[
                          if (i > 0)
                            Divider(
                                height: 1, indent: 56, color: AppColors.line),
                          SettingsTile(
                            key: Key('set-${it.$1}'),
                            icon: it.$2,
                            title: it.$3,
                            subtitle: it.$4,
                            busy: _busy == it.$1,
                            onTap: _busy == null ? it.$5 : null,
                          ),
                        ],
                      ]),
                    ),
                  ],
                ]),
    );
  }
}

/// 一組設定的小標題（設定、更多共用）
class SettingsGroupTitle extends StatelessWidget {
  const SettingsGroupTitle(this.title, {super.key, this.note});
  final String title;
  final String? note;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(
            header: true,
            child: Text(title,
                style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.small,
                    fontWeight: AppFont.label)),
          ),
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(note!,
                style: TextStyle(
                    color: AppColors.muted,
                    fontSize: AppType.caption,
                    height: 1.5)),
          ],
        ]),
      );
}

/// 一列可以點的項目：圖示、名稱、說明、箭頭；[extra] 放在說明下面（例：誰能用、費用）。
/// [onTap] 是 null 時整列變淡、不能點（[busy] 時轉圈）。
class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.extra,
    this.onTap,
    this.busy = false,
    this.danger = false,
    this.trailing,
  });
  final IconData icon;
  final String title;
  final String? subtitle;
  final List<String>? extra;
  final VoidCallback? onTap;
  final bool busy;
  final bool danger;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null || busy;
    final color = danger ? AppColors.bad : AppColors.primary;
    // 每一列自己一個讀螢幕的單位（第四份報告 Q31：正職的「進階功能」都不能點，讀螢幕軟體把整張卡片念成一長串）
    return Semantics(
      container: true,
      enabled: enabled,
      child: Opacity(
      opacity: enabled ? 1 : 0.55,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
            child: Row(children: [
              Icon(icon, color: color, size: 24),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: TextStyle(
                              fontSize: AppType.body,
                              fontWeight: AppFont.label,
                              color: danger ? AppColors.bad : null)),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(subtitle!,
                            style: TextStyle(
                                color: AppColors.muted,
                                fontSize: AppType.small,
                                height: 1.45)),
                      ],
                      for (final e in extra ?? const <String>[]) ...[
                        const SizedBox(height: 3),
                        Text(e,
                            style: TextStyle(
                                color: AppColors.muted,
                                fontSize: AppType.caption,
                                height: 1.5)),
                      ],
                    ]),
              ),
              const SizedBox(width: 8),
              busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : trailing ??
                      Icon(Icons.chevron_right, color: AppColors.muted),
            ]),
          ),
        ),
      ),
    ),
    );
  }
}
