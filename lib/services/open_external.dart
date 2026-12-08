import 'dart:js_interop';

@JS('window.open')
external JSAny? _windowOpen(JSString url, JSString target);

/// 另開網頁或撥電話（iPhone 主畫面 App 會開在 Safari 視窗裡，關掉就回到 App）
void openExternal(String url) {
  _windowOpen(url.toJS, (url.startsWith('tel:') ? '_self' : '_blank').toJS);
}

@JS('window.location.assign')
external void _assign(JSString url);

/// 同一個分頁轉去別的網址（連結 Google／Dropbox 的同意畫面，同意完會轉回 App）
void goTo(String url) => _assign(url.toJS);
