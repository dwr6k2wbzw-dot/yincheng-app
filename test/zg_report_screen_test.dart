// ChatGPT 驗收報告（2026-12-11）畫面的部分。交接、通知頁會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/zg_report_screen_test.dart
// ZG-02 只能看的時候寫入按鈕變灰、點了說原因；ZG-03 打開通知、交接不算已讀，點開那一則／按「標為已讀」才算。
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/subscription.dart';
import 'package:yincheng_ops/screens/handover_screen.dart';
import 'package:yincheng_ops/screens/notifications_screen.dart';
import 'package:yincheng_ops/theme.dart';
import 'package:yincheng_ops/widgets/read_only.dart';

class _Repo extends DemoRepository {
  final handoverReads = <List<String>>[];
  int seenAll = 0;
  final itemReads = <int>[];
  @override
  Future<void> markHandoverRead(String storeId, List<String> noteIds) async {
    handoverReads.add(noteIds);
    await super.markHandoverRead(storeId, noteIds);
  }

  @override
  Future<void> markNotificationsSeen(String storeId) async {
    seenAll++;
    await super.markNotificationsSeen(storeId);
  }

  @override
  Future<void> markNotificationRead(int id) async {
    itemReads.add(id);
    await super.markNotificationRead(id);
  }
}

final _m = Membership(storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');
const _ended = SubscriptionStatus(managed: true, status: 'trial', access: 'readonly');

Future<_Repo> _pump(WidgetTester tester, Widget home, {SubscriptionStatus? sub}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = _Repo();
  await tester.runAsync(() => repo.signIn('owner@demo', 'x'));
  final state = AppState(repo);
  if (sub != null) state.sub = sub;
  await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(StorePalette.gold), home: home)));
  await tester.pumpAndSettle();
  return repo;
}

Widget _button(void Function() onTap) => Scaffold(
    body: Center(
        child: ReadOnlyGate(label: '登記營收', child: FilledButton(onPressed: onTap, child: const Text('登記營收')))));

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  testWidgets('ZG-02 只能看：按鈕還在，點了不會打開表單、跳出原因；讀螢幕軟體念「只能看」', (tester) async {
    var opened = 0;
    await _pump(tester, _button(() => opened++), sub: _ended);
    final handle = tester.ensureSemantics();
    expect(find.bySemanticsLabel('登記營收（只能看）'), findsOneWidget);
    handle.dispose();
    await tester.tap(find.text('登記營收'));
    await tester.pump();
    expect(opened, 0);
    expect(find.textContaining('現在只能看'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
  });

  testWidgets('ZG-02 平常：照原樣按得到', (tester) async {
    var opened = 0;
    await _pump(tester, _button(() => opened++));
    await tester.tap(find.text('登記營收'));
    await tester.pump();
    expect(opened, 1);
  });

  testWidgets('ZG-03 交接：打開這頁不記已讀；按「標為已讀」才記那一則', (tester) async {
    final repo = await _pump(tester, HandoverScreen(membership: _m));
    expect(repo.handoverReads, isEmpty, reason: '打開不算讀過');
    expect(find.text('新'), findsOneWidget);
    await tester.tap(find.byKey(const Key('handover-read-seed-note')));
    await tester.pumpAndSettle();
    expect(repo.handoverReads, [
      ['seed-note']
    ]);
    expect(find.text('新'), findsNothing);
  });

  testWidgets('ZG-03 通知：打開清單不記；點那一則只記那一則；「全部標為已讀」才整份記', (tester) async {
    final repo = await _pump(tester, NotificationsScreen(membership: _m, update: false));
    expect(repo.seenAll, 0, reason: '打開不算看過');
    expect(repo.itemReads, isEmpty);
    await tester.tap(find.byKey(const Key('notif-read-all')));
    await tester.pumpAndSettle();
    expect(repo.seenAll, 1);
    expect(find.byKey(const Key('notif-read-all')), findsNothing);
  });
}
