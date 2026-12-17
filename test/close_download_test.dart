// 收費前第 4 批 A4（ops 0293）：申請刪除店家之後，「方案與付款」最下面多一顆「下載全部出勤紀錄」，
// 刪除前先把打卡紀錄帶走（勞基法要保存 5 年）；確認視窗也寫出刪除前會寄信提醒。
// AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/close_download_test.dart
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
import 'package:yincheng_ops/data/subscription.dart';
import 'package:yincheng_ops/screens/plan_screen.dart';
import 'package:yincheng_ops/theme.dart';

/// 公版的一家店；[closing]＝已經申請刪除
class _Repo extends DemoRepository {
  _Repo({required this.closing});
  final bool closing;
  final calls = <(String, DateTime, DateTime)>[];

  static final m = Membership(
      storeId: 'st1', storeName: '示範酒吧', role: Role.owner, displayName: '示範');

  @override
  Future<List<Membership>> myMemberships() async => [m];

  @override
  Future<SubscriptionStatus> subscriptionStatus(String storeId) async =>
      SubscriptionStatus(
        managed: true,
        status: closing ? 'cancelled' : 'trial',
        access: closing ? 'readonly' : 'full',
        closing: closing,
        deleteAfter: closing ? DateTime(2031, 8, 1) : null,
        trialEndsAt: DateTime(2031, 7, 1),
        daysLeft: 30,
        priceFirst: 990,
        priceExtra: 690,
        monthlyTotal: 990,
      );

  @override
  Future<List<AttendanceExportRow>> attendanceExport(
      String storeId, DateTime from, DateTime to) async {
    calls.add((storeId, from, to));
    return const [];
  }
}

Future<_Repo> _pump(WidgetTester tester, {required bool closing}) async {
  SharedPreferences.setMockInitialValues({});
  await initializeDateFormatting('zh_TW');
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = _Repo(closing: closing);
  await tester.runAsync(() => repo.signIn('owner@demo', 'demo'));
  final state = AppState(repo);
  await tester.runAsync(state.loadMemberships);
  // loadSubscription 只在公版建置（SELF_SIGNUP）才讀；CI 用一般建置跑，直接把方案狀態放進去
  state.sub = await repo.subscriptionStatus('st1');
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: PlanScreen(membership: _Repo.m))));
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  testWidgets('申請刪除之後：寫出刪除前會寄信、有一顆下載全部出勤紀錄', (tester) async {
    final repo = await _pump(tester, closing: true);
    final btn = find.byKey(const Key('close-download-attendance'));
    await tester.scrollUntilVisible(btn, 200);
    await tester.ensureVisible(btn); // 捲到看得到之後要再 pump，不然點的位置還在畫面外
    await tester.pumpAndSettle();
    expect(find.text('刪除前先把資料帶走'), findsOneWidget);
    expect(find.textContaining('刪除前 14 天、3 天會寄信提醒老闆'), findsOneWidget);
    expect(find.text('下載全部出勤紀錄（示範酒吧）'), findsOneWidget);
    await tester.tap(btn);
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    // 從很早以前抓到今天（全部），只抓這一家
    expect(repo.calls, hasLength(1));
    expect(repo.calls.single.$1, 'st1');
    expect(repo.calls.single.$2.year, 2000);
    await tester.pumpAndSettle();
  });

  testWidgets('還沒申請刪除：沒有下載按鈕，確認視窗寫出刪除前會寄信提醒', (tester) async {
    await _pump(tester, closing: false);
    expect(find.byKey(const Key('close-download-attendance')), findsNothing);
    final del = find.widgetWithText(OutlinedButton, '刪除店家…');
    await tester.scrollUntilVisible(del, 200);
    await tester.ensureVisible(del);
    await tester.pumpAndSettle();
    await tester.tap(del);
    await tester.pumpAndSettle();
    expect(find.textContaining('刪除前 14 天、3 天會寄信提醒'), findsOneWidget);
  });
}
