import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/rent_base.dart';

void main() {
  final rate = (0.05, DateTime(2026, 11));
  group('租金基底照酒吧營收自動算（ops 0173）', () {
    test('起算月（11 月）：酒吧營收 × 5%，四捨五入到元（.5 進位）', () {
      expect(rentBaseOf(rate: rate, month: DateTime(2026, 11), barRevenue: 600010, manual: 12345), 30001);
    });
    test('起算月以後也自動，手填的不用', () {
      expect(rentBaseOf(rate: rate, month: DateTime(2027, 1), barRevenue: 500000, manual: 1), 25000);
    });
    test('起算月以前照手填', () {
      expect(rentBaseOf(rate: rate, month: DateTime(2026, 10), barRevenue: 500000, manual: 12345), 12345);
      expect(rentBaseIsAuto(rate, DateTime(2026, 10)), isFalse);
    });
    test('月份帶日期也照月份比', () {
      expect(rentBaseIsAuto(rate, DateTime(2026, 11, 30)), isTrue);
      expect(rentBaseIsAuto(rate, DateTime(2026, 10, 31)), isFalse);
    });
    test('沒設比例（隱城）照手填，沒填就是空白', () {
      expect(rentBaseOf(rate: null, month: DateTime(2026, 11), barRevenue: 800000, manual: 50000), 50000);
      expect(rentBaseOf(rate: null, month: DateTime(2026, 11), barRevenue: 800000, manual: null), isNull);
    });
    test('營收 0 時自動算是 0（不是空白）', () {
      expect(rentBaseOf(rate: rate, month: DateTime(2026, 12), barRevenue: 0, manual: null), 0);
    });
  });
}
