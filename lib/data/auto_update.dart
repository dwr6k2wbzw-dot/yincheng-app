// 自動更新（老闆 2026-12-08「客戶端有辦法做到自動更新嗎？不要手動按更新」）：
// 找到新版之後，等不會打斷人的時候自己重新載入（畫面在 lib/widgets/auto_updater.dart，網頁那一段在 tool/patch_index.py）。
// 純函式，方便測試（不依賴網頁）。

import 'dart:convert';

/// 多久沒碰才自動換（從背景切回來也算：在背景的時間一起算）
const autoUpdateIdle = Duration(minutes: 2);

/// 多久問一次有沒有新版
const autoUpdateCheckEvery = Duration(minutes: 2);

/// 畫面上填到一半、又不在另外開的頁面裡的東西（登入、建店、強制改密碼）：登記一個「有沒有填東西」，有就不自動換。
/// 另外開的頁面、對話框不用登記（有開著就不換）。
final autoUpdateBlockers = <bool Function()>{};

bool autoUpdateBlocked() => autoUpdateBlockers.any((f) {
      try {
        return f();
      } catch (_) {
        return true;
      }
    });

/// 現在換會不會打斷人：只有主畫面（沒有另外開的頁面、對話框、選單）、沒有在打字、沒有填到一半、夠久沒碰
bool autoUpdateSafe({
  required bool atRoot,
  required bool typing,
  required bool blocked,
  required Duration idle,
}) =>
    atRoot && !typing && !blocked && idle >= autoUpdateIdle;

/// 這次打開是不是剛更新完：重新載入前在哪一頁、有沒有真的換到新版
class UpdatedOnLoad {
  const UpdatedOnLoad({required this.tab, required this.ok});

  /// 重新載入前的分頁名稱；空字串＝不知道（照預設的第一頁）
  final String tab;

  /// 真的換到新版了（說「已更新到最新版」）；false＝載回來還是舊的（不說）
  final bool ok;
}

/// 網頁回的 {"tab": "...", "ok": true}；沒有或讀不懂回 null
UpdatedOnLoad? parseUpdated(String? s) {
  if (s == null || s.isEmpty) return null;
  try {
    final j = jsonDecode(s);
    if (j is! Map) return null;
    final tab = j['tab'];
    return UpdatedOnLoad(tab: tab is String ? tab : '', ok: j['ok'] == true);
  } catch (_) {
    return null;
  }
}
