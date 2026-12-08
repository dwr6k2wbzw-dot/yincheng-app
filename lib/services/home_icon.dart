import 'dart:js_interop';

import '../config.dart';
import '../data/booking_profile.dart';
import '../data/models.dart';
import '../data/repository.dart';

// 公版：加到手機桌面用店家自己的名字和 logo（老闆 2026-12-08）。JS 在 tool/saas_boot.py 的 ycSetHomeIcon
@JS('ycSetHomeIcon')
external void _set(JSString name, JSString logoUrl);

/// 桌面圖示用的 logo：只用店家在「訂位頁的樣子」自己上傳的（內建的圖是獨立建置那兩份的，不拿來用）；沒有＝null
String? homeIconLogoUrl(BookingProfile? p, {String supabaseUrl = AppConfig.supabaseUrl}) {
  final path = p?.logoUrl;
  if (!isUploadedBookingAsset(path)) return null;
  return bookingAssetUrl(path, supabaseUrl: supabaseUrl, bookBase: '');
}

String? _last; // 上一次設的（店的 id｜店名｜logo），一樣就不重設

/// 換成這家店的名字和 logo；[m] 是 null（登出、還沒有店）＝回到掌櫃。只在公版
Future<void> syncHomeIcon(Repository repo, Membership? m, {bool force = false}) async {
  if (!AppConfig.selfSignup) return;
  if (m == null) {
    _last = null;
    _call('', '');
    return;
  }
  String? logo;
  try {
    logo = homeIconLogoUrl(await repo.bookingProfile(m.storeId));
  } catch (_) {} // 讀不到就只換名字
  final key = '${m.storeId}|${m.storeName}|$logo';
  if (!force && key == _last) return;
  _last = key;
  _call(m.storeName, logo ?? '');
}

void _call(String name, String logo) {
  try {
    _set(name.toJS, logo.toJS);
  } catch (_) {} // 本機測試、不是公版的頁面：沒有這個函式
}
