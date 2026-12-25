import 'package:yincheng_ops/zg_now.dart';
import 'dart:convert';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../config.dart';
import 'models.dart';

typedef OpenApiJson = Map<String, dynamic>;

class OpenApiError implements Exception {
  final String message;
  const OpenApiError(this.message);
  static const staleReport = OpenApiError('掌燈營收已變動，請查看最新金額後重新確認。');
  @override
  String toString() => message;
}

/// 金鑰、Webhook 及報表一律不進共用快取。
abstract class OpenApiClient {
  const OpenApiClient();
  static const demoHookUrl = 'https://demo.invalid/webhook/pos';
  static OpenApiClient forApp(Membership m) {
    if (m.role != Role.owner) throw const OpenApiError('只有老闆可以管理串接。');
    if (AppConfig.demo) return OpenApiClient.demo(m.storeId);
    return _Rpc(m.storeId, Supabase.instance.client);
  }

  factory OpenApiClient.demo(String storeId) =>
      _Demo.stores.putIfAbsent(storeId, _Demo.new);
  bool get demo;
  String get baseUrl;
  Future<bool> visible();
  Future<OpenApiJson> overview();
  Future<OpenApiJson> issue(
      String name, List<String> scopes, int days, int rpm);
  Future<OpenApiJson> revoke(String id);
  /// 從今天起再用 90 天，同一把金鑰（ops 0372）
  Future<OpenApiJson> extend(String id);
  /// expectedActual 是老闆按下確認時看到的掌櫃營收，未登錄必須傳 null，不能改成 0。
  Future<OpenApiJson> review(String id, String decision, num? expectedActual);
  Future<OpenApiJson> hookStatus();
  Future<OpenApiJson> hookSet(String? url);
}

class _Rpc extends OpenApiClient {
  _Rpc(this.store, this.db);
  final String store;
  final SupabaseClient db;
  @override
  bool get demo => false;
  @override
  String get baseUrl => '${AppConfig.supabaseUrl}/functions/v1/open-api/v1';
  Future<Object?> _call(String fn, [OpenApiJson params = const {}]) async {
    final uid = db.auth.currentUser?.id;
    if (uid == null) throw const OpenApiError('請重新登入再試。');
    try {
      final result = await db.rpc('open_api_$fn', params: {
        ...params,
        'p_store': store
      }).timeout(const Duration(seconds: 20));
      if (uid != db.auth.currentUser?.id) {
        throw const OpenApiError('帳號已變更，請重新開啟。');
      }
      return result;
    } on PostgrestException catch (e) {
      if (e.message.startsWith('OPEN_API_LIMIT')) {
        throw const OpenApiError('每店最多 5 把有效金鑰，請先撤銷不再使用的金鑰。');
      }
      if (e.message.startsWith('OPEN_API_REVIEWED')) {
        throw const OpenApiError('這筆日報已經處理，請重新整理。');
      }
      if (e.message.startsWith('OPEN_API_STALE')) throw OpenApiError.staleReport;
      if (e.message.startsWith('OPEN_API_EXPIRED')) {
        throw const OpenApiError('這把金鑰已經到期或撤銷了，請重新新增一把。');
      }
      if (e.code == 'PGRST202' && fn == 'extend') {
        throw const OpenApiError('現在還不能延長，請晚一點再試。');
      }
      if (e.code == '55000') {
        throw const OpenApiError('通知服務尚未就緒，請稍後再試或聯絡平台。');
      }
      if (e.code == '42501') throw const OpenApiError('請確認目前的店家與串接權限。');
      if (e.code == '22023') throw const OpenApiError('請確認輸入內容是否符合格式。');
      if (e.code == 'P0002') throw const OpenApiError('找不到這筆資料，請重新整理。');
      if (e.code == 'PGRST202') throw const OpenApiError('這家店尚未開放串接。');
      throw const OpenApiError('無法完成操作，請重新整理確認目前狀態。');
    } on OpenApiError {
      rethrow;
    } catch (_) {
      throw const OpenApiError('無法確認結果，請先重新整理。若遺失新金鑰，請先撤銷再建立。');
    }
  }

  Future<OpenApiJson> _json(String fn, [OpenApiJson params = const {}]) async {
    final r = await _call(fn, params);
    if (r is! OpenApiJson) throw const OpenApiError('無法確認結果，請重新整理。');
    return r;
  }

  @override
  Future<bool> visible() async => await _call('visible') == true;
  @override
  Future<OpenApiJson> overview() => _json('overview');
  @override
  Future<OpenApiJson> issue(
          String name, List<String> scopes, int days, int rpm) =>
      _json('issue', {
        'p_name': name.trim(),
        'p_scopes': scopes,
        'p_days': days,
        'p_rpm': rpm
      });
  @override
  Future<OpenApiJson> revoke(String id) => _json('revoke', {'p_id': id});
  @override
  Future<OpenApiJson> extend(String id) => _json('extend', {'p_id': id});
  @override
  Future<OpenApiJson> review(String id, String decision, num? expectedActual) =>
      _json('review', {'p_id': id, 'p_decision': decision, 'p_expected_actual': expectedActual});
  @override
  Future<OpenApiJson> hookStatus() => _json('hook_status');
  @override
  Future<OpenApiJson> hookSet(String? url) =>
      _json('hook_set', {'p_url': url?.trim()});
}

/// 示範金鑰只在記憶體中產生，格式無法通過正式驗證。示範設定不留網址、不送網路請求。
class _Demo extends OpenApiClient {
  static final stores = <String, _Demo>{};
  final _keys = <OpenApiJson>[],
      _reports = <OpenApiJson>[],
      _logs = <OpenApiJson>[];
  String? _host;
  static const _uuid = Uuid();
  static String _stamp([Duration ago = Duration.zero]) =>
      zgNow().toUtc().subtract(ago).toIso8601String();
  static String _day(int n) => zgNow()
      .toUtc()
      .add(const Duration(hours: 8))
      .subtract(Duration(days: n))
      .toIso8601String()
      .substring(0, 10);
  _Demo() {
    const name = '收銀機日報';
    _keys.add({
      'id': _uuid.v4(),
      'name': name,
      'suffix': 'c302',
      'scopes': ['pos:write'],
      'rpm': 10,
      'created_at': _stamp(const Duration(days: 3)),
      'expires_at': _stamp(const Duration(days: -27)),
      'last_used_at': _stamp(const Duration(minutes: 12)),
      'revoked_at': null
    });
    for (final n in [1, 2]) {
      _reports.add({
        'id': _uuid.v4(),
        'key_name': name,
        'biz_date': _day(n),
        'amount': n == 1 ? 12680 : 9200,
        'actual': n == 1 ? 12380 : 9200,
        'created_at': _stamp(Duration(days: n - 1, minutes: 12))
      });
      _logs.add({
        'key_name': name,
        'action': 'pos:write',
        'status': 201,
        'created_at': _stamp(Duration(days: n - 1, minutes: 12))
      });
    }
  }
  @override
  bool get demo => true;
  @override
  String get baseUrl => 'https://demo.invalid/functions/v1/open-api/v1';
  @override
  Future<bool> visible() async => true;
  @override
  Future<OpenApiJson> overview() async => jsonDecode(jsonEncode({
        'enabled': true,
        'keys': _keys,
        'reports': _reports,
        'logs': _logs,
      })) as OpenApiJson;
  void _log(String name, String action) => _logs.insert(0, {
        'key_name': name,
        'action': action,
        'status': action == 'issue' ? 201 : 200,
        'created_at': _stamp()
      });
  @override
  Future<OpenApiJson> issue(
      String name, List<String> scopes, int days, int rpm) async {
    if (_keys.where((e) => e['revoked_at'] == null).length >= 5) {
      throw const OpenApiError('每店最多 5 把有效金鑰，請先撤銷不再使用的金鑰。');
    }
    if (name.trim().isEmpty ||
        name.trim().runes.length > 32 ||
        scopes.isEmpty ||
        !const {'pos:write', 'revenue:read', 'purchases:read'}
            .containsAll(scopes) ||
        scopes.toSet().length != scopes.length ||
        !const [7, 30, 90].contains(days) ||
        !const [10, 30, 60].contains(rpm)) {
      throw const OpenApiError('請檢查名稱、權限、有效期限與使用上限。');
    }
    final token = 'zg_demo_${_uuid.v4().replaceAll('-', '')}';
    _keys.insert(0, {
      'id': _uuid.v4(),
      'name': name.trim(),
      'suffix': token.substring(token.length - 4),
      'scopes': List.of(scopes),
      'rpm': rpm,
      'created_at': _stamp(),
      'expires_at': _stamp(Duration(days: -days)),
      'last_used_at': null,
      'revoked_at': null
    });
    _log(name.trim(), 'issue');
    return {'token': token};
  }

  @override
  Future<OpenApiJson> revoke(String id) async {
    final row = _keys.where((e) => e['id'] == id).firstOrNull;
    if (row == null) throw const OpenApiError('查無這把金鑰。');
    if (row['revoked_at'] == null) {
      row['revoked_at'] = _stamp();
      _log(row['name'] as String, 'revoke');
    }
    return {'ok': true};
  }

  @override
  Future<OpenApiJson> extend(String id) async {
    final row = _keys.where((e) => e['id'] == id).firstOrNull;
    if (row == null) throw const OpenApiError('查無這把金鑰。');
    if (row['revoked_at'] != null) throw const OpenApiError('這把金鑰已經到期或撤銷了，請重新新增一把。');
    row['expires_at'] = _stamp(const Duration(days: -90));
    _log(row['name'] as String, 'extend');
    return {'expires_at': row['expires_at']};
  }

  @override
  Future<OpenApiJson> review(String id, String decision, num? expectedActual) async {
    final row = _reports.where((e) => e['id'] == id).firstOrNull;
    if (row == null || !const ['checked', 'ignored'].contains(decision)) {
      throw const OpenApiError('請重新整理日報。');
    }
    if (row['actual'] != expectedActual) throw OpenApiError.staleReport;
    _reports.remove(row);
    _log(row['key_name'] as String, decision);
    return {'ok': true};
  }

  @override
  Future<OpenApiJson> hookStatus() async => {
        'enabled': _host != null,
        'host': _host,
        'last_status': null,
        'last_at': null,
        'pending': 0
      };
  @override
  Future<OpenApiJson> hookSet(String? url) async {
    final path = url?.trim();
    if (path != null &&
        path != OpenApiClient.demoHookUrl &&
        (path.length > 512 ||
            !RegExp(r'^https://(hook\.(eu1|eu2|us1|us2)\.make\.com/[A-Za-z0-9_-]{16,128}|hooks\.zapier\.com/hooks/catch/[0-9]{1,20}/[A-Za-z0-9_-]{4,64}/?|[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.app\.n8n\.cloud/webhook/[A-Za-z0-9_-]{1,128}(/[A-Za-z0-9_-]{1,128}){0,3}/?)$')
                .hasMatch(path))) {
      throw const OpenApiError('網址格式不符。請按「填入示範網址」再試一次。');
    }
    _host = path == null ? null : Uri.parse(path).host;
    return {
      'ok': true,
      'secret': path == null ? null : 'demo_signature_${_uuid.v4()}'
    };
  }
}
