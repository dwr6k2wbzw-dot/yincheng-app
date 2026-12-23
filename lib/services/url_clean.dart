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
      ..remove('sid')
      ..remove('view') // ops 0359：商圈通知帶要看哪一種
      ..remove('day'); // ops 0292：訂位待確認帶那一天
    final clean = '${u.origin}${u.path}${q.isEmpty ? '' : '?${Uri(queryParameters: q).query}'}';
    _replaceState(null, ''.toJS, clean.toJS);
  } catch (_) {}
}

/// 網址拿掉 cloud、provider、msg、cs（連結 Google／Dropbox 回來帶的，ops 0225）：重新整理不會又跳提示
void dropCloudParams() {
  try {
    final u = Uri.base;
    const keys = ['cloud', 'provider', 'msg', 'cs'];
    if (!keys.any(u.queryParameters.containsKey)) return;
    final q = Map.of(u.queryParameters)..removeWhere((k, _) => keys.contains(k));
    final clean = '${u.origin}${u.path}${q.isEmpty ? '' : '?${Uri(queryParameters: q).query}'}';
    _replaceState(null, ''.toJS, clean.toJS);
  } catch (_) {}
}

/// 網址拿掉 authorization_id（外面的 AI 要接上時帶過來的，ops 0238）：重新整理不會又跳同意頁
void dropAiAuthParam() {
  try {
    final u = Uri.base;
    if (!u.queryParameters.containsKey('authorization_id')) return;
    final q = Map.of(u.queryParameters)..remove('authorization_id');
    final clean = '${u.origin}${u.path}${q.isEmpty ? '' : '?${Uri(queryParameters: q).query}'}';
    _replaceState(null, ''.toJS, clean.toJS);
  } catch (_) {}
}

/// 網址拿掉 pair（打卡平板的配對網址，ops 0290）：配對碼只能用一次，重新整理不會又跳到輸入配對碼
void dropPairParam() {
  try {
    final u = Uri.base;
    if (!u.queryParameters.containsKey('pair')) return;
    final q = Map.of(u.queryParameters)..remove('pair');
    final clean = '${u.origin}${u.path}${q.isEmpty ? '' : '?${Uri(queryParameters: q).query}'}';
    _replaceState(null, ''.toJS, clean.toJS);
  } catch (_) {}
}
