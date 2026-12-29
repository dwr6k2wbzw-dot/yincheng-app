// 改公休會落空已經訂好的客人：先列出來問，再取消、寄信（測試報告 B-14、ops 0362）；單筆取消的問法（B-22）。
// 人名都是虛構的。AppState 會載入網頁專用的程式，要用瀏覽器跑：
//   flutter test --platform chrome test/booked_impact_screen_test.dart
@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/store_hours.dart';
import 'package:yincheng_ops/screens/booked_impact.dart';
import 'package:yincheng_ops/screens/store_hours_screen.dart';
import 'package:yincheng_ops/theme.dart';

class _Repo extends DemoRepository {
  List<Reservation> booked = const [];
  bool offline = false;
  final log = <String>[];

  /// 每一筆回什麼（沒寫的：取消了，有 Email 就寄）
  final answer = <String, StaffCancelRow>{};

  /// 已經設好的特殊日期；[breakOn] 那天存的時候斷線
  List<ReservationSpecialDay> special = const [];
  DateTime? breakOn;

  @override
  Future<List<Reservation>> reservations(String storeId, DateTime from, DateTime to) async => offline
      ? throw Exception('message: 連不上,')
      : [for (final r in booked) if (!r.date.isBefore(from) && !r.date.isAfter(to)) r];
  @override
  Future<List<ReservationSpecialDay>> specialDays(String storeId, DateTime from, DateTime to) async => special;
  @override
  Future<void> saveSpecialDay(String storeId, ReservationSpecialDay d) async {
    if (breakOn != null && sameDay(d.day, breakOn!)) throw Exception('message: 連不上,');
    special = [...special, d];
    log.add('公休 ${d.day.month}/${d.day.day}');
  }

  @override
  Future<StoreHours> setStoreHours(String storeId, {required List<int> closed, String? open, String? close, Map<int, List<HoursPart>>? days}) async {
    log.add('存 $closed');
    return StoreHours(closed: closed, open: open, close: close, saas: true);
  }

  @override
  Future<List<StaffCancelRow>> cancelReservations(String storeId, List<Reservation> list, {bool notify = false, bool sorry = false, String? note}) async {
    log.add('取消 ${[for (final r in list) r.id].join(',')} notify=$notify sorry=$sorry note=$note');
    return [for (final r in list) answer[r.id] ?? StaffCancelRow(r.id, 'cancelled', (r.email ?? '').isEmpty ? 'no_email' : 'queued')];
  }
}

/// 下一個週三（至少明天，避開「今天已經過了」）
final _wed = () {
  var d = bizToday().add(const Duration(days: 1));
  while (d.weekday != 3) {
    d = d.add(const Duration(days: 1));
  }
  return DateTime(d.year, d.month, d.day);
}();

Reservation _r(String id, {String time = '20:00', String? email, String phone = '', DateTime? date}) => Reservation(
    id: id, date: date ?? _wed, time: time, party: 2, name: id, phone: phone, email: email, status: 'confirmed', source: 'web', createdAt: DateTime(2026, 12, 1));

final _booked = [
  _r('甲', email: 'a@example.com', phone: '0912-000-001'),
  _r('乙', time: '21:00'),
  _r('包場的', time: '19:00', email: 'c@example.com', phone: '0912-000-003'),
  _r('隔天', email: 'd@example.com', date: _wed.add(const Duration(days: 1))),
];

Future<void> _host(WidgetTester tester, _Repo repo, Widget home, {Size size = const Size(390, 1200)}) async {
  SharedPreferences.setMockInitialValues({});
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return; // 測試字型比內建中文字型高一點
    old?.call(d);
  };
  addTearDown(() => FlutterError.onError = old);
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppScope(state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: home)));
  await tester.pumpAndSettle();
}

/// 週三改成公休、按儲存
Future<void> _closeWed(WidgetTester tester, _Repo repo) async {
  await _host(
      tester,
      repo,
      StoreHoursScreen(
          membership: Membership(storeId: 'yc', storeName: '示範酒吧', role: Role.owner, displayName: '阿本'), hours: const StoreHours(saas: true)));
  await tester.tap(find.byKey(const Key('hours-closed-3')));
  await tester.pump();
  await tester.ensureVisible(find.byKey(const Key('hours-save')));
  await tester.tap(find.byKey(const Key('hours-save')));
  await tester.pumpAndSettle();
}

String _label(WidgetTester tester, String key) =>
    tester.widget<Text>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text)).first).data!;

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  group('週三改成公休，那天已經有客人訂了', () {
    testWidgets('先列出來問，還沒存；「回去」就不存', (tester) async {
      final repo = _Repo()..booked = _booked;
      await _closeWed(tester, repo);
      expect(find.text('有 3 組客人已經訂了'), findsOneWidget, reason: '隔天那組不算');
      expect(find.textContaining('改成公休，這幾組要怎麼處理'), findsOneWidget);
      expect(find.textContaining('沒有 Email・沒留電話'), findsOneWidget, reason: '乙要自己想辦法聯絡');
      expect(find.byTooltip('打電話給 甲'), findsOneWidget);
      expect(repo.log, isEmpty);
      await tester.tap(find.byKey(const Key('booked-back')));
      await tester.pumpAndSettle();
      expect(repo.log, isEmpty);
      expect(find.byKey(const Key('hours-save')), findsOneWidget, reason: '留在原本那一頁');
    });

    testWidgets('都留著：只存公休，一組都不動', (tester) async {
      final repo = _Repo()..booked = _booked;
      await _closeWed(tester, repo);
      expect(find.textContaining('那天早上，小鈴鐺會提醒你打電話'), findsOneWidget);
      await tester.tap(find.byKey(const Key('booked-keep')));
      await tester.pumpAndSettle();
      expect(repo.log, ['存 [3]']);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('取消勾選的：先存公休，再取消、寄信道歉；沒寄信的列出來', (tester) async {
      final repo = _Repo()..booked = _booked;
      await _closeWed(tester, repo);
      expect(_label(tester, 'booked-cancel'), '取消這 3 組，寄信通知');
      await tester.tap(find.byKey(const Key('booked-pick-包場的')));
      await tester.pump();
      expect(_label(tester, 'booked-cancel'), '取消勾選的 2 組，寄信通知');
      await tester.tap(find.byKey(const Key('booked-cancel')));
      await tester.pumpAndSettle();
      expect(find.text('取消這 2 組訂位？'), findsOneWidget);
      expect(find.textContaining('1 組會收到信'), findsOneWidget);
      // 乙連電話都沒留：不要叫人打電話（全店實測 2026-12-30 C10）
      expect(find.textContaining('1 組沒有 Email，取消後請用原本聯絡的方式告訴客人'), findsOneWidget);
      expect(repo.log, isEmpty, reason: '還沒按確定');
      await tester.enterText(find.byKey(const Key('guest-note')), '颱風天停業');
      await tester.tap(find.byKey(const Key('booked-cancel-go')));
      await tester.pumpAndSettle();
      expect(repo.log, ['存 [3]', '取消 甲,乙 notify=true sorry=true note=颱風天停業']);
      expect(find.text('還有 1 組要自己告訴客人'), findsOneWidget);
      expect(find.textContaining('沒留電話，請用原本聯絡的方式告訴客人'), findsOneWidget);
      expect(find.byKey(const Key('booked-乙')), findsOneWidget);
      expect(find.byKey(const Key('booked-甲')), findsNothing);
      await tester.tap(find.byKey(const Key('booked-result-ok')));
      await tester.pumpAndSettle();
    });

    testWidgets('全部取消勾選：不能按取消', (tester) async {
      final repo = _Repo()..booked = _booked;
      await _closeWed(tester, repo);
      for (final id in ['甲', '乙', '包場的']) {
        await tester.tap(find.byKey(Key('booked-pick-$id')));
        await tester.pump();
      }
      expect(tester.widget<FilledButton>(find.byKey(const Key('booked-cancel'))).onPressed, isNull);
    });

    testWidgets('剛剛被別人改過的沒有取消，講清楚是哪一組；信寄不出去的也列', (tester) async {
      final repo = _Repo()
        ..booked = _booked
        ..answer['甲'] = const StaffCancelRow('甲', 'changed', 'off')
        ..answer['包場的'] = const StaffCancelRow('包場的', 'cancelled', 'failed');
      await _closeWed(tester, repo);
      await tester.tap(find.byKey(const Key('booked-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('booked-cancel-go')));
      await tester.pumpAndSettle();
      expect(find.text('還有 2 組要打電話'), findsOneWidget);
      expect(find.textContaining('信沒寄出去'), findsOneWidget);
      expect(find.textContaining('剛剛有人改過，沒有取消'), findsOneWidget);
      await tester.tap(find.byKey(const Key('booked-result-ok')));
      await tester.pumpAndSettle();
    });

    testWidgets('讀不到訂位：講清楚再讓他決定，不會默默當成沒有', (tester) async {
      final repo = _Repo()..offline = true;
      await _closeWed(tester, repo);
      expect(find.byKey(const Key('booked-unknown')), findsOneWidget);
      expect(repo.log, isEmpty);
      await tester.tap(find.byKey(const Key('booked-unknown-go')));
      await tester.pumpAndSettle();
      expect(repo.log, ['存 [3]']);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('那天沒有人訂：照舊直接存', (tester) async {
      final repo = _Repo()..booked = [_booked.last];
      await _closeWed(tester, repo);
      expect(repo.log, ['存 [3]']);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('一次公休三天', () {
    final days = [for (var i = 0; i < 3; i++) DateTime(_wed.year, _wed.month, _wed.day + i)];
    String md(int i) => '${days[i].month}/${days[i].day}';

    /// 按「加公休」選這三天（用打的：月曆上同一個數字有好幾個）
    Future<void> add(WidgetTester tester) async {
      await tester.ensureVisible(find.byKey(const Key('hours-day-add')));
      await tester.tap(find.byKey(const Key('hours-day-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.byIcon(Icons.edit_outlined)));
      await tester.pumpAndSettle();
      final box = find.descendant(of: find.byType(Dialog), matching: find.byType(TextField));
      for (final (i, d) in [days.first, days.last].indexed) {
        await tester.enterText(box.at(i), '${d.month}/${d.day}/${d.year}');
      }
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }

    Future<void> open(WidgetTester tester, _Repo repo) => _host(
        tester,
        repo,
        StoreHoursScreen(
            membership: Membership(storeId: 'yc', storeName: '示範酒吧', role: Role.owner, displayName: '阿本'), hours: const StoreHours(saas: true)));

    Future<void> cancelAll(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('booked-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('booked-cancel-go')));
      await tester.pumpAndSettle();
    }

    testWidgets('存到第三天斷線：前兩天的客人照樣取消、通知，說第三天還沒存到；再加一次只處理第三天的（Codex P2）', (tester) async {
      final repo = _Repo()
        ..booked = [_r('甲', email: 'a@example.com', date: days[0]), _r('丙', email: 'c@example.com', date: days[2])]
        ..breakOn = days[2];
      await open(tester, repo);
      await add(tester);
      expect(find.text('有 2 組客人已經訂了'), findsOneWidget);
      await cancelAll(tester);
      expect(repo.log, ['公休 ${md(0)}', '公休 ${md(1)}', '取消 甲 notify=true sorry=true note=null']);
      expect(find.textContaining('還沒存到，請再加一次'), findsOneWidget);
      expect(find.textContaining('也取消了 1 組訂位'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      repo
        ..breakOn = null
        ..booked = [repo.booked.last]
        ..log.clear();
      await add(tester);
      expect(find.text('有 1 組客人已經訂了'), findsOneWidget);
      await cancelAll(tester);
      expect(repo.log, ['公休 ${md(2)}', '取消 丙 notify=true sorry=true note=null']);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    });

    testWidgets('那幾天本來就是公休、還有客人沒處理：一樣問，不會說一句「本來就是公休」就沒了', (tester) async {
      final repo = _Repo()
        ..booked = [_r('甲', email: 'a@example.com', date: days[1])]
        ..special = [for (final d in days) ReservationSpecialDay(day: d, closed: true, note: '公休')];
      await open(tester, repo);
      await add(tester);
      expect(find.text('有 1 組客人已經訂了'), findsOneWidget);
      await cancelAll(tester);
      expect(repo.log, ['取消 甲 notify=true sorry=true note=null'], reason: '公休不用再存一次');
      expect(find.textContaining('本來就是公休，也取消了 1 組訂位'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    });
  });

  group('取消一筆', () {
    CancelOne? got;
    Future<void> host(WidgetTester tester, Reservation r) async {
      got = null;
      await _host(tester, _Repo(),
          Builder(builder: (c) => Scaffold(body: TextButton(onPressed: () async => got = await askCancelOne(c, r), child: const Text('開')))));
      await tester.tap(find.text('開'));
      await tester.pumpAndSettle();
    }

    testWidgets('有 Email：預設寄信、只寫已取消；選「店家沒辦法接待」才道歉', (tester) async {
      await host(tester, _booked.first);
      expect(find.text('信上只寫訂位已取消。'), findsOneWidget);
      await tester.tap(find.byKey(const Key('cancel-go')));
      await tester.pumpAndSettle();
      expect(got, (notify: true, sorry: false, note: null));

      await tester.tap(find.text('開'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cancel-why-shop')));
      await tester.pump();
      expect(find.textContaining('很抱歉'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('guest-note')), ' 設備壞了 ');
      await tester.tap(find.byKey(const Key('cancel-go')));
      await tester.pumpAndSettle();
      expect(got, (notify: true, sorry: true, note: '設備壞了'));

      // 不寄信：不管剛剛選了什麼，都當作不寄、沒有話
      await tester.tap(find.text('開'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cancel-why-shop')));
      await tester.pump();
      await tester.enterText(find.byKey(const Key('guest-note')), '不會寄出');
      await tester.tap(find.byKey(const Key('cancel-notify')));
      await tester.pump();
      expect(find.byKey(const Key('guest-note')), findsNothing);
      await tester.tap(find.byKey(const Key('cancel-go')));
      await tester.pumpAndSettle();
      expect(got, (notify: false, sorry: false, note: null));
    });

    testWidgets('沒有 Email：說不會收到通知，不問寄信；按「不要」不取消', (tester) async {
      await host(tester, _booked[1]);
      expect(find.text('這位客人沒有留 Email，不會收到通知。'), findsOneWidget);
      expect(find.byKey(const Key('cancel-notify')), findsNothing);
      await tester.tap(find.text('不要'));
      await tester.pumpAndSettle();
      expect(find.text('取消這筆訂位？'), findsNothing);
      expect(got, isNull);
    });
  });

  testWidgets('組數很多、手機很矮：清單可以捲，按鈕一直在畫面上', (tester) async {
    final many = [for (var i = 0; i < 20; i++) _r('客$i', time: '${(18 + i ~/ 5).toString().padLeft(2, '0')}:${(i % 5 * 10).toString().padLeft(2, '0')}', phone: '0912-000-0$i')];
    await _host(tester, _Repo(),
        Builder(builder: (c) => Scaffold(body: TextButton(onPressed: () => askBooked(c, many, what: '週三改成公休', dayOff: true), child: const Text('開')))),
        size: const Size(320, 640));
    await tester.tap(find.text('開'));
    await tester.pumpAndSettle();
    expect(find.text('有 20 組客人已經訂了'), findsOneWidget);
    for (final k in ['booked-cancel', 'booked-keep', 'booked-back']) {
      expect(tester.getRect(find.byKey(Key(k))).bottom, lessThanOrEqualTo(640), reason: k);
    }
    await tester.scrollUntilVisible(find.byKey(const Key('booked-客19')), 120,
        scrollable: find.descendant(of: find.byKey(const Key('booked-ask')), matching: find.byType(Scrollable)).first);
    expect(find.byKey(const Key('booked-客19')), findsOneWidget);
  });
}
