// 日結差額（ops 0197，修改清單 #33）：差額原因、待核對跟著那一天的營收存、讀回來
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';

void main() {
  test('讀資料列：有原因、待核對就帶，沒有就是空的', () {
    final r = {'id': 'x', 'biz_date': '2026-12-01', 'cash': 1000, 'gap_reason': '找零少收', 'gap_pending': true};
    final e = RevenueEntry.fromRow(r);
    expect(e.gapReason, '找零少收');
    expect(e.gapPending, isTrue);
    final old = RevenueEntry.fromRow({'id': 'x', 'biz_date': '2026-12-01', 'cash': 1000});
    expect(old.gapReason, isNull);
    expect(old.gapPending, isFalse);
  });

  test('withGap：只換標記、空白當作沒寫、其他欄位不動', () {
    final e = RevenueEntry(bizDate: DateTime(2026, 12, 1), cash: 1000, drinks: 900, note: '雨天');
    final g = e.withGap(reason: '  招待 1 杯  ', pending: true);
    expect(g.gapReason, '招待 1 杯');
    expect(g.gapPending, isTrue);
    expect((g.cash, g.drinks, g.note), (1000.0, 900.0, '雨天'));
    expect(e.withGap(reason: '   ').gapReason, isNull);
    // 退款／折讓（ops 0288）、手記退現金（ops 0295）也跟著公版一起送；pos_refund 只有點單同步會寫，App 不送
    expect(g.gapValues(), {'gap_reason': '招待 1 杯', 'gap_pending': true, 'cash_counted': null, 'refund': 0.0, 'refund_cash': 0.0});
    // 固定欄位送出的內容不含標記（只有公版另外送 gapValues）
    expect(g.toValues().containsKey('gap_reason'), isFalse);
  });

  test('示範版：存了讀回來還在', () async {
    final repo = DemoRepository();
    final day = DateTime(2031, 1, 5); // 範例資料沒有的日子
    await repo.saveRevenueEntry('yc', RevenueEntry(bizDate: day, cash: 1000, drinks: 900).withGap(reason: '找零少收', pending: true));
    final got = await repo.revenueEntryFor('yc', day);
    expect(got?.gapReason, '找零少收');
    expect(got?.gapPending, isTrue);
  });
}
