// 廠商的「結帳日」「幾號付款」（第 5 批 C-05）。資料庫只有一格文字，讀的規則要跟 app.payable_billing_day 一樣
// （ops tests/364_easier.sql 用同一批句子）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/billing_day.dart';

void main() {
  const cases = <String, int?>{
    '每月25日結帳，次月10日付款': 10, '每月 25 號結帳，下個月 10 號付款': 10, '每月25日': 25, '10': 10, '15號': 15, '隔月15號': 15, '次月5日': 5,
    '月底付款': 31, '月底前匯款': 31, '付款日 10 號': 10, '匯款：５': 5, '２５日結帳、隔月１０日前付款': 10, '5號轉帳': 5,
    '25日結帳': null, '月底': null, '貨到匯款': null, '45日付款': null, '': null,
  };

  test('看得懂哪個是付款日（跟資料庫同一批句子）', () {
    cases.forEach((s, d) => expect(billingPayDay(s), d, reason: s));
  });

  test('拆成兩格', () {
    expect(splitBillingDay('每月25日結帳，次月10日付款'), (closing: '每月25日結帳', payDay: 10));
    expect(splitBillingDay('隔月15號'), (closing: '', payDay: 15));
    expect(splitBillingDay('10'), (closing: '', payDay: 10), reason: '只寫一個數字：原本就當成付款日');
    expect(splitBillingDay('月底'), (closing: '月底', payDay: null));
    expect(splitBillingDay('貨到匯款'), (closing: '貨到匯款', payDay: null));
    expect(splitBillingDay(''), (closing: '', payDay: null));
  });

  test('存回同一句：資料庫讀得出同一個付款日，結帳日不會被當成付款日', () {
    expect(joinBillingDay('每月 25 號', 10), '每月 25 號結帳，下個月 10 號付款');
    expect(joinBillingDay('', 5), '下個月 5 號付款');
    expect(joinBillingDay('月底', 31), '月底，月底付款');
    expect(joinBillingDay('', null), '');
    for (final (closing, day) in [('每月25日', 10), ('25', 31), ('', 1), ('月底', 15), ('每週一', 20), ('２５號', null)]) {
      final s = joinBillingDay(closing, day);
      expect(billingPayDay(s), day, reason: s);
      expect(splitBillingDay(s).payDay, day, reason: s);
      expect(s.length, lessThanOrEqualTo(30), reason: '資料庫這一欄最多 30 字');
    }
  });
}
