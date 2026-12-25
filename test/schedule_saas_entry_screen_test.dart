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
import 'package:yincheng_ops/screens/shift_plan_screen.dart';
import 'package:yincheng_ops/data/repository.dart' show ShiftRequestIds, ShiftRule;
import 'package:yincheng_ops/data/schedule_month_memory.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/common.dart' show SectionCard;

class _ProgressRepo extends DemoRepository {
  final reads = <DateTime>[];
  bool fail = false;

  @override
  Future<ShiftRequestIds> shiftRequestIds(String storeId, DateTime month) async {
    reads.add(month);
    if (fail) throw StateError('測試進度讀取失敗');
    final ids = await super.shiftRequestIds(storeId, month);
    return (available: ids.available, departed: {'p4'});
  }
}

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

  testWidgets('自用店保留原本四顆設定，不增加頁首捷徑或可上日名單', (tester) async {
    final (repo, ms) = await signIn(tester);
    await pump(tester, repo, ms.singleWhere((m) => m.storeId == 'yc'));
    for (final label in ['排班人員', '班別與上班時間', '排班條件', '修改紀錄']) {
      expect(find.widgetWithText(OutlinedButton, label), findsOneWidget);
    }
    expect(find.byKey(const Key('schedule-settings-top')), findsNothing);
    expect(find.textContaining('兼職有填可上日'), findsNothing);
  }, skip: AppConfig.selfSignup);

  group('公版', () {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1);
    // 指休照日曆月；每月 1 號半夜班表一打開還是上個月：先指定看日曆上的這個月
    void thisMonth(String storeId) {
      rememberScheduleMonth(storeId, now);
      addTearDown(() => rememberScheduleMonth(storeId, bizMonth()));
    }

    testWidgets('320 寬的班表圖例可換行，指休仍在卡片內', (tester) async {
      final (repo, ms) = await signIn(tester);
      thisMonth('yc');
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
      thisMonth('yc');
      await pump(tester, repo, ms.singleWhere((m) => m.storeId == 'yc'));
      final tile = find.text('填 ${next.month} 月指休／可以上的日子');
      expect(tile, findsOneWidget);
      final card = find.ancestor(of: tile, matching: find.byType(SectionCard));
      expect(card, findsOneWidget);
      final deadline = (await tester.runAsync(() => repo.shiftPlanSetup('yc', next)))!.deadline;
      final hint = now.day > deadline
          ? '${now.month}/$deadline 已截止，店長仍可代填'
          : '替大家填，或請大家 ${now.month}/$deadline 前自己填';
      expect(find.descendant(of: card, matching: find.text(hint)), findsOneWidget);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text('${next.month} 月指休／可以上'), findsOneWidget);
    });

    testWidgets('員工看這個月：截止日以前才有入口', (tester) async {
      final (repo, ms) = await signIn(tester);
      final cafe = ms.singleWhere((m) => m.storeId == 'xc');
      expect(cafe.role, Role.staff);
      thisMonth('xc');
      final deadline = (await tester.runAsync(() => repo.shiftPlanSetup('xc', DateTime(now.year, now.month))))!.deadline;
      await pump(tester, repo, cafe);
      expect(find.byKey(const Key('schedule-settings-top')), findsNothing);
      expect(find.textContaining('兼職有填可上日'), findsNothing);
      final tile = find.text('填 ${next.month} 月指休／可以上的日子');
      if (now.day <= deadline) {
        expect(find.ancestor(of: tile, matching: find.byType(SectionCard)), findsOneWidget);
        expect(find.text('${now.month}/$deadline 前填好，排班會照著排'), findsOneWidget);
      } else {
        expect(tile, findsNothing);
      }
    });

    testWidgets('可上日逐人計算，只算 on，不算正職、代劃特休和已離職，名單可直接代填', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final repo = _ProgressRepo();
      final m = (await tester.runAsync(() async {
        await repo.signIn('owner@demo', 'x');
        await repo.setShiftRequest('yc', 'p0', next, 'on');
        await repo.setShiftRequest('yc', 'p0', DateTime(next.year, next.month, 2), 'on');
        await repo.setShiftRequest('yc', 'p1', next, 'special');
        await repo.setShiftRequest('yc', 'p2', next, 'off');
        await repo.setShiftRequest('yc', 'f0', next, 'on');
        return (await repo.myMemberships()).singleWhere((m) => m.storeId == 'yc');
      }))!;
      thisMonth(m.storeId);
      await pump(tester, repo, m);
      expect(repo.reads, [next]);
      expect(find.text('兼職有填可上日 1／4 人・查看名單'), findsOneWidget);
      await tester.tap(find.byKey(const Key('part-availability')));
      await tester.pumpAndSettle();
      final items = find.descendant(of: find.byType(BottomSheet), matching: find.byType(ListTile));
      expect(items, findsNWidgets(3));
      final selected = tester.widget<ListTile>(items.first).title! as Text;
      await tester.tap(items.first);
      await tester.pumpAndSettle();
      expect(find.text('${selected.data}・兼職'), findsOneWidget);
      expect(find.text('${next.month} 月指休／可以上'), findsOneWidget);
      repo.fail = true;
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('暫時讀不到可上日'), findsOneWidget);
      expect(find.textContaining('兼職有填可上日'), findsNothing);
    });

    testWidgets('排好與尚未排都有四個設定捷徑，偏好與個人上限分開顯示', (tester) async {
      final (repo, ms) = await signIn(tester);
      final m = ms.singleWhere((m) => m.storeId == 'yc');
      thisMonth('yc');
      await repo.saveShiftPreferRun('yc', 5);
      await repo.saveShiftRule('yc', const ShiftRule(personId: 'f0', maxConsecutive: 4));
      await pump(tester, repo, m);
      final shortcut = find.byKey(const Key('schedule-settings-top'));
      expect(shortcut, findsOneWidget);
      expect(tester.getTopLeft(shortcut).dy, lessThan(200), reason: '在最上面，不用往下找');
      await tester.tap(find.byTooltip('下個月'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('replan-top')), findsNothing);
      await tester.tap(shortcut);
      await tester.pumpAndSettle();
      for (final label in ['排班人員', '班別與上班時間', '排班條件', '修改紀錄']) {
        expect(find.descendant(of: find.byType(BottomSheet), matching: find.text(label)), findsOneWidget);
      }
      await tester.tap(find.byKey(const Key('schedule-action-2')));
      await tester.pumpAndSettle();
      expect(find.text('優先安排連上 5 天以內'), findsOneWidget);
      expect(find.textContaining('預設最多連上 6 天'), findsOneWidget);
      expect(find.text('最多連上 4 天'), findsOneWidget);
      expect(find.textContaining('隔日 01:30'), findsOneWidget);
      await tester.tap(find.text('優先安排連上 5 天以內'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('不設'));
      await tester.pumpAndSettle();
      expect(find.text('預設最多連上 6 天'), findsOneWidget);
      final rules = await repo.shiftPlanSetup('yc', next);
      expect(rules.preferRun, isNull);
      expect(rules.rules['f0']!.maxConsecutive, 4);
    });

    testWidgets('新店在窄螢幕修改每天人數，儲存後才回到待辦', (tester) async {
      final (repo, ms) = await signIn(tester);
      final m = ms.singleWhere((m) => m.storeId == 'yc');
      final data = await repo.shiftMonth(m.storeId, next);
      final before = (await repo.shiftPlanSetup(m.storeId, next)).staffing[1]!.need;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 844);
      addTearDown(tester.view.reset);
      bool? done;
      await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(
          body: Builder(builder: (context) => TextButton(
            onPressed: () async {
              done = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => ShiftRulesScreen(
                membership: m, people: data.people, month: next, options: data.options, confirmSetup: true,
              )));
            },
            child: const Text('設人數'),
          )),
        )),
      ));
      await tester.tap(find.text('設人數'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('增加週一總人數'));
      await tester.pumpAndSettle();
      final save = find.byKey(const Key('confirm-shift-staffing'));
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(done, isTrue);
      expect((await repo.shiftPlanSetup(m.storeId, next)).staffing[1]!.need, before + 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('打卡卡片：排好的月份直接打開；還沒排的收著、寫裡面有什麼，按了才打開', (tester) async {
      final (repo, ms) = await signIn(tester);
      thisMonth('yc');
      await pump(tester, repo, ms.singleWhere((m) => m.storeId == 'yc'));
      // 跟著班表正在看的月份（實測 1210 #20）：班表一打開是營業日這個月；排好了，卡片在格子下面、一直開著（操作驗收 2026-12-22）
      expect(find.text('出勤管理'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, payrollEntryLabel(now)), findsOneWidget);
      await tester.tap(find.byTooltip('下個月'));
      await tester.pumpAndSettle();
      expect(find.text('出勤管理'), findsNothing);
      expect(find.text('出勤管理、薪資在這裡'), findsOneWidget);
      expect(find.textContaining('員工資料'), findsNothing);
      await tester.tap(find.text('打卡・薪資'));
      await tester.pumpAndSettle();
      expect(find.text('出勤管理、薪資在這裡'), findsNothing, reason: '展開之後按鈕都看得到，不用再說');
      expect(find.text('出勤管理'), findsOneWidget);
    });

    testWidgets('用班別的店：時數說明寫班別名稱，不寫代碼', (tester) async {
      final (repo, ms) = await signIn(tester);
      await pump(tester, repo, ms.singleWhere((m) => m.storeId == 'xc'));
      final caption = tester.widget<Text>(find.textContaining('時數：')).data!;
      expect(caption, contains('早班'));
      expect(caption, contains('午班'));
      expect(caption, isNot(contains('AM')));
      expect(caption, isNot(contains('PM')));
    });
  }, skip: !AppConfig.selfSignup);
}
