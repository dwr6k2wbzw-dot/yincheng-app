import 'package:yincheng_ops/zg_now.dart';
import 'dart:js_interop';

import '../data/auto_update.dart';
import '../data/data_changes.dart';

/// App 新版本檢查：比對網頁內的版本號與伺服器上的 version.txt（JS 在 tool/patch_index.py）。
/// 自動更新（lib/widgets/auto_updater.dart）會問，一分鐘內問過就用上次的答案，不重複下載。
@JS('ycCheckUpdate')
external JSPromise<JSBoolean> _ycCheckUpdate();
@JS('ycReload')
external void _ycReload();
@JS('ycMarkUpdated')
external void _ycMarkUpdated(String tab);
@JS('ycTakeUpdated')
external String? _ycTakeUpdated();
@JS('ycAutoReload')
external bool _ycAutoReload(String tab);
@JS('ycPrepareUpdate')
external JSPromise<JSBoolean> _ycPrepareUpdate();
@JS('ycBuild')
external String? get _ycBuild;

/// 現在開著、正在跑的這一版（deploy.yml 寫進網頁的 window.ycBuild）。
/// version.txt 只代表伺服器上最新的一版，手機先用暫存的上一版打開時兩個會不一樣（驗收報告 GPT63C 04）。
/// 'stale'＝先用上一版打開、新版已經在背景存好；本機開發、測試沒有＝null
String? runningBuild() {
  try {
    final v = _ycBuild;
    return v == null || v.isEmpty ? null : v;
  } catch (_) {
    return null;
  }
}

DateTime? _checkedAt;
bool _hasUpdate = false;

Future<bool> checkAppUpdate({bool fresh = false}) async {
  final now = zgNow();
  if (_hasUpdate) return true; // 已經知道有新版：不用再問
  final recent = _checkedAt != null &&
      now.difference(_checkedAt!) < const Duration(minutes: 1);
  if (!fresh && recent) return false;
  _checkedAt = now;
  try {
    return _hasUpdate = (await _ycCheckUpdate().toDart).toDart;
  } catch (_) {
    return false; // 本機開發或網路不通：當作沒有新版
  }
}

/// 重新載入成最新版（網址加時間參數，避開手機暫存的舊網頁）；載入後回到現在這一頁
void reloadApp() {
  try {
    _ycMarkUpdated(shownTab.value ?? '');
    _ycReload();
  } catch (_) {}
}

/// 自動更新：重新載入前先請 service worker 把新版的啟動檔、主程式下載存好（載回來就是新版，只換一次；老闆 2026-12-16）。
/// 沒有 service worker、舊的 service worker 不認得這個要求：馬上回（照舊重新載入）
Future<bool> prepareAppUpdate() async {
  try {
    return (await _ycPrepareUpdate().toDart).toDart;
  } catch (_) {
    return false;
  }
}

/// 自動更新：重新載入成最新版；這個新版剛自動換過（載回來還是舊的）就不換，回 false
bool autoReloadApp(String? tab) {
  try {
    return _ycAutoReload(tab ?? '');
  } catch (_) {
    return false;
  }
}

/// 這次打開是不是剛更新完（重新載入前記下的分頁、有沒有真的換到新版）；不是回 null
UpdatedOnLoad? takeUpdated() {
  try {
    return parseUpdated(_ycTakeUpdated());
  } catch (_) {
    return null;
  }
}
