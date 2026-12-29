// 登入憑證在路上過期：換一張新的、同一個請求再送一次，畫面上看不到「JWT expired」（老闆的 Mac 睡過早上 6 點，2026-12-29）
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:yincheng_ops/data/expired_login.dart';
import 'package:yincheng_ops/data/repository.dart';

String _b64(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');

/// 一張 [life] 之後過期的登入憑證；[name] 只是拿來分是哪一張，[who] 是誰的
Map<String, dynamic> _session(String name, Duration life, {String who = 'u1'}) {
  final exp = DateTime.now().add(life).millisecondsSinceEpoch ~/ 1000;
  final user = {'id': who, 'aud': 'authenticated', 'role': 'authenticated', 'created_at': '2026-01-01T00:00:00Z', 'app_metadata': <String, dynamic>{}, 'user_metadata': <String, dynamic>{}};
  return {
    'access_token': '${_b64({'alg': 'HS256', 'typ': 'JWT'})}.${_b64({'sub': who, 'exp': exp, 'n': name})}.x',
    'token_type': 'bearer',
    'expires_in': life.inSeconds,
    'expires_at': exp,
    'refresh_token': 'refresh-$name',
    'user': user,
  };
}

/// 假的伺服器：[expired] 裡的憑證一律回「過期」，其他的照收；記下收到什麼
class _Server {
  _Server(this.expired);
  final Set<String> expired;
  final got = <http.Request>[];
  int refreshed = 0;
  bool refreshDown = false;
  String reason = 'JWT expired';
  Duration slow = Duration.zero, slowRefresh = Duration.zero;
  Map<String, dynamic> next = _session('新的', const Duration(hours: 1));

  Future<http.Response> call(http.Request r) async {
    http.Response json(Object b, int code) => http.Response(jsonEncode(b), code, request: r, headers: {'content-type': 'application/json; charset=utf-8'});
    if (r.url.path == '/auth/v1/logout') return http.Response('', 204, request: r);
    if (r.url.path == '/auth/v1/token') {
      refreshed++;
      if (slowRefresh > Duration.zero) await Future<void>.delayed(slowRefresh);
      if (refreshDown) throw http.ClientException('Failed to fetch', r.url);
      return json(next, 200);
    }
    got.add(r);
    if (slow > Duration.zero) await Future<void>.delayed(slow);
    final token = (r.headers['Authorization'] ?? '').replaceFirst('Bearer ', '');
    if (expired.contains(token)) return json({'code': 'PGRST303', 'details': null, 'hint': null, 'message': reason}, 401);
    return json(r.method == 'POST' ? {'ok': true} : [{'id': 1}], 200);
  }
}

Future<SupabaseClient> _db(_Server server, {Map<String, dynamic>? signedIn}) async {
  late final SupabaseClient db;
  db = SupabaseClient('https://demo.supabase.co', 'anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: ExpiredLoginClient(MockClient(server.call), (used) => newLoginToken(db.auth, used)));
  addTearDown(db.dispose);
  if (signedIn != null) await db.auth.recoverSession(jsonEncode(signedIn));
  return db;
}

void main() {
  final old = _session('舊的', const Duration(minutes: 30));
  final oldToken = old['access_token'] as String;

  test('一整批都過期：只換一次憑證，每個請求各自再送一次就讀到了', () async {
    final server = _Server({oldToken});
    final db = await _db(server, signedIn: old);
    final rows = await Future.wait([for (var i = 0; i < 23; i++) db.from('daily_revenue').select('id').eq('n', i)]);
    expect(rows.every((r) => r.single['id'] == 1), isTrue);
    expect(server.refreshed, 1);
    expect(server.got.length, 46);
    expect(server.got.skip(23).every((r) => r.headers['Authorization'] == 'Bearer ${server.next['access_token']}'), isTrue);
  });

  test('送出去才過期（睡著之前備好的）：一樣換新的再送', () async {
    // 送的時候還有 30 秒多一點，伺服器回來時套件自己也算它過期了
    final soon = _session('快過期', const Duration(seconds: 32));
    final server = _Server({soon['access_token'] as String})..slow = const Duration(seconds: 3);
    final db = await _db(server, signedIn: soon);
    expect(await db.from('daily_revenue').select('id'), [{'id': 1}]);
    expect(server.refreshed, 1);
  });

  test('再送的那一次內容一模一樣，只有憑證換掉', () async {
    final server = _Server({oldToken});
    final db = await _db(server, signedIn: old);
    expect(await db.rpc('revenue_save', params: {'p_note': '含稅', 'p_total': 1200}), {'ok': true});
    final [a, b] = server.got;
    expect((b.method, b.url, b.body), (a.method, a.url, a.body));
    expect(b.body, contains('含稅'));
    Map<String, String> rest(http.Request r) => {...r.headers}..removeWhere((k, _) => k.toLowerCase() == 'authorization');
    expect(rest(b), rest(a));
  });

  test('換了新的還是說過期：照實回錯誤，不會一直重送', () async {
    final server = _Server({oldToken});
    server.expired.add(server.next['access_token'] as String);
    final db = await _db(server, signedIn: old);
    await expectLater(db.from('daily_revenue').select('id'), throwsA(isA<PostgrestException>()));
    expect((server.refreshed, server.got.length), (1, 2));
  });

  test('換不到新的（剛好沒網路）：不再送，畫面寫中文', () async {
    final server = _Server({oldToken})..refreshDown = true;
    final db = await _db(server, signedIn: old);
    final e = await db.from('daily_revenue').select('id').then<Object?>((_) => null, onError: (Object e) => e);
    expect(friendlyError(e!), expiredLoginText);
    expect(server.got.length, 1);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('別的原因被擋（不是過期）、還沒登入：都不換、不重送', () async {
    final server = _Server({oldToken})..reason = 'No suitable key was found to decode the JWT';
    final db = await _db(server, signedIn: old);
    await expectLater(db.from('daily_revenue').select('id'), throwsA(isA<PostgrestException>()));
    expect((server.refreshed, server.got.length), (0, 1));

    final guest = _Server({'anon-key'});
    final noOne = await _db(guest);
    await expectLater(noOne.from('stores').select('id'), throwsA(isA<PostgrestException>()));
    expect((guest.refreshed, guest.got.length), (0, 1));
  });

  test('被擋下來的內容照樣讀得到（錯誤代碼、說明不會不見）', () async {
    final server = _Server({oldToken})..reason = 'permission denied for table payroll';
    final db = await _db(server, signedIn: old);
    final e = await db.from('payroll').select('id').then<Object?>((_) => null, onError: (Object e) => e);
    expect(e, isA<PostgrestException>().having((x) => (x.code, x.message), 'code, message', ('PGRST303', 'permission denied for table payroll')));
  });

  // 舊帳號的操作不能用新帳號的身分再做一次（Codex 2026-12-29）
  for (final (moment, slow, slowRefresh) in [
    ('等資料庫回答的時候', const Duration(milliseconds: 300), Duration.zero),
    ('換憑證的時候', Duration.zero, const Duration(milliseconds: 300)),
  ]) {
    for (final (what, act) in <(String, Future<void> Function(SupabaseClient))>[
      ('換另一個人登入', (SupabaseClient db) => db.auth.recoverSession(jsonEncode(_session('別人的', const Duration(hours: 1), who: 'u2')))),
      ('登出', (SupabaseClient db) => db.auth.signOut(scope: SignOutScope.local)),
    ]) {
      test('$moment$what：舊的操作不再送', () async {
        final server = _Server({oldToken})
          ..slow = slow
          ..slowRefresh = slowRefresh;
        final db = await _db(server, signedIn: old);
        final done = db.rpc('push_pref_set', params: {'p_kind': 'swap', 'p_on': false}).then<Object?>((_) => null, onError: (Object e) => e);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await act(db);
        expect(await done, isA<PostgrestException>());
        expect(server.got.length, 1);
      });
    }
  }

  test('只管資料庫的查詢；登入、檔案、雲端程式不經手', () async {
    var asked = 0;
    final c = ExpiredLoginClient(MockClient((r) async => http.Response('JWT expired', 401, request: r)), (_) async {
      asked++;
      return '新的';
    });
    for (final path in ['/auth/v1/user', '/storage/v1/object/receipts/a.jpg', '/functions/v1/assistant']) {
      expect((await c.get(Uri.parse('https://demo.supabase.co$path'), headers: {'Authorization': 'Bearer x'})).body, 'JWT expired');
    }
    expect(asked, 0);
  });
}
