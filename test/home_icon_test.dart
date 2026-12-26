import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/home_icon_settings.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/booking_profile.dart';
import 'package:yincheng_ops/data/install_hint.dart';

// 公版：加到手機桌面用店家自己的名字和 logo（老闆 2026-12-08）
void main() {
  const sb = 'https://abc.supabase.co';
  const id = '0f8fad5b-d9cb-469f-a165-70867728950e';

  test('只用店家自己上傳的 logo', () {
    expect(
        homeIconLogoUrl(const BookingProfile(logoUrl: '$id/logo-k3x9ab12.png'),
            supabaseUrl: sb),
        '$sb/storage/v1/object/public/booking-assets/$id/logo-k3x9ab12.png');
  });

  test('內建的圖、沒上傳、格式不對：不用（桌面圖示回到預設）', () {
    expect(
        homeIconLogoUrl(const BookingProfile(logoUrl: 'logo-demo.png'),
            supabaseUrl: sb),
        isNull);
    expect(homeIconLogoUrl(const BookingProfile(), supabaseUrl: sb), isNull);
    expect(homeIconLogoUrl(null, supabaseUrl: sb), isNull);
    expect(
        homeIconLogoUrl(const BookingProfile(logoUrl: '../x/logo-aaaaaa.png'),
            supabaseUrl: sb),
        isNull);
  });

  test('加到桌面的說明：公版寫店名；兩家店、還沒有店不寫', () {
    expect(homeIconNote('阿明咖啡', saas: true), contains('「阿明咖啡」'));
    expect(homeIconNote('阿明咖啡', saas: true), contains('刪掉重新加一次'));
    expect(homeIconNote('阿明咖啡', saas: false), isNull);
    expect(homeIconNote('  ', saas: true), isNull);
    expect(homeIconNote(null, saas: true), isNull);
  });

  test('沒設定、無法讀取與使用自家圖示的安裝說明會分開顯示', () {
    expect(homeIconNote('測試店', saas: true), contains('掌燈圖示'));
    expect(homeIconNote('測試店', saas: true, failed: true), contains('讀取失敗'));
    expect(
        homeIconNote('測試店', saas: true, hasLogo: true), contains('使用店家 Logo'));
  });

  test('桌面圖優先，不改訂位頁，沒有專用圖時沿用訂位頁上傳的 Logo', () {
    const path = '$id/logo-123456.png';
    const custom = '$id/logo-987654.webp';
    const profile = BookingProfile(logoUrl: path);
    const settings = HomeIconSettings(logoUrl: custom);
    expect(settings.source(profile), custom);
    expect(settings.source(null), custom);
    expect(const HomeIconSettings().source(profile), path);
    expect(const HomeIconSettings(available: false).source(profile), path);
    expect(const HomeIconSettings().source(null), isNull);
    expect(const HomeIconSettings(logoUrl: '$id/hero-123456.png').source(null),
        isNull);
    expect(
        iconSourceUrl(custom, Uint8List.fromList([1, 2, 3]), supabaseUrl: sb),
        'data:image/webp;base64,AQID');
    expect(iconSourceUrl(path, null, supabaseUrl: sb),
        '$sb/storage/v1/object/public/booking-assets/$path');
    expect(profile.logoUrl, path);
  });

  test('同名店從桌面開啟以店家 ID 選店，無權限的店才退回上次的店', () {
    Membership member(String id, Role role,
            {Map<String, bool> perms = const {}}) =>
        Membership(
            storeId: id,
            storeName: '測試店',
            role: role,
            displayName: '測試',
            perms: perms);
    final stores = [member('a', Role.owner), member('b', Role.manager)];
    expect(initialMembership(stores, shortcut: 'a', last: 'b'), stores.first);
    expect(initialMembership(stores, shortcut: 'c', last: 'b'), stores.last);
    expect(initialMembership(stores, last: 'c'), stores.first);
    expect(initialMembership([], shortcut: 'a'), isNull);
    expect(stores.every(mayEditHomeIcon), isTrue);
    expect(
        mayEditHomeIcon(
            member('c', Role.manager, perms: {'reservations': false})),
        isFalse);
    expect(mayEditHomeIcon(member('c', Role.staff)), isFalse);
  });
}
