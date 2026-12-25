// 用講的改訂位設定（ops 0147）：建議怎麼顯示、確認才套用、不用就不改、改回去。示範資料都是虛構的。
// App 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/booking_assistant_test.dart
@TestOn('browser')
library;

import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/booking_assist.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/screens/assistant_chat_screen.dart' show AssistHistorySource, AssistHistorySheet;
import 'package:yincheng_ops/screens/booking_assistant_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _Repo extends DemoRepository {
  int applied = 0;
  /// 已經訂好的客人：預設沒有（示範資料有今天的訂位，「這週六」剛好是今天時會多問一題；ops 0362）
  List<Reservation> booked = const [];
  @override
  Future<List<Reservation>> reservations(String storeId, DateTime from, DateTime to) async =>
      [for (final r in booked) if (!r.date.isBefore(DateTime(from.year, from.month, from.day)) && !r.date.isAfter(to)) r];
  @override
  Future<void> applyBookingAssist(
      String storeId, String request, List<AssistChange> changes) async {
    applied++;
    await super.applyBookingAssist(storeId, request, changes);
  }
}

Future<_Repo> _open(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = _Repo();
  final m = Membership(
      storeId: 'yc', storeName: '隱城', role: Role.owner, displayName: '示範');
  await tester.pumpWidget(AppScope(
      state: AppState(repo),
      child: MaterialApp(
          theme: buildTheme(StorePalette.gold),
          home: BookingAssistantScreen(membership: m))));
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _say(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.tap(find.byTooltip('送出'));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  const row = <String, dynamic>{
    'id': 'test',
    'applied_at': '2026-12-18T22:30:00+08:00',
    'changes': [
      {'op': 'day', 'date': '2026-12-18', 'after': {'closed': true}},
      {'op': 'day', 'date': '2026-12-19', 'after': {'closed': true}},
    ],
  };

  testWidgets('NEW-20 確認框說明跳過過期日，重新打開歷史仍見部分改回及日期',
      (tester) async {
    var saved = row;
    final source = AssistHistorySource(
      load: () async => [AssistRecord.fromRow(saved)],
      undo: (_) async {
        saved = {
          ...row,
          'undone_at': '2026-12-19T01:00:00+08:00',
          'undo_skipped': ['2026-12-18'],
        };
        return '有一天未改回';
      },
    );

    Future<void> open() async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: AssistHistorySheet(sources: [source])),
      ));
      await tester.pumpAndSettle();
    }

    await open();
    await tester.tap(find.text('改回去'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已經過去的日期會跳過'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '改回去'));
    await tester.pumpAndSettle();
    expect(find.text('有一天未改回'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await open();
    expect(find.text('有一天未改回'), findsNothing);
    expect(find.text('部分改回'), findsOneWidget);
    expect(find.text('未改回的日期：2026-12-18'), findsOneWidget);
    expect(find.text('已改回去'), findsNothing);
    expect(find.text('改回去'), findsNothing);
  });

  group('AssistChange 顯示', () {
    test('文字、低消、語言、某一天', () {
      const t = AssistChange({
        'op': 'text',
        'field': 'intro',
        'lang': 'en',
        'before': null,
        'after': 'Hi'
      });
      expect(t.label, '介紹（English）');
      expect(t.beforeText, '（沒有）');
      expect(t.afterText, 'Hi');
      const m = AssistChange({'op': 'min_spend', 'before': 800, 'after': null});
      expect(m.beforeText, '800 元');
      expect(m.afterText, '（不顯示）');
      const l = AssistChange({
        'op': 'langs',
        'before': ['zh'],
        'after': ['zh', 'ja']
      });
      expect(l.afterText, '中文、日本語');
      const d = AssistChange({
        'op': 'day',
        'date': '2032-07-03',
        'before': null,
        'after': {'closed': true, 'note': '包場'}
      });
      expect(d.label, '7/3（週六）');
      expect(d.beforeText, '照平常開放');
      expect(d.afterText, '整天不開放（包場）');
      expect(d.closesDay, DateTime(2032, 7, 3));
      expect(const AssistChange({'op': 'day', 'date': '2032-07-03', 'before': {'closed': true}, 'after': {'closed': true, 'note': '包場'}}).closesDay, isNull,
          reason: '本來就不開放，只改說明');
      expect(const AssistChange({'op': 'day', 'date': '2032-07-03', 'before': {'closed': true}, 'after': null}).closesDay, isNull, reason: '恢復開放');
      expect(t.closesDay, isNull);
    });
  });

  testWidgets('一開始有例子可以點；說了之後列出改前改後，按確認才套用', (tester) async {
    final repo = await _open(tester);
    expect(find.text('想改什麼，直接說'), findsOneWidget);
    await _say(tester, '低消改成每人 700');
    expect(find.text('600 元'), findsOneWidget); // 改前
    expect(find.text('700 元'), findsOneWidget); // 改後
    expect(repo.applied, 0, reason: '還沒按確認，不能改');
    await tester.tap(find.text('確認套用'));
    await tester.pumpAndSettle();
    expect(repo.applied, 1);
    expect(find.text('已套用'), findsOneWidget);
    expect((await tester.runAsync(() => repo.bookingProfile('yc')))!.minSpend,
        700);
  });

  testWidgets('按「不用」就不改；問新的問題時，沒決定的舊建議也不能再按', (tester) async {
    final repo = await _open(tester);
    await _say(tester, '低消改成每人 700');
    await tester.tap(find.text('不用'));
    await tester.pumpAndSettle();
    expect(find.text('沒有套用'), findsOneWidget);
    await _say(tester, '加開日文');
    await _say(tester, '低消改 900');
    expect(find.text('確認套用'), findsOneWidget, reason: '只有最新的那一則還能套用');
    expect(repo.applied, 0);
  });

  testWidgets('改回去：最近的修改裡整筆改回去', (tester) async {
    final repo = await _open(tester);
    await _say(tester, '這週六包場，不開放線上訂位');
    expect(find.text('照平常開放'), findsOneWidget);
    expect(find.text('整天不開放（包場）'), findsOneWidget);
    await tester.tap(find.text('確認套用'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('最近的修改'));
    await tester.pumpAndSettle();
    expect(find.text('「這週六包場，不開放線上訂位」'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '改回去').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '改回去'));
    await tester.pumpAndSettle();
    expect(find.text('已改回去'), findsOneWidget);
    final now = zgNow();
    final days = await tester.runAsync(
        () => repo.specialDays('yc', now, now.add(const Duration(days: 8))));
    expect(days, isEmpty);
  });

  testWidgets('那天已經有客人訂了：套用前先問，按「回去」就不套用（ops 0362、B-14）', (tester) async {
    final repo = await _open(tester);
    // 跟示範版猜「這週六」同一套：明天起第一個週六
    final now = zgNow();
    var sat = DateTime(now.year, now.month, now.day + 1);
    while (sat.weekday != 6) {
      sat = DateTime(sat.year, sat.month, sat.day + 1);
    }
    repo.booked = [
      Reservation(
          id: 'x', date: sat, time: '20:00', party: 2, name: '王 先生', phone: '', email: 'a@example.com', status: 'confirmed', source: 'web', createdAt: DateTime(2026, 12, 1)),
    ];
    await _say(tester, '這週六包場，不開放線上訂位');
    await tester.tap(find.text('確認套用'));
    await tester.pumpAndSettle();
    expect(find.text('有 1 組客人已經訂了'), findsOneWidget);
    await tester.tap(find.byKey(const Key('booked-back')));
    await tester.pumpAndSettle();
    expect(repo.applied, 0);
    expect(find.text('確認套用'), findsOneWidget, reason: '沒有套用，建議還在');
    await tester.tap(find.text('確認套用'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('booked-keep')));
    await tester.pumpAndSettle();
    expect(repo.applied, 1);
    expect(find.text('已套用'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  test('改回去時之後又被改過：整筆不動（Codex P2）', () async {
    final repo = _Repo();
    Future<void> ask(String m) async {
      final r = await repo.askBookingAssistant('yc', m, const []);
      await repo.applyBookingAssist('yc', m, r.changes);
    }

    await ask('低消改成每人 700');
    await ask('低消改 900');
    final history = await repo.bookingAssistHistory('yc');
    await expectLater(repo.undoBookingAssist(history.last.id), throwsA(predicate((e) => '$e'.contains('BOOKING_ASSIST_STALE'))));
    expect((await repo.bookingProfile('yc'))!.minSpend, 900);
    await repo.undoBookingAssist(history.first.id); // 最新那筆可以改回去
    expect((await repo.bookingProfile('yc'))!.minSpend, 700);
  });

  testWidgets('示範版聽不懂時只回說明、沒有建議', (tester) async {
    await _open(tester);
    await _say(tester, '幫我把時段改成 18:00 開始');
    expect(find.textContaining('示範版只認得幾種說法'), findsOneWidget);
    expect(find.text('確認套用'), findsNothing);
  });
}
