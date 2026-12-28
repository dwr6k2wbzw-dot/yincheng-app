import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import '../config.dart';
import '../data/home_icon_settings.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'brand_image.dart';
import 'package:yincheng_ops/zg_now.dart';

@JS('ycSetHomeIcon')
external JSPromise<JSBoolean> _set(
    JSString name, JSString logo, JSString background, JSString storeId);

@JS('ycPreviewHomeIcon')
external JSPromise<JSString> _preview(JSString logo, JSString background);

@JS('ycHomeIconData')
external JSString _rendered();

Future<Uint8List> previewHomeIcon(String url, String? background) async {
  final data = await _preview(url.toJS, (background ?? '').toJS).toDart;
  return decodeDataUrl(data.toDart).bytes;
}

String? homeIconUrl(Repository repo, String? path) =>
    iconSourceUrl(path, repo.localBookingAsset(path),
        supabaseUrl: AppConfig.supabaseUrl);

/// 只有安裝清單、Apple 圖示都更新完才顯示安裝步驟。
typedef IconResult = ({Uint8List? image, bool failed});
const _default = (image: null, failed: false);
const _failed = (image: null, failed: true);

int _generation = 0;
(Repository, String, String)? _current;
Future<IconResult>? _active;
DateTime? _requested;
(String?, String?)? _applied;
IconResult? _lastResult;

/// 同店短時間內的畫面重建共用一次查詢，換店、登出則立即清掉前一家店的圖。
Future<IconResult> syncHomeIcon(Repository repo, Membership? m,
    {bool force = false}) {
  if (!AppConfig.selfSignup) return Future.value(_default);
  final key = m == null ? null : (repo, m.storeId, m.storeName);
  final same = _current == key;
  if (same &&
      !force &&
      _active != null &&
      _requested != null &&
      zgNow().difference(_requested!) < const Duration(minutes: 2)) {
    return _active!;
  }
  _current = key;
  _requested = zgNow();
  final generation = ++_generation;
  if (!same || m == null) {
    _applied = null;
    _lastResult = null;
    _apply(m, null, null).ignore();
  }
  if (m == null) {
    _active = null;
    return Future.value(_default);
  }
  return _active = _load(repo, m, generation);
}

Future<IconResult> _load(Repository repo, Membership m, int generation) async {
  try {
    final settings = await repo
        .homeIconSettings(m.storeId)
        .timeout(const Duration(seconds: 10));
    final profile = settings.logoUrl == null
        ? await repo
            .bookingProfile(m.storeId)
            .timeout(const Duration(seconds: 10))
        : null;
    if (generation != _generation) return _failed;
    final path = settings.source(profile);
    final fingerprint = (path, settings.background);
    // 讀取安裝說明時會重新確認雲端設定。相同的清單不用重建，保留瀏覽器提供的安裝提示。
    if (_applied == fingerprint && _lastResult != null) return _lastResult!;
    _applied = null;
    _lastResult = null;
    final url = homeIconUrl(repo, path);
    final applied = await _apply(m, url, settings.background);
    if (generation != _generation) return _failed;
    if (applied && url == null) {
      _applied = fingerprint;
      return _lastResult = _default;
    }
    if (applied) {
      final data = _rendered().toDart;
      if (data.startsWith('data:image/png')) {
        _applied = fingerprint;
        return _lastResult = (image: decodeDataUrl(data).bytes, failed: false);
      }
    }
  } catch (_) {
    if (generation == _generation) {
      _applied = null;
      _lastResult = null;
      await _apply(m, null, null);
    }
  }
  if (generation == _generation) _requested = null;
  return _failed;
}

Future<bool> _apply(Membership? m, String? logo, String? background) async {
  try {
    final ok = await _set((m?.storeName ?? '').toJS, (logo ?? '').toJS,
            (background ?? '').toJS, (m?.storeId ?? '').toJS)
        .toDart;
    return ok.toDart;
  } catch (_) {
    return false; // 本機測試、非公版頁面沒有此函式
  }
}
