import 'dart:async';

import 'package:yincheng_ops/services/net_back.dart';

import 'support/later_none.dart' if (dart.library.js_interop) 'package:yincheng_ops/later.dart';

/// 每支測試開始前，先把晚一點才載入的畫面（lib/later.dart）都載入好：測試裡的畫面就馬上出來，不會先轉圈。
/// 只有瀏覽器測試（--platform chrome）有那些畫面；一般的單元測試不能載入網頁專用的程式，什麼都不做
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await loadAll();
  NetBack.reset(); // 停在「連不上」的畫面不要自己重讀（test/retry_online_test.dart 自己打開）
  await testMain();
}
