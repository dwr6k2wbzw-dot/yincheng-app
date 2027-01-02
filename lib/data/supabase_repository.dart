import 'ai_connect.dart';
import 'package:http/http.dart' as http;
import 'shift_off_rules.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide toDouble;
import 'package:uuid/uuid.dart';

import '../config.dart';
import '../services/url_clean.dart';
import 'attendance_setup.dart';
import 'attendance_todo.dart';
import 'booking_import.dart';
import 'booking_profile.dart';
import 'home_icon_settings.dart';
import 'comp_leave.dart';
import 'line_notify_events.dart';
import 'models.dart';
import 'month_lock.dart';
import 'push_open.dart' show PushPref;
import 'staff_add.dart';
import 'store_hours.dart';
import 'account_delete.dart';
import 'sales_tax.dart';
import 'subscription.dart';
import 'pl_template.dart';
import 'onboarding.dart';
import 'product_import.dart';
import 'polling.dart';
import 'purchase_export.dart';
import 'purchase_items_math.dart';
import 'quote_book.dart';
import 'stock_receive_history.dart';
import 'row_cache.dart';
import 'repository.dart';
import 'vendor_rules.dart';
import 'shift_links.dart';
import 'staff_import.dart';
import 'staff_leave_todo.dart';
import 'staff_order.dart';
import 'store_docs.dart';
import 'store_owner.dart';
import 'support_ticket.dart';
import 'pos.dart';
import 'pos_menu_photo.dart';
import 'pos_preset.dart';
import 'schedule_publish.dart';
import 'signup_from.dart' show signupFrom;
import 'signup_mail.dart';

/// 透過 Supabase（PostgREST）讀寫。所有權限由資料庫的 RLS 與觸發器把關，App 端不做權限判斷以外的假設。
class SupabaseRepository implements Repository {
  SupabaseRepository() {
    // 忘記密碼：信裡的連結回到 App 時網址帶 reset=1（main 一開始先記下來，Supabase 會把網址上的登入資料用掉）
    _recovering = recoveryLink && _db.auth.currentSession != null;
    _db.auth.onAuthStateChange.listen((e) {
      if (e.event == AuthChangeEvent.passwordRecovery) _recovering = true;
      if (e.event == AuthChangeEvent.signedOut) _recovering = false;
    });
  }

  /// main 一開始照網址設定：這次是從「忘記密碼」信裡的連結打開的
  static bool recoveryLink = false;
  bool _recovering = false;
  @override
  bool get recoveringPassword => _recovering;

  @override
  Future<void> sendPasswordReset(String email, {String? captchaToken}) async {
    // 回到現在這個網址（公版 …/saas/），多帶 reset=1；Supabase 只放行 site_url 底下的網址（migrate-saas.yml）
    final back = Uri.base.replace(queryParameters: {'reset': '1'}, fragment: '').toString().replaceAll(RegExp(r'#$'), '');
    try {
      await _db.auth.resetPasswordForEmail(email.trim(), redirectTo: back, captchaToken: captchaToken);
    } on AuthException catch (e) {
      final m = e.message.toLowerCase();
      throw PasswordResetError(m.contains('rate') || m.contains('seconds') || e.statusCode == '429'
          ? '寄太多次了，請過幾分鐘再試'
          : m.contains('captcha')
              ? '機器人驗證沒有通過，請再試一次'
              : '寄不出去，請確認 Email 再試一次');
    }
  }

  @override
  bool isSampleStore(String storeId) => false;
  SupabaseClient get _db => Supabase.instance.client;
  static final _day = DateFormat('yyyy-MM-dd');

  // ---------------- 帳號 ----------------
  @override
  Stream<bool> get signedInChanges => _db.auth.onAuthStateChange.map((e) => e.session != null);
  @override
  bool get isSignedIn => _db.auth.currentSession != null;
  @override
  String? get currentUserId => _db.auth.currentUser?.id;
  @override
  String? get currentUserEmail => _db.auth.currentUser?.email;
  @override
  Future<void> signIn(String email, String password, {String? captchaToken}) =>
      _db.auth.signInWithPassword(email: email.trim(), password: password, captchaToken: captchaToken);
  @override
  Future<void> signOut() async {
    await RowCache.clear(); // 登出就清掉手機裡存的上次資料
    await _db.auth.signOut();
  }

  // ---------------- 登入密碼（ops 0172） ----------------
  @override
  bool get mustResetPassword =>
      _recovering || _db.auth.currentUser?.userMetadata?['must_reset_password'] == true;

  @override
  Future<void> changeMyPassword(String password) async {
    try {
      await _db.auth.updateUser(UserAttributes(password: password, data: {'must_reset_password': false}));
      if (_recovering) dropResetParam();
      _recovering = false;
    } on AuthException catch (e) {
      throw PasswordResetError(switch (e.code) {
        'same_password' => '新密碼不能跟原本的一樣',
        'weak_password' => isLeakedPassword('$e') ? leakedPasswordText : '密碼太簡單，請換一組（至少 8 碼）',
        'reauthentication_needed' => '請先登出、重新登入後再改',
        _ => '改不了，請稍後再試',
      });
    }
  }

  @override
  Future<String> resetLoginPassword(String storeId, String userId) async {
    try {
      final r = await _db.functions.invoke('reset-login-password', body: {'store_id': storeId, 'user_id': userId});
      final d = r.data;
      if (d is Map && d['ok'] == true && d['password'] is String) return d['password'] as String;
      throw PasswordResetError(d is Map && d['error'] is String ? d['error'] as String : '暫時重設不了，請稍後再試');
    } on FunctionException catch (e) {
      final d = e.details;
      throw PasswordResetError(d is Map && d['error'] is String
          ? d['error'] as String
          : e.status == 404
              ? '重設功能還沒開通，請稍後再試'
              : '暫時連不上，請稍後再試');
    }
  }

  // ---------------- 上次讀到的資料（打開先顯示，老闆 2026-10-16） ----------------
  String _ck(String what, List<Object?> args) => '${currentUserId ?? '-'}|$what|${args.join('|')}';
  T _remember<T>(String key, dynamic raw, T Function(dynamic) parse) {
    RowCache.put(key, raw);
    return parse(raw);
  }

  T? _peek<T>(String key, T Function(dynamic) parse) {
    final raw = RowCache.get(key);
    if (raw == null) return null;
    try {
      return parse(raw);
    } catch (_) {
      return null; // 舊格式讀不懂就當沒有
    }
  }

  static List<Map<String, dynamic>> _rows(dynamic raw) =>
      [for (final r in raw as List) Map<String, dynamic>.from(r as Map)];
  static Map<String, dynamic>? _row(dynamic raw) => raw == null ? null : Map<String, dynamic>.from(raw as Map);

  static List<Membership> _parseMemberships(dynamic raw) {
    final list = _rows(raw).map(Membership.fromRow).toList();
    list.sort((a, b) => a.storeName.compareTo(b.storeName));
    return list;
  }

  static FixedCosts _parseFixed(dynamic raw) {
    final rows = _rows(raw);
    double? pick(String c) {
      final r = rows.where((x) => x['category'] == c).toList();
      return r.isEmpty ? null : toDouble(r.first['amount']);
    }

    return FixedCosts(rent: pick('rent'), payroll: pick('payroll'));
  }

  String _mk(DateTime month) => _day.format(DateTime(month.year, month.month, 1));

  @override
  List<Membership>? peekMemberships() => _peek(_ck('members', []), _parseMemberships);
  @override
  MonthlySummary? peekMonthlySummary(String storeId, DateTime month) =>
      _peek(_ck('summary', [storeId, _mk(month)]), (raw) => _summaryOf(raw as List, month));

  /// 快取的格式：[營收, 成本] 或 [營收, 成本, 分類月合計]（ops 0185；公版那一份才有第三個）
  static MonthlySummary _summaryOf(List raw, DateTime month) =>
      summaryFromRows(_row(raw[0]), _row(raw[1]), month, lines: raw.length > 2 ? _row(raw[2]) ?? const {} : null);

  /// 公版那一份才讀分類月合計（隱城、小城外那一份沒有，不多送請求）
  static bool get _linesBuild => AppConfig.selfSignup;
  @override
  List<DailyRevenue>? peekDailyRevenueBetween(String storeId, DateTime from, DateTime to, {bool withEvents = false}) =>
      _peek(_ck(withEvents ? 'daily+ev' : 'daily', [storeId, _day.format(from), _day.format(to)]), (raw) => _rows(raw).map(dailyFromRow).toList());
  @override
  FixedCosts? peekFixedCosts(String storeId, DateTime month) => _peek(_ck('fixed', [storeId, _mk(month)]), _parseFixed);
  @override
  List<ExpenseItem>? peekExpenseItems(String storeId, DateTime month) =>
      _peek(_ck('items', [storeId, _mk(month)]), (raw) => _rows(raw).map(ExpenseItem.fromRow).toList());
  @override
  List<RecurringExpenseItem>? peekRecurringExpenseItems(String storeId) =>
      _peek(_ck('recurring', [storeId]), (raw) => _rows(raw).map(RecurringExpenseItem.fromRow).toList());
  @override
  double? peekCardFeeRate(String storeId) =>
      _peek(_ck('cardfee', [storeId]), (raw) => raw is Map && raw['v'] == null ? 0.02 : toDouble((raw as Map)['v']));
  @override
  ((double, DateTime)?,)? peekRentBarRate(String storeId) => _peek(_ck('rentbar', [storeId]), (raw) {
        final m = raw as Map;
        return (m['r'] == null || m['f'] == null ? null : (toDouble(m['r']), DateTime.parse(m['f'] as String)),);
      });
  @override
  (double?,)? peekPettyCashBalance(String storeId) =>
      _peek(_ck('petty', [storeId]), (raw) => ((raw as Map)['v'] == null ? null : toDouble(raw['v']),));
  @override
  Future<bool> signUp(String email, String password,
      {String? captchaToken, String? inviteCode, List<String> terms = const []}) async {
    // 確認信的連結回到目前這個網址（GitHub Pages）
    final back = '${Uri.base.origin}${Uri.base.path}';
    // 公版：邀請碼跟著帳號存（必修 #4）——在別的手機、瀏覽器點確認信再登入，也會自動加入
    final r = await _db.auth.signUp(
        email: email.trim(),
        password: password,
        emailRedirectTo: back,
        captchaToken: captchaToken,
        data: AppConfig.selfSignup ? signupMetaFor(inviteCode: inviteCode, terms: terms, from: signupFrom) : null);
    return r.session != null;
  }

  @override
  Set<String> get signupTerms => AppConfig.selfSignup ? signupTermsFrom(_db.auth.currentUser?.userMetadata) : const {};

  @override
  Future<void> resendSignupEmail(String email, {String? captchaToken}) async {
    final back = '${Uri.base.origin}${Uri.base.path}';
    try {
      await _db.auth.resend(type: OtpType.signup, email: email.trim(), emailRedirectTo: back, captchaToken: captchaToken);
    } on AuthException catch (e) {
      throw SignupMailError(resendMailErrorText(e.message, statusCode: e.statusCode));
    }
  }

  @override
  ({String? inviteCode, bool? own}) get signupIntent =>
      AppConfig.selfSignup ? signupIntentFrom(_db.auth.currentUser?.userMetadata) : (inviteCode: null, own: null);

  @override
  Future<void> clearSignupInviteCode() async {
    await _db.auth.updateUser(UserAttributes(data: {'invite_code': null}));
  }

  // ---------------- 成員管理 ----------------
  @override
  Future<int> claimInvite(String code) async =>
      (await _db.rpc('claim_invite', params: {'p_code': code}) as num).toInt();
  @override
  Future<String> signupCreateStore(String storeName, String displayName, {String? kind}) async {
    final params = {'p_store_name': storeName, 'p_display_name': displayName};
    try {
      return await _db.rpc('signup_create_store', params: {...params, if (kind != null) 'p_kind': kind}) as String;
    } on PostgrestException catch (e) {
      // 資料庫還沒有 0152（沒有 p_kind 這個參數）：照原本的方式建店，排班之後再設
      if (kind == null || e.code != 'PGRST202') rethrow;
      return await _db.rpc('signup_create_store', params: params) as String;
    }
  }
  @override
  Future<String> addBranchStore(String fromStoreId, String storeName, {String? kind, List<String> copy = const []}) async =>
      await _db.rpc('store_add_branch', params: {
        'p_from_store': fromStoreId,
        'p_store_name': storeName,
        if (kind != null) 'p_kind': kind,
        if (copy.isNotEmpty) 'p_copy': copy,
      }) as String;

  @override
  Future<StoreKindPlan> storeKindPlan(String storeId, String kind) async => StoreKindPlan.fromRpc(
      Map<String, dynamic>.from(await _db.rpc('store_kind_plan', params: {'p_store': storeId, 'p_kind': kind}) as Map));
  @override
  Future<void> changeStoreKind(String storeId, StoreKindPlan seen) =>
      _db.rpc('store_kind_change', params: {'p_store': storeId, 'p_kind': seen.to, 'p_seen': seen.raw});

  @override
  Future<OwnerState?> ownerState(String storeId) async {
    try {
      return OwnerState.fromRpc(await _db.rpc('owner_state', params: {'p_store': storeId}));
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202') return null; // 資料庫還沒更新
      rethrow;
    }
  }

  @override
  Future<OwnerState> offerOwner(String storeId, String userId, {required bool transfer}) async => OwnerState.fromRpc(await _db
      .rpc('owner_offer_create', params: {'p_store': storeId, 'p_user': userId, 'p_kind': transfer ? 'transfer' : 'add'}));
  @override
  Future<OwnerState> cancelOwnerOffer(String storeId, String offerId) async =>
      OwnerState.fromRpc(await _db.rpc('owner_offer_cancel', params: {'p_store': storeId, 'p_id': offerId}));
  @override
  Future<List<OwnerInvite>> myOwnerInvites() async {
    try {
      return OwnerInvite.listFrom(await _db.rpc('owner_offer_mine'));
    } on PostgrestException {
      return const []; // 資料庫還沒更新：當成沒有
    }
  }

  @override
  Future<void> answerOwnerInvite(String id, bool accept) => _db.rpc('owner_offer_answer', params: {'p_id': id, 'p_accept': accept});
  @override
  Future<void> stepDownOwner(String storeId) => _db.rpc('owner_step_down', params: {'p_store': storeId});
  @override
  Future<OwnerState> removeOwner(String storeId, String userId) async =>
      OwnerState.fromRpc(await _db.rpc('owner_remove', params: {'p_store': storeId, 'p_user': userId}));
  @override
  Future<void> setStoreDayCutoff(String storeId, int minutes) async {
    final t = '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
    await _db.rpc('store_day_cutoff_set', params: {'p_store': storeId, 'p_cutoff': t});
    // 店家清單（含換日時間）下次 myMemberships 會重讀；這台裝置先記新的
  }

  @override
  Future<String> renameStore(String storeId, String name) async {
    final r = await _db.rpc('store_rename', params: {'p_store': storeId, 'p_name': name});
    return (r as Map)['name'] as String;
  }
  @override
  Future<void> applyShiftTemplate(String storeId, String kind) async =>
      await _db.rpc('shift_apply_template', params: {'p_store': storeId, 'p_kind': kind});
  @override
  Future<String> createInvite(List<String> storeIds, Role role, String name) async =>
      await _db.rpc('create_invite', params: {'p_stores': storeIds, 'p_role': role.name, 'p_name': name}) as String;
  @override
  Future<StaffCreateResult> staffCreate(
      {required String fullName,
      required String kind,
      required List<String> stores,
      List<String> support = const [],
      Role? role,
      bool pin = true,
      bool? managerPayroll,
      Perms? perms}) async {
    final r = await _withChoice(
        managerPayroll != null || perms != null,
        () => _db.rpc('staff_create', params: {
              'p_full_name': fullName,
              'p_kind': kind,
              'p_stores': stores,
              'p_support': support,
              'p_role': role?.name,
              'p_pin': pin,
              if (managerPayroll != null) 'p_payroll': managerPayroll,
              if (perms != null) 'p_perms': perms,
            }));
    return StaffCreateResult.fromJson(Map<String, dynamic>.from(r as Map));
  }

  /// 資料庫還沒有這個新函式（查不到）：不退回舊的做法——舊的不會比對「畫面上看到的版本」，會蓋掉別人剛改的；請他晚點再試
  Future<T> _afterUpdate<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') throw Exception('message: 系統正在更新，請過幾分鐘再試一次,');
      rethrow;
    }
  }

  /// 帶了「看得到大家的薪水」（ops 0363）、單獨調的開關（0377）：資料庫還沒更新時不能當作沒選就送出去（他一加入就看光）
  Future<T> _withChoice<T>(bool chosen, Future<T> Function() f) => chosen ? _afterUpdate(f) : f();

  @override
  Future<String> createStaffInvite(List<String> storeIds, Role role, String name,
      {String mode = 'new', String? personId, bool? managerPayroll, Perms? perms}) async {
    try {
      return await _withChoice(
          managerPayroll != null || perms != null,
          () async => await _db.rpc('create_staff_invite', params: {
                'p_stores': storeIds,
                'p_role': role.name,
                'p_name': name,
                'p_mode': mode,
                'p_person': personId,
                if (managerPayroll != null) 'p_payroll': managerPayroll,
                if (perms != null) 'p_perms': perms,
              }) as String);
    } on PostgrestException catch (e) {
      // 資料庫還沒更新（0204 之前）：不排班的照舊用原本的邀請；要動班表的不能假裝成功
      if ((e.code == 'PGRST202' || e.code == '42883') && mode == 'none') return createInvite(storeIds, role, name);
      rethrow;
    }
  }
  @override
  Future<List<MemberInfo>> storeMembers(String storeId) async {
    List rows;
    try {
      // ops 0275：連權限開關一起讀（老闆、店長；店長的「員工資料」關掉就讀不到）
      rows = await _db.rpc('member_perm_list', params: {'p_store': storeId}) as List;
    } on PostgrestException catch (e) {
      // 資料庫還沒更新（0275 之前）：照舊讀成員名單，沒有開關
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
      rows = await _db.rpc('store_member_list', params: {'p_store': storeId}) as List;
    }
    return rows.map((r) => MemberInfo.fromRow(Map<String, dynamic>.from(r as Map))).toList();
  }
  @override
  Future<List<RoleDefault>?> roleDefaults(String storeId) async {
    try {
      final rows = await _db.rpc('role_perm_list', params: {'p_store': storeId}) as List;
      return [for (final r in rows) RoleDefault.fromRow(Map<String, dynamic>.from(r as Map))];
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return null; // 資料庫還沒有 0377
      rethrow;
    }
  }

  @override
  Future<SavedRoleDefault> setRoleDefault(String storeId, Role role, Perms perms, {required bool everyone, Perms? expect}) async {
    try {
      final r = await _afterUpdate(() => _db.rpc('role_perm_set', params: {
            'p_store': storeId,
            'p_role': role.name,
            'p_perms': perms,
            'p_everyone': everyone,
            'p_expect': expect,
          }));
      return (base: parsePerms(r), kept: [if (r is Map && r['_kept'] is List) for (final n in r['_kept'] as List) '$n']);
    } catch (e) {
      throw staleWriteOf(e) ?? e;
    }
  }

  @override
  Future<Map<String, bool>> setMemberPerms(String storeId, String userId, Perms? perms, {String? label, Perms? expect}) async {
    final params = {'p_store': storeId, 'p_user': userId, 'p_perms': perms, 'p_label': label};
    try {
      final r = await _db.rpc('member_set_perms', params: {...params, if (expect != null) 'p_expect': expect});
      return SavedMemberPerms.fromRpc(r);
    } on PostgrestException catch (e) {
      // 資料庫還沒 0304：不帶 p_expect 照舊存
      if (expect == null || (e.code != 'PGRST202' && e.code != '42883')) rethrow;
      return SavedMemberPerms.fromRpc(await _db.rpc('member_set_perms', params: params));
    }
  }
  @override
  Future<String> createCustomInvite(List<String> storeIds, String name, String label, Perms perms,
      {String mode = 'none', String? personId}) async {
    return await _db.rpc('create_custom_invite', params: {
      'p_stores': storeIds,
      'p_name': name,
      'p_label': label,
      'p_perms': perms,
      'p_mode': mode,
      'p_person': personId,
    }) as String;
  }
  @override
  Future<List<MemberInvite>> openInvites(String storeId) async {
    Future<List<Map<String, dynamic>>> read(String cols) => _db
        .from('member_invites')
        .select(cols)
        .eq('store_id', storeId)
        .isFilter('claimed_at', null)
        .isFilter('revoked_at', null)
        .order('created_at', ascending: false);
    const base = 'id, display_name, role, created_at, expires_at, invited_by, kiosk';
    List<Map<String, dynamic>> rows;
    try {
      // ops 0275：自訂成員的稱呼
      rows = await read('$base, shift_mode, shift_person_id, label, perms');
    } on PostgrestException catch (e) {
      if (e.code != '42703' && e.code != 'PGRST204' && e.code != '42501') rethrow;
      try {
        rows = await read('$base, shift_mode, shift_person_id');
      } on PostgrestException catch (e) {
        // 資料庫還沒有班表的選項（0204 之前），或還沒開放讀這幾欄（0205 之前，42501）：照舊只讀原本的欄位
        if (e.code != '42703' && e.code != 'PGRST204' && e.code != '42501') rethrow;
        rows = await read(base);
      }
    }
    return rows.map(MemberInvite.fromRow).toList();
  }
  @override
  Future<void> revokeInvite(String inviteId) => _db.rpc('revoke_invite', params: {'p_id': inviteId});
  @override
  Future<String> reissueInvite(String inviteId) async =>
      await _afterUpdate(() async => await _db.rpc('invite_reissue', params: {'p_id': inviteId}) as String);
  @override
  Future<void> updateMember(String storeId, String userId, {Role? role, bool? active}) async {
    final rows = await _db
        .from('store_members')
        .update({if (role != null) 'role': role.name, if (active != null) 'active': active})
        .eq('store_id', storeId)
        .eq('user_id', userId)
        .select('user_id');
    if (rows.isEmpty) throw Exception('message: 沒有權限修改這位成員,');
  }

  @override
  Future<void> setMemberRole(String storeId, String userId, Role role, {bool? payroll, Role? expect}) async {
    try {
      await _withChoice(
          payroll != null,
          () => _db.rpc('member_set_role', params: {
                'p_store': storeId,
                'p_user': userId,
                'p_role': role.name,
                'p_payroll': payroll,
                'p_expect': expect?.name,
              }));
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202') rethrow;
      await updateMember(storeId, userId, role: role); // 資料庫還沒有 0363：只改身分，照舊
    }
  }

  // ---------------- 店家 ----------------
  @override
  bool get isPairedKioskAccount => isSharedTablet || _punchOnlyTablet;
  // 標記是雲端程式 kiosk-pair 建帳號時放的（只有後台改得了）
  @override
  bool get isSharedTablet => _db.auth.currentUser?.appMetadata['zg_tablet'] == true;
  bool get _punchOnlyTablet => _db.auth.currentUser?.appMetadata['zg_kiosk'] == true;

  @override
  Future<List<Membership>> myMemberships() async {
    // ops 0290：只打卡的平板不能直接讀資料表（?select= 可以順著外鍵帶出別的表），改問 kiosk_pair_memberships，形狀一樣
    if (_punchOnlyTablet) {
      final raw = await _db.rpc('kiosk_pair_memberships');
      return _remember(_ck('members', []), raw is List ? raw : const [], _parseMemberships);
    }
    // 0116：順便讀每家店的功能開關；資料庫還沒更新（讀不到 store_features）就照舊只讀店名
    Future<List<Map<String, dynamic>>> load(String stores, {bool perms = false}) => _db
        .from('store_members')
        .select('store_id, role, display_name, ${perms ? 'perms, label, ' : ''}$stores')
        .eq('user_id', currentUserId!)
        .eq('active', true);
    List<Map<String, dynamic>> rows;
    try {
      // ops 0273：順便讀每家店幾點換日（營業日）；ops 0275：自己的權限開關、稱呼
      rows = await load('stores(name, business_day_cutoff, store_features(*))', perms: true);
    } on PostgrestException {
      try {
        rows = await load('stores(name, business_day_cutoff, store_features(*))');
      } on PostgrestException {
        rows = await load('stores(name)');
      }
    }
    return _remember(_ck('members', []), rows, _parseMemberships);
  }

  // ---------------- 營運總覽 ----------------
  @override
  Future<MonthlySummary> monthlySummary(String storeId, DateTime month) async {
    final m = _day.format(DateTime(month.year, month.month, 1));
    // 營收與成本同時查（原本一個等一個，載入變慢）
    final r = await Future.wait([
      _db.from('v_monthly_revenue').select().eq('store_id', storeId).eq('period_month', m).maybeSingle(),
      _db.from('v_monthly_cost').select().eq('store_id', storeId).eq('period_month', m).maybeSingle(),
      if (_linesBuild)
        // 整列讀：0370 多了 card_own、card_fee，資料庫還沒有時就是沒有那兩欄
        _db.from('v_monthly_revenue_lines').select().eq('store_id', storeId).eq('period_month', m).maybeSingle(),
    ]);
    return _remember(_ck('summary', [storeId, _mk(month)]), r, (raw) => _summaryOf(raw as List, month));
  }

  @override
  Future<List<MonthlySummary>> monthlySummaries(String storeId, List<DateTime> months) async {
    final keys = [for (final m in months) _mk(m)];
    final r = await Future.wait([
      _db.from('v_monthly_revenue').select().eq('store_id', storeId).inFilter('period_month', keys),
      _db.from('v_monthly_cost').select().eq('store_id', storeId).inFilter('period_month', keys),
      if (_linesBuild)
        _db.from('v_monthly_revenue_lines').select().eq('store_id', storeId).inFilter('period_month', keys),
    ]);
    Map<String, dynamic>? pick(List<dynamic> rows, String key) {
      for (final x in rows) {
        if ((x as Map)['period_month'] == key) return Map<String, dynamic>.from(x);
      }
      return null;
    }

    // 每個月照原本的格式各存一份快取（peekMonthlySummary、monthlySummary 讀的是同一份）
    return [
      for (var i = 0; i < months.length; i++)
        _remember(_ck('summary', [storeId, keys[i]]),
            [pick(r[0], keys[i]), pick(r[1], keys[i]), if (_linesBuild) pick(r[2], keys[i])],
            (raw) => _summaryOf(raw as List, months[i])),
    ];
  }

  @override
  Future<List<DailyRevenue>> recentDailyRevenue(String storeId, int days) async {
    final from = _day.format(DateTime.now().subtract(Duration(days: days)));
    final rows = await _db
        .from('daily_revenue')
        .select('biz_date, revenue, guests')
        .eq('store_id', storeId)
        .eq('kind', 'daily')
        .gte('biz_date', from)
        .order('biz_date', ascending: true);
    return rows.map(dailyFromRow).toList();
  }

  @override
  Future<List<DailyRevenue>> dailyRevenueBetween(String storeId, DateTime from, DateTime to, {bool withEvents = false}) async {
    // 公版：退款／折讓（ops 0288）從那天的營收扣
    var q = _db
        .from('daily_revenue')
        .select('biz_date, revenue, guests, kind${AppConfig.selfSignup ? ', refund, pos_refund' : ''}')
        .eq('store_id', storeId);
    // 每月總額（ops 0016 的 revenue）是所有 kind 加總，withEvents 就不篩
    if (!withEvents) q = q.eq('kind', 'daily');
    final rows = await q.gte('biz_date', _day.format(from)).lte('biz_date', _day.format(to)).order('biz_date', ascending: true);
    return _remember(_ck(withEvents ? 'daily+ev' : 'daily', [storeId, _day.format(from), _day.format(to)]), rows,
        (raw) => _rows(raw).map(dailyFromRow).toList());
  }

  @override
  Future<List<Issue>> consistencyIssues(String storeId) async {
    final rows = await _db.rpc('consistency_report', params: {'p_store': storeId}) as List;
    return rows
        .map((r) => Issue(r['check_name'] as String, r['severity'] as String, r['detail'] as String? ?? ''))
        .toList();
  }

  @override
  Future<double?> pettyCashBalance(String storeId) async {
    final r = await _db
        .from('v_petty_cash_monthly')
        .select('closing_balance')
        .eq('store_id', storeId)
        .order('period_month', ascending: false)
        .limit(1)
        .maybeSingle();
    final v = r == null ? null : toDouble(r['closing_balance']);
    RowCache.put(_ck('petty', [storeId]), {'v': v});
    return v;
  }

  // ---------------- 每日營收 ----------------
  static const _revBase = 'id, biz_date, cash, credit_card, amex, deposit, guests, '
      'drinks_revenue, food_revenue, project_amount, coffee_revenue, ramen_revenue, note, source, updated_at'
      // ops 0185：公版的店照自己的分類記（隱城、小城外那一份不讀，舊資料庫也不會壞）
      // ops 0197：差額原因、待核對（也只有公版）
      // ops 0288：退款／折讓（手記、點單跨日退款）；ops 0295：手記退款從收銀機退的現金（不讀的話打開再存會被改回 0，Codex P2）
      '${AppConfig.selfSignup ? ', lines, other_revenue, gap_reason, gap_pending, cash_counted, cash_expected, delivery_fee, refund, pos_refund, pos_refund_cash, refund_cash' : ''}';
  // 後來才加的欄位，新的在後面：ops 0370 各自費率的手續費、ops 0387 分開付先收的和點完之後進出的現金；
  // 兩家店是 ops 0388 日報表原本的數字、iCHEF 的咖啡、忘了打進 iCHEF。資料庫還沒有的就少讀那幾欄，營收照常看得到
  static const _revMore = AppConfig.selfSignup
      ? [', card_own, card_fee', ', pos_open_cash, cash_since, cash_counted_at']
      : [', report, ichef_coffee, coffee_outside'];
  static int _revLevel = _revMore.length;
  static String get _revCols => '$_revBase${_revMore.take(_revLevel).join()}';
  Future<T> _revRead<T>(Future<T> Function() read) async {
    while (true) {
      final had = _revLevel; // 這一次帶到哪幾欄：同時送出好幾個時，別的先退回來把它調低了，這個照樣要重讀（Codex P1）
      try {
        return await read();
      } on PostgrestException catch (e) {
        if (had == 0 || e.code != '42703') rethrow;
        if (_revLevel >= had) _revLevel = had - 1;
      }
    }
  }

  @override
  Future<List<RevenueEntry>> revenueEntries(String storeId, {int limit = 60}) async {
    final rows = await _revRead(() => _db
        .from('daily_revenue')
        .select(_revCols)
        .eq('store_id', storeId)
        .eq('kind', 'daily')
        .order('biz_date', ascending: false)
        .limit(limit));
    return rows.map(RevenueEntry.fromRow).toList();
  }

  @override
  Future<List<DateTime>> revenueGapPendingDays(String storeId) async {
    if (!AppConfig.selfSignup) return const [];
    final rows = await _db
        .from('daily_revenue')
        .select('biz_date')
        .eq('store_id', storeId)
        .eq('gap_pending', true)
        .order('biz_date', ascending: false)
        .limit(62);
    return [for (final r in rows) toDate(r['biz_date'])!];
  }

  @override
  Future<List<RevenueEntry>> revenueEntriesBetween(String storeId, DateTime from, DateTime to) async {
    final rows = await _revRead(() => _db
        .from('daily_revenue')
        .select(_revCols)
        .eq('store_id', storeId)
        .eq('kind', 'daily')
        .gte('biz_date', _day.format(from))
        .lte('biz_date', _day.format(to))
        .order('biz_date', ascending: false));
    return rows.map(RevenueEntry.fromRow).toList();
  }

  @override
  Future<DateTime?> firstRevenueDate(String storeId) async {
    final r = await _db
        .from('daily_revenue')
        .select('biz_date')
        .eq('store_id', storeId)
        .eq('kind', 'daily')
        .order('biz_date', ascending: true)
        .limit(1)
        .maybeSingle();
    return r == null ? null : DateTime.parse(r['biz_date'] as String);
  }

  @override
  Future<DateTime?> firstBooksMonth(String storeId) async {
    Future<DateTime?> first(String table, String col, {String? above0}) async {
      var q = _db.from(table).select(col).eq('store_id', storeId);
      if (above0 != null) q = q.gt(above0, 0);
      final r = await q.order(col, ascending: true).limit(1);
      return r.isEmpty ? null : toDate(r.first[col]);
    }

    final days = (await Future.wait([
      first('daily_revenue', 'biz_date'),
      first('purchases', 'purchase_date'),
      first('expense_items', 'period_month'),
      first('expenses', 'period_month'),
      first('payroll_entries', 'month', above0: 'gross'), // 開店前就發的薪水（Codex P2）；只是打開看過、都是 0 的不算
      recurringExpenseItems(storeId).then(RecurringExpenseItem.firstMonthOf), // 開店前就在付的房租、網路費（有寫從哪個月起的；Codex P2）
    ])).nonNulls.toList()
      ..sort();
    return days.isEmpty ? null : DateTime(days.first.year, days.first.month);
  }

  @override
  Future<RevenueEntry?> revenueEntryFor(String storeId, DateTime bizDate) async {
    // limit(1) 不用 maybeSingle：後者會把「沒有這一欄」的錯誤代碼換掉
    final r = await _revRead(() => _db
        .from('daily_revenue')
        .select(_revCols)
        .eq('store_id', storeId)
        .eq('kind', 'daily')
        .eq('biz_date', _day.format(bizDate))
        .limit(1));
    return r.isEmpty ? null : RevenueEntry.fromRow(r.first);
  }

  @override
  Future<void> deleteRevenueEntry(String storeId, String id, {String? updatedAt}) async {
    var q = _db.from('daily_revenue').delete().eq('store_id', storeId).eq('id', id);
    if (updatedAt != null) q = q.eq('updated_at', updatedAt);
    final rows = await q.select('id');
    if (rows.isEmpty) {
      if (updatedAt != null) {
        final now = await _db.from('daily_revenue').select('updated_at').eq('id', id).maybeSingle();
        if (now == null) throw const RevenueConflict(RevenueConflictKind.deleted);
        if (!sameInstant(now['updated_at'] as String?, updatedAt)) throw const RevenueConflict(RevenueConflictKind.changed);
      }
      throw Exception('message: 沒有權限刪除這一天的營收（匯入的只有老闆、店長能刪）,');
    }
  }

  /// 重新點過現金：送一個新的時間，資料庫就從現在算「點完之後」（金額打一樣的也算重新點過；ops 0387，時間用資料庫自己的）
  Map<String, dynamic> _recounted(RevenueEntry e) => e.recount && e.cashCounted != null && _revLevel >= _revMore.length
      ? {'cash_counted_at': DateTime.now().toUtc().toIso8601String()}
      : const {};

  @override
  Future<void> saveRevenueEntry(String storeId, RevenueEntry e) async {
    if (e.id == null) {
      // 新增：updated_by／updated_at 由資料庫填入；同一天只能有一筆（資料庫唯一索引擋重複）
      try {
        await _db.from('daily_revenue').insert({
          'store_id': storeId,
          'biz_date': _day.format(e.bizDate),
          'kind': 'daily',
          ...e.toValues(),
          if (AppConfig.selfSignup) ...e.gapValues(),
          ..._recounted(e),
        });
      } on PostgrestException catch (x) {
        // 打開時這天還沒有，存的時候別人已經登記了（收費前報告 資料準確性 8）
        if (x.code == '23505' && x.message.contains('daily_revenue_one_per_day')) {
          throw const RevenueConflict(RevenueConflictKind.added);
        }
        rethrow;
      }
    } else {
      // 收費前報告 資料準確性 8：帶著打開時的修改時間，資料庫只改「打開之後沒人動過」的那一筆
      // （App 每次改營收資料庫都會把 updated_at 換新，ops 0005）。舊的資料沒有修改時間就照舊不比。
      var q = _db
          .from('daily_revenue')
          .update({...e.toValues(), if (AppConfig.selfSignup) ...e.gapValues(), ..._recounted(e)})
          .eq('id', e.id!);
      final opened = e.updatedAt;
      if (opened != null) q = q.eq('updated_at', opened);
      final rows = await q.select('id');
      if (rows.isEmpty) {
        if (opened != null) {
          // 改不到：先看是不是被別人改過、刪掉了（不是的話才是沒有權限、鎖帳）
          final now = await _db.from('daily_revenue').select('updated_at').eq('id', e.id!).maybeSingle();
          if (now == null) throw const RevenueConflict(RevenueConflictKind.deleted);
          if (!sameInstant(now['updated_at'] as String?, opened)) throw const RevenueConflict(RevenueConflictKind.changed);
        }
        throw Exception('message: 沒有權限修改這天的營收（可能已月結鎖帳）,');
      }
    }
  }

  @override
  Future<DateTime?> lastExcelSync(String storeId) async {
    final r = await _db
        .from('import_batches')
        .select('imported_at')
        .eq('store_id', storeId)
        .order('imported_at', ascending: false)
        .limit(1)
        .maybeSingle();
    return r == null ? null : DateTime.tryParse(r['imported_at'] as String)?.toLocal();
  }

  @override
  Future<Set<DateTime>> ichefDays(String storeId, {int limit = 120, DateTime? from, DateTime? to}) async {
    var q = _db.from('ichef_daily').select('biz_date').eq('store_id', storeId);
    if (from != null) q = q.gte('biz_date', _day.format(from));
    if (to != null) q = q.lte('biz_date', _day.format(to));
    final rows = from != null || to != null
        ? await q.order('biz_date', ascending: false)
        : await q.order('biz_date', ascending: false).limit(limit);
    return {for (final r in rows) DateTime.parse(r['biz_date'] as String)};
  }

  @override
  Future<IchefDay?> ichefDay(String storeId, DateTime bizDate) async {
    final r = await _db
        .from('ichef_daily')
        .select('cash, drinks, food')
        .eq('store_id', storeId)
        .eq('biz_date', _day.format(bizDate))
        .maybeSingle();
    if (r == null) return null;
    return (cash: (r['cash'] as num).toDouble(), drinks: (r['drinks'] as num?)?.toDouble(), food: (r['food'] as num?)?.toDouble());
  }

  @override
  Future<List<ItemSale>> itemSales(String storeId, DateTime bizDate) async {
    Future<List<Map<String, dynamic>>> q(String cols) => _db
        .from('ichef_item_sales')
        .select(cols)
        .eq('store_id', storeId)
        .eq('biz_date', _day.format(bizDate));
    List<Map<String, dynamic>> rows;
    try {
      rows = await q('name, category, grp, qty, amount, amount_net');
    } on PostgrestException {
      rows = await q('name, category, grp, qty, amount'); // ops 0101 還沒套用：沒有含服務費金額
    }
    return _sortItems(rows.map(ItemSale.fromRow));
  }

  @override
  Future<List<ItemSale>> monthItemSales(String storeId, DateTime month) async {
    try {
      final rows = await _db
          .from('v_ichef_item_month')
          .select('name, category, grp, qty, amount, amount_net, days')
          .eq('store_id', storeId)
          .eq('period_month', _day.format(DateTime(month.year, month.month, 1)));
      return _sortItems(rows.map(ItemSale.fromRow));
    } on PostgrestException catch (e) {
      // 只有「ops 0102 還沒套用、找不到 v_ichef_item_month」當成沒有資料；其他錯誤要讓畫面顯示並可重試（審查）
      if (e.code == 'PGRST205' || e.code == '42P01') return const [];
      rethrow;
    }
  }

  static List<ItemSale> _sortItems(Iterable<ItemSale> it) => it.toList()
    ..sort((a, b) {
      final c = b.amount.compareTo(a.amount);
      return c != 0 ? c : a.name.compareTo(b.name);
    });

  // ---------------- 租金／人事成本 ----------------
  @override
  Future<FixedCosts> fixedCosts(String storeId, DateTime month) async {
    final rows = await _db
        .from('expenses')
        .select('category, amount')
        .eq('store_id', storeId)
        .eq('period_month', _day.format(DateTime(month.year, month.month, 1)))
        .inFilter('category', ['rent', 'payroll']);
    return _remember(_ck('fixed', [storeId, _mk(month)]), rows, _parseFixed);
  }

  @override
  Future<void> saveFixedCost(String storeId, DateTime month, String category, double amount) async {
    final m = _day.format(DateTime(month.year, month.month, 1));
    final existing = await _db
        .from('expenses')
        .select('id')
        .eq('store_id', storeId)
        .eq('period_month', m)
        .eq('category', category)
        .maybeSingle();
    if (existing == null) {
      await _db.from('expenses').insert({'store_id': storeId, 'period_month': m, 'category': category, 'amount': amount});
    } else {
      final rows = await _db.from('expenses').update({'amount': amount}).eq('id', existing['id']).select('id');
      if (rows.isEmpty) throw Exception('message: 沒有權限修改（可能已月結鎖帳）,');
    }
  }
  @override
  Future<void> clearFixedCost(String storeId, DateTime month, String category) async {
    await _db
        .from('expenses')
        .delete()
        .eq('store_id', storeId)
        .eq('period_month', _day.format(DateTime(month.year, month.month, 1)))
        .eq('category', category);
  }

  /// 資料庫還沒有 0142 的欄位（account_id、note）：讀寫都退回舊欄位（Codex P2）
  static bool _noPlColumns(PostgrestException e) => e.code == '42703' || e.code == 'PGRST204';
  static Map<String, dynamic> _withoutPl(Map<String, dynamic> row) => {...row}..remove('account_id')..remove('note');

  /// 確認資料庫有 0207 才開放「打平怎麼算」：讀到之前一律當作還沒有（審查 P2：舊資料庫上選了會悄悄不見）
  @override
  bool breakevenKindReady = false;

  /// 確認資料庫有 0262 才開放「列入待匯款」
  @override
  bool payableKindReady = false;

  /// 確認資料庫有 0263 才放其他支出的「匯款日」
  @override
  bool payableDayReady = false;
  @override
  bool payableMonthReady = false;

  /// 確認資料庫有 0366 才放支出的「有進項發票」
  @override
  bool expenseInvoiceReady = false;

  @override
  Future<List<ExpenseItem>> expenseItems(String storeId, DateTime month) async {
    Future<List<Map<String, dynamic>>> q(String cols) => _db
        .from('expense_items')
        .select(cols)
        .eq('store_id', storeId)
        .eq('period_month', _day.format(DateTime(month.year, month.month, 1)))
        .order('created_at', ascending: true);
    // 資料庫還沒有 0263（匯款日）、0262（列入待匯款）、0207（打平怎麼算）或 0142（科目、備註）：一層一層退回舊欄位
    const layers = [
      'id, updated_at, name, category, amount, account_id, note, breakeven_kind, payable_kind, payable_day, payable_this_month, input_invoice',
      'id, updated_at, name, category, amount, account_id, note, breakeven_kind, payable_kind, payable_day, payable_this_month',
      'id, updated_at, name, category, amount, account_id, note, breakeven_kind, payable_kind, payable_day',
      'id, updated_at, name, category, amount, account_id, note, breakeven_kind, payable_kind',
      'id, updated_at, name, category, amount, account_id, note, breakeven_kind',
      'id, updated_at, name, category, amount, account_id, note',
      'id, updated_at, name, category, amount',
    ];
    late List<Map<String, dynamic>> rows;
    for (var i = 0;; i++) {
      try {
        rows = await q(layers[i]);
        expenseInvoiceReady = i == 0;
        payableMonthReady = i <= 1;
        payableDayReady = i <= 2;
        payableKindReady = i <= 3;
        breakevenKindReady = i <= 4;
        break;
      } on PostgrestException catch (e) {
        if (!_noPlColumns(e) || i == layers.length - 1) rethrow;
      }
    }
    return _remember(_ck('items', [storeId, _mk(month)]), rows, (raw) => _rows(raw).map(ExpenseItem.fromRow).toList());
  }

  @override
  Future<void> saveExpenseItem(String storeId, DateTime month, ExpenseItem item,
      {bool isNew = false, bool withKind = true, bool withPayable = false, bool withPayableDay = false, bool withInvoice = false}) async {
    final row = {
      'name': item.name.trim(),
      'category': item.category,
      'amount': item.amount,
      'account_id': item.accountId,
      'note': (item.note ?? '').trim().isEmpty ? null : item.note!.trim(),
      // 表單上沒出現這一欄（開的時候還沒確認資料庫有 0207）就不寫，不把補標過的蓋回一般（審查 P2）
      if (withKind) 'breakeven_kind': item.breakevenKind,
      // 表單上有出現「列入待匯款」才寫（ops 0262）
      if (withPayable) 'payable_kind': item.payableKind,
      // 匯款日（ops 0263）：表單上有出現而且改了才寫；不列入就清掉
      if (withPayableDay) 'payable_day': item.payableKind == null ? null : item.payableDay,
      // 同一個月就要付（ops 0364）：跟匯款日一起選的，一起寫；資料庫還沒有就不寫
      if (withPayableDay && payableMonthReady) 'payable_this_month': item.payableKind != null && item.payableThisMonth,
      // 有進項發票（ops 0366）：表單上有出現才寫
      if (withInvoice) 'input_invoice': item.inputInvoice,
    };
    Future<void> write(Map<String, dynamic> row) async {
      if (isNew) {
        await _db.from('expense_items').insert({
          ...row,
          'store_id': storeId,
          'period_month': _day.format(DateTime(month.year, month.month, 1)),
        });
      } else {
        // 帶讀到時的修改時間：打開之後別人改過就不存（GPT CR-AC-04）
        var q = _db.from('expense_items').update(row).eq('id', item.id);
        if (item.updatedAt != null) q = q.eq('updated_at', item.updatedAt!);
        final r = await q.select('id');
        if (r.isEmpty) {
          if (item.updatedAt != null) {
            final now = await _db.from('expense_items').select('updated_at').eq('id', item.id).maybeSingle();
            if (now == null) throw const StaleWrite('你打開之後，這筆支出被刪掉了');
            if (!sameInstant(now['updated_at'] as String?, item.updatedAt!)) {
              throw const StaleWrite('你打開之後，這筆支出被改過了。為了不蓋掉別人的數字，這次沒有存');
            }
          }
          throw Exception('message: 沒有權限修改（只有老闆可以）,');
        }
      }
    }

    try {
      await write(row);
    } on PostgrestException catch (e) {
      if (!_noPlColumns(e)) rethrow;
      if (row.containsKey('payable_day')) {
        payableDayReady = false;
        throw Exception('message: 資料庫還沒更新，「匯款日」存不進去，請重新整理再試,');
      }
      if (row.containsKey('payable_kind')) {
        payableKindReady = false;
        // 選了列入待匯款卻存不進去：講清楚，不悄悄拿掉
        if (item.payableKind != null) throw Exception('message: 資料庫還沒更新，「列入待匯款」存不進去，請改回「不列入」再存,');
        row.remove('payable_kind');
        try {
          await write(row);
          return;
        } on PostgrestException catch (e2) {
          if (!_noPlColumns(e2)) rethrow;
        }
      }
      if (row.containsKey('breakeven_kind')) {
        breakevenKindReady = false;
        // 選了一般以外的：存不進去就講清楚，不悄悄拿掉（審查 P2）
        if (item.breakevenKind != 'normal') throw Exception('message: 資料庫還沒更新，「打平怎麼算」存不進去，請改回「一般」再存,');
      }
      final noKind = {...row}..remove('breakeven_kind');
      try {
        await write(noKind);
      } on PostgrestException catch (e) {
        if (!_noPlColumns(e)) rethrow;
        await write(_withoutPl(noKind));
      }
    }
  }

  @override
  Future<void> deleteExpenseItem(String itemId) async {
    final r = await _db.from('expense_items').delete().eq('id', itemId).select('id');
    if (r.isEmpty) throw Exception('message: 沒有權限刪除（只有老闆可以）,');
  }

  // ---------------- 0076 廠商資料 ----------------
  @override
  Future<List<VendorContact>> vendorContacts(String storeId) async {
    final rows = await _db
        .from('vendor_contacts')
        .select() // 全部欄位：資料庫還沒有每月結到幾號（ops 0370）也讀得到
        .eq('store_id', storeId)
        .order('kind', ascending: true)
        .order('sort_order', ascending: true)
        .order('name', ascending: true);
    return rows.map(VendorContact.fromRow).toList();
  }

  @override
  Future<VendorContact> saveVendorContact(String storeId, VendorContact v) async {
    if (v.id == null) {
      final r = await _db.from('vendor_contacts').insert({...v.toRow(), 'store_id': storeId}).select();
      return VendorContact.fromRow(r.first);
    }
    var q = _db.from('vendor_contacts').update(v.toRow()).eq('id', v.id!);
    if (v.updatedAt != null) q = q.eq('updated_at', v.updatedAt!);
    final r = await q.select();
    if (r.isNotEmpty) return VendorContact.fromRow(r.first);
    if (!await _vendorSame(v)) throw const StaleWrite(vendorGoneText);
    throw Exception('message: 沒有權限修改（只有老闆、店長可以）,');
  }

  /// 廠商資料改不到、刪不到：被別人改過了就丟 [StaleWrite]；已經不在了回 false
  Future<bool> _vendorSame(VendorContact v) async {
    if (v.updatedAt == null) return true;
    final now = await _db.from('vendor_contacts').select('updated_at').eq('id', v.id!).maybeSingle();
    if (now == null) return false;
    if (!sameInstant(now['updated_at'] as String?, v.updatedAt!)) throw const StaleWrite(vendorStaleText);
    return true;
  }

  @override
  Future<void> deleteVendorContact(VendorContact v) async {
    var q = _db.from('vendor_contacts').delete().eq('id', v.id!);
    if (v.updatedAt != null) q = q.eq('updated_at', v.updatedAt!);
    final r = await q.select('id');
    if (r.isNotEmpty || !await _vendorSame(v)) return; // 別支手機已經刪掉了：一樣是刪掉
    throw Exception('message: 沒有權限刪除（只有老闆、店長可以）,');
  }

  // ---------------- 0166 廠商名稱設定 ----------------
  @override
  Future<List<VendorRule>> vendorRules(String storeId) async {
    final rows = await _db
        .from('vendor_name_rules')
        .select('id, kind, category_code, name, target, sort_order, created_by')
        .eq('store_id', storeId)
        .order('kind', ascending: true)
        .order('sort_order', ascending: true);
    return rows.map(VendorRule.fromRow).toList();
  }

  @override
  Future<void> saveVendorRule(String storeId, VendorRule rule) async {
    if (rule.id == null) {
      await _db.from('vendor_name_rules').insert({...rule.toRow(), 'store_id': storeId});
    } else {
      final r = await _db.from('vendor_name_rules').update(rule.toRow()).eq('id', rule.id!).select('id');
      if (r.isEmpty) throw Exception('message: 沒有權限修改（只有老闆、店長可以）,');
    }
  }

  @override
  Future<void> deleteVendorRule(String id) async {
    final r = await _db.from('vendor_name_rules').delete().eq('id', id).select('id');
    if (r.isEmpty) throw Exception('message: 沒有權限刪除（只有老闆、店長可以）,');
  }

  // ---------------- 0039 刷卡手續費率 ----------------
  @override
  Future<double> cardFeeRate(String storeId) async {
    final r = await _db.from('store_settings').select('card_fee_rate').eq('store_id', storeId).maybeSingle();
    final rate = r == null ? 0.02 : toDouble(r['card_fee_rate']);
    RowCache.put(_ck('cardfee', [storeId]), {'v': rate});
    return rate;
  }

  // ---------------- 0195 營業稅預估 ----------------
  @override
  Future<SalesTaxMode?> salesTaxMode(String storeId) async {
    try {
      final r = await _db.from('store_settings').select('sales_tax_mode').eq('store_id', storeId).maybeSingle();
      return SalesTaxMode.of(r?['sales_tax_mode'] as String?);
    } catch (_) {
      return null; // 資料庫還沒有 0195
    }
  }

  @override
  Future<void> saveSalesTaxMode(String storeId, SalesTaxMode? mode) async {
    await _db.from('store_settings').upsert({'store_id': storeId, 'sales_tax_mode': mode?.key}, onConflict: 'store_id');
  }

  // ---------------- 0288 每月費率、課稅方式、進項發票 ----------------
  static PlMonthSettings _plMonthOf(Map r) => PlMonthSettings(
        month: DateTime.parse(r['period_month'] as String),
        cardFeeRate: r['card_fee_rate'] == null ? 0.02 : toDouble(r['card_fee_rate']),
        taxMode: SalesTaxMode.of(r['sales_tax_mode'] as String?),
        inputInvoiceAmount: toDouble(r['input_invoice_amount']),
        inputTax: toDouble(r['input_tax']),
      );

  @override
  PlMonthSettings? peekPlMonthSettings(String storeId, DateTime month) => !AppConfig.selfSignup
      ? null
      : _peek(_ck('plmonth', [storeId, _mk(DateTime(month.year, month.month))]), (raw) => _plMonthOf(raw as Map));

  @override
  Future<Map<DateTime, PlMonthSettings>?> plMonthSettings(String storeId, List<DateTime> months) async {
    if (!AppConfig.selfSignup || months.isEmpty) return null;
    final ms = {for (final m in months) DateTime(m.year, m.month, 1)}.toList()..sort();
    try {
      final rows = _rpcRows(await _db.rpc('pl_month_settings',
          params: {'p_store': storeId, 'p_months': [for (final m in ms) _day.format(m)]}));
      final out = <DateTime, PlMonthSettings>{};
      for (final r in rows) {
        final m = _plMonthOf(r);
        out[m.month] = m;
        // 記下來：離線打開看過的月份，還是用那個月自己的費率算（Codex P2）
        RowCache.put(_ck('plmonth', [storeId, _mk(m.month)]), r);
      }
      return out;
    } catch (_) {
      return null; // 資料庫還沒有 0288、或不是老闆：照現在的設定算（跟以前一樣）
    }
  }

  @override
  Future<void> setCardFeeRateFrom(String storeId, double rate, DateTime? from) async {
    if (!AppConfig.selfSignup) return saveCardFeeRate(storeId, rate);
    try {
      await _db.rpc('store_rate_set', params: {
        'p_store': storeId,
        'p_field': 'card_fee_rate',
        'p_from': from == null ? null : _day.format(DateTime(from.year, from.month, 1)),
        'p_card_fee_rate': rate,
      });
    } on PostgrestException catch (e) {
      if (!_missingFn(e)) rethrow;
      await saveCardFeeRate(storeId, rate); // 資料庫還沒有 0288
    }
    RowCache.put(_ck('cardfee', [storeId]), {'v': rate});
  }

  @override
  Future<void> setSalesTaxModeFrom(String storeId, SalesTaxMode? mode, DateTime? from) async {
    if (!AppConfig.selfSignup) return saveSalesTaxMode(storeId, mode);
    try {
      await _db.rpc('store_rate_set', params: {
        'p_store': storeId,
        'p_field': 'sales_tax_mode',
        'p_from': from == null ? null : _day.format(DateTime(from.year, from.month, 1)),
        'p_sales_tax_mode': mode?.key,
      });
    } on PostgrestException catch (e) {
      if (!_missingFn(e)) rethrow;
      await saveSalesTaxMode(storeId, mode);
    }
  }

  @override
  Future<bool?> purchaseInputInvoice(String purchaseId) async {
    if (!AppConfig.selfSignup) return null;
    try {
      final r = await _db.from('purchase_input_invoices').select('purchase_id').eq('purchase_id', purchaseId).maybeSingle();
      return r != null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Map<String, bool>> inputInvoiceByVendor(String storeId) async {
    if (!AppConfig.selfSignup) return const {};
    try {
      final rows = await _db
          .from('purchases')
          .select('vendor_name, suppliers!purchases_supplier_same_store(name), '
              'purchase_input_invoices!purchase_input_invoices_store_id_purchase_id_fkey(purchase_id)')
          .eq('store_id', storeId)
          .isFilter('superseded_by', null)
          .order('created_at', ascending: false)
          .limit(300);
      final out = <String, bool>{};
      for (final r in rows) {
        final sup = r['suppliers'];
        final name = ((sup is Map ? sup['name'] : null) ?? r['vendor_name'] ?? '').toString().trim();
        if (name.isEmpty || out.containsKey(name)) continue; // 只看每個廠商最近一筆
        final inv = r['purchase_input_invoices'];
        out[name] = inv is Map || (inv is List && inv.isNotEmpty);
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<void> setPurchaseInputInvoice(String purchaseId, bool on) async {
    await _db.rpc('purchase_input_invoice_set', params: {'p_purchase': purchaseId, 'p_on': on});
  }

  /// 確認資料庫有 0366 才放「零用金」「員工先墊」
  @override
  bool cashSourcesReady = false;

  static CashSource _cashSourceOf(Map r) => CashSource(CashFrom.of(r['source']),
      personId: r['person_id'] as String?, person: r['person_name'] as String?, repaidOn: toDate(r['repaid_on']));

  @override
  Future<CashSource?> purchaseCashSource(String? purchaseId) async {
    if (!AppConfig.selfSignup) return null;
    try {
      const cols = 'purchase_id, source, person_id, person_name, repaid_on';
      try {
        final q = _db.from('purchase_cash_sources').select(cols);
        final r = await (purchaseId == null ? q : q.eq('purchase_id', purchaseId)).limit(1);
        cashSourcesReady = true;
        if (purchaseId != null && r.isNotEmpty) return _cashSourceOf(r.first);
      } on PostgrestException catch (e) {
        if (!_missingTable(e)) rethrow;
        cashSourcesReady = false; // 資料庫還沒有 0366：只有收銀機
      }
      final q = _db.from('purchase_drawer_cash').select('purchase_id');
      final r = await (purchaseId == null ? q : q.eq('purchase_id', purchaseId)).limit(1);
      return CashSource(purchaseId != null && r.isNotEmpty ? CashFrom.drawer : CashFrom.other);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Map<String, CashSource>?> purchaseCashSources(String storeId, List<String> purchaseIds) async {
    if (!AppConfig.selfSignup || purchaseIds.isEmpty) return const {};
    final out = <String, CashSource>{};
    try {
      // 編號放在網址裡，一次不能太多
      for (var i = 0; i < purchaseIds.length; i += 80) {
        final rows = await _db
            .from('purchase_cash_sources')
            .select('purchase_id, source, person_id, person_name, repaid_on')
            .eq('store_id', storeId)
            .inFilter('purchase_id', purchaseIds.sublist(i, i + 80 > purchaseIds.length ? purchaseIds.length : i + 80));
        for (final r in rows) {
          out[r['purchase_id'] as String] = _cashSourceOf(r);
        }
      }
    } catch (_) {
      return null; // 只是清單上的小字，讀不到不擋
    }
    return out;
  }

  @override
  Future<List<StaffAdvance>?> staffAdvances(String storeId) async {
    if (!AppConfig.selfSignup) return null;
    try {
      return [
        for (final r in _rpcRows(await _db.rpc('staff_advances', params: {'p_store': storeId})))
          StaffAdvance(
            purchaseId: r['purchase_id'] as String,
            personId: r['person_id'] as String?,
            person: r['person_name'] as String? ?? '',
            date: toDate(r['purchase_date'])!,
            amount: toDouble(r['amount']),
            title: r['title'] as String? ?? '',
            category: r['category_code'] as String?,
            repaidOn: toDate(r['repaid_on']),
            repaidFrom: r['repaid_from'] == null ? null : CashFrom.of(r['repaid_from']),
            repaidBy: r['repaid_by'] as String?,
            version: r['version'] as String? ?? '',
          ),
      ];
    } on PostgrestException catch (e) {
      if (!_missingFn(e)) rethrow;
      return null;
    }
  }

  /// 剛剛被別人改過（XX_STALE）就丟 [StaleWrite]，畫面重讀
  Future<T> _stale<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on PostgrestException catch (e) {
      if (staleWriteOf(e) case final s?) throw s;
      rethrow;
    }
  }

  @override
  Future<void> repayAdvances(String storeId, List<StaffAdvance> rows, CashFrom from) => _stale(() async {
        await _db.rpc('staff_advances_repay', params: {
          'p_store': storeId,
          'p_purchases': [for (final x in rows) x.purchaseId],
          'p_from': from.key,
          'p_versions': [for (final x in rows) x.version],
        });
      });

  @override
  Future<void> reopenAdvance(StaffAdvance seen) => _stale(() async {
        await _db.rpc('staff_advance_reopen', params: {'p_purchase': seen.purchaseId, 'p_version': seen.version});
      });

  @override
  Future<PettyCash?> pettyCash(String storeId, {DateTime? from}) async {
    if (!AppConfig.selfSignup) return null;
    try {
      return PettyCash.fromJson(await _db.rpc('petty_cash', params: {'p_store': storeId, if (from != null) 'p_from': _day.format(from)}) as Map);
    } on PostgrestException catch (e) {
      if (!_missingFn(e)) rethrow;
      return null;
    }
  }

  @override
  Future<void> addPettyCash(String storeId, String requestId, DateTime day, double amount, {bool fromDrawer = false, String? note}) =>
      _stale(() async {
        await _db.rpc('petty_cash_add', params: {
          'p_store': storeId,
          'p_request': requestId,
          'p_day': _day.format(day),
          'p_amount': amount,
          'p_from_drawer': fromDrawer,
          'p_note': note,
        });
      });

  @override
  Future<void> countPettyCash(String storeId, String requestId, double counted, double expect, {String? note}) => _stale(() async {
        await _db.rpc('petty_cash_count',
            params: {'p_store': storeId, 'p_request': requestId, 'p_counted': counted, 'p_expect': expect, 'p_note': note});
      });

  @override
  Future<void> deletePettyRow(String storeId, String id) => _stale(() async {
        await _db.rpc('petty_cash_delete', params: {'p_store': storeId, 'p_id': id});
      });

  // ---------------- 0366 這個月做完了，鎖起來 ----------------
  static Map<DateTime, MonthLock> _locksOf(dynamic raw) => {
        for (final r in _rows(raw))
          toDate(r['month'])!: MonthLock(toDate(r['month'])!,
              by: r['locked_by'] as String? ?? '', at: toDate(r['locked_at'])?.toLocal(), atRaw: r['locked_at'] as String?),
      };

  @override
  Future<Map<DateTime, MonthLock>?> monthLocks(String storeId) async {
    try {
      final rows = _rpcRows(await _db.rpc('month_locks', params: {'p_store': storeId}));
      final Map<DateTime, MonthLock> locks = _remember(_ck('locks', [storeId]), rows, _locksOf);
      return locks;
    } on PostgrestException catch (e) {
      if (_missingFn(e) || e.code == '42501') return null; // 資料庫還沒更新、兼職看不到帳
      rethrow;
    }
  }

  @override
  Map<DateTime, MonthLock>? peekMonthLocks(String storeId) => _peek(_ck('locks', [storeId]), _locksOf);

  @override
  Future<void> setMonthLock(String storeId, DateTime month, bool on, {MonthLock? seen}) async {
    try {
      await _db.rpc('month_lock_set', params: {
        'p_store': storeId,
        'p_month': _day.format(DateTime(month.year, month.month)),
        'p_on': on,
        if (!on) 'p_seen': seen?.atRaw,
      });
    } catch (e) {
      throw staleWriteOf(e) ?? e;
    }
  }

  @override
  Future<Map<DateTime, DrawerOut>> drawerCashDays(String storeId, DateTime from, DateTime to) async {
    if (!AppConfig.selfSignup) return const {};
    final params = {'p_store': storeId, 'p_from': _day.format(from), 'p_to': _day.format(to)};
    int n(Map r) => (r['n'] as num?)?.toInt() ?? 0;
    try {
      // 分開寫是買東西、還員工代墊、還是放進零用金（ops 0366）
      final out = <DateTime, DrawerOut>{};
      for (final r in _rpcRows(await _db.rpc('drawer_cash_detail', params: params))) {
        final d = toDate(r['biz_date'])!, was = out[d];
        out[d] = (
          amount: (was?.amount ?? 0) + toDouble(r['amount']),
          count: (was?.count ?? 0) + n(r),
          parts: [...?was?.parts, (what: r['what'] as String, amount: toDouble(r['amount']), count: n(r))],
        );
      }
      return out;
    } on PostgrestException catch (e) {
      if (!_missingFn(e)) rethrow;
    }
    try {
      final rows = _rpcRows(await _db.rpc('drawer_cash_days', params: params));
      return {
        for (final r in rows) toDate(r['biz_date'])!: (amount: toDouble(r['amount']), count: n(r), parts: const []),
      };
    } on PostgrestException catch (e) {
      if (!_missingFn(e)) rethrow;
      return const {}; // 資料庫還沒有 0361：沒有人勾過
    }
  }

  // ---------------- 0206 總覽本月營收圖的打平、目標線 ----------------
  @override
  Future<BreakevenLines?> breakevenLines(String storeId) async {
    final List rows;
    try {
      rows = await _db.rpc('breakeven_lines', params: {'p_store': storeId}) as List;
    } on PostgrestException catch (e) {
      if (!_missingFn(e)) rethrow;
      return null; // 資料庫還沒有 0206
    }
    final r = rows.isEmpty ? null : rows.first as Map;
    RowCache.put(_ck('breakeven', [storeId]), {'b': r?['breakeven_revenue'], 't': r?['target_revenue']});
    return _breakevenOf(r?['breakeven_revenue'], r?['target_revenue']);
  }

  static BreakevenLines _breakevenOf(Object? b, Object? t) =>
      (breakeven: b == null ? null : toDouble(b), target: t == null ? null : toDouble(t));

  @override
  BreakevenLines? peekBreakevenLines(String storeId) =>
      _peek(_ck('breakeven', [storeId]), (raw) => _breakevenOf((raw as Map)['b'], raw['t']));

  @override
  Future<void> saveBreakevenLines(String storeId, BreakevenLines lines) async {
    await _db.rpc('breakeven_lines_set',
        params: {'p_store': storeId, 'p_breakeven': lines.breakeven?.round(), 'p_target': lines.target?.round()});
    RowCache.put(_ck('breakeven', [storeId]), {'b': lines.breakeven?.round(), 't': lines.target?.round()});
  }

  @override
  Future<void> saveBreakevenTarget(String storeId, double? target) async {
    await _db.rpc('breakeven_target_set', params: {'p_store': storeId, 'p_target': target?.round()});
    // 打平照快取裡的（店長本來就是 null）；畫面存完會重新讀
    final old = peekBreakevenLines(storeId);
    RowCache.put(_ck('breakeven', [storeId]), {'b': old?.breakeven?.round(), 't': target?.round()});
  }

  @override
  Future<(double, DateTime)?> latestRent(String storeId, DateTime month) async {
    final r = await _db
        .from('expenses')
        .select('amount, period_month')
        .eq('store_id', storeId)
        .eq('category', 'rent')
        .lte('period_month', _day.format(DateTime(month.year, month.month, 1)))
        .order('period_month', ascending: false)
        .limit(1)
        .maybeSingle();
    return _remember(_ck('latestrent', [storeId, _mk(month)]), {'r': r}, _parseLatestRent).$1;
  }

  static ((double, DateTime)?,) _parseLatestRent(dynamic raw) {
    final r = (raw as Map)['r'] as Map?;
    final a = r?['amount'], m = DateTime.tryParse('${r?['period_month']}');
    return (a is num && m != null ? (a.toDouble(), DateTime(m.year, m.month)) : null,);
  }

  @override
  ((double, DateTime)?,)? peekLatestRent(String storeId, DateTime month) =>
      _peek(_ck('latestrent', [storeId, _mk(month)]), _parseLatestRent);

  // ---------------- 0173 租金基底照酒吧營收自動算 ----------------
  @override
  Future<(double, DateTime)?> rentBarRate(String storeId) async {
    final Map<String, dynamic>? r;
    try {
      r = await _db
          .from('store_settings')
          .select('rent_base_bar_rate, rent_base_bar_from')
          .eq('store_id', storeId)
          .maybeSingle();
    } on PostgrestException catch (e) {
      // 資料庫還沒有這兩欄（還沒套用 0173）＝沒設，也記進快取，離線時總覽照樣能先顯示
      if (e.code != '42703') rethrow;
      RowCache.put(_ck('rentbar', [storeId]), {'r': null, 'f': null});
      return null;
    }
    final rate = r?['rent_base_bar_rate'], from = r?['rent_base_bar_from'];
    RowCache.put(_ck('rentbar', [storeId]), {'r': rate, 'f': from});
    if (rate == null || from == null) return null;
    return (toDouble(rate), DateTime.parse(from as String));
  }

  @override
  Future<List<PlAccount>> plAccounts(String storeId) async {
    try {
      final rows = await _db
          .from('pl_accounts')
          .select('id, name, category, auto_kind, sort_order, active')
          .eq('store_id', storeId)
          .order('sort_order', ascending: true);
      return rows.map(PlAccount.fromRow).toList();
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST205' || e.code == '42P01') return const []; // 資料庫還沒有科目表（0142 之前）
      rethrow;
    }
  }

  @override
  Future<String?> plTitle(String storeId) async {
    try {
      final r = await _db.from('store_settings').select('pl_title').eq('store_id', storeId).maybeSingle();
      final t = (r?['pl_title'] as String?)?.trim();
      return t == null || t.isEmpty ? null : t;
    } on PostgrestException catch (e) {
      if (e.code == '42703') return null;
      rethrow;
    }
  }

  // ---------------- 0169 損益設定（只有公版、只有老闆）----------------
  @override
  Future<List<PlTemplate>> plTemplates() async {
    final r = await _db.rpc('pl_template_list');
    return [for (final x in (r as List? ?? const [])) PlTemplate.fromJson(x as Map<String, dynamic>)];
  }

  @override
  Future<int> applyPlTemplate(String storeId, String kind) async =>
      ((await _db.rpc('pl_apply_template', params: {'p_store': storeId, 'p_kind': kind})) as num?)?.toInt() ?? 0;

  @override
  Future<void> savePlAccount(String storeId, PlAccount account, {bool isNew = false}) async {
    final row = {
      'name': account.name.trim(),
      'category': account.category,
      'auto_kind': account.autoKind,
      'sort_order': account.sortOrder,
      'active': account.active,
    };
    if (isNew) {
      await _db.from('pl_accounts').insert({...row, 'store_id': storeId});
    } else {
      final r = await _db.from('pl_accounts').update(row).eq('id', account.id).eq('store_id', storeId).select('id');
      if (r.isEmpty) throw Exception('message: 沒有權限修改（只有老闆可以）,');
    }
  }

  @override
  Future<void> savePlTitle(String storeId, String? title) async {
    final t = (title ?? '').trim();
    await _db
        .from('store_settings')
        .upsert({'store_id': storeId, 'pl_title': t.isEmpty ? null : t}, onConflict: 'store_id');
  }

  @override
  Future<void> saveCardFeeRate(String storeId, double rate) async {
    await _db.from('store_settings').upsert({'store_id': storeId, 'card_fee_rate': rate}, onConflict: 'store_id');
  }

  // ---------------- 0039 每月固定支出 ----------------
  @override
  Future<List<RecurringExpenseItem>> recurringExpenseItems(String storeId) async {
    Future<List<Map<String, dynamic>>> q(String cols) =>
        _db.from('recurring_expense_items').select(cols).eq('store_id', storeId).eq('active', true).order('created_at', ascending: true);
    // 資料庫還沒有 0366（進項發票）、0263（匯款日）、0262（列入待匯款）或 0142（科目、備註）：一層一層退回舊欄位
    const layers = [
      'id, name, category, amount, account_id, note, payable_kind, payable_months, payable_day, input_invoice_months, '
          'recurring_expense_amounts(from_month, amount)',
      'id, name, category, amount, account_id, note, payable_kind, payable_months, payable_day, '
          'recurring_expense_amounts(from_month, amount)',
      'id, name, category, amount, account_id, note, payable_kind, payable_months, recurring_expense_amounts(from_month, amount)',
      'id, name, category, amount, account_id, note, recurring_expense_amounts(from_month, amount)',
      'id, name, category, amount, recurring_expense_amounts(from_month, amount)',
    ];
    late List<Map<String, dynamic>> rows;
    for (var i = 0;; i++) {
      try {
        rows = await q(layers[i]);
        payableDayReady = i <= 1;
        break;
      } on PostgrestException catch (e) {
        if (!_noPlColumns(e) || i == layers.length - 1) rethrow;
      }
    }
    return _remember(_ck('recurring', [storeId]), rows, (raw) => _rows(raw).map(RecurringExpenseItem.fromRow).toList());
  }

  @override
  Future<void> saveRecurringExpenseItem(String storeId, RecurringExpenseItem item, {bool isNew = false, DateTime? fromMonth}) async {
    final start = isNew && fromMonth != null && item.amount != 0;
    final row = {
      'name': item.name.trim(),
      'category': item.category,
      'amount': start ? 0 : item.amount,
      'account_id': item.accountId,
      'note': (item.note ?? '').trim().isEmpty ? null : item.note!.trim(),
    };
    // ops 0262：新增時勾了列入待匯款，從開始算的那個月起每個月列；之後改要走 setRecurringPayable（只有老闆）
    final payable = isNew && item.payableKind != null
        ? {
            'payable_kind': item.payableKind,
            'payable_months': (fromMonth == null
                    ? PayableMonths.all
                    : PayableMonths([(DateTime(fromMonth.year, fromMonth.month), null)]))
                .toPg(),
            // ops 0263：匯款日（沒填＝照待匯款設定）
            if (item.payableDay != null) 'payable_day': item.payableDay,
          }
        : const <String, dynamic>{};
    // ops 0366：新增時勾了有進項發票，從開始算的那個月起
    final invoice = {if (isNew && item.invoiceMonths != null) 'input_invoice_months': item.invoiceMonths!.toPg()};
    Future<void> write(Map<String, dynamic> row) async {
      if (isNew) {
        final r = await _db.from('recurring_expense_items').insert({...row, ...payable, ...invoice, 'store_id': storeId}).select('id').single();
        if (start) await setRecurringAmountFrom(r['id'] as String, fromMonth, item.amount);
      } else {
        final r = await _db.from('recurring_expense_items').update(row).eq('id', item.id).select('id');
        if (r.isEmpty) throw Exception('message: 沒有權限修改（只有老闆可以）,');
      }
    }

    try {
      await write(row);
    } on PostgrestException catch (e) {
      if (!_noPlColumns(e)) rethrow;
      await write(_withoutPl(row));
    }
  }

  @override
  Future<void> deleteRecurringExpenseItem(String itemId) async {
    final r = await _db.from('recurring_expense_items').delete().eq('id', itemId).select('id');
    if (r.isEmpty) throw Exception('message: 沒有權限刪除（只有老闆可以）,');
  }

  @override
  Future<void> setRecurringAmountFrom(String itemId, DateTime month, double amount, {double? was}) async {
    final m = DateTime(month.year, month.month), from = _day.format(m);
    final row = {'item_id': itemId, 'from_month': from, 'amount': amount};
    if (was == null) {
      await _db.from('recurring_expense_amounts').upsert(row, onConflict: 'item_id,from_month');
      return;
    }
    final now = await _db
        .from('recurring_expense_items')
        .select('id, name, category, amount, recurring_expense_amounts(from_month, amount)')
        .eq('id', itemId)
        .maybeSingle();
    if (now == null) throw const StaleWrite(recurringGoneText);
    final cur = RecurringExpenseItem.fromRow(now);
    if (cur.amountFor(m) != was) throw const StaleWrite(recurringStaleText);
    // 看完到寫入中間又有人改同一個月：那個月已經有一列就照剛看到的金額比對，沒有就新增、撞到同一個月＝被改過
    final seen = cur.amountsFrom[m];
    if (seen == null) {
      try {
        await _db.from('recurring_expense_amounts').insert(row);
      } on PostgrestException catch (e) {
        if (e.code == '23505') throw const StaleWrite(recurringStaleText);
        rethrow;
      }
      return;
    }
    final r = await _db
        .from('recurring_expense_amounts')
        .update({'amount': amount})
        .eq('item_id', itemId)
        .eq('from_month', from)
        .eq('amount', seen)
        .select('item_id');
    if (r.isEmpty) throw const StaleWrite(recurringStaleText);
  }

  @override
  Future<void> setRecurringPayableDay(String itemId, int? day) async {
    final r = await _db.from('recurring_expense_items').update({'payable_day': day}).eq('id', itemId).select('id');
    if (r.isEmpty) throw Exception('message: 沒有權限修改（只有老闆可以）,');
  }

  @override
  Future<void> setRecurringInvoice(String storeId, RecurringExpenseItem seen, bool on, DateTime month) async {
    try {
      await _db.rpc('recurring_invoice_set', params: {
        'p_store': storeId,
        'p_id': seen.id,
        'p_on': on,
        'p_month': _day.format(DateTime(month.year, month.month)),
        'p_seen': seen.invoiceMonths?.toPg(),
      });
    } on PostgrestException catch (e) {
      throw staleWriteOf(e) ?? e;
    }
  }

  @override
  Future<void> setRecurringPayable(String storeId, String itemId, String? kind, DateTime month) async {
    await _db.rpc('recurring_payable_set', params: {
      'p_store': storeId,
      'p_id': itemId,
      'p_kind': kind,
      'p_month': _day.format(DateTime(month.year, month.month)),
    });
  }


  // ---------------- 進貨 ----------------
  @override
  Future<DateTime> businessDate(String storeId) async {
    final r = await _db.rpc('business_date', params: {'p_store': storeId});
    // 讀不到（舊資料庫兼職原始身分拿不到）照這家店的換日時間算，不用手機的日曆日（GPT CR-AC-24：凌晨記進貨跨月記錯）
    return toDate(r) ?? bizToday();
  }

  @override
  Future<List<CostCategory>> costCategories() async {
    const cols = 'code, name, store_name, cost_group, in_misc_rate, selectable, display_as';
    List<Map<String, dynamic>> rows;
    try {
      // ops 0165：類別跟著店（多讀 store_id）；資料庫還沒更新時退回舊的欄位
      rows = await _db.from('cost_categories').select('$cols, store_id').order('sort_order', ascending: true);
    } on PostgrestException catch (e) {
      if (e.code != '42703' && !e.message.contains('store_id')) rethrow;
      rows = await _db.from('cost_categories').select(cols).order('sort_order', ascending: true);
    }
    final list = rows
        .map((r) => CostCategory.full(r['code'] as String, r['name'] as String, r['store_name'] as String?,
            costGroup: r['cost_group'] as String? ?? 'other', inMiscRate: r['in_misc_rate'] as bool? ?? false,
            selectable: r['selectable'] as bool? ?? true, displayAs: r['display_as'] as String?,
            storeId: r['store_id'] as String?))
        .toList();
    // 老闆指定的順序優先（List.sort 不穩定，所以用原本位置當第二排序）
    final pos = {for (final (i, c) in list.indexed) c.code: i};
    int rank(CostCategory c) {
      final i = AppConfig.categoryOrder.indexOf(c.code);
      return i < 0 ? 1000 + pos[c.code]! : i;
    }
    list.sort((a, b) => rank(a).compareTo(rank(b)));
    return list;
  }

  @override
  Future<String> saveCostCategory(String storeId,
      {String? code, required String name, required String costGroup, required bool inMiscRate, bool selectable = true}) async {
    final r = await _db.rpc('cost_category_save', params: {
      'p_store': storeId,
      'p_code': code,
      'p_name': name,
      'p_cost_group': costGroup,
      'p_in_misc_rate': inMiscRate,
      'p_selectable': selectable,
    });
    return r as String;
  }

  @override
  Future<int> seedCostCategories(String storeId) async {
    final r = await _db.rpc('cost_category_seed', params: {'p_store': storeId});
    return (r as num?)?.toInt() ?? 0;
  }

  // ---------------- 營收分類與收款方式（ops 0185，公版） ----------------
  static RevenueLineSet _parseLines(dynamic raw) => RevenueLineSet(_rows(raw).map(RevenueLine.fromRow).toList());

  @override
  Future<RevenueLineSet> revenueLines(String storeId) async {
    // 隱城、小城外那一份沒有這個功能（資料庫也不會有它們的分類），不多送請求
    if (!_linesBuild) return RevenueLineSet.empty;
    final rows = await _db.from('revenue_lines').select('id, kind, name, bucket, sort_order, active, fee_rate').eq('store_id', storeId);
    return _remember(_ck('rlines', [storeId]), rows, _parseLines);
  }

  @override
  Future<({int days, double before, double after})> revenueFeeRecalc(String storeId, List<DateTime> days) async {
    final r = await _db.rpc('revenue_fee_recalc',
        params: {'p_store': storeId, 'p_days': [for (final d in days) _day.format(d)]}) as Map<String, dynamic>;
    return (
      days: (r['days'] as num?)?.toInt() ?? 0,
      before: (r['before'] as num?)?.toDouble() ?? 0,
      after: (r['after'] as num?)?.toDouble() ?? 0,
    );
  }

  @override
  RevenueLineSet? peekRevenueLines(String storeId) =>
      _linesBuild ? _peek(_ck('rlines', [storeId]), _parseLines) : RevenueLineSet.empty;

  @override
  Future<String> saveRevenueLine(String storeId,
      {String? id, required String kind, required String name, required String bucket, bool active = true, double? feeRate}) async {
    final r = await _db.rpc('revenue_line_save', params: {
      'p_store': storeId,
      'p_id': id,
      'p_kind': kind,
      'p_name': name,
      'p_bucket': bucket,
      'p_active': active,
      // 外送平台的抽成 %（ops 0237）、刷卡和行動支付自己的手續費率（ops 0370）；其他照舊 6 個參數
      if (bucket == 'delivery' || bucket == 'card') 'p_fee_rate': feeRate,
    });
    return r as String;
  }

  @override
  Future<void> deleteRevenueLine(String id) => _db.rpc('revenue_line_delete', params: {'p_id': id});

  // ---------------- 客人先付的訂金（ops 0370，公版） ----------------
  static const _depositStale = StaleWrite('這筆訂金剛剛被改過或刪掉了');
  static const _depositCols = 'id, received_date, event_date, customer, amount, status, settled_date, method, note, updated_at';

  @override
  Future<List<GuestDeposit>?> guestDeposits(String storeId) async {
    if (!AppConfig.selfSignup) return null;
    const cols = _depositCols;
    final since = _day.format(DateTime.now().subtract(const Duration(days: 366)));
    // 一頁 500 筆讀到完：合計是把清單加起來的，少讀一筆就少算（Codex P2）
    Future<List<GuestDeposit>> all(bool held) async {
      final out = <GuestDeposit>[];
      while (true) {
        final q = _db.from('customer_deposits').select(cols).eq('store_id', storeId);
        final page = await (held ? q.eq('status', 'held') : q.neq('status', 'held').gte('settled_date', since))
            .order('id', ascending: true)
            .range(out.length, out.length + 499);
        out.addAll(page.map(GuestDeposit.fromRow));
        if (page.length < 500) return out;
      }
    }

    try {
      return sortDeposits([for (final part in await Future.wait([all(true), all(false)])) ...part]);
    } on PostgrestException catch (e) {
      if (e.code == '42703') return null; // 資料庫還沒更新
      rethrow;
    }
  }

  @override
  Future<void> saveGuestDeposit(String storeId, GuestDeposit d, {String? requestId}) async {
    final row = {
      'received_date': _day.format(d.receivedOn),
      'event_date': d.eventOn == null ? null : _day.format(d.eventOn!),
      'customer': d.customer.trim().isEmpty ? null : d.customer.trim(),
      'amount': d.amount,
      'status': d.status,
      'settled_date': d.settledOn == null ? null : _day.format(d.settledOn!),
      'method': d.method,
      'note': (d.note?.trim().isEmpty ?? true) ? null : d.note!.trim(),
    };
    if (d.id.isEmpty) {
      try {
        await _db.from('customer_deposits').insert({...row, 'store_id': storeId, 'client_request_id': requestId});
      } on PostgrestException catch (e) {
        if (e.code != '23505' || requestId == null) rethrow;
        // 同一次重按：上次其實存進去了
        final was = await _db.from('customer_deposits').select(_depositCols).eq('store_id', storeId).eq('client_request_id', requestId).limit(1);
        if (was.isEmpty) rethrow;
        checkDepositRetry(GuestDeposit.fromRow(was.first), d);
      }
      return;
    }
    var q = _db.from('customer_deposits').update(row).eq('id', d.id);
    if (d.updatedAtRaw != null) q = q.eq('updated_at', d.updatedAtRaw!);
    if ((await q.select('id')).isEmpty) throw _depositStale;
  }

  @override
  Future<void> deleteGuestDeposit(GuestDeposit d) async {
    var q = _db.from('customer_deposits').delete().eq('id', d.id);
    if (d.updatedAtRaw != null) q = q.eq('updated_at', d.updatedAtRaw!);
    if ((await q.select('id')).isEmpty) throw _depositStale;
  }

  @override
  Future<void> setGuestsOff(String storeId, bool off) =>
      _db.rpc('revenue_guests_off_set', params: {'p_store': storeId, 'p_off': off});

  @override
  Future<void> reorderRevenueLines(String storeId, List<String> ids) =>
      _db.rpc('revenue_lines_reorder', params: {'p_store': storeId, 'p_ids': ids});

  @override
  Future<String> addPosCardLine(String storeId) async {
    try {
      return await _db.rpc('pos_card_line_add', params: {'p_store': storeId}) as String;
    } on PostgrestException catch (e) {
      if (_missingFn(e)) throw Exception('message: 系統更新中，請稍後再加,'); // 資料庫還沒有 0361
      rethrow;
    }
  }

  @override
  Future<int> seedRevenueLines(String storeId, {String? kind}) async {
    final r = await _db.rpc('revenue_lines_seed', params: {'p_store': storeId, 'p_kind': kind});
    return (r as num?)?.toInt() ?? 0;
  }

  // ---------------- 班表 ----------------
  /// 班別清單。後來才加的欄位（hidden 0113、label 0196、休息 0367）資料庫可能還沒有，一段一段退回舊的
  Future<List> _shiftMarkOptions(String storeId) async {
    const cols = ['id, kind, mark, time_range, sort_order', ', hidden', ', label', ', break_minutes, break_start'];
    for (var n = cols.length;; n--) {
      try {
        return await _db
            .from('shift_mark_options')
            .select(cols.take(n).join())
            .eq('store_id', storeId)
            .order('sort_order', ascending: true)
            .order('mark', ascending: true);
      } on PostgrestException catch (e) {
        if (n == 1 || !_noPlColumns(e)) rethrow;
      }
    }
  }

  @override
  Future<ShiftMonth> shiftMonth(String storeId, DateTime month) async {
    final from = DateTime(month.year, month.month, 1);
    final to = DateTime(month.year, month.month + 1, 1);
    final m = _day.format(from);
    final r = await Future.wait<dynamic>([
      _db.from('shift_people').select().eq('store_id', storeId).order('sort_order', ascending: true).order('name', ascending: true),
      _db
          .from('shift_entries')
          .select('person_id, work_date, mark')
          .eq('store_id', storeId)
          .gte('work_date', m)
          .lt('work_date', _day.format(to))
          .limit(5000),
      _db.from('shift_day_notes').select('note_date, note').eq('store_id', storeId).gte('note_date', m).lt('note_date', _day.format(to)),
      _db.from('shift_month_stats').select('person_id, should_off, prev_unused_special, comp_unused, special_total').eq('store_id', storeId).eq('period_month', m),
      _db.from('shift_month_files').select('id, photo_path, uploaded_at').eq('store_id', storeId).eq('period_month', m).order('uploaded_at', ascending: true),
      // 照片辨識草稿（0070）：員工、兼職讀不到（RLS），會是空的
      _db
          .from('shift_photo_drafts')
          .select('id, status, created_at, processed_at, message, photo_count, draft')
          .eq('store_id', storeId)
          .eq('period_month', m)
          .inFilter('status', ['pending', 'ready', 'failed'])
          .order('created_at', ascending: false)
          .limit(1)
          .then((v) => v, onError: (_) => <Map<String, dynamic>>[]),
      // 班別與上班時間清單（0075）：班別時數只看這份清單（App 不再內建），讀不到就整個報錯重試，不拿空的清單算時數
      _shiftMarkOptions(storeId),
      // 離職日在這個月以前的人（員工離職）：老闆、店長讀得到全部，其他人只讀得到自己（RLS），讀不到就當沒有
      if (_scheduleOnly(storeId))
        _departedBefore(storeId, from).then<List>(
            (ids) => [for (final id in ids) {'id': id, 'leave_date': _day.format(from.subtract(const Duration(days: 1)))}],
            onError: (_) => const [])
      else
        _db
            .from('shift_people_hr')
            .select('id, leave_date')
            .eq('store_id', storeId)
            .lt('leave_date', m)
            .then<List>((v) => v, onError: (_) => const []),
    ]);
    final leave = {
      for (final h in r[7] as List)
        if (h['leave_date'] != null) h['id'] as String: DateTime.parse(h['leave_date'] as String),
    };
    // 正職在前（2026-11-28）：今天上班、交接、班表人員、排休這些名單都照這個順序
    final people = withLeaveDates(
        fullTimeFirst((r[0] as List).map((x) => ShiftPerson.fromRow(x as Map<String, dynamic>)).toList(), (p) => p.isFull),
        leave,
        from);
    final marks = <String, Map<int, String>>{};
    for (final e in r[1] as List) {
      final d = DateTime.parse(e['work_date'] as String).day;
      marks.putIfAbsent(e['person_id'] as String, () => {})[d] = e['mark'] as String;
    }
    final notes = {for (final n in r[2] as List) DateTime.parse(n['note_date'] as String).day: n['note'] as String};
    double? n(dynamic v) => v == null ? null : toDouble(v);
    final stats = {
      for (final s in r[3] as List)
        s['person_id'] as String: ShiftStats(
          shouldOff: n(s['should_off']),
          prevUnused: n(s['prev_unused_special']),
          compUnused: n(s['comp_unused']),
          specialTotal: n(s['special_total']),
        )
    };
    final photos = [
      for (final f in r[4] as List)
        ShiftPhoto(f['id'] as String, f['photo_path'] as String,
            f['uploaded_at'] == null ? null : DateTime.parse(f['uploaded_at'] as String).toLocal())
    ];
    final drafts = r[5] as List;
    final opts = r[6] as List;
    return ShiftMonth(
        from,
        people,
        marks,
        notes,
        stats,
        photos,
        drafts.isEmpty ? null : ShiftDraft.fromRow(drafts.first as Map<String, dynamic>),
        ShiftOptions([for (final x in opts) ShiftMarkOption.fromRow(x as Map<String, dynamic>)]));
  }

  @override
  Future<void> setShift(String storeId, String personId, DateTime date, String? mark, {bool compare = false, String? expected}) async {
    final d = _day.format(date);
    if (compare) {
      // 帶這格原本看到的記號：打開之後別人改過這格就不存（GPT CR-HR-22；換班 ops 0200 也是這樣比）
      Never stale() => throw const StaleWrite('這格剛剛被別人改過了。為了不蓋掉，這次沒有存');
      if (expected == null) {
        if (mark == null) return;
        try {
          await _db.from('shift_entries').insert({'store_id': storeId, 'person_id': personId, 'work_date': d, 'mark': mark});
        } on PostgrestException catch (e) {
          if (e.code == '23505') stale();
          rethrow;
        }
        return;
      }
      final rows = mark == null
          ? await _db.from('shift_entries').delete().eq('person_id', personId).eq('work_date', d).eq('mark', expected).select('person_id')
          : await _db.from('shift_entries').update({'mark': mark}).eq('person_id', personId).eq('work_date', d).eq('mark', expected).select('person_id');
      if (rows.isEmpty) {
        final now = await _db.from('shift_entries').select('mark').eq('person_id', personId).eq('work_date', d).maybeSingle();
        if (now?['mark'] != expected) stale();
        throw Exception('message: 這格沒有存到（可能沒有權限），已重新載入,');
      }
      return;
    }
    if (mark == null) {
      // 沒刪到（沒有權限、或已經被別人清掉）不能裝作成功（2026-11-16 健檢 B4）
      final rows =
          await _db.from('shift_entries').delete().eq('person_id', personId).eq('work_date', _day.format(date)).select('person_id');
      if (rows.isEmpty) throw Exception('message: 這格沒有清掉（可能已經被別人改過），已重新載入,');
    } else {
      await _db.from('shift_entries').upsert(
          {'store_id': storeId, 'person_id': personId, 'work_date': _day.format(date), 'mark': mark},
          onConflict: 'person_id,work_date');
    }
  }

  @override
  Future<void> swapShift(String storeId, String aPerson, DateTime aDate, String bPerson, DateTime bDate,
          String? aExpected, String? bExpected) =>
      _db.rpc('shift_swap', params: {
        'p_store': storeId,
        'p_a_person': aPerson,
        'p_a_date': _day.format(aDate),
        'p_b_person': bPerson,
        'p_b_date': _day.format(bDate),
        'p_a_expected': aExpected,
        'p_b_expected': bExpected,
      });

  @override
  Future<void> setShiftNote(String storeId, DateTime date, String? note) async {
    if (note == null || note.trim().isEmpty) {
      await _db.from('shift_day_notes').delete().eq('store_id', storeId).eq('note_date', _day.format(date));
    } else {
      await _db.from('shift_day_notes').upsert(
          {'store_id': storeId, 'note_date': _day.format(date), 'note': note.trim()},
          onConflict: 'store_id,note_date');
    }
  }

  @override
  Future<void> saveShiftPerson(String storeId, ShiftPerson p, {bool isNew = false}) async {
    final v = {
      'name': p.name.trim(),
      'full_name': (p.fullName?.trim().isEmpty ?? true) ? null : p.fullName!.trim(),
      'kind': p.kind,
      'sort_order': p.sortOrder,
      'hire_date': p.hireDate == null ? null : _day.format(p.hireDate!),
      'active': p.active,
      'role_code': (p.roleCode?.trim().isEmpty ?? true) ? null : p.roleCode!.trim(),
      // ops 0252：只來支援（自動排班不排他）
      'support_only': p.supportOnly,
    };
    if (isNew) {
      await _db.from('shift_people').insert({...v, 'store_id': storeId});
    } else {
      final rows = await _db.from('shift_people').update(v).eq('id', p.id).select('id');
      if (rows.isEmpty) throw Exception('message: 沒有權限修改班表人員,');
    }
  }

  @override
  Future<void> saveShiftStats(String storeId, String personId, DateTime month, ShiftStats s) =>
      _db.from('shift_month_stats').upsert({
        'store_id': storeId,
        'person_id': personId,
        'period_month': _day.format(DateTime(month.year, month.month, 1)),
        'should_off': s.shouldOff,
        'prev_unused_special': s.prevUnused,
        'comp_unused': s.compUnused,
        'special_total': s.specialTotal,
      }, onConflict: 'person_id,period_month');

  @override
  Future<Map<String, double>> compLeaveCarry(String storeId, DateTime month) =>
      loadCompLeaveCarry(_db.rest, storeId, month);

  /// 照片剛傳上去、那一筆卻被資料庫明確擋下（沒有權限、只能看…）：把照片刪掉，不留沒人用的檔（GPT CR-DB-20）。
  /// 斷線、不知道有沒有存成的不刪：那一筆可能已經在用這張
  Future<void> _dropReceipt(String path, Object error) async {
    if (error is! PostgrestException || !RegExp(r'^[0-9A-Z]{5}$').hasMatch(error.code ?? '')) return;
    try {
      await _db.storage.from('receipts').remove([path]);
    } catch (_) {}
  }

  @override
  Future<void> uploadShiftPhoto(String storeId, DateTime month, Uint8List jpeg) async {
    final m = DateFormat('yyyy-MM').format(month);
    final path = '$storeId/schedules/$m-${DateTime.now().millisecondsSinceEpoch}.jpg';
    await _db.storage.from('receipts').uploadBinary(path, jpeg,
        fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false));
    // 0070：每張照片一列（不再蓋掉同月的舊照片）；另附影像給每小時同步的 Claude 辨識成班表草稿
    final hex = StringBuffer(r'\x');
    for (final b in jpeg) {
      hex.write(b.toRadixString(16).padLeft(2, '0'));
    }
    try {
      await _db.from('shift_month_files').insert({
        'store_id': storeId,
        'period_month': _day.format(DateTime(month.year, month.month, 1)),
        'photo_path': path,
        'image': hex.toString(),
      });
    } catch (e) {
      await _dropReceipt(path, e);
      rethrow;
    }
  }

  @override
  Future<String> shiftPhotoAiMode(String storeId) async {
    try {
      final r = await _db.rpc('shift_photo_ai_status', params: {'p_store': storeId});
      return r is Map && r['mode'] == 'api' ? 'api' : 'subscription';
    } catch (_) {
      return 'subscription';
    }
  }

  @override
  Future<int?> readShiftPhotos(String storeId, DateTime month) async {
    try {
      final r = await _db.functions.invoke('shift-photo-read',
          body: {'store_id': storeId, 'month': _day.format(DateTime(month.year, month.month, 1))});
      final data = r.data;
      if (data is Map && data['ok'] == true) {
        return data['status'] == 'ready' ? (data['cells'] as num?)?.toInt() ?? 0 : null;
      }
      throw Exception('message: ${data is Map && data['error'] is String ? data['error'] : '班表照片辨識暫時沒有回應，請稍後再試'},');
    } on FunctionException catch (e) {
      final d = e.details;
      final msg = d is Map && d['error'] is String
          ? d['error'] as String
          : e.status == 404
              ? '班表照片辨識還沒開通，請直接點格子排班'
              : '班表照片辨識暫時沒有回應，請稍後再試';
      throw Exception('message: $msg,');
    }
  }

  @override
  Future<void> deleteShiftPhoto(String photoId) async {
    final rows = await _db.from('shift_month_files').delete().eq('id', photoId).select('id');
    if (rows.isEmpty) throw Exception('message: 沒有權限刪除這張照片（只有老闆、店長可以刪）,');
  }

  @override
  Future<ShiftPhotoPreview> shiftPhotoPreview(String storeId, DateTime month, String draftId) async {
    final start = DateTime(month.year, month.month);
    final row = await _db.rpc('shift_photo_preview', params: {
      'p_store': storeId, 'p_month': _day.format(start), 'p_id': draftId,
    });
    if (row is! Map) throw const StaleWrite('照片草稿已變更或無法讀取，請重新整理。');
    return ShiftPhotoPreview.fromRow(start, draftId, row.cast<String, dynamic>());
  }

  @override
  Future<int> applyShiftDraft(ShiftDraft d, {String? monthVersion, String? notesVersion}) async {
    if (monthVersion == null || notesVersion == null || notesVersion.isEmpty || d.processedAtRaw == null) {
      throw const StaleWrite('班表版本不完整，請重讀後再試。');
    }
    final n = await _db.rpc('apply_shift_draft', params: {
      'p_id': d.id,
      'p_expected': d.processedAtRaw,
      'p_month_version': monthVersion,
      'p_notes_version': notesVersion,
    });
    return (n as num?)?.toInt() ?? 0;
  }

  @override
  Future<void> dismissShiftDraft(String draftId) async {
    final rows = await _db.from('shift_photo_drafts').update({'status': 'dismissed'}).eq('id', draftId).select('id');
    if (rows.isEmpty) throw Exception('message: 沒有權限或這份草稿已不存在,');
  }

  // ---------------- 交接事項與工作提醒 ----------------
  Future<String?> _stamp(String fn, String storeId) async {
    try {
      return await _db.rpc(fn, params: {'p_store': storeId}) as String?;
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return null; // 資料庫還沒有 0358：照舊整份重抓
      rethrow;
    }
  }

  @override
  Future<String?> handoverStamp(String storeId) => _stamp('handover_stamp', storeId);
  @override
  Future<String?> notificationStamp(String storeId) => _stamp('notification_stamp', storeId);

  @override
  Future<HandoverBoard> handoverBoard(String storeId, {bool withSchedule = false}) async {
    final today = bizToday();
    const cols = 'id, body, photo_path, author_id, author_name, created_at, resolved_at, resolved_name, edited_at, edited_name, important, '
        'handover_reads(user_id, user_name), handover_items(id, position, body, done_at, done_name)';
    Future<dynamic> notesOf(String c) =>
        _db.from('handover_notes').select(c).eq('store_id', storeId).order('created_at', ascending: false).limit(80);
    // ops 0199：給誰、哪一班；資料庫還沒有這三欄就照舊讀（42703＝沒有這個欄位）
    Future<dynamic> withFor(String c) => notesOf('$c, for_person_id, for_date, for_mark').catchError(
        (Object e) => e is PostgrestException && e.code == '42703' ? notesOf(c) : Future<dynamic>.error(e));
    final r = await Future.wait(<Future<dynamic>>[
      // ops 0265：改寫紀錄；資料庫還沒有這張表就照舊讀（PGRST200＝找不到關聯）
      withFor('$cols, handover_revisions(old_body, old_items, edited_name, edited_at)').catchError(
          (Object e) => e is PostgrestException && e.code == 'PGRST200' ? withFor(cols) : Future<dynamic>.error(e)),
      loadReminders(_db.rest, storeId, today),
      if (withSchedule) shiftMonth(storeId, today),
    ]);
    final notes = (r[0] as List).map((x) => HandoverNote.fromRow(x as Map<String, dynamic>)).toList();
    final (rem, doneRows) = r[1] as (List<WorkReminder>, List<ReminderDone>);
    final done = {for (final x in doneRows) x.key: x};
    final sm = withSchedule ? r[2] as ShiftMonth : null;
    return HandoverBoard(notes, rem, done, sm?.people ?? const [],
        {for (final p in sm?.people ?? const <ShiftPerson>[]) p.id: sm!.mark(p.id, today.day)}, sm?.options);
  }

  @override
  Future<void> addHandover(String storeId, String body, List<String> items, Uint8List? jpeg,
      {bool important = false, HandoverFor target = HandoverFor.none}) async {
    String? path;
    if (jpeg != null) {
      path = '$storeId/handover/${DateTime.now().millisecondsSinceEpoch}.jpg';
      await _db.storage.from('receipts').uploadBinary(path, jpeg,
          fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false));
    }
    // 0060：交接與清單一次寫入
    // ops 0199：給誰、哪一班只在有選的時候才帶（資料庫還沒更新時，沒選的照舊寫得進去）
    try {
      await _db.rpc('create_handover', params: {
        'p_store': storeId,
        'p_body': body,
        'p_photo_path': path,
        'p_items': items,
        'p_important': important,
        if (!target.isEmpty) ..._handoverForParams(target),
      });
    } catch (e) {
      if (path != null) await _dropReceipt(path, e);
      rethrow;
    }
  }

  Map<String, dynamic> _handoverForParams(HandoverFor t) => {
        'p_for_person': t.personId,
        'p_for_date': t.date == null ? null : _day.format(t.date!),
        'p_for_mark': t.mark,
      };

  @override
  Future<void> updateHandover(String noteId, String body, List<String> items, {bool? important, HandoverFor? target}) =>
      _db.rpc('update_handover', params: {
        'p_note': noteId,
        'p_body': body.trim(),
        'p_items': items,
        if (important != null || target != null) 'p_important': important,
        if (target != null) ...{'p_for_set': true, ..._handoverForParams(target)},
      });

  // 0079：每家店的 LINE 通知開關（store_settings 只有老闆讀寫得到；讀不到就當作開著）
  @override
  Future<bool> lineNotifyEnabled(String storeId) async {
    final r = await _db.from('store_settings').select('line_notify_enabled').eq('store_id', storeId).maybeSingle();
    return r == null ? true : (r['line_notify_enabled'] as bool? ?? true);
  }

  @override
  Future<void> saveLineNotifyEnabled(String storeId, bool on) async {
    await _db.from('store_settings').upsert({'store_id': storeId, 'line_notify_enabled': on}, onConflict: 'store_id');
  }

  @override
  Future<LineGroupMoney> lineGroupMoney(String storeId) => readLineGroupMoney(_db.rest, storeId);

  @override
  Future<LineGroupMoney> saveLineGroupMoney(String storeId, bool on, {required String? version}) =>
      writeLineGroupMoney(_db.rest, storeId, on, version: version);

  // 0162：哪些通知發到 LINE 群組（資料庫還沒有 0162 的欄位時當作預設＝只有重要交接）
  @override
  Future<Set<String>> lineNotifyEvents(String storeId) async {
    try {
      final r = await _db.from('store_settings').select('line_notify_events').eq('store_id', storeId).maybeSingle();
      return r == null ? {...lineNotifyDefault} : parseLineNotifyEvents(r['line_notify_events']);
    } on PostgrestException catch (e) {
      if (e.code == '42703' || e.code == 'PGRST204') return {...lineNotifyDefault};
      rethrow;
    }
  }

  @override
  Future<void> saveLineNotifyEvents(String storeId, Set<String> events) async {
    await _db.from('store_settings').upsert(
        {'store_id': storeId, 'line_notify_events': lineNotifyEventsToList(events)},
        onConflict: 'store_id');
  }

  // 0081：老闆 LINE 私訊綁定（只看得到自己的）
  @override
  Future<int> lineOwnerLinks() async => (await _db.from('line_owner_links').select('line_user_id')).length;

  @override
  Future<void> linkLineOwner(String code) => _db.rpc('line_owner_link', params: {'p_code': code.trim()});

  @override
  Future<void> unlinkLineOwner() async {
    final me = currentUserId;
    if (me == null) return;
    await _db.from('line_owner_links').delete().eq('user_id', me);
  }

  // 0161：透過這家店自己的 LINE 官方帳號綁的私訊（綁定一樣用 line_owner_link，代碼本身記是哪個帳號發的）
  @override
  Future<bool> lineOwnerLinkedVia(String storeId) async =>
      (await _db.from('line_owner_links').select('line_user_id').eq('via_store', storeId)).isNotEmpty;

  @override
  Future<bool> linkLineOwnerVia(String storeId, String code) async {
    await linkLineOwner(code);
    return lineOwnerLinkedVia(storeId);
  }

  @override
  Future<void> unlinkLineOwnerVia(String storeId) async {
    final me = currentUserId;
    if (me == null) return;
    await _db.from('line_owner_links').delete().eq('user_id', me).eq('via_store', storeId);
  }

  // 0156：LINE 群組綁定（line_groups 只有老闆讀得到；代碼只在產生的這一次看得到）
  @override
  Future<bool> lineGroupBound(String storeId) async =>
      (await _db.from('line_groups').select('store_id').eq('store_id', storeId)).isNotEmpty;

  @override
  Future<bool?> lineGroupOn(String storeId) async {
    try {
      return await _db.rpc('line_group_on', params: {'p_store': storeId}) == true;
    } catch (_) {
      return null; // 資料庫還沒有 0350
    }
  }

  @override
  Future<AiMonthUsage?> aiMonthUsage(String storeId) async {
    try {
      return AiMonthUsage.fromJson(
          Map<String, dynamic>.from(await _db.rpc('ai_month_usage', params: {'p_store': storeId}) as Map));
    } catch (_) {
      return null; // 資料庫還沒有 0194
    }
  }

  @override
  Future<bool?> handoverLineOn(String storeId) async {
    try {
      return await _db.rpc('handover_line_on', params: {'p_store': storeId}) == true;
    } catch (_) {
      return null; // 資料庫還沒有 0192：照舊的說法
    }
  }

  @override
  Future<LineBindCode> createLineGroupBindCode(String storeId) async {
    final r = await _db.rpc('line_group_bind_code', params: {'p_store': storeId});
    return LineBindCode.fromJson(Map<String, dynamic>.from(r as Map));
  }

  @override
  Future<void> setHandoverItemDone(String itemId, bool done) async {
    final rows = await _db
        .from('handover_items')
        .update({'done_at': done ? DateTime.now().toUtc().toIso8601String() : null})
        .eq('id', itemId)
        .select('id');
    if (rows.isEmpty) throw Exception('message: 這一項已被刪除或沒有權限,');
  }

  @override
  Future<void> setHandoverResolved(String noteId, bool resolved) async {
    // 檢查有沒有真的改到（RLS 擋掉時 update 不會報錯，只是 0 列；健檢 2026-11-01）
    final rows = await _db
        .from('handover_notes')
        .update({'resolved_at': resolved ? DateTime.now().toUtc().toIso8601String() : null})
        .eq('id', noteId)
        .select('id');
    if (rows.isEmpty) throw Exception('message: 沒有權限修改這則交接,');
  }

  @override
  Future<void> markHandoverRead(String storeId, List<String> noteIds) async {
    if (noteIds.isEmpty) return;
    await _db.from('handover_reads').upsert(
      [for (final id in noteIds) {'store_id': storeId, 'note_id': id}],
      onConflict: 'note_id,user_id',
      ignoreDuplicates: true,
    );
  }

  @override
  Future<void> deleteHandover(String noteId) async {
    final rows = await _db.from('handover_notes').delete().eq('id', noteId).select('id');
    if (rows.isEmpty) throw Exception('message: 沒有權限刪除這則交接,');
  }

  @override
  Future<NotificationFeed> notifications(String storeId) async {
    final since = DateTime.now().subtract(const Duration(days: 30)).toUtc().toIso8601String();
    final r = await Future.wait<dynamic>([
      _db
          .from('app_notifications')
          .select()
          .eq('store_id', storeId)
          .gte('created_at', since)
          .order('created_at', ascending: false)
          .limit(50),
      _db.from('notification_reads').select('seen_at').eq('store_id', storeId).maybeSingle(),
    ]);
    final me = currentUserId;
    final items = (r[0] as List)
        .map((x) => AppNotification.fromRow(x as Map<String, dynamic>))
        .where((n) => me == null || n.actorId != me)
        .toList();
    final seen = (r[1] as Map<String, dynamic>?)?['seen_at'] as String?;
    // 點開過的那幾則（ops 0246；資料庫還沒更新就當沒有）
    var read = <int, DateTime>{};
    if (items.isNotEmpty) {
      try {
        final rows = await _db
            .from('notification_item_reads')
            .select('notification_id, read_at')
            .inFilter('notification_id', [for (final n in items) n.id]);
        read = {
          for (final x in rows)
            (x['notification_id'] as num).toInt(): DateTime.parse(x['read_at'] as String).toLocal()
        };
      } catch (_) {}
    }
    return NotificationFeed(items, seen == null ? null : DateTime.parse(seen).toLocal(), readAt: read);
  }

  @override
  Future<List<AppNotification>> reservationEvents(String storeId) async {
    final since = DateTime.now().subtract(const Duration(days: 7)).toUtc().toIso8601String();
    final rows = await _db
        .from('app_notifications')
        .select()
        .eq('store_id', storeId)
        .eq('kind', 'reservation')
        .gte('created_at', since)
        .order('created_at', ascending: false)
        .limit(30);
    final me = currentUserId;
    return rows.map(AppNotification.fromRow).where((n) => me == null || n.actorId != me).toList();
  }

  @override
  Future<void> markNotificationsSeen(String storeId) =>
      _db.rpc('mark_notifications_seen', params: {'p_store': storeId});

  @override
  Future<void> markNotificationRead(int id) => _db.rpc('mark_notification_read', params: {'p_id': id});

  @override
  Future<void> saveReminder(String storeId, WorkReminder r, {bool isNew = false}) async {
    final row = {
      'title': r.title.trim(),
      'detail': (r.detail?.trim().isEmpty ?? true) ? null : r.detail!.trim(),
      'repeat': r.repeat,
      'due_date': r.repeat == 'once' && r.dueDate != null ? _day.format(r.dueDate!) : null,
      'weekday': r.repeat == 'weekly' ? r.weekday : null,
      // 只選一天的不送這一欄（資料庫還沒有它時照樣存得進去，ops 0369）；原本好幾天改成一天會送那一天，資料庫收成空的
      if (r.repeat == 'weekly' && r.weekdays.isNotEmpty) 'weekdays': r.weekdays,
      'month_day': r.repeat == 'monthly' ? r.monthDay : null,
      'assign_person_id': r.assignOnShift ? null : r.assignPersonId,
      'assign_on_shift': r.assignOnShift,
      'active': r.active,
    };
    if (isNew) {
      await _db.from('work_reminders').insert({...row, 'store_id': storeId, 'start_date': _day.format(bizToday())});
    } else {
      final rows = await _db.from('work_reminders').update(row).eq('id', r.id).select('id');
      if (rows.isEmpty) throw Exception('message: 沒有權限修改這個提醒,');
    }
  }

  @override
  Future<void> deleteReminder(String reminderId) async {
    final rows = await _db.from('work_reminders').delete().eq('id', reminderId).select('id');
    if (rows.isEmpty) throw Exception('message: 沒有權限刪除這個提醒,');
  }

  @override
  Future<void> setReminderDone(String storeId, String reminderId, DateTime occurrence, bool done) async {
    if (done) {
      await _db.from('reminder_done').insert({'store_id': storeId, 'reminder_id': reminderId, 'occurrence': _day.format(occurrence)});
    } else {
      await _db.from('reminder_done').delete().eq('reminder_id', reminderId).eq('occurrence', _day.format(occurrence));
    }
  }

  @override
  Future<void> refreshReminderDone(String reminderId, DateTime occurrence, {required bool keep}) async {
    await _db.rpc('reminder_done_refresh',
        params: {'p_reminder': reminderId, 'p_occurrence': _day.format(occurrence), 'p_keep': keep});
  }

  // 跟 shiftMonth 的離職日判斷一致。進度用的資料讀不到時不猜人數。
  Future<Set<String>> _departedBefore(String storeId, DateTime month) async {
    if (_scheduleOnly(storeId)) {
      final first = DateTime(month.year, month.month);
      return {for (final e in (await shiftPeopleDates(storeId)).entries) if (e.value.leave?.isBefore(first) ?? false) e.key};
    }
    final rows = await _db.from('shift_people_hr').select('id').eq('store_id', storeId)
        .lt('leave_date', _day.format(DateTime(month.year, month.month)));
    return {for (final r in rows) r['id'] as String};
  }

  @override
  Future<ShiftRequestIds> shiftRequestIds(String storeId, DateTime month) async {
    final from = _day.format(DateTime(month.year, month.month));
    final to = _day.format(DateTime(month.year, month.month + 1));
    Future<Set<String>> available() async {
      final ids = <String>{};
      // 一人可填多天，分頁避免整店超過單次讀取上限而誤報未填。
      const size = 500;
      for (int start = 0; ; start += size) {
        final rows = await _db.from('shift_requests').select('person_id')
            .eq('store_id', storeId).eq('kind', 'on').gte('req_date', from).lt('req_date', to)
            .order('person_id', ascending: true).order('req_date', ascending: true).range(start, start + size - 1);
        ids.addAll(rows.map((r) => r['person_id'] as String));
        if (rows.length < size) return ids;
      }
    }
    final ids = await Future.wait([available(), _departedBefore(storeId, month)]);
    return (available: ids.first, departed: ids.last);
  }

  @override
  Future<bool> hasScheduleStaff(String storeId, DateTime month) async {
    final rows = await _db.from('shift_people').select('id').eq('store_id', storeId)
        .eq('active', true).eq('support_only', false);
    if (rows.isEmpty) return false;
    final departed = await _departedBefore(storeId, month);
    return rows.any((r) => !departed.contains(r['id']));
  }

  @override
  Future<ShiftPlanSetup> shiftPlanSetup(String storeId, DateTime month) async {
    final from = DateTime(month.year, month.month, 1);
    final to = DateTime(month.year, month.month + 1, 1);
    final r = await Future.wait<dynamic>([
      // select()：資料庫還沒有 mark_need（ops 0191）時照樣讀得到
      _db.from('shift_staffing').select().eq('store_id', storeId),
      _db.from('shift_staffing_days').select('day, need').eq('store_id', storeId).gte('day', _day.format(from)).lt('day', _day.format(to)),
      _db.from('shift_settings').select().eq('store_id', storeId).maybeSingle(),
      _db.from('shift_rules').select().eq('store_id', storeId),
      _db.from('shift_pair_rules').select('id, person_a, person_b, kind').eq('store_id', storeId).order('created_at', ascending: true),
      _db
          .from('shift_requests')
          .select('person_id, req_date, kind')
          .eq('store_id', storeId)
          .gte('req_date', _day.format(from))
          .lt('req_date', _day.format(to))
          .limit(5000),
    ]);
    final requests = <String, Map<int, String>>{};
    for (final e in r[5] as List) {
      requests.putIfAbsent(e['person_id'] as String, () => {})[DateTime.parse(e['req_date'] as String).day] = e['kind'] as String;
    }
    return ShiftPlanSetup(
      staffing: {
        for (final x in r[0] as List)
          (x['weekday'] as num).toInt(): staffingNeedFromRow(x as Map<String, dynamic>)
      },
      specialDays: {for (final x in r[1] as List) DateTime.parse(x['day'] as String).day: (x['need'] as num).toInt()},
      deadline: ((r[2] as Map?)?['request_deadline'] as num?)?.toInt() ?? 20,
      rules: {for (final x in r[3] as List) x['person_id'] as String: ShiftRule.fromRow(x as Map<String, dynamic>)},
      requests: requests,
      pairRules: [for (final x in r[4] as List) PairRule.fromRow(x as Map<String, dynamic>)],
      preferRun: ((r[2] as Map?)?['prefer_run'] as num?)?.toInt(),
      offPerDay: offLimitsFromRow(r[2] as Map<String, dynamic>?).perDay,
      offMonthMax: offLimitsFromRow(r[2] as Map<String, dynamic>?).monthMax,
      partWeekdayMarks: r[2] != null ? partWeekdayMarksFromRow(r[2] as Map<String, dynamic>) : await _partWeekdayMarksEmpty(),
      otherStoreDays: await _otherStoreDays(storeId, from),
    );
  }

  /// 這家店還沒有排班設定列時：資料庫有 0174 這一欄＝沒設（空的），還沒有＝null（設定畫面不顯示、存檔不送）
  Future<Map<int, String>?> _partWeekdayMarksEmpty() async {
    try {
      await _db.from('shift_settings').select('part_weekday_marks').limit(0);
      return const {};
    } on PostgrestException catch (e) {
      if (e.code == '42703' || e.code == 'PGRST204') return null;
      rethrow;
    }
  }

  /// 兩家店都有班的人，這個月在另一家店有班的日子（0098；只有老闆店長拿得到，沒有權限的人回空的）
  Future<Map<String, Set<int>>> _otherStoreDays(String storeId, DateTime month) async {
    // 已經知道自己在這家店不是老闆店長就不問了：問了也是被擋（一天 40 幾次白跑，2026-11-30 健檢）。
    // 不知道身分（還沒讀過成員資格）時照舊去問，由資料庫決定
    // 照「排班」這一塊的身分看：老闆把排班開給正職，也要看得到另一家店的班（GPT CR-HR-25：原本會排到撞班）
    final mine = _peek(_ck('members', []), _parseMemberships);
    if (mine != null && !mine.any((m) => m.storeId == storeId && (m.inArea('schedule')?.isManager ?? false))) return const {};
    try {
      final rows = await _db.rpc('shift_other_store_days', params: {'p_store': storeId, 'p_month': _day.format(month)}) as List;
      final out = <String, Set<int>>{};
      for (final x in rows) {
        out.putIfAbsent(x['person_id'] as String, () => {}).add((x['day'] as num).toInt());
      }
      return out;
    } on PostgrestException catch (e) {
      // 不是老闆店長（員工填指休時也會讀排班設定）→ 資料庫回「沒有權限」，這種才當成空的。
      // 其他失敗要往外丟：查不到就當成「另一家店都沒班」的話，會排出撞班的班表卻沒有提醒（Codex P2）
      if (e.code == '42501') return const {};
      rethrow;
    }
  }

  @override
  Future<void> addShiftPairRule(String storeId, String a, String b, String kind) =>
      _db.from('shift_pair_rules').insert({'store_id': storeId, 'person_a': a, 'person_b': b, 'kind': kind});

  @override
  Future<void> deleteShiftPairRule(String id) => _db.from('shift_pair_rules').delete().eq('id', id);


  @override
  Future<Map<int, Set<String>>?> shiftOffTaken(String storeId, DateTime month) async {
    try {
      final rows = await _db.rpc('shift_off_taken',
          params: {'p_store': storeId, 'p_month': _day.format(DateTime(month.year, month.month))}) as List;
      final m = <int, Set<String>>{};
      for (final r in rows) {
        m.putIfAbsent(DateTime.parse(r['req_date'] as String).day, () => {}).add(r['person_id'] as String);
      }
      return m;
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
      return null;
    }
  }

  @override
  Future<Map<String, SpecialLeave>?> specialLeaveStatus(String storeId, DateTime month) async {
    try {
      final rows = await _db.rpc('special_leave_status',
          params: {'p_store': storeId, 'p_month': _day.format(DateTime(month.year, month.month))}) as List;
      return {for (final r in rows) r['person_id'] as String: SpecialLeave.fromRow(Map<String, dynamic>.from(r as Map))};
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
      return null;
    }
  }

  @override
  Future<bool> payrollAccess(String storeId) async {
    try {
      return await _db.rpc('payroll_access_mine', params: {'p_store': storeId}) == true;
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
      return true;
    }
  }

  @override
  Future<List<SpecialLeaveHint>?> specialLeaveHints(String storeId) async {
    try {
      final rows = await _db.rpc('special_leave_hints', params: {'p_store': storeId}) as List;
      return [for (final r in rows) SpecialLeaveHint.fromRow(Map<String, dynamic>.from(r as Map))];
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return null; // 資料庫還沒 0363
      rethrow;
    }
  }

  @override
  Future<double> beginSpecialLeave(String personId, double used, {required double days}) async =>
      (await _db.rpc('special_leave_begin', params: {'p_person': personId, 'p_used': used, 'p_expect_days': days}) as num)
          .toDouble();

  @override
  Future<void> setSpecialLeave(String personId, double balance, {required DateTime month, String? note}) =>
      _db.rpc('special_leave_set', params: {
        'p_person': personId,
        'p_balance': balance,
        'p_note': note,
        'p_month': _day.format(DateTime(month.year, month.month)),
      });

  @override
  Future<void> setShiftRequest(String storeId, String personId, DateTime date, String? kind) async {
    if (kind == null) {
      final rows = await _db.from('shift_requests').delete().eq('person_id', personId).eq('req_date', _day.format(date)).select('person_id');
      if (rows.isEmpty) throw Exception('message: 已經過了填寫截止日，請找老闆或店長改,');
    } else {
      await _db.from('shift_requests').upsert(
          {'store_id': storeId, 'person_id': personId, 'req_date': _day.format(date), 'kind': kind},
          onConflict: 'person_id,req_date');
    }
  }

  @override
  Future<void> saveShiftRule(String storeId, ShiftRule r) async {
    if (r.isEmpty) {
      await _db.from('shift_rules').delete().eq('person_id', r.personId);
    } else {
      await _db.from('shift_rules').upsert(r.toRow(storeId), onConflict: 'person_id');
    }
  }

  @override
  Future<void> saveShiftStaffing(String storeId, Map<int, StaffingNeed> staffing) => _db.from('shift_staffing').upsert([
        for (final e in staffing.entries)
          {
            'store_id': storeId,
            'weekday': e.key,
            'need': e.value.need,
            'min_full': e.value.minFull,
            // 照班別設人數（ops 0191）才送；兩家店不送這一欄。一次寫多列時每一列的欄位要一樣（PostgREST）
            if (staffing.values.any((x) => x.marks != null)) 'mark_need': e.value.marks,
          }
      ], onConflict: 'store_id,weekday');

  @override
  Future<void> setShiftStaffingDay(String storeId, DateTime day, int? need) async {
    if (need == null) {
      await _db.from('shift_staffing_days').delete().eq('store_id', storeId).eq('day', _day.format(day));
    } else {
      await _db.from('shift_staffing_days').upsert({'store_id': storeId, 'day': _day.format(day), 'need': need}, onConflict: 'store_id,day');
    }
  }

  @override
  Future<void> saveShiftDeadline(String storeId, int day) =>
      _db.from('shift_settings').upsert({'store_id': storeId, 'request_deadline': day}, onConflict: 'store_id');

  @override
  Future<int> applyShiftPlan(String storeId, DateTime month, Map<String, Map<int, String>> plan,
      {String? expected, bool draftCheck = false, String? draftAt}) async {
    final n = await _db.rpc('apply_shift_plan', params: {
      'p_store': storeId,
      'p_month': _day.format(DateTime(month.year, month.month, 1)),
      'p_plan': _planJson(plan),
      if (expected != null) 'p_expected': expected,
      if (expected != null && draftCheck) 'p_draft_check': true,
      if (expected != null && draftCheck) 'p_draft_at': draftAt,
    });
    return (n as num?)?.toInt() ?? 0;
  }

  Map<String, Map<String, String>> _planJson(Map<String, Map<int, String>> plan) => {
        for (final e in plan.entries) e.key: {for (final d in e.value.entries) '${d.key}': d.value}
      };

  @override
  Future<String?> shiftNotesVersion(String storeId, DateTime month) async {
    try {
      return '${await _db.rpc('shift_notes_version', params: {'p_store': storeId, 'p_month': _day.format(DateTime(month.year, month.month, 1))}) ?? ''}';
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String> shiftMonthVersion(String storeId, DateTime month) async =>
      '${await _db.rpc('shift_month_version', params: {'p_store': storeId, 'p_month': _day.format(DateTime(month.year, month.month, 1))}) ?? ''}';

  @override
  Future<ShiftMonthStatus?> shiftMonthStatus(String storeId, DateTime month) async {
    try {
      final r = await _db.rpc('shift_month_status',
          params: {'p_store': storeId, 'p_month': _day.format(DateTime(month.year, month.month, 1))});
      return r is Map<String, dynamic> ? ShiftMonthStatus.fromJson(r) : null;
    } catch (_) {
      return null; // 資料庫還沒 0247、讀不到：不顯示
    }
  }

  @override
  Future<void> publishShiftMonth(String storeId, DateTime month) =>
      _db.rpc('shift_month_publish', params: {'p_store': storeId, 'p_month': _day.format(DateTime(month.year, month.month, 1))});

  @override
  Future<ShiftPlanDraft?> shiftPlanDraft(String storeId, DateTime month) async {
    final r = await _db
        .from('shift_plan_drafts')
        .select()
        .eq('store_id', storeId)
        .eq('month', _day.format(DateTime(month.year, month.month, 1)))
        .maybeSingle();
    return r == null ? null : ShiftPlanDraft.fromRow(r);
  }

  @override
  Future<String?> saveShiftPlanDraft(String storeId, DateTime month, Map<String, Map<int, String>> plan, Map<String, Set<int>> locked,
      {bool check = false, String? expectedAt}) async {
    final m = _day.format(DateTime(month.year, month.month, 1));
    final row = {
      'store_id': storeId,
      'month': m,
      'plan': _planJson(plan),
      'locked': {for (final e in locked.entries) if (e.value.isNotEmpty) e.key: (e.value.toList()..sort())},
    };
    const stale = StaleWrite('你打開之後，有人另外存了這個月的排班草稿。為了不蓋掉，這次沒有存');
    if (!check) {
      final r = await _db.from('shift_plan_drafts').upsert(row, onConflict: 'store_id,month').select('updated_at').maybeSingle();
      return r?['updated_at'] as String?;
    }
    if (expectedAt == null) {
      // 打開時沒有草稿：只新增，別人先存了就不蓋（GPT CR-HR-11）
      try {
        final r = await _db.from('shift_plan_drafts').insert(row).select('updated_at').single();
        return r['updated_at'] as String?;
      } on PostgrestException catch (e) {
        if (e.code == '23505') throw stale;
        rethrow;
      }
    }
    final rows = await _db
        .from('shift_plan_drafts')
        .update({'plan': row['plan'], 'locked': row['locked']})
        .eq('store_id', storeId)
        .eq('month', m)
        .eq('updated_at', expectedAt)
        .select('updated_at');
    if (rows.isEmpty) throw stale;
    return rows.first['updated_at'] as String?;
  }

  @override
  Future<void> deleteShiftPlanDraft(String storeId, DateTime month, {bool check = false, String? expectedAt}) async {
    final m = _day.format(DateTime(month.year, month.month, 1));
    const stale = StaleWrite('你打開之後，有人另外存了這個月的排班草稿，這次沒有丟掉。請關掉排班頁重新打開，看最新的草稿');
    if (!check) {
      await _db.from('shift_plan_drafts').delete().eq('store_id', storeId).eq('month', m);
      return;
    }
    if (expectedAt == null) {
      // 打開時沒有草稿：現在有＝別人剛存的，不丟、說清楚（Codex P2：不然之後存草稿一直撞到）
      final r = await _db.from('shift_plan_drafts').select('month').eq('store_id', storeId).eq('month', m).maybeSingle();
      if (r != null) throw stale;
      return;
    }
    // 只丟掉打開時看到的那份；沒刪到＝別人剛存過新的（Codex P2）
    final rows = await _db
        .from('shift_plan_drafts')
        .delete()
        .eq('store_id', storeId)
        .eq('month', m)
        .eq('updated_at', expectedAt)
        .select('month');
    if (rows.isEmpty) {
      final r = await _db.from('shift_plan_drafts').select('month').eq('store_id', storeId).eq('month', m).maybeSingle();
      if (r != null) throw stale;
    }
  }

  @override
  Future<void> saveShiftPreferRun(String storeId, int? days) =>
      _db.from('shift_settings').upsert({'store_id': storeId, 'prefer_run': days}, onConflict: 'store_id');

  @override
  Future<void> saveShiftPartWeekdayMarks(String storeId, Map<int, String> marks) => _db.from('shift_settings').upsert(
      {'store_id': storeId, 'part_weekday_marks': {for (final e in marks.entries) '${e.key}': e.value}},
      onConflict: 'store_id');

  @override
  Future<void> saveShiftOffLimits(String storeId, int? perDay, int? monthMax) => _db
      .from('shift_settings')
      .upsert({'store_id': storeId, 'off_per_day': perDay, 'off_month_max': monthMax}, onConflict: 'store_id');

  @override
  Future<String> remindShiftRequests(String storeId, DateTime month) async =>
      '${await _db.rpc('shift_request_remind', params: {'p_store': storeId, 'p_month': _day.format(DateTime(month.year, month.month, 1))})}';

  @override
  Future<void> saveShiftMarkOption(String storeId, ShiftMarkOption o) async {
    final v = {
      'kind': o.kind, 'mark': o.mark, 'time_range': o.timeRange, 'sort_order': o.sortOrder,
      // 中文名稱（ops 0196）只在公版畫面改；兩家店不送，不動資料庫裡的
      if (AppConfig.selfSignup && o.kind == 'code') 'label': o.label,
    };
    await _saveWithBreak(o.kind == 'code', o.breakMinutes, o.breakStart, (rest) async {
      if (o.id.isEmpty) {
        await _db.from('shift_mark_options').insert({...v, ...rest, 'store_id': storeId});
      } else {
        final rows = await _db.from('shift_mark_options').update({...v, ...rest}).eq('id', o.id).select('id');
        if (rows.isEmpty) throw Exception('message: 沒有權限修改班別與上班時間,');
      }
    });
  }

  /// 連中間休息一起存（ops 0367）。資料庫還沒有這兩欄：沒設休息的照舊存，有設的說清楚、不要默默少存
  Future<void> _saveWithBreak(bool on, int minutes, String? start, Future<void> Function(Map<String, dynamic>) save) async {
    if (!on) return save(const {});
    try {
      await save({'break_minutes': minutes, 'break_start': start});
    } on PostgrestException catch (e) {
      if (!_noPlColumns(e)) rethrow;
      if (minutes > 0) throw Exception('message: 系統更新中，兩段班、中間休息請過幾分鐘再存,');
      await save(const {});
    }
  }

  @override
  Future<void> deleteShiftMarkOption(String id) async {
    final rows = await _db.from('shift_mark_options').delete().eq('id', id).select('id');
    if (rows.isEmpty) throw Exception('message: 沒有權限刪除班別與上班時間,');
  }

  @override
  Future<void> setShiftMarkOptionHidden(String id, bool hidden) async {
    final rows = await _db.from('shift_mark_options').update({'hidden': hidden}).eq('id', id).select('id');
    if (rows.isEmpty) throw Exception('message: 沒有權限修改班別與上班時間,');
  }

  @override
  Future<List<ShiftChange>> shiftChangeHistory(String storeId, DateTime month) async {
    final rows = await _db.rpc('shift_change_history',
        params: {'p_store': storeId, 'p_month': _day.format(DateTime(month.year, month.month, 1))}) as List;
    return [for (final r in rows) ShiftChange.fromRow(r as Map<String, dynamic>)];
  }

  @override
  Future<int> undoShiftChange(String storeId, String changeId) async =>
      ((await _db.rpc('shift_undo_change', params: {'p_store': storeId, 'p_change': changeId})) as num?)?.toInt() ?? 0;

  @override
  Future<void> assignShiftAccount(String personId, String? userId) =>
      _db.rpc('shift_assign_account', params: {'p_person': personId, 'p_user': userId});

  @override
  Future<List<ShiftAccountCandidate>> shiftAccountCandidates(String storeId) async {
    final rows = await _db.rpc('shift_account_candidates', params: {'p_store': storeId}) as List;
    return [for (final r in rows) ShiftAccountCandidate.fromRow(r as Map<String, dynamic>)];
  }

  @override
  Future<List<ShiftLinkStore>> shiftLinkStores(String storeId) async {
    final mine = await myMemberships();
    if (!mine.any((m) => m.storeId == storeId && m.role == Role.owner)) return const [];
    var others = [for (final m in mine) if (m.role == Role.owner && m.storeId != storeId) m];
    if (others.isEmpty) return const [];
    // 只列同一個組織的店（資料庫也會擋）；讀不到組織就不篩，交給資料庫
    try {
      final rows = await _db.from('stores').select('id, org_id').inFilter('id', [storeId, ...others.map((m) => m.storeId)]);
      final org = {for (final r in rows) r['id'] as String: r['org_id'] as String?};
      if (org[storeId] != null) others = [for (final m in others) if (org[m.storeId] == org[storeId]) m];
    } catch (_) {}
    if (others.isEmpty) return const [];
    final people = await _db
        .from('shift_people')
        .select()
        .inFilter('store_id', others.map((m) => m.storeId).toList())
        .order('sort_order', ascending: true)
        .order('name', ascending: true);
    return [
      for (final m in others)
        ShiftLinkStore(
          storeId: m.storeId,
          storeName: m.storeName,
          people: [for (final r in people) if (r['store_id'] == m.storeId) ShiftPerson.fromRow(r)],
        ),
    ];
  }

  @override
  Future<void> linkShiftPeople(String personId, String otherPersonId) =>
      _db.rpc('shift_link_people', params: {'p_a': personId, 'p_b': otherPersonId});

  @override
  Future<void> unlinkShiftPerson(String personId) => _db.rpc('shift_unlink_person', params: {'p_person': personId});

  @override
  Future<String> shiftPhotoUrl(String path) => _db.storage.from('receipts').createSignedUrl(path, 3600);

  @override
  Future<List<String>> excelVendorNames(String storeId) async {
    final now = DateTime.now();
    final rows = await _db
        .from('purchases')
        .select('memo')
        .eq('store_id', storeId)
        .eq('source', 'import')
        .eq('paid_by', 'vendor')
        .gte('period_month', _day.format(DateTime(now.year, now.month - 5, 1)))
        .limit(5000);
    return excelVendorNamesFromRows(rows);
  }

  @override
  Future<List<String>> memberNames(String storeId) async {
    final rows = await _db.from('store_members').select('display_name').eq('store_id', storeId).eq('active', true);
    final names = {for (final r in rows) ((r['display_name'] as String?) ?? '').trim()}..remove('');
    return names.toList()..sort();
  }

  @override
  Future<VendorHints> vendorHints(String storeId) async {
    final now = DateTime.now();
    final rows = await _db
        .from('purchases')
        .select('category_code, paid_by, memo, vendor_name, suppliers!purchases_supplier_same_store(name)')
        .eq('store_id', storeId)
        .gte('period_month', _day.format(DateTime(now.year, now.month - 6, 1)))
        .limit(5000);
    return (vendor: vendorHintsFromRows(rows, paidBy: 'vendor'), petty: vendorHintsFromRows(rows, paidBy: 'petty_cash'));
  }

  @override
  Future<List<Supplier>> suppliers(String storeId) async {
    final rows = await _db
        .from('suppliers')
        .select('id, name, default_category')
        .eq('store_id', storeId)
        .eq('active', true)
        .order('name', ascending: true);
    return rows.map((r) => Supplier(r['id'] as String, r['name'] as String, r['default_category'] as String?)).toList();
  }

  // 0321 尚未套用時只省略單號，不要連成本月份、修改版本也一起省略。
  // 只在資料庫明確拒絕該欄時重試，網路錯誤、權限與其他失敗照原樣回報。
  static Future<List<Map<String, dynamic>>> _purchaseRows(
      Future<List<Map<String, dynamic>>> Function(String) query) async {
    try {
      return await query(', vendor_slip_no');
    } on PostgrestException catch (e) {
      if (!['42703', 'PGRST204'].contains(e.code) || !e.message.contains('vendor_slip_no')) rethrow;
      return query('');
    }
  }

  @override
  Future<List<Purchase>> recentPurchases(String storeId, {int limit = 30}) async {
    final rows = await _purchaseRows((slip) => _db
        .from('purchases')
        .select('id, purchase_date, category_code, memo, amount, paid_by, reconciled, source, superseded_by, excel_covered_at, created_by, vendor_name, no_receipt, photo_path, updated_at$slip, '
            'suppliers!purchases_supplier_same_store(name)')
        .eq('store_id', storeId)
        .order('purchase_date', ascending: false)
        .order('created_at', ascending: false)
        .limit(limit));
    return _withPhotos(rows.map(Purchase.fromRow).toList());
  }

  /// 進貨 → 成本算到下個月的記號（0187）。那張表有兩條外鍵連到 purchases，嵌入時要指定這一條（GPT63D-01）
  static const _costShiftEmbed = 'purchase_cost_shifts!purchase_cost_shifts_store_id_purchase_id_fkey';

  @override
  Future<List<Purchase>> monthPurchases(String storeId, DateTime month) async {
    // 一頁 500 筆讀到完：原本只讀前 2,000 筆（伺服器一次最多給 1,000），量大的月份帳務月結合計會少（GPT CR-AC-33）
    Future<List<Map<String, dynamic>>> load(String extra) async {
      final out = <Map<String, dynamic>>[];
      while (true) {
        final page = await _purchaseRows((slip) => _db
            .from('purchases')
            .select('id, purchase_date, category_code, memo, amount, paid_by, reconciled, source, superseded_by, excel_covered_at, created_by, vendor_name, no_receipt, photo_path, updated_at$slip, '
                'suppliers!purchases_supplier_same_store(name)$extra')
            .eq('store_id', storeId)
            .eq('period_month', _day.format(DateTime(month.year, month.month, 1)))
            .order('purchase_date', ascending: false)
            .order('created_at', ascending: false)
            .order('id', ascending: true)
            .range(out.length, out.length + 499));
        out.addAll(page);
        if (page.length < 500) return out;
      }
    }

    List<Map<String, dynamic>> rows;
    // 0187：purchase_cost_shifts 有兩條連到 purchases（purchase_id、inherited_from），一定要指定用哪一條，
    // 不然伺服器回 PGRST201、整批改走下面不含記號的讀法 → 每一筆都顯示成當月（GPT63D-01）
    const shifts = ', period_month, $_costShiftEmbed(purchase_id)';
    try {
      // 公版：貨款算在哪個月的帳（ops 0370）；資料庫還沒有那張表就少帶一個
      rows = !AppConfig.selfSignup
          ? await load(shifts)
          : await load('$shifts, purchase_bill_shifts(bill_month)').onError<PostgrestException>((_, __) => load(shifts), test: _oldDb);
    } on PostgrestException catch (e) {
      if (!_oldDb(e)) rethrow; // 逾時、連不上：少了「算在哪個月」會算錯，要說出來（Codex P2）
      rows = await load(''); // 資料庫還沒有 0187：照舊
    }
    return _withPhotos(rows.map(Purchase.fromRow).toList());
  }

  @override
  Future<List<Purchase>> billPurchases(String storeId, DateTime month) async {
    if (!AppConfig.selfSignup) return monthPurchases(storeId, month);
    final m = DateTime(month.year, month.month);
    // 上個月結帳日之後進的（沒設結帳日的店是空的，不用多讀一個月）；一頁 500 筆讀到完（Codex P2）。資料庫還沒有那張表就當沒有
    Future<Set<String>> shifted() async {
      final out = <String>{};
      try {
        while (true) {
          final page = await _db
              .from('purchase_bill_shifts')
              .select('purchase_id')
              .eq('store_id', storeId)
              .eq('bill_month', _day.format(m))
              .order('purchase_id', ascending: true)
              .range(out.length, out.length + 499);
          out.addAll([for (final x in page) x['purchase_id'] as String]);
          if (page.length < 500) return out;
        }
      } on PostgrestException catch (e) {
        if (!_missingTable(e)) rethrow; // 讀不到、逾時：要說出來請他重試，不能少算貨款還當成正常（Codex P2）
        return const {};
      }
    }

    final r = await Future.wait<dynamic>([monthPurchases(storeId, m), shifted()]);
    final ids = r[1] as Set<String>;
    return [
      for (final p in r[0] as List<Purchase>) if (p.billMonth == null || p.billMonth == m) p,
      if (ids.isNotEmpty)
        for (final p in await monthPurchases(storeId, DateTime(m.year, m.month - 1))) if (ids.contains(p.id)) p,
    ];
  }

  @override
  Future<PurchaseExport> purchaseExport(String storeId, DateTime from, {DateTime? to}) async {
    const invoice = 'purchase_input_invoices!purchase_input_invoices_store_id_purchase_id_fkey(purchase_id)';
    const drawer = 'purchase_drawer_cash!purchase_drawer_cash_store_id_purchase_id_fkey(purchase_id)';
    const cash = 'purchase_cash_sources!purchase_cash_sources_store_id_purchase_id_fkey(source, person_id, person_name, repaid_on)';
    // 一次最多拿到資料庫設定的上限（Supabase 預設 1000 筆）：照日期、id 排好，一頁一頁讀到沒有為止
    Future<List<Map<String, dynamic>>> load(String extra) async {
      final out = <Map<String, dynamic>>[];
      while (true) {
        final rows = await _purchaseRows((slip) {
          var q = _db
              .from('purchases')
              .select('id, purchase_date, period_month, category_code, memo, amount, paid_by, reconciled, source, superseded_by, excel_covered_at, created_by, vendor_name, no_receipt, photo_path, updated_at$slip, '
                  'suppliers!purchases_supplier_same_store(name), $_costShiftEmbed(purchase_id), $invoice$extra')
              .eq('store_id', storeId)
              .gte('purchase_date', _day.format(from));
          if (to != null) q = q.lte('purchase_date', _day.format(to));
          return q.order('purchase_date', ascending: false).order('id', ascending: true).range(out.length, out.length + 499);
        });
        if (rows.isEmpty) return out;
        out.addAll(rows);
      }
    }

    List<Map<String, dynamic>> rows;
    try {
      rows = await load(', $drawer, $cash');
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST200') rethrow;
      rows = await load(''); // 資料庫還沒有 0366：不寫現金從哪裡來；進項發票照樣要有
    }
    // 一對一的關聯，PostgREST 回物件或陣列都接
    Map? one(Object? v) => switch (v) { final Map m => m, final List l when l.isNotEmpty => l.first as Map, _ => null };
    return PurchaseExport(
      rows.map(Purchase.fromRow).toList(),
      invoices: {for (final r in rows) if (one(r['purchase_input_invoices']) != null) r['id'] as String},
      cash: {
        for (final r in rows)
          if (one(r['purchase_cash_sources']) case final c?)
            r['id'] as String: _cashSourceOf(c)
          else if (one(r['purchase_drawer_cash']) != null)
            r['id'] as String: const CashSource(CashFrom.drawer),
      },
    );
  }

  /// 只有排班權限、看不到員工資料的人（老闆把「排班」開給正職）：離職日那張表讀不到，改問只給日期的函式
  bool _scheduleOnly(String storeId) {
    final m = _peek(_ck('members', []), _parseMemberships)?.where((m) => m.storeId == storeId).firstOrNull;
    return m != null && (m.inArea('schedule')?.isManager ?? false) && !m.sees('staff');
  }

  @override
  Future<Map<String, ({DateTime? hire, DateTime? leave})>> shiftPeopleDates(String storeId) async {
    DateTime? d(Object? v) => v == null ? null : DateTime.parse(v as String);
    try {
      final rows = await _db.rpc('shift_people_dates', params: {'p_store': storeId}) as List;
      return {
        for (final r in rows) r['person_id'] as String: (hire: d(r['hire_date']), leave: d(r['leave_date'])),
      };
    } on PostgrestException catch (e) {
      if (!_missingFn(e)) rethrow;
      // 資料庫還沒有 0338：照舊看員工資料
      return {
        for (final s in await staffDirectory(storeId))
          if (s.hireDate != null || s.leaveDate != null) s.personId: (hire: s.hireDate, leave: s.leaveDate),
      };
    }
  }

  @override
  Future<Map<String, String>> reviewedVendorNames(String storeId, DateTime month) async {
    final rows = await _db.rpc('payable_vendor_fixed',
        params: {'p_store': storeId, 'p_month': _day.format(DateTime(month.year, month.month, 1))}) as List;
    return {for (final r in rows) r['purchase_id'] as String: r['vendor'] as String};
  }

  @override
  Future<void> setPurchaseNextMonth(String purchaseId, bool on) async =>
      _db.rpc('purchase_set_next_month', params: {'p_purchase': purchaseId, 'p_on': on});

  @override
  Future<double> purchasesShiftedIn(String storeId, DateTime month) async {
    try {
      final rows = await _db
          .from('purchases')
          .select('amount, $_costShiftEmbed!inner(purchase_id)') // 同上，沒指定會一直讀成 0（GPT63D-01）
          .eq('store_id', storeId)
          .eq('period_month', _day.format(DateTime(month.year, month.month - 1, 1)))
          .isFilter('superseded_by', null)
          .isFilter('excel_covered_at', null)
          .limit(2000);
      return rows.fold<double>(0, (t, r) => t + ((r['amount'] as num?)?.toDouble() ?? 0));
    } on PostgrestException {
      return 0; // 資料庫還沒有 0187
    }
  }

  @override
  Future<List<VendorSlip>> vendorSlips(String storeId, DateTime month) async {
    final from = DateTime(month.year, month.month, 1);
    final rows = await _db
        .from('vendor_slips')
        .select('id, vendor, slip_no, slip_date, total, note, status, source, source_file, photo_path, '
            'vendor_slip_lines(line_no, item_code, item_name, qty, unit, unit_price, amount)')
        .eq('store_id', storeId)
        .eq('period_month', _day.format(from)) // 歸屬月份＝Dropbox「M月份」資料夾
        .order('slip_date', ascending: true)
        .order('slip_no', ascending: true)
        .limit(2000);
    final slips = rows.map(VendorSlip.fromRow).toList();
    // 類別、付款方式：照片路徑與當初那筆進貨相同，用它找回（老闆 2026-10-12）
    final paths = slips.map((s) => s.photoPath).whereType<String>().toSet().toList();
    if (paths.isNotEmpty) {
      final cats = <String, String>{}, paid = <String, String>{}, filer = <String, String>{};
      for (var i = 0; i < paths.length; i += 100) {
        final part = paths.sublist(i, i + 100 > paths.length ? paths.length : i + 100);
        final ps = await _db
            .from('purchases')
            .select('photo_path, category_code, paid_by, memo')
            .eq('store_id', storeId)
            .inFilter('photo_path', part);
        for (final p in ps) {
          cats[p['photo_path'] as String] = p['category_code'] as String;
          paid[p['photo_path'] as String] = p['paid_by'] as String;
          final memo = (p['memo'] as String?)?.trim();
          if (memo != null && memo.isNotEmpty) filer[p['photo_path'] as String] = memo;
        }
      }
      for (final s in slips) {
        if (s.photoPath != null) {
          s.categoryCode = cats[s.photoPath];
          s.paidBy = paid[s.photoPath];
          s.filer = filer[s.photoPath];
        }
      }
    }
    return slips;
  }

  @override
  Future<String> savePurchaseWithItems({
    String? purchaseId,
    required NewPurchase purchase,
    List<PurchaseItem>? items,
    bool negate = false,
    String? expectedUpdatedAt,
    CashSource? cash,
  }) async {
    final p = purchase;
    // created_by、period_month（新增時）由資料庫填入；client_request_id 防止重送重複
    String? photoPath;
    var photoNew = false; // 照片是這一次傳上去的（之前傳過的可能已經有進貨在用，不能刪）
    if (purchaseId == null && p.photoJpeg != null) {
      // 路徑規則：receipts/{店家 id}/...（資料庫與 Storage 權限都會檢查）
      photoPath = '${p.storeId}/slips/${p.photoRequestId ?? p.clientRequestId}.jpg';
      try {
        await _db.storage.from('receipts').uploadBinary(photoPath, p.photoJpeg!,
            fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false));
        photoNew = true;
      } on StorageException catch (e) {
        // 網路重送：同一張表單的照片已經上傳過
        if (e.statusCode != '409' && !e.message.contains('exists')) rethrow;
      }
    }
    // 主檔＋品項在資料庫同一個交易裡存完，全部成功才算（0089 修復：原本分兩次存，中途斷線會變成
    // 帳改了、庫存沒改）；新增時 client_request_id 衝突會接續存好既有那筆，不會被擋住（0089 修復）
    String id;
    try {
      final params = <String, dynamic>{
        'p_purchase_id': purchaseId,
        'p_store_id': p.storeId,
        'p_purchase_date': _day.format(p.purchaseDate),
        'p_category_code': p.categoryCode,
        'p_supplier_id': p.supplierId,
        'p_vendor_name': (p.vendorName?.trim().isEmpty ?? true) ? null : p.vendorName!.trim(),
        'p_photo_path': photoPath,
        'p_memo': (p.memo?.trim().isEmpty ?? true) ? null : p.memo!.trim(),
        'p_amount': p.amount,
        'p_paid_by': p.paidBy,
        'p_client_request_id': p.clientRequestId,
        'p_no_receipt': p.noReceipt && photoPath == null,
        'p_items': items == null ? null : [for (final it in items) it.toJson(negate: negate)],
        if (purchaseId != null && expectedUpdatedAt != null) 'p_expected_updated_at': expectedUpdatedAt,
      };
      final slip = p.vendorSlipNo?.trim();
      if (cash != null) {
        // 連「這筆錢從哪裡來」一起存（ops 0361、0366）：一個存不成就都不存；單號沒帶＝不動原本的
        final all = {...params, if (slip != null) 'p_vendor_slip_no': slip};
        final old = cash.from == CashFrom.drawer || cash.from == CashFrom.other; // 舊的資料庫只有收銀機、不是收銀機
        id = await (cashSourcesReady || !old
            ? _db.rpc('save_purchase_with_source',
                params: {...all, 'p_source': cash.from.key, 'p_person': cash.from == CashFrom.staff ? cash.personId : null})
            : _db.rpc('save_purchase_with_drawer', params: {...all, 'p_drawer': cash.from == CashFrom.drawer})) as String;
      } else if (purchaseId != null && slip == null) {
        // 舊畫面沒讀取單號時不送這一欄，保留已存的號碼。
        id = await _db.rpc('save_purchase_with_items', params: params) as String;
      } else {
        try {
          id = await _db.rpc('save_purchase_with_items', params: {
            ...params,
            'p_expected_updated_at': expectedUpdatedAt,
            'p_vendor_slip_no': slip,
            if (p.vendorCheck != null) 'p_vendor_check': p.vendorCheck,
          }) as String;
        } on PostgrestException catch (e) {
          // 0321 還沒部署：只有確定沒執行且沒有單號才走舊函式，不能靜默漏存。
          if (e.code != 'PGRST202' || p.vendorCheck != null || (slip?.isNotEmpty ?? false)) rethrow;
          id = await _db.rpc('save_purchase_with_items', params: params) as String;
        }
      }
    } on PostgrestException catch (e) {
      if (photoNew) await _dropReceipt(photoPath!, e);
      if (staleWriteOf(e) case final s?) throw s;
      // 資料庫還沒套用 save_purchase_with_items 函式：明確提示暫停儲存，不要退回舊的分兩步存法
      // （那樣會失去重送防護與交易完整性，審查第三輪要求移除這個退路）
      if (e.code == 'PGRST202' || e.code == '42883') {
        throw Exception('message: 系統更新中，這筆進貨現在還不能存檔，請稍後再試一次；如果一直這樣請聯絡工程師,');
      }
      rethrow;
    }
    // 送貨單照片 → 銷貨單草稿。進貨已存好，這步失敗不影響進貨
    if (purchaseId == null && photoPath != null && p.amount > 0 && p.slipDraft) {
      // 0040：存檔當下就建立草稿（內容由資料庫從這筆進貨讀）
      try {
        await _db.rpc('create_photo_slip_draft', params: {'p_photo_path': photoPath});
        return id;
      } catch (_) {
        // 失敗（例如網路斷了）才放進佇列，由每小時的同步補做（0034）
      }
      try {
        final hex = StringBuffer(r'\x');
        for (final b in p.photoJpeg!) {
          hex.write(b.toRadixString(16).padLeft(2, '0'));
        }
        await _db.from('slip_photo_queue').insert({
          'store_id': p.storeId,
          'photo_path': photoPath,
          'image': hex.toString(),
          'vendor_name': (p.slipVendor?.trim().isEmpty ?? true) ? null : p.slipVendor!.trim(),
          'amount': p.amount,
          'purchase_date': _day.format(p.purchaseDate),
        });
      } catch (_) {}
    }
    return id;
  }

  @override
  Future<void> addPurchasePhoto(String storeId, Purchase seen, Uint8List jpeg, {bool slipDraft = false}) async {
    final version = seen.updatedAtRaw;
    if (version == null) throw const StaleWrite(purchasePhotoStaleText); // 沒有版本就比不出有沒有被改過
    // 路徑規則：receipts/{店家 id}/slips/…（資料庫與 Storage 權限都會檢查）
    final path = '$storeId/slips/${const Uuid().v4()}.jpg';
    await _db.storage.from('receipts').uploadBinary(path, jpeg, fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false));
    try {
      // 還是畫面上看到的那一筆、本來沒有照片才掛：拍照時別台改了廠商或金額，不會把單據掛到改過的那筆（Codex P1）；
      // 兩支手機同時補拍，後到的也不會蓋掉前一張
      final r = await _db
          .from('purchases')
          .update({'photo_path': path, 'no_receipt': false})
          .eq('id', seen.id)
          .eq('store_id', storeId)
          .eq('updated_at', version)
          .isFilter('photo_path', null)
          .select('id, amount');
      if (r.isEmpty) {
        // 確定沒有掛上去（別台改過了、已經有照片）：剛上傳的這張收掉
        await _db.storage.from('receipts').remove([path]).then<void>((_) {}, onError: (_) {});
        throw const StaleWrite(purchasePhotoStaleText);
      }
      if (slipDraft && toDouble(r.first['amount']) > 0) {
        try {
          await _db.rpc('create_photo_slip_draft', params: {'p_photo_path': path});
        } catch (_) {} // 照片已經掛好了，草稿沒建成不影響進貨
      }
    } catch (e) {
      // 資料庫明確拒絕才刪照片；斷線、不知道有沒有存成的先留著，不然進貨會指到一張不見的照片（Codex P1）
      await _dropReceipt(path, e);
      rethrow;
    }
  }

  @override
  Future<SlipReading> readSlip(String storeId, String image) async {
    try {
      final r = await _db.functions.invoke('slip-read', body: {'store_id': storeId, 'image': image});
      final data = r.data;
      if (data is Map && data['ok'] == true) return SlipReading.fromJson(Map<String, dynamic>.from(data));
      throw Exception('message: ${data is Map && data['error'] is String ? data['error'] : '這張照片讀不出來，請手動輸入'},');
    } on FunctionException catch (e) {
      final d = e.details;
      final msg = d is Map && d['error'] is String
          ? d['error'] as String
          : e.status == 404
              ? '拍照辨識還沒開通，請手動輸入'
              : '暫時無法辨識，請手動輸入';
      throw Exception('message: $msg,');
    }
  }

  @override
  Future<List<QuoteLine>> purchaseQuoteLines(String storeId) => readQuoteLines(_db.rest, storeId, now: DateTime.now());

  @override
  Future<List<QuoteLine>> purchaseQuotePast(String storeId) => readQuoteLines(_db.rest, storeId, now: DateTime.now(), past: true);

  @override
  Future<List<QuoteEdit>> purchaseQuoteEdits(String storeId) async {
    // 每一項決定過都有一列，會越積越多：讀到完
    Future<List<Map<String, dynamic>>> read(String cols) => readAllPages((from, to) async =>
        await _db.from('purchase_quote_edits').select(cols).eq('store_id', storeId).order('item_key', ascending: true).range(from, to));
    try {
      var rows = const <Map<String, dynamic>>[];
      // 資料庫還沒更新的少讀幾欄：same_as（0379）、grp 和 manual（0107）
      for (final more in const [', grp, manual, same_as', ', grp, manual', '']) {
        try {
          rows = await read('item_key, name, unit, unit_price, as_of, as_of_at, hidden, updated_name, updated_at$more');
          break;
        } on PostgrestException catch (e) {
          if (more.isEmpty || (e.code != '42703' && e.code != 'PGRST204')) rethrow;
        }
      }
      return [
        for (final r in rows)
          QuoteEdit(
            key: r['item_key'] as String,
            name: r['name'] as String?,
            unit: r['unit'] as String?,
            unitPrice: r['unit_price'] == null ? null : toDouble(r['unit_price']),
            asOf: r['as_of'] == null ? null : DateTime.parse(r['as_of'] as String),
            asOfAt: r['as_of_at'] == null ? null : DateTime.parse(r['as_of_at'] as String),
            hidden: r['hidden'] as bool? ?? false,
            by: r['updated_name'] as String?,
            group: r['grp'] as String?,
            manual: r['manual'] as bool? ?? false,
            sameAs: r['same_as'] as String?,
            seen: r['updated_at'] as String?,
          ),
      ];
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST205' || e.code == '42P01') return const []; // 資料庫還沒更新（0105 之前）
      rethrow;
    }
  }

  @override
  Future<Map<String, String>> savePurchaseQuoteEdits(String storeId, List<QuoteEdit> edits,
          {Map<String, String?> seen = const {}, List<String> gone = const []}) =>
      saveQuoteEdits(_db.rest, storeId, edits, seen: seen, gone: gone);

  @override
  Future<List<PurchaseItem>> purchaseItems(String purchaseId) async {
    final rows = await _db
        .from('purchase_items')
        .select('item_name, qty, unit, unit_price, product_id, stock_qty, source')
        .eq('purchase_id', purchaseId)
        .order('line_no', ascending: true, nullsFirst: false)
        .order('item_name', ascending: true);
    return rows.map(PurchaseItem.fromRow).toList();
  }

  @override
  Future<void> deletePurchase(String purchaseId) async {
    final rows = await _db.from('purchases').delete().eq('id', purchaseId).select('id');
    if (rows.isEmpty) throw Exception('message: 沒有權限刪除這筆進貨（只有建立的人或老闆、店長可以刪）,');
  }


  @override
  Future<Purchase?> setReconciled(String purchaseId, bool reconciled) async {
    final rows = await _purchaseRows((slip) => _db
        .from('purchases')
        .update({'reconciled': reconciled})
        .eq('id', purchaseId)
        .select('id, purchase_date, category_code, memo, amount, paid_by, reconciled, source, superseded_by, excel_covered_at, '
            'created_by, vendor_name, no_receipt, photo_path, updated_at$slip, period_month, suppliers!purchases_supplier_same_store(name)'));
    if (rows.isEmpty) throw Exception('message: 沒有權限修改這筆進貨（可能已核銷或已鎖帳）,');
    return Purchase.fromRow(rows.first);
  }

  /// 日報表匯入的那筆沒有照片時，帶上被它取代的 App 暫記的照片（同一筆進貨）
  static List<Purchase> _withPhotos(List<Purchase> list) {
    final byImport = <String, String>{};
    for (final p in list) {
      if (p.supersededBy != null && p.photoPath != null) byImport.putIfAbsent(p.supersededBy!, () => p.photoPath!);
    }
    for (final p in list) {
      if (p.photoPath == null && byImport.containsKey(p.id)) p.photoPath = byImport[p.id];
    }
    return list;
  }

  // ---------------- 盤點 ----------------
  @override
  Future<List<Product>> products(String storeId) async {
    // 只列出員工有權限的欄位（cost_price 員工不可讀，不能用 select *）
    Future<List<Map<String, dynamic>>> read(String cols) =>
        _db.from('products').select(cols).eq('store_id', storeId).eq('active', true).order('category', ascending: true).order('name', ascending: true);
    List<Map<String, dynamic>> rows;
    try {
      rows = await read('id, name, category, unit, par_level, count_cycle');
    } on PostgrestException catch (e) {
      if (e.code != '42703' && e.code != 'PGRST204') rethrow; // 資料庫還沒有 count_cycle（0104 之前）
      rows = await read('id, name, category, unit, par_level');
    }
    return rows
        .map((r) => Product(r['id'] as String, r['name'] as String, r['category'] as String, r['unit'] as String,
            parLevel: r['par_level'] == null ? null : toDouble(r['par_level']),
            countCycle: r['count_cycle'] as String?))
        .toList();
  }

  // ---------------- 進貨加進庫存、叫貨單（0203） ----------------
  @override
  Future<StockReceiveHistory> stockReceiveHistory(String storeId, String purchaseId) =>
      StockReceiveHistory.load(_db.rest, purchaseId);

  @override
  Future<List<StockReceiveLine>> stockReceiveLines(String purchaseId) async {
    final items = await _db
        .from('purchase_items')
        .select('id, item_name, qty, unit, stock_qty')
        .eq('purchase_id', purchaseId)
        .order('line_no', ascending: true, nullsFirst: false)
        .order('item_name', ascending: true);
    final done = <String, Map<String, dynamic>>{};
    final rows = await _db.from('purchase_stock_lines').select('item_id, product_id, stock_qty').eq('purchase_id', purchaseId);
    for (final r in rows) {
      done[r['item_id'] as String] = r;
    }
    return [
      for (final r in items)
        if (!isDiffLine(r['item_name'] as String) && r['stock_qty'] == null)
          StockReceiveLine(
            itemId: r['id'] as String,
            name: r['item_name'] as String,
            qty: toDouble(r['qty']),
            unit: r['unit'] as String?,
            done: done.containsKey(r['id']),
            productId: done[r['id']]?['product_id'] as String?,
            stockQty: done[r['id']]?['stock_qty'] == null ? null : toDouble(done[r['id']]!['stock_qty']),
          ),
    ];
  }

  @override
  Future<int> receiveStock(String purchaseId, List<StockReceiveDecision> lines) async {
    final n = await _db.rpc('purchase_stock_receive',
        params: {'p_purchase': purchaseId, 'p_lines': [for (final l in lines) l.toJson()]});
    return (n as num).toInt();
  }

  @override
  Future<List<PendingStockPurchase>> pendingStockPurchases(String storeId, DateTime since) async {
    try {
      final rows = await _db.rpc('purchase_stock_pending', params: {'p_store': storeId, 'p_since': _day.format(since)}) as List;
      return [for (final r in rows) PendingStockPurchase.fromRow(Map<String, dynamic>.from(r as Map))];
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883' || e.code == '42501') return const [];
      rethrow;
    }
  }

  @override
  Future<Map<String, String>> stockOrderVendors(String storeId) async {
    try {
      final rows = await _db.rpc('stock_order_vendors', params: {'p_store': storeId}) as List;
      return {for (final r in rows) r['product_id'] as String: r['vendor_name'] as String};
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883' || e.code == '42501') return const {};
      rethrow;
    }
  }

  @override
  Future<Map<String, LastCount>> stockLastCounts(String storeId) async {
    try {
      final rows = await _db.rpc('stock_last_counts', params: {'p_store': storeId}) as List;
      return {
        for (final r in rows)
          r['product_id'] as String: LastCount(
            toDouble(r['qty']),
            DateTime.parse(r['counted_on'] as String),
            at: r['counted_at'] == null ? null : DateTime.parse(r['counted_at'] as String),
            by: r['counted_name'] as String?,
          ),
      };
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
    }
    // 資料庫還沒更新（0104 之前）：用舊的算法，只取盤點那一部分
    final old = await latestStock(storeId);
    return {
      for (final e in old.entries)
        if (e.value.date != null) e.key: LastCount(e.value.counted ?? e.value.qty, e.value.date!),
    };
  }

  @override
  Future<StockSubmitResult> submitStockCount(String storeId, Map<String, double> lines,
      {required String requestId, DateTime? seenAt}) async {
    try {
      final r = await _db.rpc('submit_stock_count', params: {
        'p_store': storeId,
        'p_lines': lines,
        'p_request': requestId,
        'p_loaded_at': seenAt?.toUtc().toIso8601String(),
      }) as Map;
      return StockSubmitResult(
        (r['lines'] as num?)?.toInt() ?? lines.length,
        overlapped: [for (final x in (r['overlapped'] as List? ?? const [])) x as String],
        repeat: r['repeat'] as bool? ?? false,
      );
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
    }
    // 資料庫還沒更新（0104 之前）：照舊一項一項存
    final id = await createStockCount(storeId, null);
    for (final e in lines.entries) {
      await upsertCountLine(id, e.key, e.value);
    }
    await setCountStatus(id, CountStatus.submitted);
    return StockSubmitResult(lines.length);
  }

  @override
  Future<List<PurchaseMatch>> purchaseMatchQueue(String storeId) async {
    try {
      final rows = await _db.rpc('purchase_match_queue', params: {'p_store': storeId}) as List;
      return [for (final r in rows) PurchaseMatch.fromRow(Map<String, dynamic>.from(r as Map))];
    } on PostgrestException catch (e) {
      // 資料庫還沒更新、或不是老闆店長：當作沒有待確認的
      if (e.code == 'PGRST202' || e.code == '42883' || e.code == '42501') return const [];
      rethrow;
    }
  }

  @override
  Future<void> confirmPurchaseMatches(List<String> appIds) async {
    if (appIds.isEmpty) return;
    await _db.rpc('purchase_match_confirm', params: {'p_apps': appIds});
  }

  @override
  Future<void> rejectPurchaseMatch(String appId) => _db.rpc('purchase_match_reject', params: {'p_app': appId});

  @override
  Future<void> dismissUnmatchedPurchase(String appId) =>
      _db.rpc('purchase_unmatched_dismiss', params: {'p_app': appId});

  @override
  Future<Map<String, StockLevel>> latestStock(String storeId) async {
    // 0087：盤點＋之後進貨（資料庫 stock_levels）；資料庫還沒更新時退回只看盤點
    try {
      final rows = await _db.rpc('stock_levels', params: {'p_store': storeId}) as List;
      // 0203 起盤點之後沒有任何進貨／入庫是空白（進了又全退掉是 0）；之前的資料庫一律有值，0 當作沒有
      final nullable = rows.any((r) => r['purchased_qty'] == null);
      return {
        for (final r in rows)
          if (r['counted_on'] != null || (r['purchased_qty'] != null && toDouble(r['purchased_qty']) != 0) ||
              (r['purchased_qty'] != null && nullable))
            r['product_id'] as String: StockLevel(
              toDouble(r['current_qty']),
              r['counted_on'] == null ? null : DateTime.parse(r['counted_on'] as String),
              purchased: toDouble(r['purchased_qty']),
              moved: r['purchased_qty'] != null && (nullable || toDouble(r['purchased_qty']) != 0),
            ),
      };
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
    }
    // 可以只盤一部分，所以要一路往前找，直到每個使用中的品項都找到最近一次（Codex 審查）
    final active = (await _db.from('products').select('id').eq('store_id', storeId).eq('active', true))
        .map((r) => r['id'] as String)
        .toSet();
    final out = <String, StockLevel>{};
    const page = 60;
    for (var from = 0; from < page * 50; from += page) {
      final rows = await _db
          .from('stock_counts')
          .select('biz_date, counted_at, status, stock_count_lines(product_id, qty)')
          .eq('store_id', storeId)
          .inFilter('status', ['submitted', 'approved'])
          .order('counted_at', ascending: false)
          .order('id', ascending: true)
          .range(from, from + page - 1);
      for (final c in rows) {
        final d = DateTime.parse(c['biz_date'] as String);
        for (final l in (c['stock_count_lines'] as List? ?? const [])) {
          out.putIfAbsent(l['product_id'] as String, () => StockLevel(toDouble(l['qty']), d));
        }
      }
      if (rows.length < page || active.every(out.containsKey)) break;
    }
    return out;
  }

  @override
  Future<String> saveProduct(String storeId, Product p, {bool setCycle = false}) async {
    final row = {
      'name': p.name.trim(),
      'category': p.category,
      'unit': p.unit.trim(),
      'par_level': p.parLevel,
      if (setCycle) 'count_cycle': p.countCycle,
    };
    if (p.id.isEmpty) {
      // 同名的品項以前停用過（清單上看不到）：直接恢復那一個，不另外新增（老闆 2026-10-25：新增時一直說已有相同名稱）
      final old = await _db
          .from('products')
          .select('id')
          .eq('store_id', storeId)
          .eq('name', row['name'] as String)
          .eq('active', false)
          .maybeSingle();
      if (old != null) {
        final r = await _db.from('products').update({...row, 'active': true}).eq('id', old['id'] as String).select('id');
        if (r.isEmpty) throw Exception('message: 只有老闆、店長、正職或兼職可以修改品項,');
        return old['id'] as String;
      }
      final ins = await _db.from('products').insert({...row, 'store_id': storeId}).select('id').single();
      return ins['id'] as String;
    } else {
      final r = await _db.from('products').update(row).eq('id', p.id).select('id');
      if (r.isEmpty) throw Exception('message: 只有老闆、店長、正職或兼職可以修改品項,');
      return p.id;
    }
  }

  @override
  Future<void> deactivateProduct(String productId) async {
    final r = await _db.from('products').update({'active': false}).eq('id', productId).select('id');
    if (r.isEmpty) throw Exception('message: 只有老闆、店長、正職或兼職可以停用品項,');
  }

  @override
  Future<List<StockCount>> stockCounts(String storeId) async {
    final rows = await _db
        .from('stock_counts')
        .select('id, biz_date, counted_by, status, note, counted_at, stock_count_lines(count)')
        .eq('store_id', storeId)
        // 盤點紀錄只列算數的（草稿、退回、作廢不佔 30 筆的名額；Codex 審查）
        .inFilter('status', ['submitted', 'approved'])
        .order('counted_at', ascending: false)
        .limit(30);
    return rows.map(StockCount.fromRow).toList();
  }

  @override
  Future<String> createStockCount(String storeId, String? note) async {
    final r = await _db.from('stock_counts').insert({'store_id': storeId, 'note': note}).select('id').single();
    return r['id'] as String;
  }

  @override
  Future<List<CountLine>> countLines(String countId) async {
    final rows = await _db
        .from('stock_count_lines')
        .select('product_id, qty, products!stock_count_lines_product_same_store(name, unit)')
        .eq('count_id', countId);
    return rows.map((r) {
      final p = r['products'] as Map? ?? {};
      return CountLine(r['product_id'] as String, p['name'] as String? ?? '', p['unit'] as String? ?? '', toDouble(r['qty']));
    }).toList()
      ..sort((a, b) => a.productName.compareTo(b.productName));
  }

  @override
  Future<void> upsertCountLine(String countId, String productId, double qty) async {
    await _db
        .from('stock_count_lines')
        .upsert({'count_id': countId, 'product_id': productId, 'qty': qty}, onConflict: 'count_id,product_id');
  }

  @override
  Future<void> setCountStatus(String countId, CountStatus status, {String? voidReason}) async {
    final rows = await _db
        .from('stock_counts')
        .update({'status': status.name, if (voidReason != null) 'void_reason': voidReason})
        .eq('id', countId)
        .select('id');
    if (rows.isEmpty) throw Exception('message: 沒有權限變更這份盤點,');
  }

  // ---------------- 訂位（0050） ----------------
  @override
  Future<ReservationSettings?> reservationSettings(String storeId) async {
    final r = await _db.from('reservation_settings').select().eq('store_id', storeId).maybeSingle();
    return r == null ? null : ReservationSettings.fromRow(r);
  }

  @override
  Future<void> saveReservationSettings(String storeId, Map<String, dynamic> values, {String? expectUpdatedAt}) async {
    var q = _db.from('reservation_settings').update(values).eq('store_id', storeId);
    if (expectUpdatedAt != null) q = q.eq('updated_at', expectUpdatedAt);
    if ((await q.select('store_id')).isNotEmpty) return;
    if (expectUpdatedAt != null) {
      final now = await _db.from('reservation_settings').select('updated_at').eq('store_id', storeId).limit(1);
      if (now.isNotEmpty && now.first['updated_at'] != expectUpdatedAt) throw const StaleWrite('訂位設定剛剛被改過，這次沒有存');
    }
    throw Exception('message: 只有老闆、店長可以修改訂位設定,');
  }

  @override
  Future<int> setTodayWebOff(String storeId, bool off) => _afterUpdate(() async {
        final r = await _db.rpc('booking_today_off', params: {'p_store': storeId, 'p_off': off});
        return ((r is Map ? r['told'] : null) as num?)?.toInt() ?? 0;
      });

  @override
  Uint8List? localBookingAsset(String? path) => null;

  @override
  Future<HomeIconSettings> homeIconSettings(String storeId) async {
    try {
      final row = await _db.from('store_home_icons').select().eq('store_id', storeId).maybeSingle();
      return row == null ? const HomeIconSettings() : HomeIconSettings.fromRow(row);
    } on PostgrestException catch (e) {
      if (_missingTable(e)) return const HomeIconSettings(available: false);
      rethrow;
    }
  }

  @override
  Future<HomeIconSettings> saveHomeIcon(String storeId, {String? logoUrl, String? background, required String? version}) async {
    const stale = StaleWrite('桌面圖示剛被改過，請重新打開再試');
    final table = _db.from('store_home_icons');
    final data = {'logo_url': logoUrl, 'background': background};
    try {
      final row = version == null
          ? await table.insert({'store_id': storeId, ...data}).select().single()
          : await table.update(data).eq('store_id', storeId).eq('updated_at', version).select().maybeSingle();
      if (row == null) throw stale;
      return HomeIconSettings.fromRow(row);
    } on PostgrestException catch (e) {
      if (e.code == '23505') throw stale;
      rethrow;
    }
  }

  @override
  Future<BookingProfile?> bookingProfile(String storeId) async {
    final r = await _db.from('booking_profiles').select().eq('store_id', storeId).maybeSingle();
    return r == null ? null : BookingProfile.fromRow(r);
  }

  @override
  Future<OnboardingStatus> onboardingStatus(String storeId) async {
    final r = await _db.rpc('onboarding_status', params: {'p_store': storeId});
    return OnboardingStatus.fromJson(Map<String, dynamic>.from(r as Map));
  }

  @override
  Future<String> setupOnlineBooking(String storeId,
      {required String slug,
      required String displayName,
      String? address,
      String? phone,
      required List<String> slotTimes,
      List<int> closedWeekdays = const [],
      int? maxGroups,
      int? maxGuests,
      String? sameDayCutoff,
      int? maxParty,
      int? daysAhead}) async {
    final params = {
      'p_store': storeId,
      'p_slug': slug,
      'p_display_name': displayName,
      'p_address': address,
      'p_phone': phone,
      'p_slot_times': slotTimes,
      'p_closed_weekdays': closedWeekdays,
      'p_max_groups': maxGroups,
      'p_max_guests': maxGuests,
      if (maxParty != null) 'p_max_party': maxParty,
      if (daysAhead != null) 'p_days_ahead': daysAhead,
    };
    dynamic r;
    try {
      r = await _db.rpc('onboarding_booking_setup', params: {...params, if (sameDayCutoff != null) 'p_same_day_cutoff': sameDayCutoff});
    } on PostgrestException catch (e) {
      if (sameDayCutoff == null || !_missingFn(e)) rethrow;
      r = await _db.rpc('onboarding_booking_setup', params: params); // 資料庫還沒有 0362：截止時間照原本的預設
    }
    return (r as Map)['slug'] as String;
  }

  @override
  Future<BookingSlugInfo> bookingSlugInfo(String storeId) async {
    final r = await _db.rpc('booking_slug_info', params: {'p_store': storeId});
    return BookingSlugInfo.fromJson(Map<String, dynamic>.from(r as Map));
  }

  @override
  Future<String> changeBookingSlug(String storeId, String slug) async {
    final r = await _db.rpc('booking_slug_change', params: {'p_store': storeId, 'p_slug': slug});
    return (r as Map)['slug'] as String;
  }

  @override
  Future<StartTodoRemote?> startTodoState(String storeId) async {
    try {
      final r = await _db.rpc('start_todo_state', params: {'p_store': storeId});
      if (r is! Map) return null;
      final s = r['state'];
      return (
        state: s is Map ? Map<String, dynamic>.from(s) : <String, dynamic>{},
        revenueDays: (r['revenue_days'] as num?)?.toInt() ?? 0,
      );
    } on PostgrestException catch (e) {
      if (_missingFn(e)) return null; // 資料庫還沒有 0364：照這支手機記的
      rethrow;
    }
  }

  @override
  Future<void> setStartTodoState(String storeId, Map<String, dynamic> patch) =>
      _db.rpc('start_todo_state_set', params: {'p_store': storeId, 'p_patch': patch});

  @override
  Future<DateTime?> storeCreatedAt(String storeId) async {
    final r = await _db.from('stores').select('created_at').eq('id', storeId).maybeSingle();
    final v = r?['created_at'];
    return v is String ? DateTime.tryParse(v)?.toLocal() : null;
  }

  @override
  Future<void> saveBookingProfile(String storeId, BookingProfile p) async {
    // 老闆、店長才寫得進去（RLS）；寫不進去時 upsert 會丟錯，不會靜靜地沒存到
    final rows = await _db.from('booking_profiles').upsert({'store_id': storeId, ...p.toRow()}, onConflict: 'store_id').select('store_id');
    if (rows.isEmpty) throw Exception('message: 只有老闆、店長可以修改訂位頁,');
  }

  @override
  Future<AssistReply> askBookingAssistant(String storeId, String message, List<AssistTurn> history) =>
      _askAssistant('booking-assistant', '訂位設定', storeId, message, history);

  @override
  Future<AssistReply> askShiftAssistant(String storeId, String message, List<AssistTurn> history) =>
      _askAssistant('shift-assistant', '排班條件', storeId, message, history);

  /// 問 AI 設定助理（Edge Function booking-assistant／shift-assistant；回的格式一樣）
  Future<AssistReply> _askAssistant(String fn, String where, String storeId, String message, List<AssistTurn> history) async {
    try {
      final r = await _db.functions.invoke(fn, body: {
        'store_id': storeId,
        'message': message,
        'history': [
          for (final t in history.length > 6 ? history.sublist(history.length - 6) : history)
            {'role': t.fromUser ? 'user' : 'assistant', 'text': t.text},
        ],
      });
      final data = r.data;
      if (data is Map && data['ok'] == true) return AssistReply.fromJson(Map<String, dynamic>.from(data));
      throw Exception('message: ${data is Map && data['error'] is String ? data['error'] : 'AI 助理暫時沒有回應，請稍後再試'},');
    } on FunctionException catch (e) {
      final d = e.details;
      final msg = d is Map && d['error'] is String
          ? d['error'] as String
          : e.status == 404
              ? 'AI 助理還沒開通，請直接在$where裡改'
              : 'AI 助理暫時沒有回應，請稍後再試';
      throw Exception('message: $msg,');
    }
  }

  @override
  Future<void> applyBookingAssist(String storeId, String request, List<AssistChange> changes) async {
    await _db.rpc('booking_assist_apply', params: {
      'p_store': storeId,
      'p_request': request,
      'p_changes': [for (final c in changes) c.raw],
    });
  }

  @override
  Future<List<AssistRecord>> bookingAssistHistory(String storeId) async {
    const fields = 'id, applied_at, request, changes, undone_at';
    Future<List<AssistRecord>> read(String columns) async {
      final rows = await _db
          .from('booking_assist_changes')
          .select(columns)
          .eq('store_id', storeId)
          .order('applied_at', ascending: false)
          .limit(20);
      return [for (final r in rows) AssistRecord.fromRow(r)];
    }

    try {
      return await read('$fields, undo_skipped');
    } on PostgrestException catch (e) {
      if (e.code != '42703' && e.code != 'PGRST204') rethrow;
      return read(fields); // 0315 前沒有跳過的日期清單
    }
  }

  @override
  Future<String?> undoBookingAssist(String id) async {
    final r = await _db.rpc('booking_assist_undo', params: {'p_id': id});
    return bookingUndoNote(r);
  }

  @override
  Future<void> applyShiftAssist(String storeId, String request, List<AssistChange> changes) async {
    await _db.rpc('shift_assist_apply', params: {
      'p_store': storeId,
      'p_request': request,
      'p_changes': [for (final c in changes) c.raw],
    });
  }

  @override
  Future<List<AssistRecord>> shiftAssistHistory(String storeId) async {
    final rows = await _db
        .from('shift_assist_changes')
        .select('id, applied_at, request, changes, undone_at')
        .eq('store_id', storeId)
        .order('applied_at', ascending: false)
        .limit(20);
    return [for (final r in rows) AssistRecord.fromRow(r)];
  }

  @override
  Future<String?> undoShiftAssist(String id) async {
    await _db.rpc('shift_assist_undo', params: {'p_id': id});
    return null;
  }

  @override
  Future<void> applySupportFix(String storeId, String request, List<AssistChange> changes) async {
    await _db.rpc('support_fix_apply', params: {
      'p_store': storeId,
      'p_request': request,
      'p_changes': [for (final c in changes) c.raw],
    });
  }

  @override
  Future<List<AssistRecord>> supportFixHistory(String storeId) async {
    final rows = await _db
        .from('support_fixes')
        .select('id, applied_at, request, changes, undone_at')
        .eq('store_id', storeId)
        .order('applied_at', ascending: false)
        .limit(20);
    return [for (final r in rows) AssistRecord.fromRow(r)];
  }

  @override
  Future<void> undoSupportFix(String id) async {
    await _db.rpc('support_fix_undo', params: {'p_id': id});
  }

  Future<ImportResult> _reservationImport(String storeId, List<ImportRow> rows, String? fileName, String? requestId, bool dry) async {
    final r = await _db.rpc('reservation_import', params: {
      'p_store': storeId,
      'p_rows': [for (final x in rows) x.toJson()],
      'p_file': fileName,
      'p_request': requestId,
      'p_dry_run': dry,
    });
    return ImportResult.fromJson(Map<String, dynamic>.from(r as Map), rows);
  }

  @override
  Future<ImportResult> previewReservationImport(String storeId, List<ImportRow> rows) =>
      _reservationImport(storeId, rows, null, null, true);

  @override
  Future<ImportResult> importReservations(String storeId, List<ImportRow> rows, String? fileName, String requestId) =>
      _reservationImport(storeId, rows, fileName, requestId, false);

  // ---------------- 營收搬家（ops 0168） ----------------
  Future<RevenueImportResult> _revenueImport(
      String storeId, List<RevenueImportRow> rows, String? fileName, String? requestId, bool dry, bool replace,
      [bool replaceImported = false, Map<String, dynamic>? expect]) async {
    final r = await _db.rpc('revenue_import', params: {
      'p_store': storeId,
      'p_rows': [for (final x in rows) x.toJson()],
      'p_file': fileName,
      'p_request': requestId,
      'p_dry_run': dry,
      if (replace) 'p_replace': true, // 沒選取代不帶：資料庫還沒有 0193 也照舊能匯
      if (replaceImported) 'p_replace_imported': true, // ops 0285：沒選不帶，資料庫還沒有 0285 也照舊能匯
      if (!dry && expect != null) 'p_expect': expect, // ops 0308：預覽回了才帶
    });
    return RevenueImportResult.fromJson(Map<String, dynamic>.from(r as Map), rows);
  }

  @override
  Future<RevenueImportResult> previewRevenueImport(String storeId, List<RevenueImportRow> rows,
          {bool replace = false, bool replaceImported = false}) =>
      _revenueImport(storeId, rows, null, null, true, replace, replaceImported);

  @override
  Future<RevenueImportResult> importRevenue(
          String storeId, List<RevenueImportRow> rows, String? fileName, String requestId,
          {bool replace = false, bool replaceImported = false, Map<String, dynamic>? expect}) =>
      _revenueImport(storeId, rows, fileName, requestId, false, replace, replaceImported, expect);

  /// ops 0282：{"map": [{"key", "name", "line"}]} → key → 收款方式 id
  static Map<String, String> _payMapOf(dynamic r) => {
        for (final e in ((r is Map ? r['map'] : null) as List? ?? const []))
          if (e is Map && e['key'] is String && e['line'] is String) e['key'] as String: e['line'] as String,
      };

  @override
  Future<Map<String, String>> revenuePayMap(String storeId) async =>
      _payMapOf(await _db.rpc('revenue_pay_map', params: {'p_store': storeId}));

  @override
  Future<Map<String, String>> saveRevenuePayMap(
      String storeId, List<({String key, String name, String? lineId})> picks) async {
    final r = await _db.rpc('revenue_pay_map_set', params: {
      'p_store': storeId,
      'p_map': [
        for (final p in picks) {'key': p.key, 'name': p.name, 'line': p.lineId}
      ],
    });
    return _payMapOf(r);
  }

  @override
  Future<List<RevenueImportBatch>> revenueImports(String storeId) async {
    final rows = await _db
        .from('revenue_imports')
        .select('id, created_at, file_name, total_rows, inserted, skipped, date_from, date_to, undone_at, undone_count, undone_kept')
        .eq('store_id', storeId)
        .order('created_at', ascending: false)
        .limit(1000); // 每天匯一次也有兩年多；原本只讀 50 批，更早的沒辦法整批復原（GPT CR-AC-42）
    return [for (final r in rows) RevenueImportBatch.fromRow(r)];
  }

  @override
  Future<(int, int, int)> undoRevenueImport(String batchId) async {
    final r = Map<String, dynamic>.from(await _db.rpc('revenue_import_undo', params: {'p_batch': batchId}) as Map);
    return (
      (r['deleted'] as num?)?.toInt() ?? 0,
      (r['kept'] as num?)?.toInt() ?? 0,
      (r['restored'] as num?)?.toInt() ?? 0
    );
  }

  @override
  Future<List<RevenueEntry>> allRevenueEntries(String storeId) async {
    // 資料庫還沒有後來加的欄位（0370、0387）、file_import_id（0168）時：一批一批拿掉再讀一次
    var withFile = true;
    final out = <RevenueEntry>[];
    const page = 1000;
    for (var from = 0;; from += page) {
      final had = _revLevel; // 這一次帶到哪幾欄（別的請求可能剛把它調低了）
      List<Map<String, dynamic>> rows;
      try {
        rows = await _db.from('daily_revenue').select(withFile ? '$_revCols, file_import_id' : _revCols).eq('store_id', storeId).eq('kind', 'daily')
            .order('biz_date', ascending: true).range(from, from + page - 1);
      } on PostgrestException catch (e) {
        if (from != 0 || e.code != '42703' || (had == 0 && !withFile)) rethrow;
        if (had == 0) {
          withFile = false;
        } else if (_revLevel >= had) {
          _revLevel = had - 1;
        }
        from -= page;
        continue;
      }
      out.addAll(rows.map(RevenueEntry.fromRow));
      if (rows.length < page) return out;
    }
  }

  @override
  Future<List<ImportBatch>> reservationImports(String storeId) async {
    final rows = await _db
        .from('reservation_imports')
        .select('id, created_at, file_name, total_rows, inserted, skipped, undone_at, undone_count')
        .eq('store_id', storeId)
        .order('created_at', ascending: false)
        .limit(50);
    return [for (final r in rows) ImportBatch.fromRow(r)];
  }

  @override
  Future<int> undoReservationImport(String batchId) async {
    final r = await _db.rpc('reservation_import_undo', params: {'p_batch': batchId});
    return ((r as Map)['cancelled'] as num?)?.toInt() ?? 0;
  }

  Future<ImportResult> _productImport(String storeId, List<ProductImportRow> rows, String? fileName, String? requestId, bool dry) async {
    final r = await _db.rpc('product_import', params: {
      'p_store': storeId,
      'p_rows': [for (final x in rows) x.toJson()],
      'p_file': fileName,
      'p_request': requestId,
      'p_dry_run': dry,
    });
    return productImportResult(Map<String, dynamic>.from(r as Map), rows);
  }

  @override
  Future<ImportResult> previewProductImport(String storeId, List<ProductImportRow> rows) =>
      _productImport(storeId, rows, null, null, true);

  @override
  Future<ImportResult> importProducts(String storeId, List<ProductImportRow> rows, String? fileName, String requestId) =>
      _productImport(storeId, rows, fileName, requestId, false);

  @override
  Future<List<ImportBatch>> productImports(String storeId) async {
    final rows = await _db
        .from('product_imports')
        .select('id, created_at, file_name, total_rows, inserted, skipped, undone_at, undone_count')
        .eq('store_id', storeId)
        .order('created_at', ascending: false)
        .limit(50);
    return [for (final r in rows) ImportBatch.fromRow(r)];
  }

  @override
  Future<int> undoProductImport(String batchId) async {
    final r = await _db.rpc('product_import_undo', params: {'p_batch': batchId});
    return ((r as Map)['deactivated'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<Map<String, double?>> productCosts(String storeId) async {
    final rows = await _db.from('v_product_costs').select('id, cost_price').eq('store_id', storeId);
    return {for (final r in rows) r['id'] as String: r['cost_price'] == null ? null : toDouble(r['cost_price'])};
  }

  Future<StaffImportResult> _staffImport(String storeId, List<StaffImportRow> rows, String? fileName, String? requestId, bool dry) async {
    final r = await _db.rpc('staff_import', params: {
      'p_store': storeId,
      'p_rows': [for (final x in rows) x.toJson()],
      'p_file': fileName,
      'p_request': requestId,
      'p_dry_run': dry,
    });
    return StaffImportResult.fromJson(Map<String, dynamic>.from(r as Map), rows);
  }

  @override
  Future<StaffImportResult> previewStaffImport(String storeId, List<StaffImportRow> rows) =>
      _staffImport(storeId, rows, null, null, true);

  @override
  Future<StaffImportResult> importStaff(String storeId, List<StaffImportRow> rows, String? fileName, String requestId) =>
      _staffImport(storeId, rows, fileName, requestId, false);

  @override
  Future<List<StaffImportBatch>> staffImports(String storeId) async {
    final rows = await _db
        .from('staff_imports')
        .select('id, created_at, file_name, total_rows, inserted, with_pay, skipped, undone_at, undone_count, undone_kept')
        .eq('store_id', storeId)
        .order('created_at', ascending: false)
        .limit(50);
    return [for (final r in rows) StaffImportBatch.fromRow(r)];
  }

  @override
  Future<StaffImportUndo> undoStaffImport(String batchId) async {
    final r = await _db.rpc('staff_import_undo', params: {'p_batch': batchId});
    return StaffImportUndo.fromJson(Map<String, dynamic>.from(r as Map));
  }

  @override
  Future<List<Reservation>> allReservations(String storeId) async {
    const cols = 'id, slot_date, slot_time, party_size, guest_name, phone, email, note, status, source, email_error, created_at, '
        'requested_party, party_request_status, lang, table_ids, seated_at, cleared_at, walk_in, hidden_at, ref, updated_at';
    // 資料庫還沒有 0148 時讀不到 import_batch_id：拿掉再讀一次
    var select = '$cols, import_batch_id';
    final out = <Reservation>[];
    const page = 1000;
    for (var from = 0;; from += page) {
      List<Map<String, dynamic>> rows;
      try {
        rows = await _db.from('reservations').select(select).eq('store_id', storeId)
            .order('slot_date', ascending: true).order('slot_time', ascending: true).order('id', ascending: true).range(from, from + page - 1);
      } on PostgrestException catch (e) {
        if (from == 0 && select != cols && e.code == '42703') {
          select = cols;
          from -= page;
          continue;
        }
        rethrow;
      }
      out.addAll(rows.map(Reservation.fromRow));
      if (rows.length < page) return out;
    }
  }

  @override
  Future<List<PlatformWish>> platformWishes(String storeId) async {
    const cols = 'id, title, body, author_name, status, reply, created_at, replied_at';
    Future<List<Map<String, dynamic>>> read(String select) => _db
        .from('platform_wishes')
        .select(select)
        .eq('store_id', storeId)
        .order('created_at', ascending: false)
        .limit(1000); // 一個月最多 20 張，夠放 4 年；只讀 200 張的話，平台回覆更早的那張，點通知會找不到（Codex P2）
    List<Map<String, dynamic>> rows;
    try {
      // 需求單（掌櫃客服第 3 輪）多三欄；資料庫還沒更新時退回舊的欄位
      rows = await read('$cols, kind, screen, via');
    } on PostgrestException catch (e) {
      if (e.code != '42703' && e.code != 'PGRST204') rethrow;
      rows = await read(cols);
    }
    return [for (final r in rows) PlatformWish.fromRow(r)];
  }

  // ops 0188：試用與帳號狀態、條款
  static bool _noSubscriptionFn(Object e) {
    final t = e.toString();
    return t.contains('PGRST202') || t.contains('Could not find the function');
  }

  @override
  Future<SubscriptionStatus> subscriptionStatus(String storeId) async {
    try {
      final r = await _db.rpc('subscription_status', params: {'p_store': storeId});
      return r is Map ? SubscriptionStatus.fromJson(Map<String, dynamic>.from(r)) : SubscriptionStatus.none;
    } catch (e) {
      if (_noSubscriptionFn(e)) return SubscriptionStatus.none; // 資料庫還沒有 0188
      rethrow;
    }
  }

  @override
  Future<List<TermsDoc>> termsCurrent() async {
    if (!AppConfig.selfSignup) return const [];
    try {
      final r = await _db.rpc('terms_current');
      return [for (final j in r as List) TermsDoc.fromJson(Map<String, dynamic>.from(j as Map))];
    } catch (_) {
      return const []; // 資料庫還沒有 0364、連不上：照舊，登入後再請他同意
    }
  }

  @override
  Future<List<TermsDoc>> termsPending() async {
    try {
      final r = await _db.rpc('terms_pending');
      return [for (final x in (r as List? ?? const [])) TermsDoc.fromJson(Map<String, dynamic>.from(x as Map))];
    } catch (e) {
      if (_noSubscriptionFn(e)) return const [];
      rethrow;
    }
  }

  @override
  Future<List<TermsDoc>> termsAccept(List<TermsDoc> docs) async {
    final r = await _db.rpc('terms_accept', params: {'p_items': [for (final d in docs) d.toAccept()]});
    return [for (final x in (r as List? ?? const [])) TermsDoc.fromJson(Map<String, dynamic>.from(x as Map))];
  }

  // ---------------- 刪除店家、刪除帳號（ops 0190，公版） ----------------
  @override
  Future<DateTime> closeOrg(String storeId, String confirmName) async {
    final r = await _db.rpc('org_close', params: {'p_store': storeId, 'p_confirm': confirmName});
    return DateTime.parse(r as String).toLocal();
  }

  @override
  Future<void> undoCloseOrg(String storeId) async => await _db.rpc('org_close_undo', params: {'p_store': storeId});

  @override
  Future<void> closeBranch(String storeId, String confirmName) async =>
      await _db.rpc('store_close_branch', params: {'p_store': storeId, 'p_confirm': confirmName});

  @override
  Future<void> reopenBranch(String storeId) async => await _db.rpc('store_reopen_branch', params: {'p_store': storeId});

  @override
  Future<AccountDeleteCheck> accountDeleteCheck() async {
    try {
      final r = await _db.rpc('account_delete_check');
      return r is Map ? AccountDeleteCheck.fromJson(Map<String, dynamic>.from(r)) : const AccountDeleteCheck(allowed: false);
    } catch (e) {
      if (_noSubscriptionFn(e)) return const AccountDeleteCheck(allowed: false); // 資料庫還沒有 0190
      rethrow;
    }
  }

  @override
  Future<void> deleteMyAccount() async {
    try {
      final r = await _db.functions.invoke('delete-account', body: const <String, dynamic>{});
      final d = r.data;
      if (d is Map && d['ok'] == true) return;
      throw AccountDeleteError(d is Map && d['error'] is String ? d['error'] as String : '暫時刪不了，請稍後再試');
    } on FunctionException catch (e) {
      final d = e.details;
      throw AccountDeleteError(d is Map && d['error'] is String
          ? d['error'] as String
          : e.status == 404
              ? '刪除帳號的功能還沒開通，請稍後再試'
              : '暫時連不上，請稍後再試');
    }
  }

  @override
  Future<StoreAiSetting?> storeAiSetting(String storeId) async {
    final row = await _db
        .from('store_ai_settings')
        .select('provider, model, key_last4, verified_at, last_error')
        .eq('store_id', storeId)
        .maybeSingle();
    return row == null ? null : StoreAiSetting.fromRow(row);
  }

  Future<StoreAiResult> _storeAiKey(Map<String, dynamic> body) async {
    try {
      final r = await _db.functions.invoke('store-ai-key', body: body);
      final d = r.data;
      if (d is Map && d['ok'] == true) return StoreAiResult.ok(last4: d['last4'] as String?);
      return StoreAiResult.fail(d is Map && d['error'] is String ? d['error'] as String : '測試失敗，請稍後再試');
    } on FunctionException catch (e) {
      final d = e.details;
      return StoreAiResult.fail(d is Map && d['error'] is String
          ? d['error'] as String
          : e.status == 404
              ? 'AI 設定還沒開通，請稍後再試'
              : '暫時連不上，請稍後再試');
    }
  }

  @override
  Future<StoreAiResult> saveStoreAi(String storeId, StoreAiProvider provider, String model, String key) =>
      _storeAiKey({'op': 'save', 'store_id': storeId, 'provider': provider.name, 'model': model.trim(), 'key': key.trim()});

  @override
  Future<StoreAiResult> testStoreAi(String storeId) => _storeAiKey({'op': 'test', 'store_id': storeId});

  @override
  Future<void> clearStoreAi(String storeId) async {
    await _db.rpc('store_ai_clear', params: {'p_store': storeId});
  }

  @override
  Future<AttendanceSetupStatus> attendanceSetupStatus(String storeId) async {
    final r = await _db.rpc('attendance_setup_status', params: {'p_store': storeId});
    return AttendanceSetupStatus.fromJson(r is Map ? Map<String, dynamic>.from(r) : const {});
  }

  @override
  Future<void> attendanceSetupEnable(String storeId) async {
    await _db.rpc('attendance_setup_enable', params: {'p_store': storeId});
  }

  @override
  Future<String> attendanceKioskInvite(String storeId) async =>
      (await _db.rpc('attendance_kiosk_invite', params: {'p_store': storeId})) as String;

  @override
  Future<StoreLineStatus> storeLineStatus(String storeId) async {
    final r = await _db.rpc('store_line_status', params: {'p_store': storeId});
    return r is Map ? StoreLineStatus.fromJson(Map<String, dynamic>.from(r)) : StoreLineStatus.none;
  }

  Future<StoreLineResult> _storeLineKey(Map<String, dynamic> body) async {
    try {
      final r = await _db.functions.invoke('store-line-key', body: body);
      final d = r.data;
      if (d is Map && d['ok'] == true) {
        return StoreLineResult.ok(
          verified: d['verified'] != false,
          webhookSet: d['webhook_set'] != false,
          webhookUrl: d['webhook_url'] as String?,
          warning: d['warning'] as String?,
        );
      }
      return StoreLineResult.fail(d is Map && d['error'] is String ? d['error'] as String : '驗證失敗，請稍後再試');
    } on FunctionException catch (e) {
      final d = e.details;
      return StoreLineResult.fail(d is Map && d['error'] is String
          ? d['error'] as String
          : e.status == 404
              ? 'LINE 設定還沒開通，請稍後再試'
              : '暫時連不上，請稍後再試');
    }
  }

  @override
  Future<StoreLineResult> saveStoreLine(String storeId, String secret, String token) =>
      _storeLineKey({'op': 'save', 'store_id': storeId, 'secret': secret.trim(), 'token': token.trim()});

  @override
  Future<StoreLineResult> testStoreLine(String storeId) => _storeLineKey({'op': 'test', 'store_id': storeId});

  @override
  Future<void> clearStoreLine(String storeId) async {
    await _db.rpc('store_line_clear', params: {'p_store': storeId});
  }
  @override
  Future<bool> staffMoneyVisible(String storeId) async {
    try {
      return await _db.rpc('staff_money_visible', params: {'p_store': storeId}) as bool? ?? true;
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return true; // 資料庫還沒 0209：照舊看得到
      rethrow;
    }
  }

  @override
  Future<String?> pushPublicKey() async {
    try {
      final k = await _db.rpc('push_public_key');
      return k is String && k.isNotEmpty ? k : null;
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return null; // 資料庫還沒 0212：準備中
      rethrow;
    }
  }

  @override
  Future<void> pushSubscribe({required String endpoint, required String p256dh, required String auth, String? device}) =>
      _db.rpc('push_subscribe', params: {'p_endpoint': endpoint, 'p_p256dh': p256dh, 'p_auth': auth, 'p_device': device});

  @override
  Future<void> pushUnsubscribe(String endpoint) => _db.rpc('push_unsubscribe', params: {'p_endpoint': endpoint});

  @override
  Future<List<PushPref>> pushPrefs() async {
    try {
      return PushPref.listFrom(await _db.rpc('push_prefs'));
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return const []; // 資料庫還沒 0292：照舊只列三種說明
      rethrow;
    }
  }

  @override
  Future<void> pushPrefSet(String kind, bool on) =>
      _db.rpc('push_pref_set', params: {'p_kind': kind, 'p_on': on});

  @override
  Future<bool> pushRegistered(String endpoint) async {
    try {
      // RLS：只讀得到自己的訂閱（0212）
      return await _db.from('push_subscriptions').select('id').eq('endpoint', endpoint).maybeSingle() != null;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<StoreHours?> storeHours(String storeId) async {
    try {
      final r = await _db.rpc('store_hours', params: {'p_store': storeId});
      return r is Map ? StoreHours.fromJson(Map<String, dynamic>.from(r)) : null;
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return null; // 資料庫還沒 0215：不顯示
      rethrow;
    }
  }

  @override
  Future<StoreHours> setStoreHours(String storeId,
      {required List<int> closed, String? open, String? close, Map<int, List<HoursPart>>? days}) async {
    final params = {'p_store': storeId, 'p_closed': closed, 'p_open': open, 'p_close': close};
    Object? r;
    try {
      r = await _db.rpc('store_hours_set', params: {
        ...params,
        'p_days': days == null
            ? null
            : {for (final e in days.entries) '${e.key}': [for (final (o, c) in e.value) [o, c]]},
      });
    } on PostgrestException catch (e) {
      // 資料庫還沒有 0339：每天一樣的照舊存
      if (days != null || (e.code != 'PGRST202' && e.code != '42883')) rethrow;
      r = await _db.rpc('store_hours_set', params: params);
    }
    return StoreHours.fromJson(Map<String, dynamic>.from(r as Map));
  }

  @override
  Future<AttendanceSettings> attendanceSettings(String storeId) async {
    final r = await _db.rpc('attendance_settings', params: {'p_store': storeId});
    final rows = r is List ? r : const [];
    return rows.isEmpty ? AttendanceSettings.fallback : AttendanceSettings.fromJson(Map<String, dynamic>.from(rows.first as Map));
  }

  @override
  Future<void> saveAttendanceSettings(String storeId, Map<String, Object?> changes) async {
    if (changes.isEmpty) return;
    await _db.rpc('attendance_settings_set', params: {'p_store': storeId, 'p_changes': changes});
  }


  @override
  Future<String> uploadBookingAsset(String storeId, String kind, Uint8List bytes, String contentType) async {
    final ext = switch (contentType) { 'image/png' => 'png', 'image/webp' => 'webp', _ => 'jpg' };
    final path = newBookingAssetPath(storeId, kind, ext);
    await _db.storage.from('booking-assets').uploadBinary(path, bytes,
        fileOptions: FileOptions(contentType: contentType, upsert: false, cacheControl: '31536000'));
    return path;
  }

  @override
  Future<void> deleteBookingAsset(String path) async {
    try {
      await _db.storage.from('booking-assets').remove([path]);
    } catch (_) {
      // 刪不掉（例如還在用、沒網路）就留著；每家店最多 30 張
    }
  }

  @override
  Future<List<Reservation>> reservations(String storeId, DateTime from, DateTime to) => _readReservations((select) => _db
      .from('reservations')
      .select(select)
      .eq('store_id', storeId)
      .gte('slot_date', _day.format(from))
      .lte('slot_date', _day.format(to))
      .order('slot_date', ascending: true)
      .order('slot_time', ascending: true)
      .order('created_at', ascending: true));

  @override
  Future<List<Reservation>> searchReservations(String storeId, String query) {
    final digits = reservationSearchDigits(query);
    if (digits == null && !canSearchReservations(query)) return Future.value(const []);
    return _readReservations((select) {
      final q = _db.from('reservations').select(select).eq('store_id', storeId);
      return (digits != null ? q.like('phone_digits', '%$digits%') : q.ilike('guest_name', reservationNamePattern(query)))
          .order('slot_date', ascending: false)
          .order('slot_time', ascending: false)
          .limit(reservationSearchMax);
    });
  }

  Future<List<Reservation>> _readReservations(Future<List<Map<String, dynamic>>> Function(String select) read) async {
    const cols = 'id, slot_date, slot_time, party_size, guest_name, phone, email, note, status, source, email_error, created_at, '
        'requested_party, party_request_status, party_request_count, lang, table_ids, seated_at, cleared_at, walk_in, hidden_at, ref, updated_at';
    // 「待確認」（ops 0244 noshow_check）、寄給客人的信（ops 0362）要一起讀；資料庫還沒有那幾欄就少帶一點再讀
    const tries = ['$cols, noshow_check, guest_mail, guest_mail_sent_at', '$cols, noshow_check', cols];
    for (final select in tries) {
      try {
        return (await read(select)).map(Reservation.fromRow).toList();
      } on PostgrestException catch (e) {
        if (e.code != '42703' || select == tries.last) rethrow;
      }
    }
    return const [];
  }

  @override
  Future<List<StaffCancelRow>> cancelReservations(String storeId, List<Reservation> list, {bool notify = false, bool sorry = false, String? note}) async {
    final out = <StaffCancelRow>[];
    // 一次最多 200 組（資料庫的上限）
    for (var i = 0; i < list.length; i += 200) {
      final part = list.skip(i).take(200).toList();
      try {
        final r = await _db.rpc('reservation_staff_cancel', params: {
          'p_store': storeId,
          'p_items': [for (final x in part) {'id': x.id, 'at': x.updatedAtRaw}],
          'p_notify': notify,
          'p_note': note,
          'p_sorry': sorry,
        });
        out.addAll([for (final x in (r as Map)['rows'] as List) StaffCancelRow.fromRow(Map<String, dynamic>.from(x as Map))]);
      } on PostgrestException catch (e) {
        if (!_missingFn(e)) rethrow;
        // 資料庫還沒有 0362：照舊只取消、不寄信，跟店家說要打電話
        for (final x in part) {
          try {
            await updateReservation(x.id, {'status': 'cancelled'}, expectUpdatedAt: x.updatedAtRaw);
            out.add(StaffCancelRow(x.id, 'cancelled', notify ? 'failed' : 'off'));
          } on StaleWrite {
            out.add(StaffCancelRow(x.id, 'changed', 'off'));
          }
        }
      }
    }
    return out;
  }

  @override
  Future<String> mailReservationChange(Reservation before, {String? note}) async {
    try {
      return await _db.rpc('reservation_change_mail', params: {
        'p_id': before.id,
        'p_from': {'date': _day.format(before.date), 'time': before.time, 'party': before.party},
        'p_note': note,
      }) as String;
    } on PostgrestException catch (e) {
      if (_missingFn(e)) return 'failed'; // 資料庫還沒有 0362
      rethrow;
    }
  }

  @override
  Future<void> addReservation(String storeId,
      {required DateTime date, required String time, required int party, required String name, required String phone, String? email, String? note, List<String> tableIds = const [], bool walkIn = false, bool allowOver = false}) async {
    // 跟客人網路訂位用同一把鎖，鎖住後再算一次名額（ops 0308，GPT CR-BK-08）
    try {
      await _db.rpc('reservation_staff_add', params: {
        'p_store': storeId,
        'p_row': {
          if (walkIn) 'walk_in': true,
          'slot_date': _day.format(date),
          'slot_time': time,
          'party_size': party,
          'guest_name': name,
          'phone': phone.isEmpty ? null : phone, // 0057 可以不留電話
          if (email != null && email.isNotEmpty) 'email': email,
          if (note != null && note.isNotEmpty) 'note': note,
          if (tableIds.isNotEmpty) 'table_ids': tableIds, // 電話訂位選位置（老闆 2026-10-22）
        },
        'p_allow_over': allowOver,
      });
    } on PostgrestException catch (e) {
      final m = RegExp(r'RESERVATION_FULL：(.+)').firstMatch(e.message);
      if (m != null) throw ReservationFull(m.group(1)!.trim());
      rethrow;
    }
  }

  @override
  Future<void> updateReservation(String id, Map<String, dynamic> values, {String? expectUpdatedAt, bool? restoreAllowOver}) async {
    if (restoreAllowOver != null) {
      try {
        await _db.rpc('reservation_staff_restore', params: {
          'p_id': id, 'p_status': values['status'],
          'p_expect_updated_at': expectUpdatedAt, 'p_allow_over': restoreAllowOver,
        });
      } on PostgrestException catch (e) {
        final m = RegExp(r'RESERVATION_FULL：(.+)').firstMatch(e.message);
        if (m != null) throw ReservationFull(m.group(1)!.trim());
        if (e.message.contains('RESERVATION_CHANGED')) {
          throw const StaleWrite('你打開之後，這筆訂位被別人改過了');
        }
        if (e.code == 'PGRST202') {
          throw Exception('message: 目前無法確認名額，請稍後再試,');
        }
        rethrow;
      }
      return;
    }
    // 帶打開時的修改時間：打開之後別人改過（人數、桌、狀態）就不存（GPT CR-BK-01）
    var q = _db.from('reservations').update(values).eq('id', id);
    if (expectUpdatedAt != null) q = q.eq('updated_at', expectUpdatedAt);
    final rows = await q.select('id');
    if (rows.isEmpty) {
      if (expectUpdatedAt != null) {
        final now = await _db.from('reservations').select('updated_at').eq('id', id).maybeSingle();
        if (now != null && !sameInstant(now['updated_at'] as String?, expectUpdatedAt)) {
          throw const StaleWrite('你打開之後，這筆訂位被別人改過了。為了不蓋掉，這次沒有存');
        }
      }
      throw Exception('message: 沒有權限修改這筆訂位,');
    }
  }

  // ---------------- 0061 時間軸：桌位、現場客 ----------------
  @override
  Future<List<ReservationTable>> reservationTables(String storeId) async {
    final rows = await _db.from('reservation_tables').select().eq('store_id', storeId)
        // supabase 的 order() 預設由大到小，要明確指定由小到大（A1 在最上面）
        .order('sort', ascending: true).order('name', ascending: true);
    return rows.map(ReservationTable.fromRow).toList();
  }

  @override
  Future<void> saveReservationTable(String storeId, ReservationTable t) async {
    final v = {'name': t.name.trim(), 'seats': t.seats, 'combinable': t.combinable, 'sort': t.sort, 'active': t.active, 'floor': t.floor};
    if (t.id.isEmpty) {
      await _db.from('reservation_tables').insert({'store_id': storeId, ...v, if (t.onlyDate != null) 'only_date': _day.format(t.onlyDate!)});
    } else {
      // 換樓層：位置清掉，座位圖會自動放到那層最下面（不會疊到那層原本的桌）
      final cur = await _db.from('reservation_tables').select('floor').eq('id', t.id).maybeSingle();
      final moved = cur != null && cur['floor'] != t.floor;
      final rows = await _db.from('reservation_tables').update({...v, if (moved) 'pos_x': null, if (moved) 'pos_y': null}).eq('id', t.id).select('id');
      if (rows.isEmpty) throw Exception('message: 沒有權限修改桌位,');
    }
  }

  @override
  Future<void> deleteReservationTable(String tableId) async =>
      _db.rpc('reservation_table_delete', params: {'p_table': tableId});

  @override
  Future<List<TableDayOff>> tableDaysOff(String storeId, DateTime from, DateTime to) async {
    final rows = await _db.from('reservation_table_days_off').select('table_id, off_date')
        .eq('store_id', storeId).gte('off_date', _day.format(from)).lte('off_date', _day.format(to)).order('off_date', ascending: true);
    return rows.map(TableDayOff.fromRow).toList();
  }

  @override
  Future<void> setTableDayOff(String tableId, DateTime date, bool off) async =>
      _db.rpc('reservation_table_day_off', params: {'p_table': tableId, 'p_date': _day.format(date), 'p_off': off});

  @override
  Future<void> saveTableLayout(String storeId, List<ReservationTable> tables) async {
    for (final t in tables) {
      if (t.id.isEmpty) continue;
      final v = <String, dynamic>{'pos_x': t.posX, 'pos_y': t.posY, 'w': t.w, 'h': t.h, 'shape': t.shape, 'floor': t.floor};
      List rows;
      try {
        rows = await _db.from('reservation_tables').update(v).eq('id', t.id).eq('store_id', storeId).select('id');
      } catch (e) {
        // 資料庫還沒加 shape／floor 欄位時，先只存位置（桌形、樓層之後再補）
        final msg = '$e';
        final missing = ['shape', 'floor'].where((k) => msg.contains(k)).toList();
        if (missing.isEmpty) rethrow;
        v.removeWhere((k, _) => missing.contains(k));
        rows = await _db.from('reservation_tables').update(v).eq('id', t.id).eq('store_id', storeId).select('id');
      }
      if (rows.isEmpty) throw Exception('message: 沒有權限修改桌位,');
    }
  }

  @override
  Future<void> addWalkIn(String storeId,
      {required DateTime date, required String time, required int party, required String name, required List<String> tableIds}) async {
    await _db.from('reservations').insert({
      'store_id': storeId,
      'slot_date': _day.format(date),
      'slot_time': time,
      'party_size': party,
      'guest_name': name,
      'phone': null,
      'source': 'app',
      'status': 'arrived',
      'walk_in': true,
      'table_ids': tableIds,
    });
  }

  // ---------------- 0052 特殊日期、熟客 ----------------
  @override
  Future<List<ReservationSpecialDay>> specialDays(String storeId, DateTime from, DateTime to) async {
    final rows = await _db
        .from('reservation_special_days')
        .select()
        .eq('store_id', storeId)
        .gte('day', _day.format(from))
        .lte('day', _day.format(to))
        .order('day', ascending: true);
    return rows.map(ReservationSpecialDay.fromRow).toList();
  }

  @override
  Future<void> saveSpecialDay(String storeId, ReservationSpecialDay d) async {
    final row = <String, dynamic>{
      'closed_before_holiday': d.closedBeforeHoliday,
      'store_id': storeId,
      'day': _day.format(d.day),
      'closed': d.closed,
      'max_groups': d.maxGroups,
      'max_guests': d.maxGuests,
      'max_large': d.maxLarge,
      'note': d.note,
      'closed_slots': d.closedSlots,
    };
    Future<void> save() async {
      final expected = d.updatedAtRaw;
      if (expected == null) {
        await _db.from('reservation_special_days').upsert(row, onConflict: 'store_id,day');
        return;
      }
      final saved = await _db.from('reservation_special_days').update(row)
          .eq('store_id', storeId).eq('day', _day.format(d.day)).eq('updated_at', expected).select('day');
      if (saved.isEmpty) throw const StaleWrite('這天的設定已變更，請重新確認');
    }
    try {
      await save();
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST204' && e.code != '42703') rethrow;
      // 舊資料庫沒有關時段這一欄（ops 0365）：有要關的不能默默當成沒關
      if (d.closedSlots.isNotEmpty) throw Exception('message: 系統正在更新，請過幾分鐘再試一次,');
      row.remove('closed_slots');
      try {
        await save();
      } on PostgrestException catch (e) {
        // 舊資料庫沒有前況欄位，照舊保存說明，取消公休時再問。
        if (e.code != 'PGRST204' && e.code != '42703') rethrow;
        row.remove('closed_before_holiday');
        await save();
      }
    }
  }

  @override
  Future<void> deleteSpecialDay(String storeId, DateTime day, {String? expectUpdatedAt}) async {
    var query = _db.from('reservation_special_days').delete().eq('store_id', storeId).eq('day', _day.format(day));
    if (expectUpdatedAt != null) query = query.eq('updated_at', expectUpdatedAt);
    final r = await query.select('day');
    if (r.isEmpty && expectUpdatedAt != null) throw const StaleWrite('這天的設定已變更，請重新確認');
    if (r.isEmpty) throw Exception('message: 只有老闆、店長可以刪除特殊日期,');
  }

  @override
  Future<Map<String, GuestStats>> guestStats(String storeId, Set<String> phoneDigits) async {
    final list = phoneDigits.where((p) => p.length >= 8).toList();
    if (list.isEmpty) return {};
    Future<List<Map<String, dynamic>>> visits(String cols) =>
        _db.from('reservations').select(cols).eq('store_id', storeId).inFilter('phone_digits', list);
    const cols = 'phone_digits, status, slot_date, auto_noshow';
    final r = await Future.wait<dynamic>([
      // 標成未到的時間（ops 0369）；資料庫還沒有那一欄就少帶一點
      visits('$cols, no_show_at').onError<PostgrestException>((e, _) => e.code == '42703' ? visits(cols) : throw e),
      _db.from('reservation_guests').select().eq('store_id', storeId).inFilter('phone_digits', list),
    ]);
    final profiles = {for (final g in (r[1] as List)) (g['phone_digits'] as String): GuestProfile.fromRow(g as Map<String, dynamic>)};
    final out = <String, GuestStats>{};
    for (final p in list) {
      final reset = profiles[p]?.noshowResetAt;
      final resetDay = reset == null ? null : DateTime(reset.year, reset.month, reset.day);
      var visits = 0, noShows = 0;
      for (final x in (r[0] as List).where((x) => x['phone_digits'] == p)) {
        if (x['status'] == 'arrived') visits++;
        // 系統自動標的未到不算（ops 0219；掌櫃功能測試第二輪 #6：設定寫不算，卡片卻寫「未到 1 次」）
        if (x['status'] == 'no_show' && x['auto_noshow'] != true) {
          // 解除之後才標的才算；以前標的沒有記時間，照訂位日期比（同資料庫 app.reservation_noshows；B-90）
          final at = DateTime.tryParse(x['no_show_at'] as String? ?? '');
          final d = DateTime.parse(x['slot_date'] as String);
          if (reset == null || (at != null ? at.isAfter(reset) : d.isAfter(resetDay!))) noShows++;
        }
      }
      out[p] = GuestStats(visits, noShows, profiles[p]);
    }
    return out;
  }

  @override
  Future<void> decidePartyRequest(String id, bool approve, int expectedParty) async {
    await _db.rpc('decide_party_request', params: {'p_id': id, 'p_approve': approve, 'p_expected': expectedParty});
  }

  @override
  Future<void> saveGuestProfile(String storeId, GuestProfile g, {bool resetNoshow = false}) async {
    await _db.from('reservation_guests').upsert({
      'store_id': storeId,
      'phone_digits': g.phoneDigits,
      'tags': g.tags,
      'note': (g.note ?? '').trim().isEmpty ? null : g.note!.trim(),
      if (resetNoshow) 'noshow_reset_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'store_id,phone_digits');
  }

  // ---------------- 功能許願（0069） ----------------
  @override
  Future<List<ChangeRequest>> changeRequests(String storeId) async {
    final rows = await _db
        .from('change_requests')
        .select('id, store_id, title, requested_by, requester_name, status, preview_url, pr_number, last_error, run_count, '
            'created_at, updated_at, run_started_at')
        .eq('store_id', storeId)
        .order('created_at', ascending: false)
        .limit(50);
    return _rows(rows).map(ChangeRequest.fromRow).toList();
  }

  @override
  Future<List<ChangeMessage>> changeMessages(String requestId) async {
    final rows = await _db
        .from('change_request_messages')
        .select('id, kind, author_name, body, created_at')
        .eq('request_id', requestId)
        .order('id', ascending: true);
    // 附的照片（0071）；資料庫還沒更新時就當沒有照片
    final photos = <int, List<String>>{};
    try {
      final ps = await _db
          .from('change_request_photos')
          .select('id, message_id')
          .eq('request_id', requestId)
          .order('created_at', ascending: true);
      for (final p in _rows(ps)) {
        (photos[(p['message_id'] as num).toInt()] ??= []).add(p['id'] as String);
      }
    } catch (_) {}
    return _rows(rows)
        .map((r) => ChangeMessage.fromRow(r, photoIds: photos[(r['id'] as num).toInt()] ?? const []))
        .toList();
  }

  @override
  Future<Uint8List> changePhoto(String photoId) async {
    final b64 = await _db.rpc('cr_photo', params: {'p_photo': photoId}) as String;
    return base64Decode(b64);
  }

  @override
  Future<ChangeQuota> changeQuota(String storeId) async {
    final r = await _db.rpc('cr_quota', params: {'p_store': storeId});
    final m = _row(r is List ? (r.isEmpty ? null : r.first) : r) ?? const {};
    return ChangeQuota((m['used'] as num?)?.toInt() ?? 0, (m['monthly_limit'] as num?)?.toInt());
  }

  @override
  Future<String> createChangeRequest(String storeId, String body, {List<String> photos = const []}) async =>
      await _db.rpc('cr_create', params: {
        'p_store': storeId,
        'p_body': body,
        if (photos.isNotEmpty) 'p_photos': [for (final p in photos) _b64(p)],
      }) as String;

  /// data URL → 純 base64
  static String _b64(String dataUrl) => dataUrl.contains(',') ? dataUrl.substring(dataUrl.indexOf(',') + 1) : dataUrl;

  @override
  Future<void> followupChangeRequest(String requestId, String body, {List<String> photos = const []}) =>
      _db.rpc('cr_followup', params: {
        'p_id': requestId,
        'p_body': body,
        if (photos.isNotEmpty) 'p_photos': [for (final p in photos) _b64(p)],
      });

  @override
  Future<void> submitChangeRequest(String requestId) => _db.rpc('cr_submit', params: {'p_id': requestId});

  @override
  Future<void> approveChangeRequest(String requestId) => _db.rpc('cr_approve', params: {'p_id': requestId});

  @override
  Future<void> returnChangeRequest(String requestId, String reason) =>
      _db.rpc('cr_return', params: {'p_id': requestId, 'p_reason': reason});

  @override
  Future<void> cancelChangeRequest(String requestId) => _db.rpc('cr_cancel', params: {'p_id': requestId});

  @override
  Future<void> kickChangeRequests() async {
    try {
      await _db.functions.invoke('change-request', body: {'op': 'kick'});
    } catch (_) {
      // 派工失敗不影響畫面；下次打開許願頁會再試
    }
  }

  // ---------------- 打卡、員工資料（ops 0109） ----------------
  List<Map<String, dynamic>> _rpcRows(dynamic raw) => _rows(raw ?? const []);
  Map<String, dynamic> _rpcOne(dynamic raw) {
    final rows = _rpcRows(raw);
    if (rows.isEmpty) throw Exception('message: 資料庫沒有回應,');
    return rows.first;
  }

  @override
  Future<AttendanceMe?> attendanceMe(String storeId) async {
    try {
      return AttendanceMe.fromRow(_rpcOne(await _db.rpc('attendance_me', params: {'p_store': storeId})));
    } on PostgrestException catch (e) {
      // 資料庫還沒有 0109（函式不存在）：不顯示打卡
      if (e.code == 'PGRST202' || e.code == '42883') return null;
      rethrow;
    }
  }

  @override
  Future<PunchResult> punch(PunchLink link) async => PunchResult.fromRow(_rpcOne(await _db.rpc('attendance_punch',
      params: {'p_kiosk': link.kiosk, 'p_window': link.window, 'p_code': link.code})));

  @override
  Future<List<MyAttendanceRecord>> myAttendance(String storeId, DateTime from, DateTime to) async => _rpcRows(
          await _db.rpc('attendance_my_records', params: {'p_store': storeId, 'p_from': _day.format(from), 'p_to': _day.format(to)}))
      .map(MyAttendanceRecord.fromRow)
      .toList();

  @override
  Future<String> requestAmendment(String storeId, String personId, String punchType, DateTime at, String reason,
          {bool fromSchedule = false}) async =>
      await _db.rpc('attendance_request_amendment', params: {
        'p_store': storeId,
        'p_person': personId,
        'p_type': punchType,
        'p_at': at.toUtc().toIso8601String(),
        'p_reason': reason,
        if (fromSchedule) 'p_prefill': 'schedule',
      }) as String;

  @override
  Future<bool> amendFor(String storeId, String personId, String punchType, DateTime at, String reason,
      {bool fromSchedule = false, String? requestId}) async {
    final r = await _db.rpc(requestId == null ? 'attendance_amend_for' : 'attendance_amend_for_once', params: {
      if (requestId != null) 'p_request': requestId,
      'p_store': storeId,
      'p_person': personId,
      'p_type': punchType,
      'p_at': at.toUtc().toIso8601String(),
      'p_reason': reason,
      if (fromSchedule) 'p_prefill': 'schedule',
    }) as Map<String, dynamic>;
    return r['approved'] == true;
  }

  @override
  Future<void> cancelAmendment(String id) => _db.rpc('attendance_cancel_amendment', params: {'p_id': id});

  @override
  Future<void> decideAmendment(String id, bool approve, {String? note}) => _db.rpc('attendance_decide_amendment',
      params: {'p_id': id, 'p_approve': approve, if (note != null && note.isNotEmpty) 'p_note': note});

  @override
  Future<void> reviewPunch(String punchId, bool confirm, String reason) => _db.rpc('attendance_review_punch',
      params: {'p_punch': punchId, 'p_decision': confirm ? 'confirmed' : 'rejected', 'p_reason': reason});

  @override
  Future<void> correctPunchType(String punchId, String type, String reason) => _db.rpc('attendance_review_punch',
      params: {'p_punch': punchId, 'p_decision': type == 'in' ? 'as_in' : 'as_out', 'p_reason': reason});

  @override
  Future<List<PunchHistoryEntry>> punchHistory(String punchId) async =>
      _rpcRows(await _db.rpc('attendance_punch_history', params: {'p_punch': punchId})).map(PunchHistoryEntry.fromRow).toList();

  @override
  Future<List<AttendancePerson>> attendancePeople(String storeId, DateTime from, DateTime to) async =>
      _rpcRows(await _db.rpc('attendance_people', params: _range(storeId, from, to))).map(AttendancePerson.fromRow).toList();

  Map<String, dynamic> _range(String storeId, DateTime from, DateTime to) =>
      {'p_store': storeId, 'p_from': _day.format(from), 'p_to': _day.format(to)};

  @override
  Future<List<AttendanceTodo>> attendanceTodo(String storeId, DateTime from, DateTime to) =>
      loadAttendanceTodo((fn) => _db.rpc(fn, params: _range(storeId, from, to)));

  @override
  Future<List<TodoFailure>> confirmTodos(String storeId, List<AttendanceTodo> items) async {
    const most = 200; // 資料庫一次最多 300 筆
    final bad = <TodoFailure>[];
    for (var i = 0; i < items.length; i += most) {
      final part = items.sublist(i, i + most > items.length ? items.length : i + most);
      final List<Map<String, dynamic>> rows;
      try {
        rows = _rpcRows(await _db.rpc('attendance_todo_confirm', params: {
          'p_store': storeId,
          'p_items': [
            for (final t in part)
              {'person': t.personId, 'date': _day.format(t.businessDate), 'keys': [for (final x in t.issues) x.key]},
          ],
        }));
      } on PostgrestException catch (e) {
        if (e.code == 'PGRST202' || e.code == '42883') throw Exception('message: 系統正在更新，請過幾分鐘再試一次,');
        rethrow;
      }
      bad.addAll([
        for (final r in rows)
          if (r['ok'] != true)
            (personId: r['person_id'] as String, businessDate: DateTime.parse(r['business_date'] as String), reason: r['reason'] as String? ?? ''),
      ]);
    }
    return bad;
  }

  @override
  Future<List<AttendanceConfirmed>> attendanceConfirmed(String storeId, DateTime from, DateTime to) async =>
      _rpcRows(await _db.rpc('attendance_confirmed', params: _range(storeId, from, to))).map(AttendanceConfirmed.fromRow).toList();

  @override
  Future<void> unconfirmTodo(String storeId, AttendanceConfirmed seen) => _stale(() => _db.rpc('attendance_todo_unconfirm', params: {
        'p_store': storeId,
        'p_person': seen.personId,
        'p_date': _day.format(seen.businessDate),
        'p_seen': seen.version,
      }));

  @override
  Future<List<AttendanceSession>> attendanceSessions(String storeId, DateTime from, DateTime to) async =>
      _rpcRows(await _db.rpc('attendance_sessions', params: _range(storeId, from, to))).map(AttendanceSession.fromRow).toList();

  @override
  Future<List<AttendanceExportRow>> attendanceExport(String storeId, DateTime from, DateTime to) async {
    // 「刪除前下載全部出勤紀錄」原本只拿得到最早的 1,000 筆，而且看不出來少了（100 家店壓力測試）
    final rows = await readAllPages((a, b) async => _rpcRows(await _db
        .rpc('attendance_export', params: _range(storeId, from, to))
        .order('business_date', ascending: true)
        .order('person_name', ascending: true)
        .order('punched_at', ascending: true)
        .order('punch_id', ascending: true)
        .range(a, b)));
    return rows.map(AttendanceExportRow.fromRow).toList();
  }

  @override
  Future<List<ScheduleCheckRow>> scheduleCheck(String storeId, DateTime from, DateTime to) async =>
      _rpcRows(await _db.rpc('attendance_schedule_check', params: _range(storeId, from, to))).map(ScheduleCheckRow.fromRow).toList();

  @override
  Future<List<OvertimeRequest>> overtimeList(String storeId, DateTime from, DateTime to) async =>
      _rpcRows(await _db.rpc('attendance_overtime_list', params: _range(storeId, from, to))).map(OvertimeRequest.fromRow).toList();

  @override
  Future<String> requestOvertime(String storeId, String personId, DateTime day, double hours, String reason) async =>
      await _db.rpc('attendance_overtime_request', params: {
        'p_store': storeId,
        'p_person': personId,
        'p_date': _day.format(day),
        'p_hours': hours,
        'p_reason': reason,
      }) as String;

  @override
  Future<void> decideOvertime(String id, bool approve, {double? hours, String? note}) => _db.rpc('attendance_overtime_decide', params: {
        'p_id': id,
        'p_approve': approve,
        if (hours != null) 'p_hours': hours,
        if (note != null && note.isNotEmpty) 'p_note': note,
      });

  @override
  Future<void> cancelOvertime(String id) => _db.rpc('attendance_overtime_cancel', params: {'p_id': id});

  @override
  Future<AttendancePending?> attendancePending(String storeId, {DateTime? month}) async {
    try {
      final r = _rpcRows(await _db.rpc('attendance_pending', params: {
        'p_store': storeId,
        if (month != null) 'p_month': _day.format(DateTime(month.year, month.month)),
      })).firstOrNull;
      return r == null ? null : AttendancePending((r['amendments'] as num).toInt(), (r['overtime'] as num).toInt());
    } on PostgrestException catch (e) {
      if (_missingFn(e) || e.code == '42501') return null; // 資料庫還沒更新，或不能核准
      rethrow;
    }
  }

  @override
  Future<List<ShiftMarkTime>> shiftMarkTimes(String storeId) async {
    Future<List<ShiftMarkTime>> read(String cols) async =>
        [for (final r in await _db.from('shift_mark_times').select(cols).eq('store_id', storeId)) ShiftMarkTime.fromRow(r)];
    try {
      return await read('mark, weekday, time_range, break_minutes, break_start');
    } on PostgrestException catch (e) {
      if (e.code == '42P01' || e.code == 'PGRST205') return const []; // 資料庫還沒更新
      if (_noPlColumns(e)) return read('mark, weekday, time_range'); // 還沒有休息（0367 之前）
      rethrow;
    }
  }

  @override
  Future<void> saveShiftMarkTime(String storeId, ShiftMarkTime t) =>
      _saveWithBreak(true, t.breakMinutes, t.breakStart, (rest) => _db.from('shift_mark_times').upsert(
          {'store_id': storeId, 'mark': t.mark, 'weekday': t.weekday, 'time_range': t.timeRange, ...rest},
          onConflict: 'store_id,mark,weekday'));

  @override
  Future<void> deleteShiftMarkTime(String storeId, String mark, int weekday) =>
      _db.from('shift_mark_times').delete().eq('store_id', storeId).eq('mark', mark).eq('weekday', weekday);

  @override
  Future<List<KioskInfo>> kiosks(String storeId) async =>
      _rpcRows(await _db.rpc('attendance_kiosk_list', params: {'p_store': storeId})).map(KioskInfo.fromRow).toList();

  @override
  Future<({String id, String secret})> registerKiosk(String storeId, String name) async {
    final r = _rpcOne(await _db.rpc('attendance_kiosk_register', params: {'p_store': storeId, 'p_name': name}));
    return (id: r['kiosk_id'] as String, secret: r['secret'] as String);
  }

  @override
  Future<void> disableKiosk(String kioskId) => _db.rpc('attendance_kiosk_disable', params: {'p_kiosk': kioskId});

  @override
  Future<KioskCode> kioskCode(String kioskId, String secret) async =>
      KioskCode.fromRow(_rpcOne(await _db.rpc('attendance_kiosk_code', params: {'p_kiosk': kioskId, 'p_secret': secret})));

  @override
  Future<List<KioskAccountCandidate>> kioskAccountCandidates(String storeId) async =>
      _rpcRows(await _db.rpc('attendance_kiosk_account_candidates', params: {'p_store': storeId}))
          .map(KioskAccountCandidate.fromRow)
          .toList();

  @override
  Future<void> setKioskAccount(String storeId, String userId) =>
      _db.rpc('attendance_kiosk_account_set', params: {'p_store': storeId, 'p_user': userId});

  /// 資料庫還沒套用 0112：當作沒有這個功能
  static bool _missingFn(PostgrestException e) => e.code == 'PGRST202' || e.code == '42883';
  static bool _missingTable(PostgrestException e) => e.code == 'PGRST205' || e.code == '42P01';

  /// 資料庫還沒更新：沒有那張表、那一欄、那個關聯（不是逾時、連不上這種再試就好的）
  static bool _oldDb(PostgrestException e) => _missingTable(e) || const ['PGRST200', 'PGRST201', 'PGRST204', '42703'].contains(e.code);

  @override
  Future<KioskMine?> kioskMine() async {
    final List<Map<String, dynamic>> rows;
    try {
      rows = _rpcRows(await _db.rpc('attendance_kiosk_mine'));
    } on PostgrestException catch (e) {
      if (_missingFn(e)) return null;
      rethrow;
    }
    return rows.isEmpty ? null : KioskMine.fromRow(rows.first);
  }

  // ---------------- 店裡平板的配對碼（ops 0290、0384，只在公版） ----------------
  @override
  Future<KioskPairCode> kioskPairCreate(String storeId, {TabletUse use = TabletUse.punch, String? name}) async =>
      KioskPairCode.fromRow(_rpcOne(await _db
          .rpc('kiosk_pair_create', params: {'p_store': storeId, 'p_mode': use.name, 'p_name': name})));

  @override
  Future<String> kioskPairState(String pairingId) async =>
      '${await _db.rpc('kiosk_pair_state', params: {'p_pairing': pairingId})}';

  @override
  Future<void> kioskPairCancel(String pairingId) async {
    await _db.rpc('kiosk_pair_cancel', params: {'p_pairing': pairingId});
  }

  @override
  Future<String?> kioskPairClaim(String code) async {
    final Object? d;
    try {
      d = (await _db.functions.invoke('kiosk-pair', body: {'code': code})).data;
    } on FunctionException catch (e) {
      final x = e.details;
      throw KioskPairError(x is Map && x['error'] is String
          ? x['error'] as String
          : e.status == 404
              ? '配對功能還沒開通，請稍後再試'
              : '暫時連不上，請稍後再試');
    } catch (_) {
      throw const KioskPairError('暫時連不上，請稍後再試');
    }
    if (d is! Map || d['ok'] != true || d['refresh_token'] is! String) {
      throw KioskPairError(d is Map && d['error'] is String ? d['error'] as String : '暫時配對不了，請稍後再試');
    }
    // 雲端程式替平板登入好了：只拿到登入狀態，這台不知道（也不需要）帳號密碼
    try {
      await _db.auth.setSession(d['refresh_token'] as String);
    } on AuthException catch (_) {
      throw const KioskPairError('配對好了但登入失敗，請老闆在「店裡的平板」解除這台，再重新產生配對碼');
    }
    return d['store_name'] as String?;
  }

  @override
  Future<KioskPairMe> kioskPairMe() async {
    try {
      return KioskPairMe.fromJson(await _db.rpc('kiosk_pair_me'));
    } on PostgrestException catch (e) {
      if (_missingFn(e)) return KioskPairMe.none;
      rethrow;
    }
  }

  @override
  Future<Map<String, TabletUse>> kioskPairedUses(String storeId) async {
    try {
      final rows = _rpcRows(await _db.rpc('kiosk_paired_list', params: {'p_store': storeId}));
      return {for (final r in rows) '${r['kiosk_id']}': TabletUse.of(r['mode'])};
    } on PostgrestException catch (e) {
      if (_missingFn(e)) return const {};
      rethrow;
    }
  }

  @override
  Future<void> renameKiosk(String kioskId, String name, {required String seen}) =>
      _stale(() async => await _db.rpc('kiosk_rename', params: {'p_kiosk': kioskId, 'p_name': name, 'p_seen': seen}));

  @override
  Future<bool> kioskExitPinStatus(String storeId) async =>
      (await _db.rpc('kiosk_exit_pin_status', params: {'p_store': storeId})) == true;

  @override
  Future<void> kioskExitPinSet(String storeId, String pin) async {
    await _db.rpc('kiosk_exit_pin_set', params: {'p_store': storeId, 'p_pin': pin});
  }

  @override
  Future<KioskExitResult> kioskPairExit(String pin) async =>
      KioskExitResult.fromRow(_rpcOne(await _db.rpc('kiosk_pair_exit', params: {'p_pin': pin})));

  @override
  Future<PinPunchResult> pinPunch(String pin, {String? type}) async => PinPunchResult.fromRow(
      _rpcOne(await _db.rpc('attendance_pin_punch', params: {'p_pin': pin, if (type != null) 'p_type': type})));

  @override
  Future<PinPunchResult?> pinCheck(String pin) async {
    try {
      return PinPunchResult.fromRow(_rpcOne(await _db.rpc('attendance_pin_check', params: {'p_pin': pin})));
    } on PostgrestException catch (e) {
      // 資料庫還沒 0254：照舊一按就打卡
      if (e.code == 'PGRST202' || e.code == '42883') return null;
      rethrow;
    }
  }

  @override
  Future<List<PinStatus>?> pinStatus(String storeId) async {
    try {
      return _rpcRows(await _db.rpc('attendance_pin_status', params: {'p_store': storeId})).map(PinStatus.fromRow).toList();
    } on PostgrestException catch (e) {
      if (_missingFn(e)) return null;
      rethrow;
    }
  }

  @override
  Future<PinSetResult> pinSet(String personId, String? pin) async =>
      PinSetResult.fromRow(_rpcOne(await _db.rpc('attendance_pin_set', params: {'p_person': personId, 'p_pin': pin})));

  @override
  Future<void> pinClear(String personId) => _db.rpc('attendance_pin_clear', params: {'p_person': personId});

  @override
  Future<List<StaffEntry>> staffDirectory(String storeId) async =>
      _rpcRows(await _db.rpc('staff_directory', params: {'p_store': storeId})).map(StaffEntry.fromRow).toList();

  @override
  Future<int> stopDepartedAccounts(String storeId) async =>
      ((await _db.rpc('staff_stop_departed_accounts', params: {'p_store': storeId})) as num?)?.toInt() ?? 0;

  @override
  Future<void> verifyBinding(String personId, String userId, {bool verify = true}) =>
      _db.rpc('staff_verify_binding', params: {'p_person': personId, 'p_user': userId, 'p_verify': verify});

  @override
  Future<void> saveStaffHr(String storeId, String personId,
      {String? phone, String? emergencyContact, String? emergencyPhone, DateTime? leaveDate, String? payType, Set<String>? only}) async {
    bool w(String k) => only == null || only.contains(k);
    await _db.from('shift_people_hr').upsert({
      'id': personId,
      'store_id': storeId,
      if (w('phone')) 'phone': phone,
      if (w('ec')) 'emergency_contact': emergencyContact,
      if (w('ep')) 'emergency_phone': emergencyPhone,
      if (w('leave')) 'leave_date': leaveDate == null ? null : _day.format(leaveDate),
      if (payType != null) 'pay_type': payType,
    });
  }

  @override
  Future<void> saveHireDate(String storeId, String personId, DateTime? hireDate, {({DateTime? date})? seen}) async {
    var q = _db
        .from('shift_people')
        .update({'hire_date': hireDate == null ? null : _day.format(hireDate)})
        .eq('id', personId)
        .eq('store_id', storeId);
    if (seen != null) q = seen.date == null ? q.isFilter('hire_date', null) : q.eq('hire_date', _day.format(seen.date!));
    if ((await q.select('id')).isNotEmpty) return;
    if (seen != null) {
      final now = _rows(await _db.from('shift_people').select('hire_date').eq('id', personId).eq('store_id', storeId)).firstOrNull;
      final d = DateTime.tryParse('${now?['hire_date']}');
      if (now != null && d != seen.date) throw hireDateStale(d);
    }
    throw Exception('message: 沒有權限修改到職日,');
  }

  @override
  Future<List<PayRate>> payRates(String personId) async => _rows(
          await _db.from('staff_pay_rates').select().eq('person_id', personId).order('effective_from', ascending: false))
      .map(PayRate.fromRow)
      .toList();

  @override
  Future<Map<String, List<PayRate>>> storePayRates(String storeId) async {
    final out = <String, List<PayRate>>{};
    for (final r in _rows(await _db
        .from('staff_pay_rates')
        .select()
        .eq('store_id', storeId)
        .order('effective_from', ascending: false))) {
      out.putIfAbsent(r['person_id'] as String, () => []).add(PayRate.fromRow(r));
    }
    return out;
  }

  @override
  Future<void> addPayRate(String storeId, String personId, PayRate r) async {
    await _db.from('staff_pay_rates').insert({
      'person_id': personId,
      'store_id': storeId,
      'effective_from': _day.format(r.effectiveFrom),
      'pay_type': r.payType,
      'amount': r.amount,
      'insured_salary': r.insuredSalary?.round(),
      'pension_self_rate': r.pensionSelfRate,
      'note': r.note,
    });
  }

  @override
  Future<void> updatePayRate(PayRate r) async {
    final rows = await _db.from('staff_pay_rates').update({
      'effective_from': _day.format(r.effectiveFrom),
      'pay_type': r.payType,
      'amount': r.amount,
      'insured_salary': r.insuredSalary?.round(),
      'pension_self_rate': r.pensionSelfRate,
    }).eq('id', r.id).select('id');
    if (rows.isEmpty) throw Exception('message: 沒有權限修改這筆薪資,');
  }

  @override
  Future<void> deletePayRate(String id) async {
    final rows = await _db.from('staff_pay_rates').delete().eq('id', id).select('id');
    if (rows.isEmpty) throw Exception('message: 沒有權限刪除這筆薪資,');
  }

  @override
  Future<void> saveStaffIdentity(String storeId, String personId, {String? nationalId, String? bankCode, String? bankAccount}) async {
    await _db.from('staff_identity').upsert({
      'id': personId,
      'store_id': storeId,
      'national_id': nationalId,
      'bank_code': bankCode,
      'bank_account': bankAccount,
    });
  }

  // ---------------- 離職清單、時薪的特休時數（ops 0369） ----------------
  @override
  Future<List<StaffLeaveTodo>?> staffLeaveTodo(String storeId) async {
    try {
      return [for (final r in _rpcRows(await _db.rpc('staff_leave_todo', params: {'p_store': storeId}))) StaffLeaveTodo.fromRow(r)];
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883' || e.code == '42501') return null;
      rethrow;
    }
  }

  @override
  Future<void> setStaffLeaveCheck(String personId, String item, bool done) =>
      _db.rpc('staff_leave_check_set', params: {'p_person': personId, 'p_item': item, 'p_done': done});

  @override
  Future<Map<String, double?>?> leaveDayHours(String storeId) async {
    try {
      final rows = _rows(await _db.from('shift_people_hr').select('id, leave_day_hours').eq('store_id', storeId));
      return {for (final r in rows) r['id'] as String: (r['leave_day_hours'] as num?)?.toDouble()};
    } on PostgrestException catch (e) {
      if (e.code == '42703') return null; // 資料庫還沒有這一欄
      rethrow;
    }
  }

  @override
  Future<void> setLeaveDayHours(String storeId, String personId, double? hours, {required double? was}) async {
    // 只改打開時看到的那個數字：別支手機剛改過就不蓋掉（Codex P1）
    final q = _db.from('shift_people_hr').update({'leave_day_hours': hours}).eq('id', personId);
    if ((await (was == null ? q.isFilter('leave_day_hours', null) : q.eq('leave_day_hours', was)).select('id')).isNotEmpty) return;
    final rows = await _db.from('shift_people_hr').select('leave_day_hours').eq('id', personId).limit(1);
    if (rows.isNotEmpty) {
      final now = (rows.first['leave_day_hours'] as num?)?.toDouble();
      if (now == hours) return; // 別支手機剛好改成一樣的
      throw leaveHoursStale(now);
    }
    try {
      await _db.from('shift_people_hr').insert({'id': personId, 'store_id': storeId, 'leave_day_hours': hours});
    } on PostgrestException catch (e) {
      if (e.code == '23505') throw leaveHoursStale(null); // 別支手機剛剛先加了
      rethrow;
    }
  }

  // ---------------- 薪資（ops 0110） ----------------
  String _month(DateTime m) => _day.format(DateTime(m.year, m.month, 1));

  @override
  Future<PayrollSettings> payrollSettings(String storeId) async {
    final rows = _rpcRows(await _db.rpc('payroll_settings', params: {'p_store': storeId}));
    return rows.isEmpty ? const PayrollSettings() : PayrollSettings.fromRow(rows.first);
  }

  @override
  Future<void> setPayrollOvertime(String storeId, String mode, double rate) =>
      _db.rpc('payroll_set_overtime', params: {'p_store': storeId, 'p_mode': mode, 'p_rate': rate});

  @override
  Future<void> setPayrollHoliday(String storeId, String monthly, String hourly, {PayrollSettings? seen}) async {
    try {
      await _db.rpc('payroll_set_holiday', params: {
        'p_store': storeId,
        'p_monthly': monthly,
        'p_hourly': hourly,
        if (seen != null) 'p_expect': {'hol_monthly': seen.holMonthly, 'hol_hourly': seen.holHourly},
      });
    } catch (e) {
      throw staleWriteOf(e) ?? e;
    }
  }

  @override
  Future<int> preparePayroll(String storeId, DateTime month) async {
    // 舊資料庫仍可讀取薪資，但不能退回打卡版的帶入，否則畫面與實際計薪來源不同。
    try {
      return ((await _db.rpc('payroll_prepare_schedule', params: {'p_store': storeId, 'p_month': _month(month)})) as num).toInt();
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') {
        throw Exception('message: 系統更新中，暫時無法照班表帶入薪資，請稍後再試。,');
      }
      rethrow;
    }
  }

  @override
  Future<List<PayrollRow>> payrollMonth(String storeId, DateTime month) async =>
      _rpcRows(await _db.rpc('payroll_month', params: {'p_store': storeId, 'p_month': _month(month)}))
          .map(PayrollRow.fromRow)
          .toList();

  @override
  Future<PayrollEstimate> payrollEstimate(String storeId, DateTime month) async => _remember(
      _ck('payest', [storeId, _mk(month)]),
      (await _db.rpc('payroll_estimate', params: {'p_store': storeId, 'p_month': _month(month)})) ?? const [],
      _parseEstimate);
  static PayrollEstimate _parseEstimate(dynamic raw) => PayrollEstimate(_rows(raw).map(PayrollEstimateRow.fromRow).toList());
  @override
  PayrollEstimate? peekPayrollEstimate(String storeId, DateTime month) =>
      _peek(_ck('payest', [storeId, _mk(month)]), _parseEstimate);

  @override
  Future<PayrollReport> payrollReport(String storeId, DateTime month) async {
    final rows = _rpcRows(await _db.rpc('payroll_report', params: {'p_store': storeId, 'p_month': _month(month)}));
    return rows.isEmpty ? const PayrollReport() : PayrollReport.fromRow(rows.first);
  }

  @override
  Future<double?> savePayrollEntry(String storeId, String personId, DateTime month,
      {double? days, double? hours, double otHours = 0, double otHours2 = 0, double bonus = 0, double insurance = 0,
      double deduction = 0, PayExtras? extras, LsaHours? lsa, PayrollAdjust? adjust, String? note, String? reason,
      String? expectUpdatedAt}) async {
    final Object? v;
    try {
      v = await _db.rpc('payroll_save_entry', params: {
      'p_store': storeId,
      'p_person': personId,
      'p_month': _month(month),
      'p_days': days,
      'p_hours': hours,
      'p_ot_hours': otHours,
      'p_ot_hours2': otHours2,
      'p_bonus': bonus,
      'p_insurance': insurance,
      'p_note': note,
      'p_reason': reason,
      'p_deduction': deduction,
      // ops 0283：勞基法的七格併進 p_more；沒送的格子資料庫不動（固定時薪的店不送）
      if (extras != null || lsa != null || adjust != null)
        'p_more': {...?extras?.toJson(), ...?lsa?.toJson(), ...?adjust?.toJson()},
      // 打開時的版本：之後被別人改過（核准加班、補登）就不存（ops 0308，GPT CR-HR-03）
      if (expectUpdatedAt != null) 'p_expect_updated_at': expectUpdatedAt,
      });
    } on PostgrestException catch (e) {
      if (staleWriteOf(e) case final s?) throw s;
      rethrow;
    }
    return v == null ? null : (v as num).toDouble();
  }

  @override
  Future<void> setPayrollCompany(String storeId, String name) =>
      _db.rpc('payroll_set_company', params: {'p_store': storeId, 'p_name': name});

  @override
  Future<void> publishPayroll(String storeId, DateTime month, {PayrollReport? seen}) async {
    try {
      await _db.rpc('payroll_publish', params: {
        'p_store': storeId,
        'p_month': _month(month),
        if (seen != null) 'p_expect_people': seen.people,
        if (seen != null && (seen.total ?? seen.visibleTotal) != null) 'p_expect_total': seen.total ?? seen.visibleTotal,
      });
    } catch (e) {
      throw staleWriteOf(e) ?? e;
    }
  }

  @override
  Future<void> reopenPayroll(String storeId, DateTime month, String reason) =>
      _db.rpc('payroll_reopen', params: {'p_store': storeId, 'p_month': _month(month), 'p_reason': reason});

  @override
  Future<void> setPayrollExempt(String storeId, String personId, bool exempt) =>
      _db.rpc('payroll_set_exempt', params: {'p_store': storeId, 'p_person': personId, 'p_exempt': exempt});

  @override
  Future<Set<String>> punchExemptIds(String storeId) async {
    final rows = await _db.from('shift_people_hr').select('id').eq('store_id', storeId).eq('punch_exempt', true);
    return {for (final r in rows) r['id'] as String};
  }

  @override
  Future<void> setPunchExempt(String storeId, String personId, bool exempt) =>
      _db.rpc('attendance_set_punch_exempt', params: {'p_store': storeId, 'p_person': personId, 'p_exempt': exempt});

  @override
  Future<List<PayrollSlip>> myPayslips(String storeId) async =>
      _rpcRows(await _db.rpc('payroll_my_slips', params: {'p_store': storeId})).map(PayrollSlip.fromRow).toList();

  // ---------------- 整月待匯款（ops 0224）----------------
  // ---------------- 接到我的 AI（ops 0238）----------------
  @override
  Future<bool?> aiConnectEnabled(String storeId) async {
    try {
      final r = await _db.from('mcp_settings').select('enabled').eq('store_id', storeId).maybeSingle();
      return r?['enabled'] == true;
    } on PostgrestException catch (e) {
      // 資料庫還沒有這張表：當成還沒有這個功能
      if (e.code == '42P01' || e.code == 'PGRST205') return null;
      rethrow;
    }
  }

  @override
  Future<void> setAiConnectEnabled(String storeId, bool enabled) =>
      _db.rpc('mcp_set_enabled', params: {'p_store': storeId, 'p_enabled': enabled});

  @override
  Future<List<AiConnectLog>> aiConnectLog(String storeId) async {
    final rows = await _db.rpc('mcp_log_list', params: {'p_store': storeId, 'p_limit': 50});
    return [for (final r in (rows as List)) AiConnectLog.fromRow(Map<String, dynamic>.from(r as Map))];
  }

  @override
  Future<List<AiCallChange>> aiCallChanges(int callId) async {
    final rows = await _db.rpc('mcp_call_changes', params: {'p_call': callId});
    return [for (final r in (rows as List)) AiCallChange.fromRow(Map<String, dynamic>.from(r as Map))];
  }

  @override
  Future<({int done, int skipped})> undoAiCall(int callId) async {
    final r = Map<String, dynamic>.from(await _db.rpc('mcp_undo', params: {'p_call': callId}) as Map);
    return (done: (r['done'] as num?)?.toInt() ?? 0, skipped: (r['skipped'] as num?)?.toInt() ?? 0);
  }

  // Supabase Auth 的授權 API（supabase_flutter 沒有包）：帶自己的登入
  Future<dynamic> _authApi(String method, String path, {Map<String, dynamic>? body}) async {
    final token = _db.auth.currentSession?.accessToken;
    if (token == null) throw Exception('message: 請先登入,');
    final uri = Uri.parse('${AppConfig.supabaseUrl}/auth/v1$path');
    final headers = {'Authorization': 'Bearer $token', 'apikey': AppConfig.supabaseKey, 'Content-Type': 'application/json'};
    final http.Response r = switch (method) {
      'POST' => await http.post(uri, headers: headers, body: jsonEncode(body ?? {})),
      'DELETE' => await http.delete(uri, headers: headers),
      _ => await http.get(uri, headers: headers),
    };
    final txt = utf8.decode(r.bodyBytes);
    if (r.statusCode >= 400) {
      String msg = '';
      try {
        final j = jsonDecode(txt);
        msg = (j is Map ? (j['msg'] ?? j['message'] ?? j['error_description'] ?? j['error']) : null)?.toString() ?? '';
      } catch (_) {}
      if (r.statusCode == 404 && msg.contains('disabled')) throw Exception('message: 這個環境還沒打開「接到我的 AI」的登入,');
      throw Exception('message: ${msg.isEmpty ? '暫時連不上，請稍後再試' : msg},');
    }
    return txt.isEmpty ? null : jsonDecode(txt);
  }

  @override
  Future<List<AiGrant>> aiGrants() async {
    try {
      final j = await _authApi('GET', '/user/oauth/grants');
      return [for (final g in (j is List ? j : const [])) AiGrant.fromJson(Map<String, dynamic>.from(g as Map))];
    } catch (e) {
      if ('$e'.contains('還沒打開')) return const [];
      rethrow;
    }
  }

  @override
  Future<void> revokeAiGrant(String clientId) =>
      _authApi('DELETE', '/user/oauth/grants?client_id=${Uri.encodeQueryComponent(clientId)}');

  @override
  Future<AiAuthRequest> aiAuthRequest(String authorizationId) async {
    final j = await _authApi('GET', '/oauth/authorizations/${Uri.encodeComponent(authorizationId)}');
    return AiAuthRequest.fromJson(authorizationId, Map<String, dynamic>.from(j as Map));
  }

  @override
  Future<String> aiAuthDecide(String authorizationId, bool approve) async {
    final j = await _authApi('POST', '/oauth/authorizations/${Uri.encodeComponent(authorizationId)}/consent',
        body: {'action': approve ? 'approve' : 'deny'});
    final url = (j is Map ? j['redirect_url'] : null) as String?;
    if (url == null || url.isEmpty) throw Exception('message: 沒有拿到要回去的網址，請回到 AI 那邊重新連接,');
    return url;
  }

  // ---------------- 信箱與雲端（ops 0225）----------------
  @override
  Future<List<CloudLink>> cloudLinks(String storeId) async {
    final rows = await _db.from('cloud_links').select().eq('store_id', storeId).order('provider', ascending: true);
    return [for (final r in rows) CloudLink.fromRow(r)];
  }

  @override
  Future<CloudProviders> cloudProviders() async {
    try {
      final r = await _db.functions.invoke('cloud-link', method: HttpMethod.get, queryParameters: {'op': 'providers'});
      return CloudProviders.fromJson(r.data);
    } catch (_) {
      return CloudProviders.none; // 還沒部署、連不上：當成都還沒開
    }
  }

  @override
  Future<String> cloudLinkStartUrl(String storeId, String provider, String returnTo) async {
    final tok = await _db.rpc('cloud_link_begin', params: {'p_store': storeId, 'p_provider': provider, 'p_return_to': returnTo});
    return '${AppConfig.supabaseUrl}/functions/v1/cloud-link?op=start&state=$tok';
  }

  @override
  Future<void> cloudUnlink(String storeId, String provider) =>
      _db.rpc('cloud_unlink', params: {'p_store': storeId, 'p_provider': provider});

  @override
  Future<void> cloudBackupNow(String storeId, String provider) =>
      _db.rpc('cloud_backup_now', params: {'p_store': storeId, 'p_provider': provider});

  // ---------------- 待匯款手動加的（ops 0226）----------------
  @override
  Future<List<PayableManual>> payableManuals(String storeId) async {
    final rows = await _db.from('payable_manual').select().eq('store_id', storeId).order('created_at', ascending: true);
    return [for (final r in rows) PayableManual.fromRow(r)];
  }

  @override
  Future<String> savePayableManual(String storeId, DateTime month, PayableManual m, {String? requestId, bool resume = false}) async {
    // 分類、請求代號一起送，一次存好（GPT CR-AC-18：原本兩次呼叫，第二次失敗再按會多一筆）
    try {
      return (await _db.rpc('payable_manual_save', params: {
        'p_store': storeId,
        'p_id': m.id,
        'p_month': _day.format(DateTime(month.year, month.month, 1)),
        'p_name': m.name,
        'p_amount': m.amount,
        'p_pay_day': m.payDay,
        'p_recurring': m.recurring,
        'p_payee': m.payee,
        'p_bank': m.bank,
        'p_account': m.account,
        'p_note': m.note,
        'p_category': m.category,
        if (m.id == null && requestId != null) 'p_request': requestId,
        if (m.id == null && requestId != null) 'p_insert_only': true,
        if (m.id != null && m.updatedAtRaw != null) 'p_expected_at': m.updatedAtRaw,
        if (m.id != null && resume) 'p_continue': true,
      }))
          .toString();
    } on PostgrestException catch (e) {
      // 資料庫還沒有 0361：停掉的還不能接回來，其他照舊存得了
      if (resume && _missingFn(e)) throw Exception('message: 系統更新中，「每個月都有」請稍後再打開,');
      rethrow;
    }
  }

  @override
  Future<Set<String>> payableConfirms(String storeId, DateTime month) async {
    try {
      final result = await _db.rpc('payable_review', params: {
        'p_store': storeId,
        'p_month': _month(month),
        'p_items': false,
      });
      return (result as List).cast<String>().toSet();
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
    }
    final rows = await _db
        .from('payable_confirms')
        .select('kind')
        .eq('store_id', storeId)
        .eq('month', _day.format(DateTime(month.year, month.month, 1)));
    return {for (final r in rows) r['kind'] as String};
  }

  @override
  Future<void> setPayableConfirm(String storeId, DateTime month, String kind, bool on) =>
      _db.rpc('payable_confirm_set', params: {
        'p_store': storeId,
        'p_month': _day.format(DateTime(month.year, month.month, 1)),
        'p_kind': kind,
        'p_on': on,
      });

  @override
  Future<List<PayableVendorMerge>> payableVendorMerges(String storeId) async {
    final rows = await _db.from('payable_vendor_merges').select('name, target, from_month').eq('store_id', storeId);
    return [for (final r in rows) PayableVendorMerge.fromRow(r)];
  }

  @override
  Future<Map<String, String>> payableLinks(String storeId, DateTime month) async {
    final rows = _rpcRows(await _db.rpc('payable_links',
        params: {'p_store': storeId, 'p_month': _day.format(DateTime(month.year, month.month, 1))}));
    return {
      for (final r in rows)
        if (r['item_key'] is String && r['url'] is String) r['item_key'] as String: r['url'] as String,
    };
  }

  @override
  Future<void> setPayableVendorMerge(String storeId, DateTime month, String name, String target) =>
      _db.rpc('payable_vendor_merge_set', params: {
        'p_store': storeId,
        'p_month': _day.format(DateTime(month.year, month.month, 1)),
        'p_name': name,
        'p_target': target,
      });

  @override
  Future<void> clearPayableVendorMerge(String storeId, String name) =>
      _db.rpc('payable_vendor_merge_clear', params: {'p_store': storeId, 'p_name': name});

  @override
  Future<String> stopPayableManual(String storeId, String id, DateTime month) async =>
      (await _db.rpc('payable_manual_stop', params: {
        'p_store': storeId,
        'p_id': id,
        'p_month': _day.format(DateTime(month.year, month.month, 1)),
      }))
          .toString();

  // 勞健保・勞退公司負擔（ops 0287）：兩個請求一起，存成一包 {auto, rows} 給下次先顯示
  @override
  Future<EmployerInsMonth?> employerInsMonth(String storeId, DateTime month) async {
    try {
      final r = await Future.wait<dynamic>([
        _db.rpc('employer_ins_month', params: {'p_store': storeId, 'p_month': _month(month)}),
        _db.rpc('employer_ins_auto_get', params: {'p_store': storeId}),
      ]);
      final EmployerInsMonth out = _remember(_ck('empins', [storeId, _mk(month)]), {'rows': r[0] ?? const [], 'auto': r[1]},
          (raw) => _parseEmployerIns(raw, month));
      return out;
    } catch (_) {
      return null; // 資料庫還沒 0287、只能看、沒權限：總覽照舊不加
    }
  }

  static EmployerInsMonth _parseEmployerIns(dynamic raw, DateTime month) => EmployerInsMonth(
        month: DateTime(month.year, month.month),
        rows: _rows((raw as Map)['rows']).map(EmployerInsRow.fromRow).toList(),
        auto: raw['auto'] as bool? ?? true,
      );

  @override
  EmployerInsMonth? peekEmployerInsMonth(String storeId, DateTime month) =>
      _peek(_ck('empins', [storeId, _mk(month)]), (raw) => _parseEmployerIns(raw, month));

  @override
  Future<void> setEmployerInsAuto(String storeId, bool on) async {
    await _db.rpc('employer_ins_auto_set', params: {'p_store': storeId, 'p_on': on});
  }

  @override
  Future<List<PayableItem>> payablesMonth(String storeId, DateTime month) async {
    final params = {'p_store': storeId, 'p_month': _month(month)};
    try {
      final rows = await _db.rpc('payable_review', params: {...params, 'p_items': true});
      return _rpcRows(rows).map(PayableItem.fromRow).toList();
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
      return _rpcRows(await _db.rpc('payables_month', params: params)).map(PayableItem.fromRow).toList();
    }
  }

  @override
  Future<List<(DateTime, PayableItem)>> payablesExport(String storeId, DateTime from, DateTime to) async {
    try {
      final rows = _rpcRows(await _db.rpc('payables_export', params: {'p_store': storeId, 'p_from': _month(from), 'p_to': _month(to)}));
      return [for (final r in rows) (toDate(r['month'])!, PayableItem.fromRow(r))];
    } on PostgrestException catch (e) {
      if (!_missingFn(e)) rethrow;
      return [ // 資料庫還沒有 0366：一個月一個月讀
        for (var m = DateTime(from.year, from.month); !m.isAfter(to); m = DateTime(m.year, m.month + 1))
          for (final i in await payablesMonth(storeId, m)) (m, i),
      ];
    }
  }

  @override
  Future<void> payableMark(String storeId, DateTime month, String key, bool paid, {PayableItem? seen}) async {
    try {
      if (seen != null && seen.checkVersion != null) {
        await _db.rpc('payable_mark_checked', params: {
          'p_store': storeId,
          'p_month': _month(month),
          'p_key': key,
          'p_paid': paid,
          'p_expect_amount': seen.amount,
          'p_expect_version': seen.checkVersion,
        });
        return;
      }
      await _db.rpc('payable_mark', params: {
        'p_store': storeId,
        'p_month': _day.format(DateTime(month.year, month.month, 1)),
        'p_key': key,
        'p_paid': paid,
        if (paid && seen != null) 'p_expect_amount': seen.amount,
        if (paid && seen != null) 'p_expect_members': seen.mergedMembers ?? '',
      });
    } catch (e) {
      throw staleWriteOf(e) ?? e;
    }
  }

  @override
  Future<PayableSettings> payableSettings(String storeId) async {
    final rows = _rpcRows(await _db.rpc('payable_settings_get', params: {'p_store': storeId}));
    return rows.isEmpty ? const PayableSettings() : PayableSettings.fromRow(rows.first);
  }

  @override
  Future<void> savePayableSettings(String storeId, PayableSettings s) => _db.rpc('payable_settings_set', params: {
        'p_store': storeId,
        'p_salary_day': s.salaryDay,
        'p_rent_day': s.rentDay,
        'p_fixed_day': s.fixedDay,
        'p_vendor_day': s.vendorDay,
      });

  @override
  Future<void> savePayablePayee(String storeId, String key, {String? payee, String? bank, String? account}) =>
      _db.rpc('payable_payee_set', params: {
        'p_store': storeId,
        'p_key': key,
        'p_payee': payee,
        'p_bank': bank,
        'p_account': account,
      });

  // ---------------- 文件庫（ops 0176）----------------
  static const _docColsBase = 'id, store_id, title, kind, visibility, storage_path, file_name, mime, bytes, source, status, error, '
      'summary, key_points, vendor_name, valid_until, page_count, uploaded_by, created_at';
  // 對帳單的月份、原信件連結（ops 0249）；資料庫還沒套用時退回舊欄位（App 比資料庫早上線也不壞）
  static const _docCols = '$_docColsBase, period, source_link';
  bool _docColsOld = false;
  bool _docNoQueuedAt = false;

  Future<List<Map<String, dynamic>>> _docSelect(
      Future<List<Map<String, dynamic>>> Function(String cols) q) async {
    if (!_docNoQueuedAt) {
      try {
        return await q('$_docCols, queued_at');
      } on PostgrestException catch (e) {
        if (e.code != '42703') rethrow;
        _docNoQueuedAt = true;
      }
    }
    if (!_docColsOld) {
      try {
        return await q(_docCols);
      } on PostgrestException catch (e) {
        if (e.code != '42703') rethrow;
        _docColsOld = true;
      }
    }
    return q(_docColsBase);
  }

  @override
  Future<List<StoreDoc>> storeDocs(String storeId) async {
    final rows = await _docSelect((c) => _db.from('store_documents').select(c).eq('store_id', storeId).order('created_at', ascending: false));
    return [for (final r in rows) StoreDoc.fromJson(r)];
  }

  @override
  Future<List<DocDate>> storeDocDates(String storeId) async {
    final rows = await _db.from('store_doc_dates').select('id, doc_id, label, due_date, remind_days, source, done_at')
        .eq('store_id', storeId).order('due_date', ascending: true);
    return [for (final r in rows) DocDate.fromJson(r)];
  }

  @override
  Future<List<DocQuoteItem>> storeDocQuoteItems(String storeId) async {
    // 一次最多拿 1000 列：一頁一頁拿完（Codex P2：報價單多的店不能只拿前 5000 項）
    final out = <DocQuoteItem>[];
    const page = 1000;
    for (var start = 0; start < page * 50; start += page) {
      final rows = await _db
          .from('store_doc_quote_items')
          .select('doc_id, item_name, unit, unit_price, note')
          .eq('store_id', storeId)
          .order('doc_id', ascending: true)
          .order('line_no', ascending: true)
          .range(start, start + page - 1);
      out.addAll([for (final r in rows) DocQuoteItem.fromJson(r)]);
      if (rows.length < page) break;
    }
    return out;
  }

  String _docFnError(Object e) {
    if (e is FunctionException) {
      final d = e.details;
      if (d is Map && d['error'] is String) return d['error'] as String;
      return e.status == 404 ? 'AI 讀文件還沒開通' : '暫時連不上 AI，請稍後按「重新讀」';
    }
    return '暫時連不上 AI，請稍後按「重新讀」';
  }

  @override
  Future<(String, String?)> uploadStoreDoc(String storeId,
      {required String fileName, required Uint8List bytes, String? title, required String kind, required String visibility}) async {
    final ext = docExtOf(fileName);
    if (ext == null) throw DocAskError('這種檔案不能上傳；可以傳 PDF、照片、Excel、Word、CSV、文字檔');
    if (bytes.length > docMaxBytes) throw DocAskError('檔案超過 20MB，請分成幾份上傳');
    final path = '$storeId/${const Uuid().v4()}.$ext';
    await _db.storage.from('store-docs').uploadBinary(path, bytes,
        fileOptions: FileOptions(contentType: docFileTypes[ext], upsert: false));
    final String id;
    try {
      id = await _db.rpc('store_doc_create', params: {
        'p_store': storeId, 'p_path': path, 'p_file_name': fileName, 'p_title': title ?? '',
        'p_kind': kind, 'p_visibility': visibility,
      }) as String;
    } catch (e) {
      // 建立失敗：剛傳上去的檔案清掉（還沒有文件在用，政策允許店裡的老闆店長刪）
      try {
        await _db.storage.from('store-docs').remove([path]);
      } catch (_) {}
      rethrow;
    }
    return (id, await readStoreDoc(id));
  }

  @override
  Future<String?> readStoreDoc(String docId) async {
    try {
      final r = await _db.functions.invoke('doc-read', body: {'doc_id': docId});
      final d = r.data;
      if (d is Map && d['ok'] == true) return null;
      return d is Map && d['error'] is String ? d['error'] as String : 'AI 暫時讀不了，請稍後按「重新讀」';
    } catch (e) {
      return _docFnError(e);
    }
  }

  @override
  Future<void> updateStoreDoc(String docId, Map<String, dynamic> patch) =>
      _db.rpc('store_doc_update', params: {'p_doc': docId, 'p_patch': patch});

  @override
  Future<void> saveStoreDocDates(String docId, List<DocDate> dates) =>
      _db.rpc('store_doc_save_dates', params: {'p_doc': docId, 'p_dates': [for (final d in dates) d.toSave()]});

  @override
  Future<void> saveStoreDocItems(String docId, List<DocQuoteItem> items) =>
      _db.rpc('store_doc_save_items', params: {'p_doc': docId, 'p_items': [for (final i in items) i.toSave()]});

  @override
  Future<void> deleteStoreDoc(String docId) async {
    final path = await _db.rpc('store_doc_delete', params: {'p_doc': docId}) as String?;
    // 檔案晚一步刪（刪不掉也不影響：文件已經沒了）
    if (path != null) {
      try {
        await _db.storage.from('store-docs').remove([path]);
      } catch (_) {}
    }
  }

  @override
  Future<String> storeDocUrl(String storagePath) => _db.storage.from('store-docs').createSignedUrl(storagePath, 600);

  @override
  Future<DocAnswer> askStoreDocs(String storeId, String question, List<(String, String)> history, {String? docId}) async {
    try {
      final r = await _db.functions.invoke('doc-ask', body: {
        'store_id': storeId,
        'question': question,
        'history': [for (final h in history) {'q': h.$1, 'a': h.$2}],
        // 「問這份」：直接帶文件的 id（CR-AI-22：用標題找可能找到同名的別份）
        if (docId != null) 'doc_id': docId,
      });
      final d = r.data;
      if (d is Map && d['ok'] == true) {
        return DocAnswer(d['answer'] as String,
            [for (final x in (d['sources'] as List? ?? const [])) DocSource.fromJson(Map<String, dynamic>.from(x as Map))]);
      }
      throw DocAskError(d is Map && d['error'] is String ? d['error'] as String : '暫時無法回答，請再問一次');
    } on FunctionException catch (e) {
      final d = e.details;
      throw DocAskError(d is Map && d['error'] is String ? d['error'] as String : e.status == 404 ? '問文件還沒開通' : '暫時連不上，請稍後再試');
    }
  }

  @override
  Future<DocAnswer> askAssistant(String storeId, String question, List<(String, String)> history,
      {List<String> routes = const [],
      String? help,
      String? screen,
      bool tickets = false,
      List<Map<String, String>> images = const [],
      String? docId}) async {
    try {
      final r = await _db.functions.invoke('assistant',
          body: assistantRequestBody(
              storeId: storeId,
              question: question,
              history: history,
              routes: routes,
              help: help,
              screen: screen,
              tickets: tickets,
              images: images,
              docId: docId));
      final d = r.data;
      final a = assistantAnswerFromJson(d);
      if (a != null) return a;
      throw DocAskError(d is Map && d['error'] is String ? d['error'] as String : '暫時無法回答，請再問一次');
    } on FunctionException catch (e) {
      final d = e.details;
      throw DocAskError(d is Map && d['error'] is String ? d['error'] as String : e.status == 404 ? 'AI 助理還沒開通' : '暫時連不上，請稍後再試');
    }
  }

  @override
  Future<String> createSupportTicket(String storeId,
          {required String kind, required String title, required String body, String? screen}) async =>
      await _db.rpc('support_ticket_create', params: {
        'p_store': storeId,
        'p_kind': kind,
        'p_title': title,
        'p_body': body,
        'p_screen': screen,
      }) as String;

  @override
  Future<void> notifyTicket(String storeId, String ticketId) async {
    try {
      await _db.functions.invoke('assistant',
          body: {'action': 'ticket_notify', 'store_id': storeId, 'ticket_id': ticketId});
    } catch (_) {/* 通知失敗不影響需求單已經送出 */}
  }


  // ---------------- 點單（ops 0274、0278） ----------------
  @override
  Future<String> storeOrderMode(String storeId) async {
    try {
      final v = await _db.rpc('store_order_mode', params: {'p_store': storeId});
      return v == 'pos' ? 'pos' : 'booking';
    } on PostgrestException catch (e) {
      // 資料庫還沒 0278（沒有這個函式）：照舊顯示訂位；連不上等其他錯誤往上丟，App 照上次記的（Codex P2）
      if (e.code == 'PGRST202' || e.code == '42883') return 'booking';
      rethrow;
    }
  }

  @override
  Future<PosMenu> posMenu(String storeId) async {
    final r = await Future.wait<dynamic>([
      _db.from('pos_categories').select().eq('store_id', storeId),
      _db.from('pos_items').select().eq('store_id', storeId),
      _db.from('pos_option_groups').select().eq('store_id', storeId),
      _db.from('pos_options').select().eq('store_id', storeId),
      _db.from('pos_item_option_groups').select().eq('store_id', storeId),
      _db.from('pos_settings').select().eq('store_id', storeId).maybeSingle(),
    ]);
    final links = <String, List<(int, String)>>{};
    for (final l in (r[4] as List)) {
      links.putIfAbsent(l['item_id'] as String, () => []).add(((l['sort_order'] as num?)?.toInt() ?? 0, l['group_id'] as String));
    }
    final options = [for (final o in (r[3] as List)) PosOption.fromRow(Map<String, dynamic>.from(o as Map))];
    return PosMenu(
      categories: [for (final c in (r[0] as List)) PosCategory.fromRow(Map<String, dynamic>.from(c as Map))],
      items: [
        for (final i in (r[1] as List))
          PosItem.fromRow(Map<String, dynamic>.from(i as Map),
              [for (final x in ((links[i['id']] ?? [])..sort((a, b) => a.$1.compareTo(b.$1)))) x.$2])
      ],
      groups: [
        for (final g in (r[2] as List))
          PosOptionGroup(
            id: g['id'] as String,
            name: g['name'] as String,
            min: (g['min_select'] as num?)?.toInt() ?? 0,
            max: (g['max_select'] as num?)?.toInt() ?? 1,
            sortOrder: (g['sort_order'] as num?)?.toInt() ?? 0,
            active: g['active'] as bool? ?? true,
            kind: g['kind'] as String? ?? 'normal',
            options: [for (final o in options) if (o.groupId == g['id']) o]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)),
          )
      ],
      settings: PosSettings.fromRow(r[5] == null ? null : Map<String, dynamic>.from(r[5] as Map)),
    );
  }

  @override
  Future<String> savePosCategory(String storeId,
      {String? id, required String name, int sortOrder = 0, bool active = true, String? revenueLineId}) async {
    final row = {'name': name.trim(), 'sort_order': sortOrder, 'active': active, 'revenue_line_id': revenueLineId};
    if (id == null) {
      final r = await _db.from('pos_categories').insert({...row, 'store_id': storeId}).select('id').single();
      return r['id'] as String;
    }
    await _db.from('pos_categories').update(row).eq('id', id);
    return id;
  }

  @override
  Future<void> deletePosCategory(String id) async {
    try {
      await _db.from('pos_categories').delete().eq('id', id);
    } on PostgrestException catch (e) {
      if (e.code == '23503') throw Exception('這一類還有品項，先把品項移走或停用這一類');
      rethrow;
    }
  }

  @override
  Future<String> savePosItem(String storeId,
      {String? id,
      required String name,
      required int price,
      String? categoryId,
      int sortOrder = 0,
      bool active = true,
      List<String> groupIds = const [],
      bool? featured,
      List<(String, int)>? sizes,
      String? description}) async {
    // 餐點和選項連結一個交易存好：中間失敗不會讓必選的選項不見（ops 0308，GPT CR-POS-14）
    final r = await _db.rpc('pos_item_save', params: {
      'p_store': storeId,
      'p_id': id,
      'p_row': {'name': name.trim(), 'price': price, 'category_id': categoryId, 'sort_order': sortOrder, 'active': active,
        if (featured != null) 'featured': featured,
        if (sizes != null) 'sizes': [for (final (n, p) in sizes) [n, p]],
        if (description != null) 'description': description.trim()},
      'p_group_ids': groupIds,
    });
    return '$r';
  }

  @override
  Future<void> setPosItemsGroups(String storeId, List<String> itemIds, List<String> groupIds) async {
    if (itemIds.isEmpty) return;
    await _db.rpc('pos_items_groups_set', params: {'p_store': storeId, 'p_items': itemIds, 'p_group_ids': groupIds});
  }

  @override
  Future<void> deletePosItem(String id) async {
    final row = await _db.from('pos_items').select('image_path').eq('id', id).maybeSingle();
    await _db.from('pos_items').delete().eq('id', id);
    // 餐點刪掉了，照片也刪（ops 0285；刪不掉就留著，每家最多 300 張）
    final img = row?['image_path'] as String?;
    if (img != null) {
      try {
        await _db.storage.from('pos-images').remove([img]);
      } catch (_) {}
    }
  }

  @override
  Future<void> savePosFeaturedOrder(String storeId, List<String> itemIds) async {
    for (final (i, id) in itemIds.indexed) {
      await _db.from('pos_items').update({'featured_sort': i + 1}).eq('id', id).eq('store_id', storeId);
    }
  }

  @override
  Future<void> sortPosMenu(String storeId, String kind, List<String> ids, {required List<String> seen}) => _afterUpdate(() async {
        try {
          await _db.rpc('pos_menu_sort', params: {'p_store': storeId, 'p_kind': kind, 'p_ids': ids, 'p_seen': seen});
        } catch (e) {
          throw staleWriteOf(e) ?? e;
        }
      });

  @override
  Future<String> savePosGroup(String storeId,
      {String? id, required String name, required int min, required int max, bool active = true, required List<PosOption> options,
      List<String> removedIds = const [], PosOptionGroup? expectedGroup, String? kind}) async {
    // 一個交易存好；只刪畫面上按了刪的選項（ops 0308，GPT CR-POS-12、13）
    final r = await _db.rpc('pos_group_save', params: {
      'p_store': storeId,
      'p_id': id,
      'p_row': {
        'name': name.trim(), 'min_select': min, 'max_select': max, 'active': active,
        if (kind != null) 'kind': kind,
        if (expectedGroup != null) 'expected': expectedGroup.editSnapshot,
      },
      'p_options': [
        for (final o in options)
          {
            'id': o.id.startsWith('new-') ? null : o.id,
            'name': o.name.trim(),
            'price_delta': o.priceDelta,
            'sold_out': o.soldOut,
            'active': o.active,
            'item_id': o.itemId, // 套餐連到餐點的選項（ops 0285）
          }
      ],
      'p_removed': [for (final x in removedIds) if (!x.startsWith('new-')) x],
    });
    return '$r';
  }

  @override
  Future<void> deletePosGroup(String id) => _db.from('pos_option_groups').delete().eq('id', id);

  @override
  Future<void> setPosSoldOut(String kind, String id, bool soldOut) =>
      _db.rpc('pos_sold_out', params: {'p_kind': kind, 'p_id': id, 'p_sold': soldOut});

  @override
  Future<void> setPosSettings(String storeId, Map<String, dynamic> settings) =>
      _db.rpc('pos_settings_set', params: {'p_store': storeId, 'p_settings': settings});

  @override
  Future<void> setPosCounter(String storeId, Map<String, dynamic> settings) =>
      _db.rpc('pos_counter_set', params: {'p_store': storeId, 'p_settings': settings});

  @override
  Future<int> posMenuTemplate(String storeId, String template, {PosMenu? replacing}) async {
    try {
      final r = await _db.rpc('pos_menu_template', params: {
        'p_store': storeId, 'p_template': template, if (replacing != null) ...{'p_replace': true, 'p_seen': posMenuSeen(replacing)},
      });
      // 原本的餐點都不在了，照片也刪（刪不掉就留著，每家最多 300 張）
      final photos = [for (final i in replacing?.items ?? const <PosItem>[]) if (i.imagePath != null) i.imagePath!];
      if (photos.isNotEmpty) {
        try {
          await _db.storage.from('pos-images').remove(photos);
        } catch (_) {}
      }
      return ((r as Map)['items'] as num?)?.toInt() ?? 0;
    } catch (e) {
      throw staleWriteOf(e) ?? e;
    }
  }

  @override
  Future<void> posMenuQuickSave(String storeId, List<Map<String, dynamic>> items) async {
    try {
      await _db.rpc('pos_menu_quick_save', params: {'p_store': storeId, 'p_items': items});
    } catch (e) {
      throw staleWriteOf(e) ?? e;
    }
  }

  @override
  Future<PosCheckoutResult> posCheckout(String storeId,
      {required String clientKey,
      required String dine,
      required List<PosDraftLine> lines,
      String? pay,
      int? received,
      String source = 'counter',
      String? note,
      String? guestName,
      String? phoneTail,
      DateTime? pickupAt,
      String? tableId,
      int? expectedTotal,
      PosDiscount? discount,
      List<PosPart> pays = const []}) async {
    final r = await _db.rpc('pos_order_checkout', params: {
      'p_store': storeId,
      'p_client_key': clientKey,
      'p_dine': dine,
      'p_items': [for (final l in lines) l.toJson()],
      'p_pay': pay,
      'p_received': received,
      'p_note': note,
      'p_guest': {
        if (guestName != null && guestName.trim().isNotEmpty) 'name': guestName.trim(),
        if (phoneTail != null && phoneTail.trim().isNotEmpty) 'tail': phoneTail.trim(),
      },
      'p_source': source,
      'p_pickup_at': pickupAt?.toUtc().toIso8601String(),
      // 櫃檯選的桌子（ops 0280）；沒選就不送
      if (tableId != null) 'p_table': tableId,
      // 畫面上的合計（ops 0302）：價錢被別台改過就不建單
      if (expectedTotal != null) 'p_expected_total': expectedTotal,
      if (discount != null) 'p_discount': discount.toJson(), // ops 0344
      if (pays.isNotEmpty) 'p_pays': posPartsJson(pays), // ops 0368
    });
    final m = r as Map;
    return (
      id: m['id'] as String,
      number: (m['number'] as num).toInt(),
      total: (m['total'] as num).toInt(),
      paid: m['pay_status'] == 'paid',
      again: m['again'] == true,
    );
  }

  @override
  Future<PosOrder?> posOrderByClientKey(String storeId, String clientKey) async {
    final rows = await _db
        .from('pos_orders')
        .select('*, pos_order_items(*)')
        .eq('store_id', storeId)
        .eq('client_key', clientKey)
        .limit(1);
    return rows.isEmpty ? null : PosOrder.fromRow(Map<String, dynamic>.from(rows.first));
  }

  @override
  Future<PosOrder?> posVoidKey(String storeId, String clientKey) async {
    try {
      if (await _db.rpc('pos_order_void_key', params: {'p_store': storeId, 'p_client_key': clientKey}) == null) return null;
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202') rethrow;
    }
    return posOrderByClientKey(storeId, clientKey);
  }

  @override
  Future<List<PosOrder>> posOrdersOfDay(String storeId, DateTime date) async {
    final d = _day.format(date);
    // 一頁 500 張，讀到沒有為止（Codex P2：很忙的一天超過一頁，後面的單也要找得到）
    final out = <PosOrder>[];
    for (var from = 0; from < 10000; from += 500) {
      final rows = await _db
          .from('pos_orders')
          .select('*, pos_order_items(*)')
          .eq('store_id', storeId)
          .or('biz_date.eq.$d,paid_biz_date.eq.$d')
          .order('created_at', ascending: true)
          .order('id', ascending: true)
          .range(from, from + 499);
      out.addAll([for (final r in rows) PosOrder.fromRow(Map<String, dynamic>.from(r))]);
      if (rows.length < 500) break;
    }
    return out;
  }

  @override
  Future<List<PosOrder>> posOrders(String storeId, DateTime bizToday) async {
    // 一頁 500 張，讀到沒有為止（Codex P1：只讀 500 張的話，很忙的一天新單會看不到）
    final out = <PosOrder>[];
    for (var from = 0; from < 5000; from += 500) {
      final rows = await _db
          .from('pos_orders')
          .select('*, pos_order_items(*)')
          .eq('store_id', storeId)
          // 今天收款、今天退款的也讀（昨天下單今天才收的算今天的收款，GPT CR-POS-17；今天退昨天的從今天扣，ops 0361）
          .or('status.in.(pending,open),biz_date.eq.${_day.format(bizToday)},paid_biz_date.eq.${_day.format(bizToday)}'
              ',refund_biz_date.eq.${_day.format(bizToday)}')
          .order('created_at', ascending: true)
          .order('id', ascending: true)
          .range(from, from + 499);
      out.addAll([for (final r in rows) PosOrder.fromRow(Map<String, dynamic>.from(r))]);
      if (rows.length < 500) break;
    }
    return out;
  }

  @override
  Future<List<PosOrder>> posOrdersChanged(String storeId, DateTime since) async {
    final rows = await _db
        .from('pos_orders')
        .select('*, pos_order_items(*)')
        .eq('store_id', storeId)
        .gt('updated_at', since.toUtc().toIso8601String())
        .order('updated_at', ascending: true)
        .limit(500);
    return [for (final r in rows) PosOrder.fromRow(Map<String, dynamic>.from(r))];
  }

  @override
  Future<({String id, int number})> posCreateOrder(String storeId,
      {required String clientKey,
      required String source,
      required String dine,
      required List<PosDraftLine> lines,
      String? note,
      String? guestName,
      String? phoneTail,
      String? parentId,
      DateTime? pickupAt,
      int? expectedTotal,
      PosDiscount? discount}) async {
    final r = await _db.rpc('pos_order_create', params: {
      'p_store': storeId,
      'p_client_key': clientKey,
      'p_source': source,
      'p_dine': dine,
      'p_table': null,
      'p_items': [for (final l in lines) l.toJson()],
      'p_note': note,
      'p_pickup_at': pickupAt?.toUtc().toIso8601String(),
      'p_guest': {
        if (guestName != null && guestName.trim().isNotEmpty) 'name': guestName.trim(),
        if (phoneTail != null && phoneTail.trim().isNotEmpty) 'tail': phoneTail.trim(),
      },
      'p_parent': parentId,
      if (expectedTotal != null) 'p_expected_total': expectedTotal,
      if (discount != null) 'p_discount': discount.toJson(),
    });
    final m = r as Map;
    return (id: m['id'] as String, number: (m['number'] as num).toInt());
  }

  @override
  Future<String?> posEditOrder(String orderId, List<PosDraftLine> lines,
      {String? note, String? expectUpdatedAt, bool setDiscount = false, PosDiscount? discount, int? expectedTotal}) async {
    try {
      final r = await _db.rpc('pos_order_edit', params: {
        'p_order': orderId,
        'p_items': [for (final l in lines) l.toJson()],
        'p_note': note,
        if (expectUpdatedAt != null) 'p_expect_updated_at': expectUpdatedAt,
        if (setDiscount) 'p_discount': discount?.toJson() ?? const <String, dynamic>{}, // {}＝拿掉折扣
        if (expectedTotal != null) 'p_expected_total': expectedTotal, // ops 0371
      });
      // 同一個交易回的版本（ops 0308）：另外再讀可能讀到別台剛改的（Codex P2）
      return r is Map ? r['updated_at'] as String? : null;
    } on PostgrestException catch (e) {
      if (staleWriteOf(e) case final s?) throw s;
      rethrow;
    }
  }

  @override
  Future<({int total, int discount, String? version})> posDiscountOrder(String orderId, PosDiscount? discount,
      {String? expectUpdatedAt}) async {
    try {
      final r = await _db.rpc('pos_order_discount', params: {
        'p_order': orderId,
        'p_discount': discount?.toJson() ?? const <String, dynamic>{},
        if (expectUpdatedAt != null) 'p_expect_updated_at': expectUpdatedAt,
      });
      final m = r as Map;
      return (total: (m['total'] as num).toInt(), discount: (m['discount'] as num?)?.toInt() ?? 0, version: m['updated_at'] as String?);
    } on PostgrestException catch (e) {
      if (staleWriteOf(e) case final s?) throw s;
      rethrow;
    }
  }

  @override
  Future<void> posItemDone(String lineId, bool done, {String? part}) =>
      _db.rpc('pos_order_item_done', params: {'p_item': lineId, 'p_done': done, if (part != null) 'p_part': part});

  @override
  Future<List<PosPreset>> posPresets(String storeId) async {
    try {
      final rows = await _db.from('pos_presets').select().eq('store_id', storeId);
      return sortPresets([for (final r in rows) PosPreset.fromRow(Map<String, dynamic>.from(r))]);
    } on PostgrestException catch (e) {
      // 資料庫還沒 0344：當作沒有
      if (e.code == '42P01' || e.code == 'PGRST205') return const [];
      rethrow;
    }
  }

  @override
  Future<String> savePosPreset(String storeId,
      {String? id, required String name, required List<PosDraftLine> lines, String? expectUpdatedAt}) async {
    try {
      final r = await _db.rpc('pos_preset_save', params: {
        'p_store': storeId,
        'p_id': id,
        'p_name': name.trim(),
        'p_lines': [for (final l in lines) l.toJson()],
        if (expectUpdatedAt != null) 'p_expect_updated_at': expectUpdatedAt,
      });
      return '$r';
    } on PostgrestException catch (e) {
      throw staleWriteOf(e) ?? e;
    }
  }

  @override
  Future<void> deletePosPreset(String id, {String? expectUpdatedAt}) async {
    try {
      await _db.rpc('pos_preset_delete',
          params: {'p_id': id, if (expectUpdatedAt != null) 'p_expect_updated_at': expectUpdatedAt});
    } on PostgrestException catch (e) {
      throw staleWriteOf(e) ?? e;
    }
  }

  @override
  Future<void> usePosPreset(String id) => _db.rpc('pos_preset_used', params: {'p_id': id});

  @override
  Future<void> posAcceptOrder(String orderId) => _db.rpc('pos_order_accept', params: {'p_order': orderId});

  @override
  Future<void> posMakeOrder(String orderId, String make) =>
      _db.rpc('pos_order_make', params: {'p_order': orderId, 'p_make': make});

  @override
  Future<List<PosMade>> posMakeMany(String storeId, List<PosMakeItem> items) async {
    final done = <PosMade>[];
    for (var i = 0; i < items.length; i += 500) {
      final r = await _afterUpdate(() => _db.rpc('pos_orders_make_many', params: {
            'p_store': storeId,
            'p_items': [
              for (final x in items.skip(i).take(500)) {'id': x.id, 'from': x.from, 'make': x.make, if (x.at != null) 'at': x.at}
            ],
          }));
      done.addAll([for (final x in r as List) (id: x['id'] as String, at: x['at'] as String?)]);
    }
    return done;
  }

  @override
  Future<void> posChangePay(String orderId, String method,
          {required String? expect, List<PosPart> pays = const [], List<PosPart> expectPays = const []}) =>
      _afterUpdate(() => _db.rpc('pos_order_pay_change', params: {
            'p_order': orderId,
            'p_method': pays.isEmpty ? method : null,
            'p_expect_method': expect,
            // ops 0368：沒用到分開付的照舊只送三個，資料庫還沒更新也能改
            if (pays.isNotEmpty) 'p_pays': posPartsJson(pays),
            if (expectPays.isNotEmpty) 'p_expect_pays': posPartsJson(expectPays),
          }));

  @override
  Future<PosRefundResult> posRefundOrder(String orderId,
          {List<PosRefundItem>? items, required String reason, String? from, required int seenRefunded, required String requestId}) =>
      _afterUpdate(() async {
        final r = await _db.rpc('pos_order_refund', params: {
          'p_order': orderId,
          'p_items': items == null ? null : [for (final x in items) {'id': x.id, 'qty': x.qty}],
          'p_reason': reason,
          'p_from': from,
          'p_expect_refunded': seenRefunded,
          'p_request': requestId,
        }) as Map;
        return (amount: (r['amount'] as num?)?.toInt() ?? 0, pays: posPartsFrom(r['pays']), already: r['already'] == true);
      });

  @override
  Future<void> posOrderInfo(PosOrder seen,
          {DateTime? pickupAt, String? guestName, String? phoneTail, required String dine, String? tableId}) =>
      _afterUpdate(() async {
        String? text(String? v) => (v ?? '').trim().isEmpty ? null : v!.trim();
        try {
          await _db.rpc('pos_order_info', params: {
            'p_order': seen.id,
            'p_info': {
              'pickup_at': pickupAt?.toUtc().toIso8601String(),
              'name': text(guestName),
              'tail': text(phoneTail),
              'dine': dine,
              'table': tableId,
            },
            'p_expect': {
              'pickup_at': seen.pickupAt?.toUtc().toIso8601String(),
              'name': seen.guestName,
              'tail': seen.phoneTail,
              'dine': seen.dine,
              'table': seen.tableId,
            },
          });
        } catch (e) {
          throw staleWriteOf(e) ?? e;
        }
      });

  @override
  Future<PosCashCounted> posCashCountAdd(String storeId,
          {required String requestId, required double counted, bool take = false, String? note}) =>
      _afterUpdate(() async {
        final r = await _db.rpc('pos_cash_count_add',
            params: {'p_store': storeId, 'p_request': requestId, 'p_counted': counted, 'p_take': take, 'p_note': note}) as Map;
        double? n(String k) => (r[k] as num?)?.toDouble();
        return (counted: n('counted') ?? counted, taken: n('taken') ?? 0, shiftDiff: n('shift_diff'), expected: n('expected'));
      });

  @override
  Future<List<PosCashCount>> posCashCounts(String storeId, DateTime day) async {
    try {
      final r = await _db.rpc('pos_cash_counts', params: {'p_store': storeId, 'p_date': _day.format(day)});
      return [for (final x in r as List) PosCashCount.fromJson(x as Map)];
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') return const []; // 資料庫還沒 0368
      rethrow;
    }
  }

  @override
  Future<PosDrawerSetup?> posDrawerSetup(String storeId, DateTime day) async {
    if (!AppConfig.selfSignup) return null;
    try {
      final r = await Future.wait<dynamic>([
        // 不用 maybeSingle：出錯時它把代碼換成 400，就認不出「還沒有這一欄」
        _db.from('pos_settings').select('cash_float, enabled').eq('store_id', storeId).limit(1),
        _db.from('daily_revenue').select('cash_float').eq('store_id', storeId).eq('kind', 'daily').eq('biz_date', _day.format(day)).limit(1),
        posCashCounts(storeId, day),
      ]);
      final s = (r[0] as List).firstOrNull as Map?, was = (r[1] as List).firstOrNull as Map?;
      if (s == null || s['enabled'] != true) return null;
      return (cashFloat: toDouble(was?['cash_float'] ?? s['cash_float']), taken: posTakenSum(r[2] as List<PosCashCount>));
    } on PostgrestException catch (e) {
      if (e.code == '42703') return null; // 資料庫還沒 0368
      rethrow;
    }
  }

  @override
  Future<void> posCashCountVoid(String id) => _afterUpdate(() => _db.rpc('pos_cash_count_void', params: {'p_id': id}));

  @override
  Future<PosDayEvents> posDayEvents(String storeId, DateTime day) => _afterUpdate(() async =>
      PosDayEvents.fromJson(await _db.rpc('pos_day_events', params: {'p_store': storeId, 'p_date': _day.format(day)}) as Map));

  @override
  Future<PosMenuCopy> posMenuCopy(String fromStoreId, String toStoreId, {bool apply = false, String? expect}) => _afterUpdate(() async =>
      PosMenuCopy.fromJson(
          await _db.rpc('pos_menu_copy', params: {'p_from': fromStoreId, 'p_to': toStoreId, 'p_apply': apply, 'p_expect': expect}) as Map));

  @override
  Future<List<PosOrder>> posOrdersBetween(String storeId, DateTime from, DateTime to) async {
    final a = _day.format(from), b = _day.format(to);
    final out = <PosOrder>[];
    for (var i = 0;; i += 500) {
      // 太多就不給：只匯出一半，看起來像完整的帳更糟（Codex P2）
      if (i >= 50000) throw Exception('message: 這段時間超過 5 萬張單，請把日期選短一點,');
      final rows = await _db
          .from('pos_orders')
          .select('*, pos_order_items(*)')
          .eq('store_id', storeId)
          .or('and(biz_date.gte.$a,biz_date.lte.$b),and(paid_biz_date.gte.$a,paid_biz_date.lte.$b)')
          .order('created_at', ascending: true)
          .order('id', ascending: true)
          .range(i, i + 499);
      out.addAll([for (final r in rows) PosOrder.fromRow(Map<String, dynamic>.from(r))]);
      if (rows.length < 500) break;
    }
    return out;
  }

  @override
  Future<void> posUndoPay(String orderId) =>
      _afterUpdate(() => _db.rpc('pos_order_pay_undo', params: {'p_order': orderId}));

  @override
  Future<PosCollected> posCollect(String key, String method, List<PosShare> shares, {int? received}) => _afterUpdate(() async {
        final r = await _db.rpc('pos_orders_collect', params: {
          'p_key': key,
          'p_method': method,
          'p_orders': [
            for (final s in shares)
              {'id': s.order.id, 'left': s.order.due, 'amount': s.amount, if (s.items.isNotEmpty) 'items': s.items}
          ],
          'p_received': method == 'cash' ? received : null,
        });
        final m = r as Map;
        return (
          total: (m['total'] as num).toInt(),
          change: (m['change'] as num).toInt(),
          again: m['again'] == true,
          already: m['already'] == true,
        );
      });

  @override
  Future<void> posCollectUndo(String key, List<String> orderIds) =>
      _afterUpdate(() => _db.rpc('pos_orders_collect_undo', params: {'p_key': key, 'p_orders': orderIds}));

  @override
  Future<PosMenuReading> readMenuPhoto(String storeId, String image) async {
    const again = '暫時不能讀菜單，請晚點再試，或先自己打';
    try {
      final r = await _db.functions.invoke('slip-read', body: {'mode': 'menu', 'store_id': storeId, 'image': image});
      final data = r.data;
      if (data is Map && data['ok'] == true) return PosMenuReading.fromJson(data);
      throw Exception('message: ${data is Map && data['error'] is String ? data['error'] : again},');
    } on FunctionException catch (e) {
      final d = e.details;
      // 雲端還沒更新（舊的那一支不認得 mode）回的是 bad request
      final said = d is Map && d['error'] is String && d['error'] != 'bad request' ? d['error'] as String : again;
      throw Exception('message: $said,');
    }
  }

  @override
  Future<({int added, List<String> skipped})> importPosMenu(String storeId, List<PosMenuDraft> items) => _afterUpdate(() async {
        final r = await _db.rpc('pos_menu_import', params: {'p_store': storeId, 'p_rows': [for (final d in items) d.toJson()]});
        final m = r as Map;
        return (added: (m['added'] as num).toInt(), skipped: [for (final x in m['skipped'] as List) '$x']);
      });

  @override
  Future<void> posTableClear(String tableId) => _afterUpdate(() => _db.rpc('pos_table_clear', params: {'p_table': tableId}));

  @override
  Future<PosPayResult> posPayOrder(String orderId, String method,
      {int? received, int? expectedTotal, bool? expectUnpaid, List<PosPart> pays = const []}) async {
    final r = await _db.rpc('pos_order_pay', params: {
      'p_order': orderId,
      'p_method': pays.isEmpty ? method : null,
      if (pays.isNotEmpty) 'p_pays': posPartsJson(pays), // 分開付（ops 0368）
      'p_received': received,
      if (expectedTotal != null) 'p_expected_total': expectedTotal,
      if (expectUnpaid != null) 'p_expect_unpaid': expectUnpaid,
    });
    final m = r is Map ? r : const {};
    return (
      already: m['already'] == true,
      method: m['pay_method'] as String? ?? method,
      change: (m['change'] as num?)?.toInt(),
    );
  }

  @override
  Future<bool> posCancelOrder(String orderId, String reason, {bool? expectPaid}) async {
    final r = await _db.rpc('pos_order_cancel', params: {
      'p_order': orderId,
      'p_reason': reason,
      if (expectPaid != null) 'p_expect_paid': expectPaid,
    });
    return r is Map && r['already'] == true;
  }

  @override
  Future<List<String>> posRejectOrders(String storeId, List<PosOrder> seen, String reason) async {
    final r = await _db.rpc('pos_orders_reject', params: {
      'p_store': storeId,
      'p_orders': [for (final o in seen) o.id],
      'p_reason': reason,
      'p_seen': {for (final o in seen) o.id: o.updatedAtRaw},
    });
    return [for (final x in r as List) (x as Map)['id'] as String];
  }

  @override
  Future<PosDaySummary> posDaySummary(String storeId, DateTime date) async {
    final r = await _db.rpc('pos_day_summary', params: {'p_store': storeId, 'p_date': _day.format(date)});
    return PosDaySummary.fromJson(date, Map<String, dynamic>.from(r as Map));
  }

  @override
  Future<PosSalesReport> posSalesReport(String storeId, DateTime from, DateTime to) async {
    final r = await _db.rpc('pos_sales_report',
        params: {'p_store': storeId, 'p_from': _day.format(from), 'p_to': _day.format(to)});
    return PosSalesReport.fromJson(from, to, Map<String, dynamic>.from(r as Map));
  }

  @override
  Future<String?> setPosItemImage(String storeId, String itemId,
      {Uint8List? bytes, String? contentType, String? oldPath}) async {
    String? path;
    if (bytes != null) {
      final ext = switch (contentType) { 'image/png' => 'png', 'image/webp' => 'webp', _ => 'jpg' };
      path = newBookingAssetPath(storeId, 'item', ext);
      await _db.storage.from('pos-images').uploadBinary(path, bytes,
          fileOptions: FileOptions(contentType: contentType ?? 'image/jpeg', upsert: false, cacheControl: '31536000'));
    }
    try {
      // 帶打開時的那張：別台剛換過就不蓋（原本後存的蓋過去，前一張的檔案留在那裡沒人刪；GPT CR-POS-32）
      final q = _db.from('pos_items').update({'image_path': path}).eq('id', itemId).eq('store_id', storeId);
      final rows = await (oldPath == null ? q.isFilter('image_path', null) : q.eq('image_path', oldPath)).select('id');
      if (rows.isEmpty) throw const StaleWrite('這樣餐點的照片剛剛被別台換過了，請關掉再打開看最新的');
    } catch (_) {
      if (path != null) {
        try {
          await _db.storage.from('pos-images').remove([path]);
        } catch (_) {}
      }
      rethrow;
    }
    if (oldPath != null && oldPath != path) {
      try {
        await _db.storage.from('pos-images').remove([oldPath]);
      } catch (_) {
        // 刪不掉就留著（每家店最多 300 張）
      }
    }
    return path;
  }

  @override
  Future<List<PosTable>> posTables(String storeId) async {
    final rows = await _db.from('pos_tables').select().eq('store_id', storeId).order('sort_order', ascending: true).order('name', ascending: true);
    return [for (final r in rows) PosTable.fromRow(Map<String, dynamic>.from(r))];
  }

  @override
  Future<void> savePosTable(String storeId, {String? id, String? name, int? sortOrder, bool? active}) async {
    final v = {
      if (name != null) 'name': name.trim(),
      if (sortOrder != null) 'sort_order': sortOrder,
      if (active != null) 'active': active,
    };
    try {
      if (id == null) {
        await _db.from('pos_tables').insert({'store_id': storeId, ...v});
      } else {
        await _db.from('pos_tables').update(v).eq('id', id);
      }
    } on PostgrestException catch (e) {
      if (e.code == '23505') throw Exception('已經有「${name?.trim() ?? ''}」這張桌了');
      rethrow;
    }
  }
}
