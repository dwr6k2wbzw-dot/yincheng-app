// 打卡自己按上班／下班、漏打和待確認一鍵處理（ops 0254，老闆 2026-12-12；2026-12-29 起在「待處理」）。人名都是示範資料（虛構）。要用瀏覽器跑：
//   flutter test --platform chrome test/punch_choose_type_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/attendance_manage_screen.dart';
import 'package:yincheng_ops/theme.dart';

final _owner = Membership(
    storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  test('審核結果：更正也算數；標籤', () {
    expect(reviewKeeps('as_out'), isTrue);
    expect(reviewKeeps('confirmed'), isTrue);
    expect(reviewKeeps('rejected'), isFalse);
    expect(reviewKeeps(null), isFalse);
    expect(punchFlagLabel('duplicate'), '10 分鐘內重複按');
    expect(PunchHistoryEntry(at: DateTime(2026), action: 'review', decision: 'as_out').label, '改成下班');
  });

  Future<(DemoRepository, ShiftMonth)> open(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    await tester.runAsync(() => repo.signIn('owner@x', 'x'));
    final sm =
        (await tester.runAsync(() => repo.shiftMonth('yc', bizMonth())))!;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold),
            home: Scaffold(
                body: AttendanceManageScreen(
                    membership: _owner, data: sm, codeTimes: const {})))));
    await tester.pumpAndSettle();
    return (repo, sm);
  }

  testWidgets('漏打下班：一鍵「其實是下班」→ 變成漏打上班、接著補上班時間；原始紀錄照更正的顯示', (tester) async {
    final (repo, _) = await open(tester);
    // 小魚昨天那筆也漏打下班，所以看阿明這一筆的按鈕
    Finder ming(String key, String text) => find.descendant(of: find.byKey(Key('anomaly-$key')), matching: find.text(text));
    expect(ming('flip-demo0', '其實是下班'), findsOneWidget);
    expect(ming('drop-demo0', '多按的，不算'), findsOneWidget);
    expect(ming('amend-f0', '補下班時間'), findsOneWidget);
    await tester.tap(find.byKey(const Key('anomaly-flip-demo0')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing, reason: '一鍵，不用寫原因');
    expect(find.text('漏打上班'), findsOneWidget);
    expect(ming('amend-f0', '補上班時間'), findsOneWidget);
    final row = (await tester.runAsync(
            () => repo.attendanceExport('yc', DateTime(2000), DateTime(2100))))!
        .firstWhere((r) => r.punchId == 'demo0');
    expect((row.punchType, row.review), ('out', 'as_out'));
    final h = (await tester.runAsync(() => repo.punchHistory('demo0')))!;
    expect(h.last.reason, contains('店長在待處理按的'), reason: '原因自動寫好、記在歷程');
    // 按錯了：再按「其實是上班」＝改回原本的
    await tester.tap(find.byKey(const Key('anomaly-flip-demo0')));
    await tester.pumpAndSettle();
    expect(find.text('漏打上班'), findsNothing);
    expect(ming('amend-f0', '補下班時間'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('漏打下班：「多按的，不算」→ 不再列', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('anomaly-drop-demo0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('anomaly-flip-demo0')), findsNothing);
    expect(find.byKey(const Key('anomaly-amend-f0')), findsNothing);
  });

  testWidgets('待確認：一鍵「算數」、不用寫原因', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('anomaly-keep-demo2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('anomaly-keep-demo2')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byKey(const Key('anomaly-keep-demo2')), findsNothing);
  });

  testWidgets('原始紀錄：漏打下班那筆按「其實是下班」→ 不再寫漏打下班；改成不採用再改成確認 → 回到上班（Codex P2）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    await tester.runAsync(() => repo.signIn('owner@x', 'x'));
    final row = (await tester.runAsync(() => repo.attendanceExport('yc', DateTime(2000), DateTime(2100))))!
        .firstWhere((r) => r.punchId == 'demo0');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: PunchDetailScreen(row: row, missingOut: true))));
    await tester.pumpAndSettle();
    Future<void> reason(String button) async {
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
      await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '測試原因');
      await tester.tap(find.widgetWithText(FilledButton, '確定'));
      await tester.pumpAndSettle();
    }

    expect(find.textContaining('目前：漏打下班'), findsOneWidget);
    await reason('其實是下班');
    expect(find.textContaining('目前：漏打下班'), findsNothing);
    expect(find.textContaining('目前：店長改成下班'), findsOneWidget);
    await reason('改成不採用');
    await reason('改成確認');
    expect(find.textContaining('阿明・上班').evaluate().isNotEmpty || find.textContaining('・上班').evaluate().isNotEmpty, isTrue,
        reason: '確認＝照原本記的上班');
    expect(find.text('其實是下班'), findsOneWidget, reason: '回到上班，再按一次就是改成下班（不會指錯方向）');
    expect(find.textContaining('目前：漏打下班'), findsOneWidget, reason: '回到上班，原本的漏打下班照樣成立');
  });
}
