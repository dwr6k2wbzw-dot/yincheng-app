// 月結廠商要算哪一家（老闆 2026-12-09：帳務的月結廠商跟進貨頁同一套；待匯款照 ops 0229 同樣的規則）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/vendor_rules.dart';

void main() {
  Purchase p({String? supplier, String? memo}) => Purchase(
      id: 'x', purchaseDate: DateTime(2026, 11, 3), categoryCode: 'fruit', supplierName: supplier, memo: memo,
      amount: 100, paidBy: 'vendor', reconciled: false, source: 'import');
  final rules = VendorRules(const [
    VendorRule(kind: 'alias', name: '德哥', target: '阿德'),
    VendorRule(kind: 'alias', name: '阿德', target: '阿德水果'),
    VendorRule(kind: 'alias', name: '小郭佣金', target: '小郭'),
  ]);

  test('有寫廠商：用廠商欄，去掉最後的括號', () {
    expect(vendorGroupName(p(supplier: '有戲創藝(拉麵)', memo: '別的'), rules), '有戲創藝');
    expect(vendorGroupName(p(supplier: '大倉捷（退酒）'), rules), '大倉捷');
  });

  test('廠商欄空白：看備註（日報表匯進來的）', () {
    expect(vendorGroupName(p(supplier: ' ', memo: '阿德水果'), rules), '阿德水果');
    expect(vendorGroupName(p(memo: '擘進(薯條)'), rules), '擘進');
  });

  test('照合併規則：一路照到底', () {
    expect(vendorGroupName(p(memo: '德哥'), rules), '阿德水果');
    expect(vendorGroupName(p(memo: '小郭佣金'), rules), '小郭');
  });

  test('都沒寫：未填廠商（不再叫「沒寫廠商」）', () {
    expect(vendorGroupName(p(), rules), '未填廠商');
    expect(vendorGroupName(p(supplier: '', memo: '  '), rules), '未填廠商');
  });

  test('只有括號：留原樣', () {
    expect(vendorGroupName(p(memo: '(現金)'), rules), '(現金)');
  });
}
