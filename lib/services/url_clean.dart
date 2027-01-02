import 'dart:js_interop';

import '../data/invite_link.dart' show startLink;

@JS('history.replaceState')
external void _replaceState(JSAny? data, JSString unused, JSString url);

/// 網址拿掉這幾個參數，其他的留著、不重新整理。有一個在就全部拿掉
void _drop(List<String> keys, [List<String> along = const []]) {
  try {
    final u = Uri.base;
    if (!keys.any(u.queryParameters.containsKey)) return;
    final q = Map.of(u.queryParameters)..removeWhere((k, _) => keys.contains(k) || along.contains(k));
    final clean = '${u.origin}${u.path}${q.isEmpty ? '' : '?${Uri(queryParameters: q).query}'}';
    _replaceState(null, ''.toJS, clean.toJS);
  } catch (_) {}
}

/// 忘記密碼信的連結帶來的（reset=1）：設好新密碼後重新整理，不會又要求設一次
void dropResetParam() => _drop(['reset']);

/// 點手機通知打開的（修改清單 #56）：切到班表之後重新整理，不會又跳回班表。
/// view：商圈通知要看哪一種（ops 0359）；day：訂位待確認是哪一天（ops 0292）
void dropPushOpenParams() => _drop(['open', 'sid'], ['view', 'day']);

/// 連結 Google／Dropbox 回來帶的（ops 0225）：重新整理不會又跳提示
void dropCloudParams() => _drop(['cloud', 'provider', 'msg', 'cs']);

/// 外面的 AI 要接上時帶過來的（ops 0238）：重新整理不會又跳同意頁
void dropAiAuthParam() => _drop(['authorization_id']);

/// 打卡平板的配對網址（ops 0290）：配對碼只能用一次，重新整理不會又跳到輸入配對碼
void dropPairParam() => _drop(['pair']);

/// 邀請連結的邀請碼：加入了、或說不要之後重新整理，不會又問一次「要加入嗎」（測試報告 A-01）
void dropInviteParam() => _drop(['invite']);

/// 官網「免費試用」過來的：回到登入、或登入了就不算，之後登出、重新整理不會又跳到建立帳號
void forgetStartLink() {
  startLink = false;
  _drop(['start']);
}
