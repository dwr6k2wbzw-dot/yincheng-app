// 總覽營業額目標只給這家店的老闆、店長看，打平只給老闆（老闆 2026-12-06 20:08），而且要這次打開已經向資料庫確認過身分
// （複審 2026-12-06 P2）：先用手機裡的店家清單進來、還沒確認時不顯示；設定視窗開著時被降權就自己關掉。
// App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/breakeven_role_test.dart
@TestOn('browser')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/data_changes.dart';
import 'package:yincheng_ops/screens/dashboard_screen.dart';
import 'package:yincheng_ops/theme.dart';

/// 「資料庫」那邊的身分：[demoteTo] 設了，就把老闆那家店的身分換掉（模擬老闆在別台裝置降權）
/// [offline] 設了就讀不到（模擬沒網路）；[hold] 設了，每次查詢都等測試自己放行（模擬回應先後顛倒）
class _Repo extends DemoRepository {
  Role? demoteTo;
  bool offline = false;
  bool hold = false;
  final held = <Completer<void>>[];
  final saved = <BreakevenLines>[];
  final savedTargets = <double?>[];
  /// 設了：只改目標要等測試放行才寫進去（模擬回應很慢）
  Completer<void>? slowSave;
  /// 每個月都填了這些租金、人事；null＝照示範資料（沒填）
  FixedCosts? fixed;
  @override
  Future<FixedCosts> fixedCosts(String storeId, DateTime month) async => fixed ?? await super.fixedCosts(storeId, month);
  /// 資料庫有沒有 0207（打平怎麼算）
  bool kindReady = true;
  @override
  bool get breakevenKindReady => kindReady;
  @override
  bool get isSignedIn => true;
  @override
  Future<void> saveBreakevenLines(String storeId, BreakevenLines lines) async {
    saved.add(lines);
    await super.saveBreakevenLines(storeId, lines);
  }
  /// 照資料庫（ops 0206 breakeven_target_set）：只寫目標、打平照留；老闆的目標照「當下」的打平擋，店長不擋
  @override
  Future<void> saveBreakevenTarget(String storeId, double? target) async {
    if (slowSave != null) await slowSave!.future;
    final b = (await super.breakevenLines(storeId))?.breakeven;
    if (demoteTo != Role.manager && target != null && b != null && target <= b) {
      throw Exception('message: 營業額目標要比打平營業額高,');
    }
    await super.saveBreakevenLines(storeId, (breakeven: b, target: target));
    savedTargets.add(target);
  }
  /// 另一台裝置改的（不算在 saved 裡）
  Future<void> remote(String storeId, BreakevenLines lines) => super.saveBreakevenLines(storeId, lines);
  @override
  Future<List<Membership>> myMemberships() async {
    final role = demoteTo; // 送出查詢當下的身分
    if (hold) {
      final c = Completer<void>();
      held.add(c);
      await c.future;
    }
    if (offline) throw Exception('沒網路');
    return [
      for (final m in await super.myMemberships()) role != null && m.role == Role.owner ? _as(m, role) : m
    ];
  }
}

/// [lines]：這家店一開始的打平、目標（預設老闆手填打平 300,000；打平留白＝自動算）
Future<AppState> _open(WidgetTester tester,
    {required bool confirmed, _Repo? repo, Role role = Role.owner, BreakevenLines lines = (breakeven: 300000, target: 480000)}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1440, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  repo ??= _Repo();
  final state = AppState(repo);
  state.memberships = await repo.myMemberships();
  state.current = _as(state.memberships.firstWhere((m) => m.role == Role.owner), role);
  await repo.remote(state.current!.storeId, lines);
  if (role != Role.owner) repo.demoteTo = role; // 資料庫那邊也是這個身分
  state.rolesConfirmed = confirmed;
  await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: Scaffold(
            body: Builder(
                builder: (c) => DashboardScreen(membership: AppScope.of(c).current!)),
          ))));
  await tester.pumpAndSettle();
  return state;
}

/// 金額下面那一句：示範店的營業額每天多一點，月初寫「還差」、月底會變成「超過」（2026-12-24 起原本只找「還差」就失敗）
Finder get _gap => find.textContaining(RegExp('距營業額目標還差|超過營業額目標'));

Membership _as(Membership m, Role role) =>
    Membership(storeId: m.storeId, storeName: m.storeName, role: role, displayName: m.displayName);

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('損益保留金額與帳務入口，月中點暫估才顯示計算期間', (tester) async {
    await _open(tester, confirmed: true);
    await tester.ensureVisible(find.byKey(const Key('pl-to-ledger')));
    await tester.pumpAndSettle();
    expect(find.text('本月損益'), findsWidgets);
    expect(find.text('其他支出明細'), findsWidgets);
    expect(find.text('百分比＝占本月營業收入'), findsNothing);
    expect(find.textContaining('房租、人事的單一金額當基底'), findsNothing);
    final today = bizToday();
    final badge = find.byKey(const Key('pl-midmonth'));
    if (today.day == DateTime(today.year, today.month + 1, 0).day) {
      expect(badge, findsNothing);
    } else {
      expect(tester.widget<Text>(badge).data, '暫估');
      final detail = find.textContaining('營收、進貨算到', findRichText: true);
      expect(detail, findsNothing);
      await tester.ensureVisible(badge);
      await tester.tap(badge);
      await tester.pump(const Duration(milliseconds: 300));
      expect(detail, findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('身分還沒確認：不顯示打平、目標和設定按鈕；確認是老闆之後才出現', (tester) async {
    final state = await _open(tester, confirmed: false);
    expect(find.byKey(const Key('breakeven-edit')), findsNothing);
    expect(_gap, findsNothing);
    state.rolesConfirmed = true;
    state.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-edit')), findsOneWidget);
  });

  testWidgets('設定視窗開著時被降成員工：視窗自己關掉，按鈕也不見', (tester) async {
    final state = await _open(tester, confirmed: true);
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsOneWidget);
    state.current = _as(state.current!, Role.staff);
    state.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    expect(find.text('打平・營業額目標'), findsNothing);
  });

  testWidgets('在別台裝置被降權：重新確認身分後，開著的視窗關掉、卡片也不再顯示打平和目標', (tester) async {
    final repo = _Repo();
    final state = await _open(tester, confirmed: true, repo: repo);
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsOneWidget);
    repo.demoteTo = Role.staff;
    await state.refreshRoles();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    expect(find.byKey(const Key('breakeven-edit')), findsNothing);
    expect(_gap, findsNothing);
  });

  testWidgets('按設定時先確認身分：資料庫那邊已經降權就不打開視窗', (tester) async {
    final repo = _Repo();
    await _open(tester, confirmed: true, repo: repo);
    repo.demoteTo = Role.staff;
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    expect(find.byKey(const Key('breakeven-edit')), findsNothing);
  });

  testWidgets('確認身分失敗（沒網路）：打平和目標先收起來、開著的視窗關掉；按設定也不打開', (tester) async {
    final repo = _Repo();
    final state = await _open(tester, confirmed: true, repo: repo);
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsOneWidget);
    repo.offline = true;
    expect(await state.refreshRoles(), isFalse);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    expect(find.byKey(const Key('breakeven-edit')), findsNothing);
    expect(_gap, findsNothing);
    // 網路回來、身分確認是老闆：重新出現
    repo.offline = false;
    expect(await state.refreshRoles(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-edit')), findsOneWidget);
    // 按下時剛好斷線：不打開，提示稍後再試
    repo.offline = true;
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    expect(find.textContaining('確認不到你的身分'), findsOneWidget);
  });

  testWidgets('先送出的舊查詢比較晚回來：不會蓋掉已經生效的降權', (tester) async {
    final repo = _Repo();
    final state = await _open(tester, confirmed: true, repo: repo);
    repo.hold = true;
    final older = state.refreshRoles(); // 送出時還是老闆
    repo.demoteTo = Role.staff;
    final newer = state.refreshRoles(); // 送出時已降成員工
    repo.held[1].complete();
    expect(await newer, isTrue);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-edit')), findsNothing);
    repo.held[0].complete();
    expect(await older, isFalse);
    await tester.pumpAndSettle();
    expect(state.current!.role, Role.staff);
    expect(find.byKey(const Key('breakeven-edit')), findsNothing);
    expect(_gap, findsNothing);
  });

  testWidgets('登出後，登出前送出的查詢才回來：不會把身分套回去', (tester) async {
    final repo = _Repo();
    final state = await _open(tester, confirmed: true, repo: repo);
    repo.hold = true;
    final pending = state.refreshRoles();
    state.clear();
    repo.held[0].complete();
    expect(await pending, isFalse);
    expect(state.memberships, isEmpty);
    expect(state.rolesConfirmed, isFalse);
  });

  testWidgets('老闆：打平線、營業額目標線都在，設定視窗有兩欄', (tester) async {
    await _open(tester, confirmed: true);
    expect(find.text('打平（手動）300,000'), findsOneWidget);
    expect(find.text('營業額目標 480,000'), findsOneWidget);
    expect(_gap, findsOneWidget);
    // 右上角固定是較上月同期，距目標在金額下面（老闆 2026-12-06 21:06「右上角那個保留」）
    // （1 號還沒有這個月的營收，沒有得比，右上角是空的）
    if (bizToday().day > 1) {
      final mom = tester.getTopLeft(find.textContaining('較上月同星期'));
      final gap = tester.getTopLeft(_gap);
      final title = tester.getTopLeft(find.text('本月營收'));
      expect((mom.dy - title.dy).abs() < 12, isTrue, reason: '較上月同星期跟「本月營收」同一列');
      expect(mom.dx > title.dx + 100, isTrue, reason: '較上月同星期在右上角');
      expect(gap.dy > mom.dy + 30, isTrue, reason: '距目標在金額下面');
    }
    expect(find.text('打平・營業額目標'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsOneWidget);
    expect(find.byKey(const Key('target-field')), findsOneWidget);
  });

  testWidgets('老闆、打平留白：用近幾個月自動算，線旁寫「自動」；設定視窗有自動算的說明，「改用自動」清掉手填', (tester) async {
    final repo = _Repo()..fixed = const FixedCosts(rent: 40000, payroll: 90000);
    final state = await _open(tester, confirmed: true, repo: repo, lines: (breakeven: null, target: 480000));
    expect(find.textContaining('打平（自動）'), findsOneWidget);
    expect(find.textContaining('打平（手動）'), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-auto-hint')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('breakeven-field')), '300000');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('breakeven-use-auto')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    expect(repo.saved.last.breakeven, isNull);
    expect(repo.peekBreakevenLines(state.current!.storeId)?.breakeven, isNull);
    expect(find.textContaining('打平（自動）'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('房租、薪水都還沒填：不畫一條低到沒意義的線，圖下面說缺什麼（第 5 批 C-18）', (tester) async {
    await _open(tester, confirmed: true, lines: (breakeven: null, target: 480000));
    expect(find.textContaining('打平（'), findsNothing);
    expect(tester.widget<Text>(find.byKey(const Key('breakeven-why-not'))).data, startsWith('打平：還沒填'));
  });

  testWidgets('資料庫還沒有 0207：打平留白不畫線，設定視窗寫原因', (tester) async {
    final repo = _Repo()..kindReady = false;
    await _open(tester, confirmed: true, repo: repo, lines: (breakeven: null, target: 480000));
    expect(find.textContaining('打平（'), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('資料庫還沒更新，暫時不能自動算'), findsOneWidget);
  });

  testWidgets('店長、打平留白：一樣看不到打平線（自動算也不算給店長）', (tester) async {
    await _open(tester, confirmed: true, role: Role.manager, lines: (breakeven: null, target: 480000));
    expect(find.textContaining('打平'), findsNothing);
    expect(find.text('營業額目標 480,000'), findsOneWidget);
  });

  testWidgets('店長：看得到營業額目標，看不到打平線、打平金額；設定視窗沒有打平欄，只存目標', (tester) async {
    final repo = _Repo();
    await _open(tester, confirmed: true, repo: repo, role: Role.manager);
    expect(find.text('營業額目標 480,000'), findsOneWidget);
    expect(_gap, findsOneWidget);
    expect(find.textContaining('打平'), findsNothing);
    expect(find.textContaining('300,000'), findsNothing);
    expect(find.text('營業額目標'), findsOneWidget); // 設定按鈕
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    expect(find.byKey(const Key('target-field')), findsOneWidget);
    expect(find.textContaining('打平'), findsNothing);
    expect(find.textContaining('300,000'), findsNothing);
    // 比打平低的目標也能存（店長不知道打平是多少）；只存目標，不走兩欄一起寫
    await tester.enterText(find.byKey(const Key('target-field')), '200000');
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    expect(repo.saved, isEmpty);
    expect(repo.savedTargets, [200000]);
    expect(find.text('已儲存營業額目標'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4)); // 等「已儲存」的提示消失
  });

  testWidgets('員工：打平、營業額目標、設定按鈕都看不到', (tester) async {
    await _open(tester, confirmed: true, role: Role.staff);
    expect(find.byKey(const Key('breakeven-edit')), findsNothing);
    expect(find.textContaining('打平'), findsNothing);
    expect(find.textContaining('營業額目標'), findsNothing);
  });

  testWidgets('設定視窗開著時老闆被降成店長：視窗關掉，打平線不見、營業額目標線還在', (tester) async {
    final repo = _Repo();
    final state = await _open(tester, confirmed: true, repo: repo);
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsOneWidget);
    repo.demoteTo = Role.manager;
    await state.refreshRoles();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    expect(find.byKey(const Key('target-field')), findsNothing);
    expect(find.textContaining('打平'), findsNothing);
    expect(find.text('營業額目標 480,000'), findsOneWidget);
  });

  testWidgets('老闆點營業額目標線：直接跳出只有目標的輸入框，只存目標、照資料庫當下的打平擋，線馬上換', (tester) async {
    final repo = _Repo();
    final state = await _open(tester, confirmed: true, repo: repo);
    final store = state.current!.storeId;
    await tester.ensureVisible(find.byKey(const Key('target-line')));
    await tester.tap(find.byKey(const Key('target-line')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    expect(find.byKey(const Key('target-field')), findsOneWidget);
    // 比打平低：資料庫擋下來，視窗留著、原因寫在欄位下面
    await tester.enterText(find.byKey(const Key('target-field')), '200000');
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    expect(find.text('營業額目標要比打平營業額高'), findsOneWidget);
    expect(find.byKey(const Key('target-field')), findsOneWidget);
    expect(repo.savedTargets, isEmpty);
    // 視窗開著時另一台裝置把打平調高到 310,000：305,000 要照新的打平擋
    await repo.remote(store, (breakeven: 310000, target: 480000));
    await tester.enterText(find.byKey(const Key('target-field')), '305000');
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    expect(find.text('營業額目標要比打平營業額高'), findsOneWidget);
    expect(repo.savedTargets, isEmpty);
    // 再調低到 290,000：295,000 存得進去（不拿打開時的 300,000 擋），打平不被蓋回去
    await repo.remote(store, (breakeven: 290000, target: 480000));
    await tester.enterText(find.byKey(const Key('target-field')), '295000');
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('target-field')), findsNothing);
    expect(repo.saved, isEmpty); // 沒有走兩欄一起寫
    expect(repo.savedTargets, [295000]);
    expect(repo.peekBreakevenLines(store)?.breakeven, 290000);
    expect(find.text('營業額目標 295,000'), findsOneWidget);
    expect(find.text('打平（手動）290,000'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('店長點營業額目標的字：一樣跳出輸入框，只存目標', (tester) async {
    final repo = _Repo();
    await _open(tester, confirmed: true, repo: repo, role: Role.manager);
    await tester.ensureVisible(find.byKey(const Key('target-label')));
    await tester.tap(find.byKey(const Key('target-label')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('breakeven-field')), findsNothing);
    await tester.enterText(find.byKey(const Key('target-field')), '600000');
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    expect(repo.saved, isEmpty);
    expect(repo.savedTargets, [600000]);
    expect(find.text('營業額目標 600,000'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('店長開著視窗時被升成老闆：存的時候只存目標，打平不會被清掉', (tester) async {
    final repo = _Repo();
    final state = await _open(tester, confirmed: true, repo: repo, role: Role.manager);
    final store = state.current!.storeId;
    await tester.ensureVisible(find.byKey(const Key('breakeven-edit')));
    await tester.tap(find.byKey(const Key('breakeven-edit')));
    await tester.pumpAndSettle();
    repo.demoteTo = null; // 資料庫那邊升成老闆
    await state.refreshRoles();
    await tester.pumpAndSettle();
    expect(state.current!.role, Role.owner);
    await tester.enterText(find.byKey(const Key('target-field')), '600000');
    await tester.tap(find.text('儲存'));
    await tester.pumpAndSettle();
    expect(repo.saved, isEmpty);
    expect(repo.savedTargets, [600000]);
    expect(repo.peekBreakevenLines(store)?.breakeven, 300000);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('只改目標存的途中：不能取消、點外面也關不掉；存好才關、線換新的', (tester) async {
    final repo = _Repo()..slowSave = Completer<void>();
    await _open(tester, confirmed: true, repo: repo);
    await tester.ensureVisible(find.byKey(const Key('target-line')));
    await tester.tap(find.byKey(const Key('target-line')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('target-field')), '520000');
    await tester.tap(find.text('儲存'));
    await tester.pump();
    await tester.tap(find.text('取消'), warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(4, 4)); // 點視窗外面
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('target-field')), findsOneWidget);
    repo.slowSave!.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('target-field')), findsNothing);
    expect(repo.savedTargets, [520000]);
    expect(find.text('營業額目標 520,000'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('只改目標存的途中老闆被降成店長：視窗自動關掉，存進去的目標照樣更新到圖上', (tester) async {
    final repo = _Repo()..slowSave = Completer<void>();
    final state = await _open(tester, confirmed: true, repo: repo);
    await tester.ensureVisible(find.byKey(const Key('target-line')));
    await tester.tap(find.byKey(const Key('target-line')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('target-field')), '520000');
    await tester.tap(find.text('儲存'));
    await tester.pump();
    repo.demoteTo = Role.manager;
    await state.refreshRoles();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('target-field')), findsNothing);
    repo.slowSave!.complete();
    await tester.pumpAndSettle();
    expect(repo.savedTargets, [520000]);
    expect(find.text('營業額目標 520,000'), findsOneWidget);
    expect(find.textContaining('打平'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('員工：圖上沒有可以點的目標線', (tester) async {
    await _open(tester, confirmed: true, role: Role.staff);
    expect(find.byKey(const Key('target-line')), findsNothing);
    expect(find.byKey(const Key('target-label')), findsNothing);
  });

  testWidgets('畫面還是舊的（標記還沒補上）時只改金額：不把資料庫補標過的蓋回一般', (tester) async {
    final repo = _Repo();
    final state = await _open(tester, confirmed: true, repo: repo);
    final id = state.current!.storeId;
    final month = bizMonth(); // 總覽看的是營業日的月份
    await repo.saveExpenseItem(id, month,
        ExpenseItem(id: '', name: '開幕活動', category: 'misc', amount: 5000), isNew: true);
    // 兩家店的其他支出明細在「帳務」分頁（老闆 2026-12-08）：帳務用同一套程式只畫支出明細
    await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold),
            home: Scaffold(
                body: SingleChildScrollView(
                    child: DashboardScreen(membership: state.current!, expensesMonth: month))))));
    await tester.pumpAndSettle();
    final shown = (await repo.expenseItems(id, month)).firstWhere((e) => e.name == '開幕活動');
    // 別處補標成一次性，畫面還沒重讀
    await repo.saveExpenseItem(id, month,
        ExpenseItem(id: shown.id, name: shown.name, category: shown.category, amount: shown.amount, breakevenKind: 'one_off'));
    await tester.ensureVisible(find.text('開幕活動'));
    await tester.tap(find.text('開幕活動'));
    await tester.pumpAndSettle();
    expect(find.text('打平怎麼算'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '金額'), '6000');
    await tester.tap(find.text('儲存').last);
    await tester.pumpAndSettle();
    final now = (await repo.expenseItems(id, month)).firstWhere((e) => e.name == '開幕活動');
    expect([now.amount, now.breakevenKind], [6000, 'one_off']);
    await tester.pump(const Duration(seconds: 4));
  });
}
