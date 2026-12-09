// 交接「給誰、哪一班」（ops 0199，修改清單 #53；老闆 2026-12-10 不要了：新增時不再顯示，之前寫過的照舊顯示）。人名都是示範資料（虛構）。
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/handover_screen.dart';
import 'package:yincheng_ops/theme.dart';

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  group('HandoverFor', () {
    String? name(String id) => {'p1': '王小明', 'p2': '陳小安'}[id];
    test('沒選＝空的，卡片不寫', () {
      expect(HandoverFor.none.isEmpty, isTrue);
      expect(HandoverFor.none.describe(nameOf: name), isNull);
    });
    test('給誰＋哪一天＋哪一班', () {
      final t = HandoverFor(personId: 'p1', date: DateTime(2026, 12, 5), mark: 'B');
      expect(t.describe(nameOf: name), '給 王小明・12/5（六）B');
      expect(t.describe(nameOf: name, markLabel: (m) => '晚班'), '給 王小明・12/5（六）晚班');
    });
    test('只選人、只選日子都可以；找不到人寫「已不在班表上的人」', () {
      expect(const HandoverFor(personId: 'p2').describe(nameOf: name), '給 陳小安');
      expect(HandoverFor(date: DateTime(2026, 12, 7)).describe(nameOf: name), '12/7（一）');
      expect(const HandoverFor(personId: 'x').describe(nameOf: name), '給 已不在班表上的人');
    });
    test('比較只看日子（不看幾點）', () {
      expect(HandoverFor(personId: 'p1', date: DateTime(2026, 12, 5, 3)), HandoverFor(personId: 'p1', date: DateTime(2026, 12, 5)));
      expect(HandoverFor(personId: 'p1', date: DateTime(2026, 12, 5)) == HandoverFor(personId: 'p1', date: DateTime(2026, 12, 6)), isFalse);
      expect(const HandoverFor(personId: 'p1') == HandoverFor.none, isFalse);
    });
  });

  test('「給你」只認對應已經生效的帳號（0125 之前自己選、還沒確認的不算；Codex P2）', () {
    ShiftPerson p(String id, String? user, bool verified) =>
        ShiftPerson(id: id, name: id, kind: 'full', sortOrder: 0, active: true, userId: user, userVerified: verified);
    HandoverBoard board(List<ShiftPerson> people) => HandoverBoard(const [], const [], const {}, people, const {});
    expect(board([p('a', 'u1', true)]).myPersonId('u1'), 'a');
    expect(board([p('a', 'u1', false)]).myPersonId('u1'), isNull);
    expect(board([p('a', 'u1', true)]).myPersonId(null), isNull);
  });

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
    tester.view.physicalSize = const Size(900, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(theme: buildTheme(StorePalette.gold), home: HandoverScreen(membership: m))));
    await tester.pumpAndSettle();
  }

  testWidgets('老闆 12/10 不要了：寫交接不再出現「給誰、哪一班」；之前寫過的照舊顯示', (tester) async {
    final (repo, ms) = await signIn(tester);
    final m = ms.firstWhere((m) => m.role == Role.owner);
    final sm = (await tester.runAsync(() => repo.shiftMonth(m.storeId, bizToday())))!;
    final p = sm.people.firstWhere((p) => p.active && p.userId != repo.currentUserId);
    await tester.runAsync(() => repo.addHandover(m.storeId, '之前寫的', const [], null,
        target: HandoverFor(personId: p.id, date: bizToday())));
    await pump(tester, repo, m);
    expect(find.textContaining('給 ${p.label}・'), findsOneWidget);
    await tester.tap(find.text('寫交接'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('handover-for-person')), findsNothing);
    expect(find.text('給誰、哪一班（選填）'), findsNothing);
  });
}
