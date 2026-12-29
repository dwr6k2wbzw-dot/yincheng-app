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

  testWidgets('下一組已經入座：不算撞在一起（照舊畫到它入座為止）', (t) async {
    final seated = Reservation(
      id: 'b',
      date: day,
      time: '19:30',
      party: 2,
      name: '吳 小姐',
      phone: '',
      status: 'arrived',
      source: 'app',
      createdAt: DateTime(2026, 12, 5),
      tableIds: const ['t1'],
      seatedAt: DateTime.utc(2026, 12, 8, 11, 30), // 台北 19:30
    );
    await pump(t, [r('a', '周 先生', '19:00'), seated]);
    expect(find.byKey(const Key('timeline-clash')), findsNothing);
  });

  testWidgets('併桌的那組跟另一組撞在一起：不合成一塊，兩組都看得到', (t) async {
    await pump(t, [r('a', '周 先生', '19:00', tables: ['t1', 't2']), r('b', '吳 小姐', '19:30')]);
    expect(find.byKey(const Key('timeline-clash')), findsOneWidget);
    expect(find.text('周 先生'), findsOneWidget);
    expect(find.text('併桌・周 先生'), findsOneWidget);
    expect(find.text('吳 小姐'), findsOneWidget);
    // 吳 小姐那格點得到（沒被併桌的色塊蓋住）
    expect(t.hitTestOnBinding(t.getCenter(find.text('吳 小姐'))).path.any((e) => e.target == t.renderObject(find.text('吳 小姐'))), isTrue);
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

  testWidgets('一打開左邊停在整點，不會把「23:00」切成「:00」；捲到最右邊也是（第二份報告 2026-12-30）', (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    for (final w in const [390.0, 320.0, 768.0]) {
      t.view.physicalSize = Size(w, 900);
      for (final time in const ['19:00', '20:30', '23:00']) {
        await t.pumpWidget(const SizedBox());
        await pump(t, [r('a', '周 先生', time)]);
        final p = t.state<ScrollableState>(find.descendant(of: find.byType(ReservationTimeline), matching: find.byType(Scrollable)).first).position;
        expect(p.pixels % 104, closeTo(0, 0.01), reason: '$w $time');
        expect(p.maxScrollExtent % 104, closeTo(0, 0.01), reason: '$w $time 捲到底');
        final list = t.getRect(find.byWidget(t.widget(find.descendant(of: find.byType(ReservationTimeline), matching: find.byType(SingleChildScrollView)).first)));
        final block = t.getRect(find.text('周 先生'));
        expect(block.left, inInclusiveRange(list.left, list.right), reason: '$w $time 那組看得到');
      }
    }
  });
}
