// 早餐店、小吃店點單（ops 0274、0278；老闆 2026-12-16 簡化）：按一下加、行內選項、看板分格、找零面額、示範版一鍵結帳與 3 步開店
import 'package:yincheng_ops/zg_now.dart';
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
    expect(ice.ruleText, '一定選一個');
    expect(add.ruleText, '可以不選、最多 1 個');
    expect(const PosOptionGroup(id: 'r', name: '要求', max: 4).ruleText, '可以加好幾個');
  });

  test('找零與快捷金額', () {
    expect(cashQuickAmounts(75), [75, 100, 500, 1000]);
    expect(cashQuickAmounts(120), [120, 200, 500, 1000]);
    expect(cashQuickAmounts(1200), [1200]);
    expect(cashNotes(75), [100, 500, 1000], reason: '櫃檯的面額鈕只放比應收多的，再加千元鈔；200 元鈔少用不列');
    expect(cashNotes(130), [200, 500, 1000], reason: '湊整百剛好 200 還是有');
    expect(cashNotes(450), [500, 1000]);
    expect(cashNotes(980), [1000]);
    expect(cashNotes(1200), isEmpty);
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

  test('出單分格：進行中（含掃碼要接的）、待收款（完成了沒收錢也在）、今天', () {
    final today = DateTime(2026, 12, 16);
    final list = [
      o('a', 1, status: 'pending'),
      o('b', 2, minsAgo: 5),
      o('c', 3, make: 'doing', minsAgo: 9),
      o('d', 4, make: 'done', pay: 'paid', minsAgo: -2),
      o('e', 5, make: 'served', minsAgo: -1),
      o('f', 6, status: 'closed', make: 'served', pay: 'paid'),
      o('g', 7, status: 'cancelled'),
      o('h', 9, make: 'doing', day: DateTime(2026, 12, 15), minsAgo: 900),
    ];
    List<int> ids(PosBoardTab t) => [for (final x in boardOrders(list, t, today)) x.number];
    expect(ids(PosBoardTab.active), [9, 3, 2, 1, 4], reason: '昨天沒做完的也在，先來的在前面');
    expect(ids(PosBoardTab.unpaid), [9, 3, 2, 1, 5]);
    expect(ids(PosBoardTab.today), [7, 6, 5, 4, 3, 2, 1]);
    expect([for (final x in pendingOrders(list)) x.number], [1]);
    expect(list[4].servedUnpaid, isTrue);
    expect(list[4].editable, isFalse, reason: '完成了不能改');
    expect(list[3].editable, isFalse, reason: '付款了不能改');
    expect(list[1].editable, isTrue);
    expect([for (final x in searchOrders(list, '5')) x.number], [5]);
  });

  test('按一下餐點：直接加、必選的先選好、再按同一樣 +1；行內選項會拆份', () {
    const ice = PosOptionGroup(id: 'gi', name: '冰量', min: 1, max: 1, options: [
      PosOption(id: 'normal', groupId: 'gi', name: '正常冰'),
      PosOption(id: 'less', groupId: 'gi', name: '少冰', sortOrder: 1),
      PosOption(id: 'hot', groupId: 'gi', name: '熱的', priceDelta: 5, sortOrder: 2),
    ]);
    const req = PosOptionGroup(id: 'gr', name: '要求', max: 4, options: [
      PosOption(id: 'nosauce', groupId: 'gr', name: '不要醬'),
      PosOption(id: 'cut', groupId: 'gr', name: '切開', sortOrder: 1),
    ]);
    const tea = PosItem(id: 'tea', name: '紅茶', price: 20, groupIds: ['gi']);
    const egg = PosItem(id: 'egg', name: '蛋餅', price: 30, groupIds: ['gr']);
    var r = tapAddLine(const [], tea, [ice]);
    expect(r.lines.single.optionNames, ['正常冰']);
    r = tapAddLine(r.lines, egg, [req]);
    r = tapAddLine(r.lines, egg, [req]);
    expect([for (final l in r.lines) '${l.name}×${l.qty}'], ['紅茶×1', '蛋餅×2']);
    expect(r.index, 1);
    // 兩份蛋餅，一份不要醬：拆開，不會兩份都不要醬
    r = toggleLineOption(r.lines, 1, egg, [req], req, req.options.first);
    expect([for (final l in r.lines) '${l.name}${l.optionText}×${l.qty}'], ['紅茶正常冰×1', '蛋餅×1', '蛋餅不要醬×1']);
    expect(r.index, 2);
    // 紅茶改熱的：換掉正常冰、價錢加 5
    r = toggleLineOption(r.lines, 0, tea, [ice], ice, ice.options[2]);
    expect(r.lines[0].optionNames, ['熱的']);
    expect(r.lines[0].unitPrice, 25);
    // 一定選一個的不能拿到沒有
    final again = toggleLineOption(r.lines, 0, tea, [ice], ice, ice.options[2]);
    expect(again.lines[0].optionNames, ['熱的']);
    expect(draftTotal(r.lines), 25 + 30 + 30);
  });

  test('購物車存起來再拿回來（接電話、切頁不會不見）', () {
    const l = PosDraftLine(itemId: 'egg', name: '蛋餅', unitPrice: 40, qty: 2, optionIds: ['x'], optionNames: ['加蛋'], note: '切開');
    final back = PosDraftLine.fromSaved(l.toSaved())!;
    expect(back.sameAs(l), isTrue);
    expect(back.qty, 2);
    expect(back.optionNames, ['加蛋']);
    expect(PosDraftLine.fromSaved({'item': 1}), isNull);
  });

  test('常用：只列標了常用、還在賣的，照分類順序', () {
    const m = PosMenu(categories: [
      PosCategory(id: 'd', name: '飲料', sortOrder: 2),
      PosCategory(id: 'e', name: '蛋餅', sortOrder: 1),
      PosCategory(id: 'x', name: '停用', sortOrder: 0, active: false),
    ], items: [
      PosItem(id: 'tea', categoryId: 'd', name: '紅茶', price: 20, featured: true),
      PosItem(id: 'egg', categoryId: 'e', name: '蛋餅', price: 30, featured: true),
      PosItem(id: 'ham', categoryId: 'e', name: '火腿蛋餅', price: 40),
      PosItem(id: 'old', categoryId: 'e', name: '舊的', price: 40, featured: true, active: false),
      PosItem(id: 'off', categoryId: 'x', name: '停用類', price: 40, featured: true),
    ]);
    expect(m.featuredItems.map((i) => i.id), ['egg', 'tea']);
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
    // 一鍵結帳：建單＋收錢；同一個代號再按一次不會多一張
    final c1 = await repo.posCheckout(store, clientKey: 'one', dine: 'out', pay: 'cash', received: 100,
        lines: const [PosDraftLine(itemId: 'pi-egg', name: '原味蛋餅', unitPrice: 0)]);
    final c2 = await repo.posCheckout(store, clientKey: 'one', dine: 'out', pay: 'cash', received: 100,
        lines: const [PosDraftLine(itemId: 'pi-egg', name: '原味蛋餅', unitPrice: 0)]);
    expect(c2.id, c1.id);
    orders = await repo.posOrders(store, day);
    expect(orders.where((e) => e.clientKey == 'one').single.isPaid, isTrue);
    // 收的錢不夠：整張不成立
    await expectLater(
        repo.posCheckout(store, clientKey: 'two', dine: 'out', pay: 'cash', received: 10,
            lines: const [PosDraftLine(itemId: 'pi-egg', name: '原味蛋餅', unitPrice: 0)]),
        throwsA(predicate((e) => '$e'.contains('比應收'))));
    orders = await repo.posOrders(store, day);
    expect(orders.where((e) => e.clientKey == 'two'), isEmpty);
  });

  test('一次加桌子：跳過已經有的、一次最多 30 張', () {
    expect(posTableBatch('A', 1, 4, ['A2', ' A3 ']), ['A1', 'A4']);
    expect(posTableBatch('外', 1, 2, const []), ['外1', '外2']);
    expect(posTableBatch('A', 5, 4, const []), isEmpty);
    expect(posTableBatch('A', 1, 31, const []), isEmpty);
    expect(posTableBatch('A', 1, 30, const []).length, 30);
  });

  test('點餐網址：桌子的 QR 帶桌子代號，外帶網址不帶', () {
    final out = posOrderUrl('abc');
    expect(out, endsWith('order/?k=abc'));
    expect(posOrderUrl('abc', tableKey: 't1'), endsWith('order/?k=abc&t=t1'));
  });

  test('示範版：桌子新增、改名、桌名重複擋下', () async {
    final repo = DemoRepository();
    const store = 'demo-pos-tables';
    await repo.savePosTable(store, name: 'A1', sortOrder: 0);
    await repo.savePosTable(store, name: 'A2', sortOrder: 1);
    var t = await repo.posTables(store);
    expect(t.map((e) => e.name), ['A1', 'A2']);
    expect(t.first.tableKey, isNotEmpty);
    final key = t.first.tableKey;
    await repo.savePosTable(store, id: t.first.id, name: '窗邊1', sortOrder: 0, active: true);
    t = await repo.posTables(store);
    expect(t.first.name, '窗邊1');
    expect(t.first.tableKey, key, reason: '改桌名 QR 不用重印');
    expect(() => repo.savePosTable(store, name: 'A2', sortOrder: 2), throwsA(anything));
  });

  test('示範版：自己開的早餐店菜單、點單都是空的（不會冒出範例單）', () async {
    final repo = DemoRepository();
    await repo.signupCreateStore('測試早餐店', '示範老闆', kind: 'other');
    expect((await repo.posMenu('demo-new')).items, isEmpty);
    expect(await repo.posOrders('demo-new', zgNow()), isEmpty);
    expect(await repo.posOrdersChanged('demo-new', DateTime(2000)), isEmpty);
  });

  test('存著的購物車照現在的菜單重算（改價、停賣、選項不見）', () async {
    final repo = DemoRepository();
    const store = 'demo-reprice';
    final m = await repo.posMenu(store);
    final egg = m.items.firstWhere((i) => i.id == 'pi-egg');
    final saved = [
      PosDraftLine(itemId: egg.id, name: egg.name, unitPrice: 1, qty: 2, optionIds: const ['nope']),
      const PosDraftLine(itemId: 'gone', name: '已經刪掉', unitPrice: 50),
    ];
    final r = repriceDraft(saved, m);
    expect(r.length, 1);
    expect(r.single.unitPrice, egg.price);
    expect(r.single.qty, 2);
    expect(r.single.optionIds, isEmpty);
  });

  test('示範版：3 步開店（範本、一頁改價、收錢習慣）', () async {
    final repo = DemoRepository();
    const store = 'demo-setup';
    await expectLater(repo.posMenuTemplate(store, 'western'), throwsA(predicate((e) => '$e'.contains('已經有餐點'))),
        reason: '有菜單的店不能套');
    await repo.posMenuQuickSave(store, [
      {'id': 'pi-egg', 'price': 35, 'featured': false},
      {'id': 'pi-corn', 'active': false},
    ]);
    var m = await repo.posMenu(store);
    expect(m.items.firstWhere((i) => i.id == 'pi-egg').price, 35);
    expect(m.items.firstWhere((i) => i.id == 'pi-corn').active, isFalse);
    await expectLater(repo.setPosCounter(store, {'pay_methods': ['mobile']}), throwsA(predicate((e) => '$e'.contains('現金'))));
    await repo.setPosCounter(store, {'pay_first': false, 'swipe_pay': true, 'pay_methods': ['card', 'cash'], 'default_dine': 'in'});
    m = await repo.posMenu(store);
    expect(m.settings.payFirst, isFalse);
    expect(m.settings.swipePay, isTrue);
    expect(m.settings.payMethods, ['cash', 'card']);
    expect(m.settings.defaultDine, 'in');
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

  group('GPT 第二輪實測（2026-12-16）', () {
    final day = DateTime(2026, 12, 16);
    PosOrder o(String id,
            {int n = 1,
            String status = 'open',
            String pay = 'unpaid',
            String make = 'todo',
            DateTime? at,
            DateTime? pickup,
            String? parent,
            int total = 50}) =>
        PosOrder(
            id: id,
            bizDate: day,
            number: n,
            status: status,
            payStatus: pay,
            makeStatus: make,
            total: total,
            parentId: parent,
            pickupAt: pickup,
            createdAt: at ?? DateTime(2026, 12, 16, 7));

    test('已取消的不寫還沒收錢；退款寫已退款', () {
      expect(o('a', status: 'cancelled').payText, '已取消・不用收');
      expect(o('a', status: 'cancelled', pay: 'refunded').payText, '已退款');
      expect(o('a', make: 'served').payText, '已完成、還沒收錢');
      expect(o('a').payText, '還沒收錢');
    });

    test('出單照取餐時間排：預訂 07:30 來拿的排在 07:10 下的單前面、07:40 的後面', () {
      final list = boardOrders([
        o('late', at: DateTime(2026, 12, 16, 7, 40)),
        o('book', at: DateTime(2026, 12, 16, 7, 0), pickup: DateTime(2026, 12, 16, 7, 30)),
        o('early', at: DateTime(2026, 12, 16, 7, 10)),
      ], PosBoardTab.active, day);
      expect(list.map((x) => x.id), ['early', 'book', 'late']);
    });

    test('幾分鐘後來拿：對齊到 5 分鐘；顯示「09:15 取」', () {
      expect(posPickupAfter(_tw(16, 9, 2), 10), _tw(16, 9, 15));
      expect(posPickupAfter(_tw(16, 9, 5), 10), _tw(16, 9, 15));
      expect(posPickupText(_tw(16, 9, 5), now: _tw(16, 9)), '09:05 取');
    });

    test('今日收了多少：只算今天、已收的（退款不算）；追加單取消的不列', () {
      final all = [
        o('a', pay: 'paid', total: 30),
        o('b', pay: 'refunded', status: 'cancelled', total: 59),
        o('c', total: 40),
        PosOrder(id: 'y', bizDate: DateTime(2026, 12, 15), number: 9, payStatus: 'paid', total: 100, createdAt: DateTime(2026, 12, 15)),
      ];
      expect(todayPaidTotal(all, day), 30);
      final adds = addOnsOf([
        o('p'),
        o('x1', n: 3, parent: 'p'),
        o('x2', n: 2, parent: 'p', pay: 'paid'),
        o('x3', n: 4, parent: 'p', status: 'cancelled'),
      ], 'p');
      expect(adds.map((x) => x.number), [2, 3]);
    });

    test('「常用」照拖曳排的順序；沒排過的接在後面', () {
      const m = PosMenu(categories: [
        PosCategory(id: 'c1', name: '蛋餅', sortOrder: 0),
        PosCategory(id: 'c2', name: '飲料', sortOrder: 1),
      ], items: [
        PosItem(id: 'egg', categoryId: 'c1', name: '蛋餅', price: 30, featured: true),
        PosItem(id: 'tea', categoryId: 'c2', name: '紅茶', price: 20, featured: true, featuredSort: 1),
        PosItem(id: 'ham', categoryId: 'c1', name: '火腿', price: 40, sortOrder: 1, featured: true),
      ]);
      expect(m.featuredItems.map((i) => i.id), ['tea', 'egg', 'ham']);
    });

    test('示範版：存常用順序、電話預訂帶取餐時間', () async {
      final repo = DemoRepository();
      const store = 'demo-gpt2';
      final m = await repo.posMenu(store);
      final ids = [for (final i in m.featuredItems) i.id].reversed.toList();
      await repo.savePosFeaturedOrder(store, ids);
      expect([for (final i in (await repo.posMenu(store)).featuredItems) i.id], ids);
      final at = zgNow().add(const Duration(minutes: 15));
      final r = await repo.posCheckout(store,
          clientKey: 'book1',
          dine: 'out',
          source: 'phone',
          phoneTail: '7788',
          pickupAt: at,
          lines: const [PosDraftLine(itemId: 'pi-egg', name: '原味蛋餅', unitPrice: 30)]);
      final made = (await repo.posOrders(store, zgNow())).firstWhere((x) => x.id == r.id);
      expect(made.pickupAt, at);
      expect(made.isUnpaid, isTrue);
      expect(
          () => repo.posCheckout(store,
              clientKey: 'book2',
              dine: 'out',
              pickupAt: zgNow().subtract(const Duration(hours: 1)),
              lines: const [PosDraftLine(itemId: 'pi-egg', name: '原味蛋餅', unitPrice: 30)]),
          throwsA(predicate((e) => '$e'.contains('取餐時間'))));
    });
  });

  group('GPT 第三輪實測（2026-12-17）', () {
    final day = DateTime(2026, 12, 17);
    PosOrder o(String id, int n, {DateTime? at, DateTime? pickup, String? parent}) => PosOrder(
        id: id, bizDate: day, number: n, total: 30, parentId: parent, pickupAt: pickup,
        createdAt: at ?? DateTime(2026, 12, 17, 7, n));

    test('追加單排在原單正下方（就算是後來才加的）', () {
      final list = boardOrders([
        o('a1', 1, at: DateTime(2026, 12, 17, 7, 0)),
        o('book', 3, at: DateTime(2026, 12, 17, 7, 5), pickup: DateTime(2026, 12, 17, 7, 30)),
        o('a2', 2, at: DateTime(2026, 12, 17, 7, 10)),
        o('add', 4, at: DateTime(2026, 12, 17, 7, 12), pickup: DateTime(2026, 12, 17, 7, 30), parent: 'book'),
        o('late', 5, at: DateTime(2026, 12, 17, 7, 40)),
      ], PosBoardTab.active, day);
      expect(list.map((x) => x.number), [1, 2, 3, 4, 5]);
    });

    test('收款那一項照店家有開的方式寫', () {
      expect(posPayMenuText(const ['cash', 'mobile']), '收款（找零、行動支付）');
      expect(posPayMenuText(const ['cash']), '收款（找零）');
      expect(posPayMenuText(const ['cash', 'mobile', 'card']), '收款（找零、行動支付、刷卡）');
    });
  });

  test('一定選滿的組：再按別的換掉先選的（Codex P2）', () {
    const opts = [
      PosOption(id: 'a', groupId: 'g', name: '肉鬆'),
      PosOption(id: 'b', groupId: 'g', name: '起司'),
      PosOption(id: 'c', groupId: 'g', name: '玉米'),
    ];
    const g = PosOptionGroup(id: 'g', name: '兩種料', min: 2, max: 2, options: opts);
    const it = PosItem(id: 'i', name: '飯糰', price: 50, groupIds: ['g']);
    final start = tapAddLine(const [], it, const [g]);
    expect(start.lines.single.optionIds, ['a', 'b']);
    final r = toggleLineOption(start.lines, 0, it, const [g], g, opts[2]);
    expect(r.lines.single.optionIds, ['b', 'c']);
  });

  test('全螢幕的看單（老闆 2026-12-22 平板取代出單機）：一排幾張照螢幕寬度，這台調過照調的；字跟著單子的寬度放大', () {
    expect(posRailCols(1180, null), 3, reason: '橫放的平板一排 3 張');
    expect(posRailCols(1024, null), 3);
    expect(posRailCols(1366, null), 4, reason: '大平板橫放一排 4 張');
    expect(posRailCols(820, null), 2, reason: '直放的平板一排 2 張');
    expect(posRailCols(744, null), 2, reason: '小平板直放也是 2 張');
    expect(posRailCols(640, null), 1);
    expect(posRailCols(1180, 2), 2, reason: '調過字大一點');
    expect(posRailCols(1180, 9), 5, reason: '「字小一點」最多一排 5 張、一張至少 200 寬（第 5 批 E-30）');
    expect(posRailCols(1024, 9), 5);
    expect(posRailCols(820, 9), 4, reason: '直放的平板');
    expect(posRailCols(820, 0), 1);
    expect(posRailMost(1600), 5);
    expect(posTicketScale(360), 1);
    expect(posTicketScale(572), closeTo(1.59, 0.01), reason: '一排 2 張：字約 1.6 倍');
    expect(posTicketScale(200), 0.6);
    expect(posTicketScale(2000), 2);
    expect(posFullKey('abc'), 'pos_full_abc');
  });

  group('看單、銷售分析（第 5 批）', () {
    PosOrder o(int n, {int items = 1, String? note, String status = 'open', String make = 'todo', String pay = 'unpaid'}) => PosOrder(
          id: '$n', bizDate: DateTime(2026, 12, 24), number: n, total: 80, createdAt: DateTime(2026, 12, 24, 10), status: status, makeStatus: make,
          payStatus: pay, payMethod: pay == 'paid' ? 'cash' : null, cashReceived: pay == 'paid' ? 100 : null, paidBy: pay == 'paid' ? 'u1' : null,
          paidAt: pay == 'paid' ? DateTime(2026, 12, 24, 10) : null, paidBizDate: pay == 'paid' ? DateTime(2026, 12, 24) : null, note: note,
          lines: [for (var i = 0; i < items; i++) PosOrderLine(id: '$n-$i', name: '餐點$i', unitPrice: 40, qty: 1, lineTotal: 40)],
        );

    test('短的單上下疊，先後順序不變；放不下就換下一欄（E-30）', () {
      expect(posStack([3, 3, 3, 9, 2, 2], 7, (x) => x.toDouble(), gap: 1), [[3, 3], [3], [9], [2, 2]]);
      expect(posStack(<int>[], 7, (x) => x.toDouble()), isEmpty);
      expect(posStack([20], 7, (x) => x.toDouble()), [[20]], reason: '比整欄還高：自己一欄，裡面捲');
    });
    test('只差一點放不下第二張：字縮一點就多疊一層；差很多、本來就放得下的不縮', () {
      (double, List<List<int>>) fit(int n, double room, {double scale = 1}) =>
          posFit([for (var i = 1; i <= n; i++) i], cols: 3, height: room, scale: scale, heightOf: (_, s) => 10 * s, gap: 0);
      void same((double, List<List<int>>) got, double scale, List<List<int>> rail, [String? why]) {
        expect(got.$1, scale, reason: why);
        expect(got.$2, rail, reason: why);
      }

      same(fit(6, 19.5), 0.94, [[1, 2], [3, 4], [5, 6]]);
      same(fit(4, 19.5), 0.94, [[1, 2], [3, 4]], '縮一點就全部看得到');
      same(fit(3, 19.5), 1, [[1], [2], [3]], '本來就看得到全部');
      same(fit(6, 12), 1, [[1], [2], [3], [4], [5], [6]], '縮到最小也疊不上去');
      expect(fit(40, 20).$1, 1.0, reason: '已經疊兩張了，縮了也沒有多看一半');
      expect(fit(6, 11.5, scale: 0.6).$1, 0.6, reason: '已經是最小的字');
    });
    test('估單子多高：東西越多、有備註、字越大越高', () {
      double h(PosOrder x, {double s = 1, double w = 360}) => posTicketHeight(x, s, w, rows: [for (final l in x.lines) (l.name, l.optionText)]);
      expect(h(o(1, items: 5)), greaterThan(h(o(1))));
      expect(h(o(1, note: '不要蔥，醬多一點')), greaterThan(h(o(1))));
      expect(h(o(1), s: 1.6, w: 572), greaterThan(h(o(1))));
      expect(posTicketHeight(o(1), 1, 360, rows: const [('餐點0', '')], money: false), lessThan(h(o(1))), reason: '廚房那台沒有金額');
    });
    test('每個小時從換日時間排起，半夜排在晚上後面；中間沒單的也列（E-35）', () {
      expect(posHourOrder([0, 1, 18, 20], 6 * 60), [18, 19, 20, 21, 22, 23, 0, 1]);
      expect(posHourOrder([6, 7, 9], 3 * 60), [6, 7, 8, 9]);
      expect(posHourOrder([5], 5 * 60), [5]);
      expect(posHourOrder(const [], 0), isEmpty);
    });
    test('收現按錯：退回待收款，收款的東西都清掉（E-31）', () {
      final u = o(7, status: 'closed', make: 'served', pay: 'paid').asUnpaid(make: 'todo');
      expect([u.status, u.makeStatus, u.payStatus, u.payMethod, u.cashReceived, u.paidBy, u.paidAt, u.paidBizDate],
          ['open', 'todo', 'unpaid', null, null, null, null, null]);
      expect([u.id, u.number, u.total, u.lines.length], ['7', 7, 80, 1]);
    });
  });

  test('取餐時間不是今天的寫「明天」（GPT 第四輪 P1-4）；手機時區不是台北也寫台北時間（GPT CR-POS-26）', () {
    final now = _tw(17, 11, 31);
    expect(posPickupText(_tw(17, 11, 50), now: now), '11:50 取');
    expect(posPickupText(_tw(18, 8, 45), now: now), '明天 08:45 取');
    expect(posPickupText(_tw(20, 8, 45), now: now), '12/20 08:45 取');
    // 自己選幾點：台北時間；已經過了＝明天
    expect(posPickupClock(now, 18, 30), _tw(17, 18, 30));
    expect(posPickupClock(now, 8, 45), _tw(18, 8, 45));
    expect(posPickupClock(now, 11, 28), _tw(17, 11, 28)); // 剛過 3 分鐘：還是今天
  });

  test('4 選 3：先取消再選，每一種組合都選得到；沒選夠說是哪一樣（GPT CR-POS-30）', () {
    const opts = [
      PosOption(id: 'a', groupId: 'g', name: '肉鬆'),
      PosOption(id: 'b', groupId: 'g', name: '起司'),
      PosOption(id: 'c', groupId: 'g', name: '玉米'),
      PosOption(id: 'd', groupId: 'g', name: '鮪魚'),
    ];
    const g = PosOptionGroup(id: 'g', name: '三種料', min: 3, max: 3, options: opts);
    const it = PosItem(id: 'i', name: '飯糰', price: 50, groupIds: ['g']);
    const menu = PosMenu(items: [it], groups: [g]);
    var r = tapAddLine(const [], it, const [g]);
    expect(r.lines.single.optionIds, ['a', 'b', 'c']);
    expect(draftOptionProblem(r.lines, menu), isNull);
    r = toggleLineOption(r.lines, 0, it, const [g], g, opts[2]); // 取消玉米
    expect(r.lines.single.optionIds, ['a', 'b']);
    expect(draftOptionProblem(r.lines, menu), (index: 0, text: '飯糰：「三種料」要選 3 個'));
    r = toggleLineOption(r.lines, 0, it, const [g], g, opts[3]); // 加鮪魚
    expect(r.lines.single.optionIds, ['a', 'b', 'd']);
    expect(draftOptionProblem(r.lines, menu), isNull);
  });

  test('第一次送就被資料庫擋下（只能看、沒有權限）：不鎖購物車；重送時照舊不能確定的才鎖（GPT CR-POS-25）', () {
    const ro = 'PostgrestException(message: READONLY：試用已經結束, code: 42501, details: Forbidden, hint: null)';
    expect(posCheckoutRejected(ro), isTrue);
    expect(posCheckoutRejected(ro, retry: true), isFalse);
    expect(posCheckoutRejected('PostgrestException(message: x, code: PGRST003, details: , hint: null)'), isFalse);
    expect(posCheckoutRejected('PostgrestException(message: bad gateway, code: 502, details: , hint: null)'), isFalse);
  });
}

/// 2026 年 12 月某天的台北時間（真實時間點）
DateTime _tw(int d, int h, [int m = 0]) => DateTime.utc(2026, 12, d, h - 8, m);
