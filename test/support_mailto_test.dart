// 許願單拿掉之後（老闆 2026-12-15）：「聯絡開通」、說明頁改成寫信到客服信箱，主旨帶店名
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/subscription.dart';

void main() {
  test('寄到客服信箱、主旨寫店名', () {
    final u = Uri.parse(supportMailto('布布拉麵'));
    expect(u.scheme, 'mailto');
    expect(u.path, 'yincheng2020@gmail.com');
    expect(u.queryParameters['subject'], '掌櫃 聯絡開通：布布拉麵');
  });
  test('說明頁的主旨', () {
    expect(Uri.parse(supportMailto('A', topic: '問題、想要的功能')).queryParameters['subject'], '掌櫃 問題、想要的功能：A');
  });
}
