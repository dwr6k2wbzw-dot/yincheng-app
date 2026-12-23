// 標題列的「交接」和小鈴鐺：每 2 分鐘先問有沒有變，沒變就不重抓整份（100 家店壓力測試，2026-12-23）。人名都是示範資料（虛構）。
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/data_changes.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/screens/handover_screen.dart';
import 'package:yincheng_ops/screens/notifications_screen.dart';
import 'package:yincheng_ops/theme.dart';

/// 假的伺服器：數一數問了幾次代號、整份抓了幾次
class _Repo extends DemoRepository {
  String? noteStamp = 'a', bellStamp = 'a';
  bool offline = false;
  int asked = 0, boards = 0, feeds = 0;
  int notes = 2;
  List<int> bookings = [1];

  String? _ask(String? s) {
    asked++;
    if (offline) throw Exception('沒網路');
    return s;
  }

  @override
  Future<String?> handoverStamp(String storeId) async => _ask(noteStamp);
  @override
  Future<String?> notificationStamp(String storeId) async => _ask(bellStamp);
  @override
  Future<HandoverBoard> handoverBoard(String storeId, {bool withSchedule = false}) async {
    boards++;
    return HandoverBoard([
      for (var i = 0; i < notes; i++)
        HandoverNote.fromRow({'id': 'n$i', 'body': '第 $i 則', 'author_id': '別人', 'author_name': '陳小安', 'created_at': '2026-12-14T10:00:00Z'}),
    ], const [], const {}, const [], const {});
  }

  @override
  Future<NotificationFeed> notifications(String storeId) async {
    feeds++;
    return NotificationFeed([
      for (final id in bookings) AppNotification(id: id, kind: 'reservation', title: '新訂位', createdAt: DateTime(2026, 12, 14, 10, id)),
    ], null);
  }
}

void main() {
  Future<_Repo> pump(WidgetTester tester, {String? stamp = 'a'}) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _Repo()
      ..noteStamp = stamp
      ..bellStamp = stamp;
    final m = (await tester.runAsync(() async {
      await repo.signIn('owner@demo', 'x');
      return repo.myMemberships();
    }))!
        .firstWhere((x) => x.role == Role.owner);
    await tester.pumpWidget(AppScope(
        state: AppState(repo),
        child: MaterialApp(
            theme: buildTheme(StorePalette.gold),
            home: Scaffold(appBar: AppBar(actions: [HandoverButton(membership: m), NotificationBell(membership: m)])))));
    await tester.pump();
    await tester.pump();
    return repo;
  }

  Future<void> twoMinutes(WidgetTester tester) async {
    await tester.pump(const Duration(minutes: 2));
    await tester.pump();
    await tester.pump();
  }

  String badge(WidgetTester tester, Type of) {
    final b = tester.widget<Badge>(find.descendant(of: find.byType(of), matching: find.byType(Badge)));
    return b.isLabelVisible ? (b.label! as Text).data! : '';
  }

  testWidgets('沒變：只問代號、不重抓；有新的才抓，數字跟著變', (tester) async {
    final repo = await pump(tester);
    expect((badge(tester, HandoverButton), badge(tester, NotificationBell)), ('2', '1'));
    expect((repo.boards, repo.feeds), (1, 1));
    for (var i = 0; i < 5; i++) {
      await twoMinutes(tester);
    }
    expect((repo.boards, repo.feeds), (1, 1), reason: '10 分鐘沒有人改東西，整份不用重抓');
    expect(repo.asked, 12);

    final before = reservationsChanged.value;
    repo
      ..notes = 3
      ..noteStamp = 'b'
      ..bookings = [1, 2]
      ..bellStamp = 'b';
    await twoMinutes(tester);
    expect((badge(tester, HandoverButton), badge(tester, NotificationBell)), ('3', '2'));
    expect((repo.boards, repo.feeds), (2, 2));
    expect(reservationsChanged.value, before + 1, reason: '有新訂位，訂位頁要跟著重讀');
    await twoMinutes(tester);
    expect((repo.boards, repo.feeds), (2, 2));
    expect(reservationsChanged.value, before + 1);
  });

  testWidgets('斷線：數字留著；連回來有新的就更新', (tester) async {
    final repo = await pump(tester);
    repo.offline = true;
    await twoMinutes(tester);
    expect((badge(tester, HandoverButton), badge(tester, NotificationBell)), ('2', '1'));
    repo
      ..offline = false
      ..notes = 1
      ..noteStamp = 'c';
    await twoMinutes(tester);
    expect((badge(tester, HandoverButton), badge(tester, NotificationBell)), ('1', '1'));
    expect((repo.boards, repo.feeds), (2, 1));
  });

  testWidgets('資料庫還沒有這個功能（問不到代號）：照舊每次整份重抓', (tester) async {
    final repo = await pump(tester, stamp: null);
    repo.notes = 4;
    await twoMinutes(tester);
    expect(badge(tester, HandoverButton), '4');
    expect((repo.boards, repo.feeds), (2, 2));
  });
}
