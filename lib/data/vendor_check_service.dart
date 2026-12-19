import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException, Supabase;

import '../config.dart';
import 'member_perms.dart';
import 'models.dart';
import 'repository.dart';
import 'vendor_check.dart';
import 'vendor_rules.dart';

bool canCheckVendors(Membership membership) =>
    membership.isManager && membership.sees('purchases');

class VendorCheckException implements Exception {
  const VendorCheckException(this.message, {this.retryable = false});
  final String message;
  final bool retryable;

  @override
  String toString() => message;
}

String _day(DateTime date) => date.toIso8601String().substring(0, 10);

abstract interface class VendorCheckDemoSource {}

/// 僅讀取示範分頁現有的校對開關和付款狀態，避免在讀待匯款時遞迴呼叫自己。
abstract interface class VendorPayableDemoSource implements VendorCheckDemoSource {
  bool vendorMonthConfirmed(String store, DateTime month);
  bool vendorGroupPaid(String store, DateTime month, String vendor);
  void guardVendorWrite(String store, {required bool ownerOnly});
}

typedef CheckRpc = Future<Object?> Function(String procedure, Map<String, dynamic> params);

/// 所有正式對帳只用兩個專用的 RPC。無權限、後端未升版或讀取失敗，
/// 都不能切換到示範資料、用進貨畫面的小計代替，或呼叫付款與核銷。
class VendorCheckService {
  VendorCheckService({
    required this.membership,
    required DateTime month,
    required this.repo,
    CheckRpc? rpc,
    bool demo = AppConfig.demo,
  })  : month = DateTime(month.year, month.month),
        _user = repo.currentUserId,
        _rpc = rpc ?? _call,
        _demo = demo || repo is VendorCheckDemoSource;

  final Membership membership;
  final DateTime month;
  final Repository repo;
  final String? _user;
  final CheckRpc _rpc;
  final bool _demo;

  static Future<Object?> _call(String name, Map<String, dynamic> params) async =>
      await Supabase.instance.client.rpc(name, params: params);

  void _guard() {
    if (_user == null || _user != repo.currentUserId || !canCheckVendors(membership)) {
      throw const VendorCheckException('請用有進貨權限的老闆或店長帳號重新開啟。');
    }
  }

  Future<Map<String, dynamic>> _request(String method, Map<String, dynamic> params) async {
    _guard();
    try {
      final body = await _rpc(method, {
        'p_store': membership.storeId,
        'p_month': _day(month),
        ...params,
      }).timeout(const Duration(seconds: 40));
      _guard();
      if (body is! Map) throw const VendorCheckException('對帳資料不完整，請重新讀取。');
      return Map<String, dynamic>.from(body);
    } on VendorCheckException {
      rethrow;
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.code == '42883') {
        throw const VendorCheckException('這家店還沒開放月結對帳，原本的進貨功能仍可使用。');
      }
      if (e.code == '42501' || e.code == 'PGRST301') {
        throw const VendorCheckException('無法操作此店的對帳，請確認登入身分與進貨權限。');
      }
      if (e.code == '40001' || e.code == '40P01') {
        throw const VendorCheckException('進貨或對帳已更新，請重讀後再確認。');
      }
      // 僅呈現後端的業務提示，不把內部查詢、敏感欄位或連線資訊帶上畫面。
      if (e.code == 'P0001' && RegExp(r'^[\u4e00-\u9fff]').hasMatch(e.message) &&
          e.message.length <= 100) {
        throw VendorCheckException(e.message);
      }
      throw const VendorCheckException('對帳未完成。請重新讀取，確認進貨、帳單及鎖帳狀態。');
    } catch (_) {
      throw const VendorCheckException('連線中斷，請重試或重新讀取確認進度。', retryable: true);
    }
  }

  Future<List<Map<String, dynamic>>> vendors() async {
    _guard();
    final body = _demo ? null : await _request('vendor_check_load', {'p_vendor': null});
    final list = _demo ? await _demoVendors() : body!['vendors'];
    if (list is! List || list.any((v) => v is! Map || v['count'] is! int || v['cents'] is! int)) {
      throw const VendorCheckException('廠商清單不完整，請重新讀取。');
    }
    final legacyMonth = _demo
        ? !_cache.enabled.contains(_scope) && _source?.vendorMonthConfirmed(membership.storeId, month) == true
        : body?['legacy_month'] == true;
    return [
      for (final item in list)
        <String, dynamic>{
          ...Map<String, dynamic>.from(item as Map),
          if (_demo || body?['quick_supported'] == true) 'quick_supported': true,
          if (legacyMonth) 'legacy_month': true,
          if (body?['locked'] == true) 'locked': true,
        },
    ];
  }

  VendorCheck _parse(Map<String, dynamic> body, String vendor) {
    _guard();
    if (body['vendor'] != vendor || body['rows'] is! List || body['revision'] is! int ||
        body['snapshot'] is! String || (body['snapshot'] as String).isEmpty ||
        body['state'] is! Map || body['done'] is! bool) {
      throw const VendorCheckException('無法確認本次對帳範圍，請重新讀取。');
    }
    return VendorCheck.fromJson(body, month: month);
  }

  /// 以對帳列的店別、歸屬月、進貨 ID 取回原單，編輯時不依賴進貨列表的排序或上限。
  Future<Purchase?> purchase(String id) async {
    _guard();
    if (_demo) {
      final all = await repo.monthPurchases(membership.storeId, month);
      _guard();
      return all.where((p) => p.id == id).firstOrNull;
    }
    final row = await Supabase.instance.client
        .from('purchases')
        .select('id,purchase_date,category_code,memo,amount,paid_by,reconciled,source,'
            'superseded_by,excel_covered_at,created_by,vendor_name,no_receipt,photo_path,'
            'updated_at,period_month,vendor_slip_no,suppliers!purchases_supplier_same_store(name)')
        .eq('store_id', membership.storeId)
        .eq('period_month', _day(month))
        .eq('id', id)
        .maybeSingle();
    _guard();
    return row == null ? null : Purchase.fromRow(row);
  }

  Future<VendorCheck> load(String vendor) async {
    _guard();
    vendor = vendor.trim();
    if (vendor.isEmpty || vendor == '未填廠商') {
      throw const VendorCheckException('請先指定廠商。');
    }
    if (_demo) return _demoLoad(vendor, await _demoRows());
    return _parse(await _request('vendor_check_load', {'p_vendor': vendor}), vendor);
  }

  Future<VendorCheck> save(VendorCheck check, String action, Map<String, dynamic> data,
      {required String requestId}) async {
    _guard();
    if (check.month != month || requestId.isEmpty) throw const VendorCheckException('請重新開啟對帳。');
    final draft = action == 'quick_draft' || action == 'quick_clear';
    final ownerOnly = action == 'quick' || check.quickCents != null;
    if (ownerOnly && membership.role != Role.owner) {
      throw const VendorCheckException('只有老闆能確認或變更應付總額。');
    }
    if ((draft || action == 'quick') && !check.quickSupported) {
      throw const VendorCheckException('這家店尚未開放只填總額，請先使用逐筆核對。');
    }
    if (action == 'quick' || action == 'quick_draft') {
      final cents = data['cents'];
      if (data.length != 1 || cents is! int || !validQuickCents(cents)) {
        throw const VendorCheckException('應付金額請填正整數，最多 9,999,999,999 元。');
      }
    }
    // 首次改用逐張或電子對帳時，保留原本已列的其他廠商。草稿不切換整月。
    if (action == 'quick_clear' && data.isNotEmpty) {
      throw const VendorCheckException('請重新開啟對帳。');
    }
    // 開啟頁面後，另一台可能才開啟整月列款。交給伺服器取得鎖後依當下狀態判斷。
    final payload = !check.enabled && check.quickSupported && !draft && action != 'quick'
        ? <String, dynamic>{...data, 'keep_listed': true} : data;
    if (_demo) {
      final groups = await _demoRows();
      final latest = _demoLoad(check.vendor, groups);
      final store = membership.storeId;
      _source?.guardVendorWrite(store, ownerOnly: ownerOnly);
      final key = (store, requestId);
      final signature = _stamp([_user, _scope, check.vendor, action, payload]);
      if (_cache.requests.containsKey(key)) {
        if (_cache.requests[key] != signature) {
          throw const VendorCheckException('對帳動作已變更，請重新讀取。');
        }
        return latest;
      }
      if (latest.snapshot != check.snapshot || latest.revision != check.revision ||
          latest.quickCents != check.quickCents || latest.legacyMonth != check.legacyMonth) {
        throw const VendorCheckException('進貨或對帳已更新，請重讀後再確認。');
      }
      if (ownerOnly && _source?.vendorGroupPaid(store, month, check.vendor) == true) {
        throw const VendorCheckException('已標記匯款，請先到待匯款確認付款紀錄。');
      }
      if ((action == 'quick' || action == 'quick_draft') && latest.rows.isEmpty) {
        _validateNewVendor(check.vendor, groups);
      }
      final file = action == 'import' ? data['fingerprint'] as String? : null;
      if (file != null && _cache.files.contains((store, file)) &&
          file != latest.statement?.fingerprint) {
        throw const VendorCheckException('這份帳單已用過或已換版，請確認月份和廠商。');
      }
      final next = applyVendorCheckDemo(latest, action, payload, completedName: membership.displayName);
      if (!draft) {
        if (latest.legacyMonth) {
          for (final name in groups.keys.whereType<String>()) {
            if (name == check.vendor) continue;
            _cache.legacy[(_scope, name)] = _demoLoad(name, groups).snapshot;
          }
        }
        _cache.legacy.remove((_scope, check.vendor));
        _cache.enabled.add(_scope);
      }
      if (file != null) _cache.files.add((store, file));
      if (action == 'withdraw' && latest.statement != null) {
        _cache.files.remove((store, latest.statement!.fingerprint));
      }
      _cache.checks[(_scope, check.vendor)] = next;
      _cache.requests[key] = signature;
      return next;
    }
    return _parse(await _request('vendor_check_save', {
      'p_vendor': check.vendor,
      'p_revision': check.revision,
      'p_request': requestId,
      'p_snapshot': check.snapshot,
      'p_action': action,
      'p_data': payload,
    }), check.vendor);
  }

  // 示範版只在同一個 Repository 的生命週期內保存。不寫瀏覽器磁碟，
  // 不把自選檔傳到雲端，換店或換月有獨立進度。
  static final _demos = Expando<_DemoProgress>();
  _DemoProgress get _cache => _demos[repo] ??= _DemoProgress();
  VendorPayableDemoSource? get _source =>
      repo is VendorPayableDemoSource ? repo as VendorPayableDemoSource : null;
  static String _key(String store, DateTime m) => jsonEncode([store, _day(DateTime(m.year, m.month))]);
  String get _scope => _key(membership.storeId, month);

  static bool demoEnabled(Repository repo, String store, DateTime m) =>
      _demos[repo]?.enabled.contains(_key(store, m)) ?? false;

  void _validateNewVendor(String name, Map<String?, List<Map<String, dynamic>>> groups) {
    final rules = VendorRules.of(membership.storeId, membership.storeName);
    final existing = <String>{
      ...groups.keys.whereType<String>(),
      for (final entry in _cache.checks.entries)
        if (entry.key.$1 == _scope &&
            (entry.value.quickCents != null || entry.value.quickDraftCents != null))
          entry.key.$2,
    };
    if (normalizeVendorName(name, rules) != name ||
        existing.any((v) => v != name && v.toLowerCase() == name.toLowerCase())) {
      throw const VendorCheckException('請使用清單上的廠商名稱，避免重複列款。');
    }
  }

  // 示範版待匯款也要逐廠檢查，不能直接沿用原本的整月開關。
  Future<List<VendorCheck>> demoChecks() async {
    if (!_demo) throw StateError('僅供示範資料使用');
    final groups = await _demoRows();
    final names = <String>{
      ...groups.keys.whereType<String>(),
      for (final k in _cache.checks.keys) if (k.$1 == _scope) k.$2,
    };
    return names.map((n) => _demoLoad(n, groups)).where((v) =>
        v.rows.isNotEmpty || v.statement != null || v.extras.isNotEmpty ||
        v.total != null || v.count != null || v.quickCents != null ||
        (!v.draftOnly && v.quickDraftCents != null)).toList();
  }

  Future<Map<String?, List<Map<String, dynamic>>>> _demoRows() async {
    final all = await repo.monthPurchases(membership.storeId, month);
    _guard();
    final rules = VendorRules.of(membership.storeId, membership.storeName);
    final groups = <String?, List<Map<String, dynamic>>>{};
    for (final p in all) {
      if (!p.counted || p.paidBy != 'vendor' ||
          p.bookMonth.year != month.year || p.bookMonth.month != month.month) continue;
      final name = vendorGroupName(p, rules);
      final vendor = name == '未填廠商' ? null : name;
      final row = <String, dynamic>{
        'vendor': vendor, 'id': p.id, 'day': _day(p.purchaseDate),
        'slip': p.vendorSlipNo, 'cents': (p.amount * 100).round(),
        'photo': p.photoPath, 'source': p.source, 'category': p.categoryCode,
      };
      row['stamp'] = _stamp([row, p.updatedAtRaw]);
      groups.putIfAbsent(vendor, () => []).add(row);
    }
    return groups;
  }

  static String _stamp(Object o) => sha256.convert(utf8.encode(jsonEncode(o))).toString();

  VendorCheck _demoLoad(String vendor, Map<String?, List<Map<String, dynamic>>> groups) {
    final rows = List.of(groups[vendor] ?? <Map<String, dynamic>>[])
      ..sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
    final snapshot = _stamp([_scope, vendor, rows]);
    final prior = _cache.checks[(_scope, vendor)];
    // 核對以原廠商名分開，待匯款的收款鍵不分大小寫。無進貨的總額不能與後補的同名進貨重列。
    final conflict = prior?.quickCents != null && rows.isEmpty &&
        groups.keys.whereType<String>().any((v) => v.toLowerCase() == vendor.toLowerCase());
    final valid = prior != null && prior.done && prior.snapshot == snapshot && !conflict;
    final enabled = _cache.enabled.contains(_scope);
    return _parse({
      'completed_at': valid ? prior?.completedAt?.toUtc().toIso8601String() : null,
      'completed_name': valid ? prior?.completedName : null,
      'vendor': vendor, 'rows': rows, 'snapshot': snapshot, 'revision': prior?.revision ?? 0,
      'state': prior?.toJson()['state'] ?? <String, dynamic>{},
      'done': valid,
      'enabled': enabled,
      'quick_supported': true,
      'legacy_month': !enabled && _source?.vendorMonthConfirmed(membership.storeId, month) == true,
      'legacy_confirmed': rows.isNotEmpty && _cache.legacy[(_scope, vendor)] == snapshot,
      'locked': false,
    }, vendor);
  }

  Future<List<Map<String, dynamic>>> _demoVendors() async {
    final groups = await _demoRows();
    final names = <String?>{...groups.keys,
      for (final k in _cache.checks.keys) if (k.$1 == _scope) k.$2};
    final list = <Map<String, dynamic>>[];
    for (final vendor in names) {
      final rows = groups[vendor] ?? [];
      if (vendor == null) {
        for (final row in rows) {
          list.add({'vendor': null, 'count': 1, 'cents': row['cents'], 'status': 'new'});
        }
        continue;
      }
      final prior = _cache.checks[(_scope, vendor)];
      final latest = _demoLoad(vendor, groups);
      final legacy = _cache.legacy[(_scope, vendor)];
      if (rows.isEmpty && latest.statement == null && latest.extras.isEmpty &&
          latest.total == null && latest.count == null && latest.quickCents == null &&
          latest.quickDraftCents == null) continue;
      final status = legacy != null && !latest.legacyConfirmed ? 'stale' :
          prior == null || (prior.draftOnly && prior.quickDraftCents == null) ? 'new' :
          latest.done ? 'done' : prior.done || prior.snapshot != latest.snapshot ? 'stale' :
          evaluateVendorCheck(latest).waiting.isNotEmpty ? 'waiting' : 'active';
      list.add({'vendor': vendor, 'count': rows.length,
        'quick_cents': latest.quickCents, 'quick_draft_cents': latest.quickDraftCents,
        'legacy_confirmed': latest.legacyConfirmed,
        'cents': rows.fold<int>(0, (s, row) => s + (row['cents'] as int)), 'status': status});
    }
    return list;
  }
}

class _DemoProgress {
  final checks = <(String, String), VendorCheck>{};
  final enabled = <String>{};
  final legacy = <(String, String), String>{};
  final requests = <(String, String), String>{};
  final files = <(String, String)>{};
}
