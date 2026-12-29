import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/purchase_items_math.dart';
import 'package:yincheng_ops/data/purchase_review.dart';

void main() {
  test('改過辨識品項仍保留原始來源，表單標記會隨複製保留且不送到資料庫', () {
    final original = PurchaseItem(name: '甲', qty: 2, source: 'ai');
    final edited = PurchaseItem(name: '乙', qty: 1, source: 'ai', editedInReview: true);
    final rows = itemsForSave([original, edited], 0);
    expect(rows.map((e) => e.editedInReview), [false, true]);
    expect(rows.last.toJson()['source'], 'ai');
    expect(rows.last.toJson(), isNot(contains('editedInReview')));
  });

  test('收貨前列出單據與品項的差額，折讓保留方向，沒品項只記帳', () {
    final lines = [
      PurchaseItem(name: '甲', qty: 6, unitPrice: 650),
      PurchaseItem(name: '乙', qty: 2, unitPrice: 720),
      PurchaseItem(name: '丙', qty: 3, unitPrice: 120),
    ];
    final diff = purchaseDifference(lines, '6,300')!;
    expect(diff.entered, 6300);
    expect(diff.items, 5700);
    expect(diff.diff, 600);
    expect(purchaseDifference(lines, '5699.5')!.diff, -0.5);
    expect(purchaseDifference(lines, '5700'), isNull);
    expect(purchaseDifference(lines, ''), isNull);
    expect(purchaseDifference([], '1700'), isNull);
    expect(lines.length, 3);
  });

  test('少打一位、多打一個零才問；運費、稅、折讓這種差一點的不問（實測 2026-12-30 A04）', () {
    final gin = [PurchaseItem(name: '海鹽琴酒', qty: 3, unitPrice: 419)];
    bool off(String amount) => purchaseFarOff(purchaseDifference(gin, amount));
    expect([for (final a in ['125', '12570', '1257', '1320', '1200', '1407']) off(a)], [true, true, false, false, false, false]);
    expect(purchaseFarOff(purchaseDifference([PurchaseItem(name: '檸檬', qty: 1, unitPrice: 30)], '90')), isFalse, reason: '差 60 元不值得攔');
    expect(purchaseFarOff(null), isFalse);
  });

  test('先捨入單價再計算，使用者看到的差額與實際儲存相同', () {
    final lines = [PurchaseItem(name: '丁', qty: 4, unitPrice: 25.004)];
    final diff = purchaseDifference(lines, '105')!;
    expect(diff.items, 100);
    expect(diff.diff, itemsForSave(lines, 105).last.amount);
    expect(lines.first.unitPrice, 25.004);
  });

  test('修正數量、單位或品名時不套用原照片的入庫數量', () {
    final original = PurchaseItem(name: '甲', qty: 6, unit: '瓶', hintStockQty: 6);
    expect(sameReceiveLine(original, '甲', '瓶', 6), isTrue);
    expect(sameReceiveLine(original, '甲', '瓶', 7), isFalse);
    expect(sameReceiveLine(original, '甲', '箱', 6), isFalse);
    expect(sameReceiveLine(original, '乙', '瓶', 6), isFalse);
    expect(sameReceiveLine(null, '甲', '瓶', 6), isFalse);
  });
}
