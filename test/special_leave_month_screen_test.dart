// ops 0175（老闆 2026-11-29）：統計表改特休只動畫面上那個月。
// 存檔途中切到別的月份，也要寫回原本那個月；起算日之前的月份先擋下來，未休／補休也不先存。
// 人名都是示範資料（虛構）。畫面會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/special_leave_month_screen_test.dart
@TestOn('browser')
library;

import 'package:yincheng_ops/zg_now.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/shift_off_rules.dart';
import 'package:yincheng_ops/screens/schedule_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _Repo extends DemoRepository {
  Completer<void>? gate; // 不是 null 時，月統計要等它完成才寫進去
  DateTime? startOverride;
  final statsMonths = <DateTime>[];
  final leaveMonths = <DateTime>[];

  @override
  Future<void> saveShiftStats(String storeId, String personId, DateTime month, ShiftStats s) async {
    statsMonths.add(month);
    await gate?.future;
    return super.saveShiftStats(storeId, personId, month, s);
  }

  @override
  Future<void> setSpecialLeave(String personId, double balance, {required DateTime month, String? note}) {
    leaveMonths.add(month);
    return super.setSpecialLeave(personId, balance, month: month, note: note);
  }

  @override
  Future<Map<String, SpecialLeave>?> specialLeaveStatus(String storeId, DateTime month) async {
    final m = await super.specialLeaveStatus(storeId, month);
    if (startOverride == null || m == null) return m;
    return {for (final e in m.entries) e.key: SpecialLeave(start: startOverride, balance: null)};
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));
  final now = zgNow();
  final next = DateTime(now.year, now.month + 1);

  Future<String> pump(WidgetTester tester, _Repo repo) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 4000);
    addTearDown(tester.view.reset);
    // 班表週格子在測試字型下高 1px（main 上就有，不是這次改的），只略過版面溢出，其他錯誤照常讓測試失敗
    final orig = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains('A RenderFlex overflowed by')) return;
      orig?.call(d);
    };
    addTearDown(() => FlutterError.onError = orig);
    await tester.runAsync(() => repo.signIn('owner@x', 'x'));
    final people = (await tester.runAsync(() => repo.shiftMonth('yc', next)))!.people;
    final m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: Scaffold(body: ScheduleScreen(membership: m)))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('下個月'));
    await tester.pumpAndSettle();
    return people.firstWhere((p) => p.isFull).shortLabel;
  }

  Future<void> openStats(WidgetTester tester, String name) async {
    await tester.tap(find.descendant(of: find.byType(Table), matching: find.text(name)).last);
    await tester.pumpAndSettle();
  }

  testWidgets('存檔途中切到上個月，特休還是記在原本那個月', (tester) async {
    final repo = _Repo();
    final name = await pump(tester, repo);
    await openStats(tester, name);
    await tester.enterText(find.widgetWithText(TextField, '特休 ${next.month} 月底改成剩幾天'), '9');
    repo.gate = Completer<void>();
    await tester.tap(find.text('儲存'));
    await tester.pump();
    await tester.tap(find.byTooltip('上個月'));
    await tester.pump();
    repo.gate!.complete();
    await tester.pumpAndSettle();
    expect(repo.statsMonths, [next]);
    expect(repo.leaveMonths, [next]);
  });

  testWidgets('起算日之前的月份：先擋下來，未休／補休、特休都不存', (tester) async {
    final repo = _Repo()..startOverride = DateTime(2099, 1, 1);
    final name = await pump(tester, repo);
    await openStats(tester, name);
    await tester.enterText(find.widgetWithText(TextField, '未休／補休 ${next.month} 月底改成（天）'), '8');
    await tester.enterText(find.widgetWithText(TextField, '特休 ${next.month} 月底改成剩幾天'), '3');
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('特休從 2099/1/1 才開始算'), findsOneWidget);
    expect(repo.statsMonths, isEmpty);
    expect(repo.leaveMonths, isEmpty);
  });
}
