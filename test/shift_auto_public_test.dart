@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/store_hours.dart';
import 'package:yincheng_ops/screens/shift_plan_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _PlanRepo extends DemoRepository {
  bool draft = true, bound = true, limit = false, missingTimes = false;
  int sends = 0;
  int bindingReads = 0;
  final Map<String, ShiftStats> stats = {};
  int statSaves = 0;

  @override
  Future<ShiftMonth> shiftMonth(String storeId, DateTime month) async => ShiftMonth(month, [
    ShiftPerson(id: 'a', name: '小安'),
    ShiftPerson(id: 'b', name: '小晴', kind: 'part'),
  ], {}, {}, {...stats}, []);

  @override
  Future<void> saveShiftStats(String storeId, String personId, DateTime month, ShiftStats s) async {
    statSaves++;
    stats[personId] = s;
  }

  @override
  Future<ShiftPlanDraft?> shiftPlanDraft(String storeId, DateTime month) async => !draft ? null : const ShiftPlanDraft({
    'a': {1: 'V', 2: '15:30-22:00'},
    'b': {1: '18:00-23:00'},
  }, {}, null, null);

  @override
  Future<List<ShiftMarkTime>> shiftMarkTimes(String storeId) async {
    if (missingTimes) throw Exception('讀取失敗');
    return const [
      ShiftMarkTime(mark: 'V', timeRange: '17:00-23:00'),
      ShiftMarkTime(mark: 'V', weekday: 5, timeRange: '18:30-01:30'),
    ];
  }

  @override
  Future<ShiftPlanSetup> shiftPlanSetup(String storeId, DateTime month) async => ShiftPlanSetup(
    staffing: staffing,
    requests: const {'a': {1: 'off'}},
    rules: const {'a': ShiftRule(personId: 'a', weekdayMarks: {6: '15:30-22:00'})},
  );
  StoreHours? hours;
  Map<int, StaffingNeed> staffing = const {};
  @override
  Future<StoreHours?> storeHours(String storeId) async => hours;
  @override
  Future<List<ReservationSpecialDay>> specialDays(String storeId, DateTime from, DateTime to) async => [];
  @override
  Future<List<StaffEntry>> staffDirectory(String storeId) async => [];
  @override
  Future<bool> lineGroupBound(String storeId) async {
    bindingReads++;
    return bound;
  }
  @override
  Future<String> remindShiftRequests(String storeId, DateTime month) async {
    sends++;
    if (limit) throw Exception('message: 這個月已經提醒兩次了,');
    return 'ok';
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));
  final now = DateTime.now();
  final next = DateTime(now.year, now.month + 1);
  Future<_PlanRepo> pump(WidgetTester t, DateTime month,
      {double width = 390, bool draft = true, bool missingTimes = false, Role role = Role.owner, ShiftStats? stats, void Function(_PlanRepo r)? set}) async {
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 844);
    addTearDown(t.view.reset);
    final repo = _PlanRepo()..draft = draft..missingTimes = missingTimes;
    if (stats != null) repo.stats['a'] = stats;
    set?.call(repo);
    final m = Membership(storeId: 'plan-demo', storeName: '雨天咖啡', role: role, displayName: '範例');
    await t.pumpWidget(AppScope(
      state: AppState(repo)..current = m,
      child: MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: ShiftAutoPlanScreen(key: UniqueKey(), membership: m, month: month, markBg: (_) => null),
      ),
    ));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    return repo;
  }

  Future<void> tap(WidgetTester t, String label) async {
    await t.tap(find.text(label));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  testWidgets('休假確認只顯示有資料的當月假日，不推算未收錄的日期', (t) async {
    await pump(t, DateTime(2027, 1), draft: false, width: 320);
    expect(find.text('1/1（五）'), AppConfig.selfSignup ? findsOneWidget : findsNothing);
    expect(find.text('確認，開始排班'), findsOneWidget);
    await pump(t, DateTime(2099, 1), draft: false);
    expect(find.textContaining('國定假日'), findsNothing);
  });

  testWidgets('草稿圖例收合後仍標記缺班和衝突，原店沒有新增按鈕', (t) async {
    await pump(t, next, width: 320);
    if (!AppConfig.selfSignup) {
      expect(find.text('看圖例'), findsNothing);
      expect(find.text('正職'), findsOneWidget);
      expect(find.text('提醒 LINE 群組'), findsNothing);
      return;
    }
    expect(find.text('正職人數'), findsOneWidget);
    expect(find.textContaining('1 缺\n'), findsWidgets);
    expect(find.byIcon(Icons.error), findsWidgets);
    expect(find.textContaining('金框'), findsNothing);
    await tap(t, '看圖例');
    expect(find.textContaining('金框'), findsOneWidget);
    await tap(t, '收合圖例');
    expect(find.textContaining('金框'), findsNothing);
  });

  testWidgets('草稿上可以改應休：取消、返回都回草稿不存，存好才重排，補休照舊', (t) async {
    final repo = await pump(t, next, width: 320, stats: const ShiftStats(shouldOff: 9, compUnused: 2));
    final edit = find.byKey(const Key('plan-edit-off'));
    final save = find.byKey(const Key('plan-off-save'));
    Future<void> open() async {
      await t.ensureVisible(edit);
      await t.pumpAndSettle();
      await t.tap(edit);
      await t.pumpAndSettle();
      expect(find.text('存好並重排'), findsOneWidget);
    }

    await open();
    await tap(t, '取消');
    expect(edit, findsOneWidget);
    await open();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(edit, findsOneWidget);
    expect(repo.statSaves, 0);

    await open();
    await t.tap(find.byIcon(Icons.add_circle_outline).first);
    await t.pumpAndSettle();
    await t.tap(save);
    await t.pumpAndSettle();
    expect(repo.statSaves, 1);
    expect(find.textContaining('重排會改'), findsOneWidget);
    await tap(t, '更新草稿');
    expect(edit, findsOneWidget);
    expect(repo.stats['a']!.shouldOff, 10);
    expect(repo.stats['a']!.compUnused, 2);
    // 數字沒變：不能按存
    await open();
    expect(t.widget<FilledButton>(save).onPressed, isNull);
    await t.tap(find.byIcon(Icons.remove_circle_outline).first);
    await t.pumpAndSettle();
    await t.tap(save);
    await t.pumpAndSettle();
    expect(repo.stats['a']!.shouldOff, 9);
  });

  group('公版草稿', () {
    testWidgets('人數夠、但營業時間有一段沒人：格子標「!」，下面說是哪一段（GPT 驗收 ZD30-02）', (t) async {
      await pump(t, next, width: 1200, set: (r) => r
        ..hours = const StoreHours(open: '17:00', close: '02:00', saas: true)
        ..staffing = {for (var w = 1; w <= 7; w++) w: const StaffingNeed(1, 0)});
      // 1 號兩個人最晚到 23:00（週五的 V 到 01:30），2 號只到 22:00：人數都夠
      expect(find.text('2/1!'), findsOneWidget);
      expect(find.text('1/1!'), findsOneWidget);
      final m = next.month;
      expect(find.text('・$m/2 人數夠，但 22:00–02:00 沒人上班'), findsOneWidget);
    });

    testWidgets('星期例外跨夜班、個人時段和缺時間分開呈現', (t) async {
      // 2038/1/1 是星期五。
      await pump(t, DateTime(2038, 1), width: 320);
      await tap(t, 'V');
      expect(find.text('V・18:30–隔日 01:30'), findsOneWidget);
      Navigator.pop(t.element(find.text('清除')));
      await t.pumpAndSettle();
      await tap(t, '15:30\n22:00');
      expect(find.text('V・17:00–23:00'), findsOneWidget);
      expect(find.text('15:30-22:00'), findsOneWidget);
      Navigator.pop(t.element(find.text('清除')));
      await t.pumpAndSettle();
      await pump(t, DateTime(2038, 1), missingTimes: true);
      await tap(t, 'V');
      expect(find.text('V・未設定時間'), findsOneWidget);
    });
    testWidgets('提醒整個工作群組要確認，取消與複製不發送，文字不含員工名單', (t) async {
      final repo = await pump(t, next, width: 320);
      String copied = '';
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'] as String;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await tap(t, '提醒 LINE 群組');
      expect(find.textContaining('雨天咖啡'), findsOneWidget);
      expect(find.textContaining('群組所有人'), findsOneWidget);
      await tap(t, '取消');
      await tap(t, '複製提醒文字');
      expect(copied, contains('雨天咖啡'));
      expect(copied, isNot(contains('小晴')));
      expect(repo.sends, 0);
      await tap(t, '提醒 LINE 群組');
      await tap(t, '傳到群組');
      expect(repo.sends, 1);
    });
    testWidgets('老闆未綁定時不發送，店長由伺服器檢查上限，兩者均可改用複製', (t) async {
      var repo = await pump(t, next);
      repo.bound = false;
      await tap(t, '提醒 LINE 群組');
      await tap(t, '傳到群組');
      expect(repo.sends, 0);
      expect(find.textContaining('還沒綁定'), findsOneWidget);
      expect(find.widgetWithText(AlertDialog, '複製提醒文字'), findsOneWidget);
      await tap(t, '取消');
      repo = await pump(t, next, role: Role.manager);
      repo.limit = true;
      await tap(t, '提醒 LINE 群組');
      await tap(t, '傳到群組');
      expect(repo.bindingReads, 0);
      expect(repo.sends, 1);
      expect(find.widgetWithText(AlertDialog, '複製提醒文字'), findsOneWidget);
      expect(find.text('傳到群組'), findsNothing);
    });
    testWidgets('本月與非主管沒有群組提醒入口', (t) async {
      await pump(t, DateTime(now.year, now.month));
      expect(find.text('提醒 LINE 群組'), findsNothing);
      await pump(t, next, role: Role.staff);
      expect(find.text('提醒 LINE 群組'), findsNothing);
    });
  }, skip: !AppConfig.selfSignup);
}
