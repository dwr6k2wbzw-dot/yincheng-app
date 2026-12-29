import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'browser_online.dart';

/// 有畫面停在「連不上」的時候，隔幾秒問一次網路通了沒，通了才叫那幾個畫面重讀：
/// 直接重讀的話，還沒有網路時畫面會一直轉圈又跳回來。
class NetBack with WidgetsBindingObserver {
  NetBack._() {
    WidgetsBinding.instance.addObserver(this);
    onBrowserOnline(now);
  }

  static NetBack? _one;
  static NetBack get one => _one ??= NetBack._();

  /// 測試用：換掉「網路通了沒」和時鐘（test/flutter_test_config.dart 預設不通，別的測試才不會自己重讀）
  @visibleForTesting
  static void reset({Future<bool> Function()? probe, DateTime Function() clock = DateTime.now}) {
    _probe = probe ?? () async => false;
    _clock = clock;
    _one = null;
  }

  static Future<bool> Function() _probe = _site;
  static DateTime Function() _clock = DateTime.now;

  /// 跟 App 自己的網站要一個十幾個字的檔案，有回應就是通了
  static Future<bool> _site() async {
    try {
      await http.get(Uri.base.resolve('version.txt?t=${DateTime.now().millisecondsSinceEpoch}')).timeout(const Duration(seconds: 8));
      return true;
    } catch (_) {
      return false;
    }
  }

  final _waiting = <VoidCallback>{};
  Timer? _timer;
  int _asked = 0; // 連續幾次問了還是不通
  int _reread = 0; // 連續幾次通了、重讀卻又失敗（資料庫在忙、訊號很差）
  DateTime? _rereadAt;
  int _round = 0;

  void add(VoidCallback retry) {
    // 上次重讀是很久以前的事：這次是新的斷線，從頭算起
    if (_waiting.isEmpty && (_rereadAt == null || _clock().difference(_rereadAt!) > const Duration(minutes: 1))) {
      _asked = _reread = 0;
    }
    _waiting.add(retry);
    _plan();
  }

  void remove(VoidCallback retry) {
    _waiting.remove(retry);
    if (_waiting.isEmpty) _stop();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _round++;
  }

  /// 不通：3、6、9…最久 15 秒問一次。通了卻又失敗：越隔越久，最久一分鐘重讀一次
  void _plan() {
    if (_waiting.isEmpty || _timer != null) return;
    // 先擋住次數再算：瀏覽器的位移超過 31 位會變成 0，壞久了反而一直重讀
    _timer = Timer(Duration(seconds: _reread > 0 ? min(60, 5 << min(_reread, 4)) : min(15, 3 + 3 * _asked)), _ask);
  }

  Future<void> _ask() async {
    _stop();
    if (_away(WidgetsBinding.instance.lifecycleState)) return; // 切回來會再問
    final round = _round;
    final ok = await _probe();
    if (round != _round) return; // 等的時候畫面關掉了，或已經重新問
    if (ok) {
      _asked = 0;
      _reread++;
      _rereadAt = _clock();
      for (final retry in [..._waiting]) {
        retry();
      }
    } else {
      _asked++;
      _reread = 0;
    }
    _plan();
  }

  /// 馬上問：瀏覽器說網路回來了、切回 App
  void now() {
    if (_waiting.isEmpty) return;
    _asked = _reread = 0;
    unawaited(_ask());
  }

  static bool _away(AppLifecycleState? s) =>
      s == AppLifecycleState.hidden || s == AppLifecycleState.paused || s == AppLifecycleState.detached;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_away(state)) now();
  }
}
