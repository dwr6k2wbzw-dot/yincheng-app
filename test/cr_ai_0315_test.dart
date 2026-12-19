import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/ai_connect.dart';
import 'package:yincheng_ops/data/booking_assist.dart';
import 'package:yincheng_ops/screens/assistant_chat_screen.dart';

void main() {
  test('NEW-19 未完成才顯示原因，舊資料即使保留原因也不誤報失敗', () {
    final row = <String, dynamic>{
      'id': 1,
      'op': 'UPDATE',
      'table_name': 'work_reminders',
      'undo_note': '已經被改過',
    };
    expect(AiCallChange.fromRow(row).pendingUndoNote, '已經被改過');
    row['undone_at'] = '2026-12-19T01:00:00+08:00';
    expect(AiCallChange.fromRow(row).pendingUndoNote, isNull);
  });

  const row = <String, dynamic>{
    'id': 'test',
    'applied_at': '2026-12-18T22:30:00+08:00',
    'changes': [
      {'op': 'day', 'date': '2026-12-18', 'after': {'closed': true}},
      {'op': 'day', 'date': '2026-12-19', 'after': {'closed': true}},
    ],
  };

  test('NEW-20 舊版資料沒有清單仍可讀取，全部改回不標部分', () {
    const full = {...row, 'undone_at': '2026-12-19T01:00:00+08:00'};
    expect(AssistRecord.fromRow(full).undoSkipped, isEmpty);
    expect(AssistRecord.fromRow({...full, 'undo_skipped': []}).partiallyUndone,
        isFalse);
    expect(AssistRecord.fromRow({...row, 'undo_skipped': ['2026-12-18']}).partiallyUndone,
        isFalse);
  });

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
}
