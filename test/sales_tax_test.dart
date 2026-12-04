// 營業稅預估（ops 0195，三份報告 #86）：數字都是測試用的
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/sales_tax.dart';

void main() {
  test('一般營業人：含稅 105,000 拆出 5,000', () {
    expect(SalesTaxMode.general.taxIn(105000), 5000);
    expect(SalesTaxMode.general.netOf(105000), 100000);
    expect(SalesTaxMode.general.title, '一般營業人 5%');
  });
  test('小規模：含稅 101,000 拆出 1,000；四捨五入到元', () {
    expect(SalesTaxMode.small.taxIn(101000), 1000);
    expect(SalesTaxMode.small.taxIn(1234), 12); // 1234 − 1221.78 ＝ 12.22 → 12
  });
  test('免稅、沒有營收：0', () {
    expect(SalesTaxMode.exempt.taxIn(50000), 0);
    expect(SalesTaxMode.exempt.title, '免稅');
    expect(SalesTaxMode.general.taxIn(0), 0);
    expect(SalesTaxMode.general.taxIn(-100), 0);
  });
  test('資料庫的值對回來；不認得回 null', () {
    expect(SalesTaxMode.of('small'), SalesTaxMode.small);
    expect(SalesTaxMode.of(null), isNull);
    expect(SalesTaxMode.of('ten'), isNull);
  });
}
