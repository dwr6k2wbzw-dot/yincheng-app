import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/start_actions.dart';
import 'package:yincheng_ops/data/store_features.dart';

void main() {
  const store = '測試小館';
  Membership as(Role r) => Membership(storeId: 's1', storeName: store, role: r, displayName: 'x');
  List<String> ids(Role r) => [for (final a in startActionsFor(as(r))) a.id];

  setUp(() => StoreFeatures.remember('s1', store, const StoreFeatures(schedule: true)));
  tearDown(() => StoreFeatures.remember('s1', store, null));

  test('老闆、店長：營收、進貨、排班、打卡', () {
    expect(ids(Role.owner), ['revenue', 'purchases', 'schedule', 'attendance']);
    expect(ids(Role.manager), ['revenue', 'purchases', 'schedule', 'attendance']);
  });

  test('正職沒有打卡設定；兼職只有排班；調酒師看不到營收', () {
    expect(ids(Role.staff), ['revenue', 'purchases', 'schedule']);
    expect(ids(Role.parttime), ['schedule']);
    expect(ids(Role.bartender), ['purchases', 'schedule']);
  });

  test('沒開班表的店不列排班', () {
    StoreFeatures.remember('s1', store, const StoreFeatures());
    expect(ids(Role.owner), ['revenue', 'purchases', 'attendance']);
  });

  test('登記營收、記進貨切過去直接打開表單；排班只切分頁', () {
    final byId = {for (final a in startActionsFor(as(Role.owner))) a.id: a};
    expect(byId['revenue']!.open, 'revenue.new');
    expect(byId['purchases']!.open, 'purchases.new');
    expect(byId['schedule']!.open, isNull);
    expect(byId['schedule']!.desc, isNot(contains('一鍵')));
  });

  test('切分頁用的名稱跟主畫面的分頁一樣', () {
    for (final a in startActionsFor(as(Role.owner))) {
      if (a.tab != null) expect(const ['營收', '進貨', '班表'], contains(a.tab), reason: a.id);
    }
    expect(startActionsFor(as(Role.owner)).last.tab, isNull); // 打卡開另一個畫面
  });
}
