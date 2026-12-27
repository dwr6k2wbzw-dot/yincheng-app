// 第一次進的品項要不要放進進貨報價、讀錯字的併成一項、這家不進報價（老闆 2026-12-27）
//   flutter test --platform chrome test/quote_ask_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/purchase_items_math.dart';
import 'package:yincheng_ops/data/quote_book.dart';
import 'package:yincheng_ops/screens/purchase_quotes_card.dart';
import 'package:yincheng_ops/screens/purchases_screen.dart';
import 'package:yincheng_ops/screens/vendor_contacts_screen.dart';
import 'package:yincheng_ops/theme.dart';

const _png = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

class _Repo extends DemoRepository {
  bool down = false; // 存報價的決定時斷線
  List<PurchaseItem> slip = [];
  double total = 6300;
  @override
  Future<Map<String, String>> savePurchaseQuoteEdits(String storeId, List<QuoteEdit> edits,
      {Map<String, String?> seen = const {}, List<String> gone = const []}) async {
    if (down) throw Exception('message: 網路斷了，請再試一次,');
    return super.savePurchaseQuoteEdits(storeId, edits, seen: seen, gone: gone);
  }

  @override
  Future<SlipReading> readSlip(String storeId, String image) async => SlipReading(vendor: '示範酒商A', total: total, category: '酒水', items: slip);
}

Future<(_Repo, Membership)> _login(WidgetTester tester, [String who = 'owner@demo']) async {
  SharedPreferences.setMockInitialValues({});
  final repo = _Repo();
  await tester.runAsync(() => repo.signIn(who, 'demo'));
  final ms = (await tester.runAsync(() => repo.myMemberships()))!;
  return (repo, ms.firstWhere((m) => m.storeId == 'yc'));
}

Future<void> _pump(WidgetTester tester, _Repo repo, Membership m, Widget w) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 2600);
  addTearDown(tester.view.reset);
  final nav = GlobalKey<NavigatorState>();
  await tester.pumpWidget(AppScope(
      state: AppState(repo)..current = m,
      child: MaterialApp(navigatorKey: nav, theme: buildTheme(StorePalette.gold), home: const Scaffold(body: Text('上一頁')))));
  nav.currentState!.push(MaterialPageRoute(builder: (_) => w));
  await tester.pumpAndSettle();
}

Widget _card(Membership m) => Scaffold(body: SingleChildScrollView(child: PurchaseQuotesCard(membership: m)));
Finder _ask(String pick, String name, [String unit = '瓶']) => find.byKey(Key('quote-ask-$pick-${quoteKey(name, unit)}'));
/// 按一下、等它存好；同一項半秒內再按不算（連按兩下），所以多等一下
Future<void> _press(WidgetTester tester, Finder button) async {
  await tester.tap(button);
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 500));
}

/// 報價表最上面那一行點下去，從下面滑出來選
Future<void> _choose(WidgetTester tester) => _press(tester, find.byKey(const Key('quote-pending')));

Future<List<ItemQuote>> _quotes(WidgetTester tester, _Repo repo, Membership m) async =>
    (await tester.runAsync(() => QuoteBook.load(repo, m)))!.quotes;

const _syrup = '接骨木花糖漿 750ml', _typo = '薩丁尼亞香挑木利口酒 700ml', _myrtle = '薩丁尼亞香桃木利口酒 700ml';

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('報價表最上面一行提醒，點了從下面選：選了馬上生效，再按一次可以反悔；選完那一行就不見', (tester) async {
    final (repo, m) = await _login(tester);
    await _pump(tester, repo, m, _card(m));
    expect(find.text('第一次進的 2 項，要放進來嗎？'), findsOneWidget);
    expect(find.text(_syrup), findsNothing, reason: '還沒決定的不在報價表上');
    expect(tester.getTopRight(find.text('選一下')).dx, lessThan(tester.view.physicalSize.width / tester.view.devicePixelRatio / 2),
        reason: '放左邊：右邊剛好會被「新增進貨」蓋住（GPT 驗收第二輪）');
    await _choose(tester);
    expect(find.text('跟「$_myrtle」很像'), findsOneWidget);
    expect(_ask('same', _syrup), findsNothing); // 沒有很像的就只有加入、不用
    Future<bool> listed() async => (await _quotes(tester, repo, m)).firstWhere((x) => x.name == _syrup).listed;
    await _press(tester, _ask('add', _syrup));
    expect(find.text('剩下 1 項晚點再選'), findsOneWidget);
    expect(await listed(), isTrue);
    await _press(tester, _ask('add', _syrup));
    expect(find.text('晚點再選'), findsOneWidget);
    expect(await listed(), isFalse);
    await _press(tester, _ask('add', _syrup));
    await tester.tap(find.byKey(const Key('quote-ask-later')));
    await tester.pumpAndSettle();
    expect(find.text('第一次進的 1 項，要放進來嗎？'), findsOneWidget);
    expect(find.text(_syrup), findsOneWidget, reason: '選好的在報價表上了');
    await _choose(tester);
    await _press(tester, _ask('same', _typo));
    await tester.tap(find.byKey(const Key('quote-ask-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quote-pending')), findsNothing);
    final q = await _quotes(tester, repo, m);
    expect(q.where((x) => x.pending), isEmpty);
    expect(q.firstWhere((x) => x.name == _myrtle).keys, contains(quoteKey(_typo, '瓶')));
  });

  testWidgets('連按兩下「選一下」：第二下按到外面變暗的地方，不會打開又馬上關掉（GPT 第二輪 PQ27-R2-04）', (tester) async {
    final (repo, m) = await _login(tester);
    await _pump(tester, repo, m, _card(m));
    final at = tester.getCenter(find.byKey(const Key('quote-pending')));
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quote-ask-later')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tapAt(at); // 過一下再點外面，照樣可以關
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quote-ask-later')), findsNothing);
  });

  testWidgets('順手改品名：改好就加入，用改過的名字；空著按會說要填（GPT 驗收 PQ27-14）', (tester) async {
    final (repo, m) = await _login(tester);
    await _pump(tester, repo, m, _card(m));
    await _choose(tester);
    await tester.tap(find.byKey(Key('quote-ask-rename-${quoteKey(_syrup, '瓶')}')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('quote-ask-name')), ' ');
    await tester.tap(find.byKey(const Key('quote-ask-name-ok')));
    await tester.pumpAndSettle();
    expect(find.text('請填品名'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('quote-ask-name')), '接骨木糖漿');
    await tester.pumpAndSettle();
    expect(find.text('請填品名'), findsNothing);
    await tester.tap(find.byKey(const Key('quote-ask-name-ok')));
    await tester.pumpAndSettle();
    expect(find.text('接骨木糖漿'), findsOneWidget);
    expect((await _quotes(tester, repo, m)).firstWhere((x) => x.name == '接骨木糖漿').listed, isTrue);
  });

  testWidgets('沒存到：原因寫在那一項下面，還是沒選的樣子', (tester) async {
    final (repo, m) = await _login(tester);
    await _pump(tester, repo, m, _card(m));
    await _choose(tester);
    repo.down = true;
    await _press(tester, _ask('add', _syrup));
    expect(find.textContaining('網路斷了'), findsOneWidget);
    expect(find.text('晚點再選'), findsOneWidget);
    repo.down = false;
    await _press(tester, _ask('add', _syrup));
    expect(find.textContaining('網路斷了'), findsNothing);
    expect(find.text('剩下 1 項晚點再選'), findsOneWidget);
  });

  testWidgets('正職看不到待確認，也不會出現在他的報價表', (tester) async {
    final (repo, m) = await _login(tester, 'staff@demo');
    await _pump(tester, repo, m, _card(m));
    expect(find.byKey(const Key('quote-pending')), findsNothing);
    expect(find.text(_syrup), findsNothing);
  });

  testWidgets('改了單位、類別：併在一起的其他寫法跟著，不會又跑出一項（Codex #560）', (tester) async {
    final (repo, m) = await _login(tester);
    await _pump(tester, repo, m, _card(m));
    final keys = {quoteKey("Hendrick's Gin 700ml", '瓶'), quoteKey('Hendricks Gin 700ml 12人/箱', '瓶')};
    Future<List<ItemQuote>> gins() async => [for (final q in await _quotes(tester, repo, m)) if (q.keys.any(keys.contains)) q];
    await tester.tap(find.text("Hendrick's Gin 700ml"));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '單位'), '支');
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    expect([for (final q in await gins()) (q.unit, q.keys.length)], [('支', 2)]);
    await tester.pump(const Duration(seconds: 5));
    await tester.tap(find.text("Hendrick's Gin 700ml"));
    await tester.pumpAndSettle();
    await tester.tap(find.text('搬到雜項'));
    await tester.pumpAndSettle();
    expect([for (final q in await gins()) (q.group, q.unit, q.keys.length)], [('misc', '支', 2)]);
  });

  testWidgets('打開之後別台拆開了：這台存不進去、換成最新的，不會蓋掉（Codex #560）', (tester) async {
    final (repo, m) = await _login(tester);
    await _pump(tester, repo, m, _card(m));
    await tester.tap(find.text("Hendrick's Gin 700ml"));
    await tester.pumpAndSettle();
    final other = quoteKey('Hendricks Gin 700ml 12人/箱', '瓶');
    final now = (await _quotes(tester, repo, m)).firstWhere((q) => q.keys.contains(other));
    await repo.savePurchaseQuoteEdits('yc', now.toSplit(other), seen: now.seen); // 別台
    await tester.enterText(find.widgetWithText(TextField, '品名'), '亨利爵士');
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('剛剛有人改過這一項'), findsOneWidget);
    expect(find.text('Hendricks Gin 700ml 12人/箱'), findsOneWidget, reason: '重讀了，看得到別台拆開的');
    expect((await _quotes(tester, repo, m)).any((q) => q.name == '亨利爵士'), isFalse);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('待確認：別台先選好了，這台按下去不會蓋掉；自己選過的可以反悔再選別的', (tester) async {
    final (repo, m) = await _login(tester);
    await _pump(tester, repo, m, _card(m));
    await _choose(tester);
    final q = (await _quotes(tester, repo, m)).firstWhere((q) => q.name == _syrup);
    await repo.savePurchaseQuoteEdits('yc', q.toHide(), seen: q.seen); // 別台按了不用
    await _press(tester, _ask('add', _syrup));
    expect(find.textContaining('剛剛有人改過這一項'), findsOneWidget);
    expect(find.text('第一次進的 1 項，要放進來嗎？'), findsOneWidget, reason: '面板關掉，換成最新的');
    expect((await _quotes(tester, repo, m)).firstWhere((q) => q.name == _syrup).hidden, isTrue);
    await tester.pump(const Duration(seconds: 5));
    await _choose(tester);
    for (final pick in ['add', 'hide', 'hide', 'same']) {
      await _press(tester, _ask(pick, _typo)); // 加入 → 改成不用 → 反悔 → 同一樣
    }
    expect(find.textContaining('剛剛有人改過這一項'), findsNothing);
    expect(find.byKey(const Key('quote-ask-done')), findsOneWidget);
    expect((await _quotes(tester, repo, m)).firstWhere((q) => q.name == _myrtle).keys, contains(quoteKey(_typo, '瓶')));
  });

  testWidgets('點開一項：看得到併了哪些寫法、可以拆開；也可以自己把兩項併起來', (tester) async {
    final (repo, m) = await _login(tester);
    await _pump(tester, repo, m, _card(m));
    await tester.tap(find.text("Hendrick's Gin 700ml"));
    await tester.pumpAndSettle();
    expect(find.text('這些寫法也算這一項'), findsOneWidget);
    await tester.tap(find.byKey(Key('quote-split-${quoteKey('Hendricks Gin 700ml 12人/箱', '瓶')}')));
    await tester.pumpAndSettle();
    expect(find.text('Hendricks Gin 700ml 12人/箱'), findsOneWidget);
    // 再併回去
    await tester.tap(find.text('Hendricks Gin 700ml 12人/箱'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quote-merge')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('quote-pick-search')), 'hendrick');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key("quote-pick-${quoteKey("Hendrick's Gin 700ml", '瓶')}")));
    await tester.pumpAndSettle();
    expect(find.text('Hendricks Gin 700ml 12人/箱'), findsNothing);
    // 整項拿掉再放回去：每種寫法一起
    await tester.tap(find.text("Hendrick's Gin 700ml"));
    await tester.pumpAndSettle();
    await tester.tap(find.text('從報價表拿掉'));
    await tester.pumpAndSettle();
    expect(find.text("Hendrick's Gin 700ml"), findsNothing);
    await tester.tap(find.text('已拿掉 1 項'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放回去'));
    await tester.pumpAndSettle();
    expect(find.text("Hendrick's Gin 700ml"), findsOneWidget);
    expect((await _quotes(tester, repo, m)).firstWhere((x) => x.name == "Hendrick's Gin 700ml").keys, hasLength(2));
  });

  Future<void> add(WidgetTester tester, _Repo repo, Membership m, {bool? receive}) async {
    repo.slip = [
      PurchaseItem(name: '柑橘利口酒 700ml', qty: 2, unit: '瓶', unitPrice: 900, source: 'ai'),
      PurchaseItem(name: 'Campari', qty: 1, unit: '瓶', unitPrice: 600, source: 'ai'),
      PurchaseItem(name: '看不清楚（像是苦精）', qty: 1, unit: '瓶', unitPrice: 500, source: 'ai', sure: false),
    ];
    await _pump(tester, repo, m, PurchaseFormScreen(membership: m, stockReceive: receive, selectPhoto: (_) async => _png));
    await tester.tap(find.text('拍照'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('purchase-save')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('兩家店存好進貨：第一次進的問一次，其他的只寫一句；沒選的留在待確認', (tester) async {
    final (repo, m) = await _login(tester);
    await add(tester, repo, m, receive: false);
    expect(find.text('有 1 項第一次進'), findsOneWidget);
    expect(find.text('柑橘利口酒 700ml'), findsOneWidget);
    expect(find.textContaining('另外 1 項以前進過，單價已更新。'), findsOneWidget);
    expect(find.textContaining('1 項看不清楚，沒有放進報價。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('quote-ask-later')));
    await tester.pumpAndSettle();
    expect(find.text('上一頁'), findsOneWidget); // 進貨已經存好、關掉表單
    final q = await _quotes(tester, repo, m);
    expect(q.firstWhere((x) => x.name == '柑橘利口酒 700ml').pending, isTrue);
    expect(q.firstWhere((x) => x.name == 'Campari').price, 600);
    expect(q.where((x) => x.name.contains('看不清楚')), isEmpty);
  });

  testWidgets('連按兩下：不會變成反悔，也不會按到移上來的別項（GPT 驗收 PQ27）', (tester) async {
    final (repo, m) = await _login(tester);
    await add(tester, repo, m, receive: false);
    await tester.tap(find.byKey(const Key('quote-ask-later')));
    await tester.pumpAndSettle();
    await _pump(tester, repo, m, _card(m));
    // 面板剛滑出來那一下也不收：前一下的連按不會按到裡面的選項
    await tester.tap(find.byKey(const Key('quote-pending')));
    await tester.pumpAndSettle();
    await tester.tap(_ask('hide', _typo));
    await tester.tap(find.byKey(const Key('quote-ask-all')));
    await tester.pumpAndSettle();
    expect(find.text('晚點再選'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    final at = tester.getCenter(_ask('hide', _typo)), below = tester.getCenter(_ask('add', _syrup));
    for (var i = 0; i < 2; i++) {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 150));
    }
    await tester.pumpAndSettle();
    expect(find.text('剩下 2 項晚點再選'), findsOneWidget);
    expect((await _quotes(tester, repo, m)).firstWhere((q) => q.name == _typo).hidden, isTrue);
    expect(tester.getCenter(_ask('add', _syrup)), below, reason: '選好一項，下面的不會跟著移上來');
    // 全部選完，上面那一列還在，下面一樣不動
    await tester.tap(find.byKey(const Key('quote-ask-all')));
    await tester.pumpAndSettle();
    expect(find.text('都選好了'), findsOneWidget);
    expect(tester.getCenter(_ask('add', _syrup)), below);
    await tester.pump(const Duration(milliseconds: 500));
    await _press(tester, _ask('hide', _typo)); // 過一下再按同一顆才是反悔
    expect(find.text('剩下 1 項晚點再選'), findsOneWidget);
  });

  testWidgets('在那裡選好：按完成，報價表就有了；再進一次不再問', (tester) async {
    final (repo, m) = await _login(tester);
    await add(tester, repo, m, receive: false);
    await _press(tester, _ask('add', '柑橘利口酒 700ml'));
    await tester.tap(find.byKey(const Key('quote-ask-done')));
    await tester.pumpAndSettle();
    expect((await _quotes(tester, repo, m)).firstWhere((x) => x.name == '柑橘利口酒 700ml').listed, isTrue);
    repo.total = 6400; // 金額不一樣，才不會先問是不是登記過了
    await add(tester, repo, m, receive: false);
    expect(find.text('上一頁'), findsOneWidget);
    expect(find.textContaining('項第一次進'), findsNothing);
  });

  testWidgets('問的時候別台先選好了：不蓋掉，關掉面板、說去哪裡選剩下的', (tester) async {
    final (repo, m) = await _login(tester);
    await add(tester, repo, m, receive: false);
    final q = (await _quotes(tester, repo, m)).firstWhere((x) => x.name == '柑橘利口酒 700ml');
    await repo.savePurchaseQuoteEdits('yc', q.toHide(), seen: q.seen); // 別台按了不用
    await tester.pump(const Duration(seconds: 5)); // 面板後面的「已新增」先收掉
    await tester.pumpAndSettle();
    await _press(tester, _ask('add', '柑橘利口酒 700ml'));
    expect(find.text('有 1 項第一次進'), findsNothing);
    expect(find.text('上一頁'), findsOneWidget); // 進貨已經存好、關掉表單
    expect(find.textContaining('為了不蓋掉，這次沒有存。剩下的到'), findsOneWidget);
    expect((await _quotes(tester, repo, m)).firstWhere((x) => x.name == '柑橘利口酒 700ml').hidden, isTrue);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('正職存進貨、掌燈存進貨：都不跳這一個', (tester) async {
    final (repo, m) = await _login(tester, 'staff@demo');
    await add(tester, repo, m, receive: false);
    expect(find.textContaining('項第一次進'), findsNothing);
    final (owner, om) = await _login(tester);
    await add(tester, owner, om, receive: true);
    expect(find.textContaining('項第一次進'), findsNothing);
    expect((await _quotes(tester, owner, om)).firstWhere((x) => x.name == '柑橘利口酒 700ml').pending, isTrue);
  });

  testWidgets('廠商資料打開「不放進進貨報價」：那家的品項就不列，關掉又回來', (tester) async {
    final (repo, m) = await _login(tester);
    Future<bool> has() async => (await _quotes(tester, repo, m)).any((x) => x.name == '檸檬');
    expect(await has(), isTrue);
    for (final want in [false, true]) {
      final v = (await tester.runAsync(() => repo.vendorContacts('yc')))!.firstWhere((v) => v.name == '示範水果行');
      await _pump(tester, repo, m, VendorContactFormScreen(membership: m, vendor: v, kind: 'monthly'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(find.byKey(const Key('vendor-quote-skip'))).value, want);
      await tester.tap(find.byKey(const Key('vendor-quote-skip')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('儲存'));
      await tester.pumpAndSettle();
      expect(await has(), want);
    }
  });

  testWidgets('在進貨頁打開廠商資料、改了哪一家不放：回來報價表馬上換；新增廠商不會蓋掉原本的（GPT 驗收 PQ27-07、08）', (tester) async {
    final (repo, m) = await _login(tester);
    final before = (await tester.runAsync(() => repo.vendorContacts('yc')))!.map((v) => v.name).toSet();
    await tester.runAsync(() => repo.saveVendorContact('yc', const VendorContact(kind: 'monthly', name: '新的酒商')));
    expect((await tester.runAsync(() => repo.vendorContacts('yc')))!.map((v) => v.name).toSet(), {...before, '新的酒商'});

    await _pump(tester, repo, m, PurchasesScreen(membership: m));
    final row = find.descendant(of: find.byType(PurchaseQuotesCard), matching: find.text('檸檬'));
    await tester.tap(find.text('餐食 ${(await _quotes(tester, repo, m)).where((q) => q.listed && q.group == 'food').length}'));
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    await tester.tap(find.text('廠商資料'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('示範水果行', findRichText: true).first);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('vendor-quote-skip')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(PurchaseQuotesCard), findsOneWidget);
    expect(row, findsNothing);
  });
}
