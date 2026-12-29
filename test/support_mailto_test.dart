// 許願單拿掉之後（老闆 2026-12-15）：「聯絡開通」、說明頁改成寫信到客服信箱，主旨帶店名
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/subscription.dart';

void main() {
  test('寄到客服信箱、主旨寫店名', () {
    final u = Uri.parse(supportMailto('布布拉麵'));
    expect(u.scheme, 'mailto');
    expect(u.path, 'yincheng2020@gmail.com');
    expect(u.queryParameters['subject'], '掌燈 聯絡開通：布布拉麵');
  });
  test('「聯絡開通」的信先寫好三種付法、這個帳號要付多少（老闆 2026-12-28）', () {
    String body(int stores) =>
        Uri.parse(supportMailto('布布拉麵', body: planMailBody(SubscriptionStatus(managed: true, storeCount: stores)))).queryParameters['body']!;
    expect(
        body(1),
        '我要付（留下要的那一種，其他刪掉）：\r\n一個月 \$990\r\n三個月 \$2,640\r\n一年 \$9,900\r\n\r\n'
        '我看過 $legalVersion 版的服務條款：自己提前不用，已付的費用不退（例外寫在第 6 條）；三個月、一年是預付的優惠價。');
    expect(body(3), allOf(contains(r'一個月 $2,370'), contains(r'三個月 $6,780'), contains(r'一年 $26,460'), contains('（3 家店一起）')));
  });
  test('說明頁的主旨', () {
    expect(Uri.parse(supportMailto('A', topic: '問題、想要的功能')).queryParameters['subject'], '掌燈 問題、想要的功能：A');
  });
}
