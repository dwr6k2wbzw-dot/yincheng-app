// 掌櫃客服第 2 輪 A（老闆 2026-12-15）：客服列出支出大項的改前改後，按「確認修正」才改，24 小時內可以改回去。
// 資料的部分在 test/support_2a_test.dart。App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/support_2a_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/booking_assist.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/store_docs.dart';
import 'package:yincheng_ops/screens/store_doc_ask_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _Repo extends DemoRepository {
  final routesSent = <List<String>>[];
  final applied = <List<AssistChange>>[];

  @override
  Future<DocAnswer> askAssistant(String storeId, String question, List<(String, String)> history,
      {List<String> routes = const [],
      String? help,
      String? screen,
      bool tickets = false,
      List<Map<String, String>> images = const [],
      String? docId}) {
    routesSent.add(routes);
    return super.askAssistant(storeId, question, history,
        routes: routes, help: help, screen: screen, tickets: tickets, images: images);
  }

  @override
  Future<void> applySupportFix(String storeId, String request, List<AssistChange> changes) async {
    applied.add(changes);
    return super.applySupportFix(storeId, request, changes);
  }
}

Future<_Repo> _open(WidgetTester tester, {bool saas = true, String email = 'owner@demo', Role role = Role.owner}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = _Repo();
  await tester.runAsync(() => repo.signIn(email, 'x'));
  final m = Membership(storeId: 'yc', storeName: '隱城', role: role, displayName: '示範');
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: StoreDocAskScreen(membership: m, assistant: true, saas: saas, screen: '帳務'))));
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _say(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).last, text);
  await tester.tap(find.byTooltip('送出'));
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1300)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('老闆說勞健保改成雜項：改前改後、確認修正、24 小時內可以改回去；按了才改', (tester) async {
    final repo = await _open(tester);
    await _say(tester, '上個月的勞健保改成雜項');
    expect(repo.routesSent.single, ['booking', 'shift', 'fix']);
    expect(find.textContaining('勞健保（'), findsWidgets);
    expect(find.text('人事'), findsWidgets);
    expect(find.text('雜項'), findsWidgets);
    expect(find.text('確認修正'), findsOneWidget);
    expect(find.text('確認套用'), findsNothing);
    expect(find.text('按確認才會改，24 小時內可以改回去'), findsOneWidget);
    expect(repo.applied, isEmpty, reason: '還沒按確認，不能改');
    await tester.ensureVisible(find.text('確認修正'));
    await tester.tap(find.text('確認修正'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(repo.applied.length, 1);
    expect(find.text('已修正'), findsOneWidget);
    expect(find.text('改回去'), findsOneWidget);
    expect(find.text('按確認才會改，24 小時內可以改回去'), findsNothing);
  });

  testWidgets('兩家店不帶 fix', (tester) async {
    final repo = await _open(tester, saas: false);
    await _say(tester, '勞健保改成雜項');
    expect(repo.routesSent.single, isEmpty);
    expect(find.text('確認修正'), findsNothing);
  });
}
