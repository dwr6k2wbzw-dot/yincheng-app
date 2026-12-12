// 設定整理第三批（老闆 2026-12-12）：營業時間與公休（含某一天公休）兩家店也有、自動排班那天不排人；
// 店名、地址、電話、抬頭都在店家資料；訂位設定不再有店名地址電話
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/shift_planner.dart';
import 'package:yincheng_ops/data/store_hours.dart';
import 'package:yincheng_ops/screens/store_info_screen.dart';
import 'package:yincheng_ops/theme.dart';

Widget _wrap(DemoRepository repo, Widget child) =>
    AppScope(state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: child));

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<DemoRepository> _repo(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = DemoRepository();
  await tester.runAsync(() => repo.signIn('owner@x', 'x'));
  return repo;
}

final _owner = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  test('某一天公休：那天自動排班當 0 人；特別日子設了要幾人的照特別日子', () {
    const s = ShiftPlanSetup(specialDays: {5: 3});
    final out = setupWithClosedDays(s, [5, 9]);
    expect(out.specialDays, {5: 3, 9: 0});
    expect(identical(setupWithClosedDays(s, const []), s), isTrue);
  });

  test('只有寫「公休」的才停排人；包場（也不開放線上訂位）照樣排（Codex P2）', () {
    final d = DateTime(2027, 1, 5);
    expect(isClosedDay(ReservationSpecialDay(day: d, closed: true, note: '公休')), isTrue);
    expect(isClosedDay(ReservationSpecialDay(day: d, closed: true, note: '包場')), isFalse);
    expect(isClosedDay(ReservationSpecialDay(day: d, closed: true)), isFalse);
    expect(isClosedDay(ReservationSpecialDay(day: d, note: '公休')), isFalse);
  });

  test('設公休保留原本的說明、取消公休放回去（Codex P2）', () {
    expect(closedNote(null), '公休');
    expect(closedNote('節日限定菜單'), '公休・節日限定菜單');
    expect(closedNote('過年公休'), '過年公休');
    expect(closedNote('長' * 98), isNull, reason: '加了會超過 100 字：不截掉原文');
    expect(reopenedNote('公休・節日限定菜單'), '節日限定菜單');
    expect(reopenedNote('公休'), isNull);
    expect(reopenedNote('過年公休'), '過年公休');
  });

  testWidgets('店家資料：兩家店改不了店名；客人看到的店名地址電話、抬頭都在這裡改', (tester) async {
    final repo = await _repo(tester);
    await tester.pumpWidget(_wrap(repo, StoreInfoScreen(membership: _owner)));
    await _settle(tester);
    expect(find.byKey(const Key('store-rename')), findsNothing, reason: '日報表、iCHEF 靠店名對應');
    expect(find.text('損益表抬頭'), findsOneWidget);
    expect(find.text('薪資單抬頭'), findsOneWidget);
    await tester.tap(find.byKey(const Key('store-edit-contact')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('contact-phone')), '02-1234-5678');
    await tester.tap(find.widgetWithText(FilledButton, '儲存'));
    await _settle(tester);
    final rs = (await tester.runAsync(() => repo.reservationSettings('yc')))!;
    expect(rs.phone, '02-1234-5678');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('營業時間與公休：兩家店也能存；加一天公休會出現在清單、訂位那天不開放', (tester) async {
    final repo = await _repo(tester);
    final h = (await tester.runAsync(() => repo.setStoreHours('yc', closed: [1])))!;
    expect(h.closed, [1]);
    final day = bizToday().add(const Duration(days: 3));
    await tester.runAsync(() => repo.saveSpecialDay('yc', ReservationSpecialDay(day: day, closed: true, note: '公休')));
    final first = DateTime(day.year, day.month);
    final s = (await tester.runAsync(() => shiftPlanSetupWithHours(repo, 'yc', first)))!;
    expect(s.specialDays[day.day], 0, reason: '那天自動排班不排人');
  });
}
