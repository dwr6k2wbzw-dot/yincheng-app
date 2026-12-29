import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/store_hours.dart';
import '../data/subscription.dart' show readOnlyNotice;
import '../later.dart' as later;
import '../services/clock.dart';
import '../services/open_external.dart';
import '../theme.dart';
import '../widgets/copy_text.dart';
import '../widgets/follow_biz_day.dart';
import '../widgets/stale_dialog.dart';
import '../widgets/auto_refresh.dart';
import '../widgets/booking_link_sheet.dart';
import '../widgets/common.dart';
import '../widgets/party_picker.dart';
import '../widgets/content_width_limit.dart';
import '../widgets/reservation_sheet_print.dart';
import '../widgets/scroll_hides_fab.dart';
import '../widgets/unsaved_guard.dart';
import '../widgets/time_picker24.dart';
import 'booked_impact.dart';
import 'booking_assistant_screen.dart';
import 'booking_import_screen.dart';
import 'booking_page_screen.dart';
import 'onboarding_screen.dart';
import 'reservation_floor.dart';
import 'reservation_search_screen.dart';
import 'reservation_timeline.dart';
import 'special_days_screen.dart';
import 'store_hours_screen.dart';
import '../widgets/read_only.dart';
import '../widgets/settings_path.dart';

/// 訂位頁停在別天，這麼久沒有人碰就自己回到今天（老闆 2026-12-26）
const reservationsIdleBack = Duration(minutes: 10);

/// 算「多久沒有人碰」用的時鐘；測試換掉它就不用真的等
@visibleForTesting
DateTime Function() reservationsIdleClock = DateTime.now;

/// 訂位管理（0050，老闆 2026-10-14）：老闆、店長、正職。客人在公開訂位頁訂位，這裡看清單、標到店／未到／取消、新增電話訂位。
class ReservationsScreen extends StatefulWidget {
  const ReservationsScreen({super.key, required this.membership, this.initialDay, this.embedded = false, this.labeled = AppConfig.selfSignup});
  final Membership membership;
  final DateTime? initialDay; // 從小鈴鐺通知點進來：直接看那一天
  /// 公版下方的「訂位」分頁（修改清單 #31）：主畫面已經有標題列，這裡不再放一條
  final bool embedded;
  /// 公版：訂位網址、桌位、匯入匯出、訂位設定改成有字的按鈕，放在日期上面（只有圖示看不懂，修改清單 #31）
  final bool labeled;
  @override
  State<ReservationsScreen> createState() => _ReservationsScreenState();
}

class _ReservationsScreenState extends State<ReservationsScreen> with WidgetsBindingObserver, AutoRefresh, FollowBizDay {
  // 換到別天也算有人在用（_backIfIdle）：讀螢幕軟體、鍵盤按的沒有手指或滑鼠的事件，只看有沒有碰到的話，
  // 放著超過 10 分鐘再按「下一天」會馬上被帶回今天（GPT 複驗 SP30，2026-12-30）
  late DateTime _dayShown = widget.initialDay ?? _today();
  DateTime get _day => _dayShown;
  set _day(DateTime d) {
    _dayShown = d;
    _touch();
  }

  bool _calOpen = false;
  static _ResView _view = _ResView.timeline; // 0061：列表／時間軸／座位圖（記住上次選的；座位圖 2026-11-01）
  List<ReservationTable> _tables = const [];
  bool get _useTimeline => _view == _ResView.timeline && _tables.isNotEmpty; // 沒設定桌位的店只有列表
  bool get _useFloor => _view == _ResView.floor && _tables.isNotEmpty;
  bool get _useList => !_useTimeline && !_useFloor;
  late Future<(ReservationSettings?, List<Reservation>)> _future;
  bool _started = false;

  static DateTime _today() {
    // 營業日：凌晨 6 點前算前一天
    return bizToday(); // 台北時間、凌晨 6 點前算前一天（跟全 App 同一個算法；健檢 2026-11-01）
  }

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;

  /// 前台工作台（公版店裡的公用帳號）：客人電話預設遮住（ZG-08）
  bool get _maskPhone => AppConfig.selfSignup && AppScope.of(context).kiosk?.storeId == _store;
  String _phoneText(String p) => _maskPhone ? maskPhone(p) : phoneLabel(p);
  /// 列表、點開的電話：公版兼職帳號（常放在店裡共用）看已取消的訂位只顯示末 3 碼，
  /// 還有效的照舊完整，才能打給客人（GPT63D-16，老闆 2026-12-15 選「已取消的遮住」）
  bool _hidePhone(Reservation r) => AppConfig.selfSignup && widget.membership.isPartTime && !r.active;
  String _phoneOf(Reservation r) => _hidePhone(r) ? phoneTail(r.phone) : _phoneText(r.phone);

  // 列表／時間軸／座位圖記在這台裝置，下次打開照上次的（ChatGPT 報告 ZG-11，老闆 2026-12-07：店長常用列表，每次都要重切）
  // 公版另外取名字：跟兩家店 App 在同一個網域，不然在示範版切成列表，兩家店也跟著切（程式審查 2026-12-08）
  static const _viewPrefKey = AppConfig.selfSignup ? 'saas_reservations_view' : 'reservations_view';
  static bool _viewPrefLoaded = false;
  Future<void> _loadViewPref() async {
    if (_viewPrefLoaded) return; // 這次打開 App 已經讀過，之後照記憶體裡的
    _viewPrefLoaded = true;
    try {
      final v = (await SharedPreferences.getInstance()).getString(_viewPrefKey);
      final saved = _ResView.values.where((x) => x.name == v).firstOrNull;
      if (saved != null && saved != _view && mounted) setState(() => _view = saved);
    } catch (_) {}
  }

  // 列表上的「現在」時間線（老闆 2026-11-02）：每 30 秒更新一次
  Timer? _clock;
  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_backIfIdle()) return;
      if (mounted && _useList && _day == _today()) setState(() {});
    });
    settingsChanged.addListener(_onSettingsChanged);
    _loadViewPref();
    shownTab.addListener(_onTabShown);
    reservationsChanged.addListener(_onReservationsChanged);
  }

  @override
  void dispose() {
    _clock?.cancel();
    settingsChanged.removeListener(_onSettingsChanged);
    shownTab.removeListener(_onTabShown);
    reservationsChanged.removeListener(_onReservationsChanged);
    super.dispose();
  }

  // 收尾清單 #1（2026-12-07）：客人在線上訂位頁訂了，App 停在訂位頁、或切去總覽再切回來都沒更新。
  // 下方分頁是這一頁才算看得到：切回來就安靜重讀一次（5 秒內剛讀過的不重讀）；
  // 切到別頁時定時重讀先停（原本藏在後面也每分鐘讀，請求白白變多）；看得到時 30 秒讀一次。
  bool get _tabHidden => widget.embedded && shownTab.value != null && shownTab.value != '訂位';

  @override
  bool get autoRefreshPaused => _tabHidden;

  // 公版看得到時 30 秒一次；兩家店照原本每分鐘（老闆 2026-12-08；新訂位另外靠通知鈴鐺馬上重讀）
  @override
  Duration get autoRefreshEvery => Duration(seconds: AppConfig.selfSignup ? 30 : 60);

  void _onTabShown() {
    if (!mounted || !_started || !widget.embedded || shownTab.value != '訂位') return;
    final stale = _staleFromBell;
    _staleFromBell = false;
    if (_backIfIdle()) return; // 已經重讀了
    _touch();
    refreshNow(stale ? Duration.zero : const Duration(seconds: 5));
  }

  // 停在別天沒有人碰，自己回到今天（老闆 2026-12-26：小城外的平板停在前一天，新訂位記錯天、當天的客人也沒按到入座）。
  // 切到別的分頁、鎖著手機的時候不動，切回來那一下才看離開了多久。
  DateTime _touchedAt = reservationsIdleClock();
  void _touch() => _touchedAt = reservationsIdleClock();

  /// 該回今天就回今天（順便重讀）並回 true
  bool _backIfIdle() {
    if (!mounted || !_started || _tabHidden) return false;
    // 上面開著別的頁面、對話框＝有人在做事（填訂位資料時不會碰到這一頁），關掉才開始算
    if (ModalRoute.of(context)?.isCurrent == false) _touch();
    checkBizDay(); // 本來就停在今天、只是過了換日的，安靜換過去就好
    if (_day == _today() || reservationsIdleClock().difference(_touchedAt) < reservationsIdleBack) return false;
    final was = _day;
    _touch();
    _shiftDay(0);
    showMessage(context, '原本停在 ${dateText(was)}，${reservationsIdleBack.inMinutes} 分鐘沒有人碰，已回到今天');
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_tabHidden) {
      if (_backIfIdle()) return; // 已經重讀了
      _touch();
    }
    super.didChangeAppLifecycleState(state);
  }

  /// 通知鈴鐺讀到新的訂位、取消：馬上重讀（看不到的時候等切回來再讀）
  void _onReservationsChanged() {
    if (!mounted || !_started) return;
    if (_tabHidden) {
      _staleFromBell = true;
      return;
    }
    refreshNow();
  }

  bool _staleFromBell = false;

  /// 公版「更多 → 設定」改了訂位設定、桌位回來：重讀（修改清單 #31，Codex P2）
  void _onSettingsChanged() {
    if (mounted && _started) _reload();
  }

  int get _nowMinute {
    final n = taipeiNow();
    return bizMinute(n.hour * 60 + n.minute);
  }

  /// 「現在 14:47」那一條線
  Widget _nowLine(int minute) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 12, 0, 2),
        child: Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: AppColors.bad, borderRadius: BorderRadius.circular(999)),
            child: Text('現在 ${minuteLabel(minute)}',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: AppType.body, fontFeatures: tabular)),
          ),
          Expanded(child: Container(height: 2, color: AppColors.bad.withValues(alpha: 0.8))),
        ]),
      );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _future = _load();
    }
  }

  // 已取消的訂位可以滑掉隱藏（老闆 2026-10-18，0064）：一個人滑掉大家都看不到；資料不刪，可以取消隱藏
  bool _showHidden = false;
  // 滑掉的那一刻先從畫面拿掉（Dismissible 必須馬上離開畫面），資料庫存好後重新讀取
  final Map<String, bool> _hiddenNow = {};
  Future<void> _setHidden(Reservation r, bool hide) async {
    setState(() => _hiddenNow[r.id] = hide);
    try {
      await _repo.updateReservation(r.id, {'hidden_at': hide ? DateTime.now().toUtc().toIso8601String() : null});
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          persist: false, // 有按鈕的提示預設會一直留著（Flutter 3.38 起），幾秒後自己收掉
          duration: const Duration(seconds: 6),
          content: Text(hide ? '已隱藏「${r.name}」這筆已取消的訂位' : '已取消隱藏'),
          action: hide ? SnackBarAction(label: '復原', onPressed: () => _setHidden(r, false)) : null,
        ));
    } catch (e) {
      if (mounted) {
        setState(() => _hiddenNow.remove(r.id));
        showMessage(context, friendlyError(e), error: true);
      }
      return;
    }
    if (!mounted) return;
    _reload();
    // 讀回最新的就不用再記這次按的：原本一直留著，別台取消隱藏了這台還是看不到（GPT CR-BK-30）
    _future.then((_) {
      if (mounted && _hiddenNow[r.id] == hide) setState(() => _hiddenNow.remove(r.id));
    }, onError: (_) {});
  }

  ReservationSpecialDay? _special; // 這天的特殊日期（0052）
  Map<String, GuestStats> _guests = {}; // 熟客紀錄（以電話數字對回）

  int _loadGen = 0; // 換日期很快時，舊的讀取晚回來不能蓋掉現在這天的資料（Codex 審查）
  // 畫面上那份名單是哪一天的（GPT63D-09：切到明天，讀回來以前先看到今天的舊名單掛在明天底下）
  DateTime? _dataDay;
  List<Reservation>? _shown; // 畫面上那份名單（列印用）

  Future<(ReservationSettings?, List<Reservation>)> _load() async {
    final gen = ++_loadGen;
    final day = _day;
    final r = await Future.wait<dynamic>([
      _repo.reservationSettings(_store),
      _repo.reservations(_store, day, day),
      _repo.specialDays(_store, day, day).then<List<ReservationSpecialDay>>((v) => v, onError: (_) => <ReservationSpecialDay>[]),
      _repo.reservationTables(_store).then<List<ReservationTable>>((v) => v, onError: (_) => <ReservationTable>[]),
      _repo.tableDaysOff(_store, day, day).then<List<TableDayOff>>((v) => v, onError: (_) => <TableDayOff>[]),
    ]);
    final list = r[1] as List<Reservation>;
    final special = (r[2] as List<ReservationSpecialDay>).firstOrNull;
    Map<String, GuestStats> guests;
    try {
      guests = await _repo.guestStats(_store, {for (final x in list) if (phoneDigitsOf(x.phone).length >= 8) phoneDigitsOf(x.phone)});
    } catch (_) {
      guests = {}; // 讀不到熟客資料不影響訂位清單
    }
    if (gen == _loadGen) {
      // 只有別天加開的桌不列、這天不開的變停用（ops 0133）
      _tables = tablesForDay(r[3] as List<ReservationTable>, day, {for (final o in r[4] as List<TableDayOff>) o.tableId});
      _special = special;
      _guests = guests;
      _dataDay = day;
    }
    return (r[0] as ReservationSettings?, list);
  }

  void _reload() {
    markRefreshed();
    setState(() {
      _future = _load();
    });
  }

  // 從別的分頁、別的 App 切回來馬上重讀（第四份報告 Q14：在訂位頁訂完切回來，原本要隔 20 秒以上才讀）；
  // 只在切回來那一下讀，不增加平常的請求
  @override
  Duration get resumeMinAge => Duration.zero;

  // 每分鐘安靜重讀（別人新增、取消的訂位自己出現）；換了日期或手動重新整理過，這次的結果就不用
  @override
  Future<void> autoRefresh() async {
    final day = _day;
    final f = _load();
    final gen = _loadGen;
    final v = await f;
    if (!mounted || gen != _loadGen || day != _day) return;
    setState(() => _future = Future.value(v));
  }

  /// 執行並顯示結果；成功回 true
  Future<bool> _run(Future<void> Function() f, String ok, {Future<void> Function()? restoreOver}) async {
    try {
      await f();
      if (!mounted) return true; // 已經離開這個畫面（Codex 審查）
      showMessage(context, ok);
      _reload();
      return true;
    } on ReservationFull catch (full) {
      if (!mounted || restoreOver == null) return false;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('剛剛有人訂走了'),
          content: Text('${full.message}\n還是要恢復訂位嗎？'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('還是要改')),
          ],
        ),
      );
      if (!mounted || confirmed != true) return false;
      return _run(restoreOver, ok);
    } on StaleWrite catch (st) {
      // 打開之後別人改過這筆（GPT CR-BK-01）：沒存，重讀讓畫面換成最新的
      if (mounted) showMessage(context, '${st.message}，已換成最新的，請再確認一次', error: true);
      _reload();
      return false;
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return false;
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
        // 碰一下、滑鼠動一下都算有人在用（_backIfIdle）
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _touch(),
        onPointerHover: (_) => _touch(),
        onPointerSignal: (_) => _touch(),
        child: _page(),
      );

  Widget _page() => FutureBuilder(
        future: _future,
        builder: (context, snap) {
          final settings = snap.data?.$1;
          // 往下捲時浮動按鈕收起來，不蓋住清單右邊的狀態、時間軸（試用報告 2026-12-02）
          return ScrollHidesFab(builder: (_, showFab) => Scaffold(
            appBar: widget.embedded
                ? null
                : AppBar(
                    // 右邊圖示多了列印，手機上放不下就縮小一點，不把店名切掉（兩家店要看得出是哪一家）
                    title: FittedBox(
                        fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(pageTitle('訂位', widget.membership.storeName))),
                    actions: widget.labeled || settings == null
                        ? null
                        : [
                            for (final t in _tools(settings))
                              IconButton(key: t.key, tooltip: t.tooltip, icon: Icon(t.icon), onPressed: t.onTap),
                          ],
                  ),
            floatingActionButton: !showFab || settings == null
                ? null
                : _fabs(settings),
            body: _body(snap),
          ));
        },
      );

  /// 右下角的按鈕（第 5 批 B-06）：今天＝現場客＋新增訂位，別天只有新增訂位。
  /// 原本時間軸、座位圖不管哪一天都是「現場客」，別天按了只跳錯誤，叫人按畫面上沒有的「新增訂位」
  Widget _fabs(ReservationSettings settings) => Row(mainAxisSize: MainAxisSize.min, children: [
        if (_day == _today()) ...[
          ReadOnlyGate(
            label: '現場客',
            child: FloatingActionButton.extended(
              key: const Key('res-walkin'),
              heroTag: 'walkin',
              backgroundColor: AppColors.card,
              foregroundColor: AppColors.primary,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.lg), side: BorderSide(color: AppColors.primary.withValues(alpha: 0.6))),
              onPressed: () => _walkIn(null, null),
              icon: const Icon(Icons.directions_walk),
              label: const Text('現場客'),
            ),
          ),
          const SizedBox(width: 10),
        ],
        ReadOnlyGate(
          label: '新增訂位',
          child: FloatingActionButton.extended(
            key: const Key('res-add'),
            heroTag: 'res-add',
            onPressed: () => _add(settings),
            icon: const Icon(Icons.add),
            label: const Text('新增訂位'),
          ),
        ),
      ]);

  /// 搜尋客人（第 5 批 B-23）：點了哪一筆就跳到那一天、打開那一組
  Future<void> _search() async {
    final r = await Navigator.of(context).push<Reservation>(MaterialPageRoute(
        builder: (_) => ReservationSearchScreen(storeId: _store, today: _today(), phoneOf: _phoneOf)));
    if (r == null || !mounted) return;
    _calOpen = false;
    _day = r.date;
    _reload();
    try {
      final fresh = (await _future).$2.where((x) => x.id == r.id).firstOrNull;
      if (fresh != null && mounted && sameDay(_day, r.date)) await _actions(fresh);
    } catch (_) {} // 讀不到的話畫面上已經有錯誤
  }

  /// 今天先不收網路訂位／恢復（第 5 批 B-24）：過了今天自動恢復，不用進設定。
  /// 店長也能按，按了通知老闆（老闆 2026-12-24 選；ops 0365）
  Future<void> _setTodayOff(bool off) async {
    // 「復原」還在的時候換到別頁也要按得到：不靠這一頁的 context
    final repo = _repo, store = _store, bar = ScaffoldMessenger.of(context), owner = widget.membership.role == Role.owner;
    Future<void> set(bool v) async {
      try {
        final told = await repo.setTodayWebOff(store, v);
        if (bar.mounted) {
          bar
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(
              persist: false,
              duration: const Duration(seconds: 6),
              // 店長按的：老闆沒開手機通知、也沒接 LINE（told＝0），就只有小鈴鐺
              content: Text([v ? '今天先不收網路訂位，明天自動恢復' : '今天恢復收網路訂位', if (!owner) told > 0 ? '已經通知老闆' : '老闆的小鈴鐺看得到'].join('。')),
              action: SnackBarAction(label: '復原', onPressed: () => set(!v)),
            ));
        }
        if (mounted) _reload();
      } catch (e) {
        if (mounted) {
          showMessage(context, friendlyError(e), error: true);
        } else if (bar.mounted) {
          bar.showSnackBar(SnackBar(content: Text(friendlyError(e))));
        }
      }
    }

    await set(off);
  }

  /// 印這天的訂位表（第 6 批 B-29）：畫面上那一份名單。要在按下去的當下就開新頁，瀏覽器才不會擋
  void _print() {
    final list = _shown;
    if (list == null || _dataDay == null || !sameDay(_dataDay!, _day)) return showMessage(context, '還在讀這天的訂位，請再按一次');
    printReservationSheet(context,
        storeName: widget.membership.storeName, day: _day, list: list, tables: _tables, guests: _guests, fullPhone: !_maskPhone);
  }

  /// 訂位頁上面的工具：搜尋、列印、分享訂位網址、桌位設定、匯入匯出、訂位設定（照身分）
  List<({Key key, IconData icon, String label, String tooltip, VoidCallback onTap})> _tools(ReservationSettings settings) => [
        (key: const Key('res-search'), icon: Icons.search, label: '搜尋', tooltip: '搜尋客人', onTap: _search),
        (key: const Key('res-print'), icon: Icons.print_outlined, label: '列印', tooltip: '印這天的訂位表', onTap: _print),
        // 示範版：公版那一份有示範訂位頁（book/）；兩家店的示範版沒有
        if (!AppConfig.demo || AppConfig.selfSignup)
          (key: const Key('res-link'), icon: Icons.link, label: '訂位網址', tooltip: '訂位頁連結', onTap: () => _shareLink(settings)),
        if (widget.membership.isManager)
          (
            key: const Key('res-tables'),
            icon: Icons.table_restaurant_outlined,
            label: '桌位',
            tooltip: '桌位設定',
            onTap: () async {
              final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
                builder: (_) => ReservationTablesScreen(storeId: _store, storeName: widget.membership.storeName, day: _day),
              ));
              if (changed == true) _reload();
            },
          ),
        // 公版階段 2 第 6 步（ops 0148）：從舊系統匯入未來訂位、匯出全部訂位（老闆、店長）。
        // 老闆 2026-11-27：只給公版（自助註冊那一份），隱城／小城外這一份畫面不變
        if (widget.membership.isManager && AppConfig.selfSignup)
          (
            key: const Key('res-import'),
            icon: Icons.import_export,
            label: '匯入匯出',
            tooltip: '匯入、匯出訂位',
            onTap: () async {
              final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
                builder: (_) => BookingImportScreen(membership: widget.membership),
              ));
              if (changed == true) _reload();
            },
          ),
        if (widget.membership.isManager)
          (
            key: const Key('res-settings'),
            icon: Icons.tune,
            label: '訂位設定',
            tooltip: '訂位設定',
            onTap: () async {
              final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
                builder: (_) => ReservationSettingsScreen(membership: widget.membership, settings: settings),
              ));
              if (changed == true) _reload();
            },
          ),
      ];

  Widget _body(AsyncSnapshot<(ReservationSettings?, List<Reservation>)> snap) {
    if (snap.hasError) return ErrorView(message: friendlyError(snap.error!), onRetry: _reload);
    // 別天的名單（剛換日期、還沒讀回來）不能掛在這天底下，等這天的讀回來才顯示、才能操作（GPT63D-09）
    if (!snap.hasData || (_dataDay != null && !sameDay(_dataDay!, _day))) return const Center(child: CircularProgressIndicator());
    final (settings, list) = snap.data!;
    _shown = list;
    _clash = clashReservationIds(list); // 撞桌的訂位（第四份報告 #05），列表上標出來
    _short = shortSeats(list, _tables); // 位子不夠的（B-09）
    if (settings == null) {
      // 還沒開線上訂位：說明＋直接帶去設定（試用報告 2026-12-02：整頁只有一句話，不知道下一步）
      final owner = widget.membership.role == Role.owner;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.event_seat_outlined, size: 40, color: AppColors.muted),
            const SizedBox(height: 14),
            // 第四批驗收 2026-12-03：寫「電話訂位也會記在這裡」卻沒有按鈕。設好訂位（時段）才能記，不想對客人開放可以暫停
            Text('這家店還沒有設訂位', style: TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(
                owner
                    ? (AppConfig.selfSignup
                        ? '設定時段後即可新增訂位、登記現場客。線上訂位可暫停。'
                        : '設定時段後即可登記電話訂位和現場客。線上訂位可暫停。')
                    : (AppConfig.selfSignup
                        ? '請老闆先設定訂位時段，才能新增訂位。'
                        : '請老闆先設定訂位時段，才能登記電話訂位。'),
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.55)),
            if (owner) ...[
              const SizedBox(height: 18),
              FilledButton.icon(
                key: const Key('setup-booking'),
                onPressed: () async {
                  await Navigator.push<void>(
                      context, MaterialPageRoute(builder: (_) => OnboardingScreen(membership: widget.membership, initialStep: 1)));
                  if (mounted) _reload();
                },
                icon: const Icon(Icons.storefront_outlined),
                label: const Text('設定訂位'),
              ),
            ],
          ]),
        ),
      );
    }
    final active = list.where((r) => r.active).toList();
    final guests = active.fold<int>(0, (t, r) => t + r.party);
    bool isHidden(Reservation r) => r.status == 'cancelled' && (_hiddenNow[r.id] ?? r.hiddenAt != null);
    final hiddenCount = list.where(isHidden).length;
    final byTime = <String, List<Reservation>>{};
    for (final r in list) {
      if (!_showHidden && isHidden(r)) continue;
      byTime.putIfAbsent(r.time, () => []).add(r);
    }
    // 照營業日的先後排：凌晨 00:30 排在晚上 23:30 後面（BIZ-1218 #04：原本照字排，00:30 跑到最上面）
    final times = byTime.keys.toList()..sort((a, b) => bizMinute(minutesOf(a)).compareTo(bizMinute(minutesOf(b))));
    final twoPane = isDesktop(context) && (_useTimeline || _useFloor);
    Widget timelinePane({bool compact = false}) => ReservationTimeline(
            key: ValueKey(_day),
            compact: compact,
            day: _day,
            isToday: _day == _today(),
            list: list,
            tables: _tables,
            slots: settings.slotsFor(_day),
            onTapReservation: _actions,
            onTapEmpty: (t, m) => _tapEmpty(settings, t, m),
            alertsOf: _alertsOf,
          );
    Widget floorPane() => ReservationFloorPlan(
            key: ValueKey('floor-$_day'),
            storeId: _store,
            day: _day,
            isToday: _day == _today(),
            list: list,
            tables: _tables,
            slots: settings.slotsFor(_day),
            canArrange: widget.membership.isManager,
            onTapReservation: _actions,
            onTapEmpty: (t, m) => _tapEmpty(settings, t, m),
            onLayoutSaved: _reload,
            alertsOf: _alertsOf,
          );
    List<Widget> listPart() => [
        if (times.isEmpty)
          Padding(
            padding: EdgeInsets.only(top: 48),
            child: Text(list.isEmpty ? '這天還沒有訂位' : '這天沒有有效的訂位（已取消的都隱藏了）', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
          ),
        // 「現在」時間線：放在第一個還沒到的時段前面；全部時段都過了就放在最後（老闆 2026-11-02）
        for (final t in times) ...[
          if (_day == _today() && t == times.firstWhere((x) => bizMinute(minutesOf(x)) > _nowMinute, orElse: () => ''))
            _nowLine(_nowMinute),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
            // 時間放大（老闆 2026-11-02）
            child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              Text(t,
                  style: TextStyle(
                      fontSize: AppType.display, fontWeight: FontWeight.w600, height: 1, color: AppColors.primary, fontFeatures: tabular)),
              if (afterMidnightTag(_day, t) case final tag?)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(tag, key: Key('res-after-midnight-$t'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                ),
              const Spacer(),
              Text('${byTime[t]!.where((r) => r.active).fold<int>(0, (s, r) => s + r.party)} 位',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.body, fontFeatures: tabular)),
            ]),
          ),
          SectionCard(
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (final r in byTime[t]!)
                // 已取消的往左滑可以隱藏（只有這支手機看不到，資料還在）
                if (r.status == 'cancelled' && !isHidden(r))
                  Dismissible(
                    key: ValueKey('hide-${r.id}'),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 20),
                      color: AppColors.line,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.visibility_off_outlined, color: AppColors.muted, size: 20),
                        const SizedBox(width: 6),
                        Text('隱藏', style: TextStyle(color: AppColors.muted)),
                      ]),
                    ),
                    onDismissed: (_) => _setHidden(r, true),
                    child: _tile(r),
                  )
                else if (isHidden(r))
                  Opacity(
                    opacity: .6,
                    child: Stack(children: [
                      _tile(r),
                      Positioned(
                        right: 4,
                        top: 4,
                        child: TextButton(onPressed: () => _setHidden(r, false), child: const Text('取消隱藏')),
                      ),
                    ]),
                  )
                else
                  _tile(r),
            ]),
          ),
        ],
        if (_day == _today() && times.isNotEmpty && times.every((t) => bizMinute(minutesOf(t)) <= _nowMinute))
          _nowLine(_nowMinute),
        if (hiddenCount > 0)
          Center(
            child: TextButton.icon(
              onPressed: () => setState(() => _showHidden = !_showHidden),
              icon: Icon(_showHidden ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
              label: Text(_showHidden ? '收起已隱藏的取消訂位' : '已隱藏 $hiddenCount 筆取消的訂位・顯示'),
            ),
          ),
        if (list.any((r) => r.status == 'cancelled' && !isHidden(r)))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('已取消的訂位可以往左滑隱藏', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
        ];
    // 每天名額（0052）：組數、人數、大桌
    // 只用正在看的這天的特殊日期：換日期讀到一半時 _special 還是上一天的（實測 1210 #12：切回 12/10 閃出特殊日期）
    final sp = _special != null && DateUtils.isSameDay(_special!.day, _day) ? _special : null;
    final lim = settings.limitsFor(_day, sp);
    // 名額只算訂位，不算現場客（跟資料庫口徑一致；健檢 2026-11-01 Bug 2）
    final booked = active.where((r) => !r.walkIn).toList();
    final walkIns = active.length - booked.length;
    final bookedGuests = booked.fold<int>(0, (t, r) => t + r.party);
    final large = booked.where((r) => r.party >= lim.largeSize).length;
    String cap(int used, int? max) => max == null ? '$used' : '$used/$max';
    final total = '${active.length} 組・$guests 位';
    final booking = lim.closed ? null : '訂位 ${cap(booked.length, lim.maxGroups)} 組／${cap(bookedGuests, lim.maxGuests)} 位';
    final quota = booking == null || walkIns == 0 ? booking : '$booking・現場 $walkIns 組';
    final isToday = _day == _today();
    final webOff = isToday && settings.webOffOnDay(_day);
    // 今天先不收（老闆；店長要資料庫更新到 0365 才能按）：線上訂位開著、今天沒有公休才有
    final canTodayOff = isToday && settings.enabled && !lim.closed &&
        (widget.membership.role == Role.owner ? settings.todayOffSupported : widget.membership.isManager && settings.selfServiceSupported);

    /// 這天要先知道的事：暫停、今天先不收、不開放、特殊日期（一直看得到，不收起來）
    final notices = [
      if (!settings.enabled)
        // 正職、兼職看不到「訂位設定」：不叫他去按看不到的按鈕（GPT63D-10）
        _notice(widget.membership.isManager
            ? '線上訂位目前暫停中，要開啟請到「訂位設定」打開'
            : '線上訂位目前暫停中，要開啟請老闆或店長到「訂位設定」打開')
      else if (webOff)
        _notice('今天先不收網路訂位，明天自動恢復',
            key: const Key('res-today-off-on'),
            action: canTodayOff ? TextButton(key: const Key('res-today-off-undo'), onPressed: () => _setTodayOff(false), child: const Text('恢復')) : null),
      if (lim.closed) _notice('這天不開放線上訂位${lim.note == null ? '' : '（${lim.note}）'}'),
      if (!lim.closed && sp != null) _notice(specialDayText(sp, settings.slotsFor(_day)), key: const Key('res-special-day')),
    ];

    /// 點合計展開的（第 5 批 B-13：原本一直佔著三行）
    List<Widget> details() {
      final web = booked.where((r) => r.source == 'web').toList();
      final count = <String, int>{};
      for (final r in web) {
        final k = r.refLabel ?? '直接打開訂位頁'; // 沒有來源＝客人直接打開訂位頁（實測 12/9：「不明」看不懂）
        count[k] = (count[k] ?? 0) + 1;
      }
      final parts = count.entries.toList()
        ..sort((a, b) => a.key == '直接打開訂位頁' ? 1 : b.key == '直接打開訂位頁' ? -1 : b.value.compareTo(a.value));
      Widget line(String t) => Padding(
          padding: const EdgeInsets.only(top: 4), child: Text(t, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)));
      return [
        if (!lim.closed) line('${lim.largeSize} 位以上：${cap(large, lim.maxLarge)} 組'),
        // 0091 網路訂位從哪裡來（Google／IG／FB…）
        if (parts.isNotEmpty) line('網路訂位來源：${parts.map((e) => '${e.key} ${e.value}').join('・')}'),
        if (canTodayOff && !webOff)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: OutlinedButton.icon(
              key: const Key('res-today-off'),
              onPressed: () => _setTodayOff(true),
              icon: const Icon(Icons.do_not_disturb_on_outlined, size: 18),
              label: const Text('今天先不收網路訂位'),
            ),
          ),
      ];
    }

    void toggle() => setState(() => _sumOpen = !_sumOpen);
    return LayoutBuilder(builder: (context, box) {
      // 平板橫放、電腦：日期、合計、三種看法、工具收成一行（B-13：原本佔掉一半，時間軸只看得到 3 張桌）
      final wide = box.maxWidth >= 700;
      final narrow = box.maxWidth < 800; // iPad mini 直放：日期收窄一點，幾組幾位才不會被截掉（GPT 驗收 SP29）
      return RefreshIndicator(
      onRefresh: () async => _reload(),
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
        if (wide)
          Row(key: const Key('res-wide-head'), children: [
            _dayArrow(-1),
            SizedBox(width: narrow ? 180 : 212, child: _dateBox(tight: true)),
            _dayArrow(1),
            const SizedBox(width: 8),
            Expanded(
              child: InkWell(
                key: const Key('res-summary'),
                onTap: toggle,
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(children: [
                    Flexible(
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        // 放不下就縮小一點，不能截掉：這是整頁最要看的數字
                        FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(total,
                                style: const TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w700, fontFeatures: tabular))),
                        // 現場幾組放不下就不寫（上面的合計已經算進去了），訂位幾組幾位不能切在中間
                        if (booking != null && quota != null)
                          LayoutBuilder(builder: (context, room) {
                            final style = DefaultTextStyle.of(context)
                                .style
                                .merge(TextStyle(color: AppColors.muted, fontSize: AppType.caption, fontFeatures: tabular));
                            final all = TextPainter(
                                text: TextSpan(text: quota, style: style),
                                textDirection: Directionality.of(context),
                                textScaler: MediaQuery.textScalerOf(context))
                              ..layout();
                            return FittedBox(
                                fit: BoxFit.scaleDown, child: Text(all.width <= room.maxWidth ? quota : booking, style: style));
                          }),
                      ]),
                    ),
                    Icon(_sumOpen ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down, size: 20, color: AppColors.muted),
                  ]),
                ),
              ),
            ),
            if (_tables.isNotEmpty) ...[const SizedBox(width: 8), _viewSwitch(icons: false)],
            if (widget.labeled) ...[
              const SizedBox(width: 4),
              IconButton(key: const Key('res-search'), tooltip: '搜尋客人', icon: Icon(Icons.search, color: AppColors.primary), onPressed: _search),
              PopupMenuButton<int>(
                key: const Key('res-more'),
                tooltip: '訂位網址、桌位、設定',
                icon: Icon(Icons.more_horiz, color: AppColors.primary),
                onSelected: (i) => _tools(settings)[i].onTap(),
                itemBuilder: (_) => [
                  for (final (i, t) in _tools(settings).indexed)
                    if (t.key != const Key('res-search'))
                      PopupMenuItem(
                          key: t.key,
                          value: i,
                          child: Row(children: [Icon(t.icon, size: 20, color: AppColors.primary), const SizedBox(width: 12), Text(t.label)])),
                ],
              ),
            ],
          ])
        else ...[
          if (widget.labeled) ...[
            // 公版：有字的工具列（修改清單 #31），圖示下面寫字（手機寬度放得下，不會折成兩行）
            Row(children: [
              for (final t in _tools(settings))
                Expanded(
                  child: LabeledIconButton(
                    key: t.key,
                    icon: Icon(t.icon),
                    label: t.label, // 讀螢幕軟體念的就是畫面上的字（原本念「訂位頁連結」，聽到的跟看到的對不起來；驗收 2026-12-22）
                    color: AppColors.primary,
                    onPressed: t.onTap,
                  ),
                ),
            ]),
            const SizedBox(height: 4),
          ],
          // 日期：點了在下面展開月曆（老闆 2026-10-17：跟客人訂位頁同一種樣式）
          // 左右箭頭切前一天／後一天（老闆 2026-10-24）
          Row(children: [_dayArrow(-1), Expanded(child: _dateBox()), _dayArrow(1)]),
        ],
        if (_calOpen)
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 440 : double.infinity),
              child: ReservationMonthCalendar(
                membership: widget.membership,
                selected: _day,
                today: _today(),
                onPick: (d) {
                  _calOpen = false;
                  _day = d;
                  _reload();
                },
              ),
            ),
          ),
        if (wide) ...[
          ...notices,
          if (_sumOpen)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: details())),
            ),
          const SizedBox(height: 8),
        ] else ...[
          const SizedBox(height: 10),
          ...notices,
          SectionCard(
            padding: EdgeInsets.zero,
            child: InkWell(
              key: const Key('res-summary'),
              onTap: toggle,
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  // 320 寬的手機：右邊那段放不下就換到下一行，大字的「幾組・幾位」不會被擠成一字一行（第四份報告 Q28）
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Padding(padding: const EdgeInsets.only(top: 3), child: Icon(Icons.event_seat_outlined, color: AppColors.primary)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 12,
                          children: [
                            Text(total, style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w700)),
                            if (quota != null) Text(quota, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                          ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 4, top: 4),
                      child: Icon(_sumOpen ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down, size: 20, color: AppColors.muted),
                    ),
                  ]),
                  if (_sumOpen) ...details(),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // 0061：列表／時間軸（這家店有設定桌位才有時間軸）
          // 320 寬的手機：三個分頁拿掉圖示、只留字（第四份報告 Q28）
          if (_tables.isNotEmpty) ...[
            LayoutBuilder(builder: (context, c) => Align(alignment: Alignment.centerLeft, child: _viewSwitch(icons: c.maxWidth >= 380))),
            const SizedBox(height: 12),
          ],
        ],
        // 公版電腦版面（修改清單 #55）：時間軸、座位圖的左邊同時列出這天的訂位
        if (twoPane)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 380, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: listPart())),
            const SizedBox(width: 20),
            Expanded(child: _useTimeline ? timelinePane(compact: true) : floorPane()),
          ])
        else ...[
          if (_useTimeline) timelinePane(compact: wide),
          if (_useFloor) floorPane(),
          if (_useList) ...listPart(),
        ],
      ]),
      );
    });
  }

  bool _sumOpen = false; // 合計那張卡有沒有展開（大桌、網路訂位來源、今天先不收）

  /// 上面的一句提醒（暫停、不開放、特殊日期、今天先不收），右邊可以放一顆按鈕
  Widget _notice(String t, {Key? key, Widget? action}) => Padding(
        key: key,
        padding: EdgeInsets.only(bottom: action == null ? 8 : 0),
        child: Row(children: [
          Expanded(child: Text(t, style: TextStyle(color: AppColors.warn, fontSize: AppType.small, height: 1.4))),
          if (action != null) action,
        ]),
      );

  Widget _dayArrow(int d) => IconButton(
        tooltip: d < 0 ? '前一天' : '後一天',
        onPressed: () => _shiftDay(d),
        icon: Icon(d < 0 ? Icons.chevron_left : Icons.chevron_right, color: AppColors.primary, size: 30),
      );

  /// 日期那一格：點了展開月曆；[tight]＝平板、電腦那一行裡的（矮一點）
  Widget _dateBox({bool tight = false}) => InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: () => setState(() => _calOpen = !_calOpen),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: tight ? 12 : 16, vertical: tight ? 10 : 14),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: _calOpen ? AppColors.primary : AppColors.line, width: 1.2),
          ),
          child: Row(children: [
            // 窄的手機（360 寬）放不下就縮小一點，不要折成「（今／日）」兩行（驗收 2026-12-22）
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text('${_day.month}月${_day.day}日 ${DateFormat('E', 'zh_TW').format(_day)}${_day == _today() ? '（今日）' : ''}',
                    style: TextStyle(fontSize: AppType.title, fontWeight: FontWeight.w600, fontFeatures: tabular)),
              ),
            ),
            if (_day != _today())
              InkWell(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                onTap: () => _shiftDay(0),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Text('回今天', style: TextStyle(color: AppColors.primary, fontSize: AppType.small)),
                ),
              ),
            Icon(_calOpen ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down, color: AppColors.muted),
          ]),
        ),
      );

  Widget _viewSwitch({required bool icons}) => SegmentedButton<_ResView>(
        segments: [
          ButtonSegment(value: _ResView.list, icon: icons ? const Icon(Icons.view_list_outlined) : null, label: const Text('列表')),
          ButtonSegment(value: _ResView.timeline, icon: icons ? const Icon(Icons.view_timeline_outlined) : null, label: const Text('時間軸')),
          ButtonSegment(value: _ResView.floor, icon: icons ? const Icon(Icons.grid_view_outlined) : null, label: const Text('座位圖')),
        ],
        selected: {_view},
        showSelectedIcon: false,
        // 只收窄左右、高度不縮：按得到的範圍維持標準高度（2026-11-12）
        style: const ButtonStyle(visualDensity: VisualDensity(horizontal: -2, vertical: 0)),
        // 切列表／時間軸／座位圖也重讀一次（第四份報告 Q14：客人剛在訂位頁訂、取消的，切了還是看不到）
        onSelectionChanged: (v) {
          _view = v.first;
          SharedPreferences.getInstance().then((p) => p.setString(_viewPrefKey, v.first.name), onError: (_) => false);
          _reload();
        },
      );

  Set<String> _clash = const {};
  Map<String, int> _short = const {};

  Widget _tile(Reservation r) {
    // 清桌之後：主狀態寫「已清桌」（第四份報告 #16：原本小字寫已清桌、右邊綠色徽章還是已入座）
    final cleared = r.status == 'arrived' && r.clearedAt != null;
    // 過了訂位時間 15 分鐘還沒入座：標橘色「晚 N 分鐘」（第五份報告 U15）
    final late = reservationLateMinutes(r, taipeiNow());
    final color = cleared ? AppColors.muted : late != null || r.needsCheck ? AppColors.warn : switch (r.status) {
      'arrived' => AppColors.good,
      'no_show' => AppColors.bad,
      'cancelled' => AppColors.muted,
      _ => AppColors.primary,
    };
    final dim = r.status == 'cancelled';
    // 卡片有底色：包一層透明的 Material，按下去的效果才看得到
    return Material(type: MaterialType.transparency, child: ListTile(
      onTap: () => _actions(r),
      title: Text('${r.name}・${r.party} 位',
          style: TextStyle(
              fontWeight: FontWeight.w600,
              decoration: dim ? TextDecoration.lineThrough : null,
              color: dim ? AppColors.muted : null)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _infoText(
          [
            if (_tableNames(r).isNotEmpty) '桌 ${_tableNames(r)}${_clash.contains(r.id) ? '（撞桌）' : ''}${_short.containsKey(r.id) ? '（位子不夠）' : ''}',
            r.phone.isEmpty ? '沒留電話' : _phoneOf(r),
            // 電話訂位頁按「現場客」登記的也叫現場客（第四批驗收 2026-12-03：名字是現場客、後面卻寫電話訂位）
            r.walkIn || (r.source == 'app' && r.name == _walkInName)
                ? '現場客'
                : (r.source == 'web' ? '網路訂位${r.refLabel == null ? '' : '（${r.refLabel}）'}' : (AppConfig.selfSignup ? '店家新增' : '電話訂位')),
            if (r.clearedAt != null && !cleared) '已清桌',
            if (r.lang == 'en') '英文客人',
            if (r.lang == 'ja') '日文客人',
            if ((r.note ?? '').isNotEmpty) '備註：${r.note}',
            if (r.mailProblem case final p?) p,
          ],
          '・',
          '備註：${r.note}',
        ),
        // 0055 客人申請改人數（待店家確認）
        if (r.partyPending)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: AppColors.warn.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(AppRadius.sm)),
              child: Text('客人申請改為 ${r.requestedParty} 位・點一下處理',
                  style: TextStyle(fontSize: AppType.small, color: AppColors.warn, fontWeight: FontWeight.w600)),
            ),
          ),
        // 熟客辨識（0052）：來過幾次、未到幾次、標籤、備註
        if (_guestBadges(r).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(spacing: 6, runSpacing: 4, children: _guestBadges(r)),
          ),
      ]),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(AppRadius.sm)),
        child: Text(cleared ? '已清桌' : r.needsCheck ? reservationStatusText(r) : late != null ? reservationLateLabel(late) : reservationStatusText(r),
            style: TextStyle(color: color, fontSize: AppType.small, fontWeight: late != null || r.needsCheck ? FontWeight.w600 : null)),
      ),
    ));
  }

  String _tableNames(Reservation r) =>
      [for (final id in r.tableIds) _tables.where((t) => t.id == id).firstOrNull?.name].whereType<String>().join('、');

  /// 熟客資料、這次備註裡跟吃有關的（過敏、吃素、不吃什麼）：時間軸、座位圖、入座都先寫這個（B-05）
  List<String> _alertsOf(Reservation r) => bookingFoodAlerts(r, _guests[phoneDigitsOf(r.phone)]?.profile);

  /// 一行小字；備註寫到過敏、吃素的，那一段用紅字
  Text _infoText(List<String> parts, String sep, String? note) {
    const style = TextStyle(fontSize: AppType.small);
    final i = note == null || !isFoodAlert(note) ? -1 : parts.indexOf(note);
    if (i < 0) return Text(parts.join(sep), style: style);
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: [...parts.take(i), ''].join(sep)),
        TextSpan(text: note, style: TextStyle(color: AppColors.bad, fontWeight: FontWeight.w700)),
        if (i < parts.length - 1) TextSpan(text: ['', ...parts.skip(i + 1)].join(sep)),
      ]),
      style: style,
    );
  }

  List<Widget> _guestBadges(Reservation r) {
    final g = _guests[phoneDigitsOf(r.phone)];
    if (g == null) return const [];
    Widget badge(String t, Color c, {bool strong = false}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(AppRadius.sm)),
          child: Text(t, style: TextStyle(fontSize: AppType.caption, color: c, fontWeight: strong ? FontWeight.w700 : null)),
        );
    final alerts = foodAlertsOf(g.profile), note = (g.profile?.note ?? '').trim();
    return [
      for (final t in alerts) badge(t, AppColors.bad, strong: true),
      if (g.visits > 0) badge('來過 ${g.visits} 次', AppColors.good),
      if (g.noShows > 0) badge('未到 ${g.noShows} 次', AppColors.bad),
      for (final t in g.profile?.tags ?? const <String>[]) if (!alerts.contains(t)) badge(t, AppColors.primary),
      if (note.isNotEmpty && !alerts.contains(note)) badge(note, AppColors.muted),
    ];
  }

  /// 入座時順便提醒：「過敏、不吃花生、VIP」（B-05）
  String _guestWords(Reservation r) {
    final p = _guests[phoneDigitsOf(r.phone)]?.profile;
    return {...bookingFoodAlerts(r, p), ...?p?.tags, if ((p?.note ?? '').trim().isNotEmpty) p!.note!.trim()}.join('、');
  }

  /// 熟客資料：標籤、備註；未到達到門檻時可以「解除」（之後可以再線上訂位）
  Future<void> _editGuest(Reservation r, ReservationSettings s) async {
    final digits = phoneDigitsOf(r.phone);
    // 打開前重讀這位客人的熟客資料：清單那時候讀不到（會當成沒資料）或別人剛改過，
    // 用舊的空白內容存會蓋掉原本的標籤、備註（GPT CR-BK-02）
    GuestStats? g;
    if (digits.length >= 8) {
      try {
        g = (await _repo.guestStats(_store, {digits}))[digits];
      } catch (_) {
        if (mounted) showMessage(context, '熟客資料現在讀不到，為了不蓋掉原本的標籤、備註，請稍後再試', error: true);
        return;
      }
      if (!mounted) return;
    } else {
      g = _guests[digits];
    }
    final tags = {...?g?.profile?.tags};
    final note = TextEditingController(text: g?.profile?.note ?? '');
    final custom = TextEditingController();
    var reset = false;
    final blocked = s.noshowBlockCount > 0 && (g?.noShows ?? 0) >= s.noshowBlockCount;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setD) => AlertDialog(
          title: Text('熟客資料・${r.name}'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${_hidePhone(r) ? phoneTail(r.phone) : '電話 ${_phoneText(r.phone)}'}・來過 ${g?.visits ?? 0} 次・未到 ${g?.noShows ?? 0} 次',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              const SizedBox(height: 10),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final t in {...guestTagPresets, ...tags})
                  SelectChip(
                    label: Text(t),
                    selected: tags.contains(t),
                    onSelected: (v) => setD(() => v ? tags.add(t) : tags.remove(t)),
                  ),
              ]),
              Row(children: [
                Expanded(child: TextField(controller: custom, maxLength: 10, decoration: const InputDecoration(hintText: '自訂標籤', counterText: ''))),
                IconButton(
                  tooltip: '加入標籤',
                  icon: const Icon(Icons.add),
                  onPressed: () {
                    final t = custom.text.trim();
                    if (t.isEmpty || tags.length >= 10) return;
                    setD(() {
                      tags.add(t);
                      custom.clear();
                    });
                  },
                ),
              ]),
              const SizedBox(height: 8),
              TextField(controller: note, maxLength: 200, maxLines: 2, decoration: const InputDecoration(labelText: '熟客備註（例如：不吃香菜）')),
              if (blocked)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: reset,
                  onChanged: (v) => setD(() => reset = v ?? false),
                  title: const Text('解除未到紀錄'),
                  subtitle: Text('未到 ${s.noshowBlockCount} 次以上目前不能線上訂位；解除後可以再線上訂',
                      style: const TextStyle(fontSize: AppType.small)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('儲存')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    if (digits.length < 8) {
      showMessage(context, '電話不完整，不能存熟客資料', error: true);
      return;
    }
    await _run(
        () => _repo.saveGuestProfile(_store, GuestProfile(phoneDigits: digits, tags: tags.toList(), note: note.text),
            resetNoshow: reset),
        reset ? '已儲存並解除未到紀錄' : '已儲存熟客資料');
  }

  // App 開著過了換日：停在「今天」的換到新的今天（櫃檯平板早上打開不用再按「回今天」）；自己切到別天看的不動
  @override
  void onBizDayChanged(DateTime was, DateTime now) {
    if (!_started || _day != was) return;
    _calOpen = false;
    _day = now;
    _reload();
  }

  /// 前一天／後一天；0＝回今天
  void _shiftDay(int d) {
    _calOpen = false;
    final t = _today();
    _day = d == 0 ? t : DateTime(_day.year, _day.month, _day.day + d);
    _reload();
  }

  Future<void> _actions(Reservation r) async {
    // 只能看的店（試用到期）：打得開、看得到內容，會改到資料的那幾列變灰，上面寫原因
    // （原本改到按儲存才說不能存；全店實測 2026-12-30 C07）
    final readOnly = storeReadOnly(context);
    Widget edits(String label, Widget tile) => ReadOnlyGate(label: label, child: tile);
    // 選項多（排桌、打電話、入座、未到、取消、修改、熟客）會超過半個螢幕：可以捲動、最高到 9 成（老闆 2026-11-01：最下面被切掉）
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.9),
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text('${r.name}・${r.party} 位・${slotTimeText(r.date, r.time)}', style: const TextStyle(fontWeight: FontWeight.w700)),
            // 時間軸點進來也看得到電話與完整備註（老闆 2026-10-23）
            subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _infoText(
                [
                  r.phone.isEmpty ? '沒留電話' : _phoneOf(r),
                  if ((r.note ?? '').trim().isNotEmpty) '備註：${r.note!.trim()}',
                ],
                '\n',
                '備註：${(r.note ?? '').trim()}',
              ),
              if (_guestBadges(r) case final b when b.isNotEmpty)
                Padding(
                  key: const Key('res-actions-guest'),
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(spacing: 6, runSpacing: 4, children: b),
                ),
            ]),
          ),
          if (readOnly)
            ListTile(
                key: const Key('res-read-only'),
                leading: Icon(Icons.lock_outline, color: AppColors.warn),
                title: Text(readOnlyNotice(AppScope.of(context).sub), style: TextStyle(color: AppColors.warn, fontSize: AppType.body))),
          if (r.partyPending) ...[
            edits('同意改人數', ListTile(
                leading: Icon(Icons.check, color: AppColors.good),
                title: Text('同意改為 ${r.requestedParty} 位'),
                subtitle: const Text('會寄信通知客人'),
                onTap: () => Navigator.pop(c, 'party_yes'))),
            edits('不同意改人數', ListTile(
                leading: Icon(Icons.close, color: AppColors.bad),
                title: Text('不同意（維持 ${r.party} 位）'),
                subtitle: const Text('會寄信通知客人'),
                onTap: () => Navigator.pop(c, 'party_no'))),
            const Divider(height: 1),
          ],
          if (r.active)
            edits('排桌', ListTile(
                leading: const Icon(Icons.table_restaurant_outlined),
                title: Text(r.tableIds.isEmpty ? '排桌' : '換桌（目前 ${_tableNames(r)}）'),
                onTap: () => Navigator.pop(c, 'tables'))),
          if (r.status == 'arrived' && r.clearedAt == null)
            edits('清桌', ListTile(
                leading: Icon(Icons.cleaning_services_outlined, color: AppColors.good),
                title: const Text('清桌（客人離開了）'),
                onTap: () => Navigator.pop(c, 'clear'))),
          if (r.status == 'arrived' && r.clearedAt != null)
            edits('取消清桌', ListTile(leading: const Icon(Icons.undo), title: const Text('取消清桌（客人還在）'), onTap: () => Navigator.pop(c, 'unclear'))),
          if (r.phone.isNotEmpty && !_hidePhone(r))
            ListTile(leading: const Icon(Icons.call), title: Text('打電話 ${_phoneText(r.phone)}'), onTap: () => Navigator.pop(c, 'call')),
          if (r.status != 'arrived')
            edits('入座', ListTile(leading: const Icon(Icons.check_circle_outline), title: const Text('入座（已到店）'), onTap: () => Navigator.pop(c, 'arrived'))),
          // 已經入座（含清桌）、現場客不會是未到（實測 1210 #13）；入座按錯的先「改回已確認」
          if (r.status != 'no_show' && r.status != 'arrived' && r.seatedAt == null && !r.walkIn && !(r.source == 'app' && r.name == _walkInName))
            edits('未到', ListTile(leading: const Icon(Icons.person_off_outlined), title: const Text('未到（no-show）'), onTap: () => Navigator.pop(c, 'no_show'))),
          if (r.status != 'confirmed' && !r.walkIn)
            edits('改回已確認', ListTile(leading: const Icon(Icons.undo), title: const Text('改回已確認'), onTap: () => Navigator.pop(c, 'confirmed'))),
          if (r.status != 'cancelled')
            edits('取消訂位', ListTile(
                leading: Icon(Icons.cancel_outlined, color: AppColors.bad),
                title: Text('取消訂位', style: TextStyle(color: AppColors.bad)),
                onTap: () => Navigator.pop(c, 'cancelled'))),
          // 公版兼職看已取消的訂位電話遮住：修改表單、熟客資料會帶出完整電話，也不給開（GPT63D-16，Codex P2）
          if (!_hidePhone(r))
          edits('修改訂位內容', ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('修改訂位內容'),
              subtitle: const Text('日期、時間、人數、姓名、電話、Email、備註'),
              onTap: () => Navigator.pop(c, 'edit'))),
          if (!_hidePhone(r))
          edits('熟客資料', ListTile(
              leading: const Icon(Icons.loyalty_outlined),
              title: const Text('熟客資料'),
              subtitle: const Text('標籤、備註、解除未到紀錄'),
              onTap: () => Navigator.pop(c, 'guest'))),
          ]),
        ),
      ),
    );
    if (v == null || !mounted) return;
    if (v == 'call') {
      openExternal(phoneTelUrl(r.phone));
      return;
    }
    if (v == 'tables') {
      await _assignTables(r);
      return;
    }
    if (v == 'clear' || v == 'unclear') {
      await _run(() => _repo.updateReservation(r.id, {'cleared_at': v == 'clear' ? DateTime.now().toUtc().toIso8601String() : null}),
          v == 'clear' ? '已清桌' : '已改回入座中');
      return;
    }
    if (v == 'party_yes' || v == 'party_no') {
      final yes = v == 'party_yes';
      var ids = r.tableIds;
      if (yes) {
        // 加人：先看這天名額夠不夠（只提醒，店家可以決定照收）
        try {
          final settings = await _repo.reservationSettings(_store);
          final same = await _repo.reservations(_store, r.date, r.date);
          final sp = (await _repo.specialDays(_store, r.date, r.date)).firstOrNull;
          final over = settings == null
              ? const <String>[]
              : settings.limitsFor(r.date, sp).overBy(same.where((x) => x.id != r.id).toList(), r.requestedParty ?? r.party);
          if (over.isNotEmpty && mounted) {
            final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: const Text('超過這天的名額'),
                content: Text('${over.join('\n')}\n還是要同意嗎？'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
                  FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('還是同意')),
                ],
              ),
            );
            if (ok != true) return;
          }
          // 原本排的桌坐不坐得下（B-09：2 人桌改成 6 位，原本直接存好、哪裡都看不出來）
          if (r.tableIds.isNotEmpty && mounted) {
            final got = await askMoveTables(context,
                tables: _tables, ids: r.tableIds, party: r.requestedParty ?? r.party, busy: busyTables(same, r, tableMinuteOf(r, r.time)));
            if (got == null) return;
            ids = got;
          }
        } catch (e) {
          if (mounted) showMessage(context, friendlyError(e), error: true);
          return;
        }
      }
      if (!mounted) return;
      final moved = !listEquals(ids, r.tableIds);
      if (!moved) {
        await _run(() => _repo.decidePartyRequest(r.id, yes, r.requestedParty!),
            yes ? '已同意，改為 ${r.requestedParty} 位' : '已回覆不同意');
        return;
      }
      await _run(() async {
        await _repo.decidePartyRequest(r.id, yes, r.requestedParty!);
        // 人數改好了才換桌：換桌沒存成功，人數照樣是改好的（要講清楚）。
        // 剛剛那一下已經改過這筆：重讀一次，桌子、時間還是打開時的才換；別支手機剛排過的不蓋掉（Codex P1）
        try {
          final now = (await _repo.reservations(_store, r.date, r.date)).where((x) => x.id == r.id).firstOrNull;
          if (now == null || now.time != r.time || !setEquals({...now.tableIds}, {...r.tableIds})) {
            throw const StaleWrite('桌子剛剛有人排過');
          }
          await _repo.updateReservation(r.id, {'table_ids': ids}, expectUpdatedAt: now.updatedAtRaw);
        } on StaleWrite {
          throw const StaleWrite('人數改好了，但桌子剛剛有人排過');
        } catch (_) {
          throw Exception('message: 人數改好了，但換桌沒有存成功。請再排一次桌,');
        }
      }, '已同意改為 ${r.requestedParty} 位，換到桌 ${_tableNames(r.copyWith(tableIds: ids))}');
      return;
    }
    if ((v == 'guest' || v == 'edit') && _hidePhone(r)) return;
    if (v == 'guest') {
      final s = (await _future).$1;
      if (s != null && mounted) await _editGuest(r, s);
      return;
    }
    if (v == 'edit') {
      final s = (await _future).$1;
      if (s == null || !mounted) return;
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => _AddReservationScreen(membership: widget.membership, settings: s, day: r.date, existing: r, tables: _tables),
      ));
      if (saved == true) _reload();
      return;
    }
    if (v.startsWith('t:')) {
      final name = withTitle(stripTitle(r.name), v.substring(2));
      await _run(() => _repo.updateReservation(r.id, {'guest_name': name}), '已改成 $name');
      return;
    }
    if (v == 'note') {
      final ctrl = TextEditingController(text: r.note ?? '');
      final note = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('備註'),
          content: TextField(controller: ctrl, maxLength: 200, maxLines: 3, autofocus: true),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, ctrl.text.trim()), child: const Text('儲存')),
          ],
        ),
      );
      if (note == null) return;
      await _run(() => _repo.updateReservation(r.id, {'note': note.isEmpty ? null : note}), '已更新備註');
      return;
    }
    if (v == 'cancelled') {
      final go = await askCancelOne(context, r);
      if (go == null || !mounted) return;
      await _cancelOne(r, go);
      return;
    }
    // 未到也先問（第四份報告 #29：取消有確認、未到一點就生效；未到會記進熟客的未到次數）
    if (v == 'no_show') {
      // 還沒到訂位時間就標未到（BIZ-1218 #06：中午那組凌晨就被記了一次未到）：先寫還有多久
      final early = noShowTooEarlyText(r, taipeiNow());
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(early == null ? '標成未到？' : '還沒到訂位時間'),
          content: Text('${r.name}・${r.party} 位・${slotTimeText(r.date, r.time)}\n'
              '${early == null ? '' : '$early。客人可能還會來；要釋出名額可以改成「取消」。\n'}'
              '名額會釋出，這位客人的未到次數會加一。',
              key: const Key('noshow-text')),
          actions: [
            TextButton(key: const Key('noshow-back'), onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
            FilledButton(key: const Key('noshow-go'), onPressed: () => Navigator.pop(c, true), child: const Text('標成未到')),
          ],
        ),
      );
      if (ok != true) return;
    }
    // 不是今天（營業日）的訂位按入座：先問（掌櫃功能測試第二輪 #4：手滑把 12/12 的訂位入座，還記了「來過 1 次」）
    if (v == 'arrived' && r.status != 'arrived' && !isSameBizDay(r.date)) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('這筆是 ${DateFormat('M/d（E）', 'zh_TW').format(r.date)} 的訂位'),
          content: Text('${r.name}・${r.party} 位・${r.time}\n確定現在入座？入座會記一次來店。'),
          actions: [
            TextButton(key: const Key('seat-other-day-back'), onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
            FilledButton(key: const Key('seat-other-day-go'), onPressed: () => Navigator.pop(c, true), child: const Text('確定入座')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    // 今天的訂位，離訂位時間還超過一小時就按入座：先問（第三輪實測：23:30 的訂位 21:39 按入座，直接變已入座）
    if (v == 'arrived' && r.status != 'arrived' && isSameBizDay(r.date)) {
      final left = minutesBeforeSlot(r, taipeiNow());
      if (left != null && left > seatEarlyAskMinutes) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text('這組訂 ${r.time}，還沒到時間'),
            content: Text('${r.name}・${r.party} 位\n離訂位時間還有 ${left ~/ 60} 小時 ${left % 60} 分。確定客人已經到了？'),
            actions: [
              TextButton(key: const Key('seat-early-back'), onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
              FilledButton(key: const Key('seat-early-go'), onPressed: () => Navigator.pop(c, true), child: const Text('已經到了，入座')),
            ],
          ),
        );
        if (ok != true || !mounted) return;
      }
    }
    // 從「取消／未到」改回有效：先檢查那個時段還有沒有名額（Codex 審查）
    final restoring = !r.active && (v == 'confirmed' || v == 'arrived');
    var allowOver = false;
    if (restoring) {
      try {
        final settings = await _repo.reservationSettings(_store);
        final same = await _repo.reservations(_store, r.date, r.date);
        final sp = (await _repo.specialDays(_store, r.date, r.date)).firstOrNull;
        final others = same.where((x) => x.id != r.id).toList();
        final over = settings == null
            ? const <String>[]
            : [
                ...settings.limitsFor(r.date, sp).overBy(others, r.party),
                // 時段名額也要看（GPT CR-BK-09：取消後時段被別人訂走，恢復會變成同時段兩組）
                if (r.walkIn ? null : slotOverText(settings.maxGroupsPerSlot, others, r.time) case final t?) t,
                if (sp?.closed == true) '這天設成不開放${sp?.note == null ? '' : '（${sp!.note}）'}',
                if (sp?.slotOff(r.time) == true) _slotOffText(sp!, r.time),
              ];
        if (over.isNotEmpty && mounted) {
          final ok = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('超過名額'),
              content: Text('${over.join('\n')}\n還是要改嗎？'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
                FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('還是要改')),
              ],
            ),
          );
          if (ok != true) return;
          allowOver = over.length > (sp?.closed == true || sp?.slotOff(r.time) == true ? 1 : 0);
        }
      } catch (e) {
        if (mounted) showMessage(context, friendlyError(e), error: true);
        return;
      }
    }
    if (!mounted) return;
    Future<void> save(bool over) => _repo.updateReservation(r.id, {'status': v},
        expectUpdatedAt: r.updatedAtRaw, restoreAllowOver: restoring ? over : null);
    final words = v == 'arrived' ? _guestWords(r) : '';
    final done = await _run(() => save(allowOver), '已改成「${reservationStatusLabel[v]}」${words.isEmpty ? '' : '。這位客人：$words'}',
        restoreOver: restoring && !allowOver ? () => save(true) : null);
    // 取消信已經寄給客人了又恢復：客人以為沒位子，請店家打電話（ops 0362）
    if (done && v == 'confirmed' && r.status == 'cancelled' && mounted && await _toldCancelled(r) && mounted) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          key: const Key('restore-call'),
          title: const Text('記得告訴客人'),
          content: Text('${r.name} 已經收到取消的信，會以為沒有位子了。'
              '${r.phone.trim().isEmpty ? '他沒留電話，請用原本聯絡的方式說訂位恢復了。' : '請打電話說訂位恢復了。'}'),
          actions: [
            if (r.phone.trim().isNotEmpty && !_hidePhone(r))
              TextButton(onPressed: () => openExternal(phoneTelUrl(r.phone)), child: const Text('打電話')),
            FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了')),
          ],
        ),
      );
    }
    // 入座成功、還沒排桌：順便排桌（失敗就不開；Codex 審查）
    if (done && v == 'arrived' && r.tableIds.isEmpty && _tables.any((t) => t.active) && mounted) {
      await _assignTables(r);
    }
  }

  /// 恢復之後，客人是不是已經收到取消信。看重讀回來的那筆：剛取消就按恢復時，手上這筆還沒寫「已寄」；
  /// 還沒寄的那封資料庫會收回，留著的就是寄了、或正在寄
  Future<bool> _toldCancelled(Reservation r) async {
    try {
      return (await _future).$2.any((x) => x.id == r.id && x.guestMail == 'cancel');
    } catch (_) {
      return r.guestMail == 'cancel' && r.guestMailSent;
    }
  }

  /// 取消一筆，勾了就寄信通知客人（ops 0362，B-22）
  Future<void> _cancelOne(Reservation r, CancelOne go) async {
    try {
      final row = (await _repo.cancelReservations(_store, [r], notify: go.notify, sorry: go.sorry, note: go.note)).firstOrNull;
      if (!mounted) return;
      switch (row?.result) {
        case 'cancelled':
          row!.mail == 'failed'
              ? showMessage(context, '訂位取消了，但通知信沒寄出去，${tellGuestText(r.phone)}', error: true)
              : showMessage(context, row.mail == 'queued' ? '訂位取消了，通知信寄出中' : '已改成「${reservationStatusLabel['cancelled']}」');
        case 'changed':
          showMessage(context, '你打開之後，這筆訂位被別人改過了，已換成最新的，請再確認一次', error: true);
        case 'already':
          showMessage(context, '這筆已經取消過了');
        default:
          showMessage(context, '找不到這筆訂位，請重新整理', error: true);
      }
      _reload();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  /// 排桌／換桌（0061）
  Future<void> _assignTables(Reservation r0) async {
    final all = (await _future).$2;
    if (!mounted) return;
    // 用重新讀到的這筆（剛入座的話才有入座時間；Codex 審查）
    final r = all.where((x) => x.id == r0.id).firstOrNull ?? r0;
    final ids = await pickTables(context,
        tables: _tables, selected: r.tableIds, party: r.party, busy: busyTables(all, r, tableMinuteOf(r, r.time)));
    if (ids == null || !mounted) return;
    await _run(() => _repo.updateReservation(r.id, {'table_ids': ids}, expectUpdatedAt: r.updatedAtRaw),
        ids.isEmpty ? '已取消排桌' : '已排桌');
  }

  /// 現場客（0061）：直接入座。從座位圖、時間軸點某一張空桌進來（[table]）＝點人數就入座
  /// （第 5 批 F-15：原本加人數、選桌、入座要好幾下）；從右下角進來＝點人數、要的話選桌，再按入座
  Future<void> _walkIn(ReservationTable? table, int? minute) async {
    // 現場客只能登記今天（入座時間由資料庫記現在時間；Codex 審查）
    if (_day != _today()) {
      showMessage(context, '現場客只能登記今天；其他天請用「新增訂位」', error: true);
      return;
    }
    final now = taipeiNow();
    final m = bizMinute(now.hour * 60 + now.minute);
    final all = (await _future).$2;
    if (!mounted) return;
    final r = await showModalBottomSheet<({int party, String name, List<String> tables})>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _WalkInSheet(
          table: table != null && table.active ? table : null, tables: _tables, minute: m, busy: busyTables(all, null, m)),
    );
    if (r == null || !mounted) return;
    await _run(
        () => _repo.addWalkIn(_store,
            date: _day, time: minuteLabel(m), party: r.party, name: r.name.isEmpty ? '現場客' : r.name, tableIds: r.tables),
        '已入座：現場客 ${r.party} 位${r.tables.isEmpty ? '' : '・桌 ${[for (final id in r.tables) _tables.where((t) => t.id == id).firstOrNull?.name].whereType<String>().join('、')}'}');
  }

  void _shareLink(ReservationSettings s) {
    // 公版：說明放哪裡、每個地方各一個網址、QR（驗收 2026-12-22）；兩家店照舊
    if (AppConfig.selfSignup) {
      showBookingLinkSheet(context, s.slug);
      return;
    }
    final url = reservationPageUrl(s.slug);
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('客人訂位頁'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('客人訂位網址', style: TextStyle(fontSize: AppType.small)),
          const SizedBox(height: 8),
          SelectableText(url, style: TextStyle(fontSize: AppType.small, color: AppColors.primary)),
        ]),
        actions: [
          TextButton(onPressed: () => openExternal(url), child: const Text('打開看看')),
          FilledButton(
            onPressed: () {
              Navigator.pop(c);
              copyAndTell(context, url, '已複製訂位頁網址');
            },
            child: const Text('複製網址'),
          ),
        ],
      ),
    );
  }

  Future<void> _add(ReservationSettings s, {String? time, List<String> tableIds = const [], DateTime? day}) async {
    final added = await Navigator.of(context).push<Object>(MaterialPageRoute(
      builder: (_) => _AddReservationScreen(
          membership: widget.membership, settings: s, day: day ?? _day, tables: _tables, initialTime: time, initialTableIds: tableIds),
    ));
    if (added == null || !mounted) return;
    if (added is DateTime && !DateUtils.isSameDay(added, _day)) {
      setState(() => _day = DateTime(added.year, added.month, added.day));
    }
    _reload();
  }

  /// 座位圖／時間軸點空桌：今天、現在或已經過去的時間就登記現場客（跟右下角「現場客」一樣：現在時間、直接入座）；
  /// 之後的時段（或別天）就開電話訂位、帶入時段與桌號
  /// （健檢 2026-11-01 Bug 5：以前選 21:00 點空桌，會被當成現在入座）
  Future<void> _tapEmpty(ReservationSettings s, ReservationTable? table, int minute) async {
    final nowMin = () {
      final n = taipeiNow();
      return bizMinute(n.hour * 60 + n.minute);
    }();
    final isNow = tapIsWalkIn(today: _day == _today(), minute: minute, nowMinute: nowMin);
    if (isNow) return _walkIn(table, minute);
    // 時間軸畫得到隔天早上 6 點以後，那一段屬於下一個營業日（Codex 審查 PR #137）
    final (day, time) = slotFromTimeline(_day, minute);
    await _add(s, time: time, tableIds: [if (table != null && table.active) table.id], day: day);
  }
}

/// 登記現場客。[table] 有值＝從座位圖、時間軸點那張空桌進來：點人數就直接入座；要寫稱呼、換桌再展開
class _WalkInSheet extends StatefulWidget {
  const _WalkInSheet({required this.table, required this.tables, required this.minute, required this.busy});
  final ReservationTable? table;
  final List<ReservationTable> tables;
  final int minute;
  final Map<String, List<String>> busy;
  @override
  State<_WalkInSheet> createState() => _WalkInSheetState();
}

class _WalkInSheetState extends State<_WalkInSheet> {
  late int? _party = widget.table == null ? 1 : null; // 右下角進來預設 1 位（老闆 2026-11-01）
  late List<String> _ids = [if (widget.table != null) widget.table!.id];
  late bool _more = widget.table == null;
  final _name = TextEditingController();
  String _asked = ''; // 選桌時已經問過的（桌＋人數）
  bool _busy = false;

  String get _pick => '${_ids.join(',')}|$_party';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _seat() async {
    final party = _party;
    if (party == null || _busy) return;
    _busy = true;
    try {
      final chosen = [for (final t in widget.tables) if (_ids.contains(t.id)) t];
      if (chosen.isNotEmpty && _asked != _pick && !await confirmTables(context, chosen: chosen, party: party, busy: widget.busy)) return;
      if (mounted) Navigator.pop(context, (party: party, name: _name.text.trim(), tables: _ids));
    } finally {
      _busy = false;
    }
  }

  Future<void> _tables() async {
    final r = await pickTables(context, tables: widget.tables, selected: _ids, party: _party ?? 1, busy: widget.busy);
    if (r == null || !mounted) return;
    setState(() => _ids = r);
    _asked = _pick;
  }

  @override
  Widget build(BuildContext context) {
    final names = [for (final id in _ids) widget.tables.where((t) => t.id == id).firstOrNull?.name].whereType<String>().join('、');
    final quick = !_more; // 點人數就入座
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('現場客・${names.isEmpty ? '' : '桌 $names・'}${minuteLabel(widget.minute)}',
                style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading, fontFeatures: tabular)),
            const SizedBox(height: 4),
            Text(quick ? '點人數，馬上入座' : '幾位', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 10),
            PartyPicker(
              value: _party,
              onPick: (v) {
                setState(() => _party = v);
                if (quick) _seat();
              },
            ),
            if (quick) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                    key: const Key('walk-in-more'), onPressed: () => setState(() => _more = true), child: const Text('寫稱呼、換桌、併桌')),
              ),
            ] else ...[
              const SizedBox(height: 12),
              TextField(
                  controller: _name, maxLength: 40, decoration: const InputDecoration(labelText: '稱呼（選填，例：王先生）', counterText: '')),
              if (widget.tables.any((t) => t.active)) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _tables,
                  icon: const Icon(Icons.table_restaurant_outlined),
                  label: Text(names.isEmpty ? '選桌（選填）' : '桌 $names'),
                ),
              ],
              const SizedBox(height: 14),
              FilledButton(
                key: const Key('walk-in-save'),
                onPressed: _party == null ? null : _seat,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                child: Text(_party == null ? '先點人數' : '入座'),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

/// 電話訂位（員工代客人輸入；不受線上訂位的天數、截止時間、每組人數限制，但會提醒超過這天的名額）
class _AddReservationScreen extends StatefulWidget {
  const _AddReservationScreen(
      {required this.membership, required this.settings, required this.day, this.existing, this.tables = const [], this.initialTime, this.initialTableIds = const []});
  final List<ReservationTable> tables; // 0061 桌位；沒設定桌位的店不顯示「位置」
  final String? initialTime; // 從座位圖／時間軸的某個時段點進來
  final List<String> initialTableIds;
  final Membership membership;
  final ReservationSettings settings;
  final DateTime day;
  final Reservation? existing; // 有值＝修改這筆訂位（老闆 2026-10-15）
  @override
  State<_AddReservationScreen> createState() => _AddReservationScreenState();
}

class _AddReservationScreenState extends State<_AddReservationScreen> {
  late DateTime _date = widget.existing?.date ?? widget.day;
  late String? _time = widget.existing?.time ?? widget.initialTime;
  late int _party = widget.existing?.party ?? 1; // 預設 1 人（老闆 2026-11-01；吧台單人座多）
  // 位置（老闆 2026-10-22：電話訂位可以選位置）
  late List<String> _tableIds = widget.existing != null ? [...widget.existing!.tableIds] : [...widget.initialTableIds];
  bool get _hasTables => _tables.any((t) => t.active) || _tableIds.isNotEmpty;
  String get _tableLabel =>
      [for (final id in _tableIds) _tables.where((t) => t.id == id).firstOrNull?.name].whereType<String>().join('、');

  // 桌位清單照訂位那一天：改了日期要換成那天的（只有那天加開的、那天不開的都不一樣；GPT CR-BK-23）
  late List<ReservationTable> _tables = widget.tables;
  late DateTime _tablesDay = widget.existing?.date ?? widget.day;

  /// 改了日期、時間、人數：要不要寄信告訴客人（ops 0362，B-22）
  bool _mailGuest = true;
  bool get _slotChanged {
    final ex = widget.existing;
    return ex != null && (!sameDay(ex.date, _date) || ex.time != _time || ex.party != _party);
  }

  Future<bool> _loadTables() async {
    final day = _date;
    if (sameDay(day, _tablesDay)) return true;
    final repo = AppScope.of(context).repo;
    final store = widget.membership.storeId;
    try {
      final r = await Future.wait<dynamic>([repo.reservationTables(store), repo.tableDaysOff(store, day, day)]);
      if (!mounted || !sameDay(day, _date)) return false;
      setState(() {
        _tables = tablesForDay(
            r[0] as List<ReservationTable>, day, {for (final o in r[1] as List<TableDayOff>) o.tableId});
        _tablesDay = day;
      });
      return true;
    } catch (_) {
      if (mounted) showMessage(context, '讀不到這天的桌位，請再試一次', error: true);
      return false;
    }
  }

  Future<void> _changeDate(DateTime d) async {
    if (sameDay(d, _date)) return;
    setState(() => _date = d);
    _loadDay();
    if (_tableIds.isEmpty || !await _loadTables() || !mounted) return;
    final open = {for (final t in _tables) if (t.active) t.id};
    final gone = [for (final id in _tableIds) if (!open.contains(id)) id];
    if (gone.isEmpty) return;
    setState(() => _tableIds = [for (final id in _tableIds) if (open.contains(id)) id]);
    showMessage(context, '原本選的桌這天沒開，請重新選位置');
  }

  Future<void> _pickTables() async {
    final time = _time;
    if (time == null) {
      showMessage(context, '請先選時段查看空桌', error: true);
      return;
    }
    if (!await _loadTables() || !mounted) return;
    List<Reservation> same = const [];
    try {
      same = await AppScope.of(context).repo.reservations(widget.membership.storeId, _date, _date);
    } catch (_) {} // 讀不到就不標「這時段有人」，仍可選
    if (!mounted) return;
    final ids = await pickTables(context,
        tables: _tables, selected: _tableIds, party: _party, busy: busyTables(same, widget.existing, tableMinuteOf(widget.existing, time)));
    if (ids != null && mounted) {
      setState(() {
        _tableIds = ids;
        _tablesOk = _tableSig; // 選桌的時候問過了，存檔不再問一次
      });
    }
  }

  /// 哪一天、幾點、幾位、坐哪幾桌：選桌時確認過的那一組（B-09）
  String get _tableSig => '${DateFormat('yyyy-MM-dd').format(_date)}|$_time|$_party|${_tableIds.join(',')}';
  String? _tablesOk;
  // 網路訂位那筆最多 50 位（資料庫限制）；電話訂位不設上限（防打錯 9999）
  int get _maxParty => widget.existing?.source == 'web' ? 50 : 9999;

  // 這一天已經有的訂位、名額（第 5 批 B-94：滿的時段沒有標，存檔才跳出來問）
  List<Reservation> _others = const [];
  ReservationSpecialDay? _special;
  DateTime? _othersDay;

  Future<void> _loadDay() async {
    final day = _date;
    final repo = AppScope.of(context).repo;
    try {
      final r = await Future.wait<dynamic>(
          [repo.reservations(widget.membership.storeId, day, day), repo.specialDays(widget.membership.storeId, day, day)]);
      if (!mounted || !sameDay(day, _date)) return;
      setState(() {
        _others = [for (final x in r[0] as List<Reservation>) if (x.id != widget.existing?.id) x];
        _special = (r[1] as List<ReservationSpecialDay>).firstOrNull;
        _othersDay = day;
      });
    } catch (_) {} // 讀不到就不標，存檔時照樣會檢查
  }

  bool get _dayReady => _othersDay != null && sameDay(_othersDay!, _date);

  bool _slotFull(String t) => _dayReady && slotOverText(widget.settings.maxGroupsPerSlot, _others, t) != null;

  /// 特殊日期關掉的時段（ops 0365）：客人訂不到，店家自己記的照樣可以
  bool _slotOff(String t) => _dayReady && _special?.slotOff(t) == true;

  /// 「這天已有 8 組・20 位」；設了上限就寫「8/20 組」，講電話的時候一眼看得到還有沒有位子
  String? get _dayLine {
    if (!_dayReady) return null;
    final lim = widget.settings.limitsFor(_date, _special);
    final act = [for (final r in _others) if (r.active && !r.walkIn) r];
    final guests = act.fold<int>(0, (t, r) => t + r.party);
    if (lim.closed) return '這天不開放線上訂位${lim.note == null ? '' : '（${lim.note}）'}，店家還是可以新增';
    if (act.isEmpty && lim.maxGroups == null && lim.maxGuests == null) return null;
    String of(int n, int? max) => max == null ? '$n' : '$n/$max';
    final full = (lim.maxGroups != null && act.length >= lim.maxGroups!) || (lim.maxGuests != null && guests >= lim.maxGuests!);
    return '這天已有 ${of(act.length, lim.maxGroups)} 組・${of(guests, lim.maxGuests)} 位${full ? '，滿了（還是可以新增）' : ''}';
  }

  // 打完電話，帶出這位客人上次留的姓名、來過幾次（B-94）
  Timer? _phoneWait;
  ({String digits, Reservation last, GuestStats? stats})? _known;
  String _knownAsked = '';

  void _phoneTyped() {
    if (_editing) return;
    final d = phoneDigitsOf(_phone.text);
    if (d == _knownAsked) return;
    _phoneWait?.cancel();
    if (_known != null && _known!.digits != d) setState(() => _known = null);
    if (d.length < 8) return;
    _phoneWait = Timer(const Duration(milliseconds: 400), () => _lookUp(d));
  }

  Future<void> _lookUp(String digits) async {
    _knownAsked = digits;
    final repo = AppScope.of(context).repo;
    final store = widget.membership.storeId;
    try {
      final all = await repo.searchReservations(store, digits);
      final found = [for (final r in all) if (phoneDigitsOf(r.phone) == digits && !r.walkIn) r]
        ..sort((a, b) => b.date.compareTo(a.date));
      if (found.isEmpty) return;
      final stats = (await repo.guestStats(store, {digits}))[digits];
      if (!mounted || phoneDigitsOf(_phone.text) != digits) return;
      setState(() {
        _known = (digits: digits, last: found.first, stats: stats);
        // 姓名還空著就直接帶上次的（Email 也是）；已經打了就不動，要換按「用這個名字」
        if (_name.text.trim().isEmpty) _useKnown();
      });
    } catch (_) {} // 查不到不影響新增
  }

  void _useKnown() {
    final r = _known!.last;
    _name.text = stripTitle(r.name);
    _title = reservationTitles.where((t) => r.name.trim().endsWith(t)).firstOrNull;
    _nameErr = null;
    if (_email.text.trim().isEmpty && (r.email ?? '').isNotEmpty) _email.text = r.email!;
  }

  /// 電話下面那一行：「王 先生・來過 5 次・上次 12/1」
  Widget _knownLine() {
    final k = _known!;
    final s = k.stats;
    final same = withTitle(_name.text, _title) == k.last.name.trim();
    final text = [
      k.last.name.trim(),
      if (s != null && s.visits > 0) '來過 ${s.visits} 次',
      if (s != null && s.noShows > 0) '未到 ${s.noShows} 次',
      '${k.last.date.isAfter(bizToday()) ? '已經訂了' : '上次'} ${DateFormat('M/d').format(k.last.date)}',
      ...?s?.profile?.tags,
      if ((s?.profile?.note ?? '').isNotEmpty) s!.profile!.note!,
    ].join('・');
    return Container(
      key: const Key('res-known'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      constraints: const BoxConstraints(minHeight: 44),
      decoration: BoxDecoration(color: AppColors.good.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(AppRadius.sm)),
      child: Row(children: [
        Icon(Icons.loyalty_outlined, size: 18, color: AppColors.good),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: AppType.small, height: 1.4))),
        if (!same) TextButton(onPressed: () => setState(_useKnown), child: const Text('用這個名字')) else const SizedBox(width: 8),
      ]),
    );
  }

  late final _name = TextEditingController(text: widget.existing == null ? '' : stripTitle(widget.existing!.name));
  // 先生／小姐（老闆 2026-10-15），存檔時接在姓名後面
  late String? _title = reservationTitles.where((t) => (widget.existing?.name ?? '').trim().endsWith(t)).firstOrNull;
  late final _phone = TextEditingController(text: widget.existing?.phone ?? '');
  late final _email = TextEditingController(text: widget.existing?.email ?? '');
  late final _note = TextEditingController(text: widget.existing?.note ?? '');
  bool get _editing => widget.existing != null;
  bool _saving = false;
  // 改到一半按返回先問（掌櫃功能測試 #20）：打開時的內容
  late final String _start = _snap();
  String _snap() => [_date, _time, _party, _tableIds.join(','), _name.text, _title, _phone.text, _email.text, _note.text].join('|');

  @override
  void initState() {
    super.initState();
    _start; // 記下打開時的內容
    _phone.addListener(_phoneTyped);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_othersDay == null) _loadDay();
  }

  @override
  void dispose() {
    _phoneWait?.cancel();
    super.dispose();
  }

  // 公版：漏填的寫在那一欄下面、捲到那一欄（試用報告 2026-12-02 B：送出才在底部說必填）；隱城／小城外照舊用提示條
  static const _inline = AppConfig.selfSignup;
  /// 現場客：選了「現場客」快選，或改的這筆本來就是現場客（改了稱呼也一樣；GPT CR-BK-07）
  bool _walkInFor(String raw) => widget.existing?.walkIn ?? (raw == _walkInName);
  (DateTime, String)? _walkInSelection;

  void _pickWalkIn(bool selected) => setState(() {
    _title = null;
    _nameErr = null;
    _phoneErr = null;
    _name.text = selected ? _walkInName : '';
    _walkInSelection = null;
    if (selected && !_editing) {
      final slot = walkInSlot(taipeiNow());
      if (!sameDay(slot.$1, _date)) _tableIds = [];
      _walkInSelection = slot;
      _date = slot.$1;
      _time = slot.$2;
      _timeErr = null;
    }
  });
  String? _timeErr, _nameErr, _phoneErr;
  final _timeKey = GlobalKey(), _nameKey = GlobalKey(), _phoneKey = GlobalKey();

  // 店家新增可以不留聯絡方式，日後修改這筆訂位也不用補填。
  // 既有聯絡方式仍不可全部清空，網路訂位維持原規則。
  bool get _contactOptional {
    final r = widget.existing;
    return r == null || r.walkIn ||
        (r.source == 'app' && r.phone.trim().isEmpty && (r.email ?? '').trim().isEmpty);
  }

  /// 中文訂位頁來的一定有電話，資料庫不收清空（GPT CR-BK-34：原本存檔才跳看不懂的錯誤）
  String? _webPhoneMissing(String phone) =>
      phone.isEmpty && widget.existing?.source == 'web' && widget.existing?.lang == 'zh' ? '客人從網路訂的，電話不能清空' : null;

  /// 公版的檢查：一次列出全部問題。
  bool _checkInline({required String? time, required String name, required String phone, required String email}) {
    setState(() {
      _timeErr = time == null ? '請選時段' : null;
      _nameErr = name.isEmpty ? '請填姓名' : null; // 先生／小姐不一定要選（第 5 批 F-15）
      _phoneErr = reservationPhoneProblem(phone, original: widget.existing?.phone) ??
          _webPhoneMissing(phone) ??
          (!_contactOptional && phone.isEmpty && email.isEmpty ? '電話和 Email 至少留一個，才聯絡得到客人' : null);
    });
    final first = [(_timeErr, _timeKey), (_nameErr, _nameKey), (_phoneErr, _phoneKey)]
        .where((x) => x.$1 != null)
        .map((x) => x.$2)
        .firstOrNull;
    final ctx = first?.currentContext;
    if (ctx != null) Scrollable.ensureVisible(ctx, duration: AppMotion.fast, alignment: 0.15);
    return first == null;
  }

  Future<void> _pickCustomTime() async {
    TimeOfDay initial = const TimeOfDay(hour: 19, minute: 0);
    final cur = _time;
    if (cur != null && cur.length == 5) {
      initial = TimeOfDay(hour: int.tryParse(cur.substring(0, 2)) ?? 19, minute: int.tryParse(cur.substring(3)) ?? 0);
    }
    final t = await showTimePicker(
      context: context,
      initialTime: initial,
      helpText: '選擇訂位時間',
      initialEntryMode: TimePickerEntryMode.input,
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null || !mounted) return;
    setState(() => _time = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
  }

  Future<void> _save() async {
    if (_saving) return; // 防連按：同一格畫面裡按兩下，按鈕還沒變灰（三份報告 2026-12-04）
    // 先把表單內容固定下來，檢查名額期間就算有人改欄位，也不會混用新舊值（Codex 審查）
    final raw = _name.text.trim();
    final walkIn = !_editing && _walkInFor(raw);
    final now = walkInSlot(taipeiNow());
    if (walkIn && ((_date, _time) != _walkInSelection || !sameDay(_date, now.$1))) {
      showMessage(context, '現場客只能現在入座，請重選現場客或改用一般訂位', error: true);
      return;
    }
    final date = walkIn ? now.$1 : _date;
    final time = walkIn ? now.$2 : _time;
    final party = _party;
    final title = _title;
    final name = withTitle(raw, title);
    final phone = _phone.text.trim();
    final email = _email.text.trim();
    final note = _note.text.trim();
    var tableIds = [..._tableIds];
    final tablesAsked = _tablesOk == _tableSig;
    if (_inline &&
        !_checkInline(time: time, name: name, phone: phone, email: email)) {
      return;
    }
    if (time == null) {
      showMessage(context, '請選時段', error: true);
      return;
    }
    if (name.isEmpty) {
      showMessage(context, '請填姓名', error: true);
      return;
    }
    // 電話可以不填（老闆 2026-10-17）；有填就要像電話
    final phoneWhy = reservationPhoneProblem(phone, original: widget.existing?.phone);
    if (phoneWhy != null) {
      showMessage(context, '$phoneWhy（可以留空白）', error: true);
      return;
    }
    final webPhone = _webPhoneMissing(phone);
    if (webPhone != null) {
      showMessage(context, webPhone, error: true);
      return;
    }
    // 時間已經過了、人數特別多：先問一句（實測 1210 #22）；現場客本來就是現在，不問；改訂位沒動日期時間、人數不問
    final ex0 = widget.existing;
    final changed = ex0 == null || !sameDay(ex0.date, date) || ex0.time != time || ex0.party != party;
    final warns = _walkInFor(raw) || !changed ? const <String>[] : reservationEntryWarnings(date, time, party, taipeiNow());
    if (warns.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('確認一下'),
          content: Text(warns.join('\n')),
          actions: [
            TextButton(key: const Key('res-entry-back'), onPressed: () => Navigator.pop(c, false), child: const Text('回去改')),
            FilledButton(
                key: const Key('res-entry-go'),
                onPressed: () => Navigator.pop(c, true),
                child: Text(_editing ? '還是儲存' : '還是新增')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _saving = true);
    final repo = AppScope.of(context).repo;
    try {
      // 超過這天的名額先確認（電話訂位可以超收，由店家決定；0052 改成每天計算）
      final same = await repo.reservations(widget.membership.storeId, date, date);
      final sp = (await repo.specialDays(widget.membership.storeId, date, date)).firstOrNull;
      if (!mounted) return; // 已離開表單：不要在沒確認的情況下新增（Codex 審查）
      // 修改時不算自己原本那筆
      final others = same.where((r) => r.id != widget.existing?.id).toList();
      final over = widget.settings.limitsFor(date, sp).overBy(others, party);
      // 每個時段最多幾組（現場客不算；改人數、改備註沒換時段不再問）
      final sameSlot = _walkInFor(raw) || widget.existing != null && widget.existing!.time == time && sameDay(widget.existing!.date, date);
      final slotOver = sameSlot ? null : slotOverText(widget.settings.maxGroupsPerSlot, others, time);
      if (slotOver != null) over.add(slotOver);
      // 那天關掉的時段（ops 0365）：名額沒有超過，只是客人訂不到
      final overQuota = over.isNotEmpty;
      final slotOff = !sameSlot && sp?.slotOff(time) == true ? _slotOffText(sp!, time) : null;
      if (slotOff != null) over.add(slotOff);
      // 現場客不佔時段名額，但這時段網路訂位已經滿了，存好後說一聲（BIZ-1218 #20）
      final walkInFull = _walkInFor(raw) ? slotOverText(widget.settings.maxGroupsPerSlot, others, time) : null;
      if (over.isNotEmpty) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(!overQuota ? '這個時段不收網路訂位' : slotOver != null && over.length == 1 ? '這個時段滿了' : '超過這天的名額'),
            content: Text('${over.join('\n')}\n${AppConfig.selfSignup ? '店家新增的訂位' : '電話訂位'}${overQuota ? '可以超收' : '照樣可以'}，還是要${_editing ? '儲存' : '新增'}嗎？'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(_editing ? '還是儲存' : '還是新增')),
            ],
          ),
        );
        if (ok != true) {
          if (mounted) setState(() => _saving = false);
          return;
        }
        if (!mounted) return;
      }
      final ex = widget.existing;
      // 改了日期、時間、人數，原本排的桌還行不行：撞到別組、坐不下先問要不要換（B-09）
      if (!walkIn && tableIds.isNotEmpty && !tablesAsked && (ex == null || ex.active && (changed || !listEquals(ex.tableIds, tableIds))) && await _loadTables()) {
        if (!mounted) return;
        final got = await askMoveTables(context,
            tables: _tables, ids: tableIds, party: party, busy: busyTables(same, ex, tableMinuteOf(ex, time)));
        if (got == null) {
          if (mounted) setState(() => _saving = false);
          return;
        }
        if (!mounted) return;
        tableIds = got;
        setState(() => _tableIds = [...got]);
      }
      String? told; // 改了日期、時間、人數之後，客人知道了沒
      if (ex != null) {
        final mail = _mailGuest;
        await repo.updateReservation(ex.id, {
          'slot_date': DateFormat('yyyy-MM-dd').format(date),
          'slot_time': time,
          'party_size': party,
          'guest_name': name,
          'phone': phone.isEmpty ? null : phone,
          'email': email.isEmpty ? null : email,
          'note': note.isEmpty ? null : note,
          'table_ids': tableIds,
        }, expectUpdatedAt: ex.updatedAtRaw);
        // 信寄不出去不影響已經存好的修改，跟店家說要打電話
        if (changed && ex.status == 'confirmed' && !ex.walkIn) {
          told = email.isEmpty ? 'no_email' : !mail ? null : await repo.mailReservationChange(ex).catchError((_) => 'failed');
        }
      } else {
        // 選了「現場客」：記成真的現場客（不佔網路訂位名額、不會被標未到；GPT CR-BK-07）
        Future<void> add(bool allowOver) async {
          final slot = walkIn ? walkInSlot(taipeiNow()) : (date, time);
          if (!sameDay(slot.$1, date)) throw Exception('message: 已換日，請重選現場客,');
          await repo.addReservation(widget.membership.storeId,
              date: date, time: slot.$2, party: party, name: name, phone: phone, email: email, note: note, tableIds: tableIds,
              walkIn: walkIn, allowOver: allowOver);
        }
        try {
          // 上面問過「還是要新增」＝已經同意超收（只是時段關掉的不算：名額剛好被訂走時再問一次）
          await add(overQuota);
        } on ReservationFull catch (full) {
          // 剛剛算的時候還有名額，存的時候被客人網路訂走了（GPT CR-BK-08）：再問一次
          if (!mounted) return;
          final go = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              key: const Key('res-full-now'),
              title: const Text('剛剛有人訂走了'),
              content: Text('${full.message}\n${AppConfig.selfSignup ? '店家新增的訂位' : '電話訂位'}可以超收，還是要新增嗎？'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('不要')),
                FilledButton(key: const Key('res-full-now-go'), onPressed: () => Navigator.pop(c, true), child: const Text('還是新增')),
              ],
            ),
          );
          if (go != true || !mounted) {
            if (mounted) setState(() => _saving = false);
            return;
          }
          await add(true);
        }
      }
      if (mounted) {
        showMessage(
            context,
            walkInFull != null
                ? '已新增現場客。$time 網路訂位已滿 ${widget.settings.maxGroupsPerSlot} 組，現場客另外加、不佔網路名額'
                : !_editing
                    ? '已新增訂位'
                    : switch (told) {
                        'queued' => '已儲存修改，通知信寄出中',
                        'no_email' => phone.isEmpty ? '已儲存修改。這位客人沒留電話和 Email，請用原本聯絡的方式告訴他' : '已儲存修改。這位客人沒有 Email，記得打電話告訴他',
                        'failed' => '已儲存修改，但通知信沒寄出去，${tellGuestText(phone)}',
                        _ => '已儲存修改',
                      },
            error: told == 'failed',
            top: AppConfig.selfSignup);
        // 新增的回訂位那天，列表跳過去（修改清單 #39：新增別天的訂位，存完看不到）
        Navigator.pop(context, _editing ? true : date);
      }
    } on StaleWrite catch (st) {
      // 打開之後別人改過這筆（GPT CR-BK-01：原本後存的會蓋掉別人剛核准的人數、排的桌）
      if (mounted) setState(() => _saving = false);
      if (mounted && await showStaleDialog(context, st, reloadLabel: '關掉重新打開') && mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        showMessage(context, friendlyError(e), error: true);
        setState(() => _saving = false);
      }
    }
  }

  /// 公版的姓名：先生／小姐、現場客放在欄位下面、一般大小（試用報告 2026-12-02 B：擠在欄位裡點不準）
  List<Widget> _nameFieldInline() => [
        TextField(
          key: _nameKey,
          controller: _name,
          maxLength: 36,
          onChanged: (_) => setState(() => _nameErr = null), // 也讓「現場客」的勾選狀態跟著變
          // 稱呼要選，先寫在欄位下面（第四份報告 Q15：沒標，送出才跳紅字）
          decoration: InputDecoration(labelText: '姓名', counterText: '', errorText: _nameErr, helperText: '稱呼可以不選'),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 10, runSpacing: 8, children: [
          for (final t in reservationTitles)
            SelectChip(
              label: Text(t),
              selected: _title == t,
              showCheckmark: false,
              onSelected: (v) => setState(() {
                _title = v ? t : null;
                _nameErr = null;
                if (v && _name.text.trim() == _walkInName) _name.clear();
              }),
            ),
          SelectChip(
            label: const Text(_walkInName),
            selected: _name.text.trim() == _walkInName,
            showCheckmark: false,
            onSelected: _pickWalkIn,
          ),
        ]),
      ];

  Widget _fieldError(String msg) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(msg, style: TextStyle(color: AppColors.bad, fontSize: AppType.small)),
      );

  @override
  Widget build(BuildContext context) => UnsavedGuard(dirty: () => _snap() != _start, busy: _saving, child: Scaffold(
        appBar: AppBar(title: Text(_editing ? '修改訂位' : (AppConfig.selfSignup ? '新增訂位' : '電話訂位'))),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event),
            title: const Text('日期'),
            trailing: Text(DateFormat('M/d（E）', 'zh_TW').format(_date), style: const TextStyle(fontSize: AppType.title)),
            onTap: () async {
              final d = await showDatePicker(
                context: context,
                initialDate: _date,
                firstDate: DateTime(2025),
                lastDate: DateTime(2100),
              );
              if (d != null && mounted) await _changeDate(d);
            },
          ),
          const SizedBox(height: 8),
          Text('時段', key: _timeKey, style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final t in widget.settings.slotsFor(_date))
              SelectChip(
                  key: Key('slot-$t'),
                  // 滿的寫「已滿」、那天關掉的寫「不開放」，還是可以選（店家可以超收，存檔前會再問；B-94、B-26）
                  label: Text('${slotChipText(t)}${_slotOff(t) ? ' 不開放' : _slotFull(t) ? ' 已滿' : ''}',
                      style: (_slotOff(t) || _slotFull(t)) && _time != t ? TextStyle(color: AppColors.muted) : null),
                  selected: _time == t,
                  onSelected: (_) => setState(() {
                        _time = t;
                        _timeErr = null;
                      })),
            // 自己選的時間（不在固定時段裡）
            if (_time != null && !widget.settings.slotsFor(_date).contains(_time))
              SelectChip(label: Text(slotChipText(_time!)), selected: true, onSelected: (_) => _pickCustomTime()),
            // 電話訂位可訂任何時間（老闆 2026-10-15）
            SelectChip(
              avatar: Icon(Icons.add, color: AppColors.primary),
              label: const Text('其他時間'),
              selected: false,
              onSelected: (_) => _pickCustomTime(),
            ),
          ]),
          if (_timeErr != null) _fieldError(_timeErr!),
          const SizedBox(height: 16),
          Text('人數', style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 6),
          PartyPicker(value: _party, max: _maxParty, onPick: (v) => setState(() => _party = v)),
          // 這天還有沒有位子（B-94）；公版另外講清楚自己新增的也佔名額（試用報告 2026-12-02 B：測試的人不確定）
          if (_dayLine != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_dayLine!, key: const Key('res-day-line'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            ),
          if (_inline && !_editing)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 12),
              child: Text('自己記的也算進這天的名額，超過會先問你',
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            )
          else
            const SizedBox(height: 12),
          // 位置（選填）：跟排桌同一個選桌畫面，可併桌、可自動選桌
          if (_hasTables) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.table_restaurant_outlined),
              title: const Text('位置（選填）'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_tableIds.isEmpty ? '不指定' : _tableLabel,
                    style: TextStyle(fontSize: AppType.title, color: _tableIds.isEmpty ? AppColors.muted : null)),
                const Icon(Icons.chevron_right),
              ]),
              onTap: _pickTables,
            ),
            const SizedBox(height: 4),
          ],
          if (_inline) ..._nameFieldInline() else TextField(
            controller: _name,
            maxLength: 36,
            onChanged: (_) => setState(() {}), // 讓「現場客」快選的勾選狀態跟著變
            decoration: InputDecoration(
              labelText: '姓名',
              counterText: '',
              // 點一下選先生／小姐，再點一次取消
              suffixIcon: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  for (final t in const ['先生', '小姐'])
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: SelectChip(
                        label: Text(t),
                        selected: _title == t,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        onSelected: (v) => setState(() {
                          _title = v ? t : null;
                          if (v && _name.text.trim() == _walkInName) _name.clear();
                        }),
                      ),
                    ),
                  // 現場客快選：名字直接填「現場客」（老闆 2026-10-20）
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: SelectChip(
                      label: const Text(_walkInName),
                      selected: _name.text.trim() == _walkInName,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      onSelected: _pickWalkIn,
                    ),
                  ),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
              key: _phoneKey,
              controller: _phone,
              maxLength: 20,
              keyboardType: TextInputType.phone,
              onChanged: _inline ? (_) => _phoneErr == null ? null : setState(() => _phoneErr = null) : null,
              decoration: _inline
                  ? InputDecoration(
                      labelText: _contactOptional ? '電話（選填）' : '電話',
                      helperText: _contactOptional ? null : '電話和 Email 至少留一個',
                      counterText: '',
                      errorText: _phoneErr,
                      errorMaxLines: 2)
                  : const InputDecoration(labelText: '電話（選填）', counterText: '')),
          if (_known != null) _knownLine(),
          const SizedBox(height: 12),
          TextField(
              controller: _email,
              maxLength: 120,
              keyboardType: TextInputType.emailAddress,
              onChanged: _inline && !_contactOptional ? (_) => _phoneErr == null ? null : setState(() => _phoneErr = null) : null,
              decoration: _inline
                  ? InputDecoration(
                      labelText: _contactOptional ? 'Email（選填）' : 'Email',
                      helperText: _editing ? null : widget.settings.selfServiceSupported
                          ? '不寄確認信，只寄提醒信：當天下午 3 點，中午、下午的客人前一天寄' : '填寫後只寄當天下午的提醒信',
                      helperMaxLines: 2,
                      counterText: '')
                  : InputDecoration(
                      labelText: _editing ? 'Email（選填）' : 'Email（選填；不寄確認信，會寄提醒信）',
                      counterText: '')),
          const SizedBox(height: 12),
          TextField(controller: _note, maxLength: 200, maxLines: 2, decoration: const InputDecoration(labelText: '備註（選填）')),
          // 改了日期、時間、人數才問：客人手上的確認信還是舊的（B-22）
          if (_slotChanged && widget.existing!.status == 'confirmed' && !widget.existing!.walkIn)
            ListenableBuilder(
              listenable: Listenable.merge([_email, _phone]),
              builder: (context, _) => Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _email.text.trim().isEmpty
                    // 有信箱的寄信、只有電話的打電話、都沒有的當場說（全店實測 2026-12-30 C10）
                    ? Text(
                        _phone.text.trim().isEmpty
                            ? '這位客人沒留電話和 Email，不會收到通知。請當場、或用原本聯絡的方式告訴他。'
                            : '這位客人沒有 Email，存好後記得打電話告訴他。',
                        key: const Key('edit-no-mail'), style: TextStyle(color: AppColors.warn, fontSize: AppType.small))
                    : CheckboxListTile(
                        key: const Key('edit-notify'),
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _mailGuest,
                        onChanged: _saving ? null : (x) => setState(() => _mailGuest = x ?? false),
                        title: const Text('寄信通知客人'),
                        subtitle: Text('信上寫新的時間、人數，和原本的', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                      ),
              ),
            ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: _saving ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : Text(_editing ? '儲存修改' : '新增訂位'),
          ),
        ]),
      ));
}

/// 訂位設定（老闆、店長；ops 0374）。店名、地址、電話、網址在「店家資料」，只有老闆
class ReservationSettingsScreen extends StatefulWidget {
  const ReservationSettingsScreen({super.key, required this.membership, required this.settings});
  final Membership membership;
  final ReservationSettings settings;
  @override
  State<ReservationSettingsScreen> createState() => _ReservationSettingsScreenState();
}

class _ReservationSettingsScreenState extends State<ReservationSettingsScreen> {
  bool get _owner => widget.membership.role == Role.owner;
  late bool _enabled = widget.settings.enabled;
  // 0054 時段自由增刪（老闆 2026-10-16）
  late final List<String> _slots = [...widget.settings.slots];
  // 0063 依星期另設時段（老闆 2026-10-18：隱城週五週六 19:00 開始）
  late final Map<int, List<String>> _wdSlots = {
    for (final e in widget.settings.weekdaySlotTimes.entries) e.key: [...e.value],
  };
  static const _wdName = ['一', '二', '三', '四', '五', '六', '日'];
  // 打開時的時段（存的時候只送改過的欄位；B-15）
  late final List<String> _wasSlots = [...widget.settings.slots];
  late final Map<int, List<String>> _wasWd = {
    for (final e in widget.settings.weekdaySlotTimes.entries) e.key: [...e.value],
  };
  // 改到一半按返回先問（掌櫃功能測試 #20）：打開時的內容
  late final String _start = _snap();
  String _snap() => [
        _enabled, _slots.join(','), _wdSlots.entries.map((e) => '${e.key}:${e.value.join(',')}').join(';'), _cutoff, _notice,
        // 公休在「營業時間與公休」改、改了馬上存好，不算這一頁沒存的修改（ops 0253 起兩家店也是）
        // 店名、地址、電話在「店家資料」改（老闆 2026-12-12）
        for (final c in [_groups, _guestsDay, _largeSize, _largeMax, _noshow, _burst, _slotGroups,
          _autoNoshow, _party, _days, _contact, ..._contactI18n.values])
          c.text,
      ].join('|');
  late String _cutoff = widget.settings.sameDayCutoff;
  // ops 0365（B-26）：線上訂位至少幾分鐘前（null＝不限）
  late int? _notice = widget.settings.webNoticeMinutes;
  // 0052 每天名額（空白＝不限）、大桌、每週公休、未到擋線上訂位
  late final _groups = TextEditingController(text: widget.settings.maxGroupsPerDay?.toString() ?? '');
  late final _guestsDay = TextEditingController(text: widget.settings.maxGuestsPerDay?.toString() ?? '');
  late final _largeSize = TextEditingController(text: '${widget.settings.largePartySize}');
  late final _largeMax = TextEditingController(text: widget.settings.maxLargePerDay?.toString() ?? '');
  late final _noshow = TextEditingController(text: '${widget.settings.noshowBlockCount}');
  // ops 0219：每個時段最多幾組（空白＝不限）；公版超過幾分鐘還沒入座標待確認（ops 0244，空白＝不標）
  late final _slotGroups = TextEditingController(text: widget.settings.maxGroupsPerSlot?.toString() ?? '');
  late final _autoNoshow = TextEditingController(text: widget.settings.autoNoshowMinutes?.toString() ?? '');
  bool get _showAutoNoshow => AppConfig.selfSignup && widget.settings.autoNoshowSupported;
  late final _burst = TextEditingController(text: '${widget.settings.webBurstLimit ?? 30}');
  // 只在公版顯示（老闆 2026-11-27：隱城／小城外這一份畫面完全不變；沒顯示時存檔不送，資料庫維持 30）
  bool get _showBurst => showBurstLimitField(widget.settings, selfSignup: AppConfig.selfSignup);
  late final Set<int> _closedDays = {...widget.settings.closedWeekdays};

  /// 公版：打開「營業時間與公休」改公休，回來照存好的公休顯示（那一頁存檔時資料庫就同步到訂位設定）
  Future<void> _openHours() async {
    final repo = AppScope.of(context).repo;
    StoreHours h;
    try {
      h = await repo.storeHours(widget.membership.storeId) ?? StoreHours(closed: _closedDays.toList()..sort(), saas: true);
    } catch (_) {
      h = StoreHours(closed: _closedDays.toList()..sort(), saas: true);
    }
    if (!mounted) return;
    final r = await Navigator.of(context).push<StoreHours>(MaterialPageRoute(
      builder: (_) => StoreHoursScreen(
        membership: widget.membership,
        hours: h,
        // 那一頁已經存好了：畫面上的、「打開時的樣子」都一起拿掉，才不會被當成這裡改的（B-15）
        onSlotsRemoved: (removed) {
          if (!mounted) return;
          setState(() {
            removeSavedSlots(_slots, _wdSlots, removed);
            removeSavedSlots(_wasSlots, _wasWd, removed);
          });
        },
        onDaySlotsRemoved: (days) {
          if (!mounted) return;
          setState(() {
            for (final e in days.entries) {
              _wdSlots[e.key] = [for (final t in _wdSlots[e.key] ?? _slots) if (!e.value.contains(t)) t];
              _wasWd[e.key] = [for (final t in _wasWd[e.key] ?? _wasSlots) if (!e.value.contains(t)) t];
            }
          });
        },
      ),
    ));
    if (r != null && mounted) {
      setState(() => _closedDays
        ..clear()
        ..addAll(r.closed));
    }
  }
  late final _party = TextEditingController(text: '${widget.settings.maxParty}');
  late final _days = TextEditingController(text: '${widget.settings.daysAhead}');
  late final _contact = TextEditingController(text: widget.settings.contactNote ?? '');
  // 其他店家資訊的英文、日文（ops 0173）；資料庫還沒有這一欄（null）就不顯示、存檔不送
  late final _contactI18n = {
    for (final l in contactNoteLangs) l: TextEditingController(text: widget.settings.contactNoteI18n?[l] ?? ''),
  };
  bool get _showContactI18n => widget.settings.contactNoteI18n != null;
  // 訂位頁開了哪些語言（第 5 批 A-24：只開中文的店，這裡還是列英文、日文兩大格）；沒讀到之前照舊都列
  List<String>? _pageLangs;
  List<(String, String)> get _noteLangs => [
        for (final (l, name) in [('en', '英文'), ('ja', '日文')])
          if (_showContactI18n && (_pageLangs?.contains(l) ?? true)) (l, name),
      ];
  bool _langsAsked = false;

  Future<void> _loadLangs() async {
    try {
      final p = await AppScope.of(context).repo.bookingProfile(widget.membership.storeId);
      if (mounted && p != null) setState(() => _pageLangs = p.langs);
    } catch (_) {} // 讀不到就照舊都列
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_langsAsked) return;
    _langsAsked = true;
    _loadLangs();
  }

  bool _saving = false;

  Future<void> _addSlot([List<String>? target]) async {
    final list = target ?? _slots;
    final last = list.isEmpty ? '19:00' : list.last;
    final t = await pickTime24(context, TimeOfDay(hour: minutesOf(last) ~/ 60, minute: minutesOf(last) % 60), help: '新增訂位時段');
    if (t == null || !mounted) return;
    final v = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    if (list.contains(v)) {
      showMessage(context, '已經有 $v 這個時段');
      return;
    }
    if (list.length >= 48) {
      showMessage(context, '時段最多 48 個', error: true);
      return;
    }
    final sorted = sortSlots([...list, v]); // 半夜的排在晚上後面（第 5 批 B-01）
    setState(() => list
      ..clear()
      ..addAll(sorted));
  }

  Future<void> _addWeekday() async {
    final free = [for (var i = 1; i <= 7; i++) if (!_wdSlots.containsKey(i)) i];
    if (free.isEmpty) return;
    final picked = await showDialog<Set<int>>(
      context: context,
      builder: (ctx) {
        final sel = <int>{};
        return StatefulBuilder(
          builder: (ctx, setD) => AlertDialog(
            title: const Text('哪幾天要另設時段？'),
            content: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final i in free)
                SelectChip(
                  label: Text('週${_wdName[i - 1]}'),
                  selected: sel.contains(i),
                  onSelected: (v) => setD(() => v ? sel.add(i) : sel.remove(i)),
                ),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
              FilledButton(onPressed: () => Navigator.pop(ctx, sel), child: const Text('確定')),
            ],
          ),
        );
      },
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    // 先複製平常的時段，再自己增刪
    setState(() {
      for (final i in picked) {
        _wdSlots[i] = [..._slots];
      }
    });
  }

  /// 線上訂位至少要多久前（ops 0365）：常用的幾個，不用打字
  Future<void> _pickNotice() async {
    const choices = [0, 30, 60, 120, 180, 240, 360, 720, 1440, 2880];
    final v = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(title: const Text('至少要多久前訂'), children: [
        for (final m in {...choices, if (_notice case final x?) x}.toList()..sort())
          SimpleDialogOption(
            key: Key('notice-$m'),
            onPressed: () => Navigator.pop(c, m),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 32),
              child: Row(children: [
                Expanded(child: Text(m == 0 ? '不限（時段到了才不收）' : '${noticeText(m)}前')),
                if ((_notice ?? 0) == m) Icon(Icons.check, color: AppColors.primary),
              ]),
            ),
          ),
      ]),
    );
    if (v != null && mounted) setState(() => _notice = v == 0 ? null : v);
  }

  Future<void> _pick(String current, void Function(String) set) async {
    final t = await pickTime24(context, TimeOfDay(hour: minutesOf(current) ~/ 60, minute: minutesOf(current) % 60));
    if (t != null) setState(() => set('${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}'));
  }

  Future<void> _save() async {
    if (_saving) return; // 防連按
    int? opt(TextEditingController c) => c.text.trim().isEmpty ? null : int.tryParse(c.text.trim());
    bool bad(TextEditingController c, int lo, int hi) {
      if (c.text.trim().isEmpty) return false;
      final v = int.tryParse(c.text.trim());
      return v == null || v < lo || v > hi;
    }
    final party = int.tryParse(_party.text.trim());
    final days = int.tryParse(_days.text.trim());
    if (bad(_groups, 1, 500) || bad(_guestsDay, 1, 2000) || bad(_largeMax, 0, 500)) {
      showMessage(context, '每天名額請填數字（空白＝不限）', error: true);
      return;
    }
    if (widget.settings.slotLimitSupported && bad(_slotGroups, 1, 500)) {
      showMessage(context, '每個時段最多幾組請填 1～500（空白＝不限）', error: true);
      return;
    }
    if (_showAutoNoshow && bad(_autoNoshow, 5, 240)) {
      showMessage(context, '座位保留請填 5～240 分鐘（空白＝不寫）', error: true);
      return;
    }
    final largeSize = int.tryParse(_largeSize.text.trim());
    final noshow = int.tryParse(_noshow.text.trim());
    if (largeSize == null || largeSize < 2 || largeSize > 50) {
      showMessage(context, '大桌人數請填 2～50', error: true);
      return;
    }
    if (noshow == null || noshow < 0 || noshow > 20) {
      showMessage(context, '未到次數請填 0～20（0＝不擋）', error: true);
      return;
    }
    final burst = int.tryParse(_burst.text.trim());
    if (_showBurst && (burst == null || burst < 5 || burst > 300)) {
      showMessage(context, '10 分鐘內最多幾筆網路訂位請填 5～300', error: true);
      return;
    }
    if (party == null || party < 1 || party > 50) {
      showMessage(context, '一組最多人數請填 1～50', error: true);
      return;
    }
    if (days == null || days < 1 || days > 60) {
      showMessage(context, '可訂天數請填 1～60', error: true);
      return;
    }
    if (_slots.isEmpty) {
      showMessage(context, '至少要有一個訂位時段', error: true);
      return;
    }
    final emptyWd = [for (final e in _wdSlots.entries) if (e.value.isEmpty) e.key];
    if (emptyWd.isNotEmpty) {
      showMessage(context, '週${_wdName[emptyWd.first - 1]}至少要有一個時段，或按「改回平常時段」', error: true);
      return;
    }
    final longLang = _showContactI18n ? contactNoteI18nTooLong({for (final e in _contactI18n.entries) e.key: e.value.text}) : null;
    if (longLang != null) {
      showMessage(context, '其他店家資訊（${longLang == 'en' ? '英文' : '日文'}）超過 300 字，請刪短一點', error: true);
      return;
    }
    setState(() => _saving = true);
    final repo = AppScope.of(context).repo;
    final store = widget.membership.storeId;
    // 只存這一頁改過的欄位；同一欄別人也改了就停下來，不要把別人剛設好的改回去（B-15）
    final was = {...bookingSettingsRow(widget.settings), 'slot_times': _wasSlots, 'weekday_slot_times': weekdaySlotsRow(_wasWd)};
    final mine = <String, Object?>{
      'enabled': _enabled,
      'slot_times': _slots,
      'weekday_slot_times': weekdaySlotsRow(_wdSlots),
      'same_day_cutoff': _cutoff,
      if (widget.settings.selfServiceSupported) 'web_notice_minutes': _notice,
      'max_groups_per_day': opt(_groups),
      'max_guests_per_day': opt(_guestsDay),
      'large_party_size': largeSize,
      'max_large_groups_per_day': opt(_largeMax),
      if (widget.settings.slotLimitSupported) 'max_groups_per_slot': opt(_slotGroups),
      if (_showAutoNoshow) 'auto_noshow_minutes': opt(_autoNoshow),
      'noshow_block_count': noshow,
      if (_showBurst) 'web_burst_limit': burst,
      'max_party': party,
      'days_ahead': days,
      'contact_note': _contact.text.trim().isEmpty ? null : _contact.text.trim(),
      if (_showContactI18n) 'contact_note_i18n': contactNoteI18nRow({for (final e in _contactI18n.entries) e.key: e.value.text}),
    };
    ReservationSettings cur = widget.settings;
    try {
      cur = await repo.reservationSettings(store) ?? widget.settings;
    } catch (_) {}
    if (!mounted) return;
    var m = mergeSettings(was, mine, bookingSettingsRow(cur));
    if (m.clash.isNotEmpty) return _stale(m.clash);
    BookedChoice? booked;
    try {
      for (var again = 0;; again++) {
        // 拿掉的時段已經有客人訂了：先問怎麼處理（B-14）。跟資料庫現在存的比（營業時間那一頁剛改的已經問過了）
        final slots = m.save.containsKey('slot_times') ? _slots : cur.slots;
        final wdSlots = m.save.containsKey('weekday_slot_times') ? _wdSlots : cur.weekdaySlotTimes;
        final gone = slotsRemoved(cur, slots, wdSlots);
        if (!mounted) return;
        booked = await askBookedImpact(context, repo, store,
            before: OpenPlan.of(cur),
            after: OpenPlan(closed: {...cur.closedWeekdays}, slots: slots, weekdaySlots: wdSlots),
            what: gone.isEmpty ? '訂位設定改了' : '拿掉 ${gone.join('、')}',
            was: booked);
        if (!mounted) return;
        if (booked == null) {
          setState(() => _saving = false);
          return;
        }
        if (m.save.isEmpty) break;
        try {
          await repo.saveReservationSettings(store, m.save, expectUpdatedAt: cur.updatedAtRaw);
          break;
        } on StaleWrite {
          // 按儲存的這一下又有人存了：再看一次，改的是別的欄位就照存；會落空的客人不一樣了要再問（Codex P1）
          final now = again < 2 ? await repo.reservationSettings(store) : null;
          if (now == null) rethrow;
          cur = now;
          m = mergeSettings(was, mine, bookingSettingsRow(cur));
          if (m.clash.isEmpty) continue;
          if (mounted) await _stale(m.clash);
          return;
        }
      }
      if (mounted) await cancelBooked(context, repo, store, booked, saved: '已儲存訂位設定');
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        showMessage(context, friendlyError(e), error: true);
        setState(() => _saving = false);
      }
    }
  }

  /// 打開這一頁之後，別人也改了同一欄：這次不存，關掉重新打開看最新的
  Future<void> _stale(List<String> fields) async {
    setState(() => _saving = false);
    final what = [for (final k in fields) bookingSettingsNames[k] ?? k].join('、');
    final go = await showStaleDialog(context, StaleWrite('你打開這一頁之後，別人改過「$what」，這次沒有存'), reloadLabel: '關掉重新打開');
    if (go && mounted) Navigator.pop(context, true);
  }

  /// 一個區塊：卡片＋圖示＋標題（試用報告 2026-12-02：訂位設定一長頁沒有分區，找不到東西）

  bool _advanced = false; // 公版：「進階」有沒有點開

  /// 到別頁設定的入口。公版：名稱＋一行說明＋箭頭（原本整句塞在按鈕裡，手機上折成兩行擠在框裡；操作驗收 2026-12-22）；
  /// 兩家店照舊是外框按鈕
  Widget _link({Key? key, required IconData icon, required String title, required String sub, required VoidCallback onTap}) =>
      AppConfig.selfSignup
          ? ListTile(
              key: key,
              contentPadding: EdgeInsets.zero,
              leading: Icon(icon, color: AppColors.primary),
              title: Text(title),
              subtitle: Text(sub, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
              trailing: Icon(Icons.chevron_right, color: AppColors.muted),
              onTap: onTap,
            )
          : OutlinedButton.icon(key: key, onPressed: onTap, icon: Icon(icon), label: Text('$title（$sub）'));

  Widget _section({required IconData icon, required String title, required List<Widget> children}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SectionCard(
          // SwitchListTile、ListTile 要自己的一層 Material，不然被卡片底色蓋住
          child: Material(
            type: MaterialType.transparency,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Icon(icon, color: AppColors.primary, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(title, style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading))),
              ]),
              const SizedBox(height: 8),
              ...children,
            ]),
          ),
        ),
      );

  Widget _hint(String t) => Text(t, style: TextStyle(color: AppColors.muted, fontSize: AppType.small));

  @override
  void initState() {
    super.initState();
    _start; // 記下打開時的內容
  }

  @override
  Widget build(BuildContext context) => UnsavedGuard(dirty: () => _snap() != _start, busy: _saving, child: Scaffold(
        appBar: AppBar(title: settingsTitle('訂位設定')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          _section(icon: Icons.storefront_outlined, title: '線上訂位', children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('開放線上訂位'),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            if (!_owner) ...[_hint('關掉或打開，老闆會收到通知。'), const SizedBox(height: 4)],
            // 訂位頁上的店名、地址、電話在「店家資料」改（老闆 2026-12-12：同一件事只在一個地方改）
            _hint(_owner ? '店名、地址與電話請到「店家資料」修改。' : '店名、地址與電話由老闆在「店家資料」修改。'),
          ]),
          _section(icon: Icons.schedule, title: '訂位時段', children: [
            Row(children: [
              if (_wdSlots.isNotEmpty) Expanded(child: _hint('平常時段')) else const Spacer(),
              TextButton.icon(onPressed: _addSlot, icon: const Icon(Icons.add, size: 18), label: const Text('新增時段')),
            ]),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final t in _slots)
                InputChip(
                  label: Text(slotChipText(t)),
                  onDeleted: () => setState(() => _slots.remove(t)),
                  deleteButtonTooltipMessage: '刪除 $t',
                ),
            ]),
            if (_slots.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('至少要有一個時段', style: TextStyle(color: AppColors.bad, fontSize: AppType.small)),
              ),
            // 0063 依星期另設時段：有設的那天用自己的時段，改這裡不影響平常的時段
            for (final i in (_wdSlots.keys.toList()..sort())) ...[
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                    child: Text('週${_wdName[i - 1]}的時段', style: TextStyle(color: AppColors.primary, fontSize: AppType.small, fontWeight: FontWeight.w600))),
                TextButton(onPressed: () => _addSlot(_wdSlots[i]), child: const Text('新增')),
                TextButton(
                    onPressed: () => setState(() => _wdSlots.remove(i)),
                    child: Text('改回平常時段', style: TextStyle(color: AppColors.muted))),
              ]),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final t in _wdSlots[i]!)
                  InputChip(
                    label: Text(slotChipText(t)),
                    onDeleted: () => setState(() => _wdSlots[i]!.remove(t)),
                    deleteButtonTooltipMessage: '刪除 $t',
                  ),
              ]),
            ],
            if (_wdSlots.length < 7)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _addWeekday,
                  icon: const Icon(Icons.event_repeat, size: 18),
                  label: const Text('依星期另設時段'),
                ),
              ),
            ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('當天訂位截止'),
                subtitle: const Text('例如設為 01:00，跨日後仍可訂當晚剩餘時段。',
                    style: TextStyle(fontSize: AppType.small)),
                trailing: Text(cutoffText(_cutoff), key: const Key('settings-cutoff'), style: const TextStyle(fontSize: AppType.title)),
                onTap: () => _pick(_cutoff, (v) => _cutoff = v)),
            if (widget.settings.selfServiceSupported)
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('至少要多久前訂'),
                  subtitle: const Text('例如設 2 小時：下午 5 點之後，就訂不到晚上 7 點的位子。店家自己新增的不受限。',
                      style: TextStyle(fontSize: AppType.small)),
                  trailing: Text(_notice == null ? '不限' : '${noticeText(_notice!)}前',
                      key: const Key('settings-notice'), style: const TextStyle(fontSize: AppType.title)),
                  onTap: _pickNotice),
          ]),
          _section(icon: Icons.groups_outlined, title: '名額與限制', children: [
            _hint('每日名額留空不限，店家新增訂位可超收'),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: TextField(controller: _groups, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '每天最多幾組'))),
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: _guestsDay, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '每天最多幾位'))),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: TextField(controller: _largeSize, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '幾位以上算大桌'))),
              const SizedBox(width: 12),
              // 半寬放不下「大桌每天最多幾組」，手機上會被截成「大桌每天最多…」
              Expanded(child: TextField(controller: _largeMax, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '大桌每天幾組'))),
            ]),
            if (widget.settings.slotLimitSupported) ...[
              const SizedBox(height: 12),
              // ops 0219（掌櫃功能測試 #1）：同一個時段被訂爆
              TextField(
                  controller: _slotGroups,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: '每個時段最多幾組',
                      helperText: '滿額後無法線上預訂，現場客不計。留空不限。',
                      helperMaxLines: 2)),
            ],
            const SizedBox(height: 12),
            TextField(controller: _party, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '線上訂位一組最多幾位')),
            const SizedBox(height: 12),
            TextField(controller: _days, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '可以訂幾天內（含今天）')),
            if (_showAutoNoshow) ...[
              const SizedBox(height: 12),
              // ops 0219（掌櫃功能測試 #3）：超過時間自動標待確認；訂位頁、確認信寫「店家會跟您確認」，不說自動取消（GPT63U #04）。
              // 第 5 批 B-25：原本藏在「進階」、叫「超過幾分鐘還沒入座，標成待確認」，看不出來客人也會看到這個數字
              TextField(
                  key: const Key('settings-hold'),
                  controller: _autoNoshow,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: '座位保留幾分鐘（客人看得到）',
                      helperText: '訂位頁和確認信會寫「座位保留 15 分鐘」。超過還沒入座，訂位會標「待確認」，不會自動取消。留空就不寫、不標。',
                      helperMaxLines: 3)),
            ],
            // 公版：防濫用、待確認這幾個平常不用動，收進「進階」（操作驗收 2026-12-22：一打開十格數字）；兩家店照舊
            if (AppConfig.selfSignup) ...[
              const SizedBox(height: 4),
              InkWell(
                key: const Key('settings-advanced'),
                onTap: () => setState(() => _advanced = !_advanced),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(children: [
                    const Expanded(child: Text('進階')),
                    Text(_advanced ? '' : '未到、大量訂位', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                    const SizedBox(width: 4),
                    Icon(_advanced ? Icons.expand_less : Icons.expand_more, color: AppColors.muted),
                  ]),
                ),
              ),
            ],
            if (!AppConfig.selfSignup || _advanced) ...[
            const SizedBox(height: 12),
            TextField(
                controller: _noshow,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '同一支電話未到幾次就不能線上訂位（0＝不擋）')),
            if (_showBurst) ...[
              const SizedBox(height: 12),
              // ops 0151：每家店自己的流量上限（原本寫死 30）
              TextField(
                  controller: _burst,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: '10 分鐘內最多幾筆網路訂位',
                      helperText: '可填 5～300 筆，建議 30 筆。超過時會請客人稍後再試。',
                      helperMaxLines: 2)),
            ],
            ],
          ]),
          _section(icon: Icons.event_busy_outlined, title: '公休與特殊日期', children: [
            // 公版（ops 0215，修改清單 #37）：這裡的公休跟「營業時間與公休」同一個，自動排班也照這裡不排人
            _hint('每週公休不開放線上訂位，也不自動排班。'),
            const SizedBox(height: 6),
            // 公休只在「營業時間與公休」改一個地方（重測 12/10；ops 0253 起兩家店也是）
              Row(children: [
                Expanded(child: Text(StoreHours(closed: _closedDays.toList()..sort()).closedText)),
                TextButton(
                  key: const Key('settings-closed-hours'),
                  onPressed: _openHours,
                  child: const Text('到「營業時間與公休」改'),
                ),
              ]),
            const SizedBox(height: 12),
            _link(
              icon: Icons.event_busy_outlined,
              title: '特殊日期',
              sub: widget.settings.selfServiceSupported ? '公休、包場、只關幾個時段、改名額' : '包場、改名額；某幾天公休也在這裡',
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SpecialDaysScreen(membership: widget.membership))),
            ),
          ]),
          _section(icon: Icons.web_outlined, title: '訂位頁與確認信', children: [
            TextField(
                controller: _contact,
                maxLength: 300,
                maxLines: 3,
                // 說明放下面（標題縮小浮到上面時，長的會被截成「…訂位頁和…」）
                decoration: InputDecoration(
                    labelText: '其他店家資訊',
                    helperText: _noteLangs.isNotEmpty
                        ? '顯示於訂位頁和確認信。請同步更新${[for (final x in _noteLangs) x.$2].join('、')}。'
                        : '顯示於訂位頁和確認信。',
                    helperMaxLines: 2)),
              for (final (l, name) in _noteLangs) ...[
                const SizedBox(height: 12),
                TextField(
                    controller: _contactI18n[l],
                    maxLength: 300,
                    maxLines: 3,
                    decoration: InputDecoration(
                        labelText: '其他店家資訊（$name）',
                        helperText: '留空則顯示中文')),
              ],
            const SizedBox(height: 8),
            // 公版階段 2 第 3 步：訂位頁的 logo、封面照、介紹、低消、資訊卡、姊妹店（老闆、店長，跟這個畫面一樣）
            _link(
              icon: Icons.palette_outlined,
              title: '訂位頁的樣子',
              sub: 'logo、封面照、介紹、低消',
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => BookingPageScreen(membership: widget.membership, settings: widget.settings)));
                if (mounted) _loadLangs(); // 那邊可能開了、關了語言
              },
            ),
            if (!AppConfig.selfSignup) const SizedBox(height: 8) else Divider(height: 1, color: AppColors.line),
            // 桌位設定的入口也放這裡（實測 1210 #18：原本只在訂位頁右上角「桌位」）
            _link(
              key: const Key('settings-tables'),
              icon: Icons.table_restaurant_outlined,
              title: '桌位',
              sub: '新增、一次加一排、併桌',
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ReservationTablesScreen(
                      storeId: widget.membership.storeId, storeName: widget.membership.storeName))),
            ),
          ]),
          // 公版階段 2 第 7 步（ops 0147）：用講的改訂位設定；AI 只提出建議，老闆確認才改。
          // 公版收進標題列的 AI 助理（老闆 2026-12-08「AI 助理只留一個入口」），這裡只留給兩家店
          if (!AppConfig.selfSignup)
            _section(icon: Icons.auto_awesome_outlined, title: '用講的改設定', children: [
              _hint('AI 會先列出建議，確認後才套用。'),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => BookingAssistantScreen(membership: widget.membership))),
                icon: const Icon(Icons.auto_awesome_outlined),
                label: const Text('用講的改訂位設定（AI）'),
              ),
            ]),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: const Text('儲存'),
          ),
        ]),
      ));
}


typedef _DaySummary = ({DateTime day, List<Reservation> list});

/// 總覽上的「今日訂位」卡片：點了進訂位管理
class ReservationSummaryCard extends StatefulWidget {
  const ReservationSummaryCard({super.key, required this.membership, this.compact = false, this.today});
  final Membership membership;
  final bool compact; // 隱城（C 版）：放在 2×2 小格裡

  /// 營業日（測試換日用；預設 bizToday()）
  @visibleForTesting
  final DateTime Function()? today;
  @override
  State<ReservationSummaryCard> createState() => _ReservationSummaryCardState();
}

class _ReservationSummaryCardState extends State<ReservationSummaryCard> with WidgetsBindingObserver, AutoRefresh {
  /// 讀到的是哪一個營業日＋那天的訂位：標題日期跟組數一起換（程式審查 PR #329：06:00 換日時，
  /// 新的還沒讀到，標題不能先跳成新日期、底下還是前一天的組數）
  Future<_DaySummary>? _future;

  /// 每次重讀加一：比較早發出、比較晚回來的自動重讀不能蓋掉已經換上的新一天（程式審查 PR #329 複審）
  int _loadGen = 0;
  // 0062（老闆 2026-10-18）：新訂位、取消、改人數的動態；看過的時間記在這支手機（每家店分開）
  List<AppNotification> _events = const [];
  DateTime? _seen;
  String get _seenKey => 'resv_seen_${widget.membership.storeId}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_future == null) {
      _future = _load();
      _loadEvents();
    }
  }

  Future<void> _loadEvents() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ms = prefs.getInt(_seenKey);
      final ev = await AppScope.of(context).repo.reservationEvents(widget.membership.storeId);
      if (!mounted) return;
      setState(() {
        // 第一次用：以前的不算新的
        _seen = ms == null ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(ms);
        _events = ev;
      });
      if (ms == null) await prefs.setInt(_seenKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {
      // 讀不到動態不影響卡片
    }
  }

  List<AppNotification> get _unread => [for (final e in _events) if (_seen == null || e.createdAt.isAfter(_seen!)) e];

  Future<void> _markSeen() async {
    final now = DateTime.now();
    setState(() => _seen = now);
    try {
      (await SharedPreferences.getInstance()).setInt(_seenKey, now.millisecondsSinceEpoch);
    } catch (_) {}
  }

  static String _ago(DateTime t) {
    final m = DateTime.now().difference(t).inMinutes;
    if (m < 1) return '剛剛';
    if (m < 60) return '$m 分鐘前';
    if (m < 24 * 60) return '${m ~/ 60} 小時前';
    return '${m ~/ (24 * 60)} 天前';
  }

  /// 卡片下方的動態列：紅點＋最新一則＋共幾則
  /// 點這一列打開最新那筆的日期（第三輪實測 #6：卡片本身固定開今天）
  Widget _eventsLine({bool compact = false, bool flat = false, void Function(DateTime? day)? onOpen}) {
    final u = _unread;
    if (u.isEmpty) return const SizedBox.shrink();
    final e = u.first;
    final color = switch (e.title) {
      '訂位取消' => AppColors.bad,
      '新訂位' || '新電話訂位' => AppColors.good,
      _ => AppColors.warn, // 改人數申請、客人改時間、通知信沒寄出去、今天不開放卻還有訂位
    };
    // 公版總覽（2026-12-17）：新動態自己一列——上面是誰、幾點、幾位，下面小字是哪一種、多久以前（GPT P0-09）
    if (flat) {
      return InkWell(
        key: const Key('res-card-event'),
        onTap: onOpen == null ? null : () => onOpen(e.refMonth),
        child: Container(
          decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
          padding: const EdgeInsets.only(top: 12, bottom: 12),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(e.body == null || e.body!.isEmpty ? e.title : e.body!,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: AppType.body, fontFeatures: tabular)),
                const SizedBox(height: 2),
                Row(children: [
                  Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                  const SizedBox(width: 6),
                  Text('${e.title}・${_ago(e.createdAt)}', style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
                ]),
              ]),
            ),
            if (u.length > 1)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text('還有 ${u.length - 1} 則', style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
              ),
            if (onOpen != null) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.chevron_right, size: 20, color: AppColors.muted)),
          ]),
        ),
      );
    }
    return InkWell(
      key: const Key('res-card-event'),
      onTap: onOpen == null ? null : () => onOpen(e.refMonth),
      child: Padding(
      padding: EdgeInsets.only(top: compact ? 6 : 10, bottom: 4),
      child: Row(children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Expanded(
          child: Text('${e.title}・${e.body ?? ''}${compact ? '' : '・${_ago(e.createdAt)}'}',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: compact ? 11 : 12, color: color)),
        ),
        if (u.length > 1)
          Container(
            margin: const EdgeInsets.only(left: 6),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(color: AppColors.bad, borderRadius: BorderRadius.circular(AppRadius.sm)),
            child: Text('${u.length}', style: const TextStyle(fontSize: AppType.caption, color: Colors.white, fontWeight: FontWeight.w600)),
          ),
        if (onOpen != null) Icon(Icons.chevron_right, size: 16, color: color),
      ]),
    ));
  }

  DateTime _today() => widget.today?.call() ?? _ReservationsScreenState._today();

  /// 「今日訂位 · 12/6（日）」（老闆 2026-12-06）
  static String _title(DateTime d) => '今日訂位 · ${d.month}/${d.day}（${const ['日', '一', '二', '三', '四', '五', '六'][d.weekday % 7]}）';

  Future<_DaySummary> _load() async {
    final d = _today();
    final list = await AppScope.of(context).repo.reservations(widget.membership.storeId, d, d);
    return (day: d, list: list);
  }

  // 示範版：客人在示範訂位頁（瀏覽器別的分頁）送出後，切回 App 馬上看得到；之後每 15 秒看一次
  // （試用報告 2026-12-02：剛回到總覽時還是 0 組、「剛剛」也不會變）。正式版照舊每分鐘。
  @override
  Duration get autoRefreshEvery => AppConfig.demo ? const Duration(seconds: 10) : const Duration(minutes: 1);
  @override
  Duration get resumeMinAge => AppConfig.demo ? Duration.zero : const Duration(seconds: 20);

  // 首頁「今日訂位」卡片：每分鐘安靜重讀組數、位數和新動態
  @override
  Future<void> autoRefresh() async {
    final gen = ++_loadGen;
    final v = await _load();
    if (!mounted || gen != _loadGen) return;
    setState(() { _future = Future.value(v); });
    await _loadEvents();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_DaySummary>(
        future: _future,
        builder: (context, snap) {
          // 換讀新的一天時，讀到之前照樣顯示上一次的日期和組數（同一組）；還沒讀到或讀取失敗就只顯示今天日期
          final title = _title(snap.data?.day ?? _today());
          final list = (snap.data?.list ?? const <Reservation>[]).where((r) => r.active).toList();
          // 訂位和現場客分開寫，跟訂位頁同一個算法（原本把現場客也算進「今日訂位」，兩頁的數字對不起來；第二份報告 2026-12-30）
          final booked = list.where((r) => !r.walkIn).toList(), walk = list.length - booked.length;
          final guests = booked.fold<int>(0, (t, r) => t + r.party);
          final sub = snap.hasError
              ? '讀取失敗，點進去重新整理'
              : !snap.hasData
                  ? '讀取中…'
                  : list.isEmpty
                      ? '今天還沒有訂位'
                      : '今天 ${booked.length} 組・$guests 位';
          // 下一組：還沒到店、時間還沒到的最早時段（過了時間還沒來的不算，掌櫃功能測試 #3）
          final waiting = [for (final r in upcomingReservations(list, taipeiNow())) slotTimeText(r.date, r.time)];
          // 卡片固定打開今天；點下面的新動態那一列才跳到那筆的日期、算看過（第三輪實測 #6）
          Future<void> open([DateTime? day, bool seen = false]) async {
            if (seen && _unread.isNotEmpty) await _markSeen();
            if (!context.mounted) return;
            await Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => later.reservationsScreen(membership: widget.membership, initialDay: day),
            ));
            if (mounted) {
              _loadGen++; // 還在讀的自動重讀作廢
              setState(() { _future = _load(); });
              _loadEvents();
            }
          }

          final ready = snap.hasData && !snap.hasError;
          if (widget.compact) {
            return Material(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.lg),
                onTap: () => open(),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(title, maxLines: 1, style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
                    ),
                    const SizedBox(height: 6),
                    if (ready && list.isNotEmpty)
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text.rich(TextSpan(children: [
                          TextSpan(text: '${booked.length}', style: const TextStyle(fontSize: AppType.display, fontWeight: FontWeight.w600, fontFeatures: tabular)),
                          TextSpan(text: ' 組 · $guests 位${walk > 0 ? ' · 現場 $walk 組' : ''}', style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
                        ])),
                      )
                    else
                      Text(ready ? '還沒有訂位' : sub, style: TextStyle(fontSize: AppType.body, color: AppColors.muted)),
                    if (waiting.isNotEmpty)
                      Text('下一組 ${waiting.first}', style: TextStyle(fontSize: AppType.caption, color: AppColors.muted, fontFeatures: tabular)),
                    _eventsLine(compact: true, onOpen: (d) => open(d, true)),
                  ]),
                ),
              ),
            );
          }
          // 公版總覽（老闆 2026-12-17）：不裝卡片、不放圖示方塊，組數和下一組放大；新動態另外一列
          final flat = FlatSections.of(context);
          return SectionCard(
            padding: EdgeInsets.zero,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              onTap: () => open(),
              child: Padding(
                padding: flat ? const EdgeInsets.fromLTRB(4, 16, 0, 4) : const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(crossAxisAlignment: flat ? CrossAxisAlignment.end : CrossAxisAlignment.center, children: [
                  if (!flat) ...[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(AppRadius.sm)),
                    child: Icon(Icons.event_seat_outlined, size: 20, color: AppColors.primary),
                  ),
                  const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
                      const SizedBox(height: 2),
                      Text.rich(
                          TextSpan(children: [
                            TextSpan(text: ready && list.isNotEmpty ? '${booked.length} 組 · $guests 位' : sub),
                            if (walk > 0)
                              TextSpan(
                                  text: '　現場 $walk 組',
                                  style: TextStyle(fontSize: AppType.small, fontWeight: FontWeight.w400, color: AppColors.muted)),
                          ]),
                          style: TextStyle(
                              fontSize: flat ? AppType.heading : AppType.title,
                              fontWeight: flat ? AppFont.heading : FontWeight.w500,
                              fontFeatures: tabular)),
                    ]),
                  ),
                  if (waiting.isNotEmpty)
                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text('下一組', style: TextStyle(fontSize: AppType.caption, color: AppColors.muted)),
                      Text(waiting.first, style: TextStyle(fontSize: flat ? AppType.heading : AppType.body, fontFeatures: tabular)),
                    ])
                  else if (!flat)
                    Icon(Icons.chevron_right, color: AppColors.muted),
                  if (flat) Padding(padding: const EdgeInsets.only(left: 4, bottom: 3), child: Icon(Icons.chevron_right, size: 20, color: AppColors.muted)),
                ]),
                if (flat) const SizedBox(height: 12),
                _eventsLine(flat: flat, onOpen: (d) => open(d, true)),
                ]),
              ),
            ),
          );
        },
      );
}

/// 訂位月曆（老闆 2026-10-14：像 iPhone 行事曆那樣一次看好幾個月、點日期跳過去）
/// 前 2 個月到後 4 個月；有訂位的日期底下畫一條線、數字＝組數；今天實心圓、選中的日期外框。
/// 訂位管理頁內嵌月曆（老闆 2026-10-17）：一次一個月、‹ › 換月；選中＝金底、今天上方一條短線、有訂位的日子下方顯示組數
class ReservationMonthCalendar extends StatefulWidget {
  const ReservationMonthCalendar(
      {super.key, required this.membership, required this.selected, required this.today, required this.onPick});
  final Membership membership;
  final DateTime selected;
  final DateTime today;
  final ValueChanged<DateTime> onPick;
  @override
  State<ReservationMonthCalendar> createState() => _ReservationMonthCalendarState();
}

class _ReservationMonthCalendarState extends State<ReservationMonthCalendar> {
  late DateTime _month = DateTime(widget.selected.year, widget.selected.month);
  Map<DateTime, int> _groups = const {};
  int _loadGen = 0;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    final from = _month, to = DateTime(_month.year, _month.month + 1, 0);
    try {
      final list = await AppScope.of(context).repo.reservations(widget.membership.storeId, from, to);
      final m = <DateTime, int>{};
      for (final r in list.where((r) => r.active)) {
        final d = DateTime(r.date.year, r.date.month, r.date.day);
        m[d] = (m[d] ?? 0) + 1;
      }
      if (mounted && gen == _loadGen) setState(() => _groups = m);
    } catch (_) {
      // 讀不到組數也能選日期
    }
  }

  void _go(int delta) {
    setState(() {
      _month = DateTime(_month.year, _month.month + delta);
      _groups = const {};
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final lead = DateTime(_month.year, _month.month, 1).weekday % 7; // 週日開頭
    final sel = DateTime(widget.selected.year, widget.selected.month, widget.selected.day);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(children: [
        Row(children: [
          IconButton(tooltip: '上個月', onPressed: () => _go(-1), icon: Icon(Icons.chevron_left, color: AppColors.primary)),
          Expanded(
            child: Text('${_month.year}年${_month.month}月',
                textAlign: TextAlign.center, style: const TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w700)),
          ),
          IconButton(tooltip: '下個月', onPressed: () => _go(1), icon: Icon(Icons.chevron_right, color: AppColors.primary)),
        ]),
        const SizedBox(height: 4),
        Row(children: [
          for (final w in const ['日', '一', '二', '三', '四', '五', '六'])
            Expanded(child: Text(w, textAlign: TextAlign.center, style: TextStyle(fontSize: AppType.small, color: AppColors.muted))),
        ]),
        const SizedBox(height: 6),
        GridView.count(
          crossAxisCount: 7,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          children: [
            for (var i = 0; i < lead; i++) const SizedBox.shrink(),
            for (var d = 1; d <= days; d++) _cell(DateTime(_month.year, _month.month, d), sel),
          ],
        ),
        TextButton(onPressed: () => widget.onPick(widget.today), child: const Text('回到今天')),
      ]),
    );
  }

  Widget _cell(DateTime d, DateTime sel) {
    final isSel = d == sel;
    final isToday = d == widget.today;
    final past = d.isBefore(widget.today);
    final n = _groups[d] ?? 0;
    final fg = isSel ? AppColors.onPrimary : (past ? AppColors.muted : AppColors.text);
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      onTap: () => widget.onPick(d),
      child: Container(
        decoration: BoxDecoration(
          color: isSel ? AppColors.primary : AppColors.cardHigh,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(color: isSel ? AppColors.primary : AppColors.line),
        ),
        child: Stack(alignment: Alignment.center, children: [
          if (isToday)
            Positioned(
              top: 5,
              child: Container(width: 10, height: 2, color: isSel ? AppColors.onPrimary : AppColors.primary),
            ),
          Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text('${d.day}',
                style: TextStyle(fontSize: AppType.title, fontWeight: isSel ? FontWeight.w700 : FontWeight.w500, color: fg, fontFeatures: tabular)),
            if (n > 0)
              Text('$n 組',
                  style: TextStyle(fontSize: AppType.micro, height: 1.1, color: isSel ? AppColors.onPrimary : AppColors.primary, fontFeatures: tabular)),
          ]),
        ]),
      ),
    );
  }
}

class ReservationCalendarScreen extends StatefulWidget {
  const ReservationCalendarScreen({super.key, required this.membership, required this.selected, required this.today});
  final Membership membership;
  final DateTime selected;
  final DateTime today;
  @override
  State<ReservationCalendarScreen> createState() => _ReservationCalendarScreenState();
}

class _ReservationCalendarScreenState extends State<ReservationCalendarScreen> {
  late final DateTime _from = DateTime(widget.today.year, widget.today.month - 2, 1);
  late final DateTime _to = DateTime(widget.today.year, widget.today.month + 5, 0);
  Map<DateTime, int> _groups = const {};
  final _selectedKey = GlobalKey();
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
    // 打開時捲到選中的那個月
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _selectedKey.currentContext;
      if (c != null) Scrollable.ensureVisible(c, alignment: 0.05);
    });
  }

  Future<void> _load() async {
    try {
      final list = await AppScope.of(context).repo.reservations(widget.membership.storeId, _from, _to);
      final m = <DateTime, int>{};
      for (final r in list.where((r) => r.active)) {
        final d = DateTime(r.date.year, r.date.month, r.date.day);
        m[d] = (m[d] ?? 0) + 1;
      }
      if (mounted) setState(() => _groups = m);
    } catch (_) {
      // 讀不到訂位數也能選日期
    }
  }

  @override
  Widget build(BuildContext context) {
    final months = [for (var m = DateTime(_from.year, _from.month); !m.isAfter(_to); m = DateTime(m.year, m.month + 1)) m];
    final sel = DateTime(widget.selected.year, widget.selected.month, widget.selected.day);
    return Scaffold(
      appBar: AppBar(
        title: const Text('選擇日期'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, widget.today), child: const Text('今天')),
          const SizedBox(width: 8),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('底線＝當天有訂位（數字是組數）', style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
          const SizedBox(height: 8),
          for (final m in months)
            Container(
              key: m.year == sel.year && m.month == sel.month ? _selectedKey : null,
              padding: const EdgeInsets.only(top: 16, bottom: 8),
              child: _month(m, sel),
            ),
        ]),
      ),
    );
  }

  Widget _month(DateTime m, DateTime sel) {
    final isThisMonth = m.year == widget.today.year && m.month == widget.today.month;
    final days = DateTime(m.year, m.month + 1, 0).day;
    final lead = DateTime(m.year, m.month, 1).weekday - 1; // 週一開頭
    final cells = <Widget>[
      for (var i = 0; i < lead; i++) const SizedBox.shrink(),
      for (var d = 1; d <= days; d++) _dayCell(DateTime(m.year, m.month, d), sel),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${m.year == widget.today.year ? '' : '${m.year} 年 '}${m.month} 月',
          style: TextStyle(fontSize: AppType.heading, fontWeight: FontWeight.w700, color: isThisMonth ? AppColors.primary : AppColors.text)),
      const SizedBox(height: 10),
      Row(children: [
        for (final w in const ['一', '二', '三', '四', '五', '六', '日'])
          Expanded(child: Text(w, textAlign: TextAlign.center, style: TextStyle(fontSize: AppType.small, color: AppColors.muted))),
      ]),
      const SizedBox(height: 6),
      GridView.count(
        crossAxisCount: 7,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        childAspectRatio: 0.95,
        children: cells,
      ),
    ]);
  }

  Widget _dayCell(DateTime d, DateTime sel) {
    final isToday = d == widget.today;
    final isSel = d == sel;
    final n = _groups[d] ?? 0;
    return InkWell(
      customBorder: const CircleBorder(),
      onTap: () => Navigator.pop(context, d),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isToday ? AppColors.primary : null,
            border: isSel && !isToday ? Border.all(color: AppColors.primary, width: 1.5) : null,
          ),
          child: Text('${d.day}',
              style: TextStyle(
                fontSize: AppType.title,
                fontWeight: isToday || isSel ? FontWeight.w700 : FontWeight.w500,
                color: isToday ? AppColors.onPrimary : AppColors.text,
                fontFeatures: tabular,
              )),
        ),
        const SizedBox(height: 2),
        SizedBox(
          height: 17, // 字從 10 放大到 12，高度跟著加（2026-11-12）
          child: n == 0
              ? null
              : Column(children: [
                  Container(width: 18, height: 2, color: AppColors.primary),
                  Text('$n', style: TextStyle(fontSize: AppType.micro, height: 1.2, color: AppColors.primary, fontFeatures: tabular)),
                ]),
        ),
      ]),
    );
  }
}

/// 電話訂位名字的「現場客」快選（老闆 2026-10-20）
const _walkInName = '現場客';

/// 稱謂（老闆 2026-10-15）：訂位姓名後面接「先生」或「小姐」
const reservationTitles = ['先生', '小姐'];
bool hasTitle(String name) => reservationTitles.any((t) => name.trim().endsWith(t));
String stripTitle(String name) {
  var n = name.trim();
  for (final t in reservationTitles) {
    if (n.endsWith(t)) n = n.substring(0, n.length - t.length).trim();
  }
  return n.isEmpty ? name.trim() : n;
}

String withTitle(String raw, String? title) {
  final n = raw.trim();
  if (n.isEmpty || title == null || n.endsWith(title)) return n;
  final base = stripTitle(n);
  final out = '$base $title';
  return out.length > 40 ? out.substring(0, 40) : out;
}

/// 「12:00 這個時段不收網路訂位（中午包場）」
String _slotOffText(ReservationSpecialDay s, String time) => '$time 這個時段不收網路訂位${(s.note ?? '').isEmpty ? '' : '（${s.note}）'}';

/// 訂位頁的三種看法
enum _ResView { list, timeline, floor }
