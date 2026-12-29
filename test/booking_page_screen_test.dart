// 訂位頁的樣子（公版階段 2 第 3 步）：讀資料、即時預覽、開關語言、檢查、存檔。示範資料都是虛構的。
// 畫面會載入網頁專用的程式（選圖、開新視窗），要用瀏覽器跑：
//   flutter test --platform chrome test/booking_page_screen_test.dart
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/booking_profile.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/onboarding.dart';
import 'package:yincheng_ops/data/repository.dart' show noNetworkText;
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/screens/booking_page_screen.dart';
import 'package:yincheng_ops/screens/onboarding_screen.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/services/net_back.dart';
import 'package:yincheng_ops/theme.dart';

class _NewStore extends DemoRepository {
  @override
  Future<OnboardingStatus> onboardingStatus(String storeId) async => const OnboardingStatus(page: true);
}

class _Repo extends DemoRepository {
  BookingProfile? saved;
  bool offline = false;
  List<Completer<void>>? asked; // 有給就先扣著，每一次什麼時候回來由測試決定
  @override
  Future<BookingProfile?> bookingProfile(String storeId) async {
    if (asked case final list?) {
      list.add(Completer<void>());
      await list.last.future;
    }
    return offline ? throw Exception('ClientException: Load failed, uri=https://x') : super.bookingProfile(storeId);
  }

  @override
  Future<void> saveBookingProfile(String storeId, BookingProfile p) async {
    saved = p;
    await super.saveBookingProfile(storeId, p);
  }
}

Future<_Repo> _open(WidgetTester tester, {List<Membership> sisters = const [], bool offline = false}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 844 * 3); // 手機尺寸，版面溢出會讓測試失敗
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = _Repo()..offline = offline;
  final settings = (await tester.runAsync(() => repo.reservationSettings('yc')))!;
  final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: BookingPageScreen(membership: m, settings: settings, sisterChoices: sisters))));
  await tester.pumpAndSettle();
  return repo;
}

Finder _field(String label) => find.ancestor(of: find.text(label), matching: find.byType(TextField)).first;

/// 清單是邊捲邊建的：先捲到看得到
Future<void> _show(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus(); // 不然捲動後游標所在的欄位會把畫面拉回去
  await tester.pumpAndSettle();
  await _show(tester, find.text('儲存'));
  await tester.tap(find.text('儲存'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('斷網時打開：寫連不上、有重試；網路回來自己帶入，同時按了重試也只帶一次（GPT 複驗 SP30）', (tester) async {
    addTearDown(NetBack.reset);
    NetBack.reset(probe: () async => true);
    final repo = await _open(tester, offline: true);
    expect(find.text(noNetworkText), findsOneWidget);
    repo.offline = false;
    final rows = (await tester.runAsync(() => repo.bookingProfile('yc')))!.infoRows.length;
    expect(rows, greaterThan(0));
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('重試'), warnIfMissed: false);
    }
    await tester.pump(const Duration(seconds: 4)); // 這時候自動重讀也來了
    await tester.pumpAndSettle();
    expect(find.text(noNetworkText), findsNothing);
    await _save(tester);
    expect(repo.saved!.infoRows, hasLength(rows), reason: '資訊卡的列不能多一份');
  });

  testWidgets('同時讀了兩次：後送的先讀到，先送的晚回來卻失敗，留在表單、不會卡回連不上（GPT 複查 SP30-15）', (tester) async {
    addTearDown(NetBack.reset);
    NetBack.reset(probe: () async => false); // 自動重讀先不管，只看這兩次
    final repo = await _open(tester, offline: true);
    final asked = repo.asked = [];
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('重試'));
      await tester.pump();
    }
    expect(asked, hasLength(2));
    repo.offline = false;
    asked[1].complete();
    await tester.pumpAndSettle();
    expect(find.text(noNetworkText), findsNothing);
    asked[0].completeError(Exception('ClientException: Load failed, uri=https://x'));
    await tester.pumpAndSettle();
    expect(find.text(noNetworkText), findsNothing, reason: '已經讀到了，晚回來的失敗不算');
    await _save(tester);
    expect(repo.saved, isNotNull, reason: '表單照樣能存');
  });

  testWidgets('開店設定略過訂位網址，即使已有圖片也只提示先設定，能直接回上一步', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final owner = Membership(storeId: 'new', storeName: '測試店', role: Role.owner, displayName: '老闆');
    await tester.pumpWidget(AppScope(
      state: AppState(_NewStore()),
      child: MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: OnboardingScreen(membership: owner, initialStep: 1),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('先略過'));
    await tester.pumpAndSettle();
    expect(find.text('要先完成「訂位網址與時段」，才能設定訂位頁。'), findsOneWidget);
    expect(find.text('訂位頁已經設定好了'), findsNothing);
    expect(find.text('沒有 logo，先用店名就好'), findsNothing);
    await tester.tap(find.text('設定訂位網址與時段'));
    await tester.pumpAndSettle();
    expect(find.text('建立線上訂位'), findsOneWidget);
  });

  testWidgets('訂位設定精簡說明後，仍可編輯時段並查看跨日、名額規則', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final owner = Membership(storeId: 'demo', storeName: '示範店', role: Role.owner, displayName: '老闆');
    const settings = ReservationSettings(
      storeId: 'demo', slug: 'demo', displayName: '示範店', enabled: true,
      firstSlot: '18:00', lastSlot: '19:00', slotMinutes: 60,
      maxGuestsPerSlot: 10, maxParty: 4, daysAhead: 7, sameDayCutoff: '01:00',
      slotTimes: ['18:00', '19:00'], slotLimitSupported: true,
    );
    await tester.pumpWidget(AppScope(
      state: AppState(DemoRepository()),
      child: MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: ReservationSettingsScreen(membership: owner, settings: settings),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('開放線上訂位'), findsOneWidget);
    expect(find.textContaining('關閉後訂位頁會顯示'), findsNothing);
    expect(find.textContaining('點 ✕ 刪除'), findsNothing);
    expect(find.text('新增時段'), findsOneWidget);
    expect(find.text('依星期另設時段'), findsOneWidget);
    expect(find.textContaining('跨日後仍可訂'), findsOneWidget);
    await tester.tap(find.byTooltip('刪除 18:00'));
    await tester.pumpAndSettle();
    expect(find.text('18:00'), findsNothing);
    expect(find.text('19:00'), findsOneWidget);
    await _show(tester, find.text('每日名額留空不限，店家新增訂位可超收'));
    expect(find.text('滿額後無法線上預訂，現場客不計。留空不限。'), findsOneWidget);
  });

  testWidgets('讀出原本的內容：預覽顯示大標；介紹只在欄位裡（訂位頁本身不顯示介紹）', (tester) async {
    await _open(tester, sisters: [
      Membership(storeId: 'xc', storeName: '示範咖啡館', role: Role.owner, displayName: '示範'),
    ]);
    expect(find.text('示範酒吧'), findsWidgets);
    expect(find.descendant(of: find.byType(AspectRatio), matching: find.text('老宅二樓的小酒吧')), findsNothing);
    expect(find.text('預覽'), findsOneWidget);
    expect(find.text('English'), findsWidgets);
    await _show(tester, find.text('一句話介紹（僅限姊妹店卡片）'));
    expect(find.text('老宅二樓的小酒吧'), findsOneWidget);
  });

  testWidgets('改大標，預覽馬上跟著變；切到英文看英文', (tester) async {
    await _open(tester);
    await _show(tester, find.text('大標'));
    await tester.enterText(_field('大標'), '大稻埕的夜晚');
    await tester.pump();
    await tester.scrollUntilVisible(find.text('預覽'), -300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(AspectRatio), matching: find.text('大稻埕的夜晚')), findsOneWidget); // 預覽
    await _show(tester, find.byType(SegmentedButton<String>));
    await tester.tap(find.descendant(of: find.byType(SegmentedButton<String>), matching: find.text('English')));
    await tester.pumpAndSettle();
    expect(find.text('Demo Bar'), findsWidgets);
    expect(find.text('地址（這個語言）'), findsOneWidget);
  });

  testWidgets('低消金額亂填：表單上直接說，不會存', (tester) async {
    final repo = await _open(tester);
    await _show(tester, find.text('低消金額（每人；空白＝不顯示低消）'));
    await tester.enterText(_field('低消金額（每人；空白＝不顯示低消）'), '0');
    await _save(tester);
    expect(find.text('低消金額要是 1～100000 的整數，或留白'), findsOneWidget);
    expect(repo.saved, isNull);
  });

  testWidgets('關掉英文再存：只存中文、文字和取景都帶過去', (tester) async {
    final repo = await _open(tester);
    await _show(tester, find.text('語言'));
    await tester.tap(find.descendant(of: find.byType(Wrap), matching: find.text('English')).first);
    await tester.pumpAndSettle();
    expect(find.byType(SegmentedButton<String>), findsNothing); // 只剩中文就不用切換
    await _show(tester, find.text('大標'));
    await tester.enterText(_field('大標'), '新店名');
    await _save(tester);
    final s = repo.saved!;
    expect(s.langs, ['zh']);
    expect(s.title, {'zh': '新店名'});
    expect(s.heroPos, '22% 45%');
    expect(s.toRow()['address_i18n'], <String, String>{});
    expect(find.text('已儲存訂位頁，客人重新整理就看得到'), findsOneWidget);
  });

  testWidgets('拿掉封面照：預覽沒有圖、取景拉桿不見、存成沒有封面照', (tester) async {
    final repo = await _open(tester);
    await _show(tester, find.text('封面照取景（拖拉看上面的預覽）'));
    await tester.ensureVisible(find.byTooltip('拿掉').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('拿掉').last);
    await tester.pumpAndSettle();
    expect(find.text('封面照取景（拖拉看上面的預覽）'), findsNothing);
    await _save(tester);
    expect(repo.saved!.heroUrl, isNull);
    expect(repo.saved!.heroPos, isNull);
    expect(repo.saved!.logoUrl, 'logo-xcw.png');
  });

  testWidgets('資訊卡：新增一列沒填中文標題卻填了內容，要求補標題', (tester) async {
    final repo = await _open(tester);
    await _show(tester, find.text('新增一列'));
    await tester.tap(find.text('新增一列'));
    await tester.pumpAndSettle();
    await _show(tester, find.widgetWithText(TextField, '內容').last);
    await tester.enterText(find.widgetWithText(TextField, '內容').last, '只有內容');
    await _save(tester);
    expect(find.text('資訊卡第 2 列要有中文標題'), findsOneWidget);
    expect(repo.saved, isNull);
  });

  testWidgets('有別的店才出現姊妹店選單', (tester) async {
    await _open(tester);
    await _show(tester, find.text('儲存'));
    expect(find.text('姊妹店'), findsNothing);
    await _open(tester, sisters: [Membership(storeId: 'xc', storeName: '小城外', role: Role.owner, displayName: '示範')]);
    await _show(tester, find.text('儲存'));
    expect(find.text('姊妹店'), findsOneWidget);
  });
}
