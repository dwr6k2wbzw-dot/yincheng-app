// 公版 AI 助理只留一個入口（老闆 2026-12-08）：原本訂位設定、排班條件裡的「用講的改」收進 AI 助理——
// 說要改就列出改前改後、按確認才改、最近的修改可以改回去；店長也可以（訂位 ops 0374 起）；兩家店照舊只回答。
// App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/ai_assistant_settings_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/booking_assist.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/assistant_chat_screen.dart';
import 'package:yincheng_ops/screens/store_doc_ask_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/xiao_zhanggui.dart';

class _Repo extends DemoRepository {
  int booking = 0, shift = 0;
  @override
  Future<void> applyBookingAssist(String storeId, String request, List<AssistChange> changes) async {
    booking++;
    await super.applyBookingAssist(storeId, request, changes);
  }

  @override
  Future<void> applyShiftAssist(String storeId, String request, List<AssistChange> changes) async {
    shift++;
    await super.applyShiftAssist(storeId, request, changes);
  }
}

Future<_Repo> _open(WidgetTester tester, {Role role = Role.owner, bool saas = true, String? screen, Map<String, bool> perms = const {}}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = _Repo();
  await tester.runAsync(() => repo.signIn(role == Role.manager ? 'manager@demo' : 'owner@demo', 'x'));
  final m = Membership(storeId: 'yc', storeName: '隱城', role: role, displayName: '示範', perms: perms);
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: StoreDocAskScreen(membership: m, assistant: true, saas: saas, screen: screen))));
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _say(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.tap(find.byTooltip('送出'));
  await tester.pump();
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
}

/// 套用後畫面上方的提示 3 秒後收掉（不然測試結束還有計時器）
Future<void> _waitToast(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 4));
  await tester.pumpAndSettle();
}

Finder _inSheet(Finder f) => find.descendant(of: find.byType(AssistHistorySheet), matching: f);

void main() {
  testWidgets('老闆：說要改訂位、排班設定，列出改前改後，按確認才改；最近的修改放在一起、可以改回去', (tester) async {
    final repo = await _open(tester);
    expect(find.textContaining('也能用講的改訂位、排班設定'), findsOneWidget);

    await _say(tester, '低消改 700');
    expect(find.text('600 元'), findsOneWidget); // 改前
    expect(find.text('700 元'), findsOneWidget); // 改後
    expect(repo.booking, 0, reason: '還沒按確認，不能改');
    await tester.tap(find.text('確認套用'));
    await tester.pumpAndSettle();
    expect(repo.booking, 1);
    expect(find.text('已套用'), findsOneWidget);
    await _waitToast(tester);
    expect((await tester.runAsync(() => repo.bookingProfile('yc')))!.minSpend, 700);

    await _say(tester, '週五要 5 個人');
    expect(find.text('4 人（正職至少 1）'), findsOneWidget);
    expect(find.text('5 人（正職至少 1）'), findsOneWidget);
    await tester.tap(find.text('確認套用'));
    await tester.pumpAndSettle();
    expect(repo.shift, 1);
    await _waitToast(tester);

    await tester.tap(find.byKey(const Key('ai-history')));
    await tester.pumpAndSettle();
    expect(_inSheet(find.textContaining('訂位・')), findsOneWidget);
    expect(_inSheet(find.textContaining('排班・')), findsOneWidget);
    expect(_inSheet(find.text('「週五要 5 個人」')), findsOneWidget);
    // 最新的在最上面：排班那筆改回去
    await tester.tap(_inSheet(find.widgetWithText(TextButton, '改回去')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '改回去'));
    await tester.pumpAndSettle();
    expect(_inSheet(find.text('已改回去')), findsOneWidget);
    expect((await tester.runAsync(() => repo.shiftPlanSetup('yc', DateTime.now())))!.staffing[5]!.need, 4);
    expect((await tester.runAsync(() => repo.bookingProfile('yc')))!.minSpend, 700, reason: '訂位那筆沒動');
  });

  testWidgets('問了新的，還沒決定的建議就不能再套用', (tester) async {
    final repo = await _open(tester);
    await _say(tester, '低消改 700');
    await _say(tester, '低消改 800');
    expect(find.text('沒有套用'), findsOneWidget);
    expect(find.text('確認套用'), findsOneWidget, reason: '只有最新的那一則還能套用');
    expect(repo.booking, 0);
  });

  testWidgets('店長：訂位、排班都能改（訂位 ops 0374 起）；「訂位」被老闆關掉的只寫排班', (tester) async {
    final repo = await _open(tester, role: Role.manager);
    expect(find.textContaining('也能用講的改訂位、排班設定'), findsOneWidget);
    await _say(tester, '低消改 700');
    await tester.tap(find.text('確認套用'));
    await tester.pumpAndSettle();
    expect(repo.booking, 1);
    await _waitToast(tester);
    await _say(tester, '週五要 5 個人');
    await tester.tap(find.text('確認套用'));
    await tester.pumpAndSettle();
    expect(repo.shift, 1);
    await _waitToast(tester);
    await tester.tap(find.byKey(const Key('ai-history')));
    await tester.pumpAndSettle();
    expect(_inSheet(find.textContaining('訂位・')), findsOneWidget);
    expect(_inSheet(find.textContaining('排班・')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    await _open(tester, role: Role.manager, perms: const {'reservations': false});
    expect(find.textContaining('也能用講的改排班設定'), findsOneWidget);
    expect(find.textContaining('改訂位、排班'), findsNothing);
  });

  testWidgets('問怎麼用 App：照說明回答', (tester) async {
    await _open(tester);
    await _say(tester, '怎麼邀請同事？');
    expect(find.textContaining('新增員工'), findsOneWidget);
  });

  testWidgets('兩家店：照舊只回答，沒有最近的修改', (tester) async {
    final repo = await _open(tester, saas: false);
    expect(find.byKey(const Key('ai-history')), findsNothing);
    await _say(tester, '低消改 700');
    expect(find.text('確認套用'), findsNothing);
    expect(repo.booking, 0);
  });

  // 掌櫃客服（第 1 輪 B，老闆 2026-12-15）：公版改名、開場四個問題照分頁排；兩家店照舊
  testWidgets('掌櫃客服：改名、開場四個問題，從營收打開按鈕的問題排第一', (tester) async {
    await _open(tester, screen: '營收');
    expect(find.text('小燈'), findsOneWidget);
    expect(find.text('數字怎麼來的、App 怎麼用，都可以問'), findsOneWidget);
    // 小掌櫃（老闆 2026-12-15）：開場是坐在辦公椅上打電腦的小動畫，不是耳機圖示
    expect(find.byType(XiaoZhanggui), findsOneWidget);
    expect(find.byIcon(Icons.support_agent_outlined), findsNothing);
    final chips = [
      for (final b in tester.widgetList<OutlinedButton>(find.byType(OutlinedButton))) ((b.child as Text).data!)
    ];
    expect(chips, ['為什麼按鈕變成「修改今天的營收」？', '這個月人事怎麼算的？', '這個月賺多少？跟上個月比起來如何？', '電費、勞健保要記在哪裡？']);
  });

  testWidgets('掌櫃客服：店長的開場問題沒有損益、人事', (tester) async {
    await _open(tester, role: Role.manager, screen: '總覽');
    expect(find.textContaining('人事'), findsNothing);
    expect(find.textContaining('賺多少'), findsNothing);
    expect(find.byType(OutlinedButton), findsNWidgets(4));
  });

  testWidgets('兩家店：標題照舊叫 AI 助理', (tester) async {
    await _open(tester, saas: false, screen: '營收');
    expect(find.text('AI 助理'), findsOneWidget);
    expect(find.text('小燈'), findsNothing);
    expect(find.byType(XiaoZhanggui), findsNothing);
  });
}
