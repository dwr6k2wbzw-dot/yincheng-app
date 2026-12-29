// 早餐店、小吃店的「點單」分頁（ops 0274、0278；老闆 2026-12-16 簡化：設定簡單、一鍵或一滑就結帳、不要變成負擔）。
// 取代原本的「訂位」分頁。兩個畫面一鍵切換、記在這台裝置（`pos_view_<店>`）：
//   櫃檯：分類（「常用」在第一個）、餐點按鈕（按一下就加，不跳選項框）、購物車（正在看的那一行下面是快速選項），
//         最下面固定結帳區：主按鈕「現金收訖 $X」一下就好；收 100／500／1000 顯示找零；行動支付；先做後收。
//         店家選先做後收的，主按鈕是「送出・稍後收」。打開一滑結帳的，主按鈕換成滑桿。
//   出單（畫面上叫「看單」，櫃檯叫「點單」；老闆 2026-12-22）：進行中／待收款／今天，一張單一顆「完成」；已完成還沒收錢的留在待收款、標紅。
// 全螢幕（`PosScreen(full: true)`，老闆 2026-12-22「平板取代出單機」）：點單頁右上「全螢幕」另開一頁，沒有 App 的外框；
//   看單的進行中換成一張單一欄、整欄高的大字單子（`_ticketRail`／`_ticket`，字跟著欄寬放大，「⋯」可以調一排幾張），
//   螢幕不會自己關（`setWakeLock`），點完單、放著沒動自己回看單（`_armIdle`）。這台記著（`pos_full_<店>`），下次打開直接回全螢幕。
// 結帳是一個交易（建單＋收款），同一張單重按不會收兩次；沒回應時先查這張單成立了沒。
// 購物車存在這台裝置（點到一半接電話、切頁不會不見）。
// 早餐店、飲料店重新最佳化（老闆 2026-12-22；ops 0343、0344）：
//   大小杯的餐點一格放兩個價錢，按大杯那邊就是大杯（`_sizeButtons`）；甜度、冰塊這種每次都要問的不先幫忙選，
//   沒選不能結帳，「跟上一杯一樣」一下帶過來（`lib/widgets/pos_option_panel.dart`）；份數、一樣的備註可以直接打；
//   折扣、招待在「預訂・折扣・備註」；熟客的「老樣子」是分類列的一格，按一下整份加進來。
//   看單：做好一樣點一樣；「合計」是在做的合起來一共幾份；全螢幕「⋯」的「這台只看…」給煎台、飲料各放一台平板用。
import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/data_changes.dart';
import '../data/member_perms.dart';
import '../data/models.dart';
import '../data/pos.dart';
import '../data/pos_kitchen.dart';
import '../data/pos_park.dart';
import '../data/pos_preset.dart';
import '../data/pos_wait.dart';
import '../data/repository.dart';
import '../data/store_features.dart';
import '../data/subscription.dart' show isReadOnlyMessage;
import '../services/clock.dart';
import '../services/voice.dart';
import '../services/wake_lock.dart';
import '../theme.dart';
import '../widgets/auto_refresh.dart';
import '../widgets/common.dart';
import '../widgets/number_field.dart';
import '../widgets/pos_bill_card.dart';
import '../widgets/pos_collect_sheet.dart';
import '../widgets/pos_dialogs.dart';
import '../widgets/pos_format.dart';
import '../widgets/slide_hint.dart';
import '../widgets/pos_label_print.dart';
import '../widgets/pos_menu_copy.dart';
import '../widgets/pos_option_panel.dart';
import '../widgets/pos_order_info_sheet.dart';
import '../widgets/pos_pay_choice.dart';
import '../widgets/pos_refund_sheet.dart';
import '../widgets/pos_split_sheet.dart';
import '../widgets/pos_table_board.dart';
import '../widgets/pos_totals.dart';
import '../widgets/pos_wait_sheet.dart';
import '../widgets/read_only.dart';
import '../widgets/swipe_to_confirm.dart';
import '../widgets/time_picker24.dart';
import '../widgets/unsaved_guard.dart';
import 'pos_cash_count.dart';
import 'pos_day_sheet.dart';
import 'pos_menu_screen.dart';
import 'pos_setup_screen.dart';

export '../widgets/pos_format.dart' show timeText;

/// 點單頁、總覽卡片要不要寫今天收了多少（GPT CR-DB-10／POS-10）：照「營收」那一塊的權限和全店開關，
/// 營收被關掉的店長、正職看不到金額（原本只看身分）
bool posMoneyVisible(BuildContext context, Membership m) {
  bool staffMoney;
  try {
    staffMoney = AppScope.of(context).staffMoney;
  } catch (_) {
    staffMoney = !AppConfig.selfSignup;
  }
  return revenueMoneyVisible(m, staffMoney: staffMoney, saas: AppConfig.selfSignup);
}

/// 存一份在這台（null＝刪掉）。裝置滿了沒存成：套件自己記的那一份已經先改了，改回原本的，
/// 不然下一次會把沒存成的當成存好了（畫面上說沒存、之後卻自己送出去）
Future<bool> _savePref(SharedPreferences p, String key, String? value) async {
  final was = p.getString(key);
  Future<bool> put(String? v) async {
    try {
      return await (v == null ? p.remove(key) : p.setString(key, v));
    } catch (_) {
      return false;
    }
  }

  if (await put(value)) return true;
  await put(was);
  return false;
}

/// 剛拿掉的一樣；[discount]、[guest]＝拿掉的是最後一樣時一起拿掉的折扣、老樣子的稱呼
typedef _Undo = ({PosDraftLine line, int index, String name, PosDiscount? discount, String? guest});

class PosScreen extends StatefulWidget {
  const PosScreen({super.key, required this.membership, this.full = false});
  final Membership membership;

  /// 全螢幕（店裡的平板取代出單機）：沒有 App 的外框，看單放大、螢幕不會自己關、點完單自己回看單
  final bool full;

  @override
  State<PosScreen> createState() => _PosScreenState();
}

// 結帳方式 [PosPayPick]：現金（given 是客人給的面額，null＝剛好）、其他收款方式、先做後收（later）、
// 分開付（split，ops 0368：先分好、一次送出）、先送出再一個一個收（each，ops 0375）

/// 剛送出的那一張（狀態列寫收多少、找多少）；[parts]＝分開付的每一筆
typedef _Last = ({String id, int number, int total, String method, int? given, List<PosPart> parts});

class _PosScreenState extends State<PosScreen>
    with WidgetsBindingObserver, AutoRefresh {
  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;

  PosMenu? _menu;
  List<PosOrder> _orders = const [];
  Object? _err;
  bool _counter = true;
  PosBoardTab _tab = PosBoardTab.active;
  String _q = '';
  final Set<String> _seenPending = {};
  bool _firstOrders = true;
  bool _busy = false;

  /// 送出沒回應、也查不到單有沒有成立：先不能改這張單、訂單代號留著，
  /// 再按一次結帳用同一個代號確認（不會重複收錢；Codex P2）
  bool _unsure = false;

  /// 這份購物車按過送出、還沒確定有沒有成立（存在手機裡；重開 App 先用原本的訂單代號查，GPT CR-POS-04）
  bool _sent = false;

  // 櫃檯正在點的這張單
  List<PosDraftLine> _lines = const [];
  int _active = -1; // 正在看的那一行（下面有快速選項）
  String? _dineOverride; // null＝照店家預設
  String _source = 'counter';
  String? _cat;
  PosOrder? _editing; // 改單
  /// 這台改單存好之後的版本（還在改同一張單時用；換單、清掉就歸零）
  String? _editVersion;
  PosOrder? _parent; // 追加單
  String _clientKey = const Uuid().v4();
  final _guest = TextEditingController();
  final _tail = TextEditingController();
  final _note = TextEditingController();
  PosPayPick? _pick; // null＝照店家預設（先收後做：現金剛好；先做後收：稍後收）
  List<PosPart> _parts = const []; // 分開付的每一筆（[_pick] 是 split 才有；ops 0368）
  List<PosParked> _parked = const []; // 先放著的單（只在這台）
  PosWaitBox _waiting = const PosWaitBox(); // 斷網時先記著、等網路的單（只在這台；測試報告 E-16）
  bool _sendingWait = false;
  PosDiscount? _discount; // 這張單的折扣（ops 0344）
  String? _presetGuest; // 按老樣子自動填進去的稱呼（不是店員打的）
  List<PosPreset> _presets = const []; // 熟客的老樣子（ops 0344）
  PosStation _station = const PosStation(); // 全螢幕：這台只看哪幾類（記在這台 `pos_station_<店>`）
  /// 剛打勾的那幾份（[PosPiece.key]）：打成什麼、什麼時候寫好（還在寫是 null）。重讀回來的若是打勾之前的資料，照這裡的，畫面不會閃回去
  final Map<String, ({bool done, DateTime? saved})> _ticks = {};
  _Last? _last;
  DateTime? _pickupAt; // 電話預訂：幾點來拿
  int _fails = 0; // 連續讀不到幾次（2 次以上才說連不上，不要一閃一閃；GPT 第二輪 P1-07）
  bool _noNet = false; // 最近一次讀不到是因為沒網路（不是資料庫出錯）
  _Undo? _undo; // 剛拿掉一樣：10 秒內可以復原
  Timer? _undoTimer;

  /// 剛做完的事（收好了、完成了、賣完了）：寫在上面那條狀態列，不蓋按鈕（GPT 第四輪 P1-5、P2-1）；
  /// 有 [undo] 的旁邊多一顆「復原」（或 [label] 寫的字）
  ({String text, IconData icon, Color color, VoidCallback? undo, String label})? _flash;
  Timer? _flashTimer;
  String? _shortText; // 正在提醒哪一樣還沒選（選好就收掉）
  List<PosTable> _tables = const [];
  String? _tableId; // 櫃檯內用選的桌子（ops 0280）
  final _gridCtl = ScrollController();
  final _cartCtl = ScrollController();
  final _chipCtl = ScrollController(); // 收款那一排：換下一張單就回到最前面（收 100）
  final _payKey = GlobalKey();
  final _activeLineKey = GlobalKey();
  bool _cartOpen = false; // 手機：明細平常收成一行，點了才全部打開（老闆 2026-12-17「明細擋到菜單」）
  double _payH = 200; // 下面結帳區實際多高（量到再換）

  // ---- 全螢幕（店裡的平板取代出單機，老闆 2026-12-22）----
  int? _cols; // 看單一排幾張（null＝照螢幕寬度；記在這台 `pos_cols_<店>`）
  bool _autoBack = true; // 點完單、放著沒動：自己回看單（記在這台 `pos_back_<店>`）
  Timer? _idle;
  Timer? _minute; // 時鐘、「幾分鐘前」：每半分鐘重畫一次
  Timer? _quietTimer;
  DateTime _quietUntil = DateTime(2000); // 自己切回看單後不到一秒內不收點按（手正要按餐點，不要剛好按到「完成」）
  DateTime? _lastAt; // 上一單什麼時候送出的（看單只提一下子）
  bool _fullOpening = false;
  static bool _demoFullUsed = false;
  bool _wantFull = false; // 這台上次開著全螢幕：等購物車拿回來再開（Codex P1）
  bool _cartRestored = false; // 手機裡存的購物車拿回來了沒；還沒拿回來不能存（會用空的蓋掉存檔）
  ValueNotifier<Membership?>? _fullMember; // 開著的全螢幕那一頁用的身分：這一頁的身分變了就跟著換，這一頁不見了就關掉（Codex P1）
  final _railCtl = ScrollController();

  @override
  Duration get autoRefreshEvery => const Duration(seconds: 10);

  @override
  bool get autoRefreshPaused =>
      shownTab.value != null && shownTab.value != '點單';

  @override
  void initState() {
    super.initState();
    if (widget.full) {
      _counter = false; // 全螢幕一進來就是看單：平板平常就放著看單
      setWakeLock(true);
      _minute = Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted) setState(() {});
      });
    }
    _loadView();
    posMenuChanged.addListener(_reloadMenu); // 菜單頁改了菜單：回來就是新的（Codex P2）
  }

  @override
  void didUpdateWidget(PosScreen old) {
    super.didUpdateWidget(old);
    // 老闆在別台改了這個人的權限：開著的全螢幕跟著用新的身分（今日金額要跟著藏起來）
    final n = _fullMember;
    if (n != null && n.value != widget.membership) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_fullMember == n) n.value = widget.membership;
      });
    }
  }

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 第一次讀要等 initState 結束才能用 AppScope（在 initState 裡讀會出錯、畫面變成錯誤；Codex P2）
    if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void dispose() {
    posMenuChanged.removeListener(_reloadMenu);
    _undoTimer?.cancel();
    _flashTimer?.cancel();
    _idle?.cancel();
    _minute?.cancel();
    _quietTimer?.cancel();
    if (widget.full) setWakeLock(false);
    // 這一頁不見了（權限被關掉、換店、登出）：開著的全螢幕跟著關
    final n = _fullMember;
    _fullMember = null;
    if (n != null) WidgetsBinding.instance.addPostFrameCallback((_) => n.value = null);
    _railCtl.dispose();
    _gridCtl.dispose();
    _cartCtl.dispose();
    _chipCtl.dispose();
    _guest.dispose();
    _tail.dispose();
    _note.dispose();
    super.dispose();
  }

  PosSettings get _settings => _menu?.settings ?? const PosSettings();

  /// 折扣前、折掉多少、要收多少
  int get _sum => draftTotal(_lines);
  int get _off => _discount?.amountOf(_sum) ?? 0;
  int get _total => _sum - _off;

  /// 折扣比這張單多（打錯一位，或折好之後又拿掉餐點）：不能一路按成免費，先改折扣（實測 2026-12-30 A03）
  bool get _discountTooBig => _canDiscount && (_discount?.tooMuchFor(_sum) ?? false);

  Future<void> _fixDiscount() async {
    final d = await askPosDiscount(context, _discount, sum: _sum);
    if (d != null && mounted) _up(() => _discount = d);
  }

  /// 還不能送的原因，主按鈕直接寫；按了照樣走 [_checkout]，會停在那一杯、或打開折扣
  String? get _notYet => _lines.isEmpty || _busy || _unsure || _menu == null
      ? null
      : draftMissingText(_lines, _menu!) ?? (_discountTooBig ? '折扣比這張單多，先改折扣' : null);

  /// 這個人能不能打折（老闆可以關掉正職、兼職的；真正擋的是資料庫）
  bool get _canDiscount => widget.membership.isManager || _settings.staffDiscount;
  String get _dine => _dineOverride ?? _settings.defaultDine;
  PosPayPick get _payPick {
    final PosPayPick usual = (method: _settings.payFirst ? 'cash' : 'later', given: null);
    final p = _pick ?? usual;
    // 客人給的錢比現在的合計少（又加了餐點）：回到剛好
    if (p.method == 'cash' && p.given != null && p.given! < _total)
      return (method: 'cash', given: null);
    // 只剩 1 元以下沒有東西好分：照平常的
    if (p.method == 'each' && _total <= 1) return usual;
    // 分好之後又加了餐點：加起來對不上，重新分
    if (p.method == 'split' && posPartsSum(_parts) != _total) return usual;
    return p;
  }

  Future<void> _loadView() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() => _waiting = posWaitFrom(p.getString(_waitKey))); // 一打開就連不上，也看得到先記著的單
      if (widget.full) {
        setState(() {
          _cols = p.getInt('pos_cols_$_store');
          _autoBack = p.getBool('pos_back_$_store') ?? true;
          _station = PosStation({...?p.getStringList('pos_station_$_store')});
        });
        return;
      }
      final v = p.getString('pos_view_$_store');
      if (v != null) setState(() => _counter = v != 'board');
      // 這台上次開著全螢幕（店裡的平板）：打開點單就直接回全螢幕。示範版網址帶 pos=full 也是（預覽、截圖用，一次開網頁只帶一次）
      final byLink = AppConfig.demo && !_demoFullUsed && Uri.base.queryParameters['pos'] == 'full';
      if (byLink || p.getBool(posFullKey(_store)) == true) {
        if (byLink) _demoFullUsed = true;
        _wantFull = true;
        _maybeAutoFull();
      }
    } catch (_) {}
  }

  /// 這台記著全螢幕：菜單讀到、點到一半的單拿回來之後才開（太早開會用空的購物車蓋掉手機裡存的那份；Codex P1）
  void _maybeAutoFull() {
    if (!_wantFull || !_cartRestored || widget.full || !mounted) return;
    _wantFull = false;
    WidgetsBinding.instance.addPostFrameCallback((_) => _openFull(auto: true));
  }

  void _setView(bool counter) {
    setState(() => _counter = counter);
    if (widget.full) {
      // 全螢幕每次都從看單開始，不改一般畫面記的那一邊
      _armIdle();
      return;
    }
    SharedPreferences.getInstance()
        .then((p) =>
            p.setString('pos_view_$_store', counter ? 'counter' : 'board'))
        .ignore();
  }

  // ---------------- 全螢幕（店裡的平板取代出單機） ----------------
  /// 開全螢幕：另一頁蓋上來，這一頁先停著（自動更新只在最上面那一頁跑），關掉回來再整批重讀
  Future<void> _openFull({bool auto = false}) async {
    if (widget.full || _fullOpening || !mounted) return;
    if (_editing != null || _parent != null || _busy || _unsure) {
      if (!auto) _say('先把這張單送出或清掉，再開全螢幕', color: AppColors.warn, icon: Icons.info_outline);
      return;
    }
    if (ModalRoute.of(context)?.isCurrent == false) return; // 上面蓋著別的頁面
    _fullOpening = true;
    try {
      // 點到一半的先存好，全螢幕那邊接著點；這邊畫面上的先放掉（手機裡存的那份不動）。
      // 手機裡存的還沒拿回來就不存：這時候畫面上是空的，存了會把那份蓋掉
      if (_cartRestored && !await _saveCart()) {
        // 這台存不下來（瀏覽器儲存空間滿了）：留在原畫面，點到一半的單不能丟（Codex P2）
        if (!auto && mounted) {
          _say('裝置沒存下點到一半的單，先不開全螢幕。請確認瀏覽器儲存空間', color: AppColors.bad, icon: Icons.warning);
        }
        return;
      }
      final p = await SharedPreferences.getInstance();
      await p.setBool(posFullKey(_store), true);
      if (!mounted) return;
      setState(_forgetDraft);
      _cartRestored = false; // 回來重讀之前，這邊畫面上的不算數
      final member = _fullMember = ValueNotifier<Membership?>(widget.membership);
      final store = _store;
      await Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
        // 不用會從左邊滑回上一頁的換頁：在看單左右滑單子時不能滑一滑就退出去
        pageBuilder: (_, __, ___) => _PosFullHost(member: member, storeId: store),
        transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
        transitionDuration: AppMotion.fast,
        reverseTransitionDuration: AppMotion.fast,
      ));
    } catch (_) {
      // 存不了記號（瀏覽器儲存空間滿了）：照樣留在一般畫面
    } finally {
      _fullOpening = false;
      _fullMember = null;
    }
    if (!mounted) return;
    // 全螢幕那邊點的、收的、點到一半的：回來照現在的重讀（那邊進來的掃碼單已經念過，這次不再念）
    _firstOrders = true;
    setState(_forgetDraft);
    await _load();
  }

  /// 只放掉畫面上這張單（手機裡存的購物車不動）：開全螢幕前、回來後用，接著照存的那份拿回來
  void _forgetDraft() {
    _undoTimer?.cancel();
    _undo = null;
    _unsure = false;
    _sent = false;
    _pickupAt = null;
    _tableId = null;
    _backToTables = false;
    _cartOpen = false;
    _lines = const [];
    _active = -1;
    _editing = null;
    _editVersion = null;
    _parent = null;
    _guest.clear();
    _tail.clear();
    _note.clear();
    _dineOverride = null;
    _source = 'counter';
    _pick = null;
    _parts = const [];
    _discount = null;
    _presetGuest = null;
    _clientKey = const Uuid().v4();
  }

  bool _leaving = false;

  /// 離開全螢幕（右上角的鈕、裝置的返回鍵都走這裡）：送出中不能離開；改單、追加單點到一半不會存在這台，先問要不要放棄（Codex P2）
  Future<void> _exitFull() async {
    if (_leaving) return;
    if (_busy) {
      showMessage(context, '正在送出，等一下再離開');
      return;
    }
    _leaving = true;
    try {
      if ((_editing != null || _parent != null) && !await confirmDiscard(context)) return;
      try {
        await (await SharedPreferences.getInstance()).remove(posFullKey(_store));
      } catch (_) {}
      if (mounted) Navigator.of(context).pop();
    } finally {
      _leaving = false;
    }
  }

  /// 在點單那邊：購物車是空的、放著沒動就回看單（剛送出一張等 6 秒，其他等 40 秒）。點到一半、改單中、視窗開著都不動。
  void _armIdle({bool justSent = false}) {
    _idle?.cancel();
    if (!widget.full || !_autoBack || !_counter) return;
    _idle = Timer(Duration(seconds: justSent ? 6 : 40), () {
      if (!mounted || !_counter || !_autoBack) return;
      if (_lines.isNotEmpty || _editing != null || _parent != null || _busy || _unsure || _undo != null ||
          ModalRoute.of(context)?.isCurrent == false) {
        _armIdle(); // 還在忙：晚點再看
        return;
      }
      _quietUntil = DateTime.now().add(const Duration(milliseconds: 800));
      _quietTimer?.cancel();
      _quietTimer = Timer(const Duration(milliseconds: 850), () {
        if (mounted) setState(() {});
      });
      _setView(false);
    });
  }

  void _setAutoBack(bool v) {
    setState(() => _autoBack = v);
    _armIdle();
    SharedPreferences.getInstance().then((p) => p.setBool('pos_back_$_store', v)).ignore();
  }

  /// 看單一排幾張：沒調過照螢幕寬度；這台調過照調的
  int _railCols(double width) => posRailCols(width, _cols);

  /// 字大一點＝一排少一張；字小一點＝一排多一張（記在這台）
  void _stepCols(int by) {
    final width = MediaQuery.sizeOf(context).width;
    final next = (_railCols(width) + by).clamp(1, posRailMost(width)).toInt();
    setState(() => _cols = next);
    SharedPreferences.getInstance().then((p) => p.setInt('pos_cols_$_store', next)).ignore();
  }

  Future<void> _load() async {
    final asked = DateTime.now();
    try {
      final r = await Future.wait(
          [_repo.posMenu(_store), _repo.posOrders(_store, bizToday())]);
      // 桌子：內用時可以選（讀不到就當沒有，不擋點單）
      final tables = await _repo.posTables(_store).catchError((_) => const <PosTable>[]);
      final presets = await _repo.posPresets(_store).catchError((_) => const <PosPreset>[]);
      if (!mounted) return;
      setState(() {
        _presets = presets;
        _setTables([for (final t in tables) if (t.active) t]);
        _menu = r[0] as PosMenu;
        _takeOrders(r[1] as List<PosOrder>, asked);
        _err = null;
        _lastFull = DateTime.now();
        _fullDay = bizToday();
      });
      _fails = 0;
      await _restoreCart();
      _cartRestored = true;
      await _changeParked((now) => now);
      await _changeWaiting((now) => now);
      _sendWaiting().ignore();
      _maybeAutoFull();
      if (mounted && _menu!.isEmpty) askPosMenuCopySources(context, widget.membership);
    } catch (e) {
      if (mounted) setState(() => _err = e);
    }
    markRefreshed();
  }

  // 只抓有變動的單（老闆 2026-12-16）：每 5 分鐘、換營業日、或一次變動太多時才整批重抓
  DateTime? _lastFull;
  DateTime? _fullDay;

  @override
  Future<void> autoRefresh() async {
    final asked = DateTime.now();
    try {
      final today = bizToday();
      final since = posDeltaSince(_orders);
      final full = since == null ||
          _lastFull == null ||
          _fullDay != today ||
          DateTime.now().difference(_lastFull!) >= const Duration(minutes: 5);
      var didFull = full;
      List<PosOrder> list;
      // 有連上 Wi-Fi、外面卻不通的時候，瀏覽器會等好幾分鐘才說失敗：等 15 秒就當連不上（E-16）
      if (full) {
        list = await _repo.posOrders(_store, today).timeout(_readWait);
      } else {
        final changed = await _repo.posOrdersChanged(_store, since).timeout(_readWait);
        if (changed.length >= 500) {
          list = await _repo.posOrders(_store, today).timeout(_readWait);
          didFull = true;
        } else {
          list = mergePosOrders(_orders, changed, today);
        }
      }
      // 整批重抓的那次順便重讀桌子、菜單、老樣子：別台改的看得到；全螢幕的平板整晚開著，昨天標「賣完」的隔天自動恢復也看得到（ops 0343）
      Future<T?> also<T>(Future<T> f) => f.then<T?>((v) => v, onError: (_) => null);
      List<PosTable>? tables;
      PosMenu? menu;
      List<PosPreset>? presets;
      if (didFull) {
        final more = await Future.wait<Object?>(
            [also(_repo.posTables(_store)), also(_repo.posMenu(_store)), also(_repo.posPresets(_store))]);
        tables = more[0] as List<PosTable>?;
        menu = more[1] as PosMenu?;
        presets = more[2] as List<PosPreset>?;
      }
      if (!mounted) return;
      if (didFull) {
        _lastFull = DateTime.now();
        _fullDay = today;
      }
      setState(() {
        _takeOrders(list, asked);
        _fails = 0;
        if (tables case final v?) _setTables([for (final t in v) if (t.active || t.id == _tableId) t]);
        _menu = menu ?? _menu;
        _presets = presets ?? _presets;
      });
      if (!_busy) _sendWaiting().ignore(); // 網路好了：先記著的送出去
    } catch (e) {
      // 連不上：重畫一次，「連不上」才會出現（Codex P2）；連續 2 次才算
      if (mounted) {
        setState(() {
          _fails++;
          _noNet = posNoNetwork(e);
        });
      }
      rethrow;
    }
  }

  /// 讀單、送單最久等多久
  static const _readWait = Duration(seconds: 15), _sendWait = Duration(seconds: 12);

  /// 換上新的訂單；有沒看過的掃碼新單就念一聲（店家關掉「要按接單」的，單子直接進來也要念；老闆 2026-12-22）
  /// [asked]＝這次是幾點問資料庫的
  void _takeOrders(List<PosOrder> list, DateTime asked) {
    final pending = {
      for (final o in list)
        if (o.status == 'pending' || (o.source == 'qr' && o.isOpen)) o.id
    };
    final fresh = pending.difference(_seenPending);
    if (fresh.isNotEmpty && !_firstOrders) speak('有新的點單，${fresh.length} 張');
    _seenPending.addAll(pending);
    _firstOrders = false;
    _ticks.removeWhere((_, t) => t.saved?.isBefore(asked) ?? false); // 問之前就寫好的，回來的已經是新的
    _orders = [
      for (final o in list)
        o.lines.any((l) => _ticks.keys.any((k) => k.startsWith('${l.id}|')))
            ? o.withLines([for (final l in o.lines) _ticked(l)])
            : o
    ];
  }

  /// 這一行照剛剛打的勾
  PosOrderLine _ticked(PosOrderLine l) => _ticks.entries.where((t) => t.key.startsWith('${l.id}|')).fold(l, (x, t) {
        final part = t.key.substring(l.id.length + 1);
        return x.withPart(part.isEmpty ? null : part, t.value.done);
      });

  Future<void> _reloadMenu() async {
    try {
      final m = await _repo.posMenu(_store);
      if (mounted) setState(() => _menu = m);
    } catch (_) {}
  }

  void _say(String text,
      {Color? color, IconData icon = Icons.check_circle, VoidCallback? undo, String undoLabel = '復原', int? seconds}) {
    _flashTimer?.cancel();
    setState(() => _flash = (text: text, icon: icon, color: color ?? AppColors.good, undo: undo, label: undoLabel));
    _flashTimer = Timer(Duration(seconds: seconds ?? (undo != null ? 5 : 4)), () {
      if (mounted) setState(() => _flash = null);
    });
  }

  /// 沒做成：寫在上面那條狀態列，不蓋住下面的按鈕（測試報告 E-15：提示框剛好蓋住「重試原單」，按了沒反應）。
  /// 「只能看」的照舊跳提示，旁邊有「方案與付款」
  void _fail(Object e) {
    final text = e is String ? e : posNoNetwork(e) ? '連不上，這次沒有做成。請看一下網路，再按一次' : friendlyError(e);
    if (isReadOnlyMessage(text)) return showMessage(context, text, error: true);
    _say(text, color: AppColors.bad, icon: Icons.error_outline, seconds: 8);
  }

  Future<void> _act(Future<void> Function() f,
      {String? done, bool money = false, VoidCallback? undo}) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
      // 收錢、退款：資料庫已經改了每日營收，營收頁、總覽跟著重讀（GPT 第二輪 P0）
      if (money) markPosRevenueChanged();
      if (done != null && mounted) _say(done, undo: undo);
      await autoRefresh();
    } catch (e) {
      if (mounted) _fail(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------- 購物車存在這台裝置 ----------------
  String get _cartKey => 'pos_cart_$_store';

  Future<bool> _saveCart() async {
    // 改單、追加不存：重開 App 會被當成一張新單結帳（Codex P1）；手機裡原本那份一般購物車留著
    if (_editing != null || _parent != null) return false;
    final k = _cartKey;
    final data = _lines.isEmpty ? null : jsonEncode(_cartMap());
    try {
      final prefs = await SharedPreferences.getInstance();
      return await (data == null ? prefs.remove(k) : prefs.setString(k, data));
    } catch (_) {
      return false;
    }
  }

  Map<String, dynamic> _cartMap() => {
        'key': _clientKey,
        'lines': [for (final l in _lines) l.toSaved()],
        'dine': _sent ? _dine : _dineOverride,
        'source': _source,
        'guest': _guest.text,
        'tail': _tail.text,
        'note': _note.text,
        'pickup': _pickupAt?.toIso8601String(),
        'table': _tableId, // 選的桌子也記著（Codex P2）
        'discount': _discount?.toJson(),
        if (_sent) ...{
          'sent': true,
          'pay': _payPick.method == 'each' ? 'later' : _payPick.method, // 先送出、還沒收：接不回來時當成稍後收
          'received': _payPick.given,
          if (_payPick.method == 'split') 'pays': posPartsJson(_parts),
        },
      };

  Future<void> _restoreCart() async {
    if (_lines.isNotEmpty || _editing != null || _parent != null) return;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_cartKey);
      if (raw == null || !mounted) return;
      final j = jsonDecode(raw) as Map;
      // 查無資料也可能是前一個交易還沒提交。保留原價與代號，重試時由伺服器依序確認。
      final cart = restorePosCart(j, _menu);
      final savedKey = cart.key;
      final pending = cart.pending;
      if (savedKey != null && pending != null) {
        // 查的時候先鎖住購物車：不然店員趁這時候點了新的，查完會被蓋掉或連同新的一起清掉（Codex P2）
        setState(() => _busy = true);
        PosOrder? made;
        try {
          made = await _repo.posOrderByClientKey(_store, savedKey);
        } catch (_) {
          // 連不上時照樣保留原代號。
        } finally {
          if (mounted) setState(() => _busy = false);
        }
        if (!mounted || _lines.isNotEmpty || _editing != null || _parent != null) return;
        if (made case final m?) {
          // 查到了就清掉已送過的購物車，不把取消、退款的單帶去待收款。
          SharedPreferences.getInstance().then((p) => p.remove(_cartKey)).ignore();
          _showRecovered(m);
          return;
        }
      }
      _showCart(j, cart);
    } catch (_) {}
  }

  /// 把存著的那一份放回畫面（重開 App、把先放著的拿回來）
  void _showCart(Map j, ({String? key, List<PosDraftLine> lines, PosPayPick? pending, bool changed}) cart) {
    final lines = cart.lines, pending = cart.pending, sentUnsure = pending != null;
    if (lines.isEmpty) return;
    setState(() {
      _lines = lines;
      _active = lines.length - 1;
      _clientKey = cart.key ?? const Uuid().v4();
      _sent = sentUnsure;
      _unsure = sentUnsure;
      _pick = pending;
      _parts = sentUnsure ? posPartsFrom(j['pays']) : const [];
      _discount = PosDiscount.fromJson(j['discount']);
      _dineOverride = j['dine'] as String?;
      _source = j['source'] == 'phone' ? 'phone' : 'counter';
      _guest.text = j['guest'] as String? ?? '';
      _tail.text = j['tail'] as String? ?? '';
      _note.text = j['note'] as String? ?? '';
      final pk = DateTime.tryParse(j['pickup'] as String? ?? '');
      _pickupAt = sentUnsure || (pk != null && pk.isAfter(DateTime.now())) ? pk : null;
      final tb = j['table'] as String?;
      // 斷網時先記著的有記桌號：那張桌子後來改名了就不帶，重新選
      _tableId = sentUnsure || _tables.any((t) => t.id == tb && (j['tableName'] == null || t.name == j['tableName'])) ? tb : null;
    });
    if (sentUnsure) {
      _say('上次的單還沒確認，請用原本的方式再送一次', color: AppColors.warn, icon: Icons.info_outline);
    }
    if (cart.changed) {
      _saveCart().ignore();
      _say('菜單改過，購物車已照現在的價錢重算', color: AppColors.warn, icon: Icons.info_outline);
    }
  }

  // ---------------- 先放著（只在這台；測試報告 E-10） ----------------
  Future<bool> _changeParked(List<PosParked> Function(List<PosParked> now) f) async {
    final k = 'pos_park_$_store';
    try {
      final p = await SharedPreferences.getInstance();
      final next = f(posParkedFrom(p.getString(k)));
      final ok = await _savePref(p, k, next.isEmpty ? null : posParkedJson(next));
      if (ok && mounted) setState(() => _parked = next);
      return ok;
    } catch (_) {
      return false;
    }
  }

  /// 現在點到一半的這一份；空的、送出中、改單、追加單不能放著
  PosParked? get _parkable => _lines.isEmpty || _unsure || _sent || _editing != null || _parent != null
      ? null
      : PosParked(id: const Uuid().v4(), at: DateTime.now(), cart: _cartMap());

  /// 客人還在想、去拿錢：先放著，先幫下一位點
  Future<void> _park() async {
    final p = _parkable;
    if (p == null || _busy) return;
    if (_parked.length >= posParkedMax) {
      _say('最多先放 $posParkedMax 張，請先處理放著的', color: AppColors.warn, icon: Icons.info_outline);
      return;
    }
    setState(() => _busy = true);
    final ok = await _changeParked((now) => [...now, p]);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) return _say('裝置沒存下來，這張還在畫面上。請確認瀏覽器儲存空間', color: AppColors.bad, icon: Icons.warning);
    _clearDraft();
    _say('先放著了：${p.title}', undo: () => _unpark(p), undoLabel: '拿回來', seconds: 8);
  }

  /// 拿回來繼續點；現在點到一半的換過去放著
  Future<void> _unpark(PosParked p) async {
    if (_busy) return;
    if (_unsure || _sent || _editing != null || _parent != null) {
      _say('先把這張單送出或清掉，再拿放著的', color: AppColors.warn, icon: Icons.info_outline);
      return;
    }
    final mine = _parkable;
    var found = false;
    setState(() => _busy = true);
    final ok = await _changeParked((now) {
      found = now.any((x) => x.id == p.id);
      if (!found) return now;
      return [for (final x in now) if (x.id != p.id) x, if (mine != null) mine];
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok || !found) {
      _say(ok ? '這張剛剛已經拿走了' : '裝置沒存下來，請再試一次', color: AppColors.warn, icon: Icons.info_outline);
      return;
    }
    setState(_forgetDraft);
    if (_chipCtl.hasClients) _chipCtl.jumpTo(0);
    _showCart(p.cart, restorePosCart(p.cart, _menu));
    if (_lines.isEmpty) {
      _saveCart().ignore();
      _say('「${p.title}」點的現在都沒賣了', color: AppColors.warn, icon: Icons.info_outline);
      return;
    }
    if (!await _saveCart() && mounted) _say('裝置沒存下這張單，請先不要關掉畫面', color: AppColors.warn, icon: Icons.info_outline);
    _showActive();
  }

  Future<void> _openParked() async {
    if (_busy) return;
    if (_parked.length == 1 && _lines.isEmpty) return _unpark(_parked.first);
    final r = await showPosParkedSheet(context, _parked, swap: _lines.isNotEmpty);
    if (r == null || !mounted) return;
    if (!r.drop) return _unpark(r.parked);
    if (await _changeParked((now) => [for (final x in now) if (x.id != r.parked.id) x]) && mounted) {
      _say('「${r.parked.title}」不要了', undo: () => _changeParked((now) => [...now, r.parked]), seconds: 6);
    }
  }

  // ---------------- 斷網時先記著（只在這台；測試報告 E-16） ----------------
  String get _waitKey => 'pos_wait_$_store';

  /// 沒網路：這時候按結帳直接先記著，不用等它轉半天
  bool get _cutOff => _offline && _noNet;

  /// 裝置存不下來了：一次都還沒送過的先不送（每次重讀都再試一次，存得下來就自己送）
  bool _waitFull = false;
  String? get _heldText {
    final held = _waitFull ? [for (final w in _waiting.due(bizToday())) if (w.fresh) w.no] : const <int>[];
    return held.isEmpty ? null : '離線 ${held.take(6).join('、')}${held.length > 6 ? '…' : ''} 號先不送，這台空間滿了';
  }

  /// 處理完了、裝置卻存不下來所以還留在裡面的代號：不再送第二次，之後存得下來一起拿掉
  static final _waitGone = <String>{};

  /// [anyway]＝資料庫那邊已經有結果了：裝置存不下來，畫面上也照樣改，不然會一直重送
  Future<bool> _changeWaiting(PosWaitBox Function(PosWaitBox now) f, {String? key, bool anyway = false}) async {
    final k = key ?? _waitKey;
    PosWaitBox? next;
    try {
      final p = await SharedPreferences.getInstance();
      final b = f(posWaitFrom(p.getString(k)).withoutAll(_waitGone));
      if (b.last == 0 && b.list.isEmpty || await _savePref(p, k, posWaitJson(b))) next = b;
    } catch (_) {}
    if (mounted && k == _waitKey) {
      setState(() {
        _waitFull = next == null;
        _waiting = next ?? (anyway ? f(_waiting) : _waiting);
      });
    }
    return next != null;
  }

  /// 這張有結果了（送到了、確定沒成立）：拿掉。裝置存不下來也不能再送，不然「送到了 → 重讀 → 又送」會一直轉
  Future<void> _waitDone(String key, String box) {
    _waitGone.add(key);
    return _changeWaiting((b) => b.without(key), key: box, anyway: true);
  }

  /// 先記著，點下一張：連訂單代號、怎麼收錢一起存在這台，網路好了自己送
  Future<void> _keepWaiting() async {
    if (_busy || _lines.isEmpty || _editing != null || _parent != null) return;
    if (_waiting.list.length >= posWaitMax) return _fail('已經先記了 $posWaitMax 張，請等網路好了再點');
    final pick = _payPick, total = _total, parts = _parts, was = _sent;
    setState(() {
      _busy = true;
      _pick = pick;
      _dineOverride = _dine;
      _sent = true; // 存的那一份要帶怎麼收錢
    });
    // 桌號也記著：網路好了要送的時候，那張桌子可能已經改名（Codex P2）
    final cart = {
      ..._cartMap(),
      if (_dine == 'in') if (_tables.where((t) => t.id == _tableId).firstOrNull case final t?) 'tableName': t.name,
    };
    final ok = await _changeWaiting((b) => b.add(cart, now: DateTime.now(), bizDay: bizToday(), fresh: !was));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) _sent = was;
    });
    if (!ok) return _fail('裝置沒存下來，這張還在畫面上。請確認瀏覽器儲存空間');
    final no = _waiting.list.where((w) => w.key == cart['key']).firstOrNull?.no;
    // 剛剛那張送不出去：先當成沒網路，下一張不用再等；一讀得到單就恢復
    _fails = math.max(_fails, 2);
    _noNet = true;
    _clearDraft();
    if (_gridCtl.hasClients) _gridCtl.jumpTo(0);
    final cash = pick.method == 'later' ? 0 : posCashDue(pick.method, total, parts), given = pick.given ?? 0;
    _say(
        '離線 $no 號先記著，${pick.method == 'later' ? '還沒收 ${ntd(total)}' : '已收 ${ntd(total)}'}'
        '${cash > 0 && given > cash ? '，找 ${ntd(given - cash)}' : ''}。網路好了會自己送',
        color: AppColors.warn,
        icon: Icons.save_outlined,
        seconds: 10);
    _armIdle(justSent: true);
  }

  /// 網路好了：照先後一張一張送，用原本的代號，不會重複建單、重複收錢。[only]＝店員自己按「送出」的那一張
  Future<void> _sendWaiting({PosWaiting? only}) async {
    if (_sendingWait || !mounted) return;
    final list = only == null ? _waiting.due(bizToday()) : [only];
    final unsure = only == null ? _waiting.unsure : const <PosWaiting>[];
    if (list.isEmpty && unsure.isEmpty) return;
    _sendingWait = true;
    final repo = _repo, store = _store, box = _waitKey;
    final sent = <({PosWaiting w, int number, String id})>[];
    Object? cut;
    try {
      // 客人不要了的：先問剛剛到底有沒有送到。有送到的留著、寫清楚，要打開那張單取消或退款
      for (final w in unsure) {
        try {
          final made = await repo.posVoidKey(store, w.key).timeout(_sendWait);
          if (made == null || made.status == 'cancelled') {
            await _waitDone(w.key, box);
          } else {
            await _changeWaiting((b) => b.withError(w.key, _reachedText(made)), key: box, anyway: true);
          }
        } catch (e) {
          if (!posWaitRejected(e)) return; // 又斷了：下次再來
          await _changeWaiting((b) => b.withError(w.key, friendlyError(e)), key: box, anyway: true);
        }
      }
      List<PosTable>? tables;
      var full = false;
      for (final w in list) {
        try {
          final seat = w.dine == 'in' ? w.cart['tableName'] as String? : null;
          if (seat != null) {
            if (tables == null) {
              tables = await repo.posTables(store).timeout(_sendWait);
              // 畫面上的桌子也換成最新的：等一下要重新選的就是這幾張
              if (mounted && store == _store) setState(() => _tables = [for (final t in tables!) if (t.active || t.id == _tableId) t]);
            }
            final now = tables.where((t) => t.id == w.cart['table'] && t.active).firstOrNull?.name;
            // 桌號改過了：不能默默掛到別桌。剛剛其實已經送到的照舊（同一個代號，不會多一張）
            if (now != seat && (w.fresh || await repo.posOrderByClientKey(store, w.key).timeout(_sendWait) == null)) {
              await _changeWaiting(
                  (b) => b.withError(w.key, '點的時候是「$seat」，${now == null ? '那張桌子已經拿掉了' : '現在改叫「$now」'}。按「放回點單改」重新選桌'),
                  key: box, anyway: true);
              continue;
            }
          }
          // 從這一刻起，沒回應也可能其實成立了：「送過了」要先存得下來才送。沒存成就先不送，不然之後按「不要了」
          // 會以為一次都沒送過、不去查（Codex P2）。已經送過的不用存，照送
          if (w.fresh && (full || !await _changeWaiting((b) => b.tried(w.key), key: box))) {
            if (mounted && only != null) _fail('裝置沒存下來，離線 ${w.no} 號先不送。請先刪掉一些照片或檔案，再按一次');
            full = true;
            continue;
          }
          final r = await repo
              .posCheckout(store,
                  clientKey: w.key,
                  dine: w.dine,
                  lines: w.lines,
                  pay: w.pay,
                  pays: w.parts,
                  received: w.pay == 'cash' || w.pay == 'split' ? w.given : null,
                  source: w.cart['source'] == 'phone' ? 'phone' : 'counter',
                  note: w.note,
                  guestName: w.guest,
                  phoneTail: w.cart['tail'] as String?,
                  pickupAt: w.pickupAt(DateTime.now()),
                  tableId: w.dine == 'in' ? w.cart['table'] as String? : null,
                  expectedTotal: w.total,
                  discount: w.discount)
              .timeout(_sendWait);
          sent.add((w: w, number: r.number, id: r.id));
          await _waitDone(w.key, box);
        } catch (e) {
          if (!posWaitRejected(e)) {
            cut = e; // 又斷了：剩下的下次再送
            break;
          }
          await _changeWaiting((b) => b.withError(w.key, friendlyError(e)), key: box, anyway: true);
        }
      }
    } finally {
      _sendingWait = false;
    }
    if (sent.any((x) => x.w.pay != null)) markPosRevenueChanged();
    if (!mounted || store != _store) return;
    if (only != null && cut != null) return _fail(cut);
    if (sent.isEmpty) return;
    try {
      await autoRefresh();
    } catch (_) {}
    if (!mounted) return;
    final ids = {for (final x in sent) x.id};
    _say(
        sent.length == 1
            ? '離線 ${sent.first.w.no} 號送出了，取餐號是 ${sent.first.number}'
            : '離線的 ${sent.length} 張送出了（取餐號 ${[for (final x in sent.take(6)) x.number].join('、')}${sent.length > 6 ? '…' : ''}）',
        // 斷網時多半已經做好拿走了：一次收掉，不用一張一張按完成
        undo: () => _doneAll([for (final o in _orders) if (ids.contains(o.id)) o]),
        undoLabel: '都做好了',
        seconds: 10);
  }

  Future<void> _openWaiting() async {
    if (_busy) return;
    final r = await showPosWaitSheet(context, _waiting, bizDay: bizToday(), offline: _offline, full: _heldText != null);
    if (r == null || !mounted) return;
    final w = r.item;
    if (_sendingWait) return _say('正在送先記著的單，等一下再看', color: AppColors.warn, icon: Icons.info_outline);
    switch (r.what) {
      case PosWaitDo.send:
        await _changeWaiting((b) => b.withError(w.key, null), anyway: true);
        await _sendWaiting(only: w);
      case PosWaitDo.back:
        await _takeBack(w);
      case PosWaitDo.drop:
        final ok = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
                  title: Text('離線 ${w.no} 號不要了？'),
                  content: Text('${ntd(w.total)}，${w.payText}。不要了就不會送出去${w.pay == null ? '' : '，收的錢記得退給客人'}。', style: const TextStyle(height: 1.5)),
                  actions: [
                    TextButton(key: const Key('pos-wait-keep-it'), onPressed: () => Navigator.pop(c, false), child: const Text('留著')),
                    FilledButton(
                        key: const Key('pos-wait-drop-go'),
                        style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('不要了')),
                  ],
                ));
        if (ok == true && mounted) await _dropWaiting(w);
      case PosWaitDo.open:
        await _dropWaiting(w);
    }
  }

  String _reachedText(PosOrder o) => '這張其實已經送到了，取餐號 ${o.noText}。客人不要的話，要${o.isPaid ? '退款' : '取消那張單'}';

  /// 從先記著的拿掉。先問這張到底成立了沒：成立了回那張單；沒有就把代號作廢，路上晚到的那一次也不會成立（ops 0371，Codex P1）；
  /// 一次都沒送過的不用問。問不到就丟出去、紀錄留著。從頭到尾不讓背景送單，不會一邊送一邊拿掉
  Future<PosOrder?> _removeWaiting(PosWaiting w) async {
    setState(() => _busy = true);
    _sendingWait = true;
    try {
      final made = w.fresh ? null : await _repo.posVoidKey(_store, w.key).timeout(_sendWait);
      if (!await _changeWaiting((b) => b.without(w.key))) throw Exception('message: 裝置沒存下來，請再試一次,');
      return made;
    } finally {
      _sendingWait = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 客人不要了：不能只把這台的紀錄刪掉，剛剛可能其實有送到（錢也算進去了）。
  /// 送到了就問要不要取消、退款，照一般的走；連不上先標「不要了」，網路好了自己確認
  Future<void> _dropWaiting(PosWaiting was) async {
    final w = _waiting.list.where((x) => x.key == was.key).firstOrNull;
    if (w == null || _sendingWait) {
      return _say('離線 ${was.no} 號${w == null ? '剛剛送出去了' : '正在送出'}，要取消請到「看單」按那張單', color: AppColors.warn, icon: Icons.info_outline, seconds: 6);
    }
    final PosOrder? made;
    try {
      made = await _removeWaiting(w);
    } catch (e) {
      if (!mounted) return;
      if (!posNoNetwork(e)) return _fail(e);
      final ok = await _changeWaiting((b) => b.drop(w.key));
      if (!mounted) return;
      if (!ok) return _fail('裝置沒存下來，離線 ${w.no} 號還在。請先刪掉一些照片或檔案，再按一次');
      return _say('離線 ${w.no} 號不會再送了。剛剛可能已經送到，網路好了會自己確認', color: AppColors.warn, icon: Icons.info_outline, seconds: 8);
    }
    if (!mounted) return;
    if (made == null || made.status == 'cancelled') return _say('離線 ${w.no} 號不要了', color: AppColors.warn, icon: Icons.info_outline);
    markPosRevenueChanged();
    autoRefresh().ignore();
    final o = made, can = !o.isPaid || widget.membership.isManager; // 退款只有老闆、店長可以
    final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              key: const Key('pos-wait-reached'),
              title: Text('離線 ${w.no} 號已經送到了'),
              content: Text(
                  '取餐號是 ${o.noText}，${o.isPaid ? '${ntd(o.total)} 已經算進營收' : '還沒收錢'}。'
                  '客人不要的話，${o.isPaid ? can ? '要退款' : '請老闆或店長在「看單」那張單退款' : '要取消這張單'}。',
                  style: const TextStyle(height: 1.5)),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text(can ? '單留著' : '知道了')),
                if (can)
                  FilledButton(
                      key: const Key('pos-wait-reached-go'), onPressed: () => Navigator.pop(c, true), child: Text(o.isPaid ? '退款' : '取消這張單')),
              ],
            ));
    if (go == true && mounted) await _cancel(o);
  }

  /// 送不出去的放回點單改（換掉賣完的、照新價錢）。先查它到底成立了沒：斷線前可能其實有送到，不能再送成兩張
  Future<void> _takeBack(PosWaiting w) async {
    if (_lines.isNotEmpty || _unsure || _editing != null || _parent != null) {
      return _say('先把點到一半的這張送出或先放著，再把離線 ${w.no} 號放回來', color: AppColors.warn, icon: Icons.info_outline, seconds: 6);
    }
    final PosOrder? made;
    try {
      made = await _removeWaiting(w);
    } catch (e) {
      if (mounted) _fail(e);
      return;
    }
    if (!mounted) return;
    if (made != null) return _showRecovered(made);
    // 原本的代號剛剛作廢了：換一個新的，不改內容直接送也送得出去（Codex P2）
    final cart = {...w.cart}..removeWhere((k, _) => const ['key', 'sent', 'pay', 'received', 'pays'].contains(k));
    _setView(true);
    _showCart(cart, restorePosCart(cart, _menu));
    if (_lines.isEmpty) return _say('離線 ${w.no} 號點的現在都沒賣了', color: AppColors.warn, icon: Icons.info_outline);
    await _saveCart();
    if (mounted && w.pay != null) {
      _say('離線 ${w.no} 號放回來了。剛剛已收 ${ntd(w.total)}，改好請再選一次怎麼收的', color: AppColors.warn, icon: Icons.info_outline, seconds: 10);
    }
  }

  /// 看單上面那一條：這台還有幾張等網路，點開看要做什麼
  Widget _waitStrip({bool big = false}) {
    final stuck = _waiting.stuck(bizToday()).length, wanted = _waiting.wanted, n = wanted.length, held = _heldText;
    final color = stuck > 0 || held != null ? AppColors.bad : AppColors.warn;
    return Padding(
      padding: big ? const EdgeInsets.fromLTRB(12, 10, 12, 0) : const EdgeInsets.fromLTRB(8, 6, 8, 8),
      child: Material(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          key: const Key('pos-wait-strip'),
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: _openWaiting,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(children: [
              Icon(held == null ? Icons.wifi_off : Icons.error_outline, size: 18, color: color),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(
                      stuck > 0
                          ? '$stuck 張離線的單沒送出去，點這裡處理'
                          : held ??
                              (n == 0
                                  ? '${_waiting.list.length} 張不要了的，網路好了會確認一次'
                                  : '$n 張等網路：離線 ${[for (final w in wanted.take(6)) w.no].join('、')}${n > 6 ? '…' : ''} 號，點開看要做什麼'),
                      style: TextStyle(color: color, fontWeight: AppFont.heading, fontSize: big ? AppType.title : null))),
              Icon(Icons.chevron_right, color: color),
            ]),
          ),
        ),
      ),
    );
  }

  void _showRecovered(PosOrder order) {
    if (order.isPaid || order.payStatus == 'refunded') markPosRevenueChanged();
    if (!mounted) return;
    setState(() {
      _last = order.status == 'cancelled' || (!order.isPaid && !order.isUnpaid)
          ? null
          : (id: order.id, number: order.number, total: order.total,
             method: order.isPaid ? (order.payMethod ?? 'cash') : 'later', given: order.cashReceived, parts: order.pays);
    });
    _say(order.recoveredText, color: AppColors.warn, icon: Icons.info_outline, seconds: 6);
  }

  // ---------------- 櫃檯：這張單 ----------------
  void _clearDraft() {
    final wasSide = _editing != null || _parent != null;
    _undoTimer?.cancel();
    if (_chipCtl.hasClients) _chipCtl.jumpTo(0);
    setState(() {
      _undo = null;
      _unsure = false;
      _sent = false;
      _pickupAt = null;
      _tableId = null;
      _backToTables = false;
      _cartOpen = false;
      _lines = const [];
      _active = -1;
      _editing = null;
      _editVersion = null;
      _parent = null;
      _guest.clear();
      _tail.clear();
      _note.clear();
      _dineOverride = null;
      _source = 'counter';
      _pick = null;
      _parts = const [];
      _discount = null;
      _presetGuest = null;
      _clientKey = const Uuid().v4();
    });
    // 改單、追加做完：把之前存著的一般購物車拿回來
    wasSide ? _restoreCart().ignore() : _saveCart().ignore();
  }

  /// 改了購物車：換一個訂單代號（之前那個號碼是給原本那份內容的）、存起來
  bool _up(VoidCallback f) {
    if (_busy) return false;
    if (_unsure) {
      _say('上一張還不確定有沒有送到，先按下面「重試原單」（不會重複收），或「先記著」', color: AppColors.warn, icon: Icons.info_outline, seconds: 8);
      return false;
    }
    setState(() {
      f();
      if (_editing == null) _clientKey = const Uuid().v4();
      _keepOldPrices();
      // 「甜度要選」已經選好了：那句提醒跟著收掉
      if (_shortText != null && draftOptionProblem(_lines, _menu!)?.text != _shortText) {
        if (_flash?.text == _shortText) _flash = null;
        _shortText = null;
      }
    });
    _saveCart().ignore();
    return true;
  }

  /// 改單：原本點的照原本的價錢，新加的照現在的（ops 0371，測試報告 E-05）；資料庫還沒更新就照舊
  void _keepOldPrices() {
    final o = _editing;
    if (o == null || !_settings.hasSmallTools) return;
    final r = posKeepPrices(o, _lines, _menu!, index: _active);
    _lines = r.lines;
    _active = r.index;
  }

  /// [sizeId]＝直接按了大杯（中杯）那個價錢
  void _tapItem(PosItem it, {String? sizeId}) {
    if (_busy) return; // 送出中不能改購物車：送好會清空，新點的會不見（Codex P2）
    if (it.soldOut) {
      _say('「${it.name}」賣完了；長按可以改回有貨', color: AppColors.warn, icon: Icons.block);
      return;
    }
    final r = tapAddLine(_lines, it, _menu!.groupsOf(it), sizeId: sizeId);
    if (!_up(() {
      _lines = r.lines;
      _active = r.index;
    })) return;
    _showActive();
  }

  Future<void> _addCustom() async {
    if (_busy) return;
    final l = await askPosCustom(context);
    if (l == null || !mounted) return;
    if (!_up(() {
      _lines = addDraftLine(_lines, l);
      _active = _lines.indexWhere((x) => x.sameAs(l));
    })) return;
    _showActive();
  }

  void _showActive() {
    // 購物車裡自己捲：剛點的那一樣捲到最上面，名字和選項一起看得到
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _activeLineKey.currentContext;
      if (c != null && c.mounted) {
        Scrollable.ensureVisible(c, alignment: 0, duration: const Duration(milliseconds: 160), curve: Curves.easeOut);
      }
    });
  }

  void _toggleOption(int index, PosOptionGroup g, PosOption o) {
    final menu = _menu!;
    final it =
        menu.items.where((i) => i.id == _lines[index].itemId).firstOrNull;
    if (it == null) return;
    final groups = menu.groupsOf(it);
    var r = toggleLineOption(_lines, index, it, groups, g, o);
    // 甜度、冰塊都選好了、跟前面某一杯一樣：併成 ×2
    if (g.mustAsk && unasked(r.lines[r.index], groups).isEmpty) r = mergeSameLine(r.lines, r.index);
    _up(() {
      _lines = r.lines;
      _active = r.index;
    });
  }

  /// 「跟上一杯一樣」：甜度、冰塊照前面那一杯
  void _sameCup(int index, List<PosOption> options) {
    final menu = _menu!;
    final it = menu.items.where((i) => i.id == _lines[index].itemId).firstOrNull;
    if (it == null) return;
    final groups = menu.groupsOf(it);
    var r = (lines: _lines, index: index);
    for (final o in options) {
      final g = groups.where((g) => g.options.any((x) => x.id == o.id)).firstOrNull;
      if (g != null) r = toggleLineOption(r.lines, r.index, it, groups, g, o);
    }
    if (unasked(r.lines[r.index], groups).isEmpty) r = mergeSameLine(r.lines, r.index);
    _up(() {
      _lines = r.lines;
      _active = r.index;
    });
  }

  Future<void> _typeQty(int i) async {
    final l = _lines[i];
    final n = await askPosQty(context, l.name, l.qty);
    if (n == null || !mounted || i >= _lines.length || !identical(_lines[i], l)) return;
    _up(() => _lines = setLineQty(_lines, i, n));
  }

  Future<void> _typeNote(int i) async {
    final l = _lines[i];
    final v = await askPosText(context,
        title: '${l.name}的備註', hint: '例如 切小塊、給王小姐', initial: l.note ?? '', help: '會出現在看單上，最多 60 個字');
    if (v == null || !mounted || i >= _lines.length || !identical(_lines[i], l)) return;
    _up(() => _lines = setLineNote(_lines, i, v));
  }

  /// 長按標賣完／改回有貨（不用再確認：可以再長按改回來）。標的是今天，隔一個營業日自動恢復（ops 0343）
  Future<void> _toggleSoldOut(PosItem it) async {
    await _act(() => _repo.setPosSoldOut('item', it.id, !it.soldOut),
        done: it.soldOut ? '「${it.name}」有貨了' : '「${it.name}」今天賣完，明天自動恢復；長按可以改回');
    await _reloadMenu();
  }

  /// 長按選項：珍珠賣完了，每一杯都選不到（已經點進來的留著）
  Future<void> _toggleOptionSoldOut(PosOption o) async {
    if (o.itemId != null && !o.soldOut) {
      _say('「${o.name}」連到菜單上的餐點，請到那樣餐點長按標賣完', color: AppColors.warn, icon: Icons.info_outline);
      return;
    }
    await _act(() => _repo.setPosSoldOut('option', o.id, !o.soldOut),
        done: o.soldOut ? '「${o.name}」有貨了' : '「${o.name}」今天賣完，明天自動恢復；長按可以改回');
    await _reloadMenu();
  }

  // ---------------- 老樣子（ops 0344） ----------------
  Future<void> _reloadPresets() async {
    try {
      final v = await _repo.posPresets(_store);
      if (mounted) setState(() => _presets = v);
    } catch (_) {}
  }

  /// 按一下整份加進來；賣完、停賣的不加、講清楚
  void _tapPreset(PosPreset p) {
    final r = presetDraft(p.lines, _menu!);
    if (r.lines.isEmpty) {
      _say('「${p.name}」點的今天都賣完了', color: AppColors.warn, icon: Icons.block);
      return;
    }
    if (!_up(() {
      var next = _lines;
      for (final l in r.lines) {
        next = addDraftLine(next, l);
      }
      _lines = next;
      _active = -1;
      if (_guest.text.trim().isEmpty) _guest.text = _presetGuest = p.name;
    })) return;
    if (r.gone.isNotEmpty) {
      _say('${r.gone.join('、')}今天沒有，其他先加了', color: AppColors.warn, icon: Icons.info_outline, seconds: 6);
    }
    _repo.usePosPreset(p.id).catchError((_) {});
  }

  /// 把這些餐點存成老樣子（[initial]＝先帶稱呼）
  Future<void> _savePreset(List<PosDraftLine> lines, String initial) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    final name = await askPosText(context,
        title: '存成老樣子', hint: '例如 王先生', help: '下次在「老樣子」按一下就整份加進來', initial: initial, max: 20, required: true, ok: '存起來');
    if (name == null || !mounted) return;
    await _act(() async {
      await _repo.savePosPreset(_store, name: name, lines: lines);
      await _reloadPresets();
    }, done: '存好了：老樣子「$name」');
  }

  Future<void> _presetMenu(PosPreset p) async {
    final what = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: SheetTitle(p.name)),
          ListTile(key: const Key('pos-preset-rename'), leading: const Icon(Icons.edit_outlined), title: const Text('改名字'), onTap: () => Navigator.pop(c, 'name')),
          ListTile(key: const Key('pos-preset-delete'), leading: Icon(Icons.delete_outline, color: AppColors.bad), title: const Text('刪掉這個老樣子'), onTap: () => Navigator.pop(c, 'del')),
        ]),
      ),
    );
    if (what == null || !mounted) return;
    if (what == 'name') {
      final n = await askPosText(context, title: '改名字', initial: p.name, max: 20, required: true);
      if (n == null || n == p.name || !mounted) return;
      await _act(() async {
        // 不管有沒有存成都重讀：別台剛改過的，畫面要換成現在的樣子
        try {
          await _repo.savePosPreset(_store, id: p.id, name: n, lines: p.lines, expectUpdatedAt: p.updatedAtRaw);
        } finally {
          await _reloadPresets();
        }
      }, done: '改成「$n」了');
      return;
    }
    await _act(() async {
      try {
        await _repo.deletePosPreset(p.id, expectUpdatedAt: p.updatedAtRaw);
      } finally {
        await _reloadPresets();
      }
    },
        done: '「${p.name}」刪掉了',
        // 刪錯了 5 秒內可以放回來
        undo: () => _act(() async {
              await _repo.savePosPreset(_store, name: p.name, lines: p.lines);
              await _reloadPresets();
            }, done: '「${p.name}」放回來了'));
  }

  bool _tailOk() {
    final t = _tail.text.trim();
    return t.isEmpty || RegExp(r'^\d{4}$').hasMatch(t);
  }

  /// 結帳（一鍵）：建單＋收款同一個交易；改單、追加單照原本的做法
  Future<void> _checkout() async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    if (_lines.isEmpty || _busy) return;
    if (!_tailOk()) {
      _fail('電話末碼請填 4 個數字（在「預訂・折扣・備註」）');
      return;
    }
    // 選項還沒選夠（例如 4 選 3 只選了 2 個）：說是哪一樣、跳到那一行（GPT CR-POS-30）
    final short = draftOptionProblem(_lines, _menu!);
    if (short != null && !_unsure) {
      setState(() {
        _active = short.index;
        _shortText = short.text;
      });
      _showActive();
      _say(short.text, color: AppColors.warn, icon: Icons.info_outline);
      return;
    }
    if (_discountTooBig && !_unsure) return _fixDiscount();
    final pick = _payPick;
    final each = pick.method == 'each'; // 先送出，接著一個一個收（ops 0375）
    String? sent; // 送好了、要接著收的那一張
    final pay = pick.method == 'later' || each ? null : pick.method;
    final parts = pay == 'split' ? _parts : const <PosPart>[];
    final total = _total;
    final discount = _discount;
    final received = pay == 'cash' || pay == 'split' ? pick.given : null;
    final note = _note.text.trim().isEmpty ? null : _note.text.trim();
    final key = _clientKey;
    // 追加單帶的取餐時間已經過了：不帶（不然送不出去、追加單又改不了時間；Codex P2）
    if (!_unsure && _pickupAt != null && _pickupAt!.isBefore(DateTime.now().subtract(const Duration(minutes: 4)))) {
      _pickupAt = null;
    }
    final plain = _editing == null && _parent == null;
    final retry = _unsure;
    // 沒網路：不用等它轉半天，直接先記在這台，接著點下一張（測試報告 E-16）
    if (plain && !retry && _cutOff) return _keepWaiting();
    final repo = _repo;
    final store = _store;
    setState(() {
      _busy = true;
      // 固定這次送出的收款方式、內外用。重開時不受櫃檯預設值改動影響。
      _pick = pick;
      _dineOverride = _dine;
      if (plain) _sent = true;
    });
    // 先記下「按過送出了」：送到一半關掉 App，重開會先用這個代號查（GPT CR-POS-04）
    try {
      if (plain && !(await _saveCart())) {
        if (!mounted) return;
        setState(() => _sent = retry);
        _say('裝置沒存下訂單，這次沒有送出。請確認瀏覽器儲存空間', color: AppColors.bad, icon: Icons.warning);
        return;
      }
      if (!mounted) return;
      // 選了桌子：送出前確認桌號沒被別台改過（重新編號之後，舊畫面的 A1 可能已經是別張桌；GPT CR-POS-29）
      if (plain && !retry && _dine == 'in' && _tableId != null && !await _tableStillSame()) {
        if (mounted) setState(() => _sent = false);
        _saveCart().ignore();
        return;
      }
      if (!mounted) return;
      ({String id, int number, int total}) r;
      final method = pay ?? 'later';
      if (_editing != null) {
        // 帶打開時的版本：別台剛改過這張單就不存（ops 0308，GPT CR-POS-06）；
        // 這台自己剛存過（之後收錢失敗重試）就帶存好之後的版本（Codex P2）
        _editVersion = await repo.posEditOrder(_editing!.id, _lines, note: note ?? '',
            expectUpdatedAt: _editVersion ?? _editing!.updatedAtRaw,
            // 折扣有動才帶：沒動照資料庫記的規則重算（兼職改單不用打折的權限）
            setDiscount: discount != _editing!.discountRule,
            discount: discount,
            // 價錢又被改過就不存，不會畫面寫一個、存成另一個（ops 0371，測試報告 E-05）
            expectedTotal: _settings.hasSmallTools ? total : null);
        r = (id: _editing!.id, number: _editing!.number, total: total);
      } else if (_parent != null) {
        final c = await repo.posCreateOrder(store,
            clientKey: key,
            source: _source,
            dine: _dine,
            lines: _lines,
            note: note,
            guestName: _guest.text,
            phoneTail: _tail.text,
            parentId: _parent!.id,
            pickupAt: _pickupAt,
            expectedTotal: total,
            discount: discount).timeout(_sendWait);
        r = (id: c.id, number: c.number, total: total);
      } else {
        final c = await repo.posCheckout(store,
            clientKey: key,
            dine: _dine,
            lines: _lines,
            pay: pay,
            pays: parts,
            received: received,
            source: _source,
            note: note,
            guestName: _guest.text,
            phoneTail: _tail.text,
            pickupAt: _pickupAt,
            tableId: _dine == 'in' ? _tableId : null,
            expectedTotal: total,
            discount: discount).timeout(_sendWait);
        r = (id: c.id, number: c.number, total: c.total);
        if (c.again) {
          // 舊單可能已被取消或退款，不用這次按下的付款方式推測結果。
          PosOrder? found;
          try {
            found = await repo.posOrderByClientKey(store, key);
          } catch (_) {}
          if (!mounted) return;
          _clearDraft();
          if (found != null) {
            _showRecovered(found);
          } else {
            if (c.paid) markPosRevenueChanged();
            setState(() => _last = null);
            _say('第 ${c.number} 號先前已送出，請到看單核對狀態', color: AppColors.warn, icon: Icons.info_outline);
          }
          autoRefresh().ignore();
          return;
        }
      }
      // 追加、改單是兩個交易。只允許從未付款轉成已付款，不能默默變成改付款方式。
      if (!plain && pay != null) {
        try {
          final result = await repo.posPayOrder(r.id, pay, received: received, expectedTotal: total, expectUnpaid: true, pays: parts);
          if (result.already) {
            markPosRevenueChanged();
            if (!mounted) return;
            _clearDraft();
            setState(() => _last = null);
            _say('第 ${r.number} 號已收過（${posPayText(result.method)}），不用再收', color: AppColors.warn, icon: Icons.info_outline);
            autoRefresh().ignore();
            return;
          }
        } catch (e) {
          // 第一個交易已完成，收款失敗也不能再開一張追加單。
          markPosRevenueChanged(); // 收款若只是回應逾時，重新整理時要讀到實際結果
          if (!mounted) return;
          _clearDraft();
          setState(() => _last = null);
          _say('第 ${r.number} 號存好了，但不確定有沒有收款，請到看單核對。${friendlyError(e)}',
              color: AppColors.warn, icon: Icons.info_outline, seconds: 8);
          autoRefresh().ignore();
          return;
        }
      }
      _done(r, method, received, parts);
      if (each) sent = r.id;
    } on StaleWrite {
      // 別台剛改過這張單（GPT CR-POS-06）：沒存。離開改單、重讀，請店員重新打開這張單再改
      if (!mounted) return;
      _clearDraft();
      try {
        await autoRefresh();
      } catch (_) {}
      if (mounted) _say('這次沒有存：這張單剛剛在別台改過。請重新打開再改', color: AppColors.warn, icon: Icons.info_outline, seconds: 8);
    } catch (e) {
      // 價錢剛剛被別台改過（ops 0302）：沒建單、沒收錢。照現在的價錢重算購物車，請店員再確認一次（GPT CR-POS-01）
      if (!mounted) return;
      if ('$e'.contains('POS_PRICE：')) {
        // 已確定這次交易沒成立，即使重抓菜單失敗也能編輯原草稿。
        setState(() {
          _sent = false;
          _unsure = false;
        });
        _saveCart().ignore();
        await _repriceAfterChange();
        return;
      }
      if (_editing != null) {
        _fail(e);
        return;
      }
      // 只查原代號。訂單清單是分頁、增量更新的，沒看到不能拿來證明送出失敗。
      PosOrder? made;
      try {
        // 沒網路的時候查也是白等：等短一點，客人還在前面（E-16）
        made = await repo.posOrderByClientKey(store, key).timeout(Duration(seconds: posNoNetwork(e) ? 2 : 5));
      } catch (_) {}
      if (!mounted) return;
      if (made != null) {
        _clearDraft();
        _showRecovered(made);
        autoRefresh().ignore();
      } else if (posCheckoutRejected(e, retry: retry)) {
        setState(() {
          _sent = false;
          _unsure = false;
          if ('$e'.contains('POS_VOID：')) _clientKey = const Uuid().v4(); // 代號在別的分頁作廢了：換一個才送得出去
        });
        _saveCart().ignore();
        _fail(e);
      } else {
        setState(() => _unsure = true);
        _say(plain ? '不確定有沒有送到：按「重試原單」再送一次，或「先記著」點下一張' : '不確定有沒有送到，請再按一次確認同一張單',
            color: AppColors.warn, icon: Icons.info_outline, seconds: 8);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (sent case final id? when mounted) await _collectSent(id);
  }

  /// 重讀桌子；選的那張還在、還叫原本的名字回 true。改過了就換上新的桌子、請店員重選；讀不到不擋
  Future<bool> _tableStillSame() async {
    final id = _tableId;
    final was = _tables.where((t) => t.id == id).firstOrNull;
    try {
      final now = await _repo.posTables(_store);
      if (!mounted) return false;
      final cur = now.where((t) => t.id == id && t.active).firstOrNull;
      if (cur != null && cur.name == was?.name) return true;
      setState(() {
        _setTables([for (final t in now) if (t.active) t]);
        _tableId = null;
      });
      _say('桌號剛剛改過了，請重新選桌子', color: AppColors.warn, icon: Icons.info_outline, seconds: 6);
      return false;
    } catch (_) {
      return true;
    }
  }

  /// 價錢被別台改過：重讀菜單、照現在的價錢重算、換一個訂單代號（內容不一樣了），停在購物車讓店員再確認
  Future<void> _repriceAfterChange() async {
    try {
      final m = await _repo.posMenu(_store);
      if (!mounted) return;
      final before = _total;
      setState(() {
        _menu = m;
        _lines = _editing == null ? repriceDraft(_lines, m) : posKeepPrices(_editing!, _lines, m).lines;
        _active = _lines.isEmpty ? -1 : _active.clamp(-1, _lines.length - 1);
        if (_editing == null) _clientKey = const Uuid().v4();
        _sent = false;
        _unsure = false;
        if (_pick?.method == 'cash') _pick = (method: 'cash', given: null); // 金額變了，重選面額，稍後收仍保留
      });
      _saveCart().ignore();
      _say('合計改成 ${ntd(_total)}（原本 ${ntd(before)}）：菜單剛改過價錢，請跟客人確認再收',
          color: AppColors.warn, icon: Icons.info_outline, seconds: 8);
    } catch (e) {
      if (mounted) {
        _fail('價錢剛剛改過了，但讀不到新的菜單：${friendlyError(e)}');
      }
    }
  }

  void _done(
      ({String id, int number, int total}) r, String method, int? given, List<PosPart> parts) {
    // 先把手機裡存的購物車拿掉，不管畫面還在不在（送出中切到別家店，回來不能再冒出已經送出的單；Codex P2）
    if (_editing == null && _parent == null) {
      final k = _cartKey;
      SharedPreferences.getInstance().then((p) => p.remove(k)).ignore();
    }
    // 收了錢：營收頁、總覽重讀（GPT 第二輪 P0；資料庫在同一個交易裡已經寫好每日營收）
    if (method != 'later') markPosRevenueChanged();
    if (!mounted) return;
    final wasEdit = _editing != null, before = _editing?.total, toTables = _backToTables && _tables.isNotEmpty;
    _clearDraft();
    // 下一張從第一排開始點（GPT 第四輪 P2-12）
    if (_gridCtl.hasClients) _gridCtl.jumpTo(0);
    if (wasEdit) {
      // 改單：寫「改好了」，不要寫成「送出了」（GPT 第四輪 P2-9）；金額變了也寫出來（測試報告 E-05）
      _say('第 ${r.number} 號改好了${before != r.total ? '，合計 ${ntd(r.total)}（原本 ${ntd(before ?? 0)}）' : ''}');
    } else {
      setState(() => _last = (
            id: r.id,
            number: r.number,
            total: r.total,
            method: method,
            given: given,
            parts: parts
          ));
      _lastAt = DateTime.now();
    }
    // 從桌況點進來的：送好了回桌況，接著看下一桌
    if (toTables) {
      _tab = PosBoardTab.tables;
      _setView(false);
    }
    _armIdle(justSent: true);
    autoRefresh().catchError((_) {});
  }

  // ---------------- 出單：一張單的動作 ----------------
  // ---- 要一起收的（ops 0375）：同一桌還沒收的、一張單和它的追加單 ----
  List<PosOrder>? _billsOf;
  Map<String, PosBill> _bills = const {};

  /// 這張單要跟哪幾張一起收；資料庫還沒有 0375 的照舊一張一張收
  PosBill _billOf(PosOrder o) {
    if (!identical(_billsOf, _orders)) {
      _billsOf = _orders;
      _bills = {
        for (final b in posBills(_orders, now: DateTime.now()))
          if (b.canCollect)
            for (final o in b.orders) o.id: b
      };
    }
    return _bills[o.id] ?? PosBill([o]);
  }

  /// 收款視窗。同一桌的一起收；[alone]＝只收這張
  Future<void> _pay(PosOrder order, {bool alone = false}) => _payBill(alone ? PosBill([order]) : _billOf(order));

  Future<void> _payBill(PosBill bill) async {
    // 只有一張、沒先收過的：照原本的收款（可以打折、收錯了可以改）
    final single = !bill.many && bill.taken == 0;
    var b = bill;
    final r = await showPosPaySheet(context, b, _settings,
        onDiscount: !single || !_canDiscount || storeReadOnly(context)
            ? null
            : (d) async {
                final o = b.orders.first;
                final x = await _repo.posDiscountOrder(o.id, d, expectUpdatedAt: o.updatedAtRaw);
                b = PosBill([o.withDiscount(d, x.discount, x.total, x.version)]);
                autoRefresh().ignore();
                return b;
              });
    if (r == null || !mounted) return;
    if (r.each) return _collect(b);
    if (!single) return _collectAll(b, r.pick);
    final o = b.orders.first;
    // 帶畫面上的應收、「從待收款收」（ops 0302）：另一台剛改過單就不收；另一台已經收好了就照實說，不改付款方式
    await _act(() async {
      final x = await _repo.posPayOrder(o.id, r.pick.method, received: r.pick.given, expectedTotal: o.total, expectUnpaid: true, pays: r.parts);
      final cash = posCashDue(r.pick.method, o.total, r.parts), given = r.pick.given;
      _sayPaid(o, x, fallback: given != null && cash > 0 && given > cash ? given - cash : null);
    }, money: true);
  }

  /// 一次收完：同一桌的好幾張，或分開付剩下的。按錯了可以復原
  Future<void> _collectAll(PosBill b, PosPayPick pick) async {
    final key = const Uuid().v4();
    await _act(() async {
      final x = await _repo.posCollect(key, pick.method, b.rest, received: pick.given);
      if (!mounted) return;
      if (x.already) {
        _say('${b.title} 剛剛在別台收好了，不用再收', color: AppColors.warn, icon: Icons.info_outline);
        return;
      }
      _sayCollected(b.title, total: x.total, change: x.change, key: key, orders: [for (final s in b.rest) s.order.id], part: b.taken > 0);
    }, money: true);
  }

  /// [part]＝前面還有別人付的：復原只退最後這一份
  void _sayCollected(String title, {required int total, required int change, required String key, required List<String> orders, bool part = false}) =>
      _say('$title 收好了${change > 0 ? '，找 ${ntd(change)}' : ' ${ntd(total)}'}',
          undo: () => _act(() async {
                await _repo.posCollectUndo(key, orders);
                if (!mounted) return;
                if (orders.contains(_last?.id)) _last = null;
                _say(part ? '$title 最後那一份退回去了，其他的還記著' : '$title 改回還沒收錢');
              }, money: true),
          seconds: 8);

  /// 分開付：一個一個收，收一個記一個（[PosCollectSheet]）
  Future<void> _collect(PosBill bill) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    if (_busy) return;
    // 「只收第 N 號」進來的：同一桌的別張不要跟著加進來
    final ids = {for (final o in bill.orders) o.id}, grow = _billOf(bill.orders.first).orders.every((o) => ids.contains(o.id));
    PosBill fresh(PosBill was) => posBillNow(was, _orders, now: DateTime.now(), grow: grow);
    final r = await showPosCollectSheet(context,
        bill: fresh(bill),
        settings: _settings,
        now: (was) async {
          await autoRefresh();
          return fresh(was);
        },
        collect: (key, method, shares, received) async {
          final x = await _repo.posCollect(key, method, shares, received: received).timeout(_sendWait);
          markPosRevenueChanged();
          return x;
        },
        undo: (key, orders) async {
          await _repo.posCollectUndo(key, orders).timeout(_sendWait);
          markPosRevenueChanged();
        });
    if (!mounted) return;
    if (r != null) _sayCollected(r.title, total: r.total, change: r.change, key: r.key, orders: r.orders, part: r.part);
    autoRefresh().ignore();
  }

  /// 櫃檯選「分開付」：單子送出去了，接著一個一個收。讀不到就留在「待收款」，等一下再收
  Future<void> _collectSent(String id) async {
    try {
      await autoRefresh();
    } catch (_) {}
    if (!mounted) return;
    final o = _orders.where((o) => o.id == id).firstOrNull;
    if (o == null || !o.isUnpaid) return;
    await (o.canCollect ? _collect(_billOf(o)) : _pay(o));
  }

  /// 收款後的那一句：另一台已經收過了要講清楚，不要兩台都寫「收好了」（GPT CR-POS-15）
  /// [quick]＝一下就記成現金的那顆「收現」：5 秒內可以復原（回到還沒收錢；測試報告 E-31）
  void _sayPaid(PosOrder o, PosPayResult x, {int? fallback, bool quick = false}) {
    if (!mounted) return;
    if (x.already) {
      _say('第 ${o.number} 號剛剛已經收好了（${posPayText(x.method)}），不用再收', color: AppColors.warn, icon: Icons.info_outline);
      return;
    }
    final change = x.change ?? fallback;
    _say(
        change != null && change > 0
            ? '第 ${o.number} 號收好了，找 ${ntd(change)}'
            : '第 ${o.number} 號收好了${quick ? ' ${ntd(o.total)}' : ''}',
        // 按錯付款方式（客人付 LINE Pay、按成收現）：馬上改（測試報告 E-04）
        undo: quick
            ? () => _undoPay(o)
            : _settings.payMethods.any((m) => m != x.method)
                ? () {
                    final now = _orders.where((y) => y.id == o.id).firstOrNull;
                    if (now != null) _fixPay(now);
                  }
                : null,
        undoLabel: quick ? '復原' : '收錯了？改',
        seconds: quick ? 5 : 8);
  }

  /// 剛按的「收現」按錯了：回到還沒收錢，營收也拿掉（ops 0364）
  Future<void> _undoPay(PosOrder o) => _act(() async {
        await _repo.posUndoPay(o.id);
        if (!mounted) return;
        if (_last?.id == o.id) _last = null;
        _say('第 ${o.number} 號改回還沒收錢');
      }, money: true);

  /// 退款（ops 0368）：整張退、只退幾樣，錢從哪裡退自己選
  Future<void> _refund(PosOrder o) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    final r = await showPosRefundSheet(context, o, addOns: addOnsOf(_orders, o.id));
    if (r == null || !mounted) return;
    await _act(() async {
      final x = await refundPosOrder(_repo, o, r);
      if (mounted) _say(x.text, color: x.already ? AppColors.warn : null, icon: x.already ? Icons.info_outline : Icons.check_circle, seconds: 6);
    }, money: true);
  }

  Future<void> _cancel(PosOrder o) async {
    if (o.isPaid && _settings.hasMoneyTools) return _refund(o);
    // 分開付收到一半：錢還在店裡，先退回去才能取消（資料庫也會擋，ops 0375）
    if (o.taken > 0) {
      _say('第 ${o.number} 號先收了 ${ntd(o.taken)}，要取消請先退回去',
          color: AppColors.warn, icon: Icons.info_outline, undo: () => _collect(_billOf(o)), undoLabel: '去退回', seconds: 8);
      return;
    }
    final reason =
        await showPosCancelSheet(context, o, addOns: addOnsOf(_orders, o.id));
    if (reason == null) return;
    // 帶打開時是不是已收款（ops 0302）：中間被另一台收款，不會默默變成退款；已經有人退過就照實說
    await _act(() async {
      final already = await _repo.posCancelOrder(o.id, reason, expectPaid: o.isPaid);
      if (!mounted) return;
      if (already) {
        _say('第 ${o.number} 號剛剛已經有人${o.isPaid ? '退款' : '取消'}了，這次沒有再${o.isPaid ? '退' : '取消'}',
            color: AppColors.warn, icon: Icons.info_outline);
      } else {
        _say(o.isPaid ? '第 ${o.number} 號退款了' : '第 ${o.number} 號取消了');
      }
    }, money: o.isPaid);
  }

  /// 這張單現在可以改成哪幾種付款方式（空的＝不能改）
  List<String> _fixChoices(PosOrder o) => posPayFixChoices(o, _settings,
      manager: widget.membership.isManager, me: _repo.currentUserId, now: DateTime.now());

  /// 剛收完的那一張（一分鐘內）：狀態列正在寫「第 N 號已收」時，旁邊放「收錯了？改」
  PosOrder? get _justPaid {
    final l = _last;
    if (l == null || l.method == 'later' || _lastAt == null || DateTime.now().difference(_lastAt!) > const Duration(minutes: 1)) return null;
    final o = _orders.where((o) => o.id == l.id).firstOrNull;
    return o == null || _fixChoices(o).isEmpty ? null : o;
  }

  /// 收錯付款方式：直接改，不用退款重打（測試報告 E-04）
  Future<void> _fixPay(PosOrder o) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    var to = await showPosFixPaySheet(context, o, _fixChoices(o));
    if (to == null || !mounted) return;
    var parts = const <PosPart>[];
    if (to == 'split') {
      final s = await showPosSplitSheet(context,
          title: '第 ${o.number} 號分開付', total: o.total, methods: _settings.payMethods, now: o.pays, action: '改成這樣', askGiven: false);
      if (s == null || !mounted) return;
      (method: to, parts: parts) = posPartsTidy(s.parts);
      // 分來分去還是原本那樣：不用存
      if (to == o.payMethod && posPartsText(parts) == posPartsText(o.pays)) return;
    }
    final method = to;
    await _act(() async {
      await _repo.posChangePay(o.id, method, expect: o.payMethod, pays: parts, expectPays: o.pays);
      if (!mounted) return;
      if (_last case final l? when l.id == o.id) _last = (id: l.id, number: l.number, total: l.total, method: method, given: null, parts: parts);
      _say(parts.isEmpty ? '第 ${o.number} 號改成${posPayText(method)}了' : '第 ${o.number} 號改好了：${posPartsText(parts)}');
    }, money: true);
  }

  /// 改時間、稱呼、桌號（ops 0368，測試報告 E-13）
  Future<void> _changeInfo(PosOrder o) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    final r = await showPosOrderInfoSheet(context, o, tables: _tables);
    if (r == null || !mounted) return;
    await _act(() async {
      try {
        await _repo.posOrderInfo(o, pickupAt: r.pickupAt, guestName: r.guest, phoneTail: r.tail, dine: r.dine, tableId: r.tableId);
      } on StaleWrite catch (e) {
        if (mounted) _say(e.message, color: AppColors.warn, icon: Icons.info_outline, seconds: 8);
        return;
      }
      if (mounted) _say('第 ${o.number} 號改好了');
    });
  }

  /// 待收款卡片上直接「收現 $X」：剛好付現金，一下就收好（GPT 第二輪 P2-05、前 5 項第 4 名）
  Future<void> _payCash(PosOrder o) => o.taken > 0
      ? _collectAll(PosBill([o]), (method: 'cash', given: null)) // 分開付收到一半：收剩下的
      : _act(() async {
          final x = await _repo.posPayOrder(o.id, 'cash', expectedTotal: o.total, expectUnpaid: true);
          _sayPaid(o, x, quick: true);
        }, money: true);

  // ---------------- 桌況（ops 0375） ----------------
  bool _backToTables = false; // 從桌況幫某桌點餐：送好了回桌況
  final _tableChip = GlobalKey(); // 選到的那一桌：桌子多的店，從桌況進來要捲到看得見

  /// 點一張桌子：空的直接幫這桌點餐；有人的看單子、再點、收錢、清桌
  Future<void> _openTable(PosTableNow t) async {
    if (t.state == PosTableState.empty) return _orderAt(t.table);
    final bill = t.bill;
    final pays = bill != null && bill.canCollect;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) {
        void run(VoidCallback f) {
          Navigator.pop(c);
          f();
        }

        const pad = EdgeInsets.symmetric(horizontal: 8); // 三顆排一排：小手機上「分開付」才不會被擠小
        Widget b(String key, String text, VoidCallback f, {bool filled = false, int flex = 1}) => Expanded(
              flex: flex,
              child: ReadOnlyGate(
                label: text,
                child: SizedBox(
                  height: 52,
                  child: filled
                      ? FilledButton(
                          key: Key(key),
                          style: FilledButton.styleFrom(padding: pad),
                          onPressed: () => run(f),
                          child: FittedBox(fit: BoxFit.scaleDown, child: Text(text)))
                      : OutlinedButton(
                          key: Key(key),
                          style: OutlinedButton.styleFrom(padding: pad),
                          onPressed: () => run(f),
                          child: FittedBox(fit: BoxFit.scaleDown, child: Text(text))),
                ),
              ),
            );
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
            child: SheetTitle('${t.table.name}・${t.state.label}・${posSatText(t.since!, DateTime.now())}'),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final o in t.orders) Padding(padding: const EdgeInsets.only(bottom: 8), child: _orderCard(o, inSheet: true, compact: true, hidePay: pays && bill.orders.any((x) => x.id == o.id))),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 14),
            child: Row(children: [
              b('pos-table-more', '再點', () => _orderAt(t.table)),
              const SizedBox(width: 8),
              if (pays) ...[
                if (bill.due > 1) ...[b('pos-table-split', bill.taken > 0 ? '繼續收' : '分開付', () => _collect(bill)), const SizedBox(width: 8)],
                b('pos-table-pay', '收款 ${ntd(bill.due)}', () => _payBill(bill), filled: true, flex: 2),
              ] else if (t.state == PosTableState.eating)
                b('pos-table-clear', '清桌', () => _act(() => _repo.posTableClear(t.table.id), done: '${t.table.name} 空出來了'), filled: true, flex: 2),
            ]),
          ),
        ]);
      },
    );
  }

  /// 幫這一桌點餐：內用、桌號先選好。點到一半的是別的客人就先幫他放著
  Future<void> _orderAt(PosTable t) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    if (_busy) return;
    if (_unsure || _editing != null || _parent != null) {
      _say('先把點到一半的那張送出或清掉，再幫 ${t.name} 點', color: AppColors.warn, icon: Icons.info_outline);
      return;
    }
    if (_lines.isNotEmpty && _tableId != t.id) {
      await _park();
      if (!mounted || _lines.isNotEmpty) return; // 放不下、沒存成：上面已經說了為什麼
    }
    setState(() {
      _dineOverride = 'in';
      _tableId = t.id;
      _source = 'counter';
      _pick = (method: 'later', given: null); // 坐著的客人通常吃完才收；要先收的下面照樣選得到
      _backToTables = true;
    });
    _setView(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _tableChip.currentContext;
      if (c != null) Scrollable.ensureVisible(c, alignment: 0.5);
    });
  }

  /// 桌子換上最新的；都沒有桌子了就不留在桌況那一格
  void _setTables(List<PosTable> next) {
    _tables = next;
    if (next.isEmpty && _tab == PosBoardTab.tables) _tab = PosBoardTab.active;
  }

  /// 「送出・稍後收」：一下就送出，不用先切換再按一次（GPT 第二輪 P1-03）
  void _sendLater() {
    if (_lines.isEmpty || _busy || _unsure) return;
    setState(() => _pick = (method: 'later', given: null));
    _checkout();
  }

  /// 拿掉一樣：5 秒內可以復原（GPT 第二輪 P2-03）。
  /// 拿掉的是最後一樣＝這張不要了：折扣、按老樣子帶進來的稱呼一起拿掉，不會算到下一位客人；復原時一起放回來
  void _removeLine(int i) {
    final removed = _lines[i];
    final name = removed.name;
    final last = _lines.length == 1 && _editing == null;
    final discount = last ? _discount : null;
    final guest = last && _presetGuest != null && _guest.text == _presetGuest ? _presetGuest : null;
    // 送出中、還不確定時沒拿掉，就不記復原（不然復原會多加一份；Codex P2）
    if (!_up(() {
      _lines = [
        for (final (j, x) in _lines.indexed)
          if (j != i) x
      ];
      _active = -1;
      if (discount != null) _discount = null;
      if (guest != null) {
        _guest.clear();
        _presetGuest = null;
      }
    })) return;
    _undoTimer?.cancel();
    setState(() => _undo = (line: removed, index: i, name: name, discount: discount, guest: guest));
    // 垃圾桶就在份數旁邊，手滑按到的不一定馬上發現（第三份報告 2026-12-30：5 秒太短）
    _undoTimer = Timer(const Duration(seconds: 10), () {
      if (mounted) setState(() => _undo = null);
    });
  }

  void _undoRemove() {
    final u = _undo;
    if (u == null || _busy) return;
    _undoTimer?.cancel();
    // 只把拿掉的那一樣放回原本的位置；之後又加、又改的都留著（Codex P2：整份換回去會把後來點的弄丟）
    _up(() {
      final next = [..._lines];
      final same = next.indexWhere((x) => x.sameAs(u.line));
      // 一行最多 99 份：加起來超過就各放一行，不要少一份（GPT CR-POS-34）
      if (same >= 0 && next[same].qty + u.line.qty <= 99) {
        next[same] = next[same].withQty(next[same].qty + u.line.qty);
      } else {
        next.insert(u.index.clamp(0, next.length), u.line);
      }
      _lines = next;
      _discount ??= u.discount;
      if (u.guest != null && _guest.text.trim().isEmpty) _guest.text = _presetGuest = u.guest!;
    });
    setState(() => _undo = null);
  }

  void _edit(PosOrder o) {
    if (_busy) return;
    if (_unsure) {
      _say('請先回點單確認上一張單', color: AppColors.warn, icon: Icons.info_outline);
      return;
    }
    final drafts = [for (final l in o.lines) draftFromLine(l)];
    if (drafts.contains(null)) {
      _fail('這張單有品項已經從菜單刪掉了，不能改；要加點請開追加單');
      return;
    }
    // 換到別張單：剛刪的那一樣不能復原進這張單（Codex P2）
    _undoTimer?.cancel();
    setState(() {
      _undo = null;
      _lines = drafts.cast<PosDraftLine>();
      _active = -1;
      _editing = o;
      _editVersion = null;
      _parent = null;
      _pickupAt = o.pickupAt; // 只顯示（改單不改取餐時間；GPT 第四輪 P2-9）
      _dineOverride = o.dine;
      _guest.text = o.guestName ?? '';
      _tail.text = o.phoneTail ?? '';
      _note.text = o.note ?? '';
      _discount = o.discountRule;
      _pick = (method: 'later', given: null);
    });
    _setView(true);
    // 點完之後改過價錢：先講清楚怎麼算（測試報告 E-05）
    if (_settings.hasSmallTools && _lines.any((l) => !l.isCustom && (posMenuPrice(_menu!, l) ?? l.unitPrice) != l.unitPrice)) {
      _say('點完之後改過價錢：原本點的照舊，新加的照現在的價錢', color: AppColors.warn, icon: Icons.info_outline, seconds: 8);
    }
  }

  void _addOn(PosOrder o) {
    if (_busy) return;
    if (_unsure) {
      _say('請先回點單確認上一張單', color: AppColors.warn, icon: Icons.info_outline);
      return;
    }
    // 不經過 _clearDraft：手機裡存的一般購物車留著，追加做完再拿回來
    _undoTimer?.cancel();
    setState(() {
      _undo = null;
      _lines = const [];
      _active = -1;
      _editing = null;
      _editVersion = null;
      _note.clear();
      // 電話預訂的追加：沿用原單的取餐時間、電話預訂（GPT 第三輪 P1：追加單變成外帶、排到原單前面，煎台會太早做）
      _source = o.source == 'phone' ? 'phone' : 'counter';
      _pick = null;
      _discount = null;
      final pk = o.pickupAt;
      _pickupAt = pk != null && pk.isAfter(DateTime.now().subtract(const Duration(minutes: 4))) ? pk : null;
      _clientKey = const Uuid().v4();
      _parent = o;
      _dineOverride = o.dine;
      _guest.text = o.guestName ?? '';
      _tail.text = o.phoneTail ?? '';
    });
    _saveCart().ignore();
    _setView(true);
  }

  // ---------------- 畫面 ----------------
  @override
  Widget build(BuildContext context) {
    final menu = _menu;
    if (widget.full) return _fullScaffold(menu);
    if (menu == null) {
      return _err != null
          ? ErrorView(message: friendlyError(_err!), onRetry: _load)
          : const Center(child: CircularProgressIndicator());
    }
    final pending = _pending;
    final busy = _busyText;
    // 櫃檯：連不上、掃碼新單都放在固定高度的那一列（_statusRow），菜單位置不會上下跳（GPT 第二輪 P1-01）
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _header(),
      if (_counter && widget.membership.isManager && _settings.setupStep > 0 && !menu.isEmpty) _setupStrip(),
      if (!_counter && _offline)
        _strip(Icons.wifi_off, '連不上，畫面上的訂單可能不是最新的；網路好了會自己更新', AppColors.bad,
            key: const Key('pos-offline')),
      if (!_counter && pending.isNotEmpty)
        InkWell(
          key: const Key('pos-pending-banner'),
          onTap: _jumpToPending,
          child: _strip(
              Icons.notifications_active_outlined,
              '${pending.length} 張掃碼新單等你接單（最久 ${pending.first.minutesSince(DateTime.now())} 分鐘）',
              pending.first.minutesSince(DateTime.now()) >= 3
                  ? AppColors.bad
                  : AppColors.warn,
              // 有人亂點一堆：一次都不接（測試報告 E-19）
              action: pending.length >= 3 && _settings.hasSmallTools
                  ? TextButton(key: const Key('pos-reject-all'), onPressed: _busy ? null : () => _reject(pending), child: const Text('都不接'))
                  : null),
        ),
      if (!_counter && busy != null) _strip(Icons.qr_code_2, '單子太多，掃碼先停。按「完成」就恢復', AppColors.warn, key: const Key('pos-busy')),
      Expanded(child: _counter ? _counterView(menu) : _boardView()),
    ]);
  }

  bool get _offline => _fails >= 2;

  // ---------------- 今天的單、昨天留下來的單 ----------------
  /// 這一格的單：進行中、合計只有今天的，昨天留下來的收在上面那一條（[_oldStrip]）
  List<PosOrder> _board(PosBoardTab t) => boardOrders(_orders, t, bizToday(), now: DateTime.now());

  /// 等接單的掃碼單（今天的）
  List<PosOrder> get _pending => pendingOrders(_orders, now: DateTime.now());

  /// 昨天還沒完成的（煎台、飲料那台不放：由前台處理）
  List<PosOrder> get _old => _station.isAll ? oldOpenOrders(_orders, DateTime.now()) : const [];

  /// 看單正在看「昨天還沒完成」的那幾張
  bool _showOld = false;
  bool get _onOld => _showOld && _tab == PosBoardTab.active && _old.isNotEmpty;

  /// 單子滿了、掃碼自己先停收（測試報告 E-06）
  String? get _busyText => posBusyText(_orders, _settings, DateTime.now());

  /// 「完成」：按錯了 5 秒內可以復原。離來拿還有 1 小時以上的先問（ZD25-03）
  Future<void> _finish(PosOrder o) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    final at = o.pickupAt;
    if (at != null && posDoneTooEarly(o, DateTime.now())) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('第 ${o.number} 號還沒到時間'),
          content: Text('客人${posWhenText(at)} 才來拿。確定已經做好了嗎？'),
          actions: [
            TextButton(key: const Key('pos-early-done'), onPressed: () => Navigator.pop(c, true), child: const Text('已經做好了')),
            FilledButton(key: const Key('pos-early-keep'), onPressed: () => Navigator.pop(c, false), child: const Text('先不要')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    await _act(() => _repo.posMakeOrder(o.id, 'served'),
        done: '第 ${o.number} 號完成了',
        undo: () => _act(() => _repo.posMakeOrder(o.id, o.makeStatus == 'served' ? 'doing' : o.makeStatus),
            done: '第 ${o.number} 號改回進行中'));
  }

  /// 「全部完成」：這一格接了單、還沒完成的一次改成完成，5 秒內可以復原。
  /// 還沒收錢的完成後留在「待收款」；等接單的、晚一點才來拿的預訂不動
  Future<void> _doneAll(List<PosOrder> list) async {
    final targets = posDoneAllTargets(list, DateTime.now());
    if (targets.isEmpty) return;
    final was = {for (final o in targets) o.id: o.makeStatus};
    await _act(() async {
      final done = await _repo.posMakeMany(
          _store, [for (final e in was.entries) (id: e.key, from: e.value, make: 'served', at: null)]);
      if (!mounted) return;
      _showOld = false;
      _say(done.isEmpty ? '這幾張剛剛都有人處理好了' : '${done.length} 張都完成了',
          undo: done.isEmpty
              ? null
              : () => _act(() async {
                    // 只改回這次真的改到的；別台先完成的、之後又有人動過的不動（Codex P2）
                    final back = await _repo.posMakeMany(
                        _store, [for (final x in done) (id: x.id, from: 'served', make: was[x.id]!, at: x.at)]);
                    if (!mounted) return;
                    final kept = done.length - back.length;
                    _say(back.isEmpty
                        ? '這幾張剛剛有人動過，沒有改回去'
                        : '${back.length} 張改回進行中${kept > 0 ? '，$kept 張剛剛有人動過，沒有改' : ''}');
                  }));
    });
  }

  /// 「昨天還沒完成 3 張」：收成一條放在今天的單上面，不混在一起（測試報告 E-33：排第一張、寫「14:35 取」，像等一下要來拿）
  Widget _oldStrip(List<PosOrder> old, {bool big = false}) {
    final targets = posDoneAllTargets(old, DateTime.now()).length;
    final style = big ? TextButton.styleFrom(minimumSize: const Size(72, 44), textStyle: AppFont.base.copyWith(fontSize: AppType.title, fontWeight: AppFont.heading)) : null;
    return Container(
      key: const Key('pos-old'),
      // 左右跟下面的單對齊；全螢幕時上面是狀態列，留一點空
      margin: big ? const EdgeInsets.fromLTRB(12, 10, 12, 0) : const EdgeInsets.fromLTRB(8, 0, 8, 8),
      padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
      decoration: BoxDecoration(
          color: AppColors.card, borderRadius: BorderRadius.circular(AppRadius.md), border: Border.all(color: AppColors.line)),
      child: Row(children: [
        Icon(Icons.history, size: 18, color: AppColors.muted),
        const SizedBox(width: 8),
        Expanded(
            child: Text(oldOpenText(old, DateTime.now()),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppColors.muted, fontWeight: AppFont.label, fontSize: big ? AppType.title : null))),
        if (targets > 0)
          ReadOnlyGate(
            label: '都完成',
            child: TextButton(key: const Key('pos-old-done'), onPressed: _busy ? null : () => _doneAll(old), style: style, child: const Text('都完成')),
          ),
        TextButton(
            key: const Key('pos-old-toggle'),
            onPressed: () => setState(() => _showOld = !_showOld),
            style: style,
            child: Text(_showOld ? '回今天的單' : '看一下')),
      ]),
    );
  }

  /// 開店 3 步沒走完就離開：說還差哪一步，點了接著做（測試報告 E-01）
  Widget _setupStrip() => InkWell(
        key: const Key('pos-setup-continue'),
        onTap: () async {
          await Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => PosSetupScreen(membership: widget.membership)));
          await _reloadMenu();
        },
        child: _strip(
            Icons.checklist,
            _settings.setupStep == 1 ? '菜單還是範本的價錢，點這裡改成你店裡的' : '還差最後一步：選收錢習慣，點這裡繼續',
            AppColors.warn),
      );

  Widget _strip(IconData icon, String text, Color color, {Key? key, Widget? action}) =>
      Container(
        key: key,
        color: color.withValues(alpha: 0.14),
        padding: EdgeInsets.fromLTRB(16, action == null ? 10 : 2, action == null ? 16 : 4, action == null ? 10 : 2),
        child: Row(children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
              child: Text(text,
                  style: TextStyle(color: color, fontWeight: AppFont.label))),
          if (action != null) action,
        ]),
      );

  Widget _header() {
    final m = widget.membership;
    final unpaid = _board(PosBoardTab.unpaid).length;
    final active = _board(PosBoardTab.active).length;
    // 手機放不下兩個數字（會折成兩行被切掉）：待收在下面那一列就看得到
    final roomy = MediaQuery.sizeOf(context).width >= 600;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(children: [
        Expanded(
          child: SegmentedButton<bool>(
            key: const Key('pos-view'),
            segments: [
              const ButtonSegment(value: true, label: Text('點單')),
              ButtonSegment(
                  value: false,
                  label: Text('看單${active > 0 ? ' $active' : ''}${unpaid > 0 && roomy ? '・未收 $unpaid' : ''}',
                      maxLines: 1, softWrap: false)),
            ],
            selected: {_counter},
            showSelectedIcon: false,
            onSelectionChanged: (v) => _setView(v.first),
          ),
        ),
        // 店裡的平板取代出單機（老闆 2026-12-22）：全螢幕、看單放大、螢幕不會自己關
        if (roomy)
          TextButton.icon(
            key: const Key('pos-full-open'),
            onPressed: _openFull,
            icon: const Icon(Icons.open_in_full, size: 18),
            label: const Text('全螢幕'),
          )
        else
          IconButton(
            key: const Key('pos-full-open'),
            tooltip: '全螢幕（平板放店裡用）',
            onPressed: _openFull,
            icon: const Icon(Icons.open_in_full),
          ),
        // 尖峰太忙：老闆、店長一鍵暫停掃碼點餐（櫃檯照樣能點；GPT 審計畫 2026-12-16）
        if (m.isManager && _settings.acceptOnline)
          (_settings.pausedAt(DateTime.now()))
              ? TextButton(
                  key: const Key('pos-resume-quick'),
                  onPressed: _busy ? null : () => _pause(0),
                  child: Text('${timeText(_settings.pausedUntil!)} 前暫停・恢復',
                      style: TextStyle(color: AppColors.warn)),
                )
              : PopupMenuButton<int>(
                  key: const Key('pos-pause-quick'),
                  tooltip: '暫停掃碼點餐',
                  icon: const Icon(Icons.pause_circle_outline),
                  onSelected: _pause,
                  itemBuilder: (c) => [for (final v in const [15, 30, 60]) PopupMenuItem(value: v, child: Text('暫停掃碼點餐 $v 分鐘'))],
                ),
        if (posMoneyVisible(context, m))
          TextButton(
            key: const Key('pos-day'),
            onPressed: () => _openDay(m),
            child: Text('今日 ${ntd(todayPaidTotal(_orders, bizToday()))}',
                style: const TextStyle(fontWeight: AppFont.heading)),
          )
        // 看不到營收的人（兼職）也要交班點錢：只放這一顆，不寫應該有多少
        else if (_settings.cashFloat case final fl?)
          TextButton(key: const Key('pos-shift-count'), onPressed: () => showPosCashCount(context, m, cashFloat: fl), child: const Text('交班點錢')),
      ]),
    );
  }

  /// 今天收了多少：在裡面退過款，回來馬上重讀，不用等下一次自動更新
  Future<void> _openDay(Membership m) async {
    await showPosDaySheet(context, m, cashFloat: _settings.cashFloat, waiting: _waiting.wanted.length);
    if (mounted) await refreshNow();
  }

  Future<void> _pause(int minutes) async {
    await _act(() => _repo.setPosSettings(_store, {'pause_minutes': minutes}),
        done: minutes == 0 ? '恢復掃碼點餐了' : '掃碼點餐暫停 $minutes 分鐘，櫃檯照樣能點');
    await _reloadMenu();
  }

  // ---------------- 櫃檯 ----------------
  Widget _counterView(PosMenu menu) {
    if (menu.isEmpty) return _emptyMenu();
    final fav = menu.featuredItems;
    final cats = menu.liveCategories;
    final other = menu.uncategorized;
    final catList = [
      if (fav.isNotEmpty) ('_fav', '常用'),
      // 熟客的老樣子：存過才出現
      if (_presets.isNotEmpty) ('_preset', '老樣子'),
      for (final c in cats) (c.id, c.name),
      if (other.isNotEmpty) ('_other', '其他'),
    ];
    // 選著的分類被停用、刪掉了：換回第一個（Codex P2）
    final cat =
        catList.any((c) => c.$1 == _cat) ? _cat : catList.firstOrNull?.$1;
    final items = switch (cat) {
      '_fav' => fav,
      '_other' => other,
      _ => menu.itemsIn(cat)
    };
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final catBar = SizedBox(
      height: wide ? 52 : 60,
      child: ListView(
          key: const Key('pos-cats'),
          scrollDirection: wide ? Axis.vertical : Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          children: [
            for (final (id, name) in catList)
              Padding(
                  padding: wide
                      ? const EdgeInsets.only(bottom: 6)
                      : const EdgeInsets.only(right: 6),
                  child: SelectChip(
                    key: Key('pos-cat-$id'),
                    large: true,
                    label: Text(name),
                    selected: id == cat,
                    onSelected: (_) => setState(() => _cat = id),
                  )),
            // 菜單沒有的東西：直接打名稱和多少錢（ops 0368，測試報告 E-29）
            if (_settings.hasMoneyTools)
              SelectChip(key: const Key('pos-custom'), large: true, label: const Text('＋菜單沒有的'), selected: false, onSelected: (_) => _addCustom()),
          ]),
    );
    final grid = cat == '_preset' ? _presetGrid() : _itemGrid(items);
    if (wide) {
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: 140, child: catBar),
        Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
              _statusRow(),
              Expanded(child: grid),
            ])),
        Container(
          width: 380,
          decoration: BoxDecoration(
              border: Border(left: BorderSide(color: AppColors.line))),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: _cartList()),
            _payBar(),
          ]),
        ),
      ]);
    }
    // 量一下結帳區多高（每次畫完量，變了才重畫）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final h = _payKey.currentContext?.size?.height;
      if (h != null && mounted && (h - _payH).abs() > 1) setState(() => _payH = h);
    });
    return LayoutBuilder(builder: (c, box) {
      // 菜單至少留 2 排完整的；購物車最多佔三分之一，多的在裡面自己捲（GPT 第四輪 P1-1）
      final cols = (box.maxWidth / 130).floor().clamp(3, 7);
      final tileH = (box.maxWidth - 16 - 8 * (cols - 1)) / cols / (cat != '_preset' && _hasSizes(items) ? 1.32 : 1.6);
      // 飲料要問兩樣以上（甜度、冰塊）：那幾排一起看得到比較重要，菜單留一排多一點、往下捲還有
      final line = _active >= 0 && _active < _lines.length ? _lines[_active] : null;
      final lineItem = line == null ? null : menu.items.where((x) => x.id == line.itemId).firstOrNull;
      final asks = lineItem == null ? 0 : menu.groupsOf(lineItem).where((g) => g.mustAsk && !g.isSize).length;
      // 自己打開明細的：看全部比較重要，菜單留一排，按「收起來」就回來
      final gridMin = _cartOpen ? tileH + 16 : (asks >= 2 ? tileH * 1.3 + 16 : tileH * 2 + 8 + 16);
      final room = box.maxHeight - 60 - 44 - _payH - gridMin;
      // 最少也要看得到一行加它的選項（約 100）
      // 橫拿、鍵盤打開時高度很小：下限不能比上限大（Codex P2）
      final top = box.maxHeight / (_cartOpen ? 2 : 3);
      // 收起來的明細＝摘要一行＋正在點的那一樣＋一排選項（約 150），整塊看得到
      final double cartMax = room.clamp(math.min(_cartOpen ? 100.0 : 110.0, top), top).toDouble();
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        catBar,
        _statusRow(),
        Expanded(child: grid),
        if (_lines.isNotEmpty || _editing != null || _parent != null || _undo != null)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: cartMax),
            child: DecoratedBox(
              decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: AppColors.line))),
              child: _cartOpen ? _cartList(collapsible: true) : _cartCompact(),
            ),
          ),
        KeyedSubtree(key: _payKey, child: _payBar()),
      ]);
    });
  }

  Widget _emptyMenu() {
    final mgr = widget.membership.isManager;
    // 有餐點、只是全部停用：範本只能用在空的菜單（資料庫會擋），直接帶他去菜單（GPT CR-POS-35）
    final allOff = _menu!.items.isNotEmpty;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.restaurant_menu, size: 40, color: AppColors.muted),
          const SizedBox(height: 12),
          Text(allOff ? '菜單上的餐點都停用了' : '還沒有菜單',
              style: const TextStyle(
                  fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 6),
          Text(allOff
                  ? (mgr ? '到菜單把要賣的餐點打開就能點單。' : '請老闆或店長到菜單打開。')
                  : (mgr ? '有菜單就拍下來，沒有就選一份範本再改價錢。' : '請老闆或店長先設定菜單。'),
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.muted)),
          if (mgr && allOff) ...[
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('pos-open-menu'),
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => PosMenuScreen(membership: widget.membership)));
                await _reloadMenu();
              },
              child: const Text('打開菜單'),
            ),
          ] else if (mgr) ...[
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('pos-setup-start'),
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) =>
                        PosSetupScreen(membership: widget.membership)));
                await _reloadMenu();
              },
              child: const Text('開始設定（3 步）'),
            ),
            // 開第二家店：不用一樣一樣重打（ops 0368，測試報告 E-03）
            if (_settings.hasMoneyTools && posMenuCopySources(context, widget.membership).isNotEmpty) ...[
              const SizedBox(height: 10),
              OutlinedButton(
                key: const Key('pos-menu-copy'),
                onPressed: () async {
                  if (await copyPosMenu(context, widget.membership) && mounted) await _reloadMenu();
                },
                child: const Text('照另一家店的菜單'),
              ),
            ],
          ],
        ]),
      ),
    );
  }

  /// 菜單上面固定高度的一列（有沒有東西都佔一樣的位置，菜單不會上下跳；GPT 第二輪 P1-01）：
  /// 連不上 > 掃碼新單 > 剛收完的那一單 > 單子太多掃碼先停了 > 上一單（收多少、找多少；退款了就寫已退款）> 提示；
  /// 右邊「待收 N・$X」點了跳待收款，剛收完的一分鐘內換成「收錯了？改」
  /// [board]＝全螢幕的看單：沒事的時候寫還有幾張在做、最久等了多久；上一單只提 45 秒
  Widget _statusRow({bool board = false}) {
    final unpaid = _board(PosBoardTab.unpaid);
    final pending = _pending;
    final recent = _lastAt != null && DateTime.now().difference(_lastAt!) <= const Duration(seconds: 45);
    // 剛收完錢先看找多少，過一下才寫「單子太多」
    final busy = _last != null && recent ? null : _busyText;
    final l = board && !recent ? null : _last;
    IconData icon;
    String text;
    Color color;
    VoidCallback? tap;
    var big = false;
    final f = _flash;
    // 等網路的單：看單那邊自己有一條（[_waitStrip]），這裡只在點單那邊寫
    final wait = board ? 0 : _waiting.wanted.length, stuck = board ? 0 : _waiting.stuck(bizToday()).length;
    final showLast = !_offline && f == null && pending.isEmpty && busy == null && wait == 0 && l != null;
    // 手機的看單：連不上、掃碼新單、單子太多，最上面那一條已經寫了，這裡不用再寫一次
    final said = board && !widget.full;
    if (f != null) {
      // 剛做的事最先寫：沒網路時按了沒做成，也要看得到為什麼（測試報告 E-15）
      icon = f.icon;
      text = f.text;
      color = f.color;
    } else if (_offline && !said) {
      icon = Icons.wifi_off;
      text = wait > 0
          ? '連不上，$wait 張先記在這台'
          : _cutOff && !board
              ? '連不上，照樣可以點，會先記在這台'
              : '連不上，網路好了會自己更新';
      color = AppColors.bad;
      if (wait > 0) tap = _openWaiting;
    } else if (stuck > 0) {
      icon = Icons.error_outline;
      text = '$stuck 張離線的單沒送出去，點這裡處理';
      color = AppColors.bad;
      tap = _openWaiting;
    } else if (wait > 0) {
      final held = _heldText;
      icon = held == null ? Icons.sync : Icons.error_outline;
      text = held ?? '$wait 張離線的單正在送';
      color = held == null ? AppColors.warn : AppColors.bad;
      tap = _openWaiting;
    } else if (pending.isNotEmpty && !said) {
      icon = Icons.notifications_active_outlined;
      text = '${pending.length} 張掃碼新單等你接單';
      color = AppColors.warn;
      tap = board
          ? _jumpToPending
          : () {
              _setView(false);
              setState(() => _tab = PosBoardTab.active);
            };
    } else if (busy != null && !said) {
      icon = Icons.qr_code_2;
      text = busy;
      color = AppColors.warn;
      tap = board
          ? null
          : () {
              _setView(false);
              setState(() => _tab = PosBoardTab.active);
            };
    } else if (l != null) {
      final o = _orders.where((o) => o.id == l.id).firstOrNull;
      final change = l.given == null || l.method == 'later' ? null : l.given! - posCashDue(l.method, l.total, l.parts);
      if (o != null && o.partRefunded) {
        icon = Icons.undo;
        text = '第 ${o.number} 號退了 ${ntd(o.refunded)}，還收 ${ntd(o.kept)}';
        color = AppColors.muted;
      } else if (o != null && o.status == 'cancelled') {
        // 退款、取消了：不要再寫「已收」（GPT 第二輪 P1-02）
        icon = Icons.undo;
        text = o.payStatus == 'refunded'
            ? '第 ${o.number} 號已退款 ${ntd(o.total)}'
            : '第 ${o.number} 號已取消';
        color = AppColors.muted;
      } else if (l.method == 'later' && !(o?.isPaid ?? false)) {
        icon = Icons.schedule;
        text = '第 ${l.number} 號送出了，還沒收 ${ntd(o?.total ?? l.total)}';
        color = AppColors.warn;
      } else {
        icon = Icons.check_circle;
        // 先送出、後來改過餐點的：照現在的金額（GPT CR-POS-33：原本寫送出當時的）
        // 要找錢的先寫找多少：分開付的每一筆寫在後面會把它擠掉
        text = '第 ${l.number} 號已收 ${ntd(o?.total ?? l.total)}${change != null && change > 0 ? '，找 ${ntd(change)}' : l.method == 'cash' || l.method == 'later' ? '' : '（${l.parts.isEmpty ? posPayText(l.method) : posPartsText(l.parts)}）'}';
        color = AppColors.good;
        big = change != null && change > 0;
      }
      tap = () {
        final o = _orders.where((o) => o.id == l.id).firstOrNull;
        if (o != null) _openOrder(o);
      };
    } else if (board && _tab == PosBoardTab.unpaid && unpaid.isNotEmpty) {
      // 待收款那一格：寫還有幾張沒收、一共多少
      icon = Icons.payments_outlined;
      text = '還沒收錢 ${unpaid.length} 張，共 ${ntd(unpaid.fold<int>(0, (s, o) => s + o.due))}';
      color = AppColors.muted;
    } else if (board && _tab == PosBoardTab.tables) {
      icon = Icons.table_restaurant_outlined;
      text = posTableSummary(posTableBoard(_tables, _orders, DateTime.now()));
      color = AppColors.muted;
    } else if (board) {
      // 這台只看幾類的，只數自己還要做的那幾張
      final making = _station.filter(_board(PosBoardTab.active), _menu!);
      final now = DateTime.now();
      final longest = making.fold<int>(0, (m, o) => o.pickupAt == null ? math.max(m, o.minutesSince(now)) : m);
      icon = making.isEmpty ? Icons.check_circle_outline : Icons.receipt_long_outlined;
      text = making.isEmpty
          ? '沒有在做的單'
          : '製作中 ${making.length} 張${longest >= 1 ? '，最久的等了 $longest 分鐘' : ''}';
      color = AppColors.muted;
    } else {
      icon = Icons.touch_app_outlined;
      // 長按＝賣完寫在這裡，第一次用就知道（GPT 第四輪 P2-11）
      text = '點選加入訂單，長按標記賣完';
      color = AppColors.muted;
    }
    final due = unpaid.fold<int>(0, (s, o) => s + o.due);
    // 全螢幕的看單：站遠一點也看得到，高一點、字大一點
    final large = board && widget.full;
    // 提醒（沒存、價錢改了）：寫兩行、旁邊不放「待收」，後半句才不會被切掉（測試報告 E-14）
    final alarm = f != null && f.color != AppColors.good;
    return SizedBox(
      key: const Key('pos-status'),
      height: large ? 52 : 44,
      child: Material(
        color: color == AppColors.muted ? Colors.transparent : color.withValues(alpha: 0.14),
        child: Row(children: [
          Expanded(
            child: InkWell(
              key: Key(f != null ? 'pos-flash' : (showLast ? 'pos-last' : 'pos-status-main')),
              // 提醒太長被切掉的：點一下看全部
              onTap: f == null
                  ? tap
                  : alarm
                      ? () => showDialog<void>(
                          context: context,
                          builder: (c) => AlertDialog(
                              content: Text(f.text, style: const TextStyle(height: 1.5)),
                              actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))]))
                      : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(children: [
                  Icon(icon, size: large ? 22 : 18, color: color),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(text,
                          maxLines: alarm ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: color == AppColors.muted ? AppColors.muted : null,
                              fontWeight: AppFont.heading,
                              height: alarm ? 1.25 : null,
                              fontSize: alarm ? (large ? AppType.body : AppType.small) : big || large ? AppType.title : null))),
                ]),
              ),
            ),
          ),
          if (f?.undo case final u?)
            TextButton(
              key: const Key('pos-flash-undo'),
              onPressed: _busy
                  ? null
                  : () {
                      setState(() => _flash = null);
                      u();
                    },
              style: large
                  ? TextButton.styleFrom(
                      minimumSize: const Size(88, 44),
                      textStyle: AppFont.base.copyWith(fontSize: AppType.title, fontWeight: AppFont.heading))
                  : null,
              child: Text(f!.label),
            )
          else if (showLast ? _justPaid : null case final o?)
            // 剛收完款：按錯付款方式，馬上改（測試報告 E-04）
            TextButton(key: const Key('pos-last-fix'), onPressed: _busy ? null : () => _fixPay(o), child: const Text('收錯了？改'))
          else if (large && f == null && !_offline && pending.length >= 3 && _settings.hasSmallTools)
            // 有人亂點一堆：一次都不接（測試報告 E-19）
            TextButton(key: const Key('pos-reject-all'), onPressed: _busy ? null : () => _reject(pending), child: const Text('都不接'))
          // 只看幾類的那台（煎台、飲料台）不收錢，也沒有待收款那一格
          // 手機的看單：上面的分格鈕就寫著待收款幾張，這裡不重複
          else if (!alarm && unpaid.isNotEmpty && _station.isAll && (!board || widget.full && _tab != PosBoardTab.unpaid))
            TextButton(
              key: const Key('pos-unpaid-jump'),
              onPressed: () {
                _setView(false);
                setState(() => _tab = PosBoardTab.unpaid);
              },
              child: Text('待收 ${unpaid.length}・${ntd(due)} ›',
                  style: TextStyle(color: AppColors.warn, fontWeight: AppFont.heading)),
            ),
        ]),
      ),
    );
  }

  Future<void> _openOrder(PosOrder o) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        // 品項很多也捲得到下面的按鈕（Codex P2）
        builder: (c) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetTitle('上一單'),
                _orderCard(o, inSheet: true),
              ]),
        ),
      );

  /// 這一頁有沒有分大小杯的餐點（格子要高一點，放得下兩個價錢）
  bool _hasSizes(List<PosItem> items) => items.any((i) {
        final n = _menu!.sizesOf(i).length;
        return n == 2 || n == 3;
      });

  Widget _itemGrid(List<PosItem> items) => LayoutBuilder(builder: (c, box) {
        final cols = (box.maxWidth / 130).floor().clamp(3, 7);
        return GridView.count(
          controller: _gridCtl,
          padding: const EdgeInsets.all(8),
          crossAxisCount: cols,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          // 手機上餐點格矮一點，菜單多看得到一排（老闆 2026-12-17「明細擋到菜單」）；有大小杯的高一點，兩個價錢才好按
          childAspectRatio: _hasSizes(items) ? (box.maxWidth < 900 ? 1.32 : 1.2) : (box.maxWidth < 900 ? 1.6 : 1.3),
          children: [for (final it in items) _itemButton(it)],
        );
      });

  Widget _itemButton(PosItem it) {
    final n = _lines
        .where((l) => l.itemId == it.id)
        .fold<int>(0, (s, l) => s + l.qty);
    final sizes = _menu!.sizesOf(it);
    // 兩、三種大小：直接放在格子上按；更多種的寫「起」，點了再選
    final split = !it.soldOut && (sizes.length == 2 || sizes.length == 3);
    final badge = n > 0
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(10)),
            child: Text('$n', style: TextStyle(color: AppColors.onPrimary, fontWeight: AppFont.heading)),
          )
        : null;
    final name = Text(it.name,
        maxLines: split ? 1 : 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
            fontSize: AppType.title,
            fontWeight: AppFont.heading,
            color: it.soldOut ? AppColors.muted : AppColors.text,
            decoration: it.soldOut ? TextDecoration.lineThrough : null));
    return Material(
      color:
          it.soldOut ? AppColors.card.withValues(alpha: 0.5) : AppColors.card,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(
              color: n > 0 ? AppColors.primary : AppColors.line,
              width: n > 0 ? 2 : 1)),
      child: InkWell(
        key: Key('pos-item-${it.id}'),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: () => _tapItem(it),
        onLongPress: () => _toggleSoldOut(it),
        child: split
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 6, 0),
                    child: Row(children: [Expanded(child: name), if (badge != null) badge]),
                  ),
                ),
                _sizeButtons(it, sizes),
              ])
            : Padding(
                padding: const EdgeInsets.all(8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: name),
                  Row(children: [
                    Text(it.soldOut ? '賣完' : '${ntd(it.price)}${sizes.length > 3 ? ' 起' : ''}',
                        style: TextStyle(color: it.soldOut ? AppColors.bad : AppColors.muted)),
                    const Spacer(),
                    if (badge != null) badge,
                  ]),
                ]),
              ),
      ),
    );
  }

  /// 餐點格下半：中杯、大杯各自的價錢，按哪一邊就是哪一種（一下就點好餐點＋大小）
  Widget _sizeButtons(PosItem it, List<({PosOption option, int price})> sizes) {
    final three = sizes.length > 2;
    return Container(
      height: 42,
      decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, z) in sizes.indexed)
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(border: i == 0 ? null : Border(left: BorderSide(color: AppColors.line))),
              child: InkWell(
                key: Key('pos-item-${it.id}-${z.option.id}'),
                onTap: z.option.soldOut ? null : () => _tapItem(it, sizeId: z.option.id),
                child: Semantics(
                  button: true,
                  label: '${it.name} ${z.option.name} ${z.price} 元',
                  excludeSemantics: true,
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text.rich(TextSpan(children: [
                          TextSpan(
                              text: posSizeShort(z.option.name),
                              style: TextStyle(color: AppColors.muted, fontSize: three ? AppType.caption : AppType.small)),
                          TextSpan(
                              text: three ? ' ${z.price}' : '  ${z.price}',
                              style: TextStyle(fontSize: three ? AppType.small : AppType.title, fontWeight: AppFont.heading)),
                        ])),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }

  /// 老樣子：一個熟客一格，按一下整份加進來；長按改名、刪掉
  Widget _presetGrid() => LayoutBuilder(builder: (c, box) {
        final cols = (box.maxWidth / 210).floor().clamp(1, 4);
        return GridView.count(
          controller: _gridCtl,
          padding: const EdgeInsets.all(8),
          crossAxisCount: cols,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: (box.maxWidth - 16 - 8 * (cols - 1)) / cols / 96,
          children: [
            for (final p in _presets)
              () {
                final r = presetDraft(p.lines, _menu!);
                return Material(
                  color: AppColors.card,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.lg), side: BorderSide(color: AppColors.line)),
                  child: InkWell(
                    key: Key('pos-preset-${p.name}'),
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    onTap: () => _tapPreset(p),
                    onLongPress: () => _presetMenu(p),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(
                              child: Text(p.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading))),
                          Text(ntd(draftTotal(r.lines)), style: TextStyle(color: AppColors.muted)),
                        ]),
                        const SizedBox(height: 4),
                        Expanded(
                          child: Text(
                              [
                                for (final l in r.lines)
                                  '${l.name}${l.optionNames.isEmpty ? '' : '（${l.optionText}）'}${l.qty > 1 ? ' ×${l.qty}' : ''}',
                                if (r.gone.isNotEmpty) '${r.gone.join('、')}今天沒有',
                              ].join('、'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: r.gone.isEmpty ? AppColors.muted : AppColors.warn, fontSize: AppType.small, height: 1.35)),
                        ),
                      ]),
                    ),
                  ),
                );
              }(),
          ],
        );
      });

  /// 購物車：每一行（點一下展開快速選項）；改單、追加單上面寫清楚
  /// 手機上平常的明細：只放正在點的那一樣（選項排一排左右滑）；全部明細點下面的合計才打開
  Widget _cartCompact() {
    final i = _active >= 0 && _active < _lines.length ? _active : -1;
    final title = _editing != null
        ? '改第 ${_editing!.number} 號'
        : _parent != null
            ? '追加到第 ${_parent!.number} 號'
            : null;
    if (i < 0 && _undo == null && title == null) return const SizedBox.shrink();
    return SingleChildScrollView(
      // 換一樣餐點就從頭看（上一杯捲到加料，下一杯還是先看到甜度）
      key: ValueKey('pos-compact-$i'),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(title, style: TextStyle(color: AppColors.warn, fontWeight: AppFont.heading)),
          ),
        if (_undo case final u?) _undoRow(u),
        if (i >= 0) _lineRow(i, _lines[i], oneRow: true),
      ]),
    );
  }

  Widget _undoRow(_Undo u) => Container(
        key: const Key('pos-undo-row'),
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.only(left: 10),
        decoration: BoxDecoration(
            color: AppColors.cardHigh,
            borderRadius: BorderRadius.circular(AppRadius.md)),
        child: Row(children: [
          Expanded(
              child: Text('拿掉了「${u.name}」',
                  style: TextStyle(color: AppColors.muted))),
          TextButton(
              key: const Key('pos-undo'),
              onPressed: _busy ? null : _undoRemove,
              child: const Text('復原')),
        ]),
      );

  Widget _cartList({bool collapsible = false}) {
    final title = _editing != null
        ? '改第 ${_editing!.number} 號'
        : _parent != null
            ? '追加到第 ${_parent!.number} 號'
            : null;
    final list = ListView(
      controller: _cartCtl,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      shrinkWrap: true,
      children: [
        if (!collapsible && title != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(title,
                style: TextStyle(
                    color: AppColors.warn, fontWeight: AppFont.heading)),
          ),
        if (_undo case final u?) _undoRow(u),
        if (_lines.isEmpty && _undo == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text('按餐點就加進來',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.muted)),
          ),
        for (final (i, l) in _lines.indexed) _lineRow(i, l),
      ],
    );
    if (!collapsible) return list;
    // 「收起來」固定在上面，不跟著明細捲走
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
        key: const Key('pos-cart-collapse'),
        onTap: () => setState(() => _cartOpen = false),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            Expanded(
                child: Text(title ?? '明細 ${draftCount(_lines)} 份・${ntd(_total)}',
                    style: TextStyle(
                        color: title != null ? AppColors.warn : AppColors.muted, fontWeight: AppFont.label))),
            Text('收起來', style: TextStyle(color: AppColors.primary, fontWeight: AppFont.label)),
            Icon(Icons.expand_more, color: AppColors.primary),
          ]),
        ),
      ),
      Flexible(child: list),
    ]);
  }

  Widget _lineRow(int i, PosDraftLine l, {bool oneRow = false}) {
    final menu = _menu!;
    final it = menu.items.where((x) => x.id == l.itemId).firstOrNull;
    final groups = it == null ? const <PosOptionGroup>[] : menu.groupsOf(it);
    // 手機收起來的明細：沒有選項的餐點不多佔一排（備註打開明細就有）
    final open = i == _active && it != null && (groups.isNotEmpty || !oneRow);
    final missing = unasked(l, groups);
    final same = open ? sameAsLastCup(_lines, i, menu) : null;
    // 手機收起來的明細只有兩行字：大小寫在名字後面，選好的、還沒選的寫在同一行
    final size = !oneRow
        ? null
        : [
            for (final g in groups)
              if (g.isSize)
                for (final o in g.options)
                  if (l.optionIds.contains(o.id)) o.name
          ].firstOrNull;
    final picked = [
      for (final n in l.optionNames)
        if (n != size) n,
      if ((l.note ?? '').isNotEmpty) l.note!,
    ].join('、');
    return Container(
      key: Key('pos-line-$i'),
      margin: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(
        color: open ? AppColors.cardHigh : null,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(key: i == _active ? _activeLineKey : null, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          onTap: () => setState(() => _active = open ? -1 : i),
          child: Row(children: [
            const SizedBox(width: 6),
            if (oneRow)
              Expanded(child: _compactTitle(i, l, size: size, picked: picked, missing: missing, same: same))
            else
              Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.name,
                        style: const TextStyle(fontWeight: AppFont.heading)),
                    if (l.optionNames.isNotEmpty || (l.note ?? '').isNotEmpty)
                      Text(
                          [
                            if (l.optionNames.isNotEmpty) l.optionText,
                            if ((l.note ?? '').isNotEmpty) l.note!
                          ].join('・'),
                          style: TextStyle(
                              color: AppColors.muted, fontSize: AppType.small)),
                    // 每次都要問的還沒選：講清楚是哪一組（沒選不能結帳）
                    if (missing.isNotEmpty)
                      Text('還沒選${missing.map((g) => g.name).join('、')}',
                          key: Key('pos-missing-$i'),
                          style: TextStyle(
                              color: AppColors.warn, fontSize: AppType.small, fontWeight: AppFont.heading))
                    // 說明只寫在第一樣，整張單才看得清楚
                    else if (!open && i == 0 && groups.isNotEmpty)
                      Text('點這裡改口味、加料',
                          style: TextStyle(
                              color: AppColors.muted, fontSize: AppType.small)),
                  ]),
            ),
            // 按鈕 48×48、中間拉開，手忙、手上有油也不容易按錯（GPT 第二輪 P2-02）
            IconButton(
              key: Key('pos-minus-$i'),
              tooltip: l.qty == 1 ? '拿掉' : '少一份',
              icon: Icon(l.qty == 1 ? Icons.delete_outline : Icons.remove),
              onPressed: () => l.qty == 1
                  ? _removeLine(i)
                  : _up(() => _lines = [
                        for (final (j, x) in _lines.indexed)
                          j == i ? x.withQty(x.qty - 1) : x
                      ]),
            ),
            // 份數點一下可以直接打（公司訂 20 杯）
            InkWell(
              key: Key('pos-qty-$i'),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              onTap: () => _typeQty(i),
              child: Semantics(
                button: true,
                label: '${l.qty} 份，點一下改份數',
                excludeSemantics: true,
                child: Container(
                  width: 36,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppRadius.sm), border: Border.all(color: AppColors.line)),
                  child: Text('${l.qty}',
                      style: const TextStyle(
                          fontSize: AppType.title, fontWeight: AppFont.heading)),
                ),
              ),
            ),
            IconButton(
              key: Key('pos-plus-$i'),
              tooltip: '多一份',
              icon: const Icon(Icons.add),
              onPressed: l.qty >= 99
                  ? null
                  : () => _up(() => _lines = [
                        for (final (j, x) in _lines.indexed)
                          j == i ? x.withQty(x.qty + 1) : x
                      ]),
            ),
            SizedBox(
                width: 56,
                child: Text(ntd(l.total), textAlign: TextAlign.right)),
            const SizedBox(width: 6),
          ]),
        ),
        // 手機收起來的明細：要問的各一排、其他合成一排左右滑，不往下長（老闆 2026-12-17）
        if (open)
          PosOptionPanel(
            index: i,
            line: l,
            groups: groups,
            compact: oneRow,
            onToggle: (g, o) => _toggleOption(i, g, o),
            onSoldOut: _toggleOptionSoldOut,
            onNote: () => _typeNote(i),
            same: oneRow ? null : same?.text,
            onSame: same == null ? null : () => _sameCup(i, same.options),
          ),
      ]),
    );
  }

  /// 手機收起來的明細，左邊那一格：名字＋大小一行，下面一行寫選好的和還沒選的；
  /// 第二杯起，這一格就是「同上一杯」的按鈕（甜度冰塊一下帶過來），不多佔一排
  Widget _compactTitle(int i, PosDraftLine l,
      {String? size, required String picked, required List<PosOptionGroup> missing, ({List<PosOption> options, String text})? same}) {
    final name = Text(size == null ? l.name : '${l.name} $size',
        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: AppFont.heading));
    if (same != null) {
      return Semantics(
        button: true,
        label: '套用上一杯：${same.text}',
        child: InkWell(
          key: Key('pos-same-$i'),
          onTap: () => _sameCup(i, same.options),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              // 名字後面寫「還沒選」：下面那一格是要按的，不是已經選好的
              //（原本只寫「同上 半糖・少冰」，看起來像選好了；第三份報告 2026-12-30）
              Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: name),
                if (missing.isNotEmpty)
                  Text('　還沒選',
                      key: Key('pos-missing-$i'),
                      style: TextStyle(color: AppColors.warn, fontSize: AppType.small, fontWeight: AppFont.heading)),
              ]),
              Container(
                margin: const EdgeInsets.only(top: 3),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                    border: Border.all(color: AppColors.primary.withValues(alpha: 0.6)),
                    borderRadius: BorderRadius.circular(AppRadius.sm)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.replay, size: 14, color: AppColors.primary),
                  const SizedBox(width: 4),
                  Flexible(
                      // 手機窄，全寫會被切成「半糖…」：只寫套用什麼
                      child: Text('${MediaQuery.sizeOf(context).width < 600 ? '套用 ' : '套用上一杯：'}${same.text}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: AppColors.primary, fontSize: AppType.small, height: 1.2))),
                ]),
              ),
            ]),
          ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      name,
      if (picked.isNotEmpty || missing.isNotEmpty)
        Text.rich(
          TextSpan(children: [
            if (picked.isNotEmpty) TextSpan(text: picked, style: TextStyle(color: AppColors.muted)),
            if (picked.isNotEmpty && missing.isNotEmpty) TextSpan(text: '・', style: TextStyle(color: AppColors.muted)),
            if (missing.isNotEmpty)
              TextSpan(
                  text: '還沒選${missing.map((g) => g.name).join('、')}',
                  style: TextStyle(color: AppColors.warn, fontWeight: AppFont.heading)),
          ]),
          key: missing.isEmpty ? null : Key('pos-missing-$i'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: AppType.small),
        ),
    ]);
  }

  /// 最下面固定的結帳區：內用外帶、預訂備註、合計；收款方式；主按鈕（或滑桿）
  Widget _payBar() {
    final total = _total;
    final pick = _payPick;
    final s = _settings;
    final empty = _lines.isEmpty;
    final hasExtra = _source == 'phone' ||
        _discount != null ||
        _pickupAt != null ||
        _guest.text.trim().isNotEmpty ||
        _tail.text.trim().isNotEmpty ||
        _note.text.trim().isNotEmpty;
    return Material(
      color: AppColors.cardHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(children: [
                  if (_editing == null)
                    SelectChip(
                      key: const Key('pos-dine'),
                      large: true,
                      label: Text(_dine == 'in' ? '內用' : '外帶'),
                      selected: true,
                      onSelected: (_) => _up(() {
                        _dineOverride = _dine == 'in' ? 'out' : 'in';
                        if (_dineOverride == 'out') _tableId = null;
                      }),
                    ),
                  const SizedBox(width: 6),
                  // 窄螢幕讓這顆縮、字變省略號，合計和展開鈕一定放得下（Codex P2）。
                  // 中間剩下的位置都給它：原本跟空白對半分，有餐點時手機、平板都被截成「預…」（老闆 2026-12-22）
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const Key('pos-extra'),
                        onPressed: _busy || _unsure ? null : _openExtra,
                        icon: Icon(
                            hasExtra ? Icons.edit_note : Icons.add_comment_outlined,
                            size: 18),
                        // 手機放不下三個詞，寫前兩個就好（備註也在裡面，每一樣自己也有備註鈕）
                        label: Text(
                            hasExtra
                                ? _extraText()
                                : MediaQuery.sizeOf(context).width < 430 && !empty
                                    ? '預訂・折扣'
                                    : '預訂・折扣・備註',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ),
                  if (!empty || _editing != null || _parent != null)
                    IconButton(
                      key: const Key('pos-clear'),
                      tooltip:
                          _editing != null || _parent != null ? '不改了' : '清空',
                      onPressed: _busy ? null : _confirmClear,
                      icon: const Icon(Icons.close),
                    ),
                  // 手機：點合計打開／收起全部明細（明細平常不佔菜單的位置；老闆 2026-12-17）
                  InkWell(
                    key: const Key('pos-cart-summary'),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    onTap: empty || MediaQuery.sizeOf(context).width >= 900
                        ? null
                        : () => setState(() {
                              _cartOpen = !_cartOpen;
                              // 打開是要看全部（念一遍給客人聽）：選項先收起來，要改哪一樣再點
                              if (_cartOpen) _active = -1;
                            }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
                        if (!empty && MediaQuery.sizeOf(context).width < 900 && MediaQuery.sizeOf(context).width >= 400) ...[
                          Text('${draftCount(_lines)} 份 ',
                              style: TextStyle(color: AppColors.muted, fontWeight: AppFont.label)),
                        ],
                        // 打了折：前面寫原價（畫掉），一看就知道有折
                        if (_off > 0)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Text(ntd(_sum),
                                key: const Key('pos-total-was'),
                                style: TextStyle(color: AppColors.muted, decoration: TextDecoration.lineThrough)),
                          ),
                        Text(ntd(total),
                            key: const Key('pos-total'),
                            style: const TextStyle(
                                fontSize: AppType.display,
                                fontWeight: AppFont.figure)),
                        if (!empty && MediaQuery.sizeOf(context).width < 900)
                          Icon(_cartOpen ? Icons.expand_more : Icons.expand_less, color: AppColors.primary),
                      ]),
                    ),
                  ),
                ]),
                // 內用：選桌子（有設桌子才出現；GPT 第四輪 P2-8）
                // 追加單跟著原單，不另外選桌子（Codex P2）
                if (_editing == null && _parent == null && _dine == 'in' && _tables.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 44,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        for (final t in _tables)
                          Padding(
                            key: _tableId == t.id ? _tableChip : null,
                            padding: const EdgeInsets.only(right: 6),
                            child: SelectChip(
                              key: Key('pos-table-${t.name}'),
                              large: true,
                              label: Text(t.name),
                              selected: _tableId == t.id,
                              onSelected: (_) => _up(() => _tableId = _tableId == t.id ? null : t.id),
                            ),
                          ),
                      ]),
                    ),
                  ),
                ],
                if (_editing == null && !_unsure) ...[
                  const SizedBox(height: 6),
                  _payRow([
                    // 先放著的單：沒有在點的時候排第一個，一下就拿得回來
                    if (empty && _parked.isNotEmpty) _parkedChip(),
                    if (s.payFirst || pick.method == 'cash')
                      for (final v in cashNotes(total))
                        SelectChip(
                          key: Key('pos-given-$v'),
                          large: true,
                          label: Text('收 $v'),
                          selected: pick.method == 'cash' && pick.given == v,
                          onSelected: empty
                              ? null
                              : (_) => _setPick(pick.given == v
                                  ? null
                                  : (method: 'cash', given: v)),
                        ),
                    if (!s.payFirst)
                      SelectChip(
                        key: const Key('pos-pick-cash'),
                        large: true,
                        label: const Text('現金'),
                        selected: pick.method == 'cash',
                        onSelected: empty
                            ? null
                            : (_) => _setPick(pick.method == 'cash'
                                ? null
                                : (method: 'cash', given: null)),
                      ),
                    for (final m in s.payMethods)
                      if (m != 'cash')
                        SelectChip(
                          key: Key('pos-pick-$m'),
                          large: true,
                          label: Text(posPayText(m)),
                          selected: pick.method == m,
                          onSelected: empty
                              ? null
                              : (_) => _setPick(pick.method == m
                                  ? null
                                  : (method: m, given: null)),
                        ),
                    // 客人給的不是整數鈔：打實收金額，算找零（GPT 第四輪 P2-7）
                    if (s.payFirst || pick.method == 'cash')
                      SelectChip(
                        key: const Key('pos-given-other'),
                        large: true,
                        label: Text(pick.method == 'cash' && pick.given != null && !cashNotes(total).contains(pick.given)
                            ? '收 ${pick.given}'
                            : '其他金額'),
                        selected: pick.method == 'cash' && pick.given != null && !cashNotes(total).contains(pick.given),
                        onSelected: empty ? null : (_) => _askGiven(total),
                      ),
                    // 一張單分幾筆付（ops 0368，測試報告 E-22）
                    if (s.hasMoneyTools && total > 1)
                      SelectChip(
                        key: const Key('pos-pick-split'),
                        large: true,
                        label: const Text('分開付'),
                        selected: pick.method == 'split' || pick.method == 'each',
                        // 連不上、資料庫還沒有 0375：照舊先分好金額再送
                        onSelected: (_) => _cutOff || !_collects
                            ? _split(total)
                            : _setPick(pick.method == 'each' ? null : (method: 'each', given: null)),
                      ),
                    // 一下就送出（不用先切換再按一次；GPT 第二輪 P1-03）
                    if (s.payFirst)
                      ReadOnlyGate(
                        label: '送出・稍後收',
                        child: OutlinedButton.icon(
                          key: const Key('pos-pick-later'),
                          onPressed: empty || _busy ? null : _sendLater,
                          icon: const Icon(Icons.schedule, size: 18),
                          label: const Text('送出・稍後收'),
                        ),
                      ),
                    // 客人還在想、去拿錢：先放著，先幫下一位點（測試報告 E-10）
                    if (!empty && _parent == null)
                      OutlinedButton.icon(
                        key: const Key('pos-park'),
                        onPressed: _busy ? null : _park,
                        icon: const Icon(Icons.pause, size: 18),
                        label: const Text('先放著'),
                      ),
                    if (!empty && _parked.isNotEmpty) _parkedChip(),
                  ]),
                ],
                // 送不出去：先記在這台，接著幫下一位點（測試報告 E-16）
                if (_unsure && _editing == null && _parent == null) ...[
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    key: const Key('pos-wait-keep'),
                    onPressed: _busy ? null : _keepWaiting,
                    icon: const Icon(Icons.save_outlined, size: 18),
                    label: const Text('先記著，點下一張'),
                  ),
                ],
                const SizedBox(height: 8),
                ReadOnlyGate(
                  label: '結帳',
                  child: _mainButton(total, pick,
                      s.swipePay && _editing == null && pick.method != 'later' && pick.method != 'each'),
                ),
              ]),
        ),
      ),
    );
  }

  /// 收款的按鈕。手機排成一排、左右滑，結帳區不往上長（老闆 2026-12-17「明細擋到菜單」）；
  /// 平板、電腦的明細自己一欄，夠高就全部列出來（不夠高的先留給甜度、冰塊那些選項）
  Widget _payRow(List<Widget> chips) {
    final size = MediaQuery.sizeOf(context);
    if (size.width >= 900 && size.height >= 780) {
      return Wrap(spacing: 6, runSpacing: 6, children: [for (final w in chips) SizedBox(height: 44, child: w)]);
    }
    return SizedBox(
      height: 44,
      child: ScrollConfiguration(
        // 電腦用滑鼠也拖得動
        behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
        // 不用 ListView：按鈕換過之後它會自己修正位置，回到最前面時第一顆被切掉一點
        child: SlideHint(
          child: SingleChildScrollView(
            key: const Key('pos-pay-row'),
            controller: _chipCtl,
            scrollDirection: Axis.horizontal,
            child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final w in chips) Padding(padding: const EdgeInsets.only(right: 6), child: w)]),
          ),
        ),
      ),
    );
  }

  Widget _parkedChip() => SelectChip(
      key: const Key('pos-parked'), large: true, label: Text('放著 ${_parked.length} 張'), selected: false, onSelected: (_) => _openParked());

  /// 資料庫能一個一個收（ops 0375）；今天還沒有單、看不出來的先當作可以，送出後真的不行再用原本的收款視窗
  bool get _collects => _orders.isEmpty || _orders.any((o) => o.canCollect);

  /// 分開付：分好按「收好了」就送出，不用回來再按一次
  Future<void> _split(int total) async {
    if (_busy || _unsure || _lines.isEmpty) return;
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    final r = await showPosSplitSheet(context,
        title: '分開付', total: total, methods: _settings.payMethods, now: _payPick.method == 'split' ? _parts : const []);
    if (r == null || !mounted || _busy || _unsure || total != _total) return;
    final t = posPartsTidy(r.parts);
    setState(() {
      _parts = t.parts;
      _pick = (method: t.method, given: r.given);
    });
    await _checkout();
  }

  void _setPick(PosPayPick? p) {
    if (_busy || _unsure || !mounted) return;
    setState(() => _pick = p);
    // 外送平台的單：順手記平台的單號，看單上寫「外送・Uber 1A2B」，外送員來拿對得上
    if (p?.method == 'delivery' && _editing == null && _parent == null && _guest.text.trim().isEmpty) {
      _askPlatformNo();
    }
  }

  Future<void> _askPlatformNo() async {
    final v = await askPosText(context,
        title: '平台的單號', hint: '例如 Uber 1A2B', help: '會寫在看單上，外送員來拿時對得上。不填也可以。', max: 20);
    if (v == null || v.isEmpty || !mounted || _busy || _unsure) return;
    _up(() => _guest.text = v);
  }

  /// 打客人給了多少：比應收少不收
  Future<void> _askGiven(int total) async {
    final v = await askGivenAmount(context, total);
    if (v != null) _setPick((method: 'cash', given: v));
  }

  String _mainLabel(int total, PosPayPick p) {
    if (_editing != null) return '更新這張單';
    if (_busy) return '正在確認…請勿重複收款';
    if (_unsure) {
      final how = p.method == 'later' || p.method == 'each' ? '稍後收' : posPayText(p.method);
      return '重試原單・$how ${ntd(total)}';
    }
    return '${_cutOff && _parent == null && _lines.isNotEmpty ? '先記著・' : ''}${_payLabel(total, p)}';
  }

  String _payLabel(int total, PosPayPick p) {
    return switch (p.method) {
      'later' => '送出・稍後收 ${ntd(total)}',
      'each' => '送出，一個一個收 ${ntd(total)}',
      // 招待的單：折完是 0 元
      'cash' when total == 0 && _lines.isNotEmpty => '送出・不用收錢',
      'cash' when p.given != null =>
        '收 ${ntd(p.given!)}・找 ${ntd(p.given! - total)}',
      'cash' => '現金收訖 ${ntd(total)}',
      'mobile' => '行動支付已入帳 ${ntd(total)}',
      'card' => '刷卡已入帳 ${ntd(total)}',
      'delivery' => '外送單送出 ${ntd(total)}',
      'split' => '分開付收好了 ${ntd(total)}',
      _ => '其他方式已收 ${ntd(total)}',
    };
  }

  Widget _mainButton(int total, PosPayPick p, bool swipe) {
    final notYet = _notYet;
    final label = notYet ?? _mainLabel(total, p);
    final can = _lines.isNotEmpty && !_busy;
    if (swipe && notYet == null) {
      return SwipeToConfirm(
        key: const Key('pos-swipe'),
        label: label,
        enabled: can,
        resetKey: '$total|${p.method}|${p.given}',
        onConfirm: _checkout,
      );
    }
    return SizedBox(
      height: 56,
      child: FilledButton(
        key: const Key('pos-checkout'),
        // 還不能收錢的時候不用金色：遠遠看就知道還沒好
        style: notYet == null
            ? null
            : FilledButton.styleFrom(
                backgroundColor: AppColors.card, foregroundColor: AppColors.warn, side: BorderSide(color: AppColors.warn.withValues(alpha: 0.6))),
        onPressed: can ? _checkout : null,
        child: Text(label,
            style: const TextStyle(
                fontSize: AppType.title, fontWeight: AppFont.heading)),
      ),
    );
  }

  String _extraText() => [
        if (_discount case final d?) d.label,
        if (_pickupAt != null) posPickupText(_pickupAt!) else if (_source == 'phone') '電話預訂',
        if (_guest.text.trim().isNotEmpty) _guest.text.trim(),
        if (_tail.text.trim().isNotEmpty) '末碼 ${_tail.text.trim()}',
        if (_note.text.trim().isNotEmpty) '有備註',
      ].join('・');

  Future<void> _confirmClear() async {
    // 還不確定有沒有送到：也給得走，但先講清楚要去哪裡確認（原本一直連不上就整台卡在這張單；GPT CR-POS-25）
    if (_unsure) {
      final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
                title: const Text('上一張還不確定有沒有送到'),
                content: const Text('先到「看單」找找有沒有這張單。已經在那裡就不用再送；確定沒有再清掉重點。'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('先留著')),
                  FilledButton(
                      key: const Key('pos-clear-unsure'),
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('確定沒有，清掉')),
                ],
              ));
      if (ok != true || !mounted) return;
      return _clearDraft();
    }
    if (_lines.length > 1) {
      final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
                title: Text(
                    _editing != null || _parent != null ? '不改了？' : '清空這張單？'),
                content: Text('${draftCount(_lines)} 份餐點會拿掉。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('留著')),
                  FilledButton(
                      key: const Key('pos-clear-go'),
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('清空')),
                ],
              ));
      if (ok != true) return;
    }
    _clearDraft();
  }

  /// 預訂・折扣・備註：整張單打折、電話預訂、稱呼、末四碼、備註、存成老樣子（現場單不用填）
  Future<void> _openExtra() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final tailBad = !_tailOk();
        // 鍵盤打開時也捲得到下面的欄位和按鈕（Codex P2）
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              16, 0, 16, 16 + MediaQuery.viewInsetsOf(c).bottom),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetTitle('預訂・折扣・備註'),
                if (_canDiscount) ...[
                  Row(children: [
                    const Text('折扣', style: TextStyle(fontWeight: AppFont.heading)),
                    const SizedBox(width: 10),
                    if (_off > 0)
                      Text('${ntd(_sum)} − ${ntd(_off)} ＝ ${ntd(_total)}',
                          key: const Key('pos-disc-sum'), style: TextStyle(color: AppColors.muted)),
                  ]),
                  const SizedBox(height: 6),
                  PosDiscountRow(
                      value: _discount,
                      sum: _sum,
                      onChanged: (d) {
                        _up(() => _discount = d);
                        set(() {});
                      }),
                  const SizedBox(height: 14),
                ],
                // 幾點來拿：選了就是電話預訂、到店再收（GPT 第二輪 P1-04、前 5 項第 5 名）
                if (_parent == null && _editing == null) ...[
                  Text('幾點來拿', style: const TextStyle(fontWeight: AppFont.heading)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final m in posPickupMinutes)
                      SelectChip(
                        key: Key('pos-pickup-$m'),
                        label: Text('$m 分鐘後'),
                        selected: false,
                        onSelected: (_) {
                          _setPickup(posPickupAfter(DateTime.now(), m));
                          set(() {});
                        },
                      ),
                    SelectChip(
                      key: const Key('pos-pickup-custom'),
                      label: Text(_pickupAt == null ? '自訂時間' : posPickupText(_pickupAt!)),
                      selected: _pickupAt != null,
                      onSelected: (_) async {
                        final now = DateTime.now();
                        final t = await pickTime24(
                            c,
                            TimeOfDay.fromDateTime(toTaipei(_pickupAt ?? posPickupAfter(now, 15))),
                            help: '客人幾點來拿');
                        if (t == null) return;
                        _setPickup(posPickupClock(now, t.hour, t.minute, was: _pickupAt));
                        set(() {});
                      },
                    ),
                    if (_pickupAt != null)
                      TextButton(
                          key: const Key('pos-pickup-clear'),
                          onPressed: () {
                            _up(() => _pickupAt = null);
                            set(() {});
                          },
                          child: const Text('不用')),
                  ]),
                  // 選了幾點：哪一天來拿（測試報告 E-21：原本後天的單記不進來）
                  if (_pickupAt case final at?) ...[
                    const SizedBox(height: 8),
                    PosPickupDays(
                        value: at,
                        onChanged: (v) {
                          _setPickup(v);
                          set(() {});
                        }),
                  ],
                  const SizedBox(height: 8),
                ],
                if (_parent == null && _editing == null)
                  SwitchListTile(
                    key: const Key('pos-phone'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('電話、LINE 預訂'),
                    value: _source == 'phone',
                    onChanged: (v) {
                      _up(() {
                        _source = v ? 'phone' : 'counter';
                        if (!v) _pickupAt = null;
                      });
                      set(() {});
                    },
                  ),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      key: const Key('pos-guest'),
                      controller: _guest,
                      maxLength: 20,
                      // 改單只改餐點和備註，稱呼、末碼改了也存不進去：鎖起來（Codex P2）
                      enabled: _editing == null,
                      decoration: const InputDecoration(
                          labelText: '稱呼', hintText: '王先生', counterText: ''),
                      onChanged: (_) => _up(() {}),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: NumberField(
                      key: const Key('pos-tail'),
                      controller: _tail,
                      enabled: _editing == null,
                      grouping: false,
                      maxDigits: 4,
                      tooLong: '末碼只要 4 個數字',
                      decoration: InputDecoration(
                          labelText: '電話末四碼',
                          errorText: tailBad ? '請填 4 個數字' : null),
                      onChanged: (_) {
                        _up(() {});
                        set(() {});
                      },
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('pos-note'),
                  controller: _note,
                  maxLength: 100,
                  decoration: const InputDecoration(
                      labelText: '整張單的備註', counterText: ''),
                  onChanged: (_) => _up(() {}),
                ),
                const SizedBox(height: 8),
                // 選了幾點來拿：這一下就送出預訂（到店再收），不用回去再按（目標 5 下）
                if (_pickupAt != null && _editing == null && _parent == null && _lines.isNotEmpty)
                  FilledButton(
                      key: const Key('pos-book-go'),
                      onPressed: tailBad || _busy
                          ? null
                          : () {
                              Navigator.pop(c);
                              _sendLater();
                            },
                      child: Text('確認預訂・${posPickupText(_pickupAt!)}・到店收 ${ntd(_total)}'))
                else
                  FilledButton(
                      onPressed: () => Navigator.pop(c), child: const Text('好了')),
                // 熟客：這一份存起來，下次按一下就整份加進來
                if (_lines.any((l) => !l.isCustom) && draftOptionProblem(_lines, _menu!) == null)
                  TextButton.icon(
                    key: const Key('pos-preset-save'),
                    onPressed: _busy
                        ? null
                        : () {
                            final lines = [for (final l in _lines) if (!l.isCustom) l], name = _guest.text.trim();
                            Navigator.pop(c);
                            _savePreset(lines, name);
                          },
                    icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                    label: const Text('存成老樣子（熟客下次按一下就好）'),
                  ),
              ]),
        );
      }),
    );
    if (mounted) setState(() {});
  }

  void _setPickup(DateTime at) {
    final wasIn = _dine == 'in';
    if (!_up(() {
      _pickupAt = at;
      _source = 'phone';
      _dineOverride = 'out';
      _tableId = null;
    })) return;
    // 本來是內用：講一聲改成外帶了（GPT 第四輪 P2-8）
    if (wasIn) _say('預訂來拿：已改成外帶', color: AppColors.warn, icon: Icons.info_outline);
  }

  // ---------------- 出單 ----------------
  /// 點一下＝這一份做好了；再點一下改回來。先換畫面再寫資料庫，尖峰時不用等
  Future<void> _tick(PosOrder o, List<PosPiece> pieces, bool done) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    // 還在寫的那一樣先不收（同一個不要連按兩次；整行和它的一份算同一樣）
    bool writing(PosPiece p) => _ticks.entries.any((t) => t.value.saved == null && t.key.startsWith('${p.line.id}|') && (p.part == null || t.key == p.key || t.key == '${p.line.id}|'));
    final todo = [for (final p in pieces) if (p.done != done && !writing(p)) p];
    if (todo.isEmpty) return;
    void paint(bool v, List<PosPiece> list) {
      PosOrderLine one(PosOrderLine l) => list.where((p) => p.line.id == l.id).fold(l, (x, p) => x.withPart(p.part, v));
      _orders = [for (final x in _orders) x.id == o.id ? x.withLines([for (final l in x.lines) one(l)]) : x];
    }

    setState(() {
      for (final p in todo) {
        // 整行一起打勾：之前一份一份的不算了
        if (p.part == null) _ticks.removeWhere((k, _) => k.startsWith('${p.line.id}|'));
        _ticks[p.key] = (done: done, saved: null);
      }
      paint(done, todo);
    });
    for (final p in todo) {
      try {
        await _repo.posItemDone(p.line.id, done, part: p.part);
        _ticks[p.key] = (done: done, saved: DateTime.now());
      } catch (e) {
        _ticks.remove(p.key);
        if (mounted) {
          setState(() => p.part != null
              ? paint(!done, [p])
              : _orders = [
                  for (final x in _orders)
                    x.id == o.id ? x.withLines([for (final l in x.lines) l.id == p.line.id ? l.withTicksOf(p.line) : l]) : x
                ]);
          _fail(e);
        }
      }
    }
    if (mounted) setState(() {});
  }

  /// 現在畫面上的那幾份（復原時照最新的單找回來）
  List<PosPiece> _nowPieces(PosOrder o, Set<String> keys) => {
        for (final l in o.lines)
          for (final p in [PosPiece(line: l, name: l.name), ...posPieces(l, _menu!)])
            if (keys.contains(p.key)) p.key: p
      }.values.toList();

  /// 「合計」上的「都好了」：每張單上的這一樣一起打勾（5 秒內可以復原）
  Future<void> _tickAll(PosTodo t) async {
    final hit = [
      for (final o in _orders) (order: o, pieces: [for (final l in o.lines) for (final p in posPieces(l, _menu!)) if (!p.done && t.keys.contains(p.key)) p])
    ].where((x) => x.pieces.isNotEmpty).toList();
    if (hit.isEmpty) return;
    _say('${t.name} ${t.qty} 份都好了', undo: () {
      for (final x in hit) {
        final now = _orders.where((o) => o.id == x.order.id).firstOrNull;
        if (now != null) _tick(now, _nowPieces(now, {for (final p in x.pieces) p.key}), false);
      }
    });
    await Future.wait([for (final x in hit) _tick(x.order, x.pieces, true)]);
  }

  Future<void> _pickStation() async {
    final v = await askPosStation(context, _menu?.liveCategories ?? const [], _station.categories);
    if (v == null || !mounted) return;
    setState(() {
      _station = PosStation(v);
      if (!_station.isAll && _tab != PosBoardTab.totals) _tab = PosBoardTab.active;
    });
    SharedPreferences.getInstance()
        .then((p) => v.isEmpty ? p.remove('pos_station_$_store') : p.setStringList('pos_station_$_store', [...v]))
        .ignore();
  }

  /// 這台只看的那幾類叫什麼（煎台那台寫「蛋餅、漢堡吐司」）
  String get _stationText => [
        for (final c in _menu?.liveCategories ?? const <PosCategory>[]) if (_station.categories.contains(c.id)) c.name
      ].join('、');

  Widget _totalsView(bool big) {
    final r = posTodoTotals(_board(PosBoardTab.active), _menu!,
        station: widget.full ? _station : const PosStation(), now: DateTime.now());
    return PosTotalsView(items: r.items, later: r.later, big: big, onDone: storeReadOnly(context) ? null : _tickAll);
  }

  Widget _boardView() {
    final old = _old;
    final base = _onOld ? old : _board(_tab);
    // 等接單的排最前面（全螢幕本來就這樣）：上面寫有幾張等你接單，往下找才看得到就漏了
    final list = _tab == PosBoardTab.today ? searchOrders(base, _q) : _railOrders(base);
    // 待收款：同一桌點了好幾次的合成一張（ops 0375）
    final cards = _tab == PosBoardTab.unpaid ? _together(list) : list;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final full = widget.full;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // 全螢幕、螢幕夠寬：分格鈕放在最上面那一列（_fullBar），這裡不再放一次
      if (!(full && _fullWide))
        SizedBox(
          height: full ? 56 : 52,
          child: Row(children: [
            Expanded(
              child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  children: _boardTabChips()),
            ),
            // 全螢幕的「全部完成」在右上角的更多裡
            if (!full && _tab == PosBoardTab.active) _boardMenu(),
          ]),
        ),
      if (_tab == PosBoardTab.today)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: TextField(
            key: const Key('pos-search'),
            textAlignVertical: TextAlignVertical.center,
            decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: '找取餐號、稱呼、末四碼',
                isDense: true),
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
      // 固定高度的一列（剛做完的事、連不上、掃碼新單、還有幾張在做），單子的位置不會上下跳。
      // 手機原本是有事才冒出來、把整排單往下推 44 點，連按兩樣第二下容易按到隔壁（測試報告 E-31）
      _statusRow(board: true),
      if (_tab == PosBoardTab.active && _waiting.list.isNotEmpty) _waitStrip(big: full),
      if (_tab == PosBoardTab.active && old.isNotEmpty) _oldStrip(old, big: full),
      if (_tab == PosBoardTab.totals)
        Expanded(child: _totalsView(full))
      else if (_tab == PosBoardTab.tables)
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: PosTableBoard(tables: posTableBoard(_tables, _orders, DateTime.now()), now: DateTime.now(), onTap: _openTable, big: full),
          ),
        )
      else if (full && _tab != PosBoardTab.today)
        Expanded(child: _ticketRail(_tab == PosBoardTab.active ? _station.filter(list, _menu!) : cards))
      else
      Expanded(
        child: RefreshIndicator(
          onRefresh: _load,
          child: list.isEmpty
              ? ListView(children: [
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(_q.isNotEmpty ? '今天沒有找到「$_q」' : _emptyText(),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.muted)),
                  )
                ])
              : wide
                  // 一張最窄 300，把寬度排滿（第 5 批：原本固定 340，平板右邊空一大塊、一排只有兩張）
                  ? LayoutBuilder(builder: (c, box) {
                      const gap = 8.0, narrowest = 300.0;
                      final room = box.maxWidth - gap * 2;
                      final cols = math.max(1, ((room + gap) / (narrowest + gap)).floor());
                      final w = ((room - gap * (cols - 1)) / cols).floorToDouble();
                      return SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(gap),
                        child: Wrap(spacing: gap, runSpacing: gap, children: [
                          for (final x in cards) SizedBox(width: w, child: _card(x, compact: w < 340))
                        ]),
                      );
                    })
                  : LayoutBuilder(
                      builder: (c, box) => ListView(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                        children: [
                          for (final x in cards)
                            Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: _card(x, compact: box.maxWidth < 356))
                        ],
                      ),
                    ),
        ),
      ),
    ]);
  }

  /// 要一起收的合成一張 [PosBill]，其他照原本一張一張的 [PosOrder]；排在第一張原本的位置
  List<Object> _together(List<PosOrder> list) {
    final seen = <PosBill>{};
    return [
      for (final o in list)
        if (_billOf(o) case final b when b.many) ...[if (seen.add(b)) b] else o
    ];
  }

  Widget _card(Object x, {bool compact = false}) =>
      x is PosBill ? _billCard(x) : _orderCard(x as PosOrder, compact: compact);

  Widget _billCard(PosBill b, {double? scale, bool fill = false}) => PosBillCard(
        bill: b,
        busy: _busy,
        scale: scale,
        fill: fill,
        onCash: () => _collectAll(b, (method: 'cash', given: null)),
        onPay: () => _payBill(b),
        onSplit: () => _collect(b),
        onOnly: (o) => _pay(o, alone: true),
        onAdd: switch (_tables.where((t) => t.id == b.tableId).firstOrNull) { final t? => () => _orderAt(t), _ => null },
      );

  /// 看單右上角的「⋯」：全部完成（測試報告 E-06：原本只能一張一張按）
  Widget _boardMenu() {
    final n = posDoneAllTargets(_board(PosBoardTab.active), DateTime.now()).length;
    return PopupMenuButton<String>(
      key: const Key('pos-board-menu'),
      tooltip: '更多',
      icon: const Icon(Icons.more_vert),
      onSelected: (v) => v == 'rejectAll' ? _reject(_pending) : _doneAll(_board(PosBoardTab.active)),
      itemBuilder: (c) => [_doneAllItem(n), ..._rejectAllItem()],
    );
  }

  /// 等接單的一次都不接（測試報告 E-19：原本一張 4 下，23 張要按 92 下）
  List<PopupMenuItem<String>> _rejectAllItem() => [
        if (_settings.hasSmallTools && _pending.length > 1)
          PopupMenuItem(key: const Key('pos-reject-all-item'), value: 'rejectAll', enabled: !_busy, child: Text('等接單的都不接（${_pending.length} 張）')),
      ];

  /// 不接：按一下選原因就好；選原因的時候別台接了、改了，客人自己取消了的不動，照最新的再看一次
  Future<void> _reject(List<PosOrder> all) async {
    if (storeReadOnly(context)) return showReadOnlyNotice(context);
    final list = [...all.take(200)];
    if (list.isEmpty) return;
    final reason = await askPosReject(context, list);
    if (reason == null || !mounted) return;
    await _act(() async {
      final gone = await _repo.posRejectOrders(_store, list, reason);
      if (!mounted) return;
      final kept = list.length - gone.length, one = list.length == 1;
      if (gone.isEmpty) {
        return _say(one ? '第 ${list.first.number} 號剛剛有人處理或改過，沒有動，請看最新的' : '這幾張剛剛都有人處理或改過，沒有動，請看最新的',
            color: AppColors.warn, icon: Icons.info_outline);
      }
      _say(one ? '第 ${list.first.number} 號不接了' : '${gone.length} 張不接了${kept > 0 ? '，$kept 張剛剛有人處理或改過，沒有動' : ''}');
    });
  }

  PopupMenuItem<String> _doneAllItem(int n) => PopupMenuItem(
      key: const Key('pos-done-all'), value: 'doneAll', enabled: n > 0 && !_busy, child: Text(n > 0 ? '全部完成（$n 張）' : '全部完成'));

  /// 出單上面那排分格鈕（進行中／待收款／今天）
  List<Widget> _boardTabChips() {
    final station = widget.full ? _station : const PosStation();
    return [
      if (!station.isAll)
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: SelectChip(
            key: const Key('pos-station-chip'),
            large: true,
            avatar: const Icon(Icons.filter_alt_outlined),
            label: Text('只看 $_stationText'),
            selected: false,
            onSelected: (_) => _pickStation(),
          ),
        ),
      for (final t in PosBoardTab.values)
        if ((station.isAll || t == PosBoardTab.active || t == PosBoardTab.totals) && (t != PosBoardTab.tables || _tables.isNotEmpty))
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: SelectChip(
            key: Key('pos-tab-${t.name}'),
            large: widget.full,
            label: Text(() {
              if (t == PosBoardTab.totals) {
                final r = posTodoTotals(_board(t), _menu!, station: station, now: DateTime.now());
                final q = r.items.fold<int>(0, (s, x) => s + x.qty);
                return q == 0 ? t.label : '${t.label} $q 份';
              }
              if (t == PosBoardTab.tables) return t.label;
              final c = (t == PosBoardTab.active ? station.filter(_board(t), _menu!) : _board(t)).length;
              return t == PosBoardTab.today || c == 0
                  ? t.label
                  : '${t.label} $c';
            }()),
            selected: _tab == t,
            selectedColor: t == PosBoardTab.unpaid &&
                    _board(t).any((o) => o.servedUnpaid)
                ? AppColors.bad.withValues(alpha: 0.18)
                : null,
            onSelected: (_) => setState(() {
              _tab = t;
              _q = '';
              _showOld = false;
            }),
          ),
        ),
    ];
  }

  // ---------------- 全螢幕的外框 ----------------
  bool get _fullWide => MediaQuery.sizeOf(context).width >= 1000;

  Widget _fullScaffold(PosMenu? menu) => PopScope<Object?>(
        // 裝置的返回鍵跟右上角「離開全螢幕」走同一套（送出中不能走、改到一半先問）
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _exitFull();
        },
        child: Scaffold(
        backgroundColor: AppColors.bg,
        body: SafeArea(
          // 手有碰畫面就重新算「放著沒動」的時間
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _armIdle(),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _fullBar(menu != null),
              Expanded(
                child: menu == null
                    ? (_err != null
                        ? ErrorView(message: friendlyError(_err!), onRetry: _load)
                        : const Center(child: CircularProgressIndicator()))
                    : (_counter ? _counterView(menu) : _boardView()),
              ),
            ]),
          ),
        ),
      ));

  /// 全螢幕最上面一列（老闆 2026-12-22「簡單、快速、方便」：東西越少越好）：左邊「點單／看單」兩顆大鈕，兩個畫面都在同一個位置；
  /// 夠寬時中間是看單的分格鈕，右邊只有時鐘、更多（今日金額、字大字小、自己回看單、暫停掃碼）、離開
  Widget _fullBar(bool ready) {
    final m = widget.membership;
    final width = MediaQuery.sizeOf(context).width;
    final wide = _fullWide;
    final today = ready && posMoneyVisible(context, m) ? ntd(todayPaidTotal(_orders, bizToday())) : null;
    final onBoard = ready && !_counter;
    final rail = onBoard && _tab != PosBoardTab.today && _tab != PosBoardTab.tables && width >= 600;
    final canPause = ready && m.isManager && _settings.acceptOnline;
    final paused = canPause && _settings.pausedAt(DateTime.now());
    return Container(
      key: const Key('pos-full-bar'),
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Row(children: [
        _modeSwitch(wide ? 264 : 208),
        const SizedBox(width: 12),
        // 分格鈕佔中間剩下的寬度：右邊東西多（暫停中、看得到今日金額）擠不下就在裡面左右滑，不會擠爆
        if (wide && onBoard)
          Expanded(
            child: SizedBox(
              height: 56,
              child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  children: _boardTabChips()),
            ),
          )
        else
          const Spacer(),
        if (wide && paused)
          TextButton(
            key: const Key('pos-resume-quick'),
            onPressed: _busy ? null : () => _pause(0),
            child: Text('掃碼暫停到 ${timeText(_settings.pausedUntil!)}・恢復', style: TextStyle(color: AppColors.warn)),
          ),
        if (wide)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(timeText(DateTime.now()),
                key: const Key('pos-clock'),
                style: TextStyle(fontSize: AppType.heading, fontWeight: AppFont.label, color: AppColors.muted)),
          ),
        if (ready)
          PopupMenuButton<String>(
            key: const Key('pos-full-menu'),
            tooltip: '更多',
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              switch (v) {
                case 'day':
                  _openDay(m);
                case 'count':
                  showPosCashCount(context, m, cashFloat: _settings.cashFloat ?? 0);
                case 'big':
                  _stepCols(-1);
                case 'small':
                  _stepCols(1);
                case 'station':
                  _pickStation();
                case 'doneAll':
                  _doneAll(_board(PosBoardTab.active));
                case 'rejectAll':
                  _reject(_pending);
                case 'back':
                  _setAutoBack(!_autoBack);
                case 'resume':
                  _pause(0);
                case 'p15':
                  _pause(15);
                case 'p30':
                  _pause(30);
                case 'p60':
                  _pause(60);
              }
            },
            itemBuilder: (c) => [
              if (today != null)
                PopupMenuItem(key: const Key('pos-day'), value: 'day', child: Text('今日 $today'))
              else if (_settings.cashFloat != null)
                const PopupMenuItem(value: 'count', child: Text('交班點錢')),
              if (onBoard && _station.isAll && _tab == PosBoardTab.active)
                _doneAllItem(posDoneAllTargets(_board(PosBoardTab.active), DateTime.now()).length),
              if (onBoard) ..._rejectAllItem(),
              if (rail) ...[
                PopupMenuItem(
                    key: const Key('pos-font-up'),
                    value: 'big',
                    enabled: _railCols(width) > 1,
                    child: const Text('字大一點（一排少看一張）')),
                PopupMenuItem(
                    key: const Key('pos-font-down'),
                    value: 'small',
                    enabled: _railCols(width) < posRailMost(width),
                    child: const Text('字小一點（一排多看一張）')),
              ],
              PopupMenuItem(
                  key: const Key('pos-station'),
                  value: 'station',
                  child: Text(_station.isAll ? '這台只看…（選分類）' : '這台只看：$_stationText')),
              CheckedPopupMenuItem(value: 'back', checked: _autoBack, child: const Text('點完單自己回看單')),
              if (canPause && paused)
                PopupMenuItem(value: 'resume', child: Text('恢復掃碼點餐（暫停到 ${timeText(_settings.pausedUntil!)}）')),
              if (canPause && !paused)
                for (final v in const [15, 30, 60]) PopupMenuItem(value: 'p$v', child: Text('暫停掃碼點餐 $v 分鐘')),
            ],
          ),
        IconButton(
          key: const Key('pos-full-exit'),
          tooltip: '離開全螢幕',
          icon: const Icon(Icons.close_fullscreen),
          onPressed: _exitFull,
        ),
      ]),
    );
  }

  Widget _modeSwitch(double width) {
    final active = _menu == null ? 0 : _station.filter(_board(PosBoardTab.active), _menu!).length;
    final waiting = _pending.isNotEmpty;
    Widget seg(bool counter, String label, Key key, {String? count}) {
      final on = _counter == counter;
      // 人在點單那邊、有掃碼新單等接：看單的數字換成提醒色
      final alert = !on && !counter && waiting;
      return Expanded(
        child: Material(
          color: on ? AppColors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: on ? null : () => _setView(counter),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(label,
                  style: TextStyle(
                      fontSize: AppType.heading,
                      fontWeight: AppFont.heading,
                      color: on ? AppColors.onPrimary : AppColors.text)),
              if (count != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                  decoration: BoxDecoration(
                      color: alert
                          ? AppColors.warn
                          : (on ? AppColors.onPrimary.withValues(alpha: 0.16) : AppColors.cardHigh),
                      borderRadius: BorderRadius.circular(10)),
                  child: Text(count,
                      style: TextStyle(
                          fontSize: AppType.body,
                          fontWeight: AppFont.heading,
                          color: alert ? AppColors.bg : (on ? AppColors.onPrimary : AppColors.text))),
                ),
              ],
            ]),
          ),
        ),
      );
    }

    return Container(
      key: const Key('pos-mode'),
      width: width,
      height: 48,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.md + 3),
          border: Border.all(color: AppColors.line)),
      child: Row(children: [
        seg(true, '點單', const Key('pos-mode-counter')),
        const SizedBox(width: 3),
        seg(false, '看單', const Key('pos-mode-board'), count: active > 0 ? '$active' : null),
      ]),
    );
  }

  /// 大字單子的順序：等接單的掃碼單排最前面（要先按接單，不能排在右邊看不到的地方），其他照原本的先後
  List<PosOrder> _railOrders(List<PosOrder> list) => [
        for (final o in list)
          if (o.status == 'pending') o,
        for (final o in list)
          if (o.status != 'pending') o,
      ];

  /// 看單：回到進行中的最前面（等接單的掃碼單都排在那裡）
  void _jumpToPending() {
    setState(() => _tab = PosBoardTab.active);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_railCtl.hasClients) return;
      _railCtl.animateTo(0, duration: AppMotion.fast, curve: AppMotion.curve);
    });
  }

  // ---------------- 全螢幕的看單：大字單子 ----------------
  /// 像出單機出來的單子排成一排，先來的在左邊、上面；短的上下疊在同一欄，字跟著欄寬放大。
  /// 手機寬度改成一張一張往下排。進行中、待收款都用這個（今天是查舊單的清單，照舊用卡片）。
  Widget _ticketRail(List<Object> list) {
    if (list.isEmpty) return _railEmpty();
    return LayoutBuilder(builder: (c, box) {
      // 剛自己切回來：不到一秒內不收點按
      final quiet = DateTime.now().isBefore(_quietUntil);
      // 手機直放（窄），或手機橫放這種矮螢幕（整欄高的單子放不下）：一張一張往下排
      if (box.maxWidth < 600 || box.maxHeight < 440) {
        final side = box.maxWidth > 580 ? (box.maxWidth - 560) / 2 : 10.0;
        return AbsorbPointer(
          absorbing: quiet,
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView.separated(
              key: const Key('pos-rail'),
              controller: _railCtl,
              padding: EdgeInsets.fromLTRB(side, 10, side, 24),
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) => _slip(list[i], 1, fill: false),
            ),
          ),
        );
      }
      const gap = 12.0, pad = 12.0;
      final cols = _railCols(box.maxWidth);
      final room = box.maxHeight - pad * 2;
      double widthOf(double peek) => (box.maxWidth - pad * 2 - gap * (cols - 1) - peek) / cols;
      // 短的單上下疊在同一欄（測試報告 E-30），單子有多高照字數估；只差一點放不下就把字縮一點
      (double, List<List<Object>>) fitAt(double w) => posFit(list,
          cols: cols,
          height: room,
          scale: posTicketScale(w),
          heightOf: (o, s) => _tall(o, s, w),
          gap: gap);
      // 右邊還有單：露出下一欄的邊，一看就知道可以往左滑
      var w = widthOf(0);
      var (scale, rail) = fitAt(w);
      if (rail.length > cols) {
        w = widthOf(40);
        (scale, rail) = fitAt(w);
      }
      return AbsorbPointer(
        absorbing: quiet,
        child: ListView.separated(
          key: const Key('pos-rail'),
          controller: _railCtl,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(pad),
          itemCount: rail.length,
          separatorBuilder: (_, __) => const SizedBox(width: gap),
          itemBuilder: (_, i) => SizedBox(
            width: w,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (j, o) in rail[i].indexed) ...[
                if (j > 0) const SizedBox(height: gap),
                // 高度照估的比例分；估少了單子裡面自己捲，不會擠爆
                Flexible(
                  flex: math.max(1, _tall(o, scale, w).round()),
                  child: _slip(o, scale, fill: true),
                ),
              ],
            ]),
          ),
        ),
      );
    });
  }

  double _tall(Object x, double s, double w) => x is PosBill ? posBillHeight(x, s, w) : _ticketTall(x as PosOrder, s, w);

  Widget _slip(Object x, double s, {required bool fill}) =>
      x is PosBill ? _billCard(x, scale: s, fill: fill) : _ticket(x as PosOrder, s, fill: fill);

  double _ticketTall(PosOrder o, double s, double w) {
    final mine = _station.piecesOf(o, _menu!);
    return posTicketHeight(o, s, w,
        rows: [for (final p in mine) (p.name, [p.text, if (p.combo != null) p.combo!].join('、'))],
        more: _others(o, mine.length) > 0,
        money: _station.isAll || o.status == 'pending');
  }

  /// 這張單還有幾樣是別台做的（套餐的主餐、飲料各算一樣）
  int _others(PosOrder o, int mine) => _station.isAll ? 0 : o.lines.fold<int>(0, (n, l) => n + l.parts.length) - mine;

  Widget _railEmpty() => Center(
        key: const Key('pos-rail-empty'),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.receipt_long_outlined, size: 48, color: AppColors.muted),
            const SizedBox(height: 12),
            Text(_tab == PosBoardTab.unpaid ? '都收好錢了' : '現在沒有單',
                style: const TextStyle(fontSize: AppType.display, fontWeight: AppFont.heading)),
            const SizedBox(height: 6),
            if (_tab == PosBoardTab.active)
              Text(_settings.acceptOnline ? '客人掃碼點的、這台點的單，都會出現在這裡' : '這台點的單會出現在這裡',
                  textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('pos-empty-order'),
              onPressed: () => _setView(true),
              child: const Text('點單'),
            ),
          ]),
        ),
      );

  /// 一張大字的單子：取餐號最大，誰的單、多久前；一樣一行（份數、品名，加料和備註用提醒色）；
  /// 最下面金額、收了沒，和一排大按鈕。[s]＝字級倍數（單子越寬越大）；[fill]＝高度有上限（品項太多在裡面捲）
  Widget _ticket(PosOrder o, double s, {required bool fill}) {
    final now = DateTime.now();
    final mins = o.minutesSince(now);
    final waiting = o.status == 'pending';
    final parent = o.parentId == null ? null : _orders.where((p) => p.id == o.parentId).firstOrNull;
    final meta = [
      o.sourceText,
      if (mins < 1) '剛進來' else posAgoText(o, now),
      if (o.parentId != null) parent == null ? '追加單' : '追加自第 ${parent.number} 號',
      if (o.editedAt != null) '改過',
    ].join('・');
    // 等太久的單：時間那一行換顏色（預訂的單照取餐時間，不算等）
    final metaColor = o.pickupAt != null || o.makeStatus == 'served' || mins < 10 || posIsOld(o, now)
        ? AppColors.muted
        : (mins < 20 ? AppColors.warn : AppColors.bad);
    // 已經完成還沒收錢的：標紅（跟卡片一樣）
    final alert = o.servedUnpaid;
    final payColor = o.payStatus == 'paid' ? AppColors.good : (alert ? AppColors.bad : AppColors.warn);
    // 這台只看幾類的：只放自己要做的（套餐裡的飲料也是），下面寫別站還有幾樣
    final mine = _station.piecesOf(o, _menu!);
    final others = _others(o, mine.length);
    final allDone = o.lines.isNotEmpty && o.lines.every((l) => l.done || l.leftQty == 0);
    final canTick = !waiting && o.isOpen && o.makeStatus != 'served';
    final lines = <Widget>[
      for (final p in mine) _ticketLine(o, p, s, canTick),
      if (others > 0)
        Padding(
          padding: EdgeInsets.only(bottom: 10 * s),
          child: Text('另外 $others 樣別台做', style: TextStyle(fontSize: 16 * s, color: AppColors.muted)),
        ),
      if ((o.note ?? '').isNotEmpty)
        Padding(
          padding: EdgeInsets.only(bottom: 10 * s),
          child: Text('備註：${o.note}',
              style: TextStyle(fontSize: 22 * s, height: 1.35, color: AppColors.warn, fontWeight: AppFont.heading)),
        ),
    ];
    final rule = Divider(height: 20 * s, thickness: 1, color: AppColors.line);
    return Container(
      key: Key('pos-order-${o.number}'),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
            color: waiting ? AppColors.warn : (alert ? AppColors.bad : AppColors.line), width: waiting || alert ? 2 : 1),
      ),
      padding: EdgeInsets.fromLTRB(16 * s, 14 * s, 16 * s, 16 * s),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(
                  TextSpan(children: [
                    if (o.pre) TextSpan(text: '預', style: TextStyle(fontSize: 28 * s, color: AppColors.warn)),
                    TextSpan(text: '${o.number}'),
                  ]),
                  key: Key('pos-ticket-no-${o.number}'),
                  style: TextStyle(fontSize: 60 * s, height: 1, fontWeight: AppFont.heading)),
              SizedBox(width: 12 * s),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(o.whoText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 20 * s, height: 1.25, fontWeight: AppFont.heading)),
                  SizedBox(height: 2 * s),
                  Text(meta, style: TextStyle(fontSize: math.max(14, 15 * s), color: metaColor)),
                ]),
              ),
              _orderMenu(o, iconSize: math.max(24, 24 * s)),
            ]),
            if (o.pickupAt != null)
              Padding(
                padding: EdgeInsets.only(top: 6 * s),
                child: Text('預訂・${posPickupText(o.pickupAt!)}',
                    key: Key('pos-pickup-${o.number}'),
                    style: TextStyle(fontSize: 22 * s, color: AppColors.warn, fontWeight: AppFont.heading)),
              ),
            rule,
            if (fill) Flexible(child: _TicketLines(scale: s, children: lines)) else ...lines,
            rule,
            // 這台只負責做的（煎台、飲料那台）：不放金額、收款，只有「這站好了」
            if (_station.isAll || waiting) ...[
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Text(ntd(o.kept), style: TextStyle(fontSize: 28 * s, height: 1.1, fontWeight: AppFont.heading)),
                if (o.partRefunded)
                  Padding(
                    padding: EdgeInsets.only(left: 8 * s),
                    child: Text('退了 ${ntd(o.refunded)}', style: TextStyle(fontSize: math.max(14, 16 * s), color: AppColors.muted)),
                  )
                else if (o.discount > 0)
                  Padding(
                    padding: EdgeInsets.only(left: 8 * s),
                    child: Text(o.discountRule?.label ?? '有折扣', style: TextStyle(fontSize: math.max(14, 16 * s), color: AppColors.muted)),
                  ),
                SizedBox(width: 10 * s),
                // 分開付的寫得比較長：放不下就折行，不擠掉金額
                Expanded(
                  child: Text(waiting ? '等你接單' : _payWords(o),
                      textAlign: TextAlign.right,
                      style: TextStyle(fontSize: math.max(15, 17 * s), color: payColor, fontWeight: AppFont.heading)),
                ),
              ]),
              SizedBox(height: 12 * s),
            ],
            Row(children: _ticketButtons(o, s, allDone: allDone)),
          ]),
    );
  }

  /// 單子上的一樣：點一下＝做好了（打勾、變淡），再點一下改回來
  Widget _ticketLine(PosOrder o, PosPiece p, double s, bool canTick) {
    final l = p.line;
    if (l.leftQty == 0) return _refundedLine(l, 24 * s, EdgeInsets.only(left: 46 * s, bottom: 8 * s));
    final off = p.done, n = l.leftQty; // 退掉的不用做（ops 0368）
    final half = p.part == null ? _halfDone(l) : null;
    return Padding(
      padding: EdgeInsets.only(bottom: 4 * s),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('pos-tick-${o.number}-${l.id}${p.combo == null ? '' : '-${p.part}'}'),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          onTap: canTick ? () => _tick(o, [p], !off) : null,
          child: Semantics(
            button: canTick,
            checked: canTick ? off : null,
            label: '$n 份 ${p.name}${p.options.isEmpty ? '' : ' ${p.options.join('、')}'}${off ? '，做好了' : ''}',
            excludeSemantics: true,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 3 * s),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 46 * s,
                  child: off
                      ? Padding(
                          padding: EdgeInsets.only(top: 4 * s),
                          child: Align(
                              alignment: Alignment.centerLeft,
                              child: Icon(Icons.check_circle, size: 28 * s, color: AppColors.good)))
                      : Text('$n',
                          style: TextStyle(
                              fontSize: 30 * s,
                              height: 1.2,
                              fontWeight: AppFont.heading,
                              color: n > 1 ? AppColors.primary : AppColors.text)),
                ),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(off && n > 1 ? '${p.name} ×$n' : p.name,
                        style: TextStyle(
                            fontSize: 28 * s,
                            height: 1.3,
                            fontWeight: AppFont.heading,
                            color: off ? AppColors.muted : AppColors.text)),
                    if (p.text.isNotEmpty)
                      Text(p.text,
                          style: TextStyle(
                              fontSize: 22 * s,
                              height: 1.35,
                              color: off ? AppColors.muted : AppColors.warn,
                              fontWeight: AppFont.heading)),
                    // 套餐裡的飲料：寫是哪個套餐的；全部都看的那台寫哪一份已經好了
                    if (p.combo case final c?)
                      Text(c, style: TextStyle(fontSize: math.max(14, 17 * s), color: AppColors.muted)),
                    if (half != null)
                      Text(half,
                          key: Key('pos-half-${o.number}-${l.id}'),
                          style: TextStyle(fontSize: math.max(14, 17 * s), color: AppColors.good, fontWeight: AppFont.heading)),
                    if (l.refundQty > 0)
                      Text('退了 ${l.refundQty} 份', style: TextStyle(fontSize: math.max(14, 17 * s), color: AppColors.muted)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// 套餐只做好其中一份：「紅茶好了」「主餐好了」；沒有就是 null
  static String? _halfDone(PosOrderLine l) => l.done || l.partDone.isEmpty
      ? null
      : '${[
          if (l.partDone.contains('main')) '主餐',
          for (final o in l.options) if (l.partDone.contains(o['id'])) '${o['name']}',
        ].join('、')}好了';

  /// 整樣退掉的：畫掉，不用做、也不能打勾
  Widget _refundedLine(PosOrderLine l, double size, EdgeInsets padding) => Padding(
        key: Key('pos-refunded-${l.id}'),
        padding: padding,
        child: Text.rich(TextSpan(style: TextStyle(fontSize: size, color: AppColors.muted), children: [
          TextSpan(text: '${l.qty} × ${l.name}', style: const TextStyle(decoration: TextDecoration.lineThrough)),
          const TextSpan(text: '　退了'),
        ])),
      );

  /// 大字單子最下面那排按鈕：跟卡片同一套（掃碼的先「接單」；「完成」；還沒收錢的多一顆「收現」），只是放大、排滿一排
  /// [allDone]＝每一樣都打勾了：「完成」換成實心的，提醒可以叫號了
  List<Widget> _ticketButtons(PosOrder o, double s, {bool allDone = false}) {
    final h = (52 * s).clamp(52.0, 76.0).toDouble();
    // 按鈕的字型樣式會整個換掉主題的：要帶字型，不然網路字型還沒到時整顆「完成」是空白
    final style = AppFont.base.copyWith(fontSize: (18 * s).clamp(17.0, 26.0).toDouble(), fontWeight: AppFont.heading);
    Widget b(String key, String text, VoidCallback f, {bool filled = true, int flex = 1}) => Expanded(
          flex: flex,
          child: ReadOnlyGate(
            label: text,
            child: SizedBox(
              height: h,
              child: filled
                  ? FilledButton(
                      key: Key('pos-$key-${o.number}'),
                      onPressed: _busy ? null : f,
                      style: FilledButton.styleFrom(textStyle: style, padding: const EdgeInsets.symmetric(horizontal: 8)),
                      child: FittedBox(fit: BoxFit.scaleDown, child: Text(text)))
                  : OutlinedButton(
                      key: Key('pos-$key-${o.number}'),
                      onPressed: _busy ? null : f,
                      style: OutlinedButton.styleFrom(textStyle: style, padding: const EdgeInsets.symmetric(horizontal: 8)),
                      child: FittedBox(fit: BoxFit.scaleDown, child: Text(text))),
            ),
          ),
        );
    if (o.status == 'pending') {
      return [
        if (_settings.hasSmallTools) ...[
          b('reject', '不接', () => _reject([o]), filled: false),
          SizedBox(width: 10 * s),
        ],
        b('accept', '接單', () => _act(() => _repo.posAcceptOrder(o.id), done: '第 ${o.number} 號接單了'), flex: 2),
      ];
    }
    // 煎台、飲料各看各的：自己這幾樣一次打勾，單子就從這台收走；整張完成、收錢由前台按
    if (!_station.isAll) {
      return [
        b('station', '這站好了', () {
          final mine = [for (final p in _station.piecesOf(o, _menu!)) if (p.qty > 0 && !p.done) p];
          _tick(o, mine, true);
          _say('第 ${o.number} 號這站好了', undo: () {
            final now = _orders.where((x) => x.id == o.id).firstOrNull;
            if (now != null) _tick(now, _nowPieces(now, {for (final p in mine) p.key}), false);
          });
        }),
      ];
    }
    final served = o.makeStatus == 'served';
    return [
      if (o.isUnpaid)
        if (_billOf(o) case final bill when bill.many)
          b('together', '一起收 ${ntd(bill.due)}', () => _payBill(bill)) // 同一桌還有別張沒收（ops 0375）
        else ...[
          if (o.taken > 0) ...[b('split', '繼續收', () => _collect(_billOf(o)), filled: false), SizedBox(width: 10 * s)],
          b('cash', '收現 ${ntd(o.due)}', () => _payCash(o)),
        ],
      if (o.isUnpaid && !served) SizedBox(width: 10 * s),
      // 已經完成、只差收錢的（待收款那邊）：只剩收現一顆
      if (!served)
        b(
            'done',
            '完成',
            // 按錯了 5 秒內可以復原
            () => _finish(o),
            filled: o.isPaid || allDone),
    ];
  }

  String _emptyText() => switch (_tab) {
        PosBoardTab.active || PosBoardTab.tables || PosBoardTab.totals => '沒有在做的單',
        PosBoardTab.unpaid => '都收好錢了',
        PosBoardTab.today => '今天還沒有點單',
      };

  /// 付款那一格；分開付的一種一段，折行時不會把「行動支付 55」切開
  static String _payWords(PosOrder o) => o.isPaid && o.pays.isNotEmpty
      ? '已收 ${[for (final p in posPartsByMethod(o.pays)) noBreak('${posPayText(p.method)} ${p.amount}')].join('＋')}'
      : o.payText;

  /// [compact]＝卡片窄：有「完成」按鈕的不再寫「製作中」，按鈕才放得下；
  /// [hidePay]＝收錢的按鈕在別的地方（桌況點開那一頁，下面有整桌一起收的）
  Widget _orderCard(PosOrder o, {bool inSheet = false, bool compact = false, bool hidePay = false}) {
    final now = DateTime.now();
    final alert = o.servedUnpaid;
    final payColor = o.payStatus == 'paid'
        ? AppColors.good
        : (o.payStatus == 'refunded' || o.status == 'cancelled'
            ? AppColors.muted
            : (alert ? AppColors.bad : AppColors.warn));
    return Container(
      key: Key('pos-order-${o.number}'),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
            color: alert ? AppColors.bad : AppColors.line,
            width: alert ? 2 : 1),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text.rich(
              TextSpan(children: [
                if (o.pre) TextSpan(text: '預', style: TextStyle(fontSize: AppType.title, color: AppColors.warn)),
                TextSpan(text: '${o.number}'),
              ]),
              style: const TextStyle(
                  fontSize: 32, fontWeight: AppFont.heading, height: 1)),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(o.whoText,
                  style: const TextStyle(fontWeight: AppFont.heading)),
              Text(
                  [
                    o.sourceText,
                    if (o.isOpen) posAgoText(o, now) else timeText(o.createdAt),
                    if (o.parentId != null)
                      switch (_orders.where((p) => p.id == o.parentId).firstOrNull) {
                        final p? => p.status == 'cancelled' && o.status != 'cancelled'
                            ? '追加自第 ${p.number} 號（原單已取消）'
                            : '追加自第 ${p.number} 號',
                        _ => '追加單',
                      },
                    if (o.editedAt != null) '改過',
                  ].join('・'),
                  style: TextStyle(
                      color:
                          o.editedAt != null ? AppColors.warn : AppColors.muted,
                      fontSize: AppType.small)),
            ]),
          ),
          // 分開付的寫得比較長：最多佔一半，放不下就折行
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: compact || o.pays.isNotEmpty ? 150 : 200),
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(ntd(o.partRefunded ? o.kept : o.total),
                  style: const TextStyle(
                      fontSize: AppType.title, fontWeight: AppFont.heading)),
              Text(_payWords(o),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                      color: payColor,
                      fontSize: AppType.small,
                      fontWeight: AppFont.label)),
              if (o.partRefunded)
                Text('原本 ${ntd(o.total)}，退了 ${ntd(o.refunded)}',
                    key: Key('pos-part-refund-${o.number}'),
                    textAlign: TextAlign.right,
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            ]),
          ),
          // 「⋯」放右上角，跟全螢幕的單子一樣（原本排在按鈕後面，電腦三欄時被擠出卡片外、點不到；全店實測 2026-12-30 C04）
          if (o.status != 'cancelled') _orderMenu(o, inSheet: inSheet),
        ]),
        const SizedBox(height: 8),
        if (o.pickupAt != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text('預訂・${posPickupText(o.pickupAt!)}',
                key: Key('pos-pickup-${o.number}'),
                style: TextStyle(
                    color: AppColors.warn,
                    fontSize: AppType.title,
                    fontWeight: AppFont.heading)),
          ),
        for (final l in o.lines)
          if (l.leftQty == 0 && o.payStatus != 'refunded')
            _refundedLine(l, AppType.body, const EdgeInsets.symmetric(vertical: 4))
          else InkWell(
            key: Key('pos-tick-${o.number}-${l.id}'),
            borderRadius: BorderRadius.circular(AppRadius.xs),
            // 點一下＝這一樣做好了（跟全螢幕的單子一樣）
            onTap: !inSheet && o.status == 'open' && o.makeStatus != 'served'
                ? () => _tick(o, [PosPiece(line: l, name: l.name)], !l.done)
                : null,
            child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text.rich(TextSpan(children: [
              if (l.done)
                WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Icon(Icons.check_circle, size: 16, color: AppColors.good, semanticLabel: '做好了'))),
              TextSpan(
                  text: '${l.leftQty == 0 ? l.qty : l.leftQty} × ${l.name}',
                  style: TextStyle(fontWeight: AppFont.label, color: l.done ? AppColors.muted : null)),
              if (l.options.isNotEmpty || (l.note ?? '').isNotEmpty)
                TextSpan(
                    text: '　${[
                      if (l.options.isNotEmpty) l.optionText,
                      if ((l.note ?? '').isNotEmpty) l.note!
                    ].join('・')}',
                    style: TextStyle(
                        color: l.done ? AppColors.muted : AppColors.warn, fontWeight: AppFont.heading)),
              if (_halfDone(l) case final h?) TextSpan(text: '　$h', style: TextStyle(color: AppColors.good, fontWeight: AppFont.label)),
              if (l.refundQty > 0 && l.leftQty > 0) TextSpan(text: '　退了 ${l.refundQty} 份', style: TextStyle(color: AppColors.muted)),
            ])),
          )),
        if ((o.note ?? '').isNotEmpty)
          Text('備註：${o.note}', style: TextStyle(color: AppColors.warn)),
        if (o.discount > 0)
          Text(o.discountText, key: Key('pos-discount-${o.number}'), style: TextStyle(color: AppColors.muted)),
        if (o.status == 'cancelled' && (o.cancelReason ?? '').isNotEmpty)
          Text('${o.payStatus == 'refunded' ? '退款' : '取消'}原因：${o.cancelReason}',
              style: TextStyle(color: AppColors.muted)),
        const SizedBox(height: 8),
        // 放不下就換到下一行，不會擠出卡片
        SizedBox(
          width: double.infinity,
          child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 6, children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              // 等接單的：左邊直接一顆「不接」（測試報告 E-19）；窄的卡片不再寫「等你接單」，按鈕才放得下
              if (o.status == 'pending' && _settings.hasSmallTools)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ReadOnlyGate(
                    label: '不接',
                    child: TextButton(
                        key: Key('pos-reject-${o.number}'),
                        onPressed: _busy
                            ? null
                            : () {
                                if (inSheet) Navigator.pop(context);
                                _reject([o]);
                              },
                        child: const Text('不接')),
                  ),
                ),
              if (o.status == 'pending' ? !compact : !compact || o.status != 'open' || o.makeStatus == 'served')
                Text(o.stateText, style: TextStyle(color: o.status == 'pending' ? AppColors.warn : AppColors.muted)),
            ]),
            Wrap(alignment: WrapAlignment.end, runSpacing: 6, children: _orderButtons(o, inSheet: inSheet, hidePay: hidePay)),
          ]),
        ),
      ]),
    );
  }

  /// 一張單的「⋯」：收款、改單、追加、其實還沒完成、取消／退款（卡片和全螢幕的大字單子共用）
  Widget _orderMenu(PosOrder o, {bool inSheet = false, double? iconSize}) => PopupMenuButton<String>(
        key: Key('pos-more-${o.number}'),
        tooltip: '更多',
        iconSize: iconSize,
        onSelected: (v) {
          if (inSheet) Navigator.pop(context);
          switch (v) {
            case 'edit':
              _edit(o);
            case 'add':
              _addOn(o);
            case 'cancel':
              _cancel(o);
            case 'pay':
              _pay(o);
            case 'payOne':
              _pay(o, alone: true);
            case 'fixPay':
              _fixPay(o);
            case 'info':
              _changeInfo(o);
            case 'preset':
              _savePreset([for (final l in o.lines) if (!l.custom) draftFromLine(l)].whereType<PosDraftLine>().toList(), o.guestName ?? '');
            case 'labels':
              printCupLabels(context, o, widget.membership.storeName);
            case 'undo':
              _act(() => _repo.posMakeOrder(o.id, 'doing'),
                  done: '第 ${o.number} 號改回進行中');
          }
        },
        itemBuilder: (c) => [
          if (o.isUnpaid)
            if (_billOf(o) case final bill when bill.many) ...[
              PopupMenuItem(value: 'pay', child: Text('${bill.title} 一起收 ${ntd(bill.due)}')),
              PopupMenuItem(value: 'payOne', child: Text('只收這張 ${ntd(o.due)}')),
            ] else
              PopupMenuItem(value: 'pay', child: Text(posPayMenuText(_settings.payMethods))),
          if (_fixChoices(o).isNotEmpty) PopupMenuItem(value: 'fixPay', child: Text('改付款方式（現在是${posPayText(o.payMethod)}）')),
          if (o.editable)
            const PopupMenuItem(value: 'edit', child: Text('改單')),
          // 換時間來拿、改內用、換桌：不用取消重打（ops 0368，測試報告 E-13）
          if (_settings.hasMoneyTools && o.isOpen && o.makeStatus != 'served')
            PopupMenuItem(value: 'info', child: Text(_tables.isEmpty ? '改時間、稱呼' : '改時間、稱呼、桌號')),
          const PopupMenuItem(value: 'add', child: Text('追加（另開一張）')),
          // 飲料店：一杯一張貼在杯子上（用這台自己的列印）
          if (StoreFeatures.ofStore(_store).storeKind == 'drink')
            if (posCupLabels(o).length case final n when n > 0)
              PopupMenuItem(value: 'labels', child: Text('印杯貼（$n 張）')),
          if (o.lines.any((l) => l.itemId != null) && o.lines.length <= 20)
            const PopupMenuItem(value: 'preset', child: Text('存成老樣子')),
          // 收好錢、完成了（已結案）也能改回來（GPT 第四輪 P1-3）
          if (o.makeStatus == 'served')
            const PopupMenuItem(value: 'undo', child: Text('其實還沒完成')),
          PopupMenuItem(
              value: 'cancel',
              child: Text(o.isPaid ? '退款（老闆、店長）' : '取消這張單')),
        ],
      );

  List<Widget> _orderButtons(PosOrder o, {bool inSheet = false, bool hidePay = false}) {
    Widget b(String key, String text, VoidCallback f, {bool filled = true}) =>
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: ReadOnlyGate(
            label: text,
            child: filled
                ? FilledButton(
                    key: Key('pos-$key-${o.number}'),
                    onPressed: _busy ? null : f,
                    child: Text(text))
                : OutlinedButton(
                    key: Key('pos-$key-${o.number}'),
                    onPressed: _busy ? null : f,
                    child: Text(text)),
          ),
        );
    void run(VoidCallback f) {
      if (inSheet) Navigator.pop(context);
      f();
    }

    if (!o.isOpen) return const [];
    return [
      if (o.status == 'pending')
        b(
            'accept',
            '接單',
            () => run(() => _act(() => _repo.posAcceptOrder(o.id),
                done: '第 ${o.number} 號接單了')))
      else if (o.makeStatus != 'served')
        b(
            'done',
            '完成',
            // 按錯了 5 秒內可以復原（GPT 第四輪 P1-3）
            () => run(() => _finish(o)),
            filled: o.isPaid),
      // 直接收現：一下就收好；找零、其他付款方式在「⋯」（GPT 第二輪 前 5 項第 4 名）
      if (o.isUnpaid && !hidePay)
        if (_billOf(o) case final bill when bill.many)
          b('together', '一起收 ${ntd(bill.due)}', () => run(() => _payBill(bill))) // 同一桌還有別張沒收（ops 0375）
        else ...[
          if (o.taken > 0) b('split', '繼續收', () => run(() => _collect(_billOf(o))), filled: false),
          b('cash', '收現 ${ntd(o.due)}', () => run(() => _payCash(o))),
        ],
    ];
  }
}

/// 全螢幕那一頁的殼：身分跟著原本的點單頁走（老闆在別台改權限，今日金額跟著藏）；
/// 原本的點單頁不見了（權限被關掉、登出）就自己關掉（Codex P1）
class _PosFullHost extends StatefulWidget {
  const _PosFullHost({required this.member, required this.storeId});
  final ValueNotifier<Membership?> member;
  final String storeId;

  @override
  State<_PosFullHost> createState() => _PosFullHostState();
}

class _PosFullHostState extends State<_PosFullHost> {
  late Membership _m = widget.member.value!;

  @override
  void initState() {
    super.initState();
    widget.member.addListener(_changed);
  }

  @override
  void dispose() {
    widget.member.removeListener(_changed);
    super.dispose();
  }

  Route<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  void _changed() {
    if (!mounted) return;
    final m = widget.member.value;
    if (m == null) {
      // 這一頁上面蓋著的視窗（收款、改單的選單）先收掉，再關這一頁
      final nav = Navigator.of(context), me = _route;
      nav.popUntil((r) => r == me || r.isFirst);
      if (me != null && me.isCurrent && !me.isFirst) nav.pop();
      return;
    }
    setState(() => _m = m);
  }

  @override
  Widget build(BuildContext context) =>
      PosScreen(key: ValueKey('pos-full-${widget.storeId}'), membership: _m, full: true);
}

/// 大字單子中間的品項：整欄高，放不下就在裡面捲；下面還有的時候最底下淡出、寫「往下還有」，不會漏看
class _TicketLines extends StatefulWidget {
  const _TicketLines({required this.scale, required this.children});
  final double scale;
  final List<Widget> children;

  @override
  State<_TicketLines> createState() => _TicketLinesState();
}

class _TicketLinesState extends State<_TicketLines> {
  final _ctl = ScrollController();
  bool _more = false;

  @override
  void initState() {
    super.initState();
    _ctl.addListener(_check);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void didUpdateWidget(_TicketLines old) {
    super.didUpdateWidget(old);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _check() {
    if (!mounted || !_ctl.hasClients) return;
    final more = _ctl.position.extentAfter > 6;
    if (more != _more) setState(() => _more = more);
  }

  @override
  Widget build(BuildContext context) => Stack(children: [
        ListView(controller: _ctl, padding: EdgeInsets.zero, shrinkWrap: true, children: widget.children),
        if (_more)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Container(
                key: const Key('pos-ticket-more'),
                height: 44 * widget.scale,
                alignment: Alignment.bottomCenter,
                decoration: BoxDecoration(
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [AppColors.card.withValues(alpha: 0), AppColors.card])),
                child: Text('往下還有',
                    style: TextStyle(
                        fontSize: math.max(14, 15 * widget.scale),
                        color: AppColors.primary,
                        fontWeight: AppFont.heading)),
              ),
            ),
          ),
      ]);
}

// ---------------- 收款（出單那邊收還沒收的單）：一鍵現金收訖、面額算找零、其他收款方式 ----------------
/// 收款視窗回來的：怎麼收、分開付的每一筆；[each]＝要一個一個收（ops 0375）
typedef PosPayDone = ({PosPayPick pick, List<PosPart> parts, bool each});

/// [onDiscount]＝可以打折的人才有：存好折扣、回換了應收的那張單
Future<PosPayDone?> showPosPaySheet(
    BuildContext context, PosBill bill, PosSettings s, {Future<PosBill> Function(PosDiscount? d)? onDiscount}) {
  PosPayPick pick = (method: 'cash', given: null);
  var b = bill;
  var busy = false;
  var openDiscount = bill.orders.first.discount > 0;
  return showModalBottomSheet<PosPayDone>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      final o = b.orders.first, due = b.due;
      final label = posPayGoText(pick, due);
      void go() {
        if (!busy) Navigator.pop<PosPayDone>(c, (pick: pick, parts: const [], each: false));
      }

      // 分開付：一個一個收，收一個記一個。資料庫還沒有 0375 的照舊：分好金額按「收好了」就是收了
      Future<void> split() async {
        if (busy) return;
        if (b.canCollect) return Navigator.pop<PosPayDone>(c, (pick: pick, parts: const [], each: true));
        final r = await showPosSplitSheet(c, title: '${b.title}分開付', total: due, methods: s.payMethods);
        if (r == null || !c.mounted) return;
        final t = posPartsTidy(r.parts);
        Navigator.pop<PosPayDone>(c, (pick: (method: t.method, given: r.given), parts: t.parts, each: false));
      }

      Future<void> discount(PosDiscount? d) async {
        if (busy) return;
        set(() => busy = true);
        try {
          final n = await onDiscount!(d);
          if (!c.mounted) return;
          set(() {
            b = n;
            pick = (method: pick.method, given: null); // 應收變了，面額重選
          });
        } catch (e) {
          if (c.mounted) showMessage(c, friendlyError(e), error: true);
        } finally {
          if (c.mounted) set(() => busy = false);
        }
      }

      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetTitle('收款・${b.title}'),
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Expanded(
                  child: Text('${b.taken > 0 ? '還差' : '應收'} ${ntd(due)}',
                      key: const Key('pos-pay-total'),
                      style: const TextStyle(
                          fontSize: AppType.display, fontWeight: AppFont.figure)),
                ),
                if (b.taken > 0)
                  Text('一共 ${ntd(b.total)}，收了 ${ntd(b.taken)}', style: TextStyle(color: AppColors.muted))
                else if (!b.many && o.discount > 0)
                  Text(o.discountText, style: TextStyle(color: AppColors.muted))
                else if (onDiscount != null && !openDiscount)
                  TextButton(
                      key: const Key('pos-pay-discount'),
                      onPressed: () => set(() => openDiscount = true),
                      child: const Text('打折')),
              ]),
              // 同一桌好幾張：各是什麼、多少，念一遍給客人聽
              if (b.many)
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.3),
                  child: SingleChildScrollView(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final x in b.orders)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            SizedBox(width: 64, child: Text('第 ${x.number} 號', style: TextStyle(color: AppColors.muted))),
                            Expanded(child: Text([for (final l in x.lines) l.qty > 1 ? '${l.name} ×${l.qty}' : l.name].join('、'))),
                            const SizedBox(width: 8),
                            Text(ntd(x.due), style: const TextStyle(fontWeight: AppFont.label)),
                          ]),
                        ),
                    ]),
                  ),
                ),
              if (onDiscount != null && openDiscount) ...[
                const SizedBox(height: 8),
                AbsorbPointer(absorbing: busy, child: PosDiscountRow(value: o.discountRule, sum: o.total + o.discount, onChanged: discount)),
              ],
              const SizedBox(height: 12),
              PosPayChoice(
                total: due,
                methods: s.payMethods,
                pick: pick,
                onPick: (p) => set(() => pick = p),
                onSplit: s.hasMoneyTools && due > 1 ? split : null,
              ),
              const SizedBox(height: 16),
              if (s.swipePay)
                SwipeToConfirm(
                    key: const Key('pos-pay-swipe'),
                    label: label,
                    onConfirm: go,
                    resetKey: '${pick.method}|${pick.given}')
              else
                SizedBox(
                  height: 56,
                  child: FilledButton(
                    key: const Key('pos-pay-go'),
                    onPressed: go,
                    child: Text(label,
                        style: const TextStyle(
                            fontSize: AppType.title,
                            fontWeight: AppFont.heading)),
                  ),
                ),
              if (pick.method != 'cash') ...[
                const SizedBox(height: 6),
                Text('請先確認客人真的付成功、店家有收到。',
                    style: TextStyle(
                        color: AppColors.muted, fontSize: AppType.small)),
              ],
            ]),
      );
    }),
  );
}

// ---------------- 取消／退款 ----------------
/// 收錯付款方式：選實際收的是哪一種（[choices] 店裡有開的其他幾種）；沒選回 null（測試報告 E-04）
Future<String?> showPosFixPaySheet(BuildContext context, PosOrder o, List<String> choices) => showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SheetTitle('第 ${o.number} 號實際收的是？'),
          Text('${ntd(o.total)}，現在記的是${o.pays.isEmpty ? posPayText(o.payMethod) : posPartsText(o.pays)}。改了營收會一起改，不用退款重打。',
              key: const Key('pos-fixpay-note'), style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 12),
          for (final m in choices)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: FilledButton.tonal(
                key: Key('pos-fixpay-$m'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: () => Navigator.pop(c, m),
                child: Text(m != 'split' ? posPayText(m) : o.pays.isEmpty ? '分開付' : '重新分'),
              ),
            ),
        ]),
      ),
    );

Future<String?> showPosCancelSheet(BuildContext context, PosOrder o,
    {List<PosOrder> addOns = const []}) {
  // 掃碼單：這幾種原因會寫在客人的點餐頁上（ops 0364，測試報告 E-20：原本只看到「店家取消了」）
  const told = posToldReasons;
  final quick = [if (o.source == 'qr') ...['賣完了', '要打烊了'], '客人不要了', '點錯了', if (o.source != 'qr') '賣完了', '重複點單'];
  final ctrl = TextEditingController();
  String? err;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => StatefulBuilder(
        builder: (c, set) => SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                  16, 0, 16, 16 + MediaQuery.viewInsetsOf(c).bottom),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SheetTitle(
                        o.isPaid ? '退款・第 ${o.number} 號' : '取消第 ${o.number} 號'),
                    Text(posRefundIdentity(o), key: const Key('pos-cancel-identity')),
                    for (final line in o.lines)
                      Text('${line.name}${line.options.isEmpty ? '' : '（${line.optionText}）'} × ${line.qty}'),
                    const SizedBox(height: 8),
                    if (o.isPaid)
                      Text(
                          '這張已經收了 ${ntd(o.total)}（${posPayText(o.payMethod)}），取消就是整張退款，只有老闆、店長能做。記得把錢退給客人。\n'
                          '只是付款方式按錯？不用退款，到「⋯」選「改付款方式」。',
                          style: TextStyle(color: AppColors.warn)),
                    // 有追加單：取消原單不會一起取消，講清楚（GPT 第二輪 P1-05）
                    if (addOns.isNotEmpty)
                      Padding(
                        key: const Key('pos-cancel-addons'),
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                            '這張有追加單：${addOns.map((a) => '第 ${a.number} 號（${a.payText}）').join('、')}。取消這張不會一起取消，要的話另外取消。',
                            style: TextStyle(color: AppColors.warn)),
                      ),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final q in quick)
                        SelectChip(
                            label: Text(q),
                            selected: ctrl.text == q,
                            onSelected: (_) => set(() {
                                  ctrl.text = q;
                                  err = null; // 選了原因就清掉紅字（GPT 第四輪 P2-19）
                                })),
                    ]),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('pos-cancel-reason'),
                      controller: ctrl,
                      maxLength: 60,
                      decoration:
                          InputDecoration(labelText: '原因', errorText: err),
                      onChanged: (_) => set(() => err = null),
                    ),
                    if (o.source == 'qr')
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                            told.contains(ctrl.text.trim())
                                ? '客人的點餐頁會寫「${ctrl.text.trim()}」。'
                                : '客人的點餐頁只會寫「店家取消了」，不會寫這個原因。',
                            key: const Key('pos-cancel-told'),
                            style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
                      ),
                    FilledButton(
                      key: const Key('pos-cancel-go'),
                      style: FilledButton.styleFrom(
                          backgroundColor: AppColors.bad),
                      onPressed: () {
                        if (ctrl.text.trim().isEmpty)
                          return set(() => err = '請寫原因');
                        Navigator.pop(c, ctrl.text.trim());
                      },
                      child: Text(o.isPaid ? '退款 ${ntd(o.total)}' : '取消這張單'),
                    ),
                  ]),
            )),
  );
}

/// 公版才有點單（兩家店不會用到這頁）
bool get posAvailable => AppConfig.selfSignup;

/// 總覽的「今日點單」卡（點單模式取代今日訂位卡）：幾張單、收了多少、還有幾張沒做、沒收錢。點了切到點單分頁
class PosTodayCard extends StatefulWidget {
  const PosTodayCard({super.key, required this.membership});
  final Membership membership;
  @override
  State<PosTodayCard> createState() => _PosTodayCardState();
}

class _PosTodayCardState extends State<PosTodayCard> with WidgetsBindingObserver, AutoRefresh {
  List<PosOrder>? _orders;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_orders == null) autoRefresh().catchError((_) {});
  }

  @override
  Future<void> autoRefresh() async {
    final list = await AppScope.of(context).repo.posOrders(widget.membership.storeId, bizToday());
    if (mounted) setState(() => _orders = list);
  }

  @override
  Widget build(BuildContext context) {
    final list = _orders;
    final today = bizToday();
    final all = list == null ? const <PosOrder>[] : boardOrders(list, PosBoardTab.today, today).where((o) => o.status != 'cancelled').toList();
    final now = DateTime.now();
    final making = list == null ? 0 : boardOrders(list, PosBoardTab.active, today, now: now).length;
    final old = list == null ? const <PosOrder>[] : oldOpenOrders(list, now);
    final unpaid = list == null ? const <PosOrder>[] : boardOrders(list, PosBoardTab.unpaid, today);
    // 照收款那天算（昨天下單、今天收的算今天；GPT CR-POS-17）
    final paid = list == null ? 0 : todayPaidTotal(list, today);
    final money = posMoneyVisible(context, widget.membership);
    return InkWell(
      key: const Key('pos-today-card'),
      borderRadius: BorderRadius.circular(AppRadius.lg),
      onTap: () => AppScope.of(context).tabRequest.value = '點單',
      child: SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.receipt_long_outlined, size: 18, color: AppColors.muted),
            const SizedBox(width: 6),
            Text('今日點單・${dateText(today)}', style: TextStyle(color: AppColors.muted)),
            const Spacer(),
            Icon(Icons.chevron_right, color: AppColors.muted),
          ]),
          const SizedBox(height: 8),
          if (list == null)
            const LinearProgressIndicator(minHeight: 2)
          else ...[
            Text(posTodaySummary(all.length, paid, money: money),
                style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
            if (making > 0 || unpaid.isNotEmpty || old.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                  [
                    if (making > 0) '$making 張還沒做好',
                    if (old.isNotEmpty) oldOpenText(old, now),
                    if (unpaid.isNotEmpty) posUnpaidText(unpaid, money: money),
                  ].join('・'),
                  style: TextStyle(color: unpaid.any((o) => o.servedUnpaid) ? AppColors.bad : AppColors.warn)),
            ],
          ],
        ]),
      ),
    );
  }
}
