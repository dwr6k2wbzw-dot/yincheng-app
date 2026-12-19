import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/purchase_slip.dart';
import 'package:yincheng_ops/data/vendor_check.dart';

void main() {
  final date = DateTime(2026, 11, 7);
  final row = VendorCheckRow(id: 'p1', day: date, slip: '001-A', cents: 12345, stamp: 'v1');
  VendorCheck detail({String fingerprint = 'a', bool done = false, bool locked = false,
      List<VendorCheckRow> rows = const []}) => VendorCheck(
    vendor: '範例商行', month: DateTime(2026, 11), snapshot: 'snap',
    rows: rows, done: done, locked: locked,
    statement: VendorCheckStatement(filename: 'a.csv', fingerprint: fingerprint,
        lines: [VendorCheckLine(row: 2, date: date, number: '001-A', cents: 12345)]),
    extras: [VendorCheckExtra(id: 'paper1', date: date, number: '', cents: -525)],
  );

  test('只有完整的文字單號才能從照片帶入，舊照片沒號碼也能讀', () {
    expect(SlipReading.fromJson({'vendor_slip_no': ' 001-A '}).vendorSlipNo, '001-A');
    for (final invalid in [null, 12, '待補-12', '未知', '00\n1', '1' * 101]) {
      expect(SlipReading.fromJson({'vendor_slip_no': invalid}).vendorSlipNo, isNull);
    }
    final old = <String, dynamic>{
      'id': 'p', 'purchase_date': '2026-11-07', 'category_code': 'food', 'paid_by': 'vendor',
      'amount': 123.45,
    };
    expect(Purchase.fromRow(old).vendorSlipNo, isNull);
    expect(Purchase.fromRow({...old, 'vendor_slip_no': '001-A'}).vendorSlipNo, '001-A');
  });

  test('兩人補登同列只用同一請求代號，同額不同列、不同帳期與廠商不可共用', () {
    String id(String vendor, DateTime day, String line) => checkPurchaseRequestId('store', vendor, day, line);
    final original = id('甲', date, 'file:a:2');
    expect(id('甲', DateTime(2026, 11, 1), 'file:a:2'), original);
    expect(id('乙', date, 'file:a:2'), isNot(original));
    expect(id('甲', date, 'file:a:3'), isNot(original));
    expect(id('甲', DateTime(2026, 12), 'file:a:2'), isNot(original));
    expect(id('甲', date, 'paper:2'), isNot(original));
  });

  test('補登前重讀資料，擋更正版、已核對、已鎖帳及已移除的紙本', () {
    bool valid(VendorCheck v) => currentPurchaseSource(v, 'file:a:2', date, '001-A', 12345);
    expect(valid(detail()), isTrue);
    expect(valid(detail(rows: [row])), isFalse);
    expect(valid(detail(fingerprint: 'b')), isFalse);
    expect(valid(detail(done: true)), isFalse);
    expect(valid(detail(locked: true)), isFalse);
    expect(currentPurchaseSource(detail(), 'paper:paper1', date, '', -525), isTrue);
    expect(currentPurchaseSource(detail(), 'paper:paper1', date, '', 525), isFalse);
    expect(currentPurchaseSource(detail(), 'paper:absent', date, '', -525), isFalse);
  });

  test('補登同號、同日同額都提示，正負不同跟前導零不混淆', () {
    final latest = detail(rows: [row]);
    expect(duplicateCheckPurchase(latest, DateTime(2026, 11, 3), '001-a', 200), row);
    expect(duplicateCheckPurchase(latest, date, '', 12345), row);
    expect(duplicateCheckPurchase(latest, date, '1-a', -12345), isNull);
  });

  test('示範進貨新增、重送、核銷、取消核銷、清除單號', () async {
    final repo = DemoRepository();
    NewPurchase draft(String no) => NewPurchase(
      storeId: 'yc', purchaseDate: date, categoryCode: 'food', vendorName: '範例商行',
      amount: 123.45, paidBy: 'vendor', clientRequestId: 'slip-request', vendorSlipNo: no,
    );
    final id = await repo.savePurchaseWithItems(purchase: draft('001-A'));
    expect(await repo.savePurchaseWithItems(purchase: draft('001-A')), id);
    await expectLater(repo.savePurchaseWithItems(purchase: draft('001-B')), throwsException);
    Future<Purchase> read() async => (await repo.monthPurchases('yc', date)).singleWhere((p) => p.id == id);
    expect((await read()).reconciled, isFalse);
    await repo.setReconciled(id, true);
    expect((await read()).vendorSlipNo, '001-A');
    await repo.setReconciled(id, false);
    await repo.savePurchaseWithItems(purchaseId: id, purchase: draft(''));
    expect((await read()).vendorSlipNo, isNull);
  });
}
