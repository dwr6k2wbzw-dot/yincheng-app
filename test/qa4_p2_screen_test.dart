// 第四份報告剩下的（公版試用）：要畫出畫面的部分。人名都是示範資料（虛構）。畫面會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/qa4_p2_screen_test.dart
//   flutter test --platform chrome --dart-define=SELF_SIGNUP=true test/qa4_p2_screen_test.dart --plain-name '店員新增一般訂位'
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/attendance_manage_screen.dart';
import 'package:yincheng_ops/screens/reservations_screen.dart';
import 'package:yincheng_ops/screens/settings_screen.dart';
import 'package:yincheng_ops/screens/stock_counts_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/common.dart';

final _owner = Membership(
    storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  Future<DemoRepository> signIn(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = DemoRepository();
    await tester.runAsync(() => repo.signIn('owner@x', 'x'));
    return repo;
  }

  Future<void> pump(WidgetTester tester, DemoRepository repo, Widget home,
      {Size size = const Size(320, 844)}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold), home: Scaffold(body: home))));
    await tester.pumpAndSettle();
  }

  testWidgets('Q28 320 寬：訂位頁「列表／時間軸／座位圖」那排不擠出畫面，右邊的新增訂位看得到', (tester) async {
    final repo = await signIn(tester);
    await pump(tester, repo, ReservationsScreen(membership: _owner, embedded: true));
    // 第 5 批 B-06：右下角今天有「現場客」「新增訂位」兩顆，320 寬都放得下、不重疊
    final add = find.byKey(const Key('res-add')), walk = find.byKey(const Key('res-walkin'));
    expect(add, findsOneWidget);
    expect(tester.getRect(add).right, lessThanOrEqualTo(320));
    expect(tester.getRect(walk).left, greaterThanOrEqualTo(0));
    expect(tester.getRect(walk).right, lessThan(tester.getRect(add).left));
  });

  testWidgets('店員新增一般訂位：電話和 Email 都可以空白，仍依選的時段訂位', (tester) async {
    final repo = await signIn(tester);
    final today = bizToday();
    final day = DateTime(today.year, today.month, today.day + 3);
    await pump(tester, repo,
        ReservationsScreen(membership: _owner, initialDay: day, embedded: true),
        size: const Size(390, 844));
    expect(find.byKey(const Key('res-walkin')), findsNothing, reason: '別天沒有現場客');
    await tester.tap(find.byKey(const Key('res-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SelectChip, '20:30'));
    await tester.enterText(find.widgetWithText(TextField, '姓名'), '王');
    await tester.tap(find.widgetWithText(SelectChip, '先生'));
    await tester.pumpAndSettle();

    Future<void> submit([String label = '新增訂位']) async {
      final button = find.widgetWithText(FilledButton, label);
      await tester.scrollUntilVisible(button, 160,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    if (AppConfig.selfSignup) {
      final phone = find.widgetWithText(TextField, '電話（選填）');
      expect(find.widgetWithText(TextField, 'Email（選填）'), findsOneWidget);
      expect(find.textContaining('至少留一個'), findsNothing);
      await tester.enterText(phone, '123');
      await submit();
      expect(find.textContaining('電話看起來不完整'), findsOneWidget);
      expect(await repo.reservations(_owner.storeId, day, day), isEmpty);
      await tester.enterText(phone, '');
    }

    await submit();
    final saved = (await repo.reservations(_owner.storeId, day, day)).single;
    expect(saved.name, '王 先生');
    expect(saved.time, '20:30');
    expect(saved.party, 1);
    expect(saved.phone, isEmpty);
    expect(saved.email ?? '', isEmpty);
    expect(saved.source, 'app');
    expect(saved.status, 'confirmed');
    expect(saved.walkIn, isFalse);
    expect(saved.seatedAt, isNull);

    if (AppConfig.selfSignup) {
      final row = find.text(saved.name);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      final edit = find.text('修改訂位內容');
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('party-2')));
      await submit('儲存修改');
      final updated = (await repo.reservations(_owner.storeId, day, day)).single;
      expect(updated.id, saved.id);
      expect(updated.party, 2);
      expect(updated.phone, isEmpty);
      expect(updated.email ?? '', isEmpty);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Q28 320 寬：庫存的缺貨提醒不把品名擠斷、不會超出畫面', (tester) async {
    final repo = await signIn(tester);
    await pump(tester, repo, StockCountsScreen(membership: _owner));
    // 有缺貨提醒就看每一個品名都在同一行（高度跟一行字一樣）
    final low = find.textContaining('低於安全量');
    if (low.evaluate().isNotEmpty) {
      for (final e in find.byType(Wrap).evaluate()) {
        final first = (e.widget as Wrap).children.firstOrNull;
        if (first is Text && first.data != null && first.data!.isNotEmpty) {
          final box = tester.renderObject<RenderBox>(find.byWidget(first));
          expect(box.size.height, lessThan(30), reason: '「${first.data}」只佔一行');
        }
      }
    }
  });

  testWidgets('Q29 出勤管理：漏打卡那張可以「替他補登」，打開補登表單', (tester) async {
    final repo = await signIn(tester);
    final sm =
        (await tester.runAsync(() => repo.shiftMonth('yc', bizMonth())))!;
    await pump(
        tester,
        repo,
        AttendanceManageScreen(
            membership: _owner, data: sm, codeTimes: const {}),
        size: const Size(800, 1600));
    final amend = find.byKey(const Key('anomaly-amend-f0'));
    expect(amend, findsOneWidget);
    await tester.tap(amend);
    await tester.pumpAndSettle();
    expect(find.textContaining('補登・'), findsOneWidget);
  });

  testWidgets('Q29 出勤管理：出勤選「今天」只列今天的（示範版原本選什麼期間都一樣）；待處理不用選期間', (tester) async {
    final repo = await signIn(tester);
    final sm =
        (await tester.runAsync(() => repo.shiftMonth('yc', bizMonth())))!;
    await pump(
        tester,
        repo,
        AttendanceManageScreen(
            membership: _owner, data: sm, codeTimes: const {}),
        size: const Size(800, 1600));
    expect(find.byKey(const Key('anomaly-amend-f0')), findsOneWidget,
        reason: '待處理列最近兩個月還沒處理的，看得到前幾天的漏打下班');
    expect(find.text('近 7 天'), findsNothing);
    await tester.tap(find.widgetWithText(Tab, '出勤'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('近 7 天'));
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsWidgets);
    await tester.tap(find.text('今天'));
    await tester.pumpAndSettle();
    expect(find.text('這段期間沒有出勤'), findsOneWidget);
  });

  testWidgets('Q25 選人清單右上角有「關閉」', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    String? out = 'x';
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => Scaffold(
          body: TextButton(
            onPressed: () async => out = await showModalBottomSheet<String>(
                context: c,
                builder: (s) => const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [SheetTitle('他是班表上的誰？')])),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('他是班表上的誰？'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sheet-close')));
    await tester.pumpAndSettle();
    expect(find.text('他是班表上的誰？'), findsNothing);
    expect(out, isNull);
  });

  testWidgets('Q31 不能點的設定列，讀螢幕軟體一列一列念（不會整張卡片併成一句）', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: const [
          SettingsTile(
              icon: Icons.auto_awesome_outlined,
              title: 'AI 助理',
              subtitle: '問店裡的事'),
          SettingsTile(
              icon: Icons.forum_outlined,
              title: 'LINE 官方帳號',
              subtitle: '通知發到群組'),
        ]),
      ),
    ));
    final a = tester.getSemantics(find.text('AI 助理'));
    final b = tester.getSemantics(find.text('LINE 官方帳號'));
    expect(a.id, isNot(b.id));
    expect(a.label, isNot(contains('LINE 官方帳號')));
    semantics.dispose();
  });
}
