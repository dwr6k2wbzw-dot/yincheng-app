/// 晚一點才載入的畫面（老闆 2026-12-28「掌燈跟兩間店的載入速度還有辦法加快嗎」）。
///
/// 原本打開 App 要先讀完全部畫面的程式才看得到東西；現在只先讀登入、主畫面、總覽，其他畫面分成三塊
/// （`later_desk.dart` 前台、`later_pos.dart` 點單、`later_rest.dart` 其他），主畫面出來之後在背景讀好（[warmUp]）。
///
/// **一打開就會用到的檔案（main、主畫面、總覽、登入頁、標題列的按鈕）要開別的畫面，一律走這裡**：
/// `import '../later.dart' as later;` → `later.payablesScreen(membership: m)`。直接 import 那個畫面，會把它整份拉回
/// 一打開就要讀的那一塊，`test/later_test.dart` 會擋。
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'config.dart';
import 'data/attendance_models.dart' show KioskMine;
import 'data/cloud_links.dart' show CloudReturn;
import 'data/models.dart';
import 'data/open_api.dart' show OpenApiClient;
import 'data/pl_statement.dart' show AccountStatement;
import 'later_desk.dart' deferred as desk;
import 'later_pos.dart' deferred as pos;
import 'later_rest.dart' deferred as rest;
import 'services/app_update.dart';
import 'services/pl_export.dart' show ProfitStatement;
import 'theme.dart';
import 'widgets/common.dart' show showMessage;
import 'widgets/retry_online.dart';

/// 一塊晚一點才載入的程式
class LaterPart {
  LaterPart(this._load);
  final Future<void> Function() _load;
  Future<void>? _loading;
  bool _ready = false;
  bool get ready => _ready;

  /// 載入（載過、正在載入的不會重來）；失敗會丟錯，可以再叫一次
  Future<void> load() => _ready
      ? Future.value()
      : _loading ??= _load().then((_) => _ready = true).whenComplete(() => _loading = null);
}

final deskPart = LaterPart(() => desk.loadLibrary());
final posPart = LaterPart(() => pos.loadLibrary());
final restPart = LaterPart(() => rest.loadLibrary());

/// 主畫面出來之後，在背景一塊一塊讀好：點分頁、開選單的時候就不用等。
/// 中間隔一下，不要連著卡住畫面；讀不到不管，真的打開那一頁時會再讀一次
Future<void> warmUp({bool withPos = false}) async {
  for (final p in [deskPart, restPart, if (AppConfig.selfSignup && withPos) posPart]) {
    if (p.ready) continue;
    await Future<void>.delayed(const Duration(milliseconds: 400));
    try {
      await p.load();
    } catch (_) {}
  }
}

/// 全部載入（測試用：test/flutter_test_config.dart 先叫好，測試裡的畫面就跟以前一樣馬上出來）
Future<void> loadAll() => Future.wait([deskPart.load(), posPart.load(), restPart.load()]);

/// 還沒載入好先轉圈（通常不到一秒），載入好就換成那一頁
class LaterPage extends StatefulWidget {
  const LaterPage(this.part, this.page, {super.key, this.inside = false});
  final LaterPart part;
  final Widget Function() page;

  /// 放在別的畫面裡（下方分頁、總覽的卡片）：不要自己的標題列
  final bool inside;

  @override
  State<LaterPage> createState() => _LaterPageState();
}

class _LaterPageState extends State<LaterPage> {
  bool _failed = false;
  bool _newVersion = false; // 沒載入成功，是因為開著的時候上了新版、這一版的檔案已經不在了

  @override
  void initState() {
    super.initState();
    if (!widget.part.ready) _load();
  }

  Future<void> _load() async {
    try {
      await widget.part.load();
      if (mounted) setState(() {});
    } catch (_) {
      final newer = await checkAppUpdate(fresh: true);
      if (!mounted) return;
      setState(() {
        _failed = true;
        _newVersion = newer;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.part.ready) return widget.page();
    void again() {
      setState(() => _failed = false);
      _load();
    }

    Widget body = Center(
      child: !_failed
          ? const CircularProgressIndicator()
          : Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(_newVersion ? 'App 有新版，換成新版就能打開這一頁' : '這一頁沒有載入成功，請檢查網路後再試一次',
                    textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: AppType.body)),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _newVersion ? reloadApp : again,
                  child: Text(_newVersion ? '換成新版' : '再試一次'),
                ),
              ]),
            ),
    );
    if (_failed && !_newVersion) body = RetryOnline(onRetry: again, child: body);
    return widget.inside ? body : Scaffold(appBar: AppBar(), body: body);
  }
}

Widget _rest(Widget Function() page, {Key? key, bool inside = false}) => LaterPage(restPart, page, key: key, inside: inside);

// ── 前台：訂位、打卡、交接 ──

Widget reservationsScreen(
        {Key? key, required Membership membership, DateTime? initialDay, bool embedded = false, bool labeled = AppConfig.selfSignup}) =>
    LaterPage(deskPart,
        () => desk.ReservationsScreen(membership: membership, initialDay: initialDay, embedded: embedded, labeled: labeled),
        key: key, inside: embedded);

Widget handoverScreen({Key? key, required Membership membership, int initialTab = 0, bool embedded = false}) => LaterPage(
    deskPart, () => desk.HandoverScreen(membership: membership, initialTab: initialTab, embedded: embedded),
    key: key, inside: embedded);

Widget pinPunchScreen({Key? key, required KioskMine kiosk}) =>
    LaterPage(deskPart, () => desk.PinPunchScreen(kiosk: kiosk), key: key, inside: true);

Widget pairedKioskView({Key? key, required KioskMine kiosk}) =>
    LaterPage(deskPart, () => desk.PairedKioskView(kiosk: kiosk), key: key);

Widget kioskPairScreen({String? prefill, bool auto = false}) =>
    LaterPage(deskPart, () => desk.KioskPairScreen(prefill: prefill, auto: auto));

/// 平板上按「退出」：輸入老闆的退出密碼
Future<void> exitTablet(BuildContext context) async {
  try {
    await deskPart.load();
  } catch (_) {
    if (context.mounted) showMessage(context, '沒有載入成功，請檢查網路後再試一次', error: true);
    return;
  }
  if (context.mounted) await desk.exitTablet(context);
}

Widget kioskScreen() => LaterPage(deskPart, () => desk.KioskScreen());

// ── 點單 ──

Widget posScreen({Key? key, required Membership membership}) =>
    LaterPage(posPart, () => pos.PosScreen(membership: membership), key: key, inside: true);

Widget posSalesScreen({required Membership membership, DateTime? month}) =>
    LaterPage(posPart, () => pos.PosSalesScreen(membership: membership, month: month));

// ── 其他分頁 ──

Widget revenueScreen(
        {Key? key, required Membership membership, DateTime? initialMonth, ValueChanged<DateTime>? onMonthChanged}) =>
    _rest(() => rest.RevenueScreen(membership: membership, initialMonth: initialMonth, onMonthChanged: onMonthChanged),
        key: key, inside: true);

Widget storeLedgerScreen({Key? key, required Membership membership, Membership? payroll, bool splitPayroll = false}) =>
    _rest(() => rest.StoreLedgerScreen(membership: membership, payroll: payroll, splitPayroll: splitPayroll),
        key: key, inside: true);

Widget ledgerScreen(
        {Key? key, required Membership membership, required ValueNotifier<String> segment, List<String>? segments}) =>
    _rest(() => rest.LedgerScreen(membership: membership, segment: segment, segments: segments), key: key, inside: true);

Widget stockCountsScreen({Key? key, required Membership membership}) =>
    _rest(() => rest.StockCountsScreen(membership: membership), key: key, inside: true);

Widget scheduleScreen({Key? key, required Membership membership, Membership? attendanceMembership}) =>
    _rest(() => rest.ScheduleScreen(membership: membership, attendanceMembership: attendanceMembership), key: key, inside: true);

/// 總覽最上面的「新手待辦」卡片：還沒載入好先不佔位置
Widget startTodoCard({Key? key, required Membership membership}) =>
    _LaterCard(restPart, () => rest.StartTodoCard(membership: membership), key: key);

// ── 選單、通知、推播打開的頁面 ──

Widget accountScreen({required Membership membership}) => _rest(() => rest.AccountScreen(membership: membership));

Widget addBranchScreen({required Membership membership}) => _rest(() => rest.AddBranchScreen(membership: membership));

Widget aiConsentScreen({required String authorizationId}) =>
    _rest(() => rest.AiConsentScreen(authorizationId: authorizationId));

Widget aiHubScreen({required Membership membership}) => _rest(() => rest.AiHubScreen(membership: membership));

Widget attendanceHubScreen({required Membership membership}) => _rest(() => rest.AttendanceHubScreen(membership: membership));

Widget attendanceInboxScreen({required Membership membership}) =>
    _rest(() => rest.AttendanceInboxScreen(membership: membership));

Widget attendanceSettingsScreen({required Membership membership}) =>
    _rest(() => rest.AttendanceSettingsScreen(membership: membership));

Widget changePasswordScreen({bool forced = false, bool recovery = false, VoidCallback? onDone}) =>
    _rest(() => rest.ChangePasswordScreen(forced: forced, recovery: recovery, onDone: onDone));

Widget cloudLinksScreen({required Membership membership, CloudReturn? notice}) =>
    _rest(() => rest.CloudLinksScreen(membership: membership, notice: notice));

Widget communityScreen({required Membership membership, String? push}) =>
    _rest(() => rest.CommunityScreen(membership: membership, push: push));

Widget costCategoriesScreen({required Membership membership}) =>
    _rest(() => rest.CostCategoriesScreen(membership: membership));

Widget exportCenterScreen({required Membership membership}) => _rest(() => rest.ExportCenterScreen(membership: membership));

Widget helpScreen({required Membership membership}) => _rest(() => rest.HelpScreen(membership: membership));

Widget homeIconScreen({required Membership membership}) => _rest(() => rest.HomeIconScreen(membership: membership));

Widget myPayslipsScreen({required Membership membership}) => _rest(() => rest.MyPayslipsScreen(membership: membership));

Widget noStoreView({required VoidCallback onEnterCode}) => _rest(() => rest.NoStoreView(onEnterCode: onEnterCode));

Widget notificationsScreen({required Membership membership}) =>
    _rest(() => rest.NotificationsScreen(membership: membership));

Widget openApiScreen({required Membership membership, OpenApiClient? client}) =>
    _rest(() => rest.OpenApiScreen(membership: membership, client: client));

Widget payablesScreen({required Membership membership}) => _rest(() => rest.PayablesScreen(membership: membership));

Widget plSettingsScreen({required Membership membership, bool fixedCosts = false, DateTime? month}) =>
    _rest(() => rest.PlSettingsScreen(membership: membership, fixedCosts: fixedCosts, month: month));

Widget planScreen({required Membership membership}) => _rest(() => rest.PlanScreen(membership: membership));

Widget revenueLinesScreen({required Membership membership}) => _rest(() => rest.RevenueLinesScreen(membership: membership));

Widget settingsScreen({required Membership membership}) => _rest(() => rest.SettingsScreen(membership: membership));

Widget staffScreen({required Membership membership}) => _rest(() => rest.StaffScreen(membership: membership));

Widget startTodoScreen({required Membership membership}) => _rest(() => rest.StartTodoScreen(membership: membership));

Widget storeDocAskScreen({required Membership membership, String? screen}) =>
    _rest(() => rest.StoreDocAskScreen(membership: membership, assistant: true, screen: screen));

Widget storeDocsScreen({required Membership membership}) => _rest(() => rest.StoreDocsScreen(membership: membership));

Widget storeLineScreen({required Membership membership}) => _rest(() => rest.StoreLineScreen(membership: membership));

Widget storeOwnerScreen({required Membership membership}) => _rest(() => rest.StoreOwnerScreen(membership: membership));

/// 總覽的「匯出」：做成 Excel
Future<Uint8List> profitXlsx(ProfitStatement p) => restPart.load().then((_) => rest.buildProfitXlsx(p));

Future<Uint8List> accountPlXlsx(AccountStatement p) => restPart.load().then((_) => rest.buildAccountPlXlsx(p));

/// 總覽裡的一張卡片：載入好才出現，載入不到就不放（不擋總覽）
class _LaterCard extends StatefulWidget {
  const _LaterCard(this.part, this.card, {super.key});
  final LaterPart part;
  final Widget Function() card;
  @override
  State<_LaterCard> createState() => _LaterCardState();
}

class _LaterCardState extends State<_LaterCard> {
  @override
  void initState() {
    super.initState();
    if (!widget.part.ready) {
      widget.part.load().then((_) {
        if (mounted) setState(() {});
      }, onError: (_) {});
    }
  }

  @override
  Widget build(BuildContext context) => widget.part.ready ? widget.card() : const SizedBox.shrink();
}
