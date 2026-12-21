// 公版：進貨品項加進庫存、待入庫、叫貨單（ops 0203，修改清單 #50，老闆 2026-12-06）。
// 對品項（名字像不像、辨識建議、單位不同不帶數量）、現在剩多少、補到安全量、叫貨文字，
// 以及示範版的資料：確認入庫、待入庫、盤點之後才算、改進貨時沒變的行留著決定、叫貨單的廠商。品項、廠商都是虛構。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/stock_math.dart';

final _gin = Product('g', "Hendrick's Gin", '酒水', '瓶', parLevel: 2);
final _lemon = Product('l', '檸檬', '餐食', '顆', parLevel: 20);
final _tonic = Product('t', '通寧水 200ml', '酒水', '罐');

StockReceiveLine _line(String name, double qty,
        {String? unit, bool done = false, String? product, double? stock}) =>
    StockReceiveLine(
        itemId: name,
        name: name,
        qty: qty,
        unit: unit,
        done: done,
        productId: product,
        stockQty: stock);

void main() {
  group('單據上的品名對庫存品項', () {
    test('一樣、一個包含另一個、大小寫空白符號不管', () {
      expect(stockNameScore('檸檬', '檸檬'), 100);
      expect(stockNameScore('HENDRICKS GIN', "Hendrick's Gin"), 100);
      expect(stockNameScore('通寧水', '通寧水 200ml'), 80);
      expect(stockNameScore('檸檬', '琴酒'), 0);
      expect(stockNameScore('', '琴酒'), 0);
    });

    test('最像的排前面', () {
      expect(
          productsByLikeness('通寧水 1 箱', [_gin, _lemon, _tonic]).first.id, 't');
    });

    test('名字對得到、單位一樣（或單據沒寫）帶單據數量；單位不同留空請店員換算', () {
      expect(suggestReceive(_line('檸檬', 30, unit: '顆'), [_gin, _lemon]),
          ('l', 30.0));
      expect(suggestReceive(_line('檸檬', 30), [_gin, _lemon]), ('l', 30.0));
      expect(suggestReceive(_line('檸檬', 3, unit: '斤'), [_gin, _lemon]),
          ('l', null));
      expect(suggestReceive(_line('冰塊', 2, unit: '包'), [_gin, _lemon]), isNull);
    });

    test('同店同廠商確認過才能沿用不同名稱，辨識不能直接決定品項', () {
      final line = _line('通寧水 200ml 24入', 2, unit: '箱');
      expect(suggestReceive(line, [_tonic], hintProductId: 't', hintQty: 48), isNull);
      expect(
          suggestReceive(line, [_tonic], rememberedProductId: 't', hintProductId: 't', hintQty: 48),
          ('t', 48.0));
      expect(suggestReceive(line, [_tonic], rememberedProductId: 't', hintProductId: 'g', hintQty: 12), ('t', null));
      expect(
          suggestReceive(_line('琴酒', 6, unit: '瓶'), [_lemon],
              rememberedProductId: 'g', hintProductId: 'g', hintQty: 6),
          isNull);
    });

    test('相似品名供人確認，只有容量或包裝相同不算相似', () {
      final orange = Product('a', '橙酒 ORANGE', '酒水', '瓶');
      final gin = Product('b', '測試琴酒 700ml 6入', '酒水', '瓶');
      final line = _line('ORANGE 700ml 6入', 1, unit: '瓶');
      expect(similarStockProducts(line.name, [gin, orange, _gin], hintProductId: 'b'), [orange]);
      expect(suggestReceive(line, [gin, orange]), isNull);
      expect(suggestReceive(line, [gin, orange], rememberedProductId: 'a'), ('a', 1.0));
      expect(similarStockProducts('橙酒 ORANGF', [gin, orange]), [orange]);
      expect(similarStockProducts('通甯水', [_tonic]), [_tonic]);
      expect(suggestReceive(_line('通甯水', 1), [_tonic]), isNull);
      expect(similarStockProducts('薄荷葉', [gin, _gin, _tonic]), isEmpty);
    });

    test('相同容量可換算，容量不同不使用記憶和辨識建議', () {
      final p = Product('a', '橙酒 700ml', '酒水', '瓶');
      for (final spec in ['700 ML', '０．７Ｌ', '70cl', '0.7 公升', '700毫升', '700cc']) {
        expect(suggestReceive(_line('橙酒$spec', 3), [p]), ('a', 3.0), reason: spec);
      }
      for (final spec in ['1,000ml', '1L', '7L', '700g', '700ml + 50ml', '1Lx 6']) {
        final line = _line('橙酒$spec', 1);
        expect(stockSpecConflict(line.name, p.name), isTrue, reason: spec);
        expect(similarStockProducts(line.name, [p], hintProductId: p.id), isEmpty);
        expect(suggestReceive(line, [p], rememberedProductId: p.id, hintProductId: p.id, hintQty: 5), isNull);
      }
      final unitSpec = Product('b', '橙酒', '酒水', '700ml');
      final otherUnit = _line('橙酒', 1, unit: '1000ml');
      expect(suggestReceive(otherUnit, [unitSpec], rememberedProductId: 'b', hintProductId: 'b', hintQty: 3), isNull);
      expect(stockFitsLine(otherUnit, p), isFalse);
      expect(stockSpecConflict('粉 0.5kg', '粉 500g'), isFalse);
      expect(stockSpecConflict('粉 0.5kg', '粉 5kg'), isTrue);
      expect(normalizedStockName('茶 1.2'), isNot(normalizedStockName('茶 12')));
      expect(normalizedStockName('茶 12 24入'), isNot(normalizedStockName('茶 1224入')));
    });

    test('缺容量、同名多筆或記憶與同名品項不同，都不能自行決定', () {
      final line = _line('通寧水', 1);
      final a = Product('a', '通寧水', '酒水', '瓶');
      final b = Product('b', '通寧 水', '酒水', '瓶');
      expect(suggestReceive(line, [_tonic]), isNull);
      expect(similarStockProducts(line.name, [_tonic]), [_tonic]);
      expect(suggestReceive(line, [a, b], hintProductId: 'b'), isNull);
      expect(suggestReceive(line, [a, _tonic], rememberedProductId: 't'), isNull);
      expect(suggestReceive(line, [a, _tonic], hintProductId: 't', hintQty: 9), ('a', 1.0));
    });

    test('已經決定過的照舊；退貨帶負數', () {
      expect(
          suggestReceive(
              _line('檸檬', 30, done: true, product: 'l', stock: 25), [_lemon]),
          ('l', 25.0));
      expect(
          suggestReceive(_line('檸檬', 30, done: true), [_lemon]), (null, null));
      expect(suggestReceive(_line('檸檬', -5, unit: '顆'), [_lemon]), ('l', -5.0));
      expect(
          suggestReceive(_line('通寧水 200ml', -2, unit: '箱'), [_tonic],
              hintProductId: 't', hintQty: 48),
          ('t', -48.0));
    });
  });

  group('現在剩多少、叫多少', () {
    test('盤點＋之後入庫；不知道的是 null', () {
      final last = LastCount(1.5, DateTime(2026, 12, 1));
      expect(currentStockQty(last, const StockLevel(7.5, null, purchased: 6)),
          7.5);
      expect(currentStockQty(last, null), 1.5);
      expect(currentStockQty(null, const StockLevel(6, null, purchased: 6)), 6);
      expect(currentStockQty(null, const StockLevel(0, null)), isNull);
      // 沒盤過、進了又全退掉：剩 0（不是不知道），缺貨提醒、叫貨單才會列（Codex P2）
      expect(currentStockQty(null, const StockLevel(0, null, moved: true)), 0);
      expect(suggestOrderQty(3, currentStockQty(null, const StockLevel(0, null, moved: true))), 3);
      expect(currentStockQty(null, null), isNull);
    });

    test('補到安全量、無條件進位；夠的、沒設、不知道的不叫', () {
      expect(suggestOrderQty(2, 1.4), 1);
      expect(suggestOrderQty(20, 3), 17);
      expect(suggestOrderQty(20, 19.95), 1);
      expect(suggestOrderQty(2, 2), isNull);
      expect(suggestOrderQty(null, 0), isNull);
      expect(suggestOrderQty(2, null), isNull);
    });

    test('加進庫存的數量：兩位小數照實記（盤點的只到 0.1）', () {
      expect(parseReceiveQty('0.25'), 0.25);
      expect(parseReceiveQty(' 48 '), 48);
      expect(parseReceiveQty('0.125'), 0.13);
      expect(parseReceiveQty('-1'), isNull);
      expect(parseReceiveQty('100001'), isNull);
      expect(parseReceiveQty('abc'), isNull);
      expect(fmtReceiveQty(0.25), '0.25');
      expect(fmtReceiveQty(1.5), '1.5');
      expect(fmtReceiveQty(2), '2');
    });

    test('叫貨文字', () {
      expect(
        stockOrderText(
            '示範酒吧', '示範酒商A', [("Hendrick's Gin", 1, '瓶'), ('Campari', 2, '瓶')]),
        "示範酒商A 您好，這裡是示範酒吧，想跟您叫貨：\n・Hendrick's Gin 1 瓶\n・Campari 2 瓶\n麻煩回覆可以送貨的時間，謝謝！",
      );
      expect(stockOrderText('示範酒吧', null, [('檸檬', 1.5, '斤')]).split('\n').first,
          '您好，這裡是示範酒吧，想跟您叫貨：');
    });
  });

  group('示範版的資料', () {
    Future<String> buy(DemoRepository repo, List<PurchaseItem> items,
            {String vendor = '示範酒商C', bool negate = false}) =>
        repo.savePurchaseWithItems(
          purchase: NewPurchase(
            storeId: 'yc',
            purchaseDate: bizToday(),
            categoryCode: 'yc_drink',
            vendorName: vendor,
            amount: negate ? -1000 : 1000,
            paidBy: 'vendor',
            clientRequestId: 'r-$vendor-${items.length}-$negate',
          ),
          items: items,
          negate: negate,
        );

    test('存好的進貨列在待入庫；確認後加進庫存、不再列；叫貨單照最近一次的廠商', () async {
      final repo = DemoRepository();
      final before = (await repo.latestStock('yc'))['p1']?.qty ?? 0;
      final id = await buy(repo, [
        PurchaseItem(name: "Hendrick's Gin", qty: 2, unit: '瓶', unitPrice: 400),
        PurchaseItem(name: '運費', qty: 1, unitPrice: 100),
        PurchaseItem(name: '其他差額（運費、稅、折讓）', qty: 1, unitPrice: 100),
      ]);
      final pending = await repo.pendingStockPurchases(
          'yc', bizToday().subtract(const Duration(days: 30)));
      expect([for (final p in pending) (p.id, p.items, p.vendor)],
          [(id, 2, '示範酒商C')]);

      final lines = await repo.stockReceiveLines(id);
      expect([for (final l in lines) l.name], ["Hendrick's Gin", '運費'],
          reason: '「其他差額」那一行不列');
      expect(
          await repo.receiveStock(
              id, [StockReceiveDecision(lines[0].itemId, 'p1', 2)]),
          1);
      expect((await repo.latestStock('yc'))['p1']!.qty, before + 2);
      expect(
          (await repo.pendingStockPurchases('yc', bizToday())).single.items, 1,
          reason: '運費還沒決定');
      await repo.receiveStock(
          id, [StockReceiveDecision(lines[1].itemId, null, null)]);
      expect(await repo.pendingStockPurchases('yc', bizToday()), isEmpty);
      expect(
          (await repo.stockReceiveLines(id))
              .map((l) => (l.done, l.productId, l.stockQty))
              .toList(),
          [(true, 'p1', 2.0), (true, null, null)]);
      expect((await repo.stockOrderVendors('yc'))['p1'], '示範酒商C');
    });

    test('改進貨：沒變的那一行留著入庫的決定，換了的那一行回到待入庫', () async {
      final repo = DemoRepository();
      final items = [
        PurchaseItem(name: "Hendrick's Gin", qty: 2, unit: '瓶', unitPrice: 400),
        PurchaseItem(name: '檸檬', qty: 10, unit: '顆', unitPrice: 5),
      ];
      final id = await buy(repo, items, vendor: '改單測試');
      final lines = await repo.stockReceiveLines(id);
      await repo.receiveStock(id, [
        StockReceiveDecision(lines[0].itemId, 'p1', 2),
        StockReceiveDecision(lines[1].itemId, 'p5', 10),
      ]);
      await repo.savePurchaseWithItems(
        purchaseId: id,
        purchase: NewPurchase(
            storeId: 'yc',
            purchaseDate: bizToday(),
            categoryCode: 'yc_drink',
            amount: 1000,
            paidBy: 'vendor',
            clientRequestId: 'x'),
        items: [
          items[0],
          PurchaseItem(name: '檸檬', qty: 12, unit: '顆', unitPrice: 5)
        ],
      );
      final after = await repo.stockReceiveLines(id);
      expect([for (final l in after) l.done], [true, false]);
    });

    test('範例酒吧的叫貨單一開始就有之前的廠商；確認入庫要選品項、數量不能是 0', () async {
      final repo = DemoRepository();
      expect((await repo.stockOrderVendors('yc'))['p3'], '示範酒商B');
      final id = await buy(
          repo, [PurchaseItem(name: '檸檬', qty: 10, unit: '顆', unitPrice: 5)],
          vendor: '示範水果行');
      final l = (await repo.stockReceiveLines(id)).single;
      expect(
          () =>
              repo.receiveStock(id, [StockReceiveDecision(l.itemId, 'p5', 0)]),
          throwsException);
      expect(() => repo.receiveStock(id, []), throwsException);
    });

    test('退貨：數量是負的，確認後從庫存扣掉', () async {
      final repo = DemoRepository();
      final before = (await repo.latestStock('yc'))['p5']?.qty ?? 0;
      final id = await buy(
          repo, [PurchaseItem(name: '檸檬', qty: 5, unit: '顆', unitPrice: 5)],
          vendor: '退貨', negate: true);
      final l = (await repo.stockReceiveLines(id)).single;
      expect(l.qty, -5);
      await repo.receiveStock(id, [StockReceiveDecision(l.itemId, 'p5', -5)]);
      expect((await repo.latestStock('yc'))['p5']!.qty, before - 5);
    });

    test('沒盤過的品項進了又全退掉：剩 0、算有紀錄', () async {
      final repo = DemoRepository();
      final id = await buy(repo, [
        PurchaseItem(name: '薄荷葉', qty: 2, unit: '盒', unitPrice: 50),
        PurchaseItem(name: '薄荷葉退', qty: 2, unit: '盒', unitPrice: 50),
      ], vendor: '全退');
      final lines = await repo.stockReceiveLines(id);
      await repo.receiveStock(id, [
        StockReceiveDecision(lines[0].itemId, 'p6', 2),
        StockReceiveDecision(lines[1].itemId, 'p6', -2),
      ]);
      final level = (await repo.latestStock('yc'))['p6']!;
      expect((level.qty, level.moved), (0.0, true));
      expect(currentStockQty(null, level), 0);
    });
  });
}
