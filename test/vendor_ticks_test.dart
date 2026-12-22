import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/attendance_models.dart' show rateMonthHint;
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/push_open.dart';
import 'package:yincheng_ops/data/vendor_check.dart';
import 'package:yincheng_ops/data/vendor_ticks.dart';

// 帳務「月結廠商」每家一個「已核對」勾（老闆 2026-12-22 月結對帳簡化，ops 0342）

Map<String, dynamic> _row(String? vendor, int cents,
        {String status = 'new', int count = 1, int? quick, int? draft, int? from, int seen = 0, String? payee, bool paid = false}) =>
    {'vendor': vendor, 'count': count, 'cents': cents, 'status': status, 'quick_cents': quick, 'quick_draft_cents': draft,
      'from_cents': from, 'seen': seen, 'payee': payee, 'paid': paid};

VendorTicks _list(List<Map<String, dynamic>> rows) => VendorTicks([for (final r in rows) VendorTick.fromRow(r)]);

Membership _m(Role role, [Map<String, bool> perms = const {}]) =>
    Membership(storeId: 'store', storeName: '測試店', role: role, displayName: '測試者', perms: perms);

final _month = DateTime(2026, 11);
VendorCheckRow _book(String id, int day, int cents, [String? no]) =>
    VendorCheckRow(id: id, day: DateTime(2026, 11, day), cents: cents, slip: no, stamp: 's$id');
VendorCheckLine _line(int row, int day, int cents, [String no = '']) =>
    VendorCheckLine(row: row, date: DateTime(2026, 11, day), cents: cents, number: no);
VendorCheck _check(List<VendorCheckRow> rows, [List<VendorCheckLine>? lines]) => VendorCheck(
  vendor: '甲', month: _month, snapshot: 's', rows: rows,
  statement: lines == null ? null : VendorCheckStatement(filename: '11月.csv', fingerprint: 'a' * 64, lines: lines),
);

void main() {
  test('清單的一筆：打勾、照請款付、進貨變了、只填了請款金額', () {
    final done = VendorTick.fromRow(_row('甲', 1234000, status: 'done', quick: 1284000, count: 6, seen: 4, paid: true));
    expect([done.done, done.quickCents, done.payCents, done.paid, done.needsLook, done.seen], [true, 1284000, 1284000, true, false, 4]);
    final plain = VendorTick.fromRow(_row('乙', 50000, status: 'done'));
    expect([plain.done, plain.payCents], [true, 50000]);
    final stale = VendorTick.fromRow(_row('丙', 34500, status: 'stale', from: 30000));
    expect([stale.done, stale.changed, stale.fromCents], [false, true, 30000]);
    final draft = VendorTick.fromRow(_row('丁', 200000, status: 'active', draft: 250000));
    expect([draft.gap, draft.needsLook], [50000, true]);
    expect(gapText(draft.gap!), r'比進貨多 $500');
    expect(gapText(-draft.gap!), r'比進貨少 $500');
    expect(gapText(0), '跟進貨一樣');
    expect(VendorTick.fromRow(_row('戊', 200000, status: 'active', draft: 200000)).needsLook, isFalse, reason: '請款一樣就直接打勾');
    expect(VendorTick.fromRow(_row('未填廠商', 100)).vendor, isNull);
    final odd = VendorTick.fromRow(_row('己', 1682050, status: 'active', draft: 1682100));
    expect([odd.gap, odd.needsLook, odd.payCents], [0, false, 1682100], reason: '進貨有角分、請款是整元：差不到一元算一樣');
  });

  test('資料缺一塊、不認得的狀態不猜，整份當讀不到', () {
    for (final bad in [
      _row('甲', 30, status: 'unknown'),
      {..._row('甲', 30), 'count': -1},
      {..._row('甲', 30), 'cents': '30'},
      {..._row('甲', 30), 'cents': null},
      {..._row('甲', 30), 'from_cents': 1.5},
      _row(' ', 30),
    ]) {
      expect(() => VendorTick.fromRow(bad), throwsFormatException, reason: '$bad');
    }
  });

  test('只有退貨、扣完是負的不列；跟別家一起匯的、有請款金額的照樣列；沒寫廠商的另外算', () {
    final v = _list([
      _row('甲', 120000, status: 'done'),
      _row('乙', -30000),
      _row('丙', -20000, payee: '甲'),
      _row('丁', 0, count: 0, draft: 65000),
      _row('戊', 70000, status: 'stale', from: 60000),
      _row('己', 80000),
      _row('庚', 0, count: 0, status: 'active'),
      _row(null, 26000),
    ]);
    expect(v.rows.map((x) => x.vendor), ['甲', '丙', '丁', '戊', '己', '庚'], reason: '庚：沒有進貨，但對帳紀錄還沒處理完');
    expect(v.unnamed.single.cents, 26000);
    expect([v.done, v.waiting], [1, 5]);
    expect(v.partnersOf(v['甲']!), ['丙'], reason: '整組都勾好才列入待匯款');
    expect(v.partnersOf(v['己']!), isEmpty);
    expect(v.plain.map((x) => x.vendor), ['丙', '己'], reason: '全部打勾只勾金額沒問題的');
    expect(v.look.map((x) => x.vendor), ['丁', '戊', '庚'], reason: '請款不一樣、進貨剛變的、沒有進貨的要點進去看');
  });

  test('誰能勾：管帳務、看得到進貨金額的老闆、店長；帳務那一塊的身分決定能不能照請款付', () {
    Membership? who(Membership raw, {bool money = true}) =>
        vendorCheckMember(raw.inArea('accounts') ?? raw.withRole(Role.staff), [raw], seesMoney: (_) => money);
    expect(who(_m(Role.owner))?.role, Role.owner);
    expect(who(_m(Role.manager))?.role, Role.manager);
    expect(who(_m(Role.staff)), isNull);
    expect(who(_m(Role.manager, {'purchases': false})), isNull, reason: '看不到進貨就不能核對');
    expect(who(_m(Role.manager, {'accounts': true}))?.isManager, isTrue);
    expect(who(_m(Role.staff, {'accounts': true}))?.isManager, isTrue, reason: '老闆開了帳務的人');
    expect(who(_m(Role.staff, {'accounts': true}), money: false), isNull, reason: '公版正職看不到進貨金額');
  });

  group('電子帳單怎麼對上進貨單', () {
    test('沒有單號，同一天同金額就算對上；同一天兩張一樣的一張配一張', () {
      final m = VendorBillMatch.of(_check(
        [_book('a', 3, 1000), _book('b', 3, 1000), _book('c', 5, 2000)],
        [_line(2, 3, 1000), _line(3, 3, 1000), _line(4, 3, 1000), _line(5, 9, 3000)],
      ));
      expect(m.matched, {'a', 'b'});
      expect(m.different, isEmpty);
      expect(m.missing.map((l) => l.row), [4, 5]);
      expect(billMatchText(m), '對得上 2 張・帳單上有、這裡沒有 2 筆');
    });

    test('單號一樣、金額或日期不同，要標出帳單上是多少', () {
      final m = VendorBillMatch.of(_check(
        [_book('a', 3, 1000, 'A1'), _book('b', 4, 2000, 'A2'), _book('c', 5, 500, 'A3')],
        [_line(2, 3, 1000, 'A1'), _line(3, 4, 2500, 'A2'), _line(4, 6, 500, 'A3')],
      ));
      expect(m.matched, {'a'});
      expect(m.different.keys, {'b', 'c'});
      expect(m.different['b']!.cents, 2500);
      expect(m.missing, isEmpty);
      expect(billMatchText(m), '對得上 1 張・金額或日期不同 2 張');
    });

    test('同一天同金額，但兩邊單號不一樣＝不同的單，不自動打勾', () {
      final m = VendorBillMatch.of(_check([_book('a', 3, 1000, 'A001')], [_line(2, 3, 1000, 'B002')]));
      expect(m.matched, isEmpty);
      expect(m.missing.map((l) => l.row), [2]);
    });

    test('有的寫單號、有的沒寫：有單號的先配，不會搶走別張', () {
      final m = VendorBillMatch.of(_check(
        [_book('a', 3, 1000), _book('b', 3, 1000, 'A1'), _book('c', 3, 1000, 'A9')],
        [_line(2, 3, 1000), _line(3, 3, 1000, 'B7'), _line(4, 3, 1000, 'A9'), _line(5, 3, 1000, 'B8')],
      ));
      expect(m.matched, {'a', 'b', 'c'}, reason: 'B7 配沒寫單號的 a、沒寫單號的帳單配 b、A9 配 c');
      expect(m.missing.map((l) => l.row), [5]);
    });

    test('沒有帳單就什麼都不標', () {
      final m = VendorBillMatch.of(_check([_book('a', 3, 1000)]));
      expect([m.matched, m.different, m.missing], everyElement(isEmpty));
    });
  });

  test('點「月結廠商請重新核對」的手機通知：帳務切到那個月', () {
    const sid = '11111111-2222-3333-4444-555555555555';
    Uri u(String q) => Uri.parse('https://example.com/app/?open=ledger&sid=$sid$q');
    expect(pushOpenStore(u('&day=2026-11-01')), sid);
    expect(pushOpenTab(u('&day=2026-11-01')), 'push:ledger:2026-11-01');
    expect(pushOpenTab(u('')), 'push:ledger');
    expect(pushOpenTab(u('&day=abc')), 'push:ledger');
  });

  test('待匯款保留收款組版本、合併成員與原付款提醒，不會因核對自動改成已匯款', () {
    final item = PayableItem.fromRow({
      'item_key': 'ven:g:test', 'kind': 'vendor', 'due_date': '2034-04-10', 'detail': '2 筆進貨・含 測試乙',
      'amount': 500, 'check_version': 'version1',
    });
    expect(item.paid, isFalse);
    expect(item.mergedMembers, '測試乙');
    expect(item.checkVersion, 'version1');
    final paid = item.copyWith(paid: true, paidAmount: 480);
    expect(paid.changed, isTrue);
    expect(paid.checkVersion, 'version1');
    expect(paid.copyWith(paid: false).checkVersion, 'version1');
    expect(PayableItem.fromRow({'item_key': 'ven:g:legacy', 'kind': 'vendor', 'due_date': '2033-12-02'}).checkVersion, isNull);
  });

  test('薪資與付款跨年、月中改薪率，以及同月已有更新一筆', () {
    expect(salaryPeriodText(DateTime(2026, 12)), '12 月薪資・預計 2027 年 1 月付');
    expect(salaryConfirmTitle(12), '把 12 月實發薪資列入待匯款');
    expect(salaryListingHint(false), contains('不會自動匯款'));
    final start = DateTime(2026, 12, 15);
    expect(rateMonthHint(start, []), contains('整月用這筆'));
    expect(rateMonthHint(start, [DateTime(2027, 3)]), contains('至 2027 年 2 月'));
    expect(rateMonthHint(start, [DateTime(2026, 12, 26)]), contains('較晚生效'));
  });
}
