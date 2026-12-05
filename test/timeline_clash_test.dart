@TestOn('browser')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/screens/reservation_timeline.dart';

/// 修改清單 #45 實測（2026-12-05）：同一桌同時段兩組，時間軸要標紅框、上面列出來，不能把前一組藏成一小格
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
    ReservationTable(id: 't1', name: 'A1', seats: 4),
    ReservationTable(id: 't2', name: 'A2', seats: 4)
  ];

  Future<void> pump(WidgetTester t, List<Reservation> list) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ReservationTimeline(
            day: day,
            isToday: false,
            list: list,
            tables: tables,
            slots: const ['19:00', '20:00'],
            onTapReservation: (_) {},
            onTapEmpty: (_, __) {},
          ),
        ),
      ),
    ));
    await t.pump();
  }

  testWidgets('同一桌同時段兩組：上面列出撞在一起的兩組', (t) async {
    await pump(t, [r('a', '周 先生', '19:00'), r('b', '吳 小姐', '19:00')]);
    expect(find.byKey(const Key('timeline-clash')), findsOneWidget);
    expect(find.textContaining('A1（'), findsOneWidget);
    expect(find.textContaining('周 先生 19:00'), findsOneWidget);
    expect(find.textContaining('吳 小姐 19:00'), findsOneWidget);
    // 兩組的色塊都看得到（撞在一起的往下一層畫，不會被縮成一小格、被另一組蓋住）
    expect(find.text('周 先生'), findsOneWidget);
    expect(find.text('吳 小姐'), findsOneWidget);
    final a = t.getRect(find.text('周 先生')), b = t.getRect(find.text('吳 小姐'));
    expect((a.top - b.top).abs(), greaterThanOrEqualTo(40));
  });

  testWidgets('同一桌差不到一小時也算撞在一起', (t) async {
    await pump(t, [r('a', '周 先生', '19:00'), r('b', '吳 小姐', '19:30')]);
    expect(find.byKey(const Key('timeline-clash')), findsOneWidget);
  });

  testWidgets('同一桌隔一小時以上（翻桌）、或不同桌，不提醒', (t) async {
    await pump(t, [
      r('a', '周 先生', '19:00'),
      r('b', '吳 小姐', '20:00'),
      r('c', '林 小姐', '19:00', tables: ['t2']),
    ]);
    expect(find.byKey(const Key('timeline-clash')), findsNothing);
  });

  testWidgets('取消的那組不算', (t) async {
    final cancelled = Reservation(
      id: 'b',
      date: day,
      time: '19:00',
      party: 2,
      name: '吳 小姐',
      phone: '',
      status: 'cancelled',
      source: 'app',
      createdAt: DateTime(2026, 12, 5),
      tableIds: const ['t1'],
    );
    await pump(t, [r('a', '周 先生', '19:00'), cancelled]);
    expect(find.byKey(const Key('timeline-clash')), findsNothing);
  });
}
