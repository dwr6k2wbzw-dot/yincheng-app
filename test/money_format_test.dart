import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/store_docs.dart';
import 'package:yincheng_ops/widgets/format.dart';

/// 公版試用報告 2026-12-02：金額、日期、人數的寫法統一
void main() {
  group('金額', () {
    test('負號放在錢字號前面，跟明細列同一種寫法', () {
      expect(ntd(-174200), '−\$174,200');
      expect(ntd(174200), '\$174,200');
      expect(ntd(0), '\$0');
    });

    test('四捨五入後是 0 就不帶負號（不會出現 −\$0）', () {
      expect(ntd(-0.4), '\$0');
      expect(ntd(-0.0), '\$0');
      expect(ntdExact(-0.001), '\$0');
    });

    test('要扣掉的金額：前面一個負號；0 元不帶；本身是負的就寫正的', () {
      expect(ntdLess(1200), '−\$1,200');
      expect(ntdLess(0), '\$0');
      expect(ntdLess(-50), '\$50');
    });

    test('有角分的金額負號也放前面', () {
      expect(ntdExact(-12.5), '−\$12.50');
      expect(ntdExact(1438), ntd(1438));
    });

    test('百分比：負的用「−」，四捨五入後是 0 不帶負號', () {
      expect(pct(-0.241), '−24.1%');
      expect(pct(-0.0001), '0.0%');
      expect(pct(0.173), '17.3%');
      expect(pct(null), '—');
    });
  });

  group('日期、人數', () {
    test('單獨出現的日期寫「1 月 2 日」，不是今年的加年份', () {
      final now = DateTime(2026, 12, 3);
      expect(dateText(DateTime(2026, 1, 2), now: now), '1 月 2 日');
      expect(dateText(DateTime(2027, 1, 2), now: now), '2027 年 1 月 2 日');
    });

    test('來客數不帶小數', () {
      expect(countText(125.0), '125');
      expect(countText(12.4), '12');
      expect(countText(1250), '1,250');
    });
  });

  group('比價', () {
    QuoteOffer offer(String vendor, double price,
            {bool purchase = false, String? unit}) =>
        QuoteOffer(
          vendor: vendor,
          price: price,
          unit: unit,
          fromPurchase: purchase,
          date: purchase ? DateTime(2026, 11, 20) : null,
        );

    test('寫清楚跟誰比、貴多少、每什麼單位（原本只寫「進貨貴 90」）', () {
      final c = QuoteCompare('Hendrick\'s Gin', [
        offer('示範酒商A', 990, unit: '瓶'),
        offer('最近進貨', 1080, purchase: true, unit: '瓶'),
      ]);
      expect(c.overpay, 90);
      expect(c.overpayText(ntd), '最近一次進貨比最便宜的報價貴 \$90／瓶');
    });

    test('都沒寫單位就不加', () {
      final c = QuoteCompare(
          '檸檬', [offer('果菜行', 30), offer('最近進貨', 35, purchase: true)]);
      expect(c.overpayText(ntd), '最近一次進貨比最便宜的報價貴 \$5');
    });
  });
}
