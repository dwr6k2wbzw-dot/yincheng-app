// 頁首標題（第四批驗收 2026-12-03）：公版只寫頁名；隱城／小城外這一份照舊帶店名
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/widgets/format.dart';

void main() {
  test('隱城／小城外這一份照舊帶店名（公版只寫頁名）', () {
    if (AppConfig.selfSignup) {
      expect(pageTitle('訂位', '甲店'), '訂位');
      expect(pageTitle('交接・提醒', '甲店', storeFirst: true), '交接・提醒');
    } else {
      expect(pageTitle('訂位', '甲店'), '訂位・甲店');
      expect(pageTitle('交接・提醒', '甲店', storeFirst: true), '甲店・交接・提醒');
    }
  });
}
