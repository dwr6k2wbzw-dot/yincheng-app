// 公版總覽「本月損益」月中說明拆成兩行（老闆 2026-12-17）：租金還沒填時不能同時寫「租金按整月計」（GPT 第二輪 R2-02）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/mid_month.dart';

void main() {
  final today = DateTime(2026, 12, 17);
  test('月中、租金填了：兩行，寫租金、人事按整月計', () {
    expect(midMonthLines(DateTime(2026, 12), today, rentMissing: false), ['營收、進貨算到 12/17', '租金、人事按整月計']);
  });
  test('月中、租金還沒填：不寫租金按整月計', () {
    final l = midMonthLines(DateTime(2026, 12), today, rentMissing: true)!;
    expect(l.last, '人事按整月計，尚未扣除租金');
    expect(l.join(), isNot(contains('租金、人事')));
  });
  test('看別的月份、月底那天：沒有說明（跟 midMonthNote 一樣）', () {
    expect(midMonthLines(DateTime(2026, 11), today, rentMissing: true), isNull);
    expect(midMonthLines(DateTime(2026, 12), DateTime(2026, 12, 31), rentMissing: false), isNull);
  });
}
