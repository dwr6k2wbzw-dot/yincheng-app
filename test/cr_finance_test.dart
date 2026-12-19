import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/revenue_lines.dart';

void main() {
  test('AC-02 日結載入中才出現的匯款必須先取得分類，舊零值不影響', () {
    const cash = RevenueLine(id: 'cash', name: '現金', kind: 'pay', bucket: 'cash');
    const wire = RevenueLine(id: 'wire', name: '匯款', kind: 'pay', bucket: 'cash', active: false);
    const previous = RevenueLineSet([cash]);
    const current = RevenueLineSet([cash, wire]);
    const entry = <String, double>{'cash': 1000, 'wire': 500};
    expect(previous.coversAmounts(entry), isFalse);
    expect(current.coversAmounts(entry), isTrue);
    expect(previous.coversAmounts({'wire': 0}), isTrue);
    expect(RevenueLineSet.empty.coversAmounts(null), isTrue);
  });

  test('NEW-17 合併廠商比對原文，勾選後不遺失', () {
    final item = PayableItem.fromRow({
      'item_key': 'v:test', 'kind': 'vendor', 'due_date': '2030-01-10',
      'detail': '2 筆進貨・含 大同人力、乙公司',
    });
    expect(item.copyWith(paid: true).mergedMembers, '大同人力、乙公司');
    final localized = PayableItem(key: 'v:test', kind: 'vendor', name: '甲公司', amount: 10,
        dueDate: DateTime(2030, 1, 10), detail: '含 大同上班', originalDetail: '含 大同人力');
    expect(localized.mergedMembers, '大同人力');
  });
}
