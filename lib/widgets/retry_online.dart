import 'package:flutter/widgets.dart';

import '../data/repository.dart' show expiredLoginText, noNetworkText;
import '../services/net_back.dart';

/// 停在「連不上」的地方包一層：網路回來自己重讀，不用再按重試
/// （斷網超過半分鐘，網路回來營收、班表還停在「連不上」；GPT 驗收 SP29，2026-12-29）。
/// 共用的錯誤畫面 ErrorView 已經包好；自己寫錯誤字的地方用 [RetryOnline.on]。
/// 包在整頁外面，不要包長清單裡的一行：捲走會被收掉，就不會重讀了。
class RetryOnline extends StatefulWidget {
  const RetryOnline({super.key, required this.onRetry, required this.child});

  /// [error]＝畫面上寫的那句（沒有錯誤給 null）。連不上、換不到新的登入憑證才重讀；沒有權限、資料庫擋下來的重讀也沒用
  const RetryOnline.on(String? error, {super.key, required VoidCallback? retry, required this.child})
      : onRetry = error == noNetworkText || error == expiredLoginText ? retry : null;

  /// 重新讀取（不能是存檔、送出）；null＝現在沒有停在「連不上」
  final VoidCallback? onRetry;
  final Widget child;

  @override
  State<RetryOnline> createState() => _RetryOnlineState();
}

class _RetryOnlineState extends State<RetryOnline> {
  bool _on = false;
  void _retry() => widget.onRetry?.call();

  void _watch(bool on) {
    if (on == _on) return;
    _on = on;
    on ? NetBack.one.add(_retry) : NetBack.one.remove(_retry);
  }

  @override
  void initState() {
    super.initState();
    _watch(widget.onRetry != null);
  }

  @override
  void didUpdateWidget(RetryOnline old) {
    super.didUpdateWidget(old);
    _watch(widget.onRetry != null);
  }

  @override
  void dispose() {
    _watch(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
