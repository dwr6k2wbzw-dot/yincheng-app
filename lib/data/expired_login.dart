import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// 登入憑證在路上過期（資料庫回「JWT expired」）：換一張新的，同一個請求再送一次，畫面上看不到這件事。
///
/// 平常套件送出之前就會先換好。換不到的是：電腦、平板睡著之前備好的請求，醒來才真的送出去；裝置時間走慢的
/// 也是（以為還沒過期）。原本營收、進貨、班表會停在一句英文「JWT expired」，網路好了也不會自己恢復
/// （老闆的 Mac 睡過早上 6 點，2026-12-29）。資料庫是在門口擋下來的，什麼都還沒做，再送一次不會重複新增。
class ExpiredLoginClient extends http.BaseClient {
  ExpiredLoginClient(this._inner, this._newToken);

  final http.Client _inner;

  /// 換一張新的：給剛剛被說過期的那一張。沒有登入、已經換人登入回 null，換不到丟出錯誤
  final Future<String?> Function(String used) _newToken;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final res = await _inner.send(request);
    if (res.statusCode != 401 || request is! http.Request || !request.url.path.startsWith('/rest/v1/')) return res;
    final body = await res.stream.toBytes();
    if (utf8.decode(body, allowMalformed: true).contains('JWT expired')) {
      final used = (request.headers['Authorization'] ?? '').replaceFirst('Bearer ', '');
      String? token;
      try {
        token = await _newToken(used);
      } catch (_) {} // 換不到（剛好沒網路）：照資料庫原本的回答
      if (token != null && token != used) {
        return _inner.send(http.AbortableRequest(request.method, request.url,
            abortTrigger: request is http.Abortable ? (request as http.Abortable).abortTrigger : null)
          ..headers.addAll(request.headers)
          ..headers['Authorization'] = 'Bearer $token'
          ..bodyBytes = request.bodyBytes);
      }
    }
    return http.StreamedResponse(Stream.value(body), res.statusCode,
        contentLength: body.length, request: res.request, headers: res.headers, reasonPhrase: res.reasonPhrase);
  }

  @override
  void close() => _inner.close();
}

/// 一次很多個請求都說過期也只換一次：別人換好了就用那一張，正在換就一起等（套件自己會併成一次）。
/// 等的時候登出、換人登入了就回 null：舊帳號的操作不能用新帳號的身分再做一次（Codex 2026-12-29）
Future<String?> newLoginToken(GoTrueClient auth, String used) async {
  if ((await auth.getSession())?.accessToken == used) await auth.refreshSession();
  final now = auth.currentSession;
  return now != null && now.user.id == _whose(used) ? now.accessToken : null;
}

/// 這張憑證是誰的（中間那一段是內容，sub＝使用者代號）；看不懂回 null
String? _whose(String token) {
  try {
    return (jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1])))) as Map)['sub'] as String?;
  } catch (_) {
    return null;
  }
}

/// App 連資料庫用的（lib/main.dart）
http.Client databaseClient() =>
    ExpiredLoginClient(http.Client(), (used) => newLoginToken(Supabase.instance.client.auth, used));
