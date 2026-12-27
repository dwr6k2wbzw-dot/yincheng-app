// 接到我的 AI（ops 0238）：設定頁、同意頁（示範版）。App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/ai_connect_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/ai_connect.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/ai_connect_screen.dart';
import 'package:yincheng_ops/screens/ai_hub_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _Repo extends DemoRepository {
  _Repo(this.role);
  final Role role;
  bool demoted = false;
  String redirect = 'https://claude.ai/api/mcp/auth_callback';
  @override
  Future<AiAuthRequest> aiAuthRequest(String authorizationId) async =>
      AiAuthRequest(id: authorizationId, clientName: 'Claude', redirectUri: redirect, scopes: const []);
  @override
  Future<List<Membership>> myMemberships() async =>
      [Membership(storeId: 's1', storeName: '示範酒吧', role: demoted ? Role.staff : role, displayName: '阿本')];
}

Future<_Repo> _open(WidgetTester tester, Role role, Widget Function(Membership m) page,
    {bool confirmed = true, String? redirect}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 1400 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = _Repo(role);
  if (redirect != null) repo.redirect = redirect;
  final state = AppState(repo);
  state.memberships = await repo.myMemberships();
  state.current = state.memberships.first;
  state.rolesConfirmed = confirmed;
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(StorePalette.gold),
        home: Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: TextButton(
                key: const Key('go'),
                onPressed: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => page(state.current!))),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      )));
  await tester.tap(find.byKey(const Key('go')));
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _drain(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('老闆：打開開關、看到網址和紀錄', (tester) async {
    await _open(tester, Role.owner, (m) => AiConnectScreen(membership: m));
    expect(find.byKey(const Key('ai-connect-url')), findsOneWidget);
    // 預設看 Claude 的步驟；切到 ChatGPT 換成它的步驟
    expect(find.textContaining('新增自訂連接器'), findsOneWidget);
    expect(find.byKey(const Key('ai-open-Claude')), findsOneWidget);
    await tester.tap(find.byKey(const Key('ai-guide-ChatGPT')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ai-open-ChatGPT')), findsOneWidget);
    expect(find.text('複製網址，打開 ChatGPT'), findsOneWidget);
    expect(find.textContaining('新增自訂連接器'), findsNothing);
    expect(find.text('還沒有紀錄。'), findsOneWidget);
    final sw = find.byKey(const Key('ai-connect-switch'));
    expect(tester.widget<Switch>(sw).value, isFalse);
    await tester.tap(sw);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(sw).value, isTrue);
    expect(find.text('示範老闆・新增訂位・週六 20:00 4 位'), findsOneWidget);
    expect(find.text('示範老闆・查資料・營業額'), findsOneWidget);
    await _drain(tester);
  });

  // 老闆 2026-12-16 簡化：一顆按鈕就複製網址、打開那個 AI；店還關著順手打開
  testWidgets('老闆：按「複製網址，打開 Claude」，這家店自動打開', (tester) async {
    final opened = <String>[];
    AiConnectScreen.openForTest = opened.add;
    addTearDown(() => AiConnectScreen.openForTest = null);
    await _open(tester, Role.owner, (m) => AiConnectScreen(membership: m));
    final sw = find.byKey(const Key('ai-connect-switch'));
    expect(tester.widget<Switch>(sw).value, isFalse);
    expect(find.byKey(const Key('ai-copied')), findsNothing);
    await tester.tap(find.byKey(const Key('ai-open-Claude')));
    await tester.pumpAndSettle();
    expect(opened, ['https://claude.ai/settings/connectors']);
    expect(find.byKey(const Key('ai-copied')), findsOneWidget);
    expect(tester.widget<Switch>(sw).value, isTrue);
    await _drain(tester);
  });

  testWidgets('店長：沒有開關，只寫老闆有沒有打開；按鈕按不下去；沒有紀錄', (tester) async {
    await _open(tester, Role.manager, (m) => AiConnectScreen(membership: m));
    expect(find.byKey(const Key('ai-connect-switch')), findsNothing);
    expect(find.text('老闆還沒打開這家店，打開後才能接'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('ai-open-Claude'))).onPressed, isNull);
    expect(find.text('最近 AI 做了什麼'), findsNothing);
  });

  testWidgets('同意頁：允許之後，設定頁看得到、可以中斷', (tester) async {
    final repo = await _open(tester, Role.owner, (_) => const AiConsentScreen(authorizationId: 'aid1'));
    expect(find.text('「Claude」想接上你的帳號'), findsOneWidget);
    // ops 0382：給人權限的事 AI 不能代勞，同意之前就要講清楚（App 外面的 tool/connect 同一句）
    expect(find.textContaining('邀請人、新增員工、改身分和權限，這些要自己在 App 裡按'), findsOneWidget);
    expect(find.textContaining('成員…'), findsNothing);
    await tester.tap(find.byKey(const Key('ai-consent-approve')));
    await tester.pumpAndSettle();
    expect(await repo.aiGrants(), hasLength(1));
    await _drain(tester);

    await tester.tap(find.byKey(const Key('go')));
    await tester.pumpAndSettle();
    expect(find.byType(AiConsentScreen), findsOneWidget);
  });

  testWidgets('正職：同意頁不能允許', (tester) async {
    await _open(tester, Role.staff, (_) => const AiConsentScreen(authorizationId: 'aid2'));
    expect(find.byKey(const Key('ai-consent-approve')), findsNothing);
    expect(find.byKey(const Key('ai-consent-no-role')), findsOneWidget);
  });

  testWidgets('身分還沒確認完：允許按不下去', (tester) async {
    await _open(tester, Role.owner, (_) => const AiConsentScreen(authorizationId: 'aid3'), confirmed: false);
    expect(find.byKey(const Key('ai-consent-checking')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('ai-consent-approve'))).onPressed, isNull);
  });

  testWidgets('手機裡存的是老闆，資料庫說已經不是：按允許也不送', (tester) async {
    final repo = await _open(tester, Role.owner, (_) => const AiConsentScreen(authorizationId: 'aid4'));
    repo.demoted = true;
    await tester.tap(find.byKey(const Key('ai-consent-approve')));
    await tester.pumpAndSettle();
    expect(await repo.aiGrants(), isEmpty);
    expect(find.textContaining('不是老闆或店長'), findsWidgets);
    await _drain(tester);
  });

  testWidgets('設定頁：中斷接上的 AI', (tester) async {
    final repo = _Repo(Role.owner);
    await repo.aiAuthDecide('x', true);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390 * 3, 1400 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final state = AppState(repo);
    state.memberships = await repo.myMemberships();
    state.current = state.memberships.first;
    await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: AiConnectScreen(membership: state.current!))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ai-revoke-demo-claude')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ai-revoke-go')));
    await tester.pumpAndSettle();
    expect(await repo.aiGrants(), isEmpty);
    expect(find.text('還沒有。照上面的步驟接好，這裡就會出現。'), findsOneWidget);
    await _drain(tester);
  });

  testWidgets('同意頁：官方網址（claude.ai）沒有紅字，直接能按允許', (tester) async {
    await _open(tester, Role.owner, (_) => const AiConsentScreen(authorizationId: 'aid5'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ai-consent-warn')), findsNothing);
    expect(tester.widget<FilledButton>(find.byKey(const Key('ai-consent-approve'))).onPressed, isNotNull);
  });

  testWidgets('攻擊：名字叫 Claude、網址不是官方的 → 紅字，勾了確定才能按允許', (tester) async {
    await _open(tester, Role.owner, (_) => const AiConsentScreen(authorizationId: 'aid6'),
        redirect: 'https://claude-ai.example.com/callback');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ai-consent-warn')), findsOneWidget);
    expect(find.text('這不是 Claude 或 ChatGPT 官方的網址'), findsOneWidget);
    expect(find.textContaining('claude-ai.example.com'), findsWidgets);
    final approve = find.byKey(const Key('ai-consent-approve'));
    expect(tester.widget<FilledButton>(approve).onPressed, isNull);
    await tester.tap(find.byKey(const Key('ai-consent-sure')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(approve).onPressed, isNotNull);
  });

  // 老闆 2026-12-11：「接到我的 AI」「AI 設定」合成一頁「AI」
  testWidgets('AI 頁：老闆兩個分頁，切過去看得到金鑰那一塊', (tester) async {
    await _open(tester, Role.owner, (m) => AiHubScreen(membership: m));
    expect(find.byKey(const Key('ai-tab-connect')), findsOneWidget);
    expect(find.byKey(const Key('ai-connect-url')), findsOneWidget);
    await tester.tap(find.byKey(const Key('ai-tab-key')));
    await _drain(tester);
    expect(find.textContaining('改用你自己的 Claude、ChatGPT 或 Gemini 金鑰'), findsOneWidget);
  });

  // 公版拿掉「App 用我的金鑰」（老闆 2026-12-16）：老闆也沒有分頁
  testWidgets('AI 頁（公版）：老闆沒有金鑰分頁，直接是接自己的 AI', (tester) async {
    await _open(tester, Role.owner, (m) => AiHubScreen(membership: m, withKeyTab: false));
    expect(find.byKey(const Key('ai-tab-key')), findsNothing);
    expect(find.byKey(const Key('ai-tab-connect')), findsNothing);
    expect(find.byKey(const Key('ai-open-Claude')), findsOneWidget);
    expect(find.textContaining('金鑰'), findsNothing);
  });

  testWidgets('AI 頁：店長只有「在我的 Claude／ChatGPT 裡用」，沒有分頁', (tester) async {
    await _open(tester, Role.manager, (m) => AiHubScreen(membership: m));
    expect(find.byKey(const Key('ai-tab-key')), findsNothing);
    expect(find.text('AI'), findsOneWidget);
  });

  // 0250 接到我的 AI 全面開放（老闆 2026-12-11）：AI 改過的看得到、一鍵改回
  testWidgets('老闆：點紀錄看 AI 改了什麼、改回這一次', (tester) async {
    await _open(tester, Role.owner, (m) => AiConnectScreen(membership: m));
    await tester.tap(find.byKey(const Key('ai-connect-switch')));
    await tester.pumpAndSettle();
    expect(find.text('改了 1 筆 ›'), findsNWidgets(2));
    await tester.ensureVisible(find.byKey(const Key('ai-log-2')));
    await tester.tap(find.byKey(const Key('ai-log-2')));
    await tester.pumpAndSettle();
    expect(find.text('修改・品項：琴酒'), findsOneWidget);
    expect(find.text('par_level 2 → 4'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ai-undo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ai-undo-go')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ai-undo')), findsNothing);
    expect(find.text('已改回'), findsOneWidget);
    expect(find.text('改了 1 筆 ›'), findsOneWidget);
    await _drain(tester);
  });
}
