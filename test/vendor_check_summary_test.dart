import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/attendance_models.dart' show rateMonthHint;
import 'package:yincheng_ops/data/vendor_check_summary.dart';

Map<String, dynamic> _row(String? vendor, int cents,
    {String status = 'new', int count = 1, int? quick, int? draft, bool kept = false}) =>
    {'vendor': vendor, 'count': count, 'cents': cents, 'status': status,
      'legacy_confirmed': kept, 'quick_cents': quick, 'quick_draft_cents': draft};

void main() {
  const enabled = {'vendor_checks'};

  test('月結確認進度只看廠商，草稿、退貨和缺名單據不變成已付款', () {
    final progress = VendorCheckProgress.fromRows([
      _row('甲', 120000, status: 'done'),
      _row('乙', 0, count: 0, status: 'active', draft: 65000),
      _row('丙', -30000),
      _row('丁', 70000, status: 'stale'),
      _row(null, 26000, count: 2),
    ]);
    expect(progress?.label, '已確認 1 / 4 家・2 筆未填廠商');
    expect(VendorCheckProgress.fromRows([
      {..._row('甲', 45000), 'legacy_month': true},
      _row('乙', 4300, kept: true),
      {..._row('丙', 0, count: 0, draft: 30000), 'legacy_month': true},
    ])?.label, '已確認 2 / 3 家');
    expect(VendorCheckProgress.fromRows([_row('甲', 30, status: 'unknown')]), isNull);
    expect(VendorCheckProgress.fromRows([_row('甲', 30), _row('甲', 50)]), isNull);
    expect(VendorCheckProgress.fromRows([])?.label, '尚無月結進貨');
  });

  test('已列款和未列入分開，異動要重看，無名進貨只列筆數與金額', () {
    final result = VendorCheckSummary.fromRows([
      _row('甲', 32000, status: 'done', quick: 35000),
      _row('乙', 4061000),
      _row('丙', 1010, status: 'stale', quick: 9000),
      _row('丁', 0, count: 0, status: 'active', draft: 200),
      _row('戊', -1000),
      _row(null, 1095),
      _row(null, 3000),
    ], enabled);
    expect(result.notice, contains(r'3 家待確認・進貨 $40,620.10（未列入）'));
    expect(result.notice, contains('1 家尚無進貨'));
    expect(result.notice, contains(r'2 筆未填廠商・進貨 $40.95'));
    expect(result.quickAmounts, {'甲': 35000});
  });

  test('舊整月列款與帶入的廠商不重算，另有草稿仍提醒', () {
    final old = VendorCheckSummary.fromRows([_row('甲', 2000)], {'vendor'});
    expect(old.hasWork, isFalse);
    final kept = VendorCheckSummary.fromRows([
      _row('甲', 2000, kept: true, status: 'active', draft: 3000),
      _row('乙', 1000, status: 'done', quick: 1200),
    ], enabled);
    expect(kept.notice, contains('1 家另有總額草稿'));
    expect(kept.notice, isNot(contains('待確認')));
    expect(kept.quickAmounts, {'乙': 1200});
  });

  test('同組還有一筆退貨未確認時提醒整組暫緩，已匯款後有異動時提醒複查', () {
    final rows = [_row('甲', 2000, status: 'done'), _row('乙', -200)];
    const payee = {'乙': '甲'};
    final pending = VendorCheckSummary.fromRows(rows, enabled, payee: payee);
    expect(pending.notice, contains('1 家待確認'));
    expect(pending.notice, contains('1 家等整組確認'));
    final paid = VendorCheckSummary.fromRows(rows, enabled, payee: payee, items: [
      PayableItem(key: 'v1', kind: 'vendor', name: '甲', paid: true,
          amount: 18, dueDate: DateTime(2026, 11)),
    ]);
    expect(paid.notice, contains('1 筆已匯款後有變動'));
    expect(paid.notice, isNot(contains('待確認')));
  });

  test('對帳已完成但清單仍是舊版，不可顯示完成', () {
    final result = VendorCheckSummary.fromRows([
      _row('甲', 2000, status: 'done', quick: 2300),
    ], enabled, items: []);
    expect(result.notice, contains('不同步'));
  });

  test('進度或確認開關讀取失敗、未知狀態不能當作完成', () {
    expect(VendorCheckSummary.fromRows(null, enabled).hasWork, isTrue);
    expect(VendorCheckSummary.fromRows([], null).hasWork, isTrue);
    expect(VendorCheckSummary.fromRows([_row('甲', 100, status: 'unknown')], enabled).hasWork, isTrue);
    expect(VendorCheckSummary.fromRows([], enabled).hasWork, isFalse);
  });

  test('確認的是整家請款，狀態取自付款清單，合併、未知及改款不得誤認', () {
    final progress = VendorCheckSummary.fromRows([_row('甲', 590000, status: 'done', quick: 585000)], enabled);
    PayableItem payment(String name, double value, {bool paid = false}) => PayableItem(
      key: 'v1', kind: 'vendor', name: name, amount: value, dueDate: DateTime(2026, 12), paid: paid,
      paidAmount: paid ? 5850 : null,
    );
    expect(progress.billLabel('甲', null, {}), r'本月已確認請款 $5,850');
    expect(progress.billLabel('甲', [payment('甲', 5850)], {}), r'本月已確認請款 $5,850・尚未匯款');
    expect(progress.billLabel('乙', [], {}), isEmpty);
    expect(progress.billLabel('甲', [], {}), contains('未列入'));
    expect(progress.billLabel('甲', [payment('甲', 5900)], {}), contains('複查'));
    expect(progress.billLabel('甲', [payment('甲', 5900, paid: true)], {}), contains('已匯後異動'));
    expect(progress.billLabel('甲', [payment('合併商', 7550)], {'甲': '合併商'}), contains('合併款尚未匯款'));
  });

  test('薪資與付款跨年、月中改薪率，以及同月已有更新一筆', () {
    expect(salaryPeriodText(DateTime(2026, 12)), '12 月薪資・預計 2027 年 1 月付');
    expect(confirmSwitchTitle('salary', 12), '把 12 月實發薪資列入待匯款');
    expect(salaryListingHint(false), contains('不會自動匯款'));
    final start = DateTime(2026, 12, 15);
    expect(rateMonthHint(start, []), contains('整月用這筆'));
    expect(rateMonthHint(start, [DateTime(2027, 3)]), contains('至 2027 年 2 月'));
    expect(rateMonthHint(start, [DateTime(2026, 12, 26)]), contains('較晚生效'));
  });
}
