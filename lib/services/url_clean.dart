import 'dart:js_interop';

@JS('history.replaceState')
external void _replaceState(JSAny? data, JSString unused, JSString url);

/// 網址拿掉 reset=1（忘記密碼信的連結帶來的）：設好新密碼後重新整理，不會又要求設一次
void dropResetParam() {
  try {
    final u = Uri.base;
    if (!u.queryParameters.containsKey('reset')) return;
    final q = Map.of(u.queryParameters)..remove('reset');
    final clean = '${u.origin}${u.path}${q.isEmpty ? '' : '?${Uri(queryParameters: q).query}'}';
    _replaceState(null, ''.toJS, clean.toJS);
  } catch (_) {}
}

/// 網址拿掉 open、sid（點手機通知打開的，修改清單 #56）：切到班表之後重新整理，不會又跳回班表
void dropPushOpenParams() {
  try {
    final u = Uri.base;
    if (!u.queryParameters.containsKey('open') && !u.queryParameters.containsKey('sid')) return;
    final q = Map.of(u.queryParameters)
      ..remove('open')
      ..remove('sid');
    final clean = '${u.origin}${u.path}${q.isEmpty ? '' : '?${Uri(queryParameters: q).query}'}';
    _replaceState(null, ''.toJS, clean.toJS);
  } catch (_) {}
}
