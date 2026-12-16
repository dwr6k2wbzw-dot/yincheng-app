// 早餐店、小吃店點單（ops 0274、0275）：草稿合併、選項規定、看板分格、找零、帶入營收的對應、示範版流程
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/pos.dart';

void main() {
  test('同一個品項、同樣選項和備註加在同一行', () {
    const a = PosDraftLine(itemId: 'egg', name: '蛋餅', unitPrice: 30, optionIds: ['x', 'y']);
    const b = PosDraftLine(itemId: 'egg', name: '蛋餅', unitPrice: 30, optionIds: ['y', 'x'], qty: 2);
    const c = PosDraftLine(itemId: 'egg', name: '蛋餅', unitPrice: 30, note: '不要醬');
    var l = addDraftLine(const [], a);
    l = addDraftLine(l, b);
    l = addDraftLine(l, c);
    expect(l.length, 2);
    expect(l.first.qty, 3);
    expect(draftTotal(l), 120);
    expect(draftCount(l), 4);
    expect(a.toJson(), {'item': 'egg', 'qty': 1, 'options': ['x', 'y']});
  });

  test('選項規定：必選、最多幾個', () {
    const ice = PosOptionGroup(id: 'i', name: '冰塊', min: 1, max: 1, options: [
      PosOption(id: 'a', groupId: 'i', name: '正常'),
      PosOption(id: 'b', groupId: 'i', name: '去冰'),
    ]);
    const add = PosOptionGroup(id: 'g', name: '加料', min: 0, max: 1, options: [
      PosOption(id: 'c', groupId: 'g', name: '加蛋'),
      PosOption(id: 'd', groupId: 'g', name: '加起司'),
    ]);
    expect(optionProblem([ice], {}), '「冰塊」要選');
    expect(optionProblem([ice, add], {'a', 'c', 'd'}), '「加料」最多選 1 個');
    expect(optionProblem([ice, add], {'b'}), isNull);
    expect(ice.ruleText, '必選 1 個');
    expect(add.ruleText, '可不選、最多 1 個');
  });

  test('找零與快捷金額', () {
    expect(cashQuickAmounts(75), [75, 100, 200, 500, 1000]);
    expect(cashQuickAmounts(120), [120, 200, 500, 1000]);
    expect(cashQuickAmounts(1200), [1200]);
    expect(changeFor(75, 500), 425);
    expect(changeFor(75, 50), isNull);
  });

  PosOrder o(String id, int n,
          {String status = 'open', String make = 'todo', String pay = 'unpaid', DateTime? day, int minsAgo = 0}) =>
      PosOrder(
          id: id,
          bizDate: day ?? DateTime(2026, 12, 16),
          number: n,
          status: status,
          makeStatus: make,
          payStatus: pay,
          total: 50,
          createdAt: DateTime(2026, 12, 16, 8).subtract(Duration(minutes: minsAgo)));

  test('看板分格：新單、製作中、待取餐、待收款（出餐沒收錢也在）、今天全部', () {
    final today = DateTime(2026, 12, 16);
    final list = [
      o('a', 1, status: 'pending'),
      o('b', 2, minsAgo: 5),
      o('c', 3, make: 'doing', minsAgo: 9),
      o('d', 4, make: 'done', pay: 'paid'),
      o('e', 5, make: 'served', minsAgo: -1),
      o('f', 6, status: 'closed', make: 'served', pay: 'paid'),
      o('g', 7, status: 'cancelled'),
      o('h', 9, make: 'doing', day: DateTime(2026, 12, 15), minsAgo: 900),
    ];
    List<int> ids(PosBoardTab t) => [for (final x in boardOrders(list, t, today)) x.number];
    expect(ids(PosBoardTab.fresh), [1]);
    expect(ids(PosBoardTab.making), [9, 3, 2], reason: '昨天沒做完的也在，先來的在前面');
    expect(ids(PosBoardTab.ready), [4]);
    expect(ids(PosBoardTab.unpaid), [9, 3, 2, 1, 5]);
    expect(ids(PosBoardTab.today), [7, 6, 5, 4, 3, 2, 1]);
    expect(list[4].servedUnpaid, isTrue);
    expect(list[4].editable, isFalse, reason: '出餐了不能改');
    expect(list[3].editable, isFalse, reason: '付款了不能改');
    expect(list[1].editable, isTrue);
    expect([for (final x in searchOrders(list, '5')) x.number], [5]);
  });

  test('誰的單', () {
    expect(PosOrder(id: 'x', bizDate: DateTime(2026), number: 1, dine: 'out', guestName: '王先生', total: 1, createdAt: DateTime(2026)).whoText,
        '外帶・王先生');
    expect(PosOrder(id: 'x', bizDate: DateTime(2026), number: 1, dine: 'out', source: 'phone', guestName: '李小姐', phoneTail: '1234', total: 1, createdAt: DateTime(2026))
            .whoText,
        '電話・李小姐 末碼 1234');
    expect(PosOrder(id: 'x', bizDate: DateTime(2026), number: 1, dine: 'in', tableName: 'A3', total: 1, createdAt: DateTime(2026)).whoText,
        '內用 A3');
  });

  test('帶入每日營收：收款方式、營收分類照名字對上', () {
    final s = PosDaySummary(
      date: DateTime(2026, 12, 16),
      byMethod: const {'cash': 300, 'mobile': 120, 'other': 10},
      byCategory: const [
        PosCategoryAmount(name: '飲料', amount: 130),
        PosCategoryAmount(name: '蛋餅', revenueLineId: 'food', amount: 200),
        PosCategoryAmount(name: '漢堡', amount: 100),
      ],
    );
    final r = posRevenueLines(s, const [
      RevenueLineRef('cash', '現金', 'cash'),
      RevenueLineRef('mobile', '行動支付', 'card'),
      RevenueLineRef('dl', '外送平台', 'delivery'),
    ], const [
      RevenueLineRef('drink', '飲料', 'drink'),
      RevenueLineRef('food', '餐點', 'food'),
    ]);
    expect(r.lines, {'cash': 310.0, 'mobile': 120.0, 'drink': 130.0, 'food': 300.0});
    expect(r.notes.single, contains('「漢堡」還沒設定算進哪個營收分類'));
  });

  test('改單：已送出的一行換回草稿（選項帶 id）', () {
    const l = PosOrderLine(id: 'l', itemId: 'egg', name: '蛋餅', unitPrice: 40, qty: 2, lineTotal: 80, options: [
      {'id': 'po-egg', 'group': '加料', 'name': '加蛋', 'price': 10}
    ]);
    final d = draftFromLine(l)!;
    expect(d.optionIds, ['po-egg']);
    expect(d.total, 80);
    expect(draftFromLine(const PosOrderLine(id: 'x', name: '刪掉的', unitPrice: 1, qty: 1, lineTotal: 1)), isNull);
  });

  test('示範版：點單、改單、收現金找零、出餐結案、當天彙總', () async {
    final repo = DemoRepository();
    const store = 'demo-pos';
    final menu = await repo.posMenu(store);
    expect(menu.items, isNotEmpty);
    final day = await repo.businessDate(store);
    final r = await repo.posCreateOrder(store, clientKey: 'k1', source: 'counter', dine: 'out', guestName: '阿明', lines: const [
      PosDraftLine(itemId: 'pi-ham', name: '火腿蛋餅', unitPrice: 0, qty: 2, optionIds: ['po-egg']),
      PosDraftLine(itemId: 'pi-tea', name: '紅茶', unitPrice: 0, optionIds: ['po-noice']),
    ]);
    var orders = await repo.posOrders(store, day);
    var x = orders.firstWhere((e) => e.id == r.id);
    expect(x.total, (40 + 10) * 2 + 20, reason: '伺服器算錢，不看 App 傳的價');
    expect(x.guestName, '阿明');
    // 必選沒選
    await expectLater(
        repo.posCreateOrder(store, clientKey: 'k2', source: 'counter', dine: 'out', lines: const [PosDraftLine(itemId: 'pi-tea', name: '紅茶', unitPrice: 0)]),
        throwsA(predicate((e) => '$e'.contains('冰塊'))));
    // 賣完
    await expectLater(
        repo.posCreateOrder(store, clientKey: 'k3', source: 'counter', dine: 'out', lines: const [PosDraftLine(itemId: 'pi-radish', name: '蘿蔔糕', unitPrice: 0)]),
        throwsA(predicate((e) => '$e'.contains('賣完'))));
    await repo.posEditOrder(r.id, const [PosDraftLine(itemId: 'pi-ham', name: '火腿蛋餅', unitPrice: 0, optionIds: ['po-egg'])]);
    orders = await repo.posOrders(store, day);
    x = orders.firstWhere((e) => e.id == r.id);
    expect(x.total, 50);
    expect(x.editedAt, isNotNull);
    await expectLater(repo.posPayOrder(r.id, 'cash', received: 40), throwsA(predicate((e) => '$e'.contains('比應收'))));
    await repo.posPayOrder(r.id, 'cash', received: 100);
    await expectLater(repo.posEditOrder(r.id, const [PosDraftLine(itemId: 'pi-ham', name: '', unitPrice: 0)]),
        throwsA(predicate((e) => '$e'.contains('已經收款'))));
    await repo.posMakeOrder(r.id, 'served');
    orders = await repo.posOrders(store, day);
    x = orders.firstWhere((e) => e.id == r.id);
    expect(x.status, 'closed', reason: '出餐又收錢就結案');
    expect(x.cashReceived, 100);
    final s = await repo.posDaySummary(store, day);
    expect(s.byMethod['cash'], greaterThanOrEqualTo(50));
  });

  test('再帶入一次：點單會寫的格子都算（退款後整天沒有刷卡，刷卡那格要歸零）', () {
    const pay = [RevenueLineRef('p1', '現金', 'cash'), RevenueLineRef('p2', '刷卡', 'card'), RevenueLineRef('p3', '外送平台', 'delivery')];
    const sale = [RevenueLineRef('s1', '餐點', 'food'), RevenueLineRef('s2', '飲料', 'drink'), RevenueLineRef('s3', '包場', 'other')];
    final ids = posManagedLineIds(const [PosCategory(id: 'c1', name: '飲料')], pay, sale);
    expect(ids, containsAll(['p1', 'p2', 'p3', 's1', 's2']));
    expect(ids, isNot(contains('s3')), reason: '點單對不到的格子不動');
  });

  test('分類停用：那一類的餐點不放進「其他」；沒分類、分類刪掉的才放', () {
    const m = PosMenu(categories: [
      PosCategory(id: 'c1', name: '蛋餅'),
      PosCategory(id: 'c2', name: '季節限定', active: false),
    ], items: [
      PosItem(id: 'a', categoryId: 'c2', name: '芒果冰', price: 80),
      PosItem(id: 'b', name: '小菜', price: 30),
      PosItem(id: 'c', categoryId: 'gone', name: '舊品項', price: 20),
    ]);
    expect(m.uncategorized.map((i) => i.id), ['b', 'c']);
    expect(m.itemsIn('c2'), isEmpty, reason: '停用的分類就算直接指定也不列');
  });

  test('只抓有變動的單：換進新的、留下還沒結束和今天的、舊的不蓋新的', () {
    final today = DateTime(2026, 12, 16);
    final t0 = DateTime.utc(2026, 12, 16, 1);
    PosOrder o(String id, {DateTime? day, String status = 'open', int total = 50, int min = 0}) => PosOrder(
        id: id, bizDate: day ?? today, number: 1, total: total, status: status,
        createdAt: DateTime(2026, 12, 16, 9, int.parse(id.substring(1))), updatedAt: t0.add(Duration(minutes: min)));
    final old = [o('o1'), o('o2'), o('o3', day: DateTime(2026, 12, 15))];
    expect(posDeltaSince(old), t0.subtract(const Duration(seconds: 10)));
    final merged = mergePosOrders(old, [
      o('o2', total: 80, min: 2),
      o('o4', min: 3),
      o('o1', total: 1, min: -1), // 比手上的舊：不換
      o('o3', day: DateTime(2026, 12, 15), status: 'closed', min: 4), // 昨天的單結束了：拿掉
    ], today);
    expect(merged.map((x) => x.id), ['o1', 'o2', 'o4']);
    expect(merged.firstWhere((x) => x.id == 'o2').total, 80);
    expect(merged.firstWhere((x) => x.id == 'o1').total, 50);
    expect(posDeltaSince(const []), isNull);
  });
}
