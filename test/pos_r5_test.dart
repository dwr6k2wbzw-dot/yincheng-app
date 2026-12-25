// 點單第五輪（ops 0285；老闆 2026-12-17）：銷售分析、套餐連動、做成套餐、餐點照片網址、叫號螢幕網址
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart' show bizToday;
import 'package:yincheng_ops/data/pos.dart';

PosOrder _o(int n, int total, List<PosOrderLine> lines,
        {String pay = 'paid',
        String status = 'closed',
        DateTime? at,
        DateTime? day}) =>
    PosOrder(
      id: 'o$n',
      bizDate: day ?? DateTime(2026, 12, 17),
      number: n,
      total: total,
      payStatus: pay,
      status: status,
      createdAt: at ?? DateTime(2026, 12, 17, 7, 30),
      lines: lines,
    );

PosOrderLine _l(String item, String name, int qty, int total,
        [List<Map<String, dynamic>> opts = const []]) =>
    PosOrderLine(
        id: '$item-$qty',
        itemId: item,
        name: name,
        unitPrice: total ~/ qty,
        qty: qty,
        lineTotal: total,
        options: opts);

void main() {
  test('銷售分析：只算收到錢的，套餐裡的飲料另外算份數，選項排行不重複算套餐飲料', () {
    final orders = [
      _o(1, 95, [
        _l('combo', '漢堡套餐', 1, 95, [
          {'group': '套餐飲料', 'name': '奶茶', 'price': 10, 'item': 'milk'}
        ])
      ]),
      _o(
          2,
          150,
          [
            _l('burger', '漢堡', 2, 150, [
              {'group': '加料', 'name': '加蛋', 'price': 15}
            ])
          ],
          at: DateTime.utc(2026, 12, 17, 0, 5)), // 台北 08:05
      _o(3, 30, [_l('milk', '奶茶', 1, 30)], at: DateTime.utc(2026, 12, 17, 0, 40)),
      _o(4, 20, [_l('tea', '紅茶', 1, 20)], pay: 'refunded', status: 'cancelled'),
      _o(5, 60, [_l('burger', '漢堡', 1, 60)], pay: 'unpaid', status: 'open'),
      _o(6, 60, [_l('burger', '漢堡', 1, 60)], day: DateTime(2026, 12, 1)),
    ];
    final r = posSalesReportFrom(
        orders, DateTime(2026, 12, 17), DateTime(2026, 12, 17));
    expect(r.orders, 3);
    expect(r.amount, 275);
    expect(r.average, 92);
    expect([
      for (final i in r.items) '${i.name}:${i.qty}/${i.comboQty}/${i.amount}'
    ], [
      '漢堡:2/0/150',
      '奶茶:1/1/30',
      '漢堡套餐:1/0/95'
    ]);
    expect([for (final o in r.options) '${o.group}/${o.name}/${o.qty}'],
        ['加料/加蛋/2']);
    expect(r.busiest?.hour, 8);
    expect(r.busiest?.orders, 2);
    final month = posSalesReportFrom(
        orders, DateTime(2026, 12, 1), DateTime(2026, 12, 17));
    expect(month.orders, 4);
  });

  test('銷售分析的 JSON（資料庫回的）讀得出來', () {
    final r =
        PosSalesReport.fromJson(DateTime(2026, 12, 1), DateTime(2026, 12, 17), {
      'orders': 2,
      'amount': 180,
      'qty': 3,
      'items': [
        {'item': 'a', 'name': '漢堡套餐', 'qty': 2, 'combo_qty': 0, 'amount': 180},
        {'item': 'b', 'name': '奶茶', 'qty': 0, 'combo_qty': 1, 'amount': 0},
      ],
      'options': [
        {'group': '加料', 'name': '加蛋', 'qty': 2}
      ],
      'hours': [
        {'hour': 9, 'orders': 1, 'amount': 90},
        {'hour': 7, 'orders': 1, 'amount': 90},
      ],
    });
    expect(r.items.last.totalQty, 1);
    expect([for (final h in r.hours) h.hour], [7, 9]);
    expect(r.isEmpty, false);
  });

  test('銷售分析的範圍：今天、近 7 天、本月', () {
    final t = DateTime(2026, 12, 17, 9);
    expect(posSalesRange(PosSalesRange.today, t),
        (DateTime(2026, 12, 17), DateTime(2026, 12, 17)));
    expect(posSalesRange(PosSalesRange.week, t),
        (DateTime(2026, 12, 11), DateTime(2026, 12, 17)));
    expect(posSalesRange(PosSalesRange.month, t),
        (DateTime(2026, 12, 1), DateTime(2026, 12, 17)));
  });

  test('套餐連動：飲料賣完、停用、整類下架，櫃檯的套餐選項就當作沒了', () {
    PosMenu menu({bool sold = false, bool active = true, bool catOn = true}) =>
        PosMenu(
          categories: [PosCategory(id: 'd', name: '飲料', active: catOn)],
          items: [
            const PosItem(
                id: 'combo', name: '漢堡套餐', price: 85, groupIds: ['g']),
            const PosItem(id: 'tea', categoryId: 'd', name: '紅茶', price: 20),
            PosItem(
                id: 'milk',
                categoryId: 'd',
                name: '奶茶',
                price: 30,
                soldOut: sold,
                active: active),
          ],
          groups: const [
            PosOptionGroup(id: 'g', name: '套餐飲料', min: 1, max: 1, options: [
              PosOption(id: 'o1', groupId: 'g', name: '紅茶', itemId: 'tea'),
              PosOption(
                  id: 'o2',
                  groupId: 'g',
                  name: '奶茶',
                  priceDelta: 10,
                  itemId: 'milk'),
            ])
          ],
        );
    String outs(PosMenu m) => [
          for (final o in m.groupsOf(m.items.first).first.options)
            if (o.soldOut) o.name
        ].join(',');
    expect(outs(menu()), '');
    expect(outs(menu(sold: true)), '奶茶');
    expect(outs(menu(active: false)), '奶茶');
    expect(outs(menu(catOn: false)), '紅茶,奶茶');
    // 按一下套餐：必選的先選第一個還有的（奶茶沒了照樣選紅茶）
    final m = menu(sold: true);
    final r = tapAddLine(const [], m.items.first, m.groupsOf(m.items.first));
    expect(r.lines.single.optionIds, ['o1']);
    // 選項本身的設定沒被改到（菜單頁看到的還是有貨）
    expect(m.groups.first.options.last.soldOut, false);
  });

  test('做成套餐：加價照單點價差、同名群組加數字、一樣的群組沿用', () {
    const tea = PosItem(id: 'tea', name: '紅茶', price: 20),
        milk = PosItem(id: 'milk', name: '奶茶', price: 30);
    final d = posComboDeltas([milk, tea]);
    expect(d, {'milk': 10, 'tea': 0});
    expect(posComboGroupName(const []), '套餐飲料');
    expect(
        posComboGroupName(const [
          PosOptionGroup(id: 'a', name: '套餐飲料'),
          PosOptionGroup(id: 'b', name: '套餐飲料 2')
        ]),
        '套餐飲料 3');
    const options = [
      PosOption(id: 'o1', groupId: 'g', name: '紅茶', itemId: 'tea'),
      PosOption(
          id: 'o2', groupId: 'g', name: '奶茶', priceDelta: 10, itemId: 'milk'),
    ];
    const g = PosOptionGroup(id: 'g', name: '套餐飲料', min: 1, max: 1, options: options, kind: 'ask');
    expect(posComboSameGroup(const [g], d)?.id, 'g');
    const old = PosOptionGroup(id: 'old', name: '套餐飲料', min: 1, max: 1, options: options);
    expect(posComboSameGroup(const [old], d), isNull, reason: '不會問的那種不沿用：新套餐又會忘了問（Codex P2）');
    expect(posComboSameGroup(const [old, g], d)?.id, 'g');
    expect(posComboSameGroup(const [g], {'tea': 0}), isNull);
    expect(posComboSameGroup(const [g], {'tea': 0, 'milk': 5}), isNull);
  });

  test('照片網址：只收自己店資料夾的 item 檔名；示範版是 data URL', () {
    const id = '0f1e2d3c-4b5a-6978-8a9b-0c1d2e3f4a5b';
    expect(posImageUrl('$id/item-abc123.jpg'),
        endsWith('/storage/v1/object/public/pos-images/$id/item-abc123.jpg'));
    expect(posImageUrl('https://evil.example/x.jpg'), isNull);
    expect(posImageUrl('$id/logo-abc123.jpg'), isNull);
    expect(posImageUrl(null), isNull);
    expect(posImageUrl('data:image/jpeg;base64,AAAA'),
        'data:image/jpeg;base64,AAAA');
  });

  test('叫號螢幕網址帶店家代號', () {
    expect(posCallUrl('abc 1'), endsWith('call/?k=abc+1'));
  });

  test('示範版：套餐選項連到飲料，下單時記下連到哪樣、飲料賣完擋下', () async {
    final repo = DemoRepository();
    const store = 'demo-new';
    await repo.signupCreateStore('套餐早餐', '阿闆', kind: 'other');
    await repo.posMenuTemplate(store, 'western');
    var m = await repo.posMenu(store);
    final tea = m.items.firstWhere((i) => i.name == '紅茶'),
        milk = m.items.firstWhere((i) => i.name == '奶茶');
    final burger = m.items.firstWhere((i) => i.name.contains('堡'));
    final gid =
        await repo.savePosGroup(store, name: '套餐飲料', min: 1, max: 1, options: [
      PosOption(id: 'new-0', groupId: '', name: '紅茶', itemId: tea.id),
      PosOption(
          id: 'new-1',
          groupId: '',
          name: '奶茶',
          priceDelta: 10,
          itemId: milk.id),
    ]);
    final combo = await repo.savePosItem(store,
        name: '漢堡套餐',
        price: 85,
        categoryId: burger.categoryId,
        groupIds: [gid]);
    m = await repo.posMenu(store);
    final milkOpt = m.group(gid)!.options.firstWhere((o) => o.name == '奶茶');
    expect(milkOpt.itemId, milk.id);
    final line = PosDraftLine(
        itemId: combo, name: '漢堡套餐', unitPrice: 95, optionIds: [milkOpt.id]);
    final r = await repo.posCheckout(store,
        clientKey: 'k1',
        dine: 'out',
        lines: [line],
        pay: 'cash',
        received: 100);
    expect(r.total, 95);
    final orders = await repo.posOrders(store, bizToday());
    expect(
        orders
            .firstWhere((o) => o.id == r.id)
            .lines
            .single
            .options
            .single['item'],
        milk.id);
    await repo.setPosSoldOut('item', milk.id, true);
    await expectLater(
        repo.posCheckout(store,
            clientKey: 'k2',
            dine: 'out',
            lines: [line],
            pay: 'cash',
            received: 100),
        throwsA(predicate((e) => '$e'.contains('奶茶'))));
    final day = (await repo.posOrdersChanged(store, DateTime(2000))).firstWhere((o) => o.id == r.id).bizDate;
    // 示範版的營業日照店家換日時間算，不同時區跑測試可能跟 bizToday() 差一天：用那張單自己的營業日
    final rep = await repo.posSalesReport(store, day, day);
    expect(rep.items.firstWhere((i) => i.itemId == milk.id).comboQty, 1);
  });
}
