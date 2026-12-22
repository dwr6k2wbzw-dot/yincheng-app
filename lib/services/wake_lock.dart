import 'dart:js_interop';

/// 螢幕不要自己關（全螢幕的點單：平板放在店裡當出單機，老闆 2026-12-22）。JS 在 tool/patch_index.py。
@JS('ycWakeLock')
external void _wakeLock(JSBoolean on);

/// 瀏覽器不支援（或測試環境沒有那段 JS）就照舊，不出錯
void setWakeLock(bool on) {
  try {
    _wakeLock(on.toJS);
  } catch (_) {}
}
