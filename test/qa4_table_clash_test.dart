@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/screens/reservation_floor.dart';
import 'package:yincheng_ops/screens/reservation_timeline.dart';

/// 第四份報告 #05（2026-12-07）：同一桌同時段排兩組，原本沒擋、沒問，座位圖只看得到其中一組
void main() {
  final day = DateTime(2026, 12, 8);
  Reservation r(String id, String name, String time,
          {List<String> tables = const ['t1']}) =>
      Reservation(
        id: id,
        date: day,
        time: time,
        party: 2,
        name: name,
        phone: '',
        status: 'confirmed',
        source: 'app',
        createdAt: DateTime(2026, 12, 5),
        tableIds: tables,
      );
  const tables = [
    ReservationTable(id: 't1', name: 'A2', seats: 4, combinable: true),
    ReservationTable(id: 't2', name: 'A3', seats: 4, combinable: true),
    ReservationTable(id: 't3', name: 'A4', seats: 4, combinable: true),
  ];

  test('這時段有人：寫出是誰、幾點；撞桌的兩組都標出來', () {
    final all = [
      r('a', '林小姐', '19:00'),
      r('b', '測試客人甲', '20:00', tables: ['t1', 't2']),
      r('c', '王先生', '23:30', tables: ['t3'])
    ];
    final busy = busyTables(all, null, 20 * 60);
    expect(busy['t1'], ['林小姐 19:00', '測試客人甲 20:00']);
    expect(busy['t2'], ['測試客人甲 20:00']);
    expect(busy.containsKey('t3'), isFalse, reason: '差 3 個半小時不算');
    expect(clashReservationIds(all), {'a', 'b'});
  });

  Future<List<String>?> openPicker(
      WidgetTester t, Map<String, List<String>> busy) async {
    List<String>? out;
    var done = false;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => Scaffold(
          body: TextButton(
            onPressed: () async {
              out = await pickTables(c,
                  tables: tables, selected: const [], party: 2, busy: busy);
              done = true;
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.textContaining('這時段有人（林小姐 19:00）'), findsOneWidget);
    await t.tap(find.text('A2'));
    await t.pump();
    await t.tap(find.text('儲存'));
    await t.pumpAndSettle();
    expect(find.text('這時段已經有人'), findsOneWidget);
    expect(find.textContaining('A2：林小姐 19:00'), findsOneWidget);
    return done ? out : null;
  }

  testWidgets('選到有人的桌：先問，回去換桌就不存', (t) async {
    await openPicker(t, {
      't1': ['林小姐 19:00']
    });
    await t.tap(find.byKey(const Key('table-clash-back')));
    await t.pumpAndSettle();
    expect(find.text('這時段已經有人'), findsNothing);
    expect(find.textContaining('排桌・2 位'), findsOneWidget, reason: '還在選桌');
  });

  testWidgets('選到有人的桌：按還是排才存', (t) async {
    List<String>? got;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => Scaffold(
          body: TextButton(
            onPressed: () async => got = await pickTables(c,
                tables: tables,
                selected: const ['t1'],
                party: 2,
                busy: {
                  't1': ['林小姐 19:00']
                }),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.text('儲存'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('table-clash-go')));
    await t.pumpAndSettle();
    expect(got, ['t1']);
  });

  testWidgets('座位圖：同一時間兩組在同一張桌，紅框寫撞桌 2 組', (t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReservationFloorPlan(
          storeId: 's',
          day: day,
          isToday: false,
          list: [
            r('a', '測試客人甲', '20:00', tables: ['t1', 't2']),
            r('b', '測試撞桌乙', '20:00', tables: ['t2', 't3'])
          ],
          tables: tables,
          slots: const ['19:00', '20:00', '21:00'],
          canArrange: false,
          onTapReservation: (_) {},
          onTapEmpty: (_, __) {},
          onLayoutSaved: () {},
        ),
      ),
    ));
    await t.pumpAndSettle();
    // 時段選到 20:00（不是今天，預設看第一個時段；切到 20:00）
    final s20 = find.text('20:00');
    if (s20.evaluate().isNotEmpty) {
      await t.tap(s20.first);
      await t.pumpAndSettle();
    }
    expect(find.byKey(const Key('floor-clash-t2')), findsOneWidget);
    expect(find.text('撞桌 2 組'), findsOneWidget);
    expect(find.byKey(const Key('floor-clash-t1')), findsNothing);
  });
}
