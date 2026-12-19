import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/payables.dart';

void main() {
  test('逐家核對只取代月結廠商開關，未啟用月份照舊', () {
    expect(usesVendorChecks({'vendor_checks'}, 'vendor'), isTrue);
    expect(usesVendorChecks({'vendor_checks', 'salary'}, 'salary'), isFalse);
    expect(usesVendorChecks({'vendor'}, 'vendor'), isFalse);
    expect(usesVendorChecks(null, 'vendor'), isFalse);
  });

  test('保留收款組版本、合併成員與原付款提醒，不會因核對自動改成已匯款', () {
    final item = PayableItem.fromRow({
      'item_key': 'ven:g:test',
      'kind': 'vendor',
      'due_date': '2034-04-10',
      'detail': '2 筆進貨・含 測試乙',
      'amount': 500,
      'check_version': 'version1',
    });
    expect(item.paid, isFalse);
    expect(item.mergedMembers, '測試乙');
    expect(item.checkVersion, 'version1');
    final paid = item.copyWith(paid: true, paidAmount: 480);
    expect(paid.changed, isTrue);
    expect(paid.checkVersion, 'version1');
    expect(paid.copyWith(paid: false).checkVersion, 'version1');
    expect(PayableItem.fromRow({
      'item_key': 'ven:g:legacy',
      'kind': 'vendor',
      'due_date': '2033-12-02',
    }).checkVersion, isNull);
  });
}
