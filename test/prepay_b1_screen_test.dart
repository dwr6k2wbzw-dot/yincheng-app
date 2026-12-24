// 收費前第 1 批（上手與條款，ops 0286）畫面：
// - 公版的正職、兼職打開小掌櫃只問 App 怎麼用：沒有附圖、沒有「最近的修改」，送出不帶改設定、不寫需求單
// - 新店前 7 天：開場問題換成「怎麼開始」；總覽「有問題問小掌櫃」卡片，按「不用了」就收起來
// - 兩家店的 AI 助理照舊
// 資料的部分在 test/prepay_b1_test.dart。App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/prepay_b1_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/assistant.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/store_docs.dart';
import 'package:yincheng_ops/screens/store_doc_ask_screen.dart';
import 'package:yincheng_ops/screens/support_start_card.dart';
import 'package:yincheng_ops/theme.dart';

class _Ask {
  _Ask(this.routes, this.tickets, this.images, this.help);
  final List<String> routes;
  final bool tickets;
  final List<Map<String, String>> images;
  final String? help;
}

class _Repo extends DemoRepository {
  _Repo({this.createdAt});
  final DateTime? createdAt;
  final asks = <_Ask>[];
  int createdAsks = 0;

  @override
  Future<DateTime?> storeCreatedAt(String storeId) async {
    createdAsks++;
    return createdAt;
  }

  @override
  Future<DocAnswer> askAssistant(String storeId, String question, List<(String, String)> history,
      {List<String> routes = const [],
      String? help,
      String? screen,
      bool tickets = false,
      List<Map<String, String>> images = const [],
      String? docId}) async {
    asks.add(_Ask(routes, tickets, images, help));
    return DocAnswer('到下面的「班表」分頁就看得到。', const []);
  }
}

Membership _m(Role r) => Membership(storeId: 'yc', storeName: '隱城', role: r, displayName: '示範');

Future<_Repo> _open(WidgetTester tester, Membership m, {bool saas = true, DateTime? createdAt}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = _Repo(createdAt: createdAt);
  await tester.runAsync(() => repo.signIn('owner@demo', 'x'));
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: StoreDocAskScreen(membership: m, assistant: true, saas: saas, screen: '班表'))));
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _say(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).last, text);
  await tester.tap(find.byTooltip('送出'));
  await tester.pump();
  await tester.pumpAndSettle();
}

void main() {
  for (final r in [Role.staff, Role.parttime]) {
    testWidgets('公版 $r：只問 App 怎麼用，沒有附圖、最近的修改；送出不帶改設定、不寫需求單', (tester) async {
      final repo = await _open(tester, _m(r), createdAt: DateTime.now());
      expect(find.text('App 怎麼用，都可以問'), findsOneWidget);
      expect(find.byTooltip('附照片、截圖'), findsNothing);
      expect(find.byKey(const Key('ai-history')), findsNothing);
      expect(find.textContaining('也能用講的改'), findsNothing);
      expect(find.text('我要去哪裡看我的班？'), findsOneWidget);
      expect(find.text('第一天要先做什麼？'), findsNothing, reason: '正職、兼職不換成老闆的「怎麼開始」');
      expect(repo.createdAsks, 0, reason: '正職、兼職不用讀開店時間');
      await _say(tester, '我要去哪裡看我的班？');
      final a = repo.asks.single;
      expect(a.routes, isEmpty);
      expect(a.tickets, isFalse);
      expect(a.images, isEmpty);
      expect(a.help, isNotNull, reason: '照說明回答');
      expect(find.text('到下面的「班表」分頁就看得到。'), findsOneWidget);
    });
  }

  testWidgets('公版老闆、新店前 7 天：開場問題換成怎麼開始；照舊能附圖、改設定、寫需求單', (tester) async {
    final repo = await _open(tester, _m(Role.owner), createdAt: DateTime.now().subtract(const Duration(days: 2)));
    expect(find.text('第一天要先設定什麼？'), findsOneWidget);
    expect(find.text('怎麼排班？'), findsOneWidget);
    expect(find.text('怎麼記第一天的營收？'), findsOneWidget);
    expect(find.text('怎麼邀請員工加入？'), findsOneWidget);
    expect(find.byTooltip('附照片、截圖'), findsOneWidget);
    expect(find.byKey(const Key('ai-history')), findsOneWidget);
    await _say(tester, '怎麼排班？');
    expect(repo.asks.single.routes, const ['booking', 'shift', 'fix']);
    expect(repo.asks.single.tickets, isTrue);
  });

  testWidgets('公版老闆、開店超過 7 天：開場問題照舊', (tester) async {
    await _open(tester, _m(Role.owner), createdAt: DateTime.now().subtract(const Duration(days: 30)));
    expect(find.text('第一天要先設定什麼？'), findsNothing);
    expect(find.text('這個月人事怎麼算的？'), findsOneWidget);
  });

  testWidgets('兩家店：正職、兼職照舊不能用 AI 助理；老闆的開場問題、送出照舊', (tester) async {
    expect(canUseAssistant(_m(Role.staff), saas: false), isFalse);
    expect(canUseAssistant(_m(Role.parttime), saas: false), isFalse);
    final repo = await _open(tester, _m(Role.owner), saas: false, createdAt: DateTime.now());
    expect(find.text('第一天要先設定什麼？'), findsNothing);
    expect(repo.createdAsks, 0, reason: '兩家店不用讀開店時間');
    await _say(tester, '這週誰上班？');
    expect(repo.asks.single.routes, isEmpty);
    expect(repo.asks.single.tickets, isFalse);
  });

  group('總覽「有問題問小掌櫃」卡片', () {
    Future<_Repo> card(WidgetTester tester, {DateTime? createdAt, Map<String, Object> prefs = const {}}) async {
      SharedPreferences.setMockInitialValues(prefs);
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final repo = _Repo(createdAt: createdAt);
      await tester.runAsync(() => repo.signIn('owner@demo', 'x'));
      await tester.pumpWidget(AppScope(
          state: AppState(repo),
          child: MaterialApp(
              theme: buildTheme(StorePalette.gold),
              home: Scaffold(body: ListView(children: [SupportStartCard(key: UniqueKey(), membership: _m(Role.owner))])))));
      await tester.pumpAndSettle();
      return repo;
    }

    testWidgets('新店：看得到；按「不用了」收起來，記在這支手機', (tester) async {
      await card(tester, createdAt: DateTime.now().subtract(const Duration(hours: 3)));
      expect(find.text('有問題問小燈'), findsOneWidget);
      expect(find.byKey(const Key('support-start-open')), findsOneWidget);
      await tester.tap(find.byKey(const Key('support-start-hide')));
      await tester.pumpAndSettle();
      expect(find.text('有問題問小燈'), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(supportCardHiddenKey('yc')), isTrue);
    });

    testWidgets('按「問小掌櫃」打開小掌櫃（帶總覽）', (tester) async {
      await card(tester, createdAt: DateTime.now());
      await tester.tap(find.byKey(const Key('support-start-open')));
      await tester.pumpAndSettle();
      expect(find.byType(StoreDocAskScreen), findsOneWidget);
      // 問過就不再放（第 5 批 F-14）
      Navigator.of(tester.element(find.byType(StoreDocAskScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.text('有問題問小燈'), findsNothing);
      expect((await SharedPreferences.getInstance()).getBool(supportCardHiddenKey('yc')), isTrue);
    });

    testWidgets('只出現一天：同一天再打開還在，隔天就不放了', (tester) async {
      await card(tester, createdAt: DateTime.now());
      final day = (await SharedPreferences.getInstance()).getString(supportCardDayKey('yc'));
      expect(day, isNotNull);
      await card(tester, createdAt: DateTime.now(), prefs: {supportCardDayKey('yc'): day!});
      expect(find.text('有問題問小燈'), findsOneWidget);
      await card(tester, createdAt: DateTime.now(), prefs: {supportCardDayKey('yc'): '2020-01-01'});
      expect(find.text('有問題問小燈'), findsNothing);
    });

    testWidgets('收過、開店超過 7 天、讀不到開店時間：都不出現', (tester) async {
      await card(tester, createdAt: DateTime.now(), prefs: {supportCardHiddenKey('yc'): true});
      expect(find.text('有問題問小燈'), findsNothing);
      await card(tester, createdAt: DateTime.now().subtract(const Duration(days: 8)));
      expect(find.text('有問題問小燈'), findsNothing);
      await card(tester);
      expect(find.text('有問題問小燈'), findsNothing);
    });
  });
}
