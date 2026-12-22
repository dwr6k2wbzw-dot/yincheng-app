import 'dart:js_interop';

import '../data/safe_link.dart';

@JS('window.open')
external JSAny? _windowOpen(JSString url, JSString target);

/// 另開網頁或撥電話（iPhone 主畫面 App 會開在 Safari 視窗裡，關掉就回到 App）
void openExternal(String url) {
  if (!isSafeLink(url)) return;
  _windowOpen(url.toJS, (url.startsWith('tel:') ? '_self' : '_blank').toJS);
}

@JS('window.location.assign')
external void _assign(JSString url);

/// 同一個分頁轉去別的網址（連結 Google／Dropbox 的同意畫面，同意完會轉回 App）
void goTo(String url) {
  if (isSafeLink(url)) _assign(url.toJS);
}

extension type _Style(JSObject _) implements JSObject {
  external set position(JSString v);
  external set top(JSString v);
  external set opacity(JSString v);
}

extension type _El(JSObject _) implements JSObject {
  external set value(JSString v);
  external void setAttribute(JSString name, JSString value);
  external _Style get style;
  external void select();
  external void setSelectionRange(JSNumber start, JSNumber end);
  external void appendChild(_El child);
  external void remove();
}

extension type _Doc(JSObject _) implements JSObject {
  external _El createElement(JSString tag);
  external _El? get body;
  external JSBoolean execCommand(JSString command);
}

@JS('document')
external _Doc get _document;

/// 馬上把字複製起來（不用等）：要在同一下按裡接著另開網頁時用。
/// 先複製再另開，iPhone Safari 才不會因為畫面換到新分頁而複製失敗。回傳有沒有複製成功
bool copyTextNow(String text) {
  try {
    final body = _document.body;
    if (body == null) return false;
    final ta = _document.createElement('textarea'.toJS);
    ta.value = text.toJS;
    ta.setAttribute('readonly'.toJS, ''.toJS);
    ta.style
      ..position = 'fixed'.toJS
      ..top = '0'.toJS
      ..opacity = '0'.toJS;
    body.appendChild(ta);
    ta.select();
    ta.setSelectionRange(0.toJS, text.length.toJS);
    final ok = _document.execCommand('copy'.toJS).toDart;
    ta.remove();
    return ok;
  } catch (_) {
    return false;
  }
}


@JS('ycOpenHtml')
external JSBoolean _openHtml(JSString html);

/// 另開一頁 HTML（列印用）；被瀏覽器擋掉回 false
bool openHtml(String html) {
  try {
    return _openHtml(html.toJS).toDart;
  } catch (_) {
    return false;
  }
}
