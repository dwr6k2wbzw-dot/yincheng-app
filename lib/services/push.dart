import 'dart:convert';
import 'dart:js_interop';

import '../data/push_open.dart';

export '../data/push_open.dart';

// 手機推播（修改清單 #56、ops 0212）：JS 在 tool/patch_index.py（yc-push），收推播、點通知在 tool/sw.js
@JS('ycPushInfo')
external JSString? _info();
@JS('ycPushCurrent')
external JSPromise<JSString> _current();
@JS('ycPushSubscribe')
external JSPromise<JSString> _subscribe(JSString key);
@JS('ycPushUnsubscribe')
external JSPromise<JSString> _unsubscribe();
@JS('ycPushPendingUrl')
external JSString? get _pendingUrl;
@JS('ycPushPendingUrl')
external set _pendingUrl(JSString? v);
@JS('ycOnPushOpen')
external set _onPushOpen(JSFunction? f);

PushSub? _parse(String s) {
  if (s.isEmpty) return null;
  try {
    return PushSub.fromJson(jsonDecode(s));
  } catch (_) {
    return null;
  }
}

class WebPushBridge implements PushBridge {
  const WebPushBridge();

  @override
  PushState info() {
    try {
      return pushStateOf(_info()?.toDart);
    } catch (_) {
      return PushState.unsupported;
    }
  }

  @override
  Future<PushSub?> current() async {
    try {
      return _parse((await _current().toDart).toDart);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<PushSub> subscribe(String publicKey) async {
    final s = _parse((await _subscribe(publicKey.toJS).toDart).toDart);
    if (s == null) throw Exception('message: 這支手機沒辦法開通知,');
    return s;
  }

  @override
  Future<String?> unsubscribe() async {
    final e = (await _unsubscribe().toDart).toDart;
    return e.isEmpty ? null : e;
  }
}

/// 點通知時 App 已經開著：service worker 送訊息過來（網址），交給 [onOpen]
void listenPushOpen(void Function(String url) onOpen) {
  try {
    _onPushOpen = ((JSString url) => onOpen(url.toDart)).toJS;
    final pending = _pendingUrl;
    if (pending != null) {
      _pendingUrl = null;
      onOpen(pending.toDart);
    }
  } catch (_) {}
}
