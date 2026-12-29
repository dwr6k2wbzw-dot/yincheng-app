import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// 手機、電腦說網路回來了（從沒有網路變成有）就叫 [f]
void onBrowserOnline(void Function() f) => web.window.addEventListener('online', ((web.Event _) => f()).toJS);
