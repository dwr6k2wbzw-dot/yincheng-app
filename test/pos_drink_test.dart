// 早餐店、飲料店最佳化（老闆 2026-12-22，ops 0343～0345）：大小杯各自的價錢、甜度冰塊一定要選、跟上一杯一樣、
// 份數直接打、折扣、老樣子、還要做幾份、這台只看、杯貼、飲料店店型
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/member_perms.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/data/pos_kitchen.dart';
import 'package:yincheng_ops/data/pos_label.dart';
import 'package:yincheng_ops/data/pos_preset.dart';
import 'package:yincheng_ops/data/pos_templates.dart';
import 'package:yincheng_ops/data/repository.dart' show StaleWrite;
import 'package:yincheng_ops/data/revenue_lines.dart';
import 'package:yincheng_ops/data/subscription.dart';

const _size = PosOptionGroup(
  id: 'z',
  name: '大小',
  min: 1,
  max: 1,
  sortOrder: -1,
  kind: 'size',
  options: [
    PosOption(id: 'm', groupId: 'z', name: '中杯'),
    PosOption(id: 'l', groupId: 'z', name: '大杯', priceDelta: 10),
  ],
);
const _sweet = PosOptionGroup(
  id: 's',
  name: '甜度',
  min: 1,
  max: 1,
  kind: 'ask',
  options: [
    PosOption(id: 'full', groupId: 's', name: '全糖'),
    PosOption(id: 'half', groupId: 's', name: '半糖'),
  ],
);
const _ice = PosOptionGroup(
  id: 'i',
  name: '冰塊',
  min: 1,
  max: 1,
  kind: 'ask',
  options: [
    PosOption(id: 'less', groupId: 'i', name: '少冰'),
    PosOption(id: 'none', groupId: 'i', name: '去冰'),
    PosOption(id: 'warm', groupId: 'i', name: '溫的', soldOut: true),
  ],
);
const _add = PosOptionGroup(
  id: 'a',
  name: '加料',
  max: 3,
  options: [
    PosOption(id: 'pearl', groupId: 'a', name: '珍珠', priceDelta: 10),
    PosOption(id: 'cup', groupId: 'a', name: '自備杯', priceDelta: -5),
  ],
);
const _groups = [_size, _sweet, _ice, _add];
const _milk = PosItem(
  id: 'milk',
  categoryId: 'c1',
  name: '珍珠奶茶',
  price: 50,
  groupIds: ['z', 's', 'i', 'a'],
);
const _tea = PosItem(
  id: 'tea',
  categoryId: 'c1',
  name: '紅茶',
  price: 30,
  sortOrder: 1,
  groupIds: ['z', 's', 'i', 'a'],
);
const _bag = PosItem(id: 'bag', categoryId: 'c2', name: '提袋', price: 1);
const _menu = PosMenu(
  categories: [
    PosCategory(id: 'c1', name: '奶茶'),
    PosCategory(id: 'c2', name: '其他', sortOrder: 1),
  ],
  items: [_milk, _tea, _bag],
  groups: _groups,
);

PosOption _o(String id) =>
    [for (final g in _groups) ...g.options].firstWhere((o) => o.id == id);
PosOptionGroup _g(String id) =>
    _groups.firstWhere((g) => g.options.any((o) => o.id == id));

void main() {
  group('大小杯、甜度冰塊', () {
    test('餐點格上兩個價錢；選項管理那一頁不列大小', () {
      expect(
        [for (final z in _menu.sizesOf(_milk)) '${z.option.name}${z.price}'],
        ['中杯50', '大杯60'],
      );
      expect(_menu.sizesOf(_bag), isEmpty);
      expect([for (final g in _menu.plainGroups) g.name], ['甜度', '冰塊', '加料']);
      expect(
        [
          posSizeShort('中杯'),
          posSizeShort('大杯'),
          posSizeShort('L'),
          posSizeShort('特大杯'),
        ],
        ['中', '大', 'L', '特大'],
      );
    });

    test('主按鈕寫還有幾杯沒選、少哪幾種；都選好了就沒有（實測 2026-12-30：亮著、按了才在上面說）', () {
      PosDraftLine cup(List<String> ids, [int qty = 1]) => PosDraftLine(itemId: 'milk', name: '珍珠奶茶', unitPrice: 50, qty: qty, optionIds: ids);
      expect(draftMissingText([cup(['m', 'half', 'less'])], _menu), isNull);
      expect(draftMissingText([cup(['m', 'half', 'less']), cup(['m'])], _menu), '還有 1 份沒選甜度、冰塊');
      expect(draftMissingText([cup(['m', 'half'], 2), cup(['l', 'less'])], _menu), '還有 3 份沒選甜度、冰塊');
      expect(draftMissingText([const PosDraftLine(itemId: 'gone', name: '刪掉的', unitPrice: 10, optionIds: [])], _menu), isNull);
    });

    test('按「大 60」：大小選好了，甜度、冰塊不先幫忙選，沒選不能結帳', () {
      final r = tapAddLine(const [], _milk, _groups, sizeId: 'l');
      final l = r.lines.single;
      expect([l.unitPrice, l.optionText], [60, '大杯']);
      expect([for (final g in unasked(l, _groups)) g.name], ['甜度', '冰塊']);
      expect(draftOptionProblem([l], _menu)?.text, '珍珠奶茶：「甜度」要選');
      // 按餐點名字（沒按到哪個價錢）：連大小都要問
      expect(
        [
          for (final g in unasked(
            tapAddLine(const [], _milk, _groups).lines.single,
            _groups,
          ))
            g.name,
        ],
        ['大小', '甜度', '冰塊'],
      );
    });

    test('連按兩下大杯＝兩杯；還沒選的甜度第一次選是兩杯一起，選過再按別的才拆一杯出來', () {
      var r = tapAddLine(const [], _milk, _groups, sizeId: 'l');
      r = tapAddLine(r.lines, _milk, _groups, sizeId: 'l');
      expect(r.lines.single.qty, 2);
      r = toggleLineOption(r.lines, 0, _milk, _groups, _sweet, _o('half'));
      expect(
        [r.lines.length, r.lines.single.qty, r.lines.single.optionText],
        [1, 2, '大杯、半糖'],
      );
      r = toggleLineOption(r.lines, 0, _milk, _groups, _ice, _o('less'));
      expect([r.lines.length, r.lines.single.optionText], [1, '大杯、半糖、少冰']);
      r = toggleLineOption(r.lines, 0, _milk, _groups, _ice, _o('none'));
      expect(
        [for (final l in r.lines) '${l.qty} ${l.optionText}'],
        ['1 大杯、半糖、少冰', '1 大杯、半糖、去冰'],
      );
      expect(r.index, 1, reason: '改的是拆出來的那一杯');
      // 加料照舊：拆一杯出來加
      final add = toggleLineOption(
        [r.lines.first.withQty(3)],
        0,
        _milk,
        _groups,
        _add,
        _o('pearl'),
      );
      expect(
        [for (final l in add.lines) '${l.qty} ${l.unitPrice}'],
        ['2 60', '1 70'],
      );
    });

    test('跟上一杯一樣：只帶每次要問的（甜度、冰塊），大小、加料不帶；賣完的不帶', () {
      const first = PosDraftLine(
        itemId: 'tea',
        name: '紅茶',
        unitPrice: 35,
        optionIds: ['m', 'half', 'less', 'pearl'],
        optionNames: ['中杯', '半糖', '少冰', '珍珠'],
      );
      final two = tapAddLine(const [first], _milk, _groups, sizeId: 'l');
      final same = sameAsLastCup(two.lines, two.index, _menu)!;
      expect(same.text, '半糖・少冰');
      expect(
        sameAsLastCup(const [first], 0, _menu),
        isNull,
        reason: '第一杯沒有上一杯',
      );
      const warm = PosDraftLine(
        itemId: 'tea',
        name: '紅茶',
        unitPrice: 30,
        optionIds: ['m', 'half', 'warm'],
      );
      final three = tapAddLine(const [warm], _milk, _groups, sizeId: 'l');
      expect(sameAsLastCup(three.lines, 1, _menu), isNull, reason: '溫的今天沒有了');
    });

    test('選好之後跟前面那一杯一模一樣：併成 ×2；備註不同（這杯是誰的）不併', () {
      const a = PosDraftLine(
        itemId: 'milk',
        name: '珍珠奶茶',
        unitPrice: 60,
        optionIds: ['l', 'half', 'less'],
      );
      const b = PosDraftLine(
        itemId: 'milk',
        name: '珍珠奶茶',
        unitPrice: 60,
        optionIds: ['less', 'l', 'half'],
      );
      var r = mergeSameLine(const [a, b], 1);
      expect([r.lines.length, r.lines.single.qty, r.index], [1, 2, 0]);
      r = mergeSameLine([
        a,
        setLineNote(const [b], 0, '給小美').single,
      ], 1);
      expect([r.lines.length, r.index], [2, 1]);
      r = mergeSameLine([a.withQty(60), b.withQty(50)], 1);
      expect(r.lines.length, 2, reason: '一行最多 99 份，超過就不併');
    });

    test('份數直接打、一樣的備註', () {
      const a = PosDraftLine(itemId: 'bag', name: '提袋', unitPrice: 1);
      expect(
        [
          for (final n in [20, 0, 150]) setLineQty(const [a], 0, n).single.qty,
        ],
        [20, 1, 99],
      );
      expect(setLineNote(const [a], 0, ' 給王小姐 ').single.note, '給王小姐');
      expect(
        setLineNote(setLineNote(const [a], 0, 'x'), 0, '  ').single.note,
        isNull,
      );
    });

    test('減錢的選項最多減到 0：櫃檯每一種算法都一樣，不會變負的、結不了帳（Codex P2）', () {
      const cup = PosOptionGroup(
        id: 'c',
        name: '杯子',
        options: [
          PosOption(id: 'own', groupId: 'c', name: '自備杯', priceDelta: -10),
        ],
      );
      const need = PosOptionGroup(
        id: 'n',
        name: '袋子',
        min: 1,
        options: [
          PosOption(id: 'none', groupId: 'n', name: '不用袋子', priceDelta: -10),
        ],
      );
      const it = PosItem(id: 'w', name: '白開水', price: 5, groupIds: ['c', 'n']);
      const menu = PosMenu(items: [it], groups: [cup, need]);
      final add = tapAddLine(const [], it, const [cup, need]);
      expect(add.lines.single.unitPrice, 0, reason: '一加進來就先選的');
      final t = toggleLineOption(
        add.lines,
        0,
        it,
        const [cup, need],
        cup,
        cup.options.first,
      );
      expect(t.lines.single.unitPrice, 0);
      expect(repriceDraft(t.lines, menu).single.unitPrice, 0);
      expect(presetDraft(t.lines, menu).lines.single.unitPrice, 0);
      expect(draftTotal(t.lines), 0);
    });

    test('加減多少錢寫清楚', () {
      expect(
        [optionPriceText(10), optionPriceText(0), optionPriceText(-5)],
        [' +10', '', ' −5'],
      );
      expect(_g('cup').ruleText, '可以加好幾個');
    });
  });

  group('折扣（跟資料庫 0344 同一套）', () {
    test('幾折四捨五入到元、折多少最多折到 0、招待', () {
      expect(
        const PosDiscount.pct(10).amountOf(125),
        12,
        reason: '125 打 9 折＝112.5 → 113',
      );
      expect(const PosDiscount.pct(15).amountOf(95), 14, reason: '80.75 → 81');
      expect(
        [
          const PosDiscount.off(20).amountOf(15),
          PosDiscount.free.amountOf(95),
          const PosDiscount.off(5).amountOf(0),
        ],
        [15, 95, 0],
      );
      expect(
        [for (final d in posQuickDiscounts) d.label],
        ['9 折', '85 折', '8 折', '折 \$5', '折 \$10', '招待'],
      );
    });

    test('折得比這張單還多＝打錯了（85 元折 888）：先擋下；不收錢的走「招待」（實測 2026-12-30 A03）', () {
      expect([for (final n in [8, 84, 85, 88, 888]) PosDiscount.off(n).tooMuchFor(85)], [false, false, true, true, true]);
      expect(PosDiscount.free.tooMuchFor(85), isFalse);
      expect(const PosDiscount.off(5).tooMuchFor(0), isFalse, reason: '還沒點東西先選好折扣，不算錯');
      expect(posDiscountLimitText(85), '這張單 \$85，最多折 \$84；不收錢請按「招待」');
      expect(posDiscountLimitText(1), '這張單 \$1，不收錢請按「招待」');
    });

    test('分攤到每一樣：加起來剛好等於折掉的', () {
      for (final (amounts, off) in const [
        ([30, 40, 45], 12),
        ([1, 1, 1], 2),
        ([60, 60, 60], 100),
        ([0, 50], 5),
      ]) {
        final s = splitDiscount(amounts, off);
        expect(s.fold<int>(0, (a, b) => a + b), off);
        for (final (i, x) in s.indexed) {
          expect(x, inInclusiveRange(0, amounts[i]));
        }
      }
      expect(splitDiscount(const [30, 40], 0), [0, 0]);
    });

    test('亂填的規則不認', () {
      expect([
        for (final j in [
          null,
          'x',
          {'pct': 0},
          {'pct': 101},
          {'off': 0},
          {'off': '20'},
        ])
          PosDiscount.fromJson(j),
      ], everyElement(isNull));
      expect(PosDiscount.fromJson({'pct': 10}), const PosDiscount.pct(10));
    });
  });

  test('熟客的老樣子：照現在的菜單、價錢加進來，賣完的講清楚是哪一樣', () {
    final p = PosPreset.fromRow({
      'id': 'p',
      'name': '王先生',
      'used_count': 3,
      'lines': [
        {
          'item': 'milk',
          'qty': 2,
          'options': ['l', 'half', 'less'],
          'note': '少珍珠',
        },
        {
          'item': 'tea',
          'qty': 1,
          'options': ['m', 'full', 'warm'],
        },
        {'item': 'nope', 'qty': 1, 'options': <String>[]},
      ],
    });
    final r = presetDraft(p.lines, _menu);
    expect(
      [
        for (final l in r.lines)
          '${l.name} ${l.unitPrice} ×${l.qty} ${l.note ?? ''}',
      ],
      ['珍珠奶茶 60 ×2 少珍珠', '紅茶 30 ×1 '],
    );
    expect(r.gone, ['紅茶的溫的', '一樣已經刪掉的餐點']);
    expect(
      draftOptionProblem(r.lines, _menu)?.text,
      '紅茶：「冰塊」要選',
      reason: '少了的那一組要補選才能結帳',
    );
    expect(
      [
        for (final x in sortPresets([
          const PosPreset(id: 'a', name: '乙'),
          p,
          const PosPreset(id: 'b', name: '甲'),
        ]))
          x.name,
      ].first,
      '王先生',
    );
  });

  test('老樣子：存的選項後來刪掉了，要講出來，不能少做一樣沒人知道', () {
    final r = presetDraft(const [
      PosDraftLine(
        itemId: 'milk',
        name: '',
        unitPrice: 0,
        optionIds: ['l', 'half', 'less', 'deleted-option'],
      ),
    ], _menu);
    expect(r.lines.single.optionNames, ['大杯', '半糖', '少冰']);
    expect(r.gone, ['珍珠奶茶的一個選項']);
  });

  group('看單', () {
    final now = DateTime(2026, 12, 22, 9);
    PosOrder o(
      int n,
      List<PosOrderLine> lines, {
      String status = 'open',
      String make = 'todo',
      DateTime? pickup,
      String? pay,
      String source = 'counter',
      String? guest,
    }) => PosOrder(
      id: 'o$n',
      bizDate: DateTime(2026, 12, 22),
      number: n,
      status: status,
      makeStatus: make,
      payMethod: pay,
      payStatus: pay == null ? 'unpaid' : 'paid',
      total: 0,
      createdAt: now.subtract(Duration(minutes: 30 - n)),
      lines: lines,
      pickupAt: pickup,
      source: source,
      guestName: guest,
    );
    PosOrderLine l(
      String id,
      String item,
      int qty, {
      List<String> opts = const [],
      bool done = false,
      String? cat,
      String? note,
    }) => PosOrderLine(
      id: id,
      itemId: item,
      name: _menu.items.where((i) => i.id == item).firstOrNull?.name ?? item,
      unitPrice: 0,
      qty: qty,
      lineTotal: 0,
      done: done,
      categoryId: cat,
      note: note,
      options: [
        for (final x in opts)
          {'id': x, 'group': _g(x).name, 'name': _o(x).name, 'price': 0},
      ],
    );

    test('還要做幾份：所有單加起來、照口味分；做好的、等接單的、半小時後才拿的不算', () {
      final r = posTodoTotals(
        [
          o(1, [
            l('a', 'milk', 2, opts: ['l', 'half']),
            l('b', 'bag', 1),
          ]),
          o(2, [
            l('c', 'milk', 1, opts: ['l', 'half']),
            l('d', 'milk', 1, opts: ['m', 'half'], done: true),
          ]),
          o(3, [l('e', 'milk', 5)], status: 'pending'),
          o(4, [l('f', 'tea', 4)], pickup: now.add(const Duration(hours: 2))),
          o(5, [
            l('g', 'tea', 1, note: '給小美'),
          ], pickup: now.add(const Duration(minutes: 20))),
          o(6, [l('h', 'tea', 9)], make: 'served'),
        ],
        _menu,
        now: now,
      );
      expect(
        [for (final t in r.items) '${t.name} ${t.qty}'],
        ['珍珠奶茶 3', '紅茶 1', '提袋 1'],
        reason: '照菜單的順序',
      );
      expect(
        [
          for (final d in r.items.first.details)
            '${d.qty} ${d.text} ${d.orders}',
        ],
        ['3 大杯、半糖 [1, 2]'],
      );
      expect(r.items[1].details.single.text, '給小美');
      expect(r.later, 4);
    });

    test('合計：不同餐點同名分開算，各自記著是哪幾行（按「都好了」不會勾到別的；Codex P2）', () {
      const other = PosItem(
        id: 'milk2',
        categoryId: 'c2',
        name: '珍珠奶茶',
        price: 80,
      );
      PosOrderLine same(String id, int qty) => PosOrderLine(
        id: id,
        itemId: other.id,
        categoryId: other.categoryId,
        name: other.name,
        unitPrice: 80,
        qty: qty,
        lineTotal: 80 * qty,
      );
      final r = posTodoTotals(
        [
          o(1, [l('a', 'milk', 2), same('b', 1)]),
          o(2, [l('c', 'milk', 1), same('d', 3).withDone(true)]),
        ],
        _menu.copyWith(items: [..._menu.items, other]),
        now: now,
      );
      expect(
        [for (final t in r.items) '${t.name} ${t.qty} ${[for (final k in t.keys) k.split('|').first]}'],
        ['珍珠奶茶 3 [a, c]', '珍珠奶茶 1 [b]'],
      );
    });

    test('這台只看：自己那幾類做好了，單子就收走；沒分類的、等接單的一定看得到', () {
      const st = PosStation({'c1'});
      final list = [
        o(1, [
          l('a', 'milk', 1, cat: 'c1', done: true),
          l('b', 'bag', 1, cat: 'c2'),
        ]),
        o(2, [l('c', 'milk', 1, cat: 'c1'), l('d', 'bag', 1, cat: 'c2')]),
        o(3, [l('e', '老闆特製', 1)]),
        o(4, [l('f', 'bag', 1, cat: 'c2')], status: 'pending'),
        o(5, [l('g', 'bag', 1, cat: 'c2')]),
      ];
      expect([for (final x in st.filter(list, _menu)) x.number], [2, 3, 4]);
      expect([for (final x in st.piecesOf(list[1], _menu)) x.line.id], ['c']);
      expect(const PosStation().filter(list, _menu).length, 5, reason: '沒勾＝全部');
    });

    test('外送平台的單寫外送和單號', () {
      expect(
        o(3, const [], pay: 'delivery', guest: 'Uber 1A2B').whoText,
        '外送・Uber 1A2B',
      );
      expect(o(3, const [], pay: 'cash', guest: '王先生').whoText, '外帶・王先生');
    });

    test('杯貼：一杯一張，提袋不印；字照原樣、不會變成網頁', () {
      final x = o(12, [
        l(
          'a',
          'milk',
          2,
          opts: ['l', 'half', 'less', 'pearl'],
          note: '給<b>小美</b>',
        ),
        l('b', 'bag', 1),
        l('c', 'tea', 1, opts: ['m', 'full', 'none']),
      ]);
      final cups = posCupLabels(x);
      expect(
        [
          for (final c in cups)
            '${c.index}/${c.count} ${c.name} ${c.size} ${c.options.join('・')}',
        ],
        ['1/3 珍珠奶茶 大杯 半糖・少冰・珍珠', '2/3 珍珠奶茶 大杯 半糖・少冰・珍珠', '3/3 紅茶 中杯 全糖・去冰'],
      );
      final html = posCupLabelHtml(x, '好渴<茶飲>');
      expect('<section'.allMatches(html).length, 3);
      expect(html, contains('給&lt;b&gt;小美&lt;&#47;b&gt;'));
      expect(html, contains('好渴&lt;茶飲&gt;'));
      expect(html, isNot(contains('<b>小美')));
      expect(html, contains('40 × 30 mm'));
      expect(posCupLabels(o(1, [l('b', 'bag', 3)])), isEmpty);
    });
  });

  group('飲料店店型', () {
    test('起手設定：分類、範本', () {
      expect(isPosKind('drink') && isPosKind('other'), isTrue);
      expect(isPosKind('cafe') || isPosKind('bar') || isPosKind(null), isFalse);
      expect(
        [for (final t in posTemplatesFor('drink')) t.$1],
        ['tea', 'juice', 'western'],
      );
      expect(
        [for (final t in posTemplatesFor('other')) t.$1],
        ['western', 'chinese', 'noodle', 'bento'],
      );
      for (final k in [
        'tea',
        'juice',
        'western',
        'chinese',
        'noodle',
        'bento',
      ]) {
        expect(posTemplateJson[k], isNotNull, reason: k);
      }
    });

    test('權限、試用說明的字：訂位那一塊在早餐店、飲料店是點單', () {
      final a = permArea('reservations')!;
      expect([a.titleFor(), a.titleFor(pos: true)], ['訂位', '點單']);
      expect(a.textFor(true, pos: true), contains('收錢'));
      expect(permArea('stock')!.titleFor(pos: true), '庫存');
      expect(permSummary(const {'reservations': false}, pos: true), '關掉：點單');
      expect(customPresetsFor(pos: true).last.$1, '只點單、收錢');
      expect(customPresetsFor(pos: true).last.$2, customPresetsFor().last.$2);
      expect(
        isPresetName('只點單、收錢') && isPresetName('只看訂位') && !isPresetName('王小明'),
        isTrue,
      );
      final s = SubscriptionStatus.fromJson({
        'managed': true,
        'status': 'trial',
        'access': 'full',
        'trial_ends_at': '2027-02-01T00:00:00Z',
        'booking_pause_at': '2027-02-15T00:00:00Z',
      });
      expect(trialTimeline(s).any((x) => x.$2.contains('線上訂位頁暫停')), isTrue);
      expect(
        trialTimeline(s, pos: true).any((x) => x.$2.contains('訂位')),
        isFalse,
      );
      expect(trialTimeline(s, pos: true)[1].$2, contains('掃碼點餐也先停'));
      // 帳號底下一家早餐店、一家餐酒館：兩種都寫
      final both = trialTimeline(s, pos: true, booking: true);
      expect(both[1].$2, contains('掃碼點餐也先停'));
      expect(both.any((x) => x.$2.contains('線上訂位頁暫停')), isTrue);
    });

    test(
      '示範版：開飲料店 → 套手搖飲範本 → 兩種價錢一起改 → 大杯半糖少冰打 9 折收錢 → 營收、日結、銷售分析對得起來',
      () async {
        final repo = DemoRepository();
        await repo.signupCreateStore('轉角茶飲', '阿茶', kind: 'drink');
        const store = 'demo-new';
        expect(await repo.storeOrderMode(store), 'pos');
        expect(await repo.posMenuTemplate(store, 'tea'), 18);
        var m = await repo.posMenu(store);
        PosItem item(String n) => m.items.firstWhere((i) => i.name == n);
        expect([for (final z in m.sizesOf(item('珍珠奶茶'))) z.price], [50, 60]);
        // 一頁改價：大杯多 15；別樣不受影響
        await repo.posMenuQuickSave(store, [
          {
            'id': item('珍珠奶茶').id,
            'sizes': [
              ['中杯', 55],
              ['大杯', 70],
            ],
          },
        ]);
        m = await repo.posMenu(store);
        expect([for (final z in m.sizesOf(item('珍珠奶茶'))) z.price], [55, 70]);
        expect([for (final z in m.sizesOf(item('奶茶'))) z.price], [40, 50]);
        final milk = item('珍珠奶茶');
        final groups = m.groupsOf(milk);
        var r = tapAddLine(
          const [],
          milk,
          groups,
          sizeId: m.sizesOf(milk).last.option.id,
        );
        await expectLater(
          repo.posCheckout(
            store,
            clientKey: 'k0',
            dine: 'out',
            pay: 'cash',
            lines: r.lines,
          ),
          throwsA(predicate((e) => '$e'.contains('甜度'))),
          reason: '沒選甜度，資料庫也擋',
        );
        for (final n in ['半糖', '少冰']) {
          final g = groups.firstWhere((g) => g.options.any((o) => o.name == n));
          r = toggleLineOption(
            r.lines,
            0,
            milk,
            groups,
            g,
            g.options.firstWhere((o) => o.name == n),
          );
        }
        final day = await repo.businessDate(store);
        final x = await repo.posCheckout(
          store,
          clientKey: 'k1',
          dine: 'out',
          pay: 'cash',
          received: 200,
          lines: setLineQty(r.lines, 0, 2),
          discount: const PosDiscount.pct(10),
        );
        expect(x.total, 126);
        final o = (await repo.posOrders(
          store,
          day,
        )).firstWhere((e) => e.clientKey == 'k1');
        expect([o.total, o.discount, o.discountText], [126, 14, '9 折 −\$14']);
        expect(o.lines.single.discount, 14);
        final d = await repo.posDaySummary(store, day);
        expect([d.paid, d.discount, d.discountCount], [126, 14, 1]);
        expect(
          d.byCategory.fold<int>(0, (s, c) => s + c.amount),
          126,
          reason: '各分類加起來＝實收',
        );
        final rep = await repo.posSalesReport(store, day, day);
        expect(
          [
            rep.amount,
            rep.discount,
            rep.discountOrders,
            rep.items.first.amount,
          ],
          [126, 14, 1, 126],
        );
        expect([
          for (final y in rep.options) '${y.group} ${y.name} ${y.qty}',
        ], containsAll(['大小 大杯 2', '甜度 半糖 2', '冰塊 少冰 2']));
      },
    );

    test('示範版：菜單改大小、說明、每次都要問；換一類的選項不會把大小弄不見', () async {
      final repo = DemoRepository();
      await repo.signupCreateStore('轉角茶飲', '阿茶', kind: 'drink');
      const store = 'demo-new';
      await repo.posMenuTemplate(store, 'tea');
      var m = await repo.posMenu(store);
      final cat = m.categories.first.id;
      final id = await repo.savePosItem(
        store,
        name: '蜂蜜紅茶',
        price: 45,
        categoryId: cat,
        groupIds: [m.plainGroups.first.id],
        sizes: const [('中杯', 45), ('大杯', 55)],
        description: '含蜂蜜，一歲以下不能喝',
      );
      m = await repo.posMenu(store);
      var it = m.items.firstWhere((i) => i.id == id);
      expect(it.description, '含蜂蜜，一歲以下不能喝');
      expect([for (final z in m.sizesOf(it)) z.price], [45, 55]);
      await repo.setPosItemsGroups(store, [id], const []);
      m = await repo.posMenu(store);
      it = m.items.firstWhere((i) => i.id == id);
      expect(
        [for (final z in m.sizesOf(it)) z.price],
        [45, 55],
        reason: '「這一類都用一樣的選項」不動大小杯',
      );
      // 改回只有一種價錢
      await repo.savePosItem(
        store,
        id: id,
        name: '蜂蜜紅茶',
        price: 50,
        categoryId: cat,
        sizes: const [],
      );
      m = await repo.posMenu(store);
      it = m.items.firstWhere((i) => i.id == id);
      expect([it.price, m.sizesOf(it).length], [50, 0]);
      final g = await repo.savePosGroup(
        store,
        name: '溫度',
        min: 1,
        max: 1,
        kind: 'ask',
        options: const [
          PosOption(id: 'new-0', groupId: '', name: '冰'),
          PosOption(id: 'new-1', groupId: '', name: '熱', priceDelta: -5),
        ],
      );
      m = await repo.posMenu(store);
      expect(m.group(g)!.mustAsk, isTrue);
      expect(m.group(g)!.options.last.priceDelta, -5);
      // 兩份表單同時開著：另一份剛關掉「每次都要問」，這份拿打開時的樣子存，不能把它蓋回去（Codex P1）
      final opened = m.group(g)!;
      Future<void> save(String kind) => repo.savePosGroup(
        store,
        id: g,
        name: opened.name,
        min: 1,
        max: 1,
        kind: kind,
        options: opened.options,
        expectedGroup: opened,
      );
      await save('normal');
      await expectLater(save('ask'), throwsA(isA<StaleWrite>()));
      expect((await repo.posMenu(store)).group(g)!.mustAsk, isFalse);
    });

    test('示範版：改大杯的價錢，老樣子照新的價錢算，還沒收錢的單照樣認得（Codex P2）', () async {
      final repo = DemoRepository();
      await repo.signupCreateStore('轉角茶飲', '阿茶', kind: 'drink');
      const store = 'demo-new';
      await repo.posMenuTemplate(store, 'tea');
      var m = await repo.posMenu(store);
      var it = m.items.firstWhere((i) => i.name == '珍珠奶茶');
      final big = m.sizesOf(it).last.option;
      final line = PosDraftLine(
        itemId: it.id,
        name: it.name,
        unitPrice: 0,
        optionIds: [
          big.id,
          for (final g in m.groupsOf(it))
            if (g.kind == 'ask') g.options.first.id,
        ],
      );
      final id = await repo.savePosPreset(store, name: '王先生', lines: [line]);
      final o = await repo.posCreateOrder(
        store,
        clientKey: 'old',
        source: 'counter',
        dine: 'out',
        lines: [line],
      );
      await repo.posMenuQuickSave(store, [
        {
          'id': it.id,
          'sizes': [
            ['中杯', 50],
            ['大杯', 65],
          ],
        },
      ]);
      m = await repo.posMenu(store);
      it = m.items.firstWhere((i) => i.name == '珍珠奶茶');
      expect(m.sizesOf(it).last.option.id, big.id);
      expect(
        [
          for (final z in m.sizesOf(m.items.firstWhere((i) => i.name == '奶茶')))
            z.price,
        ],
        [40, 50],
        reason: '別樣餐點的大小杯不跟著變',
      );
      final p = (await repo.posPresets(store)).firstWhere((x) => x.id == id);
      final r = presetDraft(p.lines, m);
      expect([r.lines.single.unitPrice, r.gone.length], [65, 0]);
      await repo.posEditOrder(o.id, [r.lines.single.withQty(2)]);
      final x = (await repo.posOrders(
        store,
        await repo.businessDate(store),
      )).firstWhere((e) => e.id == o.id);
      expect(x.total, 125, reason: '原本那杯照 60，新加的照 65（ops 0371，測試報告 E-05）');
    });

    test('示範版：老樣子存、用、改、刪；做好一樣打勾；員工不能打折的開關', () async {
      final repo = DemoRepository();
      const store = 'demo-pos';
      const egg = PosDraftLine(
        itemId: 'pi-ham',
        name: '火腿蛋餅',
        unitPrice: 0,
        qty: 2,
        optionIds: ['po-egg'],
      );
      final id = await repo.savePosPreset(
        store,
        name: '王先生',
        lines: const [egg],
      );
      await expectLater(
        repo.savePosPreset(store, name: '王先生', lines: const [egg]),
        throwsA(anything),
        reason: '同名的不能存兩個',
      );
      await repo.usePosPreset(id);
      final p = (await repo.posPresets(store)).firstWhere((x) => x.id == id);
      expect([p.usedCount, p.lines.single.qty], [1, 2]);
      // 兩台同時開著：另一台先改了名字，這台拿舊的版本改、刪都不行（Codex P1）
      await repo.savePosPreset(
        store,
        id: id,
        name: '王先生 兩份',
        lines: p.lines,
        expectUpdatedAt: p.updatedAtRaw,
      );
      await expectLater(
        repo.savePosPreset(
          store,
          id: id,
          name: '王小明',
          lines: p.lines,
          expectUpdatedAt: p.updatedAtRaw,
        ),
        throwsA(isA<StaleWrite>()),
      );
      await expectLater(
        repo.deletePosPreset(id, expectUpdatedAt: p.updatedAtRaw),
        throwsA(isA<StaleWrite>()),
      );
      expect((await repo.posPresets(store)).single.name, '王先生 兩份');
      final m = await repo.posMenu(store);
      final draft = presetDraft(p.lines, m);
      final o = await repo.posCreateOrder(
        store,
        clientKey: 'p1',
        source: 'counter',
        dine: 'out',
        lines: draft.lines,
      );
      final day = await repo.businessDate(store);
      var x = (await repo.posOrders(
        store,
        day,
      )).firstWhere((e) => e.id == o.id);
      expect(x.total, 100);
      await repo.posItemDone(x.lines.single.id, true);
      x = (await repo.posOrders(store, day)).firstWhere((e) => e.id == o.id);
      expect(x.lines.single.done, isTrue);
      final d = await repo.posDiscountOrder(o.id, const PosDiscount.off(30));
      expect([d.total, d.discount], [70, 30]);
      final clear = await repo.posDiscountOrder(o.id, null);
      expect([clear.total, clear.discount], [100, 0]);
      await repo.deletePosPreset(id);
      expect((await repo.posPresets(store)).where((e) => e.id == id), isEmpty);
      expect(m.settings.staffDiscount, isTrue);
      await repo.setPosCounter(store, {'staff_discount': false});
      expect((await repo.posMenu(store)).settings.staffDiscount, isFalse);
      await repo.setPosSettings(store, {'follow_hours': false});
      expect(
        (await repo.posMenu(store)).settings.followHours,
        isFalse,
        reason: '休息時間不收單（ops 0345）',
      );
    });
  });
}
