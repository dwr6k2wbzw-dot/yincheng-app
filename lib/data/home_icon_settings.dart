import 'dart:convert';
import 'dart:typed_data';

import 'booking_profile.dart';
import 'models.dart';

/// 未另選圖時沿用訂位頁 Logo。桌面用的底色不會改到客人看的圖片。
class HomeIconSettings {
  const HomeIconSettings(
      {this.logoUrl, this.background, this.version, this.available = true});

  final String? logoUrl;
  final String? background;
  final String? version;
  final bool available;

  factory HomeIconSettings.fromRow(Map<String, dynamic> row) =>
      HomeIconSettings(
        logoUrl: row['logo_url'] as String?,
        background: row['background'] as String?,
        version: row['updated_at'] as String,
      );

  String? source(BookingProfile? booking) {
    final path = logoUrl ?? booking?.logoUrl;
    return isUploadedBookingAsset(path) &&
            path!.split('/').last.startsWith('logo-')
        ? path
        : null;
  }
}

bool mayEditHomeIcon(Membership member) =>
    member.isManager && member.sees('reservations');

String imageDataUrl(Uint8List bytes, String type) =>
    'data:$type;base64,${base64Encode(bytes)}';

/// 訂位頁與桌面圖示共用。示範版的圖片只在這一輪操作中存在，不要到正式檔案區找。
String? iconSourceUrl(String? path, Uint8List? memory,
    {required String supabaseUrl}) {
  if (!isUploadedBookingAsset(path)) return null;
  if (memory != null) {
    final type = switch (path!.split('.').last) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      _ => 'image/jpeg',
    };
    return imageDataUrl(memory, type);
  }
  return bookingAssetUrl(path, supabaseUrl: supabaseUrl, bookBase: '');
}

/// 只從已登入者的店家清單選店，網址不代表有權限。
Membership? initialMembership(List<Membership> stores,
        {String? shortcut, String? last}) =>
    stores.where((m) => m.storeId == shortcut).firstOrNull ??
    stores.where((m) => m.storeId == last).firstOrNull ??
    stores.firstOrNull;
