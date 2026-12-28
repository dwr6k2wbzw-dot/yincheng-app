import 'dart:async';

import 'support/later_none.dart' if (dart.library.js_interop) 'package:yincheng_ops/later.dart';

/// 每支測試開始前，先把晚一點才載入的畫面（lib/later.dart）都載入好：測試裡的畫面就馬上出來，不會先轉圈。
/// 只有瀏覽器測試（--platform chrome）有那些畫面；一般的單元測試不能載入網頁專用的程式，什麼都不做
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await loadAll();
  await testMain();
}
