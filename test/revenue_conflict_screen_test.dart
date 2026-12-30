// 收費前報告 資料準確性 8（ops 0285）：兩個人改同一天的營收，後存的不蓋掉先存的，跳出「剛剛有人改過，要看最新的嗎？」
// 數字都是測試用的假資料。兩家店、公版都適用（這一份是兩家店的設定）。
// 表單要用 AppScope，而 AppState 會載入網頁專用的 load_timing（dart:js_interop），所以只能在瀏覽器跑：
//   flutter test --platform chrome test/revenue_conflict_screen_test.dart
// 資料那一層（比對修改時間、示範版擋下）在 test/prepay_b1_revenue_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/screens/revenue_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _Repo extends DemoRepository {
  final day = DateTime(2026, 1, 5);
  // 打開時讀到的版本（v1）；別人存過之後資料庫裡是 v2
  late RevenueEntry row = RevenueEntry(
      id: 'r1', bizDate: day, cash: 3000, creditCard: 5000, guests: 6, drinks: 8000, food: 0, source: 'app', updatedAt: 'v1');
  final saves = <RevenueEntry>[];

  @override
  Future<DateTime> businessDate(String storeId) async => day;
  @override
  Future<RevenueEntry?> revenueEntryFor(String storeId, DateTime bizDate) async => row;
  @override
  Future<IchefDay?> ichefDay(String storeId, DateTime bizDate) async => null;

  @override
  Future<void> saveRevenueEntry(String storeId, RevenueEntry e) async {
    saves.add(e);
    if (e.updatedAt != row.updatedAt) throw const RevenueConflict(RevenueConflictKind.changed);
    row = RevenueEntry(
        id: e.id,
        bizDate: e.bizDate,
        cash: e.cash,
        creditCard: e.creditCard,
        guests: e.guests,
        drinks: e.drinks,
        food: e.food,
        source: 'app',
        updatedAt: 'v${saves.length + 10}');
  }
}

Future<_Repo> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = _Repo();
  final m = Membership(storeId: 's', storeName: '隱城', role: Role.manager, displayName: '測試');
  await tester.pumpWidget(AppScope(
    state: AppState(repo),
    child: MaterialApp(theme: buildTheme(StorePalette.gold), home: RevenueFormScreen(membership: m)),
  ));
  await tester.pumpAndSettle();
  return repo;
}

Finder _field(String label) => find.widgetWithText(TextField, label);
String _text(WidgetTester tester, String label) => tester.widget<TextField>(_field(label)).controller!.text;

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('打開之後別人存過：不蓋掉，問要不要看最新的；看最新的換成別人存的數字', (tester) async {
    final repo = await _open(tester);
    expect(_text(tester, '現金'), '3000');
    // 別人先存了（資料庫變成 v2）
    repo.row = RevenueEntry(
        id: 'r1', bizDate: repo.day, cash: 4000, creditCard: 5000, guests: 7, drinks: 9000, food: 0, source: 'app', updatedAt: 'v2');

    await tester.enterText(_field('現金'), '3500');
    await tester.enterText(_field('酒水'), '8500');
    await tester.tap(find.text('更新'));
    await tester.pumpAndSettle();
    expect(repo.saves.single.updatedAt, 'v1', reason: '帶著打開時的修改時間去存');
    expect(find.byKey(const Key('revenue-conflict')), findsOneWidget);
    expect(find.text('剛剛有人改過，要看最新的嗎？'), findsOneWidget);
    expect(repo.row.cash, 4000, reason: '別人存的沒被蓋掉');

    await tester.tap(find.byKey(const Key('revenue-conflict-reload')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('revenue-conflict')), findsNothing);
    expect(_text(tester, '現金'), '4000');
    expect(_text(tester, '酒水'), '9000');

    // 看過最新的再改：這次帶 v2，存得進去
    await tester.enterText(_field('現金'), '4500');
    await tester.enterText(_field('酒水'), '9500');
    await tester.tap(find.text('更新'));
    await tester.pumpAndSettle();
    expect(repo.saves.last.updatedAt, 'v2');
    expect(repo.row.cash, 4500);
    expect(find.byKey(const Key('revenue-conflict')), findsNothing);
  });

  testWidgets('選「先不要」：留在畫面上，剛剛打的數字還在', (tester) async {
    final repo = await _open(tester);
    repo.row = RevenueEntry(
        id: 'r1', bizDate: repo.day, cash: 4000, creditCard: 5000, guests: 7, drinks: 9000, food: 0, source: 'app', updatedAt: 'v2');
    await tester.enterText(_field('現金'), '3500');
    await tester.enterText(_field('酒水'), '8500');
    await tester.tap(find.text('更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('先不要'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('revenue-conflict')), findsNothing);
    expect(_text(tester, '現金'), '3500');
    expect(repo.row.cash, 4000);
  });
}
