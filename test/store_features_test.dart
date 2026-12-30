import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/shift_marks.dart';
import 'package:yincheng_ops/data/store_features.dart';
import 'package:yincheng_ops/theme.dart';

Map<String, dynamic> _member(String name, dynamic features, {bool withKey = true}) => {
      'store_id': 's-$name',
      'role': 'owner',
      'display_name': '測試',
      'stores': {'name': name, if (withKey) 'store_features': features},
    };

void main() {
  tearDown(() {
    for (final n in ['隱城', '小城外', '新客戶的店']) {
      StoreFeatures.remember('s-$n', n, null);
      StoreFeatures.remember('t-$n', n, null);
    }
  });

  test('資料庫沒給開關：兩家店照以前寫死的內容，不認得的店全部關閉', () {
    for (final n in ['隱城', '小城外', '新客戶的店']) {
      StoreFeatures.remember('s-$n', n, null);
    }
    final yc = StoreFeatures.ofStore('s-隱城');
    expect([yc.schedule, yc.excelSynced, yc.vendorSlips, yc.paidByCategories], everyElement(isTrue));
    expect([yc.multiLineRevenue, yc.shiftCodes], everyElement(isFalse));
    expect(yc.logo, 'yincheng');
    expect(yc.showPartUnavailable, isTrue);
    final xc = StoreFeatures.ofStore('s-小城外');
    expect(xc.showPartUnavailable, isFalse);
    expect([xc.schedule, xc.excelSynced, xc.vendorSlips, xc.multiLineRevenue, xc.shiftCodes], everyElement(isTrue));
    expect(xc.paidByCategories, isFalse);
    expect(xc.logo, 'xcw');
    final other = StoreFeatures.ofStore('s-新客戶的店');
    expect(
        [other.schedule, other.excelSynced, other.vendorSlips, other.multiLineRevenue, other.shiftCodes, other.paidByCategories],
        everyElement(isFalse));
    expect(other.logo, isNull);
    expect(StoreFeatures.ofStore(null).schedule, isFalse);
  });

  test('讀到成員資格時用資料庫的開關，不看店名', () {
    Membership.fromRow(_member('新客戶的店', {
      'schedule': true,
      'excel_synced': false,
      'multi_line_revenue': true,
      'vendor_slips': false,
      'shift_codes': true,
      'paid_by_categories': false,
      'logo': 'xcw',
    }));
    final f = StoreFeatures.ofStore('s-新客戶的店');
    expect([f.schedule, f.multiLineRevenue, f.shiftCodes], everyElement(isTrue));
    expect([f.excelSynced, f.vendorSlips, f.paidByCategories], everyElement(isFalse));
    expect(storeLogo('s-新客戶的店'), 'assets/logos/xcw.png');

    // 資料庫把隱城的開關關掉 → 以資料庫為準，不會退回寫死的內容
    Membership.fromRow(_member('隱城', {'schedule': false, 'logo': null}));
    expect(StoreFeatures.ofStore('s-隱城').schedule, isFalse);
    expect(storeLogo('s-隱城'), isNull);
  });

  test('班表顯示兼職不能上：照資料庫的開關（ops 0183），資料庫還沒有這一欄＝不顯示', () {
    Membership.fromRow(_member('新客戶的店', {'schedule': true, 'show_part_unavailable': true}));
    expect(StoreFeatures.ofStore('s-新客戶的店').showPartUnavailable, isTrue);
    Membership.fromRow(_member('隱城', {'schedule': true}));
    expect(StoreFeatures.ofStore('s-隱城').showPartUnavailable, isFalse);
  });

  test('iCHEF 從哪一天起含咖啡（ops 0388）：照營業日，當天就算；資料庫還沒有這一欄、空白＝沒有含', () {
    final f = StoreFeatures.fromRow({'ichef_coffee_from': '2027-01-01'})!;
    expect([f.ichefHasCoffee(DateTime(2026, 12, 31, 23)), f.ichefHasCoffee(DateTime(2027)), f.ichefHasCoffee(DateTime(2027, 1, 2, 18))],
        [false, true, true]);
    for (final row in [<String, dynamic>{}, {'ichef_coffee_from': null}]) {
      expect(StoreFeatures.fromRow(row)!.ichefHasCoffee(DateTime(2030)), isFalse);
    }
    // 改「不記來客數」會整份重抄一次，不能漏掉
    StoreFeatures.remember('s1', '店', f);
    addTearDown(() => StoreFeatures.remember('s1', '店', null));
    StoreFeatures.setNoGuests('s1', true);
    expect(StoreFeatures.ofStore('s1').ichefHasCoffee(DateTime(2027)), isTrue);
  });

  test('PostgREST 回陣列也讀得到；空的、沒有這個欄位（資料庫還沒更新）照以前寫死的', () {
    Membership.fromRow(_member('新客戶的店', [
      {'schedule': true}
    ]));
    expect(StoreFeatures.ofStore('s-新客戶的店').schedule, isTrue);

    Membership.fromRow(_member('小城外', const []));
    expect(StoreFeatures.ofStore('s-小城外').multiLineRevenue, isTrue);
    Membership.fromRow(_member('小城外', null));
    expect(StoreFeatures.ofStore('s-小城外').shiftCodes, isTrue);
    final m = Membership.fromRow(_member('隱城', null, withKey: false));
    expect(m.storeName, '隱城');
    expect(StoreFeatures.ofStore('s-隱城').schedule, isTrue);
    expect(storeLogo('s-隱城'), 'assets/logos/yincheng.png');
  });

  test('班表記號、班別時數只看功能開關和資料庫的班別清單，不看店名', () {
    for (final n in ['隱城', '小城外', '新客戶的店']) {
      StoreFeatures.remember('s-$n', n, null);
    }
    final xcOpts = ShiftOptions([
      ShiftMarkOption.fromRow({'id': 'b', 'kind': 'code', 'mark': 'B', 'time_range': '17:00-00:30', 'sort_order': 10}),
      ShiftMarkOption.fromRow({'id': 'bh', 'kind': 'code', 'mark': 'BH', 'time_range': '17:00-01:30', 'sort_order': 20}),
      ShiftMarkOption.fromRow({'id': 'rbk', 'kind': 'code', 'mark': 'RBK', 'time_range': '16:00-23:00', 'sort_order': 30}),
      ShiftMarkOption.fromRow(
          {'id': 'old', 'kind': 'code', 'mark': 'BP', 'time_range': '19:00-00:30', 'sort_order': 40, 'hidden': true}),
      ShiftMarkOption.fromRow({'id': 'r1', 'kind': 'range', 'mark': '18:00-00:30', 'sort_order': 10}),
    ]);
    final ycOpts = ShiftOptions([
      ShiftMarkOption.fromRow({'id': 'r1', 'kind': 'range', 'mark': '18:00-00:30', 'sort_order': 10}),
    ]);

    // 小城外（班別代碼）：跟以前 App 內建的結果一樣
    expect(storeMarks('s-小城外', xcOpts), ['B', 'BH', 'RBK', '休', '指休', '特休', '病假', '事假']);
    expect(storeCodeHours('s-小城外', xcOpts), {'B': 7.5, 'BH': 8.5, 'RBK': 7.0, 'BP': 5.5});
    expect(storeCodeTimes('s-小城外', xcOpts)['BH'], '17:00-01:30');
    expect(storeRanges('s-小城外', xcOpts), ['18:00-00:30']);
    expect(hiddenCodes(xcOpts), {'BP'});

    // 隱城（V／O 記號、看天數）
    expect(storeMarks('s-隱城', ycOpts), ['V', 'O', '休', '指休', '特休', '病假', '事假']);
    expect(storeCodeHours('s-隱城', ycOpts), isNull);
    expect(storeRanges('s-隱城', ycOpts), ['18:00-00:30']);

    // 清單還沒讀到：不列班別、時數表是空的（不拿 App 內建的數字頂替）
    expect(storeMarks('s-小城外', null), ['休', '指休', '特休', '病假', '事假']);
    expect(storeCodeHours('s-小城外', null), isEmpty);
    expect(storeRanges('s-小城外', null), isEmpty);
    expect(storeMarks('s-隱城', null), ['V', 'O', '休', '指休', '特休', '病假', '事假']);

    // 新的店：沒開班別代碼＝V／O；開了＝照它自己的班別清單
    expect(storeMarks('s-新客戶的店', null), ['V', 'O', '休', '指休', '特休', '病假', '事假']);
    expect(storeCodeHours('s-新客戶的店', null), isNull);
    Membership.fromRow(_member('新客戶的店', {'shift_codes': true}));
    final opts = ShiftOptions([
      ShiftMarkOption.fromRow({'id': 'o1', 'kind': 'code', 'mark': 'A', 'time_range': '10:00-18:00', 'sort_order': 1}),
    ]);
    expect(storeMarks('s-新客戶的店', opts), ['A', '休', '指休', '特休', '病假', '事假']);
    expect(storeCodeHours('s-新客戶的店', opts), {'A': 8.0});

    // 資料庫把小城外的班別代碼關掉：改用 V／O、照天數
    Membership.fromRow(_member('小城外', {'shift_codes': false}));
    expect(storeCodeHours('s-小城外', xcOpts), isNull);
    expect(storeMarks('s-小城外', xcOpts).take(2), ['V', 'O']);
  });

  test('不認得的 logo 代號不顯示 logo', () {
    Membership.fromRow(_member('新客戶的店', {'logo': 'somebody-else'}));
    expect(storeLogo('s-新客戶的店'), isNull);
  });

  test('ops 0291：不同老闆的店可以同名，開關照店的 id 分開，不會拿到另一家的', () {
    Membership.fromRow(_member('新客戶的店', {'schedule': true, 'shift_codes': true, 'logo': 'xcw'}));
    Membership.fromRow({
      'store_id': 't-新客戶的店',
      'role': 'staff',
      'display_name': '測試',
      'stores': {'name': '新客戶的店', 'store_features': {'schedule': false, 'multi_line_revenue': true}},
    });
    final a = StoreFeatures.ofStore('s-新客戶的店');
    final b = StoreFeatures.ofStore('t-新客戶的店');
    expect([a.schedule, a.shiftCodes, a.multiLineRevenue], [true, true, false]);
    expect([b.schedule, b.shiftCodes, b.multiLineRevenue], [false, false, true]);
    expect(storeLogo('s-新客戶的店'), 'assets/logos/xcw.png');
    expect(storeLogo('t-新客戶的店'), isNull);
    expect(storeMarks('s-新客戶的店', null), ['休', '指休', '特休', '病假', '事假']);
    expect(storeMarks('t-新客戶的店', null), ['V', 'O', '休', '指休', '特休', '病假', '事假']);
  });
}
