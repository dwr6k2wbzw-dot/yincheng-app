// 掌燈的入庫頁：以前入過庫存的不用再重複選（老闆 2026-12-27）。品項、廠商都是虛構或市售商品名，沒有真實資料。
// AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/stock_receive_prefill_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/quote_book.dart';
import 'package:yincheng_ops/data/stock_receive_history.dart';
import 'package:yincheng_ops/screens/stock_receive_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/number_field.dart';

final _owner = Membership(storeId: 'yc', storeName: '示範酒吧', role: Role.owner, displayName: '阿本');
const _apricot = '勒薩多-杏桃 LUXARDO APRICOT';

/// 資料庫還沒更新到 0379
class _NoHistory extends DemoRepository {
  @override
  Future<StockReceiveHistory> stockReceiveHistory(String storeId, String purchaseId) async => throw Exception('沒有這個函式');
}

var _n = 0;
Future<String> _buy(DemoRepository repo, List<PurchaseItem> items, {String category = 'yc_drink', String vendor = '示範酒商C'}) =>
    repo.savePurchaseWithItems(
      purchase: NewPurchase(
        storeId: 'yc', purchaseDate: bizToday(), categoryCode: category,
        vendorName: vendor, amount: 1000, paidBy: 'vendor', clientRequestId: 'prefill-${_n++}',
      ),
      items: items,
    );
PurchaseItem _item(String name, double qty, [String? unit = '瓶']) => PurchaseItem(name: name, qty: qty, unit: unit, unitPrice: 100);

/// 上次：琴酒入庫、運費選不入庫存
Future<void> _before(DemoRepository repo, {double qty = 3, String unit = '瓶', double? stock}) async {
  final id = await _buy(repo, [_item("Hendrick's Gin", qty, unit), _item('宅配運費', 1, null)]);
  await repo.receiveStock(id, [StockReceiveDecision('$id#0', 'p1', stock ?? qty), StockReceiveDecision('$id#1', null, null)]);
}

/// 外面多包一頁，離開時看得出有沒有真的離開
Future<void> _open(WidgetTester tester, DemoRepository repo, String id, {String? category = 'yc_drink'}) async {
  SharedPreferences.setMockInitialValues({});
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比內建中文字型高一點
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = const Size(390 * 3, 1200 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          key: UniqueKey(),
          theme: buildTheme(StorePalette.gold),
          home: Builder(
              builder: (c) => Scaffold(
                  body: TextButton(
                      onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(
                          builder: (_) => StockReceiveScreen(membership: _owner, purchaseId: id, categoryCode: category))),
                      child: const Text('外面那一頁')))))));
  await tester.tap(find.text('外面那一頁'));
  await tester.pumpAndSettle();
}

/// 按一下、等畫面停下來；「都打勾」之後半秒內再按不算（連按兩下），所以多等一下
Future<void> _press(WidgetTester tester, Finder at) async {
  await tester.tap(at);
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _tap(WidgetTester tester, String key) => _press(tester, find.byKey(Key(key)));

const _all = Key('stock-receive-check-all');

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('以前入過的一打開就打好勾，新品照這張單的類別放，一顆按鈕全部打勾', (tester) async {
    final repo = DemoRepository();
    await _before(repo);
    final id = await _buy(repo, [_item("Hendrick's Gin", 2), _item('宅配運費', 1, null), _item(_apricot, 1), _item('(B)六號日本琴酒 ROKU 700ML 6人/', 1)]);
    await _open(tester, repo, id);
    expect(find.text('以前入過的 1 項已經打勾'), findsOneWidget);
    expect(find.text("加進「Hendrick's Gin」 2\u00a0瓶"), findsOneWidget);
    expect(find.text('加進庫存・已確認 1／4 行'), findsOneWidget);
    expect(find.text('不入庫存・以前也是'), findsOneWidget);
    expect(find.text('新品・加到「酒水」 1\u00a0瓶'), findsOneWidget);
    expect(find.text('新品・加到「酒水」 1\u00a0瓶\n品名用「六號日本琴酒 ROKU 700ML」'), findsOneWidget);

    await _press(tester, find.text('帶好的 3 項都打勾'));
    expect(find.byKey(_all), findsNothing);
    expect(find.text('加進庫存・已確認 4／4 行'), findsOneWidget);
    expect((await repo.products('yc')).any((p) => p.name == _apricot), isFalse, reason: '按存之前還沒建');
    await _tap(tester, 'stock-receive-save');
    await tester.pump(const Duration(seconds: 5));
    final made = (await repo.products('yc')).where((p) => p.name == _apricot || p.name == '六號日本琴酒 ROKU 700ML').toList();
    expect({for (final p in made) (p.category, p.unit)}, {('酒水', '瓶')});
    expect(made, hasLength(2));
    expect([for (final l in await repo.stockReceiveLines(id)) (l.done, l.stockQty)], [(true, 2.0), (true, null), (true, 1.0), (true, 1.0)]);

    // 下一次同一家再送一樣的：全部都打好勾了，只剩運費
    final again = await _buy(repo, [_item(_apricot, 2), _item('(B)六號日本琴酒 ROKU 700ML 6入/', 1), _item('宅配運費', 1, null)]);
    await _open(tester, repo, again);
    expect(find.text('加進庫存・已確認 2／3 行'), findsOneWidget);
    expect(find.byKey(_all), findsNothing, reason: '只剩一項，點那一行就好');
  });

  testWidgets('預覽用的那張單（&receive=1）：每一種樣子都有，Tanqueray Ten 不會帶成 Tanqueray', (tester) async {
    final repo = DemoRepository();
    await repo.demoSeedReceive();
    final id = (await repo.pendingStockPurchases('yc', bizToday().subtract(const Duration(days: 30)))).single.id;
    await _open(tester, repo, id);
    for (final what in [
      '以前入過的 3 項已經打勾',
      "加進「Hendrick's Gin」 2\u00a0瓶",
      '加進「Campari」 2\u00a0瓶',
      '加進「通寧水 200ml」 48\u00a0罐\n照以前 1 箱算 24\u00a0罐',
      '加進「君度橙酒 COINTREAU 700ML」 1\u00a0瓶',
      '新品・加到「酒水」 1\u00a0瓶\n品名用「六號日本琴酒 ROKU 700ML」',
      '有相似品項，請確認',
      '不入庫存・以前也是',
      '帶好的 5 項都打勾',
      '加進庫存・已確認 3／9 行',
    ]) {
      expect(find.text(what), findsOneWidget, reason: what);
    }
    expect(find.text('新品・加到「酒水」 1\u00a0瓶'), findsNWidgets(2)); // Tanqueray Ten、杏桃
  });

  test('確認入庫過的，進貨單價表自己就有，不用再選一次；不入庫存的才問', () async {
    final repo = DemoRepository();
    final id = await _buy(repo, [_item(_apricot, 1), _item('宅配紙箱', 1, '個')]);
    Future<Map<String, bool>> pending() async =>
        {for (final q in (await QuoteBook.load(repo, _owner)).quotes) if (q.name == _apricot || q.name == '宅配紙箱') q.name: q.pending};
    expect(await pending(), {_apricot: true, '宅配紙箱': true});
    await repo.receiveStock(id, [StockReceiveDecision('$id#0', 'p1', 1), StockReceiveDecision('$id#1', null, null)]);
    expect(await pending(), {_apricot: false, '宅配紙箱': true});
  });

  testWidgets('打好勾的沒動過就離開，不用問；動過才問', (tester) async {
    final repo = DemoRepository();
    await _before(repo);
    final id = await _buy(repo, [_item("Hendrick's Gin", 2), _item(_apricot, 1)]);
    await _open(tester, repo, id);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('外面那一頁'), findsOneWidget);
    expect((await repo.stockReceiveLines(id)).any((l) => l.done), isFalse);

    await _open(tester, repo, id);
    await _tap(tester, 'stock-receive-check-$id#1');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unsaved-leave')), findsOneWidget);
  });

  testWidgets('自己拿掉勾的，「都打勾」不會又勾回來', (tester) async {
    final repo = DemoRepository();
    await _before(repo);
    final id = await _buy(repo, [_item("Hendrick's Gin", 2), _item(_apricot, 1), _item('食用冰塊', 1, '包')]);
    await _open(tester, repo, id);
    await _tap(tester, 'stock-receive-check-$id#0');
    await _press(tester, find.text('帶好的 2 項都打勾'));
    expect(find.text('加進庫存・已確認 2／3 行'), findsOneWidget);
    await _tap(tester, 'stock-receive-check-$id#0');
    expect(find.text('加進庫存・已確認 3／3 行'), findsOneWidget);
  });

  testWidgets('「都打勾」連按兩下：第二下不會按到後面那一行（按鈕按完就收起來）', (tester) async {
    final repo = DemoRepository();
    final id = await _buy(repo, [for (var i = 1; i <= 24; i++) _item('示範新品$i號', 1)]);
    await _open(tester, repo, id);
    for (final x in [195.0, 40.0]) {
      final at = Offset(x, tester.getTopLeft(find.byKey(_all)).dy + 4); // 收起來之後，這裡是某一行（右邊點開、左邊是打勾）
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('stock-receive-line-ok')), findsNothing, reason: '沒有打開某一行');
      expect(find.text('加進庫存・已確認 24／24 行'), findsOneWidget, reason: '沒有拿掉勾');
      await tester.pump(const Duration(milliseconds: 500));
      if (x == 195) {
        await _open(tester, repo, id);
      }
    }
    // 過一下就能照常點
    await tester.tapAt(tester.getCenter(find.byIcon(Icons.check_circle).first));
    await tester.pumpAndSettle();
    expect(find.text('加進庫存・已確認 23／24 行'), findsOneWidget);
  });

  testWidgets('第一次出現的配送費：先帶「不入庫存」，按「都打勾」也不會變成庫存品項（GPT 驗收 PQ27-06）', (tester) async {
    final repo = DemoRepository();
    final id = await _buy(repo, [_item(_apricot, 1), _item('配送費', 1, null), _item('宅配費(冷藏)', 1, '式')]);
    await _open(tester, repo, id);
    expect(find.text('不入庫存・費用不算庫存'), findsNWidgets(2));
    await _tap(tester, 'stock-receive-check-all');
    await _tap(tester, 'stock-receive-save');
    await tester.pump(const Duration(seconds: 5));
    expect([for (final l in await repo.stockReceiveLines(id)) (l.done, l.stockQty)], [(true, 1.0), (true, null), (true, null)]);
    expect((await repo.products('yc')).where((p) => p.name.contains('費')), isEmpty);
    expect((await QuoteBook.load(repo, _owner)).quotes.where((q) => q.name.contains('費')), isEmpty);
    // 下一次照自己選過的
    final again = await _buy(repo, [_item('配送費', 1, null)]);
    await _open(tester, repo, again);
    expect(find.text('不入庫存・以前也是'), findsOneWidget);
  });

  testWidgets('新品點開：類別已經選好，要改再點', (tester) async {
    final repo = DemoRepository();
    final id = await _buy(repo, [_item(_apricot, 1)], category: 'yc_food');
    await _open(tester, repo, id, category: 'yc_food');
    expect(find.text('新品・加到「餐食」 1\u00a0瓶'), findsOneWidget);
    await _tap(tester, 'stock-receive-line-$id#0');
    await tester.tap(find.text('酒水'));
    await tester.pumpAndSettle();
    await _tap(tester, 'stock-receive-line-ok');
    expect(find.text('新品・加到「酒水」 1\u00a0瓶'), findsOneWidget);
    expect(find.text('加進庫存・已確認 1／1 行'), findsOneWidget);
  });

  testWidgets('同一張單兩行同一個新品：一次打勾只建一個', (tester) async {
    final repo = DemoRepository();
    final id = await _buy(repo, [_item(_apricot, 1), _item(_apricot, 2)]);
    await _open(tester, repo, id);
    await _tap(tester, 'stock-receive-check-all');
    await _tap(tester, 'stock-receive-save');
    await tester.pump(const Duration(seconds: 5));
    final made = (await repo.products('yc')).singleWhere((p) => p.name == _apricot);
    expect((await repo.latestStock('yc'))[made.id]?.qty, 3);
  });

  testWidgets('數量比以前多很多：不先打勾、不跟著一次打勾，寫出以前最多幾個', (tester) async {
    final repo = DemoRepository();
    await _before(repo);
    final id = await _buy(repo, [_item("Hendrick's Gin", 30), _item(_apricot, 1), _item('食用冰塊', 1, '包')]);
    await _open(tester, repo, id);
    expect(find.text("加進「Hendrick's Gin」 30\u00a0瓶\n以前一次最多 3\u00a0瓶"), findsOneWidget);
    await _tap(tester, 'stock-receive-check-all');
    expect(find.text('加進庫存・已確認 2／3 行'), findsOneWidget);
    await _tap(tester, 'stock-receive-check-$id#0');
    expect(find.text('加進庫存・已確認 3／3 行'), findsOneWidget);
  });

  testWidgets('單據寫瓶、以前 1 瓶卻入 12 瓶：寫出來，不先打勾、不跟著一次打勾（Codex #560）', (tester) async {
    final repo = DemoRepository();
    await _before(repo, qty: 1, stock: 12);
    final id = await _buy(repo, [_item("Hendrick's Gin", 2), _item(_apricot, 1), _item('食用冰塊', 1, '包')]);
    await _open(tester, repo, id);
    expect(find.text("加進「Hendrick's Gin」 2\u00a0瓶\n以前 1 瓶入 12\u00a0瓶"), findsOneWidget);
    await _tap(tester, 'stock-receive-check-all');
    expect(find.text('加進庫存・已確認 2／3 行'), findsOneWidget);
  });

  testWidgets('整箱的：以前 1 箱算幾瓶記得；第一次進的要點開確認單位', (tester) async {
    final repo = DemoRepository();
    await _before(repo, qty: 2, unit: '箱', stock: 12);
    final id = await _buy(repo, [_item("Hendrick's Gin", 3, '箱'), _item('氣泡水 330ml', 2, '箱')]);
    await _open(tester, repo, id);
    expect(find.text("加進「Hendrick's Gin」 18\u00a0瓶\n照以前 1 箱算 6\u00a0瓶"), findsOneWidget);
    expect(find.text('加進庫存・已確認 1／2 行'), findsOneWidget);
    expect(find.text('新品・整箱的，點開確認單位'), findsOneWidget);
    await _tap(tester, 'stock-receive-check-$id#1');
    expect(tester.widget<NumberField>(find.byKey(const Key('stock-receive-qty'))).controller!.text, '2');
    await _tap(tester, 'stock-receive-unit-罐');
    expect(find.text('單據寫「箱」，庫存用「罐」算，請換算成幾罐'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('stock-receive-qty')), '48');
    await _tap(tester, 'stock-receive-line-ok');
    expect(find.text('新品・加到「酒水」 48\u00a0罐'), findsOneWidget);
  });

  testWidgets('單據沒寫單位的新品：點開按一下單位就好，數量照單據', (tester) async {
    final repo = DemoRepository();
    final id = await _buy(repo, [_item('食用冰塊', 3, null)]);
    await _open(tester, repo, id);
    expect(find.text('新品・沒寫單位，點開填好'), findsOneWidget);
    await _tap(tester, 'stock-receive-line-$id#0');
    await _tap(tester, 'stock-receive-unit-包');
    await _tap(tester, 'stock-receive-line-ok');
    expect(find.text('新品・加到「酒水」 3\u00a0包'), findsOneWidget);
  });

  testWidgets('品名看不清楚：點開直接打品名，不會用「看不清楚」建品項', (tester) async {
    final repo = DemoRepository();
    final id = await _buy(repo, [_item('看不清楚（像是葡萄柚）', 5, '顆')], category: 'yc_food');
    await _open(tester, repo, id, category: 'yc_food');
    expect(find.text('品名看不清楚，點開打品名'), findsOneWidget);
    await _tap(tester, 'stock-receive-line-$id#0');
    await _tap(tester, 'stock-receive-line-ok');
    expect(find.text('請填寫品名'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '庫存品名'), '葡萄柚');
    await _tap(tester, 'stock-receive-line-ok');
    expect(find.text('新品・加到「餐食」 5\u00a0顆\n品名用「葡萄柚」'), findsOneWidget);
  });

  testWidgets('AI 自己也沒把握是哪一樣的（疑似 …）：不打勾、不直接當新品，點開看一下', (tester) async {
    final repo = DemoRepository();
    await _before(repo);
    final id = await _buy(repo, [_item("Hendrick's Gin（疑似 Orbium）", 1), _item('柳橙（模糊，疑似血橙）', 5, '顆'), _item(_apricot, 1)], category: 'yc_food');
    await _open(tester, repo, id, category: 'yc_food');
    expect(find.text('有相似品項，請確認'), findsOneWidget);
    expect(find.text('品名不確定，點開看一下'), findsOneWidget);
    expect(find.text('打勾後就能存'), findsOneWidget);
    await _tap(tester, 'stock-receive-line-$id#1');
    await _tap(tester, 'stock-receive-line-ok');
    expect(find.text('新品・加到「餐食」 5\u00a0顆\n品名用「柳橙」'), findsOneWidget);
  });

  testWidgets('入庫時把「Tanqueray（疑似 Ten）」確認成 Tanqueray Ten：單價表也叫這個名字，跟 Tanqueray 各有各的價錢（GPT 第三輪）', (tester) async {
    final repo = DemoRepository();
    Future<Map<String, double>> prices() async =>
        {for (final q in (await QuoteBook.load(repo, _owner)).quotes) if (q.listed && q.name.contains('Tanqueray')) q.name: q.price};
    PurchaseItem gin(String name, double price) => PurchaseItem(name: name, qty: 1, unit: '瓶', unitPrice: price);
    Future<void> receive(String name, double price, {String? as}) async {
      final id = await _buy(repo, [gin(name, price)]);
      await _open(tester, repo, id);
      if (as != null) {
        await _tap(tester, 'stock-receive-line-$id#0');
        await _tap(tester, 'stock-receive-new-product');
        await tester.enterText(find.widgetWithText(TextField, '庫存品名'), as);
        await _tap(tester, 'stock-receive-line-ok');
      } else {
        await _tap(tester, 'stock-receive-check-$id#0');
      }
      await _tap(tester, 'stock-receive-save');
      await tester.pump(const Duration(seconds: 5));
    }

    await receive('Tanqueray', 101);
    await receive('Tanqueray（疑似 Ten）', 201, as: 'Tanqueray Ten');
    expect(await prices(), {'Tanqueray': 101, 'Tanqueray Ten': 201});
    expect({for (final p in await repo.products('yc')) if (p.name.contains('Tanqueray')) p.name}, {'Tanqueray', 'Tanqueray Ten'});
    await receive('Tanqueray Ten', 260); // 下一張寫清楚了：同一項，只有價錢變
    expect(await prices(), {'Tanqueray': 101, 'Tanqueray Ten': 260});
  });

  testWidgets('讀不到以前的紀錄：照樣能入庫，只是不會先打勾', (tester) async {
    final repo = _NoHistory();
    final id = await _buy(repo, [_item("Hendrick's Gin", 2)]);
    await _open(tester, repo, id, category: null);
    expect(find.text('打勾的才會加進庫存'), findsOneWidget);
    expect(find.text('打勾後就能存'), findsOneWidget);
    await _tap(tester, 'stock-receive-check-$id#0');
    expect(find.text('加進庫存・已確認 1／1 行'), findsOneWidget);
  });
}
