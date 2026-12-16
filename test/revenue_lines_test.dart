// 營收分類與收款方式（ops 0185，公版）：照「算在哪一格」加總、名稱照店型、範本跟資料庫同一份、
// 存檔只送 lines、匯入匯出照自己的分類、損益表照分類。數字都是測試用的假資料。
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pl_statement.dart';
import 'package:yincheng_ops/data/purchase_items_math.dart';
import 'package:yincheng_ops/data/revenue_import.dart';
import 'package:yincheng_ops/services/revenue_xlsx.dart';
import 'package:yincheng_ops/widgets/revenue_parts.dart';

const _cafe = RevenueLineSet([
  RevenueLine(
      id: 'p-cash', kind: 'pay', name: '現金', bucket: 'cash', sortOrder: 10),
  RevenueLine(
      id: 'p-card', kind: 'pay', name: '信用卡', bucket: 'card', sortOrder: 20),
  RevenueLine(
      id: 'p-mobile', kind: 'pay', name: '行動支付', bucket: 'card', sortOrder: 30),
  RevenueLine(
      id: 'p-uber', kind: 'pay', name: '外送平台', bucket: 'cash', sortOrder: 40),
  RevenueLine(
      id: 'p-old',
      kind: 'pay',
      name: '禮券',
      bucket: 'cash',
      sortOrder: 50,
      active: false),
  RevenueLine(
      id: 's-drink', kind: 'sale', name: '飲品', bucket: 'drink', sortOrder: 10),
  RevenueLine(
      id: 's-sweet', kind: 'sale', name: '甜點', bucket: 'food', sortOrder: 20),
  RevenueLine(
      id: 's-light', kind: 'sale', name: '輕食', bucket: 'food', sortOrder: 30),
  RevenueLine(
      id: 's-retail', kind: 'sale', name: '零售', bucket: 'other', sortOrder: 40),
]);

void main() {
  group('照「算在哪一格」加總（跟資料庫 0185 的觸發器同一套）', () {
    test('一般收款、刷卡類、飲料組、餐點組、不算成本率', () {
      final b = _cafe.buckets({
        'p-cash': 1000,
        'p-card': 2000,
        'p-mobile': 500,
        'p-uber': 300,
        's-drink': 2500,
        's-sweet': 800,
        's-light': 300,
        's-retail': 200,
      });
      expect(b.cash, 1300, reason: '現金＋外送平台（都不算刷卡手續費）');
      expect(b.card, 2500, reason: '信用卡＋行動支付');
      expect(b.drink, 2500);
      expect(b.food, 1100, reason: '甜點＋輕食');
      expect(b.other, 200);
      expect(b.received, 3800);
      expect(b.sales, 3800);
    });
    test('收款合計、營收分類合計', () {
      final a = {
        'p-cash': 100.0,
        'p-card': 50.0,
        's-drink': 120.0,
        's-retail': 30.0
      };
      expect(_cafe.payTotal(a), 150);
      expect(_cafe.saleTotal(a), 150);
    });
    test('不是這家店的 id 不算', () {
      expect(_cafe.buckets({'別家店的': 999, 'p-cash': 1}).received, 1);
    });
  });

  group('畫面上列哪些', () {
    test('照排序；停用的只有有金額才列', () {
      expect([for (final l in _cafe.shown('pay')) l.name],
          ['現金', '信用卡', '行動支付', '外送平台']);
      expect([
        for (final l in _cafe.shown('pay', {'p-old': 200})) l.name
      ], [
        '現金',
        '信用卡',
        '行動支付',
        '外送平台',
        '禮券'
      ]);
      expect([for (final l in _cafe.sale) l.name], ['飲品', '甜點', '輕食', '零售']);
      expect(RevenueLineSet.empty.inUse, isFalse);
      expect(_cafe.inUse, isTrue);
    });
    test('營收組成：顏色照排序輪流，只列有金額的', () {
      final parts =
          lineParts(_cafe, {'s-drink': 300, 's-light': 100}, onlyNonZero: true);
      expect([for (final p in parts) p.label], ['飲品', '輕食']);
      expect(parts[0].color, revenueLineColor(0));
      expect(parts[1].color, revenueLineColor(2),
          reason: '輕食排第三個，不會因為甜點沒金額就換顏色');
      expect(lineParts(_cafe, {'s-drink': 300}).length, 4,
          reason: '總覽列出全部使用中的分類');
    });
  });

  group('名稱照店型', () {
    test('成本率兩組', () {
      expect(costGroupNames('cafe'), (drink: '飲品', food: '餐點'));
      expect(costGroupNames('restaurant'), (drink: '飲料', food: '餐點'));
      expect(costGroupNames('other'), (drink: '飲料', food: '餐點'));
      expect(costGroupNames('bar'), (drink: '酒水', food: '餐食'));
      expect(costGroupNames(null), (drink: '酒水', food: '餐食'),
          reason: '隱城、小城外照舊');
      expect(costGroupLabelsFor('cafe'),
          {'drink': '飲品', 'food': '餐點', 'other': '雜項'});
    });
    test('算在哪一格', () {
      expect(payBucketLabel('card'), '算刷卡手續費');
      expect(payBucketLabel('cash'), '一般收款');
      expect(saleBucketLabel('drink', 'cafe'), '成本率算在飲品');
      expect(saleBucketLabel('food', null), '成本率算在餐食');
      expect(saleBucketLabel('other', 'cafe'), '不算成本率');
      expect(storeKindLabel('restaurant'), '餐廳');
      expect(storeKindLabel(null), '');
    });
  });

  group('店型範本（跟資料庫 app.revenue_line_template、app.cost_category_kind_rows 同一份）',
      () {
    String lines(String? k) => revenueLineTemplate(k)
        .map((t) => '${t.kind}:${t.name}/${t.bucket}')
        .join(',');
    String cats(String? k) => costCategoryTemplate(k)
        .map((t) => '${t.name}|${t.group}|${t.misc ? 't' : 'f'}')
        .join(',');
    test('收款方式、營收分類', () {
      expect(lines('cafe'),
          'pay:現金/cash,pay:信用卡/card,pay:行動支付/card,pay:外送平台/delivery,sale:飲品/drink,sale:甜點/food,sale:輕食/food,sale:零售/other');
      expect(lines('restaurant'),
          'pay:現金/cash,pay:信用卡/card,pay:行動支付/card,pay:外送平台/delivery,sale:餐點/food,sale:飲料/drink');
      expect(lines('other'), // 早餐店、小吃店（ops 0272）
          'pay:現金/cash,pay:行動支付/card,pay:外送平台/delivery,sale:飲料/drink,sale:餐點/food');
      expect(lines('bar'),
          'pay:現金/cash,pay:信用卡/card,pay:行動支付/card,pay:訂金/cash,sale:酒水/drink,sale:餐食/food');
      expect(lines(null), lines('bar'));
    });
    test('進貨類別', () {
      expect(cats('cafe'),
          '咖啡豆|drink|f,乳品|drink|f,飲品原料|drink|f,甜點輕食|food|f,包材耗材|other|t');
      expect(cats('restaurant'),
          '肉品海鮮|food|f,蔬果|food|f,乾貨調味|food|f,飲料酒水|drink|f,包材雜項|other|t');
      expect(cats('other'), '飲料原料|drink|f,食材|food|f,包材|other|t,雜項|other|t');
      expect(cats('bar'), '酒水|drink|f,餐食|food|f,雜項|other|t');
      expect(cats(null), cats('bar'));
    });
    test('每一份都有一般收款、刷卡類、飲料組、餐點組', () {
      for (final k in ['bar', 'cafe', 'restaurant', 'other']) {
        final b = {
          for (final t in revenueLineTemplate(k)) '${t.kind}:${t.bucket}'
        };
        expect(
            b.containsAll(['pay:cash', 'pay:card', 'sale:drink', 'sale:food']),
            isTrue,
            reason: k);
      }
    });
  });

  group('每天的營收', () {
    test('照分類記：固定欄位照算、存檔只送 lines（送固定欄位會被資料庫當成舊版 App）', () {
      final e = RevenueEntry.withLines(
        bizDate: DateTime(2026, 12, 1),
        lines: {
          'p-cash': 1000,
          'p-card': 0,
          'p-mobile': 500,
          's-drink': 1200,
          's-retail': 300
        },
        set: _cafe,
        guests: 18,
        note: ' 雨天 ',
      );
      expect(e.cash, 1000);
      expect(e.creditCard, 500);
      expect(e.received, 1500);
      expect(e.drinks, 1200);
      expect(e.other, 300);
      expect(e.detailTotal, 1500, reason: '不算成本率的也算明細');
      expect(e.lines,
          {'p-cash': 1000, 'p-mobile': 500, 's-drink': 1200, 's-retail': 300},
          reason: '0 的不留');
      expect(e.toValues(), {
        'lines': {
          'p-cash': 1000.0,
          'p-mobile': 500.0,
          's-drink': 1200.0,
          's-retail': 300.0
        },
        'guests': 18,
        'note': '雨天',
      });
    });
    test('隱城、小城外（沒有分類）照原本送固定欄位', () {
      final v =
          RevenueEntry(bizDate: DateTime(2026, 12, 1), cash: 100, drinks: 100)
              .toValues();
      expect(v.containsKey('lines'), isFalse);
      expect(v['cash'], 100);
      expect(v['drinks_revenue'], 100);
    });
    test('從資料庫讀', () {
      final e = RevenueEntry.fromRow({
        'id': 'r1',
        'biz_date': '2026-12-01',
        'cash': 1000,
        'credit_card': 500,
        'drinks_revenue': 1200,
        'other_revenue': 300,
        'lines': {
          'p-cash': 1000,
          'p-mobile': 500,
          's-drink': 1200,
          's-retail': 300
        },
      });
      expect(e.lines!['s-retail'], 300);
      expect(e.other, 300);
      expect(RevenueEntry.fromRow({'id': 'r2', 'biz_date': '2026-12-01'}).lines,
          isNull);
    });
    test('月總表帶分類月合計', () {
      final s = summaryFromRows({'revenue': 1500}, null, DateTime(2026, 12),
          lines: {
            'lines': {'p-cash': 1000, 's-drink': 1500}
          });
      expect(s.lineAmounts, {'p-cash': 1000.0, 's-drink': 1500.0});
      expect(
          summaryFromRows({'revenue': 1}, null, DateTime(2026, 12)).lineAmounts,
          isNull,
          reason: '兩家店那一份不讀');
      expect(
          summaryFromRows({'revenue': 1}, null, DateTime(2026, 12),
              lines: const {}).lineAmounts,
          isEmpty,
          reason: '這個月還沒有營收');
    });
  });

  group('匯入、匯出照自己的分類', () {
    test('範本的欄位：日期、來客數、使用中的收款方式、營收分類、備註', () {
      expect(revenueImportColumns(multi: false, lines: _cafe), [
        '日期',
        '來客數',
        '現金',
        '信用卡',
        '行動支付',
        '外送平台',
        '飲品',
        '甜點',
        '輕食',
        '零售',
        '備註'
      ]);
      final x = Excel.decodeBytes(buildRevenueTemplate(
          multi: false, lines: _cafe, today: DateTime(2026, 12, 2)));
      final row =
          x['每日營收'].rows.first.map((c) => c?.value?.toString()).toList();
      expect(row, [
        '日期',
        '來客數',
        '現金',
        '信用卡',
        '行動支付',
        '外送平台',
        '飲品',
        '甜點',
        '輕食',
        '零售',
        '備註'
      ]);
      final sample =
          x['每日營收'].rows[1].map((c) => c?.value?.toString() ?? '').toList();
      expect(sample[2], '9800');
      expect(sample[6], '17200');
    });
    test('讀檔：欄名照分類名稱；送資料庫時放進 lines', () {
      final t = readRevenueTable([
        ['日期', '來客數', '現金', '信用卡', '外送平台', '飲品', '零售', '備註'],
        ['2025/10/01', '12', '1,200', '800', '', '1500', '500', '開幕'],
      ], lines: _cafe);
      expect(t.problem, isNull);
      final r = t.rows.single;
      expect(r.received, 2000);
      expect(r.toJson(), {
        'date': '2025-10-01',
        'guests': '12',
        'note': '開幕',
        'lines': {
          'p-cash': '1200',
          'p-card': '800',
          'p-uber': '',
          's-drink': '1500',
          's-retail': '500'
        },
      });
    });
    test('讀檔：看不懂的欄位說出範本的寫法', () {
      final t = readRevenueTable([
        ['日期', '現金', '酒水'],
        ['2025/10/01', '100', '100'],
      ], lines: _cafe);
      expect(t.problem, contains('「酒水」'));
      expect(t.problem, contains('現金、信用卡、行動支付、外送平台、飲品、甜點、輕食、零售'));
    });
    test('讀檔：收款方式和營收分類同名（舊資料）就不讀，請先改名', () {
      const dup = RevenueLineSet([
        RevenueLine(id: 'p-out', kind: 'pay', name: '外送', bucket: 'cash', sortOrder: 10),
        RevenueLine(id: 's-out', kind: 'sale', name: '外送', bucket: 'food', sortOrder: 10),
      ]);
      final t = readRevenueTable([
        ['日期', '外送'],
        ['2025/10/01', '100'],
      ], lines: dup);
      expect(t.rows, isEmpty);
      expect(t.problem, contains('同時對到兩個地方'));
    });
    test('隱城、小城外照原本的欄位', () {
      final t = readRevenueTable([
        ['日期', '現金', '酒水'],
        ['2025/10/01', '100', '100'],
      ]);
      expect(t.problem, isNull);
      expect(t.rows.single.toJson().containsKey('lines'), isFalse);
    });
    test('匯出：每個收款方式、營收分類各一欄；停用的有金額才列', () {
      final rows = [
        RevenueEntry.withLines(
            bizDate: DateTime(2025, 10, 1),
            lines: {'p-cash': 1000, 'p-old': 200, 's-drink': 1200},
            set: _cafe,
            guests: 9),
        RevenueEntry.withLines(
            bizDate: DateTime(2025, 10, 2),
            lines: {'p-card': 500, 's-sweet': 500},
            set: _cafe),
      ];
      final x =
          Excel.decodeBytes(buildRevenueXlsx(rows, multi: false, lines: _cafe));
      final head =
          x['每日營收'].rows.first.map((c) => c?.value?.toString()).toList();
      expect(head, [
        '日期',
        '星期',
        '來客數',
        '客單',
        '現金',
        '信用卡',
        '行動支付',
        '外送平台',
        '禮券',
        '收款合計',
        '飲品',
        '甜點',
        '輕食',
        '零售',
        '備註',
        '來源'
      ]);
      final d1 =
          x['每日營收'].rows[1].map((c) => c?.value?.toString() ?? '').toList();
      expect(d1[3], '133'); // 客單＝1,200 ÷ 9 位
      expect(d1[4], '1000');
      expect(d1[8], '200');
      expect(d1[9], '1200');
      final d2 =
          x['每日營收'].rows[2].map((c) => c?.value?.toString() ?? '').toList();
      expect(d2[3], ''); // 沒有來客：客單空白
      final m =
          x['月份彙總'].rows[1].map((c) => c?.value?.toString() ?? '').toList();
      // 客單只算有填來客的日子（第四份報告 Q11，ops 0208）：1,200 ÷ 9 位（原本 1,700 ÷ 9）
      expect(m.sublist(0, 5), ['2025-10', '2', '9', '133', '1700']);
    });
  });

  group('損益表', () {
    final s = MonthlySummary(
      month: DateTime(2026, 12),
      revenue: 3800,
      guests: 30,
      drinksRevenue: 2500,
      foodRevenue: 1100,
      drinkCost: 600,
      foodCost: 400,
      purchaseCost: 1000,
      lineAmounts: const {
        'p-cash': 1300,
        'p-card': 2500,
        's-drink': 2500,
        's-sweet': 800,
        's-light': 300,
        's-retail': 200
      },
    );
    test('營業收入照營收分類', () {
      expect([
        for (final l in revenueLines(s, multiLine: false, lineSet: _cafe))
          '${l.label} ${l.amount.round()}'
      ], [
        '飲品收入 2500',
        '甜點收入 800',
        '輕食收入 300',
        '零售收入 200'
      ]);
      expect([
        for (final l in revenueLines(s, multiLine: false)) l.label
      ], [
        '調酒收入',
        '餐食收入',
        '其他收入'
      ], reason: '沒有分類照原本');
    });
    test('進貨成本照店型叫', () {
      expect([for (final l in purchaseLines(s, storeKind: 'cafe')) l.label],
          ['飲品', '餐點']);
      expect([for (final l in purchaseLines(s)) l.label], ['酒水', '餐食']);
    });
  });

  group('進貨報價三類的名字照店型', () {
    test('兩家店（沒有店型）照舊叫酒類、餐食；公版的酒吧跟其他地方一樣叫酒水', () {
      expect(quoteGroupsFor(null), quoteGroups);
      expect(quoteGroupLabel('drink'), '酒類');
      expect([for (final g in quoteGroupsFor('bar')) g.$2], ['酒水', '餐食', '雜項']);
    });
    test('公版還沒選店型的店也叫酒水（試用報告 2026-12-02：進貨類別叫酒水、報價卻寫酒類）', () {
      expect([for (final g in quoteGroupsFor(null, saas: true)) g.$2], ['酒水', '餐食', '雜項']);
    });
    test('咖啡廳叫飲品、餐點；餐廳叫飲料、餐點；雜項都一樣', () {
      expect([for (final g in quoteGroupsFor('cafe')) g.$2], ['飲品', '餐點', '雜項']);
      expect(quoteGroupLabel('drink', 'restaurant'), '飲料');
      expect(quoteGroupLabel('food', 'other'), '餐點');
      expect(quoteGroupLabel('misc', 'cafe'), '雜項');
      // 代碼不變（存進資料庫的還是 drink／food／misc）
      expect([for (final g in quoteGroupsFor('cafe')) g.$1], ['drink', 'food', 'misc']);
    });
  });
}
