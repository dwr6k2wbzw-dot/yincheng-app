// 全螢幕的點單（店裡的平板取代出單機，老闆 2026-12-22）：看單是大字單子、「點單／看單」兩顆鈕在同一個位置、
// 完成可以復原、點完單自己回看單、字級記在這台、手機寬度一張一張往下排、一般畫面的「全螢幕」進出。
// AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/pos_full_test.dart
@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/screens/pos_screen.dart';
import 'package:yincheng_ops/theme.dart';

const _store = 'pos-full-st';

/// 示範資料的等待、換頁動畫都走完
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _pump(WidgetTester tester,
    {Size size = const Size(1180, 820), Map<String, Object> prefs = const {}, bool full = true, Widget? home}) async {
  SharedPreferences.setMockInitialValues(prefs);
  await initializeDateFormatting('zh_TW');
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final repo = DemoRepository();
  await tester.runAsync(() => repo.signIn('owner@demo', 'demo'));
  final state = AppState(repo);
  final m = Membership(storeId: _store, storeName: '示範早餐', role: Role.owner, displayName: '示範');
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: home ?? (full ? PosScreen(membership: m, full: true) : Scaffold(body: PosScreen(membership: m))))));
  await _settle(tester);
}

double _size(WidgetTester tester, Finder f) => tester.widget<Text>(f).style!.fontSize!;

/// 看單的先後：先左後右；同一欄（短的單上下疊，第 5 批 E-30）先上後下
bool _before(Rect a, Rect b) => a.left < b.left - 1 || (a.left - b.left).abs() <= 1 && a.top < b.top;

void main() {
  testWidgets('平板：一進來就是看單，短的單上下疊、先左後右，字夠大', (tester) async {
    await _pump(tester);
    expect(find.byKey(const Key('pos-full-bar')), findsOneWidget);
    expect(find.byKey(const Key('pos-rail')), findsOneWidget);
    // 範例：2 號（已收）、3 號（還沒收）在做；1 號已經完成，不在進行中
    expect(find.byKey(const Key('pos-order-2')), findsOneWidget);
    expect(find.byKey(const Key('pos-order-3')), findsOneWidget);
    expect(find.byKey(const Key('pos-order-1')), findsNothing);
    expect(_size(tester, find.byKey(const Key('pos-ticket-no-2'))), greaterThanOrEqualTo(56), reason: '取餐號最大');
    expect(_size(tester, find.text('豬肉堡')), greaterThanOrEqualTo(24), reason: '品名比一般卡片大');
    final a = tester.getRect(find.byKey(const Key('pos-order-2')));
    final b = tester.getRect(find.byKey(const Key('pos-order-3')));
    expect(_before(a, b), isTrue, reason: '先點的在前面');
    expect(a.overlaps(b), isFalse);
    final rail = tester.getRect(find.byKey(const Key('pos-rail')));
    for (final x in [a, b]) {
      expect(x.top, greaterThanOrEqualTo(rail.top));
      expect(x.bottom, lessThanOrEqualTo(rail.bottom), reason: '整張都看得到');
    }
    // 還沒收錢的多一顆收現；收過的只有完成
    expect(find.byKey(const Key('pos-cash-3')), findsOneWidget);
    expect(find.byKey(const Key('pos-cash-2')), findsNothing);
    expect(find.byKey(const Key('pos-done-2')), findsOneWidget);
    expect(find.textContaining('製作中 2 張'), findsOneWidget, reason: '上面那一列寫還有幾張在做');
    expect(tester.takeException(), isNull);
  });

  testWidgets('完成：單子收起來，上面那一列可以復原', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('pos-done-2')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-order-2')), findsNothing);
    expect(find.textContaining('第 2 號完成了'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pos-flash-undo')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-order-2')), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('點單／看單：兩顆鈕兩個畫面都在同一個位置', (tester) async {
    await _pump(tester);
    final before = tester.getRect(find.byKey(const Key('pos-mode')));
    await tester.tap(find.byKey(const Key('pos-mode-counter')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsNothing);
    expect(find.byKey(const Key('pos-item-pi-egg')), findsOneWidget);
    expect(tester.getRect(find.byKey(const Key('pos-mode'))), before);
    await tester.tap(find.byKey(const Key('pos-mode-board')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsOneWidget);
  });

  testWidgets('點完單：先看得到收多少，放著幾秒自己回看單，剛點的那張在上面', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('pos-mode-counter')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('pos-item-pi-egg')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('pos-checkout')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsNothing, reason: '先留在點單');
    expect(find.textContaining('第 4 號已收'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsOneWidget, reason: '放著 6 秒自己回看單');
    expect(find.byKey(const Key('pos-order-4')), findsOneWidget);
  });

  testWidgets('這台關掉「點完單自己回看單」：送出後留在點單', (tester) async {
    await _pump(tester, prefs: {'pos_back_$_store': false});
    await tester.tap(find.byKey(const Key('pos-mode-counter')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('pos-item-pi-egg')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('pos-checkout')));
    await _settle(tester);
    await tester.pump(const Duration(seconds: 50));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsNothing);
    expect(find.byKey(const Key('pos-item-pi-egg')), findsOneWidget);
  });

  testWidgets('點到一半：放再久也不會自己切走', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('pos-mode-counter')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('pos-item-pi-egg')));
    await tester.pump(const Duration(seconds: 90));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsNothing);
    expect(find.byKey(const Key('pos-checkout')), findsOneWidget);
  });

  testWidgets('字大一點：一排少一張、字變大，這台記著', (tester) async {
    await _pump(tester);
    final before = _size(tester, find.byKey(const Key('pos-ticket-no-2')));
    await tester.tap(find.byKey(const Key('pos-full-menu')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('pos-font-up')));
    await _settle(tester);
    expect(_size(tester, find.byKey(const Key('pos-ticket-no-2'))), greaterThan(before * 1.3));
    final p = await tester.runAsync(SharedPreferences.getInstance);
    expect(p!.getInt('pos_cols_$_store'), 2);
  });

  testWidgets('手機寬度：單子一張一張往下排，不會擠爆', (tester) async {
    await _pump(tester, size: const Size(390, 844));
    final a = tester.getRect(find.byKey(const Key('pos-order-2')));
    final b = tester.getRect(find.byKey(const Key('pos-order-3')));
    expect(b.top, greaterThanOrEqualTo(a.bottom));
    expect(a.width, greaterThan(350));
    expect(find.byKey(const Key('pos-tab-unpaid')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('手機橫放（螢幕很矮）：整欄高的單子放不下，改成往下排，不會擠爆', (tester) async {
    await _pump(tester, size: const Size(844, 390));
    expect(find.byKey(const Key('pos-rail')), findsOneWidget);
    final a = tester.getRect(find.byKey(const Key('pos-order-2')));
    expect(a.width, lessThanOrEqualTo(560));
    expect(a.height, greaterThan(200), reason: '單子照內容的高度，不被壓扁');
    expect(tester.takeException(), isNull);
  });

  testWidgets('待收款也是大字單子：已經完成、只差收錢的標紅，只剩「收現」一顆', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('pos-tab-unpaid')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsOneWidget);
    // 1 號出餐了還沒收、3 號還在做也還沒收
    expect(find.byKey(const Key('pos-order-1')), findsOneWidget);
    expect(find.byKey(const Key('pos-order-3')), findsOneWidget);
    expect(find.byKey(const Key('pos-cash-1')), findsOneWidget);
    expect(find.byKey(const Key('pos-done-1')), findsNothing, reason: '已經完成的不再有完成鈕');
    expect(find.byKey(const Key('pos-done-3')), findsOneWidget);
    expect(find.text('已完成、還沒收錢'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pos-cash-1')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-order-1')), findsNothing, reason: '收了錢就離開待收款');
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('看單的「收現」按錯：上面那一列按復原，單回到待收款；提示出現、消失都不會推到下面的單（第 5 批 E-31）', (tester) async {
    await _pump(tester);
    final before = tester.getRect(find.byKey(const Key('pos-rail')));
    await tester.tap(find.byKey(const Key('pos-cash-3')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-cash-3')), findsNothing, reason: '收好了');
    expect(tester.getRect(find.byKey(const Key('pos-rail'))), before, reason: '提示條佔固定的一列');
    await tester.tap(find.byKey(const Key('pos-flash-undo')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-cash-3')), findsOneWidget, reason: '又變回還沒收');
    await tester.pump(const Duration(seconds: 6));
    expect(tester.getRect(find.byKey(const Key('pos-rail'))), before);
    expect(find.byKey(const Key('pos-flash-undo')), findsNothing);
  });

  testWidgets('示範點餐頁送出的單：進來是等接單、排最前面；按接單後回到隊伍裡，做到哪寫回給客人那一頁', (tester) async {
    final sent = jsonEncode([
      {
        'v': 'guest-key-1',
        'dine': 'out',
        'table': null,
        'items': [
          {'name': '紅茶', 'qty': 1, 'unit': 20, 'total': 20, 'note': null, 'options': [{'group': '冰塊', 'name': '去冰', 'price': 0}]},
          {'name': '豆漿', 'qty': 2, 'unit': 20, 'total': 40, 'note': null, 'options': <Object>[]},
        ],
        'note': null,
        'guest': {'name': '陳小姐', 'tail': '5678'},
        'pickup_at': null,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }
    ]);
    await _pump(tester, prefs: {'zg_demo_qr': sent});
    expect(find.byKey(const Key('pos-order-4')), findsOneWidget, reason: '接在範例單後面是 4 號');
    expect(find.byKey(const Key('pos-accept-4')), findsOneWidget);
    expect(find.textContaining('1 張掃碼新單等你接單'), findsOneWidget);
    expect(find.textContaining('陳小姐'), findsOneWidget);
    expect(_before(tester.getRect(find.byKey(const Key('pos-order-4'))), tester.getRect(find.byKey(const Key('pos-order-2')))), isTrue,
        reason: '等接單的排最前面');
    await tester.tap(find.byKey(const Key('pos-accept-4')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-accept-4')), findsNothing);
    expect(find.byKey(const Key('pos-done-4')), findsOneWidget);
    expect(_before(tester.getRect(find.byKey(const Key('pos-order-3'))), tester.getRect(find.byKey(const Key('pos-order-4')))), isTrue,
        reason: '接單後照先後排在後面');
    await tester.pump(const Duration(seconds: 11)); // 下一次自動更新會把狀態寫回去
    await _settle(tester);
    final p = await tester.runAsync(SharedPreferences.getInstance);
    final state = jsonDecode(p!.getString('zg_demo_qr_state')!) as Map;
    expect((state['guest-key-1'] as Map)['number'], 4);
    expect((state['guest-key-1'] as Map)['status'], 'open');
    expect(((jsonDecode(p.getString('zg_demo_qr_next')!) as Map)['meal'] as Map)['n'], 5, reason: '客人那一頁下一張會是 5 號');
  });

  testWidgets('這台記著全螢幕、上次點到一半：重開自己回全螢幕，點到一半的單還在（不會被空的蓋掉；Codex P1）', (tester) async {
    final cart = jsonEncode({
      'key': 'k-half',
      'lines': [const PosDraftLine(itemId: 'pi-egg', name: '原味蛋餅', unitPrice: 30).toSaved()],
      'dine': null,
      'source': 'counter',
      'guest': '',
      'tail': '',
      'note': '',
    });
    await _pump(tester, full: false, prefs: {'pos_full_$_store': true, 'pos_cart_$_store': cart});
    await _settle(tester);
    expect(find.byKey(const Key('pos-full-bar')), findsOneWidget, reason: '自己回全螢幕');
    final p = await tester.runAsync(SharedPreferences.getInstance);
    expect(p!.getString('pos_cart_$_store'), isNotNull, reason: '手機裡存的購物車沒被清掉');
    await tester.tap(find.byKey(const Key('pos-mode-counter')));
    await _settle(tester);
    expect(find.textContaining('現金收訖 \$30'), findsOneWidget, reason: '點到一半的那一樣還在');
  });

  testWidgets('全螢幕裡改單改到一半按離開：先問要不要放棄；留下來繼續改，離開才回一般畫面（Codex P2）', (tester) async {
    await _pump(tester, full: false);
    await tester.tap(find.byKey(const Key('pos-full-open')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('pos-more-3')));
    await _settle(tester);
    await tester.tap(find.text('改單'));
    await _settle(tester);
    expect(find.byKey(const Key('pos-rail')), findsNothing, reason: '改單在點單那一邊');
    await tester.tap(find.byKey(const Key('pos-full-exit')));
    await _settle(tester);
    expect(find.text('還沒儲存，要離開嗎？'), findsOneWidget);
    await tester.tap(find.byKey(const Key('unsaved-stay')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-full-bar')), findsOneWidget, reason: '留下來：還在全螢幕');
    await tester.tap(find.byKey(const Key('pos-full-exit')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('unsaved-leave')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-full-bar')), findsNothing);
    expect(find.byKey(const Key('pos-view')), findsOneWidget);
  });

  testWidgets('全螢幕開著時老闆改了這個人的權限：今日金額跟著藏；點單頁被關掉，全螢幕也跟著關（Codex P1）', (tester) async {
    Membership who(Role role, [Map<String, bool> perms = const {}]) =>
        Membership(storeId: _store, storeName: '示範早餐', role: role, displayName: '示範', perms: perms);
    final member = ValueNotifier<Membership?>(who(Role.owner));
    await _pump(tester,
        home: Scaffold(
            body: ValueListenableBuilder<Membership?>(
                valueListenable: member,
                builder: (_, m, __) =>
                    m == null ? const SizedBox.shrink() : PosScreen(key: const ValueKey('pos-emb'), membership: m))));
    await tester.tap(find.byKey(const Key('pos-full-open')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('pos-full-menu')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-day')), findsOneWidget, reason: '老闆看得到今日金額');
    await tester.tapAt(const Offset(10, 400)); // 點旁邊關掉選單
    await _settle(tester);
    member.value = who(Role.manager, const {'revenue': false});
    await _settle(tester);
    await tester.tap(find.byKey(const Key('pos-full-menu')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-day')), findsNothing, reason: '營收被關掉：今日金額跟著藏');
    await tester.tapAt(const Offset(10, 400));
    await _settle(tester);
    member.value = null;
    await _settle(tester);
    expect(find.byKey(const Key('pos-full-bar')), findsNothing, reason: '點單頁不見了，全螢幕跟著關');
  });

  testWidgets('一般畫面的看單，三欄也好、手機也好：按鈕都在卡片裡面，「⋯」點得到（全店實測 2026-12-30 C04）', (tester) async {
    final sent = jsonEncode([
      {
        'v': 'guest-key-1',
        'dine': 'out',
        'table': null,
        'items': [{'name': '紅茶', 'qty': 60, 'unit': 20, 'total': 1200, 'note': null, 'options': <Object>[]}],
        'note': null,
        'guest': {'name': '陳小姐', 'tail': '5678'},
        'pickup_at': null,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }
    ]);
    for (final size in const [Size(1060, 820), Size(390, 844), Size(320, 700)]) {
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, full: false, size: size, prefs: {'zg_demo_qr': sent});
      await tester.tap(find.descendant(of: find.byKey(const Key('pos-view')), matching: find.textContaining('看單')));
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: '$size 沒有擠爆');
      for (final n in [2, 3, 4]) {
        final card = find.byKey(Key('pos-order-$n'));
        final box = tester.getRect(card);
        final keys = [for (final k in ['more', 'reject', 'accept', 'done', 'cash']) find.descendant(of: card, matching: find.byKey(Key('pos-$k-$n')))];
        expect(keys.first, findsOneWidget);
        for (final f in keys) {
          if (f.evaluate().isEmpty) continue;
          final r = tester.getRect(f);
          expect(box.contains(r.topLeft) && box.contains(r.bottomRight - const Offset(1, 1)), isTrue, reason: '$size 第 $n 號 $f $r 在 $box 裡面');
        }
      }
      await tester.ensureVisible(find.byKey(const Key('pos-more-4')));
      await tester.tap(find.byKey(const Key('pos-more-4')));
      await _settle(tester);
      expect(find.byType(PopupMenuItem<String>), findsWidgets);
      await tester.tapAt(const Offset(4, 4));
      await _settle(tester);
    }
  });

  testWidgets('示範版開了兩個分頁：客人那一張只有一個分頁接，號碼、付款不會兩邊互相蓋來蓋去（全店實測 2026-12-30 C02）', (tester) async {
    final sent = jsonEncode([
      {
        'v': 'guest-key-9',
        'dine': 'out',
        'table': null,
        'items': [{'name': '紅茶', 'qty': 1, 'unit': 20, 'total': 20, 'note': null, 'options': <Object>[]}],
        'note': null,
        'guest': null,
        'pickup_at': null,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }
    ]);
    SharedPreferences.setMockInitialValues({'zg_demo_qr': sent});
    await tester.runAsync(() async {
      final a = DemoRepository(), b = DemoRepository();
      for (final r in [a, b]) {
        await r.signIn('owner@demo', 'demo');
      }
      final day = await a.businessDate(_store);
      Future<List<PosOrder>> qr(DemoRepository r) async => [for (final o in await r.posOrders(_store, day)) if (o.source == 'qr') o];
      // 兩個分頁同一刻都去讀
      await Future.wait([qr(a), qr(b)]);
      final got = [await qr(a), await qr(b)];
      expect(got[0].length + got[1].length, 1, reason: '只有一邊接');
      final mine = got[0].isNotEmpty ? a : b, other = got[0].isNotEmpty ? b : a;
      final o = (await qr(mine)).single;
      Future<Map> state() async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        final p = await SharedPreferences.getInstance();
        await p.reload();
        return (jsonDecode(p.getString('zg_demo_qr_state')!) as Map)['guest-key-9'] as Map;
      }
      await mine.posAcceptOrder(o.id);
      await mine.posPayOrder(o.id, 'cash');
      expect(((await state())['number'], (await state())['pay_status']), (o.number, 'paid'));
      // 另一個分頁也有自己的單、一直在更新：客人那一張不會變回別的號碼、還沒付款
      for (var i = 0; i < 3; i++) {
        await qr(other);
      }
      expect(((await state())['number'], (await state())['pay_status']), (o.number, 'paid'));
      // 點餐頁讀得到這家店叫什麼（原本寫「示範早餐店」，跟店裡的名字不一樣；第三份報告 三-7）
      final p = await SharedPreferences.getInstance();
      await p.reload();
      final next = jsonDecode(p.getString('zg_demo_qr_next')!) as Map;
      expect((next['meal'] as Map)['store'], isNotEmpty);
      // 設了營業時間、開著「休息時間不收單」：點餐頁也照著擋；沒設、關掉就整天都收（GPT 驗收 ZD30）
      Future<Object?> hours() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await p.reload();
        return ((jsonDecode(p.getString('zg_demo_qr_next')!) as Map)['meal'] as Map)['hours'];
      }

      expect(await hours(), isNull, reason: '還沒設營業時間');
      await mine.setStoreHours(_store, closed: const [1], open: '11:00', close: '20:00');
      expect(await hours(), {'1': [], for (var d = 2; d <= 7; d++) '$d': [['11:00', '20:00']]});
      await mine.setPosSettings(_store, {'follow_hours': false});
      expect(await hours(), isNull, reason: '關掉就不擋');
    });
  });

  testWidgets('一般畫面：按「全螢幕」蓋上來、這台記著；按離開回來、記號清掉', (tester) async {
    await _pump(tester, full: false);
    expect(find.byKey(const Key('pos-full-bar')), findsNothing);
    expect(find.text('點單'), findsWidgets, reason: '切換鈕叫點單、看單');
    await tester.tap(find.byKey(const Key('pos-full-open')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-full-bar')), findsOneWidget);
    final p = await tester.runAsync(SharedPreferences.getInstance);
    expect(p!.getBool('pos_full_$_store'), isTrue);
    await tester.tap(find.byKey(const Key('pos-full-exit')));
    await _settle(tester);
    expect(find.byKey(const Key('pos-full-bar')), findsNothing);
    expect(find.byKey(const Key('pos-view')), findsOneWidget);
    expect(p.getBool('pos_full_$_store'), isNull);
  });
}
