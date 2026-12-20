// 班表頁優化盤點（2026-12-05）第二批（只有公版）：畫面。
// 公版畫面要用公版的建置參數跑（沒加就整組略過；兩家店這一份照舊，見 schedule_saas_entry_test.dart）：
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/schedule_saas_entry_screen_test.dart
// 人名都是示範資料（虛構）。
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/payroll_screen.dart' show payrollEntryLabel;
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/common.dart' show SectionCard;

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  Future<(DemoRepository, List<Membership>)> signIn(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    final ms = await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'x');
      return repo.myMemberships();
    });
    return (repo, ms!);
  }

  Future<void> pump(WidgetTester tester, DemoRepository repo, Membership m) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 4000);
    addTearDown(tester.view.reset);
    final orig = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains('A RenderFlex overflowed by')) return;
      orig?.call(d);
    };
    addTearDown(() => FlutterError.onError = orig);
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: ScheduleScreen(membership: m)))));
    await tester.pumpAndSettle();
  }

  group('公版', () {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1);

    testWidgets('320 寬的班表圖例可換行，指休仍在卡片內', (tester) async {
      final (repo, ms) = await signIn(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 4000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(AppScope(
          state: AppState(repo),
          child: MaterialApp(
              theme: buildTheme(StorePalette.gold),
              home: Scaffold(body: ScheduleScreen(membership: ms.singleWhere((m) => m.storeId == 'yc'))))));
      await tester.pumpAndSettle();
      final legend = find.textContaining('營業中有空檔');
      expect(legend, findsOneWidget);
      expect(tester.getTopRight(legend).dx, lessThanOrEqualTo(320));
      expect(find.ancestor(of: find.textContaining('月指休／可以上的日子'), matching: find.byType(SectionCard)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('老闆看這個月：直接有「填下個月指休」的入口，點了到下個月的填指休', (tester) async {
      final (repo, ms) = await signIn(tester);
      await pump(tester, repo, ms.singleWhere((m) => m.storeId == 'yc'));
      final tile = find.text('填 ${next.month} 月指休／可以上的日子');
      expect(tile, findsOneWidget);
      final card = find.ancestor(of: tile, matching: find.byType(SectionCard));
      expect(card, findsOneWidget);
      expect(find.descendant(of: card, matching: find.textContaining('替大家填，或請大家 ${now.month}/')), findsOneWidget);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text('${next.month} 月指休／可以上'), findsOneWidget);
    });

    testWidgets('員工看這個月：截止日以前才有入口', (tester) async {
      final (repo, ms) = await signIn(tester);
      final cafe = ms.singleWhere((m) => m.storeId == 'xc');
      expect(cafe.role, Role.staff);
      final deadline = (await tester.runAsync(() => repo.shiftPlanSetup('xc', DateTime(now.year, now.month))))!.deadline;
      await pump(tester, repo, cafe);
      final tile = find.text('填 ${next.month} 月指休／可以上的日子');
      if (now.day <= deadline) {
        expect(find.ancestor(of: tile, matching: find.byType(SectionCard)), findsOneWidget);
        expect(find.text('${now.month}/$deadline 前填好，排班會照著排'), findsOneWidget);
      } else {
        expect(tile, findsNothing);
      }
    });

    testWidgets('打卡卡片收合時顯示提示，展開才顯示出勤管理和當月薪資', (tester) async {
      final (repo, ms) = await signIn(tester);
      await pump(tester, repo, ms.singleWhere((m) => m.storeId == 'yc'));
      expect(find.widgetWithText(OutlinedButton, payrollEntryLabel(bizMonth())), findsNothing);
      expect(find.text('出勤管理、薪資在這裡'), findsOneWidget);
      expect(find.textContaining('員工資料'), findsNothing);
      await tester.tap(find.text('打卡・薪資'));
      await tester.pumpAndSettle();
      expect(find.text('出勤管理、薪資在這裡'), findsNothing, reason: '展開之後按鈕都看得到，不用再說');
      expect(find.text('出勤管理'), findsOneWidget);
      // 跟著班表正在看的月份（實測 1210 #20）：班表一打開是營業日這個月
      expect(find.widgetWithText(OutlinedButton, payrollEntryLabel(bizMonth())), findsOneWidget);
    });

    testWidgets('用班別的店：時數說明寫班別名稱，不寫代碼', (tester) async {
      final (repo, ms) = await signIn(tester);
      await pump(tester, repo, ms.singleWhere((m) => m.storeId == 'xc'));
      expect(find.text('圖例'), findsNothing);
      final caption = tester.widget<Text>(find.textContaining('時數：')).data!;
      expect(caption, contains('早班'));
      expect(caption, contains('午班'));
      expect(caption, isNot(contains('AM')));
      expect(caption, isNot(contains('PM')));
    });
  }, skip: !AppConfig.selfSignup);
}
