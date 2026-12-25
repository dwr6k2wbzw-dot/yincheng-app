// 需求單畫面（ops 0149、0267，公版）：列出送過的和平台的回覆，沒有自己寫的按鈕；從小鈴鐺點進來直接打開那一張。
// 示範資料都是虛構的。App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/platform_wishes_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/platform_wish.dart';
import 'package:yincheng_ops/screens/notifications_screen.dart';
import 'package:yincheng_ops/screens/platform_wishes_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _Repo extends DemoRepository {
  _Repo({this.empty = false});
  final bool empty;
  int loads = 0;
  @override
  Future<List<PlatformWish>> platformWishes(String storeId) async {
    loads++;
    return empty ? <PlatformWish>[] : await super.platformWishes(storeId);
  }

  @override
  Future<NotificationFeed> notifications(String storeId) async =>
      NotificationFeed([
        AppNotification(
            id: 1,
            kind: 'platform_wish',
            title: '需求單：排進待辦了',
            body: '訂位頁可以讓客人選座位區・收到，很多店也有一樣的需求…',
            refId: 'pw-2',
            actorName: '平台',
            createdAt: DateTime.now()),
      ], null);
}

final _m = Membership(
    storeId: 's1', storeName: '示範小館', role: Role.owner, displayName: '示範');

Future<_Repo> _open(WidgetTester tester,
    {bool empty = false, Widget? home}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = _Repo(empty: empty);
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: home ?? PlatformWishesScreen(membership: _m))));
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  testWidgets('列出送過的需求單和平台回覆；不能在這裡自己寫（寫了沒有人看得到，老闆 2026-12-25）', (tester) async {
    await _open(tester);
    expect(find.widgetWithText(AppBar, '需求單'), findsOneWidget);
    expect(find.text('訂位頁可以讓客人選座位區'), findsOneWidget);
    expect(find.text('排進待辦'), findsOneWidget);
    expect(find.text('做好了'), findsOneWidget);
    expect(find.textContaining('排進下個月的待辦'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.textContaining('許願'), findsNothing);
    expect(find.textContaining('跟小燈說'), findsOneWidget, reason: '說清楚要去哪裡寫');
  });

  testWidgets('小鈴鐺寫平台回覆了：點下去打開那一張，看得到整段回覆', (tester) async {
    await _open(tester, home: NotificationsScreen(membership: _m));
    await tester.tap(find.text('需求單：排進待辦了・平台'));
    await tester.pumpAndSettle();
    expect(find.byType(PlatformWishesScreen), findsOneWidget);
    final sheet = find.byType(BottomSheet);
    expect(find.descendant(of: sheet, matching: find.text('訂位頁可以讓客人選座位區')),
        findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.textContaining('做好會再通知你')),
        findsOneWidget);
    // 關掉之後，下拉更新不會又跳出來
    Navigator.of(tester.element(sheet)).pop();
    await tester.pumpAndSettle();
    await tester.fling(find.textContaining('跟小燈說'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('還沒送過的時候也能下拉更新（Codex P2）', (tester) async {
    final repo = await _open(tester, empty: true);
    expect(find.text('還沒有送過需求單'), findsOneWidget);
    expect(repo.loads, 1);
    await tester.fling(find.text('還沒有送過需求單'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(repo.loads, 2);
  });
}
