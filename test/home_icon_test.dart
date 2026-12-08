import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/booking_profile.dart';
import 'package:yincheng_ops/data/install_hint.dart';
import 'package:yincheng_ops/services/home_icon.dart';

// 公版：加到手機桌面用店家自己的名字和 logo（老闆 2026-12-08）
void main() {
  const sb = 'https://abc.supabase.co';
  const id = '0f8fad5b-d9cb-469f-a165-70867728950e';

  test('只用店家自己上傳的 logo', () {
    expect(homeIconLogoUrl(const BookingProfile(logoUrl: '$id/logo-k3x9ab12.png'), supabaseUrl: sb),
        '$sb/storage/v1/object/public/booking-assets/$id/logo-k3x9ab12.png');
  });

  test('內建的圖、沒上傳、格式不對：不用（桌面圖示回到預設）', () {
    expect(homeIconLogoUrl(const BookingProfile(logoUrl: 'logo-demo.png'), supabaseUrl: sb), isNull);
    expect(homeIconLogoUrl(const BookingProfile(), supabaseUrl: sb), isNull);
    expect(homeIconLogoUrl(null, supabaseUrl: sb), isNull);
    expect(homeIconLogoUrl(const BookingProfile(logoUrl: '../x/logo-aaaaaa.png'), supabaseUrl: sb), isNull);
  });

  test('加到桌面的說明：公版寫店名；兩家店、還沒有店不寫', () {
    expect(homeIconNote('阿明咖啡', saas: true), contains('「阿明咖啡」'));
    expect(homeIconNote('阿明咖啡', saas: true), contains('刪掉重新加一次'));
    expect(homeIconNote('阿明咖啡', saas: false), isNull);
    expect(homeIconNote('  ', saas: true), isNull);
    expect(homeIconNote(null, saas: true), isNull);
  });
}
