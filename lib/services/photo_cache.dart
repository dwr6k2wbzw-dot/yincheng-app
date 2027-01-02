import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// 看過的進貨、交接、班表照片存在手機裡（tool/sw.js 的 PHOTOS）：沒有人登入的時候，一張都不留
void clearPhotoCache() {
  try {
    web.window.caches.delete('yc-photos').toDart.ignore();
  } catch (_) {} // 瀏覽器不給用暫存區的：本來就沒有存
}
