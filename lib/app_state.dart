import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart';
import 'data/pending_invite.dart';
import 'data/invite_link.dart' show inviteCodeText, normalizeInviteCode;
import 'data/models.dart';
import 'data/push_open.dart';
import 'data/home_icon_settings.dart';
import 'data/repository.dart';
import 'data/store_owner.dart';
import 'data/subscription.dart';
import 'data/community.dart';
import 'data/open_api.dart';
import 'data/pos.dart' show posFullKey;
import 'services/load_timing.dart';
import 'services/home_icon.dart';
import 'services/push.dart' show listenPushOpen;
import 'services/url_clean.dart' show dropPushOpenParams;
import 'data/biz_cutoff.dart';

/// 全 App 共用狀態：目前登入者的店家清單與目前選擇的店家
class AppState extends ChangeNotifier {
  AppState(this.repo) {
    // 點手機通知時 App 已經開著：service worker 送網址過來（修改清單 #56，只在公版）
    if (AppConfig.selfSignup) {
      listenPushOpen((url) {
        final u = Uri.parse(url);
        final id = pushOpenStore(u);
        if (id == null) return;
        _pushOpen = id;
        _pushOpenTab = pushOpenTab(u);
        _applyPushOpen();
      });
    }
  }
  final Repository repo;

  /// 點手機通知打開（網址 ?open=schedule&sid=…，修改清單 #56、ops 0212）：讀到店家清單就切到那家店的班表
  String? _homeStore = AppConfig.selfSignup ? Uri.base.queryParameters['homeStore'] : null;
  String? _pushOpen = AppConfig.selfSignup ? pushOpenStore(Uri.base) : null;
  String _pushOpenTab = pushOpenTab(Uri.base);

  void _applyPushOpen() {
    final id = _pushOpen;
    if (id == null) return;
    final m = memberships.where((x) => x.storeId == id).firstOrNull;
    if (m == null) {
      if (rolesConfirmed) _pushOpen = null; // 確認過的店家清單裡沒有這家店：不管它
      return;
    }
    _pushOpen = null;
    dropPushOpenParams();
    if (current?.storeId != m.storeId) switchStore(m);
    tabRequest.value = _pushOpenTab;
  }

  /// 庫存有變動（進貨明細加進庫存，0087）：庫存分頁收到就重新讀
  final stockRevision = ValueNotifier<int>(0);

  /// 要切到哪個分頁（分頁名稱，例「營收」）：開店設定、總覽的「開始使用」用（公版試用報告 2026-12-02）。
  /// 主畫面收到就切過去、清成 null
  final tabRequest = ValueNotifier<String?>(null);

  /// 切過去之後直接打開的畫面（'revenue.new' 登記營收、'purchases.new' 新增進貨；第四批驗收 2026-12-03：
  /// 按「登記營收」只切到分頁，還要再按一次）。那個分頁收到就打開、清成 null
  final actionRequest = ValueNotifier<String?>(null);

  List<Membership> memberships = [];
  Membership? _current;
  /// 目前這家店；換店時營業日的換日時間跟著換（ops 0273）
  Membership? get current => _current;
  set current(Membership? m) {
    // 登出、權限移除或此店已不存在時，立即清掉上一次安裝的名稱與圖示。
    if (m == null && _current != null) {
      syncHomeIcon(repo, null).ignore();
    }
    _current = m;
    setBizCutoff(m == null ? null : bizCutoffOf(m.storeId));
  }
  bool loading = false;

  /// 這次打開已經向資料庫確認過身分（先用手機裡的店家清單進主畫面時是 false）。
  /// 打平、營業額目標這類只給老闆、店長的數字，要等確認過才顯示（複審 2026-12-06 P2）
  bool rolesConfirmed = false;

  /// 身分查詢的序號：只套用最新一次送出的結果，晚回來的舊結果丟掉；登出也會讓還沒回來的查詢作廢（複審 2026-12-06 P2）
  int _roleSeq = 0;
  String? error;

  /// 建立帳號時輸入的邀請碼：先存起來，登入後（可能要先點確認信）自動使用
  static const pendingCodeKey = 'pending_invite_code';
  String? inviteResult; // 自動使用邀請碼的結果（顯示一次）

  /// 打卡用帳號（ops 0112）：權限照兼職，這家店的第一頁多一個密碼打卡。null＝一般帳號
  KioskMine? kiosk;
  int _kioskSeq = 0;

  /// 公版：用配對碼設好的店裡平板（ops 0290、0384）問自己的結果：還能不能用、做什麼用、店裡有沒有開打卡
  KioskPairMe pairMe = KioskPairMe.none;
  bool get kioskPaired => pairMe.paired && pairMe.active;

  /// 背景確認是不是打卡用帳號（不擋主畫面；登出、換人之後晚到的結果不套用）
  Future<void> _loadKiosk() async {
    final seq = ++_kioskSeq;
    final uid = repo.currentUserId;
    KioskMine? k;
    KioskPairMe me = KioskPairMe.none;
    try {
      final r = await Future.wait<Object?>([
        repo.kioskMine(),
        if (AppConfig.selfSignup) repo.kioskPairMe(),
      ]);
      k = r[0] as KioskMine?;
      if (r.length > 1) me = r[1] as KioskPairMe;
    } catch (_) {
      // 連不上：一般帳號維持原狀；配對的平板過幾秒再問，只打卡的畫面先停在「連線中」
      if (seq == _kioskSeq) {
        _pairOffline = true;
        if (_openTabletOffline()) notifyListeners();
      }
      _retryKioskPair(seq);
      return;
    }
    if (seq != _kioskSeq || uid == null || repo.currentUserId != uid) return;
    if (me.unbound) {
      // 老闆已經解除這台（或在平板上退出過）：這個帳號什麼都不能用了，直接登出回登入頁
      await repo.signOut();
      return;
    }
    kiosk = k;
    pairMe = me;
    _pairOffline = false;
    notifyListeners();
    if (!_kioskPairReady) _retryKioskPair(seq);
  }

  /// 店裡共用的平板連不上：用手機裡存的店家清單照樣打開（早餐店斷網還要點單），先不放「打卡」，連上了再補。
  /// 店家清單可能比這次問的晚回來，兩邊都會叫一次；有打開才回 true
  bool _pairOffline = false;
  bool _openTabletOffline() {
    final m = current;
    if (!_pairOffline || !repo.isSharedTablet || kiosk != null || m == null) return false;
    kiosk = KioskMine(kioskId: '', storeId: m.storeId, storeName: m.storeName, kioskName: m.displayName);
    return true;
  }

  bool get _kioskPairReady => kioskPaired && kiosk != null;

  /// 配對的平板還沒確認完（連不上、還沒回來；剛被解除、店家清單先空掉）：HomeShell 先顯示「連線中」，不顯示一般畫面（Codex P2）
  bool get kioskPairWaiting =>
      AppConfig.selfSignup &&
      repo.isPairedKioskAccount &&
      (current == null || (repo.isSharedTablet ? kiosk == null : !_kioskPairReady));

  void _retryKioskPair(int seq) {
    if (!AppConfig.selfSignup || !repo.isPairedKioskAccount) return;
    Future.delayed(const Duration(seconds: 5), () {
      if (seq == _kioskSeq && repo.currentUserId != null && !_kioskPairReady) _loadKiosk();
    });
  }

  /// 這家店的公用帳號要不要放「打卡」分頁：店裡共用的平板，店裡沒開打卡（早餐店）、還沒連上就不放；其他照舊
  bool punchTabFor(String storeId) => kiosk?.storeId == storeId && (!repo.isSharedTablet || pairMe.attendance);

  /// 配對的平板定期問一次自己還能不能用：回 true＝老闆在手機上解除了，要登出。
  /// 店裡剛打開（關掉）打卡也在這裡跟上
  Future<bool> recheckKioskPair() async {
    if (!kioskPaired) return false;
    final uid = repo.currentUserId;
    final KioskPairMe me;
    try {
      me = await repo.kioskPairMe();
    } catch (_) {
      return false;
    }
    if (uid == null || repo.currentUserId != uid) return false;
    if (me.paired && me.active && me.attendance != pairMe.attendance) unawaited(_loadKiosk());
    return me.unbound;
  }

  /// 公版：正職看不看得到全店營收、進貨成本率、進貨單價（ops 0209，第四份報告 Q09）。目前這家店的。
  /// 兩家店一律 true；公版還沒問到之前先當看不到（資料庫也只給最近的營收、進貨）
  bool staffMoney = !AppConfig.selfSignup;
  int _moneySeq = 0;

  Future<void> loadStaffMoney() async {
    final m = current;
    if (!AppConfig.selfSignup || m == null) return;
    final seq = ++_moneySeq;
    bool v;
    try {
      v = await repo.staffMoneyVisible(m.storeId);
    } catch (_) {
      return;
    }
    if (seq != _moneySeq || current?.storeId != m.storeId || v == staffMoney) return;
    staffMoney = v;
    notifyListeners();
  }

  /// 這個人在這家店看得到全店營收、成本率、進貨單價：老闆、店長；正職要這家店的開關打開（兩家店一律開）
  bool canSeeMoney(Membership m, {String? area}) =>
      canSeeMoneyFor(m, staffMoney: staffMoney, saas: AppConfig.selfSignup, area: area);

  /// 讀得到整個月的進貨：正職只看昨天和今天的時候，整月的讀回來是空的，不能拿去算損益、成本率、月結廠商
  /// （會以為賺很多；GPT 驗收 RP26-08）。早期的調酒師讀得到，只是不能勾「已核對」（A-12）
  bool readsMonthBuys(Membership m) => m.role == Role.bartender || canSeeMoney(m, area: 'purchases');

  /// 同上，不管現在在哪一頁（帳務、待匯款拿到的是帳務那一塊的身分），回原本那一筆看
  bool seesMonthBuys(String storeId) {
    final raw = memberships.where((m) => m.storeId == storeId).firstOrNull;
    final m = raw?.inArea('purchases');
    return raw == null || m != null && raw.sees('purchases') && readsMonthBuys(m);
  }

  /// 從班表、打卡、薪資那幾頁要去「員工」：看得到員工資料的人才有，回那一塊的身分；沒有就回 null，按鈕不放。
  /// 那幾頁拿到的 [m] 是排班（打卡…）那一塊的身分，要回原本那一筆看（原本點了是「只有老闆或店長可以查看成員」；GPT 複驗 RP26B）
  Membership? staffPage(Membership m) {
    final raw = memberships.where((x) => x.storeId == m.storeId).firstOrNull ?? m;
    return raw.sees('staff') ? raw.inArea('staff') : null;
  }

  /// 下方分頁放點單還是訂位（ops 0278，只在公版）：早餐店、小吃店沒設過線上訂位＝點單。
  /// 記在手機（`order_mode_<店>`），打開時先用上次的，不會先閃一下訂位
  final Map<String, String> _orderModes = {};
  final Set<String> _posFullAsked = {};
  bool isPosMode(String storeId) => AppConfig.selfSignup && _orderModes[storeId] == 'pos';
  int _modeSeq = 0;

  Future<void> loadOrderMode() async {
    final m = current;
    if (!AppConfig.selfSignup || m == null) return;
    final seq = ++_modeSeq;
    try {
      final p = await SharedPreferences.getInstance();
      // 這台上次開著全螢幕的點單（店裡的平板取代出單機，老闆 2026-12-22）：一打開就切到點單分頁，
      // 點單頁看到記號會自己回全螢幕。一次開 App 一家店只切一次，離開全螢幕後不會又被拉回去
      void backToFull(String mode) {
        if (mode != 'pos' || !_posFullAsked.add(m.storeId)) return;
        // 示範版網址帶 pos=full 也直接過去（預覽、截圖用）
        if (p.getBool(posFullKey(m.storeId)) == true || (AppConfig.demo && Uri.base.queryParameters['pos'] == 'full')) {
          tabRequest.value = '點單';
        }
      }

      final cached = p.getString('order_mode_${m.storeId}');
      if (cached != null && _orderModes[m.storeId] != cached) {
        _orderModes[m.storeId] = cached;
        notifyListeners();
      }
      if (cached != null) backToFull(cached);
      final v = await repo.storeOrderMode(m.storeId);
      if (seq != _modeSeq) return;
      p.setString('order_mode_${m.storeId}', v);
      if (_orderModes[m.storeId] != v) {
        _orderModes[m.storeId] = v;
        notifyListeners();
      }
      backToFull(v);
    } catch (_) {
      // 讀不到：照上次的；連上次的都沒有，30 秒後再試一次
      if (!_orderModes.containsKey(m.storeId)) {
        Future.delayed(const Duration(seconds: 30), () {
          if (seq == _modeSeq && current?.storeId == m.storeId) loadOrderMode();
        });
      }
    }
  }

  /// 帳號底下其他店是點單還是訂位：手機通知、試用到期、刪除店家是整個帳號一起的，要看每一家實際的樣子
  /// （不看店型：早餐店、飲料店也可能在收線上訂位）。問不到的當成有訂位，訂位的字照寫（Codex P2，2026-12-22）
  Future<void> loadAllOrderModes() async {
    if (!AppConfig.selfSignup) return;
    var changed = false;
    await Future.wait([
      for (final m in memberships)
        if (m.storeId != current?.storeId || !_orderModes.containsKey(m.storeId))
          repo.storeOrderMode(m.storeId).then<void>((v) {
            if (_orderModes[m.storeId] != v) changed = true;
            _orderModes[m.storeId] = v;
          }, onError: (_) {})
    ]);
    if (changed) notifyListeners();
  }

  /// 這幾家店有沒有用點單的、有沒有在收訂位的（還沒問到的當成有訂位）
  ({bool pos, bool booking}) orderModesOf(Iterable<Membership> stores) =>
      (pos: stores.any((m) => isPosMode(m.storeId)), booking: stores.isEmpty || stores.any((m) => !isPosMode(m.storeId)));

  /// 有人想加我當老闆、把店交給我（ops 0372；只有公版的店長會有）：主畫面打開時問一次
  List<OwnerInvite> ownerInvites = const [];
  /// 回有沒有問到（連不上＝false）
  Future<bool> loadOwnerInvites() async {
    if (!AppConfig.selfSignup || !memberships.any((m) => m.role == Role.manager)) return false;
    final uid = repo.currentUserId;
    final List<OwnerInvite> v;
    try {
      v = await repo.myOwnerInvites();
    } catch (_) {
      return false; // 連不上：下次打開再問
    }
    if (uid == null || repo.currentUserId != uid) return false;
    if (v.isEmpty && ownerInvites.isEmpty) return true;
    ownerInvites = v;
    notifyListeners();
    return true;
  }

  /// 公版的試用與帳號狀態（ops 0188）：目前這家店的。兩家店一律 none（不顯示）
  SubscriptionStatus sub = SubscriptionStatus.none;
  int _subSeq = 0;

  Future<void> loadSubscription() async {
    final m = current;
    if (!AppConfig.selfSignup || m == null) return;
    final seq = ++_subSeq;
    SubscriptionStatus v;
    try {
      v = await repo.subscriptionStatus(m.storeId);
    } catch (_) {
      return; // 連不上：維持原狀，主畫面照常
    }
    if (seq != _subSeq || current?.storeId != m.storeId) return;
    sub = v;
    notifyListeners();
  }

  // 只記住哪一位老闆能進哪一家店。帳號、權限或店家一變就不能沿用。
  int _apiSeq = 0;
  (String, String)? _apiViewer;
  (String, String)? get _eligibleApiViewer {
    final m = current;
    if (m == null || !rolesConfirmed || m.role != Role.owner ||
        kiosk != null || kioskPaired || repo.isPairedKioskAccount || !repo.isSignedIn ||
        (!AppConfig.demo && repo.isSampleStore(m.storeId)) ||
        !memberships.any((member) => member.storeId == m.storeId && member.role == Role.owner)) {
      return null;
    }
    final uid = repo.currentUserId;
    return uid == null ? null : (uid, m.storeId);
  }

  bool get openApiVisible => _apiViewer != null && _apiViewer == _eligibleApiViewer;
  OpenApiClient openApiFor(Membership member) => OpenApiClient.forApp(member);

  Future<void> _loadApiVisibility() async {
    final seq = ++_apiSeq;
    final viewer = _eligibleApiViewer;
    if (viewer == null) {
      _apiViewer = null;
      return;
    }
    bool enabled;
    try {
      enabled = await openApiFor(current!).visible();
    } catch (_) {
      enabled = false;
    }
    if (seq != _apiSeq || viewer != _eligibleApiViewer) return;
    final next = enabled ? viewer : null;
    if (next != _apiViewer) {
      _apiViewer = next;
      notifyListeners();
    }
  }

  /// 掌櫃商圈（ops 0305）：目前這家店、這個人看不看得到入口。平台沒開、不在試辦名單、不是老闆或授權的店長 → hidden。
  /// 只在公版問；樣本店、打卡平板不問。選單照這個決定要不要放「掌櫃商圈」。
  CommunityStatus community = CommunityStatus.hidden;
  int _communitySeq = 0;

  Future<void> loadCommunity() async {
    final m = current;
    if (!AppConfig.selfSignup || m == null || kiosk != null || (!AppConfig.demo && repo.isSampleStore(m.storeId))) return;
    final seq = ++_communitySeq;
    CommunityStatus v;
    try {
      v = await CommunityApi.forApp(m).status(m.storeId);
    } catch (_) {
      return; // 讀不到（包括資料庫還沒更新）：不顯示入口
    }
    if (seq != _communitySeq || current?.storeId != m.storeId) return;
    community = v;
    notifyListeners();
  }

  /// 公版：我還沒同意的條款（ops 0188）。有的話主畫面先請他看過、同意（條款改版）
  List<TermsDoc> termsPending = const [];

  /// 條款改版，他選了「先照原本的用」（老闆 2026-12-29：不同意也不能鎖在外面）：主畫面不擋，7 天後再問一次
  bool termsLater = false;

  /// 主畫面要不要先停在條款那一頁
  bool get termsGate => termsPending.isNotEmpty && !termsLater;

  /// 條款問過一次了（連不上也算）：先看完條款，才跳別的要他決定的事（老闆移交的邀請）
  bool termsAsked = false;
  int _termsSeq = 0;

  Future<void> loadTerms() async {
    if (!AppConfig.selfSignup) return;
    final seq = ++_termsSeq;
    final uid = repo.currentUserId;
    List<TermsDoc> v;
    try {
      v = await repo.termsPending();
    } catch (_) {
      if (seq == _termsSeq && !termsAsked) {
        termsAsked = true;
        notifyListeners();
      }
      return; // 連不上：不擋主畫面，下次打開再問
    }
    // 註冊時就勾過同意的（同一份、同一版）：直接記下來，不用再看一次（測試報告 A-02）。
    // 之後改版的條款對不上版本，照舊請他看過再同意；沒記成就照舊問
    final agreed = [for (final d in v) if (repo.signupTerms.contains(d.tag)) d];
    if (agreed.isNotEmpty && uid != null && repo.currentUserId == uid) {
      try {
        v = await repo.termsAccept(agreed);
      } catch (_) {}
    }
    var later = false;
    try {
      if (termsCanWait(v)) later = termsWaiting((await SharedPreferences.getInstance()).getString('terms_later_$uid'), v, DateTime.now());
    } catch (_) {}
    if (seq != _termsSeq || uid == null || repo.currentUserId != uid) return;
    termsPending = v;
    termsLater = later;
    termsAsked = true;
    notifyListeners();
  }

  /// 「先照原本的用」：先放行，記在這台裝置（存不下就是下次打開再問）
  Future<void> waitTerms() async {
    if (!termsCanWait(termsPending)) return;
    final uid = repo.currentUserId, note = termsWaitNote(termsPending, DateTime.now());
    termsLater = true;
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setString('terms_later_$uid', note);
    } catch (_) {}
  }

  /// 「方案與付款」裡要看新版：回到條款那一頁
  void reviewTerms() {
    termsLater = false;
    notifyListeners();
  }

  /// 同意之後重讀（成功才把畫面放行）
  Future<void> acceptTerms(List<TermsDoc> docs) async {
    termsPending = await repo.termsAccept(docs);
    termsLater = false;
    _termsSeq++;
    notifyListeners();
  }

  Future<void> loadMemberships() async {
    _loadKiosk();
    loadTerms();
    // 先用手機裡存的上次店家清單直接進主畫面，背景再向資料庫確認（老闆 2026-10-16：打開太慢）
    final cached = repo.peekMemberships();
    if (cached != null && cached.isNotEmpty && memberships.isEmpty) {
      memberships = cached;
      rolesConfirmed = false;
      final seq = ++_roleSeq;
      String? lastId;
      try {
        lastId = (await SharedPreferences.getInstance()).getString('last_store_id');
      } catch (_) {}
      current = initialMembership(cached, shortcut: _homeStore, last: lastId);
      // 快取可能還沒有新店，保留捷徑到正式清單回來。通知與手動切店優先。
      if (current?.storeId == _homeStore || _pushOpen != null) _homeStore = null;
      markLoad('用上次的店家清單');
      _applyPushOpen();
      _openTabletOffline();
      notifyListeners();
      try {
        await _claimPendingCode();
        final fresh = await repo.myMemberships();
        if (seq == _roleSeq) {
          _applyRoles(fresh);
          if (_homeStore != null) {
            current = initialMembership(fresh, shortcut: _homeStore, last: current?.storeId);
            _homeStore = null;
          }
          markLoad('讀到帳號與店家');
          _applyPushOpen();
          notifyListeners();
        }
      } catch (_) {
        // 沒網路：先用上次的
      }
      loadSubscription();
      loadStaffMoney();
      loadOrderMode();
      loadCommunity();
      loadOwnerInvites();
      unawaited(_loadApiVisibility());
      return;
    }
    loading = true;
    error = null;
    notifyListeners();
    try {
      await _claimPendingCode();
      final seq = ++_roleSeq;
      final fresh = await repo.myMemberships();
      if (seq != _roleSeq) return;
      memberships = fresh;
      rolesConfirmed = true;
      markLoad('讀到帳號與店家');
      String? lastId;
      try {
        lastId = (await SharedPreferences.getInstance()).getString('last_store_id');
      } catch (_) {}
      current = initialMembership(memberships, shortcut: _homeStore, last: lastId);
      _homeStore = null;
      _applyPushOpen();
      _openTabletOffline();
    } catch (e) {
      error = friendlyError(e);
    } finally {
      loading = false;
      notifyListeners();
    }
    loadSubscription();
    loadStaffMoney();
    loadOrderMode();
    loadCommunity();
    loadOwnerInvites();
    unawaited(_loadApiVisibility());
  }

  Future<void> _claimPendingCode() async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}
    // 只用這個 Email 記下的碼（GPT CR-DB-01：別的帳號在這台登入不會用掉）
    final local = pendingInviteFor(prefs?.getString(pendingCodeKey), repo.currentUserEmail);
    // 必修 #4（公版）：建立帳號時邀請碼也存在帳號上，換手機、換瀏覽器點確認信登入也會自動加入。
    // 帳號上的資料使用者改得到，所以一樣交給資料庫的 claim_invite 檢查碼對不對。
    final saved = AppConfig.selfSignup ? repo.signupIntent.inviteCode : null;
    final code = (local != null && local.isNotEmpty) ? local : saved;
    if (code == null || code.isEmpty || !repo.isSignedIn) {
      // 別的帳號記的、舊版只記碼的：不用，順手清掉
      if (local == null && (prefs?.getString(pendingCodeKey) ?? '').isNotEmpty && repo.isSignedIn) {
        try {
          await prefs?.remove(pendingCodeKey);
        } catch (_) {}
      }
      return;
    }
    var tried = false;
    try {
      final n = await repo.claimInvite(code);
      tried = true;
      inviteResult = n < 0 ? '邀請碼 ${inviteCodeText(code)} 無效、已用過或已過期，請跟老闆要新的邀請碼。' : '已用邀請碼加入 $n 家店。';
      // 只有帳號上的碼、而且已經是店家成員（例如在別台已經用這組碼加入過）：不用再跳「無效」嚇人
      if (n < 0 && saved != null && normalizeInviteCode(code) == saved) {
        try {
          if ((await repo.myMemberships()).isNotEmpty) inviteResult = null;
        } catch (_) {}
      }
    } catch (e) {
      inviteResult = friendlyError(e);
    }
    try {
      await prefs?.remove(pendingCodeKey);
    } catch (_) {}
    // 帳號上的碼試過一次就清掉（連不上網就留著下次再試）
    if (tried && saved != null && normalizeInviteCode(code) == saved) {
      try {
        await repo.clearSignupInviteCode();
      } catch (_) {}
    }
  }


  /// 已登入後輸入邀請碼加入店家
  Future<int> claimCode(String code) async {
    final n = await repo.claimInvite(code);
    if (n >= 0) await loadMemberships();
    return n;
  }

  /// 套用資料庫讀到的身分：身分或店家有變才換掉目前店家（避免畫面重來）
  void _applyRoles(List<Membership> fresh) {
    memberships = fresh;
    final keep = fresh.where((m) => m.storeId == current?.storeId).firstOrNull;
    // 老闆在別台調了這個人的權限開關或稱呼（身分沒變）也要換，分頁才會跟著開關走（Codex 2026-12-16）
    if (keep == null ||
        keep.storeName != current?.storeName ||
        keep.role != current?.role ||
        keep.label != current?.label ||
        !mapEquals(keep.perms, current?.perms)) {
      current = keep ?? (fresh.isNotEmpty ? fresh.first : null);
    }
    // 同一家店、身分沒變不會換 current，但換日時間可能被老闆在別台改過（Codex P1）
    final cur = current;
    if (cur != null) setBizCutoff(bizCutoffOf(cur.storeId));
    rolesConfirmed = true;
  }

  /// 重新向資料庫確認身分（老闆在別台裝置把人降成員工時，這台也要跟著變；複審 2026-12-06 P2）。
  /// 這次確認成功才回 true。讀不到（沒網路）就把身分當成還沒確認：打平、營業額目標先收起來，下次確認成功再出現。
  /// 同時有好幾次查詢時只採用最新送出的那次
  Future<bool> refreshRoles() async {
    if (!repo.isSignedIn) return false;
    final seq = ++_roleSeq;
    try {
      final fresh = await repo.myMemberships();
      if (seq != _roleSeq || !repo.isSignedIn) return false;
      _applyRoles(fresh);
      notifyListeners();
      // 商圈授權也跟著重查：老闆在別台授權或收回店長，這台的 ⋯ 選單入口跟著出現、消失（Codex P2）
      unawaited(loadCommunity());
      unawaited(_loadApiVisibility());
      return true;
    } catch (_) {
      if (seq == _roleSeq && rolesConfirmed) {
        _apiSeq++;
        _apiViewer = null;
        rolesConfirmed = false;
        notifyListeners();
      }
      return false;
    }
  }

  Timer? _roleTimer;
  AppLifecycleListener? _roleLifecycle;

  /// 登入期間每 2 分鐘、App 從背景回來時都重新確認身分（登入畫面那層開、登出時關）
  void startRoleWatch() {
    stopRoleWatch();
    _roleTimer = Timer.periodic(const Duration(minutes: 2), (_) => refreshRoles());
    _roleLifecycle = AppLifecycleListener(onResume: () {
      refreshRoles();
      loadOwnerInvites();
    });
  }

  void stopRoleWatch() {
    _roleTimer?.cancel();
    _roleTimer = null;
    _roleLifecycle?.dispose();
    _roleLifecycle = null;
  }

  /// 店名改了之後重讀店家清單：停在同一家店、畫面不重來（ops 0202）
  Future<void> reloadMembershipsKeep() async {
    final seq = ++_roleSeq;
    final fresh = await repo.myMemberships();
    if (seq != _roleSeq) return;
    memberships = fresh;
    current = fresh.where((m) => m.storeId == current?.storeId).firstOrNull ?? current;
    rolesConfirmed = true;
    notifyListeners();
    unawaited(_loadApiVisibility());
  }

  Future<void> switchStore(Membership m) async {
    _homeStore = null;
    current = m;
    sub = SubscriptionStatus.none;
    community = CommunityStatus.hidden;
    _communitySeq++;
    _apiSeq++;
    _apiViewer = null;
    staffMoney = !AppConfig.selfSignup; // 換店：先當看不到，問到這家店的開關再說
    notifyListeners();
    loadSubscription();
    loadStaffMoney();
    loadOrderMode();
    loadCommunity();
    unawaited(_loadApiVisibility());
    try {
      (await SharedPreferences.getInstance()).setString('last_store_id', m.storeId);
    } catch (_) {}
  }

  void clear() {
    _homeStore = null;
    memberships = [];
    rolesConfirmed = false;
    _roleSeq++;
    current = null;
    kiosk = null;
    pairMe = KioskPairMe.none;
    _pairOffline = false;
    _kioskSeq++;
    sub = SubscriptionStatus.none;
    _subSeq++;
    community = CommunityStatus.hidden;
    _communitySeq++;
    _apiSeq++;
    _apiViewer = null;
    termsPending = const [];
    termsLater = false;
    termsAsked = false;
    _termsSeq++;
    ownerInvites = const [];
    notifyListeners();
  }
}

/// 讓各畫面取得 AppState（不額外引入狀態管理套件）
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);
  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

/// 現在看的這家店是不是點單的店（早餐店、飲料店，沒有訂位）：權限、身分說明的字照這個換（老闆 2026-12-22）。
/// 外面沒有 AppScope（單獨測一個元件）當作不是
bool posStoreOf(BuildContext context) {
  final state = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;
  final m = state?.current;
  return m != null && state!.isPosMode(m.storeId);
}
