import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/vendor_rules.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart' show StaleWrite, friendlyError;

import 'vendor_tick_helper.dart';

PayableItem _it(String key, String kind, double amount,
        {bool paid = false,
        bool autoPaid = false,
        double? paidAmount,
        DateTime? due,
        String? name}) =>
    PayableItem(
        key: key,
        kind: kind,
        name: name ?? key,
        amount: amount,
        dueDate: due ?? DateTime(2031, 4, 5),
        paid: paid,
        autoPaid: autoPaid,
        paidAmount: paidAmount);

void main() {
  test('資料庫回的一列讀得進來', () {
    final i = PayableItem.fromRow({
      'item_key': 'pay:abc',
      'kind': 'salary',
      'name': '測試薪資人',
      'detail': '3 月薪資',
      'amount': 30100,
      'due_date': '2031-04-05',
      'payee': null,
      'bank': '812',
      'account': '123456789012',
      'paid': false,
      'auto_paid': false,
      'paid_at': null,
      'paid_amount': null,
    });
    expect(i.amount, 30100);
    expect(i.dueDate, DateTime(2031, 4, 5));
    expect(i.accountText, '銀行代碼 812・123456789012');
    expect(i.payeeEditable, isFalse);
  });

  test('合計、還沒匯、筆數', () {
    final items = [
      _it('a', 'salary', 30100),
      _it('b', 'vendor', 700, paid: true, autoPaid: true),
      _it('c', 'rent', 50000, paid: true, paidAmount: 50000),
      _it('d', 'fixed', 1800),
    ];
    final t = PayablesTotal.of(items);
    expect(t.total, 82600);
    expect(t.unpaid, 31900);
    expect(t.unpaidCount, 2);
  });

  test('照種類分段、順序固定、沒有的種類不列', () {
    final g = payablesByKind(
        [_it('d', 'fixed', 1), _it('a', 'salary', 1), _it('a2', 'salary', 2)]);
    expect(g.keys.toList(), ['salary', 'fixed']);
    expect(g['salary']!.length, 2);
  });

  test('勾了之後金額變了要提醒；自動算付過的不提醒', () {
    expect(_it('a', 'salary', 30100, paid: true, paidAmount: 30000).changed,
        isTrue);
    expect(_it('a', 'salary', 30100, paid: true, paidAmount: 30100).changed,
        isFalse);
    expect(
        _it('b', 'vendor', 700, paid: true, autoPaid: true).changed, isFalse);
  });

  test('到期、快到期', () {
    final today = DateTime(2031, 4, 3);
    expect(_it('a', 'salary', 1, due: DateTime(2031, 4, 5)).dueSoon(today),
        isTrue);
    expect(_it('a', 'salary', 1, due: DateTime(2031, 4, 7)).dueSoon(today),
        isFalse);
    expect(_it('a', 'salary', 1, due: DateTime(2031, 4, 2)).overdue(today),
        isTrue);
    expect(
        _it('a', 'salary', 1, due: DateTime(2031, 4, 2), paid: true)
            .overdue(today),
        isFalse);
  });

  test('付款日只收 1～31', () {
    expect(payableDayError('5'), isNull);
    expect(payableDayError('31'), isNull);
    expect(payableDayError('0'), isNotNull);
    expect(payableDayError('32'), isNotNull);
    expect(payableDayError(''), isNotNull);
  });

  group('分頁、手動加一筆（ops 0226）', () {
    test('分頁：廠商、薪資、租金、其他（固定支出＋手動加的，手動的排後面）', () {
      expect(payableTabs.map((t) => payableTabLabels[t]), ['廠商', '薪資', '租金', '其他']);
      final items = [
        _it('man:1', 'manual', 500),
        _it('a', 'salary', 30100),
        _it('f', 'fixed', 1800),
        _it('v', 'vendor', 700),
        _it('r', 'rent', 50000),
      ];
      expect(payablesInTab(items, 'vendor').map((i) => i.key), ['v']);
      expect(payablesInTab(items, 'salary').map((i) => i.key), ['a']);
      expect(payablesInTab(items, 'rent').map((i) => i.key), ['r']);
      expect(payablesInTab(items, 'other').map((i) => i.key), ['f', 'man:1']);
      expect(items.first.manualId, '1');
      expect(items[1].manualId, isNull);
    });

    test('手動加一筆的檢查', () {
      expect(payableManualErrors(name: '勞健保費', amount: '12,345', day: '10'), isEmpty);
      expect(payableManualErrors(name: '  ', amount: '0', day: '32').keys.toSet(), {'name', 'amount', 'day'});
    });

    test('示範版：加每月都有的 → 下個月也有 → 從某個月起不用了', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final store = (await repo.myMemberships()).first.storeId;
      final mar = DateTime(2031, 3);
      final id = await repo.savePayableManual(store, mar,
          const PayableManual(name: '勞健保費', amount: 12345.6, payDay: 31, recurring: true, account: '0001'));
      final m3 = (await repo.payablesMonth(store, mar)).where((i) => i.kind == 'manual').single;
      expect(m3.amount, 12346);
      expect(m3.dueDate, DateTime(2031, 4, 30));
      expect(m3.detail, '每月');
      expect((await repo.payablesMonth(store, DateTime(2031, 5))).where((i) => i.kind == 'manual'), hasLength(1));
      expect(await repo.stopPayableManual(store, id, DateTime(2031, 5)), 'stopped');
      expect((await repo.payablesMonth(store, DateTime(2031, 4))).where((i) => i.kind == 'manual'), hasLength(1));
      expect((await repo.payablesMonth(store, DateTime(2031, 5))).where((i) => i.kind == 'manual'), isEmpty);
      final once = await repo.savePayableManual(store, mar, const PayableManual(name: '押金', amount: 30000, payDay: 15));
      expect((await repo.payablesMonth(store, DateTime(2031, 4))).where((i) => i.name == '押金'), isEmpty);
      expect(await repo.stopPayableManual(store, once, mar), 'deleted');
    });

    test('示範版：只能看的時候加不了', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final store = (await repo.myMemberships()).first.storeId;
      DemoRepository.debugReadOnly = true;
      addTearDown(() => DemoRepository.debugReadOnly = null);
      expect(() => repo.savePayableManual(store, DateTime(2031, 3), const PayableManual(name: 'x', amount: 1, payDay: 5)),
          throwsA(anything));
    });
  });

  group('帳務：校對完才帶進待匯款（ops 0227）', () {
    test('示範版：薪資、月結廠商要打開校對完才列；租金、固定支出不自動列', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final store = (await repo.myMemberships()).first.storeId;
      final m = bizMonth();
      final last = DateTime(m.year, m.month - 1);
      final before = await repo.payablesMonth(store, last);
      expect(before.where((i) => i.kind == 'salary' || i.kind == 'vendor'), isEmpty, reason: '還沒校對完');
      expect(before.where((i) => i.kind == 'fixed' || i.key == 'rent_base'), isEmpty, reason: '租金、固定支出改手動');
      await repo.setPayableConfirm(store, last, 'salary', true);
      expect(await repo.payableConfirms(store, last), {'salary'});
      await repo.setPayableConfirm(store, last, 'salary', false);
      expect(await repo.payableConfirms(store, last), isEmpty);
    });

    test('示範版：手動加的租金放租金分頁', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final store = (await repo.myMemberships()).first.storeId;
      final mar = DateTime(2031, 3);
      await repo.savePayableManual(store, mar,
          const PayableManual(name: '店面租金', amount: 50000, payDay: 5, recurring: true, category: 'rent'));
      final it = (await repo.payablesMonth(store, mar)).singleWhere((i) => i.name == '店面租金');
      expect(it.kind, 'rent');
      expect(payableTabOf(it.kind), 'rent');
      expect(it.manualId, isNotNull, reason: '照樣是手動加的（可以改、可以停）');
    });
  });

  group('月結廠商：打勾＝已匯款、同一家合併一行（ops 0230，老闆 2026-12-09）', () {
    test('示範版：勾了已核對才列進來，核銷過的也不自動打勾、金額是全部月結進貨', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final me = (await repo.myMemberships()).first, store = me.storeId;
      final m = bizMonth();
      final last = DateTime(m.year, m.month - 1);
      await expectLater(repo.setPayableConfirm(store, last, 'vendor', true), throwsA(isA<StaleWrite>()), reason: '整月開關拿掉了');
      expect((await repo.payablesMonth(store, last)).where((i) => i.kind == 'vendor'), isEmpty, reason: '沒勾已核對就不列');
      await tickVendors(repo, me, last);
      final ven = (await repo.payablesMonth(store, last)).where((i) => i.kind == 'vendor').toList();
      expect(ven, isNotEmpty);
      expect(ven.any((i) => i.paid || i.autoPaid), isFalse, reason: '一進來都不勾');
      expect(ven.map((i) => i.name).toSet().length, ven.length, reason: '同一家只有一行');
      expect(ven.every((i) => !i.detail.contains('核銷')), isTrue);
    });

    test('看各類別明細：同一家不同類別分開、舊類別合併、別家和零用金不算', () {
      Purchase p(String code, String vendor, double amount, {String paidBy = 'vendor', int day = 3}) => Purchase(
          id: '$code$vendor$amount',
          purchaseDate: DateTime(2033, 3, day),
          categoryCode: code,
          supplierName: vendor,
          amount: amount,
          paidBy: paidBy,
          reconciled: true,
          source: 'app');
      final cats = [
        CostCategory.full('drink', '酒水', null, costGroup: 'drink', inMiscRate: false),
        CostCategory.full('food', '餐食', null, costGroup: 'food', inMiscRate: false),
        CostCategory.full('food2', '舊餐食', null, costGroup: 'food', inMiscRate: false, displayAs: 'food'),
      ];
      final parts = vendorCategoryBreakdown([
        p('food', '東遠', 500, day: 6),
        p('drink', '東遠', 1000),
        p('food2', '東遠', 300, day: 2),
        p('drink', '東遠(退酒)', -200, day: 9),
        p('drink', '別家', 999),
        p('drink', '東遠', 50, paidBy: 'petty_cash'),
      ], cats, VendorRules(const []), '東遠');
      expect([for (final x in parts) '${x.category}=${x.total.round()}'], ['酒水=800', '餐食=800']);
      expect(parts[1].items.map((x) => x.purchaseDate.day), [2, 6], reason: '照日期排');
    });
  });

  group('排序（老闆 2026-12-09）：酒水 → 餐食 → 雜項，金額從高到低', () {
    final cats = [
      CostCategory.full('misc', '雜項', null, costGroup: 'other', inMiscRate: true),
      CostCategory.full('food', '餐食', null, costGroup: 'food', inMiscRate: false),
      CostCategory.full('drink', '酒水', null, costGroup: 'drink', inMiscRate: false),
    ];
    Purchase p(String code, String vendor, double amount) => Purchase(
        id: '$code$vendor$amount',
        purchaseDate: DateTime(2033, 3, 3),
        categoryCode: code,
        supplierName: vendor,
        amount: amount,
        paidBy: 'vendor',
        reconciled: true,
        source: 'app');

    test('類別：設定裡雜項排前面也照酒水、餐食、雜項', () {
      expect(['misc', 'food', 'drink']..sort(categoryOrder(cats)), ['drink', 'food', 'misc']);
    });

    test('待匯款的廠商：照主要類別分段、各段金額從高到低；同一家跨類別放金額多的那類', () {
      final vendors = [
        _it('a', 'vendor', 300, name: '花都'),
        _it('b', 'vendor', 1500, name: '東遠'),
        _it('c', 'vendor', 98000, name: '大倉捷'),
        _it('d', 'vendor', 4200, name: '家昱家'),
        _it('e', 'vendor', 2000, name: 'YOYO'),
        _it('f', 'vendor', 50, name: '查不到的'),
      ];
      final groups = vendorPayableGroups(vendors, [
        p('misc', '花都', 300),
        p('drink', '東遠', 1000),
        p('food', '東遠', 500),
        p('drink', '大倉捷', 98000),
        p('drink', '家昱家', 4200),
        p('food', 'YOYO', 2000),
      ], cats, VendorRules(const []));
      expect([for (final g in groups) '${g.$1}:${g.$2.map((i) => i.name).join(',')}'],
          ['酒水:大倉捷,家昱家,東遠', '餐食:YOYO', '雜項:花都', '其他:查不到的']);
    });

    test('薪資、廠商分頁：金額從高到低', () {
      final items = [
        _it('s1', 'salary', 6500),
        _it('s2', 'salary', 42482),
        _it('s3', 'salary', 21000),
      ];
      expect(payablesInTab(items, 'salary').map((i) => i.amount), [42482, 21000, 6500]);
    });
  });

  group('同一個收款人合併成一筆（ops 0231，老闆 2026-12-09：小郭、小郭佣金）', () {
    final cats = [
      CostCategory.full('drink', '酒水', null, costGroup: 'drink', inMiscRate: false),
      CostCategory.full('food', '餐食', null, costGroup: 'food', inMiscRate: false),
    ];
    Purchase p(String code, String vendor, double amount, {int day = 3}) => Purchase(
        id: '$code$vendor$amount$day',
        purchaseDate: DateTime(2033, 3, day),
        categoryCode: code,
        supplierName: vendor,
        amount: amount,
        paidBy: 'vendor',
        reconciled: true,
        source: 'app');
    final merges = [
      PayableVendorMerge(name: '小郭佣金', target: '小郭', fromMonth: DateTime(2033, 3)),
      PayableVendorMerge(name: '小郭運費', target: '小郭', fromMonth: DateTime(2033, 5)),
    ];

    test('資料庫回的一列讀得進來', () {
      final m = PayableVendorMerge.fromRow({'name': '小郭佣金', 'target': '小郭', 'from_month': '2033-03-01'});
      expect('${m.name}>${m.target}@${m.fromMonth.month}', '小郭佣金>小郭@3');
    });

    test('從哪個月的帳開始：之前的月份照舊分開', () {
      expect(payeeOf('小郭佣金', payeeMapFor(merges, DateTime(2033, 2))), '小郭佣金');
      expect(payeeOf('小郭佣金', payeeMapFor(merges, DateTime(2033, 3))), '小郭');
      expect(payeeOf('別家', payeeMapFor(merges, DateTime(2033, 3))), '別家');
      expect(mergedInto('小郭', merges, DateTime(2033, 3)), ['小郭佣金']);
      expect(mergedInto('小郭', merges, DateTime(2033, 6)), ['小郭佣金', '小郭運費']);
      expect(mergedInto('別家', merges, DateTime(2033, 6)), isEmpty);
    });

    test('點進去：小郭、小郭佣金分開，各家再照類別分；這個月沒進貨的那家不列', () {
      final parts = payeeBreakdown([
        p('food', '小郭', 6000),
        p('drink', '小郭', 530),
        p('food', '小郭佣金', 5082),
        p('food', '別家', 999),
      ], cats, VendorRules(const []), '小郭', ['小郭佣金', '小郭運費']);
      expect([for (final v in parts) '${v.vendor}=${v.total.round()}:${v.parts.map((x) => x.category).join(',')}'],
          ['小郭=6530:酒水,餐食', '小郭佣金=5082:餐食']);
    });

    test('待匯款分段：併過去的那家算在收款廠商身上', () {
      final groups = vendorPayableGroups([
        _it('ven:a', 'vendor', 11612, name: '小郭'),
        _it('ven:b', 'vendor', 900, name: '別家'),
      ], [
        p('drink', '小郭', 3000),
        p('food', '小郭佣金', 8612),
        p('drink', '別家', 900),
      ], cats, VendorRules(const []), payee: payeeMapFor(merges, DateTime(2033, 3)));
      expect([for (final g in groups) '${g.$1}:${g.$2.map((i) => i.name).join(',')}'], ['酒水:別家', '餐食:小郭']);
    });

    test('示範版：合併 → 一筆、說明寫含哪一家 → 拆開又分開；併到自己、重複合併擋下', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final me = (await repo.myMemberships()).first, store = me.storeId;
      final m = bizMonth();
      final last = DateTime(m.year, m.month - 1);
      await expectLater(repo.setPayableConfirm(store, last, 'vendor', true), throwsA(isA<StaleWrite>()), reason: '整月開關拿掉了');
      expect((await repo.payablesMonth(store, last)).where((i) => i.kind == 'vendor'), isEmpty, reason: '沒勾已核對就不列');
      await tickVendors(repo, me, last);
      final before = (await repo.payablesMonth(store, last)).where((i) => i.kind == 'vendor').toList();
      expect(before.length, greaterThan(1));
      final a = before[0], b = before[1];
      await repo.setPayableVendorMerge(store, last, a.name, b.name);
      final after = (await repo.payablesMonth(store, last)).where((i) => i.kind == 'vendor').toList();
      expect(after.length, before.length - 1);
      final merged = after.firstWhere((i) => i.name == b.name);
      expect(merged.amount, a.amount + b.amount);
      expect(merged.detail, contains('含 ${a.name}'));
      expect(mergedInto(b.name, await repo.payableVendorMerges(store), last), [a.name]);
      await expectLater(repo.setPayableVendorMerge(store, last, a.name, b.name), throwsException);
      await expectLater(repo.setPayableVendorMerge(store, last, b.name, b.name), throwsException);
      await repo.clearPayableVendorMerge(store, a.name);
      expect((await repo.payablesMonth(store, last)).where((i) => i.kind == 'vendor').length, before.length);
    });

    test('擋下來的訊息拿掉代碼', () {
      expect(friendlyError(Exception('message: PAYABLE_MERGE_PAID：「小郭佣金」3 月已經單獨勾了已匯款，請先取消勾選再合併,')),
          '「小郭佣金」3 月已經單獨勾了已匯款，請先取消勾選再合併');
    });
  });
}
