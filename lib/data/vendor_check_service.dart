import 'package:yincheng_ops/zg_now.dart';
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException, Supabase;

import '../config.dart';
import 'models.dart';
import 'repository.dart';
import 'vendor_check.dart';
import 'vendor_rules.dart';
import 'vendor_ticks.dart';

/// 身分用 vendorCheckMember 給的（帳務那一塊的老闆、店長，而且看得到進貨）
bool canCheckVendors(Membership membership) => membership.isManager;

class VendorCheckException implements Exception {
  const VendorCheckException(this.message, {this.retryable = false});
  final String message;
  final bool retryable;

  @override
  String toString() => message;
}

String _day(DateTime date) => date.toIso8601String().substring(0, 10);

abstract interface class VendorCheckDemoSource {}

/// 示範版：付款狀態、只能看的擋法都問示範資料本身
abstract interface class VendorPayableDemoSource implements VendorCheckDemoSource {
  bool vendorGroupPaid(String store, DateTime month, String vendor);
  String? vendorPayee(String store, DateTime month, String vendor);
  void guardVendorWrite(String store, {required bool ownerOnly});
}

typedef CheckRpc = Future<Object?> Function(String procedure, Map<String, dynamic> params);

/// 月結廠商的核對：清單、打勾（ops 0342）、一家的進貨單和請款金額。
/// 無權限、後端未升版或讀取失敗，都不能切換到示範資料、用進貨畫面的小計代替，或呼叫付款與核銷。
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
      throw const VendorCheckException('請用管帳務、看得到進貨的老闆或店長帳號重新開啟。');
    }
  }

  /// 只呈現後端寫給人看的業務提示，不把內部查詢、敏感欄位或連線資訊帶上畫面。
  static String? _said(String message) =>
      RegExp(r'^[\u4e00-\u9fff]').hasMatch(message) && message.length <= 120 ? message : null;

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
        throw const VendorCheckException('核對功能還在更新，請過幾分鐘再試。');
      }
      if (e.message.startsWith('READONLY：')) throw VendorCheckException(e.message.substring('READONLY：'.length));
      if (e.code == '42501' || e.code == 'PGRST301') {
        throw const VendorCheckException('無法核對這家店的廠商，請確認登入身分與進貨權限。');
      }
      if (e.code == '40001' || e.code == '40P01') {
        throw VendorCheckException(_said(e.message) ?? '進貨或核對進度已更新，請重讀後再確認。');
      }
      if (e.code == 'P0001' && _said(e.message) != null) throw VendorCheckException(e.message);
      throw const VendorCheckException('沒有存好。請重新讀取，確認進貨、請款金額和鎖帳狀態。');
    } catch (_) {
      throw const VendorCheckException('連線中斷，請重試或重新讀取確認進度。', retryable: true);
    }
  }

  static List<VendorTick> _ticks(Object? list) {
    try {
      return [for (final item in list as List) VendorTick.fromRow(item as Map)];
    } catch (_) {
      throw const VendorCheckException('廠商清單不完整，請重新讀取。');
    }
  }

  /// 這個月每一家的核對狀態（帳務的清單）
  Future<List<VendorTick>> vendors() async {
    _guard();
    if (_demo) return _demoVendors();
    return _ticks((await _request('vendor_check_load', {'p_vendor': null}))['vendors']);
  }

  /// 勾「已核對」（列入待匯款）或取消；送的是畫面上看到的進貨合計，剛剛變了就不勾、說現在多少。
  /// 好幾家一起勾，有一家不行就全部不勾。回來的是最新的清單。
  Future<List<VendorTick>> tick(List<VendorTick> items, bool on) async {
    _guard();
    if (items.isEmpty || items.any((v) => v.vendor == null)) throw const VendorCheckException('請先補上廠商，才能打勾。');
    if (_demo) return _demoTick(items, on);
    return _ticks((await _request('vendor_tick', {
      'p_items': [for (final v in items) {'vendor': v.vendor, 'cents': v.cents}],
      'p_on': on,
    }))['vendors']);
  }

  VendorCheck _parse(Map<String, dynamic> body, String vendor) {
    _guard();
    if (body['vendor'] != vendor || body['rows'] is! List || body['revision'] is! int ||
        body['snapshot'] is! String || (body['snapshot'] as String).isEmpty ||
        body['state'] is! Map || body['done'] is! bool) {
      throw const VendorCheckException('無法確認這家廠商的進貨，請重新讀取。');
    }
    return VendorCheck.fromJson(body, month: month);
  }

  /// 以清單列的店別、歸屬月、進貨 ID 取回原單，不依賴進貨列表的排序或上限。
  Future<Purchase?> purchase(String id) async {
    _guard();
    if (_demo) {
      final all = await repo.billPurchases(membership.storeId, month);
      _guard();
      return all.where((p) => p.id == id).firstOrNull;
    }
    final row = await Supabase.instance.client
        .from('purchases')
        .select('id,purchase_date,category_code,memo,amount,paid_by,reconciled,source,'
            'superseded_by,excel_covered_at,created_by,vendor_name,no_receipt,photo_path,'
            'updated_at,period_month,vendor_slip_no,suppliers!purchases_supplier_same_store(name)')
        .eq('store_id', membership.storeId)
        // 設了每月結到幾號的廠商，這一期會有上個月的單子（ops 0370）
        .inFilter('period_month', [_day(month), _day(DateTime(month.year, month.month - 1))])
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

  /// 存一家的進度：逐張打勾（mark）、請款金額（quick_draft／quick_clear）、照請款付（quick，只有老闆）、電子帳單（import／withdraw）
  Future<VendorCheck> save(VendorCheck check, String action, Map<String, dynamic> data,
      {required String requestId}) async {
    _guard();
    if (check.month != month || requestId.isEmpty) throw const VendorCheckException('請重新開啟這一頁。');
    if (action == 'quick' && membership.role != Role.owner) {
      throw const VendorCheckException('只有老闆能照請款金額付。');
    }
    if (action == 'quick' || action == 'quick_draft') {
      final cents = data['cents'];
      if (data.length != 1 || cents is! int || !validQuickCents(cents)) {
        throw const VendorCheckException('請款金額請填正整數，最多 9,999,999,999 元。');
      }
    }
    if (action == 'quick_clear' && data.isNotEmpty) throw const VendorCheckException('請重新開啟這一頁。');
    if (_demo) return _demoSave(check, action, data, requestId);
    return _parse(await _request('vendor_check_save', {
      'p_vendor': check.vendor,
      'p_revision': check.revision,
      'p_request': requestId,
      'p_snapshot': check.snapshot,
      'p_action': action,
      'p_data': data,
    }), check.vendor);
  }

  // ---------------- 示範版：只在同一個 Repository 的生命週期內保存，不寫瀏覽器磁碟、不上傳自選檔；換店或換月各自獨立 ----------------
  static final _demos = Expando<_DemoProgress>();
  _DemoProgress get _cache => _demos[repo] ??= _DemoProgress();
  VendorPayableDemoSource? get _source =>
      repo is VendorPayableDemoSource ? repo as VendorPayableDemoSource : null;
  String get _scope => jsonEncode([membership.storeId, _day(month)]);
  bool _demoPaid(String vendor) => _source?.vendorGroupPaid(membership.storeId, month, vendor) == true;

  Future<List<VendorTick>> _demoTick(List<VendorTick> items, bool on) async {
    _source?.guardVendorWrite(membership.storeId, ownerOnly: false);
    final groups = await _demoRows();
    final changes = <VendorCheck>[];
    for (final item in items) {
      final now = _demoLoad(item.vendor!, groups);
      if (on) {
        if (now.rows.isEmpty || now.bookCents != item.cents) {
          throw VendorCheckException('進貨剛剛變了：「${now.vendor}」現在是 ${centsText(now.bookCents).replaceFirst('\$', '')} 元，這次沒有打勾，請看一下再勾');
        }
        if (!now.done) changes.add(now);
      } else if (_cache.ticks.containsKey((_scope, now.vendor))) {
        if (_demoPaid(now.vendor)) {
          throw VendorCheckException('已經標記匯款的不能取消：「${now.vendor}」請老闆先到待匯款取消「已匯款」');
        }
        if (now.quickCents != null && membership.role != Role.owner) {
          throw VendorCheckException('老闆照請款金額確認的，只有老闆能取消：「${now.vendor}」');
        }
        changes.add(now);
      }
    }
    for (final v in changes) {
      final key = (_scope, v.vendor);
      final state = Map<String, dynamic>.of(v.toJson()['state'] as Map<String, dynamic>);
      final bill = state.remove('quick_cents');
      if (bill != null) state['quick_draft_cents'] = bill;
      _cache.checks[key] = VendorCheck.fromJson({...v.toJson(), 'revision': v.revision + 1, 'state': state}, month: month);
      _cache.changed.remove(key);
      on ? _cache.ticks[key] = (v.bookCents, membership.displayName, zgNow()) : _cache.ticks.remove(key);
    }
    return _demoVendors();
  }

  Future<VendorCheck> _demoSave(VendorCheck check, String action, Map<String, dynamic> data, String requestId) async {
    final groups = await _demoRows();
    final latest = _demoLoad(check.vendor, groups);
    final store = membership.storeId;
    _source?.guardVendorWrite(store, ownerOnly: action == 'quick');
    final key = (store, requestId);
    final signature = _stamp([_user, _scope, check.vendor, action, data]);
    if (_cache.requests.containsKey(key)) {
      if (_cache.requests[key] != signature) throw const VendorCheckException('核對動作已變更，請重新讀取。');
      return latest;
    }
    if (latest.snapshot != check.snapshot || latest.revision != check.revision) {
      throw const VendorCheckException('進貨或核對進度已更新，請重讀後再確認。');
    }
    if ((action == 'quick' || action == 'quick_draft') && latest.rows.isEmpty) _validateNewVendor(check.vendor, groups);
    final file = action == 'import' ? data['fingerprint'] as String? : null;
    if (file != null && _cache.files.contains((store, file)) && file != latest.statement?.fingerprint) {
      throw const VendorCheckException('這份帳單已用過或已換版，請確認月份和廠商。');
    }
    final next = applyVendorCheckDemo(latest, action, data, completedName: membership.displayName);
    if (file != null) _cache.files.add((store, file));
    if (action == 'withdraw' && latest.statement != null) _cache.files.remove((store, latest.statement!.fingerprint));
    final id = (_scope, check.vendor);
    _cache.checks[id] = next;
    if (next.done) {
      _cache.ticks[id] = (next.bookCents, membership.displayName, zgNow());
      _cache.changed.remove(id);
    } else {
      // 進貨變了、還沒重新打勾就先存進度：留著原本多少
      if (_cache.ticks.remove(id) case final old?) _cache.changed[id] = old.$1;
    }
    _cache.requests[key] = signature;
    return _demoLoad(check.vendor, groups);
  }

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

  Iterable<String> _demoNames(Map<String?, List<Map<String, dynamic>>> groups) => <String>{
    ...groups.keys.whereType<String>(),
    for (final k in _cache.checks.keys) if (k.$1 == _scope) k.$2,
  };

  // 這個月沒有進貨的，只有帳單或請款金額還沒處理完的才列
  static bool _listed(VendorCheck v) =>
      v.rows.isNotEmpty || v.statement != null || v.quickCents != null || v.quickDraftCents != null;

  /// 示範版待匯款用：每一家現在的進度
  Future<List<VendorCheck>> demoChecks() async {
    if (!_demo) throw StateError('僅供示範資料使用');
    final groups = await _demoRows();
    return _demoNames(groups).map((n) => _demoLoad(n, groups)).where(_listed).toList();
  }

  /// 設了每月結到幾號的廠商（ops 0370）；跟進貨一起讀，_demoLoad 算這一期從哪天到哪天用
  var _closings = const <String, VendorContact>{};

  /// 同資料庫 app.vendor_bill_from、vendor_bill_to；清單上有比那天還早的貨（剛換結帳日），從上個月 1 號都收
  ({String? from, String? to}) _demoPeriod(String vendor, List<Map<String, dynamic>> rows) {
    final v = _closings[vendor.toLowerCase()];
    final day = v?.closeDay, on = v?.closeFrom;
    final start = day != null && on!.isBefore(month) ? DateTime(month.year, month.month - 1, day + 1) : month;
    final from = rows.any((r) => (r['day'] as String).compareTo(_day(start)) < 0) ? DateTime(month.year, month.month - 1) : start;
    return (
      from: from == month ? null : _day(from),
      to: day != null && !on!.isAfter(month) ? _day(DateTime(month.year, month.month, day)) : null,
    );
  }

  Future<Map<String?, List<Map<String, dynamic>>>> _demoRows() async {
    final all = await repo.billPurchases(membership.storeId, month);
    _guard();
    _closings = {
      for (final v in await repo.vendorContacts(membership.storeId))
        if (v.closeFrom != null) v.name.trim().toLowerCase(): v,
    };
    _guard();
    final rules = VendorRules.of(membership.storeId, membership.storeName);
    final groups = <String?, List<Map<String, dynamic>>>{};
    for (final p in all) {
      if (!p.counted || p.paidBy != 'vendor') continue;
      final name = vendorGroupName(p, rules);
      final vendor = name == '未填廠商' ? null : name;
      final row = <String, dynamic>{
        'vendor': vendor, 'id': p.id, 'day': _day(p.purchaseDate),
        'slip': p.vendorSlipNo, 'cents': (p.amount * 100).round(),
      };
      // 版本只看日期、單號、金額：核銷、補照片不用重看（ops 0342）
      row['stamp'] = _stamp(row);
      row.addAll({'photo': p.photoPath, 'source': p.source, 'category': p.categoryCode, 'memo': p.memo});
      groups.putIfAbsent(vendor, () => []).add(row);
    }
    return groups;
  }

  static String _stamp(Object o) => sha256.convert(utf8.encode(jsonEncode(o))).toString();

  VendorCheck _demoLoad(String vendor, Map<String?, List<Map<String, dynamic>>> groups) {
    final rows = List.of(groups[vendor] ?? <Map<String, dynamic>>[])
      ..sort((a, b) => '${a['day']}${a['id']}'.compareTo('${b['day']}${b['id']}'));
    final key = (_scope, vendor);
    final prior = _cache.checks[key];
    final tick = _cache.ticks[key];
    final book = rows.fold<int>(0, (n, row) => n + (row['cents'] as int));
    // 待匯款不分大小寫：沒有進貨、只照請款付的，後來登了同名（大小寫不同）的進貨就要重看，免得列兩次
    final clash = rows.isEmpty && groups.keys.whereType<String>().any((v) => v.toLowerCase() == vendor.toLowerCase());
    final done = tick != null && tick.$1 == book && (rows.isNotEmpty || (prior?.quickCents != null && !clash));
    final from = done ? null : tick?.$1 ?? _cache.changed[key];
    final period = _demoPeriod(vendor, rows);
    return _parse({
      if (period.from case final d?) 'bill_from': d,
      if (period.to case final d?) 'bill_to': d,
      'completed_at': done ? tick.$3.toUtc().toIso8601String() : null,
      'completed_name': done ? tick.$2 : null,
      'vendor': vendor, 'rows': rows, 'snapshot': _stamp([_scope, vendor, [for (final r in rows) r['stamp']]]),
      'revision': prior?.revision ?? 0,
      'state': prior?.toJson()['state'] ?? <String, dynamic>{},
      'done': done, 'changed': from != null, 'from_cents': from,
      'paid': membership.role == Role.owner && _demoPaid(vendor),
      'locked': false,
    }, vendor);
  }

  Future<List<VendorTick>> _demoVendors() async {
    final groups = await _demoRows();
    final owner = membership.role == Role.owner;
    return [
      for (final name in _demoNames(groups))
        if (_demoLoad(name, groups) case final v when _listed(v))
          VendorTick(
            vendor: name, count: v.rows.length, cents: v.bookCents, done: v.done, changed: v.changed, fromCents: v.fromCents,
            quickCents: v.done ? v.quickCents : null, billCents: v.quickDraftCents ?? (v.done ? null : v.quickCents),
            seen: v.rows.where((r) => v.markFor(r)?.status == 'ok').length,
            payee: owner ? _source?.vendorPayee(membership.storeId, month, name) : null, paid: v.paid,
          ),
      for (final row in groups[null] ?? const <Map<String, dynamic>>[])
        VendorTick(vendor: null, count: 1, cents: row['cents'] as int),
    ];
  }
}

class _DemoProgress {
  final checks = <(String, String), VendorCheck>{};
  final ticks = <(String, String), (int cents, String by, DateTime at)>{};
  final changed = <(String, String), int>{};
  final requests = <(String, String), String>{};
  final files = <(String, String)>{};
}
