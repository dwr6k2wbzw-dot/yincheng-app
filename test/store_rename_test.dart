// 店家資料：老闆自己改店名（ops 0202，公版）。
// 老闆看得到「改店名」、店長／範例店看不到；欄位下面說哪裡不對；改好之後畫面換成新店名；
// 訂位頁的名字跟店名一樣時預設一起改、不一樣時不動只提醒；訂位頁沒改到要講。
// App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/store_rename_test.dart
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/screens/store_info_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _Repo extends DemoRepository {
  _Repo({required this.name, this.bookingName, this.role = Role.owner});
  String name;
  String? bookingName;
  final Role role;
  bool sample = false;
  bool failBooking = false;
  Object? renameError;
  Completer<void>? hold;
  final renames = <String>[];
  final bookingSaves = <Map<String, dynamic>>[];

  @override
  bool isSampleStore(String storeId) => sample;
  @override
  Future<List<Membership>> myMemberships() async => [
        Membership(
            storeId: 's1', storeName: name, role: role, displayName: '阿本')
      ];
  @override
  Future<ReservationSettings?> reservationSettings(String storeId) async =>
      bookingName == null
          ? null
          : ReservationSettings.fromRow({
              'store_id': 's1',
              'slug': 'my-shop',
              'display_name': bookingName,
              'first_slot': '18:00',
              'last_slot': '22:00'
            });
  @override
  Future<String> renameStore(String storeId, String newName) async {
    renames.add(newName);
    if (hold != null) await hold!.future;
    if (renameError != null) throw renameError!;
    name = newName.trim();
    return name;
  }

  @override
  Future<void> saveReservationSettings(
      String storeId, Map<String, dynamic> values, {String? expectUpdatedAt}) async {
    if (failBooking) throw Exception('Failed to fetch');
    bookingSaves.add(values);
    bookingName = values['display_name'] as String? ?? bookingName;
  }
}

Future<_Repo> _open(WidgetTester tester, _Repo repo) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 1200 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final state = AppState(repo);
  state.memberships = await repo.myMemberships();
  state.current = state.memberships.first;
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: Scaffold(
            body: Builder(
                builder: (c) =>
                    StoreInfoScreen(membership: AppScope.of(c).current!)),
          ))));
  await tester.pumpAndSettle();
  return repo;
}

/// 提示（上面的 3 秒、下面的提示條）都等它消失，測試結束時才不會留著計時器
Future<void> _drain(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String v) async {
  await tester.tap(find.byKey(const Key('store-rename')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('store-rename-field')), v);
  await tester.tap(find.byKey(const Key('store-rename-save')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('老闆改店名：畫面換成新店名，訂位頁的名字一樣時預設一起改', (tester) async {
    final repo = await _open(tester, _Repo(name: '小館', bookingName: '小館'));
    expect(find.text('小館'), findsWidgets);
    await tester.tap(find.byKey(const Key('store-rename')));
    await tester.pumpAndSettle();
    final box = tester.widget<CheckboxListTile>(
        find.byKey(const Key('store-rename-booking')));
    expect(box.value, isTrue);
    await tester.enterText(
        find.byKey(const Key('store-rename-field')), '  巷口小館 ');
    await tester.tap(find.byKey(const Key('store-rename-save')));
    await tester.pumpAndSettle();
    expect(repo.renames, ['巷口小館']);
    expect(repo.bookingSaves, [
      {'display_name': '巷口小館'}
    ]);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('巷口小館'), findsWidgets);
    expect(find.text('小館'), findsNothing);
    expect(find.text('店名已改成「巷口小館」'), findsOneWidget);
    await _drain(tester);
  });

  testWidgets('取消勾選就不改訂位頁的名字', (tester) async {
    final repo = await _open(tester, _Repo(name: '小館', bookingName: '小館'));
    await tester.tap(find.byKey(const Key('store-rename')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('store-rename-booking')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('store-rename-field')), '巷口小館');
    await tester.tap(find.byKey(const Key('store-rename-save')));
    await tester.pumpAndSettle();
    expect(repo.renames, ['巷口小館']);
    expect(repo.bookingSaves, isEmpty);
    await _drain(tester);
  });

  testWidgets('訂位頁的名字是另外取的：不動、只提醒；還沒設線上訂位也不出現勾選', (tester) async {
    final repo =
        await _open(tester, _Repo(name: '小館', bookingName: 'Little Bar 小館'));
    await tester.tap(find.byKey(const Key('store-rename')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('store-rename-booking')), findsNothing);
    expect(find.textContaining('另外取的（「Little Bar 小館」）'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('store-rename-field')), '巷口小館');
    await tester.tap(find.byKey(const Key('store-rename-save')));
    await tester.pumpAndSettle();
    expect(repo.bookingSaves, isEmpty);
    await _drain(tester);
  });

  testWidgets('沒填、跟現在一樣：寫在欄位下面，不送出（超過 40 字欄位本身打不進去）', (tester) async {
    final repo = await _open(tester, _Repo(name: '小館'));
    await _type(tester, '   ');
    expect(find.text('請填店名'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('store-rename-field')), ' 小館 ');
    await tester.tap(find.byKey(const Key('store-rename-save')));
    await tester.pumpAndSettle();
    expect(find.text('跟現在的店名一樣'), findsOneWidget);
    expect(repo.renames, isEmpty);
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('店名有人用了：寫在欄位下面（不帶代號）；次數用完：寫在最上面', (tester) async {
    final repo = _Repo(name: '小館')
      ..renameError = Exception(
          'PostgrestException(message: RENAME_TAKEN：這個店名已經有人用了，請換一個（例如加上地區或分店名）, code: 23505)');
    await _open(tester, repo);
    await _type(tester, '巷口酒館');
    expect(find.text('這個店名已經有人用了，請換一個（例如加上地區或分店名）'), findsOneWidget);
    expect(find.textContaining('RENAME_'), findsNothing);
    expect(find.byType(AlertDialog), findsOneWidget);
    repo.renameError = Exception(
        'PostgrestException(message: RENAME_LIMIT：店名 30 天內最多改 3 次，請晚一點再改, code: 54000)');
    await tester.enterText(find.byKey(const Key('store-rename-field')), '巷口小館');
    await tester.tap(find.byKey(const Key('store-rename-save')));
    await tester.pumpAndSettle();
    expect(find.text('店名 30 天內最多改 3 次，請晚一點再改'), findsOneWidget);
    expect(find.text('小館'), findsWidgets);
  });

  testWidgets('店名改好了但訂位頁的名字沒改到：關掉視窗，提示要再改一次', (tester) async {
    final repo = _Repo(name: '小館', bookingName: '小館')..failBooking = true;
    await _open(tester, repo);
    await _type(tester, '巷口小館');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('訂位頁上的名字沒改到'), findsOneWidget);
    expect(find.text('巷口小館'), findsWidgets);
    await _drain(tester);
  });

  testWidgets('店長看不到「改店名」，只說老闆能改', (tester) async {
    await _open(tester, _Repo(name: '小館', role: Role.manager));
    expect(find.byKey(const Key('store-rename')), findsNothing);
    expect(find.text('店名只有老闆能改'), findsOneWidget);
  });

  testWidgets('示範版的範例店不能改', (tester) async {
    await _open(tester, _Repo(name: '示範酒吧')..sample = true);
    expect(find.byKey(const Key('store-rename')), findsNothing);
    expect(find.text('範例店的店名不能改'), findsOneWidget);
  });
  testWidgets('存的時候點外面、按返回都關不掉；存好才換成新店名', (tester) async {
    final repo = _Repo(name: '小館')..hold = Completer<void>();
    await _open(tester, repo);
    await tester.tap(find.byKey(const Key('store-rename')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('store-rename-field')), '巷口小館');
    await tester.tap(find.byKey(const Key('store-rename-save')));
    await tester.pump();
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(AlertDialog), findsOneWidget);
    repo.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('巷口小館'), findsWidgets);
    await _drain(tester);
  });
}
